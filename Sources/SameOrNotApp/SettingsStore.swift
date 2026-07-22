import Foundation
import SameOrNotCore

struct SettingsStore {
    let supportDirectory: URL
    private let defaults: UserDefaults

    init(
        supportDirectory: URL = FileManager.default
            .urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("是否一样", isDirectory: true),
        defaults: UserDefaults = .standard
    ) {
        self.supportDirectory = supportDirectory
        self.defaults = defaults
    }

    func loadOptions() -> ScanOptions {
        guard
            let data = defaults.data(forKey: "scanOptionsV2"),
            let decoded = try? JSONDecoder().decode(ScanOptions.self, from: data)
        else {
            return ScanOptions()
        }
        return decoded
    }

    func saveOptions(_ options: ScanOptions) throws {
        let data = try JSONEncoder().encode(options)
        defaults.set(data, forKey: "scanOptionsV2")
    }

    func loadKeepRule() -> KeepRule {
        KeepRule(rawValue: defaults.string(forKey: "keepRuleV2") ?? "") ?? .shortestPath
    }

    func saveKeepRule(_ rule: KeepRule) {
        defaults.set(rule.rawValue, forKey: "keepRuleV2")
    }

    func loadPreferredFolder() -> URL? {
        guard let path = defaults.string(forKey: "preferredFolderV2"), !path.isEmpty else { return nil }
        return URL(fileURLWithPath: path)
    }

    func savePreferredFolder(_ url: URL?) {
        if let url {
            defaults.set(url.standardizedFileURL.path, forKey: "preferredFolderV2")
        } else {
            defaults.removeObject(forKey: "preferredFolderV2")
        }
    }

    func loadProtectedRootPaths() -> Set<String> {
        Set(defaults.stringArray(forKey: "protectedRootPathsV1") ?? [])
    }

    func saveProtectedRootPaths(_ paths: Set<String>) {
        defaults.set(paths.sorted(), forKey: "protectedRootPathsV1")
    }
}
