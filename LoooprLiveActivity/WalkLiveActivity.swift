import ActivityKit
import SwiftUI
import WidgetKit

struct WalkLiveActivity: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: WalkActivityAttributes.self) { context in
            // MARK: - Lock Screen / Banner Presentation
            LockScreenView(context: context)
        } dynamicIsland: { context in
            DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    ExpandedLeadingView(context: context)
                }
                DynamicIslandExpandedRegion(.trailing) {
                    if context.attributes.loopShape.count >= 6 {
                        LoopShapeView(
                            shape: context.attributes.loopShape,
                            progress: context.state.progressFraction,
                            palette: .dark
                        )
                        .frame(width: 58, height: 42)
                        .padding(.top, 4)
                    }
                }
                DynamicIslandExpandedRegion(.bottom) {
                    ExpandedBottomView(context: context)
                }
            } compactLeading: {
                CompactLeadingView(context: context)
            } compactTrailing: {
                CompactTrailingView(context: context)
            } minimal: {
                Image(systemName: context.state.isFinished ? "checkmark" : "figure.walk")
                    .foregroundStyle(CardPalette.dark.accent)
                    .font(.caption)
            }
        }
    }
}

// MARK: - Palette

/// Light card on the Lock Screen (like Uber's and airlines' cards), a
/// near-black one in dark appearance and in the Dynamic Island.
struct CardPalette {
    let background: Color
    let ink: Color
    let muted: Color
    let accent: Color
    let trackRest: Color
    let ring: Color

    static let light = CardPalette(
        background: Color.white.opacity(0.95),
        ink: Color(red: 0x14 / 255, green: 0x20 / 255, blue: 0x1A / 255),
        muted: Color(red: 0x55 / 255, green: 0x62 / 255, blue: 0x5A / 255),
        accent: Color(red: 0x1B / 255, green: 0x6B / 255, blue: 0x2A / 255),
        trackRest: Color(red: 0xB4 / 255, green: 0xC2 / 255, blue: 0xB8 / 255),
        ring: Color.white
    )

    static let dark = CardPalette(
        background: Color(red: 0x16 / 255, green: 0x1C / 255, blue: 0x18 / 255).opacity(0.92),
        ink: Color(red: 0xF2 / 255, green: 0xF5 / 255, blue: 0xF2 / 255),
        muted: Color(red: 0xA9 / 255, green: 0xB6 / 255, blue: 0xAD / 255),
        accent: Color(red: 0x5B / 255, green: 0xD0 / 255, blue: 0x7B / 255),
        trackRest: Color.white.opacity(0.3),
        ring: Color(red: 0x16 / 255, green: 0x1C / 255, blue: 0x18 / 255)
    )

    static let sight = Color(red: 0xF6 / 255, green: 0xC4 / 255, blue: 0x53 / 255)
    static let cafe = Color(red: 0xE8 / 255, green: 0x83 / 255, blue: 0x3A / 255)
}

// MARK: - Formatting Helpers

/// Checks unit preference at call-time. Reads the same key the main app
/// writes via `SettingsManager`. Falls back to the device locale when the
/// preference is "system" or unset.
private func isImperial() -> Bool {
    let raw = UserDefaults.standard.string(forKey: "settings.unitPreference") ?? "system"
    switch raw {
    case "imperial": return true
    case "metric":   return false
    default:         return Locale.current.measurementSystem == .us
    }
}

private func formattedDistance(_ meters: Double) -> String {
    if isImperial() {
        let feet = meters * 3.28084
        if feet >= 5280 {
            return String(format: "%.1f mi", feet / 5280)
        }
        return String(format: "%d ft", Int(feet))
    } else {
        if meters >= 1000 {
            return String(format: "%.1f km", meters / 1000)
        }
        return String(format: "%d m", Int(meters))
    }
}

/// Turn distances read better rounded: 80 m, not 83 m.
private func formattedTurnDistance(_ meters: Double) -> String {
    if isImperial() {
        let feet = meters * 3.28084
        return feet >= 1000 ? formattedDistance(meters) : "\(max(10, Int((feet / 10).rounded()) * 10)) ft"
    }
    return meters >= 1000 ? formattedDistance(meters) : "\(max(10, Int((meters / 10).rounded()) * 10)) m"
}

