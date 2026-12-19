import CraCore
import Foundation
import Testing

struct CompactPullRequestsTests {
    @Test func priorityAndRepositoryKeepStoredIndexesAndUnmatchedTabs() throws {
        var children: [(index: Int, item: SidebarItem)] = []
        var snapshot: [LiveFolderPluginItem] = []
        for (index, status) in ["passed", "failed", "pending", "changesRequested", "new", "gone", "missing"].enumerated() {
            let url = "https://github.com/example/widget/pull/\(index)"
            var item = SidebarItem.tab(url, parent: nil)
            var tab = try #require(item.tab)
            tab.liveItemURL = url
            if status == "gone" { tab.liveGoneAt = Date() }
            item.data = .tab(tab)
            children.append((index * 2, item))
            if index >= 5 { continue }
            let json = #"{"authored":\#(index != 2),"status":"\#(status)"}"#
            let details = try JSONDecoder().decode(LiveFolderPluginItem.Details.self, from: Data(json.utf8))
            snapshot.append(.init(id: url, url: url, title: status, group: index == 2 ? "a/app" : "b/app", details: details))
        }
        let groups = CompactPullRequests.priority.groups(children, snapshot: snapshot)
        #expect(groups.map(\.section) == [.attention, .authored, .reviews, .other, .removed])
        #expect(groups.map { $0.rows.map(\.index) } == [[2, 6], [0, 8], [4], [12], [10]])
        #expect(groups[1].rows.last?.details?.status == nil)
        let repos = CompactPullRequests.repository.groups(children, snapshot: snapshot)
        #expect(repos.map { $0.section.title } == ["a/app", "b/app", "Pull Requests", "Recently Removed"])
        #expect(repos.map { $0.rows.map(\.index) } == [[4], [0, 2, 6, 8], [12], [10]])
        #expect(repos.allSatisfy { $0.hiddenCount == 0 })
        let stale = CompactPullRequests.priority.groups(children, snapshot: [])
        #expect(stale.first?.hiddenCount == 1)
    }
}
