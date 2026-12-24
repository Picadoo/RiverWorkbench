"""Pure-ctypes HDF5 1.10 wrapper bound strictly to dist_reconstructed/HEC-RAS/7.0.2/bin64/hdf5.dll."""

from __future__ import annotations

import ctypes
import os
import struct
import threading
from ctypes import (
    POINTER,
    byref,
    c_char_p,
    c_int,
    c_int64,
    c_size_t,
    c_ubyte,
    c_uint,
    c_uint64,
    c_void_p,
    create_string_buffer,
)
from pathlib import Path
from typing import Any

import numpy as np

from .config import get_hdf5_dll_path

H5F_ACC_RDONLY = 0
H5F_ACC_RDWR = 1
H5P_DEFAULT = 0
H5S_ALL = 0
H5S_SCALAR = 0
H5S_SIMPLE = 1

H5T_INTEGER = 0
H5T_FLOAT = 1
H5T_STRING = 3
H5T_COMPOUND = 6
H5T_ENUM = 8
H5T_ARRAY = 10

H5T_DIR_ASCEND = 0
H5T_SGN_NONE = 0


def solution_failed(text: str) -> bool:
    status = text.strip().lower()
    return any(word in status for word in (
        "fail", "error", "abort", "unsuccess", "cancel", "terminat", "not complet",
        "not run", "not finish", "not successful", "incomplete", "crash", "stopped", "unstable", "running",
    ))


hid_t = c_int64
herr_t = c_int
hsize_t = c_uint64
ssize_t = c_int64

_H5_LIB = None
_H5_LOCK = threading.RLock()


def _load_hdf5_dll() -> ctypes.CDLL:
    global _H5_LIB
    with _H5_LOCK:
        if _H5_LIB is not None:
            return _H5_LIB
        return _load_hdf5_dll_locked()


