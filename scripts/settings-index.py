#!/usr/bin/env python3
"""Settings search's index (Discussion #1089): every row, section, switch and button the Settings panes name,
with the tab it is on, read from the panes' Swift and written to CraCore's SettingsIndex+Entries.swift.

    scripts/settings-index.py           write the index
    scripts/settings-index.py --check   fail if the index is out of date (scripts/test.sh runs this)

A row's title and detail are the string literals a SettingsKit row is made with; `\\(…)` in them becomes "…".
Buttons, switches and pickers outside the kit rows count by their label, under the section they are in.
"""
import os
import re
import sys

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
OUT = os.path.join(ROOT, "Packages/CraCore/Sources/CraCore/SettingsIndex+Entries.swift")

# The file each tab's rows are written in, in SettingsTab's order.
FILES = [
    ("sync", ["Sources/Cra/UI/Settings/MemberCardView.swift", "Sources/Cra/UI/Settings/SyncSection.swift"]),
    ("general", ["Sources/Cra/UI/Settings/GeneralPane.swift", "Sources/Cra/UI/Settings/TabsPane.swift",
                 "Sources/Cra/UI/Settings/KeepActiveSitesView.swift"]),
    ("profiles", ["Sources/Cra/UI/Settings/ProfilesPane.swift"]),
    ("max", ["Sources/Cra/UI/Settings/MaxPane.swift"]),
    ("agents", ["Sources/Cra/UI/Settings/AgentsPane.swift", ("Sources/Cra/UI/Settings/AnsweredAgentRow.swift", "Agents that asked"), "Sources/Cra/UI/Settings/MCPAgentTiles.swift", ("Sources/Cra/UI/Settings/CommandLineRow.swift", "Command line")]),
    ("links", ["Sources/Cra/UI/Settings/LinksPane.swift", "Sources/Cra/UI/Settings/AirTrafficControlView.swift"]),
    ("shortcuts", ["Sources/Cra/UI/Settings/ShortcutsPane.swift"]),
    ("icon", ["Sources/Cra/UI/Settings/AppIconPicker.swift"]),
    ("advanced", ["Sources/Cra/UI/Settings/AdvancedPane.swift", "Sources/Cra/UI/Settings/AdvancedLayoutSections.swift", "Sources/Cra/Perf/PerformancePane.swift"]),
    ("privacy", ["Sources/Cra/UI/Settings/PrivacyPane.swift", "Sources/Cra/UI/Settings/DNSProviderMenu.swift",
                 "Sources/Cra/UI/Settings/FilterListGroupCard.swift"]),
    ("extensions", ["Sources/Cra/UI/Settings/ExtensionsPane.swift", "Sources/Cra/UI/Settings/PluginsPane.swift"]),
]

LIT = r'"((?:[^"\\\n]|\\.)*)"'
# Rows that carry a title (and often a detail) and mark themselves for a search (SettingsSearchTarget).
ROW = re.compile(r"\bSettings(?:SwitchRow|ToggleRow|PlainRow|FeatureRow|SwitchLine|TileRow)\(\s*" + LIT)
HEADER = re.compile(r"\bSettingsHeader\(\s*" + LIT)
# A row with no title of its own to read (a line in a card) names itself for search: .settingsSearchTarget("…").
TARGET = re.compile(r"\.settingsSearchTarget\(\s*" + LIT)
LABEL = re.compile(r"\b(?:Button|Toggle|Picker)\(\s*" + LIT)
DETAIL = re.compile(r"\bdetail:\s*(?:Text\(\s*)?(" + LIT + r"(?:\s*\+\s*" + LIT + r")*)")
# Labels too plain to find anything by.
PLAIN = {"done", "remove", "remove…", "forget", "cancel", "ok", "add", "edit", "clear", "close", "delete", "reset"}


def text(literal: str) -> str:
    s = re.sub(r"\\\((?:[^()]|\([^()]*\))*\)", "…", literal)
    s = s.replace('\\"', '"').replace("\\n", " ").replace("\\\\", "\\")
    return re.sub(r"\s+", " ", s).strip()


def joined(literals: str) -> str:
    return text("".join(re.findall(LIT, literals)))


def entries():
    seen = set()
    out = []
    for tab, files in FILES:
        for item in files:
            path, section = item if isinstance(item, tuple) else (item, "")
            src = open(os.path.join(ROOT, path), encoding="utf-8").read()
            marks = []
            for m in HEADER.finditer(src):
                marks.append((m.start(), "header", text(m.group(1)), m.end()))
            for m in ROW.finditer(src):
                marks.append((m.start(), "row", text(m.group(1)), m.end()))
            for m in TARGET.finditer(src):
                marks.append((m.start(), "row", text(m.group(1)), m.end()))
            for m in LABEL.finditer(src):
                marks.append((m.start(), "label", text(m.group(1)), m.end()))
            marks.sort()
            for i, (start, kind, title, end) in enumerate(marks):
                if not title or "…" == title:
                    continue
                if kind == "header":
                    section = title
                    key = (tab, title, "")
                    if key not in seen:
                        seen.add(key)
                        out.append((tab, "", title, "", True))
                    continue
                if kind == "label" and title.lower() in PLAIN:
                    continue
                detail = ""
                if kind == "row":
                    stop = marks[i + 1][0] if i + 1 < len(marks) else len(src)
                    d = DETAIL.search(src, end, min(stop, end + 1200))
                    if d:
                        detail = joined(d.group(1))
                key = (tab, title, section)
                if key in seen:
                    continue
                seen.add(key)
                # A kit row marks itself; a plain button or switch is found through its section's header.
                out.append((tab, section, title, detail, kind == "row"))
    return out


def swift(s: str) -> str:
    return '"' + s.replace("\\", "\\\\").replace('"', '\\"') + '"'


def render(rows) -> str:
    lines = [
        "// Generated by scripts/settings-index.py from the Settings panes (Discussion #1089). Don't edit by hand:",
        "// change the panes and run the script; scripts/test.sh fails when this is out of date.",
        "",
        "extension SettingsIndex {",
        "    public static let entries: [SettingsEntry] = [",
    ]
    for tab, section, title, detail, marked in rows:
        lines.append(f"        SettingsEntry(tab: .{tab}, section: {swift(section)}, title: {swift(title)}, "
                     f"detail: {swift(detail)}, marked: {'true' if marked else 'false'}),")
    lines += ["    ]", "}", ""]
    return "\n".join(lines)


def check_tabs():
    src = open(os.path.join(ROOT, "Packages/CraCore/Sources/CraCore/SettingsTab.swift"), encoding="utf-8").read()
    cases = re.search(r"\bcase (sync[^\n]*)", src).group(1)
    tabs = [c.strip() for c in cases.split(",")]
    known = [t for t, _ in FILES]
    if tabs != known:
        print(f"settings-index: Settings' tabs are {tabs}, the index knows {known}; add the new tab's files to FILES")
        sys.exit(1)


def main():
    check_tabs()
    new = render(entries())
    if "--check" in sys.argv:
        old = open(OUT, encoding="utf-8").read() if os.path.exists(OUT) else ""
        if old != new:
            print("settings-index: Packages/CraCore/Sources/CraCore/SettingsIndex+Entries.swift is out of date; "
                  "run scripts/settings-index.py")
            sys.exit(1)
        print(f"settings-index: up to date ({new.count('SettingsEntry(')} entries)")
        return
    with open(OUT, "w", encoding="utf-8") as f:
        f.write(new)
    print(f"settings-index: wrote {new.count('SettingsEntry(')} entries")


if __name__ == "__main__":
    main()
