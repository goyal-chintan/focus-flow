import SwiftUI

/// Idle popover, top (restored 6 Nov 2026): the pace ring with time to go, then a due or upcoming
/// plan. The coach's hook, the lever's reasoning and the other-projects line stay out: the coach
/// speaks in its panel, and "Working on" below holds the next step.
struct PopoverGoalHero: View {
    @Environment(TimerViewModel.self) private var timerVM

    var body: some View {
        TimelineView(.everyMinute) { context in
            content(now: context.date)
        }
    }

    private func content(now: Date) -> some View {
        let _ = (timerVM.todayFocusTime, timerVM.dayTargetsRevision)
        let goal = timerVM.dailyGoal(now: now)
        let done = timerVM.goalProgressSeconds(now: now)
        let tier = timerVM.goalPacing(now: now).tier
        let met = goal.seconds > 0 && done >= goal.seconds
        return VStack(spacing: 12) {
            PaceRing(
                done: done,
                target: goal.seconds,
                tier: tier,
                size: 144,
                lineWidth: 6,
                showsTime: false,
                showsDial: true,
                centerTitle: met ? nil : FFFormat.duration(goal.seconds - done),
                centerSubtitle: met ? nil : "to go"
            )
            HStack(spacing: 6) {
                Text(goal.label)
                    .font(.system(size: 11, weight: .semibold, design: .rounded))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                if met || tier != .unknown {
                    Text("·")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(.tertiary)
                    PaceDot(tier: tier, met: met, size: 7)
                    Text(PopoverGoalHero.paceLine(tier, met: met))
                        .font(.system(size: 11, weight: .medium, design: .rounded))
                        .foregroundStyle(met ? FFPalette.goal : .secondary)
                        .lineLimit(1)
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 5)
            .background(Capsule().fill(Color.primary.opacity(0.05)))
            .overlay(Capsule().strokeBorder(Color.primary.opacity(0.08), lineWidth: 0.5))
            PopoverPlanStrip()
        }
        .frame(maxWidth: .infinity)
        .padding(.top, 2)
        .padding(.bottom, 2)
        .accessibilityIdentifier("popover.goalHero")
    }

    /// "YOUR #1 TODAY", "OWN WORK TODAY", "FOCUS TODAY".
    static func eyebrow(_ scope: GoalScope) -> String {
        switch scope {
        case .project: "YOUR #1 TODAY"
        case .ownWork: "OWN WORK TODAY"
        case .allFocus: "FOCUS TODAY"
        }
    }

    static func paceLine(_ tier: CoachGoalPacing.Tier, met: Bool) -> String {
        if met { return "Goal met" }
        switch tier {
        case .goalMet: return "Goal met"
        case .onTrack: return "On pace"
        case .nudge: return "Behind pace"
        case .atRisk: return "At risk today"
        case .unknown: return ""
        }
    }
}
