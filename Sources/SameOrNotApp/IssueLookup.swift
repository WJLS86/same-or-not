import Foundation
import SameOrNotCore

struct IssueLookup {
    private let issuesByPath: [String: [ScanIssue]]
    private let issuePaths: [String]

    init(issues: [ScanIssue] = []) {
        issuesByPath = Dictionary(grouping: issues) {
            URL(fileURLWithPath: $0.path).standardizedFileURL.path
        }
        issuePaths = Array(issuesByPath.keys)
    }

    func issues(affecting path: String) -> [ScanIssue] {
        guard !issuesByPath.isEmpty else { return [] }
        let standardizedPath = URL(fileURLWithPath: path).standardizedFileURL.path
        let descendantPrefix = standardizedPath.hasSuffix("/") ? standardizedPath : standardizedPath + "/"
        var result: [ScanIssue] = []
        var seenIDs = Set<UUID>()

        var ancestor = standardizedPath
        while true {
            append(issuesByPath[ancestor] ?? [], to: &result, seenIDs: &seenIDs)
            let parent = URL(fileURLWithPath: ancestor).deletingLastPathComponent().standardizedFileURL.path
            guard parent != ancestor else { break }
            ancestor = parent
        }

        for issuePath in issuePaths where issuePath.hasPrefix(descendantPrefix) {
            append(issuesByPath[issuePath] ?? [], to: &result, seenIDs: &seenIDs)
        }
        return result
    }

    private func append(
        _ issues: [ScanIssue],
        to result: inout [ScanIssue],
        seenIDs: inout Set<UUID>
    ) {
        for issue in issues where seenIDs.insert(issue.id).inserted {
            result.append(issue)
        }
    }
}
