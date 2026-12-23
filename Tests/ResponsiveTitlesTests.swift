import AppKit
import Foundation
import Observation

private var passed = 0

private func expect(_ condition: @autoclosure () -> Bool, _ message: String, line: Int = #line) {
    guard condition() else {
        fputs("FAIL line \(line): \(message)\n", stderr)
        exit(1)
    }
    passed += 1
}

enum CraLog {
    static func note(_ message: String) {}
}

@MainActor
enum TidyTabsService {
    static var fakeModel = false
}

@MainActor @Observable
private final class MockModelAvailability {
    var status = false
    @ObservationIgnored var reads = 0
    var modelAvailable: Bool {
        reads += 1
        return status
    }
}

@MainActor
private func pumpMainRunLoop() {
    RunLoop.main.run(until: Date().addingTimeInterval(0.02))
}

@MainActor
private func testOffByDefaultNeverInitializesOrMeasures() {
    let window = NSWindow(contentRect: NSRect(x: -2000, y: -2000, width: 320, height: 240),
                          styleMask: [.titled], backing: .buffered, defer: false)
    let row = NSView(frame: NSRect(x: 0, y: 0, width: 180, height: 32))
    window.contentView?.addSubview(row)

    var state = ResponsiveTitleRow()
    let font = NSFont.systemFont(ofSize: 13)
    var widthCalls = 0
    var applyCalls = 0

    // Repeated apply and layout passes while off skip trailing layout and leave ResponsiveTitles uninitialized.
    for _ in 0..<3 {
        state.refresh(enabled: false,
                      title: "Foundation Models | Apple Developer Documentation",
                      page: "https://example.invalid/1",
                      font: font,
                      row: row,
                      width: {
                          widthCalls += 1
                          return TabRowTrailing.layout(rowWidth: row.bounds.width, textX: 34, controls: []).textWidth
                      },
                      apply: { _ in applyCalls += 1 })
    }
    state.forget(row)
    ResponsiveTitles.sharedIfInitialized?.resizeBegan(window)
    ResponsiveTitles.sharedIfInitialized?.resizeEnded(window)

    expect(!state.active, "off row must remain inactive")
    expect(widthCalls == 0, "off row must not measure trailing controls, got \(widthCalls)")
    expect(applyCalls == 0, "off row must not apply responsive title, got \(applyCalls)")
    expect(ResponsiveTitles.sharedIfInitialized == nil, "ResponsiveTitles.shared must stay uninitialized while off")

    // Live-resize notifications do nothing because no observers were added while off.
    NotificationCenter.default.post(name: NSWindow.willStartLiveResizeNotification, object: window)
    NotificationCenter.default.post(name: NSWindow.didEndLiveResizeNotification, object: window)
    pumpMainRunLoop()
    expect(ResponsiveTitles.sharedIfInitialized == nil,
           "live-resize notifications must not initialize ResponsiveTitles while off")

    // An enabled row before its first layout (width 0) also avoids initializing ResponsiveTitles.
    state.refresh(enabled: true,
                  title: "Foundation Models | Apple Developer Documentation",
                  page: "https://example.invalid/1",
                  font: font,
                  row: row,
                  width: {
                      widthCalls += 1
                      return 0
                  },
                  apply: { _ in applyCalls += 1 })
    expect(widthCalls == 1, "enabled row should query width once, got \(widthCalls)")
    expect(applyCalls == 0, "zero-width row should not apply, got \(applyCalls)")
    expect(!state.active, "zero-width row must stay inactive")
    expect(ResponsiveTitles.sharedIfInitialized == nil,
           "zero-width row must not initialize ResponsiveTitles")
}

