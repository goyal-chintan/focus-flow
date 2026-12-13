import XCTest
import SwiftUI
import AppKit
import SwiftData
@testable import FocusFlow

/// Existing contract data must remain readable without enforcing a gate or redirect.
@MainActor
final class CoachContractTests: XCTestCase {
    var containers: [ModelContainer] = []
    private var defaultsSuite = ""
    private var defaults: UserDefaults!
    private let calendar = Calendar.current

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

    func at(_ hour: Int, _ minute: Int = 0, dayOffset: Int = 0) -> Date {
        let today = calendar.startOfDay(for: Date())
        return calendar.date(byAdding: .minute, value: (dayOffset * 24 + hour) * 60 + minute, to: today)!
    }

    private let terms = CoachContract.Terms(
        blocks: [.init(startMinute: 23 * 60, minutes: 25), .init(startMinute: 23 * 60 + 30, minutes: 25)],
        replacementURL: "https://www.scaler.com",
        ifThen: "open Scaler and solve one problem",
        projectName: "Learning"
    )

    let xInCra = TimerViewModel.DriftFrontmost(
        bundleIdentifier: "dk.kildahl.cra", appName: "Cra", browserHost: "x.com",
        displayName: "X", category: .distracting
    )

    // MARK: Days and windows

    func testHalfPastMidnightBelongsToTheEveningBefore() {
        let evening = at(23)
        XCTAssertEqual(CoachContract.dayKey(at(0, 30, dayOffset: 1)), CoachContract.dayKey(evening))
        XCTAssertNotEqual(CoachContract.dayKey(at(6, 0, dayOffset: 1)), CoachContract.dayKey(evening))
    }

    func testProtectedTimeIsBothBlocksPlusHalfAnHourBefore() {
        let key = CoachContract.dayKey(at(23))
        let day = CoachContract.Day(day: key, blocks: terms.blocks, leadMinutes: 30, status: .committed, arm: .friction, committedAt: at(20))
        let intervals = CoachContract.protectedIntervals(day)
        XCTAssertEqual(intervals.count, 1, "the 5-minute break between blocks stays protected")
        XCTAssertEqual(intervals.first?.start, at(22, 30))
        XCTAssertEqual(intervals.first?.end, at(23, 55))
        XCTAssertNil(CoachContract.protectedInterval(day, now: at(22, 29)))
        XCTAssertNotNil(CoachContract.protectedInterval(day, now: at(23, 40)))

        var skipped = day
        skipped.status = .skipped
        XCTAssertTrue(CoachContract.protectedIntervals(skipped).isEmpty)

        // A block after midnight is the next calendar day.
        let late = CoachContract.Day(day: key, blocks: [.init(startMinute: 30, minutes: 25)], leadMinutes: 30, status: .auto, arm: .friction, committedAt: at(20))
        XCTAssertEqual(CoachContract.protectedIntervals(late).first?.start, at(0, 0, dayOffset: 1))
    }

    // MARK: Defaults from history

    func testDefaultsComeFromYourEveningStartsAndWhatYouFinish() {
        // The live store's shape: Learning starts cluster at 22:00–01:00, 25-min blocks finish.
        var starts: [Date] = []
        for (hour, count) in [(22, 7), (23, 12), (0, 13), (1, 9), (11, 10)] {
            for i in 0..<count { starts.append(at(hour, (i * 7) % 60, dayOffset: -i)) }
        }
        let defaults = CoachContract.derive(
            starts: starts,
            finishedMinutes: Array(repeating: 25, count: 71) + Array(repeating: 50, count: 8),
            inBlockDomains: ["domain:scaler.com": 593 * 60, "domain:x.com": 8 * 60, "app:com.anthropic.claudefordesktop": 145 * 60]
        )
        XCTAssertEqual(defaults.blocks.count, 2)
        XCTAssertEqual(defaults.blocks.first?.minutes, 25)
        XCTAssertEqual(defaults.blocks.first?.startMinute, 23 * 60, "a quarter of evening starts are by 23:00")
        XCTAssertEqual(defaults.blocks.last?.startMinute, 23 * 60 + 30)
        XCTAssertEqual(defaults.replacementURL, "https://scaler.com")

        let none = CoachContract.derive(starts: [], finishedMinutes: [], inBlockDomains: [:])
        XCTAssertEqual(none.blocks.first?.startMinute, 22 * 60)
        XCTAssertNil(none.replacementURL)
    }

