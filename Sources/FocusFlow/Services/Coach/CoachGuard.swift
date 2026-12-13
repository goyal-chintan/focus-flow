import Foundation

/// Coach guard (9 Dec 2026): the part of the coach that is never silent while you drift.
///
/// Why it exists: on 9 Dec the user spent the evening on X in Cra and the coach said nothing.
/// The rescue loop only works inside declared own-work windows (none from 19:00 to 24:00), its
/// prompts share a cap of 3 a day minus a slot held for every window still to come (65 "daily
/// limit" holds in a week), a bandit may pick "menu bar only", and Cra was not known as a
/// browser. The guard sits beside that loop with its own rules:
///
/// 1. **Interrupt**: 8+ min on a derailer in the last 15 → a panel at any waking hour, again
///    every 10 min while it goes on. Ignoring it never escalates to a full-screen interruption.
/// 2. **Ask**: 12+ min in the last 20 on something it can't classify (an unknown app, a site
///    with no rule, a browser whose tab it can't read) → "Where's this time going?"
/// 3. **Hourly**: the goal isn't met, no block for an hour, you were at the desk, and the hour
///    wasn't calls or office work → "Last hour: Cra 25m · Slack 17m. Start?"
///
/// Only screen sharing, quiet hours, a running block, an empty desk or a panel already up hold
/// it. Windows, the daily cap, the calendar and the bandit don't. Pure: the VM feeds it.
enum CoachGuard {
    enum Kind: String, Codable, Sendable, Equatable {
        /// A pull or a known derailer (X, YouTube…).
        case derailer
        /// Can't tell: unknown app, a site with no rule, or a browser tab it can't read.
        case unclear
        /// Work tools and anything else it knows is not a pull.
        case work
        /// On a call (camera, or mic with a call app).
        case call
        /// No input for 5+ min.
        case away
    }

    struct Sample: Codable, Sendable, Equatable {
        var at: Date
        var seconds: Int
        var kind: Kind
        /// Rule key: a host ("x.com") or a bundle id.
        var key: String
        /// What the user would call it: "X", "Cra", "Slack".
        var name: String
        /// The key is a browser whose tab couldn't be read.
        var isUnreadBrowser: Bool = false
    }

    /// The last 90 minutes of ticks.
    struct Log: Sendable, Equatable {
        static let retention: TimeInterval = 90 * 60
        private(set) var samples: [Sample] = []

        mutating func record(_ sample: Sample) {
            guard sample.seconds > 0 else { return }
            let seconds = min(sample.seconds, 120)
            samples.append(Sample(at: sample.at, seconds: seconds, kind: sample.kind, key: sample.key, name: sample.name, isUnreadBrowser: sample.isUnreadBrowser))
            let floor = sample.at.addingTimeInterval(-Self.retention)
            if let first = samples.first, first.at < floor { samples.removeAll { $0.at < floor } }
        }

        mutating func reset() { samples.removeAll() }

        /// The user just told us what `key` is: the last 90 minutes count that way.
        mutating func relabel(key: String, as kind: Kind) {
            for index in samples.indices where samples[index].key == key && samples[index].kind != .away {
                samples[index].kind = kind
                samples[index].isUnreadBrowser = false
            }
        }

        func seconds(since: Date, until now: Date, where match: (Sample) -> Bool = { _ in true }) -> Int {
            samples.filter { $0.at > since && $0.at <= now && match($0) }.reduce(0) { $0 + $1.seconds }
        }

        /// Minutes per name, largest first.
        func breakdown(since: Date, until now: Date, kinds: Set<Kind>) -> [(name: String, minutes: Int)] {
            var byName: [String: (name: String, seconds: Int)] = [:]
            for sample in samples where sample.at > since && sample.at <= now && kinds.contains(sample.kind) {
                let label = sample.kind == .call ? "Calls" : sample.name
                byName[label.lowercased(), default: (label, 0)].seconds += sample.seconds
            }
            return byName.values
                .map { (name: $0.name, minutes: $0.seconds / 60) }
                .filter { $0.minutes >= 1 }
                .sorted { $0.minutes > $1.minutes }
        }

