import SwiftUI

/// The Air Traffic Control sheet's search, open route and changes to the list. The decisions are in CraCore
/// (LinkRouteList, LinkRouteEditor). It's a class so that cra://debug can drive the sheet.
@MainActor
@Observable
final class AirTrafficControlModel {
    /// The one on screen. Quitting doesn't close the sheet, so the app delegate saves its open route.
    static weak var onScreen: AirTrafficControlModel?

    private let store: SidebarStore
    var query = ""
    var editor = LinkRouteEditor()

    init(store: SidebarStore) { self.store = store }

    var saved: [LinkRoute] { store.settings.linkRoutes }
    /// The list with the open route as typed so far, so warnings follow the field.
    var shown: [LinkRoute] { editor.shown(saved) }
    var isSearching: Bool { !query.trimmingCharacters(in: .whitespaces).isEmpty }
    /// Not while searching: a drop between two filtered rows doesn't say where it goes in the full list.
    var canMove: Bool { !isSearching && editor.draft == nil }

    /// What the search finds, plus the open route, or it would disappear while you type in it.
    var visible: [LinkRoute] {
        let shown = shown
        let found = Set(LinkRouteList.search(query, in: shown, destinationName: name).map(\.id))
        return shown.filter { found.contains($0.id) || $0.id == editor.draft?.id }
    }

    var issues: [UUID: LinkRouteIssue] { LinkRouteList.issues(in: shown) { knownSpace($0) != nil } }

    var link: String? { LinkRouteList.link(from: query) }
    var winner: LinkRoute? { link.flatMap { LinkRouteList.winner(for: $0, in: shown) } }

    /// The line under the search once it holds a link.
    var verdict: String? {
        guard link != nil else { return nil }
        if let winner { return L10n.tr("This link opens in \(name(winner.destination))") }
        return L10n.tr("No route matches. From another app, this link opens in \(name(store.settings.defaultLinkDestination))")
    }

    func knownSpace(_ id: UUID?) -> Space? { id.flatMap { id in store.orderedSpaces.first { $0.id == id } } }

    func name(_ destination: LinkDestination) -> String {
        switch destination {
        case .mostRecentSpace: return L10n.tr("Most Recent Space")
        case .space(let id): return knownSpace(id)?.title ?? L10n.tr("Most Recent Space")
        case .littleWindow(let id):
            guard let space = knownSpace(id) else { return L10n.tr("Little Window") }
            return L10n.tr("Little Window in \(space.title)")
        }
    }

    func warning(_ issue: LinkRouteIssue) -> String {
        switch issue {
        case .matchesNothing: return L10n.tr("Matches no link: it has no address")
        case .neverReached(let id):
            return L10n.tr("Never used: “\(shown.first { $0.id == id }?.text ?? "")” above catches it first")
        case .spaceDeleted: return L10n.tr("Its space was deleted, so it uses the most recent one")
        }
    }

    // MARK: Changes

    func edit(_ route: LinkRoute) {
        commit()
        // The commit may have changed it, so not the row's copy.
        if let route = saved.first(where: { $0.id == route.id }) { editor.edit(route) }
    }

    func add() {
        commit()
        query = ""
        editor.add()
    }

    /// Leaves the open route, keeping what was changed.
    func commit() { save(editor.commit(to: saved)) }

    /// Done. A deleted space shows as Most Recent Space in the popup, so Done saves that. Leaving the row another way
    /// doesn't: the space may just not have synced to this Mac yet.
    func done() {
        switch editor.draft?.destination {
        case .space(let id) where knownSpace(id) == nil: editor.draft?.destination = .mostRecentSpace
        case .littleWindow(let id?) where knownSpace(id) == nil: editor.draft?.destination = .littleWindowInUse
        default: break
        }
        commit()
    }

    func remove(_ id: UUID) {
        if editor.draft?.id == id { editor.cancel() }
        save(saved.filter { $0.id != id })
        // The search field hides with the last route, so its text has to go too.
        if saved.isEmpty { query = "" }
    }

    func move(_ id: UUID, to index: Int) { save(LinkRouteList.moved(saved, id: id, to: index)) }