@MainActor
private func testEnableThenDisableAndRetireCleanup() {
    let window = NSWindow(contentRect: NSRect(x: -2000, y: -2000, width: 320, height: 240),
                          styleMask: [.titled], backing: .buffered, defer: false)
    let row = NSView(frame: NSRect(x: 0, y: 0, width: 160, height: 32))
    window.contentView?.addSubview(row)

    let fullTitle = "Foundation Models | Apple Developer Documentation"
    let font = NSFont.systemFont(ofSize: 13)
    var state = ResponsiveTitleRow()
    var widthCalls = 0
    var applyCalls = 0
    var shown = fullTitle

    let expectedWidth = TabRowTrailing.layout(rowWidth: row.bounds.width, textX: 34, controls: []).textWidth
    state.refresh(enabled: true,
                  title: fullTitle,
                  page: "https://example.invalid/1",
                  font: font,
                  row: row,
                  width: {
                      widthCalls += 1
                      return expectedWidth
                  },
                  apply: { text in
                      applyCalls += 1
                      shown = text
                  })

    expect(state.active, "enabled row with positive width must become active")
    expect(widthCalls == 1, "enabled row should compute width once, got \(widthCalls)")
    expect(applyCalls == 1, "enabled row should apply initial text once, got \(applyCalls)")
    expect(ResponsiveTitles.sharedIfInitialized != nil, "enabled row must initialize ResponsiveTitles")
    expect(ResponsiveTitles.shared.measuredWidth(of: row) == Double(expectedWidth),
           "measuredWidth should record the row's resting width")

    // Once initialized, live-resize notifications are observed.
    NotificationCenter.default.post(name: NSWindow.willStartLiveResizeNotification, object: window)
    pumpMainRunLoop()
    expect(ResponsiveTitles.shared.debugReadout("resize").contains("resizing=1"),
           "live resize start should mark ResponsiveTitles as resizing")
    NotificationCenter.default.post(name: NSWindow.didEndLiveResizeNotification, object: window)
    pumpMainRunLoop()
    expect(ResponsiveTitles.shared.debugReadout("resize").contains("resizing=0"),
           "live resize end should clear resizing")

    // Turning off after previously being on restores the full title, forgets the row, and skips trailing layout.
    shown = "Foundation Models"
    widthCalls = 0
    applyCalls = 0
    state.refresh(enabled: false,
                  title: fullTitle,
                  page: "https://example.invalid/1",
                  font: font,
                  row: row,
                  width: {
                      widthCalls += 1
                      return expectedWidth
                  },
                  apply: { text in
                      applyCalls += 1
                      shown = text
                  })
    expect(!state.active, "disabling must clear active flag")
    expect(widthCalls == 0, "disabling must skip trailing-control layout, got \(widthCalls)")
    expect(applyCalls == 1 && shown == fullTitle, "disabling must restore full title, got \(shown)")
    expect(ResponsiveTitles.shared.measuredWidth(of: row) == nil, "disabling must forget the row")

    // Subsequent refreshes while off do no work.
    state.refresh(enabled: false,
                  title: fullTitle,
                  page: "https://example.invalid/1",
                  font: font,
                  row: row,
                  width: {
                      widthCalls += 1
                      return expectedWidth
                  },
                  apply: { _ in applyCalls += 1 })
    expect(widthCalls == 0 && applyCalls == 1, "repeated off refresh must be a no-op")

    // Collapsing width to 0 while enabled also forgets the row and restores the full title.
    state.refresh(enabled: true,
                  title: fullTitle,
                  page: "https://example.invalid/1",
                  font: font,
                  row: row,
                  width: { expectedWidth },
                  apply: { shown = $0 })
    expect(state.active && ResponsiveTitles.shared.measuredWidth(of: row) != nil, "re-enabling must register row")
    shown = "Foundation Models"
    state.refresh(enabled: true,
                  title: fullTitle,
                  page: "https://example.invalid/1",
                  font: font,
                  row: row,
                  width: { 0 },
                  apply: { shown = $0 })
    expect(!state.active, "zero width must clear active flag")
    expect(shown == fullTitle, "zero width must restore full title")
    expect(ResponsiveTitles.shared.measuredWidth(of: row) == nil, "zero width must forget the row")

    // Retiring an active row forgets it; retiring again is a no-op.
    state.refresh(enabled: true,
                  title: fullTitle,
                  page: "https://example.invalid/1",
                  font: font,
                  row: row,
                  width: { expectedWidth },
                  apply: { shown = $0 })
    expect(state.active && ResponsiveTitles.shared.measuredWidth(of: row) != nil, "row should be active before retire")
    state.forget(row)
    expect(!state.active && ResponsiveTitles.shared.measuredWidth(of: row) == nil, "retire must forget an active row")
    state.forget(row)
    expect(!state.active, "repeated retire must stay inactive")
}

private final class ObservedFlag: @unchecked Sendable {
    var fired = false
}

@MainActor
private func testShortCircuitSkipsObservableModelReadWhenSwitchIsOff() {
    let service = MockModelAvailability()
    let firedWhenOff = ObservedFlag()
    withObservationTracking {
        let responsiveSwitch = false
        let responsiveModel = responsiveSwitch && service.modelAvailable
        expect(!responsiveModel, "responsiveModel must be false when switch is off")
    } onChange: {
        firedWhenOff.fired = true
    }
    expect(service.reads == 0, "modelAvailable must not be read when switch is off, got \(service.reads)")
    service.status = true
    expect(!firedWhenOff.fired, "changing model status must not invalidate observation when switch is off")

    let firedWhenOn = ObservedFlag()
    withObservationTracking {
        let responsiveSwitch = true
        let responsiveModel = responsiveSwitch && service.modelAvailable
        expect(responsiveModel, "responsiveModel must read modelAvailable when switch is on")
    } onChange: {
        firedWhenOn.fired = true
    }
    expect(service.reads == 1, "modelAvailable must be read once when switch is on, got \(service.reads)")
    service.status = false
    expect(firedWhenOn.fired, "changing model status must invalidate observation when switch is on")
}

@main
struct ResponsiveTitlesTests {
    @MainActor
    static func main() {
        _ = NSApplication.shared
        testOffByDefaultNeverInitializesOrMeasures()
        testEnableThenDisableAndRetireCleanup()
        testShortCircuitSkipsObservableModelReadWhenSwitchIsOff()
        print("ResponsiveTitlesTests: \(passed) checks passed")
    }
}
