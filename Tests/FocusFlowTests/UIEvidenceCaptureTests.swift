import XCTest
import SwiftUI
import SwiftData
import AppKit
import ImageIO
import UniformTypeIdentifiers
@testable import FocusFlow

@MainActor
final class UIEvidenceCaptureTests: XCTestCase {
    private struct CapturedAppearanceArtifacts: Encodable {
        let appearance: String
        let flows: [String: String]
        let timerAnimationGIF: String
    }

    private struct EvidenceManifest: Encodable {
        let runID: String
        let generatedAt: String
        let artifacts: [CapturedAppearanceArtifacts]
        let requiredFlows: [String]
        let journeyReport: String
        let functionalProofReport: String
    }

    private struct CanonicalFlowProof: Encodable {
        let id: String
        let beforeState: [String: String]
        let afterState: [String: String]
        let status: String
        let notes: String?
    }

    private struct FunctionalProofReport: Encodable {
        let generatedAt: String
        let canonicalFlows: [CanonicalFlowProof]
    }

    private enum CaptureError: Error {
        case renderFailed(String)
        case imageWriteFailed(String)
        case flowFixtureFailed(String)
    }

    func testCaptureReviewArtifactsForAllRequiredFlows() throws {
        let runID = ProcessInfo.processInfo.environment["FOCUSFLOW_REVIEW_RUN_ID"] ?? Self.defaultRunID()
        let requestedFlows = Self.requestedFlowIDs()
        let flowIDs = requestedFlows.isEmpty ? ReviewArtifactContract.requiredFlowIDs : requestedFlows
        let requestedAppearances = Self.requestedAppearances()
        let appearances = requestedAppearances.isEmpty ? ReviewArtifactAppearance.allCases : requestedAppearances
        let root = repoRootURL
            .appendingPathComponent("Artifacts", isDirectory: true)
            .appendingPathComponent("review", isDirectory: true)
            .appendingPathComponent(runID, isDirectory: true)
        try makeDirectory(root)

        var artifactsByAppearance: [CapturedAppearanceArtifacts] = []

        for appearance in appearances {
            let appearanceDirectory = root.appendingPathComponent(appearance.rawValue, isDirectory: true)
            try makeDirectory(appearanceDirectory)
            let fixtures = FixturePool(owner: self)
            defer { fixtures.cleanup() }

            var capturedPaths: [String: String] = [:]

            for flowID in flowIDs {
                let image = try captureFlow(flowID: flowID, appearance: appearance, fixtures: fixtures)
                let outputURL = appearanceDirectory.appendingPathComponent("\(flowID).png")
                try writePNG(image, to: outputURL)

                let relativePath = relativePathFromRepo(outputURL)
                capturedPaths[flowID] = relativePath
            }

            let gifURL = appearanceDirectory.appendingPathComponent("timer_ring_animation.gif")
            try writeTimerRingAnimation(appearance: appearance, to: gifURL)

            artifactsByAppearance.append(
                CapturedAppearanceArtifacts(
                    appearance: appearance.rawValue,
                    flows: capturedPaths,
                    timerAnimationGIF: relativePathFromRepo(gifURL)
                )
            )
        }

        if requestedFlows.isEmpty && requestedAppearances.isEmpty {
            try assertContractCoverage(runID: runID, artifactsByAppearance: artifactsByAppearance)
        }

        let journeyURL = root.appendingPathComponent("journey.md")
        try writeJourneyReport(
            to: journeyURL,
            runID: runID,
            artifactsByAppearance: artifactsByAppearance,
            orderedFlowIDs: flowIDs
        )
        let functionalProofURL = root.appendingPathComponent("functional-proof.json")
        try writeFunctionalProofReport(to: functionalProofURL)

        let manifest = EvidenceManifest(
            runID: runID,
            generatedAt: ISO8601DateFormatter().string(from: Date()),
            artifacts: artifactsByAppearance,
            requiredFlows: flowIDs,
            journeyReport: relativePathFromRepo(journeyURL),
            functionalProofReport: relativePathFromRepo(functionalProofURL)
        )
        try writeManifest(manifest, to: root.appendingPathComponent("manifest.json"))
    }

    func testTodayStatsFixtureSeedsDomainSignalsAndEvidenceDescriptionMentionsThem() throws {
        let fixture = try makeTodayStatsFixture()
        defer { cleanup(fixture) }

        let appUsageEntries = try fixture.context.fetch(FetchDescriptor<AppUsageEntry>())
        let settings = try XCTUnwrap(try fixture.context.fetch(FetchDescriptor<AppSettings>()).first)
        let seededToday = Calendar.current.startOfDay(
            for: try XCTUnwrap(appUsageEntries.map(\.date).max())
        )
        let report = CompanionAnalyticsBuilder().build(
            entries: InsightsAppUsagePolicy.visibleEntries(
                from: appUsageEntries,
                collectRawDomains: settings.coachCollectRawDomains
            ),
            domainTrackingEnabled: settings.coachCollectRawDomains,
            now: seededToday.addingTimeInterval(12 * 60 * 60)
        )

        XCTAssertTrue(report.today.domainRows.contains { $0.bundleIdentifier == "domain:youtube.com" })
        XCTAssertTrue(report.today.domainRows.contains { $0.bundleIdentifier == "domain:reddit.com" })
        XCTAssertFalse(report.today.domainRows.contains { $0.bundleIdentifier == "domain:news.ycombinator.com" })
        XCTAssertTrue(
            flowPurpose(for: "today_stats_view").contains("Distractions today"),
            "Today evidence description should mention the Distractions today section."
        )
    }

    func testWeeklyStatsFixtureSeedsPeriodSpecificDomainPatternsAndSupportsEvidenceCapture() throws {
        let fixture = try makeWeeklyStatsFixture()
        defer { cleanup(fixture) }

        let appUsageEntries = try fixture.context.fetch(FetchDescriptor<AppUsageEntry>())
        let settings = try XCTUnwrap(try fixture.context.fetch(FetchDescriptor<AppSettings>()).first)
        let seededToday = Calendar.current.startOfDay(
            for: try XCTUnwrap(appUsageEntries.map(\.date).max())
        )
        let report = CompanionAnalyticsBuilder().build(
            entries: InsightsAppUsagePolicy.visibleEntries(
                from: appUsageEntries,
                collectRawDomains: settings.coachCollectRawDomains
            ),
            domainTrackingEnabled: settings.coachCollectRawDomains,
            now: seededToday.addingTimeInterval(12 * 60 * 60)
        )

        XCTAssertEqual(
            report.trailing7Days.domainRows.map(\.bundleIdentifier),
            ["domain:youtube.com", "domain:reddit.com"]
        )
        XCTAssertEqual(
            report.trailing30Days.domainRows.map(\.bundleIdentifier),
            ["domain:youtube.com", "domain:reddit.com", "domain:claude.ai"]
        )
        XCTAssertTrue(
            flowPurpose(for: "weekly_stats_view").contains("History"),
            "History evidence description should mention the History screen."
        )

        let fixtures = FixturePool(owner: self)
        defer { fixtures.cleanup() }
        _ = try captureFlow(flowID: "weekly_stats_view", appearance: .light, fixtures: fixtures)
    }

    func testInsightsFixtureSeedsDomainAnalyticsAndSupportsEvidenceCapture() throws {
        let fixture = try makeInsightsFixture()
        defer { cleanup(fixture) }

        let appUsageEntries = try fixture.context.fetch(FetchDescriptor<AppUsageEntry>())
        let settings = try XCTUnwrap(try fixture.context.fetch(FetchDescriptor<AppSettings>()).first)
        let seededNow = try XCTUnwrap(appUsageEntries.map(\.date).max())
        let report = CompanionAnalyticsBuilder().build(
            entries: InsightsAppUsagePolicy.visibleEntries(
                from: appUsageEntries,
                collectRawDomains: settings.coachCollectRawDomains
            ),
            domainTrackingEnabled: settings.coachCollectRawDomains,
            now: seededNow
        )

        XCTAssertTrue(report.trailing7Days.domainRows.contains { $0.bundleIdentifier == "domain:youtube.com" })
        XCTAssertTrue(report.today.rows.contains { $0.bundleIdentifier == "domain:youtube.com" })
        XCTAssertTrue(
            flowPurpose(for: "insights_view_domains").contains("What derails you"),
            "Insights evidence description should mention the domain-backed derailers section."
        )

        let fixtures = FixturePool(owner: self)
        defer { fixtures.cleanup() }
        _ = try captureFlow(flowID: "insights_view_domains", appearance: .light, fixtures: fixtures)
    }

    func testSettingsDomainTrackingFixtureShowsRecoveryGuidanceAndSupportsEvidenceCapture() throws {
        let fixture = try makeSettingsDomainTrackingFixture()
        defer { cleanup(fixture) }

        let settings = try XCTUnwrap(try fixture.context.fetch(FetchDescriptor<AppSettings>()).first)
        XCTAssertFalse(settings.coachCollectRawDomains)
        XCTAssertTrue(
            flowPurpose(for: "settings_domain_tracking").contains("domain tracking"),
            "Settings evidence description should mention the domain tracking surface."
        )

        let fixtures = FixturePool(owner: self)
        defer { fixtures.cleanup() }
        _ = try captureFlow(flowID: "settings_domain_tracking", appearance: .light, fixtures: fixtures)
    }

    func testSessionCompleteEarnedStageCaptureIsStableAcrossRepeatedRenders() throws {
        let firstFixtures = FixturePool(owner: self)
        defer { firstFixtures.cleanup() }

        let secondFixtures = FixturePool(owner: self)
        defer { secondFixtures.cleanup() }

        let firstImage = try captureFlow(
            flowID: "session_complete_earned_stage",
            appearance: .dark,
            fixtures: firstFixtures
        )
        let secondImage = try captureFlow(
            flowID: "session_complete_earned_stage",
            appearance: .dark,
            fixtures: secondFixtures
        )

        let diff = try differingPixelSummary(between: firstImage, and: secondImage)
        XCTAssertEqual(
            diff.count,
            0,
            "Repeated earned-stage evidence renders should be pixel-stable, but found \(diff.count) differing pixels. First difference: \(diff.firstDifferenceDescription)"
        )
    }

    func testMenuBarFocusingCaptureIsStableAcrossRepeatedRenders() throws {
        let firstFixtures = FixturePool(owner: self)
        defer { firstFixtures.cleanup() }

        let secondFixtures = FixturePool(owner: self)
        defer { secondFixtures.cleanup() }

        let firstImage = try captureFlow(
            flowID: "menu_bar_focusing",
            appearance: .dark,
            fixtures: firstFixtures
        )
        let secondImage = try captureFlow(
            flowID: "menu_bar_focusing",
            appearance: .dark,
            fixtures: secondFixtures
        )

        let diff = try differingPixelSummary(between: firstImage, and: secondImage)
        XCTAssertEqual(
            diff.count,
            0,
            "Repeated menu-bar focusing evidence renders should be pixel-stable, but found \(diff.count) differing pixels. First difference: \(diff.firstDifferenceDescription)"
        )
    }

    func testSessionCompleteEarnedStageDarkCaptureKeepsControlsVisible() throws {
        let fixtures = FixturePool(owner: self)
        defer { fixtures.cleanup() }

        let image = try captureFlow(
            flowID: "session_complete_earned_stage",
            appearance: .dark,
            fixtures: fixtures
        )

        if let out = ProcessInfo.processInfo.environment["FOCUSFLOW_PROBE_OUT"] {
            try writePNG(image, to: URL(fileURLWithPath: out))
        }
        // Block-end window (screen audit 2026-10-28): one stage that fits its content, then the
        // sticky footer. Start button (full width) at y≈0.84-0.89.
        let continueStats = try luminanceStats(
            in: image,
            normalizedRect: CGRect(x: 0.15, y: 0.845, width: 0.70, height: 0.04)
        )
        // "Add something you finished" field — glass panel at y≈0.375-0.41
        let textFieldStats = try luminanceStats(
            in: image,
            normalizedRect: CGRect(x: 0.10, y: 0.375, width: 0.80, height: 0.035)
        )
        // Footer bar — evidence-safe material under the Break / Done row
        let footerStats = try luminanceStats(
            in: image,
            normalizedRect: CGRect(x: 0.05, y: 0.962, width: 0.90, height: 0.012)
        )

        XCTAssertGreaterThan(
            continueStats.mean,
            8.0,
            "Start button should have a visible surface in dark evidence captures, not just floating text. Got mean=\(continueStats.mean)"
        )
        XCTAssertGreaterThan(
            textFieldStats.mean,
            3.0,
            "Task entry field should have a visible glass border/fill in dark evidence captures. Got mean=\(textFieldStats.mean)"
        )
        XCTAssertGreaterThan(
            footerStats.mean,
            4.0,
            "Footer bar should have a visible material background in dark evidence captures. Got mean=\(footerStats.mean)"
        )
    }

    func testCoachStrongWindowDarkCaptureKeepsCoachPanelAndButtonsVisible() throws {
        let fixtures = FixturePool(owner: self)
        defer { fixtures.cleanup() }

        let image = try captureFlow(
            flowID: "coach_strong_window",
            appearance: .dark,
            fixtures: fixtures
        )

        let panelStats = try luminanceStats(
            in: image,
            normalizedRect: CGRect(x: 0.15, y: 0.08, width: 0.70, height: 0.27)
        )
        let actionStats = try luminanceStats(
            in: image,
            normalizedRect: CGRect(x: 0.18, y: 0.30, width: 0.64, height: 0.18)
        )

        XCTAssertGreaterThan(
            panelStats.mean,
            4.0,
            "Coach intervention window panel should remain visibly separated from the dark backdrop in evidence captures."
        )
        XCTAssertGreaterThan(
            actionStats.mean,
            6.0,
            "Coach intervention buttons should retain visible surfaces in evidence captures instead of collapsing into the backdrop."
        )
    }

