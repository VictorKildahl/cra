#include <arpa/inet.h>
#include <ctype.h>
#include <errno.h>
#include <fcntl.h>
#include <limits.h>
#include <mach-o/dyld.h>
#include <math.h>
#include <stdbool.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/socket.h>
#include <sys/stat.h>
#include <sys/time.h>
#include <sys/types.h>
#include <sys/un.h>
#include <time.h>
#include <unistd.h>

#include "json.h"
#include "tools.h"

#define MCP_MESSAGE_LIMIT 1048576
#define MCP_PROTOCOL_VERSION "2025-11-25"
#define MCP_CLIENT_NAME "Cra CLI"
#define DEFAULT_TIMEOUT_SEC 630.0
#define APPROVAL_WAIT_SEC 90.0

typedef enum {
    EXIT_OK = 0,
    EXIT_FAILED = 1,
    EXIT_USAGE = 2,
    EXIT_UNREACHABLE = 3
} ExitCode;

typedef enum {
    CMD_HELP,
    CMD_USAGE,
    CMD_TOOLS,
    CMD_CALL,
    CMD_SESSIONS,
    CMD_CLOSE,
    CMD_KEEPALIVE,
    CMD_VERSION,
    CMD_DELEGATE /* install, skill, schema, doctor */
} CmdKind;

typedef struct {
    const char *name;
    const char *alias1;
    const char *alias2;
    const char *usage;
    const char *desc;
} Subcmd;

static const Subcmd kSubcommands[] = {
    {"help", "-h", "--help", "Usage: cra help [tool]", "Show general help, a subcommand's usage, or one tool's arguments."},
    {"tools", NULL, NULL, "Usage: cra tools", "List every tool the running Cra offers."},
    {"schema", NULL, NULL, "Usage: cra [--json] schema <tool>", "Print one tool's full JSON schema (descriptions, choices and limits)."},
    {"doctor", NULL, NULL, "Usage: cra [--json] doctor --mcp", "Passive local MCP preflight without connecting or opening Cra."},
    {"sessions", NULL, NULL, "Usage: cra sessions", "List kept or active sessions for this agent."},
    {"close", NULL, NULL, "Usage: cra close [session]", "End an idle kept session for this agent."},
    {"keepalive", NULL, NULL, "Usage: cra keepalive [session] <seconds>", "Extend keepalive TTL for a session (max 1800 seconds)."},
    {"skill", NULL, NULL, "Usage: cra skill", "Print how an agent uses cra, as a SKILL.md skill."},
    {"install", NULL, NULL, "Usage: cra install", "Install cra on your PATH (~/.local/bin) and its skill where agents look."},
};
static const size_t kSubcmdCount = sizeof(kSubcommands) / sizeof(kSubcommands[0]);

static const char *kHelpText =
    "Usage: cra [options] <tool> [name=value ...]\n"
    "       cra <tool> '{\"name\": \"value\"}'\n"
    "       cra <tool> -               the arguments as one JSON object on stdin\n"
    "       cra tools          every tool the running Cra offers\n"
    "       cra help <tool>    one tool's arguments\n"
    "       cra schema <tool>  one tool's full JSON schema: each argument's description, choices and limits\n"
    "       cra doctor --mcp   passive local MCP preflight without connecting or opening Cra\n"
    "       cra sessions       list kept or active sessions for this agent\n"
    "       cra keepalive [name] <s>  extend keepalive TTL for a session (max 1800)\n"
    "       cra close [name]   end an idle kept session for this agent\n"
    "       cra skill          how an agent uses cra, as a skill\n"
    "       cra install        cra on your PATH (~/.local/bin) and its skill where agents find it\n"
    "\n"
    "cra is Cra --cli (/Applications/Cra.app/Contents/MacOS/Cra --cli) until Settings \xE2\x96\xB8 AI \xE2\x96\xB8 Agents \xE2\x96\xB8 Command line installs it.\n"
    "It uses the running Cra, with Settings \xE2\x96\xB8 AI \xE2\x96\xB8 Agents \xE2\x96\xB8 Allow local agents to control Cra on.\n"
    "Numbers, true/false, JSON arrays (or comma-separated lists) and JSON objects are read by the tool's argument types.\n"
    "Example: cra tab_open url=https://example.com\n"
    "         cra page_read tabId=<id from tab_open>\n"
    "Commands one after another share a session for 30 seconds: the windowless pages, split panes and console logs\n"
    "they started stay. --session NAME (or CRA_SESSION) keeps independent work apart.\n"
    "Options: --json          one JSON object: {\"ok\": true, \"result\", \"images\"} or {\"ok\": false, \"code\", \"error\"}\n"
    "         --session NAME  a session of its own (or CRA_SESSION)\n"
    "         --keep S        keep session alive S seconds after command exits (default 30, max 1800; or CRA_SESSION_KEEP)\n"
    "         --timeout S     seconds to wait for Cra's answer (default 630)\n"
    "         --no-wait       fail at once while Cra asks the user to allow cra (it waits up to 90 s)\n"
    "         --version       this Cra's version\n"
    "         -h, --help      this help, or one tool's arguments (-h <tool>)\n"
    "Exit status: 0 done, 1 the tool failed or Cra refused, 2 a mistake in the command, 3 Cra isn't reachable.";

static const char *kUnreachableMsg =
    "Cra isn't reachable and couldn't be opened. Open Cra and check Settings \xE2\x96\xB8 AI \xE2\x96\xB8 Agents \xE2\x96\xB8 Allow local agents to control Cra.";

/* ---- I/O helpers ---- */

static bool write_all(int fd, const void *data, size_t len) {
    const uint8_t *p = (const uint8_t *)data;
    size_t off = 0;
    while (off < len) {
        ssize_t n = write(fd, p + off, len - off);
        if (n < 0) {
            if (errno == EINTR) continue;
            return false;
        }
        if (n == 0) return false;
        off += (size_t)n;
    }
    return true;
}

static double monotonic_now(void) {
    struct timespec ts;
    clock_gettime(CLOCK_MONOTONIC, &ts);
    return (double)ts.tv_sec + (double)ts.tv_nsec * 1e-9;
}

static void format_timeout(double seconds, char *out, size_t cap) {
    double rounded = round(seconds);
    if (fabs(seconds - rounded) < 1e-6) {
        snprintf(out, cap, "%lld", (long long)rounded);
        return;
    }
    snprintf(out, cap, "%.3f", seconds);
    size_t n = strlen(out);
    while (n > 0 && out[n - 1] == '0') out[--n] = '\0';
    if (n > 0 && out[n - 1] == '.') out[--n] = '\0';
}

/* Escape C0 (except \n and \t), DEL (0x7F), and C1 (U+0080..U+009F) as \u00xx. */
static void append_printable(Buf *out, const char *s, size_t len) {
    size_t i = 0;
    while (i < len) {
        unsigned char c = (unsigned char)s[i];
        if ((c < 0x20 && c != '\n' && c != '\t') || c == 0x7F) {
            char esc[8];
            snprintf(esc, sizeof(esc), "\\u%04x", c);
            buf_putn(out, esc, 6);
            i++;
        } else if (c == 0xC2 && i + 1 < len) {
            unsigned char c2 = (unsigned char)s[i + 1];
            if (c2 >= 0x80 && c2 <= 0x9F) {
                char esc[8];
                snprintf(esc, sizeof(esc), "\\u%04x", (unsigned)c2);
                buf_putn(out, esc, 6);
                i += 2;
            } else {
                buf_putc(out, (char)c);
                i++;
            }
        } else {
            buf_putc(out, (char)c);
            i++;
        }
    }
}

typedef struct {
    bool is_file;
    char *text;
    size_t len;
} PrintedPiece;

