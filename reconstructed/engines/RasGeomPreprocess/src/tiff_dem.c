#include <ctype.h>
#include <math.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#ifdef _WIN32
#include <windows.h>
#endif

/* =========================================================================
 * Self-contained RFC1950 (zlib) + RFC1951 (deflate) decompressor
 * Fast 64-bit bit-buffer + 9-bit primary Huffman lookup table
 * ========================================================================= */
#define HUFF_FAST_BITS 10
#define HUFF_FAST_SIZE (1u << HUFF_FAST_BITS)
#define HUFF_FAST_MASK (HUFF_FAST_SIZE - 1u)

typedef struct {
    const uint8_t* data;
    size_t len;
    size_t pos;
    uint64_t bitbuf;
    int bitcnt;
} bit_reader_t;

typedef struct {
    int max_bits;
    int counts[16];
    int offs[16];
    int syms[320];
    uint16_t fast[HUFF_FAST_SIZE];
} huff_t;

static void br_init(bit_reader_t* br, const uint8_t* data, size_t len) {
    br->data = data;
    br->len = len;
    br->pos = 0;
    br->bitbuf = 0;
    br->bitcnt = 0;
}

static inline void br_fill(bit_reader_t* br) {
    if (br->bitcnt <= 32 && br->pos + 4 <= br->len) {
        uint32_t w;
        memcpy(&w, br->data + br->pos, 4);
        br->bitbuf |= ((uint64_t)w << br->bitcnt);
        br->bitcnt += 32;
        br->pos += 4;
        return;
    }
    while (br->bitcnt <= 56 && br->pos < br->len) {
        br->bitbuf |= ((uint64_t)br->data[br->pos++] << br->bitcnt);
        br->bitcnt += 8;
    }
}

static inline uint32_t br_bits(bit_reader_t* br, int n) {
    if (br->bitcnt < n) br_fill(br);
    while (br->bitcnt < n) {
        uint64_t b = (br->pos < br->len) ? br->data[br->pos++] : 0;
        br->bitbuf |= (b << br->bitcnt);
        br->bitcnt += 8;
    }
    uint32_t v = (uint32_t)(br->bitbuf & ((1ull << n) - 1ull));
    br->bitbuf >>= n;
    br->bitcnt -= n;
    return v;
}

static void br_align(bit_reader_t* br) {
    int skip = br->bitcnt & 7;
    br->bitbuf >>= skip;
    br->bitcnt -= skip;
}

static int huff_build(huff_t* h, const uint8_t* lengths, int num_syms) {
    int i, left = 1;
    memset(h->counts, 0, sizeof(h->counts));
    memset(h->fast, 0, sizeof(h->fast));
    h->max_bits = 0;
    for (i = 0; i < num_syms; ++i) {
        if (lengths[i] > 15) return -1;
        h->counts[lengths[i]]++;
        if (lengths[i] > h->max_bits) h->max_bits = lengths[i];
    }
    if (h->max_bits == 0) return 0;
    for (i = 1; i <= 15; ++i) {
        left <<= 1;
        left -= h->counts[i];
        if (left < 0) return -1;
    }
    int sum = 0;
    h->offs[0] = 0;
    for (i = 1; i < 16; ++i) {
        h->offs[i] = sum;
        sum += h->counts[i];
    }
    int work[16];
    memcpy(work, h->offs, sizeof(work));
    for (i = 0; i < num_syms; ++i) {
        if (lengths[i] != 0) {
            h->syms[work[lengths[i]]++] = i;
        }
    }
    /* Populate 9-bit LSB-first fast decode lookup table */
    uint32_t code = 0;
    int idx = 0;
    for (int len = 1; len <= HUFF_FAST_BITS; ++len) {
        int cnt = h->counts[len];
        uint32_t step = 1u << len;
        for (int k = 0; k < cnt; ++k) {
            uint32_t rev = 0;
            uint32_t c = code;
            for (int b = 0; b < len; ++b) {
                rev = (rev << 1) | (c & 1u);
                c >>= 1;
            }
            uint16_t entry = (uint16_t)((len << 10) | (h->syms[idx + k] & 0x3ff));
            for (uint32_t j = rev; j < HUFF_FAST_SIZE; j += step) {
                h->fast[j] = entry;
            }
            code++;
        }
        idx += cnt;
        code <<= 1;
    }
    return 0;
}

static inline int huff_decode(bit_reader_t* br, const huff_t* h) {
    if (br->bitcnt < 15) br_fill(br);
    uint16_t entry = h->fast[br->bitbuf & HUFF_FAST_MASK];
    if (entry != 0) {
        int len = entry >> 10;
        if (len <= br->bitcnt || br->pos >= br->len) {
            br->bitbuf >>= len;
            br->bitcnt -= len;
            return (int)(entry & 0x3ffu);
        }
    }
    int code = 0, first = 0, index = 0, len;
    for (len = 1; len <= 15; ++len) {
        code |= (int)br_bits(br, 1);
        int count = h->counts[len];
        if (code - count < first) {
            return h->syms[index + (code - first)];
        }
        index += count;
        first += count;
        first <<= 1;
        code <<= 1;
    }
    return -1;
}

static int inflate_raw(const uint8_t* src, size_t src_len, uint8_t* dst, size_t dst_cap, size_t* out_len) {
    static const int len_base[29] = {3,4,5,6,7,8,9,10,11,13,15,17,19,23,27,31,35,43,51,59,67,83,99,115,131,163,195,227,258};
    static const int len_ext[29]  = {0,0,0,0,0,0,0,0,1,1,1,1,2,2,2,2,3,3,3,3,4,4,4,4,5,5,5,5,0};
    static const int dist_base[30]= {1,2,3,4,5,7,9,13,17,25,33,49,65,97,129,193,257,385,513,769,1025,1537,2049,3073,4097,6145,8193,12289,16385,24577};
    static const int dist_ext[30] = {0,0,0,0,1,1,2,2,3,3,4,4,5,5,6,6,7,7,8,8,9,9,10,10,11,11,12,12,13,13};
    static const int cl_order[19] = {16,17,18,0,8,7,9,6,10,5,11,4,12,3,13,2,14,1,15};

    bit_reader_t br;
    br_init(&br, src, src_len);
    size_t out_pos = 0;
    int bfinal = 0;

    while (!bfinal) {
        bfinal = (int)br_bits(&br, 1);
        int btype = (int)br_bits(&br, 2);
        if (btype == 0) {
            br_align(&br);
            uint32_t len = br_bits(&br, 16);
            uint32_t nlen = br_bits(&br, 16);
            if ((len ^ 0xffffu) != nlen) return -1;
            if (out_pos + (size_t)len > dst_cap) return -1;
            while (len-- > 0) {
                dst[out_pos++] = (uint8_t)br_bits(&br, 8);
            }
        } else if (btype == 1 || btype == 2) {
            huff_t hl, hd;
            if (btype == 1) {
                uint8_t ll[288], dl[32];
                int i;
                for (i = 0; i <= 143; ++i) ll[i] = 8;
                for (i = 144; i <= 255; ++i) ll[i] = 9;
                for (i = 256; i <= 279; ++i) ll[i] = 7;
                for (i = 280; i <= 287; ++i) ll[i] = 8;
                for (i = 0; i < 32; ++i) dl[i] = 5;
                huff_build(&hl, ll, 288);
                huff_build(&hd, dl, 32);
            } else {
                int hlit = (int)br_bits(&br, 5) + 257;
                int hdist = (int)br_bits(&br, 5) + 1;
                int hclen = (int)br_bits(&br, 4) + 4;
                uint8_t cl[19];
                memset(cl, 0, sizeof(cl));
                for (int i = 0; i < hclen; ++i) cl[cl_order[i]] = (uint8_t)br_bits(&br, 3);
                huff_t hc;
                if (huff_build(&hc, cl, 19) != 0) return -1;
                uint8_t lengths[320];
                int idx = 0, total = hlit + hdist;
                if (total > 320) return -1;
                while (idx < total) {
                    int sym = huff_decode(&br, &hc);
                    if (sym < 0) return -1;
                    if (sym < 16) {
                        lengths[idx++] = (uint8_t)sym;
                    } else {
                        int rep = 0;
                        uint8_t val = 0;
                        if (sym == 16) {
                            if (idx == 0) return -1;
                            val = lengths[idx - 1];
                            rep = 3 + (int)br_bits(&br, 2);
                        } else if (sym == 17) {
                            rep = 3 + (int)br_bits(&br, 3);
                        } else {
                            rep = 11 + (int)br_bits(&br, 7);
                        }
                        while (rep-- > 0 && idx < total) lengths[idx++] = val;
                    }
                }
                if (huff_build(&hl, lengths, hlit) != 0) return -1;
                if (huff_build(&hd, lengths + hlit, hdist) != 0) return -1;
            }
            for (;;) {
                if (br.bitcnt < 15 && br.pos + 4 <= br.len) {
                    uint32_t w;
                    memcpy(&w, br.data + br.pos, 4);
                    br.bitbuf |= ((uint64_t)w << br.bitcnt);
                    br.bitcnt += 32;
                    br.pos += 4;
                }
                int sym;
                uint16_t fe = hl.fast[br.bitbuf & HUFF_FAST_MASK];
                if (fe != 0 && ((fe >> 10) <= br.bitcnt || br.pos >= br.len)) {
                    int fl = fe >> 10;
                    br.bitbuf >>= fl;
                    br.bitcnt -= fl;
                    sym = (int)(fe & 0x3ffu);
                } else {
                    sym = huff_decode(&br, &hl);
                }
                if (sym < 0) return -1;
                if (sym < 256) {
                    if (out_pos >= dst_cap) return -1;
                    dst[out_pos++] = (uint8_t)sym;
                } else if (sym == 256) {
                    break;
                } else {
                    int li = sym - 257;
                    if (li < 0 || li >= 29) return -1;
                    int match_len = len_base[li] + (len_ext[li] ? (int)br_bits(&br, len_ext[li]) : 0);
                    int di = huff_decode(&br, &hd);
                    if (di < 0 || di >= 30) return -1;
                    int dist = dist_base[di] + (dist_ext[di] ? (int)br_bits(&br, dist_ext[di]) : 0);
                    if ((size_t)dist > out_pos || out_pos + (size_t)match_len > dst_cap) return -1;
                    if (dist == 1) {
                        memset(dst + out_pos, dst[out_pos - 1], (size_t)match_len);
                    } else if (dist >= match_len) {
                        memcpy(dst + out_pos, dst + out_pos - (size_t)dist, (size_t)match_len);
                    } else {
                        uint8_t* dp = dst + out_pos;
                        const uint8_t* sp = dp - (size_t)dist;
                        for (int k = 0; k < match_len; ++k) dp[k] = sp[k];
                    }
                    out_pos += (size_t)match_len;
                }
            }
        } else {
            return -1;
        }
    }
    if (out_len) *out_len = out_pos;
    return 0;
}

