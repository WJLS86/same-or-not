import Foundation
import Testing
@testable import SameOrNotCore

@Suite("物理磁盘调度")
struct PhysicalDiskSchedulerTests {
    @Test("同一外置磁盘始终保持单路重 IO")
    func externalDeviceIsSequential() async throws {
        let scheduler = PhysicalDiskScheduler(
            performanceMode: .maximum,
            thermalStateProvider: { .nominal }
        )
        let probe = ConcurrencyProbe()
        let files = (0..<4).map {
            makeFile(index: $0, device: "external-a", kind: .externalOrRemovable)
        }

        try await run(files: files, scheduler: scheduler, probe: probe)

        #expect(await probe.maximum(for: "external-a") == 1)
    }

    @Test("自动识别的移动 SSD 使用受控并发")
    func externalSolidStateDeviceUsesLimitedParallelism() async throws {
        let scheduler = PhysicalDiskScheduler(
            performanceMode: .maximum,
            thermalStateProvider: { .nominal }
        )
        let probe = ConcurrencyProbe()
        let files = (0..<4).map {
            makeFile(
                index: $0,
                device: "external-ssd",
                kind: .externalOrRemovable,
                medium: .solidState
            )
        }

        try await run(files: files, scheduler: scheduler, probe: probe)

        #expect(await probe.maximum(for: "external-ssd") == 2)
    }

    @Test("手动指定 SSD 会覆盖未识别的自动结果")
    func manualSolidStateOverrideEnablesLimitedParallelism() async throws {
        let scheduler = PhysicalDiskScheduler(
            performanceMode: .maximum,
            storageMediumOverrides: ["unknown-device": .solidState],
            thermalStateProvider: { .nominal }
        )
        let probe = ConcurrencyProbe()
        let files = (0..<4).map {
            makeFile(index: $0, device: "unknown-device", kind: .externalOrRemovable)
        }

        try await run(files: files, scheduler: scheduler, probe: probe)

        #expect(await probe.maximum(for: "unknown-device") == 2)
    }

    @Test("手动指定机械硬盘会覆盖自动识别的 SSD")
    func manualRotationalOverrideForcesSequentialIO() async throws {
        let scheduler = PhysicalDiskScheduler(
            performanceMode: .maximum,
            storageMediumOverrides: ["corrected-device": .rotational],
            thermalStateProvider: { .nominal }
        )
        let probe = ConcurrencyProbe()
        let files = (0..<4).map {
            makeFile(
                index: $0,
                device: "corrected-device",
                kind: .externalOrRemovable,
                medium: .solidState
            )
        }

        try await run(files: files, scheduler: scheduler, probe: probe)

        #expect(await probe.maximum(for: "corrected-device") == 1)
    }

    @Test("不同物理磁盘可以并行读取")
    func differentDevicesCanRunTogether() async throws {
        let scheduler = PhysicalDiskScheduler(
            performanceMode: .balanced,
            thermalStateProvider: { .nominal }
        )
        let probe = ConcurrencyProbe()
        let files = [
            makeFile(index: 0, device: "external-a", kind: .externalOrRemovable),
            makeFile(index: 1, device: "external-a", kind: .externalOrRemovable),
            makeFile(index: 2, device: "external-b", kind: .externalOrRemovable),
            makeFile(index: 3, device: "external-b", kind: .externalOrRemovable)
        ]

        try await run(files: files, scheduler: scheduler, probe: probe)

        #expect(await probe.maximumTotal() >= 2)
        #expect(await probe.maximum(for: "external-a") == 1)
        #expect(await probe.maximum(for: "external-b") == 1)
    }

    @Test("严重温度状态会把不同磁盘也降为单路")
    func seriousThermalStateIsSequential() async throws {
        let scheduler = PhysicalDiskScheduler(
            performanceMode: .maximum,
            thermalStateProvider: { .serious }
        )
        let probe = ConcurrencyProbe()
        let files = [
            makeFile(index: 0, device: "external-a", kind: .externalOrRemovable),
            makeFile(index: 1, device: "external-b", kind: .externalOrRemovable),
            makeFile(index: 2, device: "internal", kind: .internalDrive)
        ]

        try await run(files: files, scheduler: scheduler, probe: probe)

        #expect(await probe.maximumTotal() == 1)
    }

    @Test("任务队列按设备轮转避免后加入的磁盘饿死")
    func workQueueIsInterleaved() {
        let files = [
            makeFile(index: 0, device: "a", kind: .externalOrRemovable),
            makeFile(index: 1, device: "a", kind: .externalOrRemovable),
            makeFile(index: 2, device: "a", kind: .externalOrRemovable),
            makeFile(index: 3, device: "b", kind: .externalOrRemovable),
            makeFile(index: 4, device: "b", kind: .externalOrRemovable)
        ]

        let ordered = DeviceAwareTaskRunner.interleaved(files)

        #expect(ordered.map(\.storageDevice.identifier) == ["a", "b", "a", "b", "a"])
    }

    private func run(
        files: [ScannedFile],
        scheduler: PhysicalDiskScheduler,
        probe: ConcurrencyProbe
    ) async throws {
        try await DeviceAwareTaskRunner.forEachResult(
            files: files,
            scheduler: scheduler,
            workload: .hashing,
            operation: { file in
                await probe.begin(device: file.storageDevice.identifier)
                try await Task.sleep(nanoseconds: 35_000_000)
                await probe.end(device: file.storageDevice.identifier)
                return file.id
            },
            onResult: { _, _, _ in }
        )
    }

    private func makeFile(
        index: Int,
        device: String,
        kind: StorageDeviceKind,
        medium: StorageMediumType = .unknown
    ) -> ScannedFile {
        ScannedFile(
            url: URL(fileURLWithPath: "/tmp/disk-scheduler/\(device)-\(index).dat"),
            size: 1,
            allocatedSize: 1,
            modificationDate: nil,
            category: .other,
            fileSystemIdentifier: "\(device):\(index)",
            storageDevice: StorageDeviceProfile(
                identifier: device,
                kind: kind,
                displayName: device,
                mediumType: medium
            )
        )
    }
}

private actor ConcurrencyProbe {
    private var activeByDevice: [String: Int] = [:]
    private var maximumByDevice: [String: Int] = [:]
    private var activeTotal = 0
    private var recordedMaximumTotal = 0

    func begin(device: String) {
        activeByDevice[device, default: 0] += 1
        maximumByDevice[device] = max(
            maximumByDevice[device, default: 0],
            activeByDevice[device, default: 0]
        )
        activeTotal += 1
        recordedMaximumTotal = max(recordedMaximumTotal, activeTotal)
    }

    func end(device: String) {
        activeByDevice[device] = max(0, activeByDevice[device, default: 1] - 1)
        activeTotal = max(0, activeTotal - 1)
    }

    func maximum(for device: String) -> Int {
        maximumByDevice[device, default: 0]
    }

    func maximumTotal() -> Int {
        recordedMaximumTotal
    }
}
