#define _CRT_SECURE_NO_WARNINGS
#include <windows.h>
#include <stdint.h>
#include <stddef.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <math.h>

typedef int32_t  hid_t;
typedef int      herr_t;
typedef int      htri_t;
typedef uint64_t hsize_t;

#define H5F_ACC_RDONLY   0x0000u
#define H5F_ACC_RDWR     0x0001u
#define H5P_DEFAULT      ((hid_t)0)
#define H5S_ALL          ((hid_t)0)
#define H5S_SCALAR       0
#define H5T_COMPOUND     6
#define H5T_STR_NULLTERM 0
#define H5T_STR_NULLPAD  1
#define H5T_STR_SPACEPAD 2

typedef herr_t  (*pfn_H5open)(void);
typedef herr_t  (*pfn_H5Eset_auto2)(hid_t, void*, void*);
typedef hid_t   (*pfn_H5Fopen)(const char*, unsigned, hid_t);
typedef herr_t  (*pfn_H5Fclose)(hid_t);
typedef herr_t  (*pfn_H5Fflush)(hid_t, int);
typedef htri_t  (*pfn_H5Lexists)(hid_t, const char*, hid_t);
typedef herr_t  (*pfn_H5Ldelete)(hid_t, const char*, hid_t);
typedef hid_t   (*pfn_H5Gopen2)(hid_t, const char*, hid_t);
typedef hid_t   (*pfn_H5Gcreate2)(hid_t, const char*, hid_t, hid_t, hid_t);
typedef herr_t  (*pfn_H5Gclose)(hid_t);
typedef herr_t  (*pfn_H5Gget_num_objs)(hid_t, hsize_t*);
typedef int64_t (*pfn_H5Gget_objname_by_idx)(hid_t, hsize_t, char*, size_t);
typedef int     (*pfn_H5Gget_objtype_by_idx)(hid_t, hsize_t);
typedef hid_t   (*pfn_H5Dopen2)(hid_t, const char*, hid_t);
typedef hid_t   (*pfn_H5Dcreate2)(hid_t, const char*, hid_t, hid_t, hid_t, hid_t, hid_t);
typedef herr_t  (*pfn_H5Dread)(hid_t, hid_t, hid_t, hid_t, hid_t, void*);
typedef herr_t  (*pfn_H5Dwrite)(hid_t, hid_t, hid_t, hid_t, hid_t, const void*);
typedef herr_t  (*pfn_H5Dclose)(hid_t);
typedef hid_t   (*pfn_H5Dget_space)(hid_t);
typedef hid_t   (*pfn_H5Dget_type)(hid_t);
typedef hid_t   (*pfn_H5Oopen)(hid_t, const char*, hid_t);
typedef herr_t  (*pfn_H5Oclose)(hid_t);
typedef htri_t  (*pfn_H5Aexists)(hid_t, const char*);
typedef herr_t  (*pfn_H5Adelete)(hid_t, const char*);
typedef hid_t   (*pfn_H5Aopen)(hid_t, const char*, hid_t);
typedef hid_t   (*pfn_H5Acreate2)(hid_t, const char*, hid_t, hid_t, hid_t, hid_t);
typedef herr_t  (*pfn_H5Aread)(hid_t, hid_t, void*);
typedef herr_t  (*pfn_H5Awrite)(hid_t, hid_t, const void*);
typedef herr_t  (*pfn_H5Aclose)(hid_t);
typedef hid_t   (*pfn_H5Aget_type)(hid_t);
typedef hid_t   (*pfn_H5Aget_space)(hid_t);
typedef hid_t   (*pfn_H5Screate)(int);
typedef hid_t   (*pfn_H5Screate_simple)(int, const hsize_t*, const hsize_t*);
typedef herr_t  (*pfn_H5Sclose)(hid_t);
typedef int     (*pfn_H5Sget_simple_extent_ndims)(hid_t);
typedef int     (*pfn_H5Sget_simple_extent_dims)(hid_t, hsize_t*, hsize_t*);
typedef hid_t   (*pfn_H5Tcreate)(int, size_t);
typedef hid_t   (*pfn_H5Tcopy)(hid_t);
typedef herr_t  (*pfn_H5Tclose)(hid_t);
typedef herr_t  (*pfn_H5Tset_size)(hid_t, size_t);
typedef herr_t  (*pfn_H5Tset_strpad)(hid_t, int);
typedef herr_t  (*pfn_H5Tinsert)(hid_t, const char*, size_t, hid_t);
typedef size_t  (*pfn_H5Tget_size)(hid_t);
typedef int     (*pfn_H5Tget_member_index)(hid_t, const char*);
typedef size_t  (*pfn_H5Tget_member_offset)(hid_t, unsigned);
typedef hid_t   (*pfn_H5Tget_member_type)(hid_t, unsigned);
typedef int     (*pfn_H5Tget_class)(hid_t);
typedef hid_t   (*pfn_H5Pcreate)(hid_t);
typedef herr_t  (*pfn_H5Pclose)(hid_t);
typedef herr_t  (*pfn_H5Pset_chunk)(hid_t, int, const hsize_t*);
typedef herr_t  (*pfn_H5Pset_deflate)(hid_t, unsigned);

static struct {
    HMODULE dll;
    int init;
    pfn_H5open H5open;
    pfn_H5Eset_auto2 H5Eset_auto2;
    pfn_H5Fopen H5Fopen;
    pfn_H5Fclose H5Fclose;
    pfn_H5Fflush H5Fflush;
    pfn_H5Lexists H5Lexists;
    pfn_H5Ldelete H5Ldelete;
    pfn_H5Gopen2 H5Gopen2;
    pfn_H5Gcreate2 H5Gcreate2;
    pfn_H5Gclose H5Gclose;
    pfn_H5Gget_num_objs H5Gget_num_objs;
    pfn_H5Gget_objname_by_idx H5Gget_objname_by_idx;
    pfn_H5Gget_objtype_by_idx H5Gget_objtype_by_idx;
    pfn_H5Dopen2 H5Dopen2;
    pfn_H5Dcreate2 H5Dcreate2;
    pfn_H5Dread H5Dread;
    pfn_H5Dwrite H5Dwrite;
    pfn_H5Dclose H5Dclose;
    pfn_H5Dget_space H5Dget_space;
    pfn_H5Dget_type H5Dget_type;
    pfn_H5Oopen H5Oopen;
    pfn_H5Oclose H5Oclose;
    pfn_H5Aexists H5Aexists;
    pfn_H5Adelete H5Adelete;
    pfn_H5Aopen H5Aopen;
    pfn_H5Acreate2 H5Acreate2;
    pfn_H5Aread H5Aread;
    pfn_H5Awrite H5Awrite;
    pfn_H5Aclose H5Aclose;
    pfn_H5Aget_type H5Aget_type;
    pfn_H5Aget_space H5Aget_space;
    pfn_H5Screate H5Screate;
    pfn_H5Screate_simple H5Screate_simple;
    pfn_H5Sclose H5Sclose;
    pfn_H5Sget_simple_extent_ndims H5Sget_simple_extent_ndims;
    pfn_H5Sget_simple_extent_dims H5Sget_simple_extent_dims;
    pfn_H5Tcreate H5Tcreate;
    pfn_H5Tcopy H5Tcopy;
    pfn_H5Tclose H5Tclose;
    pfn_H5Tset_size H5Tset_size;
    pfn_H5Tset_strpad H5Tset_strpad;
    pfn_H5Tinsert H5Tinsert;
    pfn_H5Tget_size H5Tget_size;
    pfn_H5Tget_member_index H5Tget_member_index;
    pfn_H5Tget_member_offset H5Tget_member_offset;
    pfn_H5Tget_member_type H5Tget_member_type;
    pfn_H5Tget_class H5Tget_class;
    pfn_H5Pcreate H5Pcreate;
    pfn_H5Pclose H5Pclose;
    pfn_H5Pset_chunk H5Pset_chunk;
    pfn_H5Pset_deflate H5Pset_deflate;
    hid_t T_NATIVE_INT32;
    hid_t T_NATIVE_FLOAT;
    hid_t T_NATIVE_DOUBLE;
    hid_t T_C_S1;
    hid_t P_DATASET_CREATE;
} g_h5;

static hid_t load_tid(HMODULE m, const char *sym) {
    hid_t *p = (hid_t*)GetProcAddress(m, sym);
    return p ? *p : -1;
}

static int ensure_h5(void) {
    if (g_h5.init) return g_h5.dll ? 0 : -1;
    g_h5.init = 1;

    /* Reuse already-loaded hdf5.dll first so IAT-linked helpers (e.g. sed_hdf5_ext.c)
       and dynamically-loaded unsteady_hdf5.c share the exact same HDF5 handle table. */
    g_h5.dll = GetModuleHandleA("hdf5.dll");
    if (!g_h5.dll) {
        char exe_dir[MAX_PATH] = {0};
        DWORD n = GetModuleFileNameA(NULL, exe_dir, MAX_PATH);
        if (n > 0 && n < MAX_PATH) {
            char *sl = strrchr(exe_dir, '\\');
            if (sl) {
                *sl = '\0';
                char cand[MAX_PATH];
                snprintf(cand, sizeof(cand), "%s\\hdf5.dll", exe_dir);
                g_h5.dll = LoadLibraryExA(cand, NULL, LOAD_WITH_ALTERED_SEARCH_PATH);
            }
        }
    }
    if (!g_h5.dll) {
        const char *env_dll = getenv("RAS_HDF5_DLL");
        if (env_dll && env_dll[0]) {
            g_h5.dll = LoadLibraryExA(env_dll, NULL, LOAD_WITH_ALTERED_SEARCH_PATH);
        }
    }
    if (!g_h5.dll) return -1;

#define SYM(name) g_h5.name = (pfn_##name)GetProcAddress(g_h5.dll, #name); if (!g_h5.name) return -1
    SYM(H5open); SYM(H5Eset_auto2); SYM(H5Fopen); SYM(H5Fclose); SYM(H5Fflush);
    SYM(H5Lexists); SYM(H5Ldelete); SYM(H5Gopen2); SYM(H5Gcreate2); SYM(H5Gclose);
    SYM(H5Gget_num_objs); SYM(H5Gget_objname_by_idx); SYM(H5Gget_objtype_by_idx);
    SYM(H5Dopen2); SYM(H5Dcreate2); SYM(H5Dread); SYM(H5Dwrite); SYM(H5Dclose);
    SYM(H5Dget_space); SYM(H5Dget_type); SYM(H5Oopen); SYM(H5Oclose);
    SYM(H5Aexists); SYM(H5Adelete); SYM(H5Aopen); SYM(H5Acreate2); SYM(H5Aread);
    SYM(H5Awrite); SYM(H5Aclose); SYM(H5Aget_type); SYM(H5Aget_space);
    SYM(H5Screate); SYM(H5Screate_simple); SYM(H5Sclose);
    SYM(H5Sget_simple_extent_ndims); SYM(H5Sget_simple_extent_dims);
    SYM(H5Tcreate); SYM(H5Tcopy); SYM(H5Tclose); SYM(H5Tset_size); SYM(H5Tset_strpad);
    SYM(H5Tinsert); SYM(H5Tget_size); SYM(H5Tget_member_index); SYM(H5Tget_member_offset);
    SYM(H5Tget_member_type); SYM(H5Tget_class);
    SYM(H5Pcreate); SYM(H5Pclose); SYM(H5Pset_chunk); SYM(H5Pset_deflate);
#undef SYM

    g_h5.H5open();
    g_h5.H5Eset_auto2(0, NULL, NULL);
    g_h5.T_NATIVE_INT32  = load_tid(g_h5.dll, "H5T_NATIVE_INT32_g");
    g_h5.T_NATIVE_FLOAT  = load_tid(g_h5.dll, "H5T_NATIVE_FLOAT_g");
    g_h5.T_NATIVE_DOUBLE = load_tid(g_h5.dll, "H5T_NATIVE_DOUBLE_g");
    g_h5.T_C_S1          = load_tid(g_h5.dll, "H5T_C_S1_g");
    g_h5.P_DATASET_CREATE = load_tid(g_h5.dll, "H5P_CLS_DATASET_CREATE_ID_g");
    return 0;
}

static void trim_right_copy(char *dst, size_t cap, const char *src, size_t n) {
    size_t k = (n < cap - 1) ? n : (cap - 1);
    memcpy(dst, src, k);
    dst[k] = '\0';
    for (size_t i = 0; i < k; ++i) {
        if (dst[i] == '\0') { k = i; break; }
    }
    while (k > 0 && (dst[k - 1] == ' ' || dst[k - 1] == '\t' || dst[k - 1] == '\r' || dst[k - 1] == '\n')) {
        dst[--k] = '\0';
    }
}

static void cstr_to_fort(const char *s, char *out, int32_t out_len) {
    if (!out || out_len <= 0) return;
    memset(out, ' ', (size_t)out_len);
    if (!s) return;
    size_t n = strlen(s);
    if (n > (size_t)out_len) n = (size_t)out_len;
    memcpy(out, s, n);
}

static void fort_to_cstr(const char *in, int32_t in_len, char *out, size_t cap) {
    if (!out || cap == 0) return;
    if (!in || in_len <= 0) { out[0] = '\0'; return; }
    trim_right_copy(out, cap, in, (size_t)in_len);
}

static int path_exists(hid_t fid, const char *path) {
    char buf[512];
    char cur[512] = "";
    snprintf(buf, sizeof(buf), "%s", path);
    char *p = buf;
    while (*p == '/') p++;
    char *tok = strtok(p, "/");
    while (tok) {
        if (cur[0]) strncat(cur, "/", sizeof(cur) - strlen(cur) - 1);
        strncat(cur, tok, sizeof(cur) - strlen(cur) - 1);
        if (g_h5.H5Lexists(fid, cur, H5P_DEFAULT) <= 0) return 0;
        tok = strtok(NULL, "/");
    }
    return 1;
}

static int ensure_group(hid_t fid, const char *path) {
    char buf[512];
    char cur[512] = "";
    snprintf(buf, sizeof(buf), "%s", path);
    char *p = buf;
    while (*p == '/') p++;
    char *tok = strtok(p, "/");
    while (tok) {
        if (cur[0]) strncat(cur, "/", sizeof(cur) - strlen(cur) - 1);
        strncat(cur, tok, sizeof(cur) - strlen(cur) - 1);
        if (g_h5.H5Lexists(fid, cur, H5P_DEFAULT) <= 0) {
            hid_t g = g_h5.H5Gcreate2(fid, cur, H5P_DEFAULT, H5P_DEFAULT, H5P_DEFAULT);
            if (g < 0) return -1;
            g_h5.H5Gclose(g);
        }
        tok = strtok(NULL, "/");
    }
    return 0;
}

/* ---- File Open / Close / Flush ---- */

int32_t un_h5_open(const char *path, int32_t path_len, int32_t rw) {
    if (ensure_h5() != 0) return -1;
    char cpath[512];
    fort_to_cstr(path, path_len, cpath, sizeof(cpath));
    hid_t fid = g_h5.H5Fopen(cpath, rw ? H5F_ACC_RDWR : H5F_ACC_RDONLY, H5P_DEFAULT);
    return (int32_t)fid;
}

void un_h5_close(int32_t fid) {
    if (fid >= 0 && g_h5.H5Fclose) {
        g_h5.H5Fflush(fid, 0);
        g_h5.H5Fclose(fid);
    }
}

int32_t un_h5_exists(int32_t fid, const char *path, int32_t path_len) {
    if (fid < 0) return 0;
    char cpath[512];
    fort_to_cstr(path, path_len, cpath, sizeof(cpath));
    return path_exists(fid, cpath) ? 1 : 0;
}

/* ---- Attribute Readers ---- */

static size_t attr_npoints(hid_t aid) {
    hid_t sid = g_h5.H5Aget_space(aid);
    if (sid < 0) return 1;
    int nd = g_h5.H5Sget_simple_extent_ndims(sid);
    size_t npts = 1;
    if (nd > 0 && nd <= 4) {
        hsize_t dims[4] = {1, 1, 1, 1};
        if (g_h5.H5Sget_simple_extent_dims(sid, dims, NULL) >= 0) {
            for (int i = 0; i < nd; ++i) npts *= (size_t)(dims[i] > 0 ? dims[i] : 1);
        }
    }
    g_h5.H5Sclose(sid);
    return npts > 0 ? npts : 1;
}

int32_t un_h5_read_attr_str_at(int32_t fid, const char *obj_path, int32_t obj_len,
                               const char *attr_name, int32_t attr_len,
                               char *out_str, int32_t out_len, int32_t index) {
    cstr_to_fort("", out_str, out_len);
    if (fid < 0) return -1;
    char cobj[512], cattr[128];
    fort_to_cstr(obj_path, obj_len, cobj, sizeof(cobj));
    fort_to_cstr(attr_name, attr_len, cattr, sizeof(cattr));
    if (!path_exists(fid, cobj)) return -1;
    hid_t oid = g_h5.H5Oopen(fid, cobj, H5P_DEFAULT);
    if (oid < 0) return -1;
    if (g_h5.H5Aexists(oid, cattr) <= 0) { g_h5.H5Oclose(oid); return -1; }
    hid_t aid = g_h5.H5Aopen(oid, cattr, H5P_DEFAULT);
    hid_t tid = g_h5.H5Aget_type(aid);
    int cls = g_h5.H5Tget_class(tid);
    size_t sz = g_h5.H5Tget_size(tid);
    size_t npts = attr_npoints(aid);
    herr_t hr = -1;
    char *buf = NULL;
    if (cls == 3 && sz > 0 && (size_t)index < npts && npts <= (SIZE_MAX - 4) / sz) {
        buf = (char*)calloc(npts * sz + 4, 1);
        if (buf) hr = g_h5.H5Aread(aid, tid, buf);
    }
    g_h5.H5Tclose(tid); g_h5.H5Aclose(aid); g_h5.H5Oclose(oid);
    if (hr >= 0 && buf) {
        char tmp[512];
        trim_right_copy(tmp, sizeof(tmp), buf + (size_t)index * sz, sz);
        cstr_to_fort(tmp, out_str, out_len);
    }
    free(buf);
    return hr >= 0 ? 0 : -1;
}

int32_t un_h5_read_attr_str(int32_t fid, const char *obj_path, int32_t obj_len,
                            const char *attr_name, int32_t attr_len,
                            char *out_str, int32_t out_len) {
    return un_h5_read_attr_str_at(fid, obj_path, obj_len, attr_name, attr_len, out_str, out_len, 0);
}

int32_t un_h5_read_attr_i32(int32_t fid, const char *obj_path, int32_t obj_len,
                            const char *attr_name, int32_t attr_len, int32_t *val) {
    if (fid < 0) return -1;
    char cobj[512], cattr[128];
    fort_to_cstr(obj_path, obj_len, cobj, sizeof(cobj));
    fort_to_cstr(attr_name, attr_len, cattr, sizeof(cattr));
    if (!path_exists(fid, cobj)) return -1;
    hid_t oid = g_h5.H5Oopen(fid, cobj, H5P_DEFAULT);
    if (oid < 0) return -1;
    if (g_h5.H5Aexists(oid, cattr) <= 0) { g_h5.H5Oclose(oid); return -1; }
    hid_t aid = g_h5.H5Aopen(oid, cattr, H5P_DEFAULT);
    size_t npts = attr_npoints(aid);
    int32_t *buf = (int32_t*)calloc(npts, sizeof(int32_t));
    herr_t hr = buf ? g_h5.H5Aread(aid, g_h5.T_NATIVE_INT32, buf) : -1;
    g_h5.H5Aclose(aid); g_h5.H5Oclose(oid);
    if (hr >= 0 && buf) *val = buf[0];
    free(buf);
    return hr >= 0 ? 0 : -1;
}

