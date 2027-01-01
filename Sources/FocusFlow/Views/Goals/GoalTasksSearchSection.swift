import SwiftData
import SwiftUI

/// The search box used by the goal card and the reminders picker: a magnifying glass, the field
/// and a clear button (30 pt target). Esc clears a non-empty search; on an empty one it falls
/// through, so a sheet still closes.
struct GoalTaskSearchField: View {
    @Binding var text: String
    var prompt: String = "Search tasks"
    var identifier: String = "goals.taskSearch"
    var focused: FocusState<Bool>.Binding?

    var body: some View {
        HStack(spacing: FFSpace.s) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)
            field
            if !text.isEmpty {
                Button { text = "" } label: {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundStyle(.tertiary)
                        .frame(width: 30, height: 30)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help("Clear search")
                .accessibilityLabel("Clear search")
            }
        }
        .padding(.leading, FFSpace.m)
        .frame(minHeight: 30)
        .glassEffect(.regular, in: RoundedRectangle(cornerRadius: 8))
    }

    @ViewBuilder
    private var field: some View {
        let base = TextField("Search", text: $text, prompt: Text(prompt))
            .textFieldStyle(.plain)
            .labelsHidden()
            .onKeyPress(.escape) {
                guard !text.isEmpty else { return .ignored }
                text = ""
                return .handled
            }
            .accessibilityIdentifier(identifier)
        if let focused { base.focused(focused) } else { base }
    }
}

/// "Tasks in this goal" on a goal card (1 Jan 2027): every task and reminder counting toward the
/// goal's numbers, one row each (replaced carry-over copies left out), with a search. Open ones
/// first; a few until you search or ask for all. Ticking goes through the same task ops as Today
/// and shows the same receipt with Undo, so the goal and the task keep one count.
struct GoalTasksSearchSection: View {
    let goal: ProjectGoal
    /// Bumped by the card's search button: focus the field.
    var focusRequest: Int = 0

    @Environment(TimerViewModel.self) private var timerVM
    @Query(filter: #Predicate<DailyTask> { $0.keyResultID != nil },
           sort: [SortDescriptor(\DailyTask.day), SortDescriptor(\DailyTask.order)])
    private var linkedTasks: [DailyTask]

    @State private var searchText: String
    @State private var showAll = false
    @FocusState private var searchFocused: Bool

    static let collapsedCount = 5

    /// `initialQuery` is for captures and previews; the card starts with an empty search.
    init(goal: ProjectGoal, focusRequest: Int = 0, initialQuery: String = "") {
        self.goal = goal
        self.focusRequest = focusRequest
        _searchText = State(initialValue: initialQuery)
    }

    private var resultTitles: [UUID: String] {
        Dictionary(goal.keyResults.map { ($0.id, $0.title) }, uniquingKeysWith: { first, _ in first })
    }

    var body: some View {
        let titles = resultTitles
        let all = GoalTaskSearch.goalTasks(linkedTasks, keyResultIDs: Set(titles.keys))
        let terms = GoalTaskSearch.terms(searchText)
        let searching = !terms.isEmpty
        let matches = searching ? all.filter { GoalTaskSearch.matches($0.title, terms: terms) } : all
        let visible = searching || showAll ? matches : Array(matches.prefix(Self.collapsedCount))
        VStack(alignment: .leading, spacing: FFSpace.s) {
            HStack {
                Text("Tasks in this goal").ffText(.headline)
                Text(searching ? "\(matches.count) of \(all.count)" : "\(all.filter { !$0.isDone }.count) open · \(all.count) in all")
                    .ffText(.caption)
                    .monospacedDigit()
                Spacer(minLength: 0)
            }
            if all.isEmpty {
                Text("No tasks count toward this goal yet. Link one from Today or a project's tasks (Link to goal).")
                    .ffText(.caption)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                GoalTaskSearchField(text: $searchText, prompt: "Search \(all.count) tasks in \(goal.title)",
                                    identifier: "goals.taskSearch.\(goal.id.uuidString)", focused: $searchFocused)
                DailyTaskReceiptBanner(taskIDs: Set(all.map(\.id)), compact: true)
                if matches.isEmpty {
                    Text("No task here matches “\(searchText.trimmingCharacters(in: .whitespaces))”.")
                        .ffText(.caption)
                        .frame(minHeight: 30)
                } else {
                    VStack(spacing: 2) {
                        ForEach(visible) { task in row(task, titles: titles) }
                    }
                }
                if !searching && matches.count > Self.collapsedCount {
                    Button(showAll ? "Show fewer" : "Show all \(matches.count)") {
                        withAnimation(FFAnimation.control) { showAll.toggle() }
                    }
                    .buttonStyle(.link)
                    .frame(minHeight: 30)
                    .contentShape(Rectangle())
                }
            }
        }
        .accessibilityIdentifier("goals.tasks")
        .onAppear { if focusRequest > 0 { searchFocused = true } }
        .onChange(of: focusRequest) { _, _ in searchFocused = true }
    }

    private func row(_ task: DailyTask, titles: [UUID: String]) -> some View {
        let resultTitle = task.keyResultID.flatMap { titles[$0] }
        return HStack(spacing: FFSpace.s) {
            DailyTaskControl(task: task, resultTitle: resultTitle, size: 16) {
                withAnimation(.smooth(duration: 0.3)) { timerVM.advanceDailyTask(task, now: Date()) }
            }
            VStack(alignment: .leading, spacing: 1) {
                HStack(spacing: 6) {
                    Text(task.title)
                        .ffText(.body)
                        .strikethrough(task.isDone, color: .secondary)
                        .foregroundStyle(task.isDone ? .secondary : .primary)
                        .lineLimit(2)
                    DailyTaskCountText(task: task)
                    if task.reminderID != nil {
                        Image(systemName: "checklist")
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(.secondary)
                            .accessibilityLabel("From Reminders")
                    }
                }
                if (resultTitle != nil && goal.keyResults.count > 1) || (task.carriedFromID != nil && !task.isDone) {
                    HStack(spacing: FFSpace.s) {
                        if let resultTitle, goal.keyResults.count > 1 {
                            Label(resultTitle, systemImage: "target").labelStyle(.titleAndIcon)
                        }
                        if task.carriedFromID != nil, !task.isDone {
                            Label("Carried over", systemImage: "arrow.uturn.forward")
                        }
                    }
                    .ffText(.caption)
                    .lineLimit(1)
                }
            }
            Spacer(minLength: FFSpace.s)
            Text(Self.dayLabel(task)).ffText(.caption).monospacedDigit()
        }
        .padding(.horizontal, FFSpace.xs)
        .frame(minHeight: 32)
        .ffHoverRow(isSelected: false)
    }

    /// "Today", "Tomorrow", "Yesterday", else "Mon 5 Jan"; a done task shows when it was done.
    static func dayLabel(_ task: DailyTask, now: Date = Date(), calendar: Calendar = .current) -> String {
        let date = task.isDone ? (task.doneAt ?? task.day) : task.day
        let day = calendar.startOfDay(for: date)
        let today = calendar.startOfDay(for: now)
        let offset = calendar.dateComponents([.day], from: today, to: day).day ?? 0
        switch (offset, task.isDone) {
        case (0, false): return "Today"
        case (0, true): return "Done today"
        case (1, _): return "Tomorrow"
        case (-1, false): return "Yesterday"
        case (-1, true): return "Done yesterday"
        default:
            let label = date.formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated))
            return task.isDone ? "Done \(label)" : label
        }
    }
}
