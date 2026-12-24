/*
 * Pure-Win32 (KERNEL32.dll-only) deterministic parallel worker pool and
 * 2D subgrid finite-volume / active-set CSR PCG computational kernels.
 *
 * Design invariants:
 * - Uses ONLY Win32 KERNEL32.dll + UCRT (CreateThread, CreateEventA, SetEvent,
 *   WaitForSingleObject, GetSystemInfo, GetEnvironmentVariableA, SwitchToThread).
 *   ZERO dependency on libgomp, libwinpthread, or libiomp.
 * - Strict bit-for-bit (0.0 ULP) determinism across RAS_THREADS=1, 2, 4, 8, ...
 *   via fixed-block (PCG_BLK_SIZE=256) reductions and per-face output buffers
 *   scattered sequentially by the caller.
 * - Auto-activates worker threads ONLY when item count >= 2048 so small meshes
 *   incur zero thread creation or synchronization overhead.
 */

#define WIN32_LEAN_AND_MEAN
#include <windows.h>
#include <stdint.h>
#include <stdlib.h>
#include <string.h>
#include <math.h>

#define MAX_PAR_THREADS   16
#define MAX_WORKERS       (MAX_PAR_THREADS - 1)
#define PAR_MIN_DEFAULT   2048
#define PCG_BLK_SIZE      256
#define WORKER_SPIN_ITERS 4096

typedef void (*win32_par_fn_t)(int32_t i_start, int32_t i_end, void *ctx);

typedef struct {
    int32_t worker_idx; /* 0 .. MAX_WORKERS - 1 (tid = worker_idx + 1) */
} worker_arg_t;

static volatile LONG g_pool_inited    = 0;
static int32_t       g_active_threads = 1;
static int32_t       g_created_workers = 0;

static HANDLE        g_worker_threads[MAX_WORKERS];
static HANDLE        g_wake_ev[MAX_WORKERS];
static worker_arg_t  g_worker_args[MAX_WORKERS];
static volatile LONG g_worker_sleeping[MAX_WORKERS];

static volatile LONG g_shutdown     = 0;
static volatile LONG g_in_par       = 0;
static volatile LONG g_job_gen      = 0;
static volatile LONG g_job_nthreads = 1;
static volatile LONG g_job_n        = 0;
static volatile LONG g_job_chunk    = 1;
static volatile LONG g_job_next     = 0;
static win32_par_fn_t volatile g_job_fn = NULL;
static void *volatile          g_job_ctx = NULL;
static volatile LONG g_done_count   = 0;

static double *g_blk_buf = NULL;
static int32_t g_blk_cap = 0;

static inline double fmax_d(double a, double b) { return a >= b ? a : b; }
static inline double fmin_d(double a, double b) { return a <= b ? a : b; }

static DWORD WINAPI worker_thread_main(LPVOID param) {
    worker_arg_t *arg = (worker_arg_t *)param;
    const int32_t w = arg->worker_idx;
    const int32_t tid = w + 1;
    LONG seen_gen = 0;

    for (;;) {
        LONG gen = InterlockedCompareExchange(&g_job_gen, 0, 0);
        if (gen == seen_gen) {
            int spin;
            for (spin = 0; spin < WORKER_SPIN_ITERS; ++spin) {
                YieldProcessor();
                gen = InterlockedCompareExchange(&g_job_gen, 0, 0);
                if (gen != seen_gen || InterlockedCompareExchange(&g_shutdown, 0, 0) != 0) {
                    break;
                }
            }
        }
        if (InterlockedCompareExchange(&g_shutdown, 0, 0) != 0) {
            return 0;
        }
        if (gen == seen_gen) {
            /* Dekker protocol: publish sleeping=1 (full fence), then re-check g_job_gen */
            InterlockedExchange(&g_worker_sleeping[w], 1);
            gen = InterlockedCompareExchange(&g_job_gen, 0, 0);
            if (gen == seen_gen && InterlockedCompareExchange(&g_shutdown, 0, 0) == 0) {
                WaitForSingleObject(g_wake_ev[w], INFINITE);
            }
            InterlockedExchange(&g_worker_sleeping[w], 0);
            if (InterlockedCompareExchange(&g_shutdown, 0, 0) != 0) {
                return 0;
            }
            continue;
        }

        seen_gen = gen;
        LONG nt = InterlockedCompareExchange(&g_job_nthreads, 0, 0);
        if (tid < nt) {
            const int32_t n     = (int32_t)InterlockedCompareExchange(&g_job_n, 0, 0);
            const int32_t chunk = (int32_t)InterlockedCompareExchange(&g_job_chunk, 0, 0);
            win32_par_fn_t fn   = g_job_fn;
            void *ctx           = (void *)g_job_ctx;
            for (;;) {
                int32_t s = (int32_t)InterlockedExchangeAdd(&g_job_next, (LONG)chunk);
                if (s >= n) break;
                int32_t e = s + chunk;
                if (e > n) e = n;
                fn(s, e, ctx);
            }
            InterlockedIncrement(&g_done_count);
        }
    }
}