int32_t un_h5_read_attr_f64_at(int32_t fid, const char *obj_path, int32_t obj_len,
                               const char *attr_name, int32_t attr_len, double *val, int32_t index) {
    if (fid < 0) return -1;
    char cobj[512], cattr[128];
    fort_to_cstr(obj_path, obj_len, cobj, sizeof(cobj));
    fort_to_cstr(attr_name, attr_len, cattr, sizeof(cattr));
    if (!path_exists(fid, cobj)) return -1;
    hid_t oid = g_h5.H5Oopen(fid, cobj, H5P_DEFAULT);
    if (oid < 0) return -1;
    if (g_h5.H5Aexists(oid, cattr) <= 0) { g_h5.H5Oclose(oid); return -1; }
    hid_t aid = g_h5.H5Aopen(oid, cattr, H5P_DEFAULT);
    size_t npts = attr_npoints(aid);
    double *buf = (size_t)index < npts ? (double*)calloc(npts, sizeof(double)) : NULL;
    herr_t hr = buf ? g_h5.H5Aread(aid, g_h5.T_NATIVE_DOUBLE, buf) : -1;
    g_h5.H5Aclose(aid); g_h5.H5Oclose(oid);
    if (hr >= 0 && buf) *val = buf[index];
    free(buf);
    return hr >= 0 ? 0 : -1;
}

int32_t un_h5_read_attr_f64(int32_t fid, const char *obj_path, int32_t obj_len,
                            const char *attr_name, int32_t attr_len, double *val) {
    return un_h5_read_attr_f64_at(fid, obj_path, obj_len, attr_name, attr_len, val, 0);
}

/* ---- Generic Dataset Shape / Typed Readers ---- */

int32_t un_h5_ds_dims(int32_t fid, const char *ds_path, int32_t ds_len,
                      int32_t *ndims, int32_t *d0, int32_t *d1) {
    *ndims = 0; *d0 = 0; *d1 = 0;
    if (fid < 0) return -1;
    char cds[512];
    fort_to_cstr(ds_path, ds_len, cds, sizeof(cds));
    if (!path_exists(fid, cds)) return -1;
    hid_t did = g_h5.H5Dopen2(fid, cds, H5P_DEFAULT);
    if (did < 0) return -1;
    hid_t sid = g_h5.H5Dget_space(did);
    int nd = g_h5.H5Sget_simple_extent_ndims(sid);
    hsize_t dims[4] = {0, 0, 0, 0};
    if (nd > 0 && nd <= 4) g_h5.H5Sget_simple_extent_dims(sid, dims, NULL);
    g_h5.H5Sclose(sid); g_h5.H5Dclose(did);
    *ndims = (int32_t)nd;
    if (nd >= 1) *d0 = (int32_t)dims[0];
    if (nd >= 2) *d1 = (int32_t)dims[1];
    return 0;
}

int32_t un_h5_read_i32(int32_t fid, const char *ds_path, int32_t ds_len, int32_t *buf, int32_t max_n) {
    if (fid < 0) return -1;
    char cds[512];
    fort_to_cstr(ds_path, ds_len, cds, sizeof(cds));
    if (!path_exists(fid, cds)) return -1;
    hid_t did = g_h5.H5Dopen2(fid, cds, H5P_DEFAULT);
    if (did < 0) return -1;
    hid_t sid = g_h5.H5Dget_space(did);
    int nd = g_h5.H5Sget_simple_extent_ndims(sid);
    hsize_t dims[4] = {1, 1, 1, 1};
    if (nd > 0 && nd <= 4) g_h5.H5Sget_simple_extent_dims(sid, dims, NULL);
    size_t tot = 1;
    for (int i = 0; i < nd; ++i) tot *= (size_t)dims[i];
    if ((size_t)max_n < tot) { g_h5.H5Sclose(sid); g_h5.H5Dclose(did); return -2; }
    herr_t hr = g_h5.H5Dread(did, g_h5.T_NATIVE_INT32, H5S_ALL, H5S_ALL, H5P_DEFAULT, buf);
    g_h5.H5Sclose(sid); g_h5.H5Dclose(did);
    return hr >= 0 ? (int32_t)tot : -1;
}

int32_t un_h5_read_f32(int32_t fid, const char *ds_path, int32_t ds_len, float *buf, int32_t max_n) {
    if (fid < 0) return -1;
    char cds[512];
    fort_to_cstr(ds_path, ds_len, cds, sizeof(cds));
    if (!path_exists(fid, cds)) return -1;
    hid_t did = g_h5.H5Dopen2(fid, cds, H5P_DEFAULT);
    if (did < 0) return -1;
    hid_t sid = g_h5.H5Dget_space(did);
    int nd = g_h5.H5Sget_simple_extent_ndims(sid);
    hsize_t dims[4] = {1, 1, 1, 1};
    if (nd > 0 && nd <= 4) g_h5.H5Sget_simple_extent_dims(sid, dims, NULL);
    size_t tot = 1;
    for (int i = 0; i < nd; ++i) tot *= (size_t)dims[i];
    if ((size_t)max_n < tot) { g_h5.H5Sclose(sid); g_h5.H5Dclose(did); return -2; }
    herr_t hr = g_h5.H5Dread(did, g_h5.T_NATIVE_FLOAT, H5S_ALL, H5S_ALL, H5P_DEFAULT, buf);
    g_h5.H5Sclose(sid); g_h5.H5Dclose(did);
    return hr >= 0 ? (int32_t)tot : -1;
}

int32_t un_h5_read_f64(int32_t fid, const char *ds_path, int32_t ds_len, double *buf, int32_t max_n) {
    if (fid < 0) return -1;
    char cds[512];
    fort_to_cstr(ds_path, ds_len, cds, sizeof(cds));
    if (!path_exists(fid, cds)) return -1;
    hid_t did = g_h5.H5Dopen2(fid, cds, H5P_DEFAULT);
    if (did < 0) return -1;
    hid_t sid = g_h5.H5Dget_space(did);
    int nd = g_h5.H5Sget_simple_extent_ndims(sid);
    hsize_t dims[4] = {1, 1, 1, 1};
    if (nd > 0 && nd <= 4) g_h5.H5Sget_simple_extent_dims(sid, dims, NULL);
    size_t tot = 1;
    for (int i = 0; i < nd; ++i) tot *= (size_t)dims[i];
    if ((size_t)max_n < tot) { g_h5.H5Sclose(sid); g_h5.H5Dclose(did); return -2; }
    herr_t hr = g_h5.H5Dread(did, g_h5.T_NATIVE_DOUBLE, H5S_ALL, H5S_ALL, H5P_DEFAULT, buf);
    g_h5.H5Sclose(sid); g_h5.H5Dclose(did);
    return hr >= 0 ? (int32_t)tot : -1;
}

/* ---- Specialized Compound Geometry Readers ---- */

int32_t un_h5_read_xs_attrs(int32_t fid, int32_t nxs,
                              char *river_arr, char *reach_arr, char *rs_arr, char *name_arr,
                              float *len_lob, float *len_ch, float *len_rob,
                              float *contr, float *expan) {
    if (fid < 0 || nxs <= 0) return -1;
    hid_t did = g_h5.H5Dopen2(fid, "Geometry/Cross Sections/Attributes", H5P_DEFAULT);
    if (did < 0) return -1;
    hid_t tid = g_h5.H5Dget_type(did);
    size_t rsz = g_h5.H5Tget_size(tid);
    uint8_t *raw = (uint8_t*)calloc((size_t)nxs, rsz);
    herr_t hr = g_h5.H5Dread(did, tid, H5S_ALL, H5S_ALL, H5P_DEFAULT, raw);
    if (hr < 0) { free(raw); g_h5.H5Tclose(tid); g_h5.H5Dclose(did); return -1; }

    int idx_riv = g_h5.H5Tget_member_index(tid, "River");
    int idx_rch = g_h5.H5Tget_member_index(tid, "Reach");
    int idx_rs  = g_h5.H5Tget_member_index(tid, "RS");
    int idx_nm  = g_h5.H5Tget_member_index(tid, "Name");
    int idx_ll  = g_h5.H5Tget_member_index(tid, "Len Left");
    int idx_lc  = g_h5.H5Tget_member_index(tid, "Len Channel");
    int idx_lr  = g_h5.H5Tget_member_index(tid, "Len Right");
    int idx_ct  = g_h5.H5Tget_member_index(tid, "Contr");
    int idx_ex  = g_h5.H5Tget_member_index(tid, "Expan");

    size_t o_riv = idx_riv >= 0 ? g_h5.H5Tget_member_offset(tid, (unsigned)idx_riv) : 0;
    size_t o_rch = idx_rch >= 0 ? g_h5.H5Tget_member_offset(tid, (unsigned)idx_rch) : 0;
    size_t o_rs  = idx_rs  >= 0 ? g_h5.H5Tget_member_offset(tid, (unsigned)idx_rs)  : 0;
    size_t o_nm  = idx_nm  >= 0 ? g_h5.H5Tget_member_offset(tid, (unsigned)idx_nm)  : 0;
    size_t o_ll  = idx_ll  >= 0 ? g_h5.H5Tget_member_offset(tid, (unsigned)idx_ll)  : 0;
    size_t o_lc  = idx_lc  >= 0 ? g_h5.H5Tget_member_offset(tid, (unsigned)idx_lc)  : 0;
    size_t o_lr  = idx_lr  >= 0 ? g_h5.H5Tget_member_offset(tid, (unsigned)idx_lr)  : 0;
    size_t o_ct  = idx_ct  >= 0 ? g_h5.H5Tget_member_offset(tid, (unsigned)idx_ct)  : 0;
    size_t o_ex  = idx_ex  >= 0 ? g_h5.H5Tget_member_offset(tid, (unsigned)idx_ex)  : 0;

    char tmp[64];
    for (int32_t i = 0; i < nxs; ++i) {
        const uint8_t *row = raw + (size_t)i * rsz;
        if (idx_riv >= 0) { trim_right_copy(tmp, sizeof(tmp), (const char*)(row + o_riv), 16); cstr_to_fort(tmp, river_arr + i*16, 16); }
        else cstr_to_fort("", river_arr + i*16, 16);
        if (idx_rch >= 0) { trim_right_copy(tmp, sizeof(tmp), (const char*)(row + o_rch), 16); cstr_to_fort(tmp, reach_arr + i*16, 16); }
        else cstr_to_fort("", reach_arr + i*16, 16);
        if (idx_rs  >= 0) { trim_right_copy(tmp, sizeof(tmp), (const char*)(row + o_rs),  8);  cstr_to_fort(tmp, rs_arr + i*8, 8); }
        else cstr_to_fort("", rs_arr + i*8, 8);
        if (idx_nm  >= 0) { trim_right_copy(tmp, sizeof(tmp), (const char*)(row + o_nm),  16); cstr_to_fort(tmp, name_arr + i*16, 16); }
        else cstr_to_fort("", name_arr + i*16, 16);

        if (idx_ll >= 0) memcpy(&len_lob[i], row + o_ll, 4); else len_lob[i] = 0.0f;
        if (idx_lc >= 0) memcpy(&len_ch[i],  row + o_lc, 4); else len_ch[i]  = 0.0f;
        if (idx_lr >= 0) memcpy(&len_rob[i], row + o_lr, 4); else len_rob[i] = 0.0f;
        if (idx_ct >= 0) memcpy(&contr[i],   row + o_ct, 4); else contr[i]   = 0.1f;
        if (idx_ex >= 0) memcpy(&expan[i],   row + o_ex, 4); else expan[i]   = 0.3f;
    }
    free(raw); g_h5.H5Tclose(tid); g_h5.H5Dclose(did);
    return 0;
}

int32_t un_h5_read_sa_attrs(int32_t fid, int32_t nsa,
                              char *names, char *modes, float *avg_area, float *min_elev) {
    if (fid < 0 || nsa <= 0) return -1;
    hid_t did = g_h5.H5Dopen2(fid, "Geometry/Storage Areas/Attributes", H5P_DEFAULT);
    if (did < 0) return -1;
    hid_t tid = g_h5.H5Dget_type(did);
    size_t rsz = g_h5.H5Tget_size(tid);
    uint8_t *raw = (uint8_t*)calloc((size_t)nsa, rsz);
    herr_t hr = g_h5.H5Dread(did, tid, H5S_ALL, H5S_ALL, H5P_DEFAULT, raw);
    if (hr < 0) { free(raw); g_h5.H5Tclose(tid); g_h5.H5Dclose(did); return -1; }
    int i_nm = g_h5.H5Tget_member_index(tid, "Name");
    int i_md = g_h5.H5Tget_member_index(tid, "Mode");
    int i_ar = g_h5.H5Tget_member_index(tid, "Avg Area");
    if (i_ar < 0) i_ar = g_h5.H5Tget_member_index(tid, "Area");
    int i_me = g_h5.H5Tget_member_index(tid, "Min Elev");
    size_t o_nm = i_nm>=0 ? g_h5.H5Tget_member_offset(tid,(unsigned)i_nm) : 0;
    size_t o_md = i_md>=0 ? g_h5.H5Tget_member_offset(tid,(unsigned)i_md) : 0;
    size_t o_ar = i_ar>=0 ? g_h5.H5Tget_member_offset(tid,(unsigned)i_ar) : 0;
    size_t o_me = i_me>=0 ? g_h5.H5Tget_member_offset(tid,(unsigned)i_me) : 0;
    if (i_nm < 0 || i_md < 0 || o_nm + 16 > rsz || o_md + 16 > rsz ||
        (i_ar >= 0 && o_ar + sizeof(float) > rsz) || (i_me >= 0 && o_me + sizeof(float) > rsz)) {
        free(raw);
        g_h5.H5Tclose(tid);
        g_h5.H5Dclose(did);
        return -1;
    }
    char tmp[32];
    for (int32_t i = 0; i < nsa; ++i) {
        const uint8_t *row = raw + (size_t)i * rsz;
        if (i_nm >= 0) { trim_right_copy(tmp, sizeof(tmp), (const char*)(row + o_nm), 16); cstr_to_fort(tmp, names + i*16, 16); }
        if (i_md >= 0) { trim_right_copy(tmp, sizeof(tmp), (const char*)(row + o_md), 16); cstr_to_fort(tmp, modes + i*16, 16); }
        if (i_ar >= 0) memcpy(&avg_area[i], row + o_ar, 4); else avg_area[i] = 0.0f;
        if (i_me >= 0) memcpy(&min_elev[i], row + o_me, 4); else min_elev[i] = 0.0f;
    }
    free(raw); g_h5.H5Tclose(tid); g_h5.H5Dclose(did);
    return 0;
}

int32_t un_h5_read_struct_attrs(int32_t fid, int32_t nst,
                                  char *stype, char *river, char *reach, char *rs,
                                  char *us_type, char *us_sa, char *ds_type, char *ds_sa,
                                  float *weir_coef, float *weir_min_el, float *weir_width) {
    if (fid < 0 || nst <= 0) return -1;
    hid_t did = g_h5.H5Dopen2(fid, "Geometry/Structures/Attributes", H5P_DEFAULT);
    if (did < 0) return -1;
    hid_t tid = g_h5.H5Dget_type(did);
    size_t rsz = g_h5.H5Tget_size(tid);
    uint8_t *raw = (uint8_t*)calloc((size_t)nst, rsz);
    herr_t hr = g_h5.H5Dread(did, tid, H5S_ALL, H5S_ALL, H5P_DEFAULT, raw);
    if (hr < 0) { free(raw); g_h5.H5Tclose(tid); g_h5.H5Dclose(did); return -1; }
    int i_tp = g_h5.H5Tget_member_index(tid, "Type");
    int i_rv = g_h5.H5Tget_member_index(tid, "River");
    int i_rc = g_h5.H5Tget_member_index(tid, "Reach");
    int i_rs = g_h5.H5Tget_member_index(tid, "RS");
    int i_ut = g_h5.H5Tget_member_index(tid, "US Type");
    int i_us = g_h5.H5Tget_member_index(tid, "US SA/2D");
    int i_dt = g_h5.H5Tget_member_index(tid, "DS Type");
    int i_ds = g_h5.H5Tget_member_index(tid, "DS SA/2D");
    int i_wc = g_h5.H5Tget_member_index(tid, "Weir Coef");
    int i_wm = g_h5.H5Tget_member_index(tid, "Weir Min Elevation");
    int i_ww = g_h5.H5Tget_member_index(tid, "Weir Width");
    size_t o_tp = i_tp>=0 ? g_h5.H5Tget_member_offset(tid,(unsigned)i_tp) : 0;
    size_t o_rv = i_rv>=0 ? g_h5.H5Tget_member_offset(tid,(unsigned)i_rv) : 0;
    size_t o_rc = i_rc>=0 ? g_h5.H5Tget_member_offset(tid,(unsigned)i_rc) : 0;
    size_t o_rs = i_rs>=0 ? g_h5.H5Tget_member_offset(tid,(unsigned)i_rs) : 0;
    size_t o_ut = i_ut>=0 ? g_h5.H5Tget_member_offset(tid,(unsigned)i_ut) : 0;
    size_t o_us = i_us>=0 ? g_h5.H5Tget_member_offset(tid,(unsigned)i_us) : 0;
    size_t o_dt = i_dt>=0 ? g_h5.H5Tget_member_offset(tid,(unsigned)i_dt) : 0;
    size_t o_ds = i_ds>=0 ? g_h5.H5Tget_member_offset(tid,(unsigned)i_ds) : 0;
    size_t o_wc = i_wc>=0 ? g_h5.H5Tget_member_offset(tid,(unsigned)i_wc) : 0;
    size_t o_wm = i_wm>=0 ? g_h5.H5Tget_member_offset(tid,(unsigned)i_wm) : 0;
    size_t o_ww = i_ww>=0 ? g_h5.H5Tget_member_offset(tid,(unsigned)i_ww) : 0;
    char tmp[32];
    for (int32_t i = 0; i < nst; ++i) {
        const uint8_t *row = raw + (size_t)i * rsz;
        if (i_tp>=0) { trim_right_copy(tmp, sizeof(tmp), (const char*)(row+o_tp), 16); cstr_to_fort(tmp, stype+i*16, 16); }
        if (i_rv>=0) { trim_right_copy(tmp, sizeof(tmp), (const char*)(row+o_rv), 16); cstr_to_fort(tmp, river+i*16, 16); }
        if (i_rc>=0) { trim_right_copy(tmp, sizeof(tmp), (const char*)(row+o_rc), 16); cstr_to_fort(tmp, reach+i*16, 16); }
        if (i_rs>=0) { trim_right_copy(tmp, sizeof(tmp), (const char*)(row+o_rs), 8);  cstr_to_fort(tmp, rs+i*8, 8); }
        if (i_ut>=0) { trim_right_copy(tmp, sizeof(tmp), (const char*)(row+o_ut), 16); cstr_to_fort(tmp, us_type+i*16, 16); }
        if (i_us>=0) { trim_right_copy(tmp, sizeof(tmp), (const char*)(row+o_us), 16); cstr_to_fort(tmp, us_sa+i*16, 16); }
        if (i_dt>=0) { trim_right_copy(tmp, sizeof(tmp), (const char*)(row+o_dt), 16); cstr_to_fort(tmp, ds_type+i*16, 16); }
        if (i_ds>=0) { trim_right_copy(tmp, sizeof(tmp), (const char*)(row+o_ds), 16); cstr_to_fort(tmp, ds_sa+i*16, 16); }
        if (i_wc>=0) memcpy(&weir_coef[i], row+o_wc, 4); else weir_coef[i] = 2.6f;
        if (i_wm>=0) memcpy(&weir_min_el[i], row+o_wm, 4); else weir_min_el[i] = 0.0f;
        if (i_ww>=0) memcpy(&weir_width[i], row+o_ww, 4); else weir_width[i] = 10.0f;
    }
    free(raw); g_h5.H5Tclose(tid); g_h5.H5Dclose(did);
    return 0;
}

