import CraCore
import CoreGraphics
import Foundation
import Testing

struct MCPProtocolTests {
    /// A page_upload click that opened alert() still turns chooser interception off (#1058 review).
    @Test func cleanupPassesAnOpenDialog() {
        #expect(MCPProtocol.passesOpenDialog("Page.handleJavaScriptDialog", cleanup: false))
        #expect(MCPProtocol.passesOpenDialog("Page.setInterceptFileChooserDialog", cleanup: true))
        // Turning it on is input, which waits for the dialog like every other call.
        #expect(!MCPProtocol.passesOpenDialog("Page.setInterceptFileChooserDialog", cleanup: false))
        for method in ["Runtime.evaluate", "Input.dispatchMouseEvent", "DOM.setFileInputFiles"] {
            #expect(!MCPProtocol.passesOpenDialog(method, cleanup: true))
        }
    }

    @Test func actionableWaitNeedsASelector() {
        let args = ["tabId": "id", "state": "actionable"]
        #expect(!MCPProtocol.validate(name: "page_wait", arguments: args))
        #expect(MCPProtocol.validate(name: "page_wait", arguments: ["tabId": "id", "selector": "#go", "state": "actionable"]))
        #expect(!MCPProtocol.validate(name: "page_wait", arguments: ["tabId": "id", "selector": "#go", "state": "unknown"]))
    }

    @Test func toolArguments() {
        #expect(MCPProtocol.validate(name: "tabs_list", arguments: [:]))
        #expect(!MCPProtocol.validate(name: "tabs_list", arguments: ["extra": "x"]))
        #expect(MCPProtocol.validate(name: "tabs_search", arguments: ["query": "example"]))
        #expect(MCPProtocol.validate(name: "tabs_search", arguments: ["query": "example", "space": "Personal", "folder": "Research", "section": "today", "limit": 10]))
        #expect(MCPProtocol.validate(name: "tabs_search", arguments: ["query": "example", "section": "TODAY"]))
        #expect(MCPProtocol.problem(name: "tabs_search", arguments: ["query": "   "]) == "query must not be empty.")
        // A string that is too long says so, not that it isn't a string.
        #expect(MCPProtocol.problem(name: "tab_update", arguments: ["tabId": "id", "title": String(repeating: "a", count: 200_000)]) == "title is over 100 KB, more than Cra takes in one argument.")
        #expect(MCPProtocol.problem(name: "tab_update", arguments: ["tabId": "id", "title": 5]) == "title must be a string.")
        // Names agents give the sidebar are one plain line.
        #expect(MCPProtocol.label("\u{202E}\u{1B}[2Jevil\nname\u{2066}") == "[2Jevil name")
        #expect(MCPProtocol.label("\u{061C}\u{200E}safe\u{200F}👩‍💻") == "safe👩‍💻")
        #expect(MCPProtocol.label("  Research  ") == "Research")
        #expect(MCPProtocol.label("Café 日本 👩‍💻") == "Café 日本 👩‍💻")
        #expect(MCPProtocol.label(String(repeating: "x", count: 500)).count == 200)
        #expect(MCPProtocol.label("\t\r\n").isEmpty)
        #expect(MCPProtocol.unknownTab.contains("tabs_list") && !MCPProtocol.unknownTab.contains("profile"))
        #expect(MCPProtocol.problem(name: "tabs_search", arguments: ["query": String(repeating: "a", count: 257)]) == "query must be at most 256 characters.")
        #expect(!MCPProtocol.validate(name: "tabs_search", arguments: ["query": "example", "section": "recent"]))
        #expect(MCPProtocol.problem(name: "tabs_search", arguments: ["query": "example", "section": "recent"]) == "section must be one of favorites, pinned or today.")
        #expect(!MCPProtocol.validate(name: "tabs_search", arguments: ["query": "example", "limit": 0]))
        #expect(!MCPProtocol.validate(name: "unknown", arguments: [:]))
        #expect(!MCPProtocol.validate(name: "page_read", arguments: [:]))
        #expect(!MCPProtocol.validate(name: "page_read", arguments: ["tabId": 42]))
        #expect(MCPProtocol.validate(name: "page_read", arguments: ["tabId": "id"]))
        #expect(!MCPProtocol.validate(name: "page_navigate", arguments: ["tabId": "id"]))
        #expect(MCPProtocol.validate(name: "page_navigate", arguments: ["tabId": "id", "url": "https://example.com"]))
        #expect(MCPProtocol.validate(name: "page_evaluate", arguments: ["tabId": "id", "expression": "document.title"]))
    }

    @Test func fieldReadArguments() throws {
        #expect(MCPProtocol.validate(name: "page_read", arguments: ["tabId": "id", "ref": "e-1"]))
        #expect(MCPProtocol.problem(name: "page_read", arguments: ["tabId": "id", "ref": "e-1", "offset": 0]) == "offset doesn't go with ref.")
        for ref in ["", String(repeating: "x", count: 101)] {
            #expect(MCPProtocol.problem(name: "page_read", arguments: ["tabId": "id", "ref": ref]) == "ref is not one page_snapshot returned.")
        }
        let tool = try #require(MCPProtocol.tools.first { $0["name"] as? String == "page_read" })
        let schema = try #require(tool["inputSchema"] as? [String: Any])
        let properties = try #require(schema["properties"] as? [String: [String: Any]])
        #expect(properties["ref"]?["maxLength"] as? Int == 100)
        #expect(properties["ref"]?["description"] as? String != nil)
        #expect(properties["offset"]?["type"] as? String == "integer")
        #expect(properties["selector"]?["type"] as? String == "string")
        #expect(properties["selector"]?["maxLength"] as? Int == 2048)
        #expect(properties["selector"]?["description"] as? String != nil)
        #expect(MCPProtocol.validate(name: "page_read", arguments: ["tabId": "id", "selector": "#article"]))
        #expect(MCPProtocol.validate(name: "page_read", arguments: ["tabId": "id", "selector": "#article", "offset": 20_000]))
        #expect(MCPProtocol.problem(name: "page_read", arguments: ["tabId": "id", "ref": "e-1", "selector": "#article"]) == "Give one target: ref or selector.")
        #expect(MCPProtocol.problem(name: "page_read", arguments: ["tabId": "id", "ref": "e-1", "selector": "#article", "offset": 0]) == "Give one target: ref or selector.")
        #expect(MCPProtocol.problem(name: "page_read", arguments: ["tabId": "id", "selector": ""]) == "selector must be 1–2048 bytes.")
        #expect(MCPProtocol.problem(name: "page_read", arguments: ["tabId": "id", "selector": String(repeating: "a", count: 2049)]) == "selector must be 1–2048 bytes.")
        #expect(MCPProtocol.problem(name: "page_read", arguments: ["tabId": "id", "selector": "a" + String(repeating: "é", count: 1024)]) == "selector must be 1–2048 bytes.")
        #expect(MCPProtocol.problem(name: "page_read", arguments: ["tabId": "id", "selector": 42]) == "selector must be a string.")
    }

    /// Two agents, each with windowless pages: a page is its connection's alone (only it lists and closes it), so
    /// one agent's eight refused the other's first, and the refusal's advice (tabs_list, tab_close) found nothing to free.
    @Test func eachConnectionHasItsOwnEightWindowlessPages() {
        let first = UUID(), second = UUID()
        let eight = Array(repeating: first, count: MCPProtocol.windowlessLimit)
        #expect(MCPProtocol.windowlessRefusal(owner: second, owners: eight) == nil, "one agent's pages must not refuse another's")
        #expect(MCPProtocol.windowlessRefusal(owner: first, owners: eight)?.contains("tab_close") == true)
        #expect(MCPProtocol.windowlessRefusal(owner: first, owners: eight.dropLast()) == nil)
        // The second agent's pages count for it alone: seven of its own still leave it one.
        let both = eight + Array(repeating: second, count: MCPProtocol.windowlessLimit - 1)
        #expect(MCPProtocol.windowlessRefusal(owner: second, owners: both) == nil)
        #expect(MCPProtocol.windowlessRefusal(owner: second, owners: both + [second]) != nil)
        #expect(MCPProtocol.windowlessRefusal(owner: first, owners: []) == nil)
    }

    @Test func windowlessPagesStopAtTwentyFourAcrossConnections() {
        // Three agents with eight each fill Cra's 24: a fourth is refused, and told the pages aren't its own.
        let full = (0..<3).flatMap { _ in Array(repeating: UUID(), count: MCPProtocol.windowlessLimit) }
        #expect(full.count == MCPProtocol.windowlessTotalLimit)
        let refusal = MCPProtocol.windowlessRefusal(owner: UUID(), owners: full)
        #expect(refusal?.contains("Other agents") == true, "the 25th page is refused")
        #expect(MCPProtocol.windowlessRefusal(owner: UUID(), owners: full.dropLast()) == nil, "the 24th is not")
        // Its own eighth page still gets the per-connection reason, which it can act on.
        let mine = UUID()
        #expect(MCPProtocol.windowlessRefusal(owner: mine, owners: Array(repeating: mine, count: 8))?.contains("tab_close") == true)
    }

    @Test func backgroundAndTransferArguments() {
        #expect(MCPProtocol.validate(name: "tab_open", arguments: ["url": "https://example.com", "windowless": true]))
        #expect(!MCPProtocol.validate(name: "tab_open", arguments: ["url": "https://example.com", "windowless": 1]))
        let splitTarget = "00000000-0000-4000-8000-000000000001"
        #expect(MCPProtocol.validate(name: "tab_open", arguments: ["url": "https://example.com", "splitWith": splitTarget]))
        #expect(MCPProtocol.problem(name: "tab_open", arguments: ["url": "https://example.com", "splitWith": "not-a-tab-id"]) == "splitWith must be a tab ID from tabs_list.")
        #expect(MCPProtocol.problem(name: "tab_open", arguments: ["url": "https://example.com", "splitWith": splitTarget, "windowless": true]) == "splitWith cannot be combined with windowless=true.")
        #expect(MCPProtocol.validate(name: "page_upload", arguments: ["tabId": "id", "selector": "input", "paths": ["/tmp/sample.txt"]]))
        for paths in [[], ["relative"], ["/tmp/a\0b"], Array(repeating: "/tmp/a", count: 9), ["/" + String(repeating: "a", count: 4096)]] {
            #expect(!MCPProtocol.validate(name: "page_upload", arguments: ["tabId": "id", "selector": "input", "paths": paths]))
        }
        #expect(!MCPProtocol.validate(name: "page_upload", arguments: ["tabId": "id", "paths": ["/tmp/a"]]))
        #expect(MCPProtocol.validate(name: "page_drag", arguments: ["tabId": "id", "ref": "r1", "targetSelector": "#drop"]))
        #expect(!MCPProtocol.validate(name: "page_drag", arguments: ["tabId": "id", "selector": "#a", "targetSelector": ""]))
        #expect(!MCPProtocol.validate(name: "page_drag", arguments: ["tabId": "id", "selector": "#a", "targetSelector": String(repeating: "a", count: 2049)]))
        #expect(MCPProtocol.problem(name: "page_drag", arguments: ["tabId": "id", "ref": "r1"]) == "page_drag needs targetRef or targetSelector, or a path.")
        #expect(MCPProtocol.problem(name: "page_drag", arguments: ["tabId": "id", "targetSelector": "#drop"]) == "page_drag needs a target: ref or selector.")
        #expect(MCPProtocol.validate(name: "download_status", arguments: ["tabId": "id", "downloadId": "d"]))
        #expect(!MCPProtocol.validate(name: "download_cancel", arguments: ["tabId": "id"]))
    }

