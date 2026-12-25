import Foundation

@main
struct LiveFolderPluginProcessTests {
    static func main() throws {
        let executable = URL(fileURLWithPath: CommandLine.arguments[1])
        try QuickActionScriptProcessTests.run(executable: executable)
        let origin = try LiveFolderSessionOrigin("https://example.test")
        func invoke(_ script: String, timeout: TimeInterval = 5,
                    fetch: (LiveFolderPluginRequest) throws -> LiveFolderPluginResponse = { _ in
                        throw LiveFolderPluginError.invalidManifest("Unexpected fetch")
                    }) throws -> Data {
            try LiveFolderPluginProcess.invoke(executable: executable, script: script, method: "run",
                                               input: Data("{}".utf8), origins: [origin], timeout: timeout, fetch: fetch)
        }
        let data = try invoke("return {run() { return cra.session.fetch('https://example.test/api'); }};") { request in
            precondition(request.url == "https://example.test/api")
            return LiveFolderPluginResponse(status: 200, url: request.url, body: "ok")
        }
        let response = try JSONDecoder().decode(LiveFolderPluginResponse.self, from: data)
        precondition(response.body == "ok")
        for script in ["throw new Error('failure')", "return {run() { throw new Error('failure'); }};",
                       "return {run() { return cra.session.fetch('https://evil.test/api'); }};",
                       "return {run() { return cra.session.fetch('https://example.test/api', {headers:{Cookie:'secret'}}); }};",
                       "return {run() { return Promise.resolve([]); }};"] {
            do { _ = try invoke(script); fatalError("Invalid plugin succeeded") }
            catch is LiveFolderPluginError {}
        }
        try posts(executable: executable)
        let start = Date()
        do { _ = try invoke("while(true) {}", timeout: 0.2); fatalError("Infinite loop succeeded") }
        catch is LiveFolderPluginError {}
        precondition(Date().timeIntervalSince(start) < 3)
        let gitlab = try LiveFolderPluginPackage(directory: URL(fileURLWithPath: "resources/live-folder-plugins/gitlab"))
        let description = try LiveFolderPluginProcess.invoke(executable: executable, script: gitlab.script, method: "describe",
            input: Data("{}".utf8), origins: [], fetch: { _ in fatalError("Description requested a session") })
        let presentation = try JSONDecoder().decode(LiveFolderPluginPresentation.self, from: description)
        try presentation.validate()
        precondition(presentation.filters.map(\.title) == ["My Merge Requests", "Review Requests", "Assigned to Me"])
        var requests = 0
        let snapshot = try LiveFolderPluginProcess.invoke(executable: executable, script: gitlab.script, method: "refresh",
            input: Data(#"{"settings":{"server":"https://example.test/gitlab"},"filters":["review"]}"#.utf8),
            origins: [origin]) { request in
                requests += 1
                let body: String
                if request.url.hasSuffix("/user") { body = #"{"id":42}"# }
                else {
                    precondition(request.url.contains("reviewer_id=42"))
                    body = #"[{"iid":17,"title":"Fix startup","web_url":"https://example.test/gitlab/company/team/app/-/merge_requests/17","author":{"username":"alex"},"state":"opened","created_at":"2026-11-06T12:00:00.123Z"}]"#
                }
                return LiveFolderPluginResponse(status: 200, url: request.url, body: body)
            }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .secondsSince1970
        let result = try decoder.decode(LiveFolderPluginSnapshot.self, from: snapshot)
        try result.validate()
        precondition(requests == 2 && result.items.count == 1)
        precondition(result.items[0].subtitle == "alex" && result.items[0].group == "company/team/app")
        let github = try LiveFolderPluginPackage(directory: URL(fileURLWithPath: "resources/live-folder-plugins/github"))
        let githubOrigin = try LiveFolderSessionOrigin("https://github.com")
        let migration = try LiveFolderPluginProcess.invoke(executable: executable, script: github.script, method: "migrate",
            input: Data(#"{"filter":{"attributes":{"rawValue":5}},"enterprise":"example"}"#.utf8), origins: [],
            fetch: { _ in fatalError("Migration requested a session") })
        let migrated = try JSONSerialization.jsonObject(with: migration) as! [String: Any]
        precondition(migrated["filters"] as? [String] == ["authored", "teamReview"])
        let githubResult = try LiveFolderPluginProcess.invoke(executable: executable, script: github.script, method: "refresh",
            input: Data(#"{"filters":["authored"],"groups":["protected/app","other/app"]}"#.utf8), origins: [githubOrigin]) { request in
                precondition(request.url.hasPrefix("https://github.com/pulls?q="))
                return LiveFolderPluginResponse(status: 200, url: request.url, body:
                    #"{"viewer":{"login":"alice"},"protected_org_logins":["protected"],"results":[{"number":5,"title":"Fix <em>startup</em>","repoNameWithOwner":"team/app","isDraft":false,"createdAt":"2026-11-06T12:00:00Z"}]}"#)
            }
        let githubSnapshot = try decoder.decode(LiveFolderPluginSnapshot.self, from: githubResult)
        try githubSnapshot.validate()
        precondition(githubSnapshot.items.first?.title == "Fix startup")
        precondition(githubSnapshot.items.first?.subtitle == "alice")
        precondition(githubSnapshot.preservedGroups == ["protected/app"])
        precondition(githubSnapshot.actions.first?.url == "https://github.com/orgs/protected/sso")
        let htmlResult = try LiveFolderPluginProcess.invoke(executable: executable, script: github.script, method: "refresh",
            input: Data(#"{"filters":["review"]}"#.utf8), origins: [githubOrigin]) { request in
                LiveFolderPluginResponse(status: 200, url: request.url, body:
                    #"<meta name="user-login" content="alice"><div class="js-issue-row"><a href="/team/app/pull/7" data-hovercard-type="pull_request">Fix &amp; test</a><a data-hovercard-type="user">bob</a></div>"#)
            }
        let htmlSnapshot = try decoder.decode(LiveFolderPluginSnapshot.self, from: htmlResult)
        precondition(htmlSnapshot.items.first?.title == "Fix & test" && htmlSnapshot.items.first?.subtitle == "bob")
        do {
            _ = try LiveFolderPluginProcess.invoke(executable: executable, script: github.script, method: "refresh",
                input: Data(#"{"filters":["authored"]}"#.utf8), origins: [githubOrigin]) { _ in
                    LiveFolderPluginResponse(status: 200, url: "https://github.com/enterprises/example/sso", body: "")
                }
            fatalError("SSO response succeeded")
        } catch LiveFolderPluginError.pluginFailed(let message, let state) {
            precondition(message.contains("notSignedIn") && state["enterprise"] == "example")
        }
        try jira(executable: executable)
        try jiraCloud(executable: executable)
        try jiraCloudSignIn(executable: executable)
        try LiveFolderProviderTests.run(executable: executable)
        try processIsolation(executable: executable)
        try persistentWorker(executable: executable)
        try sandboxed(executable: executable)
        print("Plugin transport, permissions, timeout, bundled provider checks passed")
    }

    /// A POST goes only to an address the manifest named, as JSON and nothing else (#1918).
    // promise: #1918
    private static func posts(executable: URL) throws {
        let origin = try LiveFolderSessionOrigin("https://example.test")
        func post(_ url: String, _ options: String) throws -> String? {
            var sent: String?
            _ = try LiveFolderPluginProcess.invoke(executable: executable, script: "return {run() { return cra.session.fetch('\(url)', \(options)); }};",
                method: "run", input: Data("{}".utf8), origins: [origin], posts: ["https://example.test/api/list"]) { request in
                    sent = request.json
                    return LiveFolderPluginResponse(status: 200, url: request.url, body: "ok")
                }
            return sent
        }
        let sent = try post("https://example.test/api/list", "{json: '{\"a\":1}'}")
        precondition(sent == #"{"a":1}"#)
        let get = try post("https://example.test/other", "{}")
        precondition(get == nil)
        for (url, options) in [("https://example.test/api/delete", "{json: '{}'}"), ("https://example.test/api/list?all=1", "{json: '{}'}"),
                               ("https://example.test/api/list", "{json: 'a=1'}"),
                               ("https://example.test/api/list", "{json: '{}', headers: {'Content-Type': 'text/plain'}}"),
                               ("https://example.test/api/list", "{json: JSON.stringify(['x'.repeat(70000)])}")] {
            do { _ = try post(url, options); fatalError("A POST without permission went out: \(url) \(options.prefix(40))") }
            catch is LiveFolderPluginError {}
        }
    }

    private static func jira(executable: URL) throws {
        let package = try LiveFolderPluginPackage(directory: URL(fileURLWithPath: "resources/live-folder-plugins/jira"))
        let server = "https://jira.example.test:8443/jira"
        let origin = try LiveFolderSessionOrigin("https://jira.example.test:8443")
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .secondsSince1970
        func invoke(_ method: String, filters: [String] = ["assigned", "todo", "inProgress"], extra: [String: Any] = [:],
                    fetch: (LiveFolderPluginRequest) throws -> LiveFolderPluginResponse = { _ in fatalError("Unexpected Jira request") }) throws -> Data {
            var input: [String: Any] = ["settings": ["server": server], "filters": filters, "state": [:]]
            input.merge(extra) { _, new in new }
            return try LiveFolderPluginProcess.invoke(executable: executable, script: package.script, method: method,
                input: JSONSerialization.data(withJSONObject: input), origins: [origin], fetch: fetch)
        }
        let presentation = try decoder.decode(LiveFolderPluginPresentation.self, from: invoke("describe"))
        try presentation.validate()
        precondition(presentation.setup?.key == package.manifest.sessionSetting && presentation.groups?.title == "Projects")
        precondition(presentation.filters.filter(\.enabledByDefault).map(\.id) == ["assigned", "todo", "inProgress"])
        let empty = try decoder.decode(LiveFolderPluginSnapshot.self, from: invoke("refresh", filters: []))
        precondition(empty.items.isEmpty)
        for (filter, clause) in [("assigned", "assignee"), ("reported", "reporter"), ("watching", "watcher")] {
            var calls = 0
            let result = try invoke("refresh", filters: [filter, "todo", "inProgress"]) { request in
                calls += 1
                precondition(request.headers?["Accept"] == "application/json")
                if request.url == server + "/rest/api/2/myself" {
                    return LiveFolderPluginResponse(status: 200, url: request.url, body: #"{"name":"alice","active":true}"#)
                }
                let url = URLComponents(string: request.url)!
                precondition(url.path == "/jira/rest/api/2/search" && url.port == 8443)
                let parameters = Dictionary(uniqueKeysWithValues: url.queryItems!.map { ($0.name, $0.value!) })
                precondition(parameters["jql"] == #"statusCategory IN ("To Do", "In Progress") AND ("# + clause + " = currentUser()) ORDER BY created DESC, key ASC")
                let start = Int(parameters["startAt"]!)!
                precondition(start < 2)
                let project = start == 0 ? "APP" : "OPS"
                let body: [String: Any] = ["startAt": start, "maxResults": 1, "total": 2, "issues": [
                    ["id": String(start + 10), "key": project + "-1", "fields": [
                        "summary": "Fix startup", "status": ["name": "In Progress"], "project": ["key": project],
                        "created": "2026-11-06T12:00:00.123+0300"]]
                ]]
                return LiveFolderPluginResponse(status: 200, url: request.url,
                    body: String(data: try JSONSerialization.data(withJSONObject: body), encoding: .utf8)!)
            }
            let snapshot = try decoder.decode(LiveFolderPluginSnapshot.self, from: result)
            try snapshot.validate()
            precondition(calls == 3 && snapshot.items.map(\.group) == ["APP", "OPS"])
            precondition(snapshot.items.first?.url == server + "/browse/APP-1")
            precondition(snapshot.items.first?.title == "APP-1 · Fix startup")
            precondition(snapshot.items.first?.subtitle == "In Progress" && snapshot.items.first?.createdAt != nil)
        }
        _ = try invoke("refresh", filters: ["assigned", "reported", "watching", "todo", "inProgress"]) { request in
            if request.url.hasSuffix("/myself") {
                return LiveFolderPluginResponse(status: 200, url: request.url, body: #"{"name":"alice"}"#)
            }
            let query = URLComponents(string: request.url)!.queryItems!.first { $0.name == "jql" }!.value!
            precondition(query.contains("assignee = currentUser() OR reporter = currentUser() OR watcher = currentUser()"))
            return LiveFolderPluginResponse(status: 200, url: request.url, body: #"{"startAt":0,"maxResults":50,"total":0,"issues":[]}"#)
        }
        for filters in [["assigned"], ["todo", "inProgress"], []] {
            let snapshot = try decoder.decode(LiveFolderPluginSnapshot.self, from: invoke("refresh", filters: filters))
            precondition(snapshot.items.isEmpty)
        }
        for (filter, category) in [("todo", "To Do"), ("inProgress", "In Progress")] {
            _ = try invoke("refresh", filters: ["assigned", filter]) { request in
                if request.url.hasSuffix("/myself") {
                    return LiveFolderPluginResponse(status: 200, url: request.url, body: #"{"name":"alice"}"#)
                }
                let query = URLComponents(string: request.url)!.queryItems!.first { $0.name == "jql" }!.value!
                precondition(query == "statusCategory IN (\"" + category + "\") AND (assignee = currentUser()) ORDER BY created DESC, key ASC")
                precondition(!query.contains("Done") && !query.contains("resolution"))
                return LiveFolderPluginResponse(status: 200, url: request.url, body: #"{"startAt":0,"maxResults":50,"total":0,"issues":[]}"#)
            }
        }
        for (status, body, redirected, expected) in [
            (401, "", false, "notSignedIn"), (429, "", false, "rateLimited"),
            (0, "", false, "network"), (403, "", false, "unexpectedPage"),
            (200, "<html>Sign in</html>", false, "notSignedIn"),
            (200, "{}", true, "notSignedIn"), (200, "not json", false, "unexpectedPage")
        ] {
            do {
                _ = try invoke("refresh") { request in
                    LiveFolderPluginResponse(status: status, url: redirected ? server + "/login.jsp" : request.url, body: body)
                }
                fatalError("Invalid Jira response succeeded")
            } catch LiveFolderPluginError.pluginFailed(let message, _) { precondition(message.contains(expected)) }
        }
        for body in [#"{"startAt":1,"maxResults":50,"issues":[]}"#,
                     #"{"startAt":0,"maxResults":0,"issues":[]}"#,
                     #"{"startAt":0,"maxResults":50,"issues":[{"id":"1","key":"../evil","fields":{}}]}"#] {
            do {
                _ = try invoke("refresh") { request in
                    LiveFolderPluginResponse(status: 200, url: request.url,
                        body: request.url.hasSuffix("/myself") ? #"{"name":"alice"}"# : body)
                }
                fatalError("Invalid Jira search succeeded")
            } catch LiveFolderPluginError.pluginFailed(let message, _) { precondition(message.contains("unexpectedPage")) }
        }
        let signIn = try JSONSerialization.jsonObject(with: invoke("signIn")) as! [String: Any]
        precondition(signIn["url"] as? String == server + "/login.jsp")
        for (url, refreshes) in [(server + "/browse/APP-1", true), (server + "/login.jsp", false),
                                 ("https://jira.example.test:8443/jira-other/browse/APP-1", false),
                                 ("https://elsewhere.test/browse/APP-1", false)] {
            let result = try JSONSerialization.jsonObject(with: invoke("pageChanged", extra: ["url": url])) as! [String: Any]
            precondition((result["refreshAfter"] as! [Double]).isEmpty != refreshes)
            precondition(result["checkSignIn"] as? Bool == refreshes)
        }
    }

    /// Jira Cloud (*.atlassian.net): `/myself` has an accountId and no `name` (GDPR), and issues come
    /// from `/search/jql` with page tokens, since Cloud retired `/search`. A signed-in Cloud user read
    /// as signed out and the folder stayed on "Sign back in to Jira." (#524).
    // promise: #524
    private static func jiraCloud(executable: URL) throws {
        let package = try LiveFolderPluginPackage(directory: URL(fileURLWithPath: "resources/live-folder-plugins/jira"))
        let server = "https://example.atlassian.net"
        let origin = try LiveFolderSessionOrigin(server)
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .secondsSince1970
        func refresh(address: String = server, fetch: (LiveFolderPluginRequest) throws -> LiveFolderPluginResponse) throws -> Data {
            let input: [String: Any] = ["settings": ["server": address], "filters": ["assigned", "todo", "inProgress"], "state": [:]]
            return try LiveFolderPluginProcess.invoke(executable: executable, script: package.script, method: "refresh",
                input: JSONSerialization.data(withJSONObject: input), origins: [origin], fetch: fetch)
        }
        func json(_ object: Any) -> String { String(data: try! JSONSerialization.data(withJSONObject: object), encoding: .utf8)! }
        let myself = #"{"accountId":"5b10ac8d82e05b22cc7d4ef5","accountType":"atlassian","displayName":"Alice","active":true}"#
        var tokens: [String?] = []
        let result = try refresh { request in
            precondition(request.headers?["Accept"] == "application/json")
            if request.url == server + "/rest/api/2/myself" {
                return LiveFolderPluginResponse(status: 200, url: request.url, body: myself)
            }
            let url = URLComponents(string: request.url)!
            precondition(url.path == "/rest/api/2/search/jql", "Cloud answers /search with 410 Gone")
            let parameters = Dictionary(uniqueKeysWithValues: url.queryItems!.map { ($0.name, $0.value!) })
            precondition(parameters["jql"] == #"statusCategory IN ("To Do", "In Progress") AND (assignee = currentUser()) ORDER BY created DESC, key ASC"#)
            precondition(parameters["startAt"] == nil && parameters["fields"] == "summary,status,project,created")
            let token = parameters["nextPageToken"]
            tokens.append(token)
            precondition(tokens.count <= 2)
            let project = token == nil ? "APP" : "OPS"
            var body: [String: Any] = ["isLast": token != nil, "issues": [
                ["id": token == nil ? "10" : "11", "key": project + "-1", "fields": [
                    "summary": "Fix startup", "status": ["name": "To Do"], "project": ["key": project],
                    "created": "2026-11-17T17:32:06.123+0100"]]
            ]]
            if token == nil { body["nextPageToken"] = "page-2" }
            return LiveFolderPluginResponse(status: 200, url: request.url, body: json(body))
        }
        let snapshot = try decoder.decode(LiveFolderPluginSnapshot.self, from: result)
        try snapshot.validate()
        precondition(tokens == [nil, "page-2"] && snapshot.items.map(\.group) == ["APP", "OPS"])
        precondition(snapshot.items.first?.url == server + "/browse/APP-1" && snapshot.items.first?.createdAt != nil)

        // The last page may leave isLast out and just drop the token; a token that comes back is a loop.
        let last = try decoder.decode(LiveFolderPluginSnapshot.self, from: refresh { request in
            LiveFolderPluginResponse(status: 200, url: request.url,
                body: request.url.hasSuffix("/myself") ? myself : #"{"issues":[]}"#)
        })
        precondition(last.items.isEmpty)
        // An address copied from a Cloud page keeps its path; the site is the root.
        var urls: [String] = []
        _ = try refresh(address: server + "/jira/your-work") { request in
            urls.append(request.url)
            return LiveFolderPluginResponse(status: 200, url: request.url, body: request.url.hasSuffix("/myself") ? myself : #"{"issues":[]}"#)
        }
        precondition(urls.count == 2 && urls.allSatisfy { $0.hasPrefix(server + "/rest/api/2/") })
        for body in [#"{"issues":[],"nextPageToken":"same","isLast":false}"#, #"{"isLast":true}"#, #"{"issues":{},"isLast":true}"#] {
            do {
                _ = try refresh { request in
                    LiveFolderPluginResponse(status: 200, url: request.url, body: request.url.hasSuffix("/myself") ? myself : body)
                }
                fatalError("Invalid Jira Cloud search succeeded")
            } catch LiveFolderPluginError.pluginFailed(let message, _) { precondition(message.contains("unexpectedPage")) }
        }
        // Signed out, Cloud's /myself is a 401; an inactive account is not signed in either.
        for (status, body) in [(401, ""), (200, #"{"accountId":"5b10","active":false}"#), (200, #"{"accountId":""}"#)] {
            do {
                _ = try refresh { request in LiveFolderPluginResponse(status: status, url: request.url, body: body) }
                fatalError("Signed-out Jira Cloud succeeded")
            } catch LiveFolderPluginError.pluginFailed(let message, _) { precondition(message.contains("notSignedIn")) }
        }
    }

    /// The way back from "Sign back in to Jira." on a Cloud folder (#524): the warning's link opens the
    /// site's login (Cloud sends it on to id.atlassian.com), and coming back to the site refreshes the
    /// folder, also when its address was pasted with a page's path. Only the site is cut down: a Data
    /// Center path, or a host that merely contains "atlassian.net", stays as entered.
    // promise: #524
    private static func jiraCloudSignIn(executable: URL) throws {
        let package = try LiveFolderPluginPackage(directory: URL(fileURLWithPath: "resources/live-folder-plugins/jira"))
        func invoke(_ method: String, address: String, extra: [String: Any] = [:]) throws -> [String: Any] {
            var input: [String: Any] = ["settings": ["server": address], "filters": ["assigned", "todo", "inProgress"], "state": [:]]
            input.merge(extra) { _, new in new }
            let origin = try LiveFolderSessionOrigin(URLComponents(string: address)!.scheme! + "://" + URLComponents(string: address)!.host!)
            return try JSONSerialization.jsonObject(with: LiveFolderPluginProcess.invoke(executable: executable, script: package.script,
                method: method, input: JSONSerialization.data(withJSONObject: input), origins: [origin]) { _ in
                    fatalError("signIn and pageChanged don't fetch")
                }) as! [String: Any]
        }
        let site = "https://example.atlassian.net"
        for address in [site, site + "/jira/your-work", site + "/jira/software/projects/APP/boards/1"] {
            let signIn = try invoke("signIn", address: address)
            precondition(signIn["url"] as? String == site + "/login.jsp", "the warning opens the site's login, not a page's")
            precondition(signIn["warning"] as? String == "Sign back in to Jira.")
            precondition(signIn["failureURL"] as? String == site + "/issues/")
            precondition(signIn["instanceLabel"] as? String == "Jira (example.atlassian.net)")
            for (url, refreshes) in [(site + "/jira/your-work", true), (site + "/browse/APP-1", true),
                                     (site + "/login.jsp", false), (site + "/login.jsp?os_destination=%2F", false),
                                     ("https://id.atlassian.com/login?continue=https%3A%2F%2Fexample.atlassian.net%2Fjira", false),
                                     ("https://other.atlassian.net/jira/your-work", false)] {
                let result = try invoke("pageChanged", address: address, extra: ["url": url])
                precondition((result["refreshAfter"] as! [Double]).isEmpty != refreshes, "pageChanged " + url + " from " + address)
                precondition(result["checkSignIn"] as? Bool == refreshes)
            }
        }
        for address in ["https://jira.example.com/atlassian.net", "https://example.atlassian.net.example.com/jira"] {
            let signIn = try invoke("signIn", address: address)
            precondition(signIn["url"] as? String == address + "/login.jsp", "only an atlassian.net site is cut down: " + address)
        }
    }


    // Log launches outside the sandbox, then exec the real host without changing its PID.
    private static func processIsolation(executable: URL) throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: directory) }
        let host = directory.appendingPathComponent("host")
        try FileManager.default.createSymbolicLink(at: directory.appendingPathComponent("host.real"),
                                                  withDestinationURL: executable)
        let wrapper = """
        #!/bin/sh
        echo "$$ ${1:-single}" >> "$0.log"
        exec "$0.real" "$@"
        """
        try wrapper.write(to: host, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: host.path)
        defer { LiveFolderPluginProcess.shutdownWorkers() }

        var actions = QuickActions([:])
        precondition(actions.save(alias: "qa", action: .javaScript("return 'https://example.test/';")) == nil)
        let action = actions.invocation(for: "qa test", currentURL: nil)!
        for _ in 0..<2 {
            precondition(action.resolve(executable: host, timeout: 30) == "https://example.test/")
            _ = try LiveFolderPluginProcess.invoke(executable: host, script: "return {run() { return 1; }};",
                method: "run", input: Data("{}".utf8), origins: [], fetch: { _ in fatalError() })
        }
        let log = try String(contentsOf: host.appendingPathExtension("log"), encoding: .utf8)
        let launches = log.split(separator: "\n").map { $0.split(separator: " ") }
        precondition(launches.map { String($0[1]) } == ["--worker", "single", "single"],
                     "Only Quick Actions reuse a process, even when plugins have no origins")
        precondition(Set(launches.map { $0[0] }).count == 3)
    }

    private static func persistentWorker(executable: URL) throws {
        defer { LiveFolderPluginProcess.shutdownWorkers() }
        let origin = try LiveFolderSessionOrigin("https://example.test")

        // 1. Live worker is sandboxed before serving any request.
        do {
            let worker = Process()
            let input = Pipe(), output = Pipe()
            worker.executableURL = executable
            worker.arguments = ["--worker", "--ppid", String(Darwin.getpid())]
            worker.standardInput = input
            worker.standardOutput = output
            try worker.run()
            defer {
                try? input.fileHandleForWriting.close()
                worker.waitUntilExit()
            }
            let invocation = try JSONSerialization.data(withJSONObject: [
                "script": "return {run() { return cra.session.fetch('https://example.test/'); }};",
                "method": "run", "input": [:]])
            try input.fileHandleForWriting.write(contentsOf: invocation + Data([10]))
            var line = Data()
            while !line.contains(10) {
                let chunk = output.fileHandleForReading.availableData
                precondition(!chunk.isEmpty, "worker rejected session access")
                line += chunk
            }
            precondition(String(decoding: line, as: UTF8.self).contains("Quick Actions cannot fetch"), "workers never forward session requests")
            precondition(sandbox_check(worker.processIdentifier, nil, 0) != 0, "persistent worker is sandboxed")
            for operation in ["file-read-data", "file-read-metadata", "file-write-data", "network-outbound", "network-inbound",
                              "process-exec", "process-fork", "mach-lookup", "mach-register", "sysctl-write"] {
                precondition(sandbox_check(worker.processIdentifier, operation, 0) != 0, "persistent worker may not \(operation)")
            }
            try input.fileHandleForWriting.close()
            worker.waitUntilExit()
            precondition(worker.terminationStatus == 0, "worker exits cleanly on stdin EOF")
        }

        // 2. Global and prototype isolation across plugin runs.
        LiveFolderPluginProcess.shutdownWorkers()
        let pollute = "return {run() { globalThis.leaked = 42; Object.prototype.polluted = 1; return 'polluted'; }};"
        let checkClean = "return {run() { return {leaked: typeof globalThis.leaked, polluted: typeof ({}).polluted}; }};"
        _ = try LiveFolderPluginProcess.invoke(executable: executable, script: pollute, method: "run",
                                               input: Data("{}".utf8), origins: [origin], fetch: { _ in fatalError() })
        let cleanData = try LiveFolderPluginProcess.invoke(executable: executable, script: checkClean, method: "run",
                                                           input: Data("{}".utf8), origins: [origin], fetch: { _ in fatalError() })
        let clean = try JSONSerialization.jsonObject(with: cleanData) as! [String: String]
        precondition(clean["leaked"] == "undefined" && clean["polluted"] == "undefined", "no state leaked across worker requests")

        // 3. JS syntax error, runtime exception, and async rejection do not affect the next plugin.
        for bad in ["(syntax error", "return {run() { throw new Error('boom'); }};", "return {run() { return Promise.resolve(1); }};"] {
            do {
                _ = try LiveFolderPluginProcess.invoke(executable: executable, script: bad, method: "run",
                                                       input: Data("{}".utf8), origins: [origin], fetch: { _ in fatalError() })
                fatalError("bad script succeeded")
            } catch is LiveFolderPluginError {}
        }
        let afterErrors = try LiveFolderPluginProcess.invoke(executable: executable, script: "return {run() { return 'ok'; }};",
                                                             method: "run", input: Data("{}".utf8), origins: [origin], fetch: { _ in fatalError() })
        let afterErrorsValue = try JSONDecoder().decode(String.self, from: afterErrors)
        precondition(afterErrorsValue == "ok")

        // 4. A failed session.fetch does not affect the next plugin.
        do {
            _ = try LiveFolderPluginProcess.invoke(executable: executable,
                script: "return {run() { return cra.session.fetch('https://example.test/fail'); }};",
                method: "run", input: Data("{}".utf8), origins: [origin],
                fetch: { _ in throw LiveFolderPluginError.executionFailed("simulated transport error") })
            fatalError("failing fetch succeeded")
        } catch is LiveFolderPluginError {}
        let afterFetchFailure = try LiveFolderPluginProcess.invoke(executable: executable,
            script: "return {run() { return 'recovered'; }};", method: "run", input: Data("{}".utf8),
            origins: [origin], fetch: { _ in fatalError() })
        let afterFetchFailureValue = try JSONDecoder().decode(String.self, from: afterFetchFailure)
        precondition(afterFetchFailureValue == "recovered")

        // 5. Runaway JS timeout kills the hung worker and the next call succeeds on a respawned worker.
        do {
            _ = try LiveFolderPluginProcess.invoke(executable: executable, script: "while(true) {}",
                method: "run", input: Data("{}".utf8), origins: [], timeout: 0.2, fetch: { _ in fatalError() })
            fatalError("timeout script succeeded")
        } catch is LiveFolderPluginError {}
        let afterTimeout = try LiveFolderPluginProcess.invoke(executable: executable,
            script: "return {run() { return 'respawned'; }};", method: "run", input: Data("{}".utf8),
            origins: [], fetch: { _ in fatalError() })
        let afterTimeoutValue = try JSONDecoder().decode(String.self, from: afterTimeout)
        precondition(afterTimeoutValue == "respawned")

        // 6. Concurrent invocations never interleave stdin/stdout lines.
        let group = DispatchGroup()
        let lock = NSLock()
        var failures: [String] = []
        for i in 0..<8 {
            group.enter()
            DispatchQueue.global().async {
                defer { group.leave() }
                do {
                    let data = try LiveFolderPluginProcess.invoke(executable: executable,
                        script: "return {run({n}) { return cra.session.fetch('https://example.test/' + n).body; }};",
                        method: "run", input: Data(#"{"n":\#(i)}"#.utf8), origins: [origin]) { request in
                            LiveFolderPluginResponse(status: 200, url: request.url, body: "reply-\(i)")
                        }
                    let got = try JSONDecoder().decode(String.self, from: data)
                    if got != "reply-\(i)" {
                        lock.lock(); failures.append("expected reply-\(i), got \(got)"); lock.unlock()
                    }
                } catch {
                    lock.lock(); failures.append("call \(i) failed: \(error)"); lock.unlock()
                }
            }
        }
        group.wait()
        precondition(failures.isEmpty, "concurrent worker calls failed: \(failures)")

        // 7. Zero-arg backward compatibility still works directly.
        let cli = Process()
        let cliIn = Pipe(), cliOut = Pipe()
        cli.executableURL = executable
        cli.standardInput = cliIn
        cli.standardOutput = cliOut
        try cli.run()
        let payload = try JSONSerialization.data(withJSONObject: [
            "script": "return {run() { return 6 * 7; }};", "method": "run", "input": [:]])
        try cliIn.fileHandleForWriting.write(contentsOf: payload + Data([10]))
        try cliIn.fileHandleForWriting.close()
        let out = cliOut.fileHandleForReading.readDataToEndOfFile()
        cli.waitUntilExit()
        precondition(cli.terminationStatus == 0 && String(decoding: out, as: UTF8.self).contains("\"json\":\"42\""))
    }

    /// <sandbox.h>: nonzero when the process is sandboxed, or when it is denied `operation`.
    @_silgen_name("sandbox_check")
    private static func sandbox_check(_ pid: pid_t, _ operation: UnsafePointer<CChar>?, _ type: Int32) -> Int32

    /// Plugin code runs only after the host gave up files and the network: checked on a live host,
    /// while it waits for the answer to its plugin's session request.
    private static func sandboxed(executable: URL) throws {
        let process = Process()
        let input = Pipe(), output = Pipe()
        process.executableURL = executable
        process.standardInput = input
        process.standardOutput = output
        try process.run()
        defer { process.terminate(); process.waitUntilExit() }
        let invocation = try JSONSerialization.data(withJSONObject: [
            "script": "return {run() { return cra.session.fetch('https://example.test/'); }};", "method": "run", "input": [:]])
        try input.fileHandleForWriting.write(contentsOf: invocation + Data([10]))
        var line = Data()
        while !line.contains(10) {
            let chunk = output.fileHandleForReading.availableData
            precondition(!chunk.isEmpty, "the host asked for its session request")
            line += chunk
        }
        precondition(String(decoding: line, as: UTF8.self).contains("\"fetch\""), "the plugin is running")
        precondition(sandbox_check(process.processIdentifier, nil, 0) != 0, "the plugin host is sandboxed")
        // The profile is the host's own text now: an `allow` added to it has to fail here.
        for operation in ["file-read-data", "file-read-metadata", "file-write-data", "network-outbound", "network-inbound",
                          "process-exec", "process-fork", "mach-lookup", "mach-register", "sysctl-write"] {
            precondition(sandbox_check(process.processIdentifier, operation, 0) != 0, "the plugin host may not \(operation)")
        }
    }
}
