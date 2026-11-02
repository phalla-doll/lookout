import Foundation
import CProcess
import Darwin

public enum StopFailure: Error, LocalizedError, Sendable, Equatable {
    case unverifiedIdentity, ownershipUnavailable, protectedProcess, unsupportedProcess
    case identityChanged, inspectionUnavailable, reviewExpired, reviewLimit, busy, forceUnavailable, signalFailed, cancelled

    public var errorDescription: String? {
        switch self {
        case .unverifiedIdentity: "This process cannot be safely identified."
        case .ownershipUnavailable: "Only processes verified as owned by you can be stopped."
        case .protectedProcess: "This process is protected from Lookout stop actions."
        case .unsupportedProcess: "Targeted shutdown is not verified for this activity yet."
        case .identityChanged: "The process changed. Review its current activity before trying again."
        case .inspectionUnavailable: "Process inspection is unavailable. No further action was taken."
        case .reviewExpired: "This review expired. Review the activity again."
        case .reviewLimit: "The limit of 256 active process reviews was reached. This target is excluded."
        case .busy: "This activity already has a stop review or request in progress."
        case .forceUnavailable: "Force Quit requires an ordinary stop that confirmed this same process is still running."
        case .signalFailed: "macOS could not deliver the stop request."
        case .cancelled: "The stop request was cancelled before it was sent."
        }
    }
}

/// One process only. This review never authorizes helpers, descendants, sessions, or replacements.
public struct StopReview: Identifiable, Sendable, Equatable {
    public let id: UUID
    public let identity: ProcessIdentity
    public let executable: String
    public let ownerID: UInt32
    public let createdAt: Date
    public var name: String { (executable as NSString).lastPathComponent }
}

public enum StopOutcome: Sendable, Equatable {
    case stopped, stillRunning, identityChanged, outcomeUnavailable
    case failed(StopFailure)
}

enum StopObservation { case running, exited, changed, unavailable }
enum StopSignal { case terminate, force }

// Targets never escape their owning actor. Implementations must bind signals to
// the reviewed exec generation, not just recheck a PID before calling kill().
protocol PreparedStopTarget: AnyObject {
    var executable: String { get }
    func observe() -> StopObservation
    func send(_ signal: StopSignal) throws
}

protocol ProcessStopBackend: Sendable {
    func prepare(_ activity: Activity) throws -> any PreparedStopTarget
}

struct NativeProcessStopBackend: ProcessStopBackend {
    func prepare(_ activity: Activity) throws -> any PreparedStopTarget {
        guard let start = activity.identity.startMicroseconds, let uid = activity.ownerID,
              let executable = activity.executable else { throw StopFailure.unverifiedIdentity }
        var handle: OpaquePointer?
        let result = executable.withCString {
            lo_stop_prepare(activity.identity.pid, start, activity.identity.boot, uid, $0, &handle)
        }
        guard result == 0, let handle else { throw NativeStopTarget.failure(result) }
        return NativeStopTarget(handle: handle)
    }
}

private final class NativeStopTarget: PreparedStopTarget {
    let handle: OpaquePointer
    let executable: String
    init(handle: OpaquePointer) {
        self.handle = handle
        executable = String(cString: lo_stop_executable(handle))
    }
    func observe() -> StopObservation {
        switch lo_stop_observe(handle) {
        case 0: .running
        case 1: .exited
        case 2: .changed
        default: .unavailable
        }
    }
    func send(_ signal: StopSignal) throws {
        let result = lo_stop_send(handle, signal == .force ? 1 : 0)
        guard result == 0 else { throw Self.failure(result) }
    }
    static func failure(_ code: Int32) -> StopFailure {
        switch code {
        case EACCES, EPERM: .protectedProcess
        case ESTALE, ESRCH: .identityChanged
        case ENOTSUP: .inspectionUnavailable
        case EINVAL: .unverifiedIdentity
        default: .signalFailed
        }
    }
    deinit { lo_stop_release(handle) }
}

