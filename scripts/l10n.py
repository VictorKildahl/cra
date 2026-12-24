#!/usr/bin/env python3
"""Cra's own text in other languages (Discussion #240): the keys in the code, and the translators' files.

English is the key. Code writes `L10n.tr("Close Tab")`, `L10n.tr("Switch to \\(name)")` (key "Switch to %@"),
`L10n.key("New Tab…")` for a name a table holds, and `L10n.plural("%lld tabs", n)` for counted text; Settings rows
and the Settings kit's headers are read the way scripts/settings-index.py reads them, the bundled live folder plugins'
commands and texts from their manifests and main.js, and macOS's permission prompts from resources/Info.plist. Each language is a folder
resources/l10n/<code>.lproj with Localizable.strings (and Localizable.stringsdict for counted text).

    scripts/l10n.py check            the files read, every translation fits its key, counted text is safe, no key is
                                     part of a sentence (words that start or end with a space), and no iPhone text
                                     skips L10n (scripts/test.sh runs this; a missing translation never fails it)
    scripts/l10n.py plain            the iPhone text that skips L10n and isn't in Tests/l10n-english.tsv
    scripts/l10n.py status [code]    how much of Cra each language translates, Mac and iPhone; with a code, what's left
    scripts/l10n.py update <code>    adds what <code> doesn't translate yet to its file, commented out, for its translator
    scripts/l10n.py keys             every key, where it is written (--platform mac|ios)
    scripts/l10n.py infoplist <Info.plist> <folder> [--platform ios]  writes <folder>/<code>.lproj/InfoPlist.strings, the permission prompts
                                     macOS shows, for each language that ships on the Mac (scripts/build.sh runs this)

A language ships (resources/l10n/shipped.txt) once it translates 90 % of Cra's text on that platform; after that a new
string shows in English until it is translated, and the language stays.
"""
import importlib.util
import json
import os
import plistlib
import re
import sys
from collections import OrderedDict
from itertools import chain

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
L10N = os.path.join(ROOT, "resources", "l10n")
PLUGINS = os.path.join(ROOT, "resources", "live-folder-plugins")
SHIP_THRESHOLD = 0.9
SOURCES = [
    ("Sources/Cra", "mac"),
    ("Packages/CraCore/Sources/CraCore/Mobile", "ios"),
    ("Packages/CraCore/Sources/CraCore", "mac"),
    ("iOS/Cra", "ios"),
    ("iOS/CraWidgets", "ios"),
    ("iOS/CraShare", "ios"),
]
CALL = re.compile(r"\bL10n\.(tr|key|plural)\(\s*")


# MARK: Swift literals

def read_text(path):
    with open(path, encoding="utf-8") as f:
        return f.read()


def scan_literal(s, i):
    """s[i] is the opening quote of a one-line literal; the index after its closing quote, or -1."""
    if s.startswith('"""', i):
        return -1
    j, n = i + 1, len(s)
    while j < n:
        c = s[j]
        if c == "\\":
            if j + 1 < n and s[j + 1] == "(":
                depth, k = 1, j + 2
                while k < n and depth:
                    ch = s[k]
                    if ch == '"':
                        e = scan_literal(s, k)
                        if e < 0:
                            return -1
                        k = e
                        continue
                    depth += ch == "("
                    depth -= ch == ")"
                    k += 1
                j = k
                continue
            j += 2
            continue
        if c == '"':
            return j + 1
        if c == "\n":
            return -1
        j += 1
    return -1


# A SwiftUI view inside `L10n.tr("…")`, which makes a String: it reads as the view's debug dump. It goes in a slot.
VIEW_IN_TEXT = re.compile(r"\\\(\s*(?:Text|Image|Label)\(")


def views_in_text(source, _code=None):
    """The line of every L10n text in this Swift that has a SwiftUI view for a value (L10nSlots draws one)."""
    code, out = (_code if _code is not None else strip_comments(source)), []
    for m in CALL.finditer(code):
        e = scan_literal(code, m.end()) if code.startswith('"', m.end()) else -1
        if e > 0 and VIEW_IN_TEXT.search(code[m.end():e]):
            out.append(source.count("\n", 0, m.start()) + 1)
    return out


# A `:` that names an argument (`one: "%lld tab"`), not the second half of a choice.
ARGUMENT = re.compile(r"[(,]\s*\w+\s*:\s*$")


def words_in_values(source, _code=None):
    """The line of every L10n text in this Swift that picks between English words inside a value, as in
    `\\(n == 1 ? "item" : "items")`: every translation has to use the value, so the English word shows in all of them.
    Each case gets a key of its own, or the count goes through L10n.plural (#2405)."""
    code, out = (_code if _code is not None else strip_comments(source)), []
    for m in CALL.finditer(code):
        e = scan_literal(code, m.end()) if code.startswith('"', m.end()) else -1
        if e > 0 and any(picks_words(code[m.end() + a:m.end() + b]) for a, b in interpolations(code[m.end():e])):
            out.append(source.count("\n", 0, m.start()) + 1)
    return out


def picks_words(value):
    """Whether a value's code has a choice (`a ? b : c`) with an English text for one of its cases."""
    for at, literal, _ in literals(value):
        before = value[:at].rstrip()
        chosen = (before.endswith("?") and not before.endswith("??")) \
            or (before.endswith(":") and re.search(r"(?<!\?)\?(?![?.])", before) and not ARGUMENT.search(before))
        own = literal
        for a, b in reversed(interpolations(literal)):
            own = own[:a - 2] + own[b + 1:]
        if chosen and re.search("[A-Za-z]", own):
            return True
    return False


