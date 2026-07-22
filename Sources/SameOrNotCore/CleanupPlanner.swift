import Foundation

public struct CleanupMember: Hashable, Sendable {
    public let id: String
    public let targetURL: URL?
    public let requiresIntactContents: Bool

    public init(id: String, targetURL: URL?, requiresIntactContents: Bool = false) {
        self.id = id
        self.targetURL = targetURL?.standardizedFileURL
        self.requiresIntactContents = requiresIntactContents
    }
}

public struct CleanupPreservationGroup: Hashable, Sendable {
    public let id: String
    public let members: [CleanupMember]

    public init(id: String, members: [CleanupMember]) {
        self.id = id
        self.members = members
    }
}

public struct CleanupPlan: Hashable, Sendable {
    public let targets: [URL]

    public init(targets: [URL]) {
        self.targets = targets
    }
}

public enum CleanupPlanningError: LocalizedError, Equatable {
    case noTargets
    case containsProtectedItems(count: Int)
    case wouldRemoveAllCopies(groupCount: Int)

    public var errorDescription: String? {
        switch self {
        case .noTargets:
            return "当前勾选没有可移入废纸篓的文件或文件夹。"
        case .containsProtectedItems(let count):
            return "当前勾选包含 \(count) 个受保护位置内的项目。保护位置只参与扫描，不能移入废纸篓。"
        case .wouldRemoveAllCopies(let groupCount):
            return "当前勾选会使 \(groupCount) 组结果不再保留任何真实副本。请取消部分勾选后再试。"
        }
    }
}

public enum CleanupPlanner {
    public static func makePlan(
        selectedMemberIDs: Set<String>,
        groups: [CleanupPreservationGroup],
        protectedURLs: [URL] = []
    ) throws -> CleanupPlan {
        let targetsByMemberID = targetMap(groups: groups)
        let selectedTargets = selectedMemberIDs
            .flatMap { targetsByMemberID[$0] ?? [] }
        let collapsedTargets = collapseNestedTargets(selectedTargets)
        let protected = protectedURLs.map(\.standardizedFileURL)
        let protectedConflictCount = collapsedTargets.filter { target in
            protected.contains { pathsOverlap(target, $0) }
        }.count
        guard protectedConflictCount == 0 else {
            throw CleanupPlanningError.containsProtectedItems(count: protectedConflictCount)
        }
        guard !collapsedTargets.isEmpty else { throw CleanupPlanningError.noTargets }

        let unsafeGroupCount = groups.reduce(into: 0) { count, group in
            guard group.members.count > 1 else { return }
            let hasSurvivor = group.members.contains {
                survives($0, selectedTargets: collapsedTargets)
            }
            if !hasSurvivor { count += 1 }
        }
        guard unsafeGroupCount == 0 else {
            throw CleanupPlanningError.wouldRemoveAllCopies(groupCount: unsafeGroupCount)
        }

        return CleanupPlan(targets: collapsedTargets)
    }

    public static func makeSafeSelection(
        preferredSelectedMemberIDs: Set<String>,
        groups: [CleanupPreservationGroup],
        protectedURLs: [URL] = []
    ) -> Set<String> {
        let targetsByMemberID = targetMap(groups: groups)
        let protected = protectedURLs.map(\.standardizedFileURL)
        var selection = preferredSelectedMemberIDs.filter { id in
            guard let targets = targetsByMemberID[id], !targets.isEmpty else { return false }
            return !targets.contains { target in
                protected.contains { pathsOverlap(target, $0) }
            }
        }
        let maximumIterations = max(1, groups.count + selection.count)

        for _ in 0..<maximumIterations {
            let selectedTargets = collapseNestedTargets(selection.flatMap { targetsByMemberID[$0] ?? [] })
            let unsafeGroups = groups.filter { group in
                group.members.count > 1 && !group.members.contains {
                    survives($0, selectedTargets: selectedTargets)
                }
            }
            guard !unsafeGroups.isEmpty else { return selection }

            var removals = Set<String>()
            for group in unsafeGroups {
                let memberToRestore = group.members.sorted {
                    let leftSelected = selection.contains($0.id)
                    let rightSelected = selection.contains($1.id)
                    if leftSelected != rightSelected { return !leftSelected }
                    return ($0.targetURL?.path ?? "") < ($1.targetURL?.path ?? "")
                }.first
                guard let memberToRestore else { continue }

                for selectedID in selection {
                    guard let targets = targetsByMemberID[selectedID] else { continue }
                    if targets.contains(where: { invalidates(memberToRestore, selectedTarget: $0) }) {
                        removals.insert(selectedID)
                    }
                }
            }

            guard !removals.isEmpty else { return [] }
            selection.subtract(removals)
        }
        return selection
    }

    private static func targetMap(groups: [CleanupPreservationGroup]) -> [String: Set<URL>] {
        var result: [String: Set<URL>] = [:]
        for group in groups {
            for member in group.members {
                guard let targetURL = member.targetURL else { continue }
                result[member.id, default: []].insert(targetURL.standardizedFileURL)
            }
        }
        return result
    }

    private static func collapseNestedTargets<S: Sequence>(_ urls: S) -> [URL] where S.Element == URL {
        let unique = Dictionary(grouping: urls.map(\.standardizedFileURL), by: \.path)
            .compactMap { $0.value.first }
            .sorted {
                let leftDepth = $0.pathComponents.count
                let rightDepth = $1.pathComponents.count
                if leftDepth == rightDepth {
                    return $0.path.localizedStandardCompare($1.path) == .orderedAscending
                }
                return leftDepth < rightDepth
            }

        var result: [URL] = []
        for candidate in unique where !result.contains(where: { contains($0, candidate) }) {
            result.append(candidate)
        }
        return result
    }

    private static func survives(_ member: CleanupMember, selectedTargets: [URL]) -> Bool {
        guard member.targetURL != nil else { return true }
        return !selectedTargets.contains { invalidates(member, selectedTarget: $0) }
    }

    private static func invalidates(_ member: CleanupMember, selectedTarget: URL) -> Bool {
        guard let memberTarget = member.targetURL else { return false }
        if contains(selectedTarget, memberTarget) { return true }
        return member.requiresIntactContents && contains(memberTarget, selectedTarget)
    }

    private static func contains(_ directoryOrFile: URL, _ candidate: URL) -> Bool {
        let parentPath = directoryOrFile.standardizedFileURL.path
        let candidatePath = candidate.standardizedFileURL.path
        if parentPath == candidatePath { return true }
        let prefix = parentPath.hasSuffix("/") ? parentPath : parentPath + "/"
        return candidatePath.hasPrefix(prefix)
    }

    private static func pathsOverlap(_ left: URL, _ right: URL) -> Bool {
        contains(left, right) || contains(right, left)
    }
}
