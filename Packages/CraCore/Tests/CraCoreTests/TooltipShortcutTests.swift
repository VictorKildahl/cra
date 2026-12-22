@testable import CraCore
import Testing

struct TooltipShortcutTests {
    @Test func aShortcutAtTheEndBecomesKeycaps() {
        #expect(TooltipShortcut.split("Copy URL (⇧⌘C)") == ("Copy URL", ["⇧", "⌘", "C"]))
        #expect(TooltipShortcut.split("Go Back (⌘←)") == ("Go Back", ["⌘", "←"]))
        #expect(TooltipShortcut.split("Close Tab") == ("Close Tab", []))
    }

    /// Only " (" and ")" were read, so a Chinese or Japanese tip showed its shortcut as text (PR #2390).
    @Test func fullWidthBracketsHoldAShortcutToo() {
        #expect(TooltipShortcut.split("拷贝网址（⇧⌘C）") == ("拷贝网址", ["⇧", "⌘", "C"]))
        #expect(TooltipShortcut.split("新規タブ （⌘T）") == ("新規タブ", ["⌘", "T"]), "a space before them goes too")
    }

    @Test func bracketsAroundWordsStayInTheText() {
        for tip in ["Tabs (3)", "Personal (Default)", "标签页（3）", "Archive (⌘ and a long name)", "拷贝网址（⇧⌘C)", ")", "）", ""] {
            #expect(TooltipShortcut.split(tip) == (tip, []))
        }
    }
}
