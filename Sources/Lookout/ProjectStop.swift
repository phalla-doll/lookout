import Foundation
import LookoutCore

struct ProjectStopTarget: Identifiable {
    let activity: Activity
    var review: StopReview?
    var outcome: StopOutcome?
    var exclusion: String?
    var id: ProcessIdentity { activity.id }
    var message: String {
        if let exclusion { return exclusion }
        switch outcome {
        case .stopped: return "Stopped"
        case .stillRunning: return "Still running"
        case .identityChanged: return "Process changed; replacement excluded"
        case .outcomeUnavailable: return "Outcome unavailable"
        case .failed(let reason): return reason.errorDescription ?? "Stop failed"
        case nil: return review == nil ? "Checking…" : "Ready to stop"
        }
    }
}

struct ProjectStopState: Identifiable {
    enum Phase { case preparing, reviewing, pending, result, reviewingForce }
    let id: UUID
    let path: String
    var associationRevision: UInt64 = 0
    var phase: Phase = .preparing
    var targets: [ProjectStopTarget] = []
    var error: String?
    var name: String { URL(fileURLWithPath: path).lastPathComponent }
    var eligible: [ProjectStopTarget] { targets.filter { $0.review != nil && $0.exclusion == nil } }
    var survivors: [ProjectStopTarget] { eligible.filter { $0.outcome == .stillRunning } }
    var busy: Bool { phase == .preparing || phase == .pending }
}
