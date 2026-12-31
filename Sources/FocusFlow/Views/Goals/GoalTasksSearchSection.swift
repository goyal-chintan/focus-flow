import SwiftData
import SwiftUI

/// The search box used by the goal card and the reminders picker: a magnifying glass, the field
/// and a clear button (30 pt target). Esc clears it.
struct GoalTaskSearchField: View {
    @Binding var text: String
    var prompt: String = "Search tasks"

    var body: some View {
        HStack(spacing: FFSpace.s) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)
            TextField("Search", text: $text, prompt: Text(prompt))
                .textFieldStyle(.plain)
                .labelsHidden()
                .onExitCommand { text = "" }
                .accessibilityIdentifier("goals.taskSearch")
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
}

/// "Tasks in this goal" on a goal card (1 Jan 2027): every task and reminder counting toward the
/// goal's numbers, with a search. Open ones first; the list shows a few until you search or ask
/// for all. Ticking goes through the same task ops as Today, so the goal and the task keep one count.
struct GoalTasksSearchSection: View {
    let goal: ProjectGoal

    @Environment(TimerViewModel.self) private var timerVM
    @Query(filter: #Predicate<DailyTask> { $0.keyResultID != nil },
           sort: [SortDescriptor(\DailyTask.day), SortDescriptor(\DailyTask.order)])
    private var linkedTasks: [DailyTask]

    @State private var searchText: String
    @State private var showAll = false

    /// `initialQuery` is for captures and previews; the card starts with an empty search.
    init(goal: ProjectGoal, initialQuery: String = "") {
        self.goal = goal
        _searchText = State(initialValue: initialQuery)
    }

    static let collapsedCount = 5

    private var resultTitles: [UUID: String] {
        Dictionary(goal.keyResults.map { ($0.id, $0.title) }, uniquingKeysWith: { first, _ in first })
    }

    var body: some View {
        let ids = Set(resultTitles.keys)
        let all = GoalTaskSearch.goalTasks(linkedTasks, keyResultIDs: ids, query: "")
        if !all.isEmpty {
            let searching = !GoalTaskSearch.terms(searchText).isEmpty
            let matches = searching ? GoalTaskSearch.goalTasks(linkedTasks, keyResultIDs: ids, query: searchText) : all
            let visible = searching || showAll ? matches : Array(matches.prefix(Self.collapsedCount))
            VStack(alignment: .leading, spacing: FFSpace.s) {
                HStack {
                    Text("Tasks in this goal").ffText(.headline)
                    Text(searching ? "\(matches.count) of \(all.count)" : "\(all.filter { !$0.isDone }.count) open · \(all.count) in all")
                        .ffText(.caption)
                        .monospacedDigit()
                    Spacer(minLength: 0)
                }
                GoalTaskSearchField(text: $searchText, prompt: "Search \(all.count) tasks in \(goal.title)")
                if matches.isEmpty {
                    Text("No task here matches “\(searchText.trimmingCharacters(in: .whitespaces))”.")
                        .ffText(.caption)
                        .frame(minHeight: 30)
                } else {
                    VStack(spacing: 2) {
                        ForEach(visible) { task in row(task) }
                    }
                }
                if !searching && matches.count > Self.collapsedCount {
                    Button(showAll ? "Show fewer" : "Show all \(matches.count)") {
                        withAnimation(FFAnimation.control) { showAll.toggle() }
                    }
                    .buttonStyle(.link)
                }
            }
            .accessibilityIdentifier("goals.tasks")
        }
    }

    private func row(_ task: DailyTask) -> some View {
        let resultTitle = task.keyResultID.flatMap { resultTitles[$0] }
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
                if let resultTitle, goal.keyResults.count > 1 {
                    Label(resultTitle, systemImage: "target").labelStyle(.titleAndIcon).ffText(.caption).lineLimit(1)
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
    static func dayLabel(_ task: DailyTask, calendar: Calendar = .current) -> String {
        let date = task.isDone ? (task.doneAt ?? task.day) : task.day
        if calendar.isDateInToday(date) { return task.isDone ? "Done today" : "Today" }
        if calendar.isDateInTomorrow(date) { return "Tomorrow" }
        if calendar.isDateInYesterday(date) { return task.isDone ? "Done yesterday" : "Yesterday" }
        let label = date.formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated))
        return task.isDone ? "Done \(label)" : label
    }
}
