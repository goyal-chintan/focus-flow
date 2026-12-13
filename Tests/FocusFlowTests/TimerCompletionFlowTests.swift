import XCTest
import SwiftData
@testable import FocusFlow

@MainActor
final class TimerCompletionFlowTests: XCTestCase {
    func testContinueOvertimeActionKeepsOvertimeActive() throws {
        let container = try makeInMemoryContainer()
        let vm = TimerViewModel()
        vm.systemIdleSecondsProvider = { 0 } // at the desk (v4 presence gate)
        vm.coachExploreSizes = false
        vm.configure(modelContext: container.mainContext)
        defer { AppUsageTracker.shared.stop() }

        vm.state = .idle
        vm.isOvertime = true
        vm.overtimeSeconds = 42
        vm.showSessionComplete = true

        vm.continueAfterCompletion(action: .continueOvertime)

        XCTAssertTrue(vm.isOvertime)
        XCTAssertEqual(vm.overtimeSeconds, 42)
        XCTAssertEqual(vm.state, .idle)
        XCTAssertFalse(vm.showSessionComplete)
    }

    /// 17 Nov 2026: overtime wrote the block's endedAt every second, so every open page that reads
    /// blocks (Insights: ~0.65 s a draw on real data) redrew every second and the app stuck at 100%
    /// CPU. Overtime now moves endedAt with the 30 s save, and leaving overtime stamps the real end.
    func testOvertimeDoesNotRewriteTheBlockEverySecondButEndsItExactly() throws {
        let container = try makeInMemoryContainer()
        let vm = TimerViewModel(defaults: cleanDefaults("overtimeDone"))
        vm.systemIdleSecondsProvider = { 0 }
        vm.coachExploreSizes = false
        vm.configure(modelContext: container.mainContext)
        defer { AppUsageTracker.shared.stop() }

        vm.startFocus()
        let session = try XCTUnwrap(try container.mainContext.fetch(FetchDescriptor<FocusSession>()).first)
        let landed = Date().addingTimeInterval(-600)
        session.endedAt = landed
        vm.state = .idle // a finished block runs over as idle + overtime
        vm.isOvertime = true
        vm.overtimeSeconds = 1

        RunLoop.main.run(until: Date(timeIntervalSinceNow: 2.3))
        XCTAssertGreaterThanOrEqual(vm.overtimeSeconds, 3, "The overtime clock still ticks")
        XCTAssertEqual(session.endedAt, landed, "No per-second write to the block")

        vm.continueAfterCompletion(action: .endSession)
        let ended = try XCTUnwrap(session.endedAt)
        XCTAssertLessThan(abs(ended.timeIntervalSinceNow), 2, "Leaving overtime ends the block now")
    }

    func testContinueFocusingRetainsCurrentSessionForStopLifecycle() throws {
        let container = try makeInMemoryContainer()
        let vm = TimerViewModel()
        vm.systemIdleSecondsProvider = { 0 } // at the desk (v4 presence gate)
        vm.coachExploreSizes = false
        vm.configure(modelContext: container.mainContext)
        defer { AppUsageTracker.shared.stop() }

        vm.state = .idle
        vm.isOvertime = true
        vm.showSessionComplete = true

        vm.continueAfterCompletion(action: .continueFocusing)
        vm.stop()

        let sessions = try container.mainContext.fetch(FetchDescriptor<FocusSession>())
        let unfinished = sessions.filter { $0.endedAt == nil }
        XCTAssertEqual(unfinished.count, 0)
    }

    func testContinueAfterCompletionTakeBreakKeepsLastCompletedFocusContext() throws {
        let container = try makeInMemoryContainer()
        let vm = TimerViewModel()
        vm.systemIdleSecondsProvider = { 0 } // at the desk (v4 presence gate)
        vm.coachExploreSizes = false
        vm.configure(modelContext: container.mainContext)
        defer { AppUsageTracker.shared.stop() }

        vm.startFocus()
        let active = try XCTUnwrap(container.mainContext.fetch(FetchDescriptor<FocusSession>()).first)
        active.startedAt = Date().addingTimeInterval(-6 * 60)
        try container.mainContext.save()
        vm.stopForReflection()

        XCTAssertNotNil(vm.lastCompletedSession)
        XCTAssertEqual(vm.lastCompletedSession?.type, .focus)

        vm.continueAfterCompletion(action: .takeBreak(duration: nil))

        XCTAssertEqual(vm.state, .onBreak(.shortBreak))
        XCTAssertNotNil(vm.lastCompletedSession)
        XCTAssertEqual(vm.lastCompletedSession?.type, .focus)
    }

    func testSkipBreakStartsNextFocusBlockInsteadOfEndingCycle() throws {
        let container = try makeInMemoryContainer()
        let vm = TimerViewModel()
        vm.systemIdleSecondsProvider = { 0 } // at the desk (v4 presence gate)
        vm.coachExploreSizes = false
        vm.configure(modelContext: container.mainContext)
        defer { AppUsageTracker.shared.stop() }

        vm.state = .onBreak(.shortBreak)
        vm.skipBreak()

        XCTAssertEqual(vm.state, .focusing)
        XCTAssertFalse(vm.isOvertime)
        XCTAssertGreaterThan(vm.remainingSeconds, 0)
    }

    func testExplicitSkipReasonCreatesSuppressionReleaseWindow() throws {
        let container = try makeInMemoryContainer()
        let vm = TimerViewModel(defaults: cleanDefaults("skipDone"))
        vm.systemIdleSecondsProvider = { 0 } // at the desk (v4 presence gate)
        vm.coachExploreSizes = false
        vm.configure(modelContext: container.mainContext)
        defer { AppUsageTracker.shared.stop() }

        vm.handleCoachAction(.skipCheck, skipReason: .doneForToday)

        XCTAssertTrue(vm.isInReleaseWindow)
        XCTAssertEqual(vm.suppressionWindow?.reason, .offDuty)
    }

    func testMarkOffDutyEntersExplicitReleaseAndClearsPrompts() throws {
        let container = try makeInMemoryContainer()
        let vm = TimerViewModel(defaults: cleanDefaults("offDuty"))
        vm.systemIdleSecondsProvider = { 0 } // at the desk (v4 presence gate)
        vm.coachExploreSizes = false
        vm.configure(modelContext: container.mainContext)
        defer { AppUsageTracker.shared.stop() }

        vm.currentCoachQuickPromptDecision = FocusCoachDecision(
            kind: .quickPrompt,
            suggestedActions: [.skipCheck],
            message: "quick"
        )
        vm.currentIdleStarterDecision = FocusCoachDecision(
            kind: .quickPrompt,
            suggestedActions: [.startFocusNow],
            message: "idle"
        )

        vm.handleCoachAction(.markOffDuty)

        XCTAssertTrue(vm.isInReleaseWindow)
        XCTAssertEqual(vm.suppressionWindow?.reason, .offDuty)
        XCTAssertNil(vm.currentCoachQuickPromptDecision)
        XCTAssertNil(vm.currentIdleStarterDecision)
    }

    func testIdleStarterPromptSuppressedWhenScreenShareActiveAndEnabled() throws {
        let container = try makeInMemoryContainer()
        let vm = TimerViewModel(
            screenShareGuard: ScreenShareGuard(isScreenSharingProvider: { true })
        )
        vm.configure(modelContext: container.mainContext)
        defer { AppUsageTracker.shared.stop() }

        let settings = try XCTUnwrap(container.mainContext.fetch(FetchDescriptor<AppSettings>()).first)
        settings.antiProcrastinationEnabled = true
        settings.coachIdleStarterEnabled = true
        settings.coachSuppressPopupsDuringScreenShare = true
        try container.mainContext.save()

        vm.lastProjectSelectedAt = Date()

        vm.evaluateIdleStarterIntervention(
            idleSeconds: 10 * 60,
            frontmostCategory: .productive
        )

        XCTAssertFalse(vm.showCoachInterventionWindow)
        XCTAssertNil(vm.activeCoachInterventionDecision)
        XCTAssertNil(vm.currentIdleStarterDecision)
    }