static int inflate_zlib_or_raw(const uint8_t* src, size_t src_len, uint8_t* dst, size_t dst_cap, size_t* out_len) {
    if (src_len >= 6 && (src[0] & 0x0f) == 8 && (((uint16_t)src[0] << 8) | src[1]) % 31 == 0) {
        size_t hdr = 2;
        if (src[1] & 0x20) hdr += 4;
        if (hdr < src_len && inflate_raw(src + hdr, src_len - hdr, dst, dst_cap, out_len) == 0) {
            return 0;
        }
    }
    return inflate_raw(src, src_len, dst, dst_cap, out_len);
}

/* =========================================================================
 * TIFF / BigTIFF reader with O(1) hash-indexed 1024-slot exact-LRU cache
 * and native float32 fast path for 32-bit IEEE float DEMs
 * ========================================================================= */
#define TILE_CACHE_SLOTS 1024
#define TILE_HASH_SIZE   2048
#define TILE_HASH_MASK   (TILE_HASH_SIZE - 1u)

typedef struct {
    uint32_t tile_idx;
    int16_t prev;
    int16_t next;
    float* fvals;
    double* dvals;
    size_t nvals;
} cached_tile_t;

typedef struct {
    FILE* fp;
    int big_endian;
    int is_bigtiff;
    uint32_t width;
    uint32_t height;
    uint16_t bps;
    uint16_t compression;
    uint16_t sample_fmt;
    uint16_t predictor;
    int is_tiled;
    int is_f32_fast;
    int tile_pow2;
    uint32_t tile_w;
    uint32_t tile_h;
    uint32_t tw_shift;
    uint32_t th_shift;
    uint32_t tw_mask;
    uint32_t th_mask;
    uint32_t tiles_x;
    uint32_t tiles_y;
    uint32_t n_blocks;
    uint64_t* offsets;
    uint64_t* byte_counts;
    double scale_x, scale_y, tie_i, tie_j, tie_x, tie_y;
    int has_transform;
    int is_point;
    double x0, dx, dy, y0;
    double nodata;
    double nodata_tol;
    int has_nodata;
    cached_tile_t cache[TILE_CACHE_SLOTS];
    int16_t hash_slot[TILE_HASH_SIZE];
    int n_cached;
    int16_t lru_head;
    int16_t lru_tail;
    int last_slot;
    uint8_t* raw_buf;
    size_t raw_cap;
    uint8_t* comp_buf;
    size_t comp_cap;
    uint8_t* pred_buf;
    size_t pred_cap;
} tiff_layer_t;

typedef struct {
    int in_use;
    int n_layers;
    tiff_layer_t* layers;
    double nodata;
} dem_handle_t;

#define MAX_DEM_HANDLES 16
static dem_handle_t g_dems[MAX_DEM_HANDLES];

static uint16_t rd16(const uint8_t* p, int be) {
    return be ? (uint16_t)((p[0] << 8) | p[1]) : (uint16_t)(p[0] | (p[1] << 8));
}
static uint32_t rd32(const uint8_t* p, int be) {
    return be ? ((uint32_t)p[0] << 24) | ((uint32_t)p[1] << 16) | ((uint32_t)p[2] << 8) | p[3]
              : ((uint32_t)p[3] << 24) | ((uint32_t)p[2] << 16) | ((uint32_t)p[1] << 8) | p[0];
}
static uint64_t rd64(const uint8_t* p, int be) {
    uint64_t lo = rd32(be ? p + 4 : p, be);
    uint64_t hi = rd32(be ? p : p + 4, be);
    return (hi << 32) | lo;
}
static double rdf64(const uint8_t* p, int be) {
    uint64_t u = rd64(p, be);
    double d;
    memcpy(&d, &u, sizeof(d));
    return d;
}
static float rdf32(const uint8_t* p, int be) {
    uint32_t u = rd32(p, be);
    float f;
    memcpy(&f, &u, sizeof(f));
    return f;
}

static int fseek64_wrap(FILE* fp, uint64_t off) {
#ifdef _WIN32
    return _fseeki64(fp, (__int64)off, SEEK_SET);
#else
    return fseeko(fp, (off_t)off, SEEK_SET);
#endif
}

static uint64_t tiff_type_size(uint16_t t) {
    switch (t) {
        case 1: case 2: case 6: case 7: return 1;
        case 3: case 8: return 2;
        case 4: case 9: case 11: return 4;
        case 5: case 10: case 12: case 16: case 17: case 18: return 8;
        default: return 1;
    }
}

static double parse_tiff_num(const uint8_t* p, uint16_t type, int be) {
    switch (type) {
        case 1: return (double)p[0];
        case 3: return (double)rd16(p, be);
        case 4: return (double)rd32(p, be);
        case 6: return (double)(int8_t)p[0];
        case 8: return (double)(int16_t)rd16(p, be);
        case 9: return (double)(int32_t)rd32(p, be);
        case 11: return (double)rdf32(p, be);
        case 12: return rdf64(p, be);
        case 16: case 18: return (double)rd64(p, be);
        case 17: return (double)(int64_t)rd64(p, be);
        default: return 0.0;
    }
}

static uint64_t parse_tiff_u64(const uint8_t* p, uint16_t type, int be) {
    switch (type) {
        case 1: return p[0];
        case 3: return rd16(p, be);
        case 4: return rd32(p, be);
        case 16: case 18: return rd64(p, be);
        default: return (uint64_t)parse_tiff_num(p, type, be);
    }
}

static int read_tag_bytes(FILE* fp, int be, int is_big, const uint8_t* entry, uint16_t type, uint64_t count, uint8_t** out_buf, size_t* out_sz) {
    uint64_t tsz = tiff_type_size(type);
    uint64_t nbytes = tsz * count;
    if (nbytes == 0 || nbytes > 64ull * 1024ull * 1024ull) return -1;
    uint8_t* buf = (uint8_t*)malloc((size_t)nbytes + 4);
    if (!buf) return -1;
    uint64_t inline_lim = is_big ? 8 : 4;
    const uint8_t* val_ptr = is_big ? (entry + 12) : (entry + 8);
    if (nbytes <= inline_lim) {
        memcpy(buf, val_ptr, (size_t)nbytes);
    } else {
        uint64_t off = is_big ? rd64(val_ptr, be) : (uint64_t)rd32(val_ptr, be);
        if (fseek64_wrap(fp, off) != 0 || fread(buf, 1, (size_t)nbytes, fp) != (size_t)nbytes) {
            free(buf);
            return -1;
        }
    }
    buf[nbytes] = 0;
    *out_buf = buf;
    *out_sz = (size_t)nbytes;
    return 0;
}

