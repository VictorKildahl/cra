import CraCore
import Foundation
import Testing

struct PageCaptureFreezeTests {
    private func visibleHost(
        capturesBeyondViewport: Bool = true,
        isCreated: Bool = true,
        isClosed: Bool = false,
        isAgent: Bool = false,
        isWebKit: Bool = false,
        hasViewWindow: Bool = true,
        isWindowVisible: Bool = true,
        isWindowMiniaturized: Bool = false,
        windowAlpha: Double = 1.0,
        isParkedPeek: Bool = false,
        isHiddenInHierarchy: Bool = false,
        viewWidth: Double = 1362,
        viewHeight: Double = 980
    ) -> PageCaptureFreeze.HostVisibility {
        PageCaptureFreeze.HostVisibility(
            capturesBeyondViewport: capturesBeyondViewport,
            isCreated: isCreated,
            isClosed: isClosed,
            isAgent: isAgent,
            isWebKit: isWebKit,
            hasViewWindow: hasViewWindow,
            isWindowVisible: isWindowVisible,
            isWindowMiniaturized: isWindowMiniaturized,
            windowAlpha: windowAlpha,
            isParkedPeek: isParkedPeek,
            isHiddenInHierarchy: isHiddenInHierarchy,
            viewWidth: viewWidth,
            viewHeight: viewHeight
        )
    }

    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1834"))
    func capturesBeyondViewportRequiresExplicitBooleanTrue() {
        #expect(PageCaptureFreeze.capturesBeyondViewport(paramsJSON: #"{"format":"png","captureBeyondViewport":true}"#))
        #expect(PageCaptureFreeze.capturesBeyondViewport(paramsJSON: #"{"captureBeyondViewport":true,"clip":{"x":0,"y":0,"width":10,"height":10,"scale":1}}"#))
        #expect(!PageCaptureFreeze.capturesBeyondViewport(paramsJSON: #"{"format":"jpeg","captureBeyondViewport":false}"#))
        #expect(!PageCaptureFreeze.capturesBeyondViewport(paramsJSON: #"{"format":"png","clip":{"x":0,"y":0,"width":1,"height":1,"scale":1}}"#))
        #expect(!PageCaptureFreeze.capturesBeyondViewport(paramsJSON: #"{"captureBeyondViewport":1}"#))
        #expect(!PageCaptureFreeze.capturesBeyondViewport(paramsJSON: #"{"captureBeyondViewport":"true"}"#))
        #expect(!PageCaptureFreeze.capturesBeyondViewport(paramsJSON: "not-json"))
    }

    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1834"))
    func shouldFreezeOnlyOnVisibleNonAgentNonWebKitHosts() {
        #expect(PageCaptureFreeze.shouldFreeze(visibleHost()))
        #expect(!PageCaptureFreeze.shouldFreeze(visibleHost(capturesBeyondViewport: false)))
        #expect(!PageCaptureFreeze.shouldFreeze(visibleHost(isCreated: false)))
        #expect(!PageCaptureFreeze.shouldFreeze(visibleHost(isClosed: true)))
        #expect(!PageCaptureFreeze.shouldFreeze(visibleHost(isAgent: true)))
        #expect(!PageCaptureFreeze.shouldFreeze(visibleHost(isWebKit: true)))
        #expect(!PageCaptureFreeze.shouldFreeze(visibleHost(hasViewWindow: false)))
        #expect(!PageCaptureFreeze.shouldFreeze(visibleHost(isWindowVisible: false)))
        #expect(!PageCaptureFreeze.shouldFreeze(visibleHost(isWindowMiniaturized: true)))
        #expect(!PageCaptureFreeze.shouldFreeze(visibleHost(windowAlpha: 0)))
        #expect(!PageCaptureFreeze.shouldFreeze(visibleHost(windowAlpha: .nan)))
        #expect(!PageCaptureFreeze.shouldFreeze(visibleHost(isParkedPeek: true)))
        #expect(!PageCaptureFreeze.shouldFreeze(visibleHost(isHiddenInHierarchy: true)))
        #expect(!PageCaptureFreeze.shouldFreeze(visibleHost(viewWidth: 0)))
        #expect(!PageCaptureFreeze.shouldFreeze(visibleHost(viewHeight: 0)))
        #expect(!PageCaptureFreeze.shouldFreeze(visibleHost(viewWidth: .infinity)))
    }

    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1834"))
    func preCaptureAndRestoreBarrierRequestsNeverCaptureBeyondViewport() {
        #expect(!PageCaptureFreeze.capturesBeyondViewport(paramsJSON: PageCaptureFreeze.preCaptureParams))
        #expect(!PageCaptureFreeze.capturesBeyondViewport(paramsJSON: PageCaptureFreeze.restoreBarrierParams))
    }

    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1834"))
    func layerScaleAndImageDataDecodeHandleRetina1xAndMalformedPayloads() {
        #expect(PageCaptureFreeze.layerScale(pixelWidth: 2724, viewWidth: 1362, backingScale: 2) == 2.0)
        #expect(PageCaptureFreeze.layerScale(pixelWidth: 1362, viewWidth: 1362, backingScale: 1) == 1.0)
        #expect(PageCaptureFreeze.layerScale(pixelWidth: 0, viewWidth: 1362, backingScale: 2) == 2.0)
        #expect(PageCaptureFreeze.layerScale(pixelWidth: 0, viewWidth: 0, backingScale: 0) == 1.0)

        let bytes = Data([0x89, 0x50, 0x4E, 0x47])
        let json = #"{"data":"\#(bytes.base64EncodedString())"}"#
        #expect(PageCaptureFreeze.decodeImageData(fromJSON: json) == bytes)
        #expect(PageCaptureFreeze.decodeImageData(fromJSON: nil) == nil)
        #expect(PageCaptureFreeze.decodeImageData(fromJSON: "{}") == nil)
        #expect(PageCaptureFreeze.decodeImageData(fromJSON: #"{"data":""}"#) == nil)
        #expect(PageCaptureFreeze.decodeImageData(fromJSON: #"{"data":"%%%invalid%%%"}"#) == nil)
    }
}