static void init_default_threads(void) {
    if (InterlockedCompareExchange(&g_pool_inited, 0, 0) != 0) {
        return;
    }
    int32_t nt = 1;
    char env_buf[64];
    DWORD len = GetEnvironmentVariableA("RAS_THREADS", env_buf, (DWORD)sizeof(env_buf));
    if (len > 0 && len < sizeof(env_buf)) {
        int val = atoi(env_buf);
        if (val >= 1) {
            nt = (int32_t)val;
        }
    } else {
        SYSTEM_INFO si;
        GetSystemInfo(&si);
        int32_t ncpu = (int32_t)si.dwNumberOfProcessors;
        if (ncpu < 1) ncpu = 1;
        /* Default to min(4, ncpu) to avoid memory-bandwidth contention on CSR SpMV */
        nt = ncpu > 4 ? 4 : ncpu;
    }
    if (nt < 1) nt = 1;
    if (nt > MAX_PAR_THREADS) nt = MAX_PAR_THREADS;
    g_active_threads = nt;
    InterlockedExchange(&g_pool_inited, 1);
}

static void ensure_workers_created(int32_t desired_threads) {
    int32_t need_workers = desired_threads - 1;
    if (need_workers > MAX_WORKERS) need_workers = MAX_WORKERS;
    while (g_created_workers < need_workers) {
        int32_t w = g_created_workers;
        g_wake_ev[w] = CreateEventA(NULL, FALSE, FALSE, NULL);
        if (g_wake_ev[w] == NULL) {
            break;
        }
        g_worker_sleeping[w] = 0;
        g_worker_args[w].worker_idx = w;
        HANDLE th = CreateThread(NULL, 0, worker_thread_main, &g_worker_args[w], 0, NULL);
        if (th == NULL) {
            CloseHandle(g_wake_ev[w]);
            g_wake_ev[w] = NULL;
            break;
        }
        g_worker_threads[w] = th;
        g_created_workers = w + 1;
    }
}

int32_t win32_par_get_threads(void) {
    init_default_threads();
    return g_active_threads;
}

void win32_par_set_threads(int32_t n) {
    init_default_threads();
    if (n < 1) n = 1;
    if (n > MAX_PAR_THREADS) n = MAX_PAR_THREADS;
    g_active_threads = n;
}

void win32_par_for(int32_t n, int32_t min_n, win32_par_fn_t fn, void *ctx) {
    if (n <= 0 || fn == NULL) {
        return;
    }
    init_default_threads();
    int32_t nt = g_active_threads;
    if (min_n < 1) min_n = 1;
    if (nt <= 1 || n < min_n) {
        fn(0, n, ctx);
        return;
    }
    /* Guard against nested parallel calls */
    if (InterlockedCompareExchange(&g_in_par, 1, 0) != 0) {
        fn(0, n, ctx);
        return;
    }

    ensure_workers_created(nt);
    if (nt > g_created_workers + 1) {
        nt = g_created_workers + 1;
    }
    if (nt > n) {
        nt = n;
    }
    if (nt <= 1) {
        fn(0, n, ctx);
        InterlockedExchange(&g_in_par, 0);
        return;
    }

    int32_t chunk = n / (nt * 8);
    if (chunk < 1) chunk = 1;
    if (n >= 2048 && chunk > 512) chunk = 512;

    g_job_fn  = fn;
    g_job_ctx = ctx;
    InterlockedExchange(&g_job_n, (LONG)n);
    InterlockedExchange(&g_job_chunk, (LONG)chunk);
    InterlockedExchange(&g_job_next, 0);
    InterlockedExchange(&g_job_nthreads, (LONG)nt);
    InterlockedExchange(&g_done_count, 0);

    /* Publish new generation with full memory barrier */
    InterlockedIncrement(&g_job_gen);

    /* Wake any sleeping workers in [0, nt - 2] */
    for (int32_t w = 0; w < nt - 1; ++w) {
        if (InterlockedCompareExchange(&g_worker_sleeping[w], 0, 0) != 0) {
            SetEvent(g_wake_ev[w]);
        }
    }

    /* Execute dynamically claimed chunks on calling thread (tid = 0) */
    for (;;) {
        int32_t s = (int32_t)InterlockedExchangeAdd(&g_job_next, (LONG)chunk);
        if (s >= n) break;
        int32_t e = s + chunk;
        if (e > n) e = n;
        fn(s, e, ctx);
    }

    /* Wait for all participating workers to finish */
    {
        LONG target = (LONG)(nt - 1);
        int spin = 0;
        while (InterlockedCompareExchange(&g_done_count, 0, 0) < target) {
            if (++spin < 8192) {
                YieldProcessor();
            } else {
                SwitchToThread();
                spin = 0;
            }
        }
    }

    InterlockedExchange(&g_in_par, 0);
}

