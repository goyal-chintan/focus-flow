import XCTest
import SwiftData
@testable import FocusFlow

/// Finding a task inside a goal (1 Jan 2027), and the carry-over rules it relies on.
@MainActor
final class GoalTaskSearchTests: XCTestCase {
    private var container: ModelContainer?
    private let calendar = Calendar.current
    private var today: Date { calendar.startOfDay(for: Date()) }
    private func day(_ n: Int) -> Date { calendar.date(byAdding: .day, value: n, to: today)! }

    private func task(_ title: String, _ n: Int, result: UUID?, done: Bool = false, reminder: String? = nil,
                      from parent: DailyTask? = nil) -> DailyTask {
        let task = DailyTask(title: title, day: day(n), keyResultID: result)
        task.isDone = done
        task.doneAt = done ? day(n).addingTimeInterval(3600) : nil
        task.reminderID = reminder
        task.carriedFromID = parent?.id
        return task
    }

    // MARK: Matching

    func testEveryWordMustAppearInAnyOrderIgnoringCaseAndAccents() {
        XCTAssertTrue(GoalTaskSearch.matches("JOIN practice — SQL set 3", query: "sql join"))
        XCTAssertTrue(GoalTaskSearch.matches("Résumé review", query: "RESUME"))
        XCTAssertFalse(GoalTaskSearch.matches("JOIN practice", query: "sql join"), "every word must match")
        XCTAssertTrue(GoalTaskSearch.matches("Anything", query: "   "), "a blank search matches everything")
        XCTAssertEqual(GoalTaskSearch.terms("  Two   words "), ["Two", "words"])
    }

    func testFilterKeepsOrderAndReturnsAllForABlankQuery() {
        let titles = ["Two Sum", "LRU cache", "Two pointers drill"]
        XCTAssertEqual(GoalTaskSearch.filter(titles, query: "two", title: { $0 }), ["Two Sum", "Two pointers drill"])
        XCTAssertEqual(GoalTaskSearch.filter(titles, query: "", title: { $0 }), titles)
    }

    // MARK: One row per task

    func testOnlyThisGoalsTasksOpenFirstThenDone() {
        let mine = UUID(), other = UUID()
        let tasks = [
            task("SQL joins", 1, result: mine),
            task("SQL basics", -3, result: mine, done: true),
            task("SQL windows", 0, result: mine),
            task("SQL for another goal", 0, result: other),
            task("Unlinked SQL", 0, result: nil),
        ]
        XCTAssertEqual(GoalTaskSearch.goalTasks(tasks, keyResultIDs: [mine]).map(\.title), ["SQL windows", "SQL joins", "SQL basics"])
        XCTAssertEqual(GoalTaskSearch.goalTasks(tasks, keyResultIDs: [mine], query: "join").map(\.title), ["SQL joins"])
        XCTAssertTrue(GoalTaskSearch.goalTasks(tasks, keyResultIDs: [mine], query: "another").isEmpty,
                      "another goal's tasks never show in this goal's search")
    }

    func testACarriedOverTaskWithoutAReminderShowsOnceAsItsLatestCopy() {
        let mine = UUID()
        let monday = task("Two Sum", -2, result: mine)
        let tuesday = task("Two Sum", -1, result: mine, from: monday)
        let wednesday = task("Two Sum", 0, result: mine, from: tuesday)
        let shown = GoalTaskSearch.goalTasks([monday, tuesday, wednesday], keyResultIDs: [mine])
        XCTAssertEqual(shown.map(\.id), [wednesday.id], "the replaced open copies can't be ticked by mistake")
        XCTAssertEqual(DailyTaskPlanner.supersededOpenIDs([monday, tuesday, wednesday]), [monday.id, tuesday.id])
    }

    func testADoneOldCopyStaysBesideItsOpenNewerCopy() {
        let mine = UUID()
        let old = task("Two Sum", -1, result: mine, done: true)
        let newer = task("Two Sum", 0, result: mine, from: old)
        let shown = GoalTaskSearch.goalTasks([old, newer], keyResultIDs: [mine])
        XCTAssertEqual(shown.map(\.id), [newer.id, old.id], "done is logged progress: never hidden")
    }