    func testIdleStarterSuppressionRecordsReasonWhenBlockedByScreenShare() throws {
        let container = try makeInMemoryContainer()
        let vm = TimerViewModel(
            screenShareGuard: ScreenShareGuard(isScreenSharingProvider: { true })
        )
        vm.configure(modelContext: container.mainContext)
        defer { AppUsageTracker.shared.stop() }

        let settings = try XCTUnwrap(container.mainContext.fetch(FetchDescriptor<AppSettings>()).first)
        settings.antiProcrastinationEnabled = true
        settings.coachIdleStarterEnabled = true
        settings.coachSuppressPopupsDuringScreenShare = true
        try container.mainContext.save()

        vm.lastProjectSelectedAt = Date()
        vm.evaluateIdleStarterIntervention(
            idleSeconds: 10 * 60,
            frontmostCategory: .productive
        )

        XCTAssertEqual(vm.lastIdleStarterSuppressionReason, .screenShareSuppressed)
    }

    func testIdleStarterSuppressionRecordsReasonWhenReleaseWindowIsActive() throws {
        let container = try makeInMemoryContainer()
        let vm = TimerViewModel()
        vm.systemIdleSecondsProvider = { 0 } // at the desk (v4 presence gate)
        vm.coachExploreSizes = false
        vm.configure(modelContext: container.mainContext)
        defer { AppUsageTracker.shared.stop() }

        let settings = try XCTUnwrap(container.mainContext.fetch(FetchDescriptor<AppSettings>()).first)
        settings.antiProcrastinationEnabled = true
        settings.coachIdleStarterEnabled = true
        try container.mainContext.save()

        vm.enterRelease(reason: .offDuty)
        vm.lastProjectSelectedAt = Date()
        vm.evaluateIdleStarterIntervention(
            idleSeconds: 10 * 60,
            frontmostCategory: .productive
        )

        XCTAssertEqual(vm.lastIdleStarterSuppressionReason, .releaseWindowActive)
    }

    func testStartFocusClearsCoachPromptsAndQuietWindow() throws {
        let container = try makeInMemoryContainer()
        let vm = try makeCoachReadyViewModel(container: container)
        defer { AppUsageTracker.shared.stop() }

        vm.evaluateIdleStarterIntervention(idleSeconds: 10 * 60, frontmostCategory: .productive)
        XCTAssertNotNil(vm.coachPanel)
        vm.coachMenuBarPulse = true

        XCTAssertTrue(vm.startFocus())

        XCTAssertNil(vm.coachPanel)
        XCTAssertNil(vm.currentIdleStarterDecision)
        XCTAssertFalse(vm.coachMenuBarPulse)
        XCTAssertNil(vm.coachQuietUntil)
    }

    func testIdlePromptIsOnScreenAndNeverANotificationWhenNotificationsAreOff() throws {
        let container = try makeInMemoryContainer()
        let vm = try makeCoachReadyViewModel(container: container)
        defer { AppUsageTracker.shared.stop() }
        vm.coachArmOverride = nil
        vm.coachRandom = SplitMix64(seed: 7)

        NotificationService.shared.refreshAuthorizationStatus()
        XCTAssertEqual(NotificationService.shared.authorizationState, .denied)

        vm.evaluateIdleStarterIntervention(idleSeconds: 10 * 60, frontmostCategory: .distracting)

        let attempt = try XCTUnwrap(vm.coachEngine.store.attempts.first, "Every decision point is logged (v5)")
        XCTAssertNotEqual(attempt.surfaceRawValue, CoachSurface.notification.rawValue)
        if attempt.treated == true {
            XCTAssertEqual(attempt.surfaceRawValue, CoachSurface.panel.rawValue, "A start prompt lands on screen")
            XCTAssertNotNil(vm.currentIdleStarterDecision)
        } else {
            // v5: the learner may hold back on purpose; the quiet moment is logged as the control.
            XCTAssertEqual(attempt.decisionRaw, CoachPromptPolicy.decisionKey)
            XCTAssertNotNil(attempt.propensity)
            XCTAssertNil(vm.coachPanel)
        }
    }

    func testScreenShareHardPassSuppressesNotificationAndPrompt() throws {
        let container = try makeInMemoryContainer()
        let vm = TimerViewModel(screenShareGuard: ScreenShareGuard(isScreenSharingProvider: { true }))
        vm.systemIdleSecondsProvider = { 0 } // at the desk (v4 presence gate)
        vm.coachExploreSizes = false
        vm.configure(modelContext: container.mainContext)
        defer { AppUsageTracker.shared.stop() }

        let settings = try XCTUnwrap(container.mainContext.fetch(FetchDescriptor<AppSettings>()).first)
        settings.antiProcrastinationEnabled = true
        settings.coachIdleStarterEnabled = true
        settings.coachSuppressPopupsDuringScreenShare = true
        try container.mainContext.save()

        vm.lastProjectSelectedAt = Date()
        vm.evaluateIdleStarterIntervention(
            idleSeconds: 10 * 60,
            frontmostCategory: .productive
        )

        XCTAssertFalse(vm.showCoachInterventionWindow)
        XCTAssertNil(vm.coachPanel)
        XCTAssertNil(vm.currentIdleStarterDecision)
        XCTAssertEqual(vm.lastIdleStarterSuppressionReason, .screenShareSuppressed)
    }

