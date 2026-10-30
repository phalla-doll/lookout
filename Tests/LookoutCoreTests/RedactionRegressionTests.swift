import Foundation
import Testing
@testable import LookoutCore

struct RedactionRegressionTests {
    @Test func redactionPreservesWrapperAndSuffixRules() {
        #expect(CommandRedactor.redact(["/usr/bin/env", "X=1", "/usr/bin/CURL/", "-u", "SENTINEL"])?.contains("SENTINEL") == false)
        #expect(CommandRedactor.redact(["env", "X=1", "/usr/bin/python3.12", "--eval", "SENTINEL"]) == nil)
        #expect(CommandRedactor.redact(["env", "/bin/zsh", "-lc", "SENTINEL"]) == nil)
        // An eval-like token preceding a tool is not an argument to that tool.
        #expect(CommandRedactor.redact(["--eval", "node", "worker.js"]) != nil)
        #expect(CommandRedactor.redact(["-c", "sh", "script.sh"]) != nil)
        let tools = Array(repeating: "node", count: 16_000)
        #expect(CommandRedactor.redact(tools) != nil)
        #expect(CommandRedactor.redact(tools + ["--eval", "SENTINEL"]) == nil)
    }
}
