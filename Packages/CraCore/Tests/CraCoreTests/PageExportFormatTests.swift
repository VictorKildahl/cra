import CraCore
import Foundation
import Testing

struct PageExportFormatTests {
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1060"))
    func htmlOnlyPreservesJavaScriptNewlineEscape() throws {
        let request = PageExportFormat.htmlOnly.request
        #expect(request.method == "Runtime.evaluate")
        let params = try #require(JSONSerialization.jsonObject(with: Data(request.params.utf8)) as? [String: Any])
        #expect(params["returnByValue"] as? Bool == true)
        #expect(params["expression"] as? String == #"'<!DOCTYPE html>\n'+document.documentElement.outerHTML"#)
    }

    @Test func singleFileCapturesAnMHTMLSnapshot() throws {
        let request = PageExportFormat.singleFile.request
        #expect(request.method == "Page.captureSnapshot")
        let params = try JSONDecoder().decode([String: String].self, from: Data(request.params.utf8))
        #expect(params == ["format": "mhtml"])
    }
}