    func testReminderCopiesKeepTheLatestOpenOneAndEveryDoneOne() {
        let mine = UUID()
        let doneLastWeek = task("Read DDIA ch.3", -7, result: mine, done: true, reminder: "r1")
        let openYesterday = task("Read DDIA ch.3", -1, result: mine, reminder: "r1")
        let openToday = task("Read DDIA ch.3", 0, result: mine, reminder: "r1")
        let shown = GoalTaskSearch.goalTasks([doneLastWeek, openYesterday, openToday], keyResultIDs: [mine])
        XCTAssertEqual(shown.map(\.id), [openToday.id, doneLastWeek.id])
    }

    func testTiesKeepAStableOrder() {
        let mine = UUID()
        let a = task("A", 0, result: mine)
        let b = task("B", 0, result: mine)
        b.createdAt = a.createdAt.addingTimeInterval(1)
        XCTAssertEqual(GoalTaskSearch.goalTasks([b, a], keyResultIDs: [mine]).map(\.title), ["A", "B"])
        XCTAssertEqual(GoalTaskSearch.goalTasks([a, b], keyResultIDs: [mine]).map(\.title), ["A", "B"])
    }

    // MARK: Pacing counts a carried task once

    func testACarriedTaskIsPlannedOnceOnItsFirstDay() {
        let mine = UUID()
        let monday = task("Two Sum", -2, result: mine)
        let tuesday = task("Two Sum", -1, result: mine, from: monday)
        let wednesday = task("Two Sum", 0, result: mine, from: tuesday)
        let other = task("LRU", 1, result: mine)
        let planned = DailyTaskPlanner.plannedOnce([monday, tuesday, wednesday, other]).sorted { $0.day < $1.day }
        XCTAssertEqual(planned.map(\.day), [day(-2), day(1)])
        XCTAssertEqual(planned.map(\.amount), [1, 1])
    }

    /// A task that slipped `carriedDays` days and sits on today's list: behind by 1, today aims at
    /// it (count row and lever), ticking it puts the goal on schedule, and tomorrow it stays there.
    private func assertCarriedTaskPacing(carriedDays: Int, file: StaticString = #filePath, line: UInt = #line) throws {
        let (vm, context) = try makeVM()
        let goal = ProjectGoal(title: "Interview-ready", projectID: nil, startDate: day(-5), deadline: day(20))
        let result = GoalKeyResult(title: "LeetCode", kind: .count, target: 10)
        context.insert(goal)
        context.insert(result)
        goal.keyResults = [result]
        var copy = task("Two Sum", -carriedDays, result: result.id)
        context.insert(copy)
        for n in stride(from: -carriedDays + 1, through: 0, by: 1) {
            let next = task("Two Sum", n, result: result.id, from: copy)
            context.insert(next)
            copy = next
        }
        let todaysCopy = copy
        try context.save()
        let now = today.addingTimeInterval(10 * 3600)
        func pace(at time: Date) throws -> KeyResultPace {
            GoalPacing.pace(target: 10, done: result.done, start: goal.startDate, deadline: goal.deadline, now: time,
                            schedule: GoalDataBuilder.schedules([goal], now: time)[result.id])
        }

        let schedule = try XCTUnwrap(GoalDataBuilder.schedules([goal], now: now)[result.id], file: file, line: line)
        XCTAssertEqual(schedule.planned(before: today), 1, "planned once, not once per copy", file: file, line: line)
        XCTAssertEqual(GoalDataBuilder.todayCounts(goal, now: now)[result.id]?.aim, 1, "today aims at the carried copy", file: file, line: line)
        XCTAssertTrue(GoalDataBuilder.levers([goal], now: now).contains { $0.id == result.id }, "and offers its lever", file: file, line: line)
        XCTAssertEqual(GoalPlainLanguage.measureCaption(try pace(at: now)), "1 behind schedule · 1 planned today", file: file, line: line)

        vm.setDailyTask(todaysCopy, done: true, now: now)
        XCTAssertEqual(try pace(at: now).status, .onTrack, "ticking today's copy clears it", file: file, line: line)
        XCTAssertEqual(GoalDataBuilder.todayCounts(goal, now: now)[result.id], TodayCount(done: 1, aim: 1), file: file, line: line)

        let tomorrow = now.addingTimeInterval(86_400)
        let next = task("LRU cache", 1, result: result.id)   // keeps the number scheduled tomorrow
        context.insert(next)
        try context.save()
        XCTAssertNotEqual(try pace(at: tomorrow).status, .behind, "and it isn't behind again the next day", file: file, line: line)
    }

    func testATaskCarriedOneDayPacesLikeBefore() throws { try assertCarriedTaskPacing(carriedDays: 1) }