static int open_tiff_layer(const char* path, tiff_layer_t* L) {
    memset(L, 0, sizeof(*L));
    L->fp = fopen(path, "rb");
    if (!L->fp) return -1;
    uint8_t hdr[16];
    if (fread(hdr, 1, 8, L->fp) != 8) { fclose(L->fp); L->fp = NULL; return -1; }
    if (hdr[0] == 'I' && hdr[1] == 'I') L->big_endian = 0;
    else if (hdr[0] == 'M' && hdr[1] == 'M') L->big_endian = 1;
    else { fclose(L->fp); L->fp = NULL; return -1; }

    uint16_t magic = rd16(hdr + 2, L->big_endian);
    uint64_t ifd_off = 0;
    if (magic == 42) {
        L->is_bigtiff = 0;
        ifd_off = rd32(hdr + 4, L->big_endian);
    } else if (magic == 43) {
        L->is_bigtiff = 1;
        if (fread(hdr + 8, 1, 8, L->fp) != 8) { fclose(L->fp); L->fp = NULL; return -1; }
        ifd_off = rd64(hdr + 8, L->big_endian);
    } else {
        fclose(L->fp); L->fp = NULL; return -1;
    }

    L->bps = 32;
    L->compression = 1;
    L->sample_fmt = 3;
    L->predictor = 1;
    L->nodata = -9999.0;
    L->last_slot = -1;

    if (fseek64_wrap(L->fp, ifd_off) != 0) { fclose(L->fp); L->fp = NULL; return -1; }
    uint64_t n_tags = 0;
    uint8_t cntbuf[8];
    if (L->is_bigtiff) {
        if (fread(cntbuf, 1, 8, L->fp) != 8) { fclose(L->fp); L->fp = NULL; return -1; }
        n_tags = rd64(cntbuf, L->big_endian);
    } else {
        if (fread(cntbuf, 1, 2, L->fp) != 2) { fclose(L->fp); L->fp = NULL; return -1; }
        n_tags = rd16(cntbuf, L->big_endian);
    }
    if (n_tags == 0 || n_tags > 4096) { fclose(L->fp); L->fp = NULL; return -1; }
    size_t esz = L->is_bigtiff ? 20 : 12;
    uint8_t* entries = (uint8_t*)malloc((size_t)n_tags * esz);
    if (!entries || fread(entries, 1, (size_t)n_tags * esz, L->fp) != (size_t)n_tags * esz) {
        free(entries); fclose(L->fp); L->fp = NULL; return -1;
    }

    uint32_t rows_per_strip = 0;
    uint64_t* strip_off = NULL; uint64_t n_soff = 0;
    uint64_t* strip_bc  = NULL; uint64_t n_sbc  = 0;
    uint64_t* tile_off  = NULL; uint64_t n_toff = 0;
    uint64_t* tile_bc   = NULL; uint64_t n_tbc  = 0;

    for (uint64_t idx = 0; idx < n_tags; ++idx) {
        const uint8_t* e = entries + idx * esz;
        uint16_t tag = rd16(e, L->big_endian);
        uint16_t typ = rd16(e + 2, L->big_endian);
        uint64_t cnt = L->is_bigtiff ? rd64(e + 4, L->big_endian) : (uint64_t)rd32(e + 4, L->big_endian);
        uint8_t* buf = NULL;
        size_t bsz = 0;
        if (read_tag_bytes(L->fp, L->big_endian, L->is_bigtiff, e, typ, cnt, &buf, &bsz) != 0) continue;
        size_t tsz = (size_t)tiff_type_size(typ);

        switch (tag) {
            case 256: L->width = (uint32_t)parse_tiff_u64(buf, typ, L->big_endian); break;
            case 257: L->height = (uint32_t)parse_tiff_u64(buf, typ, L->big_endian); break;
            case 258: L->bps = (uint16_t)parse_tiff_u64(buf, typ, L->big_endian); break;
            case 259: L->compression = (uint16_t)parse_tiff_u64(buf, typ, L->big_endian); break;
            case 278: rows_per_strip = (uint32_t)parse_tiff_u64(buf, typ, L->big_endian); break;
            case 317: L->predictor = (uint16_t)parse_tiff_u64(buf, typ, L->big_endian); break;
            case 322: L->tile_w = (uint32_t)parse_tiff_u64(buf, typ, L->big_endian); break;
            case 323: L->tile_h = (uint32_t)parse_tiff_u64(buf, typ, L->big_endian); break;
            case 339: L->sample_fmt = (uint16_t)parse_tiff_u64(buf, typ, L->big_endian); break;
            case 273:
                strip_off = (uint64_t*)malloc((size_t)cnt * sizeof(uint64_t));
                if (strip_off) {
                    for (uint64_t k = 0; k < cnt; ++k) strip_off[k] = parse_tiff_u64(buf + k * tsz, typ, L->big_endian);
                    n_soff = cnt;
                }
                break;
            case 279:
                strip_bc = (uint64_t*)malloc((size_t)cnt * sizeof(uint64_t));
                if (strip_bc) {
                    for (uint64_t k = 0; k < cnt; ++k) strip_bc[k] = parse_tiff_u64(buf + k * tsz, typ, L->big_endian);
                    n_sbc = cnt;
                }
                break;
            case 324:
                tile_off = (uint64_t*)malloc((size_t)cnt * sizeof(uint64_t));
                if (tile_off) {
                    for (uint64_t k = 0; k < cnt; ++k) tile_off[k] = parse_tiff_u64(buf + k * tsz, typ, L->big_endian);
                    n_toff = cnt;
                }
                break;
            case 325:
                tile_bc = (uint64_t*)malloc((size_t)cnt * sizeof(uint64_t));
                if (tile_bc) {
                    for (uint64_t k = 0; k < cnt; ++k) tile_bc[k] = parse_tiff_u64(buf + k * tsz, typ, L->big_endian);
                    n_tbc = cnt;
                }
                break;
            case 33550:
                if (cnt >= 2) {
                    L->scale_x = parse_tiff_num(buf, typ, L->big_endian);
                    L->scale_y = parse_tiff_num(buf + tsz, typ, L->big_endian);
                }
                break;
            case 33922:
                if (cnt >= 6) {
                    L->tie_i = parse_tiff_num(buf + 0 * tsz, typ, L->big_endian);
                    L->tie_j = parse_tiff_num(buf + 1 * tsz, typ, L->big_endian);
                    L->tie_x = parse_tiff_num(buf + 3 * tsz, typ, L->big_endian);
                    L->tie_y = parse_tiff_num(buf + 4 * tsz, typ, L->big_endian);
                }
                break;
            case 34264:
                if (cnt >= 16) {
                    L->dx = parse_tiff_num(buf + 0 * tsz, typ, L->big_endian);
                    L->x0 = parse_tiff_num(buf + 3 * tsz, typ, L->big_endian);
                    L->dy = parse_tiff_num(buf + 5 * tsz, typ, L->big_endian);
                    L->y0 = parse_tiff_num(buf + 7 * tsz, typ, L->big_endian);
                    L->has_transform = 1;
                }
                break;
            case 34735:
                if (cnt >= 4 && typ == 3) {
                    uint16_t nkeys = rd16(buf + 6, L->big_endian);
                    for (uint16_t k = 0; k < nkeys && (uint64_t)(4 + (k + 1) * 4) <= cnt; ++k) {
                        size_t off = (size_t)(4 + k * 4) * 2;
                        uint16_t key_id = rd16(buf + off, L->big_endian);
                        uint16_t tag_loc = rd16(buf + off + 2, L->big_endian);
                        uint16_t kval = rd16(buf + off + 6, L->big_endian);
                        if (key_id == 1025 && tag_loc == 0) {
                            L->is_point = (kval == 2) ? 1 : 0;
                        }
                    }
                }
                break;
            case 42113:
                if (bsz > 0) {
                    char* endp = NULL;
                    double nd = strtod((const char*)buf, &endp);
                    if (endp && endp != (char*)buf) {
                        L->nodata = nd;
                        L->has_nodata = 1;
                    }
                }
                break;
            default: break;
        }
        free(buf);
    }
    free(entries);

    if (!L->has_transform && L->scale_x > 0.0 && L->scale_y > 0.0) {
        L->dx = L->scale_x;
        L->dy = -L->scale_y;
        L->x0 = L->tie_x - L->tie_i * L->dx;
        L->y0 = L->tie_y - L->tie_j * L->dy;
        if (L->is_point) {
            L->x0 -= 0.5 * L->dx;
            L->y0 -= 0.5 * L->dy;
        }
        L->has_transform = 1;
    }

    if (tile_off && n_toff > 0 && L->tile_w > 0 && L->tile_h > 0) {
        if (tile_bc && n_tbc < n_toff) {
            free(tile_bc);
            tile_bc = NULL;
        }
        L->is_tiled = 1;
        L->tiles_x = (L->width + L->tile_w - 1) / L->tile_w;
        L->tiles_y = (L->height + L->tile_h - 1) / L->tile_h;
        L->n_blocks = (uint32_t)n_toff;
        L->offsets = tile_off;
        L->byte_counts = tile_bc;
        free(strip_off);
        free(strip_bc);
    } else if (strip_off && n_soff > 0) {
        if (strip_bc && n_sbc < n_soff) {
            free(strip_bc);
            strip_bc = NULL;
        }
        L->is_tiled = 0;
        if (rows_per_strip == 0 || rows_per_strip > L->height) rows_per_strip = L->height;
        L->tile_w = L->width;
        L->tile_h = rows_per_strip;
        L->tiles_x = 1;
        L->tiles_y = (uint32_t)n_soff;
        L->n_blocks = (uint32_t)n_soff;
        L->offsets = strip_off;
        L->byte_counts = strip_bc;
        free(tile_off);
        free(tile_bc);
    } else {
        free(strip_off); free(strip_bc); free(tile_off); free(tile_bc);
        fclose(L->fp); L->fp = NULL;
        return -1;
    }
    if (!L->has_transform || L->width == 0 || L->height == 0) {
        free(L->offsets); free(L->byte_counts);
        fclose(L->fp); L->fp = NULL;
        return -1;
    }
    L->is_f32_fast = (L->sample_fmt == 3 && L->bps == 32) ? 1 : 0;
    L->tile_pow2 = 0;
    if (L->tile_w > 0 && (L->tile_w & (L->tile_w - 1u)) == 0 &&
        L->tile_h > 0 && (L->tile_h & (L->tile_h - 1u)) == 0) {
        uint32_t sw = 0, sh = 0, tw = L->tile_w, th = L->tile_h;
        while (tw > 1u) { tw >>= 1; sw++; }
        while (th > 1u) { th >>= 1; sh++; }
        L->tile_pow2 = 1;
        L->tw_shift = sw;
        L->th_shift = sh;
        L->tw_mask = L->tile_w - 1u;
        L->th_mask = L->tile_h - 1u;
    }
    L->nodata_tol = 1e-4 * (1.0 + fabs(L->nodata));
    L->n_cached = 0;
    L->lru_head = -1;
    L->lru_tail = -1;
    L->last_slot = -1;
    for (int i = 0; i < TILE_CACHE_SLOTS; ++i) {
        L->cache[i].tile_idx = UINT32_MAX;
        L->cache[i].prev = -1;
        L->cache[i].next = -1;
        L->cache[i].fvals = NULL;
        L->cache[i].dvals = NULL;
        L->cache[i].nvals = 0;
    }
    for (int i = 0; i < TILE_HASH_SIZE; ++i) L->hash_slot[i] = -1;
    return 0;
}