ESCAPES = {"n": "\n", "t": "\t", "r": "\r", '"': '"', "'": "'", "\\": "\\", "0": "\0"}


def key_of(literal):
    """The key L10nString builds from a Swift literal (quotes included): escapes decoded, each `\\(…)` as %@, % as %%."""
    body, out, i = literal[1:-1], [], 0
    while i < len(body):
        c = body[i]
        if c == "\\":
            nxt = body[i + 1]
            if nxt == "(":
                depth, k = 1, i + 2
                while depth:
                    ch = body[k]
                    if ch == '"':
                        e = scan_literal(body, k)
                        k = e
                        continue
                    depth += ch == "("
                    depth -= ch == ")"
                    k += 1
                out.append("%@")
                i = k
                continue
            if nxt == "u":
                end = body.index("}", i)
                out.append(chr(int(body[i + 3:end], 16)))
                i = end + 1
                continue
            out.append(ESCAPES.get(nxt, nxt))
            i += 2
            continue
        out.append("%%" if c == "%" else c)
        i += 1
    return "".join(out)


COMMENT_OR_QUOTE = re.compile(r'//|/\*|"""|"')


def strip_comments(s):
    """Comments blanked out (same length), literals kept."""
    out, i, n = [], 0, len(s)
    while i < n:
        m = COMMENT_OR_QUOTE.search(s, i)
        if not m:
            out.append(s[i:])
            break
        start = m.start()
        if start > i:
            out.append(s[i:start])
        tok = m.group(0)
        if tok == "//":
            j = s.find("\n", start)
            j = n if j < 0 else j
            out.append(" " * (j - start))
            i = j
        elif tok == "/*":
            j = s.find("*/", start + 2)
            j = n if j < 0 else j + 2
            chunk = s[start:j]
            out.append(re.sub(r"[^\n]", " ", chunk))
            i = j
        elif tok == '"""':
            j = s.find('"""', start + 3)
            j = n if j < 0 else j + 3
            out.append(s[start:j])
            i = j
        else:
            e = scan_literal(s, start)
            if e < 0:
                out.append('"')
                i = start + 1
            else:
                out.append(s[start:e])
                i = e
    return "".join(out)


# MARK: Keys

class Key:
    def __init__(self, text, kind):
        self.text, self.kind = text, kind
        self.platforms, self.places = set(), []


def plugin_manifests():
    """(rel_path, manifest_dict) for every live-folder plugin manifest in resources/live-folder-plugins/."""
    if not os.path.isdir(PLUGINS):
        return
    for name in sorted(os.listdir(PLUGINS)):
        path = os.path.join(PLUGINS, name, "manifest.json")
        if not os.path.isfile(path):
            continue
        with open(path, encoding="utf-8") as f:
            yield os.path.relpath(path, ROOT), json.load(f)


# The properties a plugin's main.js puts words in that Cra shows (docs/live-folder-plugins.md). A name spliced in
# ("Sign In to " + org + " with SSO…") is a value.
PLUGIN_TEXT = re.compile(
    r"\b(?:folderTitle|menuTitle|title|description|item|note|message|invalidTitle|invalidMessage|warning|emptyText|failureText|"
    r"actionMessage|notSignedIn|rateLimited|unexpectedPage|network):\s*(?:[\w.]+\s*\?\s*)?"
    r'("(?:[^"\\\n]|\\.)*"(?:\s*\+\s*\w+(?=\s*\+\s*")|\s*\+\s*"(?:[^"\\\n]|\\.)*")*)')
JS_PIECE = re.compile(r'"(?:[^"\\\n]|\\.)*"|\w+')


def plugin_texts(script):
    """[(key, line)] for the words a plugin's main.js shows."""
    out = []
    for m in PLUGIN_TEXT.finditer(script):
        key = "".join(json.loads(p).replace("%", "%%") if p.startswith('"') else "%@" for p in JS_PIECE.findall(m.group(1)))
        if key:
            out.append((key, script.count("\n", 0, m.start(1)) + 1))
    return out


INFO_PLIST = os.path.join(ROOT, "resources", "Info.plist")
IOS_INFO_PLIST = os.path.join(ROOT, "iOS", "Support", "Info.plist")


def permission_texts(path):
    """{key: English} for what an Info.plist tells people when macOS or iOS asks them for a permission."""
    with open(path, "rb") as f:
        return {k: v for k, v in plistlib.load(f).items() if k.endswith("UsageDescription")}


def write_info_strings(plist, out, platform):
    """<out>/<code>.lproj/InfoPlist.strings for each language shipped on `platform`: the system reads the prompts there,
    not through L10n. A prompt without a translation is left out, and shows Info.plist's English."""
    texts = permission_texts(plist)
    for code, platforms in shipped().items():
        path = os.path.join(L10N, f"{code}.lproj", "Localizable.strings")
        if platform not in platforms or not os.path.exists(path):
            continue
        words = {k: v for k, v, _ in read_strings(path)[0]}
        lines = [f'"{k}" = "{escape_strings(words[t])}";\n' for k, t in texts.items() if words.get(t)]
        if lines:
            os.makedirs(os.path.join(out, f"{code}.lproj"), exist_ok=True)
            with open(os.path.join(out, f"{code}.lproj", "InfoPlist.strings"), "w", encoding="utf-8") as f:
                f.writelines(lines)