    func testSleepIsLearnedFromYourLastActivity() {
        // Last active 00:00–02:00 on most nights: sleep starts after that, not at a fixed 00:30.
        let nights = [1440, 1500, 1500, 1560, 1500, 1440, 1560, 1620]
        let sleep = CoachContract.learnedSleepMinute(lastActive: nights)
        XCTAssertEqual(sleep, 1560 + 30)
        XCTAssertNil(CoachContract.learnedSleepMinute(lastActive: [1500, 1500]))
        XCTAssertTrue(CoachContract.isAsleep(at(3, 0, dayOffset: 1), sleepMinute: 1590, wakeMinute: 420))
        XCTAssertFalse(CoachContract.isAsleep(at(1, 0, dayOffset: 1), sleepMinute: 1590, wakeMinute: 420))
    }

    // MARK: Experiment

    func testArmsAreStableAndAboutFourInFive() {
        let start = "2026-12-10"
        XCTAssertEqual(CoachContract.arm(for: start, experimentStart: start), .friction, "the first evening shows the lever")
        var friction = 0
        let base = CoachContract.midnight(of: start)!
        for offset in 0..<400 {
            let key = CoachContract.dayKey(calendar.date(byAdding: .day, value: offset, to: base)!.addingTimeInterval(12 * 3600))
            XCTAssertEqual(CoachContract.arm(for: key, experimentStart: key), .friction)
            if CoachContract.stableHash(key) % 100 < 80 { friction += 1 }
        }
        XCTAssertGreaterThan(friction, 280)
        XCTAssertLessThan(friction, 360)
        XCTAssertEqual(CoachContract.arm(for: "2026-12-30", experimentStart: start), .friction, "after 14 days, always on")
        XCTAssertEqual(CoachContract.arm(for: "2026-12-12", experimentStart: start), CoachContract.arm(for: "2026-12-12", experimentStart: start))
    }

    // MARK: Historical experiment simulation (not an app decision)

    private func frictionInput(kind: CoachGuard.Kind = .derailer, protected: Bool = true, arm: CoachContract.Arm = .friction) -> CoachContract.FrictionInput {
        let now = at(23, 10)
        let day = CoachContract.Day(day: CoachContract.dayKey(now), blocks: terms.blocks, leadMinutes: 30, status: .committed, arm: arm, committedAt: at(20))
        return CoachContract.FrictionInput(
            now: now, day: day,
            protected: protected ? CoachContract.protectedInterval(day, now: now) : nil,
            eveningBehind: false, sessionActive: false, screenShare: false, asleep: false, userIdleSeconds: 0,
            gateShowing: false,
            current: .init(at: now, seconds: 5, kind: kind, key: "x.com", name: "X"),
            currentIsBrowser: true, allowances: [:], opensUsed: 0, lastGateAt: [:], redirectReady: false
        )
    }

    func testHistoricalFrictionSimulationRequiresAnExplicitDay() {
        var orphan = frictionInput(protected: false)
        orphan.day = nil
        orphan.eveningBehind = true
        XCTAssertEqual(CoachContract.decideFriction(orphan), .none)
        XCTAssertEqual(CoachContract.decideFriction(frictionInput()), .gate(key: "x.com", name: "X", opensLeft: 2))
        XCTAssertEqual(CoachContract.decideFriction(frictionInput(kind: .work)), .none)
        XCTAssertEqual(CoachContract.decideFriction(frictionInput(protected: false)), .none)

        var evening = frictionInput(protected: false)
        evening.eveningBehind = true
        XCTAssertEqual(CoachContract.decideFriction(evening), .gate(key: "x.com", name: "X", opensLeft: 2), "after 19:00 while behind too")

        var allowed = frictionInput()
        allowed.allowances = ["x.com": allowed.now.addingTimeInterval(60)]
        XCTAssertEqual(CoachContract.decideFriction(allowed), .allowed(key: "x.com"))

        var recent = frictionInput()
        recent.lastGateAt = ["x.com": recent.now.addingTimeInterval(-20)]
        XCTAssertEqual(CoachContract.decideFriction(recent), .none, "Esc: back in 45 s, not at once")
        recent.lastGateAt = ["x.com": recent.now.addingTimeInterval(-50)]
        XCTAssertNotEqual(CoachContract.decideFriction(recent), .none)

        var used = frictionInput()
        used.opensUsed = 2
        XCTAssertEqual(CoachContract.decideFriction(used), .gate(key: "x.com", name: "X", opensLeft: 0))
    }