    @Test func pointsTargetsAndReasons() {
        #expect(MCPProtocol.validate(name: "page_click", arguments: ["tabId": "id", "x": 10.5, "y": 20, "button": "right", "clickCount": 2, "modifiers": "Meta"]))
        #expect(MCPProtocol.problem(name: "page_click", arguments: ["tabId": "id", "x": 10]) == "x and y go together.")
        #expect(MCPProtocol.problem(name: "page_click", arguments: ["tabId": "id"]) == "page_click needs a target: ref, selector or x/y.")
        #expect(MCPProtocol.problem(name: "page_click", arguments: ["tabId": "id", "x": -1, "y": 2]) == "x must not be negative.")
        #expect(MCPProtocol.problem(name: "page_click", arguments: ["tabId": "id", "selector": "a", "button": "back"]) == "button must be one of left, right, middle.")
        #expect(MCPProtocol.problem(name: "page_click", arguments: ["tabId": "id", "selector": "a", "clickCount": 4]) == "clickCount must be at most 3.")
        // Points only where an element isn't needed to act on, and for page_upload, which takes
        // the element there (a label's text in a shadow root has no ref) to find its file input.
        #expect(!MCPProtocol.validate(name: "page_fill", arguments: ["tabId": "id", "x": 1, "y": 1, "text": "a"]))
        #expect(MCPProtocol.validate(name: "page_upload", arguments: ["tabId": "id", "x": 1, "y": 1, "paths": ["/tmp/a"]]))
        #expect(MCPProtocol.problem(name: "page_upload", arguments: ["tabId": "id", "paths": ["/tmp/a"]]) == "page_upload needs a target: ref, selector or x/y.")
        // Typing and keys without a target go to what has focus; scrolling to the middle.
        #expect(MCPProtocol.validate(name: "page_type", arguments: ["tabId": "id", "text": "hello"]))
        #expect(MCPProtocol.validate(name: "page_scroll", arguments: ["tabId": "id", "dy": 300]))
        #expect(MCPProtocol.validate(name: "page_scroll", arguments: ["tabId": "id", "dx": -40]))
        #expect(MCPProtocol.problem(name: "page_scroll", arguments: ["tabId": "id", "dy": 0]) == "page_scroll needs a nonzero dy or dx.")
        #expect(MCPProtocol.problem(name: "page_fill", arguments: ["tabId": "id", "text": "a"]) == "page_fill needs a target: ref or selector.")
        #expect(MCPProtocol.problem(name: "tab_open", arguments: [:]) == "tab_open needs url.")
        #expect(MCPProtocol.problem(name: "tab_open", arguments: ["url": "https://a.b", "extra": 1]) == "tab_open has no argument extra.")
        #expect(MCPProtocol.problem(name: "nope", arguments: [:]) == "Unknown tool nope.")
    }

    @Test func selectDialogConsoleAndSnapshotArguments() throws {
        #expect(MCPProtocol.validate(name: "page_select", arguments: ["tabId": "id", "selector": "s", "label": "Spain"]))
        #expect(MCPProtocol.problem(name: "page_select", arguments: ["tabId": "id", "selector": "s"]) == "page_select needs value or label (one of them).")
        #expect(!MCPProtocol.validate(name: "page_select", arguments: ["tabId": "id", "selector": "s", "label": "a", "value": "a"]))
        #expect(MCPProtocol.validate(name: "page_dialog", arguments: ["tabId": "id", "action": "accept", "promptText": "Victor"]))
        #expect(MCPProtocol.problem(name: "page_dialog", arguments: ["tabId": "id", "action": "back"]) == "action must be one of accept, dismiss.")
        #expect(MCPProtocol.problem(name: "page_history", arguments: ["tabId": "id", "action": "accept"]) == "action must be one of back, forward, reload.")
        #expect(MCPProtocol.validate(name: "page_console", arguments: ["tabId": "id", "level": "error", "clear": true]))
        #expect(!MCPProtocol.validate(name: "page_console", arguments: ["tabId": "id", "level": "debug"]))
        #expect(MCPProtocol.validate(name: "page_console", arguments: ["tabId": "id", "id": 1]))
        #expect(MCPProtocol.validate(name: "page_console", arguments: ["tabId": "id", "id": 1_000_000_000]))
        #expect(MCPProtocol.problem(name: "page_console", arguments: ["tabId": "id", "id": 0]) == "id must be at least 1.")
        #expect(MCPProtocol.problem(name: "page_console", arguments: ["tabId": "id", "id": -5]) == "id must be at least 1.")
        #expect(MCPProtocol.problem(name: "page_console", arguments: ["tabId": "id", "id": 1_000_000_001]) == "id must be at most 1000000000.")
        #expect(MCPProtocol.problem(name: "page_console", arguments: ["tabId": "id", "id": 1.5]) == "id must be a whole number.")
        #expect(MCPProtocol.problem(name: "page_console", arguments: ["tabId": "id", "id": true]) == "id must be a whole number.")
        #expect(MCPProtocol.problem(name: "page_console", arguments: ["tabId": "id", "id": "1"]) == "id must be a whole number.")
        #expect(MCPProtocol.validate(name: "page_console", arguments: ["tabId": "id", "sinceId": 0]))
        #expect(MCPProtocol.validate(name: "page_console", arguments: ["tabId": "id", "sinceId": 1_000_000_000]))
        #expect(MCPProtocol.validate(name: "page_console", arguments: ["tabId": "id", "sinceId": 5, "level": "warning"]))
        #expect(MCPProtocol.validate(name: "page_console", arguments: ["tabId": "id", "sinceId": 5, "clear": false]))
        #expect(MCPProtocol.problem(name: "page_console", arguments: ["tabId": "id", "sinceId": -1]) == "sinceId must be at least 0.")
        #expect(MCPProtocol.problem(name: "page_console", arguments: ["tabId": "id", "sinceId": 1_000_000_001]) == "sinceId must be at most 1000000000.")
        #expect(MCPProtocol.problem(name: "page_console", arguments: ["tabId": "id", "sinceId": 1.5]) == "sinceId must be a whole number.")
        #expect(MCPProtocol.problem(name: "page_console", arguments: ["tabId": "id", "sinceId": true]) == "sinceId must be a whole number.")
        #expect(MCPProtocol.problem(name: "page_console", arguments: ["tabId": "id", "sinceId": "1"]) == "sinceId must be a whole number.")
        #expect(MCPProtocol.problem(name: "page_console", arguments: ["tabId": "id", "sinceId": 0, "clear": true]) == "sinceId doesn't go with clear=true.")
        #expect(MCPProtocol.problem(name: "page_console", arguments: ["tabId": "id", "sinceId": 5, "clear": true]) == "sinceId doesn't go with clear=true.")
        #expect(MCPProtocol.problem(name: "page_console", arguments: ["tabId": "id", "id": 1, "level": "error"]) == "id doesn't go with level, clear or sinceId.")
        #expect(MCPProtocol.problem(name: "page_console", arguments: ["tabId": "id", "id": 1, "level": "all"]) == "id doesn't go with level, clear or sinceId.")
        #expect(MCPProtocol.problem(name: "page_console", arguments: ["tabId": "id", "id": 1, "clear": true]) == "id doesn't go with level, clear or sinceId.")
        #expect(MCPProtocol.problem(name: "page_console", arguments: ["tabId": "id", "id": 1, "clear": false]) == "id doesn't go with level, clear or sinceId.")
        #expect(MCPProtocol.problem(name: "page_console", arguments: ["tabId": "id", "id": 1, "sinceId": 0]) == "id doesn't go with level, clear or sinceId.")
        #expect(MCPProtocol.problem(name: "page_console", arguments: ["tabId": "id", "id": 1, "sinceId": 5]) == "id doesn't go with level, clear or sinceId.")
        let consoleTool = try #require(MCPProtocol.tools.first { $0["name"] as? String == "page_console" })
        let consoleSchema = try #require(consoleTool["inputSchema"] as? [String: Any])
        let consoleProps = try #require(consoleSchema["properties"] as? [String: [String: Any]])
        #expect(consoleProps["id"]?["type"] as? String == "integer")
        #expect(consoleProps["id"]?["minimum"] as? Int == 1)
        #expect(consoleProps["id"]?["maximum"] as? Int == 1_000_000_000)
        #expect(consoleProps["sinceId"]?["type"] as? String == "integer")
        #expect(consoleProps["sinceId"]?["minimum"] as? Int == 0)
        #expect(consoleProps["sinceId"]?["maximum"] as? Int == 1_000_000_000)
        #expect(MCPProtocol.validate(name: "page_network", arguments: ["tabId": "id"]))
        #expect(MCPProtocol.validate(name: "page_network", arguments: ["tabId": "id", "writesOnly": true, "failedOnly": true, "clear": false, "resourceTypes": ["fetch", "XHR"], "urlFilter": "/api/users"]))
        #expect(MCPProtocol.validate(name: "page_network", arguments: ["tabId": "id", "failedOnly": false]))
        #expect(MCPProtocol.validate(name: "page_network", arguments: ["tabId": "id", "urlFilter": String(repeating: "a", count: MCPNetworkLog.maxURLFilterBytes)]))
        #expect(MCPProtocol.validate(name: "page_network", arguments: ["tabId": "id", "id": 1]))
        #expect(MCPProtocol.validate(name: "page_network", arguments: ["tabId": "id", "id": 1_000_000_000, "body": true]))
        #expect(MCPProtocol.validate(name: "page_network", arguments: ["tabId": "id", "id": 42, "body": false]))
        #expect(MCPProtocol.problem(name: "page_network", arguments: ["tabId": "id", "id": 0]) == "id must be at least 1.")
        #expect(MCPProtocol.problem(name: "page_network", arguments: ["tabId": "id", "id": 1_000_000_001]) == "id must be at most 1000000000.")
        #expect(MCPProtocol.problem(name: "page_network", arguments: ["tabId": "id", "id": 1.5]) == "id must be a whole number.")
        #expect(MCPProtocol.problem(name: "page_network", arguments: ["tabId": "id", "id": true]) == "id must be a whole number.")
        #expect(MCPProtocol.problem(name: "page_network", arguments: ["tabId": "id", "body": true]) == "body needs id.")
        #expect(MCPProtocol.problem(name: "page_network", arguments: ["tabId": "id", "body": false]) == "body needs id.")
        #expect(MCPProtocol.problem(name: "page_network", arguments: ["tabId": "id", "body": "true"]) == "body must be true or false.")
        #expect(MCPProtocol.problem(name: "page_network", arguments: ["tabId": "id", "failedOnly": "true"]) == "failedOnly must be true or false.")
        #expect(MCPProtocol.problem(name: "page_network", arguments: ["tabId": "id", "failedOnly": 1]) == "failedOnly must be true or false.")
        #expect(MCPProtocol.problem(name: "page_network", arguments: ["tabId": "id", "urlFilter": ""]) == "urlFilter must not be empty.")
        #expect(MCPProtocol.problem(name: "page_network", arguments: ["tabId": "id", "urlFilter": "   \t\n"]) == "urlFilter must not be empty.")
        #expect(MCPProtocol.problem(name: "page_network", arguments: ["tabId": "id", "urlFilter": String(repeating: "a", count: MCPNetworkLog.maxURLFilterBytes + 1)]) == "urlFilter must be at most 512 bytes.")
        #expect(MCPProtocol.problem(name: "page_network", arguments: ["tabId": "id", "urlFilter": String(repeating: "é", count: 257)]) == "urlFilter must be at most 512 bytes.")
        #expect(MCPProtocol.problem(name: "page_network", arguments: ["tabId": "id", "urlFilter": 123]) == "urlFilter must be a string.")
        #expect(MCPProtocol.problem(name: "page_network", arguments: ["tabId": "id", "urlFilter": true]) == "urlFilter must be a string.")
        #expect(MCPProtocol.problem(name: "page_network", arguments: ["tabId": "id", "urlFilter": ["/api"]]) == "urlFilter must be a string.")
        #expect(MCPProtocol.problem(name: "page_network", arguments: ["tabId": "id", "id": 1, "writesOnly": true]) == "id doesn't go with writesOnly, failedOnly, clear, resourceTypes or urlFilter.")
        #expect(MCPProtocol.problem(name: "page_network", arguments: ["tabId": "id", "id": 1, "writesOnly": false]) == "id doesn't go with writesOnly, failedOnly, clear, resourceTypes or urlFilter.")
        #expect(MCPProtocol.problem(name: "page_network", arguments: ["tabId": "id", "id": 1, "failedOnly": true]) == "id doesn't go with writesOnly, failedOnly, clear, resourceTypes or urlFilter.")
        #expect(MCPProtocol.problem(name: "page_network", arguments: ["tabId": "id", "id": 1, "failedOnly": false]) == "id doesn't go with writesOnly, failedOnly, clear, resourceTypes or urlFilter.")
        #expect(MCPProtocol.problem(name: "page_network", arguments: ["tabId": "id", "id": 1, "clear": true]) == "id doesn't go with writesOnly, failedOnly, clear, resourceTypes or urlFilter.")
        #expect(MCPProtocol.problem(name: "page_network", arguments: ["tabId": "id", "id": 1, "resourceTypes": ["XHR"]]) == "id doesn't go with writesOnly, failedOnly, clear, resourceTypes or urlFilter.")
        #expect(MCPProtocol.problem(name: "page_network", arguments: ["tabId": "id", "id": 1, "urlFilter": "/api"]) == "id doesn't go with writesOnly, failedOnly, clear, resourceTypes or urlFilter.")
        for badTypes: Any in [[], ["   "], [""], [String(repeating: "a", count: 33)], Array(repeating: "XHR", count: 21), [42], "XHR"] {
            let msg = MCPProtocol.problem(name: "page_network", arguments: ["tabId": "id", "resourceTypes": badTypes])
            #expect(msg == "resourceTypes must be 1–20 non-empty resource type names.")
        }
        let networkTool = try #require(MCPProtocol.tools.first { $0["name"] as? String == "page_network" })
        let networkSchema = try #require(networkTool["inputSchema"] as? [String: Any])
        let networkProps = try #require(networkSchema["properties"] as? [String: [String: Any]])
        #expect(Set(networkProps.keys) == ["tabId", "writesOnly", "failedOnly", "resourceTypes", "urlFilter", "clear", "id", "body"])
        #expect(networkProps["failedOnly"]?["type"] as? String == "boolean")
        #expect((networkProps["failedOnly"]?["description"] as? String)?.isEmpty == false)
        #expect((networkTool["description"] as? String)?.contains("failedOnly") == true)
        #expect(networkProps["urlFilter"]?["type"] as? String == "string")
        #expect(networkProps["urlFilter"]?["maxLength"] as? Int == MCPProtocol.networkURLFilterLimit)
        #expect(MCPProtocol.networkURLFilterLimit == MCPNetworkLog.maxURLFilterBytes)
        #expect((networkProps["urlFilter"]?["description"] as? String)?.isEmpty == false)
        #expect((networkTool["description"] as? String)?.contains("urlFilter") == true)
        #expect(networkProps["id"]?["type"] as? String == "integer")
        #expect(networkProps["id"]?["minimum"] as? Int == 1)
        #expect(networkProps["id"]?["maximum"] as? Int == 1_000_000_000)
        #expect(networkProps["body"]?["type"] as? String == "boolean")
        #expect(networkProps["resourceTypes"]?["minItems"] as? Int == 1)
        #expect(networkProps["resourceTypes"]?["maxItems"] as? Int == 20)
        #expect((networkProps["resourceTypes"]?["items"] as? [String: Any])?["maxLength"] as? Int == 32)
        #expect(MCPProtocol.validate(name: "page_snapshot", arguments: ["tabId": "id", "interactive": true, "query": "search"]))
        let snapshotTool = try #require(MCPProtocol.tools.first { $0["name"] as? String == "page_snapshot" })
        let snapshotSchema = try #require(snapshotTool["inputSchema"] as? [String: Any])
        let snapshotProps = try #require(snapshotSchema["properties"] as? [String: [String: Any]])
        #expect(snapshotProps["rootRef"]?["type"] as? String == "string")
        #expect(snapshotProps["rootRef"]?["maxLength"] as? Int == 100)
        #expect(snapshotProps["since"]?["type"] as? String == "string")
        #expect(snapshotProps["since"]?["maxLength"] as? Int == MCPSnapshotDiff.maxCursorBytes)
        #expect((snapshotProps["since"]?["description"] as? String)?.isEmpty == false)
        #expect((snapshotTool["description"] as? String)?.contains("snapshotId") == true)
        #expect((snapshotTool["description"] as? String)?.contains("since") == true)
        #expect(MCPProtocol.validate(name: "page_snapshot", arguments: ["tabId": "id", "since": "s-abcd1234-1"]))
        #expect(MCPProtocol.validate(name: "page_snapshot", arguments: ["tabId": "id", "since": String(repeating: "a", count: MCPSnapshotDiff.maxCursorBytes)]))
        for badSince in ["", " ", " s-abcd1234-1", "s-abcd1234-1 ", "s-abcd1234-1\n", String(repeating: "a", count: MCPSnapshotDiff.maxCursorBytes + 1)] {
            #expect(MCPProtocol.problem(name: "page_snapshot", arguments: ["tabId": "id", "since": badSince]) == "since is not a snapshotId page_snapshot returned.")
        }
        #expect(MCPProtocol.problem(name: "page_snapshot", arguments: ["tabId": "id", "since": 123]) == "since must be a string.")
        #expect(MCPProtocol.problem(name: "page_snapshot", arguments: ["tabId": "id", "since": true]) == "since must be a string.")
        #expect(MCPProtocol.validate(name: "page_snapshot", arguments: ["tabId": "id", "rootRef": "e-abc-1"]))
        #expect(MCPProtocol.validate(name: "page_snapshot", arguments: ["tabId": "id", "rootRef": "e-abc-1", "interactive": true, "query": "save"]))
        #expect(MCPProtocol.validate(name: "page_snapshot", arguments: ["tabId": "id", "rootRef": "e-abc-1", "interactive": true, "query": "save", "offset": 10]))
        #expect(MCPProtocol.problem(name: "page_snapshot", arguments: ["tabId": "id", "rootRef": ""]) == "rootRef is not one page_snapshot returned.")
        #expect(MCPProtocol.problem(name: "page_snapshot", arguments: ["tabId": "id", "rootRef": String(repeating: "x", count: 101)]) == "rootRef is not one page_snapshot returned.")
        #expect(MCPProtocol.problem(name: "page_snapshot", arguments: ["tabId": "id", "rootRef": 42]) == "rootRef must be a string.")
        #expect(MCPProtocol.problem(name: "page_snapshot", arguments: ["tabId": "id", "rootRef": true]) == "rootRef must be a string.")
        #expect(MCPProtocol.validate(name: "tab_open", arguments: ["url": "https://a.b", "space": "Work", "select": true, "activate": false]))
        #expect(MCPProtocol.validate(name: "tab_open", arguments: ["url": "https://a.b", "captureNetwork": true]))
        #expect(MCPProtocol.validate(name: "tab_open", arguments: ["url": "https://a.b", "windowless": true, "clean": true, "width": 390, "captureNetwork": true]))
        let splitTarget = "00000000-0000-4000-8000-000000000001"
        #expect(MCPProtocol.validate(name: "tab_open", arguments: ["url": "https://a.b", "splitWith": splitTarget, "select": true, "captureNetwork": true]))
        #expect(MCPProtocol.validate(name: "tab_open", arguments: ["url": "https://a.b", "captureNetwork": false]))
        #expect(MCPProtocol.problem(name: "tab_open", arguments: ["url": "https://a.b", "captureNetwork": "yes"]) == "captureNetwork must be true or false.")
        #expect(MCPProtocol.problem(name: "tab_open", arguments: ["url": "https://a.b", "captureNetwork": 1]) == "captureNetwork must be true or false.")
        #expect(MCPProtocol.validate(name: "page_navigate", arguments: ["tabId": "id", "url": "https://a.b", "captureNetwork": true]))
        #expect(MCPProtocol.validate(name: "page_navigate", arguments: ["tabId": "id", "url": "https://a.b", "captureNetwork": false]))
        #expect(MCPProtocol.problem(name: "page_navigate", arguments: ["tabId": "id", "url": "https://a.b", "captureNetwork": "true"]) == "captureNetwork must be true or false.")
        #expect(MCPProtocol.problem(name: "page_navigate", arguments: ["tabId": "id", "url": "https://a.b", "captureNetwork": 1]) == "captureNetwork must be true or false.")
        let openTool = try #require(MCPProtocol.tools.first { $0["name"] as? String == "tab_open" })
        let openProps = try #require((openTool["inputSchema"] as? [String: Any])?["properties"] as? [String: [String: Any]])
        #expect(openProps["captureNetwork"]?["type"] as? String == "boolean")
        #expect((openProps["captureNetwork"]?["description"] as? String)?.isEmpty == false)
        #expect((openTool["description"] as? String)?.contains("captureNetwork") == true)
        let navTool = try #require(MCPProtocol.tools.first { $0["name"] as? String == "page_navigate" })
        let navProps = try #require((navTool["inputSchema"] as? [String: Any])?["properties"] as? [String: [String: Any]])
        #expect(navProps["captureNetwork"]?["type"] as? String == "boolean")
        #expect((navProps["captureNetwork"]?["description"] as? String)?.isEmpty == false)
        #expect((navTool["description"] as? String)?.contains("captureNetwork") == true)
        #expect((networkTool["description"] as? String)?.contains("tab_open") == true && (networkTool["description"] as? String)?.contains("page_navigate") == true)
        #expect(MCPProtocol.validate(name: "tab_show", arguments: ["tabId": "id", "activate": true]))
        #expect(MCPProtocol.readTools.contains("page_console") && MCPProtocol.readTools.contains("page_styles") && MCPProtocol.readTools.contains("tabs_search") && !MCPProtocol.readTools.contains("page_dialog") && !MCPProtocol.readTools.contains("page_mock"))
        #expect(MCPProtocol.tools.count == 42)
        let searchTool = try #require(MCPProtocol.tools.first { $0["name"] as? String == "tabs_search" })
        let annotations = try #require(searchTool["annotations"] as? [String: Bool])
        #expect(annotations["readOnlyHint"] == true && annotations["destructiveHint"] == false)
    }