static double *ensure_blk_buf(int32_t n_blk) {
    if (n_blk > g_blk_cap) {
        int32_t new_cap = n_blk < 256 ? 256 : (n_blk * 2);
        double *nb = (double *)realloc(g_blk_buf, (size_t)new_cap * sizeof(double));
        if (nb == NULL) {
            return g_blk_buf;
        }
        g_blk_buf = nb;
        g_blk_cap = new_cap;
    }
    return g_blk_buf;
}

/* =========================================================================
 * Deterministic Active-Set CSR PCG Kernels (1-based Fortran CSR indices)
 * ========================================================================= */

typedef struct {
    int32_t        n_act;
    const int32_t *act_list;
    const int32_t *ia;
    const int32_t *ja;
    const double  *a;
    const double  *p;
    double        *v;
    double        *blk_sum;
} spmv_dot_ctx_t;

static void spmv_dot_worker(int32_t b_start, int32_t b_end, void *vctx) {
    spmv_dot_ctx_t *c = (spmv_dot_ctx_t *)vctx;
    const int32_t  n_act    = c->n_act;
    const int32_t *act_list = c->act_list;
    const int32_t *ia       = c->ia;
    const int32_t *ja       = c->ja;
    const double  *a        = c->a;
    const double  *p        = c->p;
    double        *v        = c->v;
    double        *blk_sum  = c->blk_sum;

    for (int32_t b = b_start; b < b_end; ++b) {
        int32_t ka0 = b * PCG_BLK_SIZE;
        int32_t ka1 = ka0 + PCG_BLK_SIZE;
        if (ka1 > n_act) ka1 = n_act;
        double bsum = 0.0;
        for (int32_t ka = ka0; ka < ka1; ++ka) {
            int32_t i  = act_list[ka] - 1;
            int32_t k0 = ia[i] - 1;
            int32_t k1 = ia[i + 1] - 1;
            double acc = 0.0;
            for (int32_t k = k0; k < k1; ++k) {
                acc += a[k] * p[ja[k] - 1];
            }
            v[i] = acc;
            bsum += p[i] * acc;
        }
        blk_sum[b] = bsum;
    }
}

void win32_par_csr_spmv_dot(
    int32_t n_act,
    const int32_t *act_list,
    const int32_t *ia,
    const int32_t *ja,
    const double *a,
    const double *p,
    double *v,
    double *denom_out
) {
    if (n_act <= 0) {
        *denom_out = 0.0;
        return;
    }
    int32_t n_blk = (n_act + PCG_BLK_SIZE - 1) / PCG_BLK_SIZE;
    double *blk_sum = ensure_blk_buf(n_blk);
    spmv_dot_ctx_t ctx = { n_act, act_list, ia, ja, a, p, v, blk_sum };

    int32_t min_blk = (n_act >= PAR_MIN_DEFAULT) ? 1 : (n_blk + 1);
    win32_par_for(n_blk, min_blk, spmv_dot_worker, &ctx);

    double total = 0.0;
    for (int32_t b = 0; b < n_blk; ++b) {
        total += blk_sum[b];
    }
    *denom_out = total;
}

typedef struct {
    int32_t        n_act;
    const int32_t *act_list;
    double         alpha;
    const double  *p;
    const double  *v;
    double        *x;
    double        *r;
    double        *blk_sum;
} pcg_axpy_ctx_t;

static void pcg_axpy_worker(int32_t b_start, int32_t b_end, void *vctx) {
    pcg_axpy_ctx_t *c = (pcg_axpy_ctx_t *)vctx;
    const int32_t  n_act    = c->n_act;
    const int32_t *act_list = c->act_list;
    const double   alpha    = c->alpha;
    const double  *p        = c->p;
    const double  *v        = c->v;
    double        *x        = c->x;
    double        *r        = c->r;
    double        *blk_sum  = c->blk_sum;

    for (int32_t b = b_start; b < b_end; ++b) {
        int32_t ka0 = b * PCG_BLK_SIZE;
        int32_t ka1 = ka0 + PCG_BLK_SIZE;
        if (ka1 > n_act) ka1 = n_act;
        double bsum = 0.0;
        for (int32_t ka = ka0; ka < ka1; ++ka) {
            int32_t i = act_list[ka] - 1;
            x[i] += alpha * p[i];
            double ri = r[i] - alpha * v[i];
            r[i] = ri;
            bsum += ri * ri;
        }
        blk_sum[b] = bsum;
    }
}

