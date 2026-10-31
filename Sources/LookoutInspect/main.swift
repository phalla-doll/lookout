import Foundation
import LookoutCore
import CProcess
import Darwin

@main struct Inspect {
    static func main() async {
        let args = CommandLine.arguments
        let duration: Double = args.firstIndex(of: "--benchmark").flatMap { i in args.indices.contains(i + 1) ? Double(args[i + 1]) : nil } ?? 0
        let interval: Double = args.firstIndex(of: "--interval").flatMap { i in args.indices.contains(i + 1) ? Double(args[i + 1]) : nil } ?? 15
        let provider = SystemCollector(), start = ProcessInfo.processInfo.systemUptime, cpuStart = lo_cpu_seconds(1)
        var durations: [Double] = [], latest: Snapshot?, peakMemory: UInt64 = 0
        do {
            repeat {
                let snapshot = try await provider.scan()
                latest = snapshot; durations.append(snapshot.scanDuration)
                var info = lo_process_info()
                if lo_read_process(getpid(), &info) != 0 { peakMemory = max(peakMemory, info.resident_bytes) }
                if ProcessInfo.processInfo.systemUptime - start >= duration { break }
                try await Task.sleep(for: .seconds(max(0.1, interval)))
            } while true
            let elapsed = ProcessInfo.processInfo.systemUptime - start
            let output: [String: Any] = [
                "effectiveUID": geteuid(), "os": ProcessInfo.processInfo.operatingSystemVersionString,
                "elapsedSeconds": elapsed, "samples": durations.count,
                "firstSnapshotSeconds": durations.first ?? 0, "meanScanSeconds": durations.reduce(0, +) / Double(durations.count),
                "maxScanSeconds": durations.max() ?? 0,
                "collectorCPUPercentOfOneCore": (lo_cpu_seconds(1) - cpuStart) / elapsed * 100,
                "sampledPeakResidentMB": Double(peakMemory) / 1_048_576,
                "visibleProcesses": latest?.processCount ?? 0, "visibleSockets": latest?.socketCount ?? 0,
                "projectGroups": Set(latest?.activities.compactMap { $0.association.path } ?? []).count,
                "verifiedIdentities": latest?.activities.filter { $0.identity.isVerified }.count ?? 0,
                "accessibleWorkingDirectories": latest?.activities.filter { $0.workingDirectory != nil }.count ?? 0,
                "redactedCommandsAvailable": latest?.activities.filter { $0.command != nil }.count ?? 0
            ]
            var report = output
            if let discovery = latest?.agentBrowserDiscovery {
                report["agentBrowserVerifiedDaemons"] = discovery.verifiedDaemons
                report["agentBrowserRejectedRecords"] = discovery.rejectedRecords
                report["agentBrowserUnavailableDirectories"] = discovery.unavailableDirectories
                report["agentBrowserDiscoveryLimited"] = discovery.isLimited
            }
            let json = try JSONSerialization.data(withJSONObject: report, options: [.prettyPrinted, .sortedKeys])
            print(String(decoding: json, as: UTF8.self))
        } catch { print("Collection unavailable: \(error.localizedDescription)"); exit(1) }
    }
}
