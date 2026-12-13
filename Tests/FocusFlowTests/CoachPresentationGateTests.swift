import XCTest
import SwiftData
@testable import FocusFlow

/// P1 (13 Dec 2026): one decision at the moment of presentation. Producers keep their own timing;
/// `CoachPresentationGate` decides, right before display, whether anything goes on screen and
/// whether it beats what is already there. Fake clocks, in-memory stores, recording presenters.
@MainActor
final class CoachPresentationGateTests: XCTestCase {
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

    // MARK: Pure policy (order table rows 1–7)

    private typealias Gate = CoachPresentationGate

    private func snapshot(
        visible: Gate.Lane? = nil,
        privateNow: Bool = false,
        promptsOn: Bool = true,
        offDuty: Bool = false,
        snoozed: Bool = false,
        quiet: Bool = false,
        session: Bool = false,
        away: Bool = false,
        call: Bool = false,
        other: Bool = false,
        dismissedAgo: TimeInterval? = nil,
        context: String? = nil
    ) -> Gate.Snapshot {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        return Gate.Snapshot(
            now: now, isPrivate: privateNow, onScreenPromptsEnabled: promptsOn, offDuty: offDuty,
            snoozed: snoozed, quietHours: quiet, sessionActive: session, userAway: away, inCall: call,
            visibleLane: visible, otherSurfaceShowing: other,
            lastDismissalAt: dismissedAgo.map { now.addingTimeInterval(-$0) },
            currentContextKey: context, currentContextAt: context == nil ? nil : now.addingTimeInterval(-5)
        )
    }

    private func candidate(_ lane: Gate.Lane, key: String? = nil, user: Bool = false) -> Gate.Candidate {
        Gate.Candidate(lane: lane, contextKey: key, userRequested: user)
    }

    func testPrivacyHoldsEverySurfaceEvenTheUsersOwn() {
        for lane in Gate.Lane.allCases {
            XCTAssertEqual(Gate.decide(candidate(lane), snapshot(privateNow: true)), .drop(.privacy), "\(lane)")
            XCTAssertEqual(Gate.decide(candidate(lane, user: true), snapshot(privateNow: true)), .drop(.privacy), "\(lane)")
        }
    }

    func testExplicitBoundariesDropCoachWorkButKeepTheTimer() {
        for lane in [Gate.Lane.returnSuggestion, .question, .invite] {
            XCTAssertEqual(Gate.decide(candidate(lane), snapshot(promptsOn: false)), .drop(.promptsOff))
            XCTAssertEqual(Gate.decide(candidate(lane), snapshot(offDuty: true)), .drop(.offDuty))
            XCTAssertEqual(Gate.decide(candidate(lane), snapshot(snoozed: true)), .drop(.snoozed))
            XCTAssertEqual(Gate.decide(candidate(lane), snapshot(quiet: true)), .drop(.quietHours))
            XCTAssertEqual(Gate.decide(candidate(lane), snapshot(session: true)), .drop(.sessionActive), "no idle rescue in a block")
        }
        // Done is a stop for the user's schedule too; quiet hours and a snooze are not (row 4).
        XCTAssertEqual(Gate.decide(candidate(.scheduled), snapshot(offDuty: true)), .drop(.offDuty))
        XCTAssertEqual(Gate.decide(candidate(.scheduled), snapshot(snoozed: true, quiet: true)), .show)
        // The user's own block surfaces are never idle-coach decisions (row 2).
        for lane in [Gate.Lane.timerOwned, .sessionNudge] {
            XCTAssertEqual(Gate.decide(candidate(lane), snapshot(promptsOn: false, offDuty: true, snoozed: true, quiet: true, session: true, away: true)), .show)
        }
    }

    func testUnavailableDefersInsteadOfQueueing() {
        XCTAssertEqual(Gate.decide(candidate(.returnSuggestion), snapshot(away: true)), .deferred(.away))
        XCTAssertEqual(Gate.decide(candidate(.question), snapshot(call: true)), .deferred(.onCall))
        XCTAssertEqual(Gate.decide(candidate(.scheduled), snapshot(away: true)), .show, "the user's own reminder waits on screen")
        XCTAssertEqual(Gate.decide(candidate(.invite), snapshot(other: true)), .drop(.otherSurface))
    }

