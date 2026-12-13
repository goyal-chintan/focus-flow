import XCTest
import SwiftData
@testable import FocusFlow

/// Coach guard (9 Dec 2026): X in Cra all evening and the coach said nothing. These pin the
/// fix: any browser is a browser, Cra's tab is read, and the guard interrupts, asks and checks in
/// whatever the hour, window, cap or calendar.
@MainActor
final class CoachGuardTests: XCTestCase {
    private var containers: [ModelContainer] = []
    private var defaultsSuite = ""
    private var defaults: UserDefaults!

    override func setUp() {
        super.setUp()
        defaultsSuite = "FocusFlowTests.\(UUID())"
        defaults = UserDefaults(suiteName: defaultsSuite)!
        BrowserCatalog.handlerProvider = { [] }
    }

    override func tearDown() {
        BrowserCatalog.handlerProvider = nil
        AppUsageTracker.shared.stop()
        TestDefaults.remove(defaultsSuite)
        containers.removeAll()
        super.tearDown()
    }

    /// 22:30 today: outside every declared window, the hour it failed.
    private var lateEvening: Date { Calendar.current.startOfDay(for: Date()).addingTimeInterval(22.5 * 3600) }

    private let xInCra = TimerViewModel.DriftFrontmost(
        bundleIdentifier: "dk.kildahl.cra", appName: "Cra", browserHost: "x.com",
        displayName: "X", category: .distracting
    )
    private let craUnread = TimerViewModel.DriftFrontmost(
        bundleIdentifier: "dk.kildahl.cra", appName: "Cra", browserHost: nil,
        displayName: "Cra", category: .neutral
    )

    private func feed(_ vm: TimerViewModel, _ frontmost: TimerViewModel.DriftFrontmost, minutes: Int, endingAt end: Date) {
        for minute in stride(from: minutes - 1, through: 0, by: -1) {
            vm.recordDriftSample(frontmost, seconds: 60, now: end.addingTimeInterval(TimeInterval(-minute * 60)))
        }
    }

    // MARK: Browsers

    func testCraAndUnknownBrowsersAreBrowsers() {
        XCTAssertTrue(AppUsageEntry.isBrowserBundleIdentifier("dk.kildahl.cra"))
        XCTAssertTrue(AppRoleBook.isBrowser("dk.kildahl.cra"))
        XCTAssertTrue(BrowserCatalog.isBrowser("com.ardia.browser"))
        XCTAssertFalse(BrowserCatalog.isBrowser("com.tinyspeck.slackmacgap"))
        XCTAssertFalse(BrowserCatalog.isBrowser("com.focusflow.app"))
        XCTAssertFalse(BrowserCatalog.isBrowser("domain:x.com"))
        // Whatever macOS lists as an http + https handler is a browser: the next new one too.
        BrowserCatalog.handlerProvider = { ["net.example.newbrowser"] }
        XCTAssertTrue(BrowserCatalog.isBrowser("net.example.newbrowser"))
        XCTAssertTrue(BrowserDomainResolver.supports(bundleIdentifier: "net.example.newbrowser"))
    }

    func testBundleIdsAreNotHosts() {
        XCTAssertFalse(AppRoleBook.isHost("dk.kildahl.cra"))
        XCTAssertFalse(AppRoleBook.isHost("com.apple.safari"))
        XCTAssertTrue(AppRoleBook.isHost("x.com"))
        XCTAssertTrue(AppRoleBook.isHost("docs.google.com"))
        XCTAssertTrue(AppRoleBook.isHost("plumedesign.atlassian.net"))
    }

    func testResolverReadsCraAndAnyBrowserTab() {
        var scripts: [String] = []
        let resolver = BrowserDomainResolver { script in
            scripts.append(script)
            return script.contains("dk.kildahl.cra") && script.contains("active tab") ? "https://x.com/home" : nil
        }
        XCTAssertEqual(resolver.resolve(bundleIdentifier: "dk.kildahl.cra", windowTitle: "Home / X", appName: "Cra")?.host, "x.com")

        BrowserCatalog.handlerProvider = { ["net.example.newbrowser"] }
        scripts.removeAll()
        let generic = BrowserDomainResolver { script in
            script.contains("net.example.newbrowser") && script.contains("current tab") ? "https://www.youtube.com/watch?v=1" : nil
        }
        XCTAssertEqual(generic.resolve(bundleIdentifier: "net.example.newbrowser", windowTitle: "", appName: "New")?.host, "youtube.com")
    }