int32_t un_h5_read_2d_area_attrs(int32_t fid, int32_t n2d, char *names, float *mann, int32_t *cell_cnt) {
    if (fid < 0 || n2d <= 0) return -1;
    hid_t did = g_h5.H5Dopen2(fid, "Geometry/2D Flow Areas/Attributes", H5P_DEFAULT);
    if (did < 0) return -1;
    hid_t tid = g_h5.H5Dget_type(did);
    size_t rsz = g_h5.H5Tget_size(tid);
    uint8_t *raw = (uint8_t*)calloc((size_t)n2d, rsz);
    herr_t hr = g_h5.H5Dread(did, tid, H5S_ALL, H5S_ALL, H5P_DEFAULT, raw);
    if (hr < 0) { free(raw); g_h5.H5Tclose(tid); g_h5.H5Dclose(did); return -1; }
    int i_nm = g_h5.H5Tget_member_index(tid, "Name");
    int i_mn = g_h5.H5Tget_member_index(tid, "Mann");
    int i_cc = g_h5.H5Tget_member_index(tid, "Cell Count");
    size_t o_nm = i_nm>=0 ? g_h5.H5Tget_member_offset(tid,(unsigned)i_nm) : 0;
    size_t o_mn = i_mn>=0 ? g_h5.H5Tget_member_offset(tid,(unsigned)i_mn) : 0;
    size_t o_cc = i_cc>=0 ? g_h5.H5Tget_member_offset(tid,(unsigned)i_cc) : 0;
    char tmp[32];
    for (int32_t i = 0; i < n2d; ++i) {
        const uint8_t *row = raw + (size_t)i * rsz;
        if (i_nm>=0) { trim_right_copy(tmp, sizeof(tmp), (const char*)(row+o_nm), 16); cstr_to_fort(tmp, names+i*16, 16); }
        if (i_mn>=0) memcpy(&mann[i], row+o_mn, 4); else mann[i] = 0.03f;
        if (i_cc>=0) memcpy(&cell_cnt[i], row+o_cc, 4); else cell_cnt[i] = 0;
    }
    free(raw); g_h5.H5Tclose(tid); g_h5.H5Dclose(did);
    return 0;
}

int32_t un_h5_read_bc_lines(int32_t fid, int32_t nbc, char *names, char *sa2d, char *bctype) {
    if (fid < 0 || nbc <= 0) return -1;
    hid_t did = g_h5.H5Dopen2(fid, "Geometry/Boundary Condition Lines/Attributes", H5P_DEFAULT);
    if (did < 0) return -1;
    hid_t tid = g_h5.H5Dget_type(did);
    size_t rsz = g_h5.H5Tget_size(tid);
    uint8_t *raw = (uint8_t*)calloc((size_t)nbc, rsz);
    herr_t hr = g_h5.H5Dread(did, tid, H5S_ALL, H5S_ALL, H5P_DEFAULT, raw);
    if (hr < 0) { free(raw); g_h5.H5Tclose(tid); g_h5.H5Dclose(did); return -1; }
    int i_nm = g_h5.H5Tget_member_index(tid, "Name");
    int i_sa = g_h5.H5Tget_member_index(tid, "SA-2D");
    int i_tp = g_h5.H5Tget_member_index(tid, "Type");
    size_t o_nm = i_nm>=0 ? g_h5.H5Tget_member_offset(tid,(unsigned)i_nm) : 0;
    size_t o_sa = i_sa>=0 ? g_h5.H5Tget_member_offset(tid,(unsigned)i_sa) : 0;
    size_t o_tp = i_tp>=0 ? g_h5.H5Tget_member_offset(tid,(unsigned)i_tp) : 0;
    char tmp[64];
    for (int32_t i = 0; i < nbc; ++i) {
        const uint8_t *row = raw + (size_t)i * rsz;
        if (i_nm>=0) { trim_right_copy(tmp, sizeof(tmp), (const char*)(row+o_nm), 32); cstr_to_fort(tmp, names+i*32, 32); }
        if (i_sa>=0) { trim_right_copy(tmp, sizeof(tmp), (const char*)(row+o_sa), 16); cstr_to_fort(tmp, sa2d+i*16, 16); }
        if (i_tp>=0) { trim_right_copy(tmp, sizeof(tmp), (const char*)(row+o_tp), 8);  cstr_to_fort(tmp, bctype+i*8, 8); }
    }
    free(raw); g_h5.H5Tclose(tid); g_h5.H5Dclose(did);
    return 0;
}

int32_t un_h5_read_ext_faces(int32_t fid, int32_t nef, int32_t *bc_id, int32_t *face_idx) {
    if (fid < 0 || nef <= 0) return -1;
    hid_t did = g_h5.H5Dopen2(fid, "Geometry/Boundary Condition Lines/External Faces", H5P_DEFAULT);
    if (did < 0) return -1;
    hid_t tid = g_h5.H5Dget_type(did);
    size_t rsz = g_h5.H5Tget_size(tid);
    uint8_t *raw = (uint8_t*)calloc((size_t)nef, rsz);
    herr_t hr = g_h5.H5Dread(did, tid, H5S_ALL, H5S_ALL, H5P_DEFAULT, raw);
    if (hr < 0) { free(raw); g_h5.H5Tclose(tid); g_h5.H5Dclose(did); return -1; }
    int i_bc = g_h5.H5Tget_member_index(tid, "BC Line ID");
    int i_fc = g_h5.H5Tget_member_index(tid, "Face Index");
    size_t o_bc = i_bc>=0 ? g_h5.H5Tget_member_offset(tid,(unsigned)i_bc) : 0;
    size_t o_fc = i_fc>=0 ? g_h5.H5Tget_member_offset(tid,(unsigned)i_fc) : 4;
    for (int32_t i = 0; i < nef; ++i) {
        const uint8_t *row = raw + (size_t)i * rsz;
        memcpy(&bc_id[i], row + o_bc, 4);
        memcpy(&face_idx[i], row + o_fc, 4);
    }
    free(raw); g_h5.H5Tclose(tid); g_h5.H5Dclose(did);
    return 0;
}

/* ---- Result Group / Attribute / Dataset Writers ---- */

int32_t un_h5_ensure_group(int32_t fid, const char *path, int32_t path_len) {
    if (fid < 0) return -1;
    char cpath[512];
    fort_to_cstr(path, path_len, cpath, sizeof(cpath));
    return ensure_group(fid, cpath);
}

int32_t un_h5_delete_link(int32_t fid, const char *path, int32_t path_len) {
    if (fid < 0) return -1;
    char cpath[512];
    fort_to_cstr(path, path_len, cpath, sizeof(cpath));
    if (path_exists(fid, cpath)) {
        g_h5.H5Ldelete(fid, cpath, H5P_DEFAULT);
    }
    return 0;
}

int32_t un_h5_set_attr_str(int32_t fid, const char *obj_path, int32_t obj_len,
                           const char *attr_name, int32_t attr_len,
                           const char *val, int32_t val_len) {
    if (fid < 0) return -1;
    char cobj[512], cattr[128], cval[512];
    fort_to_cstr(obj_path, obj_len, cobj, sizeof(cobj));
    fort_to_cstr(attr_name, attr_len, cattr, sizeof(cattr));
    fort_to_cstr(val, val_len, cval, sizeof(cval));
    hid_t oid = g_h5.H5Oopen(fid, cobj, H5P_DEFAULT);
    if (oid < 0) return -1;
    if (g_h5.H5Aexists(oid, cattr) > 0) g_h5.H5Adelete(oid, cattr);
    size_t len = strlen(cval);
    if (len == 0) len = 1;
    hid_t tid = g_h5.H5Tcopy(g_h5.T_C_S1);
    g_h5.H5Tset_size(tid, len);
    g_h5.H5Tset_strpad(tid, H5T_STR_NULLTERM);
    hsize_t dims[1] = {1};
    hid_t sid = g_h5.H5Screate_simple(1, dims, NULL);
    hid_t aid = g_h5.H5Acreate2(oid, cattr, tid, sid, H5P_DEFAULT, H5P_DEFAULT);
    herr_t hr = g_h5.H5Awrite(aid, tid, cval[0] ? cval : " ");
    g_h5.H5Aclose(aid); g_h5.H5Sclose(sid); g_h5.H5Tclose(tid); g_h5.H5Oclose(oid);
    return hr >= 0 ? 0 : -1;
}

int32_t un_h5_set_attr_i32(int32_t fid, const char *obj_path, int32_t obj_len,
                           const char *attr_name, int32_t attr_len, int32_t val) {
    if (fid < 0) return -1;
    char cobj[512], cattr[128];
    fort_to_cstr(obj_path, obj_len, cobj, sizeof(cobj));
    fort_to_cstr(attr_name, attr_len, cattr, sizeof(cattr));
    hid_t oid = g_h5.H5Oopen(fid, cobj, H5P_DEFAULT);
    if (oid < 0) return -1;
    if (g_h5.H5Aexists(oid, cattr) > 0) g_h5.H5Adelete(oid, cattr);
    hsize_t dims[1] = {1};
    hid_t sid = g_h5.H5Screate_simple(1, dims, NULL);
    hid_t aid = g_h5.H5Acreate2(oid, cattr, g_h5.T_NATIVE_INT32, sid, H5P_DEFAULT, H5P_DEFAULT);
    herr_t hr = g_h5.H5Awrite(aid, g_h5.T_NATIVE_INT32, &val);
    g_h5.H5Aclose(aid); g_h5.H5Sclose(sid); g_h5.H5Oclose(oid);
    return hr >= 0 ? 0 : -1;
}

int32_t un_h5_set_attr_f64(int32_t fid, const char *obj_path, int32_t obj_len,
                           const char *attr_name, int32_t attr_len, double val) {
    if (fid < 0) return -1;
    char cobj[512], cattr[128];
    fort_to_cstr(obj_path, obj_len, cobj, sizeof(cobj));
    fort_to_cstr(attr_name, attr_len, cattr, sizeof(cattr));
    hid_t oid = g_h5.H5Oopen(fid, cobj, H5P_DEFAULT);
    if (oid < 0) return -1;
    if (g_h5.H5Aexists(oid, cattr) > 0) g_h5.H5Adelete(oid, cattr);
    hsize_t dims[1] = {1};
    hid_t sid = g_h5.H5Screate_simple(1, dims, NULL);
    hid_t aid = g_h5.H5Acreate2(oid, cattr, g_h5.T_NATIVE_DOUBLE, sid, H5P_DEFAULT, H5P_DEFAULT);
    herr_t hr = g_h5.H5Awrite(aid, g_h5.T_NATIVE_DOUBLE, &val);
    g_h5.H5Aclose(aid); g_h5.H5Sclose(sid); g_h5.H5Oclose(oid);
    return hr >= 0 ? 0 : -1;
}

static int write_ds_raw(hid_t fid, const char *path, int nd, const hsize_t *dims,
                        hid_t dtype, const void *data) {
    const char *sl = strrchr(path, '/');
    if (sl && sl > path) {
        char pdir[512];
        size_t plen = (size_t)(sl - path);
        if (plen >= sizeof(pdir)) plen = sizeof(pdir) - 1;
        memcpy(pdir, path, plen);
        pdir[plen] = '\0';
        ensure_group(fid, pdir);
    }
    if (path_exists(fid, path)) g_h5.H5Ldelete(fid, path, H5P_DEFAULT);
    hid_t sid = g_h5.H5Screate_simple(nd, dims, NULL);
    hid_t dcpl = H5P_DEFAULT;
    if (nd == 2 && dims[0] > 8 && dims[1] > 4 && g_h5.P_DATASET_CREATE >= 0) {
        dcpl = g_h5.H5Pcreate(g_h5.P_DATASET_CREATE);
        hsize_t cdims[2] = { dims[0] < 128 ? dims[0] : 128, dims[1] < 256 ? dims[1] : 256 };
        g_h5.H5Pset_chunk(dcpl, 2, cdims);
        g_h5.H5Pset_deflate(dcpl, 1);
    }
    hid_t did = g_h5.H5Dcreate2(fid, path, dtype, sid, H5P_DEFAULT, dcpl, H5P_DEFAULT);
    if (dcpl != H5P_DEFAULT) g_h5.H5Pclose(dcpl);
    if (did < 0) { g_h5.H5Sclose(sid); return -1; }
    herr_t hr = g_h5.H5Dwrite(did, dtype, H5S_ALL, H5S_ALL, H5P_DEFAULT, data);
    g_h5.H5Dclose(did); g_h5.H5Sclose(sid);
    return hr >= 0 ? 0 : -1;
}

int32_t un_h5_write_f32_1d(int32_t fid, const char *path, int32_t plen, int32_t n, const float *arr) {
    char cp[512]; fort_to_cstr(path, plen, cp, sizeof(cp));
    hsize_t d[1] = { (hsize_t)(n > 0 ? n : 1) };
    return write_ds_raw(fid, cp, 1, d, g_h5.T_NATIVE_FLOAT, arr);
}

int32_t un_h5_write_f64_1d(int32_t fid, const char *path, int32_t plen, int32_t n, const double *arr) {
    char cp[512]; fort_to_cstr(path, plen, cp, sizeof(cp));
    hsize_t d[1] = { (hsize_t)(n > 0 ? n : 1) };
    return write_ds_raw(fid, cp, 1, d, g_h5.T_NATIVE_DOUBLE, arr);
}

int32_t un_h5_write_i32_1d(int32_t fid, const char *path, int32_t plen, int32_t n, const int32_t *arr) {
    char cp[512]; fort_to_cstr(path, plen, cp, sizeof(cp));
    hsize_t d[1] = { (hsize_t)(n > 0 ? n : 1) };
    return write_ds_raw(fid, cp, 1, d, g_h5.T_NATIVE_INT32, arr);
}

int32_t un_h5_write_f32_2d(int32_t fid, const char *path, int32_t plen, int32_t r, int32_t c, const float *row_maj) {
    char cp[512]; fort_to_cstr(path, plen, cp, sizeof(cp));
    hsize_t d[2] = { (hsize_t)(r > 0 ? r : 1), (hsize_t)(c > 0 ? c : 1) };
    return write_ds_raw(fid, cp, 2, d, g_h5.T_NATIVE_FLOAT, row_maj);
}

int32_t un_h5_write_f64_2d(int32_t fid, const char *path, int32_t plen, int32_t r, int32_t c, const double *row_maj) {
    char cp[512]; fort_to_cstr(path, plen, cp, sizeof(cp));
    hsize_t d[2] = { (hsize_t)(r > 0 ? r : 1), (hsize_t)(c > 0 ? c : 1) };
    return write_ds_raw(fid, cp, 2, d, g_h5.T_NATIVE_DOUBLE, row_maj);
}

int32_t un_h5_write_i32_2d(int32_t fid, const char *path, int32_t plen, int32_t r, int32_t c, const int32_t *row_maj) {
    char cp[512]; fort_to_cstr(path, plen, cp, sizeof(cp));
    hsize_t d[2] = { (hsize_t)(r > 0 ? r : 1), (hsize_t)(c > 0 ? c : 1) };
    return write_ds_raw(fid, cp, 2, d, g_h5.T_NATIVE_INT32, row_maj);
}

int32_t un_h5_write_str_1d(int32_t fid, const char *path, int32_t plen,
                           int32_t n, int32_t width, const char *packed_ascii) {
    char cp[512]; fort_to_cstr(path, plen, cp, sizeof(cp));
    hid_t tid = g_h5.H5Tcopy(g_h5.T_C_S1);
    g_h5.H5Tset_size(tid, (size_t)width);
    g_h5.H5Tset_strpad(tid, H5T_STR_NULLTERM);
    hsize_t d[1] = { (hsize_t)(n > 0 ? n : 1) };
    int rc = write_ds_raw(fid, cp, 1, d, tid, packed_ascii);
    g_h5.H5Tclose(tid);
    return rc;
}

int32_t un_h5_write_res_xs_attrs(int32_t fid, const char *path, int32_t plen, int32_t nxs,
                                 const char *river, const char *reach, const char *rs, const char *name) {
    char cp[512]; fort_to_cstr(path, plen, cp, sizeof(cp));
    hid_t t16 = g_h5.H5Tcopy(g_h5.T_C_S1); g_h5.H5Tset_size(t16, 16); g_h5.H5Tset_strpad(t16, H5T_STR_NULLTERM);
    hid_t t8  = g_h5.H5Tcopy(g_h5.T_C_S1); g_h5.H5Tset_size(t8,  8);  g_h5.H5Tset_strpad(t8,  H5T_STR_NULLTERM);
    hid_t cmp = g_h5.H5Tcreate(H5T_COMPOUND, 56);
    g_h5.H5Tinsert(cmp, "River",   0,  t16);
    g_h5.H5Tinsert(cmp, "Reach",   16, t16);
    g_h5.H5Tinsert(cmp, "Station", 32, t8);
    g_h5.H5Tinsert(cmp, "Name",    40, t16);
    uint8_t *buf = (uint8_t*)calloc((size_t)(nxs > 0 ? nxs : 1), 56);
    char tmp[32];
    for (int32_t i = 0; i < nxs; ++i) {
        uint8_t *row = buf + (size_t)i * 56;
        fort_to_cstr(river + i*16, 16, tmp, sizeof(tmp)); memcpy(row + 0,  tmp, strlen(tmp) < 16 ? strlen(tmp) : 16);
        fort_to_cstr(reach + i*16, 16, tmp, sizeof(tmp)); memcpy(row + 16, tmp, strlen(tmp) < 16 ? strlen(tmp) : 16);
        fort_to_cstr(rs    + i*8,  8,  tmp, sizeof(tmp)); memcpy(row + 32, tmp, strlen(tmp) < 8  ? strlen(tmp) : 8);
        fort_to_cstr(name  + i*16, 16, tmp, sizeof(tmp)); memcpy(row + 40, tmp, strlen(tmp) < 16 ? strlen(tmp) : 16);
    }
    hsize_t d[1] = { (hsize_t)(nxs > 0 ? nxs : 1) };
    int rc = write_ds_raw(fid, cp, 1, d, cmp, buf);
    free(buf);
    g_h5.H5Tclose(cmp); g_h5.H5Tclose(t8); g_h5.H5Tclose(t16);
    return rc;
}

