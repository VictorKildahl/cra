import CoreGraphics
import CraCore
import Foundation
import Testing

struct MCPScreenshotTests {
    /// A clip makes Chromium resize the page's view to the clip at its scale and emulate that scale until the capture
    /// returns; one that never returned left the page drawn at a third of its size in the top-left corner. The request
    /// carries no clip and no beyond-the-viewport capture, the two that make Chromium change the page.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1180"))
    func theRequestLeavesThePageAlone() {
        let params = MCPScreenshot.request
        #expect(params["clip"] == nil)
        #expect(params["captureBeyondViewport"] as? Bool == false)
        #expect(params["format"] as? String == "jpeg")
    }

    /// One image pixel is one CSS pixel up to 1280 on the long side, as before; the reporter's 1874 × 1132 viewport
    /// comes back 1280 × 773 and taps scale back by 1874 / 1280.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1180"))
    func theImageKeepsThePixelBudget() {
        #expect(MCPScreenshot.scale(width: 1874, height: 1132) == 1280.0 / 1874)
        #expect(MCPScreenshot.size(width: 1874, height: 1132) == CGSize(width: 1280, height: 773))
        #expect(MCPScreenshot.scale(width: 800, height: 600) == 1)
        #expect(MCPScreenshot.size(width: 800, height: 600) == CGSize(width: 800, height: 600))
        #expect(MCPScreenshot.size(width: 900, height: 2400) == CGSize(width: 480, height: 1280))
    }

    @Test func viewportRequestNeverClipsTheLivePage() {
        for format in [MCPScreenshot.Format.jpeg, .png] {
            for rescaling in [false, true] {
                let params = MCPScreenshot.viewportRequest(format: format, rescaling: rescaling)
                #expect(params["clip"] == nil)
                #expect(params["captureBeyondViewport"] as? Bool == false)
                #expect(params["format"] as? String == format.rawValue)
            }
        }
        #expect(MCPScreenshot.viewportRequest(format: .jpeg, rescaling: true)["quality"] as? Int == 92)
        #expect(MCPScreenshot.viewportRequest(format: .jpeg, rescaling: false)["quality"] as? Int == MCPScreenshot.jpegQuality)
        #expect(MCPScreenshot.viewportRequest(format: .png, rescaling: false)["quality"] == nil)
    }

    @Test func formatMetadataAndConstants() {
        #expect(MCPScreenshot.Format.jpeg.rawValue == "jpeg")
        #expect(MCPScreenshot.Format.jpeg.mimeType == "image/jpeg")
        #expect(MCPScreenshot.Format.png.rawValue == "png")
        #expect(MCPScreenshot.Format.png.mimeType == "image/png")

        #expect(MCPScreenshot.inlineMaxEdge == 1280)
        #expect(MCPScreenshot.inlineBase64Limit == 750_000)
        #expect(MCPScreenshot.exportMaxEdge == 16_384)
        #expect(MCPScreenshot.exportMaxPixels == 16_777_216)
        #expect(MCPScreenshot.jpegQuality == 75)
    }

    @Test func optionsComputedProperties() {
        let defaultOptions = MCPScreenshot.Options()
        #expect(defaultOptions.isInlineViewport)
        #expect(!defaultOptions.isExtended)

        let inlinePNG = MCPScreenshot.Options(target: .viewport, format: .png)
        #expect(inlinePNG.isInlineViewport)
        #expect(inlinePNG.isExtended)

        let inlineFullPage = MCPScreenshot.Options(target: .fullPage, format: .jpeg)
        #expect(!inlineFullPage.isInlineViewport)
        #expect(inlineFullPage.isExtended)

        let inlineRef = MCPScreenshot.Options(target: .ref("e-1"), format: .jpeg)
        #expect(!inlineRef.isInlineViewport)
        #expect(inlineRef.isExtended)

        let inlineSelector = MCPScreenshot.Options(target: .selector("#hero"), format: .jpeg)
        #expect(!inlineSelector.isInlineViewport)
        #expect(inlineSelector.isExtended)
    }

    /// A WebKit tab (a DRM site) answers Page.getLayoutMetrics and Page.captureScreenshot but not the
    /// Page.getFrameTree that reading devicePixelRatio needs, so a plain page_screenshot there failed once
    /// #1158 read the ratio for every capture. Only clipped captures use it; the viewport plan comes out
    /// the same whatever the ratio, so the viewport capture never asks.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1158"))
    func theViewportCaptureNeverAsksForTheDevicePixelRatio() throws {
        #expect(!MCPScreenshot.Options().needsDevicePixelRatio)
        #expect(!MCPScreenshot.Options(target: .viewport, format: .png).needsDevicePixelRatio)
        #expect(MCPScreenshot.Options(target: .fullPage).needsDevicePixelRatio)
        #expect(MCPScreenshot.Options(target: .ref("e-1")).needsDevicePixelRatio)
        #expect(MCPScreenshot.Options(target: .selector("#hero")).needsDevicePixelRatio)

        let viewport = CGRect(x: 0, y: 120, width: 1874, height: 1132)
        let atOne = try MCPScreenshot.plan(rect: viewport, dpr: 1, options: .init()).get()
        let atTwo = try MCPScreenshot.plan(rect: viewport, dpr: 2, options: .init()).get()
        #expect(atOne.imageScale == atTwo.imageScale)
        #expect(atOne.expectedWidth == atTwo.expectedWidth && atOne.expectedHeight == atTwo.expectedHeight)
        #expect(atOne.updatesScreenshotScale && atTwo.updatesScreenshotScale)
        let request = MCPScreenshot.viewportRequest(format: .jpeg, rescaling: true)
        #expect(request["clip"] == nil)
    }

