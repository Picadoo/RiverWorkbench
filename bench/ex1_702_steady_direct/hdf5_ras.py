"""Lightweight ctypes wrapper for HEC-RAS 7.0.2 bundled x64 hdf5.dll (HDF5 1.10 ABI)."""
from __future__ import annotations

import ctypes
import os
from pathlib import Path
import shutil
import numpy as np

ROOT = Path(__file__).resolve().parents[2]
RAS_X64_DIR = ROOT / "dist_reconstructed" / "HEC-RAS" / "7.0.2" / "x64"
HDF5_DLL_PATH = RAS_X64_DIR / "hdf5.dll"

H5F_ACC_RDONLY = 0x0000
H5F_ACC_RDWR = 0x0001
H5P_DEFAULT = 0
H5S_ALL = 0
H5_INDEX_NAME = 0
H5_ITER_NATIVE = 0

H5T_INTEGER = 0
H5T_FLOAT = 1
H5T_STRING = 3
H5T_COMPOUND = 6

hid_t = ctypes.c_int64
herr_t = ctypes.c_int
htri_t = ctypes.c_int

_H5L_ITER_CB = ctypes.CFUNCTYPE(herr_t, hid_t, ctypes.c_char_p, ctypes.c_void_p, ctypes.c_void_p)


def _load_hdf5():
    with os.add_dll_directory(str(RAS_X64_DIR)):
        dll = ctypes.CDLL(str(HDF5_DLL_PATH))

    dll.H5open.argtypes = []
    dll.H5open.restype = herr_t
    if dll.H5open() < 0:
        raise RuntimeError("H5open failed")

    dll.H5Fopen.argtypes = [ctypes.c_char_p, ctypes.c_uint, hid_t]
    dll.H5Fopen.restype = hid_t
    dll.H5Fclose.argtypes = [hid_t]
    dll.H5Fclose.restype = herr_t

    dll.H5Lexists.argtypes = [hid_t, ctypes.c_char_p, hid_t]
    dll.H5Lexists.restype = htri_t
    dll.H5Lvisit.argtypes = [hid_t, ctypes.c_int, ctypes.c_int, _H5L_ITER_CB, ctypes.c_void_p]
    dll.H5Lvisit.restype = herr_t

    dll.H5Gcreate2.argtypes = [hid_t, ctypes.c_char_p, hid_t, hid_t, hid_t]
    dll.H5Gcreate2.restype = hid_t
    dll.H5Gopen2.argtypes = [hid_t, ctypes.c_char_p, hid_t]
    dll.H5Gopen2.restype = hid_t
    dll.H5Gclose.argtypes = [hid_t]
    dll.H5Gclose.restype = herr_t

    dll.H5Dopen2.argtypes = [hid_t, ctypes.c_char_p, hid_t]
    dll.H5Dopen2.restype = hid_t
    dll.H5Dget_space.argtypes = [hid_t]
    dll.H5Dget_space.restype = hid_t
    dll.H5Dget_type.argtypes = [hid_t]
    dll.H5Dget_type.restype = hid_t
    dll.H5Dread.argtypes = [hid_t, hid_t, hid_t, hid_t, hid_t, ctypes.c_void_p]
    dll.H5Dread.restype = herr_t
    dll.H5Dclose.argtypes = [hid_t]
    dll.H5Dclose.restype = herr_t

    dll.H5Oopen.argtypes = [hid_t, ctypes.c_char_p, hid_t]
    dll.H5Oopen.restype = hid_t
    dll.H5Oclose.argtypes = [hid_t]
    dll.H5Oclose.restype = herr_t

    dll.H5Sget_simple_extent_ndims.argtypes = [hid_t]
    dll.H5Sget_simple_extent_ndims.restype = ctypes.c_int
    dll.H5Sget_simple_extent_dims.argtypes = [
        hid_t,
        ctypes.POINTER(ctypes.c_uint64),
        ctypes.POINTER(ctypes.c_uint64),
    ]
    dll.H5Sget_simple_extent_dims.restype = ctypes.c_int
    dll.H5Sget_simple_extent_npoints.argtypes = [hid_t]
    dll.H5Sget_simple_extent_npoints.restype = ctypes.c_int64
    dll.H5Sclose.argtypes = [hid_t]
    dll.H5Sclose.restype = herr_t

    dll.H5Aopen.argtypes = [hid_t, ctypes.c_char_p, hid_t]
    dll.H5Aopen.restype = hid_t
    dll.H5Aexists.argtypes = [hid_t, ctypes.c_char_p]
    dll.H5Aexists.restype = htri_t
    dll.H5Aget_type.argtypes = [hid_t]
    dll.H5Aget_type.restype = hid_t
    dll.H5Aget_space.argtypes = [hid_t]
    dll.H5Aget_space.restype = hid_t
    dll.H5Aread.argtypes = [hid_t, hid_t, ctypes.c_void_p]
    dll.H5Aread.restype = herr_t
    dll.H5Aclose.argtypes = [hid_t]
    dll.H5Aclose.restype = herr_t

    dll.H5Tget_size.argtypes = [hid_t]
    dll.H5Tget_size.restype = ctypes.c_size_t
    dll.H5Tget_class.argtypes = [hid_t]
    dll.H5Tget_class.restype = ctypes.c_int
    dll.H5Tis_variable_str.argtypes = [hid_t]
    dll.H5Tis_variable_str.restype = htri_t
    dll.H5Tget_nmembers.argtypes = [hid_t]
    dll.H5Tget_nmembers.restype = ctypes.c_int
    dll.H5Tget_member_name.argtypes = [hid_t, ctypes.c_uint]
    dll.H5Tget_member_name.restype = ctypes.c_void_p
    dll.H5Tget_member_offset.argtypes = [hid_t, ctypes.c_uint]
    dll.H5Tget_member_offset.restype = ctypes.c_size_t
    dll.H5Tget_member_type.argtypes = [hid_t, ctypes.c_uint]
    dll.H5Tget_member_type.restype = hid_t
    dll.H5Tclose.argtypes = [hid_t]
    dll.H5Tclose.restype = herr_t

    if hasattr(dll, "H5free_memory"):
        dll.H5free_memory.argtypes = [ctypes.c_void_p]
        dll.H5free_memory.restype = herr_t
    dll.H5Dvlen_reclaim.argtypes = [hid_t, hid_t, hid_t, ctypes.c_void_p]
    dll.H5Dvlen_reclaim.restype = herr_t
    return dll