def settings_index():
    spec = importlib.util.spec_from_file_location("settings_index", os.path.join(ROOT, "scripts", "settings-index.py"))
    mod = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(mod)
    return mod


def keys():
    """Every key in the code: {text: Key}, in the order first met."""
    found = OrderedDict()

    def add(text, kind, platform, place):
        k = found.setdefault(text, Key(text, kind))
        if kind == "plural":
            k.kind = "plural"
        k.platforms.add(platform)
        k.places.append(place)

    seen_files = set()
    for folder, platform in SOURCES:
        base = os.path.join(ROOT, folder)
        for dp, dns, fns in os.walk(base):
            dns.sort()
            for fn in sorted(fns):
                path = os.path.join(dp, fn)
                if not fn.endswith(".swift") or path in seen_files:
                    continue
                seen_files.add(path)
                src = read_text(path)
                code = strip_comments(src)
                rel = os.path.relpath(path, ROOT)
                for m in CALL.finditer(code):
                    i = m.end()
                    if i >= len(src) or src[i] != '"':
                        continue
                    e = scan_literal(src, i)
                    if e < 0:
                        continue
                    line = src.count("\n", 0, i) + 1
                    text = key_of(src[i:e]) if m.group(1) != "plural" else src[i + 1:e - 1]
                    add(text, "plural" if m.group(1) == "plural" else "text", platform, f"{rel}:{line}")
    # Settings rows hold English and the kit looks it up when it draws (SettingsFeatureRow, SettingsHeader…).
    si = settings_index()
    wrap = r"(?:L10n\.tr\(\s*)?"
    patterns = [si.HEADER, si.ROW, si.TARGET, re.compile(r"\bSettings(?:Footnote|Blurb)\(\s*" + wrap + si.LIT),
                re.compile(r"\bSettingsInlinePicker\(\s*label:\s*" + wrap + si.LIT),
                re.compile(r"\bSettingsMenu\(\s*" + wrap + si.LIT),
                re.compile(r"\bdetail:\s*(?:Text\(\s*)?" + wrap + si.LIT)]
    for dp, dns, fns in os.walk(os.path.join(ROOT, "Sources/Cra/UI/Settings")):
        for fn in sorted(fns):
            if not fn.endswith(".swift"):
                continue
            path = os.path.join(dp, fn)
            src = read_text(path)
            code = strip_comments(src)
            rel = os.path.relpath(path, ROOT)
            for pat in patterns:
                for m in pat.finditer(code):
                    literal = '"' + m.group(1) + '"'
                    if "\\(" in literal:
                        continue  # a value spliced in: the row can't find it; tr() at the call site if it matters
                    add(key_of(literal), "text", "mac", f"{rel}:{src.count(chr(10), 0, m.start()) + 1}")
    # Live-folder plugin manifests carry command.title and command.description, looked up with L10n.lookup.
    for rel, manifest in plugin_manifests():
        cmd = manifest.get("command")
        if not isinstance(cmd, dict):
            continue
        for field in ("title", "description"):
            text = cmd.get(field)
            if isinstance(text, str) and text:
                add(text.replace("%", "%%"), "text", "mac", rel)
        script = os.path.join(ROOT, os.path.dirname(rel), manifest.get("entry") or "main.js")
        if os.path.isfile(script):
            for text, line in plugin_texts(read_text(script)):
                add(text, "text", "mac", f"{os.path.relpath(script, ROOT)}:{line}")
    for path, platform in ((INFO_PLIST, "mac"), (IOS_INFO_PLIST, "ios")):
        for name, text in permission_texts(path).items():
            add(text.replace("%", "%%"), "text", platform, f"{os.path.relpath(path, ROOT)}:{name}")
    return found


# MARK: Text that skips L10n

# Every literal in these folders and files that reads like words goes through L10n, or is listed with its reason in
# ENGLISH_LIST: the whole iPhone app, and the Mac's Performance page (#2486).
PLAIN_SOURCES = ["Packages/CraCore/Sources/CraCore/Mobile", "iOS/Cra", "iOS/CraShare", "iOS/CraWidgets",
                 "Packages/CraCore/Sources/CraCore/Perf/PerfInsights.swift",
                 "Packages/CraCore/Sources/CraCore/Perf/PerfPageText.swift",
                 "Sources/Cra/Perf/PerformancePane.swift"]
ENGLISH_LIST = os.path.join(ROOT, "Tests", "l10n-english.tsv")
# What stands right before a literal nobody reads: names of pictures and files, launch options, logs, what a model is told.
UNREAD = re.compile(
    r"(?:\bL10n\.(?:tr|key|plural)\(\s*|\b(?:one|english):\s*|\baccessibilityIdentifier\s*(?:=|\()\s*|\b(?:UI)?Image\((?:named:\s*)?|"
    r"\b(?:systemName|systemImage|systemImageName|symbol|id|identifier|forResource|withExtension|flag|forHTTPHeaderField):\s*|"
    r"\b(?:appendingPathComponent|LaunchOptions\.value|fatalError|preconditionFailure|assertionFailure|NSLog|tracePageSwipe|"
    r"NSSelectorFromString|setLocalizedDateFormatFromTemplate|evaluateJavaScript|print)\(\s*(?:String\(format:\s*)?|"
    r"@Guide\(description:\s*|[=!]=\s*|\bcase\s+)$")