    func testXTabTitlesResolveWithoutScripting() {
        let resolver = BrowserDomainResolver { _ in nil }
        XCTAssertEqual(resolver.resolve(bundleIdentifier: "dk.kildahl.cra", windowTitle: "(3) Notifications / X", appName: "Cra")?.host, "x.com")
        XCTAssertEqual(resolver.resolve(bundleIdentifier: "dk.kildahl.cra", windowTitle: "Home / X", appName: "Cra")?.host, "x.com")
    }

    // MARK: Policy

    private func input(_ log: CoachGuard.Log, now: Date) -> CoachGuard.Input {
        CoachGuard.Input(
            now: now, sessionActive: false, panelShowing: false, quietHours: false, screenShare: false,
            userIdleSeconds: 0, quietUntil: nil, log: log, goalMet: false,
            lastBlockActivity: nil, lastInterruptAt: nil,
            lastAskAt: nil, lastHourlyAt: nil, settledKeys: [], officeHours: false
        )
    }

    private func log(_ kind: CoachGuard.Kind, key: String, name: String, minutes: Int, endingAt end: Date, unread: Bool = false) -> CoachGuard.Log {
        var log = CoachGuard.Log()
        for minute in stride(from: minutes - 1, through: 0, by: -1) {
            log.record(.init(at: end.addingTimeInterval(TimeInterval(-minute * 60)), seconds: 60, kind: kind, key: key, name: name, isUnreadBrowser: unread))
        }
        return log
    }

    func testEightMinutesOfXInterruptsAndRepeatsEveryTenMinutes() {
        let now = lateEvening
        let x = log(.derailer, key: "x.com", name: "X", minutes: 8, endingAt: now)
        XCTAssertEqual(CoachGuard.decide(input(x, now: now)), .interrupt(name: "X", key: "x.com", minutes: 8))
        XCTAssertEqual(CoachGuard.decide(input(log(.derailer, key: "x.com", name: "X", minutes: 7, endingAt: now), now: now)), .none)

        var again = input(x, now: now)
        again.lastInterruptAt = now.addingTimeInterval(-5 * 60)
        XCTAssertEqual(CoachGuard.decide(again), .none, "not twice in 10 minutes")
        again.lastInterruptAt = now.addingTimeInterval(-10 * 60)
        XCTAssertEqual(CoachGuard.decide(again), .interrupt(name: "X", key: "x.com", minutes: 8))
    }

    func testOnlySharingQuietHoursABlockOrAnEmptyDeskHoldTheInterrupt() {
        let now = lateEvening
        let x = log(.derailer, key: "x.com", name: "X", minutes: 12, endingAt: now)
        for change in [{ (i: inout CoachGuard.Input) in i.screenShare = true },
                       { (i: inout CoachGuard.Input) in i.quietHours = true },
                       { (i: inout CoachGuard.Input) in i.sessionActive = true },
                       { (i: inout CoachGuard.Input) in i.userIdleSeconds = 600 },
                       { (i: inout CoachGuard.Input) in i.panelShowing = true }] {
            var held = input(x, now: now)
            change(&held)
            XCTAssertEqual(CoachGuard.decide(held), .none)
        }
    }

    func testQuietUntilIsHonouredInFull() {
        let now = lateEvening
        var snoozed = input(log(.derailer, key: "x.com", name: "X", minutes: 12, endingAt: now), now: now)
        snoozed.quietUntil = now.addingTimeInterval(10 * 3600)
        XCTAssertEqual(CoachGuard.decide(snoozed), .none)
        snoozed.quietUntil = now
        XCTAssertNotEqual(CoachGuard.decide(snoozed), .none)
    }

    func testUnclearTimeIsAskedAboutOnceItAddsUp() {
        let now = lateEvening
        let unread = log(.unclear, key: "dk.kildahl.cra", name: "Cra", minutes: 12, endingAt: now, unread: true)
        XCTAssertEqual(CoachGuard.decide(input(unread, now: now)), .ask(key: "dk.kildahl.cra", name: "Cra", minutes: 12, unreadBrowser: true))
        var settled = input(unread, now: now)
        settled.settledKeys = ["dk.kildahl.cra"]
        XCTAssertNotEqual(CoachGuard.decide(settled), .ask(key: "dk.kildahl.cra", name: "Cra", minutes: 12, unreadBrowser: true))
    }

