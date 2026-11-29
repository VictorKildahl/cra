import Foundation

/// Dates compared without Foundation's `<=` and `>=`.
///
/// Xcode 27.2's SDK back-deploys `Date <=` and `Date >=`: a call checks for macOS 27.2, then calls the new
/// Foundation symbols, which are weakly linked. A macOS 27.2 beta that reports 27.2 before its Foundation has
/// them calls address 0: 0.1.59 crashed opening the command bar there, and could in every other Date `<=`/`>=`.
/// `<` has been in Foundation all along, so these answer through it. `scripts/check-weak-imports.sh` (run by
/// scripts/build.sh) fails a build whose binaries call the new operators again.
public enum DateComparison {
    /// The mangled names of Foundation's `Date >=` and `Date <=`.
    public static let foundationOperatorSymbols = [
        "$s10Foundation4DateV2geoiySbAC_ACtFZ",
        "$s10Foundation4DateV2leoiySbAC_ACtFZ",
    ]
}

public extension Date {
    /// `self <= other`, without Foundation's `<=` (see `DateComparison`).
    @inlinable func isAtOrBefore(_ other: Date) -> Bool { !(other < self) }

    /// `self >= other`, without Foundation's `>=` (see `DateComparison`).
    @inlinable func isAtOrAfter(_ other: Date) -> Bool { !(self < other) }
}