        /// The biggest key of `kind` since `since`, with its seconds.
        func top(_ kind: Kind, since: Date, until now: Date) -> (key: String, name: String, seconds: Int, isUnreadBrowser: Bool)? {
            var byKey: [String: (name: String, seconds: Int, unread: Bool)] = [:]
            for sample in samples where sample.at > since && sample.at <= now && sample.kind == kind {
                byKey[sample.key, default: (sample.name, 0, sample.isUnreadBrowser)].seconds += sample.seconds
            }
            return byKey.max { $0.value.seconds < $1.value.seconds }
                .map { (key: $0.key, name: $0.value.name, seconds: $0.value.seconds, isUnreadBrowser: $0.value.unread) }
        }
    }

    // MARK: Policy

    static let interruptLookback: TimeInterval = 15 * 60
    static let interruptMinutes = 8
    static let reInterruptGap: TimeInterval = 10 * 60
    static let askLookback: TimeInterval = 20 * 60
    static let askMinutes = 12
    static let askGap: TimeInterval = 20 * 60
    static let hourlyGap: TimeInterval = 60 * 60
    static let hourlyPresentMinutes = 20
    static let hourlyWorkMinutes = 30
    static let maxIdleSeconds: TimeInterval = 120

    struct Input: Sendable {
        var now: Date
        var sessionActive: Bool
        var panelShowing: Bool
        var quietHours: Bool
        var screenShare: Bool
        var userIdleSeconds: TimeInterval
        /// An explicit snooze or Done holds every kind of prompt until it expires.
        var quietUntil: Date?
        var log: Log
        var goalMet: Bool
        /// The latest block start or end, whichever is later.
        var lastBlockActivity: Date?
        var lastInterruptAt: Date?
        var lastAskAt: Date?
        var lastHourlyAt: Date?
        /// Keys answered or snoozed (asks skip them).
        var settledKeys: Set<String>
        /// Workday 09:00–19:00: an hour of office tools is the day job, not waste.
        var officeHours: Bool
    }

    enum Decision: Equatable, Sendable {
        case none
        case interrupt(name: String, key: String, minutes: Int)
        case ask(key: String, name: String, minutes: Int, unreadBrowser: Bool)
        case hourly(breakdown: [Line], minutesSinceBlock: Int?)
    }

    struct Line: Equatable, Sendable {
        var name: String
        var minutes: Int
    }

    static func decide(_ input: Input) -> Decision {
        let now = input.now
        guard !input.sessionActive, !input.panelShowing, !input.quietHours, !input.screenShare,
              input.userIdleSeconds <= maxIdleSeconds else { return .none }
        if let until = input.quietUntil, now < until { return .none }

        // 1. Interrupt a derailer, whatever the hour or window.
        let derailerSeconds = input.log.seconds(since: now.addingTimeInterval(-interruptLookback), until: now) { $0.kind == .derailer }
        if derailerSeconds >= interruptMinutes * 60,
           input.lastInterruptAt.map({ now.timeIntervalSince($0) >= reInterruptGap }) ?? true,
           let top = input.log.top(.derailer, since: now.addingTimeInterval(-interruptLookback), until: now) {
            let hourMinutes = input.log.seconds(since: now.addingTimeInterval(-hourlyGap), until: now) { $0.kind == .derailer && $0.key == top.key } / 60
            return .interrupt(name: top.name, key: top.key, minutes: max(hourMinutes, derailerSeconds / 60))
        }

        // 2. Ask about time it can't classify.
        let askSince = now.addingTimeInterval(-askLookback)
        if input.lastAskAt.map({ now.timeIntervalSince($0) >= askGap }) ?? true {
            var unclear = input.log
            unclear = Log(filtering: unclear) { !input.settledKeys.contains($0.key) }
            if let top = unclear.top(.unclear, since: askSince, until: now), top.seconds >= askMinutes * 60 {
                return .ask(key: top.key, name: top.name, minutes: top.seconds / 60, unreadBrowser: top.isUnreadBrowser)
            }
        }

        // 3. Hourly: the goal isn't met and an hour went by without a block.
        guard !input.goalMet else { return .none }
        let hourAgo = now.addingTimeInterval(-hourlyGap)
        let anchors = [input.lastHourlyAt, input.lastBlockActivity, input.lastInterruptAt].compactMap { $0 }
        if let latest = anchors.max(), now.timeIntervalSince(latest) < hourlyGap { return .none }
        let present = input.log.seconds(since: hourAgo, until: now) { $0.kind != .away } / 60
        guard present >= hourlyPresentMinutes else { return .none }
        let calls = input.log.seconds(since: hourAgo, until: now) { $0.kind == .call } / 60
        guard calls < hourlyWorkMinutes else { return .none }
        if input.officeHours {
            let work = input.log.seconds(since: hourAgo, until: now) { $0.kind == .work || $0.kind == .call } / 60
            guard work < hourlyWorkMinutes else { return .none }
        }
        let lines = input.log.breakdown(since: hourAgo, until: now, kinds: [.derailer, .unclear, .work, .call])
            .prefix(3).map { Line(name: $0.name, minutes: $0.minutes) }
        let sinceBlock = input.lastBlockActivity.map { Int(now.timeIntervalSince($0) / 60) }
        return .hourly(breakdown: Array(lines), minutesSinceBlock: sinceBlock)
    }

