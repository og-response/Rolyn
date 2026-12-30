import Foundation

struct RowSelection: Equatable, Sendable {
    private(set) var ids: Set<UUID> = []
    private(set) var cursor: UUID?
    private var anchor: UUID?

    var isActive: Bool { !ids.isEmpty }

    mutating func click(_ id: UUID, in order: [UUID], extends: Bool) {
        if extends, let range = Self.range(from: anchor ?? cursor, to: id, in: order) {
            ids.formUnion(range)
        } else {
            if ids.remove(id) == nil { ids.insert(id) }
            anchor = id
        }
        cursor = id
    }

    mutating func move(by step: Int, in order: [UUID], extends: Bool) {
        guard !order.isEmpty else { return }
        let start = cursor
        if let index = start.flatMap(order.firstIndex(of:)) {
            cursor = order[min(order.count - 1, max(0, index + step))]
        } else {
            cursor = step > 0 ? order.first : order.last
        }
        guard extends, let cursor else {
            anchor = nil
            return
        }
        if anchor == nil { anchor = start ?? cursor }
        if let range = Self.range(from: anchor, to: cursor, in: order) { ids = Set(range) }
    }

    mutating func toggleCursor(in order: [UUID]) {
        guard let cursor, order.contains(cursor) else { return }
        click(cursor, in: order, extends: false)
    }

    mutating func selectAll(_ order: [UUID]) {
        ids = Set(order)
        anchor = order.first
    }

    mutating func clear() {
        ids = []
        anchor = nil
    }

    mutating func reset() { self = RowSelection() }

    mutating func keep(_ order: [UUID]) {
        let known = Set(order)
        ids.formIntersection(known)
        if let anchor, !known.contains(anchor) { self.anchor = nil }
        if let cursor, !known.contains(cursor) { self.cursor = nil }
    }

    mutating func placeCursor(after removed: Set<UUID>, in order: [UUID]) {
        guard let first = order.firstIndex(where: removed.contains) else { return }
        cursor = order[first...].first { !removed.contains($0) } ?? order[..<first].last { !removed.contains($0) }
    }

    private static func range(from start: UUID?, to end: UUID, in order: [UUID]) -> ArraySlice<UUID>? {
        guard let start, let from = order.firstIndex(of: start), let to = order.firstIndex(of: end) else { return nil }
        return order[min(from, to)...max(from, to)]
    }
}
