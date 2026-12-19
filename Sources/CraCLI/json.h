#ifndef CRA_CLI_JSON_H
#define CRA_CLI_JSON_H

#include <ctype.h>
#include <errno.h>
#include <math.h>
#include <stdbool.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

/* ---- Growable byte buffer ---- */

typedef struct {
    char *data;
    size_t len;
    size_t cap;
} Buf;

static inline void buf_init(Buf *b) {
    b->data = NULL;
    b->len = 0;
    b->cap = 0;
}

static inline void buf_free(Buf *b) {
    free(b->data);
    b->data = NULL;
    b->len = 0;
    b->cap = 0;
}

static inline bool buf_reserve(Buf *b, size_t extra) {
    if (b->len + extra + 1 <= b->cap) return true;
    size_t ncap = b->cap ? b->cap * 2 : 256;
    while (ncap < b->len + extra + 1) ncap *= 2;
    char *p = (char *)realloc(b->data, ncap);
    if (!p) return false;
    b->data = p;
    b->cap = ncap;
    return true;
}

static inline bool buf_putc(Buf *b, char c) {
    if (!buf_reserve(b, 1)) return false;
    b->data[b->len++] = c;
    b->data[b->len] = '\0';
    return true;
}

static inline bool buf_putn(Buf *b, const char *s, size_t n) {
    if (!buf_reserve(b, n)) return false;
    if (n > 0) memcpy(b->data + b->len, s, n);
    b->len += n;
    b->data[b->len] = '\0';
    return true;
}

static inline bool buf_puts(Buf *b, const char *s) {
    return buf_putn(b, s, strlen(s));
}

/* ---- JSON AST ---- */

typedef enum {
    J_NULL = 0,
    J_BOOL,
    J_INT,
    J_DOUBLE,
    J_STRING,
    J_ARRAY,
    J_OBJECT
} JType;

typedef struct JVal JVal;

typedef struct {
    char *key;
    JVal *val;
} JMember;

struct JVal {
    JType type;
    union {
        bool b;
        int64_t i;
        double d;
        struct { char *s; size_t len; } str;
        struct { JVal **items; size_t len; size_t cap; } arr;
        struct { JMember *items; size_t len; size_t cap; } obj;
    } u;
};

static inline JVal *j_new(JType t) {
    JVal *v = (JVal *)calloc(1, sizeof(JVal));
    if (v) v->type = t;
    return v;
}

static inline JVal *j_null(void) { return j_new(J_NULL); }

static inline JVal *j_bool(bool b) {
    JVal *v = j_new(J_BOOL);
    if (v) v->u.b = b;
    return v;
}

static inline JVal *j_int(int64_t i) {
    JVal *v = j_new(J_INT);
    if (v) v->u.i = i;
    return v;
}

static inline JVal *j_double(double d) {
    JVal *v = j_new(J_DOUBLE);
    if (v) v->u.d = d;
    return v;
}

static inline JVal *j_strn(const char *s, size_t len) {
    JVal *v = j_new(J_STRING);
    if (!v) return NULL;
    v->u.str.s = (char *)malloc(len + 1);
    if (!v->u.str.s) { free(v); return NULL; }
    if (len > 0) memcpy(v->u.str.s, s, len);
    v->u.str.s[len] = '\0';
    v->u.str.len = len;
    return v;
}

static inline JVal *j_str(const char *s) {
    return j_strn(s ? s : "", s ? strlen(s) : 0);
}

static inline JVal *j_arr(void) { return j_new(J_ARRAY); }
static inline JVal *j_obj(void) { return j_new(J_OBJECT); }

static void j_free(JVal *v) {
    if (!v) return;
    switch (v->type) {
    case J_STRING:
        free(v->u.str.s);
        break;
    case J_ARRAY:
        for (size_t i = 0; i < v->u.arr.len; i++) j_free(v->u.arr.items[i]);
        free(v->u.arr.items);
        break;
    case J_OBJECT:
        for (size_t i = 0; i < v->u.obj.len; i++) {
            free(v->u.obj.items[i].key);
            j_free(v->u.obj.items[i].val);
        }
        free(v->u.obj.items);
        break;
    default:
        break;
    }
    free(v);
}

