import Testing
import Darwin
import CProcess

struct ProcessIdentityTests {
    @Test func lightweightIdentityMatchesFullInspection() {
        var full = lo_process_info(), identity = lo_process_identity()
        #expect(lo_read_process(getpid(), &full) != 0)
        #expect(lo_read_identity(getpid(), &identity) != 0)
        #expect(identity.pid == full.pid)
        #expect(identity.start_seconds == full.start_seconds)
        #expect(identity.start_microseconds == full.start_microseconds)
        #expect(lo_read_identity(-1, &identity) == 0)
    }
}
