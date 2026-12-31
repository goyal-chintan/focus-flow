import XCTest
@testable import FocusFlow

/// Finding a task inside a goal (1 Jan 2027).
final class GoalTaskSearchTests: XCTestCase {
    private let calendar = Calendar.current
    private lazy var today = calendar.startOfDay(for: Date(timeIntervalSince1970: 1_800_000_000))
    private func day(_ n: Int) -> Date { calendar.date(byAdding: .day, value: n, to: today)! }

    func testEveryWordMustAppearInAnyOrderIgnoringCaseAndAccents() {
        XCTAssertTrue(GoalTaskSearch.matches("JOIN practice — SQL set 3", query: "sql join"))
        XCTAssertTrue(GoalTaskSearch.matches("Résumé review", query: "RESUME"))
        XCTAssertFalse(GoalTaskSearch.matches("JOIN practice", query: "sql join"), "every word must match")
        XCTAssertTrue(GoalTaskSearch.matches("Anything", query: "   "), "a blank search matches everything")
        XCTAssertEqual(GoalTaskSearch.terms("  Two   words "), ["two", "words"])
    }

    func testFilterKeepsOrderAndReturnsAllForABlankQuery() {
        let titles = ["Two Sum", "LRU cache", "Two pointers drill"]
        XCTAssertEqual(GoalTaskSearch.filter(titles, query: "two", title: { $0 }), ["Two Sum", "Two pointers drill"])
        XCTAssertEqual(GoalTaskSearch.filter(titles, query: "", title: { $0 }), titles)
    }

    func testGoalTasksAreThisGoalsOnlyOpenFirstAndOneCopyPerReminder() {
        let mine = UUID(), other = UUID()
        func task(_ title: String, _ n: Int, result: UUID?, done: Bool = false, reminder: String? = nil) -> DailyTask {
            let task = DailyTask(title: title, day: day(n), keyResultID: result)
            task.isDone = done
            task.doneAt = done ? day(n) : nil
            task.reminderID = reminder
            return task
        }
        let tasks = [
            task("SQL window functions", -2, result: mine, reminder: "r1"),   // carried copy…
            task("SQL window functions", 0, result: mine, reminder: "r1"),    // …latest copy
            task("SQL joins", 1, result: mine),
            task("SQL basics", -3, result: mine, done: true),
            task("SQL for another goal", 0, result: other),
            task("Unlinked SQL", 0, result: nil),
        ]
        let all = GoalTaskSearch.goalTasks(tasks, keyResultIDs: [mine], query: "")
        XCTAssertEqual(all.map(\.title), ["SQL window functions", "SQL joins", "SQL basics"])
        XCTAssertEqual(all.first?.day, day(0), "a carried-over reminder shows its latest copy")

        let found = GoalTaskSearch.goalTasks(tasks, keyResultIDs: [mine], query: "join")
        XCTAssertEqual(found.map(\.title), ["SQL joins"])
        XCTAssertTrue(GoalTaskSearch.goalTasks(tasks, keyResultIDs: [mine], query: "another").isEmpty,
                      "another goal's tasks never show in this goal's search")
    }

    @MainActor
    func testDayLabels() {
        let open = DailyTask(title: "x", day: calendar.startOfDay(for: Date()))
        XCTAssertEqual(GoalTasksSearchSection.dayLabel(open), "Today")
        let done = DailyTask(title: "y", day: calendar.startOfDay(for: Date()))
        done.isDone = true
        done.doneAt = Date()
        XCTAssertEqual(GoalTasksSearchSection.dayLabel(done), "Done today")
    }
}