static inline bool j_arr_push(JVal *a, JVal *item) {
    if (!a || a->type != J_ARRAY || !item) return false;
    if (a->u.arr.len == a->u.arr.cap) {
        size_t nc = a->u.arr.cap ? a->u.arr.cap * 2 : 8;
        JVal **p = (JVal **)realloc(a->u.arr.items, nc * sizeof(JVal *));
        if (!p) return false;
        a->u.arr.items = p;
        a->u.arr.cap = nc;
    }
    a->u.arr.items[a->u.arr.len++] = item;
    return true;
}

static inline JVal *j_obj_get(const JVal *o, const char *key) {
    if (!o || o->type != J_OBJECT || !key) return NULL;
    for (size_t i = 0; i < o->u.obj.len; i++) {
        if (strcmp(o->u.obj.items[i].key, key) == 0) return o->u.obj.items[i].val;
    }
    return NULL;
}

static inline bool j_obj_set(JVal *o, const char *key, JVal *val) {
    if (!o || o->type != J_OBJECT || !key || !val) return false;
    for (size_t i = 0; i < o->u.obj.len; i++) {
        if (strcmp(o->u.obj.items[i].key, key) == 0) {
            j_free(o->u.obj.items[i].val);
            o->u.obj.items[i].val = val;
            return true;
        }
    }
    if (o->u.obj.len == o->u.obj.cap) {
        size_t nc = o->u.obj.cap ? o->u.obj.cap * 2 : 8;
        JMember *p = (JMember *)realloc(o->u.obj.items, nc * sizeof(JMember));
        if (!p) return false;
        o->u.obj.items = p;
        o->u.obj.cap = nc;
    }
    char *kdup = strdup(key);
    if (!kdup) return false;
    o->u.obj.items[o->u.obj.len].key = kdup;
    o->u.obj.items[o->u.obj.len].val = val;
    o->u.obj.len++;
    return true;
}

/* ---- JSON Parser ---- */

typedef struct {
    const char *s;
    size_t len;
    size_t pos;
    int depth;
} JParser;

static inline void jp_skip_ws(JParser *p) {
    while (p->pos < p->len) {
        unsigned char c = (unsigned char)p->s[p->pos];
        if (c == ' ' || c == '\t' || c == '\n' || c == '\r') p->pos++;
        else break;
    }
}

static inline int hex_val(char c) {
    if (c >= '0' && c <= '9') return c - '0';
    if (c >= 'a' && c <= 'f') return c - 'a' + 10;
    if (c >= 'A' && c <= 'F') return c - 'A' + 10;
    return -1;
}

static inline bool parse_hex4(JParser *p, uint32_t *out) {
    if (p->pos + 4 > p->len) return false;
    uint32_t v = 0;
    for (int i = 0; i < 4; i++) {
        int h = hex_val(p->s[p->pos + (size_t)i]);
        if (h < 0) return false;
        v = (v << 4) | (uint32_t)h;
    }
    p->pos += 4;
    *out = v;
    return true;
}

static inline bool buf_put_utf8(Buf *b, uint32_t cp) {
    char tmp[4];
    if (cp <= 0x7F) {
        return buf_putc(b, (char)cp);
    } else if (cp <= 0x7FF) {
        tmp[0] = (char)(0xC0 | (cp >> 6));
        tmp[1] = (char)(0x80 | (cp & 0x3F));
        return buf_putn(b, tmp, 2);
    } else if (cp <= 0xFFFF) {
        tmp[0] = (char)(0xE0 | (cp >> 12));
        tmp[1] = (char)(0x80 | ((cp >> 6) & 0x3F));
        tmp[2] = (char)(0x80 | (cp & 0x3F));
        return buf_putn(b, tmp, 3);
    } else if (cp <= 0x10FFFF) {
        tmp[0] = (char)(0xF0 | (cp >> 18));
        tmp[1] = (char)(0x80 | ((cp >> 12) & 0x3F));
        tmp[2] = (char)(0x80 | ((cp >> 6) & 0x3F));
        tmp[3] = (char)(0x80 | (cp & 0x3F));
        return buf_putn(b, tmp, 4);
    }
    return false;
}