    /// `cra://debug?airTrafficControlDo=`: steps apart by ",", each what a click or a key in the sheet does.
    /// search:<text>, edit:<row>, add, text:<address>, cancel, done, remove:<row>, move:<row>:<to>; rows count from 1.
    func debugRun(_ steps: String) {
        for step in steps.split(separator: ",") {
            let parts = step.split(separator: ":", maxSplits: 1).map(String.init)
            let value = parts.count > 1 ? parts[1] : ""
            let rows = value.split(separator: ":").compactMap { Int($0) }
            let route = rows.first.flatMap { saved.indices.contains($0 - 1) ? saved[$0 - 1] : nil }
            switch parts[0] {
            case "search": query = value
            case "edit": if let route { edit(route) }
            case "add": add()
            case "text": editor.draft?.text = value
            case "cancel": editor.cancel()
            case "done": done()
            case "remove": if let route { remove(route.id) }
            case "move": if let route, rows.count == 2 { move(route.id, to: rows[1] - 1) }
            default: CraLog.note("air traffic control: no step called \(step)")
            }
        }
    }

    /// What the sheet shows and what is saved, on one line.
    var debugLine: String {
        let issues = issues
        let rows = visible.map { route in
            "\(route.text)>\(name(route.destination))" + (issues[route.id].map { " [\(warning($0))]" } ?? "")
        }
        return "shown=\(rows.joined(separator: "; ")) saved=\(saved.map(\.text).joined(separator: ",")) verdict=\(verdict ?? "none")"
    }

    /// Only a real change: each write is saved and synced to the other Macs.
    private func save(_ routes: [LinkRoute]) {
        if routes != saved { store.settings.linkRoutes = routes }
    }
}

/// Arc's Air Traffic Control sheet (Settings ▸ Links, Arc 1.170) in Arc's 508 × 500 pt: title and "New Route" over a
/// hairline, the routes, then the default below a second hairline. Past Arc, whose routes are all open at 76 pt each
/// (three fit): a route is one line until it is clicked, then Arc's two-line editor. The first match wins, so the list
/// says so, its rows drag, and a route that can never match says why. The search also says where a pasted link opens.
/// Past Arc too (#258): a Little Window destination gets a second popup under it that picks its space.
struct AirTrafficControlView: View {
    static let size = CGSize(width: 508, height: 500)
    /// Posted to put the sheet up over Settings (cra://debug?airTrafficControlSheet).
    static let show = Notification.Name("CraShowAirTrafficControl")

    @Environment(SidebarStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var scheme
    @State private var model: AirTrafficControlModel
    @FocusState private var focusedRoute: UUID?
    /// Resets however the drag ends, even if the row is removed and `onEnded` never runs.
    @GestureState private var isHolding = false
    @State private var hovered: UUID?
    @State private var drag: RowDrag?
    @State private var heights: [UUID: CGFloat] = [:]
    @State private var contentTop: CGFloat = 0
    @State private var listHeight: CGFloat = 0

    /// A row being dragged. `start` is in content coordinates, so the row stays under the pointer while the list scrolls.
    private struct RowDrag: Equatable {
        let id: UUID
        let start: CGFloat
        var pointer: CGFloat
    }

    private enum Metrics {
        static let rowHeight: CGFloat = 36
        static let handleWidth: CGFloat = 20
        static let destinationWidth: CGFloat = 160
        static let labelWidth: CGFloat = 62
        static let menuWidth: CGFloat = 165
        /// How near the list's edge a held row scrolls it, and how long each row takes.
        static let scrollEdge: CGFloat = 24
        static let scrollStep = Duration.milliseconds(120)
        static let space = "airTrafficControlRoutes"
    }

    init(model: AirTrafficControlModel) { _model = State(initialValue: model) }

    var body: some View {
        @Bindable var store = store
        VStack(spacing: 0) {
            header
            if !model.shown.isEmpty { search }
            Divider()
            routes
            Divider()
            HStack(alignment: .firstTextBaseline, spacing: 12) {
                Text(L10n.tr("Everything else opens in")).font(.system(size: Design.TypeSize.body))
                    .help(L10n.tr("Links from other apps that no route matches"))
                Spacer(minLength: 0)
                destinationPicker($store.settings.defaultLinkDestination)
            }
            .padding(.vertical, 18)
        }
        .padding(.horizontal, 24)
        .frame(width: Self.size.width, height: Self.size.height)
        // Arc opens the sheet with nothing focused; AppKit would select the search field.
        .onAppear {
            AirTrafficControlModel.onScreen = model
            DispatchQueue.main.async { NSApp.keyWindow?.makeFirstResponder(nil) }
        }
        // After the drop, which reads `drag`.
        .onChange(of: isHolding) { _, holding in if !holding { DispatchQueue.main.async { if !isHolding { drag = nil } } } }
        // SwiftUI closes a sheet on Escape before a button gets the key, and closing saves what Escape should drop.
        .interactiveDismissDisabled(model.editor.draft != nil || !model.query.isEmpty)
        .onDisappear { model.commit() }
    }

    private var header: some View {
        HStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 2) {
                Text(L10n.tr("Air Traffic Control")).font(.system(size: Design.TypeSize.body, weight: .bold))
                Text(L10n.tr("The first route that matches a link is used."))
                    .font(.system(size: Design.TypeSize.caption)).foregroundStyle(.secondary)
            }
            Spacer(minLength: 8)
            Button { model.add() } label: { Text(L10n.tr("New Route")).frame(width: 94) }
                .controlSize(.large)
                .buttonBorderShape(.roundedRectangle(radius: 6))
            Button { dismiss() } label: {
                Image(systemName: "xmark").font(.system(size: 15, weight: .light)).frame(width: 32, height: 32).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .foregroundStyle(.secondary)
            .help(L10n.tr("Close"))
            // Escape leaves the open route first (its Cancel), then the search, then the sheet.
            .keyboardShortcut(model.editor.draft == nil && model.query.isEmpty ? .cancelAction : nil)
            .padding(.leading, 12)
        }
        .frame(height: 68)
        .padding(.top, 4)
    }

