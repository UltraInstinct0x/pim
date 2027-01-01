import Foundation

nonisolated extension SessionRow {
    /// Whether it waits on the person: an answer not read, a run that failed, a question.
    var waits: Bool { unread || state == .failed || state == .needsYou }

    /// What it needs from the person, in the order lists show it.
    enum Group: String, CaseIterable, Identifiable {
        case needsYou = "Needs you", working = "Working", new = "New answers", earlier = "Earlier"
        var id: Self { self }
    }

    var group: Group {
        switch state {
        case .needsYou, .failed: .needsYou
        case .working: .working
        case .idle: unread ? .new : .earlier
        }
    }
}

/// The same wording for a Home and for the card its widget draws.
nonisolated enum HomeSummary {
    static func text(needed: Int, working: Int) -> String {
        let parts = [needed > 0 ? "\(needed) \(needed == 1 ? "needs" : "need") you" : nil, working > 0 ? "\(working) working" : nil]
        let said = parts.compactMap(\.self)
        return said.isEmpty ? "Nothing needs you" : said.joined(separator: ", ")
    }
}

nonisolated extension Home {
    /// What stands still until the person does something: open questions and failed runs. The app's badge and the
    /// widget's first line both count these.
    var needed: Int { (questions ?? []).count + sessions.count { $0.state == .failed } }

    /// The runs under way now.
    var working: Int { sessions.count { $0.state == .working } }

    /// The whole state in a line: "2 need you, 3 working"; "Nothing needs you" when neither.
    var summary: String { HomeSummary.text(needed: needed, working: working) }

    /// What a small screen (a widget) leads with: what waits on the person, then what works, each as Pi lists them.
    var active: [SessionRow] {
        sessions.filter { $0.group == .needsYou } + sessions.filter { $0.group == .working }
    }

    /// The rows the medium widget draws: what waits on the person, then what works; when neither, the ones touched
    /// last, newest first. At most three.
    var widgetRows: [SessionRow] {
        let active = self.active
        let sessions = sessions.sorted { $0.touchedAt > $1.touchedAt }
        return Array((active.isEmpty ? sessions : active).prefix(3))
    }
}