static bool jp_parse_string_raw(JParser *p, Buf *out) {
    if (p->pos >= p->len || p->s[p->pos] != '"') return false;
    p->pos++;
    while (p->pos < p->len) {
        unsigned char c = (unsigned char)p->s[p->pos++];
        if (c == '"') return true;
        if (c < 0x20) return false;
        if (c != '\\') {
            if (!buf_putc(out, (char)c)) return false;
            continue;
        }
        if (p->pos >= p->len) return false;
        char e = p->s[p->pos++];
        switch (e) {
        case '"':  if (!buf_putc(out, '"')) return false; break;
        case '\\': if (!buf_putc(out, '\\')) return false; break;
        case '/':  if (!buf_putc(out, '/')) return false; break;
        case 'b':  if (!buf_putc(out, '\b')) return false; break;
        case 'f':  if (!buf_putc(out, '\f')) return false; break;
        case 'n':  if (!buf_putc(out, '\n')) return false; break;
        case 'r':  if (!buf_putc(out, '\r')) return false; break;
        case 't':  if (!buf_putc(out, '\t')) return false; break;
        case 'u': {
            uint32_t cp = 0;
            if (!parse_hex4(p, &cp)) return false;
            if (cp >= 0xD800 && cp <= 0xDBFF) {
                if (p->pos + 2 <= p->len && p->s[p->pos] == '\\' && p->s[p->pos + 1] == 'u') {
                    p->pos += 2;
                    uint32_t lo = 0;
                    if (!parse_hex4(p, &lo) || lo < 0xDC00 || lo > 0xDFFF) return false;
                    cp = 0x10000 + (((cp - 0xD800) << 10) | (lo - 0xDC00));
                } else {
                    return false;
                }
            } else if (cp >= 0xDC00 && cp <= 0xDFFF) {
                return false;
            }
            if (!buf_put_utf8(out, cp)) return false;
            break;
        }
        default:
            return false;
        }
    }
    return false;
}

static JVal *jp_parse_value(JParser *p);

static JVal *jp_parse_number(JParser *p) {
    size_t start = p->pos;
    bool is_float = false;
    if (p->pos < p->len && p->s[p->pos] == '-') p->pos++;
    if (p->pos >= p->len) return NULL;
    if (p->s[p->pos] == '0') {
        p->pos++;
    } else if (p->s[p->pos] >= '1' && p->s[p->pos] <= '9') {
        while (p->pos < p->len && p->s[p->pos] >= '0' && p->s[p->pos] <= '9') p->pos++;
    } else {
        return NULL;
    }
    if (p->pos < p->len && p->s[p->pos] == '.') {
        is_float = true;
        p->pos++;
        if (p->pos >= p->len || p->s[p->pos] < '0' || p->s[p->pos] > '9') return NULL;
        while (p->pos < p->len && p->s[p->pos] >= '0' && p->s[p->pos] <= '9') p->pos++;
    }
    if (p->pos < p->len && (p->s[p->pos] == 'e' || p->s[p->pos] == 'E')) {
        is_float = true;
        p->pos++;
        if (p->pos < p->len && (p->s[p->pos] == '+' || p->s[p->pos] == '-')) p->pos++;
        if (p->pos >= p->len || p->s[p->pos] < '0' || p->s[p->pos] > '9') return NULL;
        while (p->pos < p->len && p->s[p->pos] >= '0' && p->s[p->pos] <= '9') p->pos++;
    }
    size_t n = p->pos - start;
    char stack_tmp[128];
    char *tmp = n < sizeof(stack_tmp) ? stack_tmp : (char *)malloc(n + 1);
    if (!tmp) return NULL;
    memcpy(tmp, p->s + start, n);
    tmp[n] = '\0';
    JVal *res = NULL;
    if (!is_float) {
        errno = 0;
        char *end = NULL;
        long long iv = strtoll(tmp, &end, 10);
        if (errno == 0 && end == tmp + n) {
            res = j_int((int64_t)iv);
        }
    }
    if (!res) {
        errno = 0;
        char *end = NULL;
        double dv = strtod(tmp, &end);
        if (end == tmp + n && isfinite(dv)) {
            res = j_double(dv);
        }
    }
    if (tmp != stack_tmp) free(tmp);
    return res;
}

