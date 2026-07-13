import Foundation
import SameOrNotCore

extension AppViewModel {
    var displayedGroups: [DuplicateGroup] {
        guard let result else { return [] }
        let query = normalizedSearch
        return result.groups.filter { group in
            let matchesCategory = selectedCategory == nil || group.files.contains { $0.category == selectedCategory }
            let matchesSearch = query.isEmpty || group.files.contains {
                $0.name.lowercased().contains(query) || $0.url.path.lowercased().contains(query)
            }
            return matchesCategory && matchesSearch
        }
    }

    var displayedSimilarGroups: [SimilarFileGroup] {
        guard let result else { return [] }
        let query = normalizedSearch
        return result.similarGroups.filter { group in
            query.isEmpty || group.files.contains {
                $0.name.lowercased().contains(query) || $0.url.path.lowercased().contains(query)
            }
        }
    }

    var displayedSimilarFolderGroups: [SimilarFolderGroup] {
        guard let result else { return [] }
        let query = normalizedSearch
        return result.similarFolderGroups.filter { group in
            query.isEmpty || group.members.contains {
                $0.name.lowercased().contains(query) || $0.url.path.lowercased().contains(query)
            }
        }
    }

    var displayedArchiveGroups: [ArchiveDuplicateGroup] {
        guard let result else { return [] }
        let query = normalizedSearch
        return result.archiveGroups.filter { group in
            query.isEmpty || group.files.contains {
                $0.name.lowercased().contains(query) || $0.location.lowercased().contains(query)
            }
        }
    }

    var displayedFolderComparisonFileGroups: [FolderComparisonGroup] {
        guard let folderComparisonResult else { return [] }
        return filteredFolderComparisonGroups(folderComparisonResult.fileGroups)
    }

    var displayedFolderComparisonFolderGroups: [FolderComparisonGroup] {
        guard let folderComparisonResult else { return [] }
        return filteredFolderComparisonGroups(folderComparisonResult.folderGroups)
    }

    private var normalizedSearch: String {
        searchText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    }

    private func filteredFolderComparisonGroups(_ groups: [FolderComparisonGroup]) -> [FolderComparisonGroup] {
        let query = normalizedSearch
        return groups.filter { group in
            query.isEmpty || group.members.contains { member in
                member.name.lowercased().contains(query)
                    || member.url.path.lowercased().contains(query)
                    || member.relativePath.lowercased().contains(query)
                    || member.rootURL.path.lowercased().contains(query)
            }
        }
    }
}