    func testHourlyCheckWhenAnHourPassesWithoutABlock() {
        let now = lateEvening
        var mixed = log(.work, key: "com.anthropic.claudefordesktop", name: "Claude", minutes: 25, endingAt: now.addingTimeInterval(-30 * 60))
        for minute in 0..<10 { mixed.record(.init(at: now.addingTimeInterval(TimeInterval(-minute * 60)), seconds: 60, kind: .work, key: "com.todesktop.cursor", name: "Cursor")) }
        var hourly = input(mixed, now: now)
        hourly.lastBlockActivity = now.addingTimeInterval(-3 * 3600)
        guard case .hourly(let lines, let since) = CoachGuard.decide(hourly) else { return XCTFail("expected hourly") }
        XCTAssertEqual(lines.first?.name, "Claude")
        XCTAssertEqual(since, 180)

        var met = hourly
        met.goalMet = true
        XCTAssertEqual(CoachGuard.decide(met), .none, "goal met: no hourly nag")
        var recent = hourly
        recent.lastBlockActivity = now.addingTimeInterval(-30 * 60)
        XCTAssertEqual(CoachGuard.decide(recent), .none)
        var office = hourly
        office.officeHours = true
        XCTAssertEqual(CoachGuard.decide(office), .none, "an hour of work tools in office hours is the day job")
        let calls = log(.call, key: "us.zoom.xos", name: "Zoom", minutes: 40, endingAt: now)
        var onCalls = input(calls, now: now)
        onCalls.lastBlockActivity = now.addingTimeInterval(-3 * 3600)
        XCTAssertEqual(CoachGuard.decide(onCalls), .none)
        let away = log(.away, key: "away", name: "away", minutes: 50, endingAt: now)
        XCTAssertEqual(CoachGuard.decide(input(away, now: now)), .none, "not at the desk")
    }

    // MARK: End to end

    func testDoneOnGuardSurvivesMidnightAndRelaunchUntilMorning() throws {
        let vm = try makeViewModel()
        let now = lateEvening
        feed(vm, xInCra, minutes: 8, endingAt: now)
        XCTAssertTrue(vm.evaluateCoachGuard(now: now))
        vm.performCoachPanelSecondary(.doneForToday, now: now)
        XCTAssertNil(vm.coachPanel)
        XCTAssertTrue(vm.coachJournal.recent.contains { $0.code == .released })
        let afterMidnight = now.addingTimeInterval(100 * 60)
        for current in [vm, try makeViewModel()] {
            feed(current, xInCra, minutes: 9, endingAt: afterMidnight)
            current.refreshCoachPush(now: afterMidnight)
            XCTAssertNil(current.coachPush)
            XCTAssertFalse(current.evaluateCoachGuard(now: afterMidnight))
            XCTAssertFalse(current.evaluateRescueLoop(now: afterMidnight))
            XCTAssertNil(current.coachPanel)
        }
        let morning = now.addingTimeInterval(9 * 3600)
        feed(vm, xInCra, minutes: 8, endingAt: morning)
        XCTAssertTrue(vm.evaluateCoachGuard(now: morning))
    }

    func testDoneAtBlockEndIsAnOptOutEvenIfNoFollowUpIsAnswered() throws {
        let vm = try makeViewModel()
        vm.seedEvidenceCompletionState(sessionType: .focus, project: nil, customLabel: nil, duration: 1500, overtimeSeconds: 0)
        vm.continueAfterCompletion(action: .endSession)
        XCTAssertTrue(vm.isInReleaseWindow)
        XCTAssertTrue(vm.coachJournal.recent.contains { $0.code == .released })
        XCTAssertTrue(try makeViewModel().isInReleaseWindow)
    }

