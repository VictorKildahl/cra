/// Library ▸ Spaces opens a gap at the slot under the pointer. The grab point is near
/// the left edge, so using the centre of the moving card would shift its neighbours early.
public enum SpaceCardReorder {
    public static func preview<ID: Equatable>(_ order: [ID], moving id: ID, x: Double, width: Double, gap: Double) -> [ID] {
        guard let from = order.firstIndex(of: id) else { return order }
        let slot = (x + gap / 2) / (width + gap)
        let to = Int(min(max(0, slot), Double(order.count - 1)))
        guard from != to else { return order }
        var result = order
        result.remove(at: from)
        result.insert(id, at: to)
        return result
    }
}
