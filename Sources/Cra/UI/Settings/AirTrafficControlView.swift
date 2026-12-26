import SwiftUI

/// Arc's Air Traffic Control sheet (Settings ▸ Links, Arc 1.170), measured from window
/// captures and the accessibility tree: title and "New Route" over a hairline, one
/// two-line route per entry ("🔗 URL [Contains ⌃⌄] [text] ⊖" / "↳ Open in [Space ⌃⌄]",
/// 52 pt tall on a 76 pt pitch), then "Default" below a second hairline. Past Arc (#258):
/// a Little Window destination gets a second popup under it that picks its space, and a route is dragged by the handle
/// that shows left of it under the pointer, since the first match wins.
struct AirTrafficControlView: View {
    @Environment(SidebarStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @FocusState private var focusedRoute: UUID?
    /// Never read in `body`: the rows watch their own part of it.
    @State private var drag = RouteDrag(gap: Metrics.gap, rowHeight: Metrics.rowHeight, scrollEdge: Metrics.scrollEdge)

    private enum Metrics {
        static let gap: CGFloat = 24
        static let rowHeight: CGFloat = 52
        static let leading: CGFloat = 31
        /// How near the list's edge a held row scrolls it, and how long each row takes.
        static let scrollEdge: CGFloat = 24
        static let scrollStep = Duration.milliseconds(160)
        static let space = "airTrafficControlRoutes"
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 0) {
                Text(L10n.tr("Air Traffic Control")).font(.system(size: 13, weight: .bold))
                Spacer(minLength: 8)
                Button { addRoute() } label: { Text(L10n.tr("New Route")).frame(width: 94) }
                    .controlSize(.large)
                    .buttonBorderShape(.roundedRectangle(radius: 6))
                Button { dismiss() } label: {
                    Image(systemName: "xmark").font(.system(size: 15, weight: .light)).frame(width: 32, height: 32).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .foregroundStyle(.secondary)
                .help(L10n.tr("Close"))
                .keyboardShortcut(.cancelAction)
                .padding(.leading, 24)
            }
            .frame(height: 76)
            .padding(.top, 8)
            Divider()
            routes
            Divider()
            HStack(alignment: .firstTextBaseline, spacing: 0) {
                Text(L10n.tr("Default")).font(.system(size: 13))
                    .frame(width: 104, alignment: .leading)
                DestinationPicker(destination: store.settings.defaultLinkDestination, spaces: store.orderedSpaces) {
                    store.settings.defaultLinkDestination = $0
                }
                Spacer(minLength: 0)
            }
            .padding(.leading, 36)
            .frame(height: 90)
        }
        .padding(.horizontal, 24)
        .frame(width: 508, height: 440)
        // Arc opens the sheet with nothing focused; AppKit would select the first route's text.
        .onAppear { DispatchQueue.main.async { NSApp.keyWindow?.makeFirstResponder(nil) } }
    }

    private var routes: some View {
        let list = store.settings.linkRoutes, spaces = store.orderedSpaces
        return ScrollViewReader { proxy in
            ScrollView(.vertical) {
                VStack(spacing: Metrics.gap) {
                    ForEach(list) { route in
                        RouteFields(route: route, spaces: spaces, focus: $focusedRoute, change: { change(route.id, $0) },
                                    remove: { removeRoute(route.id) })
                            .equatable()
                            .padding(.leading, Metrics.leading)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .overlay(alignment: .leading) { if list.count > 1 { handle(route.id) } }
                            .contentShape(Rectangle())
                            .onHover { drag.hover(route.id, $0) }
                            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { drag.measured(route.id, height: $0) }
                            .modifier(PlacedRoute(place: drag.place(route.id)))
                            .id(route.id)
                    }
                }
                .padding(.top, Metrics.gap)
                .padding(.bottom, 16)
                .onGeometryChange(for: CGFloat.self) { $0.frame(in: .named(Metrics.space)).minY } action: { drag.scrolled(contentTop: $0) }
            }
            .coordinateSpace(.named(Metrics.space))
            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { drag.measured(listHeight: $0) }
            .background { EdgeScroll(drag: drag, scroll: { await scrollWhileHeld(proxy, $0) }) }
            .overlay {
                if list.isEmpty {
                    Text(L10n.tr("Add a route to open matching links from other apps in a chosen space."))
                        .font(.system(size: 12)).foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                        .frame(maxWidth: 300)
                }
            }
            .onChange(of: list.map(\.id)) { _, ids in drag.listChanged(ids) }
            .onChange(of: list.last?.id) { _, id in
                guard let id, focusedRoute == id else { return }
                withAnimation { proxy.scrollTo(id, anchor: .bottom) }
            }
        }
        .frame(maxHeight: .infinity)
    }