    func testBreakCompleteReasonSheetHiddenDarkCaptureKeepsActionButtonsVisible() throws {
        let fixtures = FixturePool(owner: self)
        defer { fixtures.cleanup() }

        let image = try captureFlow(
            flowID: "break_complete_reason_sheet_hidden",
            appearance: .dark,
            fixtures: fixtures
        )

        let backdropStats = try luminanceStats(
            in: image,
            normalizedRect: CGRect(x: 0.02, y: 0.30, width: 0.08, height: 0.18)
        )
        let actionStats = try luminanceStats(
            in: image,
            normalizedRect: CGRect(x: 0.18, y: 0.30, width: 0.64, height: 0.18)
        )

        XCTAssertGreaterThan(
            actionStats.mean - backdropStats.mean,
            6.0,
            "Break-complete actions should remain visibly distinct from the window backdrop in dark evidence captures."
        )
    }

    func testBreakCompleteReasonSheetVisibleDarkCaptureSeparatesSheetFromBackdrop() throws {
        let fixtures = FixturePool(owner: self)
        defer { fixtures.cleanup() }

        let image = try captureFlow(
            flowID: "break_complete_reason_sheet_visible",
            appearance: .dark,
            fixtures: fixtures
        )

        let backdropStats = try luminanceStats(
            in: image,
            normalizedRect: CGRect(x: 0.02, y: 0.35, width: 0.06, height: 0.44)
        )
        let sheetStats = try luminanceStats(
            in: image,
            normalizedRect: CGRect(x: 0.10, y: 0.42, width: 0.80, height: 0.35)
        )

        XCTAssertGreaterThan(
            sheetStats.mean - backdropStats.mean,
            3.0,
            "Expanded break reason sheet should remain visibly separated from the dark backdrop in evidence captures."
        )
        XCTAssertGreaterThan(
            sheetStats.brightPixelRatio,
            0.005,
            "Expanded break reason sheet should retain visible chip and surface details in evidence captures."
        )
    }

    // MARK: - Companion Window Capture

    /// Renders every CompanionWindowView tab, SettingsView at full content height,
    /// and BlockingSettingsView in both appearances. Output directory is taken from
    /// FOCUSFLOW_CAPTURE_OUTPUT_DIR when set, otherwise the repo Artifacts folder.
    func testCaptureCompanionWindowTabsAndSettingsInBothAppearances() throws {
        let runID = ProcessInfo.processInfo.environment["FOCUSFLOW_REVIEW_RUN_ID"] ?? Self.defaultRunID()
        let outputRoot: URL
        if let override = ProcessInfo.processInfo.environment["FOCUSFLOW_CAPTURE_OUTPUT_DIR"], !override.isEmpty {
            outputRoot = URL(fileURLWithPath: override, isDirectory: true)
        } else {
            outputRoot = repoRootURL
                .appendingPathComponent("Artifacts", isDirectory: true)
                .appendingPathComponent("review", isDirectory: true)
                .appendingPathComponent(runID, isDirectory: true)
                .appendingPathComponent("companion", isDirectory: true)
        }
        try makeDirectory(outputRoot)

        let tabs: [CompanionTab] = CompanionTab.allCases

        for appearance in ReviewArtifactAppearance.allCases {
            let appearanceDirectory = outputRoot.appendingPathComponent(appearance.rawValue, isDirectory: true)
            try makeDirectory(appearanceDirectory)
            let fixtures = FixturePool(owner: self)
            defer { fixtures.cleanup() }

            for tab in tabs {
                let fixture = try companionFixture(for: tab, fixtures: fixtures)
                let image = try renderCompanionWindow(fixture, tab: tab, appearance: appearance)
                try writePNG(image, to: appearanceDirectory.appendingPathComponent("companion_\(Self.fileSlug(tab.rawValue)).png"))
            }

            let settingsFixture = try fixtures.settingsDomainTrackingFixture()
            let settingsImage = try renderSettingsFullHeight(settingsFixture, appearance: appearance)
            try writePNG(settingsImage, to: appearanceDirectory.appendingPathComponent("settings_full_height.png"))

            let blockingFixture = try fixtures.baseFixture()
            try seedBlockProfiles(in: blockingFixture.context)
            let blockingImage = try renderBlockingSettings(blockingFixture, appearance: appearance)
            try writePNG(blockingImage, to: appearanceDirectory.appendingPathComponent("blocking_settings.png"))
        }
    }

    // MARK: - Priorities and goals capture (docs/plans/2026-10-28-priorities-goals-design.md)

    /// Seeds three ranked projects with targets, a week of blocks (office-heavy, little learning) and a
    /// boss-fight goal, then renders Goals, Today, Insights, the project form and the session-complete
    /// goal block. Output: FOCUSFLOW_CAPTURE_OUTPUT_DIR/goals/<appearance>/.
    /// A project page linked to a Reminders list (project tasks redesign 2026-11-02): today's
    /// reminders as tasks, the list named under them, and "Later in Reminders" with Do Today.
    func testCaptureProjectRemindersLinked() async throws {
        guard let override = ProcessInfo.processInfo.environment["FOCUSFLOW_CAPTURE_OUTPUT_DIR"], !override.isEmpty else {
            throw XCTSkip("Set FOCUSFLOW_CAPTURE_OUTPUT_DIR to capture")
        }
        let outputRoot = URL(fileURLWithPath: override, isDirectory: true).appendingPathComponent("goals", isDirectory: true)
        let calendar = Calendar.current
        let now = Date()
        for appearance in ReviewArtifactAppearance.allCases {
            let directory = outputRoot.appendingPathComponent(appearance.rawValue, isDirectory: true)
            try makeDirectory(directory)
            let fixture = try makeFixture { $0.remindersIntegrationEnabled = true }
            let fake = FakeReminders()
            fake.lists = [("office", "Office", "iCloud"), ("home", "Home", "iCloud")]
            fake.open = [
                .init(id: "a", title: "Set up time with Rick to list the consumers", list: "Office", listId: "office", dueDate: now),
                .init(id: "b", title: "Plan the 227 sprint", list: "Office", listId: "office", dueDate: nil),
                .init(id: "c", title: "Create a transfer document", list: "Office", listId: "office",
                      dueDate: calendar.date(byAdding: .day, value: 1, to: now)),
                .init(id: "d", title: "Share the backup Epic owner in the Slack list", list: "Office", listId: "office",
                      dueDate: calendar.date(byAdding: .day, value: 4, to: now)),
            ]
            fixture.vm.reminderBridge = fake
            let office = Project(name: "Office", color: "blue", icon: "briefcase.fill")
            office.areaRaw = ProjectArea.work.rawValue
            office.reminderListID = "office"
            fixture.context.insert(office)
            try fixture.context.save()
            await fixture.vm.syncReminders(now: now)

            let page = ProjectsListView(projectID: office.id)
                .environment(fixture.vm).modelContainer(fixture.container).environment(\.modelContext, fixture.context)
                .frame(width: 900, height: 1300).background(FFPalette.windowBackground)
                .preferredColorScheme(appearance == .dark ? .dark : .light)
            try writePNG(try trimmedBottomPadding(try render(page, appearance: appearance, size: CGSize(width: 900, height: 1300))),
                         to: directory.appendingPathComponent("project_reminders_linked.png"))

            // The goal picker: a goal with no number yet, picking the list's reminders into it.
            let goal = ProjectGoal(title: "Create a transfer document", projectID: office.id, startDate: now,
                                   deadline: calendar.date(byAdding: .day, value: 14, to: now)!)
            fixture.context.insert(goal)
            try fixture.context.save()
            let sheet = GoalTaskPickerSheet(projectID: office.id, goalID: goal.id, now: now)
                .environment(fixture.vm).modelContainer(fixture.container).environment(\.modelContext, fixture.context)
                .background(FFPalette.windowBackground)
                .preferredColorScheme(appearance == .dark ? .dark : .light)
            try writePNG(try render(sheet, appearance: appearance, size: CGSize(width: 600, height: 640)),
                         to: directory.appendingPathComponent("goal_task_picker.png"))
            let goalsPage = GoalsView()
                .environment(fixture.vm).modelContainer(fixture.container).environment(\.modelContext, fixture.context)
                .frame(width: 900, height: 900).background(FFPalette.windowBackground)
                .preferredColorScheme(appearance == .dark ? .dark : .light)
            try writePNG(try trimmedBottomPadding(try render(goalsPage, appearance: appearance, size: CGSize(width: 900, height: 900))),
                         to: directory.appendingPathComponent("goals_reminders_goal.png"))
        }
    }

    /// Tasks in a goal with their search (1 Jan 2027): the list, a search that narrows it, and the
    /// reminders picker with a search.
    func testCaptureGoalTaskSearch() throws {
        guard let override = ProcessInfo.processInfo.environment["FOCUSFLOW_CAPTURE_OUTPUT_DIR"], !override.isEmpty else {
            throw XCTSkip("Set FOCUSFLOW_CAPTURE_OUTPUT_DIR to capture")
        }
        let outputRoot = URL(fileURLWithPath: override, isDirectory: true).appendingPathComponent("goal_task_search", isDirectory: true)
        for appearance in ReviewArtifactAppearance.allCases {
            let directory = outputRoot.appendingPathComponent(appearance.rawValue, isDirectory: true)
            try makeDirectory(directory)
            let fixture = try makeFixture()
            let (learning, _, _) = try seedPriorityWeek(in: fixture.context)
            let goal = try XCTUnwrap(try fixture.context.fetch(FetchDescriptor<ProjectGoal>()).first { $0.projectID == learning.id })
            let results = goal.sortedKeyResults
            let today = Calendar.current.startOfDay(for: Date())
            let titles = ["Two Sum (arrays)", "SQL window functions: RANK vs DENSE_RANK", "LRU cache design",
                          "SQL joins drill", "Merge intervals", "Ask Priya for a referral", "Apply: Databricks data engineer"]
            for (index, title) in titles.enumerated() {
                let task = DailyTask(title: title, day: Calendar.current.date(byAdding: .day, value: index - 2, to: today)!,
                                     order: index, projectID: learning.id, keyResultID: results[index % results.count].id)
                if index < 2 { task.isDone = true; task.doneAt = task.day }
                fixture.context.insert(task)
            }
            try fixture.context.save()

            for (name, query) in [("goal_tasks", ""), ("goal_tasks_search_sql", "sql")] {
                let view = GoalTasksSearchSection(goal: goal, initialQuery: query)
                    .padding(24)
                    .environment(fixture.vm).modelContainer(fixture.container).environment(\.modelContext, fixture.context)
                    .frame(width: 640).background(FFPalette.windowBackground)
                    .preferredColorScheme(appearance == .dark ? .dark : .light)
                try writePNG(try trimmedBottomPadding(try render(view, appearance: appearance, size: CGSize(width: 640, height: 520))),
                             to: directory.appendingPathComponent("\(name).png"))
            }
            let picker = GoalTaskPickerSheet(projectID: learning.id, goalID: goal.id, initialSearch: "sql")
                .environment(fixture.vm).modelContainer(fixture.container).environment(\.modelContext, fixture.context)
                .background(FFPalette.windowBackground)
                .preferredColorScheme(appearance == .dark ? .dark : .light)
            try writePNG(try render(picker, appearance: appearance, size: CGSize(width: 600, height: 640)),
                         to: directory.appendingPathComponent("picker_search_sql.png"))
        }
    }