def _h5_free(ptr: int) -> None:
    if ptr and hasattr(H5, "H5free_memory"):
        H5.H5free_memory(ptr)


H5 = _load_hdf5()


def _ensure_group(fid: int, rel_path: str) -> None:
    cur = ""
    for part in rel_path.strip("/").split("/"):
        cur = f"{cur}/{part}" if cur else part
        ex = H5.H5Lexists(fid, cur.encode("utf-8"), H5P_DEFAULT)
        if ex < 0:
            raise RuntimeError(f"H5Lexists failed for {cur}")
        if ex == 0:
            gid = H5.H5Gcreate2(fid, cur.encode("utf-8"), H5P_DEFAULT, H5P_DEFAULT, H5P_DEFAULT)
            if gid < 0:
                raise RuntimeError(f"H5Gcreate2 failed for {cur}")
            H5.H5Gclose(gid)


def prepare_steady_tmp_hdf(geom_hdf_src: Path, tmp_hdf_dst: Path) -> None:
    """Copy geometry HDF and add empty /Plan Data groups expected by RasSteady.exe."""
    shutil.copyfile(geom_hdf_src, tmp_hdf_dst)
    os.chmod(tmp_hdf_dst, 0o666)
    fid = H5.H5Fopen(str(tmp_hdf_dst).encode("utf-8"), H5F_ACC_RDWR, H5P_DEFAULT)
    if fid < 0:
        raise RuntimeError(f"H5Fopen RDWR failed for {tmp_hdf_dst}")
    try:
        _ensure_group(fid, "Plan Data")
        _ensure_group(fid, "Plan Data/Plan Parameters")
        _ensure_group(fid, "Plan Data/Plan Information")
    finally:
        H5.H5Fclose(fid)


def list_hdf_paths(hdf_path: Path) -> list[str]:
    fid = H5.H5Fopen(str(hdf_path).encode("utf-8"), H5F_ACC_RDONLY, H5P_DEFAULT)
    if fid < 0:
        raise RuntimeError(f"H5Fopen RDONLY failed for {hdf_path}")
    paths: list[str] = []

    @_H5L_ITER_CB
    def _cb(_loc, name, _info, _op):
        if name:
            paths.append(name.decode("utf-8", errors="replace"))
        return 0

    try:
        if H5.H5Lvisit(fid, H5_INDEX_NAME, H5_ITER_NATIVE, _cb, None) < 0:
            raise RuntimeError(f"H5Lvisit failed for {hdf_path}")
    finally:
        H5.H5Fclose(fid)
    return paths


