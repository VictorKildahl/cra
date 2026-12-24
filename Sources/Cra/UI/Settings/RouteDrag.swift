import SwiftUI

/// The route being dragged in Air Traffic Control. Every row watches a `Place` of its own, so a move of the pointer
/// draws the held row again and nothing else: kept as the sheet's state, it built every row and all their menus again
/// for each move (#2529).
@MainActor @Observable
final class RouteDrag {
    /// Where a row is drawn.
    @MainActor @Observable
    final class Place {
        fileprivate(set) var offset: CGFloat = 0
        fileprivate(set) var isHeld = false
        /// Over the others: held, or sliding the last bit into its place.
        fileprivate(set) var isRaised = false
        /// The pointer is over the row, and no row is held.
        fileprivate(set) var isHovered = false
    }

    /// -1 or 1 while a row is held at the list's top or bottom edge.
    private(set) var scrollDirection = 0

    @ObservationIgnored private var places: [UUID: Place] = [:]
    @ObservationIgnored private var heights: [UUID: CGFloat] = [:]
    @ObservationIgnored private var hovered: UUID?
    @ObservationIgnored private var held: Held?
    @ObservationIgnored private(set) var contentTop: CGFloat = 0
    @ObservationIgnored private(set) var listHeight: CGFloat = 0
    private let gap: CGFloat, rowHeight: CGFloat, scrollEdge: CGFloat

    private struct Held {
        let id: UUID
        /// Where it was pressed: in the content, so the row stays under the pointer while the list scrolls, and in the list.
        let start: CGFloat, pressed: CGFloat
        var pointer: CGFloat
        var from: Int, to: Int
        var ids: [UUID]
        var pitches: [CGFloat]
    }

    init(gap: CGFloat, rowHeight: CGFloat, scrollEdge: CGFloat) {
        (self.gap, self.rowHeight, self.scrollEdge) = (gap, rowHeight, scrollEdge)
    }

    func place(_ id: UUID) -> Place {
        if let place = places[id] { return place }
        let place = Place()
        places[id] = place
        return place
    }

    // MARK: The list

    func height(_ id: UUID) -> CGFloat { heights[id] ?? rowHeight }
    func measured(_ id: UUID, height: CGFloat) { heights[id] = height }
    func measured(listHeight: CGFloat) { self.listHeight = listHeight }

    func scrolled(contentTop: CGFloat) {
        self.contentTop = contentTop
        follow()
    }

    /// A sync changed the list. The held row keeps its place under the pointer, or is let go with its route.
    func listChanged(_ ids: [UUID]) {
        places = places.filter { ids.contains($0.key) }
        guard var held else { return }
        guard let from = ids.firstIndex(of: held.id) else {
            release()
            return slideBack(except: nil)
        }
        held.ids = ids
        (held.from, held.to, held.pitches) = (from, from, ids.map { height($0) + gap })
        self.held = held
        follow()
        shift(held.to)
    }

    func hover(_ id: UUID, _ inside: Bool) {
        if inside { hovered = id } else if hovered == id { hovered = nil }
        showHover()
    }

    private func showHover() {
        for (id, place) in places {
            let shown = held == nil && hovered == id
            if place.isHovered != shown { place.isHovered = shown }
        }
    }

    // MARK: The drag

    private var motion: Animation? { ReduceMotion.isOn ? nil : .easeOut(duration: Design.Motion.fade) }

    /// Picked up, `grab` points below the row's top.
    func lift(_ id: UUID, at grab: CGFloat, in ids: [UUID]) {
        guard let index = ids.firstIndex(of: id) else { return }
        let pitches = ids.map { height($0) + gap }
        let start = gap + pitches[..<index].reduce(0, +) + grab
        held = Held(id: id, start: start, pressed: start + contentTop, pointer: start + contentTop, from: index, to: index,
                    ids: ids, pitches: pitches)
        for (other, place) in places where place.isRaised { settled(place, unless: other == id) }
        (place(id).isHeld, place(id).isRaised) = (true, true)
        showHover()
    }

    func move(by moved: CGFloat) {
        guard let pressed = held?.pressed else { return }
        held?.pointer = pressed + moved
        follow()
    }

    /// The held row to the pointer; the others only when it passes one.
    private func follow() {
        guard let held else { return }
        let translation = held.pointer - contentTop - held.start
        place(held.id).offset = translation
        let to = LinkRouteList.dropIndex(from: held.from, translation: translation, heights: held.pitches)
        if to != held.to { shift(to) }
        let direction = held.pointer < scrollEdge ? -1 : held.pointer > listHeight - scrollEdge ? 1 : 0
        if direction != scrollDirection { scrollDirection = direction }
    }

    private func shift(_ to: Int) {
        guard let held else { return }
        self.held?.to = to
        withAnimation(motion) {
            for (index, id) in held.ids.enumerated() where index != held.from {
                let offset = LinkRouteList.shift(of: index, from: held.from, to: to, heights: held.pitches)
                if place(id).offset != offset { place(id).offset = offset }
            }
        }
    }

    /// Let go: `reorder` puts the route in its new place.
    func drop(reorder: (_ id: UUID, _ index: Int) -> Void) {
        guard let held else { return }
        let rest = place(held.id).offset - LinkRouteList.offset(from: held.from, to: held.to, heights: held.pitches)
        // The other rows are already where the new order puts them. Animating their offsets back to 0 would make them jump.
        var still = Transaction()
        still.disablesAnimations = true
        withTransaction(still) {
            release()
            for place in places.values where place.offset != 0 { place.offset = 0 }
            place(held.id).offset = rest
            if held.to != held.from { reorder(held.id, held.to) }
        }
        settle(held.id)
    }

    /// Escape: every row slides back to where it was.
    func putBack() {
        guard let held else { return }
        release()
        slideBack(except: held.id)
        settle(held.id)
    }

    /// Slides every row but `id` back to its own place.
    private func slideBack(except id: UUID?) {
        withAnimation(motion) { for (other, place) in places where other != id && place.offset != 0 { place.offset = 0 } }
    }

    private func release() {
        if let held { places[held.id]?.isHeld = false }
        held = nil
        if scrollDirection != 0 { scrollDirection = 0 }
        showHover()
    }

    private func settle(_ id: UUID) {
        let place = self.place(id)
        guard let motion else { return settled(place) }
        // Once the row is drawn where it was let go: it slides from there.
        DispatchQueue.main.async {
            guard !place.isHeld else { return }
            withAnimation(motion) { place.offset = 0 } completion: {
                if !place.isHeld { place.isRaised = false }
            }
        }
    }

    private func settled(_ place: Place, unless held: Bool = false) {
        guard !held else { return }
        (place.offset, place.isRaised) = (0, false)
    }
}