    func testOnePanelAtATimeTheHigherPriorityWins() {
        XCTAssertEqual(Gate.decide(candidate(.scheduled), snapshot(visible: .returnSuggestion)), .replace, "row 4 beats row 5")
        XCTAssertEqual(Gate.decide(candidate(.returnSuggestion), snapshot(visible: .question)), .replace, "row 5 beats row 6")
        XCTAssertEqual(Gate.decide(candidate(.returnSuggestion), snapshot(visible: .scheduled)), .drop(.occupied))
        XCTAssertEqual(Gate.decide(candidate(.question), snapshot(visible: .question)), .drop(.occupied), "never stacked or recycled")
        XCTAssertEqual(Gate.decide(candidate(.invite), snapshot(visible: .invite)), .drop(.occupied))
        XCTAssertEqual(Gate.decide(candidate(.timerOwned), snapshot(visible: .sessionNudge)), .replace, "landing beats the drift check")
        XCTAssertEqual(Gate.decide(candidate(.sessionNudge), snapshot(visible: .timerOwned)), .drop(.occupied))
        XCTAssertEqual(Gate.decide(candidate(.timerOwned), snapshot(visible: .timerOwned)), .replace, "newest timer event")
        XCTAssertEqual(Gate.decide(candidate(.question, user: true), snapshot(visible: .scheduled, quiet: true)), .replace,
                       "the user asked for it")
    }

    func testADismissalMakesTheCoachQuieterNotLouder() {
        let lane = Gate.Lane.returnSuggestion
        XCTAssertEqual(Gate.decide(candidate(lane), snapshot(dismissedAgo: 15)), .drop(.justDismissed), "not on the next tick")
        XCTAssertEqual(Gate.decide(candidate(lane), snapshot(dismissedAgo: Gate.dismissalQuiet - 1)), .drop(.justDismissed))
        XCTAssertEqual(Gate.decide(candidate(lane), snapshot(dismissedAgo: Gate.dismissalQuiet)), .show, "a later return stays actionable")
        XCTAssertEqual(Gate.decide(candidate(.scheduled), snapshot(dismissedAgo: 15)), .show, "the user's own plan is not affected")
    }

    func testAVerdictAboutAnotherTabIsStale() {
        XCTAssertEqual(Gate.decide(candidate(.returnSuggestion, key: "x.com"), snapshot(context: "com.apple.dt.xcode")), .drop(.staleContext))
        XCTAssertEqual(Gate.decide(candidate(.returnSuggestion, key: "x.com"), snapshot(context: "x.com")), .show)
        XCTAssertEqual(Gate.decide(candidate(.returnSuggestion, key: "x.com"), snapshot()), .show, "no fresh observation: no veto")
    }

    func testLanesAndContextKeysFromPanels() {
        XCTAssertEqual(Gate.lane(kind: .rescue, questionID: "guard.interrupt.x.com", level: .lost), .returnSuggestion)
        XCTAssertEqual(Gate.lane(kind: .rescue, questionID: "guard.hourly", level: .drifting), .question)
        XCTAssertEqual(Gate.lane(kind: .pseudoProductivity, questionID: nil, level: nil), .question)
        XCTAssertEqual(Gate.lane(kind: .pseudoProductivity, questionID: nil, level: .drifting), .returnSuggestion)
        XCTAssertEqual(Gate.lane(kind: .plannedStart, questionID: nil, level: nil), .scheduled)
        XCTAssertEqual(Gate.lane(kind: .landing, questionID: nil, level: nil), .timerOwned)
        XCTAssertEqual(Gate.lane(kind: .inSessionDrift, questionID: nil, level: nil), .sessionNudge)
        XCTAssertEqual(Gate.lane(kind: .dailyPlan, questionID: nil, level: nil), .invite)
        XCTAssertEqual(Gate.contextKey(questionID: "guard.interrupt.x.com"), "x.com")
        XCTAssertEqual(Gate.contextKey(questionID: "guard.ask.dk.kildahl.cra"), "dk.kildahl.cra")
        XCTAssertNil(Gate.contextKey(questionID: "guard.hourly"))
        XCTAssertNil(Gate.contextKey(questionID: "back_at"))
    }