static void close_tiff_layer(tiff_layer_t* L) {
    if (L->fp) fclose(L->fp);
    free(L->offsets);
    free(L->byte_counts);
    free(L->raw_buf);
    free(L->comp_buf);
    free(L->pred_buf);
    for (int i = 0; i < TILE_CACHE_SLOTS; ++i) {
        free(L->cache[i].fvals);
        free(L->cache[i].dvals);
    }
    memset(L, 0, sizeof(*L));
}

static inline uint32_t tile_hash_pos(uint32_t blk_idx) {
    return (uint32_t)((blk_idx * 2654435761u) >> 21) & TILE_HASH_MASK;
}

static inline int tile_hash_find(const tiff_layer_t* L, uint32_t blk_idx) {
    uint32_t h = tile_hash_pos(blk_idx);
    for (;;) {
        int16_t s = L->hash_slot[h];
        if (s < 0) return -1;
        if (L->cache[s].tile_idx == blk_idx) return (int)s;
        h = (h + 1u) & TILE_HASH_MASK;
    }
}

static void tile_hash_insert(tiff_layer_t* L, uint32_t blk_idx, int slot) {
    uint32_t h = tile_hash_pos(blk_idx);
    while (L->hash_slot[h] >= 0) h = (h + 1u) & TILE_HASH_MASK;
    L->hash_slot[h] = (int16_t)slot;
}

/* Knuth Algorithm R backward-shift deletion: O(1) amortized, zero tombstones */
static void tile_hash_erase(tiff_layer_t* L, uint32_t blk_idx) {
    uint32_t i = tile_hash_pos(blk_idx);
    while (L->hash_slot[i] >= 0) {
        if (L->cache[L->hash_slot[i]].tile_idx == blk_idx) break;
        i = (i + 1u) & TILE_HASH_MASK;
    }
    if (L->hash_slot[i] < 0) return;
    uint32_t j = i;
    for (;;) {
        L->hash_slot[i] = -1;
        uint32_t r;
        int16_t s;
        do {
            j = (j + 1u) & TILE_HASH_MASK;
            s = L->hash_slot[j];
            if (s < 0) return;
            r = tile_hash_pos(L->cache[s].tile_idx);
        } while ((i <= j) ? (i < r && r <= j) : (i < r || r <= j));
        L->hash_slot[i] = s;
        i = j;
    }
}

static inline void lru_move_front(tiff_layer_t* L, int slot) {
    int16_t s = (int16_t)slot;
    if (L->lru_head == s) return;
    int16_t p = L->cache[s].prev;
    int16_t n = L->cache[s].next;
    if (p >= 0) L->cache[p].next = n;
    if (n >= 0) L->cache[n].prev = p;
    if (L->lru_tail == s) L->lru_tail = p;
    L->cache[s].prev = -1;
    L->cache[s].next = L->lru_head;
    if (L->lru_head >= 0) L->cache[L->lru_head].prev = s;
    L->lru_head = s;
    if (L->lru_tail < 0) L->lru_tail = s;
}

static const cached_tile_t* get_decoded_block(tiff_layer_t* L, uint32_t blk_idx) {
    if (blk_idx >= L->n_blocks) return NULL;
    if (L->last_slot >= 0 && L->last_slot < TILE_CACHE_SLOTS && L->cache[L->last_slot].tile_idx == blk_idx) {
        return &L->cache[L->last_slot];
    }
    int hit = tile_hash_find(L, blk_idx);
    if (hit >= 0) {
        lru_move_front(L, hit);
        L->last_slot = hit;
        return &L->cache[hit];
    }

    uint32_t bw = L->tile_w;
    uint32_t bh = L->tile_h;
    if (!L->is_tiled) {
        uint32_t start_r = blk_idx * L->tile_h;
        if (start_r + bh > L->height) bh = L->height - start_r;
    }
    size_t npix = (size_t)bw * (size_t)bh;
    size_t bpp = (size_t)(L->bps / 8);
    if (bpp == 0) return NULL;
    size_t raw_sz = npix * bpp;

    uint64_t off = L->offsets[blk_idx];
    uint64_t bc = L->byte_counts ? L->byte_counts[blk_idx] : (uint64_t)raw_sz;
    if (off == 0 || bc == 0) return NULL;

    if (raw_sz + 16 > L->raw_cap) {
        uint8_t* nb = (uint8_t*)realloc(L->raw_buf, raw_sz + 16);
        if (!nb) return NULL;
        L->raw_buf = nb;
        L->raw_cap = raw_sz + 16;
    }
    uint8_t* raw = L->raw_buf;

    if (L->compression == 1) {
        size_t to_read = (bc < raw_sz) ? (size_t)bc : raw_sz;
        if (fseek64_wrap(L->fp, off) != 0 || fread(raw, 1, to_read, L->fp) != to_read) {
            return NULL;
        }
    } else if (L->compression == 8 || L->compression == 32946) {
        if ((size_t)bc > L->comp_cap) {
            uint8_t* nb = (uint8_t*)realloc(L->comp_buf, (size_t)bc + 16);
            if (!nb) return NULL;
            L->comp_buf = nb;
            L->comp_cap = (size_t)bc + 16;
        }
        if (fseek64_wrap(L->fp, off) != 0 || fread(L->comp_buf, 1, (size_t)bc, L->fp) != (size_t)bc) {
            return NULL;
        }
        size_t got = 0;
        int rc = inflate_zlib_or_raw(L->comp_buf, (size_t)bc, raw, raw_sz, &got);
        if (rc != 0) return NULL;
    } else {
        return NULL;
    }

    if (L->predictor == 2 && (bpp == 2 || bpp == 4)) {
        for (uint32_t r = 0; r < bh; ++r) {
            uint8_t* row = raw + (size_t)r * bw * bpp;
            for (uint32_t c = 1; c < bw; ++c) {
                if (bpp == 2) {
                    uint16_t prev = rd16(row + (c - 1) * 2, L->big_endian);
                    uint16_t cur  = rd16(row + c * 2, L->big_endian);
                    uint16_t sum  = (uint16_t)(prev + cur);
                    if (L->big_endian) { row[c*2]=(uint8_t)(sum>>8); row[c*2+1]=(uint8_t)sum; }
                    else { row[c*2]=(uint8_t)sum; row[c*2+1]=(uint8_t)(sum>>8); }
                } else {
                    uint32_t prev = rd32(row + (c - 1) * 4, L->big_endian);
                    uint32_t cur  = rd32(row + c * 4, L->big_endian);
                    uint32_t sum  = prev + cur;
                    if (L->big_endian) {
                        row[c*4]=(uint8_t)(sum>>24); row[c*4+1]=(uint8_t)(sum>>16);
                        row[c*4+2]=(uint8_t)(sum>>8); row[c*4+3]=(uint8_t)sum;
                    } else {
                        row[c*4]=(uint8_t)sum; row[c*4+1]=(uint8_t)(sum>>8);
                        row[c*4+2]=(uint8_t)(sum>>16); row[c*4+3]=(uint8_t)(sum>>24);
                    }
                }
            }
        }
    } else if (L->predictor == 3 && (bpp == 4 || bpp == 8)) {
        size_t row_bytes = (size_t)bw * bpp;
        if (row_bytes > L->pred_cap) {
            uint8_t* nb = (uint8_t*)realloc(L->pred_buf, row_bytes);
            if (nb) { L->pred_buf = nb; L->pred_cap = row_bytes; }
        }
        uint8_t* tmp = L->pred_buf;
        if (tmp) {
            for (uint32_t r = 0; r < bh; ++r) {
                uint8_t* row = raw + (size_t)r * row_bytes;
                for (size_t i = 1; i < row_bytes; ++i) row[i] = (uint8_t)(row[i] + row[i - 1]);
                for (uint32_t c = 0; c < bw; ++c) {
                    for (size_t b = 0; b < bpp; ++b) {
                        size_t src_b = L->big_endian ? b : (bpp - 1 - b);
                        tmp[c * bpp + src_b] = row[src_b * bw + c];
                    }
                }
                memcpy(row, tmp, row_bytes);
            }
        }
    }

    int slot;
    if (L->n_cached < TILE_CACHE_SLOTS) {
        slot = L->n_cached++;
    } else {
        slot = (int)L->lru_tail;
        if (L->cache[slot].tile_idx != UINT32_MAX) {
            tile_hash_erase(L, L->cache[slot].tile_idx);
        }
    }

    if (L->is_f32_fast) {
        if (L->cache[slot].nvals < npix || !L->cache[slot].fvals) {
            float* fv = (float*)realloc(L->cache[slot].fvals, npix * sizeof(float));
            if (!fv) return NULL;
            L->cache[slot].fvals = fv;
        }
        float* fv = L->cache[slot].fvals;
        if (!L->big_endian) {
            memcpy(fv, raw, npix * sizeof(float));
        } else {
            for (size_t i = 0; i < npix; ++i) fv[i] = rdf32(raw + i * 4, 1);
        }
    } else {
        if (L->cache[slot].nvals < npix || !L->cache[slot].dvals) {
            double* dv = (double*)realloc(L->cache[slot].dvals, npix * sizeof(double));
            if (!dv) return NULL;
            L->cache[slot].dvals = dv;
        }
        double* vals = L->cache[slot].dvals;
        for (size_t i = 0; i < npix; ++i) {
            const uint8_t* p = raw + i * bpp;
            if (L->sample_fmt == 3 && L->bps == 64) {
                vals[i] = rdf64(p, L->big_endian);
            } else if (L->sample_fmt == 2 && L->bps == 32) {
                vals[i] = (double)(int32_t)rd32(p, L->big_endian);
            } else if (L->sample_fmt == 2 && L->bps == 16) {
                vals[i] = (double)(int16_t)rd16(p, L->big_endian);
            } else if (L->sample_fmt == 1 && L->bps == 16) {
                vals[i] = (double)rd16(p, L->big_endian);
            } else if (L->sample_fmt == 1 && L->bps == 32) {
                vals[i] = (double)rd32(p, L->big_endian);
            } else {
                vals[i] = L->nodata;
            }
        }
    }

    L->cache[slot].nvals = npix;
    L->cache[slot].tile_idx = blk_idx;
    tile_hash_insert(L, blk_idx, slot);
    lru_move_front(L, slot);
    L->last_slot = slot;
    return &L->cache[slot];
}

