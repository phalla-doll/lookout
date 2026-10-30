import SwiftUI

/// A compact navigation capsule, with Liquid Glass reserved for the selected tab.
struct ActivityFilterBar: View {
    @Binding var selection: ActivityFilter
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.layoutDirection) private var layoutDirection
    @FocusState private var focusedFilter: ActivityFilter?
    @Namespace private var selectionAnimation

    var body: some View {
        HStack(spacing: 0) {
            ForEach(ActivityFilter.allCases) { filter in
                Button { selection = filter } label: {
                    Text(filter.rawValue)
                        .font(.system(size: 13, weight: selection == filter ? .semibold : .medium, design: .rounded))
                        .foregroundStyle(selection == filter ? .primary : .secondary)
                        .lineLimit(1)
                        .frame(maxWidth: .infinity, minHeight: 32)
                        .background {
                            if selection == filter {
                                selectionCapsule
                                    .matchedGeometryEffect(id: "selection", in: selectionAnimation)
                            }
                        }
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .focusable()
                .focused($focusedFilter, equals: filter)
                .focusEffectDisabled()
                .keyboardShortcut(shortcut(for: filter), modifiers: .command)
                .accessibilityAddTraits(selection == filter ? .isSelected : [])
                .help(help(for: filter))
            }
        }
        .padding(4)
        .background {
            Capsule()
                .fill(reduceTransparency ? AnyShapeStyle(Color(nsColor: .underPageBackgroundColor)) : AnyShapeStyle(.quaternary.opacity(0.45)))
                .overlay {
                    Capsule().strokeBorder(.primary.opacity(contrast == .increased ? 0.3 : 0.06), lineWidth: 1)
                }
                .allowsHitTesting(false)
        }
        .animation(reduceMotion ? nil : .smooth(duration: 0.22), value: selection)
        .onMoveCommand { direction in
            guard let focusedFilter,
                  let index = ActivityFilter.allCases.firstIndex(of: focusedFilter),
                  direction == .left || direction == .right else { return }
            let forward = (direction == .right) == (layoutDirection == .leftToRight)
            let nextIndex = index + (forward ? 1 : -1)
            guard ActivityFilter.allCases.indices.contains(nextIndex) else { return }
            let next = ActivityFilter.allCases[nextIndex]
            selection = next
            self.focusedFilter = next
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Activity filter")
    }

    @ViewBuilder private var selectionCapsule: some View {
        if #available(macOS 26.0, *), !opaqueSelection {
            Capsule().fill(.clear)
                .glassEffect(.regular.interactive(), in: Capsule())
                .allowsHitTesting(false).accessibilityHidden(true)
        } else {
            Capsule().fill(Color(nsColor: .controlBackgroundColor))
                .overlay { Capsule().strokeBorder(.primary.opacity(contrast == .increased ? 0.5 : 0.12), lineWidth: 1) }
                .shadow(color: .black.opacity(0.1), radius: 2, y: 1)
                .allowsHitTesting(false).accessibilityHidden(true)
        }
    }

    private var opaqueSelection: Bool {
        #if DEBUG
        // Exercise the fallback without changing the user's system accessibility settings.
        if CommandLine.arguments.contains("--opaque-controls") { return true }
        #endif
        return reduceTransparency || contrast == .increased
    }

    private func help(for filter: ActivityFilter) -> String {
        switch filter {
        case .projects: "Development activity grouped by project (⌘1)"
        case .automation: "Browser automation activity (⌘2)"
        case .all: "All visible processes grouped by project (⌘3)"
        }
    }

    private func shortcut(for filter: ActivityFilter) -> KeyEquivalent {
        switch filter {
        case .projects: "1"
        case .automation: "2"
        case .all: "3"
        }
    }
}
