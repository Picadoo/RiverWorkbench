"""Deterministic JSON response envelope, error classes, and exit codes."""

from __future__ import annotations

import json
import math
import sys
from pathlib import Path
from typing import Any

from . import SCHEMA_VERSION

EXIT_OK = 0
EXIT_ERROR = 1
EXIT_VALIDATION = 2
EXIT_NOT_FOUND = 3
EXIT_ENGINE = 4


class RasCliError(Exception):
    """Structured error carrying deterministic error code and process exit status."""

    def __init__(
        self,
        code: str,
        message: str,
        *,
        exit_code: int = EXIT_ERROR,
        details: dict[str, Any] | None = None,
    ) -> None:
        super().__init__(message)
        self.code = code
        self.message = message
        self.exit_code = exit_code
        self.details = details or {}


def sanitize_json(obj: Any) -> Any:
    """Recursively convert numpy types, NaN/Inf, bytes, and Paths to strict JSON values."""
    if obj is None or isinstance(obj, (bool, str, int)):
        return obj
    if isinstance(obj, float):
        if math.isnan(obj) or math.isinf(obj):
            return None
        return obj
    if isinstance(obj, bytes):
        return obj.decode("utf-8", errors="replace").rstrip("\x00").strip()
    if isinstance(obj, Path):
        return str(obj)
    if isinstance(obj, dict):
        return {str(k): sanitize_json(v) for k, v in obj.items()}
    if isinstance(obj, (list, tuple)):
        return [sanitize_json(v) for v in obj]

    # Numpy scalars / arrays without requiring hard dependency at import time
    mod = getattr(type(obj), "__module__", "")
    if mod.startswith("numpy"):
        if hasattr(obj, "tolist"):
            return sanitize_json(obj.tolist())
        if hasattr(obj, "item"):
            return sanitize_json(obj.item())
    return str(obj)


def make_ok(
    command: str,
    data: Any,
    diagnostics: list[str] | None = None,
) -> dict[str, Any]:
    return {
        "ok": True,
        "command": command,
        "schema_version": SCHEMA_VERSION,
        "data": sanitize_json(data),
        "diagnostics": sanitize_json(diagnostics or []),
    }


def make_error(
    command: str,
    code: str,
    message: str,
    *,
    details: dict[str, Any] | None = None,
    diagnostics: list[str] | None = None,
) -> dict[str, Any]:
    return {
        "ok": False,
        "command": command,
        "schema_version": SCHEMA_VERSION,
        "data": None,
        "error": sanitize_json(
            {
                "code": code,
                "message": message,
                "details": details or {},
            }
        ),
        "diagnostics": sanitize_json(diagnostics or []),
    }


def emit_json(payload: dict[str, Any]) -> None:
    text = json.dumps(sanitize_json(payload), indent=2, ensure_ascii=False, allow_nan=False)
    sys.stdout.write(text + "\n")
    sys.stdout.flush()