/// Ultra-short distance for the compact island: "340m", "1.2k".
private func compactDistance(_ meters: Double) -> String {
    if isImperial() {
        let feet = meters * 3.28084
        return feet >= 5280 ? String(format: "%.1fmi", feet / 5280) : "\(Int(feet))ft"
    }
    return meters >= 1000 ? String(format: "%.1fk", meters / 1000) : "\(Int(meters))m"
}

/// "18 min" until the expected finish; at least 1.
private func minutesText(until date: Date?, now: Date = Date()) -> String? {
    guard let date else { return nil }
    let minutes = max(1, Int((date.timeIntervalSince(now) / 60).rounded(.up)))
    return String(format: String(localized: "liveActivity.minutes", defaultValue: "%lld min"), minutes)
}

private func durationText(_ seconds: Double) -> String {
    let total = Int(seconds.rounded())
    let hours = total / 3600
    let minutes = (total % 3600) / 60
    if hours > 0 {
        return String(format: "%d:%02d h", hours, minutes)
    }
    return String(format: String(localized: "liveActivity.minutes", defaultValue: "%lld min"), max(1, minutes))
}

/// Maps the arrow character the app sends to an SF Symbol.
private func directionSymbol(for arrow: String) -> String {
    switch arrow {
    case "\u{2190}": return "arrow.turn.up.left"      // turn left
    case "\u{2192}": return "arrow.turn.up.right"     // turn right
    case "\u{2196}": return "arrow.up.left"           // slight left
    case "\u{2197}": return "arrow.up.right"          // slight right
    case "\u{2199}": return "arrow.turn.left.down"    // sharp left
    case "\u{2198}": return "arrow.turn.right.down"   // sharp right
    case "\u{21A9}": return "arrow.uturn.left"        // u-turn
    case "\u{1F4CD}": return "mappin.and.ellipse"     // arrival
    default: return "arrow.up"                          // continue straight
    }
}

/// The short word for the headline: "Right" in "Right in 80 m".
private func directionWord(for arrow: String) -> String {
    switch arrow {
    case "\u{2190}": return String(localized: "liveActivity.dir.left", defaultValue: "Left")
    case "\u{2192}": return String(localized: "liveActivity.dir.right", defaultValue: "Right")
    case "\u{2196}": return String(localized: "liveActivity.dir.slightLeft", defaultValue: "Slight left")
    case "\u{2197}": return String(localized: "liveActivity.dir.slightRight", defaultValue: "Slight right")
    case "\u{2199}": return String(localized: "liveActivity.dir.sharpLeft", defaultValue: "Sharp left")
    case "\u{2198}": return String(localized: "liveActivity.dir.sharpRight", defaultValue: "Sharp right")
    case "\u{21A9}": return String(localized: "liveActivity.dir.uturn", defaultValue: "U-turn")
    case "\u{1F4CD}": return String(localized: "liveActivity.dir.arrive", defaultValue: "Arrive")
    default: return String(localized: "liveActivity.dir.straight", defaultValue: "Straight on")
    }
}

/// `format` with `part` filled in and that part drawn in the accent colour.
private func highlighted(_ format: String, _ part: String, accent: Color) -> Text {
    let full = String(format: format, part)
    var attributed = AttributedString(full)
    if let range = attributed.range(of: part) {
        attributed[range].foregroundColor = accent
    }
    return Text(attributed)
}

/// `"%1$@ in %2$@"` with the second argument highlighted.
private func highlightedPair(_ format: String, _ first: String, _ second: String, accent: Color) -> Text {
    let full = String(format: format, first, second)
    var attributed = AttributedString(full)
    if let range = attributed.range(of: second, options: .backwards) {
        attributed[range].foregroundColor = accent
    }
    return Text(attributed)
}

/// How close a turn has to be before it takes over the headline.
private let turnHeadlineDistance: Double = 150
/// How close a sight or café has to be before it takes over the headline.
private let stopHeadlineDistance: Double = 250

// MARK: - What the card says right now

private enum Headline {
    case finished
    case turn(arrow: String, instruction: String, distance: Double)
    case stop(name: String, kind: String, distance: Double)
    case minutesLeft

