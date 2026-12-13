import XCTest
import SwiftData
@testable import FocusFlow

/// Goal plan import (13 Dec 2026): a JSON plan applied through the Goals screens' own code.
@MainActor
final class GoalPlanTests: XCTestCase {
    private var container: ModelContainer?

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
        vm.configureForEvidence(modelContext: context, settings: settings)
        return (vm, context)
    }

    private let now = GoalPlan.day("2026-12-13")!.addingTimeInterval(20 * 3600)

    /// A store shaped like the live one: Learning (150 min) with an old ★ goal that has progress,
    /// and Strategy (30 min).
    private func seed(_ context: ModelContext) throws -> (learning: Project, strategy: Project, oldBoss: ProjectGoal, oldResult: GoalKeyResult) {
        let learning = Project(name: "Learning")
        learning.dailyTargetMinutes = 150
        let strategy = Project(name: "Strategy")
        strategy.dailyTargetMinutes = 30
        context.insert(learning)
        context.insert(strategy)
        let oldBoss = ProjectGoal(title: "Data Engineering Revision", projectID: learning.id, deadline: GoalPlan.day("2026-12-17")!, isBossFight: true)
        let programming = ProjectGoal(title: "Programming", projectID: learning.id, deadline: GoalPlan.day("2026-11-13")!)
        let solved = GoalKeyResult(title: "Problems Solved", kind: .count, target: 47)
        let mocks = GoalKeyResult(title: "Mock Design", kind: .count, target: 6)
        [oldBoss, programming].forEach(context.insert)
        [solved, mocks].forEach(context.insert)
        oldBoss.keyResults = [mocks]
        programming.keyResults = [solved]
        let entry = GoalProgressEntry(amount: 49)
        context.insert(entry)
        entry.keyResult = solved
        try context.save()
        return (learning, strategy, oldBoss, solved)
    }

    private var gatePlan: GoalPlan {
        GoalPlan(
            projects: [.init(project: "Learning", dailyTargetMinutes: 50), .init(project: "Strategy", dailyTargetMinutes: 0)],
            goals: [.init(project: "Learning", title: "Pass the Jan 4 Exit Gate", why: "Q1 applications", start: "2026-12-13",
                          deadline: "2027-01-04", main: true,
                          keyResults: [.init(title: "SQL c01-c10 passing", target: 10, unit: "queries"),
                                       .init(title: "Design mocks 13/16+", target: 2, unit: "mocks")])],
            statusChanges: [.init(project: "Learning", title: "Programming", status: .done),
                            .init(project: "Learning", title: "Data Engineering Revision", status: .dropped)],
            tasks: [.init(project: "Learning", title: "SQL c01", goal: "Pass the Jan 4 Exit Gate", keyResult: "SQL c01-c10 passing")]
        )
    }

    func testAppliesTheWholePlanThroughTheAppsOwnCode() throws {
        let (vm, context) = try makeVM()
        let seeded = try seed(context)

        let report = vm.applyGoalPlan(gatePlan, now: now)

        XCTAssertTrue(report.ok, "\(report.problems)")
        XCTAssertEqual(seeded.learning.dailyTargetMinutes, 50)
        XCTAssertNil(seeded.strategy.dailyTargetMinutes, "0 turns the target off")
        let goals = try context.fetch(FetchDescriptor<ProjectGoal>())
        let gate = try XCTUnwrap(goals.first { $0.title == "Pass the Jan 4 Exit Gate" })
        XCTAssertEqual(gate.projectID, seeded.learning.id)
        XCTAssertEqual(gate.deadline, GoalPlan.day("2027-01-04"))
        XCTAssertEqual(gate.startDate, GoalPlan.day("2026-12-13"))
        XCTAssertEqual(gate.why, "Q1 applications")
        XCTAssertTrue(gate.isBossFight)
        XCTAssertEqual(gate.sortedKeyResults.map(\.title), ["SQL c01-c10 passing", "Design mocks 13/16+"])
        XCTAssertEqual(gate.sortedKeyResults.map(\.target), [10, 2])
        XCTAssertEqual(goals.filter(\.isBossFight).count, 1, "one main goal")
        XCTAssertEqual(seeded.oldBoss.status, .dropped)
        let programming = try XCTUnwrap(goals.first { $0.title == "Programming" })
        XCTAssertEqual(programming.status, .done)
        XCTAssertNotNil(programming.completedAt)
        XCTAssertEqual(seeded.oldResult.done, 49, "closing a goal keeps its history")
        let task = try XCTUnwrap(vm.todayTasks(now: now).first { $0.title == "SQL c01" })
        XCTAssertEqual(task.projectID, seeded.learning.id)
        XCTAssertEqual(task.keyResultID, gate.sortedKeyResults.first?.id)
    }

    func testApplyingTwiceChangesNothing() throws {
        let (vm, context) = try makeVM()
        _ = try seed(context)
        _ = vm.applyGoalPlan(gatePlan, now: now)
        let goalCount = try context.fetchCount(FetchDescriptor<ProjectGoal>())
        let resultCount = try context.fetchCount(FetchDescriptor<GoalKeyResult>())

        let again = vm.applyGoalPlan(gatePlan, now: now)

        XCTAssertTrue(again.ok)
        XCTAssertEqual(again.created + again.updated + again.statusChanged + again.projectsChanged + again.tasksAdded, [])
        XCTAssertEqual(try context.fetchCount(FetchDescriptor<ProjectGoal>()), goalCount)
        XCTAssertEqual(try context.fetchCount(FetchDescriptor<GoalKeyResult>()), resultCount)
        XCTAssertEqual(vm.todayTasks(now: now).filter { $0.title == "SQL c01" }.count, 1)
    }

    func testUpdatingAGoalKeepsTheProgressOfNumbersWithTheSameTitle() throws {
        let (vm, context) = try makeVM()
        let seeded = try seed(context)
        let plan = GoalPlan(goals: [.init(project: "Learning", title: "Programming", deadline: "2027-01-04",
                                          keyResults: [.init(title: "Problems Solved", target: 60)])])

        let report = vm.applyGoalPlan(plan, now: now)

        XCTAssertEqual(report.updated, ["Programming"])
        XCTAssertEqual(seeded.oldResult.target, 60)
        XCTAssertEqual(seeded.oldResult.done, 49)
        XCTAssertEqual(try context.fetchCount(FetchDescriptor<GoalKeyResult>()), 2)
    }

    func testAMissingNameWritesNothing() throws {
        let (vm, context) = try makeVM()
        let seeded = try seed(context)
        var plan = gatePlan
        plan.statusChanges.append(.init(project: "Learning", title: "No such goal", status: .done))
        plan.goals.append(.init(project: "Gym", title: "Lift", deadline: "2027-13-40", keyResults: []))

        let report = vm.applyGoalPlan(plan, now: now)

        XCTAssertFalse(report.ok)
        XCTAssertTrue(report.problems.contains("no goal No such goal in Learning"))
        XCTAssertTrue(report.problems.contains("no project named Gym"))
        XCTAssertTrue(report.problems.contains("Lift: bad deadline 2027-13-40"), "an impossible day is not rolled over")
        XCTAssertEqual(seeded.learning.dailyTargetMinutes, 150)
        XCTAssertEqual(try context.fetchCount(FetchDescriptor<ProjectGoal>()), 2)
        XCTAssertEqual(seeded.oldBoss.status, .active)
        XCTAssertTrue(vm.todayTasks(now: now).isEmpty)
    }

    func testThePlanFileWritesAResultBesideIt() throws {
        let (vm, context) = try makeVM()
        _ = try seed(context)
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("goalplan-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: dir) }
        let file = dir.appendingPathComponent("plan.json")
        try JSONEncoder().encode(gatePlan).write(to: file)

        XCTAssertTrue(vm.applyGoalPlanFile(at: file, now: now).ok)
        let written = try JSONDecoder().decode(GoalPlan.Report.self,
                                               from: Data(contentsOf: file.appendingPathExtension("result.json")))
        XCTAssertEqual(written.created, ["Pass the Jan 4 Exit Gate"])

        let broken = dir.appendingPathComponent("broken.json")
        try Data("{".utf8).write(to: broken)
        XCTAssertFalse(vm.applyGoalPlanFile(at: broken, now: now).ok)
    }

    func testPlanJSONReadsAsWritten() throws {
        let json = """
        {"goals":[{"project":"Learning","title":"Gate","deadline":"2027-01-04","main":true,
          "keyResults":[{"title":"SQL","target":10}]}],
         "statusChanges":[{"project":"Learning","title":"Programming","status":"done"}]}
        """
        let plan = try JSONDecoder().decode(GoalPlan.self, from: Data(json.utf8))
        XCTAssertEqual(plan.goals.first?.keyResults.first?.target, 10)
        XCTAssertEqual(plan.statusChanges.first?.status, .done)
        XCTAssertTrue(plan.projects.isEmpty && plan.tasks.isEmpty)
    }
}