    func testHelpMeStartOffDisablesGuardAndPushEvenWithLegacyTerms() throws {
        let vm = try makeViewModel()
        let now = lateEvening
        vm.contractStore.terms = .init(blocks: [.init(startMinute: 23 * 60, minutes: 25)], redirect: true)
        feed(vm, xInCra, minutes: 9, endingAt: now)
        for flag in [\AppSettings.coachIdleStarterEnabled, \AppSettings.antiProcrastinationEnabled] {
            vm.settings?[keyPath: flag] = false
            vm.evaluateContract(now: now)
            vm.refreshCoachPush(now: now)
            XCTAssertFalse(vm.evaluateCoachGuard(now: now))
            XCTAssertFalse(vm.evaluateRescueLoop(now: now))
            XCTAssertNil(vm.contractCard)
            XCTAssertNil(vm.coachPanel)
            XCTAssertNil(vm.coachPush)
            XCTAssertFalse(vm.coachJournal.recent.contains { $0.kind == .shown })
            vm.settings?[keyPath: flag] = true
        }
        vm.settings?.coachOnScreenPromptsEnabled = false
        XCTAssertFalse(vm.evaluateCoachGuard(now: now))
        XCTAssertNil(vm.coachPanel)
    }

    func testGuardSnoozeHoldsPushAndPlannedCueUntilChosenMinute() throws {
        let vm = try makeViewModel()
        let now = lateEvening
        feed(vm, xInCra, minutes: 8, endingAt: now)
        XCTAssertTrue(vm.evaluateCoachGuard(now: now))
        vm.performCoachPanelSecondary(.snooze15, now: now)
        let later = now.addingTimeInterval(14 * 60)
        XCTAssertTrue(vm.planBlock(at: later, now: now))
        feed(vm, xInCra, minutes: 10, endingAt: later)
        vm.refreshCoachPush(now: later)
        XCTAssertFalse(vm.evaluatePlannedCue(now: later))
        XCTAssertFalse(vm.evaluateCoachGuard(now: later))
        XCTAssertNil(vm.coachPush)
        XCTAssertTrue(vm.evaluatePlannedCue(now: later.addingTimeInterval(60)))
        XCTAssertEqual(vm.coachPanel?.kind, .plannedStart)
    }

    func testDoneFromBreakAndOptingBackInWithATime() throws {
        let vm = try makeViewModel()
        let now = lateEvening.addingTimeInterval(-8 * 3600)
        vm.seedEvidenceCompletionState(sessionType: .shortBreak, project: nil, customLabel: nil, duration: 300, overtimeSeconds: 30)
        vm.presentReturnPanel(reentry: false, now: now)
        vm.performCoachPanelSecondary(.doneForToday, now: now)
        XCTAssertNil(vm.coachPanel)
        XCTAssertTrue(vm.coachQuietNow(now.addingTimeInterval(4 * 3600)))
        XCTAssertTrue(vm.startFocus())
        XCTAssertFalse(try makeViewModel().coachQuietNow(now))

        let other = try makeViewModel()
        other.seedEvidenceCompletionState(sessionType: .focus, project: nil, customLabel: nil, duration: 1500, overtimeSeconds: 0)
        other.continueAfterCompletion(action: .endSession, now: now)
        XCTAssertEqual(other.coachPanel?.questionID, "back_at")
        let choice = try XCTUnwrap(other.coachPanel?.choices.first { $0.id == "30" })
        other.answerCoachQuestion(choice, now: now)
        XCTAssertTrue(other.coachQuietNow(now.addingTimeInterval(29 * 60)))
        XCTAssertTrue(other.evaluatePlannedCue(now: now.addingTimeInterval(30 * 60)))
    }

    func testXInCraAtHalfPastTenRaisesAnInterruptWithALineAndTheScore() throws {
        let vm = try makeViewModel()
        // Windows that miss the evening: the rescue loop stays quiet, the guard doesn't.
        vm.settings?.coachOwnWorkWindowsRaw = "0-60,420-540,720-900,1080-1140"
        let now = lateEvening
        feed(vm, xInCra, minutes: 9, endingAt: now)
        vm.evaluateRescueLoop(now: now)
        XCTAssertNil(vm.coachPanel, "rescue loop: outside your windows")

        XCTAssertTrue(vm.evaluateCoachGuard(now: now))
        let panel = try XCTUnwrap(vm.coachPanel)
        XCTAssertEqual(panel.kind, .rescue)
        XCTAssertEqual(panel.questionID, "guard.interrupt.x.com")
        XCTAssertTrue(panel.message.hook.hasPrefix("X, 9 min."), panel.message.hook)
        XCTAssertNotNil(panel.message.motivation, "every interrupt carries a thought-provoking line")
        XCTAssertTrue(panel.message.detail?.text.hasPrefix("Today:") == true)
        XCTAssertFalse(panel.sizeOptions.isEmpty)
        XCTAssertTrue(vm.coachJournal.recent.contains { $0.code == .guardInterrupt })
    }

