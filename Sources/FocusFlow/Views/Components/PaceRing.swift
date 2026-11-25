import SwiftUI

/// The goal ring: today's own work against the day's target, drawn like the running timer's ring
/// (a spectral blue sweep with a soft glow and a lit tip; green once the goal is met). Pace is not
/// painted on the ring: `PaceDot` beside it says on pace / behind / at risk (6 Nov 2026: a ring
/// filled orange or red with a halo looked cheap next to the timer).
struct PaceRing: View {
    let done: TimeInterval
    let target: TimeInterval
    let tier: CoachGoalPacing.Tier
    var size: CGFloat = 64
    var lineWidth: CGFloat = 6
    /// Inside the ring: "50m / of 2h" (popover) or the percent (Today).
    var showsTime = true
    /// Watch-face inner disc + tick marks for the hero ring in the idle popover.
    var showsDial = false
    /// Optional custom hero text inside the ring (e.g. "1h 55m" / "TO GO").
    var centerTitle: String? = nil
    var centerSubtitle: String? = nil

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var reveal = 0.0

    private var fraction: Double { target > 0 ? min(1, done / target) : 0 }
    private var isMet: Bool { target > 0 && done >= target }
    private var glowScale: Double { colorScheme == .dark ? 1 : 0.4 }

    /// The timer's focusing sweep, and a green one once the goal is met.
    private var sweep: [Color] {
        isMet
            ? [Color.adaptive(light: 0x126646, dark: 0x1F7A4D),
               Color.adaptive(light: 0x15805A, dark: 0x3DA86A),
               Color.adaptive(light: 0x269D72, dark: 0x7FD6A0)]
            : [Color.adaptive(light: 0xB7CDF5, dark: 0x3A4F85),
               Color.adaptive(light: 0x2A72E8, dark: 0x5B96F8),
               Color.adaptive(light: 0x1A5FD0, dark: 0x7DB4FF)]
    }

    private var glow: Color {
        isMet ? Color.adaptive(light: 0x15805A, dark: 0x3DA86A)
              : Color.adaptive(light: 0x2A72E8, dark: 0x5B96F8)
    }

    static func color(_ tier: CoachGoalPacing.Tier, met: Bool) -> Color {
        if met { return FFPalette.goal }
        switch tier {
        case .goalMet, .onTrack: return FFPalette.goal
        case .nudge: return FFPalette.atRisk
        case .atRisk: return FFPalette.destructive
        case .unknown: return FFPalette.accent
        }
    }

    static func word(_ tier: CoachGoalPacing.Tier, met: Bool) -> String {
        if met { return "Goal met" }
        switch tier {
        case .goalMet: return "Goal met"
        case .onTrack: return "On pace"
        case .nudge: return "Behind"
        case .atRisk: return "At risk"
        case .unknown: return "Today"
        }
    }