static inline int valid_z_val(const tiff_layer_t* L, double v) {
    if (!isfinite(v)) return 0;
    if (L->has_nodata && fabs(v - L->nodata) <= L->nodata_tol) return 0;
    if (v <= -9998.0 && v >= -10000.0) return 0;
    if (fabs(v) > 1e20) return 0;
    return 1;
}

static inline double tile_val_at(const tiff_layer_t* L, const cached_tile_t* T, size_t idx) {
    return L->is_f32_fast ? (double)T->fvals[idx] : T->dvals[idx];
}

static int layer_pixel(tiff_layer_t* L, int64_t col, int64_t row, double* out_z) {
    if (col < 0 || row < 0 || col >= (int64_t)L->width || row >= (int64_t)L->height) return 0;
    uint32_t tx = (uint32_t)col / L->tile_w;
    uint32_t ty = (uint32_t)row / L->tile_h;
    uint32_t blk = ty * L->tiles_x + tx;
    const cached_tile_t* T = get_decoded_block(L, blk);
    if (!T) return 0;
    uint32_t lx = (uint32_t)col - tx * L->tile_w;
    uint32_t ly = (uint32_t)row - ty * L->tile_h;
    double v = tile_val_at(L, T, (size_t)ly * L->tile_w + lx);
    if (!valid_z_val(L, v)) return 0;
    *out_z = v;
    return 1;
}

static int sample_layer_z(tiff_layer_t* L, double x, double y, double* z_out) {
    double fx = (x - L->x0) / L->dx - 0.5;
    double fy = (y - L->y0) / L->dy - 0.5;
    if (fx < -0.5 || fy < -0.5 || fx > (double)L->width - 0.5 || fy > (double)L->height - 0.5) return 0;
    int64_t c0 = (int64_t)floor(fx);
    int64_t r0 = (int64_t)floor(fy);
    double tx = fx - (double)c0;
    double ty = fy - (double)r0;
    double z00 = 0.0, z10 = 0.0, z01 = 0.0, z11 = 0.0;
    int v00 = 0, v10 = 0, v01 = 0, v11 = 0;
    if (c0 >= 0 && r0 >= 0 && c0 + 1 < (int64_t)L->width && r0 + 1 < (int64_t)L->height) {
        uint32_t bx0, bx1, by0, by1, lx, ly;
        if (L->tile_pow2) {
            bx0 = (uint32_t)c0 >> L->tw_shift;
            bx1 = (uint32_t)(c0 + 1) >> L->tw_shift;
            by0 = (uint32_t)r0 >> L->th_shift;
            by1 = (uint32_t)(r0 + 1) >> L->th_shift;
            lx = (uint32_t)c0 & L->tw_mask;
            ly = (uint32_t)r0 & L->th_mask;
        } else {
            bx0 = (uint32_t)c0 / L->tile_w;
            bx1 = (uint32_t)(c0 + 1) / L->tile_w;
            by0 = (uint32_t)r0 / L->tile_h;
            by1 = (uint32_t)(r0 + 1) / L->tile_h;
            lx = (uint32_t)c0 - bx0 * L->tile_w;
            ly = (uint32_t)r0 - by0 * L->tile_h;
        }
        if (bx0 == bx1 && by0 == by1) {
            const cached_tile_t* T = get_decoded_block(L, by0 * L->tiles_x + bx0);
            if (!T) return 0;
            size_t idx00 = (size_t)ly * L->tile_w + lx;
            if (L->is_f32_fast) {
                const float* fv = T->fvals;
                z00 = (double)fv[idx00];
                z10 = (double)fv[idx00 + 1];
                z01 = (double)fv[idx00 + L->tile_w];
                z11 = (double)fv[idx00 + L->tile_w + 1];
            } else {
                const double* dv = T->dvals;
                z00 = dv[idx00];
                z10 = dv[idx00 + 1];
                z01 = dv[idx00 + L->tile_w];
                z11 = dv[idx00 + L->tile_w + 1];
            }
            v00 = valid_z_val(L, z00);
            v10 = valid_z_val(L, z10);
            v01 = valid_z_val(L, z01);
            v11 = valid_z_val(L, z11);
            if (v00 && v10 && v01 && v11) {
                double a = z00 * (1.0 - tx) + z10 * tx;
                double b = z01 * (1.0 - tx) + z11 * tx;
                *z_out = a * (1.0 - ty) + b * ty;
                return 1;
            }
            goto fallback_partial;
        }
    }
    v00 = layer_pixel(L, c0, r0, &z00);
    v10 = layer_pixel(L, c0 + 1, r0, &z10);
    v01 = layer_pixel(L, c0, r0 + 1, &z01);
    v11 = layer_pixel(L, c0 + 1, r0 + 1, &z11);
    if (v00 && v10 && v01 && v11) {
        double a = z00 * (1.0 - tx) + z10 * tx;
        double b = z01 * (1.0 - tx) + z11 * tx;
        *z_out = a * (1.0 - ty) + b * ty;
        return 1;
    }
fallback_partial:
    {
        double wsum = 0.0, vsum = 0.0;
        if (v00) { double w = (1.0 - tx) * (1.0 - ty); wsum += w; vsum += w * z00; }
        if (v10) { double w = tx * (1.0 - ty);         wsum += w; vsum += w * z10; }
        if (v01) { double w = (1.0 - tx) * ty;         wsum += w; vsum += w * z01; }
        if (v11) { double w = tx * ty;                 wsum += w; vsum += w * z11; }
        if (wsum > 1.0e-12) {
            *z_out = vsum / wsum;
            return 1;
        }
    }
    int64_t cn = (int64_t)llround(fx);
    int64_t rn = (int64_t)llround(fy);
    if (cn < 0) cn = 0;
    if (rn < 0) rn = 0;
    if (cn >= (int64_t)L->width) cn = (int64_t)L->width - 1;
    if (rn >= (int64_t)L->height) rn = (int64_t)L->height - 1;
    if (layer_pixel(L, cn, rn, z_out)) return 1;
    return 0;
}

/* =========================================================================
 * Path resolution + VRT / rasmap discovery
 * ========================================================================= */
static int file_exists_nonempty(const char* p) {
    if (!p || !p[0]) return 0;
    FILE* f = fopen(p, "rb");
    if (!f) return 0;
    fclose(f);
    return 1;
}

static void dir_of_path(const char* path, char* out, size_t cap) {
    snprintf(out, cap, "%s", path ? path : "");
    char* last = NULL;
    for (char* p = out; *p; ++p) {
        if (*p == '/' || *p == '\\') last = p;
    }
    if (last) *last = '\0';
    else out[0] = '\0';
}

static void join_path(const char* dir, const char* rel, char* out, size_t cap) {
    if (!dir || !dir[0] || (rel[0] && (rel[1] == ':' || rel[0] == '/' || rel[0] == '\\'))) {
        snprintf(out, cap, "%s", rel);
    } else {
        snprintf(out, cap, "%s\\%s", dir, rel);
    }
}

static void basename_no_ext(const char* path, char* out, size_t cap) {
    const char* b = path;
    for (const char* p = path; *p; ++p) {
        if (*p == '/' || *p == '\\') b = p + 1;
    }
    snprintf(out, cap, "%s", b);
    char* dot = strrchr(out, '.');
    if (dot) *dot = '\0';
}

static int ci_ends_with(const char* s, const char* suf) {
    size_t ls = strlen(s), lq = strlen(suf);
    if (ls < lq) return 0;
    for (size_t i = 0; i < lq; ++i) {
        if (tolower((unsigned char)s[ls - lq + i]) != tolower((unsigned char)suf[i])) return 0;
    }
    return 1;
}