void win32_par_pcg_axpy_norm(
    int32_t n_act,
    const int32_t *act_list,
    double alpha,
    const double *p,
    const double *v,
    double *x,
    double *r,
    double *rnorm_out
) {
    if (n_act <= 0) {
        *rnorm_out = 0.0;
        return;
    }
    int32_t n_blk = (n_act + PCG_BLK_SIZE - 1) / PCG_BLK_SIZE;
    double *blk_sum = ensure_blk_buf(n_blk);
    pcg_axpy_ctx_t ctx = { n_act, act_list, alpha, p, v, x, r, blk_sum };

    int32_t min_blk = (n_act >= PAR_MIN_DEFAULT) ? 1 : (n_blk + 1);
    win32_par_for(n_blk, min_blk, pcg_axpy_worker, &ctx);

    double total = 0.0;
    for (int32_t b = 0; b < n_blk; ++b) {
        total += blk_sum[b];
    }
    *rnorm_out = total;
}

typedef struct {
    int32_t        n_act;
    const int32_t *act_list;
    const double  *diag_inv;
    const double  *r;
    double        *z;
    double        *blk_sum;
} pcg_zdot_ctx_t;

static void pcg_zdot_worker(int32_t b_start, int32_t b_end, void *vctx) {
    pcg_zdot_ctx_t *c = (pcg_zdot_ctx_t *)vctx;
    const int32_t  n_act    = c->n_act;
    const int32_t *act_list = c->act_list;
    const double  *diag_inv = c->diag_inv;
    const double  *r        = c->r;
    double        *z        = c->z;
    double        *blk_sum  = c->blk_sum;

    for (int32_t b = b_start; b < b_end; ++b) {
        int32_t ka0 = b * PCG_BLK_SIZE;
        int32_t ka1 = ka0 + PCG_BLK_SIZE;
        if (ka1 > n_act) ka1 = n_act;
        double bsum = 0.0;
        for (int32_t ka = ka0; ka < ka1; ++ka) {
            int32_t i  = act_list[ka] - 1;
            double  ri = r[i];
            double  zi = diag_inv[i] * ri;
            z[i] = zi;
            bsum += ri * zi;
        }
        blk_sum[b] = bsum;
    }
}

void win32_par_pcg_z_dot(
    int32_t n_act,
    const int32_t *act_list,
    const double *diag_inv,
    const double *r,
    double *z,
    double *rho_out
) {
    if (n_act <= 0) {
        *rho_out = 0.0;
        return;
    }
    int32_t n_blk = (n_act + PCG_BLK_SIZE - 1) / PCG_BLK_SIZE;
    double *blk_sum = ensure_blk_buf(n_blk);
    pcg_zdot_ctx_t ctx = { n_act, act_list, diag_inv, r, z, blk_sum };

    int32_t min_blk = (n_act >= PAR_MIN_DEFAULT) ? 1 : (n_blk + 1);
    win32_par_for(n_blk, min_blk, pcg_zdot_worker, &ctx);

    double total = 0.0;
    for (int32_t b = 0; b < n_blk; ++b) {
        total += blk_sum[b];
    }
    *rho_out = total;
}

typedef struct {
    const int32_t *act_list;
    double         beta;
    const double  *z;
    double        *p;
} pcg_pupd_ctx_t;

static void pcg_pupd_worker(int32_t ka0, int32_t ka1, void *vctx) {
    pcg_pupd_ctx_t *c = (pcg_pupd_ctx_t *)vctx;
    const int32_t *act_list = c->act_list;
    const double   beta     = c->beta;
    const double  *z        = c->z;
    double        *p        = c->p;

    for (int32_t ka = ka0; ka < ka1; ++ka) {
        int32_t i = act_list[ka] - 1;
        p[i] = z[i] + beta * p[i];
    }
}

void win32_par_pcg_p_upd(
    int32_t n_act,
    const int32_t *act_list,
    double beta,
    const double *z,
    double *p
) {
    if (n_act <= 0) return;
    pcg_pupd_ctx_t ctx = { act_list, beta, z, p };
    win32_par_for(n_act, PAR_MIN_DEFAULT, pcg_pupd_worker, &ctx);
}

/* =========================================================================
 * Deterministic 2D Subgrid Cell & Internal Face Evaluation Kernels
 * ========================================================================= */

/* DWE and SWE-ELM face stage inferred from face discharges and local volume balances.
 * The water column below the sill cannot be exchanged. A drop in the
 * downstream bed reduces the effective depth of the overtopping layer. */
double dwe_face_level(double left, double right, double bed_left, double bed_right, double sill) {
    double high = fmax_d(left, right);
    if (high <= sill) return sill;
    double low = fmax_d(sill, fmin_d(left, right));
    double upstream = left >= right ? bed_left : bed_right;
    double downstream = left >= right ? bed_right : bed_left;
    double drop = upstream - downstream;
    if (drop <= 0.0) return high;

    double depth = high - upstream;
    double weight = fmin_d(1.0, fmax_d(0.0, 0.5 * (depth + (low - upstream)) / drop));
    double submergence = fmin_d(1.0, fmax_d(0.0, depth / drop - 1.0));
    weight += (1.0 - weight) * submergence;
    return low + weight * (high - low);
}

