/* =========================================================================
 * HDF5 Geometry I/O Bridge for RasGeomPreprocess.exe
 *
 * Dynamically loads hdf5.dll via LoadLibraryA / GetProcAddress so the built
 * executable preserves KERNEL32.dll-only non-CRT PE imports. Provides flat
 * C-callable helpers consumed by Fortran (geom_preprocess_main.f90 and
 * geom_2d_pipe_struct.f90) for reading/writing 1D HTAB, 2D subgrid, pipe
 * network, and hydraulic structure datasets and attributes.
 * ========================================================================= */
#define _CRT_SECURE_NO_WARNINGS
#include <windows.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <locale.h>

typedef int32_t hid_t;
typedef int     herr_t;
typedef int     htri_t;
typedef uint64_t hsize_t;

#define H5F_ACC_RDONLY  0x0000u
#define H5F_ACC_RDWR    0x0001u
#define H5P_DEFAULT     ((hid_t)0)
#define H5S_ALL         ((hid_t)0)
#define H5S_SCALAR      0
#define H5T_COMPOUND    6
#define H5T_STR_NULLTERM 0
#define H5T_STR_SPACEPAD 2

typedef herr_t  (*pfn_H5open)(void);
typedef herr_t  (*pfn_H5close)(void);
typedef herr_t  (*pfn_H5dont_atexit)(void);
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
    int initialized;
    pfn_H5open H5open;
    pfn_H5close H5close;
    pfn_H5dont_atexit H5dont_atexit;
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
    hid_t T_NATIVE_UCHAR;
    hid_t T_C_S1;
    hid_t T_STD_I32LE;
    hid_t T_IEEE_F32LE;
    hid_t T_IEEE_F64LE;
    hid_t P_DATASET_CREATE;
} g_h5;

static HMODULE try_load_hdf5_dll(void) {
    char exe_path[MAX_PATH];
    char cand[1024];
    DWORD n = GetModuleFileNameA(NULL, exe_path, MAX_PATH);
    if (n > 0 && n < MAX_PATH) {
        char *slash = strrchr(exe_path, '\\');
        if (slash) {
            *slash = '\0';
            snprintf(cand, sizeof(cand), "%s\\hdf5.dll", exe_path);
            HMODULE m = LoadLibraryExA(cand, NULL, LOAD_WITH_ALTERED_SEARCH_PATH);
            if (m) return m;
        }
    }
    const char *env_p = getenv("RAS_HDF5_DLL");
    if (env_p && env_p[0]) {
        HMODULE m = LoadLibraryExA(env_p, NULL, LOAD_WITH_ALTERED_SEARCH_PATH);
        if (m) return m;
    }
    return NULL;
}