static int parse_vrt_and_add_layers(const char* vrt_path, dem_handle_t* H) {
    FILE* f = fopen(vrt_path, "rb");
    if (!f) return 0;
    fseek(f, 0, SEEK_END);
    long sz = ftell(f);
    fseek(f, 0, SEEK_SET);
    if (sz <= 0 || sz > 8 * 1024 * 1024) { fclose(f); return 0; }
    char* txt = (char*)malloc((size_t)sz + 1);
    if (!txt || fread(txt, 1, (size_t)sz, f) != (size_t)sz) { free(txt); fclose(f); return 0; }
    txt[sz] = '\0';
    fclose(f);

    char vrt_dir[1024];
    dir_of_path(vrt_path, vrt_dir, sizeof(vrt_dir));

    int has_vrt_nd = 0;
    double vrt_nd = -9999.0;
    const char* nd_tag = strstr(txt, "<NoDataValue>");
    if (!nd_tag) nd_tag = strstr(txt, "<NODATA>");
    if (nd_tag) {
        const char* gt = strchr(nd_tag, '>');
        if (gt) {
            char* endp = NULL;
            double v = strtod(gt + 1, &endp);
            if (endp && endp != gt + 1) { vrt_nd = v; has_vrt_nd = 1; }
        }
    }
    int has_vrt_gt = 0;
    double vrt_x0 = 0.0, vrt_dx = 0.0, vrt_y0 = 0.0, vrt_dy = 0.0;
    const char* gt_tag = strstr(txt, "<GeoTransform>");
    if (gt_tag) {
        const char* gt_end = strstr(gt_tag + 14, "</GeoTransform>");
        if (gt_end) {
            double g[6] = {0};
            const char* cur = gt_tag + 14;
            int gi = 0;
            while (cur < gt_end && gi < 6) {
                while (cur < gt_end && (*cur == ' ' || *cur == ',' || *cur == '\t' || *cur == '\r' || *cur == '\n')) cur++;
                char* endp = NULL;
                g[gi] = strtod(cur, &endp);
                if (!endp || endp == cur) break;
                cur = endp;
                gi++;
            }
            if (gi == 6 && g[1] != 0.0 && g[5] != 0.0) {
                vrt_x0 = g[0]; vrt_dx = g[1]; vrt_y0 = g[3]; vrt_dy = g[5];
                has_vrt_gt = 1;
            }
        }
    }

    int added = 0;
    const char* p = txt;
    while ((p = strstr(p, "<SourceFilename")) != NULL) {
        int rel_vrt = 1;
        const char* gt = strchr(p, '>');
        if (!gt) break;
        const char* r0 = strstr(p, "relativeToVRT=\"0\"");
        if (r0 && r0 < gt) rel_vrt = 0;
        const char* end = strstr(gt + 1, "</SourceFilename>");
        if (!end) break;
        size_t n = (size_t)(end - (gt + 1));
        if (n > 0 && n < 1000) {
            char src[1024], full[1024];
            memcpy(src, gt + 1, n);
            src[n] = '\0';
            if (rel_vrt) join_path(vrt_dir, src, full, sizeof(full));
            else snprintf(full, sizeof(full), "%s", src);
            tiff_layer_t L;
            if (open_tiff_layer(full, &L) == 0) {
                if (!L.has_nodata && has_vrt_nd) {
                    L.nodata = vrt_nd;
                    L.nodata_tol = 1e-4 * (1.0 + fabs(L.nodata));
                    L.has_nodata = 1;
                }
                if (!L.has_transform && has_vrt_gt) {
                    L.x0 = vrt_x0; L.dx = vrt_dx; L.y0 = vrt_y0; L.dy = vrt_dy; L.has_transform = 1;
                }
                tiff_layer_t* nl = (tiff_layer_t*)realloc(H->layers, (size_t)(H->n_layers + 1) * sizeof(tiff_layer_t));
                if (nl) {
                    H->layers = nl;
                    H->layers[H->n_layers++] = L;
                    if (L.has_nodata) H->nodata = L.nodata;
                    added++;
                } else {
                    close_tiff_layer(&L);
                }
            }
        }
        p = end + 17;
    }
    free(txt);
    return added;
}

static int try_load_dem_candidate(const char* path, dem_handle_t* H) {
    if (!path || !path[0]) return 0;
    if (ci_ends_with(path, ".vrt")) {
        if (file_exists_nonempty(path)) return parse_vrt_and_add_layers(path, H);
        return 0;
    }
    if (ci_ends_with(path, ".tif") || ci_ends_with(path, ".tiff")) {
        if (file_exists_nonempty(path)) {
            tiff_layer_t L;
            if (open_tiff_layer(path, &L) == 0) {
                tiff_layer_t* nl = (tiff_layer_t*)realloc(H->layers, (size_t)(H->n_layers + 1) * sizeof(tiff_layer_t));
                if (nl) {
                    H->layers = nl;
                    H->layers[H->n_layers++] = L;
                    if (L.has_nodata) H->nodata = L.nodata;
                    return 1;
                }
                close_tiff_layer(&L);
            }
        }
        return 0;
    }
    if (ci_ends_with(path, ".hdf")) {
        char buf[1024];
        snprintf(buf, sizeof(buf), "%s", path);
        size_t l = strlen(buf);
        strcpy(buf + l - 4, ".vrt");
        if (try_load_dem_candidate(buf, H) > 0) return H->n_layers;
        strcpy(buf + l - 4, ".tif");
        if (try_load_dem_candidate(buf, H) > 0) return H->n_layers;
    }
    return 0;
}

static int try_scan_dir_for_dem(const char* dir, const char* hint_base, dem_handle_t* H) {
#ifdef _WIN32
    char pat[1024];
    const char* exts[2] = { "*.vrt", "*.tif" };
    for (int pass = 0; pass < 2; ++pass) {
        if (dir && dir[0]) snprintf(pat, sizeof(pat), "%s\\%s", dir, exts[pass]);
        else snprintf(pat, sizeof(pat), "%s", exts[pass]);
        WIN32_FIND_DATAA fd;
        HANDLE hf = FindFirstFileA(pat, &fd);
        if (hf == INVALID_HANDLE_VALUE) continue;
        do {
            if (fd.dwFileAttributes & FILE_ATTRIBUTE_DIRECTORY) continue;
            if (hint_base && hint_base[0]) {
                char fb[512];
                basename_no_ext(fd.cFileName, fb, sizeof(fb));
                if (strstr(fd.cFileName, hint_base) == NULL && strstr(hint_base, fb) == NULL) continue;
            }
            char full[1024];
            join_path(dir, fd.cFileName, full, sizeof(full));
            if (try_load_dem_candidate(full, H) > 0) {
                FindClose(hf);
                return H->n_layers;
            }
        } while (FindNextFileA(hf, &fd));
        FindClose(hf);
    }
#endif
    return 0;
}

static void scan_rasmap_in_dir(const char* dir, dem_handle_t* H) {
#ifdef _WIN32
    char pat[1024];
    if (dir && dir[0]) snprintf(pat, sizeof(pat), "%s\\*.rasmap", dir);
    else snprintf(pat, sizeof(pat), "*.rasmap");
    WIN32_FIND_DATAA fd;
    HANDLE hf = FindFirstFileA(pat, &fd);
    if (hf == INVALID_HANDLE_VALUE) return;
    do {
        char rm[1024];
        join_path(dir, fd.cFileName, rm, sizeof(rm));
        FILE* f = fopen(rm, "rb");
        if (!f) continue;
        fseek(f, 0, SEEK_END);
        long sz = ftell(f);
        fseek(f, 0, SEEK_SET);
        if (sz > 0 && sz < 2 * 1024 * 1024) {
            char* txt = (char*)malloc((size_t)sz + 1);
            if (txt && fread(txt, 1, (size_t)sz, f) == (size_t)sz) {
                txt[sz] = '\0';
                /* Only match TerrainLayer entries (or <Terrains>...</Terrains>); prefer Checked="True" on pass 0. */
                const char* t_beg = strstr(txt, "<Terrains");
                const char* t_end = t_beg ? strstr(t_beg, "</Terrains>") : NULL;
                for (int pass = 0; pass < 2 && H->n_layers == 0; ++pass) {
                    const char* p = t_beg ? t_beg : txt;
                    while ((p = strstr(p, "Filename=\"")) != NULL) {
                        if (t_end && p > t_end) break;
                        const char* ls = p;
                        while (ls > txt && *ls != '\n' && *ls != '<') ls--;
                        const char* le = strchr(p, '>');
                        if (!le) le = strchr(p, '\n');
                        int is_terrain_tag = (t_beg != NULL);
                        if (!is_terrain_tag) {
                            const char* tl = strstr(ls, "TerrainLayer");
                            if (tl && tl < p) is_terrain_tag = 1;
                        }
                        int is_checked = 0;
                        const char* chk = strstr(ls, "Checked=\"True\"");
                        if (!chk) chk = strstr(ls, "Checked=\"true\"");
                        if (chk && (!le || chk < le)) is_checked = 1;
                        p += 10;
                        const char* q = strchr(p, '"');
                        if (!q) break;
                        size_t n = (size_t)(q - p);
                        if (is_terrain_tag && (pass == 1 || is_checked) && n > 4 && n < 1000) {
                            char rel[1024], full[1024];
                            memcpy(rel, p, n);
                            rel[n] = '\0';
                            if (ci_ends_with(rel, ".hdf") || ci_ends_with(rel, ".vrt") || ci_ends_with(rel, ".tif")) {
                                join_path(dir, rel, full, sizeof(full));
                                if (try_load_dem_candidate(full, H) > 0) break;
                            }
                        }
                        p = q + 1;
                    }
                }
            }
            free(txt);
        }
        fclose(f);
        if (H->n_layers > 0) break;
    } while (FindNextFileA(hf, &fd));
    FindClose(hf);
#endif
}

/*
 * Open a GeoTIFF/VRT terrain DEM referenced by an HDF geometry file or terrain
 * hint path. Returns a 1-based handle on success, or 0 if no terrain raster is
 * found. Writes the resolved NoData sentinel to out_nodata when non-NULL.
 */