double subgrid_face_level(
    int32_t equation, double zL, double zR, double cminL, double cminR, double fmin
) {
    if (equation == 0 || equation == 1) {
        return dwe_face_level(zL, zR, cminL, cminR, fmin);
    }
    /* SWE-EM uses the free-brink approximation for steep cascades. */
    double zmax = zL >= zR ? zL : zR;
    double zmin = zL <= zR ? zL : zR;
    if (zmax <= fmin) {
        return fmin;
    }
    double cmin_up = zL >= zR ? cminL : cminR;
    double cmin_dn = zL >= zR ? cminR : cminL;
    double p_sill  = fmax_d(0.0, fmin_d(1.0, (fmin - cmin_up) / fmax_d(1.0e-6, zmax - cmin_up)));
    double pw      = (p_sill * p_sill) * (p_sill * p_sill);
    double p_drop  = fmax_d(0.0, fmin_d(1.0, (fmin - cmin_dn) / fmax_d(1.0e-6, zmax - cmin_dn)));
    double alpha_brink;
    if (zmin >= fmin) {
        double subm = (zmin - fmin) / fmax_d(1.0e-6, zmax - fmin);
        if (subm >= 0.5 || p_drop <= 0.0) {
            return zmax;
        }
        alpha_brink = 1.0 - (1.0 / 3.0) * p_drop * (1.0 - 2.0 * subm);
    } else {
        double fw   = (zmax - fmin) / fmax_d(1.0e-6, zmax - zmin);
        double p_dn = fmax_d(0.0, fmin_d(1.0, (zmin - cmin_dn) / fmax_d(1.0e-6, fmin - cmin_dn)));
        double a0   = 1.0 - (1.0 / 3.0) * p_drop;
        alpha_brink = fw * (0.5 + (a0 - 0.5) * fw) * (1.0 - 0.5 * (p_dn * p_dn) * (1.0 - fw));
    }
    double alpha = pw + (1.0 - pw) * alpha_brink;
    return fmin + (zmax - fmin) * alpha;
}

/* Shared with the Fortran boundary and mixing routines. The tabulated
 * perimeter and hydraulic radius each have their own linear interpolant. */
void subgrid_face_properties(
    int32_t f,
    const int32_t *fa_info,
    const double *fa_vals,
    double f_len,
    double default_n,
    double zf,
    double *area_f,
    double *wp_f,
    double *mann_f,
    double *radius
) {
    *radius = 0.0;
    int32_t i0 = fa_info[2 * f];
    int32_t np = fa_info[2 * f + 1];
    if (np < 2) {
        *area_f = 0.0;
        *wp_f   = fmax_d(1.0e-3, f_len);
        *mann_f = default_n;
        return;
    }
    double z0 = fa_vals[4 * i0];
    double z1 = fa_vals[4 * (i0 + np - 1)];
    if (zf <= z0) {
        *area_f = 0.0;
        *wp_f   = fmax_d(1.0e-3, f_len);
        *mann_f = fmax_d(0.005, fa_vals[4 * i0 + 3]);
        return;
    }
    if (zf >= z1) {
        int32_t ilast = i0 + np - 1;
        double dz = zf - z1;
        *area_f = fa_vals[4 * ilast + 1] + f_len * dz;
        *wp_f   = fmax_d(1.0e-3, fa_vals[4 * ilast + 2]);
        *mann_f = fmax_d(0.005, fa_vals[4 * ilast + 3]);
        *radius = *area_f / *wp_f;
        return;
    }
    int32_t lo = 0, hi = np - 1;
    while (hi - lo > 1) {
        int32_t mid = (lo + hi) / 2;
        if (fa_vals[4 * (i0 + mid)] <= zf) {
            lo = mid;
        } else {
            hi = mid;
        }
    }
    int32_t ilo = i0 + lo;
    int32_t ihi = i0 + hi;
    z0 = fa_vals[4 * ilo];
    z1 = fa_vals[4 * ihi];
    double w = (zf - z0) / fmax_d(1.0e-9, z1 - z0);
    if (ilo == i0 && fa_vals[4 * ilo + 1] <= 1.0e-12 && fa_vals[4 * ilo + 2] <= 1.0e-12) {
        *area_f = fmax_d(0.0, w * fa_vals[4 * ihi + 1]);
        *wp_f   = fmax_d(1.0e-3, fa_vals[4 * ihi + 2]);
    } else {
        *area_f = fmax_d(0.0, (1.0 - w) * fa_vals[4 * ilo + 1] + w * fa_vals[4 * ihi + 1]);
        *wp_f   = fmax_d(1.0e-3, (1.0 - w) * fa_vals[4 * ilo + 2] + w * fa_vals[4 * ihi + 2]);
    }
    *mann_f = fmax_d(0.005, (1.0 - w) * fa_vals[4 * ilo + 3] + w * fa_vals[4 * ihi + 3]);
    double r_lo = fa_vals[4 * ilo + 1] / fmax_d(1.0e-3, fa_vals[4 * ilo + 2]);
    double r_hi = fa_vals[4 * ihi + 1] / fmax_d(1.0e-3, fa_vals[4 * ihi + 2]);
    *radius = fmax_d(0.0, (1.0 - w) * r_lo + w * r_hi);
}