    init(_ state: WalkActivityAttributes.ContentState) {
        if state.isFinished {
            self = .finished
        } else if let arrow = state.nextDirectionArrow, arrow != "\u{2191}",
                  let text = state.nextDirectionText,
                  let distance = state.nextDirectionDistanceMeters,
                  distance <= turnHeadlineDistance {
            self = .turn(arrow: arrow, instruction: text, distance: distance)
        } else if let name = state.nextPOIName,
                  let distance = state.nextPOIDistanceMeters,
                  distance <= stopHeadlineDistance {
            self = .stop(name: name, kind: state.nextPOIKind ?? WalkActivityAttributes.Stop.Kind.sight.rawValue, distance: distance)
        } else {
            self = .minutesLeft
        }
    }
}

// MARK: - Lock Screen View

private struct LockScreenView: View {
    let context: ActivityViewContext<WalkActivityAttributes>
    @Environment(\.colorScheme) private var colorScheme

    private var palette: CardPalette { colorScheme == .dark ? .dark : .light }
    private var state: WalkActivityAttributes.ContentState { context.state }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .top, spacing: 12) {
                VStack(alignment: .leading, spacing: 3) {
                    BrandRow(routeName: context.attributes.routeName, palette: palette)
                    HeadlineView(state: state, palette: palette)
                    SubtitleView(state: state, palette: palette)
                }
                Spacer(minLength: 0)
                if context.attributes.loopShape.count >= 6 {
                    LoopShapeView(
                        shape: context.attributes.loopShape,
                        progress: state.isFinished ? 1 : state.progressFraction,
                        palette: palette
                    )
                    .frame(width: 64, height: 46)
                    .padding(.top, 2)
                }
            }

            TrackView(
                progress: state.isFinished ? 1 : state.progressFraction,
                stops: context.attributes.stops,
                palette: palette
            )
            .frame(height: 30)

            FooterView(context: context, palette: palette)
        }
        .padding(.horizontal, 17)
        .padding(.top, 15)
        .padding(.bottom, 13)
        .foregroundStyle(palette.ink)
        .activityBackgroundTint(palette.background)
        .activitySystemActionForegroundColor(palette.ink)
    }
}

private struct BrandRow: View {
    let routeName: String
    let palette: CardPalette

    var body: some View {
        HStack(spacing: 6) {
            ZStack {
                Circle().fill(palette.accent)
                Image(systemName: "figure.walk")
                    .font(.system(size: 10, weight: .bold))
                    .foregroundStyle(palette.ring == .white ? Color.white : palette.ring)
            }
            .frame(width: 18, height: 18)
            Text("Looopr · \(routeName)")
                .font(.footnote.weight(.semibold))
                .foregroundStyle(palette.muted)
                .lineLimit(1)
        }
    }
}

private struct HeadlineView: View {
    let state: WalkActivityAttributes.ContentState
    let palette: CardPalette

    var body: some View {
        switch Headline(state) {
        case .finished:
            HStack(spacing: 10) {
                IconTile(symbol: "checkmark", background: palette.accent, foreground: .white, round: true)
                Text(String(localized: "liveActivity.loopDone", defaultValue: "Loop done!"))
                    .font(.system(size: 28, weight: .heavy))
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
            }
            .padding(.top, 2)
        case let .turn(arrow, _, distance):
            HStack(spacing: 10) {
                IconTile(symbol: directionSymbol(for: arrow), background: palette.accent, foreground: .white)
                highlightedPair(
                    String(localized: "liveActivity.inFormat", defaultValue: "%1$@ in %2$@"),
                    directionWord(for: arrow),
                    formattedTurnDistance(distance),
                    accent: palette.accent
                )
                .font(.system(size: 26, weight: .heavy))
                .lineLimit(1)
                .minimumScaleFactor(0.6)
            }
            .padding(.top, 2)
        case let .stop(name, kind, distance):
            HStack(spacing: 10) {
                if kind == WalkActivityAttributes.Stop.Kind.cafe.rawValue {
                    IconTile(symbol: "cup.and.saucer.fill", background: CardPalette.cafe, foreground: .white)
                } else {
                    IconTile(symbol: "star.fill", background: CardPalette.sight, foreground: Color(red: 0x14 / 255, green: 0x20 / 255, blue: 0x1A / 255))
                }
                highlightedPair(
                    String(localized: "liveActivity.inFormat", defaultValue: "%1$@ in %2$@"),
                    name,
                    formattedTurnDistance(distance),
                    accent: palette.accent
                )
                .font(.system(size: 22, weight: .heavy))
                .lineLimit(2)
                .minimumScaleFactor(0.7)
            }
            .padding(.top, 2)
        case .minutesLeft:
            if let minutes = minutesText(until: state.expectedFinishDate) {
                highlighted(
                    String(localized: "liveActivity.left", defaultValue: "%@ left"),
                    minutes,
                    accent: palette.accent
                )
                .font(.system(size: 30, weight: .heavy))
                .lineLimit(1)
                .minimumScaleFactor(0.7)
            } else {
                // No estimate yet: the time walked, counting on-device.
                Text(state.walkStartDate, style: .timer)
                    .font(.system(size: 30, weight: .heavy).monospacedDigit())
                    .foregroundStyle(palette.accent)
            }
        }
    }
}

