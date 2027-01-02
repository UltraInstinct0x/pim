import GenuiWidget
import SwiftUI
import UIKit
import WidgetKit

/// A session widget the person picked in Edit Widget → Source. When the app has rendered a snapshot of the widget's
/// HTML for this source's version/revision at this family's size (the default snapshot mode), the widget shows that
/// PNG full-bleed, so it looks exactly like the HTML widget. Until then — or when the manifest opted out with
/// mode "native" — the resolved Genui block the app last read is drawn with GenuiWidget (the WidgetKit-safe subset
/// from genui-swift: text, cards, stats, images, rings, bars, sparks, backgrounds and per-family views). The extension
/// makes no network requests and holds no sign-in; it reads the App Group catalog and snapshots the app writes.
struct SessionWidget: Widget {
    var body: some WidgetConfiguration {
        AppIntentConfiguration(
            kind: SessionWidgetStore.kind,
            intent: SessionWidgetIntent.self,
            provider: SessionWidgetProvider()
        ) { entry in
            SessionWidgetEntryView(entry: entry)
        }
        .configurationDisplayName("Session widget")
        .description("A widget an agent made in a session, picked by source.")
        .supportedFamilies([.systemSmall, .systemMedium, .systemLarge])
        // Snapshots are the widget's HTML at the family's size: they fill the widget edge to edge, as the HTML does.
        // The Genui fallback adds its own padding then.
        .contentMarginsDisabled()
    }
}

/// What one Session widget draws: the picked source, or why there is nothing yet.
nonisolated struct SessionWidgetEntry: TimelineEntry {
    enum Status: Equatable, Sendable {
        case source(WidgetSource)
        case noSources
        case missingSource
        case sample
    }

    let date: Date
    let status: Status
}

/// Reads the app's App Group catalog. The app reloads this kind's timelines whenever a source's resolved spec changed,
/// so one entry stands until then; the header's relative age follows the clock on its own.
nonisolated struct SessionWidgetProvider: AppIntentTimelineProvider {
    func placeholder(in context: Context) -> SessionWidgetEntry {
        SessionWidgetEntry(date: .now, status: .sample)
    }

    func snapshot(for configuration: SessionWidgetIntent, in context: Context) async -> SessionWidgetEntry {
        if context.isPreview { return SessionWidgetEntry(date: .now, status: .sample) }
        return SessionWidgetEntry(date: .now, status: resolve(configuration))
    }

    func timeline(for configuration: SessionWidgetIntent, in context: Context) async -> Timeline<SessionWidgetEntry> {
        Timeline(entries: [SessionWidgetEntry(date: .now, status: resolve(configuration))], policy: .never)
    }

    /// The configured source, or the first source when none was picked yet; a configured source that left the
    /// catalog says so instead of silently drawing another widget.
    private func resolve(_ configuration: SessionWidgetIntent) -> SessionWidgetEntry.Status {
        let store = SessionWidgetStore.shared
        if let key = configuration.source?.id {
            return store.source(key: key).map(SessionWidgetEntry.Status.source) ?? .missingSource
        }
        return store.sources().first.map(SessionWidgetEntry.Status.source) ?? .noSources
    }
}

struct SessionWidgetEntryView: View {
    @Environment(\.widgetFamily) private var family
    let entry: SessionWidgetEntry

    var body: some View {
        // Read the snapshot once: the index, PNG and masked PNG are files, and the same content decides both the body
        // and the container background.
        let content = snapshotContent
        Group {
            if let content, let snapshot = UIImage(data: content.image) {
                // A lifted countdown: the hidden-digits PNG under a native timer text in the DOM slot. Without an
                // overlay (or if the masked PNG/geometry is unusable) the full snapshot is drawn as before.
                SnapshotTimerView(
                    image: snapshot,
                    overlay: content.overlay,
                    maskedImage: content.masked.flatMap { UIImage(data: $0) },
                    design: WidgetSnapshotRules.size(for: familyName) ?? WidgetSnapshotRules.small,
                    now: entry.date
                )
                .privacySensitive()
            } else {
                fallback.padding(WidgetSnapshotRules.fallbackPadding)
            }
        }
        .widgetURL(link)
        .containerBackground(for: .widget) { containerBackground(hasSnapshot: content != nil) }
    }

    /// The PNG the app rendered for the shown source's exact version/revision and this family, when it has one (never
    /// a stale one: a mismatch falls back to the Genui view until the app renders the new state).
    private var snapshotContent: SnapshotContent? {
        guard let source = shownSource else { return nil }
        return WidgetSnapshotStore.shared.content(for: source, family: familyName)
    }

    /// The Genui drawing (or an empty/missing note): used until a snapshot exists and for native-mode sources.
    @ViewBuilder private var fallback: some View {
        switch entry.status {
        case .source(let source):
            sourceView(source)
        case .sample:
            sourceView(.sample)
        case .noSources:
            SessionEmptyView()
        case .missingSource:
            SessionMissingView()
        }
    }