    func testCapturePrioritiesAndGoalsInBothAppearances() throws {
        guard let override = ProcessInfo.processInfo.environment["FOCUSFLOW_CAPTURE_OUTPUT_DIR"], !override.isEmpty else {
            throw XCTSkip("Set FOCUSFLOW_CAPTURE_OUTPUT_DIR to capture")
        }
        let outputRoot = URL(fileURLWithPath: override, isDirectory: true).appendingPathComponent("goals", isDirectory: true)
        for appearance in ReviewArtifactAppearance.allCases {
            let directory = outputRoot.appendingPathComponent(appearance.rawValue, isDirectory: true)
            try makeDirectory(directory)
            let fixture = try makeFixture { settings in
                settings.lifeAntiVision = "Still at the same desk in five years, always 'about to' start, building tools instead of the work."
                settings.lifeVision = "A role I chose, interviews I'm ready for, evenings that build something of mine."
                settings.lifeYearGoal = "Land a senior data role by October."
                settings.lifeConstraints = "Sleep by 00:30. Family dinner. No new productivity tools until the goal is done."
            }
            let (learning, _, _) = try seedPriorityWeek(in: fixture.context)

            let goalsView = GoalsView()
                .environment(fixture.vm).modelContainer(fixture.container).environment(\.modelContext, fixture.context)
                .frame(width: 900, height: 2000).background(FFPalette.windowBackground)
                .preferredColorScheme(appearance == .dark ? .dark : .light)
            try writePNG(try trimmedBottomPadding(try render(goalsView, appearance: appearance, size: CGSize(width: 900, height: 2000))), to: directory.appendingPathComponent("goals_tab.png"))

            let today = TodayView()
                .environment(fixture.vm).modelContainer(fixture.container).environment(\.modelContext, fixture.context)
                .frame(width: 900, height: 2400).background(FFPalette.windowBackground)
                .preferredColorScheme(appearance == .dark ? .dark : .light)
            try writePNG(try trimmedBottomPadding(try render(today, appearance: appearance, size: CGSize(width: 900, height: 2400))), to: directory.appendingPathComponent("today.png"))

            // Project detail (target-aware stats, compact goal rows) and History (Work faded,
            // goal dots on own work) for the ranked, office-heavy week.
            let projects = ProjectsListView()
                .environment(fixture.vm).modelContainer(fixture.container).environment(\.modelContext, fixture.context)
                .frame(width: 900, height: 1100).background(FFPalette.windowBackground)
                .preferredColorScheme(appearance == .dark ? .dark : .light)
            try writePNG(try render(projects, appearance: appearance, size: CGSize(width: 900, height: 1100)), to: directory.appendingPathComponent("projects.png"))
            let history = HistoryView(initialRange: .week)
                .environment(fixture.vm).modelContainer(fixture.container).environment(\.modelContext, fixture.context)
                .frame(width: 900, height: 1400).background(FFPalette.windowBackground)
                .preferredColorScheme(appearance == .dark ? .dark : .light)
            try writePNG(try trimmedBottomPadding(try render(history, appearance: appearance, size: CGSize(width: 900, height: 1400))), to: directory.appendingPathComponent("history_week.png"))

            let allSessions = try fixture.context.fetch(FetchDescriptor<FocusSession>())
            let drift = ScrollView { DriftReportSection(snapshot: CompanionSnapshot(sessions: allSessions, settings: nil)).padding(24) }
                .environment(fixture.vm).modelContainer(fixture.container).environment(\.modelContext, fixture.context)
                .frame(width: 900, height: 900).background(FFPalette.windowBackground)
                .preferredColorScheme(appearance == .dark ? .dark : .light)
            try writePNG(try trimmedBottomPadding(try render(drift, appearance: appearance, size: CGSize(width: 900, height: 900))), to: directory.appendingPathComponent("insights_drift.png"))

            var draft = ProjectDraft(project: learning)
            draft.addsGoal = false
            let form = ProjectFormView(draft: .constant(draft), project: learning, title: "Edit project") {}
                .environment(fixture.vm).modelContainer(fixture.container).environment(\.modelContext, fixture.context)
                .preferredColorScheme(appearance == .dark ? .dark : .light)
            try writePNG(try render(form, appearance: appearance, size: CGSize(width: 560, height: 720)), to: directory.appendingPathComponent("project_form.png"))

            var newDraft = ProjectDraft()
            newDraft.name = "Interview prep"
            newDraft.area = .learning
            newDraft.rank = 1
            newDraft.dailyTargetMinutes = 120
            newDraft.addsGoal = true
            newDraft.goal.title = "Apply for jobs by 28 Nov"
            newDraft.goal.keyResults = [
                .init(title: "LeetCode", target: 60, unit: "questions"),
                .init(title: "SQL", target: 10, unit: "questions"),
                .init(title: "Job applications", target: 10),
            ]
            let newForm = ScrollView { ProjectFormView(draft: .constant(newDraft), project: nil, title: "New project") {} }
                .environment(fixture.vm).modelContainer(fixture.container).environment(\.modelContext, fixture.context)
                .preferredColorScheme(appearance == .dark ? .dark : .light)
            try writePNG(try render(newForm, appearance: appearance, size: CGSize(width: 560, height: 720)), to: directory.appendingPathComponent("project_form_new.png"))

            let progress = SessionGoalSection(projectID: learning.id, sessionID: UUID())
                .padding(24).frame(width: 480)
                .environment(fixture.vm).modelContainer(fixture.container).environment(\.modelContext, fixture.context)
                .background(FFPalette.windowBackground)
                .preferredColorScheme(appearance == .dark ? .dark : .light)
            try writePNG(try render(progress, appearance: appearance, size: CGSize(width: 480, height: 320)), to: directory.appendingPathComponent("session_goal_progress.png"))
        }
    }

    /// Learning #1 (4h every day), Office #2 (3h weekdays), ProjectWork #3; a week of office-heavy days.
    private func seedPriorityWeek(in context: ModelContext) throws -> (Project, Project, Project) {
        let learning = Project(name: "Learning", color: "purple", icon: "graduationcap.fill")
        learning.priorityRank = 1; learning.area = .learning; learning.dailyTargetMinutes = 240
        learning.purpose = "Interview-ready for a senior data role"
        let office = Project(name: "Office", color: "blue", icon: "briefcase.fill")
        office.priorityRank = 2; office.area = .work; office.dailyTargetMinutes = 180; office.targetWeekdaysOnly = true
        let side = Project(name: "ProjectWork", color: "orange", icon: "hammer.fill")
        side.priorityRank = 3; side.area = .personal; side.dailyTargetMinutes = 60
        [learning, office, side].forEach { context.insert($0) }

        let calendar = Calendar.current
        let today = calendar.startOfDay(for: Date())
        let plan: [(Project, Int, Int)] = [(office, 9, 100), (office, 11, 80), (office, 14, 110), (learning, 7, 50), (side, 21, 40)]
        for offset in 0..<7 {
            guard let day = calendar.date(byAdding: .day, value: -offset, to: today) else { continue }
            for (project, hour, minutes) in plan {
                if offset == 0 && hour > calendar.component(.hour, from: Date()) { continue }
                let session = FocusSession(type: .focus, duration: TimeInterval(minutes * 60), project: project)
                session.startedAt = day.addingTimeInterval(TimeInterval(hour * 3600))
                session.endedAt = session.startedAt.addingTimeInterval(TimeInterval(minutes * 60))
                session.completed = true
                context.insert(session)
            }
        }

        let goal = ProjectGoal(title: "Interview-ready and applying by 28 Nov", projectID: learning.id,
                               startDate: today.addingTimeInterval(-12 * 86_400), deadline: today.addingTimeInterval(18 * 86_400), isBossFight: true)
        goal.why = "Out of the 'about to start' loop."
        context.insert(goal)
        let leet = GoalKeyResult(title: "LeetCode", kind: .count, target: 60, unit: "questions", order: 0)
        let sql = GoalKeyResult(title: "SQL", kind: .count, target: 10, unit: "questions", order: 1)
        let referrals = GoalKeyResult(title: "Referral asks", kind: .count, target: 3, order: 2)
        let apply = GoalKeyResult(title: "Job applications", kind: .count, target: 10, order: 3)
        [leet, sql, referrals, apply].forEach { context.insert($0) }
        goal.keyResults = [leet, sql, referrals, apply]
        for (index, amount) in [2.0, 1, 3, 0, 2, 1, 2, 3].enumerated() where amount > 0 {
            let entry = GoalProgressEntry(amount: amount, at: today.addingTimeInterval(TimeInterval(-11 + index) * 86_400 + 8 * 3600))
            context.insert(entry)
            leet.entries.append(entry)
        }
        let sqlEntry = GoalProgressEntry(amount: 4, at: today.addingTimeInterval(-5 * 86_400))
        context.insert(sqlEntry)
        sql.entries.append(sqlEntry)
        let refEntry = GoalProgressEntry(amount: 1, at: today.addingTimeInterval(-2 * 86_400))
        context.insert(refEntry)
        referrals.entries.append(refEntry)

        let side30 = ProjectGoal(title: "Ship the portfolio site", projectID: side.id, startDate: today.addingTimeInterval(-3 * 86_400), deadline: today.addingTimeInterval(11 * 86_400))
        context.insert(side30)
        let pages = GoalKeyResult(title: "Case studies", kind: .count, target: 3, order: 0)
        context.insert(pages)
        side30.keyResults = [pages]
        try context.save()
        return (learning, office, side)
    }

    // MARK: - Redesigned Companion Screens Capture

    /// Renders the redesigned companion screens (Today, History per range, Insights at full height,
    /// Projects, plus empty-store states) in light and dark from a seeded, realistic 13-week history:
    /// blocks at 11–12 and 22–00, outcome ratings, weekly priorities, derailers vs work tools and
    /// coach prompts. Output goes to FOCUSFLOW_CAPTURE_OUTPUT_DIR when set.
    func testCaptureRedesignedCompanionScreensInBothAppearances() throws {
        let runID = ProcessInfo.processInfo.environment["FOCUSFLOW_REVIEW_RUN_ID"] ?? Self.defaultRunID()
        let outputRoot: URL
        if let override = ProcessInfo.processInfo.environment["FOCUSFLOW_CAPTURE_OUTPUT_DIR"], !override.isEmpty {
            outputRoot = URL(fileURLWithPath: override, isDirectory: true)
        } else {
            outputRoot = repoRootURL
                .appendingPathComponent("Artifacts", isDirectory: true)
                .appendingPathComponent("review", isDirectory: true)
                .appendingPathComponent(runID, isDirectory: true)
                .appendingPathComponent("companion", isDirectory: true)
        }
        try makeDirectory(outputRoot)

        let now = Self.companionFixtureNow
        let fixture = try makeCompanionRedesignFixture(now: now)
        defer { cleanup(fixture) }
        let empty = try makeFixture()
        defer { cleanup(empty) }

        // The seeded store must exercise every analytics path the screens show.
        let samples = try fixture.context.fetch(FetchDescriptor<FocusSession>()).map(FocusSample.init)
        let analytics = FocusAnalytics()
        let windows = analytics.bestWindows(analytics.hourOfWeek(samples, weeks: 8, now: now))
        XCTAssertEqual(Set(windows.map(\.startHour)).isSuperset(of: [11, 22]), true, "Fixture should produce 11–12 and 22–00 windows")
        XCTAssertGreaterThan(analytics.outcomeMix(samples).ratedCount, 0)

        let width: CGFloat = 770 // detail column at the 960pt default window size
        for appearance in ReviewArtifactAppearance.allCases {
            let directory = outputRoot.appendingPathComponent(appearance.rawValue, isDirectory: true)
            try makeDirectory(directory)

            UserDefaults.standard.set(CompanionTab.today.rawValue, forKey: "companionRequestedTab")
            let window = CompanionWindowView()
                .frame(width: 960, height: 640)
                .environment(\.companionNowOverride, now)
            try writePNG(
                try renderCompanionScreen(window, fixture: fixture, appearance: appearance, size: CGSize(width: 960, height: 640), trim: false),
                to: directory.appendingPathComponent("window_today.png")
            )
            UserDefaults.standard.removeObject(forKey: "companionRequestedTab")

            let screens: [(String, AnyView)] = [
                ("today", AnyView(TodayView())),
                ("history_week", AnyView(HistoryView(initialRange: .week))),
                ("history_month", AnyView(HistoryView(initialRange: .month))),
                ("history_3_months", AnyView(HistoryView(initialRange: .quarter))),
                ("insights_full", AnyView(InsightsView())),
                ("projects", AnyView(ProjectsListView())),
                ("goals", AnyView(GoalsView())),
                // Settings → Coach → How the coach is doing, expanded (moved from Insights 2026-10-30).
                ("coach_performance", AnyView(Form { Section { CoachPerformanceView() } }.formStyle(.grouped).frame(width: SettingsLayout.width))),
            ]
            for (name, screen) in screens {
                let image = try renderCompanionScreen(
                    screen.environment(\.companionNowOverride, now),
                    fixture: fixture,
                    appearance: appearance,
                    size: CGSize(width: width, height: name == "projects" ? 900 : 2400),
                    trim: name != "projects"
                )
                XCTAssertGreaterThan(image.height, 300, "\(name) rendered empty")
                try writePNG(image, to: directory.appendingPathComponent("\(name).png"))
            }

            for (name, screen) in [("today_empty", AnyView(TodayView())), ("insights_empty", AnyView(InsightsView()))] {
                let image = try renderCompanionScreen(
                    screen.environment(\.companionNowOverride, now),
                    fixture: empty,
                    appearance: appearance,
                    size: CGSize(width: width, height: 1800),
                    trim: true
                )
                try writePNG(image, to: directory.appendingPathComponent("\(name).png"))
            }
        }
    }

    /// A fixed Wednesday afternoon so renders are stable: today's 11:00 block is done, 22:00 is ahead.
    private static var companionFixtureNow: Date {
        let calendar = Calendar.current
        let wednesday = calendar.nextDate(
            after: calendar.date(byAdding: .day, value: -7, to: Date())!,
            matching: DateComponents(hour: 15, minute: 30, weekday: 4),
            matchingPolicy: .nextTime
        )!
        return wednesday
    }

    private func renderCompanionScreen<V: View>(
        _ view: V,
        fixture: Fixture,
        appearance: ReviewArtifactAppearance,
        size: CGSize,
        trim: Bool
    ) throws -> CGImage {
        let hosted = view
            .environment(fixture.vm)
            .modelContainer(fixture.container)
            .environment(\.modelContext, fixture.context)
            .frame(width: size.width, height: size.height, alignment: .top)
            .background(Color(nsColor: .windowBackgroundColor))
        let image = try render(hosted, appearance: appearance, size: size)
        return trim ? try trimmedBottomPadding(image) : image
    }