private struct SubtitleView: View {
    let state: WalkActivityAttributes.ContentState
    let palette: CardPalette

    var body: some View {
        Text(text)
            .font(.subheadline)
            .foregroundStyle(palette.muted)
            .lineLimit(1)
            .minimumScaleFactor(0.8)
    }

    private var minutesLeft: String? {
        minutesText(until: state.expectedFinishDate).map {
            String(format: String(localized: "liveActivity.left", defaultValue: "%@ left"), $0)
        }
    }

    private var text: String {
        switch Headline(state) {
        case .finished:
            var parts = [String(format: String(localized: "liveActivity.distanceInTime", defaultValue: "%1$@ in %2$@"),
                                formattedDistance(state.distanceWalkedMeters),
                                durationText(state.finishedDurationSeconds ?? 0))]
            if let steps = state.finishedStepCount {
                parts.append(String(format: String(localized: "liveActivity.steps", defaultValue: "%@ steps"),
                                    steps.formatted()))
            }
            return parts.joined(separator: " · ")
        case let .turn(_, instruction, _):
            return [instruction, minutesLeft].compactMap { $0 }.joined(separator: " · ")
        case .stop:
            return minutesLeft ?? ""
        case .minutesLeft:
            guard let finish = state.expectedFinishDate else { return "" }
            return String(format: String(localized: "liveActivity.backBy", defaultValue: "Back at your start by %@"),
                          finish.formatted(date: .omitted, time: .shortened))
        }
    }
}

private struct FooterView: View {
    let context: ActivityViewContext<WalkActivityAttributes>
    let palette: CardPalette

    var body: some View {
        HStack {
            if context.state.isFinished {
                Text(String(localized: "liveActivity.savedToWalks", defaultValue: "Saved to your walks"))
            } else {
                Text(String(format: String(localized: "liveActivity.walkedAmount", defaultValue: "%@ walked"),
                            formattedDistance(context.state.distanceWalkedMeters)))
                Spacer()
                Text(formattedDistance(totalMeters))
            }
        }
        .font(.caption.weight(.semibold))
        .foregroundStyle(palette.muted)
        .padding(.top, -4)
    }

    /// Walked + left, so reroutes are reflected; falls back to the plan.
    private var totalMeters: Double {
        let progress = context.state.progressFraction
        if progress > 0.05 {
            return context.state.distanceWalkedMeters / progress
        }
        return context.attributes.totalDistanceMeters
    }
}

private struct IconTile: View {
    let symbol: String
    let background: Color
    let foreground: Color
    var round: Bool = false

    var body: some View {
        Image(systemName: symbol)
            .font(.system(size: 20, weight: .bold))
            .foregroundStyle(foreground)
            .frame(width: 38, height: 38)
            .background(background, in: RoundedRectangle(cornerRadius: round ? 19 : 11, style: .continuous))
    }
}

// MARK: - The loop's shape

/// The route drawn small: the walked part solid, the rest dotted, a dot at
/// the start and a ringed dot where the walker is.
struct LoopShapeView: View {
    let shape: [Double]
    let progress: Double
    let palette: CardPalette