    func testControlEveningsAndSharingAreCountedAsSilentDrift() {
        XCTAssertEqual(CoachContract.decideFriction(frictionInput(arm: .control)), .silent(key: "x.com"))
        var share = frictionInput()
        share.screenShare = true
        XCTAssertEqual(CoachContract.decideFriction(share), .silent(key: "x.com"))
        var idle = frictionInput()
        idle.userIdleSeconds = 300
        XCTAssertEqual(CoachContract.decideFriction(idle), .none)
        var asleep = frictionInput()
        asleep.asleep = true
        XCTAssertEqual(CoachContract.decideFriction(asleep), .none)
        var block = frictionInput()
        block.sessionActive = true
        XCTAssertEqual(CoachContract.decideFriction(block), .none)
    }

    func testRedirectOnlyForBrowserTabs() {
        var redirect = frictionInput()
        redirect.redirectReady = true
        XCTAssertEqual(CoachContract.decideFriction(redirect), .redirect(key: "x.com", name: "X"))
        redirect.currentIsBrowser = false
        XCTAssertEqual(CoachContract.decideFriction(redirect), .gate(key: "x.com", name: "X", opensLeft: 2))
    }

    func testTwentyMinutesOfAIToolsInProtectedTimeIsPseudoWork() {
        var log = CoachGuard.Log()
        let now = at(23, 20)
        for minute in 0..<21 {
            log.record(.init(at: now.addingTimeInterval(TimeInterval(-minute * 60)), seconds: 60, kind: .work, key: "com.anthropic.claudefordesktop", name: "Claude"))
        }
        let pseudo = CoachContract.pseudoWork(log: log, now: now)
        XCTAssertEqual(pseudo?.name, "Claude")
        XCTAssertGreaterThanOrEqual(pseudo?.minutes ?? 0, 20)

        var scaler = CoachGuard.Log()
        for minute in 0..<21 {
            scaler.record(.init(at: now.addingTimeInterval(TimeInterval(-minute * 60)), seconds: 60, kind: .work, key: "scaler.com", name: "Scaler"))
        }
        XCTAssertNil(CoachContract.pseudoWork(log: scaler, now: now))
    }

    func testRedirectScriptsSetTheFrontTab() {
        let scripts = BrowserDomainResolver.redirectScripts(bundleIdentifier: "dk.kildahl.cra", url: "https://www.scaler.com")
        XCTAssertTrue(scripts.first?.contains("set URL of active tab of front window to \"https://www.scaler.com\"") == true)
        let safari = BrowserDomainResolver.redirectScripts(bundleIdentifier: "com.apple.safari", url: "https://a.b\"; do shell script \"x")
        XCTAssertTrue(safari.first?.contains("current tab") == true)
        XCTAssertFalse(safari.joined().contains("\"; do shell"), "quotes are stripped")
    }

    // MARK: End to end

    func makeViewModel(day: CoachContract.Day? = nil) throws -> (TimerViewModel, Project) {
        let schema = Schema(FocusFlowSchema.models)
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
        settings.coachCollectRawDomains = true
        let learning = Project(name: "Learning")
        learning.area = .learning
        learning.priorityRank = 1
        learning.dailyTargetMinutes = 150
        container.mainContext.insert(learning)
        try container.mainContext.save()
        vm.availabilityModelOverride = .empty
        vm.refreshCoachModelsIfNeeded(force: true)
        vm.contractStore.terms = terms
        vm.contractStore.experimentStart = CoachContract.dayKey(at(23))
        if let day { vm.contractStore.save(day) }
        vm.contractOpenURL = { _ in }
        return (vm, learning)
    }

    func tonight(_ arm: CoachContract.Arm = .friction, status: CoachContract.Status = .committed) -> CoachContract.Day {
        CoachContract.Day(day: CoachContract.dayKey(at(23)), blocks: terms.blocks, leadMinutes: 30, status: status, arm: arm, committedAt: at(20), projectName: "Learning")
    }