    @Test func argumentValidationAndParsing() {
        #expect(MCPScreenshot.parse(["tabId": "t1"]) == MCPScreenshot.Options(target: .viewport, format: .jpeg))
        #expect(MCPScreenshot.parse(["tabId": "t1", "fullPage": false]) == MCPScreenshot.Options(target: .viewport, format: .jpeg))
        #expect(MCPScreenshot.parse(["tabId": "t1", "fullPage": true, "format": "png"]) == MCPScreenshot.Options(target: .fullPage, format: .png))
        #expect(MCPScreenshot.parse(["tabId": "t1", "ref": "e-42", "fullPage": false]) == MCPScreenshot.Options(target: .ref("e-42"), format: .jpeg))
        #expect(MCPScreenshot.parse(["tabId": "t1", "selector": "#hero", "format": "png"]) == MCPScreenshot.Options(target: .selector("#hero"), format: .png))
        #expect(MCPScreenshot.parse(["tabId": "t1", "ref": String(repeating: "a", count: 100)]) != nil)

        #expect(MCPScreenshot.problem(arguments: ["tabId": "t1", "ref": "e-1", "selector": "#a"]) == "Give one target: ref or selector.")
        #expect(MCPScreenshot.problem(arguments: ["tabId": "t1", "fullPage": true, "ref": "e-1"]) == "fullPage cannot be combined with ref or selector.")
        #expect(MCPScreenshot.problem(arguments: ["tabId": "t1", "fullPage": true, "selector": "#a"]) == "fullPage cannot be combined with ref or selector.")
        #expect(MCPScreenshot.problem(arguments: ["tabId": "t1", "ref": ""]) == "ref is not one page_snapshot returned.")
        #expect(MCPScreenshot.problem(arguments: ["tabId": "t1", "ref": String(repeating: "x", count: 101)]) == "ref is not one page_snapshot returned.")
        #expect(MCPScreenshot.problem(arguments: ["tabId": "t1", "selector": ""]) == "selector must be 1–2048 bytes.")
        #expect(MCPScreenshot.problem(arguments: ["tabId": "t1", "selector": String(repeating: "x", count: 2049)]) == "selector must be 1–2048 bytes.")
        #expect(MCPScreenshot.problem(arguments: ["tabId": "t1", "format": "webp"]) == "format must be one of jpeg, png.")
        #expect(MCPScreenshot.problem(arguments: ["tabId": "t1", "fullPage": 1]) == "fullPage must be true or false.")
        #expect(MCPScreenshot.parse(["tabId": "t1", "fullPage": true, "selector": "#a"]) == nil)
    }

    @Test func clipRectFromQuadAndScrollOffset() {
        let normal = MCPScreenshot.clipRect(quad: [10, 20, 110, 20, 110, 70, 10, 70], offsetX: 5, offsetY: 500)
        #expect(normal == CGRect(x: 15, y: 520, width: 100, height: 50))

        // Rotated quad resolves to its axis-aligned bounding box.
        let diamond = MCPScreenshot.clipRect(quad: [50, 0, 100, 50, 50, 100, 0, 50], offsetX: 0, offsetY: 10)
        #expect(diamond == CGRect(x: 0, y: 10, width: 100, height: 100))

        // Negative origin is clamped to 0 and width/height shrink to match the visible portion.
        let clipped = MCPScreenshot.clipRect(quad: [-20, -10, 80, -10, 80, 40, -20, 40], offsetX: 0, offsetY: 0)
        #expect(clipped == CGRect(x: 0, y: 0, width: 80, height: 40))

        // Entirely before the document origin, zero-sized, wrong length, or non-finite quads fail.
        #expect(MCPScreenshot.clipRect(quad: [-100, -50, -10, -50, -10, -10, -100, -10], offsetX: 0, offsetY: 0) == nil)
        #expect(MCPScreenshot.clipRect(quad: [10, 10, 10, 10, 10, 50, 10, 50], offsetX: 0, offsetY: 0) == nil)
        #expect(MCPScreenshot.clipRect(quad: [0, 0, 10, 0, 10, 10], offsetX: 0, offsetY: 0) == nil)
        #expect(MCPScreenshot.clipRect(quad: [0, 0, .nan, 0, 10, 10, 0, 10], offsetX: 0, offsetY: 0) == nil)
        #expect(MCPScreenshot.clipRect(quad: [0, 0, 10, 0, 10, 10, 0, 10], offsetX: .infinity, offsetY: 0) == nil)
    }

    @Test func planInlineViewportAndExtendedTargets() throws {
        // Default viewport smaller than 1280 stays 1:1 CSS pixels.
        let small = try MCPScreenshot.plan(
            rect: CGRect(x: 0, y: 120, width: 1000, height: 800),
            dpr: 2,
            options: MCPScreenshot.Options()
        ).get()
        #expect(small.clipX == 0 && small.clipY == 120)
        #expect(small.imageScale == 1)
        #expect(small.cdpScale == 0.5)
        #expect(small.expectedWidth == 1000 && small.expectedHeight == 800)
        #expect(!small.captureBeyondViewport)
        #expect(small.updatesScreenshotScale)

        // Default viewport wider than 1280 scales down to 1280 on the longest edge.
        let wide = try MCPScreenshot.plan(
            rect: CGRect(x: 0, y: 0, width: 1440, height: 900),
            dpr: 2,
            options: MCPScreenshot.Options()
        ).get()
        #expect(abs(wide.imageScale - (1280.0 / 1440.0)) < 1e-9)
        #expect(abs(wide.cdpScale - (1280.0 / 2880.0)) < 1e-9)
        #expect(wide.expectedWidth == 1280 && wide.expectedHeight == 800)
        #expect(!wide.captureBeyondViewport)
        #expect(wide.updatesScreenshotScale)

        // Inline element capture captures beyond viewport and never touches screenshotScale.
        let element = try MCPScreenshot.plan(
            rect: CGRect(x: 40, y: 1200, width: 640, height: 320),
            dpr: 2,
            options: MCPScreenshot.Options(target: .selector("#card"), format: .png)
        ).get()
        #expect(element.imageScale == 1)
        #expect(element.cdpScale == 0.5)
        #expect(element.captureBeyondViewport)
        #expect(!element.updatesScreenshotScale)

        // Non-finite or non-positive DPR falls back to 1, and subpixel targets clamp to >= 1 px.
        let tiny = try MCPScreenshot.plan(
            rect: CGRect(x: 0, y: 0, width: 0.2, height: 0.2),
            dpr: 0,
            options: MCPScreenshot.Options(target: .ref("e-1"))
        ).get()
        #expect(tiny.cdpScale == 1)
        #expect(tiny.expectedWidth == 1 && tiny.expectedHeight == 1)
    }