int32_t gp_dem_open(const char* hdf_path, const char* terrain_hint, double* out_nodata) {
    int slot = -1;
    for (int i = 0; i < MAX_DEM_HANDLES; ++i) {
        if (!g_dems[i].in_use) { slot = i; break; }
    }
    if (slot < 0) return 0;

    dem_handle_t* H = &g_dems[slot];
    memset(H, 0, sizeof(*H));
    H->in_use = 1;
    H->nodata = -9999.0;

    char hdf_dir[1024];
    dir_of_path(hdf_path, hdf_dir, sizeof(hdf_dir));
    char hint_base[512];
    hint_base[0] = '\0';
    if (terrain_hint && terrain_hint[0]) basename_no_ext(terrain_hint, hint_base, sizeof(hint_base));

    /* 1. Direct hint (relative to CWD, relative to HDF dir, or under Terrain/) */
    if (terrain_hint && terrain_hint[0]) {
        char cand[2048];
        if (try_load_dem_candidate(terrain_hint, H) > 0) goto done;
        join_path(hdf_dir, terrain_hint, cand, sizeof(cand));
        if (try_load_dem_candidate(cand, H) > 0) goto done;
        snprintf(cand, sizeof(cand), "%s%sTerrain\\%s", hdf_dir, hdf_dir[0] ? "\\" : "", terrain_hint);
        if (try_load_dem_candidate(cand, H) > 0) goto done;
    }

    /* 2. Scan *.rasmap in hdf_dir and CWD */
    scan_rasmap_in_dir(hdf_dir, H);
    if (H->n_layers > 0) goto done;
    scan_rasmap_in_dir("", H);
    if (H->n_layers > 0) goto done;

    /* 3. Search common Terrain subdirectories near HDF dir and CWD, first matching hint_base then any */
    const char* subdirs[6] = { "Terrain", "..\\Terrain", "External Dependencies", "", "..\\..", "." };
    for (int pass = 0; pass < 2; ++pass) {
        const char* hb = (pass == 0) ? hint_base : "";
        if (pass == 0 && !hb[0]) continue;
        for (int s = 0; s < 6; ++s) {
            char d[1024];
            if (subdirs[s][0]) join_path(hdf_dir, subdirs[s], d, sizeof(d));
            else snprintf(d, sizeof(d), "%s", hdf_dir);
            if (try_scan_dir_for_dem(d, hb, H) > 0) goto done;
            if (hdf_dir[0] && try_scan_dir_for_dem(subdirs[s], hb, H) > 0) goto done;
        }
    }

done:
    if (H->n_layers <= 0) {
        H->in_use = 0;
        return 0;
    }
    if (out_nodata) *out_nodata = H->nodata;
    return slot + 1;
}

/*
 * Sample terrain elevation at world coordinates (x, y) via bilinear
 * interpolation with partial-valid / nearest-pixel fallback across layers.
 * Returns 1 if a valid elevation was written to z_out, or 0 otherwise.
 */
int32_t gp_dem_sample_z(int32_t handle, double x, double y, double* z_out) {
    int slot = handle - 1;
    if (slot < 0 || slot >= MAX_DEM_HANDLES || !g_dems[slot].in_use) return 0;
    dem_handle_t* H = &g_dems[slot];
    for (int i = 0; i < H->n_layers; ++i) {
        if (sample_layer_z(&H->layers[i], x, y, z_out)) return 1;
    }
    return 0;
}

/*
 * Batch-sample a 2D (nx x ny) grid of world coordinates (xg(ix), yg(iy)) in
 * column-major layout (stride ld) where in_mask(ix, iy) != 0.
 * Returns number of valid samples written.
 */
int32_t gp_dem_sample_grid(int32_t handle, int32_t nx, int32_t ny, int32_t ld,
                           const double* xg, const double* yg,
                           const int32_t* in_mask, double* zgrid, int32_t* ok_mask) {
    int slot = handle - 1;
    if (slot < 0 || slot >= MAX_DEM_HANDLES || !g_dems[slot].in_use) return 0;
    dem_handle_t* H = &g_dems[slot];
    int n_layers = H->n_layers;
    int32_t count = 0;
    for (int32_t iy = 0; iy < ny; ++iy) {
        double y = yg[iy];
        int32_t col_off = iy * ld;
        for (int32_t ix = 0; ix < nx; ++ix) {
            int32_t idx = col_off + ix;
            if (!in_mask[idx]) continue;
            double x = xg[ix];
            double zv = 0.0;
            for (int l = 0; l < n_layers; ++l) {
                if (sample_layer_z(&H->layers[l], x, y, &zv)) {
                    zgrid[idx] = zv;
                    ok_mask[idx] = 1;
                    count++;
                    break;
                }
            }
        }
    }
    return count;
}

/* =========================================================================
 * Deterministic Win32 KERNEL32.dll-only parallel DEFLATE tile prefetcher
 * ========================================================================= */
typedef struct {
    uint32_t blk_idx;
    int slot;
    uint32_t bw;
    uint32_t bh;
    uint8_t* comp;
    size_t comp_len;
    int ok;
} prefetch_job_t;

typedef struct {
    const tiff_layer_t* L;
    prefetch_job_t* jobs;
    int start_idx;
    int end_idx;
} prefetch_worker_arg_t;

static int unpack_decoded_raw_tile(const tiff_layer_t* L, uint32_t bw, uint32_t bh,
                                   uint8_t* raw, uint8_t* pred_tmp, cached_tile_t* dst) {
    size_t npix = (size_t)bw * (size_t)bh;
    size_t bpp = (size_t)(L->bps / 8);
    if (L->predictor == 2 && (bpp == 2 || bpp == 4)) {
        for (uint32_t r = 0; r < bh; ++r) {
            uint8_t* row = raw + (size_t)r * bw * bpp;
            for (uint32_t c = 1; c < bw; ++c) {
                if (bpp == 2) {
                    uint16_t prev = rd16(row + (c - 1) * 2, L->big_endian);
                    uint16_t cur  = rd16(row + c * 2, L->big_endian);
                    uint16_t sum  = (uint16_t)(prev + cur);
                    if (L->big_endian) { row[c*2]=(uint8_t)(sum>>8); row[c*2+1]=(uint8_t)sum; }
                    else { row[c*2]=(uint8_t)sum; row[c*2+1]=(uint8_t)(sum>>8); }
                } else {
                    uint32_t prev = rd32(row + (c - 1) * 4, L->big_endian);
                    uint32_t cur  = rd32(row + c * 4, L->big_endian);
                    uint32_t sum  = prev + cur;
                    if (L->big_endian) {
                        row[c*4]=(uint8_t)(sum>>24); row[c*4+1]=(uint8_t)(sum>>16);
                        row[c*4+2]=(uint8_t)(sum>>8); row[c*4+3]=(uint8_t)sum;
                    } else {
                        row[c*4]=(uint8_t)sum; row[c*4+1]=(uint8_t)(sum>>8);
                        row[c*4+2]=(uint8_t)(sum>>16); row[c*4+3]=(uint8_t)(sum>>24);
                    }
                }
            }
        }
    } else if (L->predictor == 3 && (bpp == 4 || bpp == 8) && pred_tmp) {
        size_t row_bytes = (size_t)bw * bpp;
        for (uint32_t r = 0; r < bh; ++r) {
            uint8_t* row = raw + (size_t)r * row_bytes;
            for (size_t i = 1; i < row_bytes; ++i) row[i] = (uint8_t)(row[i] + row[i - 1]);
            for (uint32_t c = 0; c < bw; ++c) {
                for (size_t b = 0; b < bpp; ++b) {
                    size_t src_b = L->big_endian ? b : (bpp - 1 - b);
                    pred_tmp[c * bpp + src_b] = row[src_b * bw + c];
                }
            }
            memcpy(row, pred_tmp, row_bytes);
        }
    }

    if (L->is_f32_fast) {
        if (dst->nvals < npix || !dst->fvals) {
            float* fv = (float*)realloc(dst->fvals, npix * sizeof(float));
            if (!fv) return -1;
            dst->fvals = fv;
        }
        if (!L->big_endian) {
            memcpy(dst->fvals, raw, npix * sizeof(float));
        } else {
            for (size_t i = 0; i < npix; ++i) dst->fvals[i] = rdf32(raw + i * 4, 1);
        }
    } else {
        if (dst->nvals < npix || !dst->dvals) {
            double* dv = (double*)realloc(dst->dvals, npix * sizeof(double));
            if (!dv) return -1;
            dst->dvals = dv;
        }
        double* vals = dst->dvals;
        for (size_t i = 0; i < npix; ++i) {
            const uint8_t* p = raw + i * bpp;
            if (L->sample_fmt == 3 && L->bps == 64) vals[i] = rdf64(p, L->big_endian);
            else if (L->sample_fmt == 2 && L->bps == 32) vals[i] = (double)(int32_t)rd32(p, L->big_endian);
            else if (L->sample_fmt == 2 && L->bps == 16) vals[i] = (double)(int16_t)rd16(p, L->big_endian);
            else if (L->sample_fmt == 1 && L->bps == 16) vals[i] = (double)rd16(p, L->big_endian);
            else if (L->sample_fmt == 1 && L->bps == 32) vals[i] = (double)rd32(p, L->big_endian);
            else vals[i] = L->nodata;
        }
    }
    dst->nvals = npix;
    return 0;
}

