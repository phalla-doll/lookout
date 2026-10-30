import AppKit
import SwiftUI
import Testing
import CProcess
@testable import Lookout
@testable import LookoutCore

/// Opt in through scripts/endurance-check.py. The normal suite never waits for this run.
@MainActor struct NativeEnduranceTests {
    @Test(.enabled(if: ProcessInfo.processInfo.environment["LOOKOUT_ENDURANCE_SECONDS"] != nil))
    func nativeHostsRemainBoundedUnderProcessChurn() async throws {
        let environment = ProcessInfo.processInfo.environment
        let duration = min(3_600, max(60, Double(environment["LOOKOUT_ENDURANCE_SECONDS"] ?? "1800") ?? 1800))
        let report = try #require(environment["LOOKOUT_ENDURANCE_REPORT"])
        let fixtureRoot = try #require(environment["LOOKOUT_ENDURANCE_FIXTURES"])
        _ = NSApplication.shared
        let provider = SystemCollector()
        let model = AppModel(provider: provider)
        // Match the app's two retained native hosts without moving or focusing the user's windows.
        // Visibility transitions below are simulated; actual occlusion is verified separately.
        let windows = (0..<2).map { _ in
            let window = NSWindow(contentRect: NSRect(x: -10_000, y: -10_000, width: 460, height: 640),
                                  styleMask: [.borderless], backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            window.contentView = NSHostingView(rootView: PopoverView(model: model))
            window.orderFront(nil)
            return window
        }
        defer {
            model.stopMonitoring()
            for window in windows { window.orderOut(nil); window.close() }
        }
        FileManager.default.createFile(atPath: report, contents: nil)
        let output = try FileHandle(forWritingTo: URL(fileURLWithPath: report))
        defer { try? output.close() }
        func write(_ record: [String: Any]) throws {
            var data = try JSONSerialization.data(withJSONObject: record, options: [.sortedKeys])
            data.append(10)
            try output.write(contentsOf: data)
        }
        let started = ProcessInfo.processInfo.systemUptime
        let cpuStarted = lo_cpu_seconds(1)
        var lastSnapshot: Date?
        var scans = 0, foregroundScans = 0, backgroundScans = 0, fixtureObservations = 0, failedSamples = 0
        var phase = -1, nextReport = 0.0
        var samples: [(elapsed: Double, memory: Double, descriptors: Int)] = []
        model.setInterfaceVisible(true)
        model.refresh()
        while ProcessInfo.processInfo.systemUptime - started < duration {
            let elapsed = ProcessInfo.processInfo.systemUptime - started
            let currentPhase = Int(elapsed / 60)
            if currentPhase != phase {
                phase = currentPhase
                model.setInterfaceVisible(phase.isMultiple(of: 2))
                model.query = ""
                model.filter = phase.isMultiple(of: 4) ? .all : .projects
            }
            if let snapshot = model.snapshot, snapshot.capturedAt != lastSnapshot {
                lastSnapshot = snapshot.capturedAt
                scans += 1
                if model.isInterfaceVisible {
                    foregroundScans += 1
                    model.expanded.formUnion(model.groups.map(\.id))
                    for window in windows { window.contentView?.layoutSubtreeIfNeeded(); window.displayIfNeeded() }
                } else { backgroundScans += 1 }
                let fixtures = snapshot.activities.filter { $0.workingDirectory?.hasPrefix(fixtureRoot + "/") == true }
                fixtureObservations += fixtures.count
                for fixture in fixtures {
                    #expect(fixture.isRelevant)
                    #expect(fixture.command?.contains("LOOKOUT_ENDURANCE_SENTINEL") == false)
                }
                if model.isInterfaceVisible { model.selected = phase.isMultiple(of: 4) ? nil : fixtures.first }
                #expect(await provider.retainedFirstSeenCount == snapshot.processCount)
                #expect(model.expanded.count <= Set(snapshot.activities.map { $0.association.groupID }).count)
            }
            if elapsed >= nextReport {
                var usage = lo_process_info()
                #expect(lo_read_process(getpid(), &usage) != 0)
                let memory = Double(usage.resident_bytes) / 1_048_576
                let descriptors = try FileManager.default.contentsOfDirectory(atPath: "/dev/fd").count
                samples.append((elapsed, memory, descriptors))
                if model.scanError != nil { failedSamples += 1 }
                try write(["type": "sample", "pid": getpid(), "elapsedSeconds": elapsed,
                           "residentMiB": memory, "openDescriptors": descriptors, "completedScans": scans,
                           "foreground": model.isInterfaceVisible, "expandedProjects": model.expanded.count,
                           "visibleProcesses": model.snapshot?.processCount ?? 0,
                           "fixtureObservations": fixtureObservations, "failedSamples": failedSamples,
                           "cpuPercentOfOneCoreIncludingHelpers": (lo_cpu_seconds(1) - cpuStarted) / max(1, elapsed) * 100])
                nextReport = elapsed + 10
            }
            try await Task.sleep(for: .milliseconds(250))
        }
        model.stopMonitoring()
        for _ in 0..<40 where model.isScanning { try await Task.sleep(for: .milliseconds(250)) }
        #expect(!model.isScanning)
        let warm = samples.filter { $0.elapsed >= min(120, duration / 4) }
        func mean(_ values: [Double]) -> Double { values.reduce(0, +) / Double(max(1, values.count)) }
        let residentGrowth = mean(warm.suffix(6).map(\.memory)) - mean(warm.prefix(6).map(\.memory))
        let descriptorGrowth = (warm.suffix(6).map(\.descriptors).max() ?? 0) - (warm.prefix(6).map(\.descriptors).max() ?? 0)
        let elapsed = ProcessInfo.processInfo.systemUptime - started
        try write(["type": "summary", "elapsedSeconds": elapsed, "completedScans": scans,
                   "foregroundScans": foregroundScans, "backgroundScans": backgroundScans,
                   "fixtureObservations": fixtureObservations, "failedSamples": failedSamples,
                   "nativeHosts": windows.count, "simulatedVisibility": true,
                   "residentGrowthAfterWarmupMiB": residentGrowth, "descriptorGrowthAfterWarmup": descriptorGrowth,
                   "peakSampledResidentMiB": samples.map(\.memory).max() ?? 0,
                   "cpuPercentOfOneCoreIncludingHelpers": (lo_cpu_seconds(1) - cpuStarted) / elapsed * 100])
        #expect(scans >= Int(duration / 35))
        #expect(foregroundScans > 0)
        if duration > 65 { #expect(backgroundScans > 0) }
        #expect(fixtureObservations > 0)
        #expect(failedSamples == 0)
        // Generous tripwires catch sustained retention, not normal native framework cache warming.
        #expect(residentGrowth < 64)
        #expect(descriptorGrowth <= 8)
    }
}