    @Test func planFullPageAndElementScalingAndSafetyCeilings() throws {
        // A full page comes back inline like a viewport, its longest side scaled to 1280, and never touches
        // screenshotScale. Nothing is exported to disk (Victor, 4 Dec 2026).
        let tall = try MCPScreenshot.plan(
            rect: CGRect(x: 0, y: 0, width: 1440, height: 5000),
            dpr: 2,
            options: MCPScreenshot.Options(target: .fullPage, format: .png)
        ).get()
        #expect(abs(tall.imageScale - 1280.0 / 5000.0) < 1e-9)
        #expect(abs(tall.cdpScale - 1280.0 / 10_000.0) < 1e-9)
        #expect(tall.expectedWidth == 369 && tall.expectedHeight == 1280)
        #expect(tall.captureBeyondViewport)
        #expect(!tall.updatesScreenshotScale)

        // An ultra-wide element is scaled the same way.
        let strip = try MCPScreenshot.plan(
            rect: CGRect(x: 0, y: 0, width: 10_000, height: 100),
            dpr: 2,
            options: MCPScreenshot.Options(target: .selector("#strip"), format: .png)
        ).get()
        #expect(abs(strip.imageScale - 0.128) < 1e-9)
        #expect(strip.expectedWidth == 1280 && strip.expectedHeight == 13)

        // CSS edge or area ceilings are refused for full-page and element captures.
        let tooTall = MCPScreenshot.plan(
            rect: CGRect(x: 0, y: 0, width: 1200, height: 16_385),
            dpr: 2,
            options: MCPScreenshot.Options(target: .fullPage, format: .jpeg)
        )
        if case .failure(let error) = tooTall {
            #expect(error.message.contains("16384"))
        } else {
            Issue.record("Expected edge ceiling failure")
        }

        let tooManyPixels = MCPScreenshot.plan(
            rect: CGRect(x: 0, y: 0, width: 4097, height: 4097),
            dpr: 1,
            options: MCPScreenshot.Options(target: .selector("#huge"), format: .png)
        )
        if case .failure = tooManyPixels {} else {
            Issue.record("Expected pixel ceiling failure")
        }

        // Empty or non-finite rectangles are rejected.
        for badRect in [
            CGRect(x: 0, y: 0, width: 0, height: 100),
            CGRect(x: 0, y: 0, width: 100, height: -10),
            CGRect(x: Double.nan, y: 0, width: 100, height: 100),
            CGRect(x: 0, y: 0, width: Double.infinity, height: 100),
        ] {
            if case .failure = MCPScreenshot.plan(rect: badRect, dpr: 2, options: MCPScreenshot.Options()) {} else {
                Issue.record("Expected failure for invalid rect \(badRect)")
            }
        }
    }

    @Test func cdpParamsAndInfoPayloads() throws {
        let viewportPlan = try MCPScreenshot.plan(
            rect: CGRect(x: 10, y: 20, width: 1000, height: 500),
            dpr: 2,
            options: MCPScreenshot.Options()
        ).get()
        let jpegParams = MCPScreenshot.cdpParams(plan: viewportPlan, format: .jpeg)
        #expect(jpegParams["format"] as? String == "jpeg")
        #expect(jpegParams["quality"] as? Int == 75)
        #expect(jpegParams["captureBeyondViewport"] as? Bool == false)
        let clip = try #require(jpegParams["clip"] as? [String: Double])
        #expect(clip == ["x": 10, "y": 20, "width": 1000, "height": 500, "scale": 0.5])

        let pngParams = MCPScreenshot.cdpParams(plan: viewportPlan, format: .png)
        #expect(pngParams["format"] as? String == "png")
        #expect(pngParams["quality"] == nil)

        // Exact inline viewport wording for 1:1 and scaled images (including PNG viewport).
        let unscaledInfo = MCPScreenshot.inlineInfo(plan: viewportPlan, options: MCPScreenshot.Options(target: .viewport, format: .png))
        #expect(unscaledInfo["width"] as? Int == 1000)
        #expect(unscaledInfo["height"] as? Int == 500)
        #expect(unscaledInfo["coordinates"] as? String == "x/y for page_click, page_hover, page_scroll, page_upload and page_drag are these image pixels (CSS pixels).")

        let scaledPlan = try MCPScreenshot.plan(
            rect: CGRect(x: 0, y: 0, width: 2560, height: 1280),
            dpr: 2,
            options: MCPScreenshot.Options()
        ).get()
        let scaledInfo = MCPScreenshot.inlineInfo(plan: scaledPlan, options: MCPScreenshot.Options(), actualSize: MCPScreenshot.ImageSize(width: 1279, height: 640))
        #expect(scaledInfo["width"] as? Int == 1279)
        #expect(scaledInfo["height"] as? Int == 640)
        #expect(scaledInfo["coordinates"] as? String == "x/y for page_click, page_hover, page_scroll, page_upload and page_drag are these image pixels; Cra scales them by 2.0 to CSS pixels.")

        // Non-viewport inline info explicitly warns against x/y use.
        let fullInfo = MCPScreenshot.inlineInfo(plan: scaledPlan, options: MCPScreenshot.Options(target: .fullPage))
        #expect(fullInfo["coordinates"] as? String == "Not for x/y input: this is a full-page screenshot. Take a viewport page_screenshot for page_click, page_hover, page_scroll, page_upload or page_drag x/y.")

        for target in [MCPScreenshot.Target.ref("e-1"), .selector("#card")] {
            let elemInfo = MCPScreenshot.inlineInfo(plan: viewportPlan, options: MCPScreenshot.Options(target: target))
            #expect(elemInfo["coordinates"] as? String == "Not for x/y input: this is an element screenshot. Take a viewport page_screenshot for page_click, page_hover, page_scroll, page_upload or page_drag x/y.")
        }
    }