    /// The source being drawn: the picked one, or the sample in the preview.
    private var shownSource: WidgetSource? {
        switch entry.status {
        case .source(let source): source
        case .sample: WidgetSource.sample
        case .noSources, .missingSource: nil
        }
    }

    /// A v2 spec that asks for `containerBackground` has its own background painted here behind the whole widget
    /// (gradient, colour or App Group image); everything else keeps Pim's canvas. A snapshot is opaque HTML rendered at
    /// the widget's size: nothing is painted behind it.
    @ViewBuilder private func containerBackground(hasSnapshot: Bool) -> some View {
        if hasSnapshot {
            Color.clear
        } else if let source = shownSource {
            let spec = parsed(source)
            if spec.containerBackground, let background = spec.background(for: genuiFamily) {
                GenuiWidgetBackgroundView(
                    background: background,
                    theme: .pim,
                    images: WidgetImages.shared.provider
                )
            } else {
                Look.canvas
            }
        } else {
            Look.canvas
        }
    }

    private var link: URL {
        if case .source(let source) = entry.status {
            return PimLink.widget(host: source.host, session: source.session, id: source.id, name: source.title)
        }
        return PimLink.home
    }

    private var familyName: String {
        switch family {
        case .systemSmall: "small"
        case .systemMedium: "medium"
        case .systemLarge: "large"
        default: "small"
        }
    }

    private var genuiFamily: GenuiWidgetFamily {
        switch family {
        case .systemSmall: .small
        case .systemMedium: .medium
        case .systemLarge: .large
        default: .small
        }
    }

    @ViewBuilder private func sourceView(_ source: WidgetSource) -> some View {
        if familyName == "small" || familyName == "medium" || familyName == "large" {
            if !source.families.contains(familyName) {
                SessionFamilyNoteView(source: source, family: familyName)
            } else {
                VStack(alignment: .leading, spacing: 6) {
                    SessionWidgetHeader(source: source)
                    let parsed = parsed(source)
                    if parsed.items(for: genuiFamily).isEmpty {
                        Text("Nothing to show yet")
                            .font(.pi(.caption))
                            .foregroundStyle(.secondary)
                        Spacer(minLength: 0)
                    } else {
                        // Actions (buttons/toggles) need an App Intent bridge; until phase 2 the package draws them
                        // disabled when no handler is passed.
                        GenuiWidgetView(
                            spec: parsed,
                            family: genuiFamily,
                            theme: .pim,
                            images: WidgetImages.shared.provider,
                            onAction: nil
                        )
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                .privacySensitive()
            }
        }
    }

    private func parsed(_ source: WidgetSource) -> GenuiWidgetSpec {
        var reader = GenuiWidgetReader()
        return reader.spec(source.spec)
    }
}

/// Draws a snapshot full-bleed and, when the app lifted a countdown from the HTML, the timer text natively in the
/// DOM slot: the image and the overlay share one scale/offset (scaled-to-fill centred), so the digits stay on the
/// slot at every widget size. The timer advances with WidgetKit's `Text(timerInterval:)` — no timeline reloads.
private struct SnapshotTimerView: View {
    let image: UIImage
    let overlay: WidgetTimerOverlay?
    let maskedImage: UIImage?
    let design: CGSize
    let now: Date

    private var lift: (overlay: WidgetTimerOverlay, rect: CGRect)? {
        guard let overlay, overlay.valid(for: design), maskedImage != nil else { return nil }
        return (overlay, overlay.rect.cgRect)
    }

    var body: some View {
        GeometryReader { geo in
            let scale = max(geo.size.width / design.width, geo.size.height / design.height)
            let originX = (geo.size.width - design.width * scale) / 2
            let originY = (geo.size.height - design.height * scale) / 2
            ZStack(alignment: .topLeading) {
                if let lifted = lift, let maskedImage {
                    imageView(maskedImage, size: geo.size)
                    timerText(lifted.overlay, scale: scale)
                        .frame(
                            width: lifted.rect.width * scale,
                            height: lifted.rect.height * scale,
                            alignment: alignment(lifted.overlay.align)
                        )
                        .offset(
                            x: originX + lifted.rect.minX * scale,
                            y: originY + lifted.rect.minY * scale
                        )
                } else {
                    imageView(image, size: geo.size)
                }
            }
            .frame(width: geo.size.width, height: geo.size.height, alignment: .topLeading)
            .clipped()
        }
    }

    private func imageView(_ image: UIImage, size: CGSize) -> some View {
        Image(uiImage: image)
            .resizable()
            .scaledToFill()
            .frame(width: size.width, height: size.height)
            .clipped()
    }

    /// The native timer: counts down locally while visible and freezes at 00:00 once the estimated target passed.
    @ViewBuilder private func timerText(_ overlay: WidgetTimerOverlay, scale: CGFloat) -> some View {
        let target = overlay.target
        let text: Text = target > now
            ? Text(timerInterval: min(now, target)...target, countsDown: true, showsHours: overlay.showsHours)
            : Text(overlay.showsHours ? "00:00:00" : "00:00")
        text
            .font(.system(size: CGFloat(overlay.fontSize) * scale, weight: weight(overlay.fontWeight)))
            .monospacedDigit()
            .tracking(CGFloat(overlay.letterSpacing) * scale)
            .foregroundStyle(overlayColor(overlay.color))
            .lineLimit(1)
            .minimumScaleFactor(0.8)
    }

    private func alignment(_ align: WidgetTimerOverlay.Align) -> Alignment {
        switch align {
        case .leading: Alignment(horizontal: .leading, vertical: .center)
        case .center: .center
        case .trailing: Alignment(horizontal: .trailing, vertical: .center)
        }
    }

    private func overlayColor(_ color: WidgetTimerOverlay.Color) -> Color {
        Color(.sRGB, red: color.red, green: color.green, blue: color.blue, opacity: color.alpha)
    }

    /// The closest system font weight to the sampled CSS weight (100...900).
    private func weight(_ value: Int) -> Font.Weight {
        switch value {
        case ..<150: .ultraLight
        case ..<250: .thin
        case ..<350: .light
        case ..<450: .regular
        case ..<550: .medium
        case ..<650: .semibold
        case ..<750: .bold
        case ..<850: .heavy
        default: .black
        }
    }
}

/// The mark, the manifest title and when the app last read the source.
struct SessionWidgetHeader: View {
    let source: WidgetSource

    var body: some View {
        HStack(spacing: 6) {
            AppMark(size: 18)
            Text(source.title)
                .font(.pi(.caption))
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
            Spacer(minLength: 4)
            Text(source.saved, style: .relative)
                .font(.pi(.caption2))
                .foregroundStyle(.secondary)
                .monospacedDigit()
        }
    }
}

/// Before the app has read any eligible session widget: nothing is sign-in ready, no manifest widget exists yet, or
/// this build has no App Group container (a free Apple account).
struct SessionEmptyView: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            AppMark(size: 22)
            Text("Open Pim").font(.pi(.headline))
            Text("Session widgets you make eligible show here once Pim has read them.")
                .font(.pi(.caption))
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }
}

