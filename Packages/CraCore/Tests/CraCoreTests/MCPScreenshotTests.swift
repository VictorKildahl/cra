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
        #expect(MCPScreenshot.Format.jpeg.fileExtension == "jpg")
        #expect(MCPScreenshot.Format.png.rawValue == "png")
        #expect(MCPScreenshot.Format.png.mimeType == "image/png")
        #expect(MCPScreenshot.Format.png.fileExtension == "png")

        #expect(MCPScreenshot.inlineMaxEdge == 1280)
        #expect(MCPScreenshot.inlineBase64Limit == 750_000)
        #expect(MCPScreenshot.exportMaxEdge == 16_384)
        #expect(MCPScreenshot.exportMaxPixels == 16_777_216)
        #expect(MCPScreenshot.exportByteLimit == 16_777_216)
        #expect(MCPScreenshot.jpegQuality == 75)
    }

    @Test func optionsComputedProperties() {
        let defaultOptions = MCPScreenshot.Options()
        #expect(defaultOptions.isInlineViewport)
        #expect(!defaultOptions.isExtended)

        let inlinePNG = MCPScreenshot.Options(target: .viewport, format: .png, export: false)
        #expect(inlinePNG.isInlineViewport)
        #expect(inlinePNG.isExtended)

        let exportedViewport = MCPScreenshot.Options(target: .viewport, format: .jpeg, export: true)
        #expect(!exportedViewport.isInlineViewport)
        #expect(exportedViewport.isExtended)

        let inlineFullPage = MCPScreenshot.Options(target: .fullPage, format: .jpeg, export: false)
        #expect(!inlineFullPage.isInlineViewport)
        #expect(inlineFullPage.isExtended)

        let inlineRef = MCPScreenshot.Options(target: .ref("e-1"), format: .jpeg, export: false)
        #expect(!inlineRef.isInlineViewport)
        #expect(inlineRef.isExtended)

        let inlineSelector = MCPScreenshot.Options(target: .selector("#hero"), format: .jpeg, export: false)
        #expect(!inlineSelector.isInlineViewport)
        #expect(inlineSelector.isExtended)
    }

    @Test func argumentValidationAndParsing() {
        #expect(MCPScreenshot.parse(["tabId": "t1"]) == MCPScreenshot.Options(target: .viewport, format: .jpeg, export: false))
        #expect(MCPScreenshot.parse(["tabId": "t1", "fullPage": false]) == MCPScreenshot.Options(target: .viewport, format: .jpeg, export: false))
        #expect(MCPScreenshot.parse(["tabId": "t1", "fullPage": true, "format": "png", "export": true]) == MCPScreenshot.Options(target: .fullPage, format: .png, export: true))
        #expect(MCPScreenshot.parse(["tabId": "t1", "ref": "e-42", "fullPage": false]) == MCPScreenshot.Options(target: .ref("e-42"), format: .jpeg, export: false))
        #expect(MCPScreenshot.parse(["tabId": "t1", "selector": "#hero", "format": "png"]) == MCPScreenshot.Options(target: .selector("#hero"), format: .png, export: false))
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
        #expect(MCPScreenshot.problem(arguments: ["tabId": "t1", "export": 1]) == "export must be true or false.")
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
        #expect(!small.scaledDown)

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
        #expect(!wide.scaledDown)

        // Inline element capture captures beyond viewport and never touches screenshotScale.
        let element = try MCPScreenshot.plan(
            rect: CGRect(x: 40, y: 1200, width: 640, height: 320),
            dpr: 2,
            options: MCPScreenshot.Options(target: .selector("#card"), format: .png, export: false)
        ).get()
        #expect(element.imageScale == 1)
        #expect(element.cdpScale == 0.5)
        #expect(element.captureBeyondViewport)
        #expect(!element.updatesScreenshotScale)
        #expect(!element.scaledDown)

        // Non-finite or non-positive DPR falls back to 1, and subpixel targets clamp to >= 1 px.
        let tiny = try MCPScreenshot.plan(
            rect: CGRect(x: 0, y: 0, width: 0.2, height: 0.2),
            dpr: 0,
            options: MCPScreenshot.Options(target: .ref("e-1"))
        ).get()
        #expect(tiny.cdpScale == 1)
        #expect(tiny.expectedWidth == 1 && tiny.expectedHeight == 1)
    }

    @Test func planExportScalingAndSafetyCeilings() throws {
        // Exported element fits at native Retina DPR without downscaling.
        let retina = try MCPScreenshot.plan(
            rect: CGRect(x: 10, y: 20, width: 400, height: 300),
            dpr: 2,
            options: MCPScreenshot.Options(target: .selector("#card"), format: .png, export: true)
        ).get()
        #expect(retina.imageScale == 2)
        #expect(retina.cdpScale == 1)
        #expect(retina.expectedWidth == 800 && retina.expectedHeight == 600)
        #expect(retina.captureBeyondViewport)
        #expect(!retina.updatesScreenshotScale)
        #expect(!retina.scaledDown)

        // Exported tall page scales down to stay inside the 16 MP area cap.
        let tall = try MCPScreenshot.plan(
            rect: CGRect(x: 0, y: 0, width: 1440, height: 5000),
            dpr: 2,
            options: MCPScreenshot.Options(target: .fullPage, format: .png, export: true)
        ).get()
        let expectedAreaScale = sqrt(MCPScreenshot.exportMaxPixels / (1440.0 * 5000.0))
        #expect(abs(tall.imageScale - expectedAreaScale) < 1e-9)
        #expect(abs(tall.cdpScale - expectedAreaScale / 2.0) < 1e-9)
        #expect(tall.scaledDown)
        #expect(!tall.updatesScreenshotScale)
        #expect(Double(tall.expectedWidth) * Double(tall.expectedHeight) <= MCPScreenshot.exportMaxPixels + 20_000)

        // Exported ultra-wide strip scales down to stay inside the 16,384 px edge cap.
        let strip = try MCPScreenshot.plan(
            rect: CGRect(x: 0, y: 0, width: 10_000, height: 100),
            dpr: 2,
            options: MCPScreenshot.Options(target: .selector("#strip"), format: .png, export: true)
        ).get()
        #expect(abs(strip.imageScale - 1.6384) < 1e-9)
        #expect(strip.expectedWidth == 16_384)
        #expect(strip.scaledDown)

        // CSS edge or area ceilings are refused for non-viewport or exported captures.
        let tooTall = MCPScreenshot.plan(
            rect: CGRect(x: 0, y: 0, width: 1200, height: 16_385),
            dpr: 2,
            options: MCPScreenshot.Options(target: .fullPage, format: .jpeg, export: false)
        )
        if case .failure(let error) = tooTall {
            #expect(error.message.contains("16384"))
        } else {
            Issue.record("Expected edge ceiling failure")
        }

        let tooManyPixels = MCPScreenshot.plan(
            rect: CGRect(x: 0, y: 0, width: 4097, height: 4097),
            dpr: 1,
            options: MCPScreenshot.Options(target: .viewport, format: .png, export: true)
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
        let unscaledInfo = MCPScreenshot.inlineInfo(plan: viewportPlan, options: MCPScreenshot.Options(target: .viewport, format: .png, export: false))
        #expect(unscaledInfo["width"] as? Int == 1000)
        #expect(unscaledInfo["height"] as? Int == 500)
        #expect(unscaledInfo["coordinates"] as? String == "x/y for page_click, page_hover and page_scroll are these image pixels (CSS pixels).")

        let scaledPlan = try MCPScreenshot.plan(
            rect: CGRect(x: 0, y: 0, width: 2560, height: 1280),
            dpr: 2,
            options: MCPScreenshot.Options()
        ).get()
        let scaledInfo = MCPScreenshot.inlineInfo(plan: scaledPlan, options: MCPScreenshot.Options(), actualSize: MCPScreenshot.ImageSize(width: 1279, height: 640))
        #expect(scaledInfo["width"] as? Int == 1279)
        #expect(scaledInfo["height"] as? Int == 640)
        #expect(scaledInfo["coordinates"] as? String == "x/y for page_click, page_hover and page_scroll are these image pixels; Cra scales them by 2.0 to CSS pixels.")

        // Non-viewport inline info explicitly warns against x/y use.
        let fullInfo = MCPScreenshot.inlineInfo(plan: scaledPlan, options: MCPScreenshot.Options(target: .fullPage))
        #expect(fullInfo["coordinates"] as? String == "Not for x/y input: this is a full-page screenshot. Take a viewport page_screenshot for page_click, page_hover or page_scroll x/y.")

        for target in [MCPScreenshot.Target.ref("e-1"), .selector("#card")] {
            let elemInfo = MCPScreenshot.inlineInfo(plan: viewportPlan, options: MCPScreenshot.Options(target: target))
            #expect(elemInfo["coordinates"] as? String == "Not for x/y input: this is an element screenshot. Take a viewport page_screenshot for page_click, page_hover or page_scroll x/y.")
        }

        // Export metadata rounds scale to 3 decimal places.
        let exportPlan = try MCPScreenshot.plan(
            rect: CGRect(x: 0, y: 0, width: 1440, height: 5000),
            dpr: 2,
            options: MCPScreenshot.Options(target: .fullPage, format: .png, export: true)
        ).get()
        let exported = MCPScreenshot.exportInfo(
            path: "/tmp/mcp-exports/shot.png",
            size: MCPScreenshot.ImageSize(width: 2198, height: 7632),
            bytes: 123_456,
            format: .png,
            plan: exportPlan
        )
        #expect(exported["path"] as? String == "/tmp/mcp-exports/shot.png")
        #expect(exported["width"] as? Int == 2198)
        #expect(exported["height"] as? Int == 7632)
        #expect(exported["bytes"] as? Int == 123_456)
        #expect(exported["mimeType"] as? String == "image/png")
        #expect(exported["scale"] as? Double == (exportPlan.imageScale * 1000).rounded() / 1000)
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
}