TOKEN = re.compile(r"^(?:[a-z0-9]+(?:[-_.:/][A-Za-z0-9]*)*|[A-Za-z0-9]*[a-z][A-Z][A-Za-z0-9]*|[a-z][\w+.-]*:\S*)$")
HTML_TEXT = re.compile(r">([^<>{}();=]*[A-Za-z]{2}[^<>{}();=]*)<")


def reads_like_words(text):
    """Whether `text` (a key, its values as %@) is something a person would read: a capitalised word, two words in a
    row, a counted word ("1 day"), or capitals ("OK"). One lower-case word can't be told from an identifier, so it
    isn't caught."""
    if re.search(r"(?:^|\s)(?:\d+|%@)\s+[a-z]{3,}\b", text):
        return True
    text = text.replace("%@", " ").strip()
    if not text or TOKEN.match(text):
        return False
    return bool(re.search(r"[A-Z][a-z]|[a-z]{2,}\s+[a-z]{2,}|^[A-Z]{2,}(?:\s+[A-Z]+)*$", text))


def interpolations(literal):
    """(start, end) of the code inside each `\\(…)` of a literal's source."""
    i, out = 0, []
    while True:
        i = literal.find("\\(", i)
        if i < 0:
            return out
        depth, k = 1, i + 2
        while k < len(literal) and depth:
            if literal[k] == '"':
                e = scan_literal(literal, k)
                k = e if e > 0 else k + 1
                continue
            depth += literal[k] == "("
            depth -= literal[k] == ")"
            k += 1
        out.append((i + 2, k - 1))
        i = k


def literals(code, base=0):
    """(offset, source, what stands before it) for every literal in `code`, those inside a value too."""
    i = 0
    while i < len(code):
        if code[i] != '"':
            i += 1
            continue
        if code.startswith('"""', i):
            e = code.find('"""', i + 3)
            e = len(code) if e < 0 else e + 3
        else:
            e = scan_literal(code, i)
            if e < 0:
                i += 1
                continue
        source = code[i:e]
        yield base + i, source, code[max(0, i - 80):i]
        for a, b in interpolations(source):
            yield from literals(source[a:b], base + i + a)
        i = e


def plain_in(source, only=None):
    """[(line, text)]: what a person reads in this Swift that doesn't go through L10n. With `only`, just the literals
    it matches what stands before."""
    code, out = strip_comments(source), []
    for offset, literal, before in literals(code):
        if only and not only.search(before):
            continue
        line = source.count("\n", 0, offset) + 1
        bare = literal
        for a, b in reversed(interpolations(literal)):
            bare = bare[:a - 2] + "%@" + bare[b + 1:]
        if literal.startswith('"""') or "<" in bare:
            # A page Cra writes: the text between its tags. Scripts and what a model is told have none.
            for m in HTML_TEXT.finditer(bare):
                if reads_like_words(m.group(1)):
                    out.append((line, m.group(1).strip()))
            continue
        if re.search(r"\bL10n\.tr\(\s*$", before):
            # English words picked inside a value ("\\(n == 1 ? "tab" : "tabs")") stay English in every translation.
            for a, b in interpolations(literal):
                for _, inner, lead in literals(literal[a:b]):
                    if re.search(r"[?:]\s*$", lead) and re.fullmatch(r'"[a-z]{2,}"', inner):
                        out.append((line, inner[1:-1]))
        if UNREAD.search(before):
            continue
        text = key_of(literal)
        if reads_like_words(text):
            out.append((line, text))
    return out


def english_list():
    """({(file, text): reason}, errors) from Tests/l10n-english.tsv: file, text, why it stays English."""
    out, errors = {}, []
    if not os.path.exists(ENGLISH_LIST):
        return out, errors
    for n, line in enumerate(read_text(ENGLISH_LIST).splitlines(), 1):
        if not line.strip() or line.startswith("#"):
            continue
        parts = line.split("\t")
        if len(parts) != 3 or not all(p.strip() for p in parts):
            errors.append(f"Tests/l10n-english.tsv:{n}: a line is file, text and reason, with tabs between")
            continue
        out[(parts[0], parts[1])] = parts[2]
    return out, errors


def plain_files():
    """The Swift files PLAIN_SOURCES names, in its order. A file that is gone fails when it's read."""
    for source in PLAIN_SOURCES:
        base = os.path.join(ROOT, source)
        if source.endswith(".swift"):
            yield base
            continue
        for dp, dns, fns in os.walk(base):
            dns.sort()
            yield from (os.path.join(dp, fn) for fn in sorted(fns) if fn.endswith(".swift"))


# The rest of the Mac app holds thousands of lines for the log and for agents, so there only what is put on screen where
# it's written is checked: a view's or a control's text, a tooltip, a toast, an alert, a window's title, VoiceOver's label.
MAC_APP = "Sources/Cra"
SHOWN = re.compile(
    r"(?:(?<![\w.])(?:Text|Button|Toggle|Picker|Label|Menu|TextField|SecureField|Link|ShareLink|LabeledContent|"
    r"DisclosureGroup|DialogAction|NSMenuItem|NSButton)\(\s*"
    r"(?:(?:title|checkboxWithTitle|radioButtonWithTitle):\s*)?|"
    r"\bNSTextField\((?:labelWithString|wrappingLabelWithString|string):\s*|\bAppDialog\(title:\s*|"
    r"\b(?:showToast|help|navigationTitle|accessibility(?:Label|Hint|Value)|setAccessibility(?:Label|Help|Value|Title))\(\s*|"
    r"\b(?:addButton|addItem)\(withTitle:\s*|"
    r"\b(?:toolTip|stringValue|placeholderString|messageText|informativeText|prompt|title|subtitle|message|"
    r"alternateTitle|attributedTitle)\s*=(?!=)\s*|"
    r"\b(?:toast|message|informativeText|tooltip|placeholder|prompt):\s*)(?:[^\n]*\?(?:[^\n]*:)?\s*)?$")