int32_t un_h5_read_struct_profiles(int32_t fid, int32_t nst, float *prof_min_elev, float *prof_len) {
    if (fid < 0 || nst <= 0) return -1;
    for (int32_t i = 0; i < nst; ++i) {
        prof_min_elev[i] = NAN;
        prof_len[i] = 0.0f;
    }
    if (!path_exists(fid, "Geometry/Structures/Table Info") ||
        !path_exists(fid, "Geometry/Structures/Profile Data")) return -1;

    hid_t did_pd = g_h5.H5Dopen2(fid, "Geometry/Structures/Profile Data", H5P_DEFAULT);
    if (did_pd < 0) return -1;
    hid_t sid_pd = g_h5.H5Dget_space(did_pd);
    int nd_pd = g_h5.H5Sget_simple_extent_ndims(sid_pd);
    hsize_t dims_pd[4] = {0, 0, 0, 0};
    if (nd_pd > 0 && nd_pd <= 4) g_h5.H5Sget_simple_extent_dims(sid_pd, dims_pd, NULL);
    int32_t npd = (int32_t)dims_pd[0];
    int32_t ncol_pd = (nd_pd >= 2) ? (int32_t)dims_pd[1] : 2;
    float *pd = NULL;
    if (npd > 0 && ncol_pd >= 2) {
        pd = (float*)calloc((size_t)npd * (size_t)ncol_pd, sizeof(float));
        g_h5.H5Dread(did_pd, g_h5.T_NATIVE_FLOAT, H5S_ALL, H5S_ALL, H5P_DEFAULT, pd);
    }
    g_h5.H5Sclose(sid_pd); g_h5.H5Dclose(did_pd);
    if (!pd) return -1;

    hid_t did_ti = g_h5.H5Dopen2(fid, "Geometry/Structures/Table Info", H5P_DEFAULT);
    if (did_ti < 0) { free(pd); return -1; }
    hid_t tid_ti = g_h5.H5Dget_type(did_ti);
    size_t sz_ti = g_h5.H5Tget_size(tid_ti);
    hid_t sid_ti = g_h5.H5Dget_space(did_ti);
    hsize_t dims_ti[4] = {0, 0, 0, 0};
    int nd_ti = g_h5.H5Sget_simple_extent_ndims(sid_ti);
    if (nd_ti > 0 && nd_ti <= 4) g_h5.H5Sget_simple_extent_dims(sid_ti, dims_ti, NULL);
    int32_t nti = (int32_t)dims_ti[0];
    if (nti > nst) nti = nst;

    int i_cl_idx = g_h5.H5Tget_member_index(tid_ti, "Centerline Profile (Index)");
    int i_cl_cnt = g_h5.H5Tget_member_index(tid_ti, "Centerline Profile (Count)");
    int i_wr_idx = g_h5.H5Tget_member_index(tid_ti, "US BR Weir Profile (Index)");
    int i_wr_cnt = g_h5.H5Tget_member_index(tid_ti, "US BR Weir Profile (Count)");

    hid_t mem = g_h5.H5Tcreate(H5T_COMPOUND, 16);
    if (i_cl_idx >= 0) g_h5.H5Tinsert(mem, "Centerline Profile (Index)", 0,  g_h5.T_NATIVE_INT32);
    if (i_cl_cnt >= 0) g_h5.H5Tinsert(mem, "Centerline Profile (Count)", 4,  g_h5.T_NATIVE_INT32);
    if (i_wr_idx >= 0) g_h5.H5Tinsert(mem, "US BR Weir Profile (Index)", 8,  g_h5.T_NATIVE_INT32);
    if (i_wr_cnt >= 0) g_h5.H5Tinsert(mem, "US BR Weir Profile (Count)", 12, g_h5.T_NATIVE_INT32);

    int32_t *tbuf = (int32_t*)calloc((size_t)(dims_ti[0] > 0 ? dims_ti[0] : 1) * 4, sizeof(int32_t));
    if (tbuf && dims_ti[0] > 0 && sz_ti > 0) {
        g_h5.H5Dread(did_ti, mem, H5S_ALL, H5S_ALL, H5P_DEFAULT, tbuf);
        for (int32_t i = 0; i < nti; ++i) {
            int32_t idx = tbuf[i*4 + 0];
            int32_t cnt = tbuf[i*4 + 1];
            if (cnt <= 0) {
                idx = tbuf[i*4 + 2];
                cnt = tbuf[i*4 + 3];
            }
            if (cnt > 0 && idx >= 0 && idx + cnt <= npd) {
                float min_e = pd[idx * ncol_pd + 1];
                float s0 = pd[idx * ncol_pd + 0];
                float s1 = pd[(idx + cnt - 1) * ncol_pd + 0];
                for (int32_t k = 1; k < cnt; ++k) {
                    float e = pd[(idx + k) * ncol_pd + 1];
                    if (e < min_e) min_e = e;
                }
                prof_min_elev[i] = min_e;
                float low_len = 0.0f;
                for (int32_t k = 0; k + 1 < cnt; ++k) {
                    float xa = pd[(idx + k) * ncol_pd + 0], ea = pd[(idx + k) * ncol_pd + 1];
                    float xb = pd[(idx + k + 1) * ncol_pd + 0], eb = pd[(idx + k + 1) * ncol_pd + 1];
                    if (xb > xa && 0.5f * (ea + eb) <= min_e + 2.0f) low_len += (xb - xa);
                }
                prof_len[i] = (low_len > 0.0f) ? low_len : ((s1 > s0) ? (s1 - s0) : 0.0f);
            }
        }
    }
    free(tbuf);
    free(pd);
    g_h5.H5Tclose(mem); g_h5.H5Sclose(sid_ti); g_h5.H5Tclose(tid_ti); g_h5.H5Dclose(did_ti);
    return 0;
}

int32_t un_h5_read_struct_hyd(int32_t fid, int32_t nst,
                              int32_t *culv_shape, int32_t *culv_nbar,
                              float *culv_rise, float *culv_span, float *culv_len,
                              float *culv_mann, float *culv_ke, float *culv_kx,
                              float *culv_z_us, float *culv_z_ds,
                              float *br_bed_z, float *br_low_chord, float *br_width,
                              float *br_area, float *br_cd) {
    if (fid < 0 || nst <= 0) return -1;
    for (int32_t i = 0; i < nst; ++i) {
        culv_shape[i] = 0; culv_nbar[i] = 0;
        culv_rise[i] = 0.0f; culv_span[i] = 0.0f; culv_len[i] = 30.0f;
        culv_mann[i] = 0.025f; culv_ke[i] = 0.5f; culv_kx[i] = 1.0f;
        culv_z_us[i] = 0.0f; culv_z_ds[i] = 0.0f;
        br_bed_z[i] = 0.0f; br_low_chord[i] = 0.0f; br_width[i] = 0.0f;
        br_area[i] = 0.0f; br_cd[i] = 0.8f;
    }

    if (path_exists(fid, "Geometry/Structures/Culvert Groups/Attributes")) {
        hid_t did = g_h5.H5Dopen2(fid, "Geometry/Structures/Culvert Groups/Attributes", H5P_DEFAULT);
        if (did >= 0) {
            hid_t sid = g_h5.H5Dget_space(did);
            hsize_t dims[4] = {0, 0, 0, 0};
            int nd = g_h5.H5Sget_simple_extent_ndims(sid);
            if (nd > 0 && nd <= 4) g_h5.H5Sget_simple_extent_dims(sid, dims, NULL);
            int32_t ncg = (int32_t)dims[0];
            hid_t tid = g_h5.H5Dget_type(did);
            size_t rsz = g_h5.H5Tget_size(tid);
            if (ncg > 0 && rsz > 0) {
                uint8_t *raw = (uint8_t*)calloc((size_t)ncg, rsz);
                if (g_h5.H5Dread(did, tid, H5S_ALL, H5S_ALL, H5P_DEFAULT, raw) >= 0) {
                    int i_sid = g_h5.H5Tget_member_index(tid, "Structure ID");
                    int i_shp = g_h5.H5Tget_member_index(tid, "Shape");
                    int i_bar = g_h5.H5Tget_member_index(tid, "Barrels");
                    int i_ris = g_h5.H5Tget_member_index(tid, "Rise");
                    int i_spn = g_h5.H5Tget_member_index(tid, "Span");
                    int i_len = g_h5.H5Tget_member_index(tid, "Length");
                    int i_man = g_h5.H5Tget_member_index(tid, "Mann Top");
                    int i_ke  = g_h5.H5Tget_member_index(tid, "Entrance Loss");
                    int i_kx  = g_h5.H5Tget_member_index(tid, "Exit Loss");
                    int i_zu  = g_h5.H5Tget_member_index(tid, "US Invert");
                    int i_zd  = g_h5.H5Tget_member_index(tid, "DS Invert");
                    for (int32_t r = 0; r < ncg; ++r) {
                        const uint8_t *row = raw + (size_t)r * rsz;
                        int32_t st_id = -1, shp = 1, nb = 1;
                        if (i_sid >= 0) memcpy(&st_id, row + g_h5.H5Tget_member_offset(tid, (unsigned)i_sid), 4);
                        if (st_id < 0 || st_id >= nst) continue;
                        if (i_shp >= 0) memcpy(&shp, row + g_h5.H5Tget_member_offset(tid, (unsigned)i_shp), 4);
                        if (i_bar >= 0) memcpy(&nb,  row + g_h5.H5Tget_member_offset(tid, (unsigned)i_bar), 4);
                        float rise = 0.0f, span = 0.0f, len = 30.0f, man = 0.025f, ke = 0.5f, kx = 1.0f, zu = 0.0f, zd = 0.0f;
                        if (i_ris >= 0) memcpy(&rise, row + g_h5.H5Tget_member_offset(tid, (unsigned)i_ris), 4);
                        if (i_spn >= 0) memcpy(&span, row + g_h5.H5Tget_member_offset(tid, (unsigned)i_spn), 4);
                        if (i_len >= 0) memcpy(&len,  row + g_h5.H5Tget_member_offset(tid, (unsigned)i_len), 4);
                        if (i_man >= 0) memcpy(&man,  row + g_h5.H5Tget_member_offset(tid, (unsigned)i_man), 4);
                        if (i_ke  >= 0) memcpy(&ke,   row + g_h5.H5Tget_member_offset(tid, (unsigned)i_ke),  4);
                        if (i_kx  >= 0) memcpy(&kx,   row + g_h5.H5Tget_member_offset(tid, (unsigned)i_kx),  4);
                        if (i_zu  >= 0) memcpy(&zu,   row + g_h5.H5Tget_member_offset(tid, (unsigned)i_zu),  4);
                        if (i_zd  >= 0) memcpy(&zd,   row + g_h5.H5Tget_member_offset(tid, (unsigned)i_zd),  4);
                        culv_shape[st_id] = shp;
                        culv_nbar[st_id] += (nb > 0 ? nb : 1);
                        if (rise > 0.0f) culv_rise[st_id] = rise;
                        culv_span[st_id] = (span > 0.0f) ? span : rise;
                        if (len > 0.0f) culv_len[st_id] = len;
                        if (man > 0.0f) culv_mann[st_id] = man;
                        if (!isnan(ke) && ke >= 0.0f) culv_ke[st_id] = ke;
                        if (!isnan(kx) && kx >= 0.0f) culv_kx[st_id] = kx;
                        culv_z_us[st_id] = zu;
                        culv_z_ds[st_id] = zd;
                    }
                }
                free(raw);
            }
            g_h5.H5Tclose(tid); g_h5.H5Sclose(sid); g_h5.H5Dclose(did);
        }
    }

    if (path_exists(fid, "Geometry/Structures/Bridge Coefficient Attributes")) {
        hid_t did = g_h5.H5Dopen2(fid, "Geometry/Structures/Bridge Coefficient Attributes", H5P_DEFAULT);
        if (did >= 0) {
            hid_t sid = g_h5.H5Dget_space(did);
            hsize_t dims[4] = {0, 0, 0, 0};
            int nd = g_h5.H5Sget_simple_extent_ndims(sid);
            if (nd > 0 && nd <= 4) g_h5.H5Sget_simple_extent_dims(sid, dims, NULL);
            int32_t nbc = (int32_t)dims[0];
            hid_t tid = g_h5.H5Dget_type(did);
            size_t rsz = g_h5.H5Tget_size(tid);
            if (nbc > 0 && rsz > 0) {
                uint8_t *raw = (uint8_t*)calloc((size_t)nbc, rsz);
                if (g_h5.H5Dread(did, tid, H5S_ALL, H5S_ALL, H5P_DEFAULT, raw) >= 0) {
                    int i_sid = g_h5.H5Tget_member_index(tid, "Structure ID");
                    int i_cd  = g_h5.H5Tget_member_index(tid, "Submerged Inlet-Outlet Cd");
                    for (int32_t r = 0; r < nbc; ++r) {
                        const uint8_t *row = raw + (size_t)r * rsz;
                        int32_t st_id = -1; float cd = 0.8f;
                        if (i_sid >= 0) memcpy(&st_id, row + g_h5.H5Tget_member_offset(tid, (unsigned)i_sid), 4);
                        if (st_id < 0 || st_id >= nst) continue;
                        if (i_cd >= 0) {
                            memcpy(&cd, row + g_h5.H5Tget_member_offset(tid, (unsigned)i_cd), 4);
                            if (!isnan(cd) && cd > 0.1f && cd < 2.0f) br_cd[st_id] = cd;
                        }
                    }
                }
                free(raw);
            }
            g_h5.H5Tclose(tid); g_h5.H5Sclose(sid); g_h5.H5Dclose(did);
        }
    }

    if (path_exists(fid, "Geometry/Structures/Table Info") &&
        path_exists(fid, "Geometry/Structures/Profile Data")) {
        hid_t did_pd = g_h5.H5Dopen2(fid, "Geometry/Structures/Profile Data", H5P_DEFAULT);
        hid_t did_ti = g_h5.H5Dopen2(fid, "Geometry/Structures/Table Info", H5P_DEFAULT);
        if (did_pd >= 0 && did_ti >= 0) {
            hid_t sid_pd = g_h5.H5Dget_space(did_pd);
            hsize_t dims_pd[4] = {0, 0, 0, 0};
            int nd_pd = g_h5.H5Sget_simple_extent_ndims(sid_pd);
            if (nd_pd > 0 && nd_pd <= 4) g_h5.H5Sget_simple_extent_dims(sid_pd, dims_pd, NULL);
            int32_t npd = (int32_t)dims_pd[0], ncol_pd = (nd_pd >= 2) ? (int32_t)dims_pd[1] : 2;
            float *pd = (npd > 0 && ncol_pd >= 2) ? (float*)calloc((size_t)npd * (size_t)ncol_pd, sizeof(float)) : NULL;
            if (pd) g_h5.H5Dread(did_pd, g_h5.T_NATIVE_FLOAT, H5S_ALL, H5S_ALL, H5P_DEFAULT, pd);
            g_h5.H5Sclose(sid_pd);

            hid_t sid_ti = g_h5.H5Dget_space(did_ti);
            hsize_t dims_ti[4] = {0, 0, 0, 0};
            int nd_ti = g_h5.H5Sget_simple_extent_ndims(sid_ti);
            if (nd_ti > 0 && nd_ti <= 4) g_h5.H5Sget_simple_extent_dims(sid_ti, dims_ti, NULL);
            int32_t nti = (int32_t)dims_ti[0];
            if (nti > nst) nti = nst;
            hid_t tid_ti = g_h5.H5Dget_type(did_ti);
            int i_lid_idx = g_h5.H5Tget_member_index(tid_ti, "US BR Lid Profile (Index)");
            int i_lid_cnt = g_h5.H5Tget_member_index(tid_ti, "US BR Lid Profile (Count)");
            if (pd && i_lid_idx >= 0 && i_lid_cnt >= 0 && nti > 0) {
                hid_t mem = g_h5.H5Tcreate(H5T_COMPOUND, 8);
                g_h5.H5Tinsert(mem, "US BR Lid Profile (Index)", 0, g_h5.T_NATIVE_INT32);
                g_h5.H5Tinsert(mem, "US BR Lid Profile (Count)", 4, g_h5.T_NATIVE_INT32);
                int32_t *tbuf = (int32_t*)calloc((size_t)dims_ti[0] * 2, sizeof(int32_t));
                if (tbuf && g_h5.H5Dread(did_ti, mem, H5S_ALL, H5S_ALL, H5P_DEFAULT, tbuf) >= 0) {
                    for (int32_t i = 0; i < nti; ++i) {
                        int32_t idx = tbuf[i*2 + 0], cnt = tbuf[i*2 + 1];
                        if (cnt >= 2 && idx >= 0 && idx + cnt <= npd) {
                            float min_e = pd[idx*ncol_pd + 1], max_e = min_e;
                            for (int32_t k = 1; k < cnt; ++k) {
                                float e = pd[(idx+k)*ncol_pd + 1];
                                if (e < min_e) min_e = e;
                                if (e > max_e) max_e = e;
                            }
                            float open_w = 0.0f, open_a = 0.0f;
                            for (int32_t k = 0; k + 1 < cnt; ++k) {
                                float xa = pd[(idx+k)*ncol_pd + 0], ea = pd[(idx+k)*ncol_pd + 1];
                                float xb = pd[(idx+k+1)*ncol_pd + 0], eb = pd[(idx+k+1)*ncol_pd + 1];
                                if (xb > xa) {
                                    float ha = ea - min_e, hb = eb - min_e;
                                    if (0.5f * (ha + hb) > 0.05f) {
                                        open_w += (xb - xa);
                                        open_a += 0.5f * (ha + hb) * (xb - xa);
                                    }
                                }
                            }
                            br_bed_z[i] = min_e;
                            br_low_chord[i] = max_e;
                            br_width[i] = open_w;
                            br_area[i] = open_a;
                        }
                    }
                }
                free(tbuf);
                g_h5.H5Tclose(mem);
            }
            if (pd) free(pd);
            g_h5.H5Tclose(tid_ti); g_h5.H5Sclose(sid_ti);
        }
        if (did_pd >= 0) g_h5.H5Dclose(did_pd);
        if (did_ti >= 0) g_h5.H5Dclose(did_ti);
    }
    return 0;
}

/* ---- Dynamic Pipe Network Readers ---- */

typedef struct {
    int idx;
    size_t off;
    size_t sz;
    int mclass;
} comp_fld_t;

static comp_fld_t get_comp_fld(hid_t tid, const char *name) {
    comp_fld_t f = {-1, 0, 0, -1};
    f.idx = g_h5.H5Tget_member_index(tid, name);
    if (f.idx >= 0) {
        f.off = g_h5.H5Tget_member_offset(tid, (unsigned)f.idx);
        hid_t mt = g_h5.H5Tget_member_type(tid, (unsigned)f.idx);
        if (mt >= 0) {
            f.sz = g_h5.H5Tget_size(mt);
            f.mclass = g_h5.H5Tget_class(mt);
            g_h5.H5Tclose(mt);
        }
    }
    return f;
}

static void read_comp_str(const uint8_t *row, comp_fld_t f, char *out, int32_t out_len) {
    char tmp[128];
    if (f.idx < 0 || f.sz == 0) {
        cstr_to_fort("", out, out_len);
        return;
    }
    trim_right_copy(tmp, sizeof(tmp), (const char*)(row + f.off), f.sz);
    cstr_to_fort(tmp, out, out_len);
}

static double read_comp_num(const uint8_t *row, comp_fld_t f, double defv) {
    if (f.idx < 0) return defv;
    if (f.mclass == 1) {
        if (f.sz == 8) {
            double v = defv;
            memcpy(&v, row + f.off, 8);
            return isfinite(v) ? v : defv;
        } else if (f.sz == 4) {
            float v = (float)defv;
            memcpy(&v, row + f.off, 4);
            return isfinite(v) ? (double)v : defv;
        }
    } else if (f.mclass == 0 && f.sz == 4) {
        int32_t v = 0;
        memcpy(&v, row + f.off, 4);
        return (double)v;
    }
    return defv;
}