    func testUnreadCraTabIsAskedAboutAndDistractionInterruptsAtOnce() throws {
        let vm = try makeViewModel()
        let now = lateEvening
        feed(vm, craUnread, minutes: 13, endingAt: now)
        XCTAssertEqual(vm.coachGuardSamples.last?.kind, .unclear)
        XCTAssertTrue(vm.evaluateCoachGuard(now: now))
        let ask = try XCTUnwrap(vm.coachPanel)
        XCTAssertEqual(ask.kind, .question)
        XCTAssertEqual(ask.questionID, "guard.ask.dk.kildahl.cra")
        let distraction = try XCTUnwrap(ask.choices.first { $0.id == CoachGuard.AskAnswer.distraction.rawValue })
        vm.answerCoachQuestion(distraction, now: now)
        XCTAssertNil(vm.coachPanel)
        XCTAssertEqual(vm.coachGuardSamples.last?.kind, .derailer)

        XCTAssertTrue(vm.evaluateCoachGuard(now: now.addingTimeInterval(15)))
        XCTAssertEqual(vm.coachPanel?.questionID, "guard.interrupt.dk.kildahl.cra")
    }

    func testItsWorkHoldsThatSiteForAnHour() throws {
        let vm = try makeViewModel()
        let now = lateEvening
        feed(vm, xInCra, minutes: 9, endingAt: now)
        XCTAssertTrue(vm.evaluateCoachGuard(now: now))
        let work = try XCTUnwrap(vm.coachPanel?.choices.first { $0.id == "work" })
        vm.answerCoachQuestion(work, now: now)
        XCTAssertNil(vm.coachPanel)
        XCTAssertFalse(vm.evaluateCoachGuard(now: now.addingTimeInterval(15)), "the same samples cannot immediately re-prompt")
        let later = now.addingTimeInterval(20 * 60)
        feed(vm, xInCra, minutes: 15, endingAt: later)
        XCTAssertFalse(vm.evaluateCoachGuard(now: later))
        XCTAssertFalse(vm.evaluateRescueLoop(now: later))
        XCTAssertEqual(vm.currentDrift?.derailerWindowMinutes, 0)
    }

    func testIgnoredInterruptsStaySmallEvenWithLegacyPauseEnabled() throws {
        let vm = try makeViewModel()
        let host = RecordingPauseHost()
        vm.pauseScreenHost = host
        var now = lateEvening
        feed(vm, xInCra, minutes: 9, endingAt: now)
        XCTAssertTrue(vm.evaluateCoachGuard(now: now))
        vm.hideCoachPanel()
        now = now.addingTimeInterval(10 * 60)
        feed(vm, xInCra, minutes: 10, endingAt: now)
        XCTAssertTrue(vm.evaluateCoachGuard(now: now))
        vm.hideCoachPanel()
        now = now.addingTimeInterval(10 * 60)
        feed(vm, xInCra, minutes: 10, endingAt: now)
        XCTAssertTrue(vm.evaluateCoachGuard(now: now))
        XCTAssertTrue(host.shown.isEmpty)
        XCTAssertNil(vm.pauseScreen)
        XCTAssertEqual(vm.coachPanel?.questionID, "guard.interrupt.x.com")
        XCTAssertFalse(vm.coachJournal.recent.contains { $0.code == .guardEscalate })
        XCTAssertEqual(vm.coachJournal.recent.filter { $0.code == .guardInterrupt }.count, 3)
    }

    func testProvocationsRotate() throws {
        let vm = try makeViewModel()
        let lines = (0..<4).map { _ in vm.coachGuardProvocation().text }
        XCTAssertEqual(Set(lines).count, 4)
    }

    // MARK: Push message

    private func push(_ log: CoachGuard.Log, now: Date, done: Int = 5, goal: Int = 180, session: Bool = false,
                      quiet: Bool = false, slot: Int = 0) -> CoachPush? {
        CoachGuard.push(now: now, sessionActive: session, quietHours: quiet, doneMinutes: done, goalMinutes: goal,
                        goalName: "Learning", atRisk: false, log: log, ownShortLines: [], longLine: "What am I avoiding?", slot: slot)
    }