    func testIdlePanelShowsOnScreenWithoutActivatingTheApp() throws {
        let container = try makeInMemoryContainer()
        let vm = try makeCoachReadyViewModel(container: container)
        defer { AppUsageTracker.shared.stop() }
        let host = RecordingPanelHost()
        vm.coachPanelHost = host
        var activationRequests = 0
        vm.requestAppActivation = { activationRequests += 1 }

        vm.evaluateIdleStarterIntervention(idleSeconds: 10 * 60, frontmostCategory: .productive)
        RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.1))

        XCTAssertTrue(vm.showCoachInterventionWindow)
        XCTAssertEqual(vm.coachPanel?.kind, .startNudge)
        XCTAssertEqual(host.shown.count, 1)
        XCTAssertEqual(activationRequests, 0, "Idle prompts never steal focus (requestAppActivation is retired for them)")
        // The popover keeps the same prompt as a card for when the panel auto-hides.
        XCTAssertEqual(vm.currentIdleStarterDecision?.composed, vm.coachPanel?.message)
    }

    func testIdlePanelDoesNotStack() throws {
        let container = try makeInMemoryContainer()
        let vm = try makeCoachReadyViewModel(container: container)
        defer { AppUsageTracker.shared.stop() }
        let host = RecordingPanelHost()
        vm.coachPanelHost = host

        vm.evaluateIdleStarterIntervention(idleSeconds: 10 * 60, frontmostCategory: .productive)
        let first = try XCTUnwrap(vm.coachPanel)
        vm.evaluateIdleStarterIntervention(idleSeconds: 20 * 60, frontmostCategory: .productive)

        XCTAssertEqual(vm.coachPanel?.id, first.id, "A second prompt within the cooldown/2h spacing must not stack")
        XCTAssertEqual(host.shown.count, 1)
    }

    func testIdleStarterContextSuppressesPersistedDomainEntriesWhenRawDomainCaptureDisabled() throws {
        let container = try makeInMemoryContainer()
        let vm = try makeCoachReadyViewModel(container: container)
        defer { AppUsageTracker.shared.stop() }

        let settings = try XCTUnwrap(container.mainContext.fetch(FetchDescriptor<AppSettings>()).first)
        settings.coachCollectRawDomains = false
        container.mainContext.insert(
            AppUsageEntry(
                date: Calendar.current.startOfDay(for: Date()),
                appName: "YouTube",
                bundleIdentifier: "domain:youtube.com",
                duringFocusSeconds: 0,
                outsideFocusSeconds: 30 * 60
            )
        )
        try container.mainContext.save()

        vm.evaluateIdleStarterIntervention(
            idleSeconds: 10 * 60,
            frontmostCategory: .productive
        )

        let context = try XCTUnwrap(vm.currentIdleStarterDecision?.context)
        XCTAssertNil(context.suggestedBlockTarget)
        XCTAssertNil(context.blockRecommendationReason)
        XCTAssertNil(context.topDistractingAppName)
        XCTAssertFalse(vm.currentIdleStarterDecision?.message?.contains("YouTube") ?? true)
        XCTAssertFalse(vm.currentIdleStarterDecision?.message?.contains("youtube.com") ?? true)
    }

    func testIdleStarterContextUsesPersistedDomainEntriesWhenRawDomainCaptureEnabled() throws {
        let container = try makeInMemoryContainer()
        let vm = try makeCoachReadyViewModel(container: container)
        defer { AppUsageTracker.shared.stop() }

        let settings = try XCTUnwrap(container.mainContext.fetch(FetchDescriptor<AppSettings>()).first)
        settings.coachCollectRawDomains = true
        container.mainContext.insert(
            AppUsageEntry(
                date: Calendar.current.startOfDay(for: Date()),
                appName: "YouTube",
                bundleIdentifier: "domain:youtube.com",
                duringFocusSeconds: 0,
                outsideFocusSeconds: 30 * 60
            )
        )
        try container.mainContext.save()

        vm.evaluateIdleStarterIntervention(
            idleSeconds: 10 * 60,
            frontmostCategory: .productive
        )

        let decision = try XCTUnwrap(vm.currentIdleStarterDecision)
        let context = try XCTUnwrap(decision.context)
        XCTAssertEqual(context.suggestedBlockTarget, "youtube.com")
        XCTAssertEqual(context.topDistractingAppName, "YouTube")
        XCTAssertEqual(context.topDistractingAppMinutes, 30)
        XCTAssertTrue(context.blockRecommendationReason?.contains("YouTube") ?? false)
        XCTAssertTrue(decision.suggestedActions.contains(.blockForProject))
    }

    func testStartFocusRequestsPopoverCloseOnCommit() throws {
        let container = try makeInMemoryContainer()
        let vm = TimerViewModel()
        vm.systemIdleSecondsProvider = { 0 } // at the desk (v4 presence gate)
        vm.coachExploreSizes = false
        vm.configure(modelContext: container.mainContext)
        defer { AppUsageTracker.shared.stop() }
        var closeRequests = 0
        vm.onPopoverCloseRequested = { closeRequests += 1 }

        vm.startFocus()

        XCTAssertEqual(vm.state, .focusing)
        XCTAssertEqual(closeRequests, 1)
    }

    func testContinueAfterCompletionEndSessionRequestsPopoverClose() throws {
        let container = try makeInMemoryContainer()
        let vm = TimerViewModel(defaults: cleanDefaults("endSession"))
        vm.systemIdleSecondsProvider = { 0 } // at the desk (v4 presence gate)
        vm.coachExploreSizes = false
        vm.configure(modelContext: container.mainContext)
        defer { AppUsageTracker.shared.stop() }
        var closeRequests = 0
        vm.onPopoverCloseRequested = { closeRequests += 1 }

        vm.startFocus()
        let active = try XCTUnwrap(container.mainContext.fetch(FetchDescriptor<FocusSession>()).first)
        active.startedAt = Date().addingTimeInterval(-8 * 60)
        try container.mainContext.save()
        vm.stopForReflection()

        vm.continueAfterCompletion(action: .endSession)

        XCTAssertEqual(closeRequests, 3) // startFocus + stopForReflection + continueAfterCompletion
    }

    func testConfigurePurgesExistingFocusSessionsUnderMinimumRetained() throws {
        let container = try makeInMemoryContainer()
        let now = Date()

        let shortFocus = FocusSession(type: .focus, duration: 4 * 60)
        shortFocus.startedAt = now.addingTimeInterval(-4 * 60)
        shortFocus.endedAt = now
        shortFocus.completed = true

        let longFocus = FocusSession(type: .focus, duration: 25 * 60)
        longFocus.startedAt = now.addingTimeInterval(-25 * 60)
        longFocus.endedAt = now
        longFocus.completed = true

        container.mainContext.insert(shortFocus)
        container.mainContext.insert(longFocus)
        try container.mainContext.save()

        let vm = TimerViewModel()

        vm.systemIdleSecondsProvider = { 0 } // at the desk (v4 presence gate)

        vm.coachExploreSizes = false
        vm.configure(modelContext: container.mainContext)
        defer { AppUsageTracker.shared.stop() }

        let sessions = try container.mainContext.fetch(FetchDescriptor<FocusSession>())
        let focusSessions = sessions.filter { $0.type == .focus }

        XCTAssertEqual(focusSessions.count, 1)
        XCTAssertGreaterThanOrEqual(focusSessions.first?.actualDuration ?? 0, 5 * 60)
    }

    // MARK: - Phase 1 Spine Tests

    func testDeferBreakAndStartNextBlockEndsInFocusingNotIdle() throws {
        let container = try makeInMemoryContainer()
        let vm = TimerViewModel()
        vm.systemIdleSecondsProvider = { 0 } // at the desk (v4 presence gate)
        vm.coachExploreSizes = false
        vm.configure(modelContext: container.mainContext)
        defer { AppUsageTracker.shared.stop() }

        // Put VM in onBreak so deferBreakAndStartNextBlock guard passes
        vm.state = .onBreak(.shortBreak)
        vm.deferBreakAndStartNextBlock()

        XCTAssertEqual(vm.state, .focusing, "deferBreakAndStartNextBlock must end in .focusing, not .idle")
    }

    func testCompletedBlockContextIsNonNilAfterFocusSessionCompletes() throws {
        let container = try makeInMemoryContainer()
        let vm = TimerViewModel()
        vm.systemIdleSecondsProvider = { 0 } // at the desk (v4 presence gate)
        vm.coachExploreSizes = false
        vm.configure(modelContext: container.mainContext)
        defer { AppUsageTracker.shared.stop() }

        vm.startFocus()
        let active = try XCTUnwrap(container.mainContext.fetch(FetchDescriptor<FocusSession>()).first)
        active.startedAt = Date().addingTimeInterval(-6 * 60)
        try container.mainContext.save()
        vm.stopForReflection()

        XCTAssertNotNil(vm.completedBlockContext, "completedBlockContext must be set after a focus session completes")
    }

    func testCompletedBlockContextSurvivesDeferBreakAndStartNextBlock() throws {
        let container = try makeInMemoryContainer()
        let vm = TimerViewModel()
        vm.systemIdleSecondsProvider = { 0 } // at the desk (v4 presence gate)
        vm.coachExploreSizes = false
        vm.configure(modelContext: container.mainContext)
        defer { AppUsageTracker.shared.stop() }

        // Complete a focus session to populate completedBlockContext
        vm.startFocus()
        let active = try XCTUnwrap(container.mainContext.fetch(FetchDescriptor<FocusSession>()).first)
        active.startedAt = Date().addingTimeInterval(-6 * 60)
        try container.mainContext.save()
        vm.stopForReflection()
        vm.continueAfterCompletion(action: .takeBreak(duration: nil))

        let contextBefore = vm.completedBlockContext
        XCTAssertNotNil(contextBefore)

        // Now defer the break and start next block
        vm.deferBreakAndStartNextBlock()

        XCTAssertNotNil(vm.completedBlockContext, "completedBlockContext must survive deferBreakAndStartNextBlock()")
        XCTAssertEqual(vm.completedBlockContext?.sessionId, contextBefore?.sessionId)
    }

    func testBlockForProjectStoresAppContextTargetInBlockedApps() throws {
        let container = try makeInMemoryContainer()
        let vm = TimerViewModel()
        vm.systemIdleSecondsProvider = { 0 } // at the desk (v4 presence gate)
        vm.coachExploreSizes = false
        vm.configure(modelContext: container.mainContext)
        defer { AppUsageTracker.shared.stop() }

        let project = Project(name: "Core Architecture")
        container.mainContext.insert(project)
        vm.selectedProject = project

        vm.currentCoachQuickPromptDecision = FocusCoachDecision(
            kind: .quickPrompt,
            suggestedActions: [.blockForProject],
            message: "Block app target",
            context: FocusCoachContext(
                idleSeconds: 0,
                frontmostAppName: "Ghostty",
                frontmostBundleIdentifier: "com.mitchellh.ghostty",
                frontmostAppCategory: .neutral,
                isInActiveSession: false,
                todayFocusSeconds: 0,
                dailyGoalSeconds: 3600,
                todaySessionCount: 0,
                selectedProjectName: project.name,
                selectedWorkMode: .deepWork,
                hourOfDay: 10,
                topDistractingAppName: nil,
                topDistractingAppMinutes: 0,
                recentLowPriorityWorkCount: 0,
                suggestedBlockTarget: "app:com.mitchellh.ghostty",
                blockRecommendationReason: "ghostty drift",
                inReleaseWindow: false
            )
        )

        vm.handleCoachAction(.blockForProject)

        XCTAssertTrue(project.blockProfile?.blockedApps.contains("com.mitchellh.ghostty") ?? false)
        XCTAssertFalse(project.blockProfile?.blockedWebsites.contains("app:com.mitchellh.ghostty") ?? true)
    }

    func testBlockForProjectKeepsDomainBehaviorInBlockedWebsites() throws {
        let container = try makeInMemoryContainer()
        let vm = TimerViewModel()
        vm.systemIdleSecondsProvider = { 0 } // at the desk (v4 presence gate)
        vm.coachExploreSizes = false
        vm.configure(modelContext: container.mainContext)
        defer { AppUsageTracker.shared.stop() }

        let project = Project(name: "Research")
        container.mainContext.insert(project)
        vm.selectedProject = project

        vm.currentCoachQuickPromptDecision = FocusCoachDecision(
            kind: .quickPrompt,
            suggestedActions: [.blockForProject],
            message: "Block domain target",
            context: FocusCoachContext(
                idleSeconds: 0,
                frontmostAppName: "Safari",
                frontmostBundleIdentifier: "com.apple.Safari",
                frontmostAppCategory: .distracting,
                isInActiveSession: false,
                todayFocusSeconds: 0,
                dailyGoalSeconds: 3600,
                todaySessionCount: 0,
                selectedProjectName: project.name,
                selectedWorkMode: .deepWork,
                hourOfDay: 10,
                topDistractingAppName: nil,
                topDistractingAppMinutes: 0,
                recentLowPriorityWorkCount: 0,
                suggestedBlockTarget: "youtube.com",
                blockRecommendationReason: "youtube drift",
                inReleaseWindow: false
            )
        )

        vm.handleCoachAction(.blockForProject)

        XCTAssertTrue(project.blockProfile?.blockedWebsites.contains("youtube.com") ?? false)
    }

    func testBlockForProjectDoesNotDuplicateTargetAcrossMultipleProfiles() throws {
        let container = try makeInMemoryContainer()
        let vm = TimerViewModel()
        vm.systemIdleSecondsProvider = { 0 } // at the desk (v4 presence gate)
        vm.coachExploreSizes = false
        vm.configure(modelContext: container.mainContext)
        defer { AppUsageTracker.shared.stop() }

        let project = Project(name: "Research")
        let profileA = BlockProfile(name: "A", websites: ["youtube.com"])
        let profileB = BlockProfile(name: "B", websites: ["reddit.com"])
        container.mainContext.insert(project)
        container.mainContext.insert(profileA)
        container.mainContext.insert(profileB)
        project.blockProfiles = [profileA, profileB]
        project.blockProfile = profileA
        vm.selectedProject = project

        vm.currentCoachQuickPromptDecision = FocusCoachDecision(
            kind: .quickPrompt,
            suggestedActions: [.blockForProject],
            message: "Block domain target",
            context: FocusCoachContext(
                idleSeconds: 0,
                frontmostAppName: "Safari",
                frontmostBundleIdentifier: "com.apple.Safari",
                frontmostAppCategory: .distracting,
                isInActiveSession: false,
                todayFocusSeconds: 0,
                dailyGoalSeconds: 3600,
                todaySessionCount: 0,
                selectedProjectName: project.name,
                selectedWorkMode: .deepWork,
                hourOfDay: 10,
                topDistractingAppName: nil,
                topDistractingAppMinutes: 0,
                recentLowPriorityWorkCount: 0,
                suggestedBlockTarget: "youtube.com",
                blockRecommendationReason: "youtube drift",
                inReleaseWindow: false
            )
        )

        vm.handleCoachAction(.blockForProject)

        XCTAssertEqual(project.effectiveBlockProfiles.count, 2)
        XCTAssertEqual(project.mergedBlockedWebsites.filter { $0 == "youtube.com" }.count, 1)
    }

    func testSuggestedEarnedBreakIsCalculatedAfterMeaningfulFocusCompletion() throws {
        let container = try makeInMemoryContainer()
        let vm = TimerViewModel()
        vm.systemIdleSecondsProvider = { 0 } // at the desk (v4 presence gate)
        vm.coachExploreSizes = false
        vm.configure(modelContext: container.mainContext)
        defer { AppUsageTracker.shared.stop() }

        vm.selectedMinutes = 55
        vm.startFocus()
        let active = try XCTUnwrap(container.mainContext.fetch(FetchDescriptor<FocusSession>()).first)
        active.startedAt = Date().addingTimeInterval(-55 * 60)
        try container.mainContext.save()

        vm.stopForReflection()

        XCTAssertEqual(vm.suggestedEarnedBreakMinutes, 15)
    }

    func testChoosingSuggestedBreakStartsBreakWithSuggestedDuration() throws {
        let container = try makeInMemoryContainer()
        let vm = TimerViewModel()
        vm.systemIdleSecondsProvider = { 0 } // at the desk (v4 presence gate)
        vm.coachExploreSizes = false
        vm.configure(modelContext: container.mainContext)
        defer { AppUsageTracker.shared.stop() }

        vm.suggestedEarnedBreakMinutes = 12
        vm.state = .idle
        vm.isOvertime = true
        vm.showSessionComplete = true

        vm.continueAfterCompletion(action: .takeBreak(duration: vm.suggestedEarnedBreakSeconds))

        XCTAssertEqual(vm.state, .onBreak(.shortBreak))
        XCTAssertEqual(vm.totalSeconds, 12 * 60)
        XCTAssertEqual(vm.remainingSeconds, 12 * 60)
    }

    func testBreakOutcomeRecordedWhenReturningToFocus() throws {
        let container = try makeInMemoryContainer()
        let vm = TimerViewModel()
        vm.systemIdleSecondsProvider = { 0 } // at the desk (v4 presence gate)
        vm.coachExploreSizes = false
        vm.configure(modelContext: container.mainContext)
        defer { AppUsageTracker.shared.stop() }

        vm.startFocus()
        let focus = try XCTUnwrap(container.mainContext.fetch(FetchDescriptor<FocusSession>()).first(where: { $0.type == .focus }))
        focus.startedAt = Date().addingTimeInterval(-25 * 60)
        try container.mainContext.save()
        vm.stopForReflection()

        vm.suggestedEarnedBreakMinutes = 8
        vm.continueAfterCompletion(action: .takeBreak(duration: vm.suggestedEarnedBreakSeconds))
        // The break finishes and enters overtime, as timerCompleted() leaves it.
        vm.state = .idle
        vm.isOvertime = true
        vm.showSessionComplete = true
        vm.continueAfterCompletion(action: .continueFocusing)

        let events = try container.mainContext.fetch(FetchDescriptor<BreakLearningEvent>())
        XCTAssertEqual(events.count, 1)
        XCTAssertTrue(events[0].returnedToFocus)
    }

    // MARK: - Duplicate completion actions (a second start must not break the running block)

    func testSecondContinueFocusingDoesNotStopRunningBlock() throws {
        let container = try makeInMemoryContainer()
        let vm = TimerViewModel()
        vm.systemIdleSecondsProvider = { 0 } // at the desk (v4 presence gate)
        vm.coachExploreSizes = false
        vm.configure(modelContext: container.mainContext)
        defer { AppUsageTracker.shared.stop() }

        vm.state = .idle
        vm.isOvertime = true
        vm.showSessionComplete = true

        // Popover "Skip break" and then the still-open completion window's "Start next block".
        vm.continueAfterCompletion(action: .continueFocusing)
        let running = try XCTUnwrap(openFocusSessions(in: container).first)
        XCTAssertEqual(vm.state, .focusing)
        XCTAssertTrue(vm.timer?.isValid == true)

        vm.continueAfterCompletion(action: .continueFocusing)

        XCTAssertEqual(vm.state, .focusing)
        XCTAssertTrue(vm.timer?.isValid == true, "the running block's timer must keep ticking")
        XCTAssertEqual(try openFocusSessions(in: container).map(\.id), [running.id])
    }

    func testStaleTakeBreakDoesNotReplaceRunningFocusBlock() throws {
        let container = try makeInMemoryContainer()
        let vm = TimerViewModel()
        vm.systemIdleSecondsProvider = { 0 } // at the desk (v4 presence gate)
        vm.coachExploreSizes = false
        vm.configure(modelContext: container.mainContext)
        defer { AppUsageTracker.shared.stop() }

        vm.state = .idle
        vm.isOvertime = true
        vm.showSessionComplete = true
        vm.continueAfterCompletion(action: .continueFocusing)
        let running = try XCTUnwrap(openFocusSessions(in: container).first)

        vm.continueAfterCompletion(action: .takeBreak(duration: nil))
        vm.continueAfterCompletion(action: .endSession)

        XCTAssertEqual(vm.state, .focusing)
        XCTAssertEqual(try openFocusSessions(in: container).map(\.id), [running.id])
        XCTAssertTrue(vm.timer?.isValid == true)
        let breaks = try container.mainContext.fetch(FetchDescriptor<FocusSession>()).filter { $0.type != .focus }
        XCTAssertTrue(breaks.isEmpty)
    }

    func testStaleContinueFocusingDoesNotFreezeRunningBreak() throws {
        let container = try makeInMemoryContainer()
        let vm = TimerViewModel()
        vm.systemIdleSecondsProvider = { 0 } // at the desk (v4 presence gate)
        vm.coachExploreSizes = false
        vm.configure(modelContext: container.mainContext)
        defer { AppUsageTracker.shared.stop() }

        vm.state = .idle
        vm.isOvertime = true
        vm.showSessionComplete = true
        vm.continueAfterCompletion(action: .takeBreak(duration: nil))
        XCTAssertEqual(vm.state, .onBreak(.shortBreak))

        vm.continueAfterCompletion(action: .continueFocusing)

        XCTAssertEqual(vm.state, .onBreak(.shortBreak))
        XCTAssertTrue(vm.timer?.isValid == true, "the break must keep counting down")
    }

    func testCoachNotificationStartDuringRunningBlockKeepsBlock() throws {
        let container = try makeInMemoryContainer()
        let vm = TimerViewModel()
        vm.systemIdleSecondsProvider = { 0 } // at the desk (v4 presence gate)
        vm.coachExploreSizes = false
        vm.configure(modelContext: container.mainContext)
        defer { AppUsageTracker.shared.stop() }

        XCTAssertTrue(vm.startFocus())
        let running = try XCTUnwrap(openFocusSessions(in: container).first)

        vm.handleCoachNotificationResponse(.startFocus)

        XCTAssertEqual(vm.state, .focusing)
        XCTAssertEqual(try openFocusSessions(in: container).map(\.id), [running.id])
        XCTAssertTrue(vm.timer?.isValid == true)
        XCTAssertEqual(vm.startError, "A session is already in progress.")
    }

    // MARK: - Crash-recovery banner vs. a block started elsewhere

    /// Seeds what a relaunch after quitting mid-pause leaves: an open focus row and a paused
    /// recovery offer in the popover.
    private func seedPausedRecovery(_ vm: TimerViewModel, in container: ModelContainer) throws -> FocusSession {
        let old = FocusSession(type: .focus, duration: 25 * 60, project: nil, customLabel: nil)
        old.startedAt = Date().addingTimeInterval(-15 * 60)
        container.mainContext.insert(old)
        try container.mainContext.save()
        vm.recoveryState = CrashRecoveryState(
            sessionId: old.id,
            remainingSeconds: 15 * 60,
            totalSeconds: 25 * 60,
            isPaused: true,
            checkpointDate: Date(),
            projectId: nil,
            customLabel: nil,
            completedFocusSessions: 0
        )
        return old
    }

    func testResumeRecoveryAfterStartingNewBlockDoesNotFreezeIntoPaused() throws {
        let container = try makeInMemoryContainer()
        let vm = TimerViewModel()
        vm.systemIdleSecondsProvider = { 0 } // at the desk (v4 presence gate)
        vm.coachExploreSizes = false
        vm.configure(modelContext: container.mainContext)
        defer { AppUsageTracker.shared.stop() }
        let old = try seedPausedRecovery(vm, in: container)

        // A coach prompt starts a block, then the user taps the recovery "Resume".
        XCTAssertTrue(vm.handleCoachAction(.startFocusNow))
        let running = try XCTUnwrap(openFocusSessions(in: container).first)
        vm.resumeFromRecovery()

        XCTAssertEqual(vm.state, .focusing, "the new block must not be forced into Paused")
        XCTAssertTrue(vm.timer?.isValid == true)
        XCTAssertNil(vm.recoveryState)
        XCTAssertEqual(try openFocusSessions(in: container).map(\.id), [running.id])
        XCTAssertNotNil(old.endedAt, "the superseded session is closed, not left open")
        XCTAssertFalse(old.completed)
    }

    func testResumeRecoveryWhileRunningBlockIsPausedKeepsThatBlock() throws {
        let container = try makeInMemoryContainer()
        let vm = TimerViewModel()
        vm.systemIdleSecondsProvider = { 0 } // at the desk (v4 presence gate)
        vm.coachExploreSizes = false
        vm.configure(modelContext: container.mainContext)
        defer { AppUsageTracker.shared.stop() }
        _ = try seedPausedRecovery(vm, in: container)
        // Simulate the banner surviving the start (pre-fix state) to check the resume guard alone.
        XCTAssertTrue(vm.startFocus())
        let running = try XCTUnwrap(openFocusSessions(in: container).first)
        vm.pause()
        _ = try seedPausedRecovery(vm, in: container)

        vm.resumeFromRecovery()

        XCTAssertEqual(vm.state, .paused)
        XCTAssertNil(vm.timer, "a paused block has no ticking timer")
        vm.resume()
        XCTAssertEqual(vm.state, .focusing, "Resume must work on the user's own block")
        vm.stop()
        XCTAssertNotNil(running.endedAt, "stop() ends the user's block, not the recovered one")
        XCTAssertTrue(try openFocusSessions(in: container).isEmpty)
    }

    func testResumeRecoveryFromIdleStillRestoresPausedSession() throws {
        let container = try makeInMemoryContainer()
        let vm = TimerViewModel()
        vm.systemIdleSecondsProvider = { 0 } // at the desk (v4 presence gate)
        vm.coachExploreSizes = false
        vm.configure(modelContext: container.mainContext)
        defer { AppUsageTracker.shared.stop() }
        let old = try seedPausedRecovery(vm, in: container)

        vm.resumeFromRecovery()

        XCTAssertEqual(vm.state, .paused)
        XCTAssertEqual(vm.remainingSeconds, 15 * 60)
        XCTAssertNil(old.endedAt)
        XCTAssertNil(vm.recoveryState)
        vm.stop()
    }

    // MARK: - Pause Break (spec: break state controls must include Pause break)

    func testPauseBreakSetsPausedFlagAndDoesNotChangeState() throws {
        let container = try makeInMemoryContainer()
        let vm = TimerViewModel()
        vm.systemIdleSecondsProvider = { 0 } // at the desk (v4 presence gate)
        vm.coachExploreSizes = false
        vm.configure(modelContext: container.mainContext)
        defer { AppUsageTracker.shared.stop() }

        vm.state = .onBreak(.shortBreak)
        vm.remainingSeconds = 240

        vm.pauseBreak()

        XCTAssertTrue(vm.isBreakPaused, "pauseBreak should set isBreakPaused = true")
        XCTAssertEqual(vm.state, .onBreak(.shortBreak), "state should remain onBreak")
        XCTAssertEqual(vm.remainingSeconds, 240, "remaining seconds should be frozen at pause point")
    }

    func testResumeBreakClearsPausedFlagAndRestoresState() throws {
        let container = try makeInMemoryContainer()
        let vm = TimerViewModel()
        vm.systemIdleSecondsProvider = { 0 } // at the desk (v4 presence gate)
        vm.coachExploreSizes = false
        vm.configure(modelContext: container.mainContext)
        defer { AppUsageTracker.shared.stop() }

        vm.state = .onBreak(.shortBreak)
        vm.remainingSeconds = 180
        vm.pauseBreak()
        XCTAssertTrue(vm.isBreakPaused)

        vm.resumeBreak()

        XCTAssertFalse(vm.isBreakPaused, "resumeBreak should clear isBreakPaused")
        XCTAssertEqual(vm.state, .onBreak(.shortBreak), "state should remain onBreak after resume")
        XCTAssertEqual(vm.remainingSeconds, 180, "remaining seconds should resume from frozen value")
    }

    func testPauseBreakOutsideBreakStateIsNoOp() throws {
        let container = try makeInMemoryContainer()
        let vm = TimerViewModel()
        vm.systemIdleSecondsProvider = { 0 } // at the desk (v4 presence gate)
        vm.coachExploreSizes = false
        vm.configure(modelContext: container.mainContext)
        defer { AppUsageTracker.shared.stop() }

        vm.state = .idle
        vm.pauseBreak()

        XCTAssertFalse(vm.isBreakPaused, "pauseBreak should be no-op when not in break state")
    }

    func testStopClearsBreakPausedFlag() throws {
        let container = try makeInMemoryContainer()
        let vm = TimerViewModel()
        vm.systemIdleSecondsProvider = { 0 } // at the desk (v4 presence gate)
        vm.coachExploreSizes = false
        vm.configure(modelContext: container.mainContext)
        defer { AppUsageTracker.shared.stop() }

        vm.state = .onBreak(.shortBreak)
        vm.pauseBreak()
        XCTAssertTrue(vm.isBreakPaused)

        vm.stop()

        XCTAssertFalse(vm.isBreakPaused, "stop() should clear isBreakPaused")
    }

    // MARK: - Pause time exclusion from session duration (bug fix)

    /// Regression: actualDuration must exclude time spent paused.
    func testActualDurationExcludesPausedSeconds() throws {
        let session = FocusSession(type: .focus, duration: 1800)
        let wallElapsed: TimeInterval = 2400 // 40 min wall clock
        let pausedSeconds: TimeInterval = 600  // 10 min paused

        session.startedAt = Date().addingTimeInterval(-wallElapsed)
        session.endedAt   = Date()
        session.completed = true
        session.totalPausedSeconds = pausedSeconds

        // Active focus = 40 min - 10 min = 30 min
        XCTAssertEqual(session.actualDuration, wallElapsed - pausedSeconds, accuracy: 1,
                       "actualDuration should subtract totalPausedSeconds from wall-clock elapsed")
    }

    /// Regression: actualDuration must not go negative even with extreme pause values.
    func testActualDurationClampedToZeroWhenPausedExceedsElapsed() throws {
        let session = FocusSession(type: .focus, duration: 600)
        session.startedAt = Date().addingTimeInterval(-300)
        session.endedAt = Date()
        session.completed = false
        session.totalPausedSeconds = 1000 // more than elapsed — should clamp to 0

        XCTAssertGreaterThanOrEqual(session.actualDuration, 0,
                                    "actualDuration must never be negative")
    }

    /// Regression: sessions with zero paused seconds should behave identically to before.
    func testActualDurationWithNoPauseUnchanged() throws {
        let elapsed: TimeInterval = 1500
        let session = FocusSession(type: .focus, duration: 1500)
        session.startedAt = Date().addingTimeInterval(-elapsed)
        session.endedAt = Date()
        session.completed = true
        session.totalPausedSeconds = 0

        XCTAssertEqual(session.actualDuration, elapsed, accuracy: 1,
                       "actualDuration with no pause should equal wall-clock elapsed")
    }

    /// Regression: resume() must accumulate the pause interval into totalPausedSeconds.
    func testResumeAccumulatesPauseIntoSession() throws {
        let container = try makeInMemoryContainer()
        let vm = TimerViewModel()
        vm.systemIdleSecondsProvider = { 0 } // at the desk (v4 presence gate)
        vm.coachExploreSizes = false
        vm.configure(modelContext: container.mainContext)
        defer { AppUsageTracker.shared.stop() }

        vm.startFocus()
        // Simulate a 5-minute pause by back-dating pauseStartTime
        vm.pause()
        vm.pauseStartTime = Date().addingTimeInterval(-300) // pretend paused 5 min ago

        vm.resume()

        let sessions = try container.mainContext.fetch(FetchDescriptor<FocusSession>())
        let session = try XCTUnwrap(sessions.first)
        XCTAssertGreaterThanOrEqual(session.totalPausedSeconds, 299,
                                    "resume() should commit ~5 min of pause time into session")
    }

    /// Regression: stop() while paused must also commit in-flight pause time.
    func testStopWhilePausedAccumulatesPauseIntoSession() throws {
        let container = try makeInMemoryContainer()
        let vm = TimerViewModel()
        vm.systemIdleSecondsProvider = { 0 } // at the desk (v4 presence gate)
        vm.coachExploreSizes = false
        vm.configure(modelContext: container.mainContext)
        defer { AppUsageTracker.shared.stop() }

        vm.startFocus()
        // Back-date startedAt so the session passes the minimum-retention check
        let sessions = try container.mainContext.fetch(FetchDescriptor<FocusSession>())
        if let session = sessions.first {
            session.startedAt = Date().addingTimeInterval(-600)
            try container.mainContext.save()
        }

        vm.pause()
        vm.pauseStartTime = Date().addingTimeInterval(-180) // 3 min in-flight pause

        vm.stop()

        // After stop the session record should have accumulated pause time
        let updatedSessions = try container.mainContext.fetch(FetchDescriptor<FocusSession>())
        if let saved = updatedSessions.first {
            XCTAssertGreaterThanOrEqual(saved.totalPausedSeconds, 179,
                                        "stop() while paused should commit in-flight pause time into the session")
        }
        // State machine should be idle regardless
        XCTAssertEqual(vm.state, .idle)
    }

    /// Regression: loadTodayStats() must use actualDuration (pause-excluded) not wall-clock overlap.
    func testLoadTodayStatsExcludesPauseTime() throws {
        let container = try makeInMemoryContainer()
        let vm = TimerViewModel()
        vm.systemIdleSecondsProvider = { 0 } // at the desk (v4 presence gate)
        vm.coachExploreSizes = false
        vm.configure(modelContext: container.mainContext)
        defer { AppUsageTracker.shared.stop() }

        // Manually insert a session with 30 min wall-clock, 10 min paused → 20 min active
        let session = FocusSession(type: .focus, duration: 1800)
        session.startedAt = Calendar.current.startOfDay(for: Date()).addingTimeInterval(3600) // 1h after midnight
        session.endedAt   = session.startedAt.addingTimeInterval(1800) // 30 min wall-clock
        session.completed = true
        session.totalPausedSeconds = 600 // 10 min paused

        container.mainContext.insert(session)
        try container.mainContext.save()

        vm.loadTodayStats()

        // todayFocusTime should reflect ~20 min, NOT 30 min
        XCTAssertEqual(vm.todayFocusTime, 1200, accuracy: 5,
                       "loadTodayStats should exclude paused seconds from the daily focus total")
    }

    /// Regression: checkDayRolloverIfNeeded() must reset stats and todayFocusTime on a new calendar day
    func testCheckDayRolloverResetsStatsOnNewDay() throws {
        let container = try makeInMemoryContainer()
        let vm = TimerViewModel()
        vm.systemIdleSecondsProvider = { 0 } // at the desk (v4 presence gate)
        vm.coachExploreSizes = false
        vm.configure(modelContext: container.mainContext)
        defer { AppUsageTracker.shared.stop() }

        // Simulate stale yesterday state
        let yesterday = Calendar.current.date(byAdding: .day, value: -1, to: Calendar.current.startOfDay(for: Date()))!
        vm.todayFocusTime = 18900 // 5h 15m from yesterday
        vm.completedFocusSessions = 4
        vm.todaySessionCount = 4
        // Back-date currentDay to simulate the app running across midnight or waking from sleep
        vm.testingSetCurrentDay(yesterday)
        vm.checkDayRolloverIfNeeded()

        // Expect currentDay to be updated to today and stats reset
        XCTAssertEqual(vm.todayFocusTime, 0, "todayFocusTime must reset to 0 on a new day")
        XCTAssertEqual(vm.completedFocusSessions, 0, "completedFocusSessions must reset to 0 on a new day")
        XCTAssertEqual(vm.todaySessionCount, 0, "todaySessionCount must reset to 0 on a new day")
    }

    /// Regression: loadTodayStats() must reconcile todayFocusTime when idle even if difference <= 60s
    func testLoadTodayStatsReconcilesWhenIdleEvenIfDifferenceUnder60Seconds() throws {
        let container = try makeInMemoryContainer()
        let vm = TimerViewModel()
        vm.systemIdleSecondsProvider = { 0 } // at the desk (v4 presence gate)
        vm.coachExploreSizes = false
        vm.configure(modelContext: container.mainContext)
        defer { AppUsageTracker.shared.stop() }

        vm.todayFocusTime = 45 // 45 seconds stale value (< 60s difference from 0)
        vm.state = .idle

        vm.loadTodayStats()

        XCTAssertEqual(vm.todayFocusTime, 0, "loadTodayStats must reconcile todayFocusTime when idle even if difference is under 60 seconds")
    }


    // MARK: - Bug regression: switchProject while paused commits pause to correct session

    /// Regression: switchProject() must commit in-flight pause time to the OLD session,
    /// not the newly created session.
    func testSwitchProjectWhilePausedAccumulatesPauseToCorrectSession() throws {
        let container = try makeInMemoryContainer()
        let vm = TimerViewModel()
        vm.systemIdleSecondsProvider = { 0 } // at the desk (v4 presence gate)
        vm.coachExploreSizes = false
        vm.configure(modelContext: container.mainContext)
        defer { AppUsageTracker.shared.stop() }

        vm.startFocus()

        // Ensure enough elapsed time so the old session passes the minimum-retention check (>= 5 min)
        let oldTotalSeconds = vm.totalSeconds
        vm.remainingSeconds = oldTotalSeconds - 360 // 6 min elapsed

        vm.pause()
        // Back-date pauseStartTime so there's ~5 min of in-flight pause time
        vm.pauseStartTime = Date().addingTimeInterval(-300)

        // Create a project to switch to
        let newProject = Project(name: "Switched Project")
        container.mainContext.insert(newProject)
        try container.mainContext.save()

        vm.switchProject(to: newProject)

        // Fetch all sessions — should be 2 (old + new)
        let allSessions = try container.mainContext.fetch(FetchDescriptor<FocusSession>())
        let oldSession = allSessions.first(where: { $0.endedAt != nil })
        let newSession = allSessions.first(where: { $0.endedAt == nil })

        let old = try XCTUnwrap(oldSession, "Old session should exist (endedAt set)")
        let new = try XCTUnwrap(newSession, "New session should exist (endedAt nil)")

        // Old session must have accumulated the in-flight pause time
        XCTAssertGreaterThanOrEqual(old.totalPausedSeconds, 299,
                                    "Old session must accumulate in-flight pause time from switchProject")

        // New session must NOT have any pause time stolen from the old session
        XCTAssertEqual(new.totalPausedSeconds, 0,
                       "New session must not have pause time from the old session")
    }

    // MARK: - Bug regression: wake recovery keepOvertime excludes sleep from duration

    /// Regression: resolveWakeRecovery(.keepOvertime) must add sleep duration to
    /// totalPausedSeconds so actualDuration excludes the sleep period.
    func testWakeRecoveryKeepOvertimeExcludesSleepFromActualDuration() throws {
        let container = try makeInMemoryContainer()
        let vm = TimerViewModel()
        vm.systemIdleSecondsProvider = { 0 } // at the desk (v4 presence gate)
        vm.coachExploreSizes = false
        vm.configure(modelContext: container.mainContext)
        defer { AppUsageTracker.shared.stop() }

        // Create a session that ran for 1 hour wall-clock with 30 min of sleep
        let session = FocusSession(type: .focus, duration: 3600)
        session.startedAt = Date().addingTimeInterval(-3600) // 1 hour ago
        session.endedAt = nil
        container.mainContext.insert(session)
        try container.mainContext.save()

        // Setup wake recovery state
        vm.wakeRecoverySession = session
        vm.wakeRecoverySleepStartTime = session.startedAt.addingTimeInterval(1800) // fell asleep 30 min in
        vm.wakeRecoveryWakeTime = Date()
        vm.wakeRecoveryWasOvertime = false
        vm.showWakeRecoveryPrompt = true // makes isWakeRecoveryActive true

        vm.resolveWakeRecovery(choice: .keepOvertime)

        // Session should be ended and completed
        XCTAssertTrue(session.completed)
        XCTAssertNotNil(session.endedAt)

        // Sleep duration is ~30 min = 1800 seconds
        XCTAssertEqual(session.totalPausedSeconds, 1800, accuracy: 5,
                       "totalPausedSeconds should include the sleep duration")

        // actualDuration = wall-clock elapsed minus sleep = 3600 - 1800 = 1800 (30 min active)
        XCTAssertEqual(session.actualDuration, 1800, accuracy: 5,
                       "actualDuration should exclude the sleep period")
    }

    // MARK: - Pause count and pause label model tests

    /// New session must have zero pause count.
    func testNewSessionHasZeroPauseCount() {
        let session = FocusSession(type: .focus, duration: 1800)
        XCTAssertEqual(session.pauseCount, 0)
        XCTAssertEqual(session.totalPausedSeconds, 0)
        XCTAssertNil(session.pauseLabel)
    }

    /// pauseLabel formats correctly with multiple pauses.
    func testPauseLabelFormatsMultiplePauses() {
        let session = FocusSession(type: .focus, duration: 1800)
        session.startedAt = Date().addingTimeInterval(-2400) // 40 min ago
        session.endedAt = Date()
        session.completed = true
        session.pauseCount = 3
        session.totalPausedSeconds = 600 // 10 min paused
        // actualDuration = 2400 - 600 = 1800 = 30m
        XCTAssertEqual(session.pauseLabel, "30m focus · 3 pauses · 10m paused")
    }

    /// pauseLabel uses singular "pause" for count of 1.
    func testPauseLabelFormatsSinglePause() {
        let session = FocusSession(type: .focus, duration: 1800)
        session.startedAt = Date().addingTimeInterval(-1800) // 30 min ago
        session.endedAt = Date()
        session.completed = true
        session.pauseCount = 1
        session.totalPausedSeconds = 120 // 2 min paused
        // actualDuration = 1800 - 120 = 1680 = 28m
        XCTAssertEqual(session.pauseLabel, "28m focus · 1 pause · 2m paused")
    }

    /// pauseLabel returns nil when only count is set but no time (edge case).
    func testPauseLabelNilWhenNoPauseTime() {
        let session = FocusSession(type: .focus, duration: 1800)
        session.pauseCount = 0
        session.totalPausedSeconds = 0
        XCTAssertNil(session.pauseLabel)
    }

    /// resume() must also set pauseCount on the session.
    func testResumeSetsPauseCountOnSession() throws {
        let container = try makeInMemoryContainer()
        let vm = TimerViewModel()
        vm.systemIdleSecondsProvider = { 0 } // at the desk (v4 presence gate)
        vm.coachExploreSizes = false
        vm.configure(modelContext: container.mainContext)
        defer { AppUsageTracker.shared.stop() }

        vm.startFocus()
        vm.pause()
        vm.pauseStartTime = Date().addingTimeInterval(-60) // 1 min pause

        vm.resume()

        let sessions = try container.mainContext.fetch(FetchDescriptor<FocusSession>())
        let session = try XCTUnwrap(sessions.first)
        XCTAssertGreaterThanOrEqual(session.pauseCount, 1,
                                    "resume() should set pauseCount >= 1 on the session")
        XCTAssertEqual(session.pauseCount, 1,
                       "resume() should set pauseCount to 1 after one pause cycle")
    }

    /// stop() while paused must also set pauseCount.
    func testStopWhilePausedSetsPauseCount() throws {
        let container = try makeInMemoryContainer()
        let vm = TimerViewModel()
        vm.systemIdleSecondsProvider = { 0 } // at the desk (v4 presence gate)
        vm.coachExploreSizes = false
        vm.configure(modelContext: container.mainContext)
        defer { AppUsageTracker.shared.stop() }

        vm.startFocus()
        // Back-date startedAt so the session passes the minimum-retention check
        let sessions = try container.mainContext.fetch(FetchDescriptor<FocusSession>())
        if let session = sessions.first {
            session.startedAt = Date().addingTimeInterval(-600)
            try container.mainContext.save()
        }

        vm.pause()
        vm.pauseStartTime = Date().addingTimeInterval(-60) // 1 min pause

        vm.stop()

        let updatedSessions = try container.mainContext.fetch(FetchDescriptor<FocusSession>())
        if let saved = updatedSessions.first {
            XCTAssertGreaterThanOrEqual(saved.pauseCount, 1,
                                        "stop() while paused should set pauseCount >= 1")
        }
    }

    /// switchProject() must set pauseCount on the old session, not the new one.
    func testSwitchProjectSetsPauseCountOnCorrectSession() throws {
        let container = try makeInMemoryContainer()
        let vm = TimerViewModel()
        vm.systemIdleSecondsProvider = { 0 } // at the desk (v4 presence gate)
        vm.coachExploreSizes = false
        vm.configure(modelContext: container.mainContext)
        defer { AppUsageTracker.shared.stop() }

        vm.startFocus()
        let oldTotalSeconds = vm.totalSeconds
        vm.remainingSeconds = oldTotalSeconds - 360 // 6 min elapsed

        vm.pause()
        vm.pauseStartTime = Date().addingTimeInterval(-300)

        let newProject = Project(name: "Switched Project")
        container.mainContext.insert(newProject)
        try container.mainContext.save()

        vm.switchProject(to: newProject)

        let allSessions = try container.mainContext.fetch(FetchDescriptor<FocusSession>())
        let oldSession = allSessions.first(where: { $0.endedAt != nil })
        let newSession = allSessions.first(where: { $0.endedAt == nil })

        let old = try XCTUnwrap(oldSession)
        let new = try XCTUnwrap(newSession)

        // Old session must have the pause count
        XCTAssertGreaterThanOrEqual(old.pauseCount, 1,
                                    "Old session must have pauseCount set from switchProject")
        // New session must have zero pause count
        XCTAssertEqual(new.pauseCount, 0,
                       "New session must not inherit pause count from old session")
    }

    /// Idle-coach-ready view model: idle starter on, quiet hours off, no learned windows yet,
    /// and the bandit forced to the panel × challenger arm so assertions are deterministic.
    private func makeCoachReadyViewModel(container: ModelContainer) throws -> TimerViewModel {
        let vm = TimerViewModel()
        vm.systemIdleSecondsProvider = { 0 } // at the desk (v4 presence gate)
        vm.coachExploreSizes = false
        vm.configure(modelContext: container.mainContext)
        vm.calendarAvailabilityProvider = { _ in .unknown }
        let settings = try XCTUnwrap(container.mainContext.fetch(FetchDescriptor<AppSettings>()).first)
        settings.antiProcrastinationEnabled = true
        settings.coachIdleStarterEnabled = true
        settings.coachSuppressPopupsDuringScreenShare = false
        settings.coachQuietStartMinute = 0
        settings.coachQuietEndMinute = 0
        try container.mainContext.save()
        vm.availabilityModelOverride = .empty
        vm.coachArmOverride = CoachArm(surface: .panel, style: .challenger)
        return vm
    }

    /// Focus sessions still running (no end time) — the block a stray start must not touch.
    private func openFocusSessions(in container: ModelContainer) throws -> [FocusSession] {
        try container.mainContext.fetch(FetchDescriptor<FocusSession>())
            .filter { $0.type == .focus && $0.endedAt == nil }
    }

    /// Growing a running warm-up to 25 keeps the time worked, and 25 becomes the regular length.
    func testSetBlockLengthGrowsTheRunningBlockAndBecomesRegular() throws {
        let container = try makeInMemoryContainer()
        let vm = TimerViewModel()
        vm.systemIdleSecondsProvider = { 0 }
        vm.coachExploreSizes = false
        vm.configure(modelContext: container.mainContext)
        defer { AppUsageTracker.shared.stop() }

        vm.selectedMinutes = 5
        XCTAssertTrue(vm.startFocus())
        vm.remainingSeconds = 2 * 60 // 3 minutes worked
        XCTAssertTrue(vm.setBlockLength(minutes: 25))
        XCTAssertEqual(vm.totalSeconds, 25 * 60)
        XCTAssertEqual(vm.remainingSeconds, 22 * 60, "Time worked is kept")
        XCTAssertEqual(vm.blockLengthMinutes, 25)
        XCTAssertEqual(vm.regularMinutes, 25)

        // A size that would leave under a minute is refused.
        vm.remainingSeconds = 21 * 60 - 30 // 4½ minutes worked
        XCTAssertFalse(vm.canSetBlockLength(5), "Less than a minute would be left")
        XCTAssertTrue(vm.setBlockLength(minutes: 15))
        XCTAssertEqual(vm.remainingSeconds, 10 * 60 + 30)
        XCTAssertEqual(vm.regularMinutes, 15)

        // 5 is the coach's warm-up size: this block only, so it never becomes the regular length.
        vm.remainingSeconds = 10 * 60 + 30 - 30 // 5 minutes worked: 5m would leave nothing
        XCTAssertFalse(vm.setBlockLength(minutes: 5))
        vm.remainingSeconds = 14 * 60 // 1 minute worked
        XCTAssertTrue(vm.setBlockLength(minutes: 5))
        XCTAssertEqual(vm.totalSeconds, 5 * 60)
        XCTAssertEqual(vm.regularMinutes, 15, "Shrinking to 5 is a one-off")
    }

    private func makeInMemoryContainer() throws -> ModelContainer {
        let schema = Schema([
            Project.self,
            FocusSession.self,
            AppSettings.self,
            TimeSplit.self,
            BlockProfile.self,
            AppUsageRecord.self,
            AppUsageEntry.self,
            TaskIntent.self,
            CoachInterruption.self,
            InterventionAttempt.self,
            BreakLearningEvent.self,
            IdleDistractionItem.self
        ])
        let config = ModelConfiguration(schema: schema, isStoredInMemoryOnly: true)
        return try ModelContainer(for: schema, configurations: config)
    }
}

@MainActor
final class RecordingPanelHost: CoachPanelHosting {
    private(set) var shown: [CoachPanelPresentation] = []
    private(set) var hideCount = 0

    func showPanel(_ presentation: CoachPanelPresentation) { shown.append(presentation) }
    func hidePanel() { hideCount += 1 }
}