def _load_hdf5_dll_locked() -> ctypes.CDLL:
    global _H5_LIB

    dll_path = get_hdf5_dll_path()
    dll_dir = str(dll_path.parent)
    if hasattr(os, "add_dll_directory"):
        os.add_dll_directory(dll_dir)
    lib = ctypes.CDLL(str(dll_path))

    lib.H5get_libversion.argtypes = [POINTER(c_uint), POINTER(c_uint), POINTER(c_uint)]
    lib.H5get_libversion.restype = herr_t
    lib.H5Eset_auto2.argtypes = [hid_t, c_void_p, c_void_p]
    lib.H5Eset_auto2.restype = herr_t
    lib.H5free_memory.argtypes = [c_void_p]
    lib.H5free_memory.restype = herr_t

    lib.H5Fopen.argtypes = [c_char_p, c_uint, hid_t]
    lib.H5Fopen.restype = hid_t
    lib.H5Fclose.argtypes = [hid_t]
    lib.H5Fclose.restype = herr_t
    lib.H5Fflush.argtypes = [hid_t, c_int]
    lib.H5Fflush.restype = herr_t

    lib.H5Lexists.argtypes = [hid_t, c_char_p, hid_t]
    lib.H5Lexists.restype = c_int

    lib.H5Oopen.argtypes = [hid_t, c_char_p, hid_t]
    lib.H5Oopen.restype = hid_t
    lib.H5Oclose.argtypes = [hid_t]
    lib.H5Oclose.restype = herr_t

    lib.H5Gopen2.argtypes = [hid_t, c_char_p, hid_t]
    lib.H5Gopen2.restype = hid_t
    lib.H5Gclose.argtypes = [hid_t]
    lib.H5Gclose.restype = herr_t
    lib.H5Gget_num_objs.argtypes = [hid_t, POINTER(hsize_t)]
    lib.H5Gget_num_objs.restype = herr_t
    lib.H5Gget_objname_by_idx.argtypes = [hid_t, hsize_t, c_char_p, c_size_t]
    lib.H5Gget_objname_by_idx.restype = ssize_t
    lib.H5Gget_objtype_by_idx.argtypes = [hid_t, hsize_t]
    lib.H5Gget_objtype_by_idx.restype = c_int

    lib.H5Dopen2.argtypes = [hid_t, c_char_p, hid_t]
    lib.H5Dopen2.restype = hid_t
    lib.H5Dclose.argtypes = [hid_t]
    lib.H5Dclose.restype = herr_t
    lib.H5Dget_space.argtypes = [hid_t]
    lib.H5Dget_space.restype = hid_t
    lib.H5Dget_type.argtypes = [hid_t]
    lib.H5Dget_type.restype = hid_t
    lib.H5Dread.argtypes = [hid_t, hid_t, hid_t, hid_t, hid_t, c_void_p]
    lib.H5Dread.restype = herr_t
    lib.H5Dwrite.argtypes = [hid_t, hid_t, hid_t, hid_t, hid_t, c_void_p]
    lib.H5Dwrite.restype = herr_t
    lib.H5Dvlen_reclaim.argtypes = [hid_t, hid_t, hid_t, c_void_p]
    lib.H5Dvlen_reclaim.restype = herr_t

    lib.H5Sget_simple_extent_type.argtypes = [hid_t]
    lib.H5Sget_simple_extent_type.restype = c_int
    lib.H5Sget_simple_extent_ndims.argtypes = [hid_t]
    lib.H5Sget_simple_extent_ndims.restype = c_int
    lib.H5Sget_simple_extent_dims.argtypes = [hid_t, POINTER(hsize_t), POINTER(hsize_t)]
    lib.H5Sget_simple_extent_dims.restype = c_int
    lib.H5Screate_simple.argtypes = [c_int, POINTER(hsize_t), POINTER(hsize_t)]
    lib.H5Screate_simple.restype = hid_t
    lib.H5Sselect_hyperslab.argtypes = [hid_t, c_int, POINTER(hsize_t), POINTER(hsize_t), POINTER(hsize_t), POINTER(hsize_t)]
    lib.H5Sselect_hyperslab.restype = herr_t
    lib.H5Sclose.argtypes = [hid_t]
    lib.H5Sclose.restype = herr_t

    lib.H5Tget_class.argtypes = [hid_t]
    lib.H5Tget_class.restype = c_int
    lib.H5Tget_size.argtypes = [hid_t]
    lib.H5Tget_size.restype = c_size_t
    lib.H5Tget_sign.argtypes = [hid_t]
    lib.H5Tget_sign.restype = c_int
    lib.H5Tget_native_type.argtypes = [hid_t, c_int]
    lib.H5Tget_native_type.restype = hid_t
    lib.H5Tis_variable_str.argtypes = [hid_t]
    lib.H5Tis_variable_str.restype = c_int
    lib.H5Tget_nmembers.argtypes = [hid_t]
    lib.H5Tget_nmembers.restype = c_int
    lib.H5Tget_member_name.argtypes = [hid_t, c_uint]
    lib.H5Tget_member_name.restype = c_void_p
    lib.H5Tget_member_offset.argtypes = [hid_t, c_uint]
    lib.H5Tget_member_offset.restype = c_size_t
    lib.H5Tget_member_type.argtypes = [hid_t, c_uint]
    lib.H5Tget_member_type.restype = hid_t
    lib.H5Tget_super.argtypes = [hid_t]
    lib.H5Tget_super.restype = hid_t
    lib.H5Tclose.argtypes = [hid_t]
    lib.H5Tclose.restype = herr_t

    lib.H5Aget_num_attrs.argtypes = [hid_t]
    lib.H5Aget_num_attrs.restype = c_int
    lib.H5Aopen_idx.argtypes = [hid_t, c_uint]
    lib.H5Aopen_idx.restype = hid_t
    lib.H5Aopen.argtypes = [hid_t, c_char_p, hid_t]
    lib.H5Aopen.restype = hid_t
    lib.H5Aget_name.argtypes = [hid_t, c_size_t, c_char_p]
    lib.H5Aget_name.restype = ssize_t
    lib.H5Aget_space.argtypes = [hid_t]
    lib.H5Aget_space.restype = hid_t
    lib.H5Aget_type.argtypes = [hid_t]
    lib.H5Aget_type.restype = hid_t
    lib.H5Aread.argtypes = [hid_t, hid_t, c_void_p]
    lib.H5Aread.restype = herr_t
    lib.H5Aclose.argtypes = [hid_t]
    lib.H5Aclose.restype = herr_t

    # Silence internal HDF5 stderr diagnostics so MCP stdio never gets corrupted.
    lib.H5Eset_auto2(0, None, None)
    _H5_LIB = lib
    return lib


