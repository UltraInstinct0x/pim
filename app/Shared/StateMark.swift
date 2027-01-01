import SwiftUI

/// Says only what differs from a session at rest and read.
struct StateMark: View {
    let session: SessionRow
    var pins = true

    var body: some View {
        HStack(spacing: 6) {
            if pins, session.isPinned { Image(systemName: "pin.fill").font(.pi(.caption)).foregroundStyle(.secondary).accessibilityLabel("Pinned") }
            state
        }
    }

    @ViewBuilder
    private var state: some View {
        switch session.state {
        case .working: ProgressView().controlSize(.small).accessibilityLabel("Working")
        case .failed: Image(systemName: "exclamationmark.circle.fill").foregroundStyle(.red).accessibilityLabel("Failed")
        case .needsYou: Image(systemName: "questionmark.circle.fill").foregroundStyle(.orange).accessibilityLabel("Needs you")
        case .idle:
            if session.unread { Circle().fill(Pixel.blue).frame(width: 9, height: 9).accessibilityLabel("Unread") }
        }
    }
}
