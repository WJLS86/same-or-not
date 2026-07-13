import Foundation

enum FolderNameSimilarity {
    static func keys(for name: String) -> Set<String> {
        let normalized = normalize(name)
        guard !normalized.isEmpty else { return [] }

        var result: Set<String> = [normalized]
        if let copyBaseName = removingTrailingCopyCounter(from: name) {
            result.formUnion(keys(forBaseName: copyBaseName))
        }
        result.formUnion(keys(forBaseName: name))
        return result
    }

    private static func keys(forBaseName name: String) -> Set<String> {
        let normalized = normalize(name)
        guard !normalized.isEmpty else { return [] }

        var keys: Set<String> = [normalized]
        let parts = expandedParts(from: normalized)
        let expandedName = parts.joined(separator: "-")
        if !expandedName.isEmpty {
            keys.insert(expandedName)
        }

        guard parts.count > 1 else { return keys }
        for prefixLength in 1..<parts.count {
            let prefixParts = parts.prefix(prefixLength)
            let suffixParts = parts.dropFirst(prefixLength)
            let prefix = prefixParts.joined(separator: "-")
            guard isMeaningfulPrefix(prefix, suffixParts: suffixParts) else { continue }
            keys.insert(prefix)
        }

        return keys
    }

    static func score(for names: [String], key: String) -> Int {
        let normalizedNames = Set(names.map(normalize))
        if normalizedNames.count == 1 { return 100 }
        if names.allSatisfy({ keys(for: $0).contains(key) }) { return 92 }
        if normalizedNames.allSatisfy({ $0 == key || $0.hasPrefix(key + "-") }) { return 92 }
        return 88
    }

    private static func expandedParts(from normalizedName: String) -> [String] {
        normalizedName
            .split(separator: "-")
            .map(String.init)
            .flatMap(splitAlphaNumericToken)
    }

    private static func splitAlphaNumericToken(_ token: String) -> [String] {
        var result: [String] = []
        var current = ""
        var currentIsDigit: Bool?

        for scalar in token.unicodeScalars {
            let isDigit = CharacterSet.decimalDigits.contains(scalar)
            if let currentIsDigit, currentIsDigit != isDigit, !current.isEmpty {
                result.append(current)
                current.removeAll(keepingCapacity: true)
            }
            current += String(scalar)
            currentIsDigit = isDigit
        }

        if !current.isEmpty { result.append(current) }
        return result
    }

    private static func normalize(_ name: String) -> String {
        let folded = name
            .folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: .current)
            .lowercased()
        let separators = CharacterSet.alphanumerics.inverted
        return folded
            .components(separatedBy: separators)
            .filter { !$0.isEmpty }
            .joined(separator: "-")
    }

    private static func isMeaningfulPrefix(
        _ prefix: String,
        suffixParts: ArraySlice<String>
    ) -> Bool {
        guard prefix.count >= 3 else { return false }

        let prefixParts = prefix.split(separator: "-").map(String.init)
        if hasMeaningfulNumericIdentifier(prefixParts),
           !suffixContainsLaterIdentifier(suffixParts) {
            return true
        }

        if suffixParts.count == 1,
           let suffix = suffixParts.first,
           isSpecificEnoughForKnownSuffix(prefixParts),
           isKnownSuffix(suffix) {
            return true
        }
        return false
    }

    private static func hasMeaningfulNumericIdentifier(_ prefixParts: [String]) -> Bool {
        guard let last = prefixParts.last else { return false }
        guard isNumericToken(last) else { return false }
        guard containsNonNumericToken(prefixParts) else { return false }
        // 只共享年份、月份、集数这类纯数字前缀会造成大量误判，例如“2024-来了哥哥/妹妹”。
        // “FC2”这类短代码 + 单数字也不够具体；需要至少两位编号才允许作为未知后缀前的主体。
        return last.count >= 2
    }

    private static func containsNonNumericToken(_ parts: [String]) -> Bool {
        parts.contains { !isNumericToken($0) }
    }

    private static func isSpecificEnoughForKnownSuffix(_ prefixParts: [String]) -> Bool {
        guard let last = prefixParts.last else { return false }
        if containsNonNumericToken(prefixParts) { return true }
        return isNumericToken(last) && last.count >= 2
    }

    private static func suffixContainsLaterIdentifier(_ suffixParts: ArraySlice<String>) -> Bool {
        suffixParts.contains { part in
            isNumericToken(part) && part.count >= 2
        }
    }

    private static func isNumericToken(_ token: String) -> Bool {
        !token.isEmpty && token.unicodeScalars.allSatisfy {
            CharacterSet.decimalDigits.contains($0)
        }
    }

    private static func isKnownSuffix(_ suffix: String) -> Bool {
        let knownSuffixes: Set<String> = [
            "ch", "chs", "cht", "cn", "zh", "sc", "tc",
            "en", "jp", "kr", "ai", "sub", "subs", "字幕", "中文", "汉化",
            "copy", "copied", "duplicate", "dup", "backup", "bak",
            "副本", "拷贝", "复制", "备份"
        ]
        return knownSuffixes.contains(suffix)
    }

    private static func removingTrailingCopyCounter(from name: String) -> String? {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.count >= 3 else { return nil }

        let closingToOpening: [Character: Character] = [
            ")": "(",
            "）": "（",
            "]": "[",
            "】": "【"
        ]
        guard let closing = trimmed.last,
              let opening = closingToOpening[closing],
              let openingIndex = trimmed.lastIndex(of: opening) else {
            return nil
        }

        let innerStart = trimmed.index(after: openingIndex)
        let inner = String(trimmed[innerStart..<trimmed.index(before: trimmed.endIndex)])
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !inner.isEmpty, inner.allSatisfy(\.isNumber) else { return nil }

        let base = String(trimmed[..<openingIndex])
            .trimmingCharacters(in: CharacterSet.whitespacesAndNewlines.union(.punctuationCharacters))
        return base.isEmpty ? nil : base
    }
}
