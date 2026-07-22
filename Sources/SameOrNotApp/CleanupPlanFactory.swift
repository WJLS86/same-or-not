import Foundation
import SameOrNotCore

enum CleanupPlanFactory {
    static func duplicateScanPlan(
        result: ScanResult,
        selectedIDs: Set<String>,
        protectedURLs: [URL] = []
    ) throws -> CleanupPlan {
        try CleanupPlanner.makePlan(
            selectedMemberIDs: selectedIDs,
            groups: duplicateScanGroups(result: result),
            protectedURLs: protectedURLs
        )
    }

    static func safeDuplicateScanSelection(
        result: ScanResult,
        preferredSelectedIDs: Set<String>,
        protectedURLs: [URL] = []
    ) -> Set<String> {
        CleanupPlanner.makeSafeSelection(
            preferredSelectedMemberIDs: preferredSelectedIDs,
            groups: duplicateScanGroups(result: result),
            protectedURLs: protectedURLs
        )
    }

    static func folderComparisonPlan(
        result: FolderComparisonResult,
        selectedIDs: Set<String>,
        protectedURLs: [URL] = []
    ) throws -> CleanupPlan {
        try CleanupPlanner.makePlan(
            selectedMemberIDs: selectedIDs,
            groups: folderComparisonGroups(result: result),
            protectedURLs: protectedURLs
        )
    }

    static func safeFolderComparisonSelection(
        result: FolderComparisonResult,
        preferredSelectedIDs: Set<String>,
        protectedURLs: [URL] = []
    ) -> Set<String> {
        CleanupPlanner.makeSafeSelection(
            preferredSelectedMemberIDs: preferredSelectedIDs,
            groups: folderComparisonGroups(result: result),
            protectedURLs: protectedURLs
        )
    }

    private static func duplicateScanGroups(result: ScanResult) -> [CleanupPreservationGroup] {
        var groups: [CleanupPreservationGroup] = []
        groups.append(contentsOf: result.groups.map { group in
            CleanupPreservationGroup(
                id: "exact:\(group.id)",
                members: group.files.map { CleanupMember(id: $0.id, targetURL: $0.url) }
            )
        })
        groups.append(contentsOf: result.similarGroups.map { group in
            CleanupPreservationGroup(
                id: "similar:\(group.id)",
                members: group.files.map { CleanupMember(id: $0.id, targetURL: $0.url) }
            )
        })
        groups.append(contentsOf: result.similarFolderGroups.map { group in
            CleanupPreservationGroup(
                id: "similar-folder:\(group.id)",
                members: group.members.map {
                    CleanupMember(id: $0.id, targetURL: $0.url, requiresIntactContents: true)
                }
            )
        })
        groups.append(contentsOf: result.archiveGroups.map { group in
            CleanupPreservationGroup(
                id: "archive:\(group.id)",
                members: group.files.map {
                    CleanupMember(id: $0.id, targetURL: $0.fileURL ?? $0.archiveURL)
                }
            )
        })
        return groups
    }

    private static func folderComparisonGroups(result: FolderComparisonResult) -> [CleanupPreservationGroup] {
        (result.fileGroups + result.folderGroups).map { group in
            CleanupPreservationGroup(
                id: "folder-comparison:\(group.id)",
                members: group.members.map {
                    CleanupMember(
                        id: $0.id,
                        targetURL: $0.url,
                        requiresIntactContents: $0.kind == .folder
                    )
                }
            )
        }
    }
}