    func testNotificationsFollowTheSameBoundariesAndNeverDoubleAPanel() {
        XCTAssertTrue(TimerViewModel.coachNotificationAllowed(.show))
        XCTAssertTrue(TimerViewModel.coachNotificationAllowed(.deferred(.away)), "waits in Notification Center")
        XCTAssertTrue(TimerViewModel.coachNotificationAllowed(.drop(.promptsOff)), "the on-screen switch is not the notification switch")
        for reason in [Gate.Reason.privacy, .offDuty, .snoozed, .quietHours, .sessionActive, .occupied, .justDismissed, .otherSurface] {
            XCTAssertFalse(TimerViewModel.coachNotificationAllowed(.drop(reason)), "\(reason)")
        }
    }

    // MARK: View model, real actions

    /// 22:30 today: outside quiet hours (00:30–07:00).
    private var lateEvening: Date { Calendar.current.startOfDay(for: Date()).addingTimeInterval(22.5 * 3600) }

    private let xInCra = TimerViewModel.DriftFrontmost(
        bundleIdentifier: "dk.kildahl.cra", appName: "Cra", browserHost: "x.com",
        displayName: "X", category: .distracting
    )
    private let xcode = TimerViewModel.DriftFrontmost(
        bundleIdentifier: "com.apple.dt.Xcode", appName: "Xcode", browserHost: nil,
        displayName: "Xcode", category: .productive
    )

    private func feed(_ vm: TimerViewModel, _ frontmost: TimerViewModel.DriftFrontmost, minutes: Int, endingAt end: Date) {
        for minute in stride(from: minutes - 1, through: 0, by: -1) {
            vm.recordDriftSample(frontmost, seconds: 60, now: end.addingTimeInterval(TimeInterval(-minute * 60)))
        }
    }

    private func attemptCount(_ vm: TimerViewModel, since: Date) -> Int {
        vm.coachEngine.store.attempts(deliveredSince: since).count
    }

    func testAPlannedStartAndSustainedDriftOnTheSameTickPresentOnce() throws {
        let (vm, host) = try makeViewModel()
        let now = lateEvening
        let block = try XCTUnwrap(vm.commitDailyPlan(CoachPlanSlot(start: now, reason: .soon), now: now.addingTimeInterval(-3600)))
        vm.hideCoachPanel()
        let before = host.shown.count
        feed(vm, xInCra, minutes: 9, endingAt: now)

        vm.testingCoachIdleTick(now: now)

        XCTAssertEqual(host.shown.count - before, 1, "one presenter call")
        XCTAssertEqual(vm.coachPanel?.kind, .plannedStart, "the user's own reminder beats inferred drift (row 4)")
        XCTAssertEqual(vm.coachPanel?.plannedBlockID, block.id)
        XCTAssertFalse(vm.coachJournal.recent.contains { $0.code == .guardInterrupt }, "the drift panel was never logged as shown")

        // The user pushes the plan: a later genuine return opportunity is still actionable.
        vm.performCoachPanelSecondary(.push15, now: now.addingTimeInterval(5))
        let later = now.addingTimeInterval(15)
        vm.recordDriftSample(xInCra, seconds: 15, now: later)
        vm.testingCoachIdleTick(now: later)
        XCTAssertEqual(vm.coachPanel?.questionID, "guard.interrupt.x.com")
        XCTAssertEqual(host.shown.count - before, 2)
    }

    func testAShareStartingBetweenDecisionAndDisplayCancelsIt() throws {
        let (vm, host) = try makeViewModel()
        let now = lateEvening
        feed(vm, xInCra, minutes: 9, endingAt: now)
        // The privacy timer has not noticed yet: the cached flag is still false.
        vm.settings?.coachSuppressPopupsDuringScreenShare = true
        vm.shareSignalsProvider = { SharePrivacy.Signals(screenShared: true) }
        XCTAssertFalse(vm.isPrivate)

        XCTAssertFalse(vm.evaluateCoachGuard(now: now))
        XCTAssertNil(vm.coachPanel)
        XCTAssertTrue(host.shown.isEmpty)
        XCTAssertEqual(attemptCount(vm, since: now.addingTimeInterval(-60)), 0, "a held panel is not a delivery")
        XCTAssertTrue(vm.coachJournal.recent.contains { $0.code == .presentationGate && $0.text.contains("screen shared") })

        // A producer that logged before the share: the attempt is withdrawn, never shown.
        let attempt = vm.coachEngine.recordDeliveredIntervention(
            kind: .strongPrompt, riskScore: 1, sessionId: nil, now: now, surface: .panel, style: .challenger, contextKey: "guard.interrupt"
        )
        let shown = vm.presentCoachPanel(CoachPanelPresentation(
            kind: .rescue, message: CoachMessageComposer.neutralFallback(isInSession: false),
            attemptID: attempt.id, createdAt: now, level: .lost, questionID: "guard.interrupt.x.com"
        ))
        XCTAssertFalse(shown)
        XCTAssertTrue(host.shown.isEmpty)
        XCTAssertEqual(vm.coachEngine.store.attempt(id: attempt.id)?.outcome, .unseen, "never counts toward caps or learning")
        XCTAssertNil(vm.pendingCoachAttemptID)
    }

