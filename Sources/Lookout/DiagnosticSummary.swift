import Foundation
import LookoutCore

/// Deliberately allowlisted aggregates: never serialize activities, paths, commands, or provider errors.
enum DiagnosticSummary {
    static func make(snapshot: Snapshot?, isScanning: Bool, scanError: String?, openInterval: Double, closedInterval: Double) -> String {
        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "development"
        let build = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "development"
        let os = ProcessInfo.processInfo.operatingSystemVersion
        #if arch(arm64)
        let architecture = "Apple silicon"
        #elseif arch(x86_64)
        let architecture = "Intel"
        #else
        let architecture = "Other"
        #endif
        var lines = [
            "Lookout \(version) (\(build)) · targeted-stop testing preview",
            "macOS \(os.majorVersion).\(os.minorVersion).\(os.patchVersion) · \(architecture)",
            "Captured: \(Date().ISO8601Format())",
            "Collection: \(isScanning ? "in progress" : scanError == nil ? "ready" : "last scan failed")",
            String(format: "Polling: %.0f s visible / %.0f s background", openInterval, closedInterval)
        ]
        if let snapshot {
            lines += [
                "Last successful snapshot: \(snapshot.capturedAt.ISO8601Format())",
                String(format: "Scan duration: %.3f s", snapshot.scanDuration),
                "Processes: \(snapshot.processCount); relevant: \(snapshot.activities.filter(\.isRelevant).count)",
                "Verified identities: \(snapshot.activities.filter { $0.identity.isVerified }.count)",
                "Accessible directories: \(snapshot.activities.filter { $0.workingDirectory != nil }.count)",
                "Sockets: \(snapshot.socketCount); collection notices: \(snapshot.warnings.count)"
            ]
            if let discovery = snapshot.agentBrowserDiscovery {
                lines.append("Agent-browser daemons: \(discovery.verifiedDaemons); rejected records: \(discovery.rejectedRecords); unavailable directories: \(discovery.unavailableDirectories); limited: \(discovery.isLimited)")
            }
        } else { lines.append("No successful snapshot yet.") }
        return lines.joined(separator: "\n")
    }
}
