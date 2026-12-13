import SwiftUI

/// Optional popover plan. Existing redirect and replacement preferences are left untouched.
struct ContractSettingsSection: View {
    @Environment(TimerViewModel.self) private var timerVM
    @State private var terms: CoachContract.Terms?
    @State private var evidence: String = ""

    var body: some View {
        Section {
            if let binding = termsBinding {
                Toggle("Show evening plan in the menu bar popover", isOn: binding.enabled)
                Stepper(value: blockCount(binding), in: 1...3) {
                    LabeledContent("Blocks a night", value: "\(binding.wrappedValue.blocks.count)")
                }
                Picker("Block length", selection: blockMinutes(binding)) {
                    ForEach([15, 25, 50], id: \.self) { Text("\($0) min").tag($0) }
                }
                DatePicker("First block", selection: firstStart(binding), displayedComponents: .hourAndMinute)
                LabeledContent("Planned time including lead-in", value: protectedText(binding.wrappedValue))
                HStack {
                    Text(evidence).font(.caption).foregroundStyle(.secondary)
                    Spacer()
                    Button("Use my history") {
                        timerVM.resetContractTermsFromHistory()
                        load()
                    }
                }
            } else {
                Text("Needs one active project.").foregroundStyle(.secondary)
            }
        } header: {
            Text("Evening plan")
        } footer: {
            Text("With Help me start on, click Commit in the popover to track tonight’s plan. Nothing is committed automatically. The plan never blocks apps or redirects tabs.")
                .foregroundStyle(.secondary)
        }
        .onAppear(perform: load)
    }

    private func load() {
        terms = timerVM.contractTerms()
        if let project = timerVM.contractProject() {
            evidence = timerVM.deriveContractDefaults(project: project).evidence
        }
    }

    private var termsBinding: Binding<CoachContract.Terms>? {
        guard terms != nil else { return nil }
        return Binding(
            get: { terms ?? CoachContract.Terms(blocks: []) },
            set: { newValue in
                terms = newValue
                timerVM.setContractTerms(newValue)
            }
        )
    }

    private func blockCount(_ binding: Binding<CoachContract.Terms>) -> Binding<Int> {
        Binding(
            get: { binding.wrappedValue.blocks.count },
            set: { count in binding.wrappedValue.blocks = Self.blocks(first: binding.wrappedValue.blocks.first, count: count) }
        )
    }

    private func blockMinutes(_ binding: Binding<CoachContract.Terms>) -> Binding<Int> {
        Binding(
            get: { binding.wrappedValue.blocks.first?.minutes ?? 25 },
            set: { minutes in
                var first = binding.wrappedValue.blocks.first ?? .init(startMinute: 22 * 60, minutes: minutes)
                first.minutes = minutes
                binding.wrappedValue.blocks = Self.blocks(first: first, count: max(1, binding.wrappedValue.blocks.count))
            }
        )
    }

    private func firstStart(_ binding: Binding<CoachContract.Terms>) -> Binding<Date> {
        Binding(
            get: {
                let minute = binding.wrappedValue.blocks.first?.startMinute ?? 22 * 60
                return Calendar.current.date(bySettingHour: minute / 60, minute: minute % 60, second: 0, of: Date()) ?? Date()
            },
            set: { date in
                let parts = Calendar.current.dateComponents([.hour, .minute], from: date)
                var first = binding.wrappedValue.blocks.first ?? .init(startMinute: 0, minutes: 25)
                first.startMinute = (parts.hour ?? 22) * 60 + (parts.minute ?? 0)
                binding.wrappedValue.blocks = Self.blocks(first: first, count: max(1, binding.wrappedValue.blocks.count))
            }
        )
    }

    /// Back-to-back blocks with a 5-minute break.
    static func blocks(first: CoachContract.Block?, count: Int) -> [CoachContract.Block] {
        let first = first ?? .init(startMinute: 22 * 60, minutes: 25)
        return (0..<count).map { index in
            .init(startMinute: (first.startMinute + index * (first.minutes + 5)) % 1440, minutes: first.minutes)
        }
    }

    private func protectedText(_ terms: CoachContract.Terms) -> String {
        guard let first = terms.blocks.first, let last = terms.blocks.last else { return "—" }
        return "\(CoachContract.clock(first.startMinute - terms.leadMinutes)) – \(CoachContract.clock(last.startMinute + last.minutes))"
    }
}