    // MARK: Dragging

    /// In the empty column left of the route, so the sheet at rest looks as Arc's.
    private func handle(_ id: UUID) -> some View {
        HandleSlot(place: drag.place(id), onLift: { drag.lift(id, at: $0, in: store.settings.linkRoutes.map(\.id)) },
                   onMove: { drag.move(by: $0) }, onEnd: { dropped in
            guard dropped else { return drag.putBack() }
            drag.drop { store.settings.linkRoutes = LinkRouteList.moved(store.settings.linkRoutes, id: $0, to: $1) }
        })
        .frame(width: Metrics.leading - 3)
    }

    /// Scrolls one row at a time while the row is held at the edge.
    private func scrollWhileHeld(_ proxy: ScrollViewProxy, _ direction: Int) async {
        guard direction != 0 else { return }
        while !Task.isCancelled {
            var y = drag.contentTop + Metrics.gap
            let frames = store.settings.linkRoutes.map { route in
                defer { y += drag.height(route.id) + Metrics.gap }
                return (id: route.id, top: y, bottom: y + drag.height(route.id))
            }
            let next = direction < 0 ? frames.last { $0.top < -1 } : frames.first { $0.bottom > drag.listHeight + 1 }
            guard let next else { return }
            // Not animated: the held row's position comes from the scroll offset and would run ahead of the list.
            proxy.scrollTo(next.id, anchor: direction < 0 ? .top : .bottom)
            try? await Task.sleep(for: Metrics.scrollStep)
        }
    }

    // MARK: The routes

    private func change(_ id: UUID, _ edit: (inout LinkRoute) -> Void) {
        guard let i = store.settings.linkRoutes.firstIndex(where: { $0.id == id }) else { return }
        edit(&store.settings.linkRoutes[i])
    }

    private func addRoute() {
        let route = LinkRoute()
        store.settings.linkRoutes.append(route)
        focusedRoute = route.id
    }

    private func removeRoute(_ id: UUID) {
        if focusedRoute == id { focusedRoute = nil }
        store.settings.linkRoutes.removeAll { $0.id == id }
    }
}

/// Draws a row where the drag has it. The only thing a move of the pointer draws again.
private struct PlacedRoute: ViewModifier {
    let place: RouteDrag.Place

    func body(content: Content) -> some View {
        content
            .background {
                ZStack { if place.isHeld { HeldFill().transition(.opacity) } }
                    .animation(.easeOut(duration: Design.Motion.fade), value: place.isHeld)
            }
            .offset(y: place.offset)
            .zIndex(place.isRaised ? 1 : 0)
    }
}

/// Opaque, or the rows it passes over show through it.
private struct HeldFill: View {
    var body: some View {
        let shape = RoundedRectangle(cornerRadius: Design.Radius.settingsCard, style: .continuous)
        let shadow = Design.Shadow.popover
        shape.fill(Color.settingsWindow)
            .shadow(color: .black.opacity(shadow.opacity), radius: shadow.radius / 2, y: -shadow.y / 2)
            .overlay(SheetBackground().clipShape(shape))
            .overlay(shape.fill(Color(nsColor: SettingsPalette.selectedRow)))
            .padding(.vertical, -8)
    }
}

/// The handle, which shows while the pointer is over its row.
private struct HandleSlot: View {
    let place: RouteDrag.Place
    let onLift: (CGFloat) -> Void
    let onMove: (CGFloat) -> Void
    let onEnd: (Bool) -> Void

