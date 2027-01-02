import Foundation
import GenuiKit
import Observation

/// One message sent and not in the transcript yet: shown at once as a faint bubble at the end of the chat.
nonisolated struct PendingSend: Identifiable {
    /// The request id: the composer's attempt id, or a block press's action id.
    let id: String
    let text: String
    let files: [Attachment]
    /// How many of the person's inputs the transcript held before it, pending ones counted ahead.
    let after: Int
}

/// A session screen's sends: the composer and a `dsh-ui` block's action both come through here, so the optimistic
/// bubble, request id, agent and failure handling stay in one place.
@MainActor @Observable final class SessionSender {
    /// The messages on their way, oldest first.
    private(set) var pending: [PendingSend] = []
    /// Bumped when a message starts sending: the light tap and the scroll to the newest.
    private(set) var sent = 0
    /// How many of the person's inputs the transcript showed last.
    @ObservationIgnored private var inputs = 0

    /// Takes the transcript's count of the person's own inputs; the pending messages the transcript now holds leave
    /// the list. A message's own place is the inputs before it, so quick presses do not clear each other early.
    func sawInputs(_ count: Int) {
        inputs = count
        pending.removeAll { count > $0.after }
    }

    /// Sends one message through `deliver`. Its faint bubble shows until the transcript carries it; a failure takes
    /// the bubble back and throws.
    func send(
        text: String,
        files: [Attachment] = [],
        requestId: String,
        after: Bool,
        deliver: (_ text: String, _ files: [Attachment], _ requestId: String, _ after: Bool) async throws -> Void
    ) async throws {
        let entry = PendingSend(id: requestId, text: text, files: files, after: inputs + pending.count)
        pending.append(entry)
        sent += 1
        do {
            try await deliver(text, files, requestId, after)
        } catch {
            pending.removeAll { $0.id == requestId }
            throw error
        }
    }

    /// A block's press: the web plugin's `[genui-action] …` message, sent as the person's own, steering into the run
    /// under way (`after: false`), with the press id as the request id so a retry is taken once. No files.
    func act(
        _ action: GenuiAction,
        deliver: (_ text: String, _ files: [Attachment], _ requestId: String, _ after: Bool) async throws -> Void
    ) async -> GenuiActionOutcome {
        do {
            try await send(text: GenuiActText.text(for: action), files: [], requestId: action.id.uuidString, after: false, deliver: deliver)
            return .sent
        } catch {
            return .failed(error.localizedDescription)
        }
    }

    /// The handler a block's controls call: the action's own id is the request id a retry reuses.
    func handler(deliver: @escaping @MainActor @Sendable (_ text: String, _ files: [Attachment], _ requestId: String, _ after: Bool) async throws -> Void) -> GenuiActionHandler {
        { action in
            await self.act(action) { text, files, requestId, after in
                try await deliver(text, files, requestId, after)
            }
        }
    }
}
