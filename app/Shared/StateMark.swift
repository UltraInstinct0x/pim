import SwiftUI

/// Says only what differs from a session at rest and read.
struct StateMark: View {
    let state: SessionRow.State
    let unread: Bool
    var pins = false

    /// A session as the app lists it, pin included.
    init(session: SessionRow, pins: Bool = true) {
        self.state = session.state
        self.unread = session.unread
        self.pins = pins && session.isPinned
    }

    /// A widget's line: its state and whether it is unread, never a pin (the widget draws no pins).
    init(state: SessionRow.State, unread: Bool) {
        self.state = state
        self.unread = unread
        self.pins = false
    }

    var body: some View {
        HStack(spacing: 6) {
            if pins { Image(systemName: "pin.fill").font(.pi(.caption)).foregroundStyle(.secondary).accessibilityLabel("Pinned") }
            mark
        }
    }

    @ViewBuilder
    private var mark: some View {
        switch state {
        case .working: ProgressView().controlSize(.small).accessibilityLabel("Working")
        case .failed: Image(systemName: "exclamationmark.circle.fill").foregroundStyle(.red).accessibilityLabel("Failed")
        case .needsYou: Image(systemName: "questionmark.circle.fill").foregroundStyle(.orange).accessibilityLabel("Needs you")
        case .idle:
            if unread { Circle().fill(Pixel.blue).frame(width: 9, height: 9).accessibilityLabel("Unread") }
        }
    }
}