    @Test func imageSizeParsesPNGAndJPEGHeaders() {
        func makePNG(width: UInt32, height: UInt32, ihdrLength: UInt32 = 13) -> Data {
            var bytes: [UInt8] = [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]
            for value in [ihdrLength] {
                bytes.append(contentsOf: [UInt8((value >> 24) & 0xFF), UInt8((value >> 16) & 0xFF), UInt8((value >> 8) & 0xFF), UInt8(value & 0xFF)])
            }
            bytes.append(contentsOf: [0x49, 0x48, 0x44, 0x52]) // IHDR
            for value in [width, height] {
                bytes.append(contentsOf: [UInt8((value >> 24) & 0xFF), UInt8((value >> 16) & 0xFF), UInt8((value >> 8) & 0xFF), UInt8(value & 0xFF)])
            }
            bytes.append(contentsOf: [8, 6, 0, 0, 0]) // rest of IHDR
            return Data(bytes)
        }

        func makeJPEG(marker: UInt8, width: UInt16, height: UInt16, withAppSegment: Bool = true) -> Data {
            var bytes: [UInt8] = [0xFF, 0xD8]
            if withAppSegment {
                // APP0 segment with 4 payload bytes (length = 6) + fill 0xFF byte before SOF.
                bytes.append(contentsOf: [0xFF, 0xE0, 0x00, 0x06, 0x4A, 0x46, 0x49, 0x46, 0xFF])
            }
            bytes.append(contentsOf: [
                0xFF, marker,
                0x00, 0x0B, // length = 11
                0x08,       // precision
                UInt8(height >> 8), UInt8(height & 0xFF),
                UInt8(width >> 8), UInt8(width & 0xFF),
                0x01, 0x01, 0x11, 0x00,
            ])
            bytes.append(contentsOf: [0xFF, 0xD9])
            return Data(bytes)
        }

        let png = makePNG(width: 1920, height: 1080)
        #expect(MCPScreenshot.imageSize(of: png, format: .png) == MCPScreenshot.ImageSize(width: 1920, height: 1080))
        #expect(MCPScreenshot.imageSize(of: png, format: .jpeg) == nil)
        #expect(MCPScreenshot.imageSize(of: makePNG(width: 0, height: 100), format: .png) == nil)
        #expect(MCPScreenshot.imageSize(of: makePNG(width: 100, height: 100, ihdrLength: 12), format: .png) == nil)
        #expect(MCPScreenshot.imageSize(of: png.prefix(23), format: .png) == nil)

        for marker: UInt8 in [0xC0, 0xC1, 0xC2] {
            let jpeg = makeJPEG(marker: marker, width: 1280, height: 720)
            #expect(MCPScreenshot.imageSize(of: jpeg, format: .jpeg) == MCPScreenshot.ImageSize(width: 1280, height: 720))
            #expect(MCPScreenshot.imageSize(of: jpeg, format: .png) == nil)
        }

        // Data slices with non-zero startIndex still parse cleanly.
        let prefixed = Data([0x00, 0x01, 0x02]) + makeJPEG(marker: 0xC0, width: 640, height: 480, withAppSegment: false)
        #expect(MCPScreenshot.imageSize(of: prefixed.dropFirst(3), format: .jpeg) == MCPScreenshot.ImageSize(width: 640, height: 480))

        // Corrupt, zero-dimension, truncated, and SOS-without-SOF JPEGs are rejected.
        #expect(MCPScreenshot.imageSize(of: Data(), format: .jpeg) == nil)
        #expect(MCPScreenshot.imageSize(of: makeJPEG(marker: 0xC0, width: 0, height: 480), format: .jpeg) == nil)
        #expect(MCPScreenshot.imageSize(of: Data([0xFF, 0xD8, 0xFF, 0xDA, 0x00, 0x08, 0, 0, 0, 0, 0, 0]), format: .jpeg) == nil)
        #expect(MCPScreenshot.imageSize(of: Data([0xFF, 0xD8, 0xFF, 0xC0, 0x00, 0x10, 0x08]), format: .jpeg) == nil)
    }

    @Test func captureGuardedRefusesDocumentChangeBeforeCapture() async {
        var captureCalled = false
        var exportWritten = false
        do {
            _ = try await MCPScreenshot.captureGuarded(
                expectedDocument: "loader-1",
                currentDocument: { "loader-2" },
                capture: { captureCalled = true; return "base64" },
                finish: { _ in exportWritten = true; return "exported" }
            )
            Issue.record("Expected captureGuarded to refuse a document change before capture")
        } catch let error as MCPScreenshot.PlanError {
            #expect(error.message == MCPScreenshot.documentChangedMessage)
        } catch {
            Issue.record("Unexpected error: \(error)")
        }
        #expect(!captureCalled)
        #expect(!exportWritten)
    }

    @Test func captureGuardedRefusesDocumentChangeDuringCaptureWithoutExporting() async {
        var checks = 0
        var captureCalled = false
        var exportWritten = false
        do {
            _ = try await MCPScreenshot.captureGuarded(
                expectedDocument: "loader-1",
                currentDocument: {
                    checks += 1
                    return checks == 1 ? "loader-1" : "loader-2"
                },
                capture: { captureCalled = true; return "base64" },
                finish: { _ in exportWritten = true; return "exported" }
            )
            Issue.record("Expected captureGuarded to refuse a document change during capture")
        } catch let error as MCPScreenshot.PlanError {
            #expect(error.message == MCPScreenshot.documentChangedMessage)
        } catch {
            Issue.record("Unexpected error: \(error)")
        }
        #expect(checks == 2)
        #expect(captureCalled)
        #expect(!exportWritten)
    }

    @Test func captureGuardedCompletesWhenDocumentMatchesOrUnchecked() async throws {
        var checks = 0
        let matched = try await MCPScreenshot.captureGuarded(
            expectedDocument: "loader-1",
            currentDocument: { checks += 1; return "loader-1" },
            capture: { "payload" },
            finish: { "saved:" + $0 }
        )
        #expect(checks == 2)
        #expect(matched == "saved:payload")

        var viewportChecks = 0
        let viewport = try await MCPScreenshot.captureGuarded(
            expectedDocument: nil,
            currentDocument: { viewportChecks += 1; return "loader-9" },
            capture: { "viewport" },
            finish: { "inline:" + $0 }
        )
        #expect(viewportChecks == 0)
        #expect(viewport == "inline:viewport")
    }

    @Test func viewportCropKeepsInViewportElementsOffCDPClip() {
        let viewport = CGSize(width: 1200, height: 800)
        let inside = MCPScreenshot.viewportCrop(quad: [100, 200, 300, 200, 300, 320, 100, 320], viewportSize: viewport)
        #expect(inside == CGRect(x: 100, y: 200, width: 200, height: 120))
        // Sub-pixel rounding right at the viewport edge is clamped inside rather than falling back to CDP clip.
        let edge = MCPScreenshot.viewportCrop(quad: [-0.25, 0, 1200.25, 0, 1200.25, 800.25, -0.25, 800.25], viewportSize: viewport)
        #expect(edge == CGRect(x: 0, y: 0, width: 1200, height: 800))
        // Elements extending beyond the viewport return nil so capture falls back to beyond-viewport clip.
        #expect(MCPScreenshot.viewportCrop(quad: [0, 700, 200, 700, 200, 900, 0, 900], viewportSize: viewport) == nil)
        #expect(MCPScreenshot.viewportCrop(quad: [-10, 0, 100, 0, 100, 100, -10, 100], viewportSize: viewport) == nil)
        #expect(MCPScreenshot.viewportCrop(quad: [10, 10, 10, 10, 10, 10, 10, 10], viewportSize: viewport) == nil)
    }

    @Test func captureGuardedInvokesRestoreOnlyWhenCaptureThrows() async {
        struct CaptureTimeout: Error {}
        var restored = false
        var exportWritten = false
        do {
            _ = try await MCPScreenshot.captureGuarded(
                expectedDocument: "loader-1",
                currentDocument: { "loader-1" },
                capture: { throw CaptureTimeout() },
                onCaptureFailure: { restored = true },
                finish: { _ in exportWritten = true; return "ok" }
            )
            Issue.record("Expected capture timeout to propagate")
        } catch is CaptureTimeout {
        } catch {
            Issue.record("Unexpected error: \(error)")
        }
        #expect(restored)
        #expect(!exportWritten)

        // Pre-capture document mismatch never starts capture, so restore is not called.
        var preRestore = false
        do {
            _ = try await MCPScreenshot.captureGuarded(
                expectedDocument: "loader-1",
                currentDocument: { "loader-2" },
                capture: { "payload" },
                onCaptureFailure: { preRestore = true },
                finish: { $0 }
            )
        } catch {}
        #expect(!preRestore)
    }