typedef struct {
    int32_t        eq_set_2d;
    int32_t        non_newt;
    int32_t        has_sed;
    double         phi_u;
    double         g_acc;
    double         dt;
    double         theta_2d;
    double         default_n;
    double         visc_k;
    double         yield_stress;
    const int32_t *f_cells;
    const int32_t *is_internal_i32;
    const double  *z_vec;
    const double  *cell_min_z;
    const double  *dz_bed_cell;
    const double  *f_minz;
    const double  *f_dist;
    const double  *f_nlen;
    const int32_t *fa_info;
    const double  *fa_vals;
    const double  *u_elm_rhs;
    const double  *u_face_t;
    const double  *u_face_iter;
    double        *out_cf;
    double        *out_qf;
    double        *out_area;
    int32_t       *out_act;
} faces_2d_ctx_t;

static void eval_2d_faces_worker(int32_t f_start, int32_t f_end, void *vctx) {
    faces_2d_ctx_t *c = (faces_2d_ctx_t *)vctx;
    const int32_t  eq_set_2d  = c->eq_set_2d;
    const int32_t  non_newt   = c->non_newt;
    const int32_t  has_sed    = c->has_sed;
    const double   phi_u      = c->phi_u;
    const double   g_acc      = c->g_acc;
    const double   dt         = c->dt;
    const double   theta_2d   = c->theta_2d;
    const double   default_n  = c->default_n;
    const double   visc_k     = c->visc_k;
    const double   yield_st   = c->yield_stress;
    const int32_t *f_cells    = c->f_cells;
    const int32_t *is_int     = c->is_internal_i32;
    const double  *z_vec      = c->z_vec;
    const double  *cell_min_z = c->cell_min_z;
    const double  *dz_bed     = c->dz_bed_cell;
    const double  *f_minz     = c->f_minz;
    const double  *f_dist     = c->f_dist;
    const double  *f_nlen     = c->f_nlen;
    const int32_t *fa_info    = c->fa_info;
    const double  *fa_vals    = c->fa_vals;
    const double  *u_elm_rhs  = c->u_elm_rhs;
    const double  *u_face_t   = c->u_face_t;
    const double  *u_f_iter   = c->u_face_iter;
    double        *out_cf     = c->out_cf;
    double        *out_qf     = c->out_qf;
    double        *out_area   = c->out_area;
    int32_t       *out_act    = c->out_act;

    for (int32_t f = f_start; f < f_end; ++f) {
        out_act[f] = 0;
        out_area[f] = 0.0;
        if (!is_int[f]) continue;
        int32_t cL = f_cells[2 * f];
        int32_t cR = f_cells[2 * f + 1];
        double zL = z_vec[cL];
        double zR = z_vec[cR];
        double dz_fb = has_sed ? 0.5 * (dz_bed[cL] + dz_bed[cR]) : 0.0;
        double fmin_eff = f_minz[f] + dz_fb;
        double cminL = cell_min_z[cL];
        double cminR = cell_min_z[cR];

        int dry = (zL <= fmin_eff && zR <= fmin_eff) ||
                  (zL >= zR ? (zL <= cminL + 1.0e-5) : (zR <= cminR + 1.0e-5));
        if (dry) continue;

        double zf = subgrid_face_level(eq_set_2d, zL, zR, cminL, cminR, fmin_eff);
        double area_f, wp_f, mann_f, r_f;
        subgrid_face_properties(f, fa_info, fa_vals, f_nlen[3 * f + 2], default_n,
                                zf - dz_fb, &area_f, &wp_f, &mann_f, &r_f);
        if (area_f <= 1.0e-9) continue;
        /* A vanishing hydraulic radius cannot support a resolved DWE slope. */
        if (eq_set_2d == 0 && r_f <= 1.0e-6) continue;
        out_area[f] = area_f;

        double d_lr = f_dist[f];
        /* DWE and SWE-ELM interpolate the tabulated hydraulic radius.
         * Dividing interpolated area by interpolated perimeter changes
         * conveyance between knots, especially close to the sill. */
        if (eq_set_2d == 2) r_f = area_f / wp_f;
        if (non_newt) {
            mann_f = mann_f * (1.0 + 0.01 * visc_k + 0.05 * yield_st / fmax_d(0.05, r_f));
        }

        double cf, q_f;
        if (eq_set_2d == 0) {
            /* The tangent uses neighboring wet faces, so the gradient and
             * time weights are applied after all workers finish geometry. */
            cf = (phi_u / mann_f) * area_f * pow(r_f, 2.0 / 3.0) / d_lr;
            q_f = 0.0;
        } else {
            double v_mag_f = hypot(u_f_iter[f], u_face_t[f]);
            double fric_f  = g_acc * mann_f * mann_f * v_mag_f /
                             fmax_d(1.0e-6, phi_u * phi_u * pow(r_f, 1.3333333));
            double denom_f = 1.0 + dt * fric_f;
            cf  = area_f * dt * g_acc * theta_2d / (d_lr * denom_f);
            q_f = area_f * (u_elm_rhs[f] / denom_f);
        }
        out_cf[f]  = cf;
        out_qf[f]  = q_f;
        out_act[f] = 1;
    }
}