static JVal *jp_parse_array(JParser *p) {
    p->pos++; /* '[' */
    JVal *arr = j_arr();
    if (!arr) return NULL;
    jp_skip_ws(p);
    if (p->pos < p->len && p->s[p->pos] == ']') { p->pos++; return arr; }
    while (true) {
        jp_skip_ws(p);
        JVal *item = jp_parse_value(p);
        if (!item || !j_arr_push(arr, item)) { j_free(item); j_free(arr); return NULL; }
        jp_skip_ws(p);
        if (p->pos < p->len && p->s[p->pos] == ',') { p->pos++; continue; }
        if (p->pos < p->len && p->s[p->pos] == ']') { p->pos++; return arr; }
        j_free(arr);
        return NULL;
    }
}

static JVal *jp_parse_object(JParser *p) {
    p->pos++; /* '{' */
    JVal *obj = j_obj();
    if (!obj) return NULL;
    jp_skip_ws(p);
    if (p->pos < p->len && p->s[p->pos] == '}') { p->pos++; return obj; }
    while (true) {
        jp_skip_ws(p);
        Buf kbuf;
        buf_init(&kbuf);
        if (!jp_parse_string_raw(p, &kbuf)) { buf_free(&kbuf); j_free(obj); return NULL; }
        jp_skip_ws(p);
        if (p->pos >= p->len || p->s[p->pos] != ':') { buf_free(&kbuf); j_free(obj); return NULL; }
        p->pos++;
        jp_skip_ws(p);
        JVal *val = jp_parse_value(p);
        if (!val || !j_obj_set(obj, kbuf.data ? kbuf.data : "", val)) {
            buf_free(&kbuf);
            j_free(val);
            j_free(obj);
            return NULL;
        }
        buf_free(&kbuf);
        jp_skip_ws(p);
        if (p->pos < p->len && p->s[p->pos] == ',') { p->pos++; continue; }
        if (p->pos < p->len && p->s[p->pos] == '}') { p->pos++; return obj; }
        j_free(obj);
        return NULL;
    }
}

static JVal *jp_parse_value(JParser *p) {
    if (p->depth > 128) return NULL;
    jp_skip_ws(p);
    if (p->pos >= p->len) return NULL;
    char c = p->s[p->pos];
    if (c == '"') {
        Buf sb;
        buf_init(&sb);
        if (!jp_parse_string_raw(p, &sb)) { buf_free(&sb); return NULL; }
        JVal *v = j_strn(sb.data ? sb.data : "", sb.len);
        buf_free(&sb);
        return v;
    }
    if (c == '{') {
        p->depth++;
        JVal *v = jp_parse_object(p);
        p->depth--;
        return v;
    }
    if (c == '[') {
        p->depth++;
        JVal *v = jp_parse_array(p);
        p->depth--;
        return v;
    }
    if (c == 't' && p->pos + 4 <= p->len && memcmp(p->s + p->pos, "true", 4) == 0) {
        p->pos += 4;
        return j_bool(true);
    }
    if (c == 'f' && p->pos + 5 <= p->len && memcmp(p->s + p->pos, "false", 5) == 0) {
        p->pos += 5;
        return j_bool(false);
    }
    if (c == 'n' && p->pos + 4 <= p->len && memcmp(p->s + p->pos, "null", 4) == 0) {
        p->pos += 4;
        return j_null();
    }
    if (c == '-' || (c >= '0' && c <= '9')) return jp_parse_number(p);
    return NULL;
}