    func testPushNamesTheDistractionWhileItHappens() throws {
        let now = lateEvening
        let p = try XCTUnwrap(push(log(.derailer, key: "x.com", name: "X", minutes: 12, endingAt: now), now: now))
        XCTAssertEqual(p.menuText, "X 12m · 175m to go")
        XCTAssertTrue(p.isUrgent)
        XCTAssertEqual(p.headline, "X for 12 min. Learning is waiting.")
        XCTAssertEqual(p.line, "What am I avoiding?")
        XCTAssertEqual(p.leak, "Last hour: X 12m")
    }

    func testPushRotatesTheScoreALineAndTheLeak() throws {
        let now = lateEvening
        let quiet = CoachGuard.Log()
        XCTAssertEqual(push(quiet, now: now, slot: 0)?.menuText, "175m to go · start 5?")
        XCTAssertEqual(push(quiet, now: now, slot: 1)?.menuText, CoachGuard.shortPushLines[0])
        XCTAssertEqual(push(quiet, now: now, slot: 4)?.menuText, CoachGuard.shortPushLines[1])
        let cra = log(.unclear, key: "dk.kildahl.cra", name: "Cra", minutes: 25, endingAt: now.addingTimeInterval(-20 * 60))
        XCTAssertEqual(push(cra, now: now, slot: 2)?.menuText, "Last hour: Cra 25m")
        XCTAssertEqual(push(quiet, now: now)?.headline, "5 of 180 min today. 175 to go.")
        XCTAssertTrue(CoachGuard.shortPushLines.allSatisfy { $0.count <= 32 })
    }

    func testNoPushWhenGoalMetInABlockOrQuietHours() {
        let now = lateEvening
        let quiet = CoachGuard.Log()
        XCTAssertNil(push(quiet, now: now, done: 180))
        XCTAssertNil(push(quiet, now: now, session: true))
        XCTAssertNil(push(quiet, now: now, quiet: true))
    }

    func testViewModelRefreshesThePushFromWhatItSees() throws {
        let vm = try makeViewModel()
        let now = lateEvening
        feed(vm, xInCra, minutes: 6, endingAt: now)
        vm.refreshCoachPush(now: now)
        let p = try XCTUnwrap(vm.coachPush)
        XCTAssertTrue(p.menuText.hasPrefix("X 6m · "), p.menuText)
        XCTAssertFalse(p.line.isEmpty)
        vm.settings?.coachShowDriftInMenuBar = false
        vm.refreshCoachPush(now: now)
        XCTAssertNil(vm.coachPush, "off with the menu-bar counter setting")
    }

    // MARK: Setup

    private func makeViewModel() throws -> TimerViewModel {
        let schema = Schema([
            Project.self, FocusSession.self, AppSettings.self, TimeSplit.self, BlockProfile.self,
            AppUsageRecord.self, AppUsageEntry.self, TaskIntent.self, CoachInterruption.self,
            InterventionAttempt.self, BreakLearningEvent.self, IdleDistractionItem.self, WeeklyPriority.self, PlannedBlock.self,
            ProjectGoal.self, GoalKeyResult.self, GoalProgressEntry.self, DailyTask.self,
        ])
        let container = try ModelContainer(for: schema, configurations: ModelConfiguration(schema: schema, isStoredInMemoryOnly: true))
        containers.append(container)
        let vm = TimerViewModel(defaults: defaults)
        vm.systemIdleSecondsProvider = { 0 }
        vm.callDetectorProvider = { false }
        vm.coachExploreSizes = false
        let settings = AppSettings()
        container.mainContext.insert(settings)
        vm.configureForEvidence(modelContext: container.mainContext, settings: settings)
        vm.calendarAvailabilityProvider = { _ in .unknown }
        vm.systemIdleSecondsProvider = { 0 }
        settings.coachIdleStarterEnabled = true
        settings.coachOnScreenPromptsEnabled = true
        settings.coachPauseScreenEnabled = true
        settings.coachSuppressPopupsDuringScreenShare = false
        settings.coachQuietStartMinute = 30
        settings.coachQuietEndMinute = 420
        settings.coachStyle = .challenger
        settings.coachCollectRawDomains = true
        try container.mainContext.save()
        vm.availabilityModelOverride = .empty
        vm.refreshCoachModelsIfNeeded(force: true)
        defaults.set(WeeklyPriority.weekStart(for: Date()).timeIntervalSince1970, forKey: TimerViewModel.weeklyInviteDefaultsKey)
        return vm
    }
}