int32_t un_h5_enum_pipe_networks(int32_t fid, int32_t max_nets, char *names) {
    if (fid < 0 || max_nets <= 0 || !names) return 0;
    if (!path_exists(fid, "Geometry/Pipe Networks")) return 0;
    hid_t gid = g_h5.H5Gopen2(fid, "Geometry/Pipe Networks", H5P_DEFAULT);
    if (gid < 0) return 0;
    hsize_t nobj = 0;
    int32_t count = 0;
    if (g_h5.H5Gget_num_objs(gid, &nobj) >= 0) {
        char buf[128];
        for (hsize_t i = 0; i < nobj && count < max_nets; ++i) {
            int otype = g_h5.H5Gget_objtype_by_idx(gid, i);
            if (otype == 0) {
                memset(buf, 0, sizeof(buf));
                if (g_h5.H5Gget_objname_by_idx(gid, i, buf, sizeof(buf) - 1) > 0) {
                    if (strcmp(buf, "Attributes") != 0 &&
                        strcmp(buf, "Nodes") != 0 &&
                        strcmp(buf, "Pipes") != 0) {
                        cstr_to_fort(buf, names + (size_t)count * 64, 64);
                        count++;
                    }
                }
            }
        }
    }
    g_h5.H5Gclose(gid);
    if (count == 0 && path_exists(fid, "Geometry/Pipe Networks/Attributes")) {
        hid_t did = g_h5.H5Dopen2(fid, "Geometry/Pipe Networks/Attributes", H5P_DEFAULT);
        if (did >= 0) {
            hid_t sid = g_h5.H5Dget_space(did);
            hsize_t dims[4] = {0, 0, 0, 0};
            int nd = g_h5.H5Sget_simple_extent_ndims(sid);
            if (nd > 0 && nd <= 4) g_h5.H5Sget_simple_extent_dims(sid, dims, NULL);
            hid_t tid = g_h5.H5Dget_type(did);
            size_t rsz = g_h5.H5Tget_size(tid);
            int32_t nrows = (int32_t)dims[0];
            if (nrows > max_nets) nrows = max_nets;
            if (nrows > 0 && rsz > 0) {
                uint8_t *raw = (uint8_t*)calloc((size_t)dims[0], rsz);
                if (raw && g_h5.H5Dread(did, tid, H5S_ALL, H5S_ALL, H5P_DEFAULT, raw) >= 0) {
                    comp_fld_t f_nm = get_comp_fld(tid, "Name");
                    for (int32_t i = 0; i < nrows; ++i) {
                        read_comp_str(raw + (size_t)i * rsz, f_nm, names + (size_t)i * 64, 64);
                    }
                    count = nrows;
                }
                free(raw);
            }
            g_h5.H5Tclose(tid); g_h5.H5Sclose(sid); g_h5.H5Dclose(did);
        }
    }
    return count;
}

int32_t un_h5_read_pipe_nodes(int32_t fid, int32_t max_nodes, char *names, char *sys_names,
    char *node_types, char *top_inlet, double *invert_z, double *base_area, double *terrain_z, double *depth) {
    if (fid < 0 || max_nodes <= 0) return 0;
    const char *dpath = path_exists(fid, "Geometry/Pipe Nodes/Attributes")
        ? "Geometry/Pipe Nodes/Attributes"
        : (path_exists(fid, "Geometry/Pipe Networks/Nodes/Attributes")
            ? "Geometry/Pipe Networks/Nodes/Attributes" : NULL);
    if (!dpath) return 0;
    hid_t did = g_h5.H5Dopen2(fid, dpath, H5P_DEFAULT);
    if (did < 0) return 0;
    hid_t sid = g_h5.H5Dget_space(did);
    hsize_t dims[4] = {0, 0, 0, 0};
    int nd = g_h5.H5Sget_simple_extent_ndims(sid);
    if (nd > 0 && nd <= 4) g_h5.H5Sget_simple_extent_dims(sid, dims, NULL);
    int32_t nrows = (int32_t)dims[0];
    if (nrows > max_nodes) nrows = max_nodes;
    hid_t tid = g_h5.H5Dget_type(did);
    size_t rsz = g_h5.H5Tget_size(tid);
    int32_t out_n = 0;
    if (nrows > 0 && rsz > 0) {
        uint8_t *raw = (uint8_t*)calloc((size_t)dims[0], rsz);
        if (raw && g_h5.H5Dread(did, tid, H5S_ALL, H5S_ALL, H5P_DEFAULT, raw) >= 0) {
            comp_fld_t f_nm  = get_comp_fld(tid, "Name");
            comp_fld_t f_sys = get_comp_fld(tid, "System Name");
            comp_fld_t f_typ = get_comp_fld(tid, "Node Type");
            comp_fld_t f_tin = get_comp_fld(tid, "Top Inlet Type");
            comp_fld_t f_inv = get_comp_fld(tid, "Invert Elevation");
            comp_fld_t f_ba  = get_comp_fld(tid, "Base Area");
            comp_fld_t f_ter = get_comp_fld(tid, "Terrain Elevation");
            comp_fld_t f_dep = get_comp_fld(tid, "Depth");
            for (int32_t i = 0; i < nrows; ++i) {
                const uint8_t *row = raw + (size_t)i * rsz;
                read_comp_str(row, f_nm,  names      + (size_t)i * 32, 32);
                read_comp_str(row, f_sys, sys_names  + (size_t)i * 32, 32);
                read_comp_str(row, f_typ, node_types + (size_t)i * 16, 16);
                read_comp_str(row, f_tin, top_inlet  + (size_t)i * 16, 16);
                invert_z[i]  = read_comp_num(row, f_inv, 0.0);
                base_area[i] = read_comp_num(row, f_ba,  36.0);
                terrain_z[i] = read_comp_num(row, f_ter, invert_z[i] + 4.0);
                depth[i]     = read_comp_num(row, f_dep, 4.0);
            }
            out_n = nrows;
        }
        free(raw);
    }
    g_h5.H5Tclose(tid); g_h5.H5Sclose(sid); g_h5.H5Dclose(did);
    return out_n;
}

int32_t un_h5_read_pipe_conduits(int32_t fid, int32_t max_cond, char *names, char *sys_names,
    char *us_node, char *ds_node, char *shape, double *length, double *rise, double *span,
    double *mann_n, double *us_el, double *ds_el, double *ke_us, double *kx_ds) {
    if (fid < 0 || max_cond <= 0) return 0;
    const char *dpath = path_exists(fid, "Geometry/Pipe Conduits/Attributes")
        ? "Geometry/Pipe Conduits/Attributes"
        : (path_exists(fid, "Geometry/Pipe Networks/Pipes/Attributes")
            ? "Geometry/Pipe Networks/Pipes/Attributes" : NULL);
    if (!dpath) return 0;
    hid_t did = g_h5.H5Dopen2(fid, dpath, H5P_DEFAULT);
    if (did < 0) return 0;
    hid_t sid = g_h5.H5Dget_space(did);
    hsize_t dims[4] = {0, 0, 0, 0};
    int nd = g_h5.H5Sget_simple_extent_ndims(sid);
    if (nd > 0 && nd <= 4) g_h5.H5Sget_simple_extent_dims(sid, dims, NULL);
    int32_t nrows = (int32_t)dims[0];
    if (nrows > max_cond) nrows = max_cond;
    hid_t tid = g_h5.H5Dget_type(did);
    size_t rsz = g_h5.H5Tget_size(tid);
    int32_t out_n = 0;
    if (nrows > 0 && rsz > 0) {
        uint8_t *raw = (uint8_t*)calloc((size_t)dims[0], rsz);
        if (raw && g_h5.H5Dread(did, tid, H5S_ALL, H5S_ALL, H5P_DEFAULT, raw) >= 0) {
            comp_fld_t f_nm  = get_comp_fld(tid, "Name");
            comp_fld_t f_sys = get_comp_fld(tid, "System Name");
            comp_fld_t f_us  = get_comp_fld(tid, "US Node");
            comp_fld_t f_ds  = get_comp_fld(tid, "DS Node");
            comp_fld_t f_shp = get_comp_fld(tid, "Shape");
            comp_fld_t f_len = get_comp_fld(tid, "Conduit Length");
            if (f_len.idx < 0) f_len = get_comp_fld(tid, "Length");
            comp_fld_t f_ris = get_comp_fld(tid, "Rise");
            comp_fld_t f_spn = get_comp_fld(tid, "Span");
            comp_fld_t f_man = get_comp_fld(tid, "Manning's n");
            comp_fld_t f_z1  = get_comp_fld(tid, "US Elevation");
            comp_fld_t f_z2  = get_comp_fld(tid, "DS Elevation");
            comp_fld_t f_ke  = get_comp_fld(tid, "US Entrance Loss Coefficient");
            comp_fld_t f_kx  = get_comp_fld(tid, "DS Exit Loss Coefficient");
            for (int32_t i = 0; i < nrows; ++i) {
                const uint8_t *row = raw + (size_t)i * rsz;
                read_comp_str(row, f_nm,  names     + (size_t)i * 32, 32);
                read_comp_str(row, f_sys, sys_names + (size_t)i * 32, 32);
                read_comp_str(row, f_us,  us_node   + (size_t)i * 32, 32);
                read_comp_str(row, f_ds,  ds_node   + (size_t)i * 32, 32);
                read_comp_str(row, f_shp, shape     + (size_t)i * 16, 16);
                length[i] = read_comp_num(row, f_len, 100.0);
                rise[i]   = read_comp_num(row, f_ris, 2.0);
                span[i]   = read_comp_num(row, f_spn, 2.0);
                mann_n[i] = read_comp_num(row, f_man, 0.015);
                us_el[i]  = read_comp_num(row, f_z1,  0.0);
                ds_el[i]  = read_comp_num(row, f_z2,  0.0);
                ke_us[i]  = read_comp_num(row, f_ke,  0.5);
                kx_ds[i]  = read_comp_num(row, f_kx,  1.0);
            }
            out_n = nrows;
        }
        free(raw);
    }
    g_h5.H5Tclose(tid); g_h5.H5Sclose(sid); g_h5.H5Dclose(did);
    return out_n;
}

int32_t un_h5_read_pipe_inlet_attrs(int32_t fid, int32_t max_nodes, char *top_inlet64,
    char *side_inlet64, double *top_inlet_el, double *side_inlet_el) {
    if (fid < 0 || max_nodes <= 0) return 0;
    const char *dpath = path_exists(fid, "Geometry/Pipe Nodes/Attributes")
        ? "Geometry/Pipe Nodes/Attributes"
        : (path_exists(fid, "Geometry/Pipe Networks/Nodes/Attributes")
            ? "Geometry/Pipe Networks/Nodes/Attributes" : NULL);
    if (!dpath) return 0;
    hid_t did = g_h5.H5Dopen2(fid, dpath, H5P_DEFAULT);
    if (did < 0) return 0;
    hid_t sid = g_h5.H5Dget_space(did);
    hsize_t dims[4] = {0, 0, 0, 0};
    int nd = g_h5.H5Sget_simple_extent_ndims(sid);
    if (nd > 0 && nd <= 4) g_h5.H5Sget_simple_extent_dims(sid, dims, NULL);
    int32_t nrows = (int32_t)dims[0];
    if (nrows > max_nodes) nrows = max_nodes;
    hid_t tid = g_h5.H5Dget_type(did);
    size_t rsz = g_h5.H5Tget_size(tid);
    int32_t out_n = 0;
    if (nrows > 0 && rsz > 0) {
        uint8_t *raw = (uint8_t*)calloc((size_t)dims[0], rsz);
        if (raw && g_h5.H5Dread(did, tid, H5S_ALL, H5S_ALL, H5P_DEFAULT, raw) >= 0) {
            comp_fld_t f_tin = get_comp_fld(tid, "Top Inlet Type");
            comp_fld_t f_sin = get_comp_fld(tid, "Side Inlet Type");
            comp_fld_t f_tel = get_comp_fld(tid, "Top Inlet Elevation");
            comp_fld_t f_sel = get_comp_fld(tid, "Side Inlet Elevation");
            for (int32_t i = 0; i < nrows; ++i) {
                const uint8_t *row = raw + (size_t)i * rsz;
                read_comp_str(row, f_tin, top_inlet64  + (size_t)i * 64, 64);
                read_comp_str(row, f_sin, side_inlet64 + (size_t)i * 64, 64);
                top_inlet_el[i]  = read_comp_num(row, f_tel, -9999.0);
                side_inlet_el[i] = read_comp_num(row, f_sel, -9999.0);
            }
            out_n = nrows;
        }
        free(raw);
    }
    g_h5.H5Tclose(tid); g_h5.H5Sclose(sid); g_h5.H5Dclose(did);
    return out_n;
}

int32_t un_h5_read_top_inlet_defs(int32_t fid, int32_t max_defs, char *names64,
    double *orif_area, double *orif_cd, double *weir_len, double *weir_cd, int32_t *surch_only) {
    if (fid < 0 || max_defs <= 0) return 0;
    if (!path_exists(fid, "Geometry/Pipe Nodes/Top Inlets/Attributes")) return 0;
    hid_t did = g_h5.H5Dopen2(fid, "Geometry/Pipe Nodes/Top Inlets/Attributes", H5P_DEFAULT);
    if (did < 0) return 0;
    hid_t sid = g_h5.H5Dget_space(did);
    hsize_t dims[4] = {0, 0, 0, 0};
    int nd = g_h5.H5Sget_simple_extent_ndims(sid);
    if (nd > 0 && nd <= 4) g_h5.H5Sget_simple_extent_dims(sid, dims, NULL);
    int32_t nrows = (int32_t)dims[0];
    if (nrows > max_defs) nrows = max_defs;
    hid_t tid = g_h5.H5Dget_type(did);
    size_t rsz = g_h5.H5Tget_size(tid);
    int32_t out_n = 0;
    if (nrows > 0 && rsz > 0) {
        uint8_t *raw = (uint8_t*)calloc((size_t)dims[0], rsz);
        if (raw && g_h5.H5Dread(did, tid, H5S_ALL, H5S_ALL, H5P_DEFAULT, raw) >= 0) {
            comp_fld_t f_nm = get_comp_fld(tid, "Name");
            comp_fld_t f_oa = get_comp_fld(tid, "Orifice Area");
            comp_fld_t f_oc = get_comp_fld(tid, "Orifice Coef");
            comp_fld_t f_wl = get_comp_fld(tid, "Weir Length");
            comp_fld_t f_wc = get_comp_fld(tid, "Weir Coef");
            comp_fld_t f_so = get_comp_fld(tid, "Surcharge Only");
            for (int32_t i = 0; i < nrows; ++i) {
                const uint8_t *row = raw + (size_t)i * rsz;
                char sbuf[16] = "";
                read_comp_str(row, f_nm, names64 + (size_t)i * 64, 64);
                orif_area[i] = read_comp_num(row, f_oa, 1.0);
                orif_cd[i]   = read_comp_num(row, f_oc, 0.67);
                weir_len[i]  = read_comp_num(row, f_wl, 3.0);
                weir_cd[i]   = read_comp_num(row, f_wc, 3.0);
                if (f_so.idx >= 0 && f_so.mclass == 3) {
                    size_t ncp = f_so.sz < 15 ? f_so.sz : 15;
                    memcpy(sbuf, row + f_so.off, ncp); sbuf[ncp] = '\0';
                    surch_only[i] = (sbuf[0] == 'T' || sbuf[0] == 't' || sbuf[0] == '1') ? 1 : 0;
                } else {
                    surch_only[i] = (int32_t)llround(read_comp_num(row, f_so, 0.0)) ? 1 : 0;
                }
            }
            out_n = nrows;
        }
        free(raw);
    }
    g_h5.H5Tclose(tid); g_h5.H5Sclose(sid); g_h5.H5Dclose(did);
    return out_n;
}

int32_t un_h5_read_side_inlet_defs(int32_t fid, int32_t max_defs, char *names64,
    double *rise, double *span, double *orif_cd, double *weir_cd, int32_t *surch_only) {
    if (fid < 0 || max_defs <= 0) return 0;
    if (!path_exists(fid, "Geometry/Pipe Nodes/Side Inlets/Attributes")) return 0;
    hid_t did = g_h5.H5Dopen2(fid, "Geometry/Pipe Nodes/Side Inlets/Attributes", H5P_DEFAULT);
    if (did < 0) return 0;
    hid_t sid = g_h5.H5Dget_space(did);
    hsize_t dims[4] = {0, 0, 0, 0};
    int nd = g_h5.H5Sget_simple_extent_ndims(sid);
    if (nd > 0 && nd <= 4) g_h5.H5Sget_simple_extent_dims(sid, dims, NULL);
    int32_t nrows = (int32_t)dims[0];
    if (nrows > max_defs) nrows = max_defs;
    hid_t tid = g_h5.H5Dget_type(did);
    size_t rsz = g_h5.H5Tget_size(tid);
    int32_t out_n = 0;
    if (nrows > 0 && rsz > 0) {
        uint8_t *raw = (uint8_t*)calloc((size_t)dims[0], rsz);
        if (raw && g_h5.H5Dread(did, tid, H5S_ALL, H5S_ALL, H5P_DEFAULT, raw) >= 0) {
            comp_fld_t f_nm = get_comp_fld(tid, "Name");
            comp_fld_t f_ri = get_comp_fld(tid, "Rise");
            comp_fld_t f_sp = get_comp_fld(tid, "Span");
            comp_fld_t f_oc = get_comp_fld(tid, "Orifice Coef");
            comp_fld_t f_wc = get_comp_fld(tid, "Weir Coef");
            comp_fld_t f_so = get_comp_fld(tid, "Surcharge Only");
            for (int32_t i = 0; i < nrows; ++i) {
                const uint8_t *row = raw + (size_t)i * rsz;
                char sbuf[16] = "";
                read_comp_str(row, f_nm, names64 + (size_t)i * 64, 64);
                rise[i]    = read_comp_num(row, f_ri, 0.5);
                span[i]    = read_comp_num(row, f_sp, 3.0);
                orif_cd[i] = read_comp_num(row, f_oc, 0.67);
                weir_cd[i] = read_comp_num(row, f_wc, 3.0);
                if (f_so.idx >= 0 && f_so.mclass == 3) {
                    size_t ncp = f_so.sz < 15 ? f_so.sz : 15;
                    memcpy(sbuf, row + f_so.off, ncp); sbuf[ncp] = '\0';
                    surch_only[i] = (sbuf[0] == 'T' || sbuf[0] == 't' || sbuf[0] == '1') ? 1 : 0;
                } else {
                    surch_only[i] = (int32_t)llround(read_comp_num(row, f_so, 0.0)) ? 1 : 0;
                }
            }
            out_n = nrows;
        }
        free(raw);
    }
    g_h5.H5Tclose(tid); g_h5.H5Sclose(sid); g_h5.H5Dclose(did);
    return out_n;
}

/* Match pipe_property_t. HDF5 maps the named members, including files with
 * a different byte order, field order or padding in the compound records. */
typedef struct {
    int32_t info;
    int32_t conduit;
    double elevation;
} pipe_property_t;