def read_attr_string(hdf_path: Path, obj_path: str, attr_name: str) -> str:
    fid = H5.H5Fopen(str(hdf_path).encode("utf-8"), H5F_ACC_RDONLY, H5P_DEFAULT)
    if fid < 0:
        raise RuntimeError(f"H5Fopen RDONLY failed for {hdf_path}")
    oid = -1
    aid = -1
    tid = -1
    sid = -1
    try:
        clean_obj = obj_path.strip("/") or "."
        oid = H5.H5Oopen(fid, clean_obj.encode("utf-8"), H5P_DEFAULT)
        if oid < 0:
            raise RuntimeError(f"H5Oopen failed for {obj_path}")
        if H5.H5Aexists(oid, attr_name.encode("utf-8")) <= 0:
            raise KeyError(f"Attribute {attr_name!r} not found on {obj_path}")
        aid = H5.H5Aopen(oid, attr_name.encode("utf-8"), H5P_DEFAULT)
        tid = H5.H5Aget_type(aid)
        sid = H5.H5Aget_space(aid)
        npts = max(1, H5.H5Sget_simple_extent_npoints(sid))
        is_vlen = H5.H5Tis_variable_str(tid)
        if is_vlen > 0:
            arr = (ctypes.c_char_p * npts)()
            if H5.H5Aread(aid, tid, arr) < 0:
                raise RuntimeError("H5Aread vlen string failed")
            val = arr[0].decode("utf-8", errors="replace") if arr[0] else ""
            # Free vlen buffer elements if allocated by HDF5
            for i in range(npts):
                ptr = ctypes.cast(arr[i], ctypes.c_void_p).value
                if ptr:
                    _h5_free(ptr)
            return val
        size = H5.H5Tget_size(tid)
        buf = (ctypes.c_ubyte * (size * npts))()
        if H5.H5Aread(aid, tid, buf) < 0:
            raise RuntimeError("H5Aread fixed string failed")
        return bytes(buf[:size]).split(b"\x00", 1)[0].decode("utf-8", errors="replace").strip()
    finally:
        if sid >= 0:
            H5.H5Sclose(sid)
        if tid >= 0:
            H5.H5Tclose(tid)
        if aid >= 0:
            H5.H5Aclose(aid)
        if oid >= 0:
            H5.H5Oclose(oid)
        H5.H5Fclose(fid)


def _dset_dims_and_type(did: int) -> tuple[tuple[int, ...], int, int, int]:
    sid = H5.H5Dget_space(did)
    tid = H5.H5Dget_type(did)
    ndims = H5.H5Sget_simple_extent_ndims(sid)
    dims_arr = (ctypes.c_uint64 * max(1, ndims))()
    max_arr = (ctypes.c_uint64 * max(1, ndims))()
    if ndims > 0:
        H5.H5Sget_simple_extent_dims(sid, dims_arr, max_arr)
        shape = tuple(int(dims_arr[i]) for i in range(ndims))
    else:
        shape = ()
    H5.H5Sclose(sid)
    tclass = H5.H5Tget_class(tid)
    tsize = H5.H5Tget_size(tid)
    return shape, tid, tclass, int(tsize)


def read_numeric_dataset(hdf_path: Path, dset_path: str) -> np.ndarray:
    fid = H5.H5Fopen(str(hdf_path).encode("utf-8"), H5F_ACC_RDONLY, H5P_DEFAULT)
    if fid < 0:
        raise RuntimeError(f"H5Fopen RDONLY failed for {hdf_path}")
    did = -1
    tid = -1
    try:
        did = H5.H5Dopen2(fid, dset_path.strip("/").encode("utf-8"), H5P_DEFAULT)
        if did < 0:
            raise RuntimeError(f"H5Dopen2 failed for {dset_path}")
        shape, tid, tclass, tsize = _dset_dims_and_type(did)
        npts = int(np.prod(shape)) if shape else 1
        raw = (ctypes.c_ubyte * (npts * tsize))()
        if H5.H5Dread(did, tid, H5S_ALL, H5S_ALL, H5P_DEFAULT, raw) < 0:
            raise RuntimeError(f"H5Dread failed for {dset_path}")
        if tclass == H5T_FLOAT and tsize == 4:
            dt = np.float32
        elif tclass == H5T_FLOAT and tsize == 8:
            dt = np.float64
        elif tclass == H5T_INTEGER and tsize == 4:
            dt = np.int32
        else:
            raise TypeError(f"Unsupported numeric type class={tclass} size={tsize} for {dset_path}")
        return np.frombuffer(bytes(raw), dtype=dt).reshape(shape).copy()
    finally:
        if tid >= 0:
            H5.H5Tclose(tid)
        if did >= 0:
            H5.H5Dclose(did)
        H5.H5Fclose(fid)


