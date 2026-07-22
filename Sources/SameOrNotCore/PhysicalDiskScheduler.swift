import Foundation

enum PhysicalDiskWorkload: Sendable {
    case hashing
    case media
    case archive
}

enum StorageThermalLevel: Sendable {
    case nominal
    case fair
    case serious
    case critical
}

actor PhysicalDiskScheduler {
    typealias ThermalStateProvider = @Sendable () -> StorageThermalLevel

    private let performanceMode: PerformanceMode
    private let storageMediumOverrides: [String: StorageMediumType]
    private let thermalStateProvider: ThermalStateProvider
    private var activeByDevice: [String: Int] = [:]
    private var activeTotal = 0

    init(
        performanceMode: PerformanceMode,
        storageMediumOverrides: [String: StorageMediumType] = [:],
        thermalStateProvider: @escaping ThermalStateProvider = {
            switch ProcessInfo.processInfo.thermalState {
            case .nominal: return .nominal
            case .fair: return .fair
            case .serious: return .serious
            case .critical: return .critical
            @unknown default: return .fair
            }
        }
    ) {
        self.performanceMode = performanceMode
        self.storageMediumOverrides = storageMediumOverrides
        self.thermalStateProvider = thermalStateProvider
    }

    func maximumInFlight(for workload: PhysicalDiskWorkload) -> Int {
        globalLimit(for: workload, thermalLevel: thermalStateProvider())
    }

    func perform<Value: Sendable>(
        on device: StorageDeviceProfile,
        workload: PhysicalDiskWorkload,
        operation: @escaping @Sendable () async throws -> Value
    ) async throws -> Value {
        try await acquire(device: device, workload: workload)
        defer { release(device: device) }
        return try await operation()
    }

    private func acquire(
        device: StorageDeviceProfile,
        workload: PhysicalDiskWorkload
    ) async throws {
        while true {
            try Task.checkCancellation()
            let thermalLevel = thermalStateProvider()
            let deviceLimit = deviceLimit(
                for: device,
                workload: workload,
                thermalLevel: thermalLevel
            )
            let globalLimit = globalLimit(for: workload, thermalLevel: thermalLevel)
            if activeByDevice[device.identifier, default: 0] < deviceLimit,
               activeTotal < globalLimit {
                activeByDevice[device.identifier, default: 0] += 1
                activeTotal += 1
                return
            }
            try await Task.sleep(nanoseconds: 8_000_000)
        }
    }

    private func release(device: StorageDeviceProfile) {
        activeByDevice[device.identifier] = max(0, activeByDevice[device.identifier, default: 1] - 1)
        if activeByDevice[device.identifier] == 0 {
            activeByDevice.removeValue(forKey: device.identifier)
        }
        activeTotal = max(0, activeTotal - 1)
    }

    private func deviceLimit(
        for device: StorageDeviceProfile,
        workload: PhysicalDiskWorkload,
        thermalLevel: StorageThermalLevel
    ) -> Int {
        guard thermalLevel != .serious, thermalLevel != .critical else { return 1 }
        guard device.kind != .network else { return 1 }
        let medium = storageMediumOverrides[device.identifier] ?? device.mediumType
        guard medium == .solidState else { return 1 }

        let base: Int
        switch (performanceMode, workload) {
        case (.energySaver, _): base = 1
        case (.balanced, .hashing): base = 2
        case (.balanced, .media): base = 2
        case (.balanced, .archive): base = 1
        case (.maximum, .hashing):
            base = device.kind == .internalDrive ? 3 : 2
        case (.maximum, .media): base = 2
        case (.maximum, .archive): base = 1
        }
        return thermalLevel == .fair ? min(base, 2) : base
    }

    private func globalLimit(
        for workload: PhysicalDiskWorkload,
        thermalLevel: StorageThermalLevel
    ) -> Int {
        guard thermalLevel != .serious, thermalLevel != .critical else { return 1 }
        let base: Int
        switch (performanceMode, workload) {
        case (.energySaver, _): base = 1
        case (.balanced, .hashing): base = 3
        case (.balanced, .media), (.balanced, .archive): base = 2
        case (.maximum, .hashing): base = 6
        case (.maximum, .media), (.maximum, .archive): base = 3
        }
        return thermalLevel == .fair ? min(base, 2) : base
    }
}

enum DeviceAwareTaskRunner {
    static func forEachResult<Value: Sendable>(
        files: [ScannedFile],
        scheduler: PhysicalDiskScheduler,
        workload: PhysicalDiskWorkload,
        schedulesOperation: Bool = true,
        operation: @escaping @Sendable (ScannedFile) async throws -> Value,
        onResult: (ScannedFile, Value, Int) async throws -> Void
    ) async throws {
        guard !files.isEmpty else { return }
        let workItems = interleaved(files)
        let maximumInFlight = min(
            workItems.count,
            await scheduler.maximumInFlight(for: workload)
        )

        try await withThrowingTaskGroup(of: (ScannedFile, Value).self) { group in
            var nextIndex = 0
            var completed = 0

            func addTask(for file: ScannedFile) {
                group.addTask {
                    let value: Value
                    if schedulesOperation {
                        value = try await scheduler.perform(
                            on: file.storageDevice,
                            workload: workload
                        ) {
                            try await operation(file)
                        }
                    } else {
                        value = try await operation(file)
                    }
                    return (file, value)
                }
            }

            while nextIndex < maximumInFlight {
                addTask(for: workItems[nextIndex])
                nextIndex += 1
            }

            while let (file, value) = try await group.next() {
                completed += 1
                try await onResult(file, value, completed)
                if nextIndex < workItems.count {
                    addTask(for: workItems[nextIndex])
                    nextIndex += 1
                }
            }
        }
    }

    static func interleaved(_ files: [ScannedFile]) -> [ScannedFile] {
        var deviceOrder: [String] = []
        var groups: [String: [ScannedFile]] = [:]
        for file in files {
            let identifier = file.storageDevice.identifier
            if groups[identifier] == nil { deviceOrder.append(identifier) }
            groups[identifier, default: []].append(file)
        }

        var offsets = Dictionary(uniqueKeysWithValues: deviceOrder.map { ($0, 0) })
        var result: [ScannedFile] = []
        result.reserveCapacity(files.count)
        while result.count < files.count {
            for identifier in deviceOrder {
                let offset = offsets[identifier, default: 0]
                guard let group = groups[identifier], offset < group.count else { continue }
                result.append(group[offset])
                offsets[identifier] = offset + 1
            }
        }
        return result
    }
}