    var body: some View { RouteHandle(rowHovered: place.isHovered, onLift: onLift, onMove: onMove, onEnd: onEnd) }
}

/// Scrolls the list while a row is held at its edge.
private struct EdgeScroll: View {
    let drag: RouteDrag
    let scroll: (Int) async -> Void

    var body: some View { Color.clear.task(id: drag.scrollDirection) { await scroll(drag.scrollDirection) } }
}

/// Built again only when this route or the spaces change: its popups list every space.
struct RouteFields: View, Equatable {
    /// For scenarios: how many times a row was built.
    static var debugBuilt = 0

    let route: LinkRoute
    let spaces: [Space]
    let focus: FocusState<UUID?>.Binding
    let change: ((inout LinkRoute) -> Void) -> Void
    let remove: () -> Void

    @State private var addressRevision = 0
    @FocusState private var focusedAddress: Int?

    private enum Metrics {
        static let labelWidth: CGFloat = 49
        static let matchWidth: CGFloat = 110
        static let addressWidth: CGFloat = 210
        static let gap: CGFloat = 8
        static let addressLeading = labelWidth + matchWidth + gap * 2
    }

    nonisolated static func == (a: Self, b: Self) -> Bool { a.route == b.route && a.spaces == b.spaces }

    var body: some View {
        Self.debugBuilt += 1
        return VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: Metrics.gap) {
                Label(L10n.tr("URL"), systemImage: "link")
                    .labelStyle(RouteLabelStyle())
                    .frame(width: Metrics.labelWidth, alignment: .leading)
                    .accessibilityLabel(L10n.tr("Link URL"))
                Picker(L10n.tr("Match"), selection: Binding(get: { route.match }, set: { new in change { $0.match = new } })) {
                    ForEach(LinkMatchStyle.allCases) { Text($0.label).tag($0) }
                }
                .labelsHidden()
                .frame(width: Metrics.matchWidth)
                addressField(0)
                removeAddressButton(0)
                Button { addAddress() } label: {
                    Image(systemName: "plus.circle.fill").font(.system(size: Design.TypeSize.body))
                        .symbolRenderingMode(.palette)
                        .foregroundStyle(.background, .secondary)
                }
                .buttonStyle(.plain)
                .help(L10n.tr("Add Address"))
                .accessibilityLabel(L10n.tr("Add Address"))
            }
            ForEach(route.additionalTexts.indices, id: \.self) { index in
                HStack(spacing: Metrics.gap) {
                    addressField(index + 1)
                    removeAddressButton(index + 1)
                }
                .padding(.leading, Metrics.addressLeading)
            }
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Label(L10n.tr("Open in"), systemImage: "arrow.turn.down.right")
                    .labelStyle(RouteLabelStyle())
                    .frame(width: 70, alignment: .leading)
                DestinationPicker(destination: route.destination, spaces: spaces) { new in change { $0.destination = new } }
            }
            .padding(.leading, 74)
        }
        .contextMenu {
            Button(L10n.tr("Add Address")) { addAddress() }
            Button(L10n.tr("Remove Route")) { remove() }
        }
    }

    @ViewBuilder private func addressField(_ index: Int) -> some View {
        let revision = addressRevision
        let binding = Binding<String>(
            get: { index == 0 ? route.text : route.additionalTexts[index - 1] },
            set: { new in
                // Removing a field shifts indices; a late edit from the removed field must not change its neighbour.
                guard revision == addressRevision else { return }
                change { route in
                    if index == 0 {
                        route.text = new
                    } else if route.additionalTexts.indices.contains(index - 1) {
                        route.additionalTexts[index - 1] = new
                    }
                }
            })
        let field = TextField(L10n.tr("URL"), text: binding, prompt: Text("crabrowser.app"))
            .textFieldStyle(.roundedBorder)
            .frame(width: Metrics.addressWidth)
            .accessibilityLabel(index == 0 ? L10n.tr("Link URL") : L10n.tr("Link URL \(index + 1)"))
        if index == 0 {
            field.focused(focus, equals: route.id)
        } else {
            field.focused($focusedAddress, equals: index)
        }
    }

    /// − takes its address out of the rule; the last one takes the rule with it, as in Arc.
    private func removeAddressButton(_ index: Int) -> some View {
        Button {
            guard !route.additionalTexts.isEmpty else { return remove() }
            addressRevision += 1
            change { route in
                var texts = route.texts
                guard texts.indices.contains(index) else { return }
                texts.remove(at: index)
                route.texts = texts
            }
            focusedAddress = nil
            focus.wrappedValue = route.id
        } label: {
            Image(systemName: "minus.circle.fill").font(.system(size: 13))
                .symbolRenderingMode(.palette)
                .foregroundStyle(.background, .secondary)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(route.additionalTexts.isEmpty ? L10n.tr("Remove") : L10n.tr("Remove Address"))
    }

    private func addAddress() {
        let index = route.additionalTexts.count + 1
        change { $0.additionalTexts.append("") }
        focusedAddress = index
    }
}