# What an agent is told, scripted commands' readouts, and the page of Cra's own measures (cra://design).
NOT_SHOWN = re.compile(r"/(?:MCP(?!AgentInstaller)\w*(?:\+\w+)?|BrowserHeadersService|AppDelegate\+DebugURL\d*|DesignGalleryWindow)\.swift$")

# CraCore UI-facing constants/properties outside Mobile/ and Perf/ (already in PLAIN_SOURCES).
CORE_APP = "Packages/CraCore/Sources/CraCore"
CORE_SHOWN = re.compile(
    r"(?:\b(?:var|let)\s+(?:[a-z]\w*)?(?:[Tt]itle|[Ll]abel|[Ss]ubtitle|[Mm]essage|"
    r"[Pp]laceholder|[Pp]rompt|[Hh]elp|[Hh]int|[Tt]ooltip|[Ss]ummary|[Hh]eading|"
    r"[Cc]aption|[Dd]etail|[Bb]utton|[Aa]ctionName|[Oo]penInName|[Mm]enuTitle|"
    r"[Ee]mptyText|[Ee]rrorText|[Ss]tatusText)\b\s*(?::\s*String\??\s*)?=\s*|"
    r"\bDialogAction\(\s*)$"
)
CORE_NOT_SHOWN = re.compile(r"/(?:MCP|BrowserHeaders|SettingsIndex)[^/]*\.swift$")

# The same in every language.
NAMES = {"Cra", "CRA", "Chromium", "CSS", "JS"}


def shown_in(source):
    """[(line, text)]: the text of `plain_in` that this Swift puts on screen right there."""
    return [(line, text) for line, text in plain_in(source, only=SHOWN) if text not in NAMES]


def core_shown_in(source):
    """[(line, text)]: CraCore UI-facing constants/properties that skip L10n."""
    return [(line, text) for line, text in plain_in(source, only=CORE_SHOWN) if text not in NAMES]


def mac_files():
    """The Mac app's files only checked for what they show: not those PLAIN_SOURCES has whole."""
    whole = {os.path.join(ROOT, s) for s in PLAIN_SOURCES}
    for dp, dns, fns in os.walk(os.path.join(ROOT, MAC_APP)):
        dns.sort()
        for path in (os.path.join(dp, fn) for fn in sorted(fns) if fn.endswith(".swift")):
            if path not in whole and not NOT_SHOWN.search(path):
                yield path


def core_files():
    """CraCore's files checked for UI-facing constants: excluding PLAIN_SOURCES and MCP/BrowserHeaders/SettingsIndex."""
    whole = set(plain_files())
    for dp, dns, fns in os.walk(os.path.join(ROOT, CORE_APP)):
        dns.sort()
        for path in (os.path.join(dp, fn) for fn in sorted(fns) if fn.endswith(".swift")):
            if path not in whole and not CORE_NOT_SHOWN.search(path):
                yield path


def plain():
    """The errors for text in PLAIN_SOURCES, Mac SHOWN, and CraCore CORE_SHOWN that skips L10n, plus stale TSV lines."""
    allowed, errors = english_list()
    used = set()
    targets = chain(
        ((p, plain_in) for p in plain_files()),
        ((p, shown_in) for p in mac_files()),
        ((p, core_shown_in) for p in core_files()),
    )
    for path, texts in targets:
        rel = os.path.relpath(path, ROOT)
        for line, text in texts(read_text(path)):
            shown = escape_strings(text)
            if (rel, shown) in allowed:
                used.add((rel, shown))
            else:
                errors.append(
                    f"{rel}:{line}: \"{shown}\" skips L10n: wrap user-facing text in L10n.tr(…) "
                    "(only list non-UI text that nobody reads in Tests/l10n-english.tsv with its reason)"
                )
    for rel, shown in allowed:
        if (rel, shown) not in used:
            errors.append(f"Tests/l10n-english.tsv: {rel} no longer has \"{shown}\"")
    return errors


# MARK: Structural L10n guardrails

NON_NATIVE_KEYCAP = re.compile(
    r"\b(?:(?:Command|Shift|Option|Control)\s*\+\s*(?:[A-Za-z0-9]+|Enter|Return|Tab|Space|Delete|Esc(?:ape)?)\b"
    r"|Command\s+(?:[A-Z]\b|Enter\b|Return\b|Tab\b|Space\b|Delete\b|Esc(?:ape)?\b)"
    r"|(?:Shift|Option|Control)\s+(?:Enter\b|Return\b|Tab\b|Space\b|Delete\b|Esc(?:ape)?\b))"
)


def non_native_keycap(text):
    """Returns the spelled-out shortcut match (e.g. 'Command + F') if `text` avoids macOS key symbols, else None."""
    m = NON_NATIVE_KEYCAP.search(text)
    return m.group(0) if m else None


# MARK: Translators' files

STRINGS_ENTRY = re.compile(r'"((?:[^"\\]|\\.)*)"\s*=\s*"((?:[^"\\]|\\.)*)"\s*;')