    @Test func captureGuardedRefusesViewportScrollOrResizeDuringElementCrop() async throws {
        let initial = MCPScreenshot.ViewportState(pageX: 0, pageY: 500, clientWidth: 1200, clientHeight: 800)

        var preCaptureCalled = false
        var preExportWritten = false
        do {
            _ = try await MCPScreenshot.captureGuarded(
                expectedDocument: "loader-1",
                currentDocument: { "loader-1" },
                expectedViewport: initial,
                currentViewport: { MCPScreenshot.ViewportState(pageX: 0, pageY: 620, clientWidth: 1200, clientHeight: 800) },
                capture: { preCaptureCalled = true; return "base64" },
                finish: { _ in preExportWritten = true; return "exported" }
            )
            Issue.record("Expected pre-capture scroll to be refused")
        } catch let error as MCPScreenshot.PlanError {
            #expect(error.message == MCPScreenshot.viewportChangedMessage)
        }
        #expect(!preCaptureCalled)
        #expect(!preExportWritten)

        var viewportChecks = 0
        var duringExportWritten = false
        do {
            _ = try await MCPScreenshot.captureGuarded(
                expectedDocument: "loader-1",
                currentDocument: { "loader-1" },
                expectedViewport: initial,
                currentViewport: {
                    viewportChecks += 1
                    return viewportChecks == 1
                        ? initial
                        : MCPScreenshot.ViewportState(pageX: 0, pageY: 540, clientWidth: 1200, clientHeight: 800)
                },
                capture: { "base64" },
                finish: { _ in duringExportWritten = true; return "exported" }
            )
            Issue.record("Expected mid-capture scroll to be refused")
        } catch let error as MCPScreenshot.PlanError {
            #expect(error.message == MCPScreenshot.viewportChangedMessage)
        }
        #expect(viewportChecks == 2)
        #expect(!duringExportWritten)

        let stable = try await MCPScreenshot.captureGuarded(
            expectedDocument: "loader-1",
            currentDocument: { "loader-1" },
            expectedViewport: initial,
            currentViewport: { MCPScreenshot.ViewportState(pageX: 0, pageY: 500.25, clientWidth: 1200, clientHeight: 800) },
            capture: { "ok-payload" },
            finish: { "done:" + $0 }
        )
        #expect(stable == "done:ok-payload")
    }

    @Test func nativeResolutionOptionsConstantsAndParsing() {
        #expect(MCPScreenshot.nativeMaxEdge == 16_384)
        #expect(MCPScreenshot.nativeMaxPixels == 16_777_216)

        let nativeViewport = MCPScreenshot.Options(target: .viewport, format: .png, nativeResolution: true)
        #expect(nativeViewport.isInlineViewport)
        #expect(nativeViewport.isExtended)
        #expect(!nativeViewport.needsDevicePixelRatio)

        let nativeViewportJPEG = MCPScreenshot.Options(target: .viewport, format: .jpeg, nativeResolution: true)
        #expect(nativeViewportJPEG.isInlineViewport)
        #expect(nativeViewportJPEG.isExtended)
        #expect(!nativeViewportJPEG.needsDevicePixelRatio)

        let nativeFullPage = MCPScreenshot.Options(target: .fullPage, format: .png, nativeResolution: true)
        #expect(!nativeFullPage.isInlineViewport)
        #expect(nativeFullPage.isExtended)
        #expect(nativeFullPage.needsDevicePixelRatio)

        #expect(MCPScreenshot.Options(target: .ref("e-1"), format: .png, nativeResolution: true).needsDevicePixelRatio)
        #expect(MCPScreenshot.Options(target: .selector("#hero"), format: .png, nativeResolution: true).needsDevicePixelRatio)

        // Parsing defaults format to png when nativeResolution=true, jpeg otherwise, and preserves explicit format.
        #expect(MCPScreenshot.parse(["tabId": "t1", "nativeResolution": true]) == MCPScreenshot.Options(target: .viewport, format: .png, nativeResolution: true))
        #expect(MCPScreenshot.parse(["tabId": "t1", "nativeResolution": false]) == MCPScreenshot.Options(target: .viewport, format: .jpeg, nativeResolution: false))
        #expect(MCPScreenshot.parse(["tabId": "t1", "nativeResolution": true, "format": "jpeg"]) == MCPScreenshot.Options(target: .viewport, format: .jpeg, nativeResolution: true))
        #expect(MCPScreenshot.parse(["tabId": "t1", "nativeResolution": true, "format": "png"]) == MCPScreenshot.Options(target: .viewport, format: .png, nativeResolution: true))
        #expect(MCPScreenshot.parse(["tabId": "t1", "fullPage": true, "nativeResolution": true]) == MCPScreenshot.Options(target: .fullPage, format: .png, nativeResolution: true))
        #expect(MCPScreenshot.parse(["tabId": "t1", "selector": "#hero", "nativeResolution": true]) == MCPScreenshot.Options(target: .selector("#hero"), format: .png, nativeResolution: true))
        #expect(MCPScreenshot.parse(["tabId": "t1", "ref": "e-9", "nativeResolution": true, "format": "jpeg"]) == MCPScreenshot.Options(target: .ref("e-9"), format: .jpeg, nativeResolution: true))

        #expect(MCPScreenshot.problem(arguments: ["tabId": "t1", "nativeResolution": "yes"]) == "nativeResolution must be true or false.")
        #expect(MCPScreenshot.problem(arguments: ["tabId": "t1", "nativeResolution": 1]) == "nativeResolution must be true or false.")
        #expect(MCPScreenshot.parse(["tabId": "t1", "nativeResolution": 1]) == nil)
    }