static void finish_and_exit(const PrintedPiece *pieces, size_t count, ExitCode status, bool json, const JVal *structured) {
    Buf out;
    buf_init(&out);
    if (json) {
        JVal *root = j_obj();
        j_obj_set(root, "ok", j_bool(status == EXIT_OK));
        Buf joined;
        buf_init(&joined);
        size_t text_count = 0;
        JVal *files = NULL;
        for (size_t i = 0; i < count; i++) {
            if (pieces[i].is_file) {
                if (!files) files = j_arr();
                j_arr_push(files, j_strn(pieces[i].text, pieces[i].len));
            } else {
                if (text_count > 0) buf_putc(&joined, '\n');
                buf_putn(&joined, pieces[i].text, pieces[i].len);
                text_count++;
            }
        }
        const char *jtxt = joined.data ? joined.data : "";
        if (status == EXIT_OK) {
            JVal *parsed = (text_count == 1) ? j_parse(jtxt, joined.len) : NULL;
            j_obj_set(root, "result", parsed ? parsed : j_strn(jtxt, joined.len));
        } else {
            const char *code = (status == EXIT_USAGE) ? "usage"
                             : (status == EXIT_UNREACHABLE) ? "unreachable"
                             : "failed";
            j_obj_set(root, "code", j_str(code));
            j_obj_set(root, "error", j_strn(jtxt, joined.len));
        }
        if (files) j_obj_set(root, "images", files);
        if (structured && structured->type == J_OBJECT && structured->u.obj.len > 0) {
            /* Serialize structured directly without reparsing by inserting a borrowed/cloned node */
            Buf sb;
            buf_init(&sb);
            j_write_val(&sb, structured, true, false);
            JVal *cloned = j_parse(sb.data ? sb.data : "{}", sb.len);
            buf_free(&sb);
            if (cloned) j_obj_set(root, "structuredContent", cloned);
        }
        j_write_val(&out, root, true, true);
        j_free(root);
        buf_free(&joined);
    } else {
        Buf joined;
        buf_init(&joined);
        for (size_t i = 0; i < count; i++) {
            if (i > 0) buf_putc(&joined, '\n');
            if (pieces[i].is_file) {
                buf_puts(&joined, "Image saved to ");
                buf_putn(&joined, pieces[i].text, pieces[i].len);
            } else {
                buf_putn(&joined, pieces[i].text, pieces[i].len);
            }
        }
        if (joined.data) append_printable(&out, joined.data, joined.len);
        buf_free(&joined);
    }
    buf_putc(&out, '\n');
    int fd = (status == EXIT_OK || json) ? STDOUT_FILENO : STDERR_FILENO;
    (void)write_all(fd, out.data, out.len);
    buf_free(&out);
    _exit((int)status);
}

static void finish_msg(const char *msg, ExitCode status, bool json) {
    PrintedPiece p = { false, (char *)msg, strlen(msg) };
    finish_and_exit(&p, 1, status, json, NULL);
}

/* ---- Bundle / Path Helpers ---- */

static bool get_exe_dir(char *dir_out, size_t cap) {
    char raw[PATH_MAX * 2];
    uint32_t sz = (uint32_t)sizeof(raw);
    if (_NSGetExecutablePath(raw, &sz) != 0) return false;
    char resolved[PATH_MAX];
    const char *p = realpath(raw, resolved) ? resolved : raw;
    const char *slash = strrchr(p, '/');
    if (!slash) return false;
    size_t dlen = (size_t)(slash - p);
    if (dlen >= cap) return false;
    memcpy(dir_out, p, dlen);
    dir_out[dlen] = '\0';
    return true;
}

static bool extract_plist_string(const char *plist, const char *key, char *out, size_t cap) {
    char needle[128];
    snprintf(needle, sizeof(needle), "<key>%s</key>", key);
    const char *p = strstr(plist, needle);
    if (!p) return false;
    p += strlen(needle);
    const char *s = strstr(p, "<string>");
    if (!s) return false;
    s += 8;
    const char *e = strstr(s, "</string>");
    if (!e) return false;
    size_t n = (size_t)(e - s);
    if (n >= cap) n = cap - 1;
    memcpy(out, s, n);
    out[n] = '\0';
    return true;
}

typedef struct {
    char exe_dir[PATH_MAX];
    char sibling_cra[PATH_MAX];
    bool has_sibling_cra;
    char bundle_id[128];
    char version[64];
    bool is_dev;
} AppBundleInfo;

static void load_bundle_info(AppBundleInfo *info) {
    memset(info, 0, sizeof(*info));
    strcpy(info->version, "unknown");
    if (!get_exe_dir(info->exe_dir, sizeof(info->exe_dir))) return;
    snprintf(info->sibling_cra, sizeof(info->sibling_cra), "%s/Cra", info->exe_dir);
    struct stat st;
    info->has_sibling_cra = (stat(info->sibling_cra, &st) == 0 && S_ISREG(st.st_mode) && access(info->sibling_cra, X_OK) == 0);

    char plist_path[PATH_MAX];
    snprintf(plist_path, sizeof(plist_path), "%s/../Info.plist", info->exe_dir);
    int fd = open(plist_path, O_RDONLY | O_CLOEXEC);
    if (fd < 0) return;
    char buf[16384];
    ssize_t n = read(fd, buf, sizeof(buf) - 1);
    close(fd);
    if (n <= 0) return;
    buf[n] = '\0';
    (void)extract_plist_string(buf, "CFBundleShortVersionString", info->version, sizeof(info->version));
    if (extract_plist_string(buf, "CFBundleIdentifier", info->bundle_id, sizeof(info->bundle_id))) {
        size_t bl = strlen(info->bundle_id);
        if (bl >= 4 && strcmp(info->bundle_id + bl - 4, ".dev") == 0) info->is_dev = true;
    }
}

static bool resolve_default_socket(const AppBundleInfo *info, char *out, size_t cap) {
    const char *data_dir = getenv("CRA_DATA_DIR");
    if (data_dir && data_dir[0] != '\0') {
        size_t len = strlen(data_dir);
        while (len > 1 && data_dir[len - 1] == '/') len--;
        snprintf(out, cap, "%.*s/mcp.sock", (int)len, data_dir);
        return true;
    }
    const char *home = getenv("HOME");
    if (!home || !home[0]) return false;
    const char *folder = info->is_dev ? "CraDev" : "Cra";
    snprintf(out, cap, "%s/Library/Application Support/%s/mcp.sock", home, folder);
    return true;
}

static void exec_sibling_cra(const AppBundleInfo *info, int argc, char **argv) {
    if (!info->has_sibling_cra) return;
    char **nargv = (char **)malloc(((size_t)argc + 2) * sizeof(char *));
    if (!nargv) return;
    nargv[0] = (char *)info->sibling_cra;
    nargv[1] = (char *)"--cli";
    for (int i = 1; i < argc; i++) nargv[i + 1] = argv[i];
    nargv[argc + 1] = NULL;
    execv(info->sibling_cra, nargv);
    free(nargv);
}

/* ---- Lookup, Levenshtein & Validation ---- */

static const Subcmd *find_subcmd(const char *w) {
    for (size_t i = 0; i < kSubcmdCount; i++) {
        if (strcmp(w, kSubcommands[i].name) == 0) return &kSubcommands[i];
        if (kSubcommands[i].alias1 && strcmp(w, kSubcommands[i].alias1) == 0) return &kSubcommands[i];
        if (kSubcommands[i].alias2 && strcmp(w, kSubcommands[i].alias2) == 0) return &kSubcommands[i];
    }
    return NULL;
}

static const ToolSpec *find_tool(const char *name) {
    for (size_t i = 0; i < kToolCount; i++) {
        if (strcmp(kTools[i].name, name) == 0) return &kTools[i];
    }
    return NULL;
}

static const ToolProp *find_prop(const ToolSpec *tool, const char *key) {
    for (size_t i = 0; i < tool->prop_count; i++) {
        if (strcmp(tool->props[i].name, key) == 0) return &tool->props[i];
    }
    return NULL;
}