int32_t un_h5_read_pipe_properties(int32_t fid, const char *path, int32_t len,
                                   int32_t faces, int32_t count, pipe_property_t *rows) {
    if (fid < 0 || count <= 0 || !rows) return -1;
    char name[512];
    fort_to_cstr(path, len, name, sizeof(name));
    hid_t dataset = g_h5.H5Dopen2(fid, name, H5P_DEFAULT);
    if (dataset < 0) return -1;
    hid_t space = g_h5.H5Dget_space(dataset);
    hid_t type = g_h5.H5Dget_type(dataset);
    hid_t memory = g_h5.H5Tcreate(H5T_COMPOUND, sizeof(*rows));
    hsize_t n = 0;
    int32_t result = -1;
    const char *level = faces ? "Elevation" : "Min Elevation";
    if (space < 0 || type < 0 || memory < 0 ||
        g_h5.H5Sget_simple_extent_ndims(space) != 1 ||
        g_h5.H5Sget_simple_extent_dims(space, &n, NULL) < 0 || n != (hsize_t)count) goto done;
    if (g_h5.H5Tget_member_index(type, "Info Index") < 0 || g_h5.H5Tget_member_index(type, level) < 0 ||
        g_h5.H5Tinsert(memory, "Info Index", offsetof(pipe_property_t, info), g_h5.T_NATIVE_INT32) < 0 ||
        g_h5.H5Tinsert(memory, level, offsetof(pipe_property_t, elevation), g_h5.T_NATIVE_DOUBLE) < 0) goto done;
    if (faces && (g_h5.H5Tget_member_index(type, "Conduit Index") < 0 ||
        g_h5.H5Tinsert(memory, "Conduit Index", offsetof(pipe_property_t, conduit), g_h5.T_NATIVE_INT32) < 0)) goto done;
    if (g_h5.H5Dread(dataset, memory, H5S_ALL, H5S_ALL, H5P_DEFAULT, rows) >= 0) result = count;
done:
    if (memory >= 0) g_h5.H5Tclose(memory);
    if (type >= 0) g_h5.H5Tclose(type);
    if (space >= 0) g_h5.H5Sclose(space);
    g_h5.H5Dclose(dataset);
    return result;
}

int32_t un_h5_read_pipe_net_map(int32_t fid, const char *net_name, int32_t nlen,
    int32_t max_nodes, int32_t max_cond,
    int32_t *n_node_idx, int32_t *node_idx,
    int32_t *n_cond_idx, int32_t *cond_idx,
    int32_t *n_conn, int32_t *conn_node_id, int32_t *conn_area_id, int32_t *conn_cell_id) {
    *n_node_idx = 0; *n_cond_idx = 0; *n_conn = 0;
    if (fid < 0 || !net_name || nlen <= 0) return -1;
    char nm[128], pbuf[256];
    fort_to_cstr(net_name, nlen, nm, sizeof(nm));

    snprintf(pbuf, sizeof(pbuf), "Geometry/Pipe Networks/%s/Node Indices", nm);
    if (path_exists(fid, pbuf)) {
        int32_t nd = 0, d0 = 0, d1 = 0;
        if (un_h5_ds_dims(fid, pbuf, (int32_t)strlen(pbuf), &nd, &d0, &d1) == 0 && d0 > 0) {
            int32_t n = d0 < max_nodes ? d0 : max_nodes;
            if (un_h5_read_i32(fid, pbuf, (int32_t)strlen(pbuf), node_idx, n) >= 0) {
                for (int32_t i = 0; i < n; ++i) node_idx[i] += 1;
                *n_node_idx = n;
            }
        }
    }

    snprintf(pbuf, sizeof(pbuf), "Geometry/Pipe Networks/%s/Conduit Indices", nm);
    if (path_exists(fid, pbuf)) {
        int32_t nd = 0, d0 = 0, d1 = 0;
        if (un_h5_ds_dims(fid, pbuf, (int32_t)strlen(pbuf), &nd, &d0, &d1) == 0 && d0 > 0) {
            int32_t n = d0 < max_cond ? d0 : max_cond;
            if (un_h5_read_i32(fid, pbuf, (int32_t)strlen(pbuf), cond_idx, n) >= 0) {
                for (int32_t i = 0; i < n; ++i) cond_idx[i] += 1;
                *n_cond_idx = n;
            }
        }
    }

    snprintf(pbuf, sizeof(pbuf), "Geometry/Pipe Networks/%s/Node Surface Connectivity", nm);
    if (path_exists(fid, pbuf)) {
        hid_t did = g_h5.H5Dopen2(fid, pbuf, H5P_DEFAULT);
        if (did >= 0) {
            hid_t sid = g_h5.H5Dget_space(did);
            hsize_t dims[4] = {0, 0, 0, 0};
            int nd = g_h5.H5Sget_simple_extent_ndims(sid);
            if (nd > 0 && nd <= 4) g_h5.H5Sget_simple_extent_dims(sid, dims, NULL);
            int32_t nrows = (int32_t)dims[0];
            if (nrows > max_nodes) nrows = max_nodes;
            hid_t tid = g_h5.H5Dget_type(did);
            size_t rsz = g_h5.H5Tget_size(tid);
            if (nrows > 0 && rsz > 0) {
                uint8_t *raw = (uint8_t*)calloc((size_t)dims[0], rsz);
                if (raw && g_h5.H5Dread(did, tid, H5S_ALL, H5S_ALL, H5P_DEFAULT, raw) >= 0) {
                    comp_fld_t f_nid = get_comp_fld(tid, "Node ID");
                    comp_fld_t f_lay = get_comp_fld(tid, "Layer");
                    comp_fld_t f_lid = get_comp_fld(tid, "Layer ID");
                    comp_fld_t f_sid = get_comp_fld(tid, "Sublayer ID");
                    int32_t out_k = 0;
                    for (int32_t i = 0; i < nrows; ++i) {
                        const uint8_t *row = raw + (size_t)i * rsz;
                        char lay[32] = "";
                        if (f_lay.idx >= 0 && f_lay.mclass == 3) {
                            size_t ncp = f_lay.sz < 31 ? f_lay.sz : 31;
                            memcpy(lay, row + f_lay.off, ncp); lay[ncp] = '\0';
                        }
                        int32_t nid = (int32_t)llround(read_comp_num(row, f_nid, -1.0));
                        int32_t lid = (int32_t)llround(read_comp_num(row, f_lid, -1.0));
                        int32_t sub = (int32_t)llround(read_comp_num(row, f_sid, -1.0));
                        if (nid >= 0 && lid >= 0 && sub >= 0 && strstr(lay, "2D") != NULL) {
                            conn_node_id[out_k] = nid + 1;
                            conn_area_id[out_k] = lid + 1;
                            conn_cell_id[out_k] = sub + 1;
                            out_k++;
                        }
                    }
                    *n_conn = out_k;
                }
                free(raw);
            }
            g_h5.H5Tclose(tid); g_h5.H5Sclose(sid); g_h5.H5Dclose(did);
        }
    }
    return 0;
}

int32_t un_h5_read_pipe_conduit_flags(int32_t fid, int32_t max_cond,
    double *us_off, double *ds_off, int32_t *flap_gate) {
    if (fid < 0 || max_cond <= 0) return 0;
    const char *dpath = path_exists(fid, "Geometry/Pipe Conduits/Attributes")
        ? "Geometry/Pipe Conduits/Attributes" : NULL;
    if (!dpath) return 0;
    hid_t did = g_h5.H5Dopen2(fid, dpath, H5P_DEFAULT);
    if (did < 0) return 0;
    hid_t sid = g_h5.H5Dget_space(did);
    hsize_t dims[4] = {0, 0, 0, 0};
    int nd = g_h5.H5Sget_simple_extent_ndims(sid);
    if (nd > 0 && nd <= 4) g_h5.H5Sget_simple_extent_dims(sid, dims, NULL);
    int32_t nrows = (int32_t)dims[0];
    if (nrows > max_cond) nrows = max_cond;
    hid_t tid = g_h5.H5Dget_type(did);
    size_t rsz = g_h5.H5Tget_size(tid);
    int32_t out_n = 0;
    if (nrows > 0 && rsz > 0) {
        uint8_t *raw = (uint8_t*)calloc((size_t)dims[0], rsz);
        if (raw && g_h5.H5Dread(did, tid, H5S_ALL, H5S_ALL, H5P_DEFAULT, raw) >= 0) {
            comp_fld_t f_uo = get_comp_fld(tid, "US Offset");
            comp_fld_t f_do = get_comp_fld(tid, "DS Offset");
            comp_fld_t f_fg = get_comp_fld(tid, "DS Flap Gate");
            for (int32_t i = 0; i < nrows; ++i) {
                const uint8_t *row = raw + (size_t)i * rsz;
                us_off[i] = read_comp_num(row, f_uo, 0.0);
                ds_off[i] = read_comp_num(row, f_do, 0.0);
                if (f_fg.idx >= 0 && f_fg.mclass == 0 && f_fg.sz == 1) {
                    flap_gate[i] = (int32_t)(row[f_fg.off] ? 1 : 0);
                } else {
                    flap_gate[i] = (int32_t)llround(read_comp_num(row, f_fg, 0.0)) ? 1 : 0;
                }
            }
            out_n = nrows;
        }
        free(raw);
    }
    g_h5.H5Tclose(tid); g_h5.H5Sclose(sid); g_h5.H5Dclose(did);
    return out_n;
}

/* ---- XS ICS-to-Geometry Permutation & Structure Detail Readers ---- */

static int parse_num_str(const char *s, double *out_v) {
    char *endp = NULL;
    if (!s || !*s) return 0;
    double v = strtod(s, &endp);
    if (endp == s) return 0;
    while (*endp == ' ' || *endp == '\t') endp++;
    if (*endp != '\0') return 0;
    *out_v = v;
    return 1;
}

int32_t un_h5_read_xs_ics_map(int32_t fid, int32_t nxs, int32_t *geom_of_ics) {
    if (fid < 0 || nxs <= 0 || !geom_of_ics) return -1;
    for (int32_t i = 0; i < nxs; ++i) geom_of_ics[i] = i + 1;
    if (!path_exists(fid, "Geometry/GeomPreprocess/NODE2ICS/ICS2NODE") ||
        !path_exists(fid, "Geometry/GeomPreprocess/Node Info/Node Attributes") ||
        !path_exists(fid, "Geometry/Cross Sections/Attributes")) {
        return 0;
    }

    int32_t nd_ics = 0, d0_ics = 0, d1_ics = 0;
    if (un_h5_ds_dims(fid, "Geometry/GeomPreprocess/NODE2ICS/ICS2NODE",
                      (int32_t)strlen("Geometry/GeomPreprocess/NODE2ICS/ICS2NODE"),
                      &nd_ics, &d0_ics, &d1_ics) < 0 || d0_ics <= 0) {
        return 0;
    }
    int32_t cap_ics = d0_ics > nxs ? d0_ics : nxs;
    int32_t *ics2node = (int32_t*)calloc((size_t)cap_ics, sizeof(int32_t));
    if (!ics2node) return -1;
    if (un_h5_read_i32(fid, "Geometry/GeomPreprocess/NODE2ICS/ICS2NODE",
                        (int32_t)strlen("Geometry/GeomPreprocess/NODE2ICS/ICS2NODE"),
                        ics2node, cap_ics) < 0) {
        free(ics2node);
        return 0;
    }

    /* Read XS Attributes (River, Reach, RS) */
    hid_t did_x = g_h5.H5Dopen2(fid, "Geometry/Cross Sections/Attributes", H5P_DEFAULT);
    hid_t did_n = g_h5.H5Dopen2(fid, "Geometry/GeomPreprocess/Node Info/Node Attributes", H5P_DEFAULT);
    if (did_x < 0 || did_n < 0) {
        if (did_x >= 0) g_h5.H5Dclose(did_x);
        if (did_n >= 0) g_h5.H5Dclose(did_n);
        free(ics2node);
        return 0;
    }

    hid_t sid_n = g_h5.H5Dget_space(did_n);
    hsize_t ndims_n[4] = {0, 0, 0, 0};
    int nd_n = g_h5.H5Sget_simple_extent_ndims(sid_n);
    if (nd_n > 0 && nd_n <= 4) g_h5.H5Sget_simple_extent_dims(sid_n, ndims_n, NULL);
    int32_t nnode = (int32_t)ndims_n[0];

    hid_t tid_x = g_h5.H5Dget_type(did_x);
    size_t rsz_x = g_h5.H5Tget_size(tid_x);
    hid_t tid_n = g_h5.H5Dget_type(did_n);
    size_t rsz_n = g_h5.H5Tget_size(tid_n);

    uint8_t *raw_x = (uint8_t*)calloc((size_t)nxs, rsz_x > 0 ? rsz_x : 1);
    uint8_t *raw_n = (uint8_t*)calloc((size_t)(nnode > 0 ? nnode : 1), rsz_n > 0 ? rsz_n : 1);
    if (raw_x && raw_n && nnode > 0 &&
        g_h5.H5Dread(did_x, tid_x, H5S_ALL, H5S_ALL, H5P_DEFAULT, raw_x) >= 0 &&
        g_h5.H5Dread(did_n, tid_n, H5S_ALL, H5S_ALL, H5P_DEFAULT, raw_n) >= 0) {
        comp_fld_t x_riv = get_comp_fld(tid_x, "River");
        comp_fld_t x_rch = get_comp_fld(tid_x, "Reach");
        comp_fld_t x_rs  = get_comp_fld(tid_x, "RS");
        comp_fld_t n_riv = get_comp_fld(tid_n, "River");
        comp_fld_t n_rch = get_comp_fld(tid_n, "Reach");
        comp_fld_t n_sta = get_comp_fld(tid_n, "Station");

        char *xriv = (char*)calloc((size_t)nxs * 32, 1);
        char *xrch = (char*)calloc((size_t)nxs * 32, 1);
        char *xrs  = (char*)calloc((size_t)nxs * 16, 1);
        double *xrs_v = (double*)calloc((size_t)nxs, sizeof(double));
        int *xrs_num = (int*)calloc((size_t)nxs, sizeof(int));
        if (xriv && xrch && xrs && xrs_v && xrs_num) {
            for (int32_t g = 0; g < nxs; ++g) {
                const uint8_t *rx = raw_x + (size_t)g * rsz_x;
                if (x_riv.idx >= 0) trim_right_copy(xriv + g*32, 32, (const char*)(rx + x_riv.off), x_riv.sz);
                if (x_rch.idx >= 0) trim_right_copy(xrch + g*32, 32, (const char*)(rx + x_rch.off), x_rch.sz);
                if (x_rs.idx  >= 0) trim_right_copy(xrs  + g*16, 16, (const char*)(rx + x_rs.off),  x_rs.sz);
                xrs_num[g] = parse_num_str(xrs + g*16, &xrs_v[g]);
            }
            for (int32_t ics = 0; ics < nxs; ++ics) {
                int32_t ni = ics2node[ics] - 1;
                if (ni < 0 || ni >= nnode) continue;
                const uint8_t *rn = raw_n + (size_t)ni * rsz_n;
                char nriv[32] = "", nrch[32] = "", nsta[16] = "";
                if (n_riv.idx >= 0) trim_right_copy(nriv, sizeof(nriv), (const char*)(rn + n_riv.off), n_riv.sz);
                if (n_rch.idx >= 0) trim_right_copy(nrch, sizeof(nrch), (const char*)(rn + n_rch.off), n_rch.sz);
                if (n_sta.idx >= 0) trim_right_copy(nsta, sizeof(nsta), (const char*)(rn + n_sta.off), n_sta.sz);
                double nsta_v = 0.0;
                int nsta_num = parse_num_str(nsta, &nsta_v);
                for (int32_t g = 0; g < nxs; ++g) {
                    if (_stricmp(nriv, xriv + g*32) == 0 && _stricmp(nrch, xrch + g*32) == 0) {
                        if (_stricmp(nsta, xrs + g*16) == 0 ||
                            (nsta_num && xrs_num[g] && fabs(nsta_v - xrs_v[g]) < 1.0e-4)) {
                            geom_of_ics[ics] = g + 1;
                            break;
                        }
                    }
                }
            }
        }
        free(xriv); free(xrch); free(xrs); free(xrs_v); free(xrs_num);
    }
    free(raw_x); free(raw_n);
    g_h5.H5Tclose(tid_n); g_h5.H5Sclose(sid_n); g_h5.H5Dclose(did_n);
    g_h5.H5Tclose(tid_x); g_h5.H5Dclose(did_x);
    free(ics2node);
    return 0;
}

int32_t un_h5_read_struct_extra(int32_t fid, int32_t nst, char *groupnames,
                                  int32_t *flap_gates, int32_t *n_gate_grp, int32_t *lw_span_mult) {
    if (fid < 0 || nst <= 0) return -1;
    for (int32_t i = 0; i < nst; ++i) {
        cstr_to_fort("", groupnames + (size_t)i * 64, 64);
        flap_gates[i] = 0; n_gate_grp[i] = 0; lw_span_mult[i] = 0;
    }
    if (!path_exists(fid, "Geometry/Structures/Attributes")) return 0;
    hid_t did = g_h5.H5Dopen2(fid, "Geometry/Structures/Attributes", H5P_DEFAULT);
    if (did < 0) return -1;
    hid_t tid = g_h5.H5Dget_type(did);
    size_t rsz = g_h5.H5Tget_size(tid);
    uint8_t *raw = (uint8_t*)calloc((size_t)nst, rsz > 0 ? rsz : 1);
    if (raw && g_h5.H5Dread(did, tid, H5S_ALL, H5S_ALL, H5P_DEFAULT, raw) >= 0) {
        comp_fld_t f_gn = get_comp_fld(tid, "Groupname");
        comp_fld_t f_fg = get_comp_fld(tid, "Culverts Flap Gates");
        comp_fld_t f_gg = get_comp_fld(tid, "Gate Groups");
        comp_fld_t f_sp = get_comp_fld(tid, "LW Span Multiple");
        for (int32_t i = 0; i < nst; ++i) {
            const uint8_t *row = raw + (size_t)i * rsz;
            read_comp_str(row, f_gn, groupnames + (size_t)i * 64, 64);
            flap_gates[i]   = (int32_t)llround(read_comp_num(row, f_fg, 0.0));
            n_gate_grp[i]   = (int32_t)llround(read_comp_num(row, f_gg, 0.0));
            lw_span_mult[i] = (int32_t)llround(read_comp_num(row, f_sp, 0.0));
        }
    }
    free(raw); g_h5.H5Tclose(tid); g_h5.H5Dclose(did);
    return 0;
}

int32_t un_h5_read_struct_lw_dist(int32_t fid, int32_t nst, float *lw_hw_dist) {
    if (fid < 0 || nst <= 0) return -1;
    for (int32_t i = 0; i < nst; ++i) lw_hw_dist[i] = 0.0f;
    if (!path_exists(fid, "Geometry/Structures/Attributes")) return 0;
    hid_t did = g_h5.H5Dopen2(fid, "Geometry/Structures/Attributes", H5P_DEFAULT);
    if (did < 0) return -1;
    hid_t tid = g_h5.H5Dget_type(did);
    size_t rsz = g_h5.H5Tget_size(tid);
    uint8_t *raw = (uint8_t*)calloc((size_t)nst, rsz > 0 ? rsz : 1);
    if (raw && g_h5.H5Dread(did, tid, H5S_ALL, H5S_ALL, H5P_DEFAULT, raw) >= 0) {
        comp_fld_t f_hd = get_comp_fld(tid, "LW HW Distance");
        for (int32_t i = 0; i < nst; ++i) {
            const uint8_t *row = raw + (size_t)i * rsz;
            double v = read_comp_num(row, f_hd, 0.0);
            lw_hw_dist[i] = (v == v && v >= 0.0) ? (float)v : 0.0f;
        }
    }
    free(raw); g_h5.H5Tclose(tid); g_h5.H5Dclose(did);
    return 0;
}