    @Test func validateNativeSizeEnforcesEdgeAndPixelBounds() {
        #expect(MCPScreenshot.validateNativeSize(MCPScreenshot.ImageSize(width: 1, height: 1)) == nil)
        #expect(MCPScreenshot.validateNativeSize(MCPScreenshot.ImageSize(width: 4096, height: 4096)) == nil)
        #expect(MCPScreenshot.validateNativeSize(MCPScreenshot.ImageSize(width: 16_384, height: 1024)) == nil)

        #expect(MCPScreenshot.validateNativeSize(MCPScreenshot.ImageSize(width: 0, height: 100)) != nil)
        #expect(MCPScreenshot.validateNativeSize(MCPScreenshot.ImageSize(width: 100, height: 0)) != nil)

        let overEdge = MCPScreenshot.validateNativeSize(MCPScreenshot.ImageSize(width: 16_385, height: 10))
        #expect(overEdge?.message.contains("16384") == true)
        #expect(overEdge?.message.contains("ref or selector") == true)
        #expect(overEdge?.message.contains("omit nativeResolution") == true)

        #expect(MCPScreenshot.validateNativeSize(MCPScreenshot.ImageSize(width: 10, height: 16_385)) != nil)

        let overPixels = MCPScreenshot.validateNativeSize(MCPScreenshot.ImageSize(width: 4097, height: 4097))
        #expect(overPixels?.message.contains("16 MP") == true)
        #expect(overPixels?.message.contains("ref or selector") == true)
        #expect(overPixels?.message.contains("omit nativeResolution") == true)
    }

    @Test func planNativeResolutionAndCeilings() throws {
        // Native viewport scales by DPR with cdpScale = 1.0 and does not cap at 1280.
        let vp2x = try MCPScreenshot.plan(
            rect: CGRect(x: 0, y: 0, width: 700, height: 400),
            dpr: 2,
            options: MCPScreenshot.Options(target: .viewport, format: .png, nativeResolution: true)
        ).get()
        #expect(vp2x.cdpScale == 1.0)
        #expect(vp2x.imageScale == 2.0)
        #expect(vp2x.expectedWidth == 1400 && vp2x.expectedHeight == 800)
        #expect(!vp2x.captureBeyondViewport)
        #expect(vp2x.updatesScreenshotScale)

        let vpLarge1x = try MCPScreenshot.plan(
            rect: CGRect(x: 0, y: 0, width: 1874, height: 1132),
            dpr: 1,
            options: MCPScreenshot.Options(target: .viewport, format: .png, nativeResolution: true)
        ).get()
        #expect(vpLarge1x.cdpScale == 1.0)
        #expect(vpLarge1x.imageScale == 1.0)
        #expect(vpLarge1x.expectedWidth == 1874 && vpLarge1x.expectedHeight == 1132)

        // Element & fullPage native captures preserve cdpScale = 1.0 and stay bounded.
        let elem = try MCPScreenshot.plan(
            rect: CGRect(x: 10, y: 20, width: 640, height: 320),
            dpr: 2,
            options: MCPScreenshot.Options(target: .selector("#hero"), format: .png, nativeResolution: true)
        ).get()
        #expect(elem.cdpScale == 1.0)
        #expect(elem.imageScale == 2.0)
        #expect(elem.expectedWidth == 1280 && elem.expectedHeight == 640)
        #expect(elem.captureBeyondViewport)
        #expect(!elem.updatesScreenshotScale)

        let fullOK = try MCPScreenshot.plan(
            rect: CGRect(x: 0, y: 0, width: 1440, height: 2500),
            dpr: 2,
            options: MCPScreenshot.Options(target: .fullPage, format: .png, nativeResolution: true)
        ).get()
        #expect(fullOK.cdpScale == 1.0)
        #expect(fullOK.expectedWidth == 2880 && fullOK.expectedHeight == 5000)

        // Native edge & area rejections even when CSS dimensions are within 16,384 / 16 MP.
        if case .failure(let edgeErr) = MCPScreenshot.plan(
            rect: CGRect(x: 0, y: 0, width: 9000, height: 500),
            dpr: 2,
            options: MCPScreenshot.Options(target: .fullPage, format: .png, nativeResolution: true)
        ) {
            #expect(edgeErr.message.contains("16384"))
        } else {
            Issue.record("Expected native edge ceiling failure")
        }

        if case .failure(let areaErr) = MCPScreenshot.plan(
            rect: CGRect(x: 0, y: 0, width: 1440, height: 3000),
            dpr: 2,
            options: MCPScreenshot.Options(target: .fullPage, format: .png, nativeResolution: true)
        ) {
            #expect(areaErr.message.contains("16 MP"))
        } else {
            Issue.record("Expected native area ceiling failure")
        }

        // CSS bounds still enforced on non-viewport targets, and huge viewport rectangles never trap.
        if case .failure = MCPScreenshot.plan(
            rect: CGRect(x: 0, y: 0, width: 4097, height: 4097),
            dpr: 1,
            options: MCPScreenshot.Options(target: .fullPage, format: .png, nativeResolution: true)
        ) {} else {
            Issue.record("Expected CSS area ceiling failure")
        }

        if case .failure(let hugeErr) = MCPScreenshot.plan(
            rect: CGRect(x: 0, y: 0, width: 1e30, height: 100),
            dpr: 2,
            options: MCPScreenshot.Options(target: .viewport, format: .png, nativeResolution: true)
        ) {
            #expect(hugeErr.message.contains("16384") && !hugeErr.message.contains("16385×16385"))
        } else {
            Issue.record("Expected huge viewport failure without trapping")
        }

        // Extreme rect values at/near Double(Int.max) and overflow products fail cleanly without trapping or synthetic dimensions.
        for (rect, dpr): (CGRect, Double) in [
            (CGRect(x: 0, y: 0, width: Double(Int.max), height: 100), 1),
            (CGRect(x: 0, y: 0, width: Double(Int.max).nextDown, height: 100), 1),
            (CGRect(x: 0, y: 0, width: Double.greatestFiniteMagnitude, height: 100), 1),
            (CGRect(x: 0, y: 0, width: 10_000, height: 100), 1e308),
        ] {
            if case .failure(let error) = MCPScreenshot.plan(
                rect: rect,
                dpr: dpr,
                options: MCPScreenshot.Options(target: .viewport, format: .png, nativeResolution: true)
            ) {
                #expect(error.message.contains("16384") && !error.message.contains("16385×16385"))
            } else {
                Issue.record("Expected extreme rect \(rect) at dpr \(dpr) to fail cleanly")
            }
        }
    }

