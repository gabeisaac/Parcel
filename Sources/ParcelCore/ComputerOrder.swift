import Foundation

public enum ComputerOrder {
    /// Swaps a computer with the one `offset` places away. Nil when that place does not exist.
    public static func moving(_ ids: [UUID], _ id: UUID, by offset: Int) -> [UUID]? {
        guard let index = ids.firstIndex(of: id) else { return nil }
        let next = index + offset
        guard ids.indices.contains(next) else { return nil }
        var copy = ids
        copy.swapAt(index, next)
        return copy
    }

    /// Puts `id` where `target` is. The other computers keep their relative order.
    public static func reordering(_ ids: [UUID], _ id: UUID, before target: UUID) -> [UUID]? {
        guard id != target,
              let from = ids.firstIndex(of: id),
              let to = ids.firstIndex(of: target) else { return nil }
        var copy = ids
        let item = copy.remove(at: from)
        copy.insert(item, at: to)
        return copy
    }
}
