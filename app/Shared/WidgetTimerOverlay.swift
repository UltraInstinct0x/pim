import CoreGraphics
import Foundation

/// A countdown lifted from a widget's HTML snapshot and drawn natively by the Home Screen widget: the snapshot PNG
/// keeps the artwork, the widget draws this timer's text in the slot the DOM reserved for it.
///
/// The timer is inferred from the rendered page (display-only): the digits were seen counting down at about a
/// displayed second per second, and `countdownTo` is the estimated wall-clock end of that countdown (milliseconds
/// since 1970, the plugin's time unit). It is never an authorization or a source of truth; if the HTML changes the
/// timer, the next capture re-probes it.
nonisolated struct WidgetTimerOverlay: Codable, Equatable, Sendable {
    struct Rect: Codable, Equatable, Sendable {
        var x: Double
        var y: Double
        var width: Double
        var height: Double

        init(x: Double, y: Double, width: Double, height: Double) {
            self.x = x
            self.y = y
            self.width = width
            self.height = height
        }

        init(_ rect: CGRect) {
            self.init(x: rect.origin.x, y: rect.origin.y, width: rect.width, height: rect.height)
        }

        var cgRect: CGRect { CGRect(x: x, y: y, width: width, height: height) }
    }

    struct Color: Codable, Equatable, Sendable {
        var red: Double
        var green: Double
        var blue: Double
        var alpha: Double
    }

    enum Align: String, Codable, Equatable, Sendable {
        case leading
        case center
        case trailing
    }

    static let timerKind = "timer"

    /// `"timer"` for this pilot; other kinds are refused so an old widget ignores what it cannot draw.
    var kind: String
    /// Estimated end of the countdown, milliseconds since 1970.
    var countdownTo: Double
    /// The timer element's box in the family's design canvas points (170×170, 360×170 or 360×380), top-left origin.
    var rect: Rect
    /// Font size in design canvas points (the snapshot's CSS pixels equal points on the 1:1 snapshot viewport).
    var fontSize: Double
    /// Text colour sampled from `getComputedStyle`, sRGB components 0...1 (alpha includes the element's opacity).
    var color: Color
    /// Horizontal alignment of the digits inside `rect`.
    var align: Align
    /// Sampled font weight (100...900) used to pick the closest system weight.
    var fontWeight: Int
    /// Sampled letter spacing in canvas points (CSS `letter-spacing`; negative when tightened).
    var letterSpacing: Double
    /// Whether the digits carry hours (`hh:mm:ss`) rather than `mm:ss`.
    var showsHours: Bool

    var target: Date { Date(timeIntervalSince1970: countdownTo / 1000) }

    /// Whether the overlay may be drawn on a canvas of `canvas` points: finite fields, bounds inside the canvas,
    /// a font that fits its box and a colour that can be drawn. Anything off keeps the full snapshot instead.
    func valid(for canvas: CGSize) -> Bool {
        guard kind == Self.timerKind, countdownTo.isFinite, countdownTo > 0,
              rect.x.isFinite, rect.y.isFinite, rect.width.isFinite, rect.height.isFinite,
              fontSize.isFinite, letterSpacing.isFinite,
              color.red.isFinite, color.green.isFinite, color.blue.isFinite, color.alpha.isFinite else { return false }
        guard fontSize >= 4, fontSize <= canvas.height, letterSpacing >= -fontSize, letterSpacing <= fontSize else { return false }
        guard color.red >= 0, color.red <= 1, color.green >= 0, color.green <= 1,
              color.blue >= 0, color.blue <= 1, color.alpha >= 0.05, color.alpha <= 1 else { return false }
        guard fontWeight >= 100, fontWeight <= 900 else { return false }
        guard rect.width > 0, rect.height > 0,
              rect.x >= -1, rect.y >= -1,
              rect.x + rect.width <= Double(canvas.width) + 1,
              rect.y + rect.height <= Double(canvas.height) + 1 else { return false }
        // The box must be able to hold the digits at the sampled size: enough width for the characters and a line
        // height around the font's own (CSS line boxes are within ~2× the font size for the supported profile).
        guard rect.width >= fontSize * 0.5, rect.height >= fontSize * 0.6, rect.height <= fontSize * 3 else { return false }
        return true
    }
}