void win32_par_eval_2d_faces(
    int32_t nfaces,
    int32_t eq_set_2d,
    int32_t non_newt,
    int32_t has_sed,
    double phi_u,
    double g_acc,
    double dt,
    double theta_2d,
    double default_n,
    double visc_k,
    double yield_stress,
    const int32_t *f_cells,
    const int32_t *is_internal_i32,
    const double *z_vec,
    const double *cell_min_z,
    const double *dz_bed_cell,
    const double *f_minz,
    const double *f_dist,
    const double *f_nlen,
    const int32_t *fa_info,
    const double *fa_vals,
    const double *u_elm_rhs,
    const double *u_face_t,
    const double *u_face_iter,
    double *out_cf,
    double *out_qf,
    double *out_area,
    int32_t *out_act
) {
    if (nfaces <= 0) return;
    faces_2d_ctx_t ctx = {
        eq_set_2d, non_newt, has_sed,
        phi_u, g_acc, dt, theta_2d, default_n, visc_k, yield_stress,
        f_cells, is_internal_i32, z_vec, cell_min_z, dz_bed_cell,
        f_minz, f_dist, f_nlen, fa_info, fa_vals,
        u_elm_rhs, u_face_t, u_face_iter,
        out_cf, out_qf, out_area, out_act
    };
    win32_par_for(nfaces, PAR_MIN_DEFAULT, eval_2d_faces_worker, &ctx);
}

/* =========================================================================
 * Deterministic 2D Cell Volume-Elevation Accumulation Kernel
 * ========================================================================= */

static inline void cell_vol_area_2d_c(
    int32_t i,
    const int32_t *ve_info,
    const double *ve_vals,
    double surf_area,
    double z_min,
    double z,
    double *vol,
    double *a_wet
) {
    int32_t i0 = ve_info[2 * i];
    int32_t np = ve_info[2 * i + 1];
    if (np < 2) {
        double aw = fmax_d(1.0e-6, surf_area);
        *a_wet = aw;
        *vol   = (z <= z_min) ? 0.0 : aw * (z - z_min);
        return;
    }
    double z0 = ve_vals[2 * i0];
    double z1 = ve_vals[2 * (i0 + np - 1)];
    if (z <= z0) {
        *vol = 0.0;
        double v0 = ve_vals[2 * i0 + 1];
        double v1 = ve_vals[2 * (i0 + 1) + 1];
        double dz = fmax_d(1.0e-6, ve_vals[2 * (i0 + 1)] - z0);
        *a_wet = fmax_d(1.0e-4 * surf_area, fmin_d(surf_area, (v1 - v0) / dz));
        return;
    }
    if (z >= z1) {
        double aw = fmax_d(1.0e-6, surf_area);
        *a_wet = aw;
        *vol   = ve_vals[2 * (i0 + np - 1) + 1] + aw * (z - z1);
        return;
    }
    int32_t lo = 0, hi = np - 1;
    while (hi - lo > 1) {
        int32_t mid = (lo + hi) / 2;
        if (ve_vals[2 * (i0 + mid)] <= z) {
            lo = mid;
        } else {
            hi = mid;
        }
    }
    int32_t ilo = i0 + lo;
    int32_t ihi = i0 + hi;
    z0 = ve_vals[2 * ilo];
    z1 = ve_vals[2 * ihi];
    double v0 = ve_vals[2 * ilo + 1];
    double v1 = ve_vals[2 * ihi + 1];
    double w  = (z - z0) / fmax_d(1.0e-9, z1 - z0);
    *vol   = (1.0 - w) * v0 + w * v1;
    *a_wet = fmax_d(1.0e-4 * surf_area, fmin_d(surf_area, (v1 - v0) / fmax_d(1.0e-6, z1 - z0)));
}

typedef struct {
    int32_t        has_sed;
    double         dt;
    double         rain_fts;
    const int32_t *ve_info;
    const double  *ve_vals;
    const double  *cell_surf;
    const double  *cell_min_z;
    const double  *cell_eff_minz;
    const double  *dz_bed_cell;
    const double  *z_iter;
    const double  *vol_prev;
    const int32_t *csr_diag;
    double        *csr_a;
    double        *rhs;
    int32_t       *act_i32;
} cells_2d_ctx_t;