    @Test(.bug("https://github.com/crabrowser/cra/issues/459")) func fullServerReplySaysWhy() throws {
        let reply = MCPProtocol.fullReply(to: Data(#"{"jsonrpc":"2.0","id":"init-1","method":"initialize","params":{}}"#.utf8))
        let object = try #require(try JSONSerialization.jsonObject(with: reply) as? [String: Any])
        #expect(object["id"] as? String == "init-1")
        #expect((object["error"] as? [String: Any])?["code"] as? Int == MCPProtocol.fullCode)
        #expect(MCPProtocol.fullMessage(in: reply) == MCPProtocol.fullMessage)
        #expect(MCPProtocol.fullMessage.contains("32 agent connections"))
        // A connection that sent nothing (or garbage) still gets the reason, with id null.
        for line in [Data(), Data("not json".utf8), Data(#"{"jsonrpc":"2.0","method":"notifications/initialized"}"#.utf8)] {
            let unanswered = try #require(try JSONSerialization.jsonObject(with: MCPProtocol.fullReply(to: line)) as? [String: Any])
            #expect(unanswered["id"] is NSNull)
            #expect(MCPProtocol.fullMessage(in: MCPProtocol.fullReply(to: line)) == MCPProtocol.fullMessage)
        }
        // Ordinary traffic isn't mistaken for it, other errors included.
        #expect(MCPProtocol.fullMessage(in: Data(#"{"jsonrpc":"2.0","id":1,"result":{}}"#.utf8)) == nil)
        #expect(MCPProtocol.fullMessage(in: Data(#"{"jsonrpc":"2.0","id":1,"error":{"code":-32600,"message":"x"}}"#.utf8)) == nil)
        #expect(MCPProtocol.fullMessage(in: Data("{".utf8)) == nil)
    }

    @Test func navigationSchemes() {
        for url in ["https://example.com/a", "http://localhost:8080", "HTTPS://example.com"] {
            #expect(MCPProtocol.navigable(url))
        }
        for url in ["javascript:alert(1)", "file:///etc/passwd", "cra://action/quit", "/relative", "https:missing-host"] {
            #expect(!MCPProtocol.navigable(url))
        }
    }

    @Test func emptyHostURLsAreNotNavigable() {
        for url in [
            "https://:443",
            "https://user@",
            "https://user:pass@:443/path",
            "https://:443/path?a=1#b",
            "http://@",
            "http://:@",
            "http://user:pass@",
            "https://[]/",
            "http://",
            "https:///path",
            "https://?q=1",
            "https://#frag",
        ] {
            #expect(!MCPProtocol.navigable(url), "\(url) must not be navigable")
        }
        for url in [
            "https://example.com",
            "http://localhost:8080",
            "http://[::1]:8080",
            "http://127.0.0.1/",
            "https://user@example.com",
            "https://user:pass@example.com:8443/path?q=1#f",
        ] {
            #expect(MCPProtocol.navigable(url), "\(url) must remain navigable")
        }
    }

    @Test func envelopesRoundTrip() throws {
        let error = MCPProtocol.error(id: "request-1", code: -32602, message: "Invalid")
        let encoded = try JSONSerialization.data(withJSONObject: error)
        let decoded = try #require(JSONSerialization.jsonObject(with: encoded) as? [String: Any])
        #expect(decoded["id"] as? String == "request-1")
        #expect((decoded["error"] as? [String: Any])?["code"] as? Int == -32602)
        let result = MCPProtocol.result(id: 3, value: MCPProtocol.content("Failure", failed: true))
        #expect((result["result"] as? [String: Any])?["isError"] as? Bool == true)
        #expect(JSONSerialization.isValidJSONObject(MCPProtocol.tools))
    }

    @Test func dragPaths() {
        let stroke: [[String: Any]] = [["x": 10, "y": 20], ["x": 30.5, "y": 40], ["x": 60, "y": 45]]
        #expect(MCPProtocol.validate(name: "page_drag", arguments: ["tabId": "id", "path": stroke, "humanize": true]))
        #expect(MCPProtocol.dragPath(stroke) == [CGPoint(x: 10, y: 20), CGPoint(x: 30.5, y: 40), CGPoint(x: 60, y: 45)])
        let tooLong = Array(repeating: ["x": 1, "y": 1] as [String: Any], count: MCPProtocol.dragPathLimit + 1)
        for bad: Any in [[["x": 1, "y": 1]], tooLong, [["x": 1, "y": 1], ["x": -1, "y": 2]], [["x": 1, "y": 1], ["x": 2]],
                         [["x": 1, "y": 1], ["x": true, "y": 2]], [["x": 1, "y": 1], ["x": 2, "y": 2, "z": 3]], ["a", "b"]] {
            #expect(MCPProtocol.dragPath(bad) == nil)
            #expect(MCPProtocol.problem(name: "page_drag", arguments: ["tabId": "id", "path": bad])?.hasPrefix("path must be") == true)
        }
        #expect(MCPProtocol.problem(name: "page_drag", arguments: ["tabId": "id", "path": stroke, "ref": "r1"]) == "path replaces ref, selector, targetRef and targetSelector: give one or the other.")
        #expect(MCPProtocol.problem(name: "page_drag", arguments: ["tabId": "id", "path": stroke, "targetSelector": "#drop"]) == "path replaces ref, selector, targetRef and targetSelector: give one or the other.")
        let schema = MCPProtocol.tools.first { $0["name"] as? String == "page_drag" }?["inputSchema"] as? [String: Any]
        #expect(schema?["required"] as? [String] == ["tabId"])
    }

    @Test func dragTargetRefArgumentsAndSchema() throws {
        let tool = try #require(MCPProtocol.tools.first { $0["name"] as? String == "page_drag" })
        #expect((tool["description"] as? String)?.contains("targetRef") == true)
        let schema = try #require(tool["inputSchema"] as? [String: Any])
        #expect(schema["required"] as? [String] == ["tabId"])
        let properties = try #require(schema["properties"] as? [String: [String: Any]])
        #expect(properties["targetRef"]?["type"] as? String == "string")
        #expect(properties["targetRef"]?["maxLength"] as? Int == 100)
        #expect((properties["targetRef"]?["description"] as? String)?.isEmpty == false)
        #expect(properties["targetSelector"]?["maxLength"] as? Int == 2048)
        #expect((properties["targetSelector"]?["description"] as? String)?.isEmpty == false)

        #expect(MCPProtocol.validate(name: "page_drag", arguments: ["tabId": "id", "ref": "r1", "targetRef": "r2"]))
        #expect(MCPProtocol.validate(name: "page_drag", arguments: ["tabId": "id", "selector": "#a", "targetRef": "r2"]))
        #expect(MCPProtocol.validate(name: "page_drag", arguments: ["tabId": "id", "ref": "r1", "targetRef": "r2", "humanize": true, "changes": false]))
        #expect(MCPProtocol.validate(name: "page_drag", arguments: ["tabId": "id", "ref": "r1", "targetSelector": "#drop"]))
        #expect(MCPProtocol.validate(name: "page_drag", arguments: ["tabId": "id", "selector": "#a", "targetSelector": "#drop"]))

        #expect(MCPProtocol.problem(name: "page_drag", arguments: ["tabId": "id", "ref": "r1", "targetRef": "r2", "targetSelector": "#drop"]) == "Give one drop target: targetRef or targetSelector.")
        #expect(MCPProtocol.problem(name: "page_drag", arguments: ["tabId": "id", "selector": "#a", "targetRef": "r2", "targetSelector": "#drop"]) == "Give one drop target: targetRef or targetSelector.")
        #expect(MCPProtocol.problem(name: "page_drag", arguments: ["tabId": "id", "ref": "r1"]) == "page_drag needs targetRef or targetSelector, or a path.")
        #expect(MCPProtocol.problem(name: "page_drag", arguments: ["tabId": "id", "targetRef": "r2"]) == "page_drag needs a target: ref or selector.")
        #expect(MCPProtocol.problem(name: "page_drag", arguments: ["tabId": "id", "ref": "r1", "selector": "#a", "targetRef": "r2"]) == "Give one target: ref, selector or x/y.")
        let stroke: [[String: Any]] = [["x": 10, "y": 20], ["x": 30, "y": 40]]
        #expect(MCPProtocol.problem(name: "page_drag", arguments: ["tabId": "id", "path": stroke, "targetRef": "r2"]) == "path replaces ref, selector, targetRef and targetSelector: give one or the other.")
        #expect(MCPProtocol.problem(name: "page_drag", arguments: ["tabId": "id", "path": stroke, "ref": "r1", "targetRef": "r2"]) == "path replaces ref, selector, targetRef and targetSelector: give one or the other.")
        for badRef in ["", String(repeating: "x", count: 101)] {
            #expect(MCPProtocol.problem(name: "page_drag", arguments: ["tabId": "id", "ref": "r1", "targetRef": badRef]) == "targetRef is not one page_snapshot returned.")
        }
        #expect(MCPProtocol.problem(name: "page_drag", arguments: ["tabId": "id", "ref": "r1", "targetRef": 42]) == "targetRef must be a string.")
    }

    @Test func screenshotArgumentsAndSchema() throws {
        #expect(MCPProtocol.readTools.contains("page_screenshot"))
        let tool = try #require(MCPProtocol.tools.first { $0["name"] as? String == "page_screenshot" })
        let annotations = try #require(tool["annotations"] as? [String: Bool])
        #expect(annotations["readOnlyHint"] == true && annotations["destructiveHint"] == false)
        let schema = try #require(tool["inputSchema"] as? [String: Any])
        #expect(schema["required"] as? [String] == ["tabId"])
        let properties = try #require(schema["properties"] as? [String: [String: Any]])
        #expect(properties["fullPage"]?["type"] as? String == "boolean")
        #expect(properties["nativeResolution"]?["type"] as? String == "boolean")
        // Screenshots come back inline only: nothing an agent asks for is written to disk (Victor, 4 Dec 2026).
        #expect(properties["export"] == nil)
        #expect(properties["format"]?["enum"] as? [String] == ["jpeg", "png"])
        #expect(properties["ref"]?["maxLength"] as? Int == 100)
        #expect(properties["selector"]?["maxLength"] as? Int == 2048)
        for key in ["fullPage", "ref", "selector", "format", "nativeResolution"] {
            #expect(properties[key]?["description"] as? String != nil)
        }
        #expect((tool["description"] as? String)?.contains("nativeResolution") == true)

        #expect(MCPProtocol.validate(name: "page_screenshot", arguments: ["tabId": "id"]))
        #expect(MCPProtocol.validate(name: "page_screenshot", arguments: ["tabId": "id", "fullPage": true, "format": "png"]))
        #expect(MCPProtocol.validate(name: "page_screenshot", arguments: ["tabId": "id", "ref": "e-1", "format": "png"]))
        #expect(MCPProtocol.validate(name: "page_screenshot", arguments: ["tabId": "id", "fullPage": false, "selector": "#hero"]))
        #expect(MCPProtocol.validate(name: "page_screenshot", arguments: ["tabId": "id", "nativeResolution": true]))
        #expect(MCPProtocol.validate(name: "page_screenshot", arguments: ["tabId": "id", "nativeResolution": true, "format": "jpeg"]))
        #expect(MCPProtocol.validate(name: "page_screenshot", arguments: ["tabId": "id", "nativeResolution": false, "fullPage": true]))

        #expect(MCPProtocol.problem(name: "page_screenshot", arguments: ["tabId": "id", "ref": "e-1", "selector": "#hero"]) == "Give one target: ref or selector.")
        #expect(MCPProtocol.problem(name: "page_screenshot", arguments: ["tabId": "id", "fullPage": true, "ref": "e-1"]) == "fullPage cannot be combined with ref or selector.")
        #expect(MCPProtocol.problem(name: "page_screenshot", arguments: ["tabId": "id", "fullPage": true, "selector": "#hero"]) == "fullPage cannot be combined with ref or selector.")
        #expect(MCPProtocol.problem(name: "page_screenshot", arguments: ["tabId": "id", "ref": ""]) == "ref is not one page_snapshot returned.")
        #expect(MCPProtocol.problem(name: "page_screenshot", arguments: ["tabId": "id", "ref": String(repeating: "x", count: 101)]) == "ref is not one page_snapshot returned.")
        #expect(MCPProtocol.problem(name: "page_screenshot", arguments: ["tabId": "id", "selector": ""]) == "selector must be 1–2048 bytes.")
        #expect(MCPProtocol.problem(name: "page_screenshot", arguments: ["tabId": "id", "format": "webp"]) == "format must be one of jpeg, png.")
        #expect(MCPProtocol.problem(name: "page_screenshot", arguments: ["tabId": "id", "fullPage": 1]) == "fullPage must be true or false.")
        #expect(MCPProtocol.problem(name: "page_screenshot", arguments: ["tabId": "id", "nativeResolution": 1]) == "nativeResolution must be true or false.")
        #expect(MCPProtocol.problem(name: "page_screenshot", arguments: ["tabId": "id", "nativeResolution": "true"]) == "nativeResolution must be true or false.")
        #expect(MCPProtocol.problem(name: "page_screenshot", arguments: ["tabId": "id", "export": true]) == "page_screenshot has no argument export.")
    }

    @Test func stylesArgumentsAndSchema() throws {
        #expect(MCPProtocol.readTools.contains("page_styles"))
        let tool = try #require(MCPProtocol.tools.first { $0["name"] as? String == "page_styles" })
        let annotations = try #require(tool["annotations"] as? [String: Bool])
        #expect(annotations["readOnlyHint"] == true && annotations["destructiveHint"] == false)
        let schema = try #require(tool["inputSchema"] as? [String: Any])
        #expect(schema["required"] as? [String] == ["tabId"])
        let properties = try #require(schema["properties"] as? [String: [String: Any]])
        #expect(properties["properties"]?["type"] as? String == "array")
        #expect(properties["properties"]?["maxItems"] as? Int == MCPStyles.maxProperties)
        #expect(properties["limit"]?["maximum"] as? Int == MCPStyles.maxRuleLimit)
        #expect(properties["box"]?["type"] as? String == "boolean")
        #expect((properties["box"]?["description"] as? String)?.isEmpty == false)
        #expect(properties["includeInherited"]?["type"] as? String == "boolean")
        #expect(properties["includeUserAgent"]?["type"] as? String == "boolean")

        #expect(MCPProtocol.validate(name: "page_styles", arguments: ["tabId": "id", "ref": "e-1"]))
        #expect(MCPProtocol.validate(name: "page_styles", arguments: ["tabId": "id", "ref": "e-1", "box": true]))
        #expect(MCPProtocol.validate(name: "page_styles", arguments: ["tabId": "id", "ref": "e-1", "box": false]))
        #expect(MCPProtocol.validate(name: "page_styles", arguments: ["tabId": "id", "selector": "#hero", "properties": ["color", "--accent"], "box": true, "includeInherited": true, "includeUserAgent": false, "offset": 0, "limit": 20]))
        #expect(MCPProtocol.problem(name: "page_styles", arguments: ["tabId": "id"]) == "page_styles needs a target: ref or selector.")
        #expect(MCPProtocol.problem(name: "page_styles", arguments: ["tabId": "id", "ref": "e-1", "selector": "#hero"]) == "Give one target: ref or selector.")
        #expect(MCPProtocol.problem(name: "page_styles", arguments: ["tabId": "id", "selector": "#hero", "properties": []]) == MCPStyles.propertiesError)
        #expect(MCPProtocol.problem(name: "page_styles", arguments: ["tabId": "id", "selector": "#hero", "box": "yes"]) == "box must be true or false.")
        #expect(MCPProtocol.problem(name: "page_styles", arguments: ["tabId": "id", "selector": "#hero", "box": 1]) == "box must be true or false.")
        #expect(MCPProtocol.problem(name: "page_styles", arguments: ["tabId": "id", "selector": "#hero", "limit": 101]) == "limit must be at most 100.")
    }

    @Test func mockArgumentsAndSchema() throws {
        #expect(!MCPProtocol.readTools.contains("page_mock"))
        let tool = try #require(MCPProtocol.tools.first { $0["name"] as? String == "page_mock" })
        let annotations = try #require(tool["annotations"] as? [String: Bool])
        #expect(annotations["readOnlyHint"] == false && annotations["destructiveHint"] == true)
        let schema = try #require(tool["inputSchema"] as? [String: Any])
        #expect(schema["required"] as? [String] == ["tabId", "action"])
        #expect(schema["additionalProperties"] as? Bool == false)
        let props = try #require(schema["properties"] as? [String: [String: Any]])
        #expect(props["action"]?["enum"] as? [String] == ["set", "list", "clear"])
        #expect(props["method"]?["enum"] as? [String] == MCPMock.allowedMethods.sorted())
        #expect(props["error"]?["enum"] as? [String] == MCPMock.allowedErrorReasons)
        #expect(props["status"]?["minimum"] as? Int == 200)
        #expect(props["status"]?["maximum"] as? Int == 599)
        #expect(props["url"]?["maxLength"] as? Int == MCPMock.maxURLPatternBytes)
        #expect(props["body"]?["maxLength"] as? Int == MCPMock.maxBodyBytes)
        #expect(props["contentType"]?["maxLength"] as? Int == MCPMock.maxContentTypeBytes)
        #expect(props["headers"]?["type"] as? String == "object")
        #expect((props["headers"]?["additionalProperties"] as? [String: String])?["type"] == "string")

        #expect(MCPProtocol.validate(name: "page_mock", arguments: ["tabId": "id", "action": "list"]))
        #expect(MCPProtocol.validate(name: "page_mock", arguments: ["tabId": "id", "action": "clear"]))
        #expect(MCPProtocol.validate(name: "page_mock", arguments: ["tabId": "id", "action": "clear", "url": "/api/*", "method": "GET"]))
        #expect(MCPProtocol.validate(name: "page_mock", arguments: ["tabId": "id", "action": "set", "url": "/api/items", "method": "POST", "status": 201, "body": "{\"ok\":true}", "headers": ["X-Mock": "1"]]))
        #expect(MCPProtocol.validate(name: "page_mock", arguments: ["tabId": "id", "action": "set", "url": "http://localhost:3000/api/*", "error": "TimedOut"]))

        #expect(MCPProtocol.problem(name: "page_mock", arguments: ["tabId": "id", "action": "set", "url": "/a", "headers": ["X-Num": 1]]) == MCPMock.headersTypeError)
        #expect(MCPProtocol.problem(name: "page_mock", arguments: ["tabId": "id", "action": "set", "url": "/a", "headers": "bad"]) == MCPMock.headersTypeError)
        #expect(MCPProtocol.problem(name: "page_mock", arguments: ["tabId": "id", "action": "nope"]) == "action must be one of set, list, clear.")
        #expect(MCPProtocol.problem(name: "page_mock", arguments: ["tabId": "id", "action": "set", "url": "/a", "method": "TRACE"]) != nil)
        #expect(MCPProtocol.problem(name: "page_mock", arguments: ["tabId": "id", "action": "set", "url": "/a", "status": 199]) == "status must be at least 200.")
        #expect(MCPProtocol.problem(name: "page_mock", arguments: ["tabId": "id", "action": "set", "url": "/a", "status": 600]) == "status must be at most 599.")
        #expect(MCPProtocol.problem(name: "page_mock", arguments: ["tabId": "id", "action": "set", "url": "/a", "status": true]) == "status must be a whole number.")
    }

    @Test func mockMethodIsCaseInsensitiveWithoutRelaxingOtherEnums() {
        let allowedError = "method must be one of " + MCPMock.allowedMethods.sorted().joined(separator: ", ") + "."
        for method in ["get", "Post", "delete", "pUt", "patch", "Head", "options"] {
            #expect(MCPProtocol.problem(name: "page_mock", arguments: ["tabId": "id", "action": "set", "url": "/a", "method": method]) == nil,
                    "expected set to accept method \(method)")
            #expect(MCPProtocol.problem(name: "page_mock", arguments: ["tabId": "id", "action": "clear", "url": "/a", "method": method]) == nil,
                    "expected clear to accept method \(method)")
        }
        #expect(MCPProtocol.problem(name: "page_mock", arguments: ["tabId": "id", "action": "list", "method": "get"])
                == "list does not take url, method, status, body, contentType, headers or error.")
        #expect(MCPProtocol.problem(name: "page_mock", arguments: ["tabId": "id", "action": "clear", "method": "get"])
                == "method in clear requires url.")