def read_string_dataset(hdf_path: Path, dset_path: str) -> list[str]:
    fid = H5.H5Fopen(str(hdf_path).encode("utf-8"), H5F_ACC_RDONLY, H5P_DEFAULT)
    if fid < 0:
        raise RuntimeError(f"H5Fopen RDONLY failed for {hdf_path}")
    did = -1
    tid = -1
    try:
        did = H5.H5Dopen2(fid, dset_path.strip("/").encode("utf-8"), H5P_DEFAULT)
        if did < 0:
            raise RuntimeError(f"H5Dopen2 failed for {dset_path}")
        shape, tid, tclass, tsize = _dset_dims_and_type(did)
        if tclass != H5T_STRING:
            raise TypeError(f"Dataset {dset_path} is not H5T_STRING (class={tclass})")
        npts = int(np.prod(shape)) if shape else 1
        if H5.H5Tis_variable_str(tid) > 0:
            arr = (ctypes.c_char_p * npts)()
            if H5.H5Dread(did, tid, H5S_ALL, H5S_ALL, H5P_DEFAULT, arr) < 0:
                raise RuntimeError(f"H5Dread vlen string failed for {dset_path}")
            out = []
            for i in range(npts):
                out.append(arr[i].decode("utf-8", errors="replace").strip() if arr[i] else "")
                ptr = ctypes.cast(arr[i], ctypes.c_void_p).value
                if ptr:
                    _h5_free(ptr)
            return out
        raw = (ctypes.c_ubyte * (npts * tsize))()
        if H5.H5Dread(did, tid, H5S_ALL, H5S_ALL, H5P_DEFAULT, raw) < 0:
            raise RuntimeError(f"H5Dread fixed string failed for {dset_path}")
        b = bytes(raw)
        return [
            b[i * tsize : (i + 1) * tsize].split(b"\x00", 1)[0].decode("utf-8", errors="replace").strip()
            for i in range(npts)
        ]
    finally:
        if tid >= 0:
            H5.H5Tclose(tid)
        if did >= 0:
            H5.H5Dclose(did)
        H5.H5Fclose(fid)


def read_xs_attributes(hdf_path: Path, dset_path: str = "Geometry/Cross Sections/Attributes") -> list[dict[str, object]]:
    fid = H5.H5Fopen(str(hdf_path).encode("utf-8"), H5F_ACC_RDONLY, H5P_DEFAULT)
    if fid < 0:
        raise RuntimeError(f"H5Fopen RDONLY failed for {hdf_path}")
    did = -1
    tid = -1
    try:
        did = H5.H5Dopen2(fid, dset_path.strip("/").encode("utf-8"), H5P_DEFAULT)
        if did < 0:
            raise RuntimeError(f"H5Dopen2 failed for {dset_path}")
        shape, tid, tclass, tsize = _dset_dims_and_type(did)
        if tclass != H5T_COMPOUND:
            raise TypeError(f"Expected compound dataset for {dset_path}")
        nrows = int(np.prod(shape)) if shape else 1
        raw = (ctypes.c_ubyte * (nrows * tsize))()
        if H5.H5Dread(did, tid, H5S_ALL, H5S_ALL, H5P_DEFAULT, raw) < 0:
            raise RuntimeError(f"H5Dread failed for {dset_path}")
        buf = bytes(raw)

        nmembers = H5.H5Tget_nmembers(tid)
        fields = []
        for idx in range(nmembers):
            name_ptr = H5.H5Tget_member_name(tid, idx)
            name = ctypes.cast(name_ptr, ctypes.c_char_p).value.decode("utf-8", errors="replace")
            _h5_free(name_ptr)
            offset = H5.H5Tget_member_offset(tid, idx)
            mtid = H5.H5Tget_member_type(tid, idx)
            mclass = H5.H5Tget_class(mtid)
            msize = H5.H5Tget_size(mtid)
            H5.H5Tclose(mtid)
            fields.append((name, int(offset), int(mclass), int(msize)))

        records: list[dict[str, object]] = []
        for r in range(nrows):
            base = r * tsize
            rec: dict[str, object] = {}
            for name, offset, mclass, msize in fields:
                chunk = buf[base + offset : base + offset + msize]
                if mclass == H5T_STRING:
                    rec[name] = chunk.split(b"\x00", 1)[0].decode("utf-8", errors="replace").strip()
                elif mclass == H5T_FLOAT and msize == 4:
                    rec[name] = float(np.frombuffer(chunk, dtype=np.float32)[0])
                elif mclass == H5T_FLOAT and msize == 8:
                    rec[name] = float(np.frombuffer(chunk, dtype=np.float64)[0])
                elif mclass == H5T_INTEGER and msize == 4:
                    rec[name] = int(np.frombuffer(chunk, dtype=np.int32)[0])
                elif mclass == H5T_INTEGER and msize == 1:
                    rec[name] = int(chunk[0])
                else:
                    rec[name] = chunk.hex()
            records.append(rec)
        return records
    finally:
        if tid >= 0:
            H5.H5Tclose(tid)
        if did >= 0:
            H5.H5Dclose(did)
        H5.H5Fclose(fid)