    func testReallyDoneAt013346ProtectsTheEveningWithoutAContractDay() throws {
        let (vm, _) = try makeViewModel()
        let now = at(1, 33, dayOffset: 1).addingTimeInterval(46)
        let context = try XCTUnwrap(containers.last?.mainContext)
        for offset in -7 ... -1 {
            context.insert(ActivityHour(hourStart: at(2, dayOffset: offset), key: "domain:youtube.com",
                                        label: "YouTube", projectID: nil, inBlock: false, seconds: 1200))
        }
        try context.save()
        let video = TimerViewModel.DriftFrontmost(bundleIdentifier: "dk.kildahl.cra", appName: "Cra",
                                                   browserHost: "youtube.com", displayName: "YouTube", category: .distracting)
        for minute in 0..<9 {
            vm.recordDriftSample(video, seconds: 60, now: now.addingTimeInterval(Double(minute - 9) * 60))
        }
        XCTAssertFalse(vm.evaluateCoachGuard(now: now), "00:30 is quiet even with late activity history")
        let done = CoachQuestionChoice(id: "done", title: "Really done")
        // "Back at…?" answers the user's own Done (`offerBackAt` presents it as user-requested).
        vm.presentUserRequestedCoachPanel(.init(kind: .question, message: CoachMessageComposer.neutralFallback(isInSession: false),
                                                createdAt: now, questionID: "back_at", choices: [done]))
        vm.answerCoachQuestion(done, now: now)
        XCTAssertTrue(vm.coachJournal.recent.contains { $0.code == .backAt && $0.kind == .declined })
        XCTAssertTrue(vm.coachJournal.recent.contains { $0.code == .released })
        vm.settings?.coachQuietStartMinute = 420 // Disable scheduled quiet: the explicit choice must suffice.
        for seconds in [10, 62, 110, 158] {
            let time = now.addingTimeInterval(Double(seconds))
            vm.recordDriftSample(video, seconds: 5, now: time)
            vm.evaluateContract(now: time)
            XCTAssertFalse(vm.evaluateCoachGuard(now: time))
            XCTAssertNil(vm.coachPanel)
            XCTAssertNil(vm.pauseScreen)
            XCTAssertNil(vm.frictionGate)
            XCTAssertNil(vm.contractDay(now: time))
        }
        XCTAssertFalse(vm.coachJournal.recent.contains { $0.kind == .shown })
        XCTAssertFalse(vm.coachQuietNow(at(7, dayOffset: 1)), "after-midnight Done must not mute the next day")
    }

    func testLegacyContractNeverTakesOverCraOrSuppressesTheEightMinuteNudge() throws {
        let (vm, _) = try makeViewModel(day: tonight())
        let host = RecordingGateHost()
        vm.frictionGateHost = host
        vm.contractOpenURL = { _ in XCTFail("must not open a replacement URL") }
        let now = at(22, 40)
        for minute in 0..<8 {
            vm.recordDriftSample(xInCra, seconds: 60, now: now.addingTimeInterval(Double(minute * 60)))
        }
        XCTAssertTrue(host.shown.isEmpty)
        XCTAssertNil(vm.frictionGate)
        XCTAssertTrue(vm.evaluateCoachGuard(now: now.addingTimeInterval(8 * 60)))
        XCTAssertEqual(vm.coachPanel?.questionID, "guard.interrupt.x.com")
        XCTAssertFalse(vm.coachJournal.recent.contains { $0.code == .contractGate || $0.code == .contractRedirect })
        XCTAssertEqual(vm.contractLedgerResult(now: now)?.gates, 0)
    }

    func testUnansweredEveningNeverCreatesACommitmentOrGate() throws {
        let (vm, _) = try makeViewModel()
        for time in [at(20), at(22, 30), at(23, 10), at(0, 15, dayOffset: 1)] {
            vm.evaluateContract(now: time)
            vm.recordDriftSample(xInCra, seconds: 5, now: time)
            XCTAssertNil(vm.contractDay(now: time))
            XCTAssertNil(vm.contractLedgerResult(now: time))
            XCTAssertNil(vm.frictionGate)
            XCTAssertNil(vm.coachPanel)
        }
        XCTAssertTrue(vm.contractStore.ledger.isEmpty)
        XCTAssertFalse(vm.coachJournal.recent.contains { $0.code == .contractCommit || $0.code == .contractGate })
    }

    func testControlEveningCountsSilentDriftAndShowsNothing() throws {
        let (vm, _) = try makeViewModel(day: tonight(.control))
        let host = RecordingGateHost()
        vm.frictionGateHost = host
        let now = at(23, 5)
        for second in stride(from: 0, to: 120, by: 5) {
            vm.recordDriftSample(xInCra, seconds: 5, now: now.addingTimeInterval(TimeInterval(second)))
        }
        XCTAssertNil(vm.frictionGate)
        XCTAssertTrue(host.shown.isEmpty)
        let result = try XCTUnwrap(vm.contractLedgerResult(now: now))
        XCTAssertEqual(result.silentDriftSeconds, 120)
        XCTAssertEqual(result.protectedPullSeconds, 120)
    }