    func testATaskCarriedTwiceIsBehindOnceAndClearsWithTodaysCopy() throws { try assertCarriedTaskPacing(carriedDays: 2) }

    func testTheDaysAimFollowsTheDaysListWhileBehindFollowsTheFirstDay() throws {
        let schedule = try XCTUnwrap(KeyResultSchedule(tasks: [(day: day(-2), amount: 1)],
                                                       dayTasks: [(day: day(0), amount: 1)], today: Date()))
        XCTAssertEqual(schedule.planned(before: today), 1)
        XCTAssertEqual(schedule.planned(on: today), 1)
        XCTAssertNil(KeyResultSchedule(tasks: [(day: day(-2), amount: 1)], today: Date()), "nothing on today's list or later")
    }

    // MARK: Ticking from a goal's list: one entry, undoable, however old

    func testTickFromTheGoalListLogsOnceAndUndoWorksOnAnOldTask() throws {
        let (vm, context) = try makeVM()
        let goal = ProjectGoal(title: "Interview-ready", projectID: nil, startDate: day(-30), deadline: day(20))
        let result = GoalKeyResult(title: "LeetCode", kind: .count, target: 60)
        context.insert(goal)
        context.insert(result)
        goal.keyResults = [result]
        let old = task("Merge intervals", -12, result: result.id)
        context.insert(old)
        try context.save()

        vm.advanceDailyTask(old, now: Date())
        XCTAssertTrue(old.isDone)
        XCTAssertEqual(try context.fetch(FetchDescriptor<GoalProgressEntry>()).count, 1)
        XCTAssertEqual(vm.dailyTaskReceipt?.taskID, old.id, "the goal list's banner has a receipt to show")
        vm.undoDailyTaskReceipt()
        XCTAssertFalse(old.isDone, "undo finds a task older than 8 days")
        XCTAssertEqual(try context.fetch(FetchDescriptor<GoalProgressEntry>()).count, 0)
    }

    // MARK: Labels

    func testPickedLine() {
        XCTAssertEqual(GoalTaskPickerSheet.pickedLine(picked: 3, hiddenPicked: 0, matches: nil, total: 40), "3 picked")
        XCTAssertEqual(GoalTaskPickerSheet.pickedLine(picked: 3, hiddenPicked: 0, matches: 2, total: 40), "3 picked · 2 of 40 match")
        XCTAssertEqual(GoalTaskPickerSheet.pickedLine(picked: 3, hiddenPicked: 1, matches: 2, total: 40),
                       "3 picked (1 hidden by search) · 2 of 40 match")
    }

    func testDayLabels() {
        let now = day(0).addingTimeInterval(12 * 3600)
        func label(_ n: Int, done: Bool = false) -> String {
            GoalTasksSearchSection.dayLabel(task("x", n, result: nil, done: done), now: now)
        }
        XCTAssertEqual(label(0), "Today")
        XCTAssertEqual(label(0, done: true), "Done today")
        XCTAssertEqual(label(1), "Tomorrow")
        XCTAssertEqual(label(-1), "Yesterday")
        XCTAssertEqual(label(-1, done: true), "Done yesterday")
        XCTAssertTrue(label(-5, done: true).hasPrefix("Done "))
        XCTAssertFalse(label(5).hasPrefix("Done"))
    }

    // MARK: Fixture

    private func makeVM() throws -> (TimerViewModel, ModelContext) {
        let schema = Schema([
            Project.self, FocusSession.self, AppSettings.self, TimeSplit.self, BlockProfile.self, AppUsageRecord.self,
            AppUsageEntry.self, TaskIntent.self, CoachInterruption.self, InterventionAttempt.self, BreakLearningEvent.self,
            IdleDistractionItem.self, WeeklyPriority.self, PlannedBlock.self, ProjectGoal.self, GoalKeyResult.self,
            GoalProgressEntry.self, DailyTask.self,
        ])
        let container = try ModelContainer(for: schema, configurations: ModelConfiguration(schema: schema, isStoredInMemoryOnly: true))
        self.container = container
        let context = container.mainContext
        let settings = AppSettings()
        context.insert(settings)
        try context.save()
        let vm = TimerViewModel()
        vm.systemIdleSecondsProvider = { 0 }
        vm.coachExploreSizes = false
        vm.configureForEvidence(modelContext: context, settings: settings)
        return (vm, context)
    }
}