int32_t un_h5_read_struct_profiles_full(int32_t fid, int32_t nst, int32_t max_pts,
                                          int32_t *prof_start, int32_t *prof_cnt,
                                          float *prof_sta, float *prof_elev, int32_t *out_npts) {
    if (fid < 0 || nst <= 0 || max_pts <= 0) return -1;
    *out_npts = 0;
    for (int32_t i = 0; i < nst; ++i) { prof_start[i] = 1; prof_cnt[i] = 0; }
    if (!path_exists(fid, "Geometry/Structures/Table Info") ||
        !path_exists(fid, "Geometry/Structures/Profile Data")) return 0;

    hid_t did_pd = g_h5.H5Dopen2(fid, "Geometry/Structures/Profile Data", H5P_DEFAULT);
    if (did_pd < 0) return -1;
    hid_t sid_pd = g_h5.H5Dget_space(did_pd);
    hsize_t dims_pd[4] = {0, 0, 0, 0};
    int nd_pd = g_h5.H5Sget_simple_extent_ndims(sid_pd);
    if (nd_pd > 0 && nd_pd <= 4) g_h5.H5Sget_simple_extent_dims(sid_pd, dims_pd, NULL);
    int32_t npd = (int32_t)dims_pd[0];
    int32_t ncol_pd = (nd_pd >= 2) ? (int32_t)dims_pd[1] : 2;
    float *pd = NULL;
    if (npd > 0 && ncol_pd >= 2) {
        pd = (float*)calloc((size_t)npd * (size_t)ncol_pd, sizeof(float));
        if (pd) g_h5.H5Dread(did_pd, g_h5.T_NATIVE_FLOAT, H5S_ALL, H5S_ALL, H5P_DEFAULT, pd);
    }
    g_h5.H5Sclose(sid_pd); g_h5.H5Dclose(did_pd);
    if (!pd) return 0;

    hid_t did_ti = g_h5.H5Dopen2(fid, "Geometry/Structures/Table Info", H5P_DEFAULT);
    if (did_ti < 0) { free(pd); return 0; }
    hid_t tid_ti = g_h5.H5Dget_type(did_ti);
    hid_t sid_ti = g_h5.H5Dget_space(did_ti);
    hsize_t dims_ti[4] = {0, 0, 0, 0};
    int nd_ti = g_h5.H5Sget_simple_extent_ndims(sid_ti);
    if (nd_ti > 0 && nd_ti <= 4) g_h5.H5Sget_simple_extent_dims(sid_ti, dims_ti, NULL);
    int32_t nti = (int32_t)dims_ti[0];
    if (nti > nst) nti = nst;

    int i_cl_idx = g_h5.H5Tget_member_index(tid_ti, "Centerline Profile (Index)");
    int i_cl_cnt = g_h5.H5Tget_member_index(tid_ti, "Centerline Profile (Count)");
    int i_wr_idx = g_h5.H5Tget_member_index(tid_ti, "US BR Weir Profile (Index)");
    int i_wr_cnt = g_h5.H5Tget_member_index(tid_ti, "US BR Weir Profile (Count)");
    hid_t mem = g_h5.H5Tcreate(H5T_COMPOUND, 16);
    if (i_cl_idx >= 0) g_h5.H5Tinsert(mem, "Centerline Profile (Index)", 0,  g_h5.T_NATIVE_INT32);
    if (i_cl_cnt >= 0) g_h5.H5Tinsert(mem, "Centerline Profile (Count)", 4,  g_h5.T_NATIVE_INT32);
    if (i_wr_idx >= 0) g_h5.H5Tinsert(mem, "US BR Weir Profile (Index)", 8,  g_h5.T_NATIVE_INT32);
    if (i_wr_cnt >= 0) g_h5.H5Tinsert(mem, "US BR Weir Profile (Count)", 12, g_h5.T_NATIVE_INT32);

    int32_t *tbuf = (int32_t*)calloc((size_t)(dims_ti[0] > 0 ? dims_ti[0] : 1) * 4, sizeof(int32_t));
    int32_t cursor = 0;
    if (tbuf && dims_ti[0] > 0 && g_h5.H5Dread(did_ti, mem, H5S_ALL, H5S_ALL, H5P_DEFAULT, tbuf) >= 0) {
        for (int32_t i = 0; i < nti; ++i) {
            int32_t idx = tbuf[i*4 + 0];
            int32_t cnt = tbuf[i*4 + 1];
            if (cnt <= 0) { idx = tbuf[i*4 + 2]; cnt = tbuf[i*4 + 3]; }
            if (cnt > 0 && idx >= 0 && idx + cnt <= npd && cursor + cnt <= max_pts) {
                prof_start[i] = cursor + 1;
                prof_cnt[i]   = cnt;
                for (int32_t k = 0; k < cnt; ++k) {
                    prof_sta[cursor + k]  = pd[(idx + k) * ncol_pd + 0];
                    prof_elev[cursor + k] = pd[(idx + k) * ncol_pd + 1];
                }
                cursor += cnt;
            }
        }
    }
    *out_npts = cursor;
    free(tbuf); free(pd);
    g_h5.H5Tclose(mem); g_h5.H5Sclose(sid_ti); g_h5.H5Tclose(tid_ti); g_h5.H5Dclose(did_ti);
    return 0;
}

int32_t un_h5_read_struct_proptab(int32_t fid, const char *groupname, int32_t glen,
                                    int32_t max_rows, int32_t max_vals,
                                    int32_t *n_curves, int32_t *info_idx, int32_t *info_cnt,
                                    float *vals_q, float *vals_hw, int32_t *n_vals) {
    char gbuf[128], ipath[256], vpath[256];
    *n_curves = 0; *n_vals = 0;
    if (fid < 0 || !groupname || glen <= 0) return -1;
    fort_to_cstr(groupname, glen, gbuf, sizeof(gbuf));
    if (gbuf[0] == '\0') return -1;
    snprintf(ipath, sizeof(ipath), "Geometry/Structures/Property Tables/%s/Info", gbuf);
    snprintf(vpath, sizeof(vpath), "Geometry/Structures/Property Tables/%s/Values", gbuf);
    if (!path_exists(fid, ipath) || !path_exists(fid, vpath)) return -1;

    int32_t nd_i = 0, d0_i = 0, d1_i = 0;
    int32_t nd_v = 0, d0_v = 0, d1_v = 0;
    if (un_h5_ds_dims(fid, ipath, (int32_t)strlen(ipath), &nd_i, &d0_i, &d1_i) < 0) return -1;
    if (un_h5_ds_dims(fid, vpath, (int32_t)strlen(vpath), &nd_v, &d0_v, &d1_v) < 0) return -1;
    if (d0_i <= 0 || d0_i > max_rows || d1_i < 2 || d0_v <= 0 || d0_v > max_vals || d1_v < 2) return -1;

    int32_t *ibuf = (int32_t*)calloc((size_t)d0_i * (size_t)d1_i, sizeof(int32_t));
    float *vbuf = (float*)calloc((size_t)d0_v * (size_t)d1_v, sizeof(float));
    if (!ibuf || !vbuf) { free(ibuf); free(vbuf); return -1; }
    int rc1 = un_h5_read_i32(fid, ipath, (int32_t)strlen(ipath), ibuf, d0_i * d1_i);
    int rc2 = un_h5_read_f32(fid, vpath, (int32_t)strlen(vpath), vbuf, d0_v * d1_v);
    if (rc1 >= 0 && rc2 >= 0) {
        for (int32_t r = 0; r < d0_i; ++r) {
            info_idx[r] = ibuf[r * d1_i + 0];
            info_cnt[r] = ibuf[r * d1_i + 1];
        }
        for (int32_t r = 0; r < d0_v; ++r) {
            vals_q[r]  = vbuf[r * d1_v + 0];
            vals_hw[r] = vbuf[r * d1_v + 1];
        }
        *n_curves = d0_i;
        *n_vals   = d0_v;
    }
    free(ibuf); free(vbuf);
    return (*n_curves > 0 && *n_vals > 0) ? 0 : -1;
}

/* Match a gate centerline to its parent group and the two areas by ID.
 * A connection name alone is ambiguous when several structures share a gate name. */
static uint8_t *read_gate_table(hid_t fid, const char *path, int32_t count, hid_t *type) {
    *type = -1;
    hid_t ds = g_h5.H5Dopen2(fid, path, H5P_DEFAULT);
    if (ds < 0) return NULL;
    hid_t space = g_h5.H5Dget_space(ds);
    hsize_t rows = 0;
    uint8_t *data = NULL;
    if (space >= 0 && g_h5.H5Sget_simple_extent_ndims(space) == 1 &&
        g_h5.H5Sget_simple_extent_dims(space, &rows, NULL) >= 0 && rows == (hsize_t)count) {
        *type = g_h5.H5Dget_type(ds);
        if (*type >= 0) {
            data = calloc(rows, g_h5.H5Tget_size(*type));
            if (data && g_h5.H5Dread(ds, *type, H5S_ALL, H5S_ALL, H5P_DEFAULT, data) < 0) {
                free(data);
                data = NULL;
            }
        }
    }
    if (space >= 0) g_h5.H5Sclose(space);
    g_h5.H5Dclose(ds);
    return data;
}

int32_t un_h5_gate_locations(int32_t fid, int32_t structures, int32_t openings,
                             char *names, char *upstream, char *downstream,
                             int32_t *structure_id, int32_t *group_id) {
    hid_t st, op;
    uint8_t *attrs = read_gate_table(fid, "Geometry/Structures/Attributes", structures, &st);
    uint8_t *links = read_gate_table(fid, "Geometry/Structures/Gate Groups/Openings/Attributes", openings, &op);
    int32_t rc = -1;
    if (attrs && links) {
        comp_fld_t name = get_comp_fld(st, "Connection");
        comp_fld_t us = get_comp_fld(st, "US SA/2D");
        comp_fld_t ds = get_comp_fld(st, "DS SA/2D");
        comp_fld_t parent = get_comp_fld(op, "Structure ID");
        comp_fld_t group = get_comp_fld(op, "Gate Group ID");
        for (int32_t i = 0; i < structures; ++i) {
            const uint8_t *row = attrs + (size_t)i * g_h5.H5Tget_size(st);
            read_comp_str(row, name, names + 32*i, 32);
            read_comp_str(row, us, upstream + 16*i, 16);
            read_comp_str(row, ds, downstream + 16*i, 16);
        }
        for (int32_t i = 0; i < openings; ++i) {
            const uint8_t *row = links + (size_t)i * g_h5.H5Tget_size(op);
            structure_id[i] = (int32_t)read_comp_num(row, parent, -1) + 1;
            group_id[i] = (int32_t)read_comp_num(row, group, -1) + 1;
        }
        rc = 0;
    }
    free(attrs);
    free(links);
    if (st >= 0) g_h5.H5Tclose(st);
    if (op >= 0) g_h5.H5Tclose(op);
    return rc;
}

int32_t un_h5_read_gate_groups(int32_t fid, int32_t max_gg, int32_t *out_ngg,
                                 int32_t *str_id, char *names, int32_t *openings, int32_t *method,
                                 float *width, float *height, float *invert,
                                 float *sluice_cd, float *radial_cd, float *orif_cd, float *weir_cd,
                                 float *open_exp, float *head_exp, int32_t *head_reference) {
    *out_ngg = 0;
    if (fid < 0 || max_gg <= 0) return -1;
    if (!path_exists(fid, "Geometry/Structures/Gate Groups/Attributes")) return 0;
    hid_t did = g_h5.H5Dopen2(fid, "Geometry/Structures/Gate Groups/Attributes", H5P_DEFAULT);
    if (did < 0) return 0;
    hid_t sid = g_h5.H5Dget_space(did);
    hsize_t dims[4] = {0, 0, 0, 0};
    int nd = g_h5.H5Sget_simple_extent_ndims(sid);
    if (nd > 0 && nd <= 4) g_h5.H5Sget_simple_extent_dims(sid, dims, NULL);
    int32_t nrows = (int32_t)dims[0];
    if (nrows > max_gg) nrows = max_gg;
    hid_t tid = g_h5.H5Dget_type(did);
    size_t rsz = g_h5.H5Tget_size(tid);
    if (nrows > 0 && rsz > 0) {
        uint8_t *raw = (uint8_t*)calloc((size_t)dims[0], rsz);
        if (raw && g_h5.H5Dread(did, tid, H5S_ALL, H5S_ALL, H5P_DEFAULT, raw) >= 0) {
            comp_fld_t f_sid = get_comp_fld(tid, "Structure ID");
            comp_fld_t f_nm  = get_comp_fld(tid, "Name");
            comp_fld_t f_op  = get_comp_fld(tid, "Openings");
            comp_fld_t f_md  = get_comp_fld(tid, "Method");
            comp_fld_t f_w   = get_comp_fld(tid, "Width");
            comp_fld_t f_h   = get_comp_fld(tid, "Height");
            comp_fld_t f_inv = get_comp_fld(tid, "Invert");
            comp_fld_t f_sc  = get_comp_fld(tid, "Sluice Coef");
            comp_fld_t f_rc  = get_comp_fld(tid, "Radial Coef");
            comp_fld_t f_oc  = get_comp_fld(tid, "Orifice Coef");
            comp_fld_t f_wc  = get_comp_fld(tid, "Weir Coef");
            comp_fld_t f_oe  = get_comp_fld(tid, "Open Exponent");
            comp_fld_t f_he  = get_comp_fld(tid, "Head Exponent");
            comp_fld_t f_hr  = get_comp_fld(tid, "Head Reference");
            for (int32_t i = 0; i < nrows; ++i) {
                const uint8_t *row = raw + (size_t)i * rsz;
                str_id[i]   = (int32_t)llround(read_comp_num(row, f_sid, 0.0)) + 1;
                read_comp_str(row, f_nm, names + (size_t)i * 32, 32);
                openings[i] = (int32_t)llround(read_comp_num(row, f_op, 1.0));
                method[i]   = (int32_t)llround(read_comp_num(row, f_md, 1.0));
                width[i]    = (float)read_comp_num(row, f_w,   10.0);
                height[i]   = (float)read_comp_num(row, f_h,   10.0);
                invert[i]   = (float)read_comp_num(row, f_inv, 0.0);
                sluice_cd[i]= (float)read_comp_num(row, f_sc,  0.68);
                radial_cd[i]= (float)read_comp_num(row, f_rc,  0.68);
                orif_cd[i]  = (float)read_comp_num(row, f_oc,  0.80);
                weir_cd[i]  = (float)read_comp_num(row, f_wc,  3.10);
                open_exp[i] = (float)read_comp_num(row, f_oe,  1.0);
                head_exp[i] = (float)read_comp_num(row, f_he,  0.5);
                if (head_reference) {
                    const double ref = read_comp_num(row, f_hr, -1.0);
                    head_reference[i] = (ref == 0.0 || ref == 1.0) ? (int32_t)ref : -1;
                }
            }
            *out_ngg = nrows;
        }
        free(raw);
    }
    g_h5.H5Tclose(tid); g_h5.H5Sclose(sid); g_h5.H5Dclose(did);
    return 0;
}

int32_t un_h5_read_culvert_groups(
    int32_t fid, int32_t max_cg, int32_t *out_ncg,
    int32_t *str_id, int32_t *shape, int32_t *nbar,
    float *rise, float *span, float *len, float *mann,
    float *ke, float *kx, float *z_us, float *z_ds) {
    *out_ncg = 0;
    if (fid < 0 || max_cg <= 0) return -1;
    if (!path_exists(fid, "Geometry/Structures/Culvert Groups/Attributes")) return 0;
    hid_t did = g_h5.H5Dopen2(fid, "Geometry/Structures/Culvert Groups/Attributes", H5P_DEFAULT);
    if (did < 0) return 0;
    hid_t sid = g_h5.H5Dget_space(did);
    hsize_t dims[4] = {0, 0, 0, 0};
    int nd = g_h5.H5Sget_simple_extent_ndims(sid);
    if (nd > 0 && nd <= 4) g_h5.H5Sget_simple_extent_dims(sid, dims, NULL);
    int32_t nrows = (int32_t)dims[0];
    if (nrows > max_cg) nrows = max_cg;
    hid_t tid = g_h5.H5Dget_type(did);
    size_t rsz = g_h5.H5Tget_size(tid);
    if (nrows > 0 && rsz > 0) {
        uint8_t *raw = (uint8_t*)calloc((size_t)dims[0], rsz);
        if (raw && g_h5.H5Dread(did, tid, H5S_ALL, H5S_ALL, H5P_DEFAULT, raw) >= 0) {
            comp_fld_t f_sid = get_comp_fld(tid, "Structure ID");
            comp_fld_t f_shp = get_comp_fld(tid, "Shape");
            comp_fld_t f_bar = get_comp_fld(tid, "Barrels");
            comp_fld_t f_ris = get_comp_fld(tid, "Rise");
            comp_fld_t f_spn = get_comp_fld(tid, "Span");
            comp_fld_t f_len = get_comp_fld(tid, "Length");
            comp_fld_t f_man = get_comp_fld(tid, "Mann Top");
            comp_fld_t f_ke  = get_comp_fld(tid, "Entrance Loss");
            comp_fld_t f_kx  = get_comp_fld(tid, "Exit Loss");
            comp_fld_t f_zu  = get_comp_fld(tid, "US Invert");
            comp_fld_t f_zd  = get_comp_fld(tid, "DS Invert");
            for (int32_t i = 0; i < nrows; ++i) {
                const uint8_t *row = raw + (size_t)i * rsz;
                str_id[i] = (int32_t)llround(read_comp_num(row, f_sid, -1.0)) + 1;
                shape[i]  = (int32_t)llround(read_comp_num(row, f_shp, 1.0));
                int32_t nb = (int32_t)llround(read_comp_num(row, f_bar, 1.0));
                nbar[i]   = (nb > 0) ? nb : 1;
                float r_v = (float)read_comp_num(row, f_ris, 0.0);
                float s_v = (float)read_comp_num(row, f_spn, 0.0);
                rise[i]   = r_v;
                span[i]   = (s_v > 0.0f) ? s_v : r_v;
                float l_v = (float)read_comp_num(row, f_len, 30.0);
                len[i]    = (l_v > 0.0f) ? l_v : 30.0f;
                float m_v = (float)read_comp_num(row, f_man, 0.025);
                mann[i]   = (m_v > 0.0f) ? m_v : 0.025f;
                ke[i]     = (float)read_comp_num(row, f_ke, 0.5);
                kx[i]     = (float)read_comp_num(row, f_kx, 1.0);
                z_us[i]   = (float)read_comp_num(row, f_zu, 0.0);
                z_ds[i]   = (float)read_comp_num(row, f_zd, 0.0);
            }
            *out_ncg = nrows;
        }
        free(raw);
    }
    g_h5.H5Tclose(tid); g_h5.H5Sclose(sid); g_h5.H5Dclose(did);
    return 0;
}

int32_t un_h5_read_xs_banks(int32_t fid, int32_t nxs, float *left_bank, float *right_bank) {
    if (fid < 0 || nxs <= 0) return -1;
    for (int32_t i = 0; i < nxs; ++i) {
        left_bank[i] = NAN;
        right_bank[i] = NAN;
    }
    if (!path_exists(fid, "Geometry/Cross Sections/Attributes")) return -1;
    hid_t did = g_h5.H5Dopen2(fid, "Geometry/Cross Sections/Attributes", H5P_DEFAULT);
    if (did < 0) return -1;
    hid_t tid = g_h5.H5Dget_type(did);
    size_t rsz = g_h5.H5Tget_size(tid);
    uint8_t *raw = (uint8_t*)calloc((size_t)nxs, rsz > 0 ? rsz : 1);
    if (raw && g_h5.H5Dread(did, tid, H5S_ALL, H5S_ALL, H5P_DEFAULT, raw) >= 0) {
        comp_fld_t f_lb = get_comp_fld(tid, "Left Bank");
        comp_fld_t f_rb = get_comp_fld(tid, "Right Bank");
        for (int32_t i = 0; i < nxs; ++i) {
            const uint8_t *row = raw + (size_t)i * rsz;
            double lb = read_comp_num(row, f_lb, NAN);
            double rb = read_comp_num(row, f_rb, NAN);
            left_bank[i]  = (float)lb;
            right_bank[i] = (float)rb;
        }
    }
    free(raw);
    g_h5.H5Tclose(tid); g_h5.H5Dclose(did);
    return 0;
}