def unescape_strings(s):
    out, i = [], 0
    while i < len(s):
        if s[i] == "\\" and i + 1 < len(s):
            nxt = s[i + 1]
            if nxt == "U" or nxt == "u":
                out.append(chr(int(s[i + 2:i + 6], 16)))
                i += 6
                continue
            out.append(ESCAPES.get(nxt, nxt))
            i += 2
            continue
        out.append(s[i])
        i += 1
    return "".join(out)


def escape_strings(s):
    return s.replace("\\", "\\\\").replace('"', '\\"').replace("\n", "\\n").replace("\t", "\\t")


def read_strings(path):
    """(entries [(key, value, line)], errors) for a .strings file; only entries and comments are allowed."""
    text = read_text(path)
    rest = strip_strings_comments(text)
    entries, errors, pos = [], [], 0
    for m in STRINGS_ENTRY.finditer(rest):
        gap = rest[pos:m.start()]
        if gap.strip():
            errors.append(f"{path}:{rest.count(chr(10), 0, pos) + 1}: can't read {gap.strip()[:40]!r}")
        entries.append((unescape_strings(m.group(1)), unescape_strings(m.group(2)), rest.count("\n", 0, m.start()) + 1))
        pos = m.end()
    if rest[pos:].strip():
        errors.append(f"{path}:{rest.count(chr(10), 0, pos) + 1}: can't read {rest[pos:].strip()[:40]!r}")
    return entries, errors


def strip_strings_comments(text):
    out, i, n = [], 0, len(text)
    while i < n:
        if text.startswith("/*", i):
            j = text.find("*/", i)
            j = n if j < 0 else j + 2
            out.append("".join("\n" if c == "\n" else " " for c in text[i:j]))
            i = j
        elif text.startswith("//", i):
            j = text.find("\n", i)
            j = n if j < 0 else j
            out.append(" " * (j - i))
            i = j
        elif text[i] == '"':
            m = re.match(r'"(?:[^"\\]|\\.)*"', text[i:])
            if not m:
                out.append(text[i:])
                break
            out.append(m.group(0))
            i += len(m.group(0))
        else:
            out.append(text[i])
            i += 1
    return "".join(out)


PLACEHOLDER = re.compile(r"%(?:%|@|(\d+)\$@|.)")


def placeholders(text):
    """Cra's placeholders in order: 0 for %@, n for %n$@; None when a % is anything else."""
    out = []
    for m in PLACEHOLDER.finditer(text):
        t = m.group(0)
        if t == "%%":
            continue
        if t == "%@":
            out.append(0)
        elif m.group(1):
            out.append(int(m.group(1)))
        else:
            return None
    if re.search(r"%$", text.replace("%%", "")):
        return None
    return out


def fits(value, key):
    """L10nFormat.fits: the translation fills each of the key's values exactly once."""
    want, got = placeholders(key), placeholders(value)
    if want is None or got is None:
        return False
    if all(p == 0 for p in got):
        return len(got) == len(want)
    return 0 not in got and sorted(got) == list(range(1, len(want) + 1))


INTEGER = re.compile(r"%(?:(\d+)\$)?l{0,2}[di]$")
ANY_SPEC = re.compile(r"%(?:%|#@[A-Za-z0-9_]+@|(?:\d+\$)?[-+ 0#]*\d*(?:\.\d+)?(?:hh|h|ll|l|q|L|z|t|j)?[@dDiuUxXoOfeEgGcCsSpaAF])")


def reads_one_number(fmt):
    """L10nPlurals.readsOneNumber."""
    unnumbered = 0
    for m in ANY_SPEC.finditer(fmt):
        spec = m.group(0)
        if spec == "%%" or spec.startswith("%#@"):
            continue
        im = INTEGER.match(spec)
        if not im:
            return False
        if im.group(1):
            if im.group(1) != "1":
                return False
        else:
            unnumbered += 1
    return unnumbered <= 1 and "%" not in ANY_SPEC.sub("", fmt)


def plural_problem(entry):
    """Why a .stringsdict entry isn't safe (L10nPlurals.safe), or None."""
    if not isinstance(entry, dict) or not isinstance(entry.get("NSStringLocalizedFormatKey"), str):
        return "no NSStringLocalizedFormatKey"
    fmt = entry["NSStringLocalizedFormatKey"]
    names = re.findall(r"%#@([A-Za-z0-9_]+)@", fmt)
    rest = re.sub(r"%#@[A-Za-z0-9_]+@", "", fmt).replace("%%", "")
    if len(names) != 1 or "%" in rest:
        return "the format must read one count: %#@name@ once, nothing else"
    var = entry.get(names[0])
    if not isinstance(var, dict) or var.get("NSStringFormatSpecTypeKey") != "NSStringPluralRuleType":
        return f"%#@{names[0]}@ needs a NSStringPluralRuleType dict"
    if var.get("NSStringFormatValueTypeKey") not in ("d", "i", "ld", "li", "lld", "lli"):
        return "NSStringFormatValueTypeKey must be lld (a whole number)"
    if not isinstance(var.get("other"), str):
        return "no 'other' form"
    for form in ("zero", "one", "two", "few", "many", "other"):
        v = var.get(form)
        if v is not None and (not isinstance(v, str) or not reads_one_number(v) or "%#@" in v):
            return f"the {form!r} form may only use %lld (once) and %%"
    return None


