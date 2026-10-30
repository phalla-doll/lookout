import Foundation
import Testing
@testable import LookoutCore

private final class LocatorClock: @unchecked Sendable {
    private let lock = NSLock()
    private var value = 0.0
    func read() -> Double { lock.withLock { value } }
    func set(_ time: Double) { lock.withLock { value = time } }
}

struct ProjectCacheTests {
    @Test func projectCacheExpiresPositiveAndNegativeEntriesWithoutSlidingExpiry() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let cwd = root.appendingPathComponent("project/child")
        try FileManager.default.createDirectory(at: cwd, withIntermediateDirectories: true)
        let marker = root.appendingPathComponent("project/.git")
        let clock = LocatorClock()
        var locator = ProjectLocator(lifetime: 30, uptime: { clock.read() })
        #expect(locator.project(containing: cwd.path) == nil)
        try Data().write(to: marker)
        clock.set(29)
        #expect(locator.project(containing: cwd.path) == nil)
        clock.set(30)
        let canonical = root.appendingPathComponent("project").resolvingSymlinksInPath().path
        #expect(locator.project(containing: cwd.path) == canonical)
        try FileManager.default.removeItem(at: marker)
        clock.set(59)
        #expect(locator.project(containing: cwd.path) == canonical)
        clock.set(60)
        #expect(locator.project(containing: cwd.path) == nil)
    }

    @Test func projectCacheRemainsBoundedAndExpiredEntriesAreRecomputed() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let clock = LocatorClock()
        var locator = ProjectLocator(lifetime: 30, capacity: 2, uptime: { clock.read() })
        for index in 0..<5 {
            let cwd = root.appendingPathComponent("project-\(index)")
            try FileManager.default.createDirectory(at: cwd, withIntermediateDirectories: true)
            #expect(locator.project(containing: cwd.path) == nil)
            #expect(locator.cachedDirectoryCount <= 2)
        }
        clock.set(31)
        let cwd = root.appendingPathComponent("new-project")
        try FileManager.default.createDirectory(at: cwd, withIntermediateDirectories: true)
        try Data().write(to: cwd.appendingPathComponent("Package.swift"))
        #expect(locator.project(containing: cwd.path) == cwd.resolvingSymlinksInPath().path)
        #expect(locator.cachedDirectoryCount == 1)
    }
}