#pragma GCC diagnostic push
#pragma GCC diagnostic ignored "-Wcast-function-type"
static int ensure_h5_loaded(void) {
    if (g_h5.initialized) return g_h5.dll ? 0 : -1;
    g_h5.initialized = 1;
    g_h5.dll = try_load_hdf5_dll();
    if (!g_h5.dll) return -1;

#define LOAD_FN(name) \
    g_h5.name = (pfn_##name)GetProcAddress(g_h5.dll, #name); \
    if (!g_h5.name) { g_h5.dll = NULL; return -1; }

    LOAD_FN(H5open);
    LOAD_FN(H5Eset_auto2);
    LOAD_FN(H5Fopen);
    LOAD_FN(H5Fclose);
    LOAD_FN(H5Fflush);
    LOAD_FN(H5Lexists);
    LOAD_FN(H5Ldelete);
    LOAD_FN(H5Gopen2);
    LOAD_FN(H5Gcreate2);
    LOAD_FN(H5Gclose);
    LOAD_FN(H5Gget_num_objs);
    LOAD_FN(H5Gget_objname_by_idx);
    LOAD_FN(H5Gget_objtype_by_idx);
    LOAD_FN(H5Dopen2);
    LOAD_FN(H5Dcreate2);
    LOAD_FN(H5Dread);
    LOAD_FN(H5Dwrite);
    LOAD_FN(H5Dclose);
    LOAD_FN(H5Dget_space);
    LOAD_FN(H5Dget_type);
    LOAD_FN(H5Oopen);
    LOAD_FN(H5Oclose);
    LOAD_FN(H5Aexists);
    LOAD_FN(H5Adelete);
    LOAD_FN(H5Aopen);
    LOAD_FN(H5Acreate2);
    LOAD_FN(H5Aread);
    LOAD_FN(H5Awrite);
    LOAD_FN(H5Aclose);
    LOAD_FN(H5Aget_type);
    LOAD_FN(H5Aget_space);
    LOAD_FN(H5Screate);
    LOAD_FN(H5Screate_simple);
    LOAD_FN(H5Sclose);
    LOAD_FN(H5Sget_simple_extent_ndims);
    LOAD_FN(H5Sget_simple_extent_dims);
    LOAD_FN(H5Tcreate);
    LOAD_FN(H5Tcopy);
    LOAD_FN(H5Tclose);
    LOAD_FN(H5Tset_size);
    LOAD_FN(H5Tset_strpad);
    LOAD_FN(H5Tinsert);
    LOAD_FN(H5Tget_size);
    LOAD_FN(H5Tget_member_index);
    LOAD_FN(H5Tget_member_offset);
    LOAD_FN(H5Tget_member_type);
    LOAD_FN(H5Tget_class);
    LOAD_FN(H5Pcreate);
    LOAD_FN(H5Pclose);
    LOAD_FN(H5Pset_chunk);
    LOAD_FN(H5Pset_deflate);
#undef LOAD_FN

    g_h5.H5dont_atexit = (pfn_H5dont_atexit)GetProcAddress(g_h5.dll, "H5dont_atexit");
    g_h5.H5close = (pfn_H5close)GetProcAddress(g_h5.dll, "H5close");
    if (g_h5.H5dont_atexit) g_h5.H5dont_atexit();
    g_h5.H5open();
    g_h5.H5Eset_auto2(0, NULL, NULL);

    hid_t *p;
#define LOAD_ID(dst, sym) \
    p = (hid_t*)GetProcAddress(g_h5.dll, sym); \
    if (!p) { g_h5.dll = NULL; return -1; } \
    dst = *p;

    LOAD_ID(g_h5.T_NATIVE_INT32, "H5T_NATIVE_INT32_g");
    LOAD_ID(g_h5.T_NATIVE_FLOAT, "H5T_NATIVE_FLOAT_g");
    LOAD_ID(g_h5.T_NATIVE_DOUBLE, "H5T_NATIVE_DOUBLE_g");
    LOAD_ID(g_h5.T_NATIVE_UCHAR, "H5T_NATIVE_UCHAR_g");
    LOAD_ID(g_h5.T_C_S1, "H5T_C_S1_g");
    LOAD_ID(g_h5.T_STD_I32LE, "H5T_STD_I32LE_g");
    LOAD_ID(g_h5.T_IEEE_F32LE, "H5T_IEEE_F32LE_g");
    LOAD_ID(g_h5.T_IEEE_F64LE, "H5T_IEEE_F64LE_g");
    LOAD_ID(g_h5.P_DATASET_CREATE, "H5P_CLS_DATASET_CREATE_g");
#undef LOAD_ID
    return 0;
}
#pragma GCC diagnostic pop

static int path_exists(hid_t loc, const char *path) {
    char buf[512];
    strncpy(buf, path, sizeof(buf) - 1);
    buf[sizeof(buf) - 1] = '\0';
    char *p = buf;
    if (*p == '/') p++;
    hid_t cur = loc;
    int close_cur = 0;
    char *tok = p;
    while (tok && *tok) {
        char *sl = strchr(tok, '/');
        if (sl) *sl = '\0';
        htri_t ex = g_h5.H5Lexists(cur, tok, H5P_DEFAULT);
        if (ex <= 0) {
            if (close_cur) g_h5.H5Oclose(cur);
            return 0;
        }
        if (sl) {
            hid_t next = g_h5.H5Oopen(cur, tok, H5P_DEFAULT);
            if (close_cur) g_h5.H5Oclose(cur);
            if (next < 0) return 0;
            cur = next;
            close_cur = 1;
            tok = sl + 1;
        } else {
            break;
        }
    }
    if (close_cur) g_h5.H5Oclose(cur);
    return 1;
}

static int ensure_group_path(hid_t fid, const char *grp_path) {
    char buf[512];
    strncpy(buf, grp_path, sizeof(buf) - 1);
    buf[sizeof(buf) - 1] = '\0';
    char *p = buf;
    if (*p == '/') p++;
    hid_t cur = fid;
    int close_cur = 0;
    char *tok = p;
    while (tok && *tok) {
        char *sl = strchr(tok, '/');
        if (sl) *sl = '\0';
        if (*tok) {
            htri_t ex = g_h5.H5Lexists(cur, tok, H5P_DEFAULT);
            hid_t next = (ex > 0)
                ? g_h5.H5Gopen2(cur, tok, H5P_DEFAULT)
                : g_h5.H5Gcreate2(cur, tok, H5P_DEFAULT, H5P_DEFAULT, H5P_DEFAULT);
            if (close_cur) g_h5.H5Gclose(cur);
            if (next < 0) return -1;
            cur = next;
            close_cur = 1;
        }
        tok = sl ? (sl + 1) : NULL;
    }
    if (close_cur) g_h5.H5Gclose(cur);
    return 0;
}

static void delete_if_exists(hid_t fid, const char *path) {
    if (path_exists(fid, path)) {
        g_h5.H5Ldelete(fid, path, H5P_DEFAULT);
    }
}

static hid_t make_fixed_str_type(size_t sz, int space_pad) {
    hid_t t = g_h5.H5Tcopy(g_h5.T_C_S1);
    g_h5.H5Tset_size(t, sz);
    g_h5.H5Tset_strpad(t, space_pad ? H5T_STR_SPACEPAD : H5T_STR_NULLTERM);
    return t;
}

static int write_dataset_nd(hid_t fid, const char *full_path, hid_t dtype,
                            int ndims, const hsize_t *dims, const void *data, int compress) {
    char grp[512];
    strncpy(grp, full_path, sizeof(grp) - 1);
    grp[sizeof(grp) - 1] = '\0';
    char *sl = strrchr(grp, '/');
    if (sl && sl != grp) {
        *sl = '\0';
        if (ensure_group_path(fid, grp) != 0) return -1;
    }
    delete_if_exists(fid, full_path);

    hid_t sid = g_h5.H5Screate_simple(ndims, dims, NULL);
    if (sid < 0) return -1;

    hid_t dcpl = H5P_DEFAULT;
    if (compress && ndims >= 1 && dims[0] > 0) {
        hsize_t cdims[4] = {1, 1, 1, 1};
        for (int i = 0; i < ndims && i < 4; ++i) cdims[i] = dims[i];
        if (cdims[0] > 1024) cdims[0] = 1024;
        dcpl = g_h5.H5Pcreate(g_h5.P_DATASET_CREATE);
        g_h5.H5Pset_chunk(dcpl, ndims, cdims);
        g_h5.H5Pset_deflate(dcpl, 1);
    }

    hid_t did = g_h5.H5Dcreate2(fid, full_path, dtype, sid, H5P_DEFAULT, dcpl, H5P_DEFAULT);
    if (dcpl != H5P_DEFAULT) g_h5.H5Pclose(dcpl);
    g_h5.H5Sclose(sid);
    if (did < 0) return -1;

    herr_t st = 0;
    hsize_t tot = 1;
    for (int i = 0; i < ndims; ++i) tot *= dims[i];
    if (tot > 0 && data) {
        st = g_h5.H5Dwrite(did, dtype, H5S_ALL, H5S_ALL, H5P_DEFAULT, data);
    }
    g_h5.H5Dclose(did);
    return (st < 0) ? -1 : 0;
}

static int read_str_attr(hid_t fid, const char *obj_path, const char *attr_name, char *out, int out_len) {
    memset(out, 0, out_len);
    if (!path_exists(fid, obj_path) && strcmp(obj_path, "/") != 0 && strcmp(obj_path, ".") != 0) return -1;
    hid_t oid = g_h5.H5Oopen(fid, obj_path, H5P_DEFAULT);
    if (oid < 0) return -1;
    htri_t ax = g_h5.H5Aexists(oid, attr_name);
    if (ax <= 0) {
        g_h5.H5Oclose(oid);
        return -1;
    }
    hid_t aid = g_h5.H5Aopen(oid, attr_name, H5P_DEFAULT);
    if (aid < 0) {
        g_h5.H5Oclose(oid);
        return -1;
    }
    hid_t tid = g_h5.H5Aget_type(aid);
    size_t sz = g_h5.H5Tget_size(tid);
    char *tmp = (char*)calloc(sz + 2, 1);
    if (tmp) {
        g_h5.H5Aread(aid, tid, tmp);
        int cpy = (int)sz;
        if (cpy >= out_len) cpy = out_len - 1;
        memcpy(out, tmp, cpy);
        out[cpy] = '\0';
        free(tmp);
    }
    g_h5.H5Tclose(tid);
    g_h5.H5Aclose(aid);
    g_h5.H5Oclose(oid);
    return 0;
}

/* ---------- Exported C ABI for Fortran ---------- */

typedef char *(*pfn_setlocale)(int, const char *);
extern pfn_setlocale __imp_setlocale;
static pfn_setlocale g_orig_setlocale = NULL;

static char *gp_safe_setlocale(int cat, const char *loc) {
    static char s_c_loc[] = "C";
    /* libgfortran passes the pointer returned by setlocale(LC_NUMERIC, NULL)
       back to setlocale() after calling setlocale(LC_NUMERIC, "C"), which in
       ucrtbase.dll frees the previous heap-allocated locale buffer. Keep LC_NUMERIC
       pinned to a static "C" string so libgfortran never triggers a UAF crash. */
    if (cat == LC_NUMERIC) {
        return s_c_loc;
    }
    if (g_orig_setlocale) {
        return g_orig_setlocale(cat, loc);
    }
    return s_c_loc;
}

void gp_init_runtime(void) {
    static int done = 0;
    if (done) return;
    done = 1;
    setlocale(LC_ALL, "C");
    DWORD old_prot = 0;
    if (VirtualProtect(&__imp_setlocale, sizeof(void*), PAGE_READWRITE, &old_prot)) {
        g_orig_setlocale = __imp_setlocale;
        __imp_setlocale = gp_safe_setlocale;
        VirtualProtect(&__imp_setlocale, sizeof(void*), old_prot, &old_prot);
    }
}

int64_t gp_h5_open(const char *path, int32_t rw) {
    if (ensure_h5_loaded() != 0) return -1;
    return (int64_t)g_h5.H5Fopen(path, rw ? H5F_ACC_RDWR : H5F_ACC_RDONLY, H5P_DEFAULT);
}

void gp_h5_close(int64_t fid) {
    if (fid >= 0 && g_h5.dll) {
        g_h5.H5Fflush((hid_t)fid, 0);
        g_h5.H5Fclose((hid_t)fid);
        if (g_h5.H5close) g_h5.H5close();
    }
}

int32_t gp_h5_get_root_units(int64_t fid) {
    char buf[64];
    if (read_str_attr((hid_t)fid, ".", "Units System", buf, sizeof(buf)) == 0) {
        if (strstr(buf, "SI") || strstr(buf, "Metric")) return 1;
    }
    return 0; /* US Customary */
}

/* Returns: 0 = 1D ("False" or Plan Data absent), 1 = 2D Only ("True"), -1 = Geometry missing */
int32_t gp_h5_check_2d_only(int64_t fid) {
    char buf[64];
    if (!path_exists((hid_t)fid, "Geometry")) return -1;
    if (!path_exists((hid_t)fid, "Plan Data/Plan Parameters")) return 0;
    if (read_str_attr((hid_t)fid, "Plan Data/Plan Parameters", "2D Only", buf, sizeof(buf)) == 0) {
        if (_strnicmp(buf, "True", 4) == 0) return 1;
    }
    return 0;
}

int32_t gp_h5_dset_dims(int64_t fid, const char *path, int32_t *d0, int32_t *d1) {
    *d0 = 0;
    *d1 = 0;
    if (!path_exists((hid_t)fid, path)) return -1;
    hid_t did = g_h5.H5Dopen2((hid_t)fid, path, H5P_DEFAULT);
    if (did < 0) return -1;
    hid_t sid = g_h5.H5Dget_space(did);
    int nd = g_h5.H5Sget_simple_extent_ndims(sid);
    hsize_t dims[4] = {0, 0, 0, 0};
    if (nd > 0 && nd <= 4) g_h5.H5Sget_simple_extent_dims(sid, dims, NULL);
    *d0 = (int32_t)dims[0];
    *d1 = (nd >= 2) ? (int32_t)dims[1] : 1;
    g_h5.H5Sclose(sid);
    g_h5.H5Dclose(did);
    return 0;
}

int32_t gp_h5_read_i32(int64_t fid, const char *path, int32_t *out) {
    if (!path_exists((hid_t)fid, path)) return -1;
    hid_t did = g_h5.H5Dopen2((hid_t)fid, path, H5P_DEFAULT);
    if (did < 0) return -1;
    herr_t st = g_h5.H5Dread(did, g_h5.T_NATIVE_INT32, H5S_ALL, H5S_ALL, H5P_DEFAULT, out);
    g_h5.H5Dclose(did);
    return (st < 0) ? -1 : 0;
}

int32_t gp_h5_read_f32(int64_t fid, const char *path, float *out) {
    if (!path_exists((hid_t)fid, path)) return -1;
    hid_t did = g_h5.H5Dopen2((hid_t)fid, path, H5P_DEFAULT);
    if (did < 0) return -1;
    herr_t st = g_h5.H5Dread(did, g_h5.T_NATIVE_FLOAT, H5S_ALL, H5S_ALL, H5P_DEFAULT, out);
    g_h5.H5Dclose(did);
    return (st < 0) ? -1 : 0;
}

static void copy_cstr_padded(char *dst, int dst_len, const char *src, int src_len) {
    memset(dst, ' ', dst_len);
    int n = src_len < dst_len ? src_len : dst_len;
    for (int i = 0; i < n; ++i) {
        if (src[i] == '\0') break;
        dst[i] = src[i];
    }
}

/* Reads /Geometry/Cross Sections/Attributes compound rows into flat C/Fortran arrays */
int32_t gp_h5_read_xs_attrs(
    int64_t fid, int32_t n_xs,
    char *river16, char *reach16, char *rs8, char *name16,
    float *len_l, float *len_c, float *len_r,
    float *lb, float *rb, float *contr, float *expan,
    int32_t *hp_cnt, float *hp_z0, float *hp_dz,
    int32_t *hp_lob, int32_t *hp_ch, int32_t *hp_rob
) {
    const char *path = "Geometry/Cross Sections/Attributes";
    if (!path_exists((hid_t)fid, path)) return -1;
    hid_t did = g_h5.H5Dopen2((hid_t)fid, path, H5P_DEFAULT);
    if (did < 0) return -1;
    hid_t tid = g_h5.H5Dget_type(did);
    size_t rsz = g_h5.H5Tget_size(tid);
    uint8_t *buf = (uint8_t*)calloc((size_t)n_xs, rsz);
    if (!buf) { g_h5.H5Tclose(tid); g_h5.H5Dclose(did); return -1; }
    herr_t st = g_h5.H5Dread(did, tid, H5S_ALL, H5S_ALL, H5P_DEFAULT, buf);
    if (st < 0) { free(buf); g_h5.H5Tclose(tid); g_h5.H5Dclose(did); return -1; }

    int idx_riv  = g_h5.H5Tget_member_index(tid, "River");
    int idx_rch  = g_h5.H5Tget_member_index(tid, "Reach");
    int idx_rs   = g_h5.H5Tget_member_index(tid, "RS");
    int idx_nm   = g_h5.H5Tget_member_index(tid, "Name");
    int idx_ll   = g_h5.H5Tget_member_index(tid, "Len Left");
    int idx_lc   = g_h5.H5Tget_member_index(tid, "Len Channel");
    int idx_lr   = g_h5.H5Tget_member_index(tid, "Len Right");
    int idx_lb   = g_h5.H5Tget_member_index(tid, "Left Bank");
    int idx_rb   = g_h5.H5Tget_member_index(tid, "Right Bank");
    int idx_ct   = g_h5.H5Tget_member_index(tid, "Contr");
    int idx_ex   = g_h5.H5Tget_member_index(tid, "Expan");
    int idx_hpc  = g_h5.H5Tget_member_index(tid, "HP Count");
    int idx_hpz  = g_h5.H5Tget_member_index(tid, "HP Start Elev");
    int idx_hpd  = g_h5.H5Tget_member_index(tid, "HP Vert Incr");
    int idx_hpl  = g_h5.H5Tget_member_index(tid, "HP LOB Slices");
    int idx_hpch = g_h5.H5Tget_member_index(tid, "HP Chan Slices");
    int idx_hpr  = g_h5.H5Tget_member_index(tid, "HP ROB Slices");

#define MEM_OFF(idx) ((idx) >= 0 ? g_h5.H5Tget_member_offset(tid, (unsigned)(idx)) : (size_t)-1)
    size_t o_riv  = MEM_OFF(idx_riv), o_rch = MEM_OFF(idx_rch), o_rs = MEM_OFF(idx_rs), o_nm = MEM_OFF(idx_nm);
    size_t o_ll   = MEM_OFF(idx_ll),  o_lc  = MEM_OFF(idx_lc),  o_lr = MEM_OFF(idx_lr);
    size_t o_lb   = MEM_OFF(idx_lb),  o_rb  = MEM_OFF(idx_rb),  o_ct = MEM_OFF(idx_ct), o_ex = MEM_OFF(idx_ex);
    size_t o_hpc  = MEM_OFF(idx_hpc), o_hpz = MEM_OFF(idx_hpz), o_hpd = MEM_OFF(idx_hpd);
    size_t o_hpl  = MEM_OFF(idx_hpl), o_hpch = MEM_OFF(idx_hpch), o_hpr = MEM_OFF(idx_hpr);
#undef MEM_OFF

    for (int i = 0; i < n_xs; ++i) {
        uint8_t *r = buf + (size_t)i * rsz;
        if (o_riv != (size_t)-1) copy_cstr_padded(river16 + i*16, 16, (const char*)(r + o_riv), 16);
        if (o_rch != (size_t)-1) copy_cstr_padded(reach16 + i*16, 16, (const char*)(r + o_rch), 16);
        if (o_rs  != (size_t)-1) copy_cstr_padded(rs8     + i*8,   8, (const char*)(r + o_rs),   8);
        if (o_nm  != (size_t)-1) copy_cstr_padded(name16  + i*16, 16, (const char*)(r + o_nm),  16);
        len_l[i] = (o_ll != (size_t)-1) ? *(float*)(r + o_ll) : 0.0f;
        len_c[i] = (o_lc != (size_t)-1) ? *(float*)(r + o_lc) : 0.0f;
        len_r[i] = (o_lr != (size_t)-1) ? *(float*)(r + o_lr) : 0.0f;
        lb[i]    = (o_lb != (size_t)-1) ? *(float*)(r + o_lb) : 0.0f;
        rb[i]    = (o_rb != (size_t)-1) ? *(float*)(r + o_rb) : 0.0f;
        contr[i] = (o_ct != (size_t)-1) ? *(float*)(r + o_ct) : 0.1f;
        expan[i] = (o_ex != (size_t)-1) ? *(float*)(r + o_ex) : 0.3f;
        hp_cnt[i] = (o_hpc  != (size_t)-1) ? *(int32_t*)(r + o_hpc) : 20;
        hp_z0[i]  = (o_hpz  != (size_t)-1) ? *(float*)(r + o_hpz)   : 0.0f;
        hp_dz[i]  = (o_hpd  != (size_t)-1) ? *(float*)(r + o_hpd)   : 0.0f;
        hp_lob[i] = (o_hpl  != (size_t)-1) ? *(int32_t*)(r + o_hpl) : 1;
        hp_ch[i]  = (o_hpch != (size_t)-1) ? *(int32_t*)(r + o_hpch): 1;
        hp_rob[i] = (o_hpr  != (size_t)-1) ? *(int32_t*)(r + o_hpr) : 1;
    }

    free(buf);
    g_h5.H5Tclose(tid);
    g_h5.H5Dclose(did);
    return 0;
}

int32_t gp_h5_read_ineff_blocks(int64_t fid, int32_t n_blk,
                                float *l_sta, float *r_sta, float *elev, int32_t *perm) {
    const char *path = "Geometry/Cross Sections/Ineffective Blocks";
    if (!path_exists((hid_t)fid, path) || n_blk <= 0) return 0;
    hid_t did = g_h5.H5Dopen2((hid_t)fid, path, H5P_DEFAULT);
    if (did < 0) return -1;
    hid_t tid = g_h5.H5Dget_type(did);
    size_t rsz = g_h5.H5Tget_size(tid);
    uint8_t *buf = (uint8_t*)calloc((size_t)n_blk, rsz);
    if (!buf) { g_h5.H5Tclose(tid); g_h5.H5Dclose(did); return -1; }
    g_h5.H5Dread(did, tid, H5S_ALL, H5S_ALL, H5P_DEFAULT, buf);
    int il = g_h5.H5Tget_member_index(tid, "Left Sta");
    int ir = g_h5.H5Tget_member_index(tid, "Right Sta");
    int ie = g_h5.H5Tget_member_index(tid, "Elevation");
    int ip = g_h5.H5Tget_member_index(tid, "Permanent");
    size_t ol = (il>=0)?g_h5.H5Tget_member_offset(tid,il):0;
    size_t or_ = (ir>=0)?g_h5.H5Tget_member_offset(tid,ir):4;
    size_t oe = (ie>=0)?g_h5.H5Tget_member_offset(tid,ie):8;
    size_t op = (ip>=0)?g_h5.H5Tget_member_offset(tid,ip):12;
    for (int i = 0; i < n_blk; ++i) {
        uint8_t *r = buf + (size_t)i * rsz;
        l_sta[i] = *(float*)(r + ol);
        r_sta[i] = *(float*)(r + or_);
        elev[i]  = *(float*)(r + oe);
        perm[i]  = (int32_t)(*(uint8_t*)(r + op));
    }
    free(buf);
    g_h5.H5Tclose(tid);
    g_h5.H5Dclose(did);
    return 0;
}

int32_t gp_h5_read_sa_names(int64_t fid, int32_t n_sa, char *names16) {
    const char *path = "Geometry/Storage Areas/Attributes";
    if (!path_exists((hid_t)fid, path) || n_sa <= 0) return 0;
    hid_t did = g_h5.H5Dopen2((hid_t)fid, path, H5P_DEFAULT);
    if (did < 0) return -1;
    hid_t tid = g_h5.H5Dget_type(did);
    size_t rsz = g_h5.H5Tget_size(tid);
    uint8_t *buf = (uint8_t*)calloc((size_t)n_sa, rsz);
    if (!buf) { g_h5.H5Tclose(tid); g_h5.H5Dclose(did); return -1; }
    g_h5.H5Dread(did, tid, H5S_ALL, H5S_ALL, H5P_DEFAULT, buf);
    int iname = g_h5.H5Tget_member_index(tid, "Name");
    size_t oname = (iname >= 0) ? g_h5.H5Tget_member_offset(tid, iname) : 0;
    for (int i = 0; i < n_sa; ++i) {
        copy_cstr_padded(names16 + i*16, 16, (const char*)(buf + (size_t)i * rsz + oname), 16);
    }
    free(buf);
    g_h5.H5Tclose(tid);
    g_h5.H5Dclose(did);
    return 0;
}

int32_t gp_h5_path_exists(int64_t fid, const char *path) {
    return path_exists((hid_t)fid, path) ? 1 : 0;
}

int32_t gp_h5_ensure_group(int64_t fid, const char *path) {
    return (ensure_group_path((hid_t)fid, path) == 0) ? 0 : -1;
}

int32_t gp_h5_set_attr_i32(int64_t fid, const char *obj_path, const char *attr_name, int32_t val) {
    if (!path_exists((hid_t)fid, obj_path)) return -1;
    hid_t oid = g_h5.H5Oopen((hid_t)fid, obj_path, H5P_DEFAULT);
    if (oid < 0) return -1;
    if (g_h5.H5Aexists(oid, attr_name) > 0) g_h5.H5Adelete(oid, attr_name);
    hid_t sid = g_h5.H5Screate(H5S_SCALAR);
    hid_t aid = g_h5.H5Acreate2(oid, attr_name, g_h5.T_STD_I32LE, sid, H5P_DEFAULT, H5P_DEFAULT);
    herr_t st = -1;
    if (aid >= 0) {
        st = g_h5.H5Awrite(aid, g_h5.T_NATIVE_INT32, &val);
        g_h5.H5Aclose(aid);
    }
    g_h5.H5Sclose(sid);
    g_h5.H5Oclose(oid);
    return (st < 0) ? -1 : 0;
}

int32_t gp_h5_set_attr_str_scalar(int64_t fid, const char *obj_path, const char *attr_name, const char *val) {
    if (!path_exists((hid_t)fid, obj_path)) return -1;
    hid_t oid = g_h5.H5Oopen((hid_t)fid, obj_path, H5P_DEFAULT);
    if (oid < 0) return -1;
    if (g_h5.H5Aexists(oid, attr_name) > 0) g_h5.H5Adelete(oid, attr_name);
    size_t sz = strlen(val);
    if (sz == 0) sz = 1;
    hid_t stype = make_fixed_str_type(sz, 1);
    hid_t sid = g_h5.H5Screate(H5S_SCALAR);
    hid_t aid = g_h5.H5Acreate2(oid, attr_name, stype, sid, H5P_DEFAULT, H5P_DEFAULT);
    herr_t st = -1;
    if (aid >= 0) {
        st = g_h5.H5Awrite(aid, stype, val);
        g_h5.H5Aclose(aid);
    }
    g_h5.H5Sclose(sid);
    g_h5.H5Tclose(stype);
    g_h5.H5Oclose(oid);
    return (st < 0) ? -1 : 0;
}

int32_t gp_h5_set_attr_str_1d(int64_t fid, const char *obj_path, const char *attr_name,
                              int32_t n, int32_t str_len, const char *flat_vals) {
    if (!path_exists((hid_t)fid, obj_path) || n <= 0 || str_len <= 0) return -1;
    hid_t oid = g_h5.H5Oopen((hid_t)fid, obj_path, H5P_DEFAULT);
    if (oid < 0) return -1;
    if (g_h5.H5Aexists(oid, attr_name) > 0) g_h5.H5Adelete(oid, attr_name);
    hid_t stype = make_fixed_str_type((size_t)str_len, 1);
    hsize_t adim[1] = {(hsize_t)n};
    hid_t sid = g_h5.H5Screate_simple(1, adim, NULL);
    hid_t aid = g_h5.H5Acreate2(oid, attr_name, stype, sid, H5P_DEFAULT, H5P_DEFAULT);
    herr_t st = -1;
    if (aid >= 0) {
        st = g_h5.H5Awrite(aid, stype, flat_vals);
        g_h5.H5Aclose(aid);
    }
    g_h5.H5Sclose(sid);
    g_h5.H5Tclose(stype);
    g_h5.H5Oclose(oid);
    return (st < 0) ? -1 : 0;
}

static void fill_p32(char *dst, const char *src) {
    memset(dst, ' ', 32);
    size_t n = strlen(src);
    if (n > 32) n = 32;
    memcpy(dst, src, n);
}

int32_t gp_h5_write_str_1d(int64_t fid, const char *path, int32_t n, int32_t str_len, const char *data) {
    hid_t stype = make_fixed_str_type((size_t)str_len, 1);
    hsize_t d[1] = {(hsize_t)n};
    int rc = write_dataset_nd((hid_t)fid, path, stype, 1, d, data, (n > 0) ? 1 : 0);
    g_h5.H5Tclose(stype);
    return rc;
}

int32_t gp_h5_write_i32_1d(int64_t fid, const char *path, int32_t n, const int32_t *data) {
    hsize_t d[1] = {(hsize_t)n};
    return write_dataset_nd((hid_t)fid, path, g_h5.T_STD_I32LE, 1, d, data, 1);
}

int32_t gp_h5_write_i32_2d(int64_t fid, const char *path, int32_t n0, int32_t n1, const int32_t *data) {
    hsize_t d[2] = {(hsize_t)n0, (hsize_t)n1};
    return write_dataset_nd((hid_t)fid, path, g_h5.T_STD_I32LE, 2, d, data, 1);
}

int32_t gp_h5_write_f32_1d(int64_t fid, const char *path, int32_t n, const float *data) {
    hsize_t d[1] = {(hsize_t)n};
    return write_dataset_nd((hid_t)fid, path, g_h5.T_IEEE_F32LE, 1, d, data, 1);
}

int32_t gp_h5_write_f32_2d(int64_t fid, const char *path, int32_t n0, int32_t n1, const float *data) {
    hsize_t d[2] = {(hsize_t)n0, (hsize_t)n1};
    return write_dataset_nd((hid_t)fid, path, g_h5.T_IEEE_F32LE, 2, d, data, 1);
}

int32_t gp_h5_write_xsec_value_u(int64_t fid, int32_t nrows, const float *data, int32_t is_si) {
    const char *path = "/Geometry/Cross Sections/Property Tables/XSEC Value";
    hsize_t d[2] = {(hsize_t)nrows, 23};
    int rc = write_dataset_nd((hid_t)fid, path, g_h5.T_IEEE_F32LE, 2, d, data, 1);
    if (rc != 0) return rc;

    static const char *names[23] = {
        "Elevation", "Area LOB", "Area Chan", "Area ROB",
        "Area Ineff LOB", "Area Ineff Chan", "Area Ineff ROB",
        "Conv LOB", "Conv Chan", "Conv ROB",
        "WP LOB", "WP Chan", "WP ROB",
        "Mann N LOB", "Mann N Chan", "Mann N ROB",
        "Top Width", "Top Width LOB", "Top Width Chan", "Top Width ROB",
        "Alpha", "Storage Area", "Beta"
    };
    const char *u_len = is_si ? "m" : "ft";
    const char *u_area = is_si ? "m^2" : "ft^2";
    const char *u_q = is_si ? "m^3/s" : "cfs";
    const char *units[23] = {
        u_len, u_area, u_area, u_area, u_area, u_area, u_area,
        u_q, u_q, u_q, u_len, u_len, u_len,
        "", "", "", u_len, u_len, u_len, u_len,
        "", u_area, ""
    };
    char flat[23 * 2 * 32];
    for (int i = 0; i < 23; ++i) {
        fill_p32(flat + (i * 2 + 0) * 32, names[i]);
        fill_p32(flat + (i * 2 + 1) * 32, units[i]);
    }
    hid_t did = g_h5.H5Dopen2((hid_t)fid, "Geometry/Cross Sections/Property Tables/XSEC Value", H5P_DEFAULT);
    if (did >= 0) {
        if (g_h5.H5Aexists(did, "Variables") > 0) g_h5.H5Adelete(did, "Variables");
        hid_t stype = make_fixed_str_type(32, 1);
        hsize_t adim[2] = {23, 2};
        hid_t asid = g_h5.H5Screate_simple(2, adim, NULL);
        hid_t aid = g_h5.H5Acreate2(did, "Variables", stype, asid, H5P_DEFAULT, H5P_DEFAULT);
        if (aid >= 0) {
            g_h5.H5Awrite(aid, stype, flat);
            g_h5.H5Aclose(aid);
        }
        g_h5.H5Sclose(asid);
        g_h5.H5Tclose(stype);
        g_h5.H5Dclose(did);
    }
    return 0;
}

int32_t gp_h5_write_xsec_value(int64_t fid, int32_t nrows, const float *data) {
    return gp_h5_write_xsec_value_u(fid, nrows, data, 0);
}

int32_t gp_h5_write_cell_value_u(int64_t fid, const char *path, int32_t nrows, const float *data, int32_t is_si) {
    hsize_t d[2] = {(hsize_t)nrows, 3};
    int rc = write_dataset_nd((hid_t)fid, path, g_h5.T_IEEE_F32LE, 2, d, data, 1);
    if (rc != 0) return rc;
    const char *u_len = is_si ? "m" : "ft";
    const char *u_area = is_si ? "m^2" : "ft^2";
    char flat[3 * 2 * 32];
    fill_p32(flat + 0 * 32, "Elevation"); fill_p32(flat + 1 * 32, u_len);
    fill_p32(flat + 2 * 32, "Volume");    fill_p32(flat + 3 * 32, u_area);
    fill_p32(flat + 4 * 32, "Area");      fill_p32(flat + 5 * 32, u_area);
    const char *rel = (path[0] == '/') ? path + 1 : path;
    hid_t did = g_h5.H5Dopen2((hid_t)fid, rel, H5P_DEFAULT);
    if (did >= 0) {
        if (g_h5.H5Aexists(did, "Variables") > 0) g_h5.H5Adelete(did, "Variables");
        hid_t stype = make_fixed_str_type(32, 1);
        hsize_t adim[2] = {3, 2};
        hid_t asid = g_h5.H5Screate_simple(2, adim, NULL);
        hid_t aid = g_h5.H5Acreate2(did, "Variables", stype, asid, H5P_DEFAULT, H5P_DEFAULT);
        if (aid >= 0) {
            g_h5.H5Awrite(aid, stype, flat);
            g_h5.H5Aclose(aid);
        }
        g_h5.H5Sclose(asid);
        g_h5.H5Tclose(stype);
        g_h5.H5Dclose(did);
    }
    return 0;
}

/* Exact 76B 6-field Node Attributes compound schema verified against installed 7.0.2 */
int32_t gp_h5_write_node_attributes(
    int64_t fid, int32_t n_nodes,
    const char *river16, const char *reach16, const char *station8,
    const char *name16, const char *type16, const int32_t *snet_type
) {
    if (ensure_group_path((hid_t)fid, "/Geometry/GeomPreprocess/Node Info") != 0) return -1;
    const char *path = "/Geometry/GeomPreprocess/Node Info/Node Attributes";
    delete_if_exists((hid_t)fid, path);

    hid_t s16 = make_fixed_str_type(16, 1);
    hid_t s8  = make_fixed_str_type(8, 1);
    hid_t ctype = g_h5.H5Tcreate(H5T_COMPOUND, 76);
    g_h5.H5Tinsert(ctype, "River",     0,  s16);
    g_h5.H5Tinsert(ctype, "Reach",     16, s16);
    g_h5.H5Tinsert(ctype, "Station",   32, s8);
    g_h5.H5Tinsert(ctype, "Name",      40, s16);
    g_h5.H5Tinsert(ctype, "Type",      56, s16);
    g_h5.H5Tinsert(ctype, "Snet Type", 72, g_h5.T_NATIVE_INT32);

    uint8_t *buf = (uint8_t*)calloc((size_t)(n_nodes > 0 ? n_nodes : 1), 76);
    if (!buf) { g_h5.H5Tclose(ctype); g_h5.H5Tclose(s16); g_h5.H5Tclose(s8); return -1; }
    for (int i = 0; i < n_nodes; ++i) {
        uint8_t *r = buf + (size_t)i * 76;
        memcpy(r + 0,  river16  + i * 16, 16);
        memcpy(r + 16, reach16  + i * 16, 16);
        memcpy(r + 32, station8 + i * 8,   8);
        memcpy(r + 40, name16   + i * 16, 16);
        memcpy(r + 56, type16   + i * 16, 16);
        *(int32_t*)(r + 72) = snet_type[i];
    }

    hsize_t dims[1] = {(hsize_t)n_nodes};
    hid_t sid = g_h5.H5Screate_simple(1, dims, NULL);
    hid_t did = g_h5.H5Dcreate2((hid_t)fid, path, ctype, sid, H5P_DEFAULT, H5P_DEFAULT, H5P_DEFAULT);
    herr_t st = -1;
    if (did >= 0) {
        if (n_nodes > 0) st = g_h5.H5Dwrite(did, ctype, H5S_ALL, H5S_ALL, H5P_DEFAULT, buf);
        else st = 0;
        g_h5.H5Dclose(did);
    }

    free(buf);
    g_h5.H5Sclose(sid);
    g_h5.H5Tclose(ctype);
    g_h5.H5Tclose(s16);
    g_h5.H5Tclose(s8);
    return (st < 0) ? -1 : 0;
}

static void read_comp_str_field(hid_t tid, const uint8_t *row, const char *col, char *dst, size_t dst_len) {
    memset(dst, ' ', dst_len);
    int idx = g_h5.H5Tget_member_index(tid, col);
    if (idx < 0) return;
    size_t off = g_h5.H5Tget_member_offset(tid, (unsigned)idx);
    hid_t mt = g_h5.H5Tget_member_type(tid, (unsigned)idx);
    size_t msz = g_h5.H5Tget_size(mt);
    g_h5.H5Tclose(mt);
    copy_cstr_padded(dst, dst_len, (const char*)(row + off), msz);
}

int32_t gp_h5_read_struct_info(
    int64_t fid, int32_t max_st, int32_t *n_st_out,
    int32_t *snn_id, char *st_type16, char *grp64,
    char *us_type16, char *ds_type16, char *us_sa32, char *ds_sa32
) {
    *n_st_out = 0;
    const char *path = "Geometry/Structures/Attributes";
    if (!path_exists((hid_t)fid, path) || max_st <= 0) return 0;
    hid_t did = g_h5.H5Dopen2((hid_t)fid, path, H5P_DEFAULT);
    if (did < 0) return -1;
    hid_t sid = g_h5.H5Dget_space(did);
    hsize_t dims[4] = {0, 0, 0, 0};
    int nd = g_h5.H5Sget_simple_extent_ndims(sid);
    if (nd > 0 && nd <= 4) g_h5.H5Sget_simple_extent_dims(sid, dims, NULL);
    g_h5.H5Sclose(sid);
    int32_t n = (nd >= 1) ? (int32_t)dims[0] : 0;
    if (n <= 0) { g_h5.H5Dclose(did); return 0; }
    hid_t tid = g_h5.H5Dget_type(did);
    size_t rsz = g_h5.H5Tget_size(tid);
    uint8_t *buf = (uint8_t*)calloc((size_t)n, rsz);
    if (!buf) { g_h5.H5Tclose(tid); g_h5.H5Dclose(did); return -1; }
    g_h5.H5Dread(did, tid, H5S_ALL, H5S_ALL, H5P_DEFAULT, buf);
    int isnn = g_h5.H5Tget_member_index(tid, "SNN ID");
    size_t osnn = (isnn >= 0) ? g_h5.H5Tget_member_offset(tid, (unsigned)isnn) : 0;
    int32_t lim = (n < max_st) ? n : max_st;
    for (int32_t i = 0; i < lim; ++i) {
        const uint8_t *r = buf + (size_t)i * rsz;
        snn_id[i] = (isnn >= 0) ? *(const int32_t*)(r + osnn) : 0;
        read_comp_str_field(tid, r, "Type",      st_type16 + (size_t)i * 16, 16);
        read_comp_str_field(tid, r, "Groupname", grp64     + (size_t)i * 64, 64);
        read_comp_str_field(tid, r, "US Type",   us_type16 + (size_t)i * 16, 16);
        read_comp_str_field(tid, r, "DS Type",   ds_type16 + (size_t)i * 16, 16);
        read_comp_str_field(tid, r, "US SA/2D",  us_sa32   + (size_t)i * 32, 32);
        read_comp_str_field(tid, r, "DS SA/2D",  ds_sa32   + (size_t)i * 32, 32);
    }
    *n_st_out = lim;
    free(buf);
    g_h5.H5Tclose(tid);
    g_h5.H5Dclose(did);
    return 0;
}


/* =========================================================================
 * Dynamic compound readers & 2D / Pipe / Structure HDF5 helpers
 * ========================================================================= */

static double read_comp_double(hid_t tid, const uint8_t *row, const char *col, double defval) {
    int idx = g_h5.H5Tget_member_index(tid, col);
    if (idx < 0) return defval;
    size_t off = g_h5.H5Tget_member_offset(tid, (unsigned)idx);
    hid_t mt = g_h5.H5Tget_member_type(tid, (unsigned)idx);
    int cls = g_h5.H5Tget_class(mt);
    size_t msz = g_h5.H5Tget_size(mt);
    g_h5.H5Tclose(mt);
    const uint8_t *p = row + off;
    if (cls == 1) { /* H5T_FLOAT */
        if (msz == 4) { float v; memcpy(&v, p, 4); return (double)v; }
        if (msz == 8) { double v; memcpy(&v, p, 8); return v; }
    } else if (cls == 0) { /* H5T_INTEGER */
        if (msz == 4) { int32_t v; memcpy(&v, p, 4); return (double)v; }
        if (msz == 1) { uint8_t v = *p; return (double)v; }
    }
    return defval;
}

static int32_t read_comp_i32(hid_t tid, const uint8_t *row, const char *col, int32_t defval) {
    int idx = g_h5.H5Tget_member_index(tid, col);
    if (idx < 0) return defval;
    size_t off = g_h5.H5Tget_member_offset(tid, (unsigned)idx);
    hid_t mt = g_h5.H5Tget_member_type(tid, (unsigned)idx);
    int cls = g_h5.H5Tget_class(mt);
    size_t msz = g_h5.H5Tget_size(mt);
    g_h5.H5Tclose(mt);
    const uint8_t *p = row + off;
    if (cls == 0) {
        if (msz == 4) { int32_t v; memcpy(&v, p, 4); return v; }
        if (msz == 1) { uint8_t v = *p; return (int32_t)v; }
        if (msz == 2) { int16_t v; memcpy(&v, p, 2); return (int32_t)v; }
    } else if (cls == 1) {
        if (msz == 4) { float v; memcpy(&v, p, 4); return (int32_t)v; }
        if (msz == 8) { double v; memcpy(&v, p, 8); return (int32_t)v; }
    }
    return defval;
}

int32_t gp_h5_list_subgroups(int64_t fid, const char *grp_path, int32_t max_items, int32_t str_len,
                              char *flat_names, int32_t *n_out) {
    *n_out = 0;
    if (!path_exists((hid_t)fid, grp_path) || max_items <= 0 || str_len <= 0) return 0;
    hid_t gid = g_h5.H5Gopen2((hid_t)fid, grp_path, H5P_DEFAULT);
    if (gid < 0) return -1;
    hsize_t num = 0;
    if (g_h5.H5Gget_num_objs(gid, &num) < 0) { g_h5.H5Gclose(gid); return -1; }
    int32_t cnt = 0;
    for (hsize_t i = 0; i < num && cnt < max_items; ++i) {
        int otype = g_h5.H5Gget_objtype_by_idx(gid, i);
        if (otype != 0) continue; /* H5G_GROUP == 0 */
        char nm[512];
        memset(nm, 0, sizeof(nm));
        g_h5.H5Gget_objname_by_idx(gid, i, nm, sizeof(nm) - 1);
        copy_cstr_padded(flat_names + (size_t)cnt * (size_t)str_len, str_len, nm, (int)strlen(nm));
        cnt++;
    }
    g_h5.H5Gclose(gid);
    *n_out = cnt;
    return 0;
}

int32_t gp_h5_get_attr_str(int64_t fid, const char *obj_path, const char *attr_name,
                           int32_t str_len, char *out_str) {
    if (str_len <= 0) return -1;
    memset(out_str, ' ', (size_t)str_len);
    char buf[1024];
    if (read_str_attr((hid_t)fid, obj_path, attr_name, buf, sizeof(buf)) != 0) return -1;
    copy_cstr_padded(out_str, str_len, buf, (int)strlen(buf));
    return 0;
}

int32_t gp_h5_set_attr_timestamp(int64_t fid, const char *obj_path, const char *attr_name) {
    SYSTEMTIME st;
    GetLocalTime(&st);
    char ts[64];
    snprintf(ts, sizeof(ts), "%02d/%02d/%04d %02d:%02d:%02d",
             (int)st.wMonth, (int)st.wDay, (int)st.wYear,
             (int)st.wHour, (int)st.wMinute, (int)st.wSecond);
    return gp_h5_set_attr_str_scalar(fid, obj_path, attr_name, ts);
}

int32_t gp_h5_read_f64(int64_t fid, const char *path, double *out) {
    if (!path_exists((hid_t)fid, path)) return -1;
    hid_t did = g_h5.H5Dopen2((hid_t)fid, path, H5P_DEFAULT);
    if (did < 0) return -1;
    herr_t st = g_h5.H5Dread(did, g_h5.T_NATIVE_DOUBLE, H5S_ALL, H5S_ALL, H5P_DEFAULT, out);
    g_h5.H5Dclose(did);
    return (st < 0) ? -1 : 0;
}

int32_t gp_h5_read_2d_attrs(
    int64_t fid, int32_t max_areas, int32_t *n_out,
    char *names64, float *mann, float *vol_tol, float *face_tol,
    float *face_area_tol, float *face_conv_ratio, float *spacing_dx, float *spacing_dy
) {
    *n_out = 0;
    const char *path = "Geometry/2D Flow Areas/Attributes";
    if (!path_exists((hid_t)fid, path) || max_areas <= 0) return 0;
    hid_t did = g_h5.H5Dopen2((hid_t)fid, path, H5P_DEFAULT);
    if (did < 0) return -1;
    hid_t sid = g_h5.H5Dget_space(did);
    hsize_t dims[4] = {0, 0, 0, 0};
    int nd = g_h5.H5Sget_simple_extent_ndims(sid);
    if (nd > 0 && nd <= 4) g_h5.H5Sget_simple_extent_dims(sid, dims, NULL);
    g_h5.H5Sclose(sid);
    int32_t n = (nd >= 1) ? (int32_t)dims[0] : 0;
    if (n <= 0) { g_h5.H5Dclose(did); return 0; }
    hid_t tid = g_h5.H5Dget_type(did);
    size_t rsz = g_h5.H5Tget_size(tid);
    uint8_t *buf = (uint8_t*)calloc((size_t)n, rsz);
    if (!buf) { g_h5.H5Tclose(tid); g_h5.H5Dclose(did); return -1; }
    g_h5.H5Dread(did, tid, H5S_ALL, H5S_ALL, H5P_DEFAULT, buf);
    int32_t lim = (n < max_areas) ? n : max_areas;
    for (int32_t i = 0; i < lim; ++i) {
        const uint8_t *r = buf + (size_t)i * rsz;
        read_comp_str_field(tid, r, "Name", names64 + (size_t)i * 64, 64);
        mann[i]            = (float)read_comp_double(tid, r, "Mann", 0.06);
        vol_tol[i]         = (float)read_comp_double(tid, r, "Cell Vol Tol", 0.01);
        face_tol[i]        = (float)read_comp_double(tid, r, "Face Profile Tol", 0.01);
        face_area_tol[i]   = (float)read_comp_double(tid, r, "Face Area Tol", 0.01);
        face_conv_ratio[i] = (float)read_comp_double(tid, r, "Face Conv Ratio", 0.02);
        spacing_dx[i]      = (float)read_comp_double(tid, r, "Spacing dx", 100.0);
        spacing_dy[i]      = (float)read_comp_double(tid, r, "Spacing dy", 100.0);
    }
    *n_out = lim;
    free(buf);
    g_h5.H5Tclose(tid);
    g_h5.H5Dclose(did);
    return 0;
}

int32_t gp_h5_read_pipe_conduits(
    int64_t fid, int32_t max_c, int32_t *n_out,
    char *name32, char *sys32, char *shape16,
    double *length, float *rise, float *span, float *mann,
    float *us_elev, float *ds_elev, float *slope
) {
    *n_out = 0;
    const char *path = "Geometry/Pipe Conduits/Attributes";
    if (!path_exists((hid_t)fid, path) || max_c <= 0) return 0;
    hid_t did = g_h5.H5Dopen2((hid_t)fid, path, H5P_DEFAULT);
    if (did < 0) return -1;
    hid_t sid = g_h5.H5Dget_space(did);
    hsize_t dims[4] = {0, 0, 0, 0};
    int nd = g_h5.H5Sget_simple_extent_ndims(sid);
    if (nd > 0 && nd <= 4) g_h5.H5Sget_simple_extent_dims(sid, dims, NULL);
    g_h5.H5Sclose(sid);
    int32_t n = (nd >= 1) ? (int32_t)dims[0] : 0;
    if (n <= 0) { g_h5.H5Dclose(did); return 0; }
    hid_t tid = g_h5.H5Dget_type(did);
    size_t rsz = g_h5.H5Tget_size(tid);
    uint8_t *buf = (uint8_t*)calloc((size_t)n, rsz);
    if (!buf) { g_h5.H5Tclose(tid); g_h5.H5Dclose(did); return -1; }
    g_h5.H5Dread(did, tid, H5S_ALL, H5S_ALL, H5P_DEFAULT, buf);
    int32_t lim = (n < max_c) ? n : max_c;
    for (int32_t i = 0; i < lim; ++i) {
        const uint8_t *r = buf + (size_t)i * rsz;
        read_comp_str_field(tid, r, "Name", name32 + (size_t)i * 32, 32);
        read_comp_str_field(tid, r, "System Name", sys32 + (size_t)i * 32, 32);
        read_comp_str_field(tid, r, "Shape", shape16 + (size_t)i * 16, 16);
        length[i]  = read_comp_double(tid, r, "Conduit Length", 0.0);
        rise[i]    = (float)read_comp_double(tid, r, "Rise", 1.0);
        span[i]    = (float)read_comp_double(tid, r, "Span", 1.0);
        mann[i]    = (float)read_comp_double(tid, r, "Manning's n", 0.013);
        us_elev[i] = (float)read_comp_double(tid, r, "US Elevation", 0.0);
        ds_elev[i] = (float)read_comp_double(tid, r, "DS Elevation", 0.0);
        slope[i]   = (float)read_comp_double(tid, r, "Slope", 0.0);
    }
    *n_out = lim;
    free(buf);
    g_h5.H5Tclose(tid);
    g_h5.H5Dclose(did);
    return 0;
}

int32_t gp_h5_read_pipe_nodes(
    int64_t fid, int32_t max_n, int32_t *n_out,
    char *name32, char *sys32, float *inv_elev, float *base_area,
    float *terr_elev, float *depth
) {
    *n_out = 0;
    const char *path = "Geometry/Pipe Nodes/Attributes";
    if (!path_exists((hid_t)fid, path) || max_n <= 0) return 0;
    hid_t did = g_h5.H5Dopen2((hid_t)fid, path, H5P_DEFAULT);
    if (did < 0) return -1;
    hid_t sid = g_h5.H5Dget_space(did);
    hsize_t dims[4] = {0, 0, 0, 0};
    int nd = g_h5.H5Sget_simple_extent_ndims(sid);
    if (nd > 0 && nd <= 4) g_h5.H5Sget_simple_extent_dims(sid, dims, NULL);
    g_h5.H5Sclose(sid);
    int32_t n = (nd >= 1) ? (int32_t)dims[0] : 0;
    if (n <= 0) { g_h5.H5Dclose(did); return 0; }
    hid_t tid = g_h5.H5Dget_type(did);
    size_t rsz = g_h5.H5Tget_size(tid);
    uint8_t *buf = (uint8_t*)calloc((size_t)n, rsz);
    if (!buf) { g_h5.H5Tclose(tid); g_h5.H5Dclose(did); return -1; }
    g_h5.H5Dread(did, tid, H5S_ALL, H5S_ALL, H5P_DEFAULT, buf);
    int32_t lim = (n < max_n) ? n : max_n;
    for (int32_t i = 0; i < lim; ++i) {
        const uint8_t *r = buf + (size_t)i * rsz;
        read_comp_str_field(tid, r, "Name", name32 + (size_t)i * 32, 32);
        read_comp_str_field(tid, r, "System Name", sys32 + (size_t)i * 32, 32);
        inv_elev[i]  = (float)read_comp_double(tid, r, "Invert Elevation", 0.0);
        base_area[i] = (float)read_comp_double(tid, r, "Base Area", 12.566);
        terr_elev[i] = (float)read_comp_double(tid, r, "Terrain Elevation", 0.0);
        depth[i]     = (float)read_comp_double(tid, r, "Depth", 5.0);
    }
    *n_out = lim;
    free(buf);
    g_h5.H5Tclose(tid);
    g_h5.H5Dclose(did);
    return 0;
}

int32_t gp_h5_read_pipe_faces_meta(
    int64_t fid, const char *dset_path, int32_t n_faces,
    int32_t *cond_id, float *cond_sta, int32_t *cell_us, int32_t *cell_ds, float *elev
) {
    if (!path_exists((hid_t)fid, dset_path) || n_faces <= 0) return -1;
    hid_t did = g_h5.H5Dopen2((hid_t)fid, dset_path, H5P_DEFAULT);
    if (did < 0) return -1;
    hid_t tid = g_h5.H5Dget_type(did);
    size_t rsz = g_h5.H5Tget_size(tid);
    uint8_t *buf = (uint8_t*)calloc((size_t)n_faces, rsz);
    if (!buf) { g_h5.H5Tclose(tid); g_h5.H5Dclose(did); return -1; }
    g_h5.H5Dread(did, tid, H5S_ALL, H5S_ALL, H5P_DEFAULT, buf);
    for (int32_t i = 0; i < n_faces; ++i) {
        const uint8_t *r = buf + (size_t)i * rsz;
        cond_id[i]  = read_comp_i32(tid, r, "ConduitID", -1);
        cond_sta[i] = (float)read_comp_double(tid, r, "ConduitStation", 0.0);
        cell_us[i]  = read_comp_i32(tid, r, "CellUS", -1);
        cell_ds[i]  = read_comp_i32(tid, r, "CellDS", -1);
        elev[i]     = (float)read_comp_double(tid, r, "Elevation", 0.0);
    }
    free(buf);
    g_h5.H5Tclose(tid);
    g_h5.H5Dclose(did);
    return 0;
}

int32_t gp_h5_write_pipe_face_shape_pts(int64_t fid, const char *dset_path, int32_t n, const int32_t *info_idx) {
    hid_t ctype = g_h5.H5Tcreate(H5T_COMPOUND, 4);
    g_h5.H5Tinsert(ctype, "Info Index", 0, g_h5.T_STD_I32LE);
    hsize_t d[1] = {(hsize_t)n};
    int rc = write_dataset_nd((hid_t)fid, dset_path, ctype, 1, d, info_idx, (n > 0) ? 1 : 0);
    g_h5.H5Tclose(ctype);
    return rc;
}

int32_t gp_h5_write_pipe_face_prop_tbl(
    int64_t fid, const char *dset_path, int32_t n,
    const float *nx, const float *ny, const float *elev,
    const int32_t *info_idx, const int32_t *cond_idx
) {
    hid_t ctype = g_h5.H5Tcreate(H5T_COMPOUND, 20);
    g_h5.H5Tinsert(ctype, "Normal X",      0,  g_h5.T_IEEE_F32LE);
    g_h5.H5Tinsert(ctype, "Normal Y",      4,  g_h5.T_IEEE_F32LE);
    g_h5.H5Tinsert(ctype, "Elevation",     8,  g_h5.T_IEEE_F32LE);
    g_h5.H5Tinsert(ctype, "Info Index",    12, g_h5.T_STD_I32LE);
    g_h5.H5Tinsert(ctype, "Conduit Index", 16, g_h5.T_STD_I32LE);
    uint8_t *buf = (uint8_t*)calloc((size_t)(n > 0 ? n : 1), 20);
    if (!buf) { g_h5.H5Tclose(ctype); return -1; }
    for (int32_t i = 0; i < n; ++i) {
        uint8_t *r = buf + (size_t)i * 20;
        memcpy(r + 0,  &nx[i],       4);
        memcpy(r + 4,  &ny[i],       4);
        memcpy(r + 8,  &elev[i],     4);
        memcpy(r + 12, &info_idx[i], 4);
        memcpy(r + 16, &cond_idx[i], 4);
    }
    hsize_t d[1] = {(hsize_t)n};
    int rc = write_dataset_nd((hid_t)fid, dset_path, ctype, 1, d, buf, (n > 0) ? 1 : 0);
    free(buf);
    g_h5.H5Tclose(ctype);
    return rc;
}

int32_t gp_h5_write_pipe_cell_prop_tbl(
    int64_t fid, const char *dset_path, int32_t n,
    const float *us_elev, const float *ds_elev, const float *min_elev,
    const float *area, const int32_t *info_idx
) {
    hid_t ctype = g_h5.H5Tcreate(H5T_COMPOUND, 20);
    g_h5.H5Tinsert(ctype, "US Face Elevation", 0,  g_h5.T_IEEE_F32LE);
    g_h5.H5Tinsert(ctype, "DS Face Elevation", 4,  g_h5.T_IEEE_F32LE);
    g_h5.H5Tinsert(ctype, "Min Elevation",     8,  g_h5.T_IEEE_F32LE);
    g_h5.H5Tinsert(ctype, "Area",              12, g_h5.T_IEEE_F32LE);
    g_h5.H5Tinsert(ctype, "Info Index",        16, g_h5.T_STD_I32LE);
    uint8_t *buf = (uint8_t*)calloc((size_t)(n > 0 ? n : 1), 20);
    if (!buf) { g_h5.H5Tclose(ctype); return -1; }
    for (int32_t i = 0; i < n; ++i) {
        uint8_t *r = buf + (size_t)i * 20;
        memcpy(r + 0,  &us_elev[i],  4);
        memcpy(r + 4,  &ds_elev[i],  4);
        memcpy(r + 8,  &min_elev[i], 4);
        memcpy(r + 12, &area[i],     4);
        memcpy(r + 16, &info_idx[i], 4);
    }
    hsize_t d[1] = {(hsize_t)n};
    int rc = write_dataset_nd((hid_t)fid, dset_path, ctype, 1, d, buf, (n > 0) ? 1 : 0);
    free(buf);
    g_h5.H5Tclose(ctype);
    return rc;
}

int32_t gp_h5_read_struct_full(
    int64_t fid, int32_t max_st, int32_t *n_out,
    int32_t *snn_id, char *st_type16, char *grp64,
    char *river16, char *reach16, char *rs8,
    float *us_dist, float *weir_width, float *weir_max_subm, float *weir_min_el, float *weir_coef,
    int32_t *culv_grps, int32_t *gate_grps,
    int32_t *htab_ff_pts, int32_t *htab_rc_cnt, int32_t *htab_rc_pts,
    float *htab_hw_max, float *htab_tw_max, float *htab_max_flow,
    float *br_contr, float *br_expan, int32_t *use_override_htab, int32_t *pressure_eg,
    float *us_lb, float *us_rb, float *ds_lb, float *ds_rb,
    float *us_ineff_ls, float *us_ineff_le, float *us_ineff_rs, float *us_ineff_re,
    float *ds_ineff_ls, float *ds_ineff_le, float *ds_ineff_rs, float *ds_ineff_re
) {
    *n_out = 0;
    const char *path = "Geometry/Structures/Attributes";
    if (!path_exists((hid_t)fid, path) || max_st <= 0) return 0;
    hid_t did = g_h5.H5Dopen2((hid_t)fid, path, H5P_DEFAULT);
    if (did < 0) return -1;
    hid_t sid = g_h5.H5Dget_space(did);
    hsize_t dims[4] = {0, 0, 0, 0};
    int nd = g_h5.H5Sget_simple_extent_ndims(sid);
    if (nd > 0 && nd <= 4) g_h5.H5Sget_simple_extent_dims(sid, dims, NULL);
    g_h5.H5Sclose(sid);
    int32_t n = (nd >= 1) ? (int32_t)dims[0] : 0;
    if (n <= 0) { g_h5.H5Dclose(did); return 0; }
    hid_t tid = g_h5.H5Dget_type(did);
    size_t rsz = g_h5.H5Tget_size(tid);
    uint8_t *buf = (uint8_t*)calloc((size_t)n, rsz);
    if (!buf) { g_h5.H5Tclose(tid); g_h5.H5Dclose(did); return -1; }
    g_h5.H5Dread(did, tid, H5S_ALL, H5S_ALL, H5P_DEFAULT, buf);
    int32_t lim = (n < max_st) ? n : max_st;
    for (int32_t i = 0; i < lim; ++i) {
        const uint8_t *r = buf + (size_t)i * rsz;
        snn_id[i]            = read_comp_i32(tid, r, "SNN ID", 0);
        read_comp_str_field(tid, r, "Type",      st_type16 + (size_t)i * 16, 16);
        read_comp_str_field(tid, r, "Groupname", grp64     + (size_t)i * 64, 64);
        read_comp_str_field(tid, r, "River",     river16   + (size_t)i * 16, 16);
        read_comp_str_field(tid, r, "Reach",     reach16   + (size_t)i * 16, 16);
        read_comp_str_field(tid, r, "RS",        rs8       + (size_t)i * 8,  8);
        us_dist[i]           = (float)read_comp_double(tid, r, "Upstream Distance", 0.0);
        weir_width[i]        = (float)read_comp_double(tid, r, "Weir Width", 0.0);
        weir_max_subm[i]     = (float)read_comp_double(tid, r, "Weir Max Submergence", 0.98);
        weir_min_el[i]       = (float)read_comp_double(tid, r, "Weir Min Elevation", 1e30);
        weir_coef[i]         = (float)read_comp_double(tid, r, "Weir Coef", 2.6);
        culv_grps[i]         = read_comp_i32(tid, r, "Culvert Groups", 0);
        gate_grps[i]         = read_comp_i32(tid, r, "Gate Groups", 0);
        htab_ff_pts[i]       = read_comp_i32(tid, r, "HTAB FF Points", 50);
        htab_rc_cnt[i]       = read_comp_i32(tid, r, "HTAB RC Count", 20);
        htab_rc_pts[i]       = read_comp_i32(tid, r, "HTAB RC Points", 20);
        htab_hw_max[i]       = (float)read_comp_double(tid, r, "HTAB HW Max", 0.0);
        htab_tw_max[i]       = (float)read_comp_double(tid, r, "HTAB TW Max", 0.0);
        htab_max_flow[i]     = (float)read_comp_double(tid, r, "HTAB Max Flow", 0.0);
        br_contr[i]          = (float)read_comp_double(tid, r, "BR Contraction", 0.1);
        br_expan[i]          = (float)read_comp_double(tid, r, "BR Expansion", 0.3);
        use_override_htab[i] = read_comp_i32(tid, r, "Use Override HTabIBCurves", 0);
        pressure_eg[i] = read_comp_i32(tid, r, "Use EG for Pressure Criteria", -1);
        us_lb[i]             = (float)read_comp_double(tid, r, "BR US Left Bank", -1.0);
        us_rb[i]             = (float)read_comp_double(tid, r, "BR US Right Bank", -1.0);
        ds_lb[i]             = (float)read_comp_double(tid, r, "BR DS Left Bank", -1.0);
        ds_rb[i]             = (float)read_comp_double(tid, r, "BR DS Right Bank", -1.0);
        us_ineff_ls[i]       = (float)read_comp_double(tid, r, "US Ineff Left Sta", -1e30);
        us_ineff_le[i]       = (float)read_comp_double(tid, r, "US Ineff Left Elev", -1e30);
        us_ineff_rs[i]       = (float)read_comp_double(tid, r, "US Ineff Right Sta", -1e30);
        us_ineff_re[i]       = (float)read_comp_double(tid, r, "US Ineff Right Elev", -1e30);
        ds_ineff_ls[i]       = (float)read_comp_double(tid, r, "DS Ineff Left Sta", -1e30);
        ds_ineff_le[i]       = (float)read_comp_double(tid, r, "DS Ineff Left Elev", -1e30);
        ds_ineff_rs[i]       = (float)read_comp_double(tid, r, "DS Ineff Right Sta", -1e30);
        ds_ineff_re[i]       = (float)read_comp_double(tid, r, "DS Ineff Right Elev", -1e30);
    }
    *n_out = lim;
    free(buf);
    g_h5.H5Tclose(tid);
    g_h5.H5Dclose(did);
    return 0;
}

int32_t gp_h5_read_struct_table_info(
    int64_t fid, int32_t max_st, int32_t *n_out,
    int32_t *us_xs_idx, int32_t *us_xs_cnt, int32_t *us_br_idx, int32_t *us_br_cnt,
    int32_t *us_weir_idx, int32_t *us_weir_cnt, int32_t *us_lid_idx, int32_t *us_lid_cnt,
    int32_t *ds_xs_idx, int32_t *ds_xs_cnt, int32_t *ds_br_idx, int32_t *ds_br_cnt,
    int32_t *ds_weir_idx, int32_t *ds_weir_cnt, int32_t *ds_lid_idx, int32_t *ds_lid_cnt,
    int32_t *us_mann_idx, int32_t *us_mann_cnt, int32_t *ds_mann_idx, int32_t *ds_mann_cnt
) {
    *n_out = 0;
    const char *path = "Geometry/Structures/Table Info";
    if (!path_exists((hid_t)fid, path) || max_st <= 0) return 0;
    hid_t did = g_h5.H5Dopen2((hid_t)fid, path, H5P_DEFAULT);
    if (did < 0) return -1;
    hid_t sid = g_h5.H5Dget_space(did);
    hsize_t dims[4] = {0, 0, 0, 0};
    int nd = g_h5.H5Sget_simple_extent_ndims(sid);
    if (nd > 0 && nd <= 4) g_h5.H5Sget_simple_extent_dims(sid, dims, NULL);
    g_h5.H5Sclose(sid);
    int32_t n = (nd >= 1) ? (int32_t)dims[0] : 0;
    if (n <= 0) { g_h5.H5Dclose(did); return 0; }
    hid_t tid = g_h5.H5Dget_type(did);
    size_t rsz = g_h5.H5Tget_size(tid);
    uint8_t *buf = (uint8_t*)calloc((size_t)n, rsz);
    if (!buf) { g_h5.H5Tclose(tid); g_h5.H5Dclose(did); return -1; }
    g_h5.H5Dread(did, tid, H5S_ALL, H5S_ALL, H5P_DEFAULT, buf);
    int32_t lim = (n < max_st) ? n : max_st;
    for (int32_t i = 0; i < lim; ++i) {
        const uint8_t *r = buf + (size_t)i * rsz;
        us_xs_idx[i]   = read_comp_i32(tid, r, "US XS Profile (Index)", 0);
        us_xs_cnt[i]   = read_comp_i32(tid, r, "US XS Profile (Count)", 0);
        us_br_idx[i]   = read_comp_i32(tid, r, "US BR Profile (Index)", 0);
        us_br_cnt[i]   = read_comp_i32(tid, r, "US BR Profile (Count)", 0);
        us_weir_idx[i] = read_comp_i32(tid, r, "US BR Weir Profile (Index)", 0);
        us_weir_cnt[i] = read_comp_i32(tid, r, "US BR Weir Profile (Count)", 0);
        us_lid_idx[i]  = read_comp_i32(tid, r, "US BR Lid Profile (Index)", 0);
        us_lid_cnt[i]  = read_comp_i32(tid, r, "US BR Lid Profile (Count)", 0);
        ds_xs_idx[i]   = read_comp_i32(tid, r, "DS XS Profile (Index)", 0);
        ds_xs_cnt[i]   = read_comp_i32(tid, r, "DS XS Profile (Count)", 0);
        ds_br_idx[i]   = read_comp_i32(tid, r, "DS BR Profile (Index)", 0);
        ds_br_cnt[i]   = read_comp_i32(tid, r, "DS BR Profile (Count)", 0);
        ds_weir_idx[i] = read_comp_i32(tid, r, "DS BR Weir Profile (Index)", 0);
        ds_weir_cnt[i] = read_comp_i32(tid, r, "DS BR Weir Profile (Count)", 0);
        ds_lid_idx[i]  = read_comp_i32(tid, r, "DS BR Lid Profile (Index)", 0);
        ds_lid_cnt[i]  = read_comp_i32(tid, r, "DS BR Lid Profile (Count)", 0);
        us_mann_idx[i] = read_comp_i32(tid, r, "US XS Mann (Index)", 0);
        us_mann_cnt[i] = read_comp_i32(tid, r, "US XS Mann (Count)", 0);
        ds_mann_idx[i] = read_comp_i32(tid, r, "DS XS Mann (Index)", 0);
        ds_mann_cnt[i] = read_comp_i32(tid, r, "DS XS Mann (Count)", 0);
    }
    *n_out = lim;
    free(buf);
    g_h5.H5Tclose(tid);
    g_h5.H5Dclose(did);
    return 0;
}

int32_t gp_h5_read_struct_bridge_coef(
    int64_t fid, int32_t max_b, int32_t *n_out,
    int32_t *struct_id, int32_t *low_ss, int32_t *use_mom, float *mom_cd,
    int32_t *use_yarn, float *yarn_k, int32_t *high_ss, float *subm_in_cd,
    float *subm_io_cd, float *low_cord_weir
) {
    *n_out = 0;
    const char *path = "Geometry/Structures/Bridge Coefficient Attributes";
    if (!path_exists((hid_t)fid, path) || max_b <= 0) return 0;
    hid_t did = g_h5.H5Dopen2((hid_t)fid, path, H5P_DEFAULT);
    if (did < 0) return -1;
    hid_t sid = g_h5.H5Dget_space(did);
    hsize_t dims[4] = {0, 0, 0, 0};
    int nd = g_h5.H5Sget_simple_extent_ndims(sid);
    if (nd > 0 && nd <= 4) g_h5.H5Sget_simple_extent_dims(sid, dims, NULL);
    g_h5.H5Sclose(sid);
    int32_t n = (nd >= 1) ? (int32_t)dims[0] : 0;
    if (n <= 0) { g_h5.H5Dclose(did); return 0; }
    hid_t tid = g_h5.H5Dget_type(did);
    size_t rsz = g_h5.H5Tget_size(tid);
    uint8_t *buf = (uint8_t*)calloc((size_t)n, rsz);
    if (!buf) { g_h5.H5Tclose(tid); g_h5.H5Dclose(did); return -1; }
    g_h5.H5Dread(did, tid, H5S_ALL, H5S_ALL, H5P_DEFAULT, buf);
    int32_t lim = (n < max_b) ? n : max_b;
    for (int32_t i = 0; i < lim; ++i) {
        const uint8_t *r = buf + (size_t)i * rsz;
        struct_id[i]     = read_comp_i32(tid, r, "Structure ID", -1);
        low_ss[i]        = read_comp_i32(tid, r, "Low Standard Step", 1);
        use_mom[i]       = read_comp_i32(tid, r, "Use Momentum", 0);
        mom_cd[i]        = (float)read_comp_double(tid, r, "Momentum Cd", 1.2);
        use_yarn[i]      = read_comp_i32(tid, r, "Use Yarnell", 0);
        yarn_k[i]        = (float)read_comp_double(tid, r, "Yarnell K", 1.05);
        high_ss[i]       = read_comp_i32(tid, r, "Use High Standard Step", 1);
        subm_in_cd[i]    = (float)read_comp_double(tid, r, "Submerged Inlet Cd", 0.5);
        subm_io_cd[i]    = (float)read_comp_double(tid, r, "Submerged Inlet-Outlet Cd", 0.8);
        low_cord_weir[i] = (float)read_comp_double(tid, r, "Low Cord Weir Check", 0.0);
    }
    *n_out = lim;
    free(buf);
    g_h5.H5Tclose(tid);
    g_h5.H5Dclose(did);
    return 0;
}

int32_t gp_h5_read_struct_piers(
    int64_t fid, int32_t max_p, int32_t *n_out,
    int32_t *struct_id, float *us_sta, float *ds_sta, int32_t *us_prof_idx, int32_t *us_prof_cnt
) {
    *n_out = 0;
    const char *path = "Geometry/Structures/Pier Attributes";
    if (!path_exists((hid_t)fid, path) || max_p <= 0) return 0;
    hid_t did = g_h5.H5Dopen2((hid_t)fid, path, H5P_DEFAULT);
    if (did < 0) return -1;
    hid_t sid = g_h5.H5Dget_space(did);
    hsize_t dims[4] = {0, 0, 0, 0};
    int nd = g_h5.H5Sget_simple_extent_ndims(sid);
    if (nd > 0 && nd <= 4) g_h5.H5Sget_simple_extent_dims(sid, dims, NULL);
    g_h5.H5Sclose(sid);
    int32_t n = (nd >= 1) ? (int32_t)dims[0] : 0;
    if (n <= 0) { g_h5.H5Dclose(did); return 0; }
    hid_t tid = g_h5.H5Dget_type(did);
    size_t rsz = g_h5.H5Tget_size(tid);
    uint8_t *buf = (uint8_t*)calloc((size_t)n, rsz);
    if (!buf) { g_h5.H5Tclose(tid); g_h5.H5Dclose(did); return -1; }
    g_h5.H5Dread(did, tid, H5S_ALL, H5S_ALL, H5P_DEFAULT, buf);
    int32_t lim = (n < max_p) ? n : max_p;
    for (int32_t i = 0; i < lim; ++i) {
        const uint8_t *r = buf + (size_t)i * rsz;
        struct_id[i]   = read_comp_i32(tid, r, "Structure ID", -1);
        us_sta[i]      = (float)read_comp_double(tid, r, "US Station", 0.0);
        ds_sta[i]      = (float)read_comp_double(tid, r, "DS Station", 0.0);
        us_prof_idx[i] = read_comp_i32(tid, r, "US Profile (Index)", 0);
        us_prof_cnt[i] = read_comp_i32(tid, r, "US Profile (Count)", 0);
    }
    *n_out = lim;
    free(buf);
    g_h5.H5Tclose(tid);
    g_h5.H5Dclose(did);
    return 0;
}

int32_t gp_h5_read_struct_culverts(
    int64_t fid, int32_t max_c, int32_t *n_out,
    int32_t *struct_id, int32_t *shape, float *rise, float *span, float *length,
    float *mann_top, float *mann_bot, float *ent_loss, float *exit_loss,
    float *us_inv, float *ds_inv, int32_t *barrels, int32_t *chart, int32_t *scale
) {
    *n_out = 0;
    const char *path = "Geometry/Structures/Culvert Groups/Attributes";
    if (!path_exists((hid_t)fid, path) || max_c <= 0) return 0;
    hid_t did = g_h5.H5Dopen2((hid_t)fid, path, H5P_DEFAULT);
    if (did < 0) return -1;
    hid_t sid = g_h5.H5Dget_space(did);
    hsize_t dims[4] = {0, 0, 0, 0};
    int nd = g_h5.H5Sget_simple_extent_ndims(sid);
    if (nd > 0 && nd <= 4) g_h5.H5Sget_simple_extent_dims(sid, dims, NULL);
    g_h5.H5Sclose(sid);
    int32_t n = (nd >= 1) ? (int32_t)dims[0] : 0;
    if (n <= 0) { g_h5.H5Dclose(did); return 0; }
    hid_t tid = g_h5.H5Dget_type(did);
    size_t rsz = g_h5.H5Tget_size(tid);
    uint8_t *buf = (uint8_t*)calloc((size_t)n, rsz);
    if (!buf) { g_h5.H5Tclose(tid); g_h5.H5Dclose(did); return -1; }
    g_h5.H5Dread(did, tid, H5S_ALL, H5S_ALL, H5P_DEFAULT, buf);
    int32_t lim = (n < max_c) ? n : max_c;
    for (int32_t i = 0; i < lim; ++i) {
        const uint8_t *r = buf + (size_t)i * rsz;
        struct_id[i] = read_comp_i32(tid, r, "Structure ID", -1);
        shape[i]     = read_comp_i32(tid, r, "Shape", 1);
        rise[i]      = (float)read_comp_double(tid, r, "Rise", 1.0);
        span[i]      = (float)read_comp_double(tid, r, "Span", 1.0);
        length[i]    = (float)read_comp_double(tid, r, "Length", 50.0);
        mann_top[i]  = (float)read_comp_double(tid, r, "Mann Top", 0.013);
        mann_bot[i]  = (float)read_comp_double(tid, r, "Mann Bottom", 0.013);
        ent_loss[i]  = (float)read_comp_double(tid, r, "Entrance Loss", 0.5);
        exit_loss[i] = (float)read_comp_double(tid, r, "Exit Loss", 1.0);
        us_inv[i]    = (float)read_comp_double(tid, r, "US Invert", 0.0);
        ds_inv[i]    = (float)read_comp_double(tid, r, "DS Invert", 0.0);
        barrels[i]   = read_comp_i32(tid, r, "Barrels", 1);
        chart[i]     = read_comp_i32(tid, r, "Chart", 1);
        scale[i]     = read_comp_i32(tid, r, "Scale", 1);
    }
    *n_out = lim;
    free(buf);
    g_h5.H5Tclose(tid);
    g_h5.H5Dclose(did);
    return 0;
}

int32_t gp_h5_read_struct_gates(
    int64_t fid, int32_t max_g, int32_t *n_out,
    int32_t *struct_id, float *width, float *height, float *invert,
    int32_t *method, float *sluice_c, float *radial_c, float *orifice_c,
    float *weir_c, int32_t *openings
) {
    *n_out = 0;
    const char *path = "Geometry/Structures/Gate Groups/Attributes";
    if (!path_exists((hid_t)fid, path) || max_g <= 0) return 0;
    hid_t did = g_h5.H5Dopen2((hid_t)fid, path, H5P_DEFAULT);
    if (did < 0) return -1;
    hid_t sid = g_h5.H5Dget_space(did);
    hsize_t dims[4] = {0, 0, 0, 0};
    int nd = g_h5.H5Sget_simple_extent_ndims(sid);
    if (nd > 0 && nd <= 4) g_h5.H5Sget_simple_extent_dims(sid, dims, NULL);
    g_h5.H5Sclose(sid);
    int32_t n = (nd >= 1) ? (int32_t)dims[0] : 0;
    if (n <= 0) { g_h5.H5Dclose(did); return 0; }
    hid_t tid = g_h5.H5Dget_type(did);
    size_t rsz = g_h5.H5Tget_size(tid);
    uint8_t *buf = (uint8_t*)calloc((size_t)n, rsz);
    if (!buf) { g_h5.H5Tclose(tid); g_h5.H5Dclose(did); return -1; }
    g_h5.H5Dread(did, tid, H5S_ALL, H5S_ALL, H5P_DEFAULT, buf);
    int32_t lim = (n < max_g) ? n : max_g;
    for (int32_t i = 0; i < lim; ++i) {
        const uint8_t *r = buf + (size_t)i * rsz;
        struct_id[i] = read_comp_i32(tid, r, "Structure ID", -1);
        width[i]     = (float)read_comp_double(tid, r, "Width", 1.0);
        height[i]    = (float)read_comp_double(tid, r, "Height", 1.0);
        invert[i]    = (float)read_comp_double(tid, r, "Invert", 0.0);
        method[i]    = read_comp_i32(tid, r, "Method", 0);
        sluice_c[i]  = (float)read_comp_double(tid, r, "Sluice Coef", 0.6);
        radial_c[i]  = (float)read_comp_double(tid, r, "Radial Coef", 0.8);
        orifice_c[i] = (float)read_comp_double(tid, r, "Orifice Coef", 0.8);
        weir_c[i]    = (float)read_comp_double(tid, r, "Weir Coef", 3.0);
        openings[i]  = read_comp_i32(tid, r, "Openings", 1);
    }
    *n_out = lim;
    free(buf);
    g_h5.H5Tclose(tid);
    g_h5.H5Dclose(did);
    return 0;
}

int32_t gp_h5_set_attr_str_2d(int64_t fid, const char *obj_path, const char *attr_name,
                              int32_t d0, int32_t d1, int32_t str_len, const char *flat_vals) {
    if (!path_exists((hid_t)fid, obj_path) || d0 <= 0 || d1 <= 0 || str_len <= 0) return -1;
    hid_t oid = g_h5.H5Oopen((hid_t)fid, obj_path, H5P_DEFAULT);
    if (oid < 0) return -1;
    if (g_h5.H5Aexists(oid, attr_name) > 0) g_h5.H5Adelete(oid, attr_name);
    hid_t stype = make_fixed_str_type((size_t)str_len, 1);
    hsize_t adim[2] = {(hsize_t)d0, (hsize_t)d1};
    hid_t sid = g_h5.H5Screate_simple(2, adim, NULL);
    hid_t aid = g_h5.H5Acreate2(oid, attr_name, stype, sid, H5P_DEFAULT, H5P_DEFAULT);
    herr_t st = -1;
    if (aid >= 0) {
        st = g_h5.H5Awrite(aid, stype, flat_vals);
        g_h5.H5Aclose(aid);
    }
    g_h5.H5Sclose(sid);
    g_h5.H5Tclose(stype);
    g_h5.H5Oclose(oid);
    return (st < 0) ? -1 : 0;
}