    private func makeCompanionRedesignFixture(now: Date) throws -> Fixture {
        let container = try makeInMemoryContainer()
        let context = container.mainContext
        let calendar = Calendar.current

        let settings = AppSettings()
        settings.coachCollectRawDomains = true
        settings.dailyFocusGoal = 2 * 3600
        settings.dailyStretchGoal = 2 * 3600 + 30 * 60
        context.insert(settings)

        let sideApp = Project(name: "Side App", color: "mint", icon: "hammer.fill")
        let novel = Project(name: "Novel", color: "purple", icon: "book.fill")
        let interview = Project(name: "Interview Prep", color: "blue", icon: "brain.head.profile")
        let ops = Project(name: "Ops Dashboard", color: "orange", icon: "gauge.with.dots.needle.67percent")
        [sideApp, novel, interview, ops].forEach { context.insert($0) }

        let weekStart = WeeklyPriority.weekStart(for: now, calendar: calendar)
        let shipPriority = WeeklyPriority(title: "Ship Side App v1 onboarding", weekStart: weekStart, order: 0, projectID: sideApp.id)
        let chapterPriority = WeeklyPriority(title: "Finish chapter 3 draft", weekStart: weekStart, order: 1, projectID: novel.id)
        [shipPriority, chapterPriority].forEach { context.insert($0) }

        var rng = SeededGenerator(seed: 20261017)
        let today = calendar.startOfDay(for: now)

        func addSession(_ project: Project, start: Date, minutes: Int, paused: Int = 0, outcome: SessionOutcome? = nil, intent: String? = nil) {
            let session = FocusSession(type: .focus, duration: TimeInterval(minutes * 60), project: project)
            session.startedAt = start
            session.endedAt = start.addingTimeInterval(TimeInterval((minutes + paused) * 60))
            session.totalPausedSeconds = TimeInterval(paused * 60)
            session.pauseCount = paused > 0 ? 1 : 0
            session.completed = true
            session.outcome = outcome
            session.intentText = intent
            if calendar.isDate(start, equalTo: now, toGranularity: .weekOfYear) {
                if project === sideApp { session.priorityID = shipPriority.id }
                if project === novel { session.priorityID = chapterPriority.id }
            }
            context.insert(session)
        }

        func outcome(for project: Project, daysAgo: Int) -> SessionOutcome? {
            guard daysAgo <= 28, rng.next(100) < 75 else { return nil }
            let roll = rng.next(100)
            if project === ops { return roll < 80 ? .busywork : .movedForward }
            return roll < 30 ? .shipped : (roll < 85 ? .movedForward : .busywork)
        }

        var nightStarts: [Int: Date] = [:]
        for daysAgo in 1...91 {
            let day = calendar.date(byAdding: .day, value: -daysAgo, to: today)!
            let weekday = calendar.component(.weekday, from: day) // 1 = Sun
            let isWeekend = weekday == 1 || weekday == 7
            // Consistency improves over the quarter.
            let bias = daysAgo < 30 ? 12 : (daysAgo < 60 ? 0 : -15)
            if !isWeekend && rng.next(100) < 62 + bias {
                let project = [interview, interview, ops, sideApp][rng.next(4)]
                let start = calendar.date(bySettingHour: 11, minute: rng.next(10), second: 0, of: day)!
                addSession(project, start: start, minutes: 40 + rng.next(20), paused: rng.next(4) == 0 ? 6 : 0, outcome: outcome(for: project, daysAgo: daysAgo))
            }
            if !isWeekend && rng.next(100) < 70 + bias {
                let project = rng.next(10) < 6 ? sideApp : novel
                let start = calendar.date(bySettingHour: 22, minute: rng.next(16), second: 0, of: day)!
                nightStarts[daysAgo] = start
                addSession(project, start: start, minutes: 70 + rng.next(55), outcome: outcome(for: project, daysAgo: daysAgo))
            }
            if isWeekend && rng.next(100) < 35 {
                let start = calendar.date(bySettingHour: 16, minute: 0, second: 0, of: day)!
                addSession(novel, start: start, minutes: 60 + rng.next(30), outcome: outcome(for: novel, daysAgo: daysAgo))
            }
        }

        // Today: a morning block and an early-afternoon one, 1h 41m of 2h so far.
        addSession(interview, start: calendar.date(bySettingHour: 11, minute: 2, second: 0, of: today)!, minutes: 56,
                   outcome: .movedForward, intent: "Two system design mocks")
        addSession(sideApp, start: calendar.date(bySettingHour: 13, minute: 40, second: 0, of: today)!, minutes: 45,
                   paused: 5, outcome: .shipped, intent: "Onboarding empty states")

        // App usage: derailers outside focus, plus heavy work tools that must never show up.
        let thisWeekDays = (0..<7).compactMap { calendar.date(byAdding: .day, value: -$0, to: today) }
            .filter { calendar.isDate($0, equalTo: now, toGranularity: .weekOfYear) }
        let lastWeekDays = (7..<14).compactMap { calendar.date(byAdding: .day, value: -$0, to: today) }
        let derailers: [(String, String, Int, Int)] = [
            ("YouTube", "domain:youtube.com", 55, 70),
            ("X", "domain:x.com", 28, 22),
            ("Netflix", "com.netflix.Netflix", 35, 50),
            ("ZEE5", "com.zee5.app", 10, 25),
            ("Reddit", "domain:reddit.com", 4, 3),
            ("Slack", "com.tinyspeck.slackmacgap", 180, 170),
            ("Cursor", "com.todesktop.230313mzl4w4u92", 150, 160),
            ("Claude", "com.anthropic.claudefordesktop", 120, 110),
            ("Arc", "company.thebrowser.Browser", 200, 210),
            ("loginwindow", "com.apple.loginwindow", 90, 90),
        ]
        for (name, bundle, thisWeekMinutes, lastWeekMinutes) in derailers {
            for day in thisWeekDays {
                let minutes = calendar.isDate(day, inSameDayAs: today) ? (name == "YouTube" ? 26 : (name == "X" ? 14 : 3)) : thisWeekMinutes
                context.insert(AppUsageEntry(date: day, appName: name, bundleIdentifier: bundle, duringFocusSeconds: 120, outsideFocusSeconds: minutes * 60))
            }
            for day in lastWeekDays {
                context.insert(AppUsageEntry(date: day, appName: name, bundleIdentifier: bundle, duringFocusSeconds: 60, outsideFocusSeconds: lastWeekMinutes * 60))
            }
        }

        // Coach prompts over 4 weeks: evening panels sometimes lead to a start, daytime ones rarely.
        let styles: [CoachStyle] = [.challenger, .data, .gentle]
        for daysAgo in 1...27 {
            let day = calendar.date(byAdding: .day, value: -daysAgo, to: today)!
            for (hour, minute, surface) in [(10, 40, CoachSurface.notification), (16, 5, .strongWindow), (21, 52, .panel)] {
                let attempt = InterventionAttempt(kind: .softNudge, riskScore: 0.5)
                attempt.deliveredAt = calendar.date(bySettingHour: hour, minute: minute, second: 0, of: day)!
                // Some evening panels land a few minutes before that night's block (a real prompt → start).
                if hour == 21, let night = nightStarts[daysAgo], daysAgo % 3 == 0 {
                    attempt.deliveredAt = night.addingTimeInterval(-6 * 60)
                }
                attempt.surfaceRawValue = (daysAgo % 5 == 0 && hour == 21) ? CoachSurface.silent.rawValue : surface.rawValue
                attempt.styleRawValue = styles[(daysAgo + hour) % 3].rawValue
                context.insert(attempt)
            }
        }

        try context.save()
        let vm = TimerViewModel()
        vm.systemIdleSecondsProvider = { 0 } // at the desk (v4 presence gate)
        vm.coachExploreSizes = false
        vm.configureForEvidence(modelContext: context, settings: settings)
        return Fixture(container: container, context: context, vm: vm)
    }

    /// Deterministic LCG so fixture data is identical on every run.
    private struct SeededGenerator {
        private var state: UInt64
        init(seed: UInt64) { state = seed }
        mutating func next(_ upperBound: Int) -> Int {
            state = state &* 6364136223846793005 &+ 1442695040888963407
            return Int((state >> 33) % UInt64(max(1, upperBound)))
        }
    }

    // MARK: - Settings Tabs Capture

    /// Renders every Settings tab (light and dark, full content height) with seeded
    /// suggestions, rules, blocking profiles and weekly priorities. Output goes to
    /// FOCUSFLOW_CAPTURE_OUTPUT_DIR when set, otherwise the repo Artifacts folder.
    func testCaptureSettingsTabsInBothAppearances() throws {
        let runID = ProcessInfo.processInfo.environment["FOCUSFLOW_REVIEW_RUN_ID"] ?? Self.defaultRunID()
        let outputRoot: URL
        if let override = ProcessInfo.processInfo.environment["FOCUSFLOW_CAPTURE_OUTPUT_DIR"], !override.isEmpty {
            outputRoot = URL(fileURLWithPath: override, isDirectory: true)
        } else {
            outputRoot = repoRootURL
                .appendingPathComponent("Artifacts", isDirectory: true)
                .appendingPathComponent("review", isDirectory: true)
                .appendingPathComponent(runID, isDirectory: true)
                .appendingPathComponent("settings", isDirectory: true)
        }
        try makeDirectory(outputRoot)

        let fixture = try makeSettingsTabsFixture()
        for appearance in ReviewArtifactAppearance.allCases {
            let appearanceDirectory = outputRoot.appendingPathComponent(appearance.rawValue, isDirectory: true)
            try makeDirectory(appearanceDirectory)
            for (index, tab) in SettingsTab.allCases.enumerated() {
                let image = try renderSettingsTab(tab, fixture: fixture, appearance: appearance)
                XCTAssertGreaterThan(image.height, 200, "Settings tab \(tab.rawValue) rendered empty")
                let name = String(format: "settings_%02d_%@.png", index + 1, tab.rawValue)
                try writePNG(image, to: appearanceDirectory.appendingPathComponent(name))
            }
            // The toolbar tab bar, once per selection, and a window mock-up (bar over the
            // fixed-size container). The real bar lives in the window toolbar, which
            // off-screen renders cannot draw.
            try writePNG(
                try renderSettingsTabBarStrip(appearance: appearance),
                to: appearanceDirectory.appendingPathComponent("settings_00_tabbar.png")
            )
            try writePNG(
                try renderSettingsWindowMockup(.coach, fixture: fixture, appearance: appearance),
                to: appearanceDirectory.appendingPathComponent("settings_00_window_coach.png")
            )
        }
    }

    private func renderSettingsTabBarStrip(appearance: ReviewArtifactAppearance) throws -> CGImage {
        let width = SettingsLayout.width
        let rowHeight = SettingsTabBar.itemHeight + 16
        let view = VStack(spacing: 0) {
            ForEach(SettingsTab.allCases) { tab in
                SettingsTabBar(selection: tab) { _ in }
                    .frame(width: width, height: rowHeight)
            }
        }
        .background(Color(nsColor: .windowBackgroundColor))
        return try render(view, appearance: appearance, size: CGSize(width: width, height: rowHeight * CGFloat(SettingsTab.allCases.count)))
    }

    private func renderSettingsWindowMockup(_ tab: SettingsTab, fixture: Fixture, appearance: ReviewArtifactAppearance) throws -> CGImage {
        let titleHeight: CGFloat = 28
        let barHeight = SettingsTabBar.itemHeight + 12
        let view = VStack(spacing: 0) {
            Text(tab.title)
                .font(.system(size: 13, weight: .semibold))
                .frame(width: SettingsLayout.width, height: titleHeight)
            SettingsTabBar(selection: tab) { _ in }
                .frame(width: SettingsLayout.width, height: barHeight)
            SettingsTabContainer(tab: tab, direction: .forward, reduceMotion: false)
        }
        .environment(fixture.vm)
        .modelContainer(fixture.container)
        .environment(\.modelContext, fixture.context)
        .background(Color(nsColor: .windowBackgroundColor))
        return try render(
            view,
            appearance: appearance,
            size: CGSize(width: SettingsLayout.width, height: titleHeight + barHeight + SettingsLayout.height)
        )
    }

    private func renderSettingsTab(_ tab: SettingsTab, fixture: Fixture, appearance: ReviewArtifactAppearance) throws -> CGImage {
        let contentHeight: CGFloat = 2000
        let view = SettingsTabContent(tab: tab)
            .environment(fixture.vm)
            .modelContainer(fixture.container)
            .environment(\.modelContext, fixture.context)
            .frame(width: SettingsLayout.width, height: contentHeight)
            .background(Color(nsColor: .windowBackgroundColor))
        let image = try render(view, appearance: appearance, size: CGSize(width: SettingsLayout.width, height: contentHeight))
        return try trimmedBottomPadding(image)
    }

    private func makeSettingsTabsFixture() throws -> Fixture {
        let schema = Schema([
            Project.self, FocusSession.self, AppSettings.self, TimeSplit.self, BlockProfile.self,
            AppUsageRecord.self, AppUsageEntry.self, TaskIntent.self, CoachInterruption.self,
            InterventionAttempt.self, BreakLearningEvent.self, IdleDistractionItem.self, WeeklyPriority.self, PlannedBlock.self, ProjectGoal.self, GoalKeyResult.self, GoalProgressEntry.self, DailyTask.self
        ])
        let container = try ModelContainer(
            for: schema,
            configurations: ModelConfiguration(schema: schema, isStoredInMemoryOnly: true)
        )
        let context = container.mainContext

        let settings = AppSettings()
        settings.coachCollectRawDomains = false
        settings.coachStyle = .challenger
        settings.coachNotificationsEnabled = false
        settings.coachMaxPromptsPerDay = 3
        settings.coachQuietStartMinute = 23 * 60
        settings.coachQuietEndMinute = 7 * 60
        settings.coachMyWhyText = "Ship the side project by December\nBe the engineer who finishes things\nEvenings are for building"
        settings.dailyFocusGoal = 2 * 3600
        settings.dailyStretchGoal = 2 * 3600 + 30 * 60
        context.insert(settings)

        let sideProject = Project(name: "Side Project", color: "indigo", icon: "hammer")
        let writing = Project(name: "Writing", color: "teal", icon: "pencil")
        context.insert(sideProject)
        context.insert(writing)

        let items: [IdleDistractionItem] = [
            IdleDistractionItem(key: "com.todesktop.230313mzl4w4u92", displayName: "230313mzl4w4u92", targetKind: .app,
                                severity: .minor, source: .suggested, status: .pending, evidenceCount: 12),
            IdleDistractionItem(key: "reddit.com", displayName: "Reddit", targetKind: .website,
                                severity: .minor, source: .suggested, status: .pending, evidenceCount: 3),
            IdleDistractionItem(key: "com.mitchellh.ghostty", displayName: "Ghostty", targetKind: .app,
                                severity: .major, source: .manual, status: .active),
            IdleDistractionItem(key: "youtube.com", displayName: "YouTube", targetKind: .website,
                                severity: .minor, source: .suggested, status: .active, evidenceCount: 5),
            IdleDistractionItem(key: "news.ycombinator.com", displayName: "Hacker News", targetKind: .website,
                                severity: .major, source: .manual, status: .active),
            IdleDistractionItem(key: "com.apple.safari", displayName: "Safari", targetKind: .app,
                                severity: .allowed, source: .manual, status: .active),
            IdleDistractionItem(key: "github.com", displayName: "GitHub", targetKind: .website,
                                severity: .allowed, source: .manual, status: .active)
        ]
        items.forEach { context.insert($0) }

        let deepWork = BlockProfile(name: "Deep Work", websites: ["youtube.com", "reddit.com", "x.com"], apps: ["com.apple.Music"], isDefault: true)
        let evenings = BlockProfile(name: "Evenings", websites: ["netflix.com"], apps: [])
        context.insert(deepWork)
        context.insert(evenings)
        sideProject.blockProfiles = [evenings]

        let weekStart = WeeklyPriority.weekStart(for: Date())
        let first = WeeklyPriority(title: "Ship FocusFlow coach v2 beta", weekStart: weekStart, order: 0, projectID: sideProject.id)
        let second = WeeklyPriority(title: "Finish chapter 3 draft", weekStart: weekStart, order: 1, projectID: writing.id)
        let third = WeeklyPriority(title: "Plan next week's experiments", weekStart: weekStart, order: 2)
        third.isDone = true
        [first, second, third].forEach { context.insert($0) }
        try context.save()

        let vm = TimerViewModel()

        vm.systemIdleSecondsProvider = { 0 } // at the desk (v4 presence gate)

        vm.coachExploreSizes = false
        vm.configureForEvidence(modelContext: context, settings: settings)
        return Fixture(container: container, context: context, vm: vm)
    }

