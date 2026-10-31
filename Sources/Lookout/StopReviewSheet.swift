import SwiftUI
import LookoutCore

struct StopReviewSheet: View {
    let review: StopReview
    let force: Bool
    let cancel: () -> Void
    let confirm: () -> Void
    @FocusState private var cancelFocused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Label(force ? "Force quit this process?" : "Stop this process?", systemImage: "exclamationmark.triangle")
                .font(.system(size: 19, weight: .semibold, design: .rounded))
            VStack(alignment: .leading, spacing: 7) {
                Text(review.name).font(.system(size: 14, weight: .semibold, design: .rounded))
                Text(verbatim: "PID \(review.identity.pid) · Owned by you").monospacedDigit()
                Text(review.executable).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                    .foregroundStyle(.secondary)
            }.font(.system(size: 12, design: .rounded))
            Text(force
                 ? "The ordinary stop did not finish. Force Quit ends this process immediately and can lose unsaved work or leave data incomplete."
                 : "This requests termination of this process. Unsaved work and active tasks may be interrupted.")
                .fixedSize(horizontal: false, vertical: true)
            Text("Only this process is selected. Helpers, other project activity, and replacement processes are excluded.")
                .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            HStack {
                Spacer()
                Button("Cancel", action: cancel)
                    .keyboardShortcut(.defaultAction).focused($cancelFocused)
                Button(force ? "Force Quit" : "Stop process", role: .destructive, action: confirm)
            }.padding(.top, 4)
        }
        .font(.system(size: 12, design: .rounded))
        .padding(24).frame(width: 420)
        .onAppear { cancelFocused = true }
        .onExitCommand(perform: cancel)
    }
}