    func testSwitchingTabsDoesNotRecycleAnOldVerdict() throws {
        let (vm, host) = try makeViewModel()
        let now = lateEvening
        feed(vm, xInCra, minutes: 9, endingAt: now)
        // Back to work before the guard's tick: 8 of the last 15 minutes are still X.
        let switched = now.addingTimeInterval(15)
        vm.recordDriftSample(xcode, seconds: 15, now: switched)

        XCTAssertFalse(vm.evaluateCoachGuard(now: switched))
        XCTAssertNil(vm.coachPanel)
        XCTAssertTrue(host.shown.isEmpty)
        XCTAssertEqual(attemptCount(vm, since: now.addingTimeInterval(-60)), 0)
        XCTAssertTrue(vm.coachJournal.recent.contains { $0.code == .presentationGate && $0.text.contains("switched away") })

        // Back on X: the guard's repeat timer did not start, so the moment counts.
        let back = switched.addingTimeInterval(15)
        vm.recordDriftSample(xInCra, seconds: 15, now: back)
        XCTAssertTrue(vm.evaluateCoachGuard(now: back))
        XCTAssertEqual(vm.coachPanel?.questionID, "guard.interrupt.x.com")
        XCTAssertEqual(host.shown.count, 1)
    }

    func testClosingAPanelQuietsTheNextOnesThenAGenuineReturnShows() throws {
        let (vm, host) = try makeViewModel()
        var now = lateEvening
        feed(vm, xInCra, minutes: 9, endingAt: now)
        XCTAssertTrue(vm.evaluateCoachGuard(now: now))
        vm.dismissCoachInterventionWindow(now: now.addingTimeInterval(5))
        XCTAssertNil(vm.coachPanel)

        // The very next tick: no question, no hourly, no rescue stacked on the dismissal.
        let tick = now.addingTimeInterval(20)
        XCTAssertEqual(vm.coachPresentationVerdict(kind: .question, questionID: "guard.ask.dk.kildahl.cra", now: tick), .drop(.justDismissed))
        XCTAssertEqual(vm.coachPresentationVerdict(kind: .rescue, level: .drifting, now: tick), .drop(.justDismissed))
        XCTAssertEqual(vm.coachPresentationVerdict(kind: .landing, now: tick), .show, "the user's own block is unaffected")
        vm.testingCoachIdleTick(now: tick)
        XCTAssertNil(vm.coachPanel)
        XCTAssertEqual(host.shown.count, 1)

        // Ten minutes on, still on X: one small panel again, never larger.
        now = now.addingTimeInterval(CoachPresentationGate.dismissalQuiet + 5)
        feed(vm, xInCra, minutes: 10, endingAt: now)
        XCTAssertTrue(vm.evaluateCoachGuard(now: now))
        XCTAssertEqual(vm.coachPanel?.questionID, "guard.interrupt.x.com")
        XCTAssertNil(vm.pauseScreen)
        XCTAssertEqual(host.shown.count, 2)
    }

    func testAnIgnoredPanelReducesInterruptionAnUnseenOneDoesNot() throws {
        let (vm, _) = try makeViewModel()
        let now = lateEvening
        feed(vm, xInCra, minutes: 9, endingAt: now)
        XCTAssertTrue(vm.evaluateCoachGuard(now: now))
        let panel = try XCTUnwrap(vm.coachPanel)
        // Someone at the desk (idle 0) let it time out: ignored, so quieter.
        vm.coachPanelTimedOut(id: panel.id, now: now.addingTimeInterval(30))
        XCTAssertEqual(vm.coachLastDismissalAt, now.addingTimeInterval(30))

        let (away, _) = try makeViewModel()
        feed(away, xInCra, minutes: 9, endingAt: now)
        XCTAssertTrue(away.evaluateCoachGuard(now: now))
        let unseen = try XCTUnwrap(away.coachPanel)
        away.systemIdleSecondsProvider = { 600 }
        away.coachPanelTimedOut(id: unseen.id, now: now.addingTimeInterval(30))
        XCTAssertNil(away.coachLastDismissalAt, "nobody saw it: not a dismissal")
    }