static bool is_valid_session_name(const char *s) {
    if (!s || !s[0]) return false;
    size_t len = strlen(s);
    if (len > 64) return false;
    unsigned char c0 = (unsigned char)s[0];
    if (!((c0 >= 'a' && c0 <= 'z') || (c0 >= 'A' && c0 <= 'Z') || (c0 >= '0' && c0 <= '9'))) return false;
    for (size_t i = 1; i < len; i++) {
        unsigned char c = (unsigned char)s[i];
        if (!((c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z') || (c >= '0' && c <= '9') || c == '.' || c == '_' || c == '-')) {
            return false;
        }
    }
    return true;
}

static int levenshtein_ci(const char *a, const char *b) {
    size_t la = strlen(a), lb = strlen(b);
    if (la > 128 || lb > 128) return 999;
    int prev[130], curr[130];
    for (size_t j = 0; j <= lb; j++) prev[j] = (int)j;
    for (size_t i = 0; i < la; i++) {
        curr[0] = (int)(i + 1);
        int ca = tolower((unsigned char)a[i]);
        for (size_t j = 0; j < lb; j++) {
            int cb = tolower((unsigned char)b[j]);
            int cost = (ca == cb) ? 0 : 1;
            int del = prev[j + 1] + 1;
            int ins = curr[j] + 1;
            int sub = prev[j] + cost;
            int m = del < ins ? del : ins;
            curr[j + 1] = m < sub ? m : sub;
        }
        memcpy(prev, curr, (lb + 1) * sizeof(int));
    }
    return prev[lb];
}

static const char *nearest_name(const char *word, const char **names, size_t count) {
    size_t wlen = strlen(word);
    int limit = (int)(wlen / 3);
    if (limit < 2) limit = 2;
    const char *best = NULL;
    int best_d = INT_MAX;
    for (size_t i = 0; i < count; i++) {
        int d = levenshtein_ci(word, names[i]);
        if (d < best_d || (d == best_d && best && strcmp(names[i], best) < 0)) {
            best_d = d;
            best = names[i];
        }
    }
    if (!best || strcmp(best, word) == 0 || best_d > limit) return NULL;
    return best;
}

static const char *type_name(ArgType t) {
    switch (t) {
    case ARG_INTEGER: return "integer";
    case ARG_NUMBER:  return "number";
    case ARG_BOOLEAN: return "boolean";
    case ARG_ARRAY:   return "array";
    case ARG_OBJECT:  return "object";
    default:          return "string";
    }
}

static const char *type_article(ArgType t, bool is_json) {
    switch (t) {
    case ARG_INTEGER: return "a whole number";
    case ARG_NUMBER:  return "a number";
    case ARG_BOOLEAN: return "true or false";
    case ARG_ARRAY:   return is_json ? "a JSON array" : "a JSON array or a comma-separated list";
    case ARG_OBJECT:  return "a JSON object";
    default:          return "text";
    }
}

static void build_tool_usage(Buf *out, const char *name) {
    const Subcmd *sub = find_subcmd(name);
    if (sub) {
        buf_puts(out, sub->usage);
        buf_puts(out, "\n  ");
        buf_puts(out, sub->desc);
        return;
    }
    const ToolSpec *t = find_tool(name);
    if (!t) return;
    buf_puts(out, "cra ");
    buf_puts(out, t->name);
    buf_puts(out, "\n  ");
    buf_puts(out, t->description);
    if (t->prop_count > 0) {
        buf_putc(out, '\n');
        for (size_t i = 0; i < t->prop_count; i++) {
            const ToolProp *p = &t->props[i];
            buf_puts(out, "\n  ");
            buf_puts(out, p->name);
            buf_puts(out, "=<");
            buf_puts(out, type_name(p->type));
            if (p->choices) {
                buf_puts(out, ": ");
                buf_puts(out, p->choices);
            }
            buf_putc(out, '>');
            if (p->required) buf_puts(out, " (required)");
        }
    }
}

static void finish_unknown_tool(const char *name, bool json) {
    const char *all[128];
    size_t n = 0;
    for (size_t i = 0; i < kToolCount && n < 128; i++) all[n++] = kTools[i].name;
    for (size_t i = 0; i < kSubcmdCount && n < 128; i++) all[n++] = kSubcommands[i].name;
    const char *guess = nearest_name(name, all, n);
    Buf msg;
    buf_init(&msg);
    buf_puts(&msg, "Cra has no tool ");
    buf_puts(&msg, name);
    buf_putc(&msg, '.');
    if (guess) {
        buf_puts(&msg, " Did you mean ");
        buf_puts(&msg, guess);
        buf_putc(&msg, '?');
    }
    buf_puts(&msg, " `cra tools` lists them.");
    finish_msg(msg.data, EXIT_USAGE, json);
}

static bool parse_double_strict(const char *s, double *out) {
    if (!s || !s[0]) return false;
    /* Reject leading/trailing whitespace as Swift Double(value) does */
    if (isspace((unsigned char)s[0])) return false;
    errno = 0;
    char *end = NULL;
    double v = strtod(s, &end);
    if (end == s || *end != '\0' || !isfinite(v)) return false;
    *out = v;
    return true;
}

static bool parse_int_strict(const char *s, int64_t *out) {
    if (!s || !s[0] || isspace((unsigned char)s[0])) return false;
    errno = 0;
    char *end = NULL;
    long long v = strtoll(s, &end, 10);
    if (errno != 0 || end == s || *end != '\0') return false;
    *out = (int64_t)v;
    return true;
}

static bool matches_json_type(const JVal *v, ArgType t) {
    if (!v) return false;
    switch (t) {
    case ARG_BOOLEAN: return v->type == J_BOOL;
    case ARG_INTEGER:
        if (v->type == J_INT) return true;
        if (v->type == J_DOUBLE) {
            double d = v->u.d;
            return isfinite(d) && trunc(d) == d && d >= (double)INT64_MIN && d < 9223372036854775808.0;
        }
        return false;
    case ARG_NUMBER:
        if (v->type == J_INT) return true;
        if (v->type == J_DOUBLE) return isfinite(v->u.d);
        return false;
    case ARG_ARRAY:  return v->type == J_ARRAY;
    case ARG_OBJECT: return v->type == J_OBJECT;
    default:         return v->type == J_STRING;
    }
}

static JVal *parse_typed_word(const char *val, ArgType t) {
    switch (t) {
    case ARG_INTEGER: {
        int64_t iv;
        return parse_int_strict(val, &iv) ? j_int(iv) : NULL;
    }
    case ARG_NUMBER: {
        double dv;
        return parse_double_strict(val, &dv) ? j_double(dv) : NULL;
    }
    case ARG_BOOLEAN: {
        if (strcasecmp(val, "true") == 0 || strcasecmp(val, "yes") == 0 || strcmp(val, "1") == 0) return j_bool(true);
        if (strcasecmp(val, "false") == 0 || strcasecmp(val, "no") == 0 || strcmp(val, "0") == 0) return j_bool(false);
        return NULL;
    }
    case ARG_ARRAY: {
        JVal *parsed = j_parse(val, strlen(val));
        if (parsed && parsed->type == J_ARRAY) return parsed;
        j_free(parsed);
        if (!val[0]) return NULL;
        JVal *arr = j_arr();
        const char *p = val;
        while (*p) {
            const char *comma = strchr(p, ',');
            if (!comma) {
                if (*p) j_arr_push(arr, j_str(p));
                break;
            }
            if (comma > p) j_arr_push(arr, j_strn(p, (size_t)(comma - p)));
            p = comma + 1;
        }
        return arr;
    }
    case ARG_OBJECT: {
        JVal *parsed = j_parse(val, strlen(val));
        if (parsed && parsed->type == J_OBJECT) return parsed;
        j_free(parsed);
        return NULL;
    }
    default:
        return j_str(val);
    }
}

static bool has_json_option_in(char **words, int count) {
    int i = 0;
    while (i < count && strncmp(words[i], "--", 2) == 0 && strcmp(words[i], "--help") != 0) {
        const char *w = words[i++];
        if (strcmp(w, "--json") == 0) return true;
        if ((strcmp(w, "--timeout") == 0 || strcmp(w, "--session") == 0 || strcmp(w, "--keep") == 0) && i < count) {
            i++;
        }
    }
    return false;
}

/* ---- Structured diagnostics (matching MCPCommandLine.structuredDiagnostics) ---- */

static void format_diag_val(Buf *out, const JVal *v) {
    if (!v) return;
    if (v->type == J_STRING) {
        buf_putn(out, v->u.str.s, v->u.str.len);
    } else if (v->type == J_BOOL) {
        buf_puts(out, v->u.b ? "true" : "false");
    } else if (v->type == J_INT) {
        char tmp[32];
        snprintf(tmp, sizeof(tmp), "%lld", (long long)v->u.i);
        buf_puts(out, tmp);
    } else if (v->type == J_DOUBLE) {
        char tmp[64];
        snprintf(tmp, sizeof(tmp), "%.15g", v->u.d);
        buf_puts(out, tmp);
    } else {
        j_write_val(out, v, true, false);
    }
}

typedef struct {
    char **lines;
    size_t len;
    size_t cap;
} StrList;

static void strlist_push(StrList *l, char *s) {
    if (l->len == l->cap) {
        size_t nc = l->cap ? l->cap * 2 : 8;
        l->lines = (char **)realloc(l->lines, nc * sizeof(char *));
        l->cap = nc;
    }
    l->lines[l->len++] = s;
}

static void collect_structured_diag(const JVal *structured, int depth, bool include_input, StrList *out) {
    if (!structured || structured->type != J_OBJECT) return;
    const JVal *blocker = j_obj_get(structured, "blocker");
    if (blocker && blocker->type != J_NULL) {
        Buf b; buf_init(&b);
        buf_puts(&b, "blocker: ");
        format_diag_val(&b, blocker);
        strlist_push(out, b.data);
    }
    const JVal *wait = j_obj_get(structured, "wait");
    if (wait && wait->type == J_OBJECT) {
        const JVal *unmet = j_obj_get(wait, "unmet");
        if (unmet && unmet->type != J_NULL) {
            Buf b; buf_init(&b);
            buf_puts(&b, "wait.unmet: ");
            format_diag_val(&b, unmet);
            strlist_push(out, b.data);
        }
    }
    if (include_input) {
        const JVal *inp = j_obj_get(structured, "input");
        if (inp && inp->type != J_NULL) {
            Buf b; buf_init(&b);
            buf_puts(&b, "input: ");
            format_diag_val(&b, inp);
            strlist_push(out, b.data);
        }
    }
    if (depth < 2) {
        const JVal *steps = j_obj_get(structured, "steps");
        if (steps && steps->type == J_ARRAY) {
            for (size_t i = 0; i < steps->u.arr.len; i++) {
                const JVal *step = steps->u.arr.items[i];
                if (!step || step->type != J_OBJECT) continue;
                const JVal *st = j_obj_get(step, "status");
                const char *status = (st && st->type == J_STRING) ? st->u.str.s : "";
                const JVal *nested = j_obj_get(step, "structuredContent");
                if (nested && (nested->type != J_OBJECT || nested->u.obj.len == 0)) nested = NULL;
                bool notable = status[0] != '\0' && strcmp(status, "succeeded") != 0 && strcmp(status, "not_run") != 0;
                const JVal *numv = j_obj_get(step, "step");
                int64_t number = (numv && numv->type == J_INT) ? numv->u.i : (int64_t)(i + 1);
                const JVal *toolv = j_obj_get(step, "tool");
                const char *tool = (toolv && toolv->type == J_STRING) ? toolv->u.str.s : "step";

                Buf hdr; buf_init(&hdr);
                char numbuf[32];
                snprintf(numbuf, sizeof(numbuf), "%lld", (long long)number);
                buf_puts(&hdr, "step ");
                buf_puts(&hdr, numbuf);
                buf_puts(&hdr, " (");
                buf_puts(&hdr, tool);
                buf_putc(&hdr, ')');
                if (status[0]) { buf_putc(&hdr, ' '); buf_puts(&hdr, status); }

                if (notable) {
                    if (nested) {
                        StrList sub = {0};
                        collect_structured_diag(nested, depth + 1, true, &sub);
                        buf_puts(&hdr, ": ");
                        if (sub.len == 0) {
                            j_write_val(&hdr, nested, true, false);
                        } else {
                            for (size_t k = 0; k < sub.len; k++) {
                                if (k > 0) buf_puts(&hdr, "; ");
                                buf_puts(&hdr, sub.lines[k]);
                                free(sub.lines[k]);
                            }
                        }
                        free(sub.lines);
                    }
                    strlist_push(out, hdr.data);
                } else if (nested) {
                    StrList sub = {0};
                    collect_structured_diag(nested, depth + 1, false, &sub);
                    if (sub.len > 0) {
                        buf_puts(&hdr, ": ");
                        for (size_t k = 0; k < sub.len; k++) {
                            if (k > 0) buf_puts(&hdr, "; ");
                            buf_puts(&hdr, sub.lines[k]);
                            free(sub.lines[k]);
                        }
                        strlist_push(out, hdr.data);
                    } else {
                        buf_free(&hdr);
                    }
                    free(sub.lines);
                } else {
                    buf_free(&hdr);
                }
            }
        }
    }
}

/* ---- Socket Transport ---- */

typedef struct {
    char *buf;
    size_t len;
    size_t cap;
    size_t pos;
    int last_err;
} SockReader;

static void sr_init(SockReader *r) {
    r->cap = 8192;
    r->buf = (char *)malloc(r->cap);
    r->len = 0;
    r->pos = 0;
    r->last_err = 0;
}

static void sr_free(SockReader *r) {
    free(r->buf);
    r->buf = NULL;
}

/* Reads one newline-terminated line up to MCP_MESSAGE_LIMIT bytes. Caller frees *out. */
static bool sr_next_line(SockReader *r, int fd, char **out, size_t *out_len) {
    r->last_err = 0;
    while (true) {
        if (r->pos < r->len) {
            char *nl = (char *)memchr(r->buf + r->pos, '\n', r->len - r->pos);
            if (nl) {
                size_t line_len = (size_t)(nl - (r->buf + r->pos));
                if (line_len > MCP_MESSAGE_LIMIT) {
                    r->pos = (size_t)(nl - r->buf) + 1;
                    return false;
                }
                char *res = (char *)malloc(line_len + 1);
                if (!res) return false;
                memcpy(res, r->buf + r->pos, line_len);
                res[line_len] = '\0';
                r->pos = (size_t)(nl - r->buf) + 1;
                if (r->pos == r->len) { r->pos = 0; r->len = 0; }
                *out = res;
                *out_len = line_len;
                return true;
            }
            if (r->len - r->pos > MCP_MESSAGE_LIMIT) {
                return false;
            }
            if (r->pos > 0) {
                size_t rem = r->len - r->pos;
                memmove(r->buf, r->buf + r->pos, rem);
                r->len = rem;
                r->pos = 0;
            }
        }
        if (r->len + 4096 > r->cap) {
            size_t nc = r->cap * 2;
            if (nc > MCP_MESSAGE_LIMIT + 8192) nc = MCP_MESSAGE_LIMIT + 8192;
            if (r->len >= nc) return false;
            char *nb = (char *)realloc(r->buf, nc);
            if (!nb) return false;
            r->buf = nb;
            r->cap = nc;
        }
        ssize_t n = read(fd, r->buf + r->len, r->cap - r->len);
        if (n < 0) {
            if (errno == EINTR) continue;
            r->last_err = errno;
            return false;
        }
        if (n == 0) {
            r->last_err = 0;
            return false;
        }
        r->len += (size_t)n;
    }
}

static int connect_unix_socket(const char *path, int *out_errno) {
    struct sockaddr_un addr;
    memset(&addr, 0, sizeof(addr));
    size_t plen = strlen(path);
    if (plen + 1 > sizeof(addr.sun_path)) {
        *out_errno = ENAMETOOLONG;
        return -1;
    }
    addr.sun_family = AF_UNIX;
    addr.sun_len = (unsigned char)sizeof(addr);
    memcpy(addr.sun_path, path, plen + 1);

    int fd = socket(AF_UNIX, SOCK_STREAM, 0);
    if (fd < 0) { *out_errno = errno; return -1; }
    (void)fcntl(fd, F_SETFD, FD_CLOEXEC);
    int one = 1;
    setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &one, sizeof(one));

    if (connect(fd, (struct sockaddr *)&addr, sizeof(addr)) != 0) {
        *out_errno = errno;
        close(fd);
        return -1;
    }
    uid_t uid = 0;
    gid_t gid = 0;
    if (getpeereid(fd, &uid, &gid) != 0 || uid != getuid()) {
        *out_errno = EACCES;
        close(fd);
        return -1;
    }
    return fd;
}

static bool save_private_image(const uint8_t *data, size_t len, const char *ext, char *path_out, size_t cap) {
    const char *tmpdir = getenv("TMPDIR");
    if (!tmpdir || !tmpdir[0]) tmpdir = "/tmp";
    size_t tlen = strlen(tmpdir);
    while (tlen > 1 && tmpdir[tlen - 1] == '/') tlen--;
    for (int tries = 0; tries < 16; tries++) {
        uint32_t r = arc4random();
        snprintf(path_out, cap, "%.*s/cra-%08X.%s", (int)tlen, tmpdir, r, ext);
        int fd = open(path_out, O_WRONLY | O_CREAT | O_EXCL | O_CLOEXEC, 0600);
        if (fd >= 0) {
            bool ok = write_all(fd, data, len);
            close(fd);
            if (ok) return true;
            unlink(path_out);
            return false;
        }
        if (errno != EEXIST) return false;
    }
    return false;
}

/* ---- Main ---- */

int main(int argc, char **argv) {
    AppBundleInfo bundle;
    load_bundle_info(&bundle);

    /* Keep original args for fallback execv to sibling Cra --cli */
    int orig_argc = argc;
    char **orig_argv = argv;

    int idx = 1;
    const char *explicit_socket = NULL;
    if (idx < argc && strcmp(argv[idx], "--cli") == 0) idx++;
    if (idx + 1 < argc && strcmp(argv[idx], "--cli-at") == 0) {
        explicit_socket = argv[idx + 1];
        idx += 2;
    }

    /* Parse leading options (matching MCPCommandLine.invocation) */
    bool opt_json = false;
    bool opt_waits = true;
    bool opt_version = false;
    bool opt_non_version = false;
    double opt_timeout = DEFAULT_TIMEOUT_SEC;
    const char *env_sess = getenv("CRA_SESSION");
    const char *opt_session = (env_sess && env_sess[0]) ? env_sess : "";
    bool has_keep = false;
    double opt_keep = 0.0;
    char env_keep_err[256] = {0};

    const char *raw_keep = getenv("CRA_SESSION_KEEP");
    if (raw_keep && raw_keep[0]) {
        double kv = 0.0;
        if (parse_double_strict(raw_keep, &kv) && kv >= 0.0) {
            has_keep = true;
            opt_keep = kv;
        } else {
            snprintf(env_keep_err, sizeof(env_keep_err), "CRA_SESSION_KEEP must be non-negative seconds: %s", raw_keep);
        }
    }

    while (idx < argc && strncmp(argv[idx], "--", 2) == 0 && strcmp(argv[idx], "--help") != 0) {
        const char *w = argv[idx++];
        if (strcmp(w, "--json") == 0) { opt_json = true; continue; }
        if (strcmp(w, "--version") == 0) { opt_version = true; continue; }
        if (strcmp(w, "--no-wait") == 0) { opt_waits = false; opt_non_version = true; continue; }
        if (strcmp(w, "--timeout") == 0 || strncmp(w, "--timeout=", 10) == 0) {
            const char *val = (w[9] == '=') ? (w + 10) : (idx < argc ? argv[idx++] : NULL);
            double sec = 0.0;
            if (!val || !parse_double_strict(val, &sec) || sec <= 0.0 || sec > 3600.0) {
                char msg[256];
                snprintf(msg, sizeof(msg), "--timeout is seconds, more than 0 and up to 3600: %s", val ? val : "");
                finish_msg(msg, EXIT_USAGE, opt_json || has_json_option_in(argv + idx, argc - idx));
            }
            opt_timeout = sec;
            opt_non_version = true;
            continue;
        }
        if (strcmp(w, "--session") == 0 || strncmp(w, "--session=", 10) == 0) {
            const char *val = (w[9] == '=') ? (w + 10) : (idx < argc ? argv[idx++] : NULL);
            if (!val || !val[0]) {
                finish_msg("--session needs a name: cra --session research <tool> ...",
                           EXIT_USAGE, opt_json || has_json_option_in(argv + idx, argc - idx));
            }
            opt_session = val;
            opt_non_version = true;
            continue;
        }
        if (strcmp(w, "--keep") == 0 || strncmp(w, "--keep=", 7) == 0) {
            const char *val = (w[6] == '=') ? (w + 7) : (idx < argc ? argv[idx++] : NULL);
            double sec = 0.0;
            if (!val || !parse_double_strict(val, &sec) || sec < 0.0) {
                char msg[256];
                snprintf(msg, sizeof(msg), "--keep must be non-negative seconds: %s", val ? val : "");
                finish_msg(msg, EXIT_USAGE, opt_json || has_json_option_in(argv + idx, argc - idx));
            }
            has_keep = true;
            opt_keep = sec;
            opt_non_version = true;
            continue;
        }
        char msg[256];
        snprintf(msg, sizeof(msg), "cra has no option %s. Options go before the tool: --json, --session NAME, --keep S, --timeout S, --no-wait, --version.", w);
        finish_msg(msg, EXIT_USAGE, opt_json || has_json_option_in(argv + idx, argc - idx));
    }

    if (opt_version) {
        if (idx < argc || opt_non_version) {
            finish_msg("Usage: cra [--json] --version", EXIT_USAGE, opt_json);
        }
        char ver_line[128];
        snprintf(ver_line, sizeof(ver_line), "%s %s", bundle.is_dev ? "cra-dev" : "cra", bundle.version);
        finish_msg(ver_line, EXIT_OK, opt_json);
    }

    if (!has_keep && env_keep_err[0]) {
        finish_msg(env_keep_err, EXIT_USAGE, opt_json);
    }
    if (opt_session[0] && !is_valid_session_name(opt_session)) {
        char msg[256];
        snprintf(msg, sizeof(msg), "A session name is letters, digits, '.', '_' and '-', up to 64, starting with a letter or digit: %s", opt_session);
        finish_msg(msg, EXIT_USAGE, opt_json);
    }

    int rem_argc = argc - idx;
    char **rem_argv = argv + idx;

    if (rem_argc == 0) {
        finish_msg(kHelpText, EXIT_OK, opt_json);
    }

    const char *first = rem_argv[0];
    CmdKind cmd = CMD_CALL;
    const char *target_session = NULL;
    double keepalive_sec = 0.0;
    const char *tool_name = NULL;
    JVal *call_args = NULL;

    const Subcmd *sub = find_subcmd(first);
    if (sub) {
        if (strcmp(sub->name, "help") == 0) {
            if (rem_argc == 1) finish_msg(kHelpText, EXIT_OK, opt_json);
            if (rem_argc != 2) finish_msg(sub->usage, EXIT_USAGE, opt_json);
            const char *tgt = rem_argv[1];
            if (!find_subcmd(tgt) && !find_tool(tgt)) finish_unknown_tool(tgt, opt_json);
            Buf ub; buf_init(&ub);
            build_tool_usage(&ub, tgt);
            finish_msg(ub.data ? ub.data : "", EXIT_OK, opt_json);
        } else if (strcmp(sub->name, "tools") == 0) {
            if (rem_argc != 1) finish_msg(sub->usage, EXIT_USAGE, opt_json);
            cmd = CMD_TOOLS;
        } else if (strcmp(sub->name, "sessions") == 0) {
            if (rem_argc != 1) finish_msg(sub->usage, EXIT_USAGE, opt_json);
            cmd = CMD_SESSIONS;
        } else if (strcmp(sub->name, "close") == 0) {
            if (rem_argc > 2) finish_msg(sub->usage, EXIT_USAGE, opt_json);
            if (rem_argc == 2) {
                if (!is_valid_session_name(rem_argv[1])) {
                    char msg[256];
                    snprintf(msg, sizeof(msg), "A session name is letters, digits, '.', '_' and '-', up to 64, starting with a letter or digit: %s", rem_argv[1]);
                    finish_msg(msg, EXIT_USAGE, opt_json);
                }
                target_session = rem_argv[1];
            }
            cmd = CMD_CLOSE;
        } else if (strcmp(sub->name, "keepalive") == 0) {
            const char *raw_sec = NULL;
            if (rem_argc == 2) {
                raw_sec = rem_argv[1];
            } else if (rem_argc == 3) {
                if (!is_valid_session_name(rem_argv[1])) {
                    char msg[256];
                    snprintf(msg, sizeof(msg), "A session name is letters, digits, '.', '_' and '-', up to 64, starting with a letter or digit: %s", rem_argv[1]);
                    finish_msg(msg, EXIT_USAGE, opt_json);
                }
                target_session = rem_argv[1];
                raw_sec = rem_argv[2];
            } else {
                finish_msg(sub->usage, EXIT_USAGE, opt_json);
            }
            if (!parse_double_strict(raw_sec, &keepalive_sec) || keepalive_sec <= 0.0) {
                char msg[256];
                snprintf(msg, sizeof(msg), "keepalive seconds must be more than 0: %s", raw_sec);
                finish_msg(msg, EXIT_USAGE, opt_json);
            }
            cmd = CMD_KEEPALIVE;
        } else {
            /* Cold subcommands: install, skill, schema, doctor -> delegate to sibling Cra --cli */
            cmd = CMD_DELEGATE;
            exec_sibling_cra(&bundle, orig_argc, orig_argv);
            finish_msg("Cra binary not found next to CraCLI.", EXIT_FAILED, opt_json);
        }
    } else {
        /* Tool invocation */
        const ToolSpec *tool = find_tool(first);
        if (!tool) finish_unknown_tool(first, opt_json);
        tool_name = tool->name;

        int arg_count = rem_argc - 1;
        char **arg_words = rem_argv + 1;
        bool from_stdin = (arg_count == 1 && strcmp(arg_words[0], "-") == 0);

        Buf stdin_buf;
        buf_init(&stdin_buf);
        const char *json_arg_str = NULL;
        size_t json_arg_len = 0;

        if (from_stdin) {
            char chunk[8192];
            ssize_t n;
            while ((n = read(STDIN_FILENO, chunk, sizeof(chunk))) > 0) {
                if (!buf_putn(&stdin_buf, chunk, (size_t)n)) break;
                if (stdin_buf.len > MCP_MESSAGE_LIMIT + 65536) break;
            }
            /* Trim leading/trailing whitespace */
            size_t s = 0, e = stdin_buf.len;
            while (s < e && isspace((unsigned char)stdin_buf.data[s])) s++;
            while (e > s && isspace((unsigned char)stdin_buf.data[e - 1])) e--;
            if (s == e) {
                char msg[256];
                snprintf(msg, sizeof(msg), "No arguments on stdin. `-` reads one JSON object: echo '{\"tabId\": \"\xE2\x80\xA6\"}' | cra %s -", first);
                finish_msg(msg, EXIT_USAGE, opt_json);
            }
            json_arg_str = stdin_buf.data + s;
            json_arg_len = e - s;
        } else if (arg_count == 1 && arg_words[0][0] == '{') {
            json_arg_str = arg_words[0];
            json_arg_len = strlen(arg_words[0]);
        }

        if (json_arg_str) {
            call_args = j_parse(json_arg_str, json_arg_len);
            if (!call_args || call_args->type != J_OBJECT) {
                finish_msg("The arguments aren't a JSON object.", EXIT_USAGE, opt_json);
            }
            /* Sort keys for deterministic first-error reporting */
            size_t nkeys = call_args->u.obj.len;
            if (nkeys > 0) {
                const JMember **sorted = (const JMember **)malloc(nkeys * sizeof(JMember *));
                for (size_t i = 0; i < nkeys; i++) sorted[i] = &call_args->u.obj.items[i];
                qsort(sorted, nkeys, sizeof(JMember *), jmember_cmp);
                for (size_t i = 0; i < nkeys; i++) {
                    const char *k = sorted[i]->key;
                    const ToolProp *prop = find_prop(tool, k);
                    if (!prop) {
                        const char *pnames[64];
                        for (size_t j = 0; j < tool->prop_count && j < 64; j++) pnames[j] = tool->props[j].name;
                        const char *guess = nearest_name(k, pnames, tool->prop_count < 64 ? tool->prop_count : 64);
                        Buf msg; buf_init(&msg);
                        buf_puts(&msg, first);
                        buf_puts(&msg, " has no argument ");
                        buf_puts(&msg, k);
                        buf_putc(&msg, '.');
                        if (guess) { buf_puts(&msg, " Did you mean "); buf_puts(&msg, guess); buf_putc(&msg, '?'); }
                        buf_puts(&msg, "\n\n");
                        build_tool_usage(&msg, first);
                        finish_msg(msg.data, EXIT_USAGE, opt_json);
                    }
                    if (!matches_json_type(sorted[i]->val, prop->type)) {
                        char msg[256];
                        snprintf(msg, sizeof(msg), "%s must be %s.", k, type_article(prop->type, true));
                        finish_msg(msg, EXIT_USAGE, opt_json);
                    }
                }
                free(sorted);
            }
        } else {
            call_args = j_obj();
            for (int i = 0; i < arg_count; i++) {
                const char *w = arg_words[i];
                const char *eq = strchr(w, '=');
                if (!eq || eq == w) {
                    Buf msg; buf_init(&msg);
                    buf_puts(&msg, w);
                    buf_puts(&msg, ": arguments are name=value.\n\n");
                    build_tool_usage(&msg, first);
                    finish_msg(msg.data, EXIT_USAGE, opt_json);
                }
                size_t klen = (size_t)(eq - w);
                char key[256];
                if (klen >= sizeof(key)) klen = sizeof(key) - 1;
                memcpy(key, w, klen);
                key[klen] = '\0';
                const char *val = eq + 1;

                if (j_obj_get(call_args, key) != NULL) {
                    char msg[300];
                    snprintf(msg, sizeof(msg), "%s is given twice.", key);
                    finish_msg(msg, EXIT_USAGE, opt_json);
                }
                const ToolProp *prop = find_prop(tool, key);
                if (!prop) {
                    const char *pnames[64];
                    for (size_t j = 0; j < tool->prop_count && j < 64; j++) pnames[j] = tool->props[j].name;
                    const char *guess = nearest_name(key, pnames, tool->prop_count < 64 ? tool->prop_count : 64);
                    Buf msg; buf_init(&msg);
                    buf_puts(&msg, first);
                    buf_puts(&msg, " has no argument ");
                    buf_puts(&msg, key);
                    buf_putc(&msg, '.');
                    if (guess) { buf_puts(&msg, " Did you mean "); buf_puts(&msg, guess); buf_putc(&msg, '?'); }
                    buf_puts(&msg, "\n\n");
                    build_tool_usage(&msg, first);
                    finish_msg(msg.data, EXIT_USAGE, opt_json);
                }
                JVal *typed = parse_typed_word(val, prop->type);
                if (!typed) {
                    Buf msg; buf_init(&msg);
                    buf_puts(&msg, key);
                    buf_puts(&msg, " must be ");
                    buf_puts(&msg, type_article(prop->type, false));
                    buf_puts(&msg, ": ");
                    buf_puts(&msg, val);
                    finish_msg(msg.data, EXIT_USAGE, opt_json);
                }
                j_obj_set(call_args, key, typed);
            }
        }
        buf_free(&stdin_buf);

        /* Required arguments check */
        Buf missing; buf_init(&missing);
        size_t missing_count = 0;
        for (size_t i = 0; i < tool->prop_count; i++) {
            if (tool->props[i].required && j_obj_get(call_args, tool->props[i].name) == NULL) {
                if (missing_count > 0) buf_puts(&missing, ", ");
                buf_puts(&missing, tool->props[i].name);
                missing_count++;
            }
        }
        if (missing_count > 0) {
            Buf msg; buf_init(&msg);
            buf_puts(&msg, first);
            buf_puts(&msg, " needs ");
            buf_puts(&msg, missing.data);
            buf_puts(&msg, ".\n\n");
            build_tool_usage(&msg, first);
            finish_msg(msg.data, EXIT_USAGE, opt_json);
        }
        buf_free(&missing);

        /* Check 1 MiB message limit before sending */
        Buf args_check; buf_init(&args_check);
        j_write_val(&args_check, call_args, true, false);
        if (args_check.len > MCP_MESSAGE_LIMIT - 1024) {
            buf_free(&args_check);
            finish_msg("The arguments are over 1 MB, more than Cra takes in one call. Send long text in parts.", EXIT_USAGE, opt_json);
        }
        buf_free(&args_check);
    }

    /* Resolve socket path */
    char socket_path[PATH_MAX];
    if (explicit_socket) {
        snprintf(socket_path, sizeof(socket_path), "%s", explicit_socket);
    } else if (!resolve_default_socket(&bundle, socket_path, sizeof(socket_path))) {
        finish_msg(kUnreachableMsg, EXIT_UNREACHABLE, opt_json);
    }

    /* Build pipelined JSON-RPC payload once: initialize + notifications/initialized + request */
    Buf wire;
    buf_init(&wire);
    {
        JVal *init_req = j_obj();
        j_obj_set(init_req, "jsonrpc", j_str("2.0"));
        j_obj_set(init_req, "id", j_int(1));
        j_obj_set(init_req, "method", j_str("initialize"));
        JVal *ip = j_obj();
        j_obj_set(ip, "protocolVersion", j_str(MCP_PROTOCOL_VERSION));
        j_obj_set(ip, "capabilities", j_obj());
        JVal *ci = j_obj();
        j_obj_set(ci, "name", j_str(MCP_CLIENT_NAME));
        j_obj_set(ci, "version", j_str("1.0"));
        j_obj_set(ip, "clientInfo", ci);
        JVal *meta = j_obj();
        j_obj_set(meta, "craSession", j_str(opt_session));
        if (has_keep) {
            if (trunc(opt_keep) == opt_keep) j_obj_set(meta, "craSessionKeep", j_int((int64_t)opt_keep));
            else j_obj_set(meta, "craSessionKeep", j_double(opt_keep));
        }
        j_obj_set(ip, "_meta", meta);
        j_obj_set(init_req, "params", ip);
        j_write_val(&wire, init_req, true, false);
        buf_putc(&wire, '\n');
        j_free(init_req);

        buf_puts(&wire, "{\"jsonrpc\":\"2.0\",\"method\":\"notifications/initialized\"}\n");

        JVal *ask = j_obj();
        j_obj_set(ask, "jsonrpc", j_str("2.0"));
        j_obj_set(ask, "id", j_int(2));
        if (cmd == CMD_TOOLS) {
            j_obj_set(ask, "method", j_str("tools/list"));
        } else if (cmd == CMD_SESSIONS) {
            j_obj_set(ask, "method", j_str("_cra/sessions"));
            j_obj_set(ask, "params", j_obj());
        } else if (cmd == CMD_CLOSE) {
            j_obj_set(ask, "method", j_str("_cra/close"));
            JVal *p = j_obj();
            j_obj_set(p, "session", j_str(target_session ? target_session : opt_session));
            j_obj_set(ask, "params", p);
        } else if (cmd == CMD_KEEPALIVE) {
            j_obj_set(ask, "method", j_str("_cra/keepalive"));
            JVal *p = j_obj();
            j_obj_set(p, "session", j_str(target_session ? target_session : opt_session));
            if (trunc(keepalive_sec) == keepalive_sec) j_obj_set(p, "seconds", j_int((int64_t)keepalive_sec));
            else j_obj_set(p, "seconds", j_double(keepalive_sec));
            j_obj_set(ask, "params", p);
        } else {
            j_obj_set(ask, "method", j_str("tools/call"));
            JVal *p = j_obj();
            j_obj_set(p, "name", j_str(tool_name));
            j_obj_set(p, "arguments", call_args);
            call_args = NULL; /* owned by ask */
            j_obj_set(ask, "params", p);
        }
        j_write_val(&wire, ask, true, false);
        buf_putc(&wire, '\n');
        j_free(ask);
    }

    double wait_until = monotonic_now() + (opt_timeout < APPROVAL_WAIT_SEC ? opt_timeout : APPROVAL_WAIT_SEC);
    bool told_waiting = false;

    while (true) {
        int conn_err = 0;
        int fd = connect_unix_socket(socket_path, &conn_err);
        if (fd < 0) {
            /* If Cra isn't running yet, delegate to sibling Cra --cli so it opens Cra hidden on demand */
            if (!explicit_socket && (conn_err == ENOENT || conn_err == ECONNREFUSED) && bundle.has_sibling_cra) {
                exec_sibling_cra(&bundle, orig_argc, orig_argv);
            }
            finish_msg(kUnreachableMsg, EXIT_UNREACHABLE, opt_json);
        }

        int64_t total_us = (int64_t)llround(opt_timeout * 1000000.0);
        if (total_us < 1) total_us = 1;
        struct timeval tv;
        tv.tv_sec = (time_t)(total_us / 1000000);
        tv.tv_usec = (suseconds_t)(total_us % 1000000);
        setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &tv, sizeof(tv));

        if (!write_all(fd, wire.data, wire.len)) {
            close(fd);
            finish_msg("Cra closed the connection before answering, so the tool may or may not have run.", EXIT_FAILED, opt_json);
        }

        SockReader reader;
        sr_init(&reader);
        char *line = NULL;
        size_t line_len = 0;
        JVal *answer_reply = NULL;
        bool non_json_reply = false;

        while (sr_next_line(&reader, fd, &line, &line_len)) {
            JVal *parsed = j_parse(line, line_len);
            free(line);
            if (!parsed || parsed->type != J_OBJECT) {
                j_free(parsed);
                non_json_reply = true;
                break;
            }
            const JVal *idv = j_obj_get(parsed, "id");
            bool is_id2 = (idv && ((idv->type == J_INT && idv->u.i == 2) || (idv->type == J_DOUBLE && idv->u.d == 2.0)));
            bool has_err = (j_obj_get(parsed, "error") != NULL);
            if (is_id2 || has_err) {
                answer_reply = parsed;
                break;
            }
            j_free(parsed);
        }
        int last_err = reader.last_err;
        sr_free(&reader);
        shutdown(fd, SHUT_RDWR);
        close(fd);

        if (non_json_reply) {
            finish_msg("Cra sent an answer that isn't JSON.", EXIT_FAILED, opt_json);
        }
        if (!answer_reply) {
            if (last_err == EAGAIN || last_err == EWOULDBLOCK) {
                char tfmt[32], msg[256];
                format_timeout(opt_timeout, tfmt, sizeof(tfmt));
                snprintf(msg, sizeof(msg), "Cra didn't answer within %s s, so the tool may or may not have run.", tfmt);
                finish_msg(msg, EXIT_FAILED, opt_json);
            }
            finish_msg("Cra closed the connection before answering, so the tool may or may not have run.", EXIT_FAILED, opt_json);
        }

        const JVal *rpc_err = j_obj_get(answer_reply, "error");
        if (rpc_err && rpc_err->type == J_OBJECT) {
            const JVal *mv = j_obj_get(rpc_err, "message");
            const char *m = (mv && mv->type == J_STRING) ? mv->u.str.s : "Cra refused the request.";
            finish_msg(m, EXIT_FAILED, opt_json);
        }

        const JVal *result = j_obj_get(answer_reply, "result");
        if (!result || result->type != J_OBJECT) {
            finish_msg("", EXIT_OK, opt_json);
        }

        /* Check approval-asking retry */
        const JVal *is_err_v = j_obj_get(result, "isError");
        bool failed = (is_err_v && is_err_v->type == J_BOOL && is_err_v->u.b);
        const JVal *rmeta = j_obj_get(result, "_meta");
        const JVal *asking_v = (rmeta && rmeta->type == J_OBJECT) ? j_obj_get(rmeta, "cra/asking") : NULL;
        bool asking = failed && asking_v && asking_v->type == J_BOOL && asking_v->u.b;

        if (asking && opt_waits && monotonic_now() + 1.0 <= wait_until) {
            j_free(answer_reply);
            if (!told_waiting) {
                told_waiting = true;
                const char *wmsg = "Waiting for the user to allow Cra CLI in Cra\xE2\x80\xA6\n";
                (void)write_all(STDERR_FILENO, wmsg, strlen(wmsg));
            }
            sleep(1);
            continue;
        }

        /* Format output */
        if (cmd == CMD_TOOLS) {
            const JVal *tools = j_obj_get(result, "tools");
            Buf tb; buf_init(&tb);
            if (opt_json) {
                JVal *list = j_arr();
                if (tools && tools->type == J_ARRAY) {
                    for (size_t i = 0; i < tools->u.arr.len; i++) {
                        const JVal *t = tools->u.arr.items[i];
                        const JVal *nv = j_obj_get(t, "name");
                        if (!nv || nv->type != J_STRING) continue;
                        const JVal *dv = j_obj_get(t, "description");
                        JVal *item = j_obj();
                        j_obj_set(item, "name", j_strn(nv->u.str.s, nv->u.str.len));
                        j_obj_set(item, "description", (dv && dv->type == J_STRING) ? j_strn(dv->u.str.s, dv->u.str.len) : j_str(""));
                        j_arr_push(list, item);
                    }
                }
                j_write_val(&tb, list, true, false);
                j_free(list);
            } else if (tools && tools->type == J_ARRAY) {
                size_t emitted = 0;
                for (size_t i = 0; i < tools->u.arr.len; i++) {
                    const JVal *t = tools->u.arr.items[i];
                    const JVal *nv = j_obj_get(t, "name");
                    if (!nv || nv->type != J_STRING) continue;
                    const JVal *dv = j_obj_get(t, "description");
                    const char *desc = (dv && dv->type == J_STRING) ? dv->u.str.s : "";
                    if (emitted > 0) buf_putc(&tb, '\n');
                    buf_putn(&tb, nv->u.str.s, nv->u.str.len);
                    buf_puts(&tb, "\n    ");
                    const char *dot = strstr(desc, ". ");
                    if (dot) buf_putn(&tb, desc, (size_t)(dot - desc) + 1);
                    else buf_puts(&tb, desc);
                    emitted++;
                }
            }
            finish_msg(tb.data ? tb.data : "", EXIT_OK, opt_json);
        }

        PrintedPiece *pieces = NULL;
        size_t pcount = 0, pcap = 0;
        const JVal *content = j_obj_get(result, "content");
        if (content && content->type == J_ARRAY) {
            for (size_t i = 0; i < content->u.arr.len; i++) {
                const JVal *item = content->u.arr.items[i];
                const JVal *tv = j_obj_get(item, "type");
                if (!tv || tv->type != J_STRING) continue;
                if (pcount == pcap) {
                    pcap = pcap ? pcap * 2 : 8;
                    pieces = (PrintedPiece *)realloc(pieces, pcap * sizeof(PrintedPiece));
                }
                if (strcmp(tv->u.str.s, "text") == 0) {
                    const JVal *tx = j_obj_get(item, "text");
                    const char *s = (tx && tx->type == J_STRING) ? tx->u.str.s : "";
                    size_t sl = (tx && tx->type == J_STRING) ? tx->u.str.len : 0;
                    pieces[pcount].is_file = false;
                    pieces[pcount].text = (char *)malloc(sl + 1);
                    memcpy(pieces[pcount].text, s, sl);
                    pieces[pcount].text[sl] = '\0';
                    pieces[pcount].len = sl;
                    pcount++;
                } else if (strcmp(tv->u.str.s, "image") == 0) {
                    const JVal *b64 = j_obj_get(item, "data");
                    if (!b64 || b64->type != J_STRING) continue;
                    size_t dlen = 0;
                    uint8_t *raw = base64_decode(b64->u.str.s, b64->u.str.len, &dlen);
                    if (!raw) continue;
                    const JVal *mime = j_obj_get(item, "mimeType");
                    const char *ext = (mime && mime->type == J_STRING && strcmp(mime->u.str.s, "image/png") == 0) ? "png" : "jpg";
                    char fpath[PATH_MAX];
                    if (save_private_image(raw, dlen, ext, fpath, sizeof(fpath))) {
                        pieces[pcount].is_file = true;
                        pieces[pcount].text = strdup(fpath);
                        pieces[pcount].len = strlen(fpath);
                    } else {
                        pieces[pcount].is_file = false;
                        pieces[pcount].text = strdup("The image couldn't be saved.");
                        pieces[pcount].len = strlen(pieces[pcount].text);
                    }
                    free(raw);
                    pcount++;
                }
            }
        }

        const JVal *structured = j_obj_get(result, "structuredContent");
        if (structured && (structured->type != J_OBJECT || structured->u.obj.len == 0)) structured = NULL;
        if (opt_json && structured) {
            const JVal *notices = j_obj_get(structured, "notices");
            if (notices && notices->type == J_ARRAY && notices->u.arr.len > 0) {
                bool all_strings = true;
                for (size_t i = 0; i < notices->u.arr.len; i++) {
                    if (!notices->u.arr.items[i] || notices->u.arr.items[i]->type != J_STRING) {
                        all_strings = false;
                        break;
                    }
                }
                if (all_strings) {
                    for (size_t i = notices->u.arr.len; i > 0; i--) {
                        const JVal *n = notices->u.arr.items[i - 1];
                        if (pcount == 0 || pieces[pcount - 1].is_file ||
                            pieces[pcount - 1].len != n->u.str.len ||
                            memcmp(pieces[pcount - 1].text, n->u.str.s, n->u.str.len) != 0) {
                            break;
                        }
                        free(pieces[pcount - 1].text);
                        pcount--;
                    }
                }
            }
        }
        if (!opt_json && failed && structured) {
            StrList diag = {0};
            collect_structured_diag(structured, 0, pcount == 0, &diag);
            for (size_t i = 0; i < diag.len; i++) {
                if (pcount == pcap) {
                    pcap = pcap ? pcap * 2 : 8;
                    pieces = (PrintedPiece *)realloc(pieces, pcap * sizeof(PrintedPiece));
                }
                pieces[pcount].is_file = false;
                pieces[pcount].text = diag.lines[i];
                pieces[pcount].len = strlen(diag.lines[i]);
                pcount++;
            }
            free(diag.lines);
        }

        finish_and_exit(pieces, pcount, failed ? EXIT_FAILED : EXIT_OK, opt_json, structured);
    }
}