    var body: some View {
        let shown = max(0.001, fraction * reveal)
        ZStack {
            if showsDial {
                dialTicks
                    .accessibilityHidden(true)
                dialDisc
            }
            // Track: a quiet groove, lighter in the dark.
            Circle()
                .stroke(Color.primary.opacity(colorScheme == .dark ? (showsDial ? 0.06 : 0.09) : 0.07), lineWidth: lineWidth)
            Circle()
                .trim(from: 0, to: shown)
                .stroke(
                    // A met ring is a whole circle: one even sweep, no seam at the top.
                    isMet
                        ? AngularGradient(colors: [sweep[1], sweep[2], sweep[1], sweep[0], sweep[1]], center: .center)
                        : AngularGradient(colors: sweep, center: .center, startAngle: .degrees(0), endAngle: .degrees(360 * max(shown, 0.05))),
                    style: StrokeStyle(lineWidth: lineWidth, lineCap: .round)
                )
                .rotationEffect(.degrees(-90))
                .shadow(color: glow.opacity(0.45 * glowScale), radius: lineWidth * 1.1)
                .shadow(color: glow.opacity(0.18 * glowScale), radius: lineWidth * 2.4)
            // The lit tip: where today has got to.
            if fraction > 0.02, !isMet {
                Circle()
                    .fill(.white)
                    .frame(width: lineWidth * 0.62, height: lineWidth * 0.62)
                    .shadow(color: glow.opacity(0.9 * glowScale), radius: lineWidth * 0.9)
                    .offset(y: -(size - lineWidth) / 2)
                    .rotationEffect(.degrees(360 * shown))
            }
            center
        }
        .frame(width: showsDial ? size + 10 : size, height: showsDial ? size + 10 : size)
        .onAppear {
            guard reveal == 0 else { return }
            if reduceMotion { reveal = 1 } else { withAnimation(.smooth(duration: 0.9)) { reveal = 1 } }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(Self.word(tier, met: isMet)): \(FFFormat.duration(done)) of \(FFFormat.duration(target))")
    }

    private var dialDisc: some View {
        let disc = Color.adaptive(light: 0xFFFFFF, dark: 0x000000, lightAlpha: 0.92, darkAlpha: 0.5)
        let edge = Color.adaptive(light: 0x000000, dark: 0x000000, lightAlpha: 0.035, darkAlpha: 0.3)
        let shadow = Color.adaptive(light: 0x1C2440, dark: 0x000000, lightAlpha: 0.14, darkAlpha: 0)
        return Circle()
            .fill(disc)
            .frame(width: size, height: size)
            .shadow(color: shadow, radius: 10, y: 4)
            .overlay(
                Circle()
                    .fill(
                        RadialGradient(
                            colors: [.clear, edge],
                            center: .center,
                            startRadius: size * 0.2,
                            endRadius: size * 0.5
                        )
                    )
            )
    }

    private var dialTicks: some View {
        let major = Color.adaptive(light: 0x000000, dark: 0xFFFFFF, lightAlpha: 0.16, darkAlpha: 0.12)
        let minor = Color.adaptive(light: 0x000000, dark: 0xFFFFFF, lightAlpha: 0.08, darkAlpha: 0.06)
        return ZStack {
            ForEach(0..<60, id: \.self) { index in
                let isMajor = index % 5 == 0
                Rectangle()
                    .fill(isMajor ? major : minor)
                    .frame(width: isMajor ? 1.5 : 0.75, height: isMajor ? 5 : 2.5)
                    .offset(y: -(size / 2 + 4))
                    .rotationEffect(.degrees(Double(index) * 6))
            }
        }
        .frame(width: size + 10, height: size + 10)
    }

    @ViewBuilder
    private var center: some View {
        if isMet {
            VStack(spacing: 4) {
                Image(systemName: "checkmark")
                    .font(.system(size: size * 0.24, weight: .light))
                    .foregroundStyle(FFPalette.goal)
                if showsDial {
                    TrackedLabel(
                        text: "GOAL MET",
                        font: .system(size: 10, weight: .semibold),
                        color: FFPalette.goal.opacity(0.9),
                        tracking: 2.0
                    )
                }
            }
        } else if let centerTitle {
            VStack(spacing: 4) {
                Text(centerTitle)
                    .font(.system(size: size * 0.22, weight: .light, design: .rounded))
                    .monospacedDigit()
                    .lineLimit(1)
                    .minimumScaleFactor(0.72)
                    .contentTransition(.numericText())
                if let centerSubtitle {
                    TrackedLabel(
                        text: centerSubtitle.uppercased(),
                        font: .system(size: 10, weight: .medium),
                        color: LiquidDesignTokens.Surface.onSurfaceMuted.opacity(colorScheme == .dark ? 0.65 : 0.85),
                        tracking: 2.0
                    )
                }
            }
            .padding(.horizontal, lineWidth + 10)
        } else if showsTime {
            VStack(spacing: 0) {
                Text(FFFormat.duration(done))
                    .font(.system(size: size * 0.22, weight: .semibold, design: .rounded))
                    .monospacedDigit()
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                Text("of \(FFFormat.compactDuration(target))")
                    .font(.system(size: size * 0.155, weight: .medium))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            .padding(.horizontal, lineWidth + 2)
        } else {
            Text(FFFormat.percent(fraction))
                .font(.system(size: size * 0.2, weight: .semibold, design: .rounded))
                .monospacedDigit()
        }
    }
}

/// The pace, as a small lit dot: green on pace or met, orange behind, red at risk. It blinks
/// slowly while you're behind (steady under Reduce Motion), like the notch's coach dot.
struct PaceDot: View {
    let tier: CoachGoalPacing.Tier
    let met: Bool
    var size: CGFloat = 8

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.motionPaused) private var motionPaused
    @State private var on = false

    private var behind: Bool { !met && (tier == .nudge || tier == .atRisk) }

    var body: some View {
        let color = PaceRing.color(tier, met: met)
        Circle()
            .fill(color)
            .frame(width: size, height: size)
            .shadow(color: color.opacity(behind && on ? 0.95 : 0.5), radius: behind && on ? size * 0.8 : size * 0.35)
            .opacity(behind && !on ? 0.45 : 1)
            .onAppear { blink() }
            .onChange(of: behind) { _, _ in blink() }
            .onChange(of: motionPaused) { _, _ in blink() }
            .accessibilityLabel(PaceRing.word(tier, met: met))
    }

    private func blink() {
        // Setting `on` without an animation also ends a running repeatForever.
        guard behind, !reduceMotion, !motionPaused else { on = false; return }
        withAnimation(.easeInOut(duration: 1.1).repeatForever(autoreverses: true)) { on = true }
    }
}