    @Test func resolvedPlanHandlesFractionalCSSWidths() throws {
        let opts = MCPScreenshot.Options(target: .viewport, format: .png, nativeResolution: true)
        let fracPlan = try MCPScreenshot.plan(rect: CGRect(x: 0, y: 0, width: 100.5, height: 50), dpr: 1, options: opts).get()

        // At 2x Retina, 100.5 CSS px renders at 201 backing pixels -> scale 2.0.
        let resolved2x = MCPScreenshot.resolvedPlan(fracPlan, actualSize: MCPScreenshot.ImageSize(width: 201, height: 100), options: opts)
        #expect(resolved2x.imageScale == 2.0)
        #expect(resolved2x.expectedWidth == 201 && resolved2x.expectedHeight == 100)

        // At 1x when actual backing width truncates to 100 vs rounded 101, scale reflects 100 / 100.5.
        let resolved1xTruncated = MCPScreenshot.resolvedPlan(fracPlan, actualSize: MCPScreenshot.ImageSize(width: 100, height: 50), options: opts)
        #expect(abs(resolved1xTruncated.imageScale - (100.0 / 100.5)) < 1e-12)
        #expect(resolved1xTruncated.expectedWidth == 100 && resolved1xTruncated.expectedHeight == 50)

        // At 1x matching rounded CSS size (101 x 50), imageScale snaps cleanly to 1.0.
        let resolved1xRounded = MCPScreenshot.resolvedPlan(fracPlan, actualSize: MCPScreenshot.ImageSize(width: 101, height: 50), options: opts)
        #expect(resolved1xRounded.imageScale == 1.0)
    }

    @Test func viewportScalePrecedenceAndViewportNativePrecheck() {
        #expect(MCPScreenshot.viewportScale(configured: 4, windowBacking: 2, screenBacking: 1) == 4)
        #expect(MCPScreenshot.viewportScale(configured: nil, windowBacking: 2, screenBacking: 1) == 2)
        #expect(MCPScreenshot.viewportScale(configured: nil, windowBacking: nil, screenBacking: 3) == 3)
        #expect(MCPScreenshot.viewportScale(configured: nil, windowBacking: nil, screenBacking: nil) == 1)

        // Non-finite, zero, and negative candidates fall through to the next valid candidate or 1.
        #expect(MCPScreenshot.viewportScale(configured: 0, windowBacking: -2, screenBacking: 2) == 2)
        #expect(MCPScreenshot.viewportScale(configured: .nan, windowBacking: .infinity, screenBacking: 0) == 1)
        #expect(MCPScreenshot.viewportScale(configured: -.infinity, windowBacking: nil, screenBacking: -1) == 1)

        // Pre-capture viewport check rejects 4096x4096 @4x (16384x16384 = 256 MP) before CDP capture.
        let result = MCPScreenshot.plan(
            rect: CGRect(x: 0, y: 0, width: 4096, height: 4096),
            dpr: MCPScreenshot.viewportScale(configured: 4, windowBacking: nil, screenBacking: 2),
            options: MCPScreenshot.Options(target: .viewport, format: .png, nativeResolution: true)
        )
        if case .failure(let error) = result {
            #expect(error.message.contains("16384×16384 px") && error.message.contains("16 MP"))
        } else {
            Issue.record("Expected 4096x4096@4x native viewport plan to fail pre-capture")
        }
    }

    @Test func resolvedPlanAndInlineInfoForRetinaScales() throws {
        let opts = MCPScreenshot.Options(target: .viewport, format: .png, nativeResolution: true)

        // 1x display: actualSize matches CSS size -> imageScale = 1.0
        let plan1x = try MCPScreenshot.plan(rect: CGRect(x: 0, y: 0, width: 1280, height: 800), dpr: 1, options: opts).get()
        let resolved1x = MCPScreenshot.resolvedPlan(plan1x, actualSize: MCPScreenshot.ImageSize(width: 1280, height: 800), options: opts)
        #expect(resolved1x.imageScale == 1.0)
        #expect(resolved1x.expectedWidth == 1280 && resolved1x.expectedHeight == 800)
        let info1x = MCPScreenshot.inlineInfo(plan: resolved1x, options: opts, actualSize: MCPScreenshot.ImageSize(width: 1280, height: 800))
        #expect(info1x["width"] as? Int == 1280 && info1x["height"] as? Int == 800)
        #expect(info1x["coordinates"] as? String == "x/y for page_click, page_hover, page_scroll, page_upload and page_drag are these image pixels (CSS pixels).")

        // 2x Retina (viewport did not pre-fetch DPR, so plan started with dpr=1)
        let plan2xPre = try MCPScreenshot.plan(rect: CGRect(x: 0, y: 0, width: 700, height: 400), dpr: 1, options: opts).get()
        let resolved2x = MCPScreenshot.resolvedPlan(plan2xPre, actualSize: MCPScreenshot.ImageSize(width: 1400, height: 800), options: opts)
        #expect(resolved2x.imageScale == 2.0)
        #expect(resolved2x.expectedWidth == 1400 && resolved2x.expectedHeight == 800)
        #expect(resolved2x.updatesScreenshotScale)
        let info2x = MCPScreenshot.inlineInfo(plan: resolved2x, options: opts, actualSize: MCPScreenshot.ImageSize(width: 1400, height: 800))
        #expect(info2x["width"] as? Int == 1400 && info2x["height"] as? Int == 800)
        #expect(info2x["coordinates"] as? String == "x/y for page_click, page_hover, page_scroll, page_upload and page_drag are these image pixels; Cra scales them by 0.5 to CSS pixels.")

        // 3x Retina
        let plan3xPre = try MCPScreenshot.plan(rect: CGRect(x: 0, y: 0, width: 390, height: 844), dpr: 1, options: opts).get()
        let resolved3x = MCPScreenshot.resolvedPlan(plan3xPre, actualSize: MCPScreenshot.ImageSize(width: 1170, height: 2532), options: opts)
        #expect(resolved3x.imageScale == 3.0)
        #expect(resolved3x.expectedWidth == 1170 && resolved3x.expectedHeight == 2532)
        let info3x = MCPScreenshot.inlineInfo(plan: resolved3x, options: opts, actualSize: MCPScreenshot.ImageSize(width: 1170, height: 2532))
        #expect(info3x["width"] as? Int == 1170 && info3x["height"] as? Int == 2532)
        #expect(info3x["coordinates"] as? String == "x/y for page_click, page_hover, page_scroll, page_upload and page_drag are these image pixels; Cra scales them by \(1.0 / 3.0) to CSS pixels.")

        // Non-viewport or default options return plan unchanged.
        let fullPlan = try MCPScreenshot.plan(rect: CGRect(x: 0, y: 0, width: 500, height: 500), dpr: 2, options: MCPScreenshot.Options(target: .fullPage, format: .png, nativeResolution: true)).get()
        #expect(MCPScreenshot.resolvedPlan(fullPlan, actualSize: MCPScreenshot.ImageSize(width: 999, height: 999), options: MCPScreenshot.Options(target: .fullPage, format: .png, nativeResolution: true)) == fullPlan)
        #expect(MCPScreenshot.resolvedPlan(plan1x, actualSize: MCPScreenshot.ImageSize(width: 0, height: 800), options: opts) == plan1x)
    }