    func testTheLandingCueReplacesTheDriftCheckAndNeverTheReverse() throws {
        let (vm, host) = try makeViewModel()
        let message = CoachMessageComposer.neutralFallback(isInSession: true)
        XCTAssertTrue(vm.presentCoachPanel(CoachPanelPresentation(kind: .inSessionDrift, message: message)))
        XCTAssertTrue(vm.presentCoachPanel(CoachPanelPresentation(kind: .landing, message: message)))
        XCTAssertEqual(vm.lastCoachPresentationVerdict, .replace)
        XCTAssertFalse(vm.presentCoachPanel(CoachPanelPresentation(kind: .inSessionDrift, message: message)))
        XCTAssertEqual(vm.lastCoachPresentationVerdict, .drop(.occupied))
        XCTAssertEqual(vm.coachPanel?.kind, .landing)
        XCTAssertEqual(host.shown.map(\.kind), [.inSessionDrift, .landing])
    }

    func testDoneForTodayStopsTheCoachButNotTheUsersBlock() throws {
        let (vm, _) = try makeViewModel()
        let now = lateEvening
        feed(vm, xInCra, minutes: 9, endingAt: now)
        XCTAssertTrue(vm.evaluateCoachGuard(now: now))
        vm.performCoachPanelSecondary(.doneForToday, now: now)
        XCTAssertNil(vm.coachPanel)
        let later = now.addingTimeInterval(20 * 60)
        XCTAssertEqual(vm.coachPresentationVerdict(kind: .rescue, level: .lost, now: later), .drop(.offDuty))
        XCTAssertEqual(vm.coachPresentationVerdict(kind: .plannedStart, now: later), .drop(.offDuty))
        XCTAssertEqual(vm.coachPresentationVerdict(kind: .returnFromBreak, now: later), .show)
        feed(vm, xInCra, minutes: 10, endingAt: later)
        XCTAssertFalse(vm.evaluateCoachGuard(now: later))
        XCTAssertNil(vm.coachPanel)
    }

    func testHostileLegacyPreferencesStillGetOneSmallNudge() throws {
        let (vm, host) = try makeViewModel()
        vm.settings?.coachPauseScreenEnabled = true
        let now = lateEvening
        feed(vm, xInCra, minutes: 9, endingAt: now)
        vm.testingCoachIdleTick(now: now)
        XCTAssertEqual(host.shown.count, 1)
        XCTAssertEqual(vm.coachPanel?.kind, .rescue)
        XCTAssertNil(vm.pauseScreen)
    }

    // MARK: Factory

    private func makeViewModel() throws -> (TimerViewModel, RecordingPanelHost) {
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
        vm.shareSignalsProvider = { SharePrivacy.Signals() }
        vm.coachExploreSizes = false
        let settings = AppSettings()
        container.mainContext.insert(settings)
        vm.configureForEvidence(modelContext: container.mainContext, settings: settings)
        vm.calendarAvailabilityProvider = { _ in .unknown }
        vm.systemIdleSecondsProvider = { 0 }
        settings.coachIdleStarterEnabled = true
        settings.coachOnScreenPromptsEnabled = true
        settings.coachPauseScreenEnabled = false
        settings.coachSuppressPopupsDuringScreenShare = false
        settings.coachQuietStartMinute = 30
        settings.coachQuietEndMinute = 420
        settings.coachStyle = .challenger
        settings.coachCollectRawDomains = true
        try container.mainContext.save()
        vm.availabilityModelOverride = .empty
        vm.refreshCoachModelsIfNeeded(force: true)
        defaults.set(WeeklyPriority.weekStart(for: Date()).timeIntervalSince1970, forKey: TimerViewModel.weeklyInviteDefaultsKey)
        let host = RecordingPanelHost()
        vm.coachPanelHost = host
        return (vm, host)
    }
}
