"""Chromium's product strings say Cra (#1768): chrome://settings/help's "About Cra", "The Cra Authors", the menus,
dialogs and error pages that name the browser, in every language Chrome ships. Run by apply-patches.py on its
scratch copies of Chrome's own files, so a second run writes nothing.

The rule (`rebrand`): the product name Chromium becomes Cra, also inside a translated word ("Chromiums" in Danish
and Swedish is Chromium's and becomes "Cras", Finnish "Chromiumin" becomes "Crain"). Two Chromiums stay: the name
of ChromiumOS ("Chromium OS" in most translations), and the linked word of the license line, so chrome://settings/help
still credits the project: "Cra is made possible by the <a>Chromium</a> open source project and other open source
software." Only message text changes; names, descriptions and meanings stay Chrome's.

THE TRAP: grit matches a translation (<translation id="…"> in an .xtb) to its English message by an id it computes
from the English text (a fingerprint of the message's presentable content, placeholders by name, plus its meaning).
Change the English and its id changes, no translation has the new id, and every language silently shows the new
English. So the .xtb files are rewritten with the English: each translation of a message whose id changed gets the
new id, and its text goes through the same rule. The ids come from grit itself (`grit_ids`), on the grd before and
after the rewrite, paired by document order; the test passes a made-up id function instead, since CI has no
Chromium checkout."""
import pathlib
import re
import sys
from typing import Callable

# The grd files whose messages name the product, with their <part> files and the .xtb files they list.
GRDS = ("chrome/app/chromium_strings.grd", "components/components_chromium_strings.grd")

NAME = re.compile(r"Chromium(?!\s?OS)")
# The license line's link to the Chromium project: <ph name="BEGIN_LINK_CHROMIUM">…</ph>Chromium<ph
# name="END_LINK_CHROMIUM"> in a grd, <ph name="BEGIN_LINK_CHROMIUM" />Chromium<ph name="END_LINK_CHROMIUM" /> in an xtb.
LINK = re.compile(r'(<ph name="BEGIN_LINK_CHROMIUM".*?<ph name="END_LINK_CHROMIUM")', re.S)
MESSAGE = re.compile(r"(<message\b[^>]*>)(.*?)(</message>)", re.S)
TRANSLATION = re.compile(r'(<translation id=")(\d+)("[^>]*>)(.*?)(</translation>)', re.S)
PART = re.compile(r'<part file="([^"]+)"')
XTB = re.compile(r'<file path="([^"]+\.xtb)"')

Ids = Callable[[pathlib.Path], list[tuple[str, str]]]


def rebrand(text: str) -> str:
    """A message's text, Chromium → Cra, outside the license line's link."""
    pieces = LINK.split(text)
    return "".join(p if i % 2 else NAME.sub("Cra", p) for i, p in enumerate(pieces))


def rebrand_grd(text: str) -> str:
    return MESSAGE.sub(lambda m: m[1] + rebrand(m[2]) + m[3], text)


def rebrand_xtb(text: str, ids: dict[str, str]) -> str:
    """Every translation's text by the rule, and the id of each whose English changed (`ids`: old → new)."""
    return TRANSLATION.sub(lambda m: m[1] + ids.get(m[2], m[2]) + m[3] + rebrand(m[4]) + m[5], text)


def files(read: Callable[[str], str]) -> list[str]:
    """Every file the rebrand writes, from Chrome's own grd files (`read`: a path's text)."""
    out = []
    for grd in GRDS:
        out.append(grd)
        parts, xtbs = _linked(grd, read(grd))
        out += parts + xtbs
    return out


def _linked(grd: str, text: str) -> tuple[list[str], list[str]]:
    base = pathlib.PurePosixPath(grd).parent
    return ([str(base / p) for p in PART.findall(text)], [str(base / x) for x in XTB.findall(text)])


def id_map(before: list[tuple[str, str]], after: list[tuple[str, str]]) -> dict[str, str]:
    """Old id → new id of every message whose id the rewrite changed, paired by document order."""
    if [n for n, _ in before] != [n for n, _ in after]:
        sys.exit("apply.sh: the rebranded grd's messages aren't the same as Chrome's; check rebrand_strings.py")
    ids: dict[str, str] = {}
    for (name, old), (_, new) in zip(before, after):
        if old != new and ids.setdefault(old, new) != new:
            sys.exit(f"apply.sh: {name}'s translations would go to two messages; check rebrand_strings.py")
    return ids


def apply(work: pathlib.Path, message_ids: Ids) -> None:
    """Rebrands the grd files under `work` and their translations; `message_ids` gives a grd's (name, id) in order."""
    for grd in GRDS:
        path = work / grd
        parts, xtbs = _linked(grd, _read(path))
        before = message_ids(path)
        for f in [grd] + parts:
            p = work / f
            _write(p, rebrand_grd(_read(p)))
        ids = id_map(before, message_ids(path))
        kept = {old for _, old in before} - set(ids)
        if clash := kept & set(ids.values()):
            sys.exit(f"apply.sh: a rebranded message has the id of another ({sorted(clash)[0]}); check rebrand_strings.py")
        for f in xtbs:
            p = work / f
            _write(p, rebrand_xtb(_read(p), ids))


def _read(p: pathlib.Path) -> str:
    return p.read_bytes().decode("utf-8")  # as it is: no newline translation


def _write(p: pathlib.Path, text: str) -> None:
    p.write_bytes(text.encode("utf-8"))


def grit_ids(src: pathlib.Path) -> Ids:
    """grit's own message ids (the ones it matches translations by), from the checkout's tools/grit."""
    sys.path.insert(0, str(src / "tools" / "grit"))
    from grit import grd_reader  # noqa: E402
    from grit.node import message  # noqa: E402

    def ids(grd: pathlib.Path) -> list[tuple[str, str]]:
        root = grd_reader.Parse(str(grd), skip_validation_checks=True)
        return [(n.attrs["name"], n.GetCliques()[0].GetId()) for n in root.Preorder()
                if isinstance(n, message.MessageNode)]
    return ids