/// Shared by both UI hosts. Preparing/dismissing a review never signals a process.
/// This controller has no automatic escalation, name matching, or bulk stop path.
public actor ProcessStopController {
    private enum Phase { case reviewed, pending, awaitingForce }
    private final class Entry {
        let review: StopReview
        let target: any PreparedStopTarget
        let expires: ContinuousClock.Instant
        var phase = Phase.reviewed
        init(review: StopReview, target: any PreparedStopTarget, expires: ContinuousClock.Instant) {
            self.review = review; self.target = target; self.expires = expires
        }
    }
    private let backend: any ProcessStopBackend
    private let waitDuration: Duration
    private let pollInterval: Duration
    private let reviewLifetime: Duration
    private var entries: [UUID: Entry] = [:]

    public init() {
        backend = NativeProcessStopBackend()
        waitDuration = .seconds(3); pollInterval = .milliseconds(100); reviewLifetime = .seconds(60)
    }

    init(backend: any ProcessStopBackend, waitDuration: Duration = .milliseconds(50),
         pollInterval: Duration = .milliseconds(5), reviewLifetime: Duration = .seconds(60)) {
        self.backend = backend; self.waitDuration = waitDuration
        self.pollInterval = pollInterval; self.reviewLifetime = reviewLifetime
    }

    public func prepare(_ activity: Activity) throws -> StopReview {
        try validateActivity(activity)
        let now = ContinuousClock.now
        entries = entries.filter { $0.value.phase == .pending || $0.value.expires > now }
        guard entries.count < 256 else { throw StopFailure.reviewLimit }
        guard !entries.values.contains(where: { $0.review.identity == activity.identity }) else {
            throw StopFailure.busy
        }
        let target = try prepareTarget(activity)
        guard let uid = activity.ownerID else { throw StopFailure.ownershipUnavailable }
        let review = StopReview(id: UUID(), identity: activity.identity, executable: target.executable,
                                ownerID: uid, createdAt: Date())
        entries[review.id] = Entry(review: review, target: target, expires: now.advanced(by: reviewLifetime))
        return review
    }

    /// An ephemeral check for a disabled-control reason; it never retains a review or signals.
    public func unavailabilityReason(for activity: Activity) -> StopFailure? {
        do {
            try validateActivity(activity)
            _ = try prepareTarget(activity)
            return nil
        } catch { return (error as? StopFailure) ?? .inspectionUnavailable }
    }

    private func validateActivity(_ activity: Activity) throws {
        guard activity.identity.pid > 1, activity.identity.isVerified,
              let start = activity.identity.startMicroseconds, start > 0 else { throw StopFailure.unverifiedIdentity }
        guard let uid = activity.ownerID, uid == getuid(), uid != 0, geteuid() == getuid() else {
            throw StopFailure.ownershipUnavailable
        }
        guard let executable = activity.executable, executable.hasPrefix("/"), !executable.utf8.contains(0) else {
            throw StopFailure.unverifiedIdentity
        }
        guard activity.kind != .browser && activity.kind != .database else { throw StopFailure.unsupportedProcess }
    }

    private func prepareTarget(_ activity: Activity) throws -> any PreparedStopTarget {
        do { return try backend.prepare(activity) }
        catch { throw (error as? StopFailure) ?? .inspectionUnavailable }
    }

    public func discard(_ review: StopReview) {
        guard let entry = entries[review.id], entry.review == review, entry.phase != .pending else { return }
        entries.removeValue(forKey: review.id)
    }

    public func requestStop(_ review: StopReview) async throws -> StopOutcome {
        try await request(review, force: false)
    }

    public func requestForceQuit(_ review: StopReview) async throws -> StopOutcome {
        try await request(review, force: true)
    }

    private func request(_ review: StopReview, force: Bool) async throws -> StopOutcome {
        guard let entry = entries[review.id], entry.review == review else { throw StopFailure.reviewExpired }
        guard entry.phase != .pending else { throw StopFailure.busy }
        guard entry.expires > .now else {
            entries.removeValue(forKey: review.id)
            throw StopFailure.reviewExpired
        }
        if force {
            guard entry.phase == .awaitingForce else { throw StopFailure.forceUnavailable }
        } else {
            guard entry.phase == .reviewed else { throw StopFailure.busy }
        }
        if Task.isCancelled {
            entries.removeValue(forKey: review.id)
            throw StopFailure.cancelled
        }
        entry.phase = .pending
        // A changed, exited, or uninspectable target never reaches signalling.
        switch entry.target.observe() {
        case .running: break
        case .exited: entries.removeValue(forKey: review.id); return .stopped
        case .changed: entries.removeValue(forKey: review.id); return .identityChanged
        case .unavailable: entries.removeValue(forKey: review.id); return .outcomeUnavailable
        }
        do { try entry.target.send(force ? .force : .terminate) }
        catch {
            entries.removeValue(forKey: review.id)
            switch entry.target.observe() {
            case .exited: return .stopped
            case .changed: return .identityChanged
            case .unavailable: return .outcomeUnavailable
            case .running: return .failed((error as? StopFailure) ?? .signalFailed)
            }
        }
        let result = await observeOutcome(entry.target)
        if !force && result == .stillRunning { entry.phase = .awaitingForce }
        else { entries.removeValue(forKey: review.id) }
        return result
    }

    private func observeOutcome(_ target: any PreparedStopTarget) async -> StopOutcome {
        let deadline = ContinuousClock.now.advanced(by: waitDuration)
        while true {
            switch target.observe() {
            case .exited: return .stopped
            case .changed: return .identityChanged
            case .unavailable: return .outcomeUnavailable
            case .running: break
            }
            // Once a request is sent, cancellation cannot undo it and must not
            // grant Force Quit or silently report success.
            if Task.isCancelled { return .outcomeUnavailable }
            if ContinuousClock.now >= deadline { return .stillRunning }
            try? await Task.sleep(for: pollInterval)
        }
    }
}
