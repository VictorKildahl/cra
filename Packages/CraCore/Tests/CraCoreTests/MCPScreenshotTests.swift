import CraCore
import Foundation
import Testing

/// MCP's page_screenshot asks Chromium for the viewport as it is and scales the picture itself (#1180).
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
}
