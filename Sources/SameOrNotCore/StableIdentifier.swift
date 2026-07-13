import CryptoKit
import Foundation

enum StableIdentifier {
    static func make(prefix: String, components: [String]) -> String {
        var hasher = SHA256()
        hasher.update(data: Data(prefix.utf8))
        hasher.update(data: Data([0]))
        for component in components.sorted() {
            hasher.update(data: Data(component.utf8))
            hasher.update(data: Data([0]))
        }
        let digest = hasher.finalize().prefix(16)
        return prefix + "-" + digest.map { String(format: "%02x", $0) }.joined()
    }
}