    func testLegacyRedirectFlagDoesNotNavigateOrFallBackToAGate() throws {
        let (vm, _) = try makeViewModel(day: tonight())
        var redirect = terms
        redirect.redirect = true
        vm.contractStore.terms = redirect
        let host = RecordingGateHost()
        vm.frictionGateHost = host
        vm.contractOpenURL = { _ in XCTFail("must not open a replacement URL") }
        let now = at(23, 5)
        vm.recordDriftSample(xInCra, seconds: 5, now: now)
        XCTAssertNil(vm.frictionGate)
        XCTAssertFalse(vm.coachJournal.recent.contains { $0.code == .contractRedirect })
        XCTAssertEqual(vm.contractLedgerResult(now: now)?.redirects, 0)
        XCTAssertTrue(host.shown.isEmpty)
    }

    func testManualPopoverCommitStillCounts() throws {
        let (vm, _) = try makeViewModel()
        let now = at(20)
        XCTAssertNil(vm.contractDay(now: now))
        vm.commitContract(.committed, now: now)
        XCTAssertNil(vm.coachPanel)
        XCTAssertEqual(vm.contractDay(now: now)?.status, .committed)
        XCTAssertEqual(vm.contractCard?.title, "Tonight · Learning 0 of 50 min")
        vm.evaluateContract(now: now.addingTimeInterval(60 * 60))
        XCTAssertNil(vm.coachPanel)
    }

    func testOldAutoDayIsNotAnExplicitCommitmentOrANewLedgerRow() throws {
        let (vm, _) = try makeViewModel(day: tonight(status: .auto))
        let now = at(23, 5)
        vm.evaluateContract(now: now)
        vm.recordDriftSample(xInCra, seconds: 5, now: now)
        XCTAssertTrue(vm.contractCard?.needsCommit == true)
        XCTAssertNil(vm.contractLedgerResult(now: now))
        XCTAssertEqual(vm.contractStore.day(CoachContract.dayKey(now))?.status, .auto, "historical data survives")
        XCTAssertTrue(vm.contractStore.ledger.isEmpty)
        XCTAssertNil(vm.frictionGate)
    }

    func testJustOneBlockAndNotTonight() throws {
        let (vm, _) = try makeViewModel()
        vm.commitContract(.committed, oneBlock: true, now: at(20))
        XCTAssertEqual(vm.contractDay(now: at(20))?.plannedMinutes, 25)
        vm.commitContract(.skipped, now: at(20))
        XCTAssertNil(CoachContract.protectedInterval(vm.contractDay(now: at(23)), now: at(23)))
    }

    func testContractDoesNotAddASecondPseudoWorkPrompt() throws {
        let (vm, _) = try makeViewModel(day: tonight())
        let claude = TimerViewModel.DriftFrontmost(bundleIdentifier: "com.anthropic.claudefordesktop", appName: "Claude", browserHost: nil, displayName: "Claude", category: .productive)
        let now = at(23, 10)
        for minute in stride(from: 21, through: 0, by: -1) {
            vm.recordDriftSample(claude, seconds: 60, now: now.addingTimeInterval(TimeInterval(-minute * 60)))
        }
        vm.evaluateContract(now: now)
        XCTAssertNil(vm.coachPanel)
    }

    func testAnUnreadBrowserForHalfAnHourSaysSoInTheMenuBar() throws {
        let (vm, _) = try makeViewModel()
        vm.settings?.coachShowDriftInMenuBar = true
        let unread = TimerViewModel.DriftFrontmost(bundleIdentifier: "dk.kildahl.cra", appName: "Cra", browserHost: nil, displayName: "Cra", category: .neutral)
        let now = at(15)
        for minute in stride(from: 31, through: 0, by: -1) {
            vm.recordDriftSample(unread, seconds: 60, now: now.addingTimeInterval(TimeInterval(-minute * 60)))
        }
        vm.refreshCoachPush(now: now)
        let push = try XCTUnwrap(vm.coachPush)
        XCTAssertTrue(push.fixesSensing)
        XCTAssertEqual(push.menuText, "Can't read Cra · fix")
        vm.hideContractSensingToday(now: now)
        XCTAssertFalse(vm.coachPush?.fixesSensing ?? false)
    }

