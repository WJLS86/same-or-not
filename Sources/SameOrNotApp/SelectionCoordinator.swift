import Foundation
import SameOrNotCore

struct SelectionCoordinator {
    static func toggleItem(
        id: String,
        groupIDs: Set<String>,
        selection: inout Set<String>
    ) -> Bool {
        if selection.contains(id) {
            selection.remove(id)
            return true
        }

        let selectedInGroup = groupIDs.filter { selection.contains($0) }.count
        guard selectedInGroup < groupIDs.count - 1 else { return false }
        selection.insert(id)
        return true
    }

    static func selectedCount(groupIDs: Set<String>, selection: Set<String>) -> Int {
        groupIDs.filter { selection.contains($0) }.count
    }

    static func areDefaultsSelected(defaultIDs: Set<String>, selection: Set<String>) -> Bool {
        guard !defaultIDs.isEmpty else { return false }
        return defaultIDs.isSubset(of: selection)
    }

    static func replaceGroupSelection(
        groupIDs: Set<String>,
        defaultIDs: Set<String>,
        selection: inout Set<String>
    ) {
        selection.subtract(groupIDs)
        selection.formUnion(defaultIDs)
    }

    static func clearGroupSelection(groupIDs: Set<String>, selection: inout Set<String>) {
        selection.subtract(groupIDs)
    }

    static func itemToKeep<Item>(
        in items: [Item],
        keepRule: KeepRule,
        preferredFolder: URL?,
        path: (Item) -> String,
        modificationDate: (Item) -> Date?
    ) -> Item? {
        switch keepRule {
        case .shortestPath:
            return items.min { (path($0).count, path($0)) < (path($1).count, path($1)) }
        case .newest:
            return items.max { (modificationDate($0) ?? .distantPast) < (modificationDate($1) ?? .distantPast) }
        case .oldest:
            return items.min { (modificationDate($0) ?? .distantFuture) < (modificationDate($1) ?? .distantFuture) }
        case .preferredFolder:
            if let preferredPath = preferredFolder?.standardizedFileURL.path {
                let preferred = items.filter {
                    let itemPath = path($0)
                    return itemPath == preferredPath || itemPath.hasPrefix(preferredPath + "/")
                }
                if let shortest = preferred.min(by: { (path($0).count, path($0)) < (path($1).count, path($1)) }) {
                    return shortest
                }
            }
            return items.min { (path($0).count, path($0)) < (path($1).count, path($1)) }
        }
    }
}