/// The source this widget was configured with is no longer in the catalog (removed, or its manifest changed so it is
/// no longer eligible).
struct SessionMissingView: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            AppMark(size: 22)
            Text("Source not available").font(.pi(.headline)).lineLimit(1).minimumScaleFactor(0.8)
            Text("Edit Widget to pick another source.")
                .font(.pi(.caption))
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }
}

/// The manifest supports other families than the one this widget is placed in.
struct SessionFamilyNoteView: View {
    let source: WidgetSource
    let family: String

    private var supported: String {
        source.families.map { $0.prefix(1).uppercased() + $0.dropFirst() }.joined(separator: ", ")
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            SessionWidgetHeader(source: source)
            Spacer(minLength: 0)
            Text("This source is for \(supported)")
                .font(.pi(.subheadline).weight(.medium))
                .lineLimit(2)
                .minimumScaleFactor(0.8)
            Text("Edit Widget to change its size.")
                .font(.pi(.caption))
                .foregroundStyle(.secondary)
                .lineLimit(2)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }
}

nonisolated extension WidgetSource {
    /// The gallery's and placeholder's source: the design's budget example, so a Session widget always has something
    /// to show before the app has written a catalog.
    static let sample: WidgetSource = {
        let now = Date.now.timeIntervalSince1970 * 1000
        return WidgetSource(
            host: "sample",
            id: "sample-budget",
            session: "sample-session",
            sessionName: "Plan the garden",
            name: "Budget",
            title: "Budget",
            families: ["small", "medium", "large"],
            version: 1,
            revision: 1,
            spec: .object([
                "containerBackground": .bool(true),
                "background": .object([
                    "type": .string("gradient"),
                    "angle": .number(135),
                    "stops": .array([
                        .object(["color": .string("surface"), "location": .number(0)]),
                        .object(["color": .string("wash"), "location": .number(1)]),
                    ]),
                ]),
                "views": .object([
                    "small": .object([
                        "items": .array([
                            .object(["type": .string("stat"), "label": .string("Spent"), "value": .string("$420"), "delta": .string("-8%")]),
                            .object(["type": .string("bar"), "value": .number(420), "total": .number(600), "label": .string("Used"), "tone": .string("accent")]),
                        ]),
                    ]),
                ]),
                "items": .array([
                    .object(["type": .string("stat"), "label": .string("Spent"), "value": .string("$420"), "delta": .string("-8%"), "spark": .array([.number(4), .number(6), .number(5), .number(8), .number(7)])]),
                    .object(["type": .string("stat"), "label": .string("Left"), "value": .string("$180")]),
                    .object(["type": .string("badge"), "label": .string("On track"), "tone": .string("success")]),
                ]),
            ]),
            savedAt: now
        )
    }()
}