    private var search: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Image(systemName: "magnifyingglass").foregroundStyle(.secondary).accessibilityHidden(true)
                TextField(L10n.tr("Search routes"), text: $model.query,
                          prompt: Text(L10n.tr("Search routes, or paste a link to check it")))
                    .textFieldStyle(.plain)
                if !model.query.isEmpty {
                    Button { model.query = "" } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary) }
                        .buttonStyle(.plain)
                        .accessibilityLabel(L10n.tr("Clear"))
                        .keyboardShortcut(model.editor.draft == nil ? .cancelAction : nil)
                }
            }
            .font(.system(size: Design.TypeSize.body))
            .padding(.horizontal, 8)
            .frame(height: 28)
            .background(RoundedRectangle(cornerRadius: Design.Radius.settingsCard, style: .continuous).fill(Color(nsColor: SettingsPalette.card)))
            .overlay(RoundedRectangle(cornerRadius: Design.Radius.settingsCard, style: .continuous).strokeBorder(Color.settingsHairline, lineWidth: 1))
            if let verdict = model.verdict {
                Text(verdict).font(.system(size: Design.TypeSize.caption)).lineLimit(1).truncationMode(.middle)
                    .padding(.leading, 8)
            }
        }
        .padding(.bottom, 12)
    }

    // MARK: The list

    private var routes: some View {
        let visible = model.visible
        let issues = model.issues
        let winner = model.winner?.id
        return ScrollViewReader { proxy in
            ScrollView(.vertical) {
                VStack(spacing: 0) {
                    ForEach(Array(visible.enumerated()), id: \.element.id) { index, route in
                        row(route, index: index, count: visible.count, issue: issues[route.id], wins: route.id == winner)
                            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { heights[route.id] = $0 }
                            .offset(y: offset(of: index, in: visible))
                            // The rows it passes slide; the held one stays under the pointer.
                            .animation(drag?.id == route.id ? nil : motion, value: offset(of: index, in: visible))
                            .zIndex(drag?.id == route.id ? 1 : 0)
                            .id(route.id)
                    }
                }
                .onGeometryChange(for: CGFloat.self) { $0.frame(in: .named(Metrics.space)).minY } action: { contentTop = $0 }
            }
            .coordinateSpace(.named(Metrics.space))
            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { listHeight = $0 }
            .overlay { if visible.isEmpty { empty } }
            .onChange(of: model.editor.draft?.id, initial: true) { _, id in
                guard let id else { return }
                // The row has to be in the list, open, before it can be scrolled to or take the keyboard: given the focus
                // at once, it lost it again in one run of two, as the row left takes its own field and the focus with it.
                DispatchQueue.main.async {
                    focusedRoute = id
                    withAnimation(motion) { proxy.scrollTo(id) }
                }
            }
            .task(id: scrollDirection) { await scrollWhileHeld(visible, proxy) }
        }
        .frame(maxHeight: .infinity)
    }

    private var empty: some View {
        Text(model.isSearching ? L10n.tr("No matching routes") : L10n.tr("Add a route to open matching links from other apps in a chosen space."))
            .font(.system(size: Design.TypeSize.body)).foregroundStyle(.secondary)
            .multilineTextAlignment(.center)
            .frame(maxWidth: 300)
    }

    private func row(_ route: LinkRoute, index: Int, count: Int, issue: LinkRouteIssue?, wins: Bool) -> some View {
        let open = model.editor.draft?.id == route.id
        return VStack(alignment: .leading, spacing: 0) {
            if open { editorRow } else { closedRow(route, index: index, count: count, issue: issue) }
            // An open route with nothing typed yet isn't a mistake.
            if let issue, !(open && issue == .matchesNothing) {
                Label { Text(model.warning(issue)).foregroundStyle(.secondary) } icon: {
                    Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                }
                    .font(.system(size: Design.TypeSize.caption))
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.leading, Metrics.handleWidth)
                    .padding(.bottom, 8)
                    .accessibilityHidden(!open)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(rowFill(route.id, open: open, wins: wins))
        .overlay(alignment: .bottom) {
            if index < count - 1 { Rectangle().fill(Color.settingsHairline).frame(height: 1) }
        }
        .onHover { inside in
            if inside { hovered = route.id } else if hovered == route.id { hovered = nil }
        }
    }

    @ViewBuilder private func rowFill(_ id: UUID, open: Bool, wins: Bool) -> some View {
        if drag?.id == id {
            // Opaque, or the rows it passes over show through it.
            Color.settingsWindow.overlay(Color(nsColor: SettingsPalette.selectedRow))
        } else if open || wins {
            Color(nsColor: SettingsPalette.selectedRow)
        } else if hovered == id, drag == nil {
            let fill = Design.Ink.rowHover(light: scheme == .light)
            Color(white: fill.white, opacity: fill.alpha)
        }
    }

    private func closedRow(_ route: LinkRoute, index: Int, count: Int, issue: LinkRouteIssue?) -> some View {
        let destination = model.name(route.destination)
        return HStack(spacing: 0) {
            handle(route.id)
            Button { withAnimation(motion) { model.edit(route) } } label: {
                HStack(spacing: 8) {
                    Text(route.text.isEmpty ? L10n.tr("No address") : route.text)
                        .foregroundStyle(route.text.isEmpty ? .secondary : .primary)
                        .lineLimit(1).truncationMode(.middle)
                        .help(route.text)
                    // "Contains" is what a new route does; only the others need saying.
                    if route.match != .contains {
                        Text(route.match.label).font(.system(size: Design.TypeSize.caption)).foregroundStyle(.secondary)
                            .lineLimit(1).fixedSize()
                    }
                    Spacer(minLength: 0)
                    HStack(spacing: 6) {
                        destinationIcon(route.destination).frame(width: 16)
                        Text(destination).lineLimit(1).truncationMode(.tail)
                    }
                    .frame(width: Metrics.destinationWidth, alignment: .leading)
                    .help(destination)
                }
                .font(.system(size: Design.TypeSize.body))
                .frame(height: Metrics.rowHeight)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel([route.match.label, route.text, L10n.tr("Open in"), destination].joined(separator: " "))
            .accessibilityValue([L10n.tr("\(index + 1) of \(count)"), issue.map(model.warning)].compactMap { $0 }.joined(separator: ", "))
            .accessibilityActions { moves(route.id) }
        }
        .contextMenu {
            Button { model.edit(route) } label: { Text(L10n.tr("Edit…")) }
            Divider()
            moves(route.id)
            Divider()
            Button { model.remove(route.id) } label: { Text(L10n.tr("Remove")) }
        }
    }

    /// For the keyboard, VoiceOver and a list too long to drag through.
    @ViewBuilder private func moves(_ id: UUID) -> some View {
        if model.canMove, let index = model.saved.firstIndex(where: { $0.id == id }) {
            let last = model.saved.count - 1
            Button { move(id, to: index - 1) } label: { Text(L10n.tr("Move Up")) }.disabled(index == 0)
            Button { move(id, to: index + 1) } label: { Text(L10n.tr("Move Down")) }.disabled(index == last)
            Button { move(id, to: 0) } label: { Text(L10n.tr("Move to Top")) }.disabled(index == 0)
            Button { move(id, to: last) } label: { Text(L10n.tr("Move to Bottom")) }.disabled(index == last)
        }
    }

    private func move(_ id: UUID, to index: Int) { withAnimation(motion) { model.move(id, to: index) } }

    @ViewBuilder private func destinationIcon(_ destination: LinkDestination) -> some View {
        if case .space(let id) = destination, let space = model.knownSpace(id) {
            if let image = SpaceMenuIcon.image(for: space) { Image(nsImage: image) }
        } else {
            Image(systemName: destination.isLittleWindow ? "macwindow" : "clock").foregroundStyle(.secondary)
        }
    }

    private var motion: Animation? { ReduceMotion.isOn ? nil : .easeOut(duration: Design.Motion.fade) }

    // MARK: Dragging

    private func handle(_ id: UUID) -> some View {
        Image(systemName: "line.3.horizontal")
            .font(.system(size: Design.TypeSize.caption))
            .foregroundStyle(.tertiary)
            .frame(width: Metrics.handleWidth, height: Metrics.rowHeight, alignment: .leading)
            .contentShape(Rectangle())
            .opacity(model.canMove ? 1 : 0)
            .help(L10n.tr("Drag to change the order"))
            .accessibilityHidden(true)
            .gesture(DragGesture(minimumDistance: 2, coordinateSpace: .named(Metrics.space))
                .updating($isHolding) { _, holding, _ in holding = true }
                .onChanged { value in
                    if drag?.id != id { drag = RowDrag(id: id, start: value.startLocation.y - contentTop, pointer: value.location.y) }
                    drag?.pointer = value.location.y
                }
                .onEnded { _ in drop() }, isEnabled: model.canMove)
    }

    /// Where the held row is and where it would land. A sync can change the list mid-drag, so the index is looked up here.
    private func held(in routes: [LinkRoute]) -> (from: Int, to: Int, translation: CGFloat)? {
        guard let drag, let from = routes.firstIndex(where: { $0.id == drag.id }) else { return nil }
        let translation = drag.pointer - contentTop - drag.start
        let to = LinkRouteList.dropIndex(from: from, translation: translation, heights: routes.map { heights[$0.id] ?? Metrics.rowHeight })
        return (from, to, translation)
    }

    private func offset(of index: Int, in routes: [LinkRoute]) -> CGFloat {
        guard let held = held(in: routes) else { return 0 }
        if index == held.from { return held.translation }
        let height = heights[routes[held.from].id] ?? Metrics.rowHeight
        if index > held.from, index <= held.to { return -height }
        if index < held.from, index >= held.to { return height }
        return 0
    }

    private func drop() {
        // The rows are already where the new order puts them. Animating the offsets back to 0 would make them jump.
        var still = Transaction()
        still.disablesAnimations = true
        withTransaction(still) {
            if let id = drag?.id, let held = held(in: model.saved) { model.move(id, to: held.to) }
            drag = nil
        }
    }

    /// -1 or 1 while a row is held at the list's top or bottom edge.
    private var scrollDirection: Int {
        guard let drag else { return 0 }
        if drag.pointer < Metrics.scrollEdge { return -1 }
        return drag.pointer > listHeight - Metrics.scrollEdge ? 1 : 0
    }

    /// Scrolls one row at a time while the row is held at the edge.
    private func scrollWhileHeld(_ routes: [LinkRoute], _ proxy: ScrollViewProxy) async {
        let direction = scrollDirection
        guard direction != 0 else { return }
        while !Task.isCancelled {
            var y = contentTop
            let frames = routes.map { route in
                defer { y += heights[route.id] ?? Metrics.rowHeight }
                return (id: route.id, top: y, bottom: y + (heights[route.id] ?? Metrics.rowHeight))
            }
            let next = direction < 0 ? frames.last { $0.top < -1 } : frames.first { $0.bottom > listHeight + 1 }
            guard let next else { return }
            // Not animated: the held row's position comes from the scroll offset and would run ahead of the list.
            proxy.scrollTo(next.id, anchor: direction < 0 ? .top : .bottom)
            try? await Task.sleep(for: Metrics.scrollStep)
        }
    }

    // MARK: The open route

    /// Arc's two lines ("🔗 URL [Contains] [text] ⊖" over "↳ Open in [Space]"), with Cancel and Done past Arc: what is
    /// typed counts only once the row is left, by Done, another row or closing the sheet.
    private var editorRow: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Text(L10n.tr("URL")).foregroundStyle(.secondary).frame(width: Metrics.labelWidth, alignment: .leading)
                Picker(L10n.tr("Match"), selection: draft(\.match)) {
                    ForEach(LinkMatchStyle.allCases) { Text($0.label).tag($0) }
                }
                .labelsHidden()
                .frame(width: 110)
                TextField(L10n.tr("URL"), text: draft(\.text), prompt: Text("crabrowser.app"))
                    .textFieldStyle(.roundedBorder)
                    .focused($focusedRoute, equals: model.editor.draft?.id)
                    .accessibilityLabel(L10n.tr("Link URL"))
                    // The field keeps Return to itself, so Done's shortcut never sees it.
                    .onSubmit { withAnimation(motion) { model.done() } }
                Button { if let id = model.editor.draft?.id { withAnimation(motion) { model.remove(id) } } } label: {
                    Image(systemName: "minus.circle.fill")
                        .symbolRenderingMode(.palette)
                        .foregroundStyle(.background, .secondary)
                }
                .buttonStyle(.plain)
                .help(L10n.tr("Remove"))
                .accessibilityLabel(L10n.tr("Remove"))
            }
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(L10n.tr("Open in")).foregroundStyle(.secondary).lineLimit(1).minimumScaleFactor(0.8)
                    .frame(width: Metrics.labelWidth, alignment: .leading)
                destinationPicker(draft(\.destination))
                Spacer(minLength: 0)
                Button { withAnimation(motion) { model.editor.cancel() } } label: { Text(L10n.tr("Cancel")) }
                    .keyboardShortcut(.cancelAction)
                Button { withAnimation(motion) { model.done() } } label: { Text(L10n.tr("Done")) }
                    .keyboardShortcut(.defaultAction)
            }
        }
        .font(.system(size: Design.TypeSize.body))
        .padding(.leading, Metrics.handleWidth)
        .padding(.trailing, 8)
        .padding(.vertical, 10)
    }

    private func draft<T>(_ key: WritableKeyPath<LinkRoute, T>) -> Binding<T> {
        Binding(get: { (model.editor.draft ?? LinkRoute())[keyPath: key] },
                set: { model.editor.draft?[keyPath: key] = $0 })
    }

    /// Arc's destination menu: an "Open in Space" header over Most Recent Space and
    /// every space, then Little Arc after a separator. With Little Window chosen, a second
    /// popup below it names the space the window opens in (#258).
    private func destinationPicker(_ selection: Binding<LinkDestination>) -> some View {
        let spaces = store.orderedSpaces
        func known(_ id: UUID?) -> UUID? { id.flatMap { id in spaces.contains { $0.id == id } ? id : nil } }
        // A route to a deleted space opens in the most recent one; show it that way. The first
        // popup shows any Little Window as "Little Window", and choosing it again keeps the space.
        let shown = Binding<LinkDestination>(
            get: {
                switch selection.wrappedValue {
                case .space(let sid) where known(sid) == nil: return .mostRecentSpace
                case .littleWindow: return .littleWindowInUse
                default: return selection.wrappedValue
                }
            },
            set: { new in
                if new.isLittleWindow, selection.wrappedValue.isLittleWindow { return }
                selection.wrappedValue = new
            })
        let littleSpace = Binding<UUID?>(
            get: { if case .littleWindow(let sid) = selection.wrappedValue { return known(sid) } else { return nil } },
            set: { selection.wrappedValue = .littleWindow(space: $0) })
        return VStack(alignment: .leading, spacing: 4) {
            Picker(L10n.tr("Open in"), selection: shown) {
                Section(L10n.tr("Open in Space")) {
                    Text(L10n.tr("Most Recent Space")).tag(LinkDestination.mostRecentSpace)
                    ForEach(spaces) { space in
                        spaceChoice(space).tag(LinkDestination.space(space.id))
                    }
                }
                Divider()
                Text(L10n.tr("Little Window")).tag(LinkDestination.littleWindowInUse)
            }
            .labelsHidden()
            .frame(width: Metrics.menuWidth)
            if selection.wrappedValue.isLittleWindow {
                Picker(L10n.tr("Little Window space"), selection: littleSpace) {
                    Section(L10n.tr("Little Window in")) {
                        Text(L10n.tr("Most Recent Space")).tag(UUID?.none)
                        ForEach(spaces) { space in
                            spaceChoice(space).tag(UUID?.some(space.id))
                        }
                    }
                }
                .labelsHidden()
                .frame(width: Metrics.menuWidth)
                .help(L10n.tr("The space the Little Window opens in: the page loads with its sign-ins, and ⌘O moves it there"))
            }
        }
    }

    @ViewBuilder
    private func spaceChoice(_ space: Space) -> some View {
        let title = SpaceMenuTitle.plain(space.title)
        if let image = SpaceMenuIcon.image(for: space) {
            Label { Text(title.title) } icon: { Image(nsImage: image) }
                .help(title.fullTitle)
        } else {
            Text(title.title).help(title.fullTitle)
        }
    }
}