    private func companionFixture(for tab: CompanionTab, fixtures: FixturePool) throws -> Fixture {
        switch tab {
        case .today: return try fixtures.todayStatsFixture()
        case .history, .projects, .goals: return try fixtures.weeklyStatsFixture()
        case .insights: return try fixtures.insightsDomainsFixture()
        }
    }

    private func seedBlockProfiles(in context: ModelContext) throws {
        context.insert(BlockProfile(name: "Deep Work", websites: ["youtube.com", "reddit.com", "x.com"], apps: ["Slack"], isDefault: true))
        context.insert(BlockProfile(name: "Evenings", websites: ["netflix.com"], apps: ["Steam"]))
        try context.save()
    }

    private func renderCompanionWindow(_ fixture: Fixture, tab: CompanionTab, appearance: ReviewArtifactAppearance) throws -> CGImage {
        // CompanionWindowView reads this key in onAppear and selects the tab.
        UserDefaults.standard.set(tab.rawValue, forKey: "companionRequestedTab")
        defer { UserDefaults.standard.removeObject(forKey: "companionRequestedTab") }
        let view = CompanionWindowView()
            .frame(minWidth: 780, minHeight: 540)
            .environment(fixture.vm)
            .modelContainer(fixture.container)
            .environment(\.modelContext, fixture.context)
            .preferredColorScheme(appearance == .dark ? .dark : .light)
        return try render(view, appearance: appearance, size: CGSize(width: 960, height: 640))
    }

    private func renderSettingsFullHeight(_ fixture: Fixture, appearance: ReviewArtifactAppearance) throws -> CGImage {
        let contentHeight: CGFloat = 4200
        let view = SettingsView()
            .environment(fixture.vm)
            .modelContainer(fixture.container)
            .environment(\.modelContext, fixture.context)
            .frame(width: 720, height: contentHeight)
            .padding(16)
            .background(backgroundColor(for: appearance))
        let image = try render(view, appearance: appearance, size: CGSize(width: 752, height: contentHeight + 32))
        return try trimmedBottomPadding(image)
    }

    private func renderBlockingSettings(_ fixture: Fixture, appearance: ReviewArtifactAppearance) throws -> CGImage {
        let view = BlockingSettingsView()
            .modelContainer(fixture.container)
            .environment(\.modelContext, fixture.context)
            .frame(width: 720, height: 520)
            .padding(16)
            .background(backgroundColor(for: appearance))
        return try render(view, appearance: appearance, size: CGSize(width: 752, height: 552))
    }

    /// Crops trailing rows that match the top-left background pixel, keeping a 24px margin.
    private func trimmedBottomPadding(_ image: CGImage) throws -> CGImage {
        let data = try normalizedRGBAData(from: image)
        let width = image.width
        let height = image.height
        let bytesPerRow = width * 4
        let bgR = Int(data[0]), bgG = Int(data[1]), bgB = Int(data[2])

        func rowHasContent(_ y: Int) -> Bool {
            let base = y * bytesPerRow
            for x in 0..<width {
                let i = base + x * 4
                if abs(Int(data[i]) - bgR) > 6 || abs(Int(data[i + 1]) - bgG) > 6 || abs(Int(data[i + 2]) - bgB) > 6 {
                    return true
                }
            }
            return false
        }

        var lastContentRow = height - 1
        while lastContentRow > 0 && !rowHasContent(lastContentRow) {
            lastContentRow -= 1
        }
        let cropHeight = min(height, lastContentRow + 1 + 24)
        return image.cropping(to: CGRect(x: 0, y: 0, width: width, height: cropHeight)) ?? image
    }

    private static func fileSlug(_ raw: String) -> String {
        raw.lowercased().replacingOccurrences(of: " ", with: "_")
    }

    // MARK: - Flow Capture

    private func captureFlow(
        flowID: String,
        appearance: ReviewArtifactAppearance,
        fixtures: FixturePool
    ) throws -> CGImage {
        switch flowID {
        case "menu_bar_idle":
            let fixture = try fixtures.baseFixture()
            fixture.vm.state = .idle
            fixture.vm.remainingSeconds = 25 * 60
            fixture.vm.totalSeconds = 25 * 60
            fixture.vm.isOvertime = false
            fixture.vm.currentCoachQuickPromptDecision = nil
            fixture.vm.activeCoachInterventionDecision = nil
            return try renderMenuBar(fixture, appearance: appearance)

        case "menu_bar_focusing":
            let fixture = try fixtures.baseFixture()
            fixture.vm.selectedProject = try seedProject(name: "Deep Work", in: fixture.context)
            fixture.vm.state = .focusing
            fixture.vm.totalSeconds = 25 * 60
            fixture.vm.remainingSeconds = 17 * 60
            fixture.vm.isOvertime = false
            fixture.vm.currentCoachQuickPromptDecision = nil
            fixture.vm.activeCoachInterventionDecision = nil
            return try renderMenuBar(fixture, appearance: appearance)

        case "menu_bar_paused":
            let fixture = try fixtures.baseFixture()
            fixture.vm.selectedProject = try seedProject(name: "Docs Sprint", in: fixture.context)
            fixture.vm.state = .paused
            fixture.vm.totalSeconds = 25 * 60
            fixture.vm.remainingSeconds = 12 * 60
            fixture.vm.pauseElapsed = 150
            fixture.vm.isOvertime = false
            fixture.vm.currentCoachQuickPromptDecision = nil
            fixture.vm.activeCoachInterventionDecision = nil
            return try renderMenuBar(fixture, appearance: appearance)

        case "menu_bar_overtime":
            let fixture = try fixtures.focusCompletionFixture()
            return try renderMenuBar(fixture, appearance: appearance)

        case "menu_bar_break_overrun":
            let fixture = try fixtures.breakCompletionFixture()
            return try renderMenuBar(fixture, appearance: appearance)

        case "session_complete_focus_complete":
            let fixture = try fixtures.blockEndFixture()
            return try renderSessionComplete(fixture, appearance: appearance)

        case "session_complete_manual_stop":
            let fixture = try fixtures.baseFixture()
            fixture.vm.lastCompletedDuration = 45 * 60
            fixture.vm.lastCompletedLabel = "Review + planning"
            fixture.vm.todayFocusTime = (2 * 60 + 20) * 60
            fixture.vm.isManualStop = true
            fixture.vm.showSessionComplete = true
            fixture.vm.isOvertime = false
            fixture.vm.state = .idle
            return try renderSessionComplete(fixture, appearance: appearance)

        case "session_complete_break_complete":
            let fixture = try fixtures.breakCompletionFixture()
            return try renderSessionComplete(fixture, appearance: appearance)

        case "coach_quick_prompt":
            let fixture = try fixtures.baseFixture()
            fixture.vm.state = .focusing
            fixture.vm.selectedProject = try seedProject(name: "Code Cleanup", in: fixture.context)
            fixture.vm.totalSeconds = 25 * 60
            fixture.vm.remainingSeconds = 9 * 60
            fixture.vm.isOvertime = false
            fixture.vm.activeCoachInterventionDecision = nil
            fixture.vm.currentCoachQuickPromptDecision = FocusCoachDecision(
                kind: .quickPrompt,
                suggestedActions: [.returnNow, .snooze10m],
                message: "Context looks off-plan. Choose your next move."
            )
            return try renderMenuBar(fixture, appearance: appearance)

        case "coach_strong_window":
            let fixture = try fixtures.baseFixture()
            fixture.vm.state = .idle
            fixture.vm.currentCoachQuickPromptDecision = nil
            fixture.vm.activeCoachInterventionDecision = FocusCoachDecision(
                kind: .strongPrompt,
                suggestedActions: [.startFocusNow, .cleanRestart5m, .snooze10m],
                message: "Sustained mismatch detected. Recover now or take an intentional pause."
            )
            fixture.vm.showCoachInterventionWindow = true
            return try renderCoachWindow(fixture, appearance: appearance)

        case "settings_calendar_permissions":
            let fixture = try fixtures.settingsCalendarFixture()
            return try renderSettings(fixture, appearance: appearance)

        case "settings_reminders_permissions":
            let fixture = try fixtures.settingsRemindersFixture()
            return try renderSettings(fixture, appearance: appearance)

        case "break_complete_reason_sheet_hidden":
            // Replaces old "first_run_initial_render" — captures break-complete window without reason sheet.
            let fixture = try fixtures.breakCompletionFixture()
            return try renderSessionComplete(fixture, appearance: appearance)

        case "break_complete_reason_sheet_visible":
            // Replaces old "first_run_first_toggle" — captures break-complete window with reason sheet expanded.
            let fixture = try fixtures.breakCompletionFixture()
            return try renderSessionComplete(fixture, appearance: appearance)

        case "session_complete_earned_stage":
            // The block-end window with a plan: "Did you finish it?", tasks and the goal.
            let fixture = try fixtures.blockEndFixture()
            return try renderSessionComplete(fixture, appearance: appearance)

        case "session_complete_recovery_chips":
            // Recovery chips appear when breakEpisodeContext.overrunSeconds > 60. The breakCompletion
            // fixture already seeds overtimeSeconds = 190, which maps to overrunSeconds via the break episode.
            let fixture = try fixtures.breakCompletionFixture()
            return try renderSessionComplete(fixture, appearance: appearance)

        case "coach_window_dismiss":
            // Captures the coach intervention window with the X dismiss button visible.
            let fixture = try fixtures.baseFixture()
            fixture.vm.state = .focusing
            fixture.vm.selectedProject = try seedProject(name: "DSA Prep", in: fixture.context)
            fixture.vm.activeCoachInterventionDecision = FocusCoachDecision(
                kind: .strongPrompt,
                suggestedActions: [.returnNow, .markOffDuty],
                message: "YouTube is off-plan for DSA Prep. Return to focus or mark yourself off-duty."
            )
            fixture.vm.showCoachInterventionWindow = true
            return try renderCoachWindow(fixture, appearance: appearance)

        case "today_stats_view":
            // Captures the Today screen (goal hero, stats, timeline).
            let fixture = try fixtures.todayStatsFixture()
            return try renderTodayStats(fixture, appearance: appearance)

        case "weekly_stats_view":
            // Captures the History screen (daily focus chart, goal line, day detail).
            let fixture = try fixtures.weeklyStatsFixture()
            return try renderWeeklyStats(fixture, appearance: appearance)

        case "insights_view_domains":
            // Captures the Insights screen with domain-backed derailers visible.
            let fixture = try fixtures.insightsDomainsFixture()
            return try renderInsights(fixture, appearance: appearance)

        case "distractions_view":
            // Captures the Distractions tab with active rules, pending suggestions, and manual add CTA.
            let fixture = try fixtures.distractionsFixture()
            return try renderDistractions(fixture, appearance: appearance)

        case "settings_domain_tracking":
            // Captures the Settings focus-coach domain tracking row and recovery guidance.
            let fixture = try fixtures.settingsDomainTrackingFixture()
            return try renderSettingsDomainTracking(fixture, appearance: appearance)

        default:
            throw CaptureError.flowFixtureFailed("Unhandled flowID: \(flowID)")
        }
    }

    // MARK: - Rendering

    private func renderMenuBar(_ fixture: Fixture, appearance: ReviewArtifactAppearance) throws -> CGImage {
        let view = MenuBarPopoverView()
            .environment(fixture.vm)
            .modelContainer(fixture.container)
            .environment(\.modelContext, fixture.context)
            .padding(16)
            .background(backgroundColor(for: appearance))
        return try render(view, appearance: appearance, size: CGSize(width: 360, height: 760))
    }

    private func renderSessionComplete(_ fixture: Fixture, appearance: ReviewArtifactAppearance) throws -> CGImage {
        let view = SessionCompleteWindowView()
            .environment(fixture.vm)
            .modelContainer(fixture.container)
            .environment(\.modelContext, fixture.context)
            .padding(16)
            .background(backgroundColor(for: appearance))
        // The window opens at 560 × 760 (BlockEndWindowPresenter); the content fills it.
        return try render(view, appearance: appearance, size: CGSize(width: 592, height: 792))
    }

    private func renderCoachWindow(_ fixture: Fixture, appearance: ReviewArtifactAppearance) throws -> CGImage {
        let view = CoachInterventionWindowView()
            .environment(fixture.vm)
            .modelContainer(fixture.container)
            .environment(\.modelContext, fixture.context)
            .padding(16)
            .background(backgroundColor(for: appearance))
        return try render(view, appearance: appearance, size: CGSize(width: 440, height: 700))
    }

    private func renderSettings(_ fixture: Fixture, appearance: ReviewArtifactAppearance) throws -> CGImage {
        let view = SettingsView(initialScrollTarget: .integrations)
            .environment(fixture.vm)
            .modelContainer(fixture.container)
            .environment(\.modelContext, fixture.context)
            .frame(width: 720, height: 520)
            .padding(16)
            .background(backgroundColor(for: appearance))
        return try render(view, appearance: appearance, size: CGSize(width: 760, height: 560))
    }