/// Arc's destination menu: an "Open in Space" header over Most Recent Space and
/// every space, then Little Arc after a separator. With Little Window chosen, a second
/// popup below it names the space the window opens in (#258).
private struct DestinationPicker: View {
    let destination: LinkDestination
    let spaces: [Space]
    let pick: (LinkDestination) -> Void

    private func known(_ id: UUID?) -> UUID? { id.flatMap { id in spaces.contains { $0.id == id } ? id : nil } }

    var body: some View {
        // A route to a deleted space opens in the most recent one; show it that way. The first
        // popup shows any Little Window as "Little Window", and choosing it again keeps the space.
        let shown = Binding<LinkDestination>(
            get: {
                switch destination {
                case .space(let sid) where known(sid) == nil: return .mostRecentSpace
                case .littleWindow: return .littleWindowInUse
                default: return destination
                }
            },
            set: { new in
                if new.isLittleWindow, destination.isLittleWindow { return }
                pick(new)
            })
        let littleSpace = Binding<UUID?>(
            get: { if case .littleWindow(let sid) = destination { return known(sid) } else { return nil } },
            set: { pick(.littleWindow(space: $0)) })
        VStack(alignment: .leading, spacing: 4) {
            Picker(L10n.tr("Open in"), selection: shown) {
                Section(L10n.tr("Open in Space")) {
                    Text(L10n.tr("Most Recent Space")).tag(LinkDestination.mostRecentSpace)
                    ForEach(spaces) { space in
                        choice(space).tag(LinkDestination.space(space.id))
                    }
                }
                Divider()
                Text(L10n.tr("Little Window")).tag(LinkDestination.littleWindowInUse)
            }
            .labelsHidden()
            .frame(width: 165)
            if destination.isLittleWindow {
                Picker(L10n.tr("Little Window space"), selection: littleSpace) {
                    Section(L10n.tr("Little Window in")) {
                        Text(L10n.tr("Most Recent Space")).tag(UUID?.none)
                        ForEach(spaces) { space in
                            choice(space).tag(UUID?.some(space.id))
                        }
                    }
                }
                .labelsHidden()
                .frame(width: 165)
                .help(L10n.tr("The space the Little Window opens in: the page loads with its sign-ins, and ⌘O moves it there"))
            }
        }
    }

    @ViewBuilder
    private func choice(_ space: Space) -> some View {
        let title = SpaceMenuTitle.plain(space.title)
        if let image = SpaceMenuIcon.image(for: space) {
            Label { Text(title.title) } icon: { Image(nsImage: image) }
                .help(title.fullTitle)
        } else {
            Text(title.title).help(title.fullTitle)
        }
    }
}

/// Secondary 13 pt label with its symbol in front ("🔗 URL", "↳ Open in").
private struct RouteLabelStyle: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 6) {
            configuration.icon.font(.system(size: 12))
            configuration.title.font(.system(size: 13))
        }
        .foregroundStyle(.secondary)
    }
}