    var body: some View {
        Canvas { context, size in
            let fitted = Self.fit(shape, in: size)
            guard fitted.count >= 3 else { return }

            var full = Path()
            full.addLines(fitted)
            context.stroke(full, with: .color(palette.trackRest),
                           style: StrokeStyle(lineWidth: 3, lineCap: .round, lineJoin: .round, dash: [1, 5]))

            let (walked, position) = Self.split(fitted, at: progress)
            var done = Path()
            done.addLines(walked)
            context.stroke(done, with: .color(palette.accent),
                           style: StrokeStyle(lineWidth: 3.4, lineCap: .round, lineJoin: .round))

            let start = fitted[0]
            context.fill(Path(ellipseIn: CGRect(x: start.x - 3.4, y: start.y - 3.4, width: 6.8, height: 6.8)),
                         with: .color(palette.ink))
            let dot = CGRect(x: position.x - 5, y: position.y - 5, width: 10, height: 10)
            context.fill(Path(ellipseIn: dot), with: .color(palette.ring == .white ? .white : palette.ink))
            context.stroke(Path(ellipseIn: dot), with: .color(palette.accent), lineWidth: 2.6)
        }
    }

    /// The 0…1 square fitted into `size` (minus a small inset) without
    /// squashing it, centred.
    static func fit(_ shape: [Double], in size: CGSize) -> [CGPoint] {
        let inset: CGFloat = 5
        let side: CGFloat = min(size.width, size.height) - 2 * inset
        let originX: CGFloat = (size.width - side) / 2
        let originY: CGFloat = (size.height - side) / 2
        var points: [CGPoint] = []
        var index = 0
        while index + 1 < shape.count {
            let x: CGFloat = originX + CGFloat(shape[index]) * side
            let y: CGFloat = originY + CGFloat(shape[index + 1]) * side
            points.append(CGPoint(x: x, y: y))
            index += 2
        }
        return points
    }

    /// The points up to `progress` of the way along, and the point there.
    static func split(_ points: [CGPoint], at progress: Double) -> ([CGPoint], CGPoint) {
        var lengths: [CGFloat] = [0]
        for i in 1..<points.count {
            lengths.append(lengths[i - 1] + hypot(points[i].x - points[i - 1].x, points[i].y - points[i - 1].y))
        }
        let target = (lengths.last ?? 0) * CGFloat(min(max(progress, 0), 1))
        var walked = [points[0]]
        for i in 1..<points.count {
            if lengths[i] <= target {
                walked.append(points[i])
            } else {
                let segment = lengths[i] - lengths[i - 1]
                let t = segment > 0 ? (target - lengths[i - 1]) / segment : 0
                let p = CGPoint(x: points[i - 1].x + (points[i].x - points[i - 1].x) * t,
                                y: points[i - 1].y + (points[i].y - points[i - 1].y) * t)
                walked.append(p)
                return (walked, p)
            }
        }
        return (walked, points[points.count - 1])
    }
}

// MARK: - The progress track

/// Uber-style: a solid part walked, a walking badge where you are, the rest
/// dashed with markers for what's still ahead, and a pin at the end (the
/// start, since it's a loop).
struct TrackView: View {
    let progress: Double
    let stops: [WalkActivityAttributes.Stop]
    let palette: CardPalette

    var body: some View {
        GeometryReader { geometry in
            let width = geometry.size.width
            let clamped = CGFloat(min(max(progress, 0), 1))
            let x = width * clamped
            ZStack(alignment: .leading) {
                // Rest of the way, dashed.
                Path { path in
                    path.move(to: CGPoint(x: x, y: 15))
                    path.addLine(to: CGPoint(x: width - 10, y: 15))
                }
                .stroke(palette.trackRest, style: StrokeStyle(lineWidth: 3, lineCap: .round, dash: [5, 5]))

                // Walked, solid.
                Capsule()
                    .fill(palette.accent)
                    .frame(width: max(x, 5), height: 5)
                    .offset(y: 0)

                // Places still ahead.
                ForEach(stops.filter { $0.fraction > progress + 0.02 }, id: \.self) { stop in
                    StopMarker(kind: stop.kind, palette: palette)
                        .position(x: width * CGFloat(stop.fraction), y: 15)
                }

                // Back at the start.
                Image(systemName: "mappin")
                    .font(.system(size: 10, weight: .bold))
                    .foregroundStyle(palette.muted)
                    .frame(width: 20, height: 20)
                    .background(Circle().fill(palette.ring))
                    .overlay(Circle().stroke(palette.muted, lineWidth: 2))
                    .position(x: width - 10, y: 15)

                // You.
                Image(systemName: progress >= 1 ? "checkmark" : "figure.walk")
                    .font(.system(size: 13, weight: .bold))
                    .foregroundStyle(.white)
                    .frame(width: 34, height: 24)
                    .background(Capsule().fill(palette.accent))
                    .overlay(Capsule().stroke(palette.ring, lineWidth: 3))
                    .position(x: min(max(x, 17), width - 17), y: 15)
            }
            .frame(height: 30)
        }
    }
}