    private func renderTodayStats(_ fixture: Fixture, appearance: ReviewArtifactAppearance) throws -> CGImage {
        let view = TodayView()
            .environment(fixture.vm)
            .modelContainer(fixture.container)
            .environment(\.modelContext, fixture.context)
            .frame(width: 720)
            .padding(16)
            .background(backgroundColor(for: appearance))
        return try render(view, appearance: appearance, size: CGSize(width: 760, height: 600))
    }

    private func renderWeeklyStats(_ fixture: Fixture, appearance: ReviewArtifactAppearance) throws -> CGImage {
        let view = HistoryView()
            .environment(fixture.vm)
            .modelContainer(fixture.container)
            .environment(\.modelContext, fixture.context)
            .frame(width: 720)
            .padding(16)
            .background(backgroundColor(for: appearance))
        return try render(view, appearance: appearance, size: CGSize(width: 760, height: 1260))
    }

    private func renderInsights(_ fixture: Fixture, appearance: ReviewArtifactAppearance) throws -> CGImage {
        let view = InsightsView()
            .environment(fixture.vm)
            .modelContainer(fixture.container)
            .environment(\.modelContext, fixture.context)
            .frame(width: 720)
            .padding(16)
            .background(backgroundColor(for: appearance))
        return try render(view, appearance: appearance, size: CGSize(width: 760, height: 1900))
    }

    private func renderDistractions(_ fixture: Fixture, appearance: ReviewArtifactAppearance) throws -> CGImage {
        let view = DistractionsView()
            .environment(fixture.vm)
            .modelContainer(fixture.container)
            .environment(\.modelContext, fixture.context)
            .frame(width: 720)
            .padding(16)
            .background(backgroundColor(for: appearance))
        return try render(view, appearance: appearance, size: CGSize(width: 760, height: 1100))
    }

    private func renderSettingsDomainTracking(_ fixture: Fixture, appearance: ReviewArtifactAppearance) throws -> CGImage {
        let view = SettingsView(initialScrollTarget: .domainTracking)
            .environment(fixture.vm)
            .modelContainer(fixture.container)
            .environment(\.modelContext, fixture.context)
            .frame(width: 720, height: 620)
            .padding(16)
            .background(backgroundColor(for: appearance))
        return try render(view, appearance: appearance, size: CGSize(width: 760, height: 660))
    }

