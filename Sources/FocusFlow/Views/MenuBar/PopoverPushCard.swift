import SwiftUI

/// Idle popover: the coach's push under the pace ring (9 Dec 2026). The headline says what is
/// slipping ("X for 12 min. Learning is waiting." / "5 of 180 min today. 175 to go."), the line
/// is something to sit with, and the caption names where the last hour went.
struct PopoverPushCard: View {
    let push: CoachPush
    /// Sensing check only: open Automation settings / hide for today.
    var onFix: (() -> Void)? = nil
    var onHide: (() -> Void)? = nil

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            RoundedRectangle(cornerRadius: 1.5)
                .fill(push.isUrgent ? FFPalette.atRisk : FFPalette.goal)
                .frame(width: 3)
            VStack(alignment: .leading, spacing: 5) {
                Text(push.headline)
                    .font(.system(size: 13, weight: .semibold, design: .rounded))
                    .foregroundStyle(.primary)
                    .fixedSize(horizontal: false, vertical: true)
                Text(push.line)
                    .font(.system(size: 12, weight: .regular, design: .serif))
                    .italic()
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                if let leak = push.leak {
                    Text(leak)
                        .font(.system(size: 11, weight: .medium, design: .rounded))
                        .foregroundStyle(push.isUrgent ? FFPalette.atRisk : .secondary)
                        .lineLimit(1)
                }
                if onFix != nil || onHide != nil {
                    HStack(spacing: 8) {
                        if let onFix {
                            Button("Fix", action: onFix)
                                .buttonStyle(.glassProminent)
                                .buttonBorderShape(.capsule)
                                .controlSize(.small)
                        }
                        if let onHide {
                            Button("Hide today", action: onHide)
                                .buttonStyle(.glass)
                                .buttonBorderShape(.capsule)
                                .controlSize(.small)
                        }
                    }
                    .padding(.top, 2)
                }
            }
            Spacer(minLength: 0)
        }
        .padding(.vertical, 10)
        .padding(.horizontal, 12)
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(FFPalette.rowHover))
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("popover.pushCard")
    }
}