        for invalid in ["fetch", "trace", "TRACE", ""] {
            #expect(MCPProtocol.problem(name: "page_mock", arguments: ["tabId": "id", "action": "set", "url": "/a", "method": invalid]) == allowedError)
            #expect(MCPProtocol.problem(name: "page_mock", arguments: ["tabId": "id", "action": "clear", "url": "/a", "method": invalid]) == allowedError)
        }
        #expect(MCPProtocol.problem(name: "page_mock", arguments: ["tabId": "id", "action": "list", "method": "TRACE"]) == allowedError)
        #expect(MCPProtocol.problem(name: "page_mock", arguments: ["tabId": "id", "action": "clear", "method": "TRACE"]) == allowedError)

        for nonString: Any in [123, true] {
            #expect(MCPProtocol.problem(name: "page_mock", arguments: ["tabId": "id", "action": "set", "url": "/a", "method": nonString]) == "method must be a string.")
        }

        // Unrelated enum properties must stay case-sensitive.
        #expect(MCPProtocol.problem(name: "page_mock", arguments: ["tabId": "id", "action": "SET", "url": "/a"]) == "action must be one of set, list, clear.")
        #expect(MCPProtocol.problem(name: "page_mock", arguments: ["tabId": "id", "action": "set", "url": "/a", "error": "failed"])
                == "error must be one of " + MCPMock.allowedErrorReasons.joined(separator: ", ") + ".")
        #expect(MCPProtocol.problem(name: "page_click", arguments: ["tabId": "id", "selector": "a", "button": "LEFT"]) == "button must be one of left, right, middle.")
        #expect(MCPProtocol.problem(name: "page_screenshot", arguments: ["tabId": "id", "format": "PNG"]) == "format must be one of jpeg, png.")
        #expect(MCPProtocol.problem(name: "page_dialog", arguments: ["tabId": "id", "action": "ACCEPT"]) == "action must be one of accept, dismiss.")
        #expect(MCPProtocol.problem(name: "page_history", arguments: ["tabId": "id", "action": "BACK"]) == "action must be one of back, forward, reload.")
        #expect(MCPProtocol.problem(name: "page_console", arguments: ["tabId": "id", "level": "ERROR"]) == "level must be one of all, warning, error.")
        #expect(MCPProtocol.problem(name: "page_wait", arguments: ["tabId": "id", "selector": "#go", "state": "VISIBLE"])
                == "state must be one of visible, hidden, attached, detached, actionable.")
    }

    @Test func pageSnapshotOffsetSchemaAndValidation() throws {
        let tool = try #require(MCPProtocol.tools.first { $0["name"] as? String == "page_snapshot" })
        let schema = try #require(tool["inputSchema"] as? [String: Any])
        let props = try #require(schema["properties"] as? [String: [String: Any]])
        #expect(props["offset"]?["type"] as? String == "integer")
        #expect(props["offset"]?["minimum"] as? Int == 0)
        #expect(props["offset"]?["maximum"] as? Int == 10_000_000)
        #expect((props["offset"]?["description"] as? String)?.contains("nextOffset") == true)

        #expect(MCPProtocol.validate(name: "page_snapshot", arguments: ["tabId": "id"]))
        #expect(MCPProtocol.validate(name: "page_snapshot", arguments: ["tabId": "id", "offset": 0]))
        #expect(MCPProtocol.validate(name: "page_snapshot", arguments: ["tabId": "id", "offset": 600, "interactive": true, "query": "save"]))
        #expect(MCPProtocol.validate(name: "page_snapshot", arguments: ["tabId": "id", "offset": 10_000_000]))
        #expect(MCPProtocol.problem(name: "page_snapshot", arguments: ["tabId": "id", "offset": -1]) == "offset must be at least 0.")
        #expect(MCPProtocol.problem(name: "page_snapshot", arguments: ["tabId": "id", "offset": 10_000_001]) == "offset must be at most 10000000.")
        #expect(MCPProtocol.problem(name: "page_snapshot", arguments: ["tabId": "id", "offset": 1.5]) == "offset must be a whole number.")
        #expect(MCPProtocol.problem(name: "page_snapshot", arguments: ["tabId": "id", "offset": true]) == "offset must be a whole number.")
        #expect(MCPProtocol.problem(name: "page_snapshot", arguments: ["tabId": "id", "offset": "10"]) == "offset must be a whole number.")
        #expect(props["compact"]?["type"] as? String == "boolean")
        #expect((props["compact"]?["description"] as? String)?.contains("columns") == true)
        #expect(MCPProtocol.validate(name: "page_snapshot", arguments: ["tabId": "id", "compact": true, "offset": 5]))
        #expect(MCPProtocol.validate(name: "page_snapshot", arguments: ["tabId": "id", "compact": false]))
        #expect(MCPProtocol.problem(name: "page_snapshot", arguments: ["tabId": "id", "compact": "true"]) == "compact must be true or false.")
        #expect(MCPProtocol.problem(name: "page_snapshot", arguments: ["tabId": "id", "compact": 1]) == "compact must be true or false.")
    }

    @Test func pageSnapshotMaxElementsSchemaAndValidation() throws {
        let tool = try #require(MCPProtocol.tools.first { $0["name"] as? String == "page_snapshot" })
        let schema = try #require(tool["inputSchema"] as? [String: Any])
        let props = try #require(schema["properties"] as? [String: [String: Any]])
        #expect(props["maxElements"]?["type"] as? String == "integer")
        #expect(props["maxElements"]?["minimum"] as? Int == 1)
        #expect(props["maxElements"]?["maximum"] as? Int == 600)
        #expect((props["maxElements"]?["description"] as? String)?.contains("600") == true)

        #expect(MCPProtocol.validate(name: "page_snapshot", arguments: ["tabId": "id", "maxElements": 1]))
        #expect(MCPProtocol.validate(name: "page_snapshot", arguments: ["tabId": "id", "maxElements": 50, "offset": 100, "interactive": true]))
        #expect(MCPProtocol.validate(name: "page_snapshot", arguments: ["tabId": "id", "maxElements": 600]))
        #expect(MCPProtocol.problem(name: "page_snapshot", arguments: ["tabId": "id", "maxElements": 0]) == "maxElements must be at least 1.")
        #expect(MCPProtocol.problem(name: "page_snapshot", arguments: ["tabId": "id", "maxElements": -5]) == "maxElements must be at least 1.")
        #expect(MCPProtocol.problem(name: "page_snapshot", arguments: ["tabId": "id", "maxElements": 601]) == "maxElements must be at most 600.")
        #expect(MCPProtocol.problem(name: "page_snapshot", arguments: ["tabId": "id", "maxElements": 1.5]) == "maxElements must be a whole number.")
        #expect(MCPProtocol.problem(name: "page_snapshot", arguments: ["tabId": "id", "maxElements": true]) == "maxElements must be a whole number.")
        #expect(MCPProtocol.problem(name: "page_snapshot", arguments: ["tabId": "id", "maxElements": "10"]) == "maxElements must be a whole number.")
    }

    @Test func pageSnapshotViewportSchemaAndValidation() throws {
        let tool = try #require(MCPProtocol.tools.first { $0["name"] as? String == "page_snapshot" })
        let schema = try #require(tool["inputSchema"] as? [String: Any])
        let props = try #require(schema["properties"] as? [String: [String: Any]])
        #expect(props["viewport"]?["type"] as? String == "boolean")
        #expect((props["viewport"]?["description"] as? String)?.contains("viewport") == true)

        #expect(MCPProtocol.validate(name: "page_snapshot", arguments: ["tabId": "id"]))
        #expect(MCPProtocol.validate(name: "page_snapshot", arguments: ["tabId": "id", "viewport": true]))
        #expect(MCPProtocol.validate(name: "page_snapshot", arguments: ["tabId": "id", "viewport": false]))
        #expect(MCPProtocol.validate(name: "page_snapshot", arguments: ["tabId": "id", "viewport": true, "interactive": true, "query": "save", "offset": 10]))
        #expect(MCPProtocol.problem(name: "page_snapshot", arguments: ["tabId": "id", "viewport": "true"]) == "viewport must be true or false.")
        #expect(MCPProtocol.problem(name: "page_snapshot", arguments: ["tabId": "id", "viewport": 1]) == "viewport must be true or false.")
    }

    @Test func waitNotTextTitleAndSnapshotSelectorValidation() throws {
        let snap = try #require(MCPProtocol.tools.first { $0["name"] as? String == "page_snapshot" })
        let snapProps = try #require((snap["inputSchema"] as? [String: Any])?["properties"] as? [String: [String: Any]])
        #expect(snapProps["selector"]?["type"] as? String == "string")
        #expect(MCPProtocol.validate(name: "page_snapshot", arguments: ["tabId": "id", "selector": "#panel"]))
        #expect(MCPProtocol.problem(name: "page_snapshot", arguments: ["tabId": "id", "selector": ""]) == "selector must be 1–2048 bytes.")
        #expect(MCPProtocol.problem(name: "page_snapshot", arguments: ["tabId": "id", "selector": "#panel", "rootRef": "e-1"]) == "Give one scope: rootRef or selector.")

        let wait = try #require(MCPProtocol.tools.first { $0["name"] as? String == "page_wait" })
        let waitProps = try #require((wait["inputSchema"] as? [String: Any])?["properties"] as? [String: [String: Any]])
        #expect(waitProps["text"]?["type"] as? String == "string")
        #expect(waitProps["notText"]?["type"] as? String == "string")
        #expect(waitProps["title"]?["type"] as? String == "string")
        #expect(waitProps["url"]?["type"] as? String == "string")
        #expect(waitProps["urlPrefix"]?["type"] as? String == "string")
        #expect(waitProps["timeoutMs"]?["maximum"] as? Int == 30_000)
        #expect(MCPProtocol.validate(name: "page_wait", arguments: ["tabId": "id", "text": "Ready", "notText": "Loading...", "title": "Dashboard", "url": "https://example.com/"]))
        #expect(MCPProtocol.validate(name: "page_wait", arguments: ["tabId": "id", "urlPrefix": "https://example.com/orders/"]))
        #expect(MCPProtocol.validate(name: "page_wait", arguments: ["tabId": "id", "timeoutMs": 0]))
        #expect(MCPProtocol.validate(name: "page_wait", arguments: ["tabId": "id", "timeoutMs": 10_000]))
        #expect(MCPProtocol.validate(name: "page_wait", arguments: ["tabId": "id", "timeoutMs": 30_000]))
        #expect(MCPProtocol.problem(name: "page_wait", arguments: ["tabId": "id", "timeoutMs": 30_001]) == "timeoutMs must be at most 30000.")
        #expect(MCPProtocol.problem(name: "page_wait", arguments: ["tabId": "id", "text": ""]) == "text must not be empty.")
        #expect(MCPProtocol.problem(name: "page_wait", arguments: ["tabId": "id", "notText": ""]) == "notText must not be empty.")
        #expect(MCPProtocol.problem(name: "page_wait", arguments: ["tabId": "id", "title": ""]) == "title must not be empty.")
        #expect(MCPProtocol.problem(name: "page_wait", arguments: ["tabId": "id", "url": ""]) == "url must not be empty.")
        #expect(MCPProtocol.problem(name: "page_wait", arguments: ["tabId": "id", "urlPrefix": ""]) == "urlPrefix must not be empty.")
        #expect(MCPProtocol.problem(name: "page_wait", arguments: ["tabId": "id", "url": "https://example.com/", "urlPrefix": "https://example.com/"]) == "Give one URL condition: url or urlPrefix.")
        let waitCall = try JSONSerialization.data(withJSONObject: ["method": "tools/call", "params": ["name": "page_wait", "arguments": ["tabId": "id", "timeoutMs": 30_000]]])
        #expect(MCPProtocol.responseTimeout(waitCall) == 45)
        #expect(MCPProtocol.clampedWaitTimeoutMs(nil) == 10_000)
        #expect(MCPProtocol.clampedWaitTimeoutMs(-5) == 0)
        #expect(MCPProtocol.clampedWaitTimeoutMs(0) == 0)
        #expect(MCPProtocol.clampedWaitTimeoutMs(15_000) == 15_000)
        #expect(MCPProtocol.clampedWaitTimeoutMs(30_000) == 30_000)
        #expect(MCPProtocol.clampedWaitTimeoutMs(99_999) == 30_000)
        for tool in MCPProtocol.inputTools {
            #expect(MCPProtocol.requiresOpenPeer(tool), "\(tool) should require an open peer")
        }
        #expect(MCPProtocol.requiresOpenPeer("page_wait"))
        #expect(!MCPProtocol.requiresOpenPeer("page_read"))
        #expect(!MCPProtocol.requiresOpenPeer("page_batch"))
    }

    @Test func schemaMaxLengthMatchesValidatorAcrossAllTools() throws {
        func baseArguments(for toolName: String, testing key: String) -> [String: Any] {
            switch toolName {
            case "tabs_search":
                return ["query": "example"]
            case "tab_open":
                return ["url": "https://example.com"]
            case "page_viewport":
                return ["tabId": "id", "reset": true]
            case "page_navigate":
                return ["tabId": "id", "url": "https://example.com"]
            case "page_history":
                return ["tabId": "id", "action": "reload"]
            case "page_evaluate":
                return ["tabId": "id", "expression": "1"]
            case "page_click", "page_hover", "page_styles":
                var args: [String: Any] = ["tabId": "id"]
                if key != "ref" && key != "selector" { args["selector"] = "#el" }
                return args
            case "page_scroll":
                return ["tabId": "id", "dy": 100]
            case "page_type":
                return ["tabId": "id", "text": "a"]
            case "page_fill":
                var args: [String: Any] = ["tabId": "id", "text": "a"]
                if key != "ref" && key != "selector" { args["selector"] = "#in" }
                return args
            case "page_press":
                return ["tabId": "id", "key": "Enter"]
            case "page_drag":
                var args: [String: Any] = ["tabId": "id"]
                if key == "ref" || key == "selector" {
                    args["targetSelector"] = "#drop"
                } else if key == "targetRef" || key == "targetSelector" {
                    args["selector"] = "#src"
                } else {
                    args["selector"] = "#src"
                    args["targetSelector"] = "#drop"
                }
                return args
            case "page_upload":
                var args: [String: Any] = ["tabId": "id", "paths": ["/tmp/a"]]
                if key != "ref" && key != "selector" { args["selector"] = "input" }
                return args
            case "page_download":
                return ["tabId": "id", "url": "https://example.com/file"]
            case "download_status", "download_cancel":
                return ["tabId": "id", "downloadId": "d1"]
            case "page_select":
                var args: [String: Any] = ["tabId": "id"]
                if key != "ref" && key != "selector" { args["selector"] = "select" }
                if key != "value" && key != "label" { args["value"] = "a" }
                return args
            case "page_dialog":
                return ["tabId": "id", "action": "accept"]
            case "page_batch":
                return ["tabId": "id", "steps": [["tool": "page_read"]]]
            case "site_notes":
                return ["action": "set", "text": "note"]
            case "history_search", "tabs_list":
                return [:]
            case "tab_move":
                return key == "tabId" ? ["tabId": "id", "space": "Work"] : ["tabId": "id"]
            case "tab_update":
                return key == "tabId" ? ["tabId": "id", "title": "Title"] : ["tabId": "id"]
            case "folder_create":
                return ["name": "Folder"]
            case "folder_rename":
                return ["folder": "Folder", "name": "Renamed"]
            case "folder_delete":
                return ["folder": "Folder"]
            case "page_mock":
                return ["tabId": "id", "action": "set", "url": "/api"]
            case "tab_handoff":
                let action = key == "reason" ? "start" : key == "handoffId" ? "resume" : "status"
                return ["tabId": "id", "action": action]
            case "browser_headers":
                return ["action": "set", "domains": ["example.com"], "requestHeaders": ["X-Test": "1"]]
            case "browser_repl":
                return ["code": "return 1;"]
            case "page_wait" where key == "match":
                return ["tabId": "id", "event": "console"]
            default:
                return ["tabId": "id"]
            }
        }

        let syntaxOnlyKeys: Set<String> = ["key", "modifiers"]
        var checkedStringProperties = 0
        var checkedItemMaxLengths = 0

        for tool in MCPProtocol.tools {
            let name = try #require(tool["name"] as? String)
            let schema = try #require(tool["inputSchema"] as? [String: Any])
            let properties = try #require(schema["properties"] as? [String: [String: Any]])
            for (key, prop) in properties {
                let type = try #require(prop["type"] as? String)
                if type == "string" {
                    if prop["enum"] != nil || syntaxOnlyKeys.contains(key) || (name == "tabs_search" && key == "section") {
                        continue
                    }
                    checkedStringProperties += 1
                    var validArgs = baseArguments(for: name, testing: key)
                    var invalidArgs = validArgs
                    if prop["format"] as? String == "uuid" {
                        let maxLength = try #require(prop["maxLength"] as? Int)
                        #expect(maxLength == 36, "\(name).\(key) uuid maxLength")
                        validArgs[key] = "00000000-0000-4000-8000-000000000001"
                        invalidArgs[key] = String(repeating: "a", count: maxLength + 1)
                    } else {
                        let limit = (prop["maxLength"] as? Int) ?? MCPProtocol.stringLimit
                        let prefix = (name == "page_mock" && key == "url") ? "/" : ""
                        validArgs[key] = prefix + String(repeating: "a", count: limit - prefix.count)
                        invalidArgs[key] = prefix + String(repeating: "a", count: limit + 1 - prefix.count)
                    }
                    #expect(MCPProtocol.problem(name: name, arguments: validArgs) == nil,
                            "\(name).\(key) should accept value at schema maxLength")
                    #expect(MCPProtocol.problem(name: name, arguments: invalidArgs) != nil,
                            "\(name).\(key) should reject value past schema maxLength")
                } else if type == "array",
                          let items = prop["items"] as? [String: Any],
                          items["type"] as? String == "string",
                          let itemMaxLength = items["maxLength"] as? Int {
                    checkedItemMaxLengths += 1
                    var validArgs = baseArguments(for: name, testing: key)
                    var invalidArgs = validArgs
                    let prefix = (name == "page_upload" && key == "paths") ? "/" : ""
                    validArgs[key] = [prefix + String(repeating: "a", count: itemMaxLength - prefix.count)]
                    invalidArgs[key] = [prefix + String(repeating: "a", count: itemMaxLength + 1 - prefix.count)]
                    #expect(MCPProtocol.problem(name: name, arguments: validArgs) == nil,
                            "\(name).\(key) item should accept value at schema maxLength \(itemMaxLength)")
                    #expect(MCPProtocol.problem(name: name, arguments: invalidArgs) != nil,
                            "\(name).\(key) item should reject value past schema maxLength \(itemMaxLength)")
                }
            }
        }
        #expect(checkedStringProperties > 50)
        #expect(checkedItemMaxLengths == 3)

        // Pin exact per-tool text and smaller-limit schemas against indiscriminate global overwrites.
        let propsByTool = Dictionary(uniqueKeysWithValues: MCPProtocol.tools.compactMap { tool -> (String, [String: [String: Any]])? in
            guard let name = tool["name"] as? String,
                  let schema = tool["inputSchema"] as? [String: Any],
                  let props = schema["properties"] as? [String: [String: Any]] else { return nil }
            return (name, props)
        })
        #expect(MCPProtocol.siteNotesLimit == MCPSiteNotes.limit)
        #expect(propsByTool["site_notes"]?["text"]?["maxLength"] as? Int == MCPProtocol.siteNotesLimit)
        #expect(propsByTool["page_type"]?["text"]?["maxLength"] as? Int == MCPInputPlan.textLimit)
        #expect(propsByTool["page_fill"]?["text"]?["maxLength"] as? Int == MCPInputPlan.textLimit)
        #expect(propsByTool["page_wait"]?["text"]?["maxLength"] == nil)
        #expect(MCPProtocol.problem(name: "page_wait", arguments: ["tabId": "id", "text": String(repeating: "a", count: MCPInputPlan.textLimit + 1)]) == nil)
        #expect(MCPProtocol.problem(name: "page_wait", arguments: ["tabId": "id", "text": String(repeating: "a", count: MCPProtocol.stringLimit)]) == nil)
        #expect(MCPProtocol.problem(name: "page_wait", arguments: ["tabId": "id", "text": String(repeating: "a", count: MCPProtocol.stringLimit + 1)]) != nil)
        #expect(propsByTool["page_select"]?["value"]?["maxLength"] as? Int == 2048)
        #expect(propsByTool["page_select"]?["label"]?["maxLength"] as? Int == 2048)
        #expect(propsByTool["page_dialog"]?["promptText"]?["maxLength"] as? Int == 10_000)
        #expect(propsByTool["browser_headers"]?["id"]?["maxLength"] as? Int == BrowserHeaders.maxRuleIDLength)
    }

    @Test func toolDescriptionsAndSelectorSchemasMatchRuntimeContract() throws {
        func tool(_ name: String) throws -> [String: Any] {
            try #require(MCPProtocol.tools.first { $0["name"] as? String == name })
        }
        func description(_ name: String) throws -> String {
            try #require(try tool(name)["description"] as? String)
        }
        func properties(_ name: String) throws -> [String: [String: Any]] {
            let schema = try #require(try tool(name)["inputSchema"] as? [String: Any])
            return try #require(schema["properties"] as? [String: [String: Any]])
        }

        let waitSelectorDesc = try #require(try properties("page_wait")["selector"]?["description"] as? String)
        #expect(waitSelectorDesc.contains("actionable"))
        #expect(waitSelectorDesc.contains("unique"))
        #expect(!waitSelectorDesc.contains("matching one element"))

        for other in ["page_read", "page_snapshot", "page_screenshot", "page_styles",
                      "page_click", "page_hover", "page_scroll", "page_type", "page_fill",
                      "page_press", "page_drag", "page_upload", "page_select"] {
            let desc = try #require(try properties(other)["selector"]?["description"] as? String)
            #expect(desc.contains("one element"), "\(other).selector should note unique main-document match")
        }

        let tabsListDesc = try description("tabs_list")
        for token in ["owned", "ownedOnly", "blocker", "openerTabId", "splitId", "splitPaneIndex", "splitPaneCount"] {
            #expect(tabsListDesc.contains(token), "tabs_list description missing \(token)")
        }
        let tabsListProps = try properties("tabs_list")
        #expect(tabsListProps["ownedOnly"]?["type"] as? String == "boolean")
        #expect(MCPProtocol.validate(name: "tabs_list", arguments: [:]))
        #expect(MCPProtocol.validate(name: "tabs_list", arguments: ["ownedOnly": true]))
        #expect(MCPProtocol.validate(name: "tabs_list", arguments: ["ownedOnly": false]))
        #expect(MCPProtocol.problem(name: "tabs_list", arguments: ["ownedOnly": "yes"]) == "ownedOnly must be true or false.")

        let tabOpenDesc = try description("tab_open")
        #expect(tabOpenDesc.contains("Show what agents do"))
        #expect(tabOpenDesc.contains("ignoring"))
        for param in ["width", "height", "deviceScaleFactor", "mobile", "colorScheme", "handoffCapable"] {
            #expect(tabOpenDesc.contains(param))
        }

        for pointTool in MCPProtocol.pointTools {
            let props = try properties(pointTool)
            #expect(props["x"]?["minimum"] as? Int == 0, "\(pointTool).x should declare minimum 0")
            #expect(props["y"]?["minimum"] as? Int == 0, "\(pointTool).y should declare minimum 0")
        }
        let dragPathProps = try #require(((try properties("page_drag")["path"]?["items"] as? [String: Any])?["properties"] as? [String: [String: Any]]))
        #expect(dragPathProps["x"]?["minimum"] as? Int == 0)
        #expect(dragPathProps["y"]?["minimum"] as? Int == 0)

        let tabCloseDesc = try description("tab_close")
        #expect(tabCloseDesc.contains("windowless"))

        let screenshotDesc = try description("page_screenshot")
        for toolName in ["page_click", "page_hover", "page_scroll", "page_upload", "page_drag"] {
            #expect(screenshotDesc.contains(toolName), "page_screenshot description missing \(toolName)")
        }

        let fillDesc = try description("page_fill")
        #expect(fillDesc.contains("datetime-local"))

        let snapshotDesc = try description("page_snapshot")
        #expect(snapshotDesc.contains("every word must appear in the element's name or equal its role"))
        let snapshotQueryDesc = try #require(try properties("page_snapshot")["query"]?["description"] as? String)
        #expect(snapshotQueryDesc.contains("name") && snapshotQueryDesc.contains("role"))
    }

    @Test(.bug("https://github.com/crabrowser/cra/issues/2133")) func foldersCanBeRenamedAndDeleted() throws {
        let names = Set(MCPProtocol.tools.compactMap { $0["name"] as? String })
        #expect(names.isSuperset(of: ["folder_create", "folder_rename", "folder_delete"]))
        #expect(!MCPProtocol.readTools.contains("folder_rename") && !MCPProtocol.readTools.contains("folder_delete"))
        #expect(MCPProtocol.validate(name: "folder_rename", arguments: ["folder": "Old", "name": "New"]))
        #expect(MCPProtocol.validate(name: "folder_delete", arguments: ["folder": "Old", "space": "Work", "moveTabsToToday": true]))
        #expect(!MCPProtocol.validate(name: "folder_rename", arguments: ["folder": "Old"]))
        #expect(!MCPProtocol.validate(name: "folder_delete", arguments: [:]))
        #expect(MCPProtocol.problem(name: "folder_rename", arguments: ["folder": "Old", "name": "  "]) == "name must not be empty.")
        #expect(MCPProtocol.problem(name: "folder_delete", arguments: ["folder": "Old", "moveTabsToToday": "yes"]) == "moveTabsToToday must be true or false.")
    }

    @Test func tabMoveRejectsSelfAsAfterCaseInsensitively() {
        let id = "00000000-0000-4000-8000-00000000000a"
        #expect(MCPProtocol.problem(name: "tab_move", arguments: ["tabId": id, "after": id]) == "after must be another tab from tabs_list.")
        #expect(MCPProtocol.problem(name: "tab_move", arguments: ["tabId": id, "after": id.uppercased(), "space": "Work"]) == "after must be another tab from tabs_list.")
        #expect(MCPProtocol.problem(name: "tab_move", arguments: ["tabId": id, "after": "00000000-0000-4000-8000-00000000000b"]) == nil)
        // Non-UUID tabIds stay open for MCPServer's unknownTab reply instead of turning into -32602.
        #expect(MCPProtocol.problem(name: "tab_move", arguments: ["tabId": "id", "after": "id"]) == nil)
    }

    @Test func toolsListWireSizeStaysWithinBudget() throws {
        // Match MCPSession.swift wire serialization (compact JSON, sorted keys).
        let fullResponse = MCPProtocol.result(id: 1, value: ["tools": MCPProtocol.tools])
        let fullData = try JSONSerialization.data(withJSONObject: fullResponse, options: [.sortedKeys])
        let disabled = MCPSettings(allowsScripts: false, allowsHistory: false, allowsRepl: false).disabledTools
        let defaultTools = MCPProtocol.tools.filter { !disabled.contains($0["name"] as? String ?? "") }
        let defaultResponse = MCPProtocol.result(id: 1, value: ["tools": defaultTools])
        let defaultData = try JSONSerialization.data(withJSONObject: defaultResponse, options: [.sortedKeys])

        #expect(MCPProtocol.tools.count == 42)
        #expect(defaultTools.count == 37)
        #expect(fullData.count <= 34_000, "tools/list full wire size \(fullData.count) B exceeds 34,000 B budget")
        #expect(defaultData.count <= 30_000, "tools/list default wire size \(defaultData.count) B exceeds 30,000 B budget")

        let compactTools = MCPProtocol.tools.filter { $0["name"] as? String == "browser_repl" }
        let compactData = try JSONSerialization.data(withJSONObject: MCPProtocol.result(id: 1, value: ["tools": compactTools]), options: [.sortedKeys])
        #expect(compactTools.count == 1)
        #expect(compactData.count <= 1_000, "compact tools/list wire size \(compactData.count) B unexpectedly large")

        for tool in MCPProtocol.tools {
            let name = try #require(tool["name"] as? String)
            let desc = try #require(tool["description"] as? String)
            #expect(!desc.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, "\(name) description is empty")
            let schema = try #require(tool["inputSchema"] as? [String: Any])
            let props = try #require(schema["properties"] as? [String: [String: Any]])
            for (propName, propSchema) in props {
                if let propDesc = propSchema["description"] as? String {
                    #expect(!propDesc.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, "\(name).\(propName) description is empty")
                }
            }
        }
    }

    @Test func resilienceConstantsAndRequestIDs() {
        #expect(MCPProtocol.inFlightLimit == 32)
        #expect(MCPProtocol.requestTimeoutCode == -31002)
        // JSON-RPC and MCP own -32768...-32000; -32002 there is MCP's "Resource not found".
        #expect(!(-32768 ... -32000).contains(MCPProtocol.requestTimeoutCode))
        #expect(MCPProtocol.overloadCode == -32003)
        #expect(MCPProtocol.requestTimeoutCode != MCPProtocol.fullCode)
        #expect(MCPProtocol.overloadCode != MCPProtocol.fullCode)

        #expect(MCPProtocol.isValidRequestID("abc"))
        #expect(MCPProtocol.isValidRequestID(String(repeating: "a", count: 256)))
        #expect(!MCPProtocol.isValidRequestID(String(repeating: "a", count: 257)))
        #expect(!MCPProtocol.isValidRequestID(String(repeating: "é", count: 129)))
        #expect(MCPProtocol.isValidRequestID(NSNumber(value: 0)))
        #expect(MCPProtocol.isValidRequestID(NSNumber(value: 1)))
        #expect(MCPProtocol.isValidRequestID(NSNumber(value: 42)))
        #expect(!MCPProtocol.isValidRequestID(NSNumber(value: true)))
        #expect(!MCPProtocol.isValidRequestID(NSNumber(value: false)))
        #expect(!MCPProtocol.isValidRequestID(NSNull()))
        #expect(!MCPProtocol.isValidRequestID(["id"]))

        #expect(MCPProtocol.requestKey("1") == "s:1")
        #expect(MCPProtocol.requestKey(NSNumber(value: 1)) == "n:1")
        #expect(MCPProtocol.requestKey("1") != MCPProtocol.requestKey(NSNumber(value: 1)))
        #expect(MCPProtocol.requestKey(NSNumber(value: true)) == nil)
        #expect(MCPProtocol.requestKey(NSNumber(value: false)) == nil)
        #expect(MCPProtocol.requestKey(String(repeating: "x", count: 257)) == nil)
        #expect(MCPProtocol.requestKey(NSNull()) == nil)
    }

    @Test func cancelledRequestKeyAndResponseTimeoutParsed() throws {
        let cancelInt: [String: Any] = [
            "jsonrpc": "2.0",
            "method": "notifications/cancelled",
            "params": ["requestId": NSNumber(value: 7)]
        ]
        #expect(MCPProtocol.cancelledRequestKey(in: cancelInt) == "n:7")

        let cancelStr: [String: Any] = [
            "jsonrpc": "2.0",
            "method": "notifications/cancelled",
            "params": ["requestId": "req-7"]
        ]
        #expect(MCPProtocol.cancelledRequestKey(in: cancelStr) == "s:req-7")

        // Non-notifications or invalid requestIds are rejected.
        let withID = cancelInt.merging(["id": 1]) { _, v in v }
        let withNullID = cancelInt.merging(["id": NSNull()]) { _, v in v }
        let wrongVersion = cancelInt.merging(["jsonrpc": "1.0"]) { _, v in v }
        let wrongMethod = cancelInt.merging(["method": "notifications/other"]) { _, v in v }
        let boolTarget: [String: Any] = [
            "jsonrpc": "2.0",
            "method": "notifications/cancelled",
            "params": ["requestId": NSNumber(value: true)]
        ]
        let longTarget: [String: Any] = [
            "jsonrpc": "2.0",
            "method": "notifications/cancelled",
            "params": ["requestId": String(repeating: "z", count: 257)]
        ]
        for bad in [withID, withNullID, wrongVersion, wrongMethod, boolTarget, longTarget, ["jsonrpc": "2.0", "method": "notifications/cancelled"]] {
            #expect(MCPProtocol.cancelledRequestKey(in: bad) == nil)
        }
        #expect(MCPProtocol.cancelledRequestKey(in: nil) == nil)

        let payloads: [([String: Any], Double)] = [
            (["jsonrpc": "2.0", "id": 1, "method": "ping"], 20),
            (["jsonrpc": "2.0", "id": 1, "method": "tools/call", "params": ["name": "tabs_list", "arguments": [:]]], 20),
            (["jsonrpc": "2.0", "id": 1, "method": "tools/call", "params": ["name": "page_wait", "arguments": ["tabId": "t"]]], MCPProtocol.waitResponseTimeout),
            (["jsonrpc": "2.0", "id": 1, "method": "tools/call", "params": ["name": "page_click", "arguments": ["tabId": "t", "ref": "r1"]]], 120),
            (["jsonrpc": "2.0", "id": 1, "method": "tools/call", "params": ["name": "page_pdf", "arguments": ["tabId": "t"]]], 120),
            (["jsonrpc": "2.0", "id": 1, "method": "tools/call", "params": ["name": "page_batch", "arguments": ["tabId": "t", "steps": []]]], 600),
            (["jsonrpc": "2.0", "id": 1, "method": "tools/call", "params": ["name": "page_screenshot", "arguments": ["tabId": "t"]]], 20),
            (["jsonrpc": "2.0", "id": 1, "method": "tools/call", "params": ["name": "page_screenshot", "arguments": ["tabId": "t", "fullPage": true]]], 120),
            (["jsonrpc": "2.0", "id": 1, "method": "tools/call", "params": ["name": "tab_handoff", "arguments": ["tabId": "t", "action": "wait", "timeoutMs": 5000]]], 10),
            (["jsonrpc": "2.0", "id": 1, "method": "tools/call", "params": ["name": "browser_repl", "arguments": ["code": "return 1;"]]], 40),
            (["jsonrpc": "2.0", "id": 1, "method": "tools/call", "params": ["name": "browser_repl", "arguments": ["code": "return 1;", "timeoutMs": 1_000]]], 11),
            (["jsonrpc": "2.0", "id": 1, "method": "tools/call", "params": ["name": "browser_repl", "arguments": ["code": "return 1;", "timeoutMs": 120_000]]], 130),
            (["jsonrpc": "2.0", "id": 1, "method": "tools/call", "params": ["name": "browser_repl", "arguments": ["code": "return 1;", "timeoutMs": 500]]], 11),
            (["jsonrpc": "2.0", "id": 1, "method": "tools/call", "params": ["name": "browser_repl", "arguments": ["code": "return 1;", "timeoutMs": 999_999]]], 130),
        ]
        for (obj, expected) in payloads {
            let data = try JSONSerialization.data(withJSONObject: obj)
            #expect(MCPProtocol.responseTimeout(parsed: obj) == expected)
            #expect(MCPProtocol.responseTimeout(data) == expected)
        }
        #expect(MCPProtocol.responseTimeout(parsed: nil) == 20)
    }

    @Test func timeoutOverloadRepliesAndFullMessageIsolation() throws {
        let timeoutData = MCPProtocol.timeoutReply(parsed: ["method": "tools/list"], id: 9, seconds: 20)
        let timeoutObj = try #require(try JSONSerialization.jsonObject(with: timeoutData) as? [String: Any])
        #expect(timeoutObj["id"] as? Int == 9)
        let timeoutErr = try #require(timeoutObj["error"] as? [String: Any])
        #expect(timeoutErr["code"] as? Int == MCPProtocol.requestTimeoutCode)
        #expect((timeoutErr["message"] as? String)?.contains("20 s") == true)
        #expect((timeoutErr["message"] as? String)?.contains("inspect state") == true)
        #expect(MCPProtocol.fullMessage(in: timeoutData) == nil)

        let fractionalTimeout = try #require(try JSONSerialization.jsonObject(with: MCPProtocol.timeoutReply(parsed: nil, id: "x", seconds: 0.25)) as? [String: Any])
        #expect(((fractionalTimeout["error"] as? [String: Any])?["message"] as? String)?.contains("0.25 s") == true)

        let invalidIDTimeout = try #require(try JSONSerialization.jsonObject(with: MCPProtocol.timeoutReply(parsed: nil, id: NSNumber(value: true), seconds: .infinity)) as? [String: Any])
        #expect(invalidIDTimeout["id"] is NSNull)

        let overloadData = MCPProtocol.overloadReply(id: "req-33")
        let overloadObj = try #require(try JSONSerialization.jsonObject(with: overloadData) as? [String: Any])
        #expect(overloadObj["id"] as? String == "req-33")
        let overloadErr = try #require(overloadObj["error"] as? [String: Any])
        #expect(overloadErr["code"] as? Int == MCPProtocol.overloadCode)
        #expect((overloadErr["message"] as? String)?.contains("limit \(MCPProtocol.inFlightLimit)") == true)
        #expect(MCPProtocol.fullMessage(in: overloadData) == nil)

        let invalidIDOverload = try #require(try JSONSerialization.jsonObject(with: MCPProtocol.overloadReply(id: String(repeating: "a", count: 257))) as? [String: Any])
        #expect(invalidIDOverload["id"] is NSNull)
    }

    @Test(.bug("https://github.com/crabrowser/cra/issues/2715")) func timedOutToolCallIsAToolError() throws {
        let call: [String: Any] = ["jsonrpc": "2.0", "id": 2, "method": "tools/call", "params": ["name": "page_click", "arguments": [:]]]
        let line = MCPProtocol.timeoutReply(parsed: call, id: 2, seconds: 120)
        let reply = try #require(try JSONSerialization.jsonObject(with: line) as? [String: Any])
        #expect(reply["id"] as? Int == 2 && reply["error"] == nil)
        let result = try #require(reply["result"] as? [String: Any])
        #expect(result["isError"] as? Bool == true)
        let text = (result["content"] as? [[String: Any]])?.first?["text"] as? String
        #expect(text?.contains("timed out after 120 s") == true && text?.contains("inspect state") == true)
        // No `input`: Cra can't say whether the page got any of it.
        let structured = try #require(result["structuredContent"] as? [String: Any])
        #expect(Array(structured.keys) == ["error"])
        #expect(structured["error"] as? [String: String] == ["code": "timed_out"])

        // A shell user's `cra` still fails.
        #expect(MCPCommandLine.isAnswer(line))
        let printed = MCPCommandLine.output(for: line, command: .call("page_click", arguments: "{}"), json: true)
        #expect(printed.failed)
        #expect(printed.structuredContent == #"{"error":{"code":"timed_out"}}"#)
    }

    @MainActor @Test(.bug("https://github.com/crabrowser/cra/issues/2715")) func admitInFlightHandlesAllBranches() throws {
        let ping = Data(#"{"jsonrpc":"2.0","id":1,"method":"ping"}"#.utf8)
        let cancel = Data(#"{"jsonrpc":"2.0","method":"notifications/cancelled","params":{"requestId":1}}"#.utf8)
        let note = Data(#"{"jsonrpc":"2.0","method":"notifications/initialized"}"#.utf8)
        let malformed = Data("{not-json".utf8)
        let boolID = Data(#"{"jsonrpc":"2.0","id":true,"method":"ping"}"#.utf8)
        let nonV2 = Data(#"{"jsonrpc":"1.0","id":5,"method":"ping"}"#.utf8)
        let missingMethod = Data(#"{"jsonrpc":"2.0"}"#.utf8)

        if case .dispatch(let parsed) = MCPProtocol.admitInFlight(line: ping, inFlight: 31, limit: 32) {
            #expect((parsed as? [String: Any])?["method"] as? String == "ping")
        } else {
            Issue.record("expected dispatch under limit")
        }

        if case .dispatch = MCPProtocol.admitInFlight(line: note, inFlight: 0, limit: 32) {
        } else {
            Issue.record("expected notification dispatch under limit")
        }

        // notifications/cancelled always bypasses the limit.
        if case .cancel(let key) = MCPProtocol.admitInFlight(line: cancel, inFlight: 32, limit: 32) {
            #expect(key == "n:1")
        } else {
            Issue.record("expected cancel bypass at limit")
        }

        if case .dropNotification = MCPProtocol.admitInFlight(line: note, inFlight: 32, limit: 32) {
        } else {
            Issue.record("expected notification drop at limit")
        }

        if case .rejectOverload(let data) = MCPProtocol.admitInFlight(line: ping, inFlight: 32, limit: 32) {
            let obj = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
            #expect(obj["id"] as? Int == 1)
            #expect((obj["error"] as? [String: Any])?["code"] as? Int == MCPProtocol.overloadCode)
        } else {
            Issue.record("expected overload reject for id 1")
        }

        // What can't be a request gets the same answer at the limit as below it (MCPSession).
        for (line, code) in [(malformed, -32700), (boolID, -32600), (nonV2, -32600), (missingMethod, -32600)] {
            var below: Data?
            MCPSession().receive(line, perform: { _, _, _ in }) { below = $0 }
            if case .rejectOverload(let data) = MCPProtocol.admitInFlight(line: line, inFlight: 32, limit: 32) {
                let obj = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
                #expect(obj["id"] is NSNull)
                #expect((obj["error"] as? [String: Any])?["code"] as? Int == code)
                #expect(data == below)
            } else {
                Issue.record("expected an error reply with null id")
            }
        }

        // A response is never answered and never takes a slot.
        for text in [#"{"jsonrpc":"2.0","id":1,"result":{}}"#, #"{"jsonrpc":"2.0","id":"a","error":{"code":1,"message":"x"}}"#] {
            for inFlight in [0, 32] {
                if case .dropNotification = MCPProtocol.admitInFlight(line: Data(text.utf8), inFlight: inFlight, limit: 32) {
                } else {
                    Issue.record("expected a response to be dropped with \(inFlight) in flight")
                }
            }
        }
    }

    @Test func browserReplArgumentsSchemaAndResponseTimeout() throws {
        #expect(!MCPProtocol.readTools.contains("browser_repl"))
        let tool = try #require(MCPProtocol.tools.first { $0["name"] as? String == "browser_repl" })
        let annotations = try #require(tool["annotations"] as? [String: Bool])
        #expect(annotations["readOnlyHint"] == false && annotations["destructiveHint"] == true)
        let schema = try #require(tool["inputSchema"] as? [String: Any])
        #expect(schema["required"] as? [String] == ["code"])
        let props = try #require(schema["properties"] as? [String: [String: Any]])
        #expect(Set(props.keys) == ["code", "args", "reset", "timeoutMs"])
        #expect(props["code"]?["maxLength"] as? Int == MCPReplLimits.maxCodeBytes)
        #expect(props["timeoutMs"]?["minimum"] as? Int == MCPReplLimits.minTimeoutMs)
        #expect(props["timeoutMs"]?["maximum"] as? Int == MCPReplLimits.maxTimeoutMs)

        // Valid invocations.
        #expect(MCPProtocol.validate(name: "browser_repl", arguments: ["code": "return 1;"]))
        #expect(MCPProtocol.validate(name: "browser_repl", arguments: [
            "code": "return args.n;",
            "args": ["n": 42, "nested": ["ok": true]],
            "reset": true,
            "timeoutMs": 1_000,
        ]))
        #expect(MCPProtocol.validate(name: "browser_repl", arguments: [
            "code": String(repeating: "a", count: MCPReplLimits.maxCodeBytes),
            "reset": false,
            "timeoutMs": 120_000,
        ]))

        // code validation
        #expect(MCPProtocol.problem(name: "browser_repl", arguments: [:]) == "browser_repl needs code.")
        #expect(MCPProtocol.problem(name: "browser_repl", arguments: ["code": 123]) == "code must be a string.")
        #expect(MCPProtocol.problem(name: "browser_repl", arguments: ["code": "   \n\t  "]) == "code must not be empty.")
        #expect(MCPProtocol.problem(name: "browser_repl", arguments: ["code": String(repeating: "a", count: MCPReplLimits.maxCodeBytes + 1)]) == "code must be at most \(MCPReplLimits.maxCodeBytes) UTF-8 bytes.")
        #expect(MCPProtocol.problem(name: "browser_repl", arguments: ["code": String(repeating: "é", count: MCPReplLimits.maxCodeBytes / 2 + 1)]) == "code must be at most \(MCPReplLimits.maxCodeBytes) UTF-8 bytes.")

        // args validation (must be JSON object, depth <= 32, <= 65,536 bytes, finite plain JSON)
        #expect(MCPProtocol.problem(name: "browser_repl", arguments: ["code": "1", "args": [1, 2]]) == "args must be a JSON object.")
        #expect(MCPProtocol.problem(name: "browser_repl", arguments: ["code": "1", "args": "str"]) == "args must be a JSON object.")
        var depth32: Any = "leaf"
        for _ in 0..<32 { depth32 = ["k": depth32] }
        let depth33: [String: Any] = ["k": depth32]
        #expect(MCPProtocol.validate(name: "browser_repl", arguments: ["code": "1", "args": depth32]))
        #expect(MCPProtocol.problem(name: "browser_repl", arguments: ["code": "1", "args": depth33])?.contains("depth") == true)
        #expect(MCPProtocol.problem(name: "browser_repl", arguments: ["code": "1", "args": ["bad": Double.nan]])?.contains("plain JSON") == true)
        #expect(MCPProtocol.problem(name: "browser_repl", arguments: ["code": "1", "args": ["big": String(repeating: "x", count: MCPReplLimits.maxArgsBytes)]])?.contains("size limit") == true)

        // reset validation
        #expect(MCPProtocol.problem(name: "browser_repl", arguments: ["code": "1", "reset": 1]) == "reset must be true or false.")
        #expect(MCPProtocol.problem(name: "browser_repl", arguments: ["code": "1", "reset": "true"]) == "reset must be true or false.")

        // timeoutMs validation
        #expect(MCPProtocol.problem(name: "browser_repl", arguments: ["code": "1", "timeoutMs": 999]) == "timeoutMs must be at least 1000.")
        #expect(MCPProtocol.problem(name: "browser_repl", arguments: ["code": "1", "timeoutMs": 120_001]) == "timeoutMs must be at most 120000.")
        #expect(MCPProtocol.problem(name: "browser_repl", arguments: ["code": "1", "timeoutMs": 1500.5]) == "timeoutMs must be a whole number.")
        #expect(MCPProtocol.problem(name: "browser_repl", arguments: ["code": "1", "timeoutMs": true]) == "timeoutMs must be a whole number.")
        #expect(MCPProtocol.problem(name: "browser_repl", arguments: ["code": "1", "extra": true]) == "browser_repl has no argument extra.")
    }
}
