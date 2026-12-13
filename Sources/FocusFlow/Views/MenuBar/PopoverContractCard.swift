import SwiftUI

/// Idle popover: voluntary evening plan and progress.
struct PopoverContractCard: View {
    let card: ContractCardState
    var onCommit: () -> Void = {}

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: card.isProtectedNow ? "shield.lefthalf.filled" : "signature")
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(card.isProtectedNow && !card.isControl ? FFPalette.atRisk : FFPalette.goal)
                .frame(width: 18)
                .padding(.top, 1)
            VStack(alignment: .leading, spacing: 4) {
                Text(card.title)
                    .font(.system(size: 13, weight: .semibold, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(.primary)
                Text(card.detail)
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                Text(card.progress)
                    .font(.system(size: 11, weight: .medium, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(.tertiary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.85)
                if card.needsCommit {
                    Button("Commit", action: onCommit)
                        .buttonStyle(.glassProminent)
                        .buttonBorderShape(.capsule)
                        .controlSize(.small)
                        .padding(.top, 2)
                        .accessibilityHint("Tracks tonight's planned blocks without blocking apps")
                }
            }
            Spacer(minLength: 0)
        }
        .padding(.vertical, 10)
        .padding(.horizontal, 12)
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(FFPalette.rowHover))
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("popover.contractCard")
    }
}
