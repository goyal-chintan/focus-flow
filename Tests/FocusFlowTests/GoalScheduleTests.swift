import XCTest
@testable import FocusFlow

/// Numbers paced by their scheduled daily tasks (14 Dec 2026): today's aim is today's tasks, and
/// behind means an earlier day's task is still open, not that an even spread says so.
final class GoalScheduleTests: XCTestCase {
    private let calendar = Calendar.current
    private lazy var monday = calendar.startOfDay(for: Date(timeIntervalSince1970: 1_800_000_000))
    private func day(_ n: Int, hour: Int = 10) -> Date {
        calendar.date(byAdding: .hour, value: hour, to: calendar.date(byAdding: .day, value: n, to: monday)!)!
    }
    private func midnight(_ n: Int) -> Date { calendar.date(byAdding: .day, value: n, to: monday)! }

    /// Ten SQL questions: two on day 0, one on each of days 1…8.
    private func sqlSchedule(today: Date) -> KeyResultSchedule? {
        let tasks = [(midnight(0), 1.0), (midnight(0), 1.0)] + (1...8).map { (midnight($0), 1.0) }
        return KeyResultSchedule(tasks: tasks.map { (day: $0.0, amount: $0.1) }, today: today)
    }

    private func input(done: Double, doneToday: Double = 0, schedule: KeyResultSchedule?) -> DailyLevers.KeyResultInput {
        DailyLevers.KeyResultInput(
            id: UUID(), title: "SQL queries passed", unit: nil, target: 10, done: done, doneToday: doneToday,
            goalTitle: "Pass the gate", projectID: nil, start: midnight(0), deadline: midnight(20), schedule: schedule
        )
    }

    func testAScheduleNeedsATaskTodayOrLater() {
        XCTAssertNil(KeyResultSchedule(tasks: [(day: midnight(0), amount: 1)], today: day(1)),
                     "old one-off tasks never switch a number over to scheduled pacing")
        let schedule = KeyResultSchedule(tasks: [(day: day(0, hour: 15), amount: 1), (day: midnight(2), amount: 3)], today: day(1))
        XCTAssertEqual(schedule?.planned(before: midnight(1)), 1, "a task counts on its calendar day, whatever the hour")
        XCTAssertEqual(schedule?.planned(on: midnight(2)), 3)
        XCTAssertEqual(schedule?.planned(on: midnight(1)), 0)
    }

    func testDayOneIsOnScheduleWithTodaysTasksAsTheAim() {
        let now = day(0)
        let pace = GoalPacing.pace(target: 10, done: 0, start: midnight(0), deadline: midnight(20), now: now,
                                   schedule: sqlSchedule(today: now))
        XCTAssertEqual(pace.status, .onTrack, "nothing was planned before today, so nothing is late")
        XCTAssertEqual(pace.scheduledToday, 2)
        XCTAssertEqual(GoalPlainLanguage.measureCaption(pace), "On schedule · 2 planned today")
        XCTAssertEqual(DailyLevers.todayAim(input(done: 0, schedule: sqlSchedule(today: now)), now: now), 2)
        XCTAssertEqual(
            GoalPlainLanguage.verdict(status: .onTrack, measures: [("SQL queries passed", pace)], start: midnight(0), deadline: midnight(20)),
            "On schedule. Today: 2 for SQL queries passed."
        )
    }

    func testBehindOnlyWhenAnEarlierTaskIsStillOpen() {
        let now = day(2)
        let schedule = sqlSchedule(today: now)
        let late = GoalPacing.pace(target: 10, done: 1, start: midnight(0), deadline: midnight(20), now: now, schedule: schedule)
        XCTAssertEqual(late.status, .behind)
        XCTAssertEqual(GoalPlainLanguage.measureCaption(late), "2 behind schedule · 1 planned today")
        XCTAssertEqual(
            GoalPlainLanguage.verdict(status: .behind, measures: [("SQL", late)], start: midnight(0), deadline: midnight(20)),
            "Behind schedule by 2 on SQL. Do the missed tasks first, then today's."
        )
        let onTime = GoalPacing.pace(target: 10, done: 3, start: midnight(0), deadline: midnight(20), now: now, schedule: schedule)
        XCTAssertEqual(onTime.status, .onTrack)
        let early = GoalPacing.pace(target: 10, done: 4, start: midnight(0), deadline: midnight(20), now: now, schedule: schedule)
        XCTAssertEqual(early.status, .ahead)
    }

    func testANumberWithNothingPlannedTodayOffersNoLever() {
        let now = day(9)  // the last SQL task was day 8; add a later one so the schedule still exists
        let tasks = [(day: midnight(0), amount: 1.0)] + (1...8).map { (day: midnight($0), amount: 1.0) } + [(day: midnight(12), amount: 1.0)]
        let schedule = KeyResultSchedule(tasks: tasks, today: now)
        XCTAssertEqual(DailyLevers.todayAim(input(done: 10 - 1, schedule: schedule), now: now), 0)
        XCTAssertTrue(DailyLevers.levers([input(done: 9, schedule: schedule)], now: now).isEmpty,
                      "no task today means no 'From your goals' chip for this number")
        let pace = GoalPacing.pace(target: 10, done: 10 - 1, start: midnight(0), deadline: midnight(20), now: now, schedule: schedule)
        XCTAssertEqual(
            GoalPlainLanguage.verdict(status: .onTrack, measures: [("SQL", pace)], start: midnight(0), deadline: midnight(20)),
            "On schedule. Nothing planned for today."
        )
    }

    func testTodaysLeverFollowsTodaysTasks() {
        let now = day(0)
        let levers = DailyLevers.levers([input(done: 1, doneToday: 1, schedule: sqlSchedule(today: now))], now: now)
        XCTAssertEqual(levers.map(\.action), ["SQL queries passed: 1 of 2 today"])
        XCTAssertTrue(DailyLevers.levers([input(done: 2, doneToday: 2, schedule: sqlSchedule(today: now))], now: now).isEmpty,
                      "today's tasks are done, so the number asks for nothing more")
    }

    func testAGoalWithScheduledNumbersIsBehindOnlyWhenOneIs() {
        let now = day(2)
        let schedule = sqlSchedule(today: now)
        let onTime = GoalPacing.summary(keyResults: [(10, 3)], start: midnight(0), deadline: midnight(20), now: now, schedules: [schedule])
        XCTAssertEqual(onTime.status, .onTrack)
        let late = GoalPacing.summary(keyResults: [(10, 1)], start: midnight(0), deadline: midnight(20), now: now, schedules: [schedule])
        XCTAssertEqual(late.status, .behind)
    }

    func testUnscheduledNumbersKeepTheEvenPace() {
        let now = day(10)
        let plain = GoalPacing.pace(target: 10, done: 0, start: midnight(0), deadline: midnight(20), now: now)
        XCTAssertFalse(plain.isScheduled)
        XCTAssertEqual(plain.status, .behind)
        XCTAssertEqual(GoalPacing.summary(keyResults: [(10, 0)], start: midnight(0), deadline: midnight(20), now: now).status,
                       GoalPacing.summary(keyResults: [(10, 0)], start: midnight(0), deadline: midnight(20), now: now, schedules: [nil]).status)
        XCTAssertGreaterThan(DailyLevers.todayAim(input(done: 0, schedule: nil), now: now), 0)
    }
}