static inline JVal *j_parse(const char *s, size_t len) {
    if (!s) return NULL;
    JParser p = { s, len, 0, 0 };
    JVal *v = jp_parse_value(&p);
    if (!v) return NULL;
    jp_skip_ws(&p);
    if (p.pos != p.len) { j_free(v); return NULL; }
    return v;
}

/* ---- JSON Serializer (sorted keys, unescaped '/', optional DEL/C1 escaping) ---- */

static int jmember_cmp(const void *a, const void *b) {
    const JMember *ma = *(const JMember *const *)a;
    const JMember *mb = *(const JMember *const *)b;
    return strcmp(ma->key, mb->key);
}

static void j_write_str(Buf *b, const char *s, size_t len, bool escape_c1) {
    buf_putc(b, '"');
    size_t i = 0;
    while (i < len) {
        unsigned char c = (unsigned char)s[i];
        switch (c) {
        case '"':  buf_putn(b, "\\\"", 2); i++; break;
        case '\\': buf_putn(b, "\\\\", 2); i++; break;
        case '\b': buf_putn(b, "\\b", 2); i++; break;
        case '\f': buf_putn(b, "\\f", 2); i++; break;
        case '\n': buf_putn(b, "\\n", 2); i++; break;
        case '\r': buf_putn(b, "\\r", 2); i++; break;
        case '\t': buf_putn(b, "\\t", 2); i++; break;
        default:
            if (c < 0x20 || (escape_c1 && c == 0x7F)) {
                char esc[8];
                snprintf(esc, sizeof(esc), "\\u%04x", c);
                buf_putn(b, esc, 6);
                i++;
            } else if (escape_c1 && c == 0xC2 && i + 1 < len) {
                unsigned char c2 = (unsigned char)s[i + 1];
                if (c2 >= 0x80 && c2 <= 0x9F) {
                    char esc[8];
                    snprintf(esc, sizeof(esc), "\\u%04x", (unsigned)c2);
                    buf_putn(b, esc, 6);
                    i += 2;
                } else {
                    buf_putc(b, (char)c);
                    i++;
                }
            } else {
                buf_putc(b, (char)c);
                i++;
            }
            break;
        }
    }
    buf_putc(b, '"');
}

static void j_write_val(Buf *b, const JVal *v, bool sorted, bool escape_c1) {
    if (!v) { buf_putn(b, "null", 4); return; }
    switch (v->type) {
    case J_NULL:
        buf_putn(b, "null", 4);
        break;
    case J_BOOL:
        if (v->u.b) buf_putn(b, "true", 4);
        else buf_putn(b, "false", 5);
        break;
    case J_INT: {
        char tmp[32];
        int n = snprintf(tmp, sizeof(tmp), "%lld", (long long)v->u.i);
        if (n > 0) buf_putn(b, tmp, (size_t)n);
        break;
    }
    case J_DOUBLE: {
        char tmp[64];
        double d = v->u.d;
        if (d == 0.0) d = 0.0; /* avoid -0 */
        int n = snprintf(tmp, sizeof(tmp), "%.15g", d);
        if (n > 0) buf_putn(b, tmp, (size_t)n);
        break;
    }
    case J_STRING:
        j_write_str(b, v->u.str.s, v->u.str.len, escape_c1);
        break;
    case J_ARRAY:
        buf_putc(b, '[');
        for (size_t i = 0; i < v->u.arr.len; i++) {
            if (i > 0) buf_putc(b, ',');
            j_write_val(b, v->u.arr.items[i], sorted, escape_c1);
        }
        buf_putc(b, ']');
        break;
    case J_OBJECT: {
        buf_putc(b, '{');
        size_t n = v->u.obj.len;
        if (n > 0) {
            if (sorted && n > 1) {
                const JMember *stack_ptrs[64];
                const JMember **ptrs = n <= 64 ? stack_ptrs : (const JMember **)malloc(n * sizeof(JMember *));
                for (size_t i = 0; i < n; i++) ptrs[i] = &v->u.obj.items[i];
                qsort(ptrs, n, sizeof(JMember *), jmember_cmp);
                for (size_t i = 0; i < n; i++) {
                    if (i > 0) buf_putc(b, ',');
                    j_write_str(b, ptrs[i]->key, strlen(ptrs[i]->key), escape_c1);
                    buf_putc(b, ':');
                    j_write_val(b, ptrs[i]->val, sorted, escape_c1);
                }
                if (ptrs != stack_ptrs) free(ptrs);
            } else {
                for (size_t i = 0; i < n; i++) {
                    if (i > 0) buf_putc(b, ',');
                    j_write_str(b, v->u.obj.items[i].key, strlen(v->u.obj.items[i].key), escape_c1);
                    buf_putc(b, ':');
                    j_write_val(b, v->u.obj.items[i].val, sorted, escape_c1);
                }
            }
        }
        buf_putc(b, '}');
        break;
    }
    }
}