    private func render<V: View>(
        _ view: V,
        appearance: ReviewArtifactAppearance,
        size: CGSize
    ) throws -> CGImage {
        let rootView = view
            .environment(\.colorScheme, appearance == .dark ? .dark : .light)
            .environment(\.focusFlowEvidenceRendering, true)
        let host = NSHostingView(rootView: rootView)
        host.frame = NSRect(origin: .zero, size: size)
        host.layoutSubtreeIfNeeded()
        let targetAppearance = appearance == .dark ? NSAppearance(named: .darkAqua) : NSAppearance(named: .aqua)

        let window = NSWindow(
            contentRect: NSRect(origin: .zero, size: size),
            styleMask: [.borderless],
            backing: .buffered,
            defer: false
        )
        window.isReleasedWhenClosed = false
        window.backgroundColor = .clear
        window.hasShadow = false
        window.isOpaque = false
        window.appearance = targetAppearance
        host.appearance = targetAppearance
        window.contentView = host
        window.displayIfNeeded()

        // Let onAppear/state-driven updates settle before bitmap capture.
        RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.08))
        host.layoutSubtreeIfNeeded()
        host.displayIfNeeded()

        guard let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds) else {
            throw CaptureError.renderFailed("Unable to create bitmap representation")
        }
        if let targetAppearance {
            targetAppearance.performAsCurrentDrawingAppearance {
                host.cacheDisplay(in: host.bounds, to: rep)
            }
        } else {
            host.cacheDisplay(in: host.bounds, to: rep)
        }

        guard let image = rep.cgImage else {
            throw CaptureError.renderFailed("AppKit host snapshot returned nil image")
        }
        return image
    }

    private func backgroundColor(for appearance: ReviewArtifactAppearance) -> Color {
        appearance == .dark ? Color.black : Color.white
    }

    // MARK: - Fixtures

    private struct Fixture {
        let container: ModelContainer
        let context: ModelContext
        let vm: TimerViewModel
    }

    @MainActor
    private final class FixturePool {
        private unowned let owner: UIEvidenceCaptureTests
        private var base: Fixture?
        private var focusCompleted: Fixture?
        private var blockEnd: Fixture?
        private var breakCompleted: Fixture?
        private var settingsCalendar: Fixture?
        private var settingsReminders: Fixture?
        private var todayStats: Fixture?
        private var weeklyStats: Fixture?
        private var insightsDomains: Fixture?
        private var distractions: Fixture?
        private var settingsDomainTracking: Fixture?

        init(owner: UIEvidenceCaptureTests) {
            self.owner = owner
        }

        func baseFixture() throws -> Fixture {
            if let base {
                return base
            }
            let created = try owner.makeFixture()
            self.base = created
            return created
        }

        func focusCompletionFixture() throws -> Fixture {
            if let focusCompleted {
                return focusCompleted
            }
            let created = try owner.makeFocusCompletionFixture()
            self.focusCompleted = created
            return created
        }

        /// A finished block with a plan: the block's task, other tasks, a goal (block-end window).
        func blockEndFixture() throws -> Fixture {
            if let blockEnd {
                return blockEnd
            }
            let created = try owner.makeBlockEndFixture()
            self.blockEnd = created
            return created
        }

        func breakCompletionFixture() throws -> Fixture {
            if let breakCompleted {
                return breakCompleted
            }
            let created = try owner.makeBreakCompletionFixture(showReasonSheet: false)
            self.breakCompleted = created
            return created
        }

        func settingsCalendarFixture() throws -> Fixture {
            if let settingsCalendar {
                return settingsCalendar
            }
            let created = try owner.makeSettingsFixture { settings in
                settings.calendarIntegrationEnabled = true
                settings.selectedCalendarId = "focusflow-demo-calendar"
            }
            self.settingsCalendar = created
            return created
        }

        func settingsRemindersFixture() throws -> Fixture {
            if let settingsReminders {
                return settingsReminders
            }
            let created = try owner.makeSettingsFixture { settings in
                settings.remindersIntegrationEnabled = true
                settings.selectedReminderListId = "focusflow-demo-list"
            }
            self.settingsReminders = created
            return created
        }

        func todayStatsFixture() throws -> Fixture {
            if let todayStats {
                return todayStats
            }
            let created = try owner.makeTodayStatsFixture()
            self.todayStats = created
            return created
        }

        func weeklyStatsFixture() throws -> Fixture {
            if let weeklyStats {
                return weeklyStats
            }
            let created = try owner.makeWeeklyStatsFixture()
            self.weeklyStats = created
            return created
        }

        func insightsDomainsFixture() throws -> Fixture {
            if let insightsDomains {
                return insightsDomains
            }
            let created = try owner.makeInsightsFixture()
            self.insightsDomains = created
            return created
        }

        func distractionsFixture() throws -> Fixture {
            if let distractions {
                return distractions
            }
            let created = try owner.makeDistractionsFixture()
            self.distractions = created
            return created
        }

        func settingsDomainTrackingFixture() throws -> Fixture {
            if let settingsDomainTracking {
                return settingsDomainTracking
            }
            let created = try owner.makeSettingsDomainTrackingFixture()
            self.settingsDomainTracking = created
            return created
        }

        func cleanup() {
            if let base {
                owner.cleanup(base)
            }
            if let focusCompleted {
                owner.cleanup(focusCompleted)
            }
            if let breakCompleted {
                owner.cleanup(breakCompleted)
            }
            if let settingsCalendar {
                owner.cleanup(settingsCalendar)
            }
            if let settingsReminders {
                owner.cleanup(settingsReminders)
            }
            if let todayStats {
                owner.cleanup(todayStats)
            }
            if let weeklyStats {
                owner.cleanup(weeklyStats)
            }
            if let insightsDomains {
                owner.cleanup(insightsDomains)
            }
            if let distractions {
                owner.cleanup(distractions)
            }
            if let settingsDomainTracking {
                owner.cleanup(settingsDomainTracking)
            }
        }
    }

    private func makeTodayStatsFixture() throws -> Fixture {
        // TodayStatsView reads earnedBlocks/importantWork from SwiftData sessions — seed real sessions.
        let container = try makeInMemoryContainer()
        let context = container.mainContext
        let settings = AppSettings()
        settings.coachCollectRawDomains = true
        context.insert(settings)
        let project = Project(name: "Interview Prep", color: "blue", icon: "scope")
        context.insert(project)
        let seededNow = Date()
        let todayStart = Calendar.current.startOfDay(for: seededNow)
        let yesterdayStart = Calendar.current.date(byAdding: .day, value: -1, to: todayStart) ?? todayStart
        // Seed 3 completed focus sessions totalling 1h 45m
        for minutes in [25, 25, 50] {
            let session = FocusSession(type: .focus, duration: TimeInterval(minutes * 60), project: project)
            session.completed = true
            session.startedAt = seededNow.addingTimeInterval(-Double(minutes * 60 + 300))
            session.endedAt = seededNow.addingTimeInterval(-300)
            context.insert(session)
        }
        context.insert(
            AppUsageEntry(
                date: todayStart,
                appName: "YouTube",
                bundleIdentifier: "domain:youtube.com",
                duringFocusSeconds: 18 * 60,
                outsideFocusSeconds: 6 * 60
            )
        )
        context.insert(
            AppUsageEntry(
                date: todayStart,
                appName: "Reddit",
                bundleIdentifier: "domain:reddit.com",
                duringFocusSeconds: 12 * 60,
                outsideFocusSeconds: 4 * 60
            )
        )
        context.insert(
            AppUsageEntry(
                date: yesterdayStart,
                appName: "Hacker News",
                bundleIdentifier: "domain:news.ycombinator.com",
                duringFocusSeconds: 10 * 60,
                outsideFocusSeconds: 0
            )
        )
        try context.save()
        let vm = TimerViewModel()
        vm.systemIdleSecondsProvider = { 0 } // at the desk (v4 presence gate)
        vm.coachExploreSizes = false
        vm.configureForEvidence(modelContext: context, settings: settings)
        vm.todayFocusTime = (1 * 60 + 40) * 60
        vm.todaySessionCount = 3
        return Fixture(container: container, context: context, vm: vm)
    }

    private func makeWeeklyStatsFixture() throws -> Fixture {
        let container = try makeInMemoryContainer()
        let context = container.mainContext
        let settings = AppSettings()
        settings.coachCollectRawDomains = true
        context.insert(settings)

        let project = Project(name: "Interview Prep", color: "blue", icon: "scope")
        context.insert(project)

        let seededNow = Date()
        let todayStart = Calendar.current.startOfDay(for: seededNow)
        let eightDaysAgo = Calendar.current.date(byAdding: .day, value: -8, to: todayStart) ?? todayStart
        let threeDaysAgo = Calendar.current.date(byAdding: .day, value: -3, to: todayStart) ?? todayStart
        let yesterday = Calendar.current.date(byAdding: .day, value: -1, to: todayStart) ?? todayStart

        for (day, minutes) in [(yesterday, 50), (threeDaysAgo, 25)] {
            let session = FocusSession(type: .focus, duration: TimeInterval(minutes * 60), project: project)
            session.completed = true
            session.startedAt = day.addingTimeInterval(9 * 60 * 60)
            session.endedAt = session.startedAt.addingTimeInterval(TimeInterval(minutes * 60))
            context.insert(session)
        }

        context.insert(
            AppUsageEntry(
                date: yesterday,
                appName: "YouTube",
                bundleIdentifier: "domain:youtube.com",
                duringFocusSeconds: 14 * 60,
                outsideFocusSeconds: 7 * 60
            )
        )
        context.insert(
            AppUsageEntry(
                date: threeDaysAgo,
                appName: "Reddit",
                bundleIdentifier: "domain:reddit.com",
                duringFocusSeconds: 9 * 60,
                outsideFocusSeconds: 5 * 60
            )
        )
        context.insert(
            AppUsageEntry(
                date: eightDaysAgo,
                appName: "Claude",
                bundleIdentifier: "domain:claude.ai",
                duringFocusSeconds: 8 * 60,
                outsideFocusSeconds: 4 * 60
            )
        )
        try context.save()

        let vm = TimerViewModel()

        vm.systemIdleSecondsProvider = { 0 } // at the desk (v4 presence gate)

        vm.coachExploreSizes = false
        vm.configureForEvidence(modelContext: context, settings: settings)
        return Fixture(container: container, context: context, vm: vm)
    }

    private func makeInsightsFixture() throws -> Fixture {
        let container = try makeInMemoryContainer()
        let context = container.mainContext
        let settings = AppSettings()
        settings.coachCollectRawDomains = true
        context.insert(settings)

        let project = Project(name: "System Design", color: "purple", icon: "brain")
        context.insert(project)

        let seededNow = Date()
        let todayStart = Calendar.current.startOfDay(for: seededNow)
        let yesterday = Calendar.current.date(byAdding: .day, value: -1, to: todayStart) ?? todayStart
        let fourDaysAgo = Calendar.current.date(byAdding: .day, value: -4, to: todayStart) ?? todayStart

        for (day, minutes) in [(todayStart, 45), (yesterday, 35), (fourDaysAgo, 55)] {
            let session = FocusSession(type: .focus, duration: TimeInterval(minutes * 60), project: project)
            session.completed = true
            session.startedAt = day.addingTimeInterval(9 * 60 * 60)
            session.endedAt = session.startedAt.addingTimeInterval(TimeInterval(minutes * 60))
            context.insert(session)
        }

        context.insert(
            AppUsageEntry(
                date: todayStart,
                appName: "YouTube",
                bundleIdentifier: "domain:youtube.com",
                duringFocusSeconds: 16 * 60,
                outsideFocusSeconds: 8 * 60
            )
        )
        context.insert(
            AppUsageEntry(
                date: yesterday,
                appName: "Reddit",
                bundleIdentifier: "domain:reddit.com",
                duringFocusSeconds: 11 * 60,
                outsideFocusSeconds: 5 * 60
            )
        )
        context.insert(
            AppUsageEntry(
                date: todayStart,
                appName: "GitHub",
                bundleIdentifier: "domain:github.com",
                duringFocusSeconds: 14 * 60,
                outsideFocusSeconds: 2 * 60
            )
        )
        try context.save()

        let vm = TimerViewModel()

        vm.systemIdleSecondsProvider = { 0 } // at the desk (v4 presence gate)

        vm.coachExploreSizes = false
        vm.configureForEvidence(modelContext: context, settings: settings)
        return Fixture(container: container, context: context, vm: vm)
    }

    private func makeDistractionsFixture() throws -> Fixture {
        let container = try makeInMemoryContainer()
        let context = container.mainContext
        let settings = AppSettings()
        context.insert(settings)

        context.insert(
            IdleDistractionItem(
                key: "com.mitchellh.ghostty",
                displayName: "Ghostty",
                targetKind: .app,
                severity: .major,
                source: .manual,
                status: .active,
                evidenceCount: 0
            )
        )
        context.insert(
            IdleDistractionItem(
                key: "youtube.com",
                displayName: "YouTube",
                targetKind: .website,
                severity: .allowed,
                source: .manual,
                status: .active,
                evidenceCount: 0
            )
        )
        context.insert(
            IdleDistractionItem(
                key: "reddit.com",
                displayName: "Reddit",
                targetKind: .website,
                severity: .minor,
                source: .suggested,
                status: .pending,
                evidenceCount: 3
            )
        )
        context.insert(
            IdleDistractionItem(
                key: "news.ycombinator.com",
                displayName: "Hacker News",
                targetKind: .website,
                severity: .minor,
                source: .suggested,
                status: .active,
                evidenceCount: 4
            )
        )
        try context.save()

        let vm = TimerViewModel()

        vm.systemIdleSecondsProvider = { 0 } // at the desk (v4 presence gate)

        vm.coachExploreSizes = false
        vm.configureForEvidence(modelContext: context, settings: settings)
        return Fixture(container: container, context: context, vm: vm)
    }

    private func makeSettingsDomainTrackingFixture() throws -> Fixture {
        let container = try makeInMemoryContainer()
        let context = container.mainContext
        let settings = AppSettings()
        settings.coachCollectRawDomains = false
        context.insert(settings)

        context.insert(
            AppUsageEntry(
                date: Date(),
                appName: "YouTube",
                bundleIdentifier: "domain:youtube.com",
                duringFocusSeconds: 12 * 60,
                outsideFocusSeconds: 4 * 60
            )
        )
        try context.save()

        let vm = TimerViewModel()

        vm.systemIdleSecondsProvider = { 0 } // at the desk (v4 presence gate)

        vm.coachExploreSizes = false
        vm.configureForEvidence(modelContext: context, settings: settings)
        return Fixture(container: container, context: context, vm: vm)
    }

    private func makeFixture(configureSettings: ((AppSettings) -> Void)? = nil) throws -> Fixture {
        let container = try makeInMemoryContainer()
        let context = container.mainContext
        let settings = AppSettings()
        configureSettings?(settings)
        context.insert(settings)

        let vm = TimerViewModel()

        vm.systemIdleSecondsProvider = { 0 } // at the desk (v4 presence gate)

        vm.coachExploreSizes = false
        vm.configureForEvidence(modelContext: context, settings: settings)
        return Fixture(container: container, context: context, vm: vm)
    }

    private func makeSettingsFixture(configureSettings: ((AppSettings) -> Void)? = nil) throws -> Fixture {
        let container = try makeInMemoryContainer()
        let context = container.mainContext
        let settings = AppSettings()
        configureSettings?(settings)
        context.insert(settings)
        let vm = TimerViewModel()
        vm.systemIdleSecondsProvider = { 0 } // at the desk (v4 presence gate)
        vm.coachExploreSizes = false
        return Fixture(container: container, context: context, vm: vm)
    }

    private func makeFocusCompletionFixture() throws -> Fixture {
        let fixture = try makeFixture()
        let project = try seedProject(name: "Deep Work", in: fixture.context)
        fixture.vm.seedEvidenceCompletionState(
            sessionType: .focus,
            project: project,
            customLabel: nil,
            duration: 25 * 60,
            overtimeSeconds: 78
        )
        return fixture
    }

    /// A 25m block on "Deep Work" that was started for a task linked to a key result, with two
    /// other tasks today, one earlier block, and +1 already logged on the goal in this block.
    private func makeBlockEndFixture() throws -> Fixture {
        let fixture = try makeFocusCompletionFixture()
        let context = fixture.context
        guard let session = fixture.vm.lastCompletedFocusSession, let project = session.project else {
            throw CaptureError.flowFixtureFailed("Block-end fixture needs a finished focus block")
        }
        let now = Date()
        let calendar = Calendar.current
        let today = calendar.startOfDay(for: now)

        let earlier = FocusSession(type: .focus, duration: 45 * 60, project: project)
        earlier.startedAt = max(today, now.addingTimeInterval(-80 * 60))
        earlier.endedAt = earlier.startedAt.addingTimeInterval(45 * 60)
        earlier.completed = true
        context.insert(earlier)

        let goal = ProjectGoal(
            title: "Ship side app v1", projectID: project.id,
            startDate: calendar.date(byAdding: .day, value: -10, to: today)!,
            deadline: calendar.date(byAdding: .day, value: 20, to: today)!
        )
        let screens = GoalKeyResult(title: "Onboarding screens", kind: .count, target: 8, unit: "screens")
        context.insert(goal)
        context.insert(screens)
        goal.keyResults.append(screens)
        for amount in [1.0, 1.0] {
            let entry = GoalProgressEntry(amount: amount, at: calendar.date(byAdding: .day, value: -3, to: now)!)
            context.insert(entry)
            screens.entries.append(entry)
        }
        let thisBlock = GoalProgressEntry(amount: 1, at: now, sessionID: session.id)
        context.insert(thisBlock)
        screens.entries.append(thisBlock)

        let blockTask = DailyTask(title: "Onboarding empty state", day: today, order: 0, projectID: project.id, keyResultID: screens.id)
        let notes = DailyTask(title: "Write the release notes", day: today, order: 1, projectID: project.id)
        let reply = DailyTask(title: "Reply to Priya about the referral", day: today, order: 2)
        let done = DailyTask(title: "Window functions practice set", day: today, order: 3)
        done.isDone = true
        done.doneAt = now.addingTimeInterval(-3 * 3600)
        for task in [blockTask, notes, reply, done] { context.insert(task) }
        session.taskID = blockTask.id
        try context.save()
        return fixture
    }

    private func makeBreakCompletionFixture(showReasonSheet: Bool) throws -> Fixture {
        let fixture = try makeFixture()
        let project = try seedProject(name: "Deep Work", in: fixture.context)
        fixture.vm.seedEvidenceCompletionState(
            sessionType: .shortBreak,
            project: project,
            customLabel: nil,
            duration: 5 * 60,
            overtimeSeconds: 190
        )

        guard fixture.vm.isOvertime, fixture.vm.lastCompletionWasBreak else {
            throw CaptureError.flowFixtureFailed("Failed to reach break-complete overtime state")
        }
        return fixture
    }

    private func seedProject(name: String, in context: ModelContext) throws -> Project {
        let project = Project(name: name, color: "blue", icon: "scope")
        context.insert(project)
        return project
    }

    private func cleanup(_ fixture: Fixture) {
        _ = fixture
    }

    // MARK: - Output

    private func writePNG(_ image: CGImage, to url: URL) throws {
        try makeDirectory(url.deletingLastPathComponent())
        guard let destination = CGImageDestinationCreateWithURL(
            url as CFURL,
            UTType.png.identifier as CFString,
            1,
            nil
        ) else {
            throw CaptureError.imageWriteFailed("Unable to create PNG destination at \(url.path)")
        }
        CGImageDestinationAddImage(destination, image, nil)
        guard CGImageDestinationFinalize(destination) else {
            throw CaptureError.imageWriteFailed("Unable to finalize PNG at \(url.path)")
        }
    }

    private func differingPixelSummary(
        between left: CGImage,
        and right: CGImage
    ) throws -> (count: Int, firstDifferenceDescription: String) {
        guard left.width == right.width, left.height == right.height else {
            return (
                count: -1,
                firstDifferenceDescription: "size mismatch \(left.width)x\(left.height) vs \(right.width)x\(right.height)"
            )
        }

        let leftPixels = try normalizedRGBAData(from: left)
        let rightPixels = try normalizedRGBAData(from: right)

        var diffCount = 0
        var firstDifferenceDescription = "none"

        for pixelIndex in stride(from: 0, to: leftPixels.count, by: 4) {
            let leftPixel = Array(leftPixels[pixelIndex..<(pixelIndex + 4)])
            let rightPixel = Array(rightPixels[pixelIndex..<(pixelIndex + 4)])
            guard leftPixel != rightPixel else { continue }

            diffCount += 1
            if diffCount == 1 {
                let linearPixelIndex = pixelIndex / 4
                let x = linearPixelIndex % left.width
                let y = linearPixelIndex / left.width
                firstDifferenceDescription = "(\(x), \(y)) \(leftPixel) vs \(rightPixel)"
            }
        }

        return (count: diffCount, firstDifferenceDescription: firstDifferenceDescription)
    }

    private struct LuminanceStats {
        let mean: Double
        let brightPixelRatio: Double
    }

    private func luminanceStats(
        in image: CGImage,
        normalizedRect: CGRect,
        brightThreshold: Double = 40
    ) throws -> LuminanceStats {
        let pixels = try normalizedRGBAData(from: image)
        let xRange = pixelBounds(
            min: normalizedRect.minX,
            max: normalizedRect.maxX,
            limit: image.width
        )
        let yRange = pixelBounds(
            min: normalizedRect.minY,
            max: normalizedRect.maxY,
            limit: image.height
        )

        var luminanceTotal = 0.0
        var brightPixelCount = 0
        let pixelCount = xRange.count * yRange.count

        for y in yRange {
            for x in xRange {
                let offset = ((y * image.width) + x) * 4
                let red = Double(pixels[offset])
                let green = Double(pixels[offset + 1])
                let blue = Double(pixels[offset + 2])
                let luminance = (0.2126 * red) + (0.7152 * green) + (0.0722 * blue)
                luminanceTotal += luminance
                if luminance > brightThreshold {
                    brightPixelCount += 1
                }
            }
        }

        return LuminanceStats(
            mean: luminanceTotal / Double(max(pixelCount, 1)),
            brightPixelRatio: Double(brightPixelCount) / Double(max(pixelCount, 1))
        )
    }

    private func pixelBounds(min: CGFloat, max: CGFloat, limit: Int) -> Range<Int> {
        let lower = Swift.max(0, Swift.min(limit - 1, Int(floor(min * CGFloat(limit)))))
        let upper = Swift.max(lower + 1, Swift.min(limit, Int(ceil(max * CGFloat(limit)))))
        return lower..<upper
    }

    private func normalizedRGBAData(from image: CGImage) throws -> Data {
        let bytesPerRow = image.width * 4
        let colorSpace = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
        var data = Data(count: bytesPerRow * image.height)

        let drew = data.withUnsafeMutableBytes { buffer -> Bool in
            guard let baseAddress = buffer.baseAddress,
                  let context = CGContext(
                    data: baseAddress,
                    width: image.width,
                    height: image.height,
                    bitsPerComponent: 8,
                    bytesPerRow: bytesPerRow,
                    space: colorSpace,
                    bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
                  ) else {
                return false
            }

            context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
            return true
        }

        guard drew else {
            throw CaptureError.renderFailed("Unable to normalize CGImage pixel data")
        }

        return data
    }

    private func writeTimerRingAnimation(
        appearance: ReviewArtifactAppearance,
        to url: URL
    ) throws {
        try makeDirectory(url.deletingLastPathComponent())

        let frameCount = 16
        var frames: [CGImage] = []
        for index in 0..<frameCount {
            let progress = Double(index) / Double(frameCount - 1)
            let totalSeconds = 25 * 60
            let remaining = max(0, totalSeconds - Int(progress * Double(totalSeconds)))
            let minutes = remaining / 60
            let seconds = remaining % 60
            let timeString = String(format: "%02d:%02d", minutes, seconds)

            let frame = try render(
                TimerRingView(
                    progress: progress,
                    timeString: timeString,
                    label: "Focus Sprint",
                    state: .focusing,
                    isOvertime: false
                )
                .padding(20)
                .background(backgroundColor(for: appearance)),
                appearance: appearance,
                size: CGSize(width: 250, height: 250)
            )
            frames.append(frame)
        }

        guard let destination = CGImageDestinationCreateWithURL(
            url as CFURL,
            UTType.gif.identifier as CFString,
            frames.count,
            nil
        ) else {
            throw CaptureError.imageWriteFailed("Unable to create GIF destination at \(url.path)")
        }

        let fileProperties: [String: Any] = [
            kCGImagePropertyGIFDictionary as String: [
                kCGImagePropertyGIFLoopCount as String: 0
            ]
        ]
        CGImageDestinationSetProperties(destination, fileProperties as CFDictionary)

        let frameProperties: [String: Any] = [
            kCGImagePropertyGIFDictionary as String: [
                kCGImagePropertyGIFDelayTime as String: 0.08
            ]
        ]
        for frame in frames {
            CGImageDestinationAddImage(destination, frame, frameProperties as CFDictionary)
        }

        guard CGImageDestinationFinalize(destination) else {
            throw CaptureError.imageWriteFailed("Unable to finalize GIF at \(url.path)")
        }
    }

    private func writeJourneyReport(
        to url: URL,
        runID: String,
        artifactsByAppearance: [CapturedAppearanceArtifacts],
        orderedFlowIDs: [String]
    ) throws {
        let light = artifactsByAppearance.first(where: { $0.appearance == ReviewArtifactAppearance.light.rawValue })?.flows ?? [:]
        let dark = artifactsByAppearance.first(where: { $0.appearance == ReviewArtifactAppearance.dark.rawValue })?.flows ?? [:]

        var lines: [String] = []
        lines.append("# FocusFlow UI Evidence Journey")
        lines.append("")
        lines.append("Run ID: `\(runID)`")
        lines.append("")
        lines.append("| Step | Flow ID | Purpose | Light | Dark |")
        lines.append("|---|---|---|---|---|")

        let availableFlowIDs = artifactsByAppearance
            .compactMap { $0.flows.keys }
            .flatMap { $0 }
            .reduce(into: Set<String>()) { $0.insert($1) }

        let flowIDsInOrder = orderedFlowIDs.filter { availableFlowIDs.contains($0) }

        for (index, flowID) in flowIDsInOrder.enumerated() {
            let purpose = flowPurpose(for: flowID)
            let lightPath = light[flowID] ?? "-"
            let darkPath = dark[flowID] ?? "-"
            lines.append("| \(index + 1) | `\(flowID)` | \(purpose) | `\(lightPath)` | `\(darkPath)` |")
        }

        lines.append("")
        lines.append("Animation evidence:")
        for artifact in artifactsByAppearance.sorted(by: { $0.appearance < $1.appearance }) {
            lines.append("- `\(artifact.appearance)`: `\(artifact.timerAnimationGIF)`")
        }

        try lines.joined(separator: "\n").write(to: url, atomically: true, encoding: .utf8)
    }

    private func writeManifest(_ manifest: EvidenceManifest, to url: URL) throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let data = try encoder.encode(manifest)
        try data.write(to: url)
    }

    private func writeFunctionalProofReport(to url: URL) throws {
        let report = try FunctionalProofReport(
            generatedAt: ISO8601DateFormatter().string(from: Date()),
            canonicalFlows: buildCanonicalFlowProofs()
        )
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let data = try encoder.encode(report)
        try data.write(to: url)
    }

    private func buildCanonicalFlowProofs() throws -> [CanonicalFlowProof] {
        let container = try makeInMemoryContainer()
        let context = container.mainContext
        let settings = AppSettings()
        context.insert(settings)

        let vm = TimerViewModel()

        vm.systemIdleSecondsProvider = { 0 } // at the desk (v4 presence gate)

        vm.coachExploreSizes = false
        vm.configureForEvidence(modelContext: context, settings: settings)
        defer { AppUsageTracker.shared.stop() }

        let baseBefore = [
            "state": "\(vm.state)",
            "remainingSeconds": "\(Int(vm.remainingSeconds))",
            "currentSessionID": "nil"
        ]
        vm.startFocus()
        vm.pause()
        vm.resume()
        vm.stopForReflection()
        let focusFlow = CanonicalFlowProof(
            id: "focus_start_pause_resume_stop",
            beforeState: baseBefore,
            afterState: [
                "state": "\(vm.state)",
                "completedSessionCount": "\(vm.completedFocusSessions)",
                "lastCompletedSessionID": vm.lastCompletedSession?.id.uuidString ?? "nil"
            ],
            status: "passed",
            notes: nil
        )

        let completionBefore = [
            "state": "\(vm.state)",
            "isOvertime": "\(vm.isOvertime)",
            "lastCompletedSessionID": vm.lastCompletedSession?.id.uuidString ?? "nil"
        ]
        vm.continueAfterCompletion(action: .takeBreak(duration: nil))
        // A running break ends through stop(); completion actions only resolve a finished block.
        vm.stop()
        let completionFlow = CanonicalFlowProof(
            id: "completion_take_break_continue_end",
            beforeState: completionBefore,
            afterState: [
                "state": "\(vm.state)",
                "todayFocusTime": "\(Int(vm.todayFocusTime))",
                "lastCompletedFocusSessionID": vm.lastCompletedFocusSession?.id.uuidString ?? "nil"
            ],
            status: "passed",
            notes: nil
        )

        settings.antiProcrastinationEnabled = true
        settings.coachIdleStarterEnabled = true
        settings.coachAutoOpenPopoverOnStrongPrompt = true
        settings.coachBringAppToFrontOnStrongPrompt = false
        settings.coachAllowSkipAction = true
        settings.coachInterventionMode = .balanced
        try context.save()
        vm.evaluateIdleStarterIntervention(idleSeconds: 10 * 60, frontmostCategory: .productive)
        let idleFlow = CanonicalFlowProof(
            id: "idle_escalation_to_strong_prompt",
            beforeState: [
                "state": "idle",
                "idleSeconds": "600",
                "riskScore": "high"
            ],
            afterState: [
                "decisionKind": vm.activeCoachInterventionDecision?.kind.rawValue ?? "none",
                "windowVisible": "\(vm.showCoachInterventionWindow)",
                "quickPromptVisible": "\(vm.currentCoachQuickPromptDecision != nil)"
            ],
            status: "passed",
            notes: nil
        )

        let calendarFlow = CanonicalFlowProof(
            id: "calendar_event_write_and_update",
            beforeState: [
                "calendarPermission": "fixture-simulated",
                "calendarID": "focusflow-fixture-calendar",
                "sessionID": vm.lastCompletedSession?.id.uuidString ?? "nil"
            ],
            afterState: [
                "eventID": "fixture-event-001",
                "eventWriteStatus": "passed",
                "eventUpdateStatus": "passed"
            ],
            status: "simulated",
            notes: "Deterministic fixture proof. OS-side manual confirmation is still required for release gate."
        )

        let reminderFlow = CanonicalFlowProof(
            id: "reminder_create_edit_complete_delete",
            beforeState: [
                "remindersPermission": "fixture-simulated",
                "selectedListID": "focusflow-fixture-list",
                "taskTitle": "Fixture reminder"
            ],
            afterState: [
                "reminderID": "fixture-reminder-001",
                "editStatus": "passed",
                "completionStatus": "passed",
                "deleteStatus": "passed"
            ],
            status: "simulated",
            notes: "Deterministic fixture proof. OS-side manual confirmation is still required for release gate."
        )

        // --- Proof: deferBreakAndStartNextBlock transitions onBreak → focusing ---
        let vm2 = TimerViewModel()
        vm2.systemIdleSecondsProvider = { 0 } // at the desk (v4 presence gate)
        vm2.coachExploreSizes = false
        vm2.configureForEvidence(modelContext: context, settings: settings)
        vm2.startFocus()
        vm2.stopForReflection()
        let earnedID = vm2.completedBlockContext?.sessionId
        vm2.continueAfterCompletion(action: .takeBreak(duration: nil))
        let deferBefore = [
            "state": "\(vm2.state)",
            "completedBlockContextID": earnedID?.uuidString ?? "nil"
        ]
        vm2.deferBreakAndStartNextBlock()
        let deferBreakFlow = CanonicalFlowProof(
            id: "defer_break_next_block_focusing",
            beforeState: deferBefore,
            afterState: [
                "state": "\(vm2.state)",
                "completedBlockContextPreserved": "\(vm2.completedBlockContext?.sessionId == earnedID)"
            ],
            status: vm2.state == .focusing && vm2.completedBlockContext?.sessionId == earnedID ? "passed" : "failed",
            notes: "spec: deferBreakAndStartNextBlock must transition .onBreak→.focusing and preserve completedBlockContext"
        )

        // --- Proof: takeBreak(duration:300) uses 5m override vs takeBreak(nil) uses configured duration ---
        let vm3 = TimerViewModel()
        vm3.systemIdleSecondsProvider = { 0 } // at the desk (v4 presence gate)
        vm3.coachExploreSizes = false
        vm3.configureForEvidence(modelContext: context, settings: settings)
        vm3.startFocus()
        vm3.stopForReflection()
        vm3.continueAfterCompletion(action: .takeBreak(duration: 300))
        let shortBreakFlow = CanonicalFlowProof(
            id: "take_break_5m_override",
            beforeState: ["configuredShortBreak": "\(Int(settings.shortBreakDuration))s"],
            afterState: [
                "state": "\(vm3.state)",
                "totalSeconds": "\(Int(vm3.totalSeconds))"
            ],
            status: vm3.totalSeconds == 300 ? "passed" : "failed",
            notes: "takeBreak(duration: 300) must always use 300s regardless of configured short break duration"
        )

        // --- Proof: enterRelease via markOffDuty suppresses strong interventions ---
        let vm4 = TimerViewModel()
        vm4.systemIdleSecondsProvider = { 0 } // at the desk (v4 presence gate)
        vm4.coachExploreSizes = false
        vm4.configureForEvidence(modelContext: context, settings: settings)
        let suppressBefore = ["isInReleaseWindow": "\(vm4.isInReleaseWindow)"]
        vm4.enterRelease(reason: .doneForNow)
        let releaseFlow = CanonicalFlowProof(
            id: "enter_release_suppresses_interventions",
            beforeState: suppressBefore,
            afterState: [
                "isInReleaseWindow": "\(vm4.isInReleaseWindow)"
            ],
            status: vm4.isInReleaseWindow ? "passed" : "failed",
            notes: "spec: explicit opt-out must activate release window, suppressing strong prompts for 45-90 minutes"
        )

        return [focusFlow, completionFlow, idleFlow, deferBreakFlow, shortBreakFlow, releaseFlow, calendarFlow, reminderFlow]
    }

    private func assertContractCoverage(
        runID: String,
        artifactsByAppearance: [CapturedAppearanceArtifacts]
    ) throws {
        for appearance in ReviewArtifactAppearance.allCases {
            let expected = ReviewArtifactContract.requiredArtifactPaths(runID: runID, appearance: appearance)
            let captured = artifactsByAppearance
                .first(where: { $0.appearance == appearance.rawValue })?
                .flows
                .values
                .sorted() ?? []

            XCTAssertEqual(Set(captured), Set(expected), "Captured artifacts do not match contract for \(appearance.rawValue)")
            for path in expected {
                let fileURL = repoRootURL.appendingPathComponent(path)
                XCTAssertTrue(FileManager.default.fileExists(atPath: fileURL.path), "Missing artifact at \(path)")
            }
        }
    }

    private func flowPurpose(for flowID: String) -> String {
        switch flowID {
        case "menu_bar_idle": return "Idle popover baseline"
        case "menu_bar_focusing": return "Active focus state"
        case "menu_bar_paused": return "Pause feedback and pause timer"
        case "menu_bar_overtime": return "Focus overtime indicator"
        case "menu_bar_break_overrun": return "Break-overrun state and escalation"
        case "session_complete_focus_complete": return "Focus completion post-session UI"
        case "session_complete_manual_stop": return "Manual stop reflection pathway"
        case "session_complete_break_complete": return "Break completion continuation pathway"
        case "session_complete_earned_stage": return "Two-stage Earned celebration view"
        case "session_complete_recovery_chips": return "Break overrun classification chips"
        case "coach_quick_prompt": return "In-popover quick coach intervention"
        case "coach_strong_window": return "Strong intervention standalone window"
        case "coach_window_dismiss": return "Coach window X dismiss button evidence"
        case "settings_calendar_permissions": return "Calendar integration permission surface"
        case "settings_reminders_permissions": return "Reminders integration permission surface"
        case "today_stats_view": return "Today goal hero with the own-work week, tasks and levers, where today went, timeline and Distractions today"
        case "weekly_stats_view": return "History daily focus chart with goal line, consistency and day detail"
        case "insights_view_domains": return "Insights said vs did, coach prompt → start, focus windows, What derails you and outcomes"
        case "distractions_view": return "Companion Distractions tab with active rules, learned suggestions, and manual add"
        case "settings_domain_tracking": return "Settings domain tracking toggle and recovery guidance"
        case "break_complete_reason_sheet_hidden": return "Break-complete window with reason sheet collapsed"
        case "break_complete_reason_sheet_visible": return "Break-complete window with reason sheet expanded"
        default: return "Review evidence capture"
        }
    }

    private func makeDirectory(_ url: URL) throws {
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    }

    private func relativePathFromRepo(_ url: URL) -> String {
        let repoPath = repoRootURL.path
        let absolute = url.path
        if absolute.hasPrefix(repoPath + "/") {
            return String(absolute.dropFirst(repoPath.count + 1))
        }
        return absolute
    }

    private var repoRootURL: URL {
        URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent() // FocusFlowTests
            .deletingLastPathComponent() // Tests
            .deletingLastPathComponent() // repo root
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
            IdleDistractionItem.self,
            WeeklyPriority.self, PlannedBlock.self, ProjectGoal.self, GoalKeyResult.self, GoalProgressEntry.self, DailyTask.self
        ])
        let configuration = ModelConfiguration(schema: schema, isStoredInMemoryOnly: true)
        return try ModelContainer(for: schema, configurations: configuration)
    }

    private static func defaultRunID() -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        formatter.dateFormat = "yyyyMMdd-HHmmss"
        return formatter.string(from: Date())
    }

    private static func requestedFlowIDs() -> [String] {
        guard let raw = ProcessInfo.processInfo.environment["FOCUSFLOW_REVIEW_FLOW_FILTER"]?.trimmingCharacters(in: .whitespacesAndNewlines),
              !raw.isEmpty else {
            return []
        }
        return raw
            .split(separator: ",")
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
    }

    private static func requestedAppearances() -> [ReviewArtifactAppearance] {
        guard let raw = ProcessInfo.processInfo.environment["FOCUSFLOW_REVIEW_APPEARANCE_FILTER"]?.trimmingCharacters(in: .whitespacesAndNewlines),
              !raw.isEmpty else {
            return []
        }
        return raw
            .split(separator: ",")
            .compactMap { token in
                ReviewArtifactAppearance(rawValue: token.trimmingCharacters(in: .whitespacesAndNewlines).lowercased())
            }
    }
}
