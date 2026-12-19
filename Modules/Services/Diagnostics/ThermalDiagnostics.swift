import Foundation
import SwiftUI
import UIKit

/// Low-frequency thermal / footprint sampler for locating heat sources.
///
/// This app already records main-thread stalls (`MainThreadMonitor`), spans
/// (`SourcePerfTrace`) and per-module logs. This adds the missing piece: a
/// periodic snapshot of the device thermal state, process memory footprint and
/// the active main-thread activity stack, so a heat episode can be read back
/// from 設定 → 診斷與回報 and tied to what was running at the time.
///
/// Sampling only runs in the foreground; entering the background stops the
/// timer so the sampler itself never contributes heat.
@MainActor
final class ThermalDiagnostics {
    static let shared = ThermalDiagnostics()

    /// Snapshot interval. 30 s keeps the overhead negligible while still giving
    /// enough samples to see a heat trend during a reading session.
    private let interval: TimeInterval = 30
    private var timer: Timer?
    private var phase: String = "launch"
    private var foregroundSince: Date?

    private init() {}

    func notePhase(_ phase: ScenePhase) {
        self.phase = String(describing: phase)
        switch phase {
        case .active:
            foregroundSince = Date()
            startTimer()
        case .background, .inactive:
            stopTimer()
            if let since = foregroundSince {
                let secs = Int(Date().timeIntervalSince(since))
                DiagnosticLog.shared.record(
                    severity: .info,
                    category: .general,
                    message: "[thermal] leave foreground",
                    detail: "phase=\(self.phase) foreground=\(secs)s"
                )
                foregroundSince = nil
            }
        @unknown default:
            stopTimer()
        }
    }

    private func startTimer() {
        guard timer == nil else { return }
        let t = Timer.scheduledTimer(withTimeInterval: interval, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.sample()
            }
        }
        // Tolerance lets the timer coalesce with other wakeups instead of firing
        // on the exact tick — a small saving on battery.
        t.tolerance = 5
        timer = t
    }

    private func stopTimer() {
        timer?.invalidate()
        timer = nil
    }

    private func sample() {
        let thermal = ProcessInfo.processInfo.thermalState
        let thermalName: String
        switch thermal {
        case .nominal: thermalName = "nominal"
        case .fair: thermalName = "fair"
        case .serious: thermalName = "serious"
        case .critical: thermalName = "critical"
        @unknown default: thermalName = "unknown"
        }

        let bytes = MemoryFootprint.current()
        let mb = bytes > 0 ? Double(bytes) / 1024.0 / 1024.0 : -1

        // Innermost-last main-thread spans, so the log names what the thread was
        // doing when the heat was captured.
        let stack = MainThreadActivity.snapshot().joined(separator: " → ")

        var detail = String(format: "thermal=%@ mem=%.1fMB phase=%@", thermalName, mb, phase)
        if !stack.isEmpty {
            detail += " active=\(stack)"
        }

        DiagnosticLog.shared.record(
            severity: .info,
            category: .general,
            message: "[thermal] snapshot",
            detail: detail
        )
    }
}