/* ---- Base64 decoder ---- */

static uint8_t *base64_decode(const char *src, size_t len, size_t *out_len) {
    static const int8_t T[256] = {
        -1,-1,-1,-1,-1,-1,-1,-1,-1,-1,-1,-1,-1,-1,-1,-1,
        -1,-1,-1,-1,-1,-1,-1,-1,-1,-1,-1,-1,-1,-1,-1,-1,
        -1,-1,-1,-1,-1,-1,-1,-1,-1,-1,-1,62,-1,-1,-1,63,
        52,53,54,55,56,57,58,59,60,61,-1,-1,-1,-2,-1,-1,
        -1, 0, 1, 2, 3, 4, 5, 6, 7, 8, 9,10,11,12,13,14,
        15,16,17,18,19,20,21,22,23,24,25,-1,-1,-1,-1,-1,
        -1,26,27,28,29,30,31,32,33,34,35,36,37,38,39,40,
        41,42,43,44,45,46,47,48,49,50,51,-1,-1,-1,-1,-1,
        -1,-1,-1,-1,-1,-1,-1,-1,-1,-1,-1,-1,-1,-1,-1,-1,
        -1,-1,-1,-1,-1,-1,-1,-1,-1,-1,-1,-1,-1,-1,-1,-1,
        -1,-1,-1,-1,-1,-1,-1,-1,-1,-1,-1,-1,-1,-1,-1,-1,
        -1,-1,-1,-1,-1,-1,-1,-1,-1,-1,-1,-1,-1,-1,-1,-1,
        -1,-1,-1,-1,-1,-1,-1,-1,-1,-1,-1,-1,-1,-1,-1,-1,
        -1,-1,-1,-1,-1,-1,-1,-1,-1,-1,-1,-1,-1,-1,-1,-1,
        -1,-1,-1,-1,-1,-1,-1,-1,-1,-1,-1,-1,-1,-1,-1,-1,
        -1,-1,-1,-1,-1,-1,-1,-1,-1,-1,-1,-1,-1,-1,-1,-1
    };
    uint8_t *out = (uint8_t *)malloc((len / 4) * 3 + 4);
    if (!out) return NULL;
    size_t o = 0;
    uint32_t acc = 0;
    int bits = 0;
    for (size_t i = 0; i < len; i++) {
        unsigned char c = (unsigned char)src[i];
        if (c == '\r' || c == '\n' || c == ' ' || c == '\t') continue;
        if (c == '=') break;
        int8_t v = T[c];
        if (v < 0) { free(out); return NULL; }
        acc = (acc << 6) | (uint32_t)v;
        bits += 6;
        if (bits >= 8) {
            bits -= 8;
            out[o++] = (uint8_t)((acc >> bits) & 0xFF);
        }
    }
    *out_len = o;
    return out;
}

#endif