private struct StopMarker: View {
    let kind: String
    let palette: CardPalette

    var body: some View {
        let isCafe = kind == WalkActivityAttributes.Stop.Kind.cafe.rawValue
        Image(systemName: isCafe ? "cup.and.saucer.fill" : "star.fill")
            .font(.system(size: 8, weight: .bold))
            .foregroundStyle(isCafe ? Color.white : Color(red: 0x14 / 255, green: 0x20 / 255, blue: 0x1A / 255))
            .frame(width: 18, height: 18)
            .background(Circle().fill(isCafe ? CardPalette.cafe : CardPalette.sight))
            .overlay(Circle().stroke(palette.ring, lineWidth: 2))
    }
}

// MARK: - Dynamic Island: Compact

private struct CompactLeadingView: View {
    let context: ActivityViewContext<WalkActivityAttributes>

    var body: some View {
        HStack(spacing: 3) {
            Image(systemName: context.state.isFinished ? "checkmark" : "figure.walk")
                .font(.system(size: 11, weight: .bold))
                .foregroundStyle(CardPalette.dark.accent)
            if !context.state.isFinished, let minutes = minutesText(until: context.state.expectedFinishDate) {
                Text(minutes)
                    .font(.system(size: 12, weight: .bold))
                    .monospacedDigit()
                    .minimumScaleFactor(0.6)
                    .lineLimit(1)
                    .foregroundStyle(.white)
            } else if !context.state.isFinished {
                Text(timerInterval: context.state.walkStartDate...Date.distantFuture, countsDown: false)
                    .font(.system(size: 11, design: .monospaced))
                    .monospacedDigit()
                    .minimumScaleFactor(0.6)
                    .frame(maxWidth: 40)
                    .lineLimit(1)
                    .foregroundStyle(.white)
            }
        }
    }
}

private struct CompactTrailingView: View {
    let context: ActivityViewContext<WalkActivityAttributes>

    var body: some View {
        if let arrow = context.state.nextDirectionArrow, arrow != "\u{2191}",
           let dist = context.state.nextDirectionDistanceMeters,
           dist < 100, !context.state.isFinished {
            HStack(spacing: 2) {
                Image(systemName: directionSymbol(for: arrow))
                    .font(.system(size: 12, weight: .bold))
                Text(compactDistance(dist))
                    .font(.system(size: 11, weight: .bold))
                    .monospacedDigit()
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
            }
            .foregroundStyle(CardPalette.dark.accent)
        } else {
            Text(compactDistance(context.state.distanceWalkedMeters))
                .font(.system(size: 11, design: .monospaced))
                .monospacedDigit()
                .minimumScaleFactor(0.7)
                .lineLimit(1)
                .foregroundStyle(CardPalette.dark.accent)
        }
    }
}

// MARK: - Dynamic Island: Expanded

private struct ExpandedLeadingView: View {
    let context: ActivityViewContext<WalkActivityAttributes>

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(context.attributes.routeName)
                .font(.caption.weight(.semibold))
                .foregroundStyle(CardPalette.dark.muted)
                .lineLimit(1)
            HeadlineView(state: context.state, palette: .dark)
                .foregroundStyle(.white)
                .scaleEffect(0.85, anchor: .leading)
        }
        .padding(.leading, 4)
    }
}

private struct ExpandedBottomView: View {
    let context: ActivityViewContext<WalkActivityAttributes>

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            SubtitleView(state: context.state, palette: .dark)
            TrackView(
                progress: context.state.isFinished ? 1 : context.state.progressFraction,
                stops: context.attributes.stops,
                palette: .dark
            )
            .frame(height: 30)
        }
        .padding(.horizontal, 4)
    }
}