static void eval_2d_cells_worker(int32_t i_start, int32_t i_end, void *vctx) {
    cells_2d_ctx_t *c = (cells_2d_ctx_t *)vctx;
    const int32_t  has_sed    = c->has_sed;
    const double   dt         = c->dt;
    const double   rain_fts   = c->rain_fts;
    const int32_t *ve_info    = c->ve_info;
    const double  *ve_vals    = c->ve_vals;
    const double  *cell_surf  = c->cell_surf;
    const double  *cell_min_z = c->cell_min_z;
    const double  *eff_minz   = c->cell_eff_minz;
    const double  *dz_bed     = c->dz_bed_cell;
    const double  *z_iter     = c->z_iter;
    const double  *vol_prev   = c->vol_prev;
    const int32_t *csr_diag   = c->csr_diag;
    double        *csr_a      = c->csr_a;
    double        *rhs        = c->rhs;
    int32_t       *act_i32    = c->act_i32;

    for (int32_t i = i_start; i < i_end; ++i) {
        double zi   = z_iter[i];
        double surf = cell_surf[i];
        double emin = has_sed ? eff_minz[i] : cell_min_z[i];
        int32_t dpos = csr_diag[i] - 1;
        if (zi <= emin && vol_prev[i] == 0.0 && rain_fts == 0.0) {
            int32_t np = ve_info[2 * i + 1];
            double a_w;
            if (np >= 2) {
                int32_t k0 = ve_info[2 * i];
                double dz  = fmax_d(1.0e-6, ve_vals[2 * (k0 + 1)] - ve_vals[2 * k0]);
                a_w = fmax_d(1.0e-4 * surf, fmin_d(surf, (ve_vals[2 * (k0 + 1) + 1] - ve_vals[2 * k0 + 1]) / dz));
            } else {
                a_w = fmax_d(1.0e-6, surf);
            }
            csr_a[dpos] = a_w / dt;
            act_i32[i]  = 0;
        } else {
            double vol_cur, a_w;
            double z_eval = has_sed ? (zi - dz_bed[i]) : zi;
            cell_vol_area_2d_c(i, ve_info, ve_vals, surf, cell_min_z[i], z_eval, &vol_cur, &a_w);
            csr_a[dpos] = fmax_d(a_w, 1.0e-4 * surf) / dt;
            rhs[i]      = (vol_prev[i] - vol_cur) / dt + rain_fts * surf;
            act_i32[i]  = 1;
        }
    }
}

void win32_par_eval_2d_cells(
    int32_t nreal,
    int32_t has_sed,
    double dt,
    double rain_fts,
    const int32_t *ve_info,
    const double *ve_vals,
    const double *cell_surf,
    const double *cell_min_z,
    const double *cell_eff_minz,
    const double *dz_bed_cell,
    const double *z_iter,
    const double *vol_prev,
    const int32_t *csr_diag,
    double *csr_a,
    double *rhs,
    int32_t *act_i32
) {
    if (nreal <= 0) return;
    cells_2d_ctx_t ctx = {
        has_sed, dt, rain_fts,
        ve_info, ve_vals, cell_surf, cell_min_z, cell_eff_minz,
        dz_bed_cell, z_iter, vol_prev, csr_diag,
        csr_a, rhs, act_i32
    };
    win32_par_for(nreal, PAR_MIN_DEFAULT, eval_2d_cells_worker, &ctx);
}

/* =========================================================================
 * Unit-test helper: parallel transform y[i] = a*x[i] + b with fixed blocks
 * ========================================================================= */

typedef struct {
    const double *x;
    double       *y;
    double        a;
    double        b;
    double       *blk_sum;
    int32_t       n;
} test_axpb_ctx_t;

static void test_axpb_worker(int32_t b_start, int32_t b_end, void *vctx) {
    test_axpb_ctx_t *c = (test_axpb_ctx_t *)vctx;
    for (int32_t b = b_start; b < b_end; ++b) {
        int32_t i0 = b * PCG_BLK_SIZE;
        int32_t i1 = i0 + PCG_BLK_SIZE;
        if (i1 > c->n) i1 = c->n;
        double bs = 0.0;
        for (int32_t i = i0; i < i1; ++i) {
            double yi = c->a * c->x[i] + c->b;
            c->y[i] = yi;
            bs += yi;
        }
        c->blk_sum[b] = bs;
    }
}

void win32_par_test_axpb(
    int32_t n,
    double a,
    double b,
    const double *x,
    double *y,
    double *sum_out
) {
    if (n <= 0) {
        *sum_out = 0.0;
        return;
    }
    int32_t n_blk = (n + PCG_BLK_SIZE - 1) / PCG_BLK_SIZE;
    double *blk_sum = ensure_blk_buf(n_blk);
    test_axpb_ctx_t ctx = { x, y, a, b, blk_sum, n };
    int32_t min_blk = (n >= PAR_MIN_DEFAULT) ? 1 : (n_blk + 1);
    win32_par_for(n_blk, min_blk, test_axpb_worker, &ctx);
    double total = 0.0;
    for (int32_t bk = 0; bk < n_blk; ++bk) {
        total += blk_sum[bk];
    }
    *sum_out = total;
}