def get_hdf5_version() -> dict[str, Any]:
    with _H5_LOCK:
        lib = _load_hdf5_dll()
        maj, min_, rel = c_uint(), c_uint(), c_uint()
        rc = lib.H5get_libversion(byref(maj), byref(min_), byref(rel))
        return {
            "dll_path": str(get_hdf5_dll_path()),
            "version": f"{maj.value}.{min_.value}.{rel.value}" if rc >= 0 else None,
            "available": rc >= 0,
        }


def _decode_bytes(raw: bytes) -> str:
    if b"\x00" in raw:
        raw = raw.split(b"\x00", 1)[0]
    return raw.decode("utf-8", errors="replace").strip()


def _numpy_dtype_for_h5type(lib: ctypes.CDLL, tp: int) -> tuple[np.dtype | None, int, bool]:
    """Return (numpy dtype, h5 class, is_vlen_str) for primitive native type `tp`."""
    tcls = lib.H5Tget_class(tp)
    sz = lib.H5Tget_size(tp)
    if tcls == H5T_INTEGER:
        signed = lib.H5Tget_sign(tp) != H5T_SGN_NONE
        prefix = "i" if signed else "u"
        if sz in (1, 2, 4, 8):
            return np.dtype(f"{prefix}{sz}"), tcls, False
    elif tcls == H5T_FLOAT:
        if sz == 4:
            return np.dtype("<f4"), tcls, False
        if sz == 8:
            return np.dtype("<f8"), tcls, False
    elif tcls == H5T_STRING:
        vlen = lib.H5Tis_variable_str(tp) > 0
        return None, tcls, vlen
    elif tcls == H5T_ENUM:
        if sz in (1, 2, 4, 8):
            return np.dtype(f"i{sz}"), tcls, False
    return None, tcls, False