def languages():
    return sorted(d[:-6] for d in os.listdir(L10N) if d.endswith(".lproj") and d != "en.lproj")


def shipped():
    """{code: {platforms}} from shipped.txt ("ru", or "ru mac", one a line)."""
    out = {}
    path = os.path.join(L10N, "shipped.txt")
    if not os.path.exists(path):
        return out
    for line in read_text(path).splitlines():
        parts = line.split("#", 1)[0].split()
        if parts:
            out[parts[0]] = set(parts[1:]) or {"mac", "ios"}
    return out


def plural_keys(path):
    if not os.path.exists(path):
        return {}, []
    try:
        with open(path, "rb") as f:
            data = plistlib.load(f)
    except Exception as e:  # noqa: BLE001
        return {}, [f"{path}: can't read: {e}"]
    return data, []


# MARK: Commands

def coverage(found, translated, platform):
    wanted = [k for k in found.values() if platform in k.platforms]
    if not wanted:
        return 1.0, 0, 0
    done = sum(1 for k in wanted if k.text in translated)
    return done / len(wanted), done, len(wanted)


def translated_keys(code):
    entries, _ = read_strings(os.path.join(L10N, f"{code}.lproj", "Localizable.strings")) \
        if os.path.exists(os.path.join(L10N, f"{code}.lproj", "Localizable.strings")) else ([], [])
    plurals, _ = plural_keys(os.path.join(L10N, f"{code}.lproj", "Localizable.stringsdict"))
    return {k for k, v, _ in entries if fits(v, k)} | {k for k, v in plurals.items() if plural_problem(v) is None}


def piece_of_a_sentence(key):
    """A key with words in it that starts or ends with a space is part of a sentence the code finishes in English word
    order, which a translation can't reorder (#2389). A separator such as ", " has no letter and is whole."""
    return key != key.strip() and any(c.isalpha() for c in key)


def check():
    errors, warnings = [], []
    found = keys()
    for k in found.values():
        if piece_of_a_sentence(k.text):
            errors.append(f"{k.places[0]}: {k.text!r} is part of a sentence: write the whole sentence, with a value in it "
                          "(L10n.tr(\"Open in \\(name)\")) or a styled word in a slot (L10nSlots.at(0))")
        keycap = non_native_keycap(k.text)
        if keycap:
            errors.append(f"{k.places[0]}: {k.text!r} writes out {keycap!r}: use macOS key symbols (⌘, ⇧, ⌥, ⌃, ↩)")
    english_plurals, errs = plural_keys(os.path.join(L10N, "en.lproj", "Localizable.stringsdict"))
    errors += errs
    for k in found.values():
        if k.kind == "plural":
            if k.text not in english_plurals:
                errors.append(f"{k.places[0]}: L10n.plural({k.text!r}) has no English forms in "
                              "resources/l10n/en.lproj/Localizable.stringsdict")
            if not reads_one_number(k.text):
                errors.append(f"{k.places[0]}: a counted key reads one number: {k.text!r}")
    for key, entry in english_plurals.items():
        problem = plural_problem(entry)
        if problem:
            errors.append(f"resources/l10n/en.lproj/Localizable.stringsdict: {key!r}: {problem}")
    seen_files = set()
    for folder, _ in SOURCES:
        for dp, _, fns in os.walk(os.path.join(ROOT, folder)):
            for path in (os.path.join(dp, fn) for fn in sorted(fns) if fn.endswith(".swift")):
                if path in seen_files:
                    continue
                seen_files.add(path)
                text = read_text(path)
                code = strip_comments(text)
                rel = os.path.relpath(path, ROOT)
                for line in views_in_text(text, _code=code):
                    errors.append(f"{rel}:{line}: a view in L10n.tr shows its debug dump: use L10nSlots.at(n)")
                for line in words_in_values(text, _code=code):
                    errors.append(f"{rel}:{line}: L10n.tr picks between English words in a value, which "
                                  "every translation shows in English: give each case its own L10n.tr, or count with L10n.plural")
    errors += plain()
    known = set(found)
    for code in languages():
        folder = os.path.join(L10N, f"{code}.lproj")
        strings = os.path.join(folder, "Localizable.strings")
        if os.path.exists(strings):
            entries, errs = read_strings(strings)
            errors += errs
            seen = {}
            stale = 0
            for key, value, line in entries:
                where = f"resources/l10n/{code}.lproj/Localizable.strings:{line}"
                if key in seen:
                    errors.append(f"{where}: {key!r} again (first on line {seen[key]})")
                seen[key] = line
                if not fits(value, key):
                    errors.append(f"{where}: {value!r} doesn't fill {key!r}'s values (%@, or %1$@ %2$@…)")
                if key not in known and not key.startswith("trigger."):
                    stale += 1
            if stale:
                warnings.append(f"{code}: {stale} translations for text Cra no longer has (scripts/l10n.py status {code})")
        plurals, errs = plural_keys(os.path.join(folder, "Localizable.stringsdict"))
        errors += errs
        for key, entry in plurals.items():
            problem = plural_problem(entry)
            if problem:
                errors.append(f"resources/l10n/{code}.lproj/Localizable.stringsdict: {key!r}: {problem}")
    ship = shipped()
    for code, platforms in ship.items():
        if code not in languages():
            errors.append(f"resources/l10n/shipped.txt: {code} has no resources/l10n/{code}.lproj")
        bad = platforms - {"mac", "ios"}
        if bad:
            errors.append(f"resources/l10n/shipped.txt: {code}: platforms are mac and ios, not {', '.join(sorted(bad))}")
    for w in warnings:
        print("l10n: note: " + w)
    if errors:
        for e in errors:
            print("l10n: " + e)
        sys.exit(1)
    mac = sum(1 for k in found.values() if "mac" in k.platforms)
    ios = sum(1 for k in found.values() if "ios" in k.platforms)
    summary = ", ".join(f"{c} {coverage(found, translated_keys(c), 'mac')[0]:.0%}/{coverage(found, translated_keys(c), 'ios')[0]:.0%}"
                        + (" shipped" if c in ship else "") for c in languages())
    print(f"l10n: ok, {mac} Mac and {ios} iPhone strings" + (f"; Mac/iPhone: {summary}" if summary else ""))


