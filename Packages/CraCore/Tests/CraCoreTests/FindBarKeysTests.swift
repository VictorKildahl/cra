import CraCore
import Testing

/// The find bar drawn in the browser window (#1927) keeps the keyboard as it did in a window of its own.
struct FindBarKeysTests {
    @Test func aPageThatLoadsUnderTheBarDoesNotTakeItsKeys() {
        #expect(FindBarKeys.barKeeps(fromItsOwnPage: true, onPress: false))
    }

    @Test func aPressOnThePageTakesThem() {
        #expect(!FindBarKeys.barKeeps(fromItsOwnPage: true, onPress: true))
    }

    @Test func anotherPageSuchAsAPeekTakesThem() {
        #expect(!FindBarKeys.barKeeps(fromItsOwnPage: false, onPress: false))
    }

    @Test func tabStaysInTheBar() {
        #expect(!FindBarKeys.tabLeavesField(buttonTakesKeys: false))
        #expect(FindBarKeys.tabLeavesField(buttonTakesKeys: true))
    }
}