    // MARK: Copy

    /// "Cra 25m · Slack 17m · Calls 10m".
    static func breakdownText(_ lines: [Line]) -> String {
        lines.map { "\($0.name) \($0.minutes)m" }.joined(separator: " · ")
    }

    /// "Today: 25 of 180 min · 1 block done." The metric the user asked to be judged by.
    static func scoreLine(doneMinutes: Int, goalMinutes: Int, blocksDone: Int) -> String {
        let blocks = blocksDone == 1 ? "1 block done" : "\(blocksDone) blocks done"
        guard goalMinutes > 0 else { return "Today: \(doneMinutes) min · \(blocks)." }
        let left = max(0, goalMinutes - doneMinutes)
        return "Today: \(doneMinutes) of \(goalMinutes) min · \(blocks) · \(left) min to go."
    }

    static func interruptHook(name: String, minutes: Int, priority: String?) -> String {
        if let priority, !priority.isEmpty {
            return "\(name), \(minutes) min. \(CoachMessageComposer.shortName(priority)) is waiting."
        }
        return "\(name), \(minutes) min. Is this what you sat down for?"
    }

    static func hourlyHook(minutesSinceBlock: Int?) -> String {
        guard let minutes = minutesSinceBlock, minutes < 24 * 60 else { return "Hourly check: no block yet today." }
        if minutes >= 120 { return "Hourly check: \(minutes / 60) h since your last block." }
        return "Hourly check: \(minutes) min since your last block."
    }

    static func askHook(name: String, minutes: Int, unreadBrowser: Bool) -> String {
        unreadBrowser
            ? "\(name) for \(minutes) min, and I can't see the site. Where's this time going?"
            : "\(name) for \(minutes) min. Where's this time going?"
    }

    static func askDetail(name: String, unreadBrowser: Bool) -> String {
        unreadBrowser
            ? "Allow FocusFlow to control \(name) (System Settings ▸ Privacy & Security ▸ Automation) and I'll see the site myself."
            : "I can't tell if \(name) is work or a pull. Your answer sticks."
    }

    enum AskAnswer: String, CaseIterable, Sendable {
        case distraction
        case work
        case ownWork = "own"
        case notSure = "later"

        var title: String {
            switch self {
            case .distraction: "Distraction"
            case .work: "Day-job work"
            case .ownWork: "My own work"
            case .notSure: "Ask me later"
            }
        }
    }

    enum HourlyAnswer: String, CaseIterable, Sendable {
        case office
        case family
        case wasted

        var title: String {
            switch self {
            case .office: "Day-job work"
            case .family: "Family / rest"
            case .wasted: "Honestly, wasted"
            }
        }
    }
}