/// The raw result of the renderer's DOM probe (JSON from the widget frame): a visible single-line leaf whose text is
/// a `mm:ss` / `hh:mm:ss` countdown, sampled three times about a second apart. Geometry and style are in the page's
/// CSS pixels (points on the snapshot's 1:1 viewport); validation and conversion happen in `WidgetTimerProbeRules`.
nonisolated struct WidgetTimerProbe: Decodable, Equatable, Sendable {
    struct Rect: Decodable, Equatable, Sendable {
        let x: Double
        let y: Double
        let w: Double
        let h: Double
        var cgRect: CGRect { CGRect(x: x, y: y, width: w, height: h) }
    }

    struct Style: Decodable, Equatable, Sendable {
        let fontSize: Double
        let fontWeight: Double
        let letterSpacing: Double
        let opacity: Double
        let color: [Double]
        let textAlign: String
        let direction: String
        let writingMode: String
        let whiteSpace: String
        let tabular: Bool
    }

    struct Sample: Decodable, Equatable, Sendable {
        let text: String
        /// Wall-clock time (`Date.now()`), milliseconds since 1970.
        let t: Double
        /// Monotonic time (`performance.now()`), milliseconds.
        let mono: Double
        let rect: Rect
        let textRect: Rect
        let style: Style
        let visible: Bool
        let leaf: Bool
        let singleLine: Bool
        let unobscured: Bool
    }

    struct Viewport: Decodable, Equatable, Sendable {
        let width: Double
        let height: Double
        let scale: Double
        let offsetLeft: Double
        let offsetTop: Double
        let scrollX: Double
        let scrollY: Double
        let dpr: Double
    }

    /// `"candidate"`, `"none"` (no countdown-looking element), `"ambiguous"` (more than one) or `"unstable"`.
    let status: String
    let candidates: Int
    let viewport: Viewport?
    let samples: [Sample]?
}

/// The renderer's `hide` call result: whether the leaf's ink was suppressed and the element's geometry before/after.
nonisolated struct WidgetTimerHide: Decodable, Equatable, Sendable {
    let ok: Bool
    let before: WidgetTimerProbe.Rect?
    let after: WidgetTimerProbe.Rect?
}