def status(code=None):
    found = keys()
    ship = shipped()
    if code is None:
        print(f"{'language':10} {'Mac':>6} {'iPhone':>7}  shipped")
        for c in languages():
            t = translated_keys(c)
            m, i = coverage(found, t, "mac"), coverage(found, t, "ios")
            print(f"{c:10} {m[0]:6.0%} {i[0]:7.0%}  {' '.join(sorted(ship.get(c, []))) or '-'}"
                  + (f"   (ready to ship: {', '.join(p for p, cov in (('mac', m[0]), ('ios', i[0])) if cov >= SHIP_THRESHOLD)})"
                     if c not in ship and max(m[0], i[0]) >= SHIP_THRESHOLD else ""))
        return
    t = translated_keys(code)
    missing = [k for k in found.values() if k.text not in t]
    for k in missing:
        print(f"{k.text!r}  ({', '.join(sorted(k.platforms))}; {k.places[0]})")
    entries, _ = read_strings(os.path.join(L10N, f"{code}.lproj", "Localizable.strings")) \
        if os.path.exists(os.path.join(L10N, f"{code}.lproj", "Localizable.strings")) else ([], [])
    stale = [k for k, _, _ in entries if k not in found and not k.startswith("trigger.")]
    if stale:
        print(f"\n{len(stale)} translations for text Cra no longer has:")
        for k in stale:
            print(f"  {k!r}")
    m, i = coverage(found, t, "mac"), coverage(found, t, "ios")
    print(f"\n{code}: Mac {m[1]}/{m[2]} ({m[0]:.0%}), iPhone {i[1]}/{i[2]} ({i[0]:.0%}); {len(missing)} to go")


def update(code):
    if not re.fullmatch(r"[a-z]{2,3}(?:-[A-Z][a-z]{3})?(?:-(?:[A-Z]{2}|\d{3}))?", code):
        sys.exit(f"l10n: {code!r} isn't a language code (ru, pt-BR, zh-Hans)")
    folder = os.path.join(L10N, f"{code}.lproj")
    os.makedirs(folder, exist_ok=True)
    path = os.path.join(folder, "Localizable.strings")
    existing = read_text(path) if os.path.exists(path) else \
        f"/* Cra in {code} (Discussion #240). Translate the commented lines below: remove the // and write the\n" \
        "   translation between the second pair of quotes. Keep %@ (or %1$@, %2$@ to change their order) and %%. */\n"
    have = {k for k, _, _ in read_strings(path)[0]} if os.path.exists(path) else set()
    # Lines already waiting, commented out, aren't added twice.
    waiting = set(unescape_strings(m.group(1)) for m in re.finditer(r'^//\s*"((?:[^"\\]|\\.)*)"\s*=', existing, re.M))
    found = keys()
    plurals = {k for k in found.values() if k.kind == "plural"}
    todo = [k for k in found.values() if k.kind != "plural" and k.text not in have and k.text not in waiting]
    if todo:
        lines = ["", "/* Not translated yet (scripts/l10n.py update " + code + ") */"]
        for k in todo:
            lines.append(f"// \"{escape_strings(k.text)}\" = \"\";  // {k.places[0]}")
        existing = existing.rstrip("\n") + "\n" + "\n".join(lines) + "\n"
        with open(path, "w", encoding="utf-8") as f:
            f.write(existing)
    print(f"l10n: {len(todo)} lines added to resources/l10n/{code}.lproj/Localizable.strings"
          + (f"; counted text ({len(plurals)}) goes in Localizable.stringsdict, as en.lproj's does" if plurals else ""))


def list_keys(platform=None):
    for k in keys().values():
        if platform and platform not in k.platforms:
            continue
        print(f"{k.text!r}\t{','.join(sorted(k.platforms))}\t{k.places[0]}")


def main(argv):
    if len(argv) < 2 or argv[1] in ("-h", "--help"):
        print(__doc__)
        return
    cmd = argv[1]
    if cmd == "check":
        check()
    elif cmd == "plain":
        problems = plain()
        print("\n".join(problems) or "l10n: every checked text goes through L10n")
        sys.exit(1 if problems else 0)
    elif cmd == "status":
        status(argv[2] if len(argv) > 2 else None)
    elif cmd == "update" and len(argv) > 2:
        update(argv[2])
    elif cmd == "keys":
        platform = argv[argv.index("--platform") + 1] if "--platform" in argv else None
        list_keys(platform)
    elif cmd == "infoplist" and len(argv) > 3:
        write_info_strings(argv[2], argv[3], argv[argv.index("--platform") + 1] if "--platform" in argv else "mac")
    else:
        sys.exit(__doc__)


if __name__ == "__main__":
    main(sys.argv)