class RasHdf5File:
    """Context-managed HDF5 reader/updater backed by reconstructed hdf5.dll."""

    def __init__(self, path: Path | str, readonly: bool = True) -> None:
        self.path = Path(path)
        self.readonly = readonly
        self.lib = _load_hdf5_dll()
        self.fid = -1

    def __enter__(self) -> "RasHdf5File":
        _H5_LOCK.acquire()
        try:
            flags = H5F_ACC_RDONLY if self.readonly else H5F_ACC_RDWR
            self.fid = self.lib.H5Fopen(str(self.path).encode("utf-8"), flags, H5P_DEFAULT)
            if self.fid < 0:
                raise OSError(f"Unable to open HDF5 file: {self.path}")
            return self
        except Exception:
            _H5_LOCK.release()
            raise

    def __exit__(self, exc_type, exc, tb) -> None:
        try:
            if self.fid >= 0:
                if not self.readonly:
                    self.lib.H5Fflush(self.fid, 0)
                self.lib.H5Fclose(self.fid)
                self.fid = -1
        finally:
            _H5_LOCK.release()

    def exists(self, obj_path: str) -> bool:
        parts = [p for p in obj_path.split("/") if p]
        if not parts:
            return True
        cur = ""
        for p in parts:
            cur = f"{cur}/{p}"
            if self.lib.H5Lexists(self.fid, cur.encode("utf-8"), H5P_DEFAULT) <= 0:
                return False
        return True

    def list_children(self, group_path: str = "/") -> list[tuple[str, str]]:
        """Return [(name, 'group'|'dataset'|'other'), ...] directly under `group_path`."""
        if not self.exists(group_path):
            return []
        clean = group_path.strip("/")
        gid = self.fid if not clean else self.lib.H5Gopen2(self.fid, clean.encode("utf-8"), H5P_DEFAULT)
        if gid < 0:
            return []
        items: list[tuple[str, str]] = []
        try:
            n = hsize_t()
            if self.lib.H5Gget_num_objs(gid, byref(n)) < 0:
                return items
            for i in range(n.value):
                buf = create_string_buffer(512)
                self.lib.H5Gget_objname_by_idx(gid, i, buf, 512)
                name = buf.value.decode("utf-8", errors="replace")
                otyp = self.lib.H5Gget_objtype_by_idx(gid, i)
                kind = "group" if otyp == 0 else ("dataset" if otyp == 1 else "other")
                items.append((name, kind))
        finally:
            if clean:
                self.lib.H5Gclose(gid)
        return items

    def read_attrs(self, obj_path: str) -> dict[str, Any]:
        """Read all HDF5 attributes on a group or dataset."""
        if not self.exists(obj_path):
            return {}
        target = "/" if not obj_path.strip("/") else obj_path.strip("/")
        oid = self.lib.H5Oopen(self.fid, target.encode("utf-8"), H5P_DEFAULT)
        if oid < 0:
            return {}
        attrs: dict[str, Any] = {}
        try:
            na = self.lib.H5Aget_num_attrs(oid)
            for idx in range(max(0, na)):
                aid = self.lib.H5Aopen_idx(oid, idx)
                if aid < 0:
                    continue
                try:
                    nbuf = create_string_buffer(256)
                    self.lib.H5Aget_name(aid, 256, nbuf)
                    aname = nbuf.value.decode("utf-8", errors="replace")
                    attrs[aname] = self._read_attr_handle(aid)
                finally:
                    self.lib.H5Aclose(aid)
        finally:
            self.lib.H5Oclose(oid)
        return attrs

    def _read_attr_handle(self, aid: int) -> Any:
        sp = self.lib.H5Aget_space(aid)
        tp = self.lib.H5Aget_type(aid)
        ntp = self.lib.H5Tget_native_type(tp, H5T_DIR_ASCEND)
        try:
            styp = self.lib.H5Sget_simple_extent_type(sp)
            if styp == H5S_SCALAR:
                shape: tuple[int, ...] = ()
                total = 1
            else:
                nd = self.lib.H5Sget_simple_extent_ndims(sp)
                dims = (hsize_t * max(1, nd))()
                if nd > 0:
                    self.lib.H5Sget_simple_extent_dims(sp, dims, None)
                shape = tuple(int(dims[i]) for i in range(nd))
                total = int(np.prod(shape)) if shape else 1

            if total == 0:
                return []

            dtype, tcls, vlen = _numpy_dtype_for_h5type(self.lib, ntp)
            sz = self.lib.H5Tget_size(ntp)
            if tcls == H5T_STRING:
                if vlen:
                    ptrs = (c_void_p * total)()
                    if self.lib.H5Aread(aid, ntp, ptrs) < 0:
                        return None
                    vals = []
                    for i in range(total):
                        p = ptrs[i]
                        vals.append(_decode_bytes(ctypes.string_at(p)) if p else "")
                    self.lib.H5Dvlen_reclaim(ntp, sp, H5P_DEFAULT, ptrs)
                else:
                    raw = create_string_buffer(total * max(1, sz))
                    if self.lib.H5Aread(aid, ntp, raw) < 0:
                        return None
                    b = raw.raw
                    vals = [_decode_bytes(b[i * sz : (i + 1) * sz]) for i in range(total)]
                return vals[0] if shape == () else vals

            if dtype is not None:
                arr = np.empty(shape if shape else (1,), dtype=dtype)
                if self.lib.H5Aread(aid, ntp, arr.ctypes.data_as(c_void_p)) < 0:
                    return None
                if shape == ():
                    return arr.flat[0].item()
                return arr.tolist()

            if tcls == H5T_ARRAY:
                super_tp = self.lib.H5Tget_super(ntp)
                try:
                    sdtype, _, _ = _numpy_dtype_for_h5type(self.lib, super_tp)
                    ssz = self.lib.H5Tget_size(super_tp)
                    if sdtype is not None and ssz > 0:
                        count = (sz // ssz) * total
                        arr = np.empty(count, dtype=sdtype)
                        if self.lib.H5Aread(aid, ntp, arr.ctypes.data_as(c_void_p)) >= 0:
                            return arr.tolist()
                finally:
                    self.lib.H5Tclose(super_tp)
            return None
        finally:
            self.lib.H5Tclose(ntp)
            self.lib.H5Tclose(tp)
            self.lib.H5Sclose(sp)

    def dataset_shape(self, ds_path: str) -> tuple[int, ...] | None:
        if not self.exists(ds_path):
            return None
        did = self.lib.H5Dopen2(self.fid, ds_path.strip("/").encode("utf-8"), H5P_DEFAULT)
        if did < 0:
            return None
        sp = self.lib.H5Dget_space(did)
        try:
            nd = self.lib.H5Sget_simple_extent_ndims(sp)
            dims = (hsize_t * max(1, nd))()
            if nd > 0:
                self.lib.H5Sget_simple_extent_dims(sp, dims, None)
            return tuple(int(dims[i]) for i in range(nd))
        finally:
            self.lib.H5Sclose(sp)
            self.lib.H5Dclose(did)

    def read_column(self, ds_path: str, column: int) -> np.ndarray | None:
        """Read one numeric time series without materializing the entire mesh."""
        shape = self.dataset_shape(ds_path)
        if not shape or len(shape) != 2 or not 0 <= column < shape[1] or not shape[0]:
            return None
        lib = self.lib
        did = lib.H5Dopen2(self.fid, ds_path.strip("/").encode("utf-8"), H5P_DEFAULT)
        if did < 0:
            return None
        space = lib.H5Dget_space(did)
        tp = lib.H5Dget_type(did)
        native = lib.H5Tget_native_type(tp, H5T_DIR_ASCEND)
        count = (hsize_t * 2)(shape[0], 1)
        memory = lib.H5Screate_simple(1, count, None)
        try:
            if min(space, tp, native, memory) < 0:
                return None
            dtype, kind, _ = _numpy_dtype_for_h5type(lib, native)
            if dtype is None or kind not in (H5T_INTEGER, H5T_FLOAT) or dtype.itemsize != lib.H5Tget_size(native):
                return None
            start = (hsize_t * 2)(0, column)
            if lib.H5Sselect_hyperslab(space, 0, start, None, count, None) < 0:
                return None
            result = np.empty(shape[0], dtype=dtype)
            if lib.H5Dread(did, native, memory, space, H5P_DEFAULT, result.ctypes.data_as(c_void_p)) < 0:
                return None
            return result
        finally:
            if memory >= 0:
                lib.H5Sclose(memory)
            if native >= 0:
                lib.H5Tclose(native)
            if tp >= 0:
                lib.H5Tclose(tp)
            if space >= 0:
                lib.H5Sclose(space)
            lib.H5Dclose(did)

    def read_array(self, ds_path: str) -> np.ndarray | list[Any] | None:
        """Read numeric array as `np.ndarray` or string dataset as Python list."""
        if not self.exists(ds_path):
            return None
        did = self.lib.H5Dopen2(self.fid, ds_path.strip("/").encode("utf-8"), H5P_DEFAULT)
        if did < 0:
            return None
        sp = self.lib.H5Dget_space(did)
        tp = self.lib.H5Dget_type(did)
        ntp = self.lib.H5Tget_native_type(tp, H5T_DIR_ASCEND)
        try:
            styp = self.lib.H5Sget_simple_extent_type(sp)
            if styp == H5S_SCALAR:
                shape: tuple[int, ...] = ()
                total = 1
            else:
                nd = self.lib.H5Sget_simple_extent_ndims(sp)
                dims = (hsize_t * max(1, nd))()
                if nd > 0:
                    self.lib.H5Sget_simple_extent_dims(sp, dims, None)
                shape = tuple(int(dims[i]) for i in range(nd))
                total = int(np.prod(shape)) if shape else 0

            dtype, tcls, vlen = _numpy_dtype_for_h5type(self.lib, ntp)
            sz = self.lib.H5Tget_size(ntp)

            if total == 0:
                return np.empty(shape, dtype=dtype or object)

            if tcls == H5T_STRING:
                if vlen:
                    ptrs = (c_void_p * total)()
                    if self.lib.H5Dread(did, ntp, H5S_ALL, H5S_ALL, H5P_DEFAULT, ptrs) < 0:
                        return None
                    vals = [
                        _decode_bytes(ctypes.string_at(ptrs[i])) if ptrs[i] else ""
                        for i in range(total)
                    ]
                    self.lib.H5Dvlen_reclaim(ntp, sp, H5P_DEFAULT, ptrs)
                else:
                    raw = create_string_buffer(total * max(1, sz))
                    if self.lib.H5Dread(did, ntp, H5S_ALL, H5S_ALL, H5P_DEFAULT, raw) < 0:
                        return None
                    b = raw.raw
                    vals = [_decode_bytes(b[i * sz : (i + 1) * sz]) for i in range(total)]
                if len(shape) == 2 and shape[1] > 1:
                    r, c = shape
                    return [vals[i * c : (i + 1) * c] for i in range(r)]
                return vals

            if dtype is None:
                return None

            arr = np.empty(shape if shape else (1,), dtype=dtype)
            if self.lib.H5Dread(did, ntp, H5S_ALL, H5S_ALL, H5P_DEFAULT, arr.ctypes.data_as(c_void_p)) < 0:
                return None
            return arr
        finally:
            self.lib.H5Tclose(ntp)
            self.lib.H5Tclose(tp)
            self.lib.H5Sclose(sp)
            self.lib.H5Dclose(did)

    def read_compound(self, ds_path: str, max_rows: int | None = None) -> list[dict[str, Any]]:
        """Read a 1D HDF5 compound table dataset into a list of dicts."""
        if not self.exists(ds_path):
            return []
        did = self.lib.H5Dopen2(self.fid, ds_path.strip("/").encode("utf-8"), H5P_DEFAULT)
        if did < 0:
            return []
        sp = self.lib.H5Dget_space(did)
        tp = self.lib.H5Dget_type(did)
        ntp = self.lib.H5Tget_native_type(tp, H5T_DIR_ASCEND)
        try:
            if self.lib.H5Tget_class(ntp) != H5T_COMPOUND:
                return []
            nd = self.lib.H5Sget_simple_extent_ndims(sp)
            if nd <= 0:
                return []
            dims = (hsize_t * nd)()
            self.lib.H5Sget_simple_extent_dims(sp, dims, None)
            total = int(np.prod([int(dims[i]) for i in range(nd)]))
            if total <= 0:
                return []

            row_size = self.lib.H5Tget_size(ntp)
            buf = (c_ubyte * (total * row_size))()
            if self.lib.H5Dread(did, ntp, H5S_ALL, H5S_ALL, H5P_DEFAULT, buf) < 0:
                return []
            raw = bytes(buf)

            nmembers = self.lib.H5Tget_nmembers(ntp)
            fields = []
            has_vlen = False
            for mi in range(nmembers):
                ptr = self.lib.H5Tget_member_name(ntp, mi)
                mname = ctypes.string_at(ptr).decode("utf-8", errors="replace") if ptr else f"col_{mi}"
                if ptr:
                    self.lib.H5free_memory(ptr)
                moff = self.lib.H5Tget_member_offset(ntp, mi)
                mt = self.lib.H5Tget_member_type(ntp, mi)
                mcls = self.lib.H5Tget_class(mt)
                msz = self.lib.H5Tget_size(mt)
                msgn = self.lib.H5Tget_sign(mt) if mcls == H5T_INTEGER else 1
                mvlen = self.lib.H5Tis_variable_str(mt) > 0 if mcls == H5T_STRING else False
                if mvlen:
                    has_vlen = True
                self.lib.H5Tclose(mt)
                fields.append((mname, moff, mcls, msz, msgn, mvlen))

            limit = min(total, max_rows) if max_rows is not None else total
            rows: list[dict[str, Any]] = []
            for r in range(limit):
                base = r * row_size
                rec: dict[str, Any] = {}
                for mname, moff, mcls, msz, msgn, mvlen in fields:
                    sl = raw[base + moff : base + moff + msz]
                    if mcls == H5T_STRING:
                        if mvlen and msz == 8:
                            addr = struct.unpack("<Q", sl)[0]
                            rec[mname] = _decode_bytes(ctypes.string_at(addr)) if addr else ""
                        else:
                            rec[mname] = _decode_bytes(sl)
                    elif mcls == H5T_FLOAT:
                        if msz == 4:
                            rec[mname] = struct.unpack("<f", sl)[0]
                        elif msz == 8:
                            rec[mname] = struct.unpack("<d", sl)[0]
                        else:
                            rec[mname] = None
                    elif mcls in (H5T_INTEGER, H5T_ENUM):
                        signed = msgn != H5T_SGN_NONE and mcls == H5T_INTEGER
                        fmt = {1: "b", 2: "h", 4: "i", 8: "q"}.get(msz)
                        if fmt:
                            if not signed:
                                fmt = fmt.upper()
                            rec[mname] = struct.unpack(f"<{fmt}", sl)[0]
                        else:
                            rec[mname] = None
                    else:
                        rec[mname] = None
                rows.append(rec)

            if has_vlen:
                self.lib.H5Dvlen_reclaim(ntp, sp, H5P_DEFAULT, buf)
            return rows
        finally:
            self.lib.H5Tclose(ntp)
            self.lib.H5Tclose(tp)
            self.lib.H5Sclose(sp)
            self.lib.H5Dclose(did)

    def overwrite_array(self, ds_path: str, arr: np.ndarray) -> bool:
        """Overwrite an existing dataset in-place when opened with readonly=False."""
        if self.readonly:
            raise PermissionError("HDF5 file opened read-only")
        if not self.exists(ds_path):
            return False
        did = self.lib.H5Dopen2(self.fid, ds_path.strip("/").encode("utf-8"), H5P_DEFAULT)
        if did < 0:
            return False
        sp = self.lib.H5Dget_space(did)
        tp = self.lib.H5Dget_type(did)
        ntp = self.lib.H5Tget_native_type(tp, H5T_DIR_ASCEND)
        try:
            nd = self.lib.H5Sget_simple_extent_ndims(sp)
            dims = (hsize_t * max(1, nd))()
            if nd > 0:
                self.lib.H5Sget_simple_extent_dims(sp, dims, None)
            expected_shape = tuple(int(dims[i]) for i in range(nd))
            dtype, _, _ = _numpy_dtype_for_h5type(self.lib, ntp)
            if dtype is None or arr.shape != expected_shape:
                return False
            c_arr = np.ascontiguousarray(arr, dtype=dtype)
            rc = self.lib.H5Dwrite(did, ntp, H5S_ALL, H5S_ALL, H5P_DEFAULT, c_arr.ctypes.data_as(c_void_p))
            return rc >= 0
        finally:
            self.lib.H5Tclose(ntp)
            self.lib.H5Tclose(tp)
            self.lib.H5Sclose(sp)
            self.lib.H5Dclose(did)