    @Test func validatePayloadChecksLimitAndActionableErrors() {
        let defaultPNG = MCPScreenshot.Options(target: .viewport, format: .png, nativeResolution: false)
        let defaultJPEG = MCPScreenshot.Options(target: .viewport, format: .jpeg, nativeResolution: false)
        let nativePNG = MCPScreenshot.Options(target: .viewport, format: .png, nativeResolution: true)
        let nativeJPEG = MCPScreenshot.Options(target: .viewport, format: .jpeg, nativeResolution: true)

        for opts in [defaultPNG, defaultJPEG, nativePNG, nativeJPEG] {
            #expect(MCPScreenshot.validatePayload(base64ByteCount: MCPScreenshot.inlineBase64Limit - 1, options: opts) == nil)
        }

        #expect(MCPScreenshot.validatePayload(base64ByteCount: MCPScreenshot.inlineBase64Limit, options: defaultPNG) == "Screenshot exceeds the inline response limit. Use format=\"jpeg\" or a smaller element.")
        #expect(MCPScreenshot.validatePayload(base64ByteCount: MCPScreenshot.inlineBase64Limit, options: defaultJPEG) == "Screenshot exceeds the response limit. Capture a smaller element with ref or selector.")

        let nativePNGErr = MCPScreenshot.validatePayload(base64ByteCount: MCPScreenshot.inlineBase64Limit, options: nativePNG)
        #expect(nativePNGErr?.contains("inline response limit") == true)
        #expect(nativePNGErr?.contains("format=\"jpeg\"") == true)
        #expect(nativePNGErr?.contains("ref or selector") == true)
        #expect(nativePNGErr?.contains("omit nativeResolution") == true)

        let nativeJPEGErr = MCPScreenshot.validatePayload(base64ByteCount: MCPScreenshot.inlineBase64Limit + 100, options: nativeJPEG)
        #expect(nativeJPEGErr?.contains("inline response limit") == true)
        #expect(nativeJPEGErr?.contains("ref or selector") == true)
        #expect(nativeJPEGErr?.contains("omit nativeResolution") == true)
    }

    @Test func canPassThroughEncodedImageMatchesExactSizeAndBudget() {
        let size = MCPScreenshot.ImageSize(width: 1280, height: 720)
        let larger = MCPScreenshot.ImageSize(width: 2560, height: 1440)
        let zero = MCPScreenshot.ImageSize(width: 0, height: 720)

        #expect(MCPScreenshot.canPassThroughEncodedImage(hasCrop: false, actualSize: size, targetSize: size, format: .jpeg, base64ByteCount: 120_000))
        #expect(!MCPScreenshot.canPassThroughEncodedImage(hasCrop: false, actualSize: size, targetSize: size, format: .jpeg, base64ByteCount: MCPScreenshot.inlineBase64Limit))
        #expect(MCPScreenshot.canPassThroughEncodedImage(hasCrop: false, actualSize: size, targetSize: size, format: .png, base64ByteCount: MCPScreenshot.inlineBase64Limit))
        #expect(!MCPScreenshot.canPassThroughEncodedImage(hasCrop: true, actualSize: size, targetSize: size, format: .jpeg, base64ByteCount: 100_000))
        #expect(!MCPScreenshot.canPassThroughEncodedImage(hasCrop: false, actualSize: larger, targetSize: size, format: .jpeg, base64ByteCount: 100_000))
        #expect(!MCPScreenshot.canPassThroughEncodedImage(hasCrop: false, actualSize: zero, targetSize: zero, format: .jpeg, base64ByteCount: 100))
    }

    @Test func saveToFileValidationParsingAndExportMetadata() throws {
        // Validation rejects non-boolean values and accepts booleans.
        #expect(MCPScreenshot.problem(arguments: ["saveToFile": "true"]) == "saveToFile must be true or false.")
        #expect(MCPScreenshot.problem(arguments: ["saveToFile": 1]) == "saveToFile must be true or false.")
        #expect(MCPScreenshot.problem(arguments: ["saveToFile": true]) == nil)
        #expect(MCPScreenshot.problem(arguments: ["saveToFile": true, "nativeResolution": true, "format": "png"]) == nil)

        // Parsing preserves saveToFile and marks it as extended (120s timeout).
        let retinaFile = try #require(MCPScreenshot.parse(["nativeResolution": true, "saveToFile": true]))
        #expect(retinaFile.saveToFile && retinaFile.nativeResolution && retinaFile.format == .png && retinaFile.isExtended)
        let defaultFile = try #require(MCPScreenshot.parse(["saveToFile": true]))
        #expect(defaultFile.saveToFile && !defaultFile.nativeResolution && defaultFile.format == .jpeg && defaultFile.isExtended)

        // saveToFile bypasses the 750 KB inline base64 cap, while inline nativeResolution hints saveToFile=true.
        #expect(MCPScreenshot.validatePayload(base64ByteCount: 4_000_000, options: retinaFile) == nil)
        let inlineNative = MCPScreenshot.Options(target: .viewport, format: .png, nativeResolution: true, saveToFile: false)
        let inlineErr = try #require(MCPScreenshot.validatePayload(base64ByteCount: MCPScreenshot.inlineBase64Limit, options: inlineNative))
        #expect(inlineErr.contains("saveToFile=true"))

        // Export byte limit checks empty, valid, max, and over-max payloads.
        #expect(MCPScreenshot.validateExportBytes(0) != nil)
        #expect(MCPScreenshot.validateExportBytes(1_200_000) == nil)
        #expect(MCPScreenshot.validateExportBytes(MCPScreenshot.exportMaxBytes) == nil)
        #expect(MCPScreenshot.validateExportBytes(MCPScreenshot.exportMaxBytes + 1) != nil)

        // Filename and metadata formatting.
        #expect(MCPScreenshot.exportFilename(format: .png, id: "abc") == "abc.png")
        #expect(MCPScreenshot.exportFilename(format: .jpeg, id: "abc") == "abc.jpg")
        let plan = try MCPScreenshot.plan(rect: CGRect(x: 0, y: 0, width: 1280, height: 800), dpr: 2, options: retinaFile).get()
        let info = MCPScreenshot.fileExportInfo(
            plan: plan,
            options: retinaFile,
            actualSize: MCPScreenshot.ImageSize(width: 2560, height: 1600),
            path: "/tmp/mcp-exports/abc.png",
            bytes: 1_234_567
        )
        #expect(info["path"] as? String == "/tmp/mcp-exports/abc.png")
        #expect(info["bytes"] as? Int == 1_234_567)
        #expect(info["format"] as? String == "png")
        #expect(info["width"] as? Int == 2560 && info["height"] as? Int == 1600)
        #expect((info["coordinates"] as? String)?.contains("0.5") == true)
    }
}