int32_t un_h5_read_ics2node(int32_t fid, int32_t nxs, int32_t *ics2node, int32_t *has_map) {
    *has_map = 0;
    if (fid < 0 || nxs <= 0) return -1;
    for (int32_t i = 0; i < nxs; ++i) ics2node[i] = i + 1;
    const char *path = "Geometry/GeomPreprocess/NODE2ICS/ICS2NODE";
    if (!path_exists(fid, path)) return 0;
    int32_t nd = 0, d0 = 0, d1 = 0;
    if (un_h5_ds_dims(fid, path, (int32_t)strlen(path), &nd, &d0, &d1) < 0 || d0 < nxs) return 0;
    int32_t *buf = (int32_t*)calloc((size_t)d0, sizeof(int32_t));
    if (!buf) return -1;
    if (un_h5_read_i32(fid, path, (int32_t)strlen(path), buf, d0) >= 0) {
        int valid = 1;
        for (int32_t i = 0; i < nxs; ++i) {
            if (buf[i] <= 0) { valid = 0; break; }
        }
        if (valid) {
            for (int32_t i = 0; i < nxs; ++i) ics2node[i] = buf[i];
            *has_map = 1;
        }
    }
    free(buf);
    return 0;
}

int32_t un_h5_read_pipe_pump_stations(
    int32_t fid, int32_t max_ps, int32_t max_pts, int32_t *out_nps,
    char *inlet_pipe64, char *outlet_sa64,
    double *ws_on, double *ws_off,
    int32_t *curve_start, int32_t *curve_cnt,
    int32_t *out_npts, float *curve_head, float *curve_flow) {
    *out_nps = 0;
    *out_npts = 0;
    if (fid < 0 || max_ps <= 0 || max_pts <= 0) return -1;
    if (!path_exists(fid, "Geometry/Pump Stations/Attributes")) return 0;

    hid_t did = g_h5.H5Dopen2(fid, "Geometry/Pump Stations/Attributes", H5P_DEFAULT);
    if (did < 0) return 0;
    hid_t sid = g_h5.H5Dget_space(did);
    hsize_t dims[4] = {0, 0, 0, 0};
    int nd = g_h5.H5Sget_simple_extent_ndims(sid);
    if (nd > 0 && nd <= 4) g_h5.H5Sget_simple_extent_dims(sid, dims, NULL);
    int32_t nps = (int32_t)dims[0];
    if (nps > max_ps) nps = max_ps;
    hid_t tid = g_h5.H5Dget_type(did);
    size_t rsz = g_h5.H5Tget_size(tid);
    if (nps > 0 && rsz > 0) {
        uint8_t *raw = (uint8_t*)calloc((size_t)dims[0], rsz);
        if (raw && g_h5.H5Dread(did, tid, H5S_ALL, H5S_ALL, H5P_DEFAULT, raw) >= 0) {
            comp_fld_t f_ip = get_comp_fld(tid, "Inlet Pipe Node");
            comp_fld_t f_oa = get_comp_fld(tid, "Outlet SA/2D");
            for (int32_t i = 0; i < nps; ++i) {
                const uint8_t *row = raw + (size_t)i * rsz;
                read_comp_str(row, f_ip, inlet_pipe64 + (size_t)i * 64, 64);
                read_comp_str(row, f_oa, outlet_sa64  + (size_t)i * 64, 64);
                ws_on[i] = 1.0e9;
                ws_off[i] = 1.0e9;
                curve_start[i] = 0;
                curve_cnt[i] = 0;
            }
            *out_nps = nps;
        }
        free(raw);
    }
    g_h5.H5Tclose(tid); g_h5.H5Sclose(sid); g_h5.H5Dclose(did);
    if (*out_nps <= 0) return 0;

    int32_t grp_to_ps[64];
    int32_t n_grp = 0;
    for (int32_t i = 0; i < 64; ++i) grp_to_ps[i] = i;
    if (path_exists(fid, "Geometry/Pump Stations/Pump Groups/Attributes")) {
        did = g_h5.H5Dopen2(fid, "Geometry/Pump Stations/Pump Groups/Attributes", H5P_DEFAULT);
        if (did >= 0) {
            sid = g_h5.H5Dget_space(did);
            dims[0] = 0;
            nd = g_h5.H5Sget_simple_extent_ndims(sid);
            if (nd > 0 && nd <= 4) g_h5.H5Sget_simple_extent_dims(sid, dims, NULL);
            n_grp = (int32_t)dims[0];
            if (n_grp > 64) n_grp = 64;
            tid = g_h5.H5Dget_type(did); rsz = g_h5.H5Tget_size(tid);
            uint8_t *raw = (uint8_t*)calloc((size_t)dims[0], rsz);
            if (raw && g_h5.H5Dread(did, tid, H5S_ALL, H5S_ALL, H5P_DEFAULT, raw) >= 0) {
                comp_fld_t f_ps = get_comp_fld(tid, "Pump Station ID");
                for (int32_t i = 0; i < n_grp; ++i) {
                    grp_to_ps[i] = (int32_t)llround(read_comp_num(raw + (size_t)i * rsz, f_ps, (double)i));
                }
            }
            free(raw);
            g_h5.H5Tclose(tid); g_h5.H5Sclose(sid); g_h5.H5Dclose(did);
        }
    }

    if (path_exists(fid, "Geometry/Pump Stations/Pump Groups/Pumps/Attributes")) {
        did = g_h5.H5Dopen2(fid, "Geometry/Pump Stations/Pump Groups/Pumps/Attributes", H5P_DEFAULT);
        if (did >= 0) {
            sid = g_h5.H5Dget_space(did);
            dims[0] = 0;
            nd = g_h5.H5Sget_simple_extent_ndims(sid);
            if (nd > 0 && nd <= 4) g_h5.H5Sget_simple_extent_dims(sid, dims, NULL);
            int32_t npump = (int32_t)dims[0];
            tid = g_h5.H5Dget_type(did); rsz = g_h5.H5Tget_size(tid);
            uint8_t *raw = (uint8_t*)calloc((size_t)dims[0], rsz);
            if (raw && g_h5.H5Dread(did, tid, H5S_ALL, H5S_ALL, H5P_DEFAULT, raw) >= 0) {
                comp_fld_t f_gid = get_comp_fld(tid, "Pump Group ID");
                comp_fld_t f_on  = get_comp_fld(tid, "WS On");
                comp_fld_t f_off = get_comp_fld(tid, "WS Off");
                for (int32_t i = 0; i < npump; ++i) {
                    const uint8_t *row = raw + (size_t)i * rsz;
                    int32_t gid = (int32_t)llround(read_comp_num(row, f_gid, 0.0));
                    int32_t ps_id = (gid >= 0 && gid < 64) ? grp_to_ps[gid] : gid;
                    if (ps_id >= 0 && ps_id < *out_nps) {
                        double on_v  = read_comp_num(row, f_on, 1.0e9);
                        double off_v = read_comp_num(row, f_off, 1.0e9);
                        if (on_v < ws_on[ps_id]) ws_on[ps_id] = on_v;
                        if (off_v < ws_off[ps_id]) ws_off[ps_id] = off_v;
                    }
                }
            }
            free(raw);
            g_h5.H5Tclose(tid); g_h5.H5Sclose(sid); g_h5.H5Dclose(did);
        }
    }

    const char *ipath = "Geometry/Pump Stations/Pump Groups/Efficiency Curves Info";
    const char *vpath = "Geometry/Pump Stations/Pump Groups/Efficiency Curves Values";
    int32_t nd_i = 0, d0_i = 0, d1_i = 0, nd_v = 0, d0_v = 0, d1_v = 0;
    if (un_h5_ds_dims(fid, ipath, (int32_t)strlen(ipath), &nd_i, &d0_i, &d1_i) >= 0 &&
        un_h5_ds_dims(fid, vpath, (int32_t)strlen(vpath), &nd_v, &d0_v, &d1_v) >= 0 &&
        d0_i > 0 && d1_i >= 2 && d0_v > 0 && d1_v >= 2) {
        int32_t nval = d0_v < max_pts ? d0_v : max_pts;
        int32_t *ibuf = (int32_t*)calloc((size_t)d0_i * (size_t)d1_i, sizeof(int32_t));
        float *vbuf = (float*)calloc((size_t)d0_v * (size_t)d1_v, sizeof(float));
        if (ibuf && vbuf &&
            un_h5_read_i32(fid, ipath, (int32_t)strlen(ipath), ibuf, d0_i * d1_i) >= 0 &&
            un_h5_read_f32(fid, vpath, (int32_t)strlen(vpath), vbuf, d0_v * d1_v) >= 0) {
            for (int32_t g = 0; g < d0_i && g < 64; ++g) {
                int32_t ps_id = grp_to_ps[g];
                if (ps_id >= 0 && ps_id < *out_nps) {
                    curve_start[ps_id] = ibuf[g * d1_i + 0] + 1; /* 1-based */
                    curve_cnt[ps_id]   = ibuf[g * d1_i + 1];
                }
            }
            for (int32_t r = 0; r < nval; ++r) {
                curve_head[r] = vbuf[r * d1_v + 0];
                curve_flow[r] = vbuf[r * d1_v + 1];
            }
            *out_npts = nval;
        }
        free(ibuf); free(vbuf);
    }
    return 0;
}

int32_t un_h5_read_pipe_pump_extras(
    int32_t fid, int32_t max_ps,
    double *startup_sec, double *shutdown_sec, int32_t *outlet_cell) {
    if (fid < 0 || max_ps <= 0) return -1;
    for (int32_t i = 0; i < max_ps; ++i) {
        startup_sec[i] = 0.0;
        shutdown_sec[i] = 0.0;
        outlet_cell[i] = 0;
    }
    if (path_exists(fid, "Geometry/Pump Stations/Pump Groups/Attributes")) {
        hid_t did = g_h5.H5Dopen2(fid, "Geometry/Pump Stations/Pump Groups/Attributes", H5P_DEFAULT);
        if (did >= 0) {
            hid_t sid = g_h5.H5Dget_space(did);
            hsize_t dims[4] = {0, 0, 0, 0};
            int nd = g_h5.H5Sget_simple_extent_ndims(sid);
            if (nd > 0 && nd <= 4) g_h5.H5Sget_simple_extent_dims(sid, dims, NULL);
            int32_t n_grp = (int32_t)dims[0];
            hid_t tid = g_h5.H5Dget_type(did);
            size_t rsz = g_h5.H5Tget_size(tid);
            if (n_grp > 0 && rsz > 0) {
                uint8_t *raw = (uint8_t*)calloc((size_t)n_grp, rsz);
                if (raw && g_h5.H5Dread(did, tid, H5S_ALL, H5S_ALL, H5P_DEFAULT, raw) >= 0) {
                    comp_fld_t f_ps = get_comp_fld(tid, "Pump Station ID");
                    comp_fld_t f_su = get_comp_fld(tid, "Start Up Time");
                    comp_fld_t f_sd = get_comp_fld(tid, "Shut Down Time");
                    for (int32_t i = 0; i < n_grp; ++i) {
                        const uint8_t *row = raw + (size_t)i * rsz;
                        int32_t ps_id = (int32_t)llround(read_comp_num(row, f_ps, (double)i));
                        if (ps_id >= 0 && ps_id < max_ps) {
                            double su = read_comp_num(row, f_su, 0.0);
                            double sd = read_comp_num(row, f_sd, 0.0);
                            if (isfinite(su) && su > 0.0) startup_sec[ps_id] = su * 60.0;
                            if (isfinite(sd) && sd > 0.0) shutdown_sec[ps_id] = sd * 60.0;
                        }
                    }
                }
                free(raw);
            }
            g_h5.H5Tclose(tid); g_h5.H5Sclose(sid); g_h5.H5Dclose(did);
        }
    }
    if (path_exists(fid, "Geometry/Pump Stations/Pump Groups/Pumps/Outlet Cells")) {
        hid_t did = g_h5.H5Dopen2(fid, "Geometry/Pump Stations/Pump Groups/Pumps/Outlet Cells", H5P_DEFAULT);
        if (did >= 0) {
            hid_t sid = g_h5.H5Dget_space(did);
            hsize_t dims[4] = {0, 0, 0, 0};
            int nd = g_h5.H5Sget_simple_extent_ndims(sid);
            if (nd > 0 && nd <= 4) g_h5.H5Sget_simple_extent_dims(sid, dims, NULL);
            int32_t n_oc = (int32_t)dims[0];
            hid_t tid = g_h5.H5Dget_type(did);
            size_t rsz = g_h5.H5Tget_size(tid);
            if (n_oc > 0 && rsz > 0) {
                uint8_t *raw = (uint8_t*)calloc((size_t)n_oc, rsz);
                if (raw && g_h5.H5Dread(did, tid, H5S_ALL, H5S_ALL, H5P_DEFAULT, raw) >= 0) {
                    comp_fld_t f_ps = get_comp_fld(tid, "Pump Station ID");
                    comp_fld_t f_ci = get_comp_fld(tid, "Cell Index");
                    for (int32_t i = 0; i < n_oc; ++i) {
                        const uint8_t *row = raw + (size_t)i * rsz;
                        int32_t ps_id = (int32_t)llround(read_comp_num(row, f_ps, 0.0));
                        int32_t c_idx = (int32_t)llround(read_comp_num(row, f_ci, -1.0));
                        if (ps_id >= 0 && ps_id < max_ps && c_idx >= 0 && outlet_cell[ps_id] == 0) {
                            outlet_cell[ps_id] = c_idx + 1; /* 1-based */
                        }
                    }
                }
                free(raw);
            }
            g_h5.H5Tclose(tid); g_h5.H5Sclose(sid); g_h5.H5Dclose(did);
        }
    }
    return 0;
}

int32_t un_h5_read_precip_2d(int32_t fid, const char *area_name, int32_t alen,
                             int32_t max_pts, int32_t *out_npts, double *t_sec, double *vals) {
    *out_npts = 0;
    if (fid < 0 || !area_name || alen <= 0 || max_pts <= 0) return -1;
    char nm[128], pbuf[256];
    fort_to_cstr(area_name, alen, nm, sizeof(nm));
    snprintf(pbuf, sizeof(pbuf), "Event Conditions/Unsteady/Boundary Conditions/Precipitation Hydrographs/2D: %s", nm);
    if (!path_exists(fid, pbuf)) return -1;
    int32_t nd = 0, d0 = 0, d1 = 0;
    if (un_h5_ds_dims(fid, pbuf, (int32_t)strlen(pbuf), &nd, &d0, &d1) < 0) return -1;
    if (d0 <= 0 || d1 < 2) return -1;
    int32_t nrows = d0 < max_pts ? d0 : max_pts;
    float *buf = (float*)calloc((size_t)d0 * (size_t)d1, sizeof(float));
    if (!buf) return -1;
    int rc = un_h5_read_f32(fid, pbuf, (int32_t)strlen(pbuf), buf, d0 * d1);
    if (rc >= 0) {
        for (int32_t i = 0; i < nrows; ++i) {
            t_sec[i] = (double)buf[i * d1 + 0] * 86400.0;
            vals[i]  = (double)buf[i * d1 + 1];
        }
        *out_npts = nrows;
    }
    free(buf);
    return (*out_npts > 0) ? 0 : -1;
}

static int read_face_attribute(hid_t did, const char *name, hid_t type, int32_t n, void *values) {
    hid_t attr = g_h5.H5Aopen(did, name, H5P_DEFAULT);
    if (attr < 0) return 0;
    hid_t space = g_h5.H5Aget_space(attr);
    int rank = space >= 0 ? g_h5.H5Sget_simple_extent_ndims(space) : -1;
    hsize_t count = 0;
    if (rank == 0) count = 1;
    if (rank == 1) g_h5.H5Sget_simple_extent_dims(space, &count, NULL);
    int ok = count == (hsize_t)n && g_h5.H5Aread(attr, type, values) >= 0;
    if (space >= 0) g_h5.H5Sclose(space);
    g_h5.H5Aclose(attr);
    return ok;
}

/* Returns 0 for older inputs without fractions, 1 for geometry order,
   2 for explicit face ids, and -1 for malformed attributes. */
int32_t un_h5_read_flow_faces(int32_t fid, const char *area2d, int32_t alen,
                              const char *bcline, int32_t blen, int32_t count,
                              int32_t *ids, double *fractions) {
    if (fid < 0 || !bcline || blen <= 0) return 0;
    char ca[128], cb[128], c1[384], c2[384];
    fort_to_cstr(area2d, alen, ca, sizeof(ca));
    fort_to_cstr(bcline, blen, cb, sizeof(cb));
    if (!cb[0]) return 0;
    const char *cands[2];
    int nc = 0;
    if (ca[0]) {
        snprintf(c1, sizeof(c1),
                 "Event Conditions/Unsteady/Boundary Conditions/Flow Hydrographs/SA: %s BCLine: %s",
                 ca, cb);
        cands[nc++] = c1;
    }
    snprintf(c2, sizeof(c2),
             "Event Conditions/Unsteady/Boundary Conditions/Flow Hydrographs/BCLine: %s",
             cb);
    cands[nc++] = c2;
    for (int i = 0; i < nc; ++i) {
        if (!path_exists(fid, cands[i])) continue;
        hid_t did = g_h5.H5Dopen2(fid, cands[i], H5P_DEFAULT);
        if (did < 0) continue;
        if (g_h5.H5Aexists(did, "Face Fraction") <= 0) {
            g_h5.H5Dclose(did);
            continue;
        }
        int indexed = g_h5.H5Aexists(did, "Face Indexes") > 0;
        int ok = count > 0 &&
            read_face_attribute(did, "Face Fraction", g_h5.T_NATIVE_DOUBLE, count, fractions) &&
            (!indexed || read_face_attribute(did, "Face Indexes", g_h5.T_NATIVE_INT32, count, ids));
        g_h5.H5Dclose(did);
        if (!ok) return -1;
        return indexed ? 2 : 1;
    }
    return 0;
}

int32_t un_h5_get_2d_flow_tw_check(int32_t fid, const char *area2d, int32_t alen,
                                   const char *bcline, int32_t blen) {
    if (fid < 0 || !bcline || blen <= 0) return -1;
    char ca[128], cb[128], c1[384], c2[384];
    fort_to_cstr(area2d, alen, ca, sizeof(ca));
    fort_to_cstr(bcline, blen, cb, sizeof(cb));
    if (!cb[0]) return -1;
    const char *cands[2];
    int nc = 0;
    if (ca[0]) {
        snprintf(c1, sizeof(c1),
                 "Event Conditions/Unsteady/Boundary Conditions/Flow Hydrographs/SA: %s BCLine: %s",
                 ca, cb);
        cands[nc++] = c1;
    }
    snprintf(c2, sizeof(c2),
             "Event Conditions/Unsteady/Boundary Conditions/Flow Hydrographs/BCLine: %s",
             cb);
    cands[nc++] = c2;
    for (int i = 0; i < nc; ++i) {
        if (!path_exists(fid, cands[i])) continue;
        char val[64];
        memset(val, 0, sizeof(val));
        if (un_h5_read_attr_str(fid, cands[i], (int32_t)strlen(cands[i]),
                                "Check TW Stage", 14, val, 63) == 0) {
            /* Trim leading spaces */
            char *p = val;
            while (*p == ' ' || *p == '\t') ++p;
            if (*p == 'T' || *p == 't' || *p == '1' || (*p == '-' && p[1] == '1')) return 1;
            if (*p == 'F' || *p == 'f' || *p == '0') return 0;
        }
    }
    return -1;
}