/// The pure rules of the timer lift: which element text counts as a countdown, how three samples become an anchor
/// date and an overlay, and when the probe must be refused (ambiguous, static, varying rate, not fitting, outside
/// the canvas, unsupported style). Tested without a simulator.
nonisolated enum WidgetTimerProbeRules {
    /// Samples the JS probe takes (three values, two ~one-second decrements).
    static let sampleCount = 3
    /// The JS sleep between samples, seconds (the probe's ~2.1 s window).
    static let sampleInterval: Double = 1.05
    /// A countdown must have more than this many seconds left at the first sample, so it cannot expire mid-probe
    /// and short look-alikes are skipped.
    static let minSeconds = 4.0
    /// The longest horizon inferred (24 hours).
    static let maxSeconds: Double = 24 * 60 * 60
    /// The largest `mm:ss` countdown lifted: 59:59. Native `Text(timerInterval:showsHours: false)` at 60 minutes or
    /// more (an HTML `65:00` label) is not verified to keep the same minutes format, so such a timer keeps the full
    /// snapshot instead.
    static let maxMinuteSeconds = 59 * 60 + 59
    /// The accepted gap between two samples (monotonic seconds): the probe sleeps ~1.05 s; a throttled timer that
    /// drifts past this is refused instead of trusted.
    static let minGap: Double = 0.75
    static let maxGap: Double = 1.45
    /// Bounds on where the timer's geometry and style may move between samples (CSS px / style units).
    static let geometryTolerance: Double = 0.6
    static let styleTolerance: Double = 0.05
    /// Wall-clock and monotonic elapsed time may differ by at most this much (device clock changed mid-probe).
    static let clockTolerance: Double = 0.25
    /// The viewport must match the design canvas: a simple full-frame, unzoomed, unscrolled snapshot page.
    static let viewportTolerance: Double = 1.5
    /// After the last sample the estimated target must still be at least this far ahead, seconds.
    static let tailMargin: Double = 1.5

    /// Parses `mm:ss` (minutes 0...99, seconds 0...59) or `hh:mm:ss` (hours 0...23, minutes/seconds 0...59).
    /// Returns whole displayed seconds and whether the format shows hours.
    static func parseCountdown(_ raw: String) -> (seconds: Int, showsHours: Bool)? {
        let text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, text.count <= 12 else { return nil }
        let parts = text.split(separator: ":", omittingEmptySubsequences: false)
        func digits(_ part: Substring, counts: ClosedRange<Int>) -> Int? {
            guard counts.contains(part.count), part.unicodeScalars.allSatisfy({ $0.value >= 48 && $0.value <= 57 }) else { return nil }
            return Int(part)
        }
        let total: Int
        let showsHours: Bool
        switch parts.count {
        case 2:
            guard let minutes = digits(parts[0], counts: 1...2), let seconds = digits(parts[1], counts: 2...2),
                  minutes >= 0, minutes <= 99, seconds >= 0, seconds <= 59 else { return nil }
            total = minutes * 60 + seconds
            showsHours = false
        case 3:
            guard let hours = digits(parts[0], counts: 1...2), let minutes = digits(parts[1], counts: 2...2),
                  let seconds = digits(parts[2], counts: 2...2),
                  hours >= 0, hours <= 23, minutes >= 0, minutes <= 59, seconds >= 0, seconds <= 59 else { return nil }
            total = hours * 3600 + minutes * 60 + seconds
            showsHours = true
        default:
            return nil
        }
        return (total, showsHours)
    }

    /// Turns a probe into a validated overlay for `canvas`, or nil to keep the full snapshot (no overlay). Requires
    /// one candidate seen three times, a simple 1:1 viewport, unchanged geometry/style, a consistent ~1 Hz decrement
    /// with a stable wall clock, a target in the future inside the horizon, and a box that fits the digits.
    static func overlay(probe: WidgetTimerProbe, canvas: CGSize) -> WidgetTimerOverlay? {
        guard probe.status == "candidate", probe.candidates == 1,
              let viewport = probe.viewport, let samples = probe.samples,
              samples.count >= sampleCount,
              viewport.width > 0, viewport.height > 0,
              viewport.width.isFinite, viewport.height.isFinite, viewport.scale.isFinite else { return nil }
        guard abs(viewport.scale - 1) <= 0.02,
              abs(viewport.offsetLeft) <= 0.5, abs(viewport.offsetTop) <= 0.5,
              abs(viewport.scrollX) <= 0.5, abs(viewport.scrollY) <= 0.5,
              abs(viewport.width - Double(canvas.width)) <= viewportTolerance,
              abs(viewport.height - Double(canvas.height)) <= viewportTolerance else { return nil }

        let parsed = samples.compactMap { parseCountdown($0.text) }
        guard parsed.count == samples.count, let first = parsed.first else { return nil }
        let showsHours = first.showsHours
        guard parsed.allSatisfy({ $0.showsHours == showsHours }) else { return nil }
        guard Double(first.seconds) >= minSeconds, Double(first.seconds) <= maxSeconds else { return nil }
        guard showsHours || first.seconds <= maxMinuteSeconds else { return nil }

        // Same element, same visible single-line leaf, same box and style across every sample.
        let ref = samples[0]
        guard let style = validatedStyle(ref.style) else { return nil }
        for (sample, value) in zip(samples, parsed) {
            guard sample.visible, sample.leaf, sample.singleLine, sample.unobscured else { return nil }
            guard value.showsHours == showsHours else { return nil }
            guard close(sample.rect, ref.rect), close(sample.textRect, ref.textRect) else { return nil }
            guard abs(sample.style.fontSize - style.fontSize) <= styleTolerance,
                  abs(sample.style.fontWeight - style.fontWeight) <= 0.5,
                  abs(sample.style.letterSpacing - style.letterSpacing) <= styleTolerance,
                  abs(sample.style.opacity - style.opacity) <= styleTolerance + 0.01,
                  sample.style.color.count == style.color.count,
                  zip(sample.style.color, style.color).allSatisfy({ abs($0 - $1) <= 0.01 }),
                  sample.style.textAlign == style.textAlign,
                  sample.style.direction == style.direction,
                  sample.style.writingMode == style.writingMode,
                  sample.style.whiteSpace == style.whiteSpace,
                  sample.style.tabular == style.tabular else { return nil }
        }

        // The box holds the text: the range sits inside the element, the element inside the viewport, and the
        // digits fit the element's own width (no overflow; a nowrap tabular countdown keeps the same width).
        let element = ref.rect
        let textRect = ref.textRect
        guard finite(element), finite(textRect),
              textRect.w > 0, textRect.h > 0, element.w > 0, element.h > 0 else { return nil }
        // Inline text may overflow its block's line box vertically (font ascent/descent vs line-height), but it
        // must stay horizontally inside it: the digits have to fit the element's width without overflowing.
        guard textRect.x >= element.x - 1,
              textRect.x + textRect.w <= element.x + element.w + 2,
              textRect.w <= element.w + 0.5,
              textRect.y >= element.y - style.fontSize * 0.5,
              textRect.y + textRect.h <= element.y + element.h + style.fontSize * 0.5 else { return nil }
        guard element.x >= -0.5, element.y >= -0.5,
              element.x + element.w <= viewport.width + 0.5,
              element.y + element.h <= viewport.height + 0.5 else { return nil }
        guard textRect.h >= style.fontSize * 0.8, textRect.h <= style.fontSize * 2.2,
              element.h >= style.fontSize * 0.8, element.h <= style.fontSize * 3 else { return nil }

        // Timing: three monotonic samples about a second apart, stable wall clock, and displayed seconds falling at
        // the expected ceil-to-seconds rate (drop between samples is floor or ceil of the elapsed seconds).
        guard let last = samples.last else { return nil }
        let firstMono = samples[0].mono, firstWall = samples[0].t
        for index in 1..<samples.count {
            let previous = samples[index - 1], current = samples[index]
            let elapsedMono = (current.mono - previous.mono) / 1000
            let elapsedWall = (current.t - previous.t) / 1000
            guard elapsedMono.isFinite, elapsedWall.isFinite,
                  elapsedMono >= minGap, elapsedMono <= maxGap,
                  abs(elapsedMono - elapsedWall) <= clockTolerance else { return nil }
            let drop = parsed[index - 1].seconds - parsed[index].seconds
            let low = Int(floor(elapsedMono)), high = Int(ceil(elapsedMono))
            guard drop >= 1, drop == low || drop == high else { return nil }
        }
        let totalElapsed = (last.mono - firstMono) / 1000
        let totalDrop = first.seconds - parsed[samples.count - 1].seconds
        guard totalElapsed >= minGap * Double(samples.count - 1),
              abs(totalElapsed - (last.t - firstWall) / 1000) <= clockTolerance,
              totalDrop >= 1,
              totalDrop == Int(floor(totalElapsed)) || totalDrop == Int(ceil(totalElapsed)) else { return nil }

        // Anchor date: each sample says the true end is in (t + (d-1) s, t + d s] (ceil display); intersect the
        // intervals and take the middle. Require a non-empty interval and a target still ahead of the last sample.
        var lower = -Double.infinity
        var upper = Double.infinity
        for (sample, value) in zip(samples, parsed) {
            let remaining = Double(value.seconds) * 1000
            lower = max(lower, sample.t + remaining - 1000)
            upper = min(upper, sample.t + remaining)
        }
        guard lower.isFinite, upper.isFinite, upper > lower else { return nil }
        let anchor = ((lower + upper) / 2).rounded()
        guard anchor - last.t >= tailMargin * 1000 else { return nil }

        let scaleX = Double(canvas.width) / viewport.width
        let scaleY = Double(canvas.height) / viewport.height
        guard let color = validatedColor(style), let align = align(style.textAlign) else { return nil }
        let overlay = WidgetTimerOverlay(
            kind: WidgetTimerOverlay.timerKind,
            countdownTo: anchor,
            rect: .init(
                x: element.x * scaleX,
                y: element.y * scaleY,
                width: element.w * scaleX,
                height: element.h * scaleY
            ),
            fontSize: style.fontSize * scaleY,
            color: color,
            align: align,
            fontWeight: Int(style.fontWeight.rounded()),
            letterSpacing: style.letterSpacing * scaleX,
            showsHours: showsHours
        )
        return overlay.valid(for: canvas) ? overlay : nil
    }

    /// A style the overlay can reproduce: horizontal LTR, non-wrapping tabular digits, a numeric weight, a font size
    /// and letter spacing that parse, and an element opacity that still shows its text.
    private static func validatedStyle(_ style: WidgetTimerProbe.Style) -> WidgetTimerProbe.Style? {
        guard style.fontSize.isFinite, style.fontSize >= 4,
              style.fontWeight.isFinite, style.fontWeight >= 100, style.fontWeight <= 900,
              style.letterSpacing.isFinite, abs(style.letterSpacing) <= style.fontSize,
              style.opacity.isFinite, style.opacity >= 0.05, style.opacity <= 1,
              style.direction == "ltr",
              style.writingMode == "horizontal-tb",
              style.whiteSpace == "nowrap" || style.whiteSpace == "pre",
              style.tabular else { return nil }
        return style
    }

    private static func validatedColor(_ style: WidgetTimerProbe.Style) -> WidgetTimerOverlay.Color? {
        let values = style.color
        guard values.count == 3 || values.count == 4,
              values.allSatisfy({ $0.isFinite && $0 >= 0 && $0 <= 1 }) else { return nil }
        let alpha = (values.count == 4 ? values[3] : 1) * style.opacity
        guard alpha.isFinite, alpha >= 0.05, alpha <= 1 else { return nil }
        return WidgetTimerOverlay.Color(red: values[0], green: values[1], blue: values[2], alpha: alpha)
    }

    /// CSS `text-align` to the overlay's alignment; unknown values keep the snapshot.
    private static func align(_ value: String) -> WidgetTimerOverlay.Align? {
        switch value {
        case "start", "left": .leading
        case "center": .center
        case "right", "end": .trailing
        default: nil
        }
    }

    private static func finite(_ rect: WidgetTimerProbe.Rect) -> Bool {
        rect.x.isFinite && rect.y.isFinite && rect.w.isFinite && rect.h.isFinite
    }

    private static func close(_ a: WidgetTimerProbe.Rect, _ b: WidgetTimerProbe.Rect) -> Bool {
        abs(a.x - b.x) <= geometryTolerance && abs(a.y - b.y) <= geometryTolerance
            && abs(a.w - b.w) <= geometryTolerance && abs(a.h - b.h) <= geometryTolerance
    }

    /// Whether the element's geometry stayed fixed when its ink was hidden (the hide call reports before/after).
    static func geometryUnchanged(_ hide: WidgetTimerHide, expected: CGRect, canvas: CGSize, viewport: WidgetTimerProbe.Viewport) -> Bool {
        guard hide.ok, let before = hide.before, let after = hide.after,
              finite(before), finite(after) else { return false }
        guard abs(before.x - after.x) <= geometryTolerance, abs(before.y - after.y) <= geometryTolerance,
              abs(before.w - after.w) <= geometryTolerance, abs(before.h - after.h) <= geometryTolerance else { return false }
        guard viewport.width > 0, viewport.height > 0 else { return false }
        let scaleX = Double(canvas.width) / viewport.width
        let scaleY = Double(canvas.height) / viewport.height
        return abs(before.x * scaleX - expected.minX) <= 1.0
            && abs(before.y * scaleY - expected.minY) <= 1.0
            && abs(before.w * scaleX - expected.width) <= 1.0
            && abs(before.h * scaleY - expected.height) <= 1.0
    }
}