extension CoachGuard.Log {
    init(filtering log: CoachGuard.Log, _ keep: (CoachGuard.Sample) -> Bool) {
        self.init()
        samples = log.samples.filter(keep)
    }
}

// MARK: - Push message (menu bar + popover, 9 Dec 2026)

/// What the menu bar and the idle popover say while you're behind and not in a block. Before
/// this the menu bar showed only the icon and "5m", and the popover only the ring: nothing
/// pushed. Rebuilt on the coach's 15-second tick, never while drawing.
struct CoachPush: Equatable, Sendable {
    /// Short, for the menu bar: "X 12m · 175m to go", "175m to go · start 5?", a short line.
    var menuText: String
    /// Orange: drifting right now, or at risk of missing the goal.
    var isUrgent: Bool
    /// Popover headline: "X for 12 min. Learning is waiting." / "5 of 180 min today. 175 to go."
    var headline: String
    /// A thought-provoking line, full length.
    var line: String
    /// "Last hour: Cra 25m · Slack 17m", when the hour went somewhere.
    var leak: String?
    /// The sensing check: the card offers "Fix" (Automation settings) and "Hide today".
    var fixesSensing: Bool = false
}

extension CoachGuard {
    /// Short lines that fit a menu bar (≤ 32 characters), Challenger voice.
    static let shortPushLines = [
        "What are you avoiding?",
        "Start 5 min. Just 5.",
        "Never miss twice.",
        "Is this the 1% today?",
        "Future you is watching.",
        "Small start > perfect plan.",
        "Discipline equals freedom.",
        "Do the hard thing first.",
        "Scrolling won't get you hired.",
        "One block. Right now.",
    ]

    /// The push for this moment, or nil (goal met, in a block, quiet hours).
    /// - Parameters:
    ///   - slot: changes every 10 minutes; picks what the menu bar rotates to.
    static func push(
        now: Date,
        sessionActive: Bool,
        quietHours: Bool,
        doneMinutes: Int,
        goalMinutes: Int,
        goalName: String?,
        atRisk: Bool,
        log: Log,
        ownShortLines: [String],
        longLine: String,
        slot: Int
    ) -> CoachPush? {
        guard !sessionActive, !quietHours, goalMinutes > 0, doneMinutes < goalMinutes else { return nil }
        let left = goalMinutes - doneMinutes
        let drift = log.top(.derailer, since: now.addingTimeInterval(-interruptLookback), until: now)
            .flatMap { $0.seconds >= 3 * 60 ? $0 : nil }
        let leakLines = log.breakdown(since: now.addingTimeInterval(-hourlyGap), until: now, kinds: [.derailer, .unclear])
            .filter { $0.minutes >= 10 }
            .prefix(2)
            .map { Line(name: $0.name, minutes: $0.minutes) }
        let leak = leakLines.isEmpty ? nil : "Last hour: \(breakdownText(Array(leakLines)))"
        let goal = goalName.map { CoachMessageComposer.shortName($0) }

        if let drift {
            let minutes = drift.seconds / 60
            return CoachPush(
                menuText: "\(drift.name) \(minutes)m · \(left)m to go",
                isUrgent: true,
                headline: goal.map { "\(drift.name) for \(minutes) min. \($0) is waiting." } ?? "\(drift.name) for \(minutes) min. Is this what you sat down for?",
                line: longLine,
                leak: leak
            )
        }
        let shorts = shortPushLines + ownShortLines.filter { $0.count <= 32 }
        let menu: String
        switch abs(slot) % 3 {
        case 0: menu = "\(left)m to go · start 5?"
        case 1: menu = shorts[abs(slot / 3) % shorts.count]
        default: menu = leakLines.first.map { "Last hour: \($0.name) \($0.minutes)m" } ?? "\(left)m to go · start 5?"
        }
        return CoachPush(
            menuText: menu,
            isUrgent: atRisk || !leakLines.isEmpty,
            headline: "\(doneMinutes) of \(goalMinutes) min today. \(left) to go.",
            line: longLine,
            leak: leak
        )
    }
}