static void run_prefetch_range(const tiff_layer_t* L, prefetch_job_t* jobs, int s0, int s1) {
    size_t bpp = (size_t)(L->bps / 8);
    size_t max_raw = (size_t)L->tile_w * (size_t)L->tile_h * bpp;
    uint8_t* raw = (uint8_t*)malloc(max_raw + 16);
    uint8_t* ptmp = (L->predictor == 3) ? (uint8_t*)malloc((size_t)L->tile_w * bpp) : NULL;
    if (!raw) { free(ptmp); return; }
    for (int i = s0; i < s1; ++i) {
        prefetch_job_t* jb = &jobs[i];
        size_t raw_sz = (size_t)jb->bw * (size_t)jb->bh * bpp;
        size_t got = 0;
        if (inflate_zlib_or_raw(jb->comp, jb->comp_len, raw, raw_sz, &got) == 0) {
            cached_tile_t* dst = (cached_tile_t*)&L->cache[jb->slot];
            if (unpack_decoded_raw_tile(L, jb->bw, jb->bh, raw, ptmp, dst) == 0) {
                jb->ok = 1;
            }
        }
    }
    free(ptmp);
    free(raw);
}

#ifdef _WIN32
static DWORD WINAPI prefetch_worker_proc(LPVOID param) {
    prefetch_worker_arg_t* arg = (prefetch_worker_arg_t*)param;
    run_prefetch_range(arg->L, arg->jobs, arg->start_idx, arg->end_idx);
    return 0;
}
#endif

static void prefetch_layer_bbox(tiff_layer_t* L, double xmin, double xmax, double ymin, double ymax) {
    if ((L->compression != 8 && L->compression != 32946) || L->n_blocks < 16) return;
    if (L->dx == 0.0 || L->dy == 0.0) return;

    double fx0 = (xmin - L->x0) / L->dx - 0.5;
    double fx1 = (xmax - L->x0) / L->dx - 0.5;
    double fy0 = (ymin - L->y0) / L->dy - 0.5;
    double fy1 = (ymax - L->y0) / L->dy - 0.5;
    if (fx0 > fx1) { double t = fx0; fx0 = fx1; fx1 = t; }
    if (fy0 > fy1) { double t = fy0; fy0 = fy1; fy1 = t; }
    if (fx1 < -0.5 || fy1 < -0.5 || fx0 > (double)L->width - 0.5 || fy0 > (double)L->height - 0.5) return;

    int64_t c0 = (int64_t)floor(fx0);
    int64_t c1 = (int64_t)floor(fx1) + 1;
    int64_t r0 = (int64_t)floor(fy0);
    int64_t r1 = (int64_t)floor(fy1) + 1;
    if (c0 < 0) c0 = 0;
    if (r0 < 0) r0 = 0;
    if (c1 >= (int64_t)L->width) c1 = (int64_t)L->width - 1;
    if (r1 >= (int64_t)L->height) r1 = (int64_t)L->height - 1;
    if (c0 > c1 || r0 > r1) return;

    uint32_t tx0 = (uint32_t)c0 / L->tile_w;
    uint32_t tx1 = (uint32_t)c1 / L->tile_w;
    uint32_t ty0 = (uint32_t)r0 / L->tile_h;
    uint32_t ty1 = (uint32_t)r1 / L->tile_h;
    if (tx1 >= L->tiles_x) tx1 = L->tiles_x - 1;
    if (ty1 >= L->tiles_y) ty1 = L->tiles_y - 1;

    int max_avail = TILE_CACHE_SLOTS - L->n_cached;
    if (max_avail < 16) return;

    prefetch_job_t* jobs = (prefetch_job_t*)calloc((size_t)max_avail, sizeof(prefetch_job_t));
    if (!jobs) return;
    int nj = 0;
    size_t bpp = (size_t)(L->bps / 8);
    if (bpp == 0) { free(jobs); return; }

    for (uint32_t ty = ty0; ty <= ty1 && nj < max_avail; ++ty) {
        for (uint32_t tx = tx0; tx <= tx1 && nj < max_avail; ++tx) {
            uint32_t blk = ty * L->tiles_x + tx;
            if (blk >= L->n_blocks) continue;
            if (tile_hash_find(L, blk) >= 0) continue;
            uint64_t off = L->offsets[blk];
            uint32_t bw = L->tile_w;
            uint32_t bh = L->tile_h;
            if (!L->is_tiled) {
                uint32_t sr = blk * L->tile_h;
                if (sr + bh > L->height) bh = L->height - sr;
            }
            size_t raw_sz = (size_t)bw * (size_t)bh * bpp;
            uint64_t bc = L->byte_counts ? L->byte_counts[blk] : (uint64_t)raw_sz;
            if (off == 0 || bc == 0 || bc > 32ull * 1024ull * 1024ull) continue;
            uint8_t* comp = (uint8_t*)malloc((size_t)bc);
            if (!comp) break;
            if (fseek64_wrap(L->fp, off) != 0 || fread(comp, 1, (size_t)bc, L->fp) != (size_t)bc) {
                free(comp);
                continue;
            }
            jobs[nj].blk_idx = blk;
            jobs[nj].slot = L->n_cached + nj;
            jobs[nj].bw = bw;
            jobs[nj].bh = bh;
            jobs[nj].comp = comp;
            jobs[nj].comp_len = (size_t)bc;
            jobs[nj].ok = 0;
            nj++;
        }
    }

    if (nj >= 16) {
#ifdef _WIN32
        SYSTEM_INFO si;
        GetSystemInfo(&si);
        int n_thr = (int)si.dwNumberOfProcessors;
        if (n_thr < 1) n_thr = 1;
        if (n_thr > 8) n_thr = 8;
        if (n_thr > nj / 4) n_thr = nj / 4;
        if (n_thr > 1) {
            HANDLE thrs[8];
            prefetch_worker_arg_t args[8];
            int n_spawn = 0;
            for (int t = 0; t < n_thr; ++t) {
                int s0 = (t * nj) / n_thr;
                int s1 = ((t + 1) * nj) / n_thr;
                args[t].L = L;
                args[t].jobs = jobs;
                args[t].start_idx = s0;
                args[t].end_idx = s1;
                if (t == 0) continue; /* run slice 0 on main thread */
                HANDLE h = CreateThread(NULL, 0, prefetch_worker_proc, &args[t], 0, NULL);
                if (h) thrs[n_spawn++] = h;
                else run_prefetch_range(L, jobs, s0, s1);
            }
            run_prefetch_range(L, jobs, args[0].start_idx, args[0].end_idx);
            if (n_spawn > 0) {
                WaitForMultipleObjects((DWORD)n_spawn, thrs, TRUE, INFINITE);
                for (int t = 0; t < n_spawn; ++t) CloseHandle(thrs[t]);
            }
        } else {
            run_prefetch_range(L, jobs, 0, nj);
        }
#else
        run_prefetch_range(L, jobs, 0, nj);
#endif
    } else if (nj > 0) {
        run_prefetch_range(L, jobs, 0, nj);
    }

    /* Commit successfully decoded tiles into hash table + LRU list deterministically */
    for (int i = 0; i < nj; ++i) {
        free(jobs[i].comp);
        int s = jobs[i].slot;
        if (jobs[i].ok) {
            L->cache[s].tile_idx = jobs[i].blk_idx;
            tile_hash_insert(L, jobs[i].blk_idx, s);
            lru_move_front(L, s);
            L->last_slot = s;
        }
    }
    L->n_cached += nj;
    /* Any failed slot in the contiguous range stays marked UINT32_MAX; compact n_cached if needed */
    for (int i = 0; i < nj; ++i) {
        if (!jobs[i].ok) {
            int s = jobs[i].slot;
            L->cache[s].tile_idx = UINT32_MAX;
            /* Place at tail of LRU so it is immediately reused on next miss */
            L->cache[s].prev = L->lru_tail;
            L->cache[s].next = -1;
            if (L->lru_tail >= 0) L->cache[L->lru_tail].next = (int16_t)s;
            else L->lru_head = (int16_t)s;
            L->lru_tail = (int16_t)s;
        }
    }
    free(jobs);
}

void gp_dem_prefetch_bbox(int32_t handle, double xmin, double xmax, double ymin, double ymax) {
    int slot = handle - 1;
    if (slot < 0 || slot >= MAX_DEM_HANDLES || !g_dems[slot].in_use) return;
    dem_handle_t* H = &g_dems[slot];
    for (int i = 0; i < H->n_layers; ++i) {
        prefetch_layer_bbox(&H->layers[i], xmin, xmax, ymin, ymax);
    }
}

/* Return absolute pixel spacing (|dx|, |dy|) of the primary DEM layer. */
void gp_dem_get_pixel_size(int32_t handle, double* dx_out, double* dy_out) {
    int slot = handle - 1;
    if (slot < 0 || slot >= MAX_DEM_HANDLES || !g_dems[slot].in_use || g_dems[slot].n_layers == 0) {
        if (dx_out) *dx_out = 0.0;
        if (dy_out) *dy_out = 0.0;
        return;
    }
    if (dx_out) *dx_out = fabs(g_dems[slot].layers[0].dx);
    if (dy_out) *dy_out = fabs(g_dems[slot].layers[0].dy);
}

/* Close all layers and release tile caches associated with a DEM handle. */
void gp_dem_close(int32_t handle) {
    int slot = handle - 1;
    if (slot < 0 || slot >= MAX_DEM_HANDLES || !g_dems[slot].in_use) return;
    dem_handle_t* H = &g_dems[slot];
    for (int i = 0; i < H->n_layers; ++i) close_tiff_layer(&H->layers[i]);
    free(H->layers);
    memset(H, 0, sizeof(*H));
}
