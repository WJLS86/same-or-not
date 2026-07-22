import Foundation
import Testing
@testable import SameOrNotCore

@Suite("存储介质识别")
struct StorageDeviceResolverTests {
    @Test("当前系统卷可解析为物理设备并识别介质")
    func currentSystemVolumeCanBeResolved() {
        let profile = StorageDeviceResolver.profile(for: URL(fileURLWithPath: "/"))

        #expect(!profile.identifier.isEmpty)
        #expect(profile.kind == .internalDrive)
        #expect(profile.mediumType != .unknown)
    }

    @Test("旧版设备信息缺少介质字段时安全回退")
    func legacyProfileDefaultsToUnknownMedium() throws {
        let data = Data(
            #"{"identifier":"legacy","kind":"externalOrRemovable","displayName":"旧磁盘"}"#.utf8
        )

        let profile = try JSONDecoder().decode(StorageDeviceProfile.self, from: data)

        #expect(profile.mediumType == .unknown)
    }

    @Test("旧版扫描设置缺少手动覆盖时仍可读取")
    func legacyOptionsDefaultToNoOverrides() throws {
        let data = try JSONEncoder().encode(ScanOptions())
        var object = try #require(
            JSONSerialization.jsonObject(with: data) as? [String: Any]
        )
        object.removeValue(forKey: "storageMediumOverrides")
        let legacyData = try JSONSerialization.data(withJSONObject: object)

        let options = try JSONDecoder().decode(ScanOptions.self, from: legacyData)

        #expect(options.storageMediumOverrides.isEmpty)
    }

    @Test("手动介质覆盖可以持久化往返")
    func mediumOverridesRoundTrip() throws {
        var options = ScanOptions()
        options.storageMediumOverrides = [
            "media:ssd": .solidState,
            "media:hdd": .rotational
        ]

        let data = try JSONEncoder().encode(options)
        let decoded = try JSONDecoder().decode(ScanOptions.self, from: data)

        #expect(decoded.storageMediumOverrides == options.storageMediumOverrides)
    }
}
