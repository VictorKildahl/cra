import CraCore
import Testing

/// A link dragged from another app onto a Cra window brings Cra forward in the cases Arc does (#1332): a drop that opens
/// a new tab in a window with no page does, a drop a page takes doesn't. Cra 0.1.67 had both the other way round.
struct LinkDropActivationTests {
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1332"))
    func fromAnotherAppAsArc() {
        #expect(LinkDropActivation.bringsCraForward(.emptyWindow, craIsActive: false))
        #expect(!LinkDropActivation.bringsCraForward(.page, craIsActive: false))
        #expect(!LinkDropActivation.bringsCraForward(.split, craIsActive: false))
        #expect(LinkDropActivation.refusesActivationWhilePageTakesIt(craIsActive: false))
    }

    /// A drag inside Cra (a link from one window's page to another's) leaves Cra in front: nothing is refused.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1332"), arguments: [LinkDropActivation.Target.emptyWindow, .page, .split])
    func insideCraNothingChanges(_ target: LinkDropActivation.Target) {
        #expect(LinkDropActivation.bringsCraForward(target, craIsActive: true))
        #expect(!LinkDropActivation.refusesActivationWhilePageTakesIt(craIsActive: true))
    }
}
