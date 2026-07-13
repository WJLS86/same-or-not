import Foundation

public actor ScanControl {
    private var paused = false
    private var cancelled = false
    private var performanceMode: PerformanceMode = .balanced

    public init() {}

    public func pause() {
        paused = true
    }

    public func resume() {
        paused = false
    }

    public func cancel() {
        cancelled = true
        paused = false
    }

    public func reset() {
        paused = false
        cancelled = false
    }

    public func configure(performanceMode: PerformanceMode) {
        self.performanceMode = performanceMode
    }

    public func checkpoint() async throws {
        try Task.checkCancellation()

        while paused {
            if cancelled { throw CancellationError() }
            try await Task.sleep(nanoseconds: 150_000_000)
            try Task.checkCancellation()
        }

        if cancelled { throw CancellationError() }

        let delay = thermalDelayNanoseconds()
        if delay > 0 {
            try await Task.sleep(nanoseconds: delay)
            try Task.checkCancellation()
        }
    }

    private func thermalDelayNanoseconds() -> UInt64 {
        let base = performanceMode.baseDelayNanoseconds
        switch ProcessInfo.processInfo.thermalState {
        case .nominal:
            return base
        case .fair:
            return max(base, performanceMode == .energySaver ? 12_000_000 : 2_000_000)
        case .serious:
            return max(base, performanceMode == .maximum ? 15_000_000 : 50_000_000)
        case .critical:
            return max(base, 250_000_000)
        @unknown default:
            return max(base, 5_000_000)
        }
    }
}