    func testProgressCountsDaysMetAndComparesArms() {
        let results = [
            CoachContract.DayResult(day: "2026-12-10", arm: .friction, status: .committed, plannedMinutes: 50, plannedBlocks: 2, learningMinutes: 55),
            CoachContract.DayResult(day: "2026-12-11", arm: .control, status: .auto, plannedMinutes: 50, plannedBlocks: 2, learningMinutes: 10),
            CoachContract.DayResult(day: "2026-12-12", arm: .friction, status: .committed, plannedMinutes: 50, plannedBlocks: 2, learningMinutes: 25),
        ]
        let progress = CoachContract.progress(results: results, today: "2026-12-13", experimentStart: "2026-12-10")
        XCTAssertEqual(progress.dayIndex, 3)
        XCTAssertEqual(progress.daysMet, 1)
        XCTAssertEqual(progress.daysJudged, 2)
        XCTAssertEqual(progress.frictionLearningAvg, 40)
        XCTAssertNil(progress.controlLearningAvg)
        XCTAssertEqual(progress.learningHoursLast7, 80.0 / 60, accuracy: 0.01)
    }
}

@MainActor
final class RecordingGateHost: CoachFrictionGateHosting {
    private(set) var shown: [CoachFrictionGate] = []
    private(set) var hideCount = 0
    func showGate(_ gate: CoachFrictionGate) { shown.append(gate) }
    func hideGate() { hideCount += 1 }
}

extension CoachContractTests {
    func testAMetContractEndsTheEveningsFriction() throws {
        let (vm, learning) = try makeViewModel(day: tonight())
        vm.frictionGateHost = RecordingGateHost()
        let context = try XCTUnwrap(containers.last?.mainContext)
        for start in [at(23), at(23, 30)] {
            let session = FocusSession(type: .focus, duration: 25 * 60, project: learning)
            session.startedAt = start
            session.endedAt = start.addingTimeInterval(25 * 60)
            session.completed = true
            context.insert(session)
        }
        try context.save()
        let now = at(23, 58)
        XCTAssertEqual(vm.contractLedgerResult(now: now)?.learningMinutes, 50)
        vm.recordDriftSample(xInCra, seconds: 5, now: now)
        XCTAssertNil(vm.frictionGate, "50 of 50: the evening is yours")
    }
}

/// `FOCUSFLOW_CAPTURE_OUTPUT_DIR=<dir> swift test --filter ContractCaptureTests` renders the pause
/// and the popover card (layout only; judge colour from real screenshots).
@MainActor
final class ContractCaptureTests: XCTestCase {
    func testCaptureContractSurfaces() throws {
        guard let dir = ProcessInfo.processInfo.environment["FOCUSFLOW_CAPTURE_OUTPUT_DIR"] else { throw XCTSkip("no capture dir") }
        let gate = CoachFrictionGate(
            key: "x.com", name: "X",
            scoreLine: "Learning 0 of 50 · 23:14",
            detail: "X in protected time (until 23:55). Your plan: open scaler.com and solve one problem",
            startTitle: "Start 25 on SQL Questions", opensLeft: 2
        )
        let card = ContractCardState(
            title: "Tonight · Learning 0 of 50 min",
            detail: "2 × 25 at 23:00 and 23:30 · protected from 22:30",
            progress: "Day 1 of 14 · 7 days: 0.4 h (goal 10)",
            needsCommit: true, isProtectedNow: false, isControl: false
        )
        let views: [(String, AnyView, CGSize)] = [
            ("contract_gate_wait", AnyView(FrictionGateView(gate: gate).background(Color.gray.opacity(0.4))), CGSize(width: 1280, height: 800)),
            ("contract_gate_choice", AnyView(FrictionGateView(gate: gate, skipWait: true).background(Color.gray.opacity(0.4))), CGSize(width: 1280, height: 800)),
            ("contract_card", AnyView(PopoverContractCard(card: card).padding(16).background(Color(nsColor: .windowBackgroundColor))), CGSize(width: 300, height: 140)),
        ]
        for (name, view, size) in views {
            let renderer = ImageRenderer(content: view.frame(width: size.width, height: size.height))
            renderer.scale = 2
            let image: NSImage = try XCTUnwrap(renderer.nsImage)
            let tiff = try XCTUnwrap(image.tiffRepresentation)
            let png = try XCTUnwrap(NSBitmapImageRep(data: tiff)?.representation(using: .png, properties: [:]))
            try png.write(to: URL(fileURLWithPath: dir).appendingPathComponent("\(name).png"))
        }
    }
}
