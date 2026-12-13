import Foundation

/// The contract (coach soul audit, 9 Dec 2026, `docs/audits/2026-12-09-coach-soul-audit.md` §6).
///
/// Only manual evening plans are active. Old experiment fields remain decodable; the coach
/// no longer runs the friction policy, navigates tabs, or counts unanswered days as commitments.
enum CoachContract {
    // MARK: Model

    /// One block: a start (minute of the evening, 0..<1440; times before 05:00 are after midnight)
    /// and a length in minutes.
    struct Block: Codable, Equatable, Hashable, Sendable {
        var startMinute: Int
        var minutes: Int

        var label: String { CoachContract.clock(startMinute) }
    }

    /// Your standing terms (Settings → Coach → Contract). Prefilled from history.
    struct Terms: Codable, Equatable, Sendable {
        var blocks: [Block]
        /// Minutes before each block that are already protected.
        var leadMinutes: Int = CoachContract.defaultLeadMinutes
        /// What you open instead (the if-then plan's "then"). Opened by "Start".
        var replacementURL: String?
        /// "When I open X in protected time, I will open my problem list."
        var ifThen: String?
        /// Legacy setting, never permission to redirect.
        var redirect: Bool = false
        /// The project the contract counts (by name; the VM resolves it).
        var projectName: String?
        /// Show the voluntary plan in the popover. New settings previews start disabled.
        var enabled: Bool = true

        var plannedMinutes: Int { blocks.reduce(0) { $0 + $1.minutes } }

        /// "2 × 25 at 23:00 and 23:30" / "1 × 25 at 23:00".
        var summary: String { CoachContract.summary(blocks) }
    }

    enum Status: String, Codable, Sendable {
        /// You said yes on the card.
        case committed
        /// Historical data only. Unanswered offers are never commitments.
        case auto
        /// "Not tonight": no protected time; the coach guard still runs.
        case skipped
    }

    /// The randomised arm for a day (§6.9).
    enum Arm: String, Codable, Sendable {
        case friction
        case control
        case manual
    }

    /// One evening's contract.
    struct Day: Codable, Equatable, Sendable {
        var day: String
        var blocks: [Block]
        var leadMinutes: Int
        var status: Status
        var arm: Arm
        var committedAt: Date
        var projectName: String?

        var plannedMinutes: Int { blocks.reduce(0) { $0 + $1.minutes } }
    }

    /// What the ledger keeps for each evening.
    struct DayResult: Codable, Equatable, Sendable {
        var day: String
        var arm: Arm
        var status: Status
        var plannedMinutes: Int
        var plannedBlocks: Int
        var learningMinutes: Int = 0
        var blocksDone: Int = 0
        var protectedPullSeconds: Int = 0
        var silentDriftSeconds: Int = 0
        var gates: Int = 0
        var gateStarts: Int = 0
        var opensAnyway: Int = 0
        var redirects: Int = 0
        var pseudoChecks: Int = 0
        var sensingGapSeconds: Int = 0

        var met: Bool { plannedMinutes > 0 && learningMinutes >= plannedMinutes }
    }

    // MARK: Constants

    static let defaultLeadMinutes = 30
    /// The contract day starts at 05:00, so 00:30 belongs to the evening before.
    static let dayStartHour = 5
    static let pauseSeconds = 10
    static let opensPerEvening = 2
    static let openAnywayMinutes = 5
    /// After Esc on the pause, it comes back this soon if the pull is still in front.
    static let regateSeconds: TimeInterval = 45
    /// Evening friction outside protected time starts here while behind (§6.3).
    static let eveningHour = 19
    /// The commit card is offered from here (or at the first arrival after it).
    static let commitCardHour = 18
    static let commitCardGap: TimeInterval = 45 * 60
    /// Pseudo-work in protected time: this much of side-work tools outside a block brings the check.
    static let pseudoMinutes = 20
    static let pseudoGap: TimeInterval = 30 * 60
    /// A day's tab-reading gap that the menu bar names.
    static let sensingGapMinutes = 30
    /// Experiment (§6.9): 14 days, friction on 80 % of days.
    static let experimentDays = 14
    static let frictionShare = 80
    /// Pre-contract baseline: Learning hours in the three weeks before 9 Dec 2026.
    static let baselineHoursPerWeek: [Double] = [6.6, 2.3, 0.4]
    static let targetHoursPerWeek = 10.0

    // MARK: Days and windows

    /// "2026-12-09" for any moment from 05:00 that day to 04:59 the next.
    static func dayKey(_ now: Date, calendar: Calendar = .current) -> String {
        let shifted = now.addingTimeInterval(-Double(dayStartHour) * 3600)
        let parts = calendar.dateComponents([.year, .month, .day], from: shifted)
        return String(format: "%04d-%02d-%02d", parts.year ?? 0, parts.month ?? 0, parts.day ?? 0)
    }

    /// Midnight that starts the contract day `key`.
    static func midnight(of key: String, calendar: Calendar = .current) -> Date? {
        let parts = key.split(separator: "-").compactMap { Int($0) }
        guard parts.count == 3 else { return nil }
        return calendar.date(from: DateComponents(year: parts[0], month: parts[1], day: parts[2]))
    }

    /// When `block` starts on contract day `key` (a start before 05:00 is the next calendar day).
    static func start(of block: Block, on key: String, calendar: Calendar = .current) -> Date? {
        guard let midnight = midnight(of: key, calendar: calendar) else { return nil }
        var minute = block.startMinute
        if minute < dayStartHour * 60 { minute += 1440 }
        return calendar.date(byAdding: .minute, value: minute, to: midnight)
    }

    /// Protected intervals of a day: each block plus its lead, merged where they touch.
    static func protectedIntervals(_ day: Day, calendar: Calendar = .current) -> [DateInterval] {
        guard day.status != .skipped else { return [] }
        var raw: [DateInterval] = []
        for block in day.blocks {
            guard let start = start(of: block, on: day.day, calendar: calendar) else { continue }
            let from = start.addingTimeInterval(-Double(day.leadMinutes) * 60)
            raw.append(DateInterval(start: from, end: start.addingTimeInterval(Double(block.minutes) * 60)))
        }
        raw.sort { $0.start < $1.start }
        var merged: [DateInterval] = []
        for interval in raw {
            // A 5-minute break between blocks stays protected.
            if let last = merged.last, interval.start.timeIntervalSince(last.end) <= 10 * 60 {
                merged[merged.count - 1] = DateInterval(start: last.start, end: max(last.end, interval.end))
            } else {
                merged.append(interval)
            }
        }
        return merged
    }

    /// The protected interval holding `now`, if any.
    static func protectedInterval(_ day: Day?, now: Date, calendar: Calendar = .current) -> DateInterval? {
        guard let day else { return nil }
        return protectedIntervals(day, calendar: calendar).first { $0.start <= now && now < $0.end }
    }

    /// The first moment of protected time that day.
    static func firstProtected(_ day: Day, calendar: Calendar = .current) -> Date? {
        protectedIntervals(day, calendar: calendar).first?.start
    }

    // MARK: Experiment arm

    /// Deterministic per day (a stable hash, not `hashValue`), so a restart can't change tonight.
    /// Inside the experiment 80 % of days get friction; after it, every day does.
    static func arm(for key: String, experimentStart: String?) -> Arm {
        guard let experimentStart, let index = dayIndex(key, from: experimentStart),
              (0..<experimentDays).contains(index) else { return .friction }
        // Day 1 always gets friction: the first evening must show the lever working.
        if index == 0 { return .friction }
        return stableHash(key) % 100 < UInt64(frictionShare) ? .friction : .control
    }

    /// Days from `start` to `key` (0 = the same day). Nil when either can't be read.
    static func dayIndex(_ key: String, from start: String, calendar: Calendar = .current) -> Int? {
        guard let a = midnight(of: start, calendar: calendar), let b = midnight(of: key, calendar: calendar) else { return nil }
        return calendar.dateComponents([.day], from: a, to: b).day
    }

    static func stableHash(_ text: String) -> UInt64 {
        // FNV-1a, 64-bit.
        var hash: UInt64 = 0xcbf29ce484222325
        for byte in text.utf8 {
            hash ^= UInt64(byte)
            hash = hash &* 0x100000001b3
        }
        return hash
    }

    // MARK: Defaults from history

    /// What the history says the contract should be (§6.6: protected times from observed
    /// starts, block size from what you finish).
    struct Defaults: Equatable, Sendable {
        var blocks: [Block]
        var replacementURL: String?
        var evidence: String
    }

    /// - Parameters:
    ///   - starts: start times of the contract project's blocks (any length, last ~6 weeks).
    ///   - finishedMinutes: lengths of the blocks you completed (rounded minutes).
    ///   - inBlockDomains: seconds per `domain:` key inside the project's blocks.
    static func derive(
        starts: [Date],
        finishedMinutes: [Int],
        inBlockDomains: [String: Int],
        calendar: Calendar = .current
    ) -> Defaults {
        // Evening starts only (19:00–02:59): that is where the learning happens and the drift too.
        let evening = starts.compactMap { date -> Int? in
            let parts = calendar.dateComponents([.hour, .minute], from: date)
            guard let hour = parts.hour, let minute = parts.minute else { return nil }
            guard hour >= eveningHour || hour < 3 else { return nil }
            return (hour < dayStartHour ? hour + 24 : hour) * 60 + minute
        }.sorted()

        // Size: the most common length you finish, among the ones the app offers.
        let sizes = [25, 50, 15]
        var counts: [Int: Int] = [:]
        for minutes in finishedMinutes {
            guard let size = sizes.min(by: { abs($0 - minutes) < abs($1 - minutes) }), abs(size - minutes) <= 5 else { continue }
            counts[size, default: 0] += 1
        }
        let size = counts.max { $0.value == $1.value ? $0.key > $1.key : $0.value < $1.value }?.key ?? 25

        // Start: the lower quartile of evening starts, rounded down to 15 minutes, so protection
        // begins before the usual slide. Without 4 evening starts: 22:00.
        var first = 22 * 60
        if evening.count >= 4 {
            let quartile = evening[evening.count / 4]
            first = (quartile / 15) * 15
        }
        first = min(max(first, 20 * 60), 24 * 60 + 60) // 20:00 … 01:00
        let gap = size + 5
        let blocks = [Block(startMinute: first % 1440, minutes: size), Block(startMinute: (first + gap) % 1440, minutes: size)]

        // Replacement: the site you use most inside the project's blocks.
        let site = inBlockDomains
            .filter { $0.key.hasPrefix("domain:") && $0.value >= 30 * 60 }
            .max { $0.value < $1.value }
            .map { "https://" + String($0.key.dropFirst("domain:".count)) }

        let evidence: String
        if evening.count >= 4 {
            evidence = "\(evening.count) evening starts, a quarter of them by \(clock(first % 1440)); \(counts[size] ?? 0) finished \(size)-min blocks."
        } else {
            evidence = "Not enough evening starts yet; 22:00 until there are."
        }
        return Defaults(blocks: blocks, replacementURL: site, evidence: evidence)
    }

    /// Sleep, learned from your last activity (§6.8): the 75th percentile of the last active
    /// minute of recent nights, plus 30 minutes, kept between 23:30 and 03:30. Minutes are
    /// "evening minutes" (01:00 = 1500). Nil with fewer than 5 nights.
    static func learnedSleepMinute(lastActive: [Int]) -> Int? {
        let nights = lastActive.filter { $0 >= 18 * 60 && $0 < 30 * 60 }.sorted()
        guard nights.count >= 5 else { return nil }
        let p75 = nights[min(nights.count - 1, (nights.count * 3) / 4)]
        return min(max(p75 + 30, 23 * 60 + 30), 27 * 60 + 30)
    }

    /// Is `now` inside learned sleep (from `sleepMinute` to `wakeMinute`, minutes of the day)?
    static func isAsleep(_ now: Date, sleepMinute: Int, wakeMinute: Int, calendar: Calendar = .current) -> Bool {
        let parts = calendar.dateComponents([.hour, .minute], from: now)
        let minute = (parts.hour ?? 0) * 60 + (parts.minute ?? 0)
        let sleep = sleepMinute % 1440
        if sleep == wakeMinute { return false }
        if sleep < wakeMinute { return minute >= sleep && minute < wakeMinute }
        return minute >= sleep || minute < wakeMinute
    }

    #if DEBUG
    // Historical experiment simulation only. Never linked to the coach or shipped.

    struct FrictionInput {
        var now: Date
        var day: Day?
        var protected: DateInterval?
        /// After 19:00 with the day's goal unmet.
        var eveningBehind: Bool
        var sessionActive: Bool
        var screenShare: Bool
        var asleep: Bool
        var userIdleSeconds: TimeInterval
        var gateShowing: Bool
        /// The frontmost thing now (the guard's last sample, if fresh).
        var current: CoachGuard.Sample?
        var currentIsBrowser: Bool
        /// "Open anyway" grants, per key.
        var allowances: [String: Date]
        var opensUsed: Int
        var lastGateAt: [String: Date]
        var redirectReady: Bool
    }

    enum FrictionDecision: Equatable {
        case none
        /// A pull in front during friction time that nothing met (counted as silent drift).
        case silent(key: String)
        /// Allowed: an "Open anyway" grant is running.
        case allowed(key: String)
        case gate(key: String, name: String, opensLeft: Int)
        case redirect(key: String, name: String)
    }

    static func decideFriction(_ input: FrictionInput) -> FrictionDecision {
        guard let day = input.day, day.status == .committed, day.arm != .manual,
              !input.sessionActive, let current = input.current, current.kind == .derailer else { return .none }
        guard input.userIdleSeconds < 120, !input.asleep else { return .none }
        let friction = input.protected != nil || input.eveningBehind
        guard friction else { return .none }
        let key = current.key
        if let until = input.allowances[key], until > input.now { return .allowed(key: key) }
        // Control evenings, a skipped contract outside its evening rule, a share: met by nothing.
        if day.arm == .control || input.screenShare { return .silent(key: key) }
        if input.gateShowing { return .none }
        if input.redirectReady, input.currentIsBrowser, AppRoleBook.isHost(key) {
            return .redirect(key: key, name: current.name)
        }
        if let last = input.lastGateAt[key], input.now.timeIntervalSince(last) < regateSeconds { return .none }
        return .gate(key: key, name: current.name, opensLeft: max(0, opensPerEvening - input.opensUsed))
    }

    // MARK: Pseudo-work in protected time

    /// Side-work tool minutes outside a block in the last 25 minutes, when they reach 20.
    static func pseudoWork(log: CoachGuard.Log, now: Date) -> (key: String, name: String, minutes: Int)? {
        let since = now.addingTimeInterval(-25 * 60)
        let side = log.samples.filter { $0.at >= since && $0.kind == .work && SideWorkTools.isSide(key: $0.key, label: $0.name) }
        let seconds = side.reduce(0) { $0 + $1.seconds }
        guard seconds >= pseudoMinutes * 60 else { return nil }
        var byKey: [String: (name: String, seconds: Int)] = [:]
        for sample in side { byKey[sample.key, default: (sample.name, 0)].seconds += sample.seconds }
        guard let top = byKey.max(by: { $0.value.seconds < $1.value.seconds }) else { return nil }
        return (top.key, top.value.name, seconds / 60)
    }

    #endif

    // MARK: Words

    static func clock(_ minute: Int) -> String {
        let m = ((minute % 1440) + 1440) % 1440
        return String(format: "%02d:%02d", m / 60, m % 60)
    }

    static func summary(_ blocks: [Block]) -> String {
        guard let first = blocks.first else { return "No blocks" }
        let sameSize = blocks.allSatisfy { $0.minutes == first.minutes }
        let times = blocks.map(\.label)
        let timeText = times.count <= 1 ? (times.first ?? "") : times.dropLast().joined(separator: ", ") + " and " + (times.last ?? "")
        if sameSize { return "\(blocks.count) × \(first.minutes) at \(timeText)" }
        return blocks.map { "\($0.minutes) at \($0.label)" }.joined(separator: ", ")
    }

    /// The pause's one line: "Learning 0 of 50 · 23:14".
    static func scoreLine(project: String, doneMinutes: Int, plannedMinutes: Int, now: Date, calendar: Calendar = .current) -> String {
        let parts = calendar.dateComponents([.hour, .minute], from: now)
        let time = String(format: "%02d:%02d", parts.hour ?? 0, parts.minute ?? 0)
        return "\(project) \(doneMinutes) of \(plannedMinutes) · \(time)"
    }

    /// The pause's second line.
    static func gateDetail(name: String, protected: DateInterval?, ifThen: String?, calendar: Calendar = .current) -> String {
        var parts: [String] = []
        if let protected {
            let end = calendar.dateComponents([.hour, .minute], from: protected.end)
            parts.append("\(name) in protected time (until \(String(format: "%02d:%02d", end.hour ?? 0, end.minute ?? 0)))")
        } else {
            parts.append("\(name), and tonight's goal isn't met")
        }
        if let ifThen, !ifThen.trimmingCharacters(in: .whitespaces).isEmpty { parts.append("Your plan: \(ifThen)") }
        return parts.joined(separator: ". ")
    }

    /// The menu bar line for a tab-reading gap: "Can't read Cra · fix".
    static func sensingText(browser: String) -> String { "Can't read \(browser) · fix" }

    /// Weekly progress for the popover card and the 15-day review.
    struct Progress: Equatable, Sendable {
        var dayIndex: Int?
        var daysMet: Int
        var daysJudged: Int
        var learningHoursLast7: Double
        var silentDriftMinutesLast7: Int
        var frictionLearningAvg: Double?
        var controlLearningAvg: Double?
    }

    static func progress(results: [DayResult], today: String, experimentStart: String?) -> Progress {
        let judged = results.filter { $0.day < today && $0.status == .committed }
        let last7 = results.filter { result in
            guard result.status == .committed, let index = dayIndex(result.day, from: today) else { return false }
            return index > -7 && index <= 0
        }
        func avg(_ arm: Arm) -> Double? {
            let days = judged.filter { $0.arm == arm }
            guard !days.isEmpty else { return nil }
            return Double(days.reduce(0) { $0 + $1.learningMinutes }) / Double(days.count)
        }
        return Progress(
            dayIndex: experimentStart.flatMap { dayIndex(today, from: $0) },
            daysMet: judged.filter(\.met).count,
            daysJudged: judged.count,
            learningHoursLast7: Double(last7.reduce(0) { $0 + $1.learningMinutes }) / 60,
            silentDriftMinutesLast7: last7.reduce(0) { $0 + $1.silentDriftSeconds } / 60,
            frictionLearningAvg: avg(.friction),
            controlLearningAvg: avg(.control)
        )
    }
}

/// The idle popover's contract card.
struct ContractCardState: Equatable, Sendable {
    /// "Tonight · Learning 0 of 50 min".
    var title: String
    /// "2 × 25 at 23:00 and 23:30 · protected from 22:30" / "Protected until 00:00 …".
    var detail: String
    /// "Day 1 of 14 · met 0 of 0 · 7 days: 0.4 h (goal 10)".
    var progress: String
    var needsCommit: Bool
    var isProtectedNow: Bool
    var isControl: Bool
}

/// Where the contract keeps its terms, days and ledger (preferences: small, and readable with
/// `defaults read` for the 15-day review). The ledger is also mirrored to
/// `contract-ledger.json` in Application Support.
struct CoachContractStore {
    let defaults: UserDefaults

    private static let termsKey = "focusflow.contract.terms"
    private static let daysKey = "focusflow.contract.days"
    private static let ledgerKey = "focusflow.contract.ledger"
    private static let experimentKey = "focusflow.contract.experimentStart"
    private static let opensKey = "focusflow.contract.opens"

    var terms: CoachContract.Terms? {
        get { decode(CoachContract.Terms.self, Self.termsKey) }
        nonmutating set { encode(newValue, Self.termsKey) }
    }

    var days: [String: CoachContract.Day] {
        get { decode([String: CoachContract.Day].self, Self.daysKey) ?? [:] }
        nonmutating set { encode(newValue, Self.daysKey) }
    }

    func day(_ key: String) -> CoachContract.Day? { days[key] }

    func save(_ day: CoachContract.Day) {
        var all = days
        all[day.day] = day
        // Keep 120 days.
        if all.count > 120 { for key in all.keys.sorted().prefix(all.count - 120) { all[key] = nil } }
        days = all
    }

    var ledger: [String: CoachContract.DayResult] {
        get { decode([String: CoachContract.DayResult].self, Self.ledgerKey) ?? [:] }
        nonmutating set { encode(newValue, Self.ledgerKey) }
    }

    func saveResult(_ result: CoachContract.DayResult) {
        var all = ledger
        all[result.day] = result
        ledger = all
    }

    var experimentStart: String? {
        get { defaults.string(forKey: Self.experimentKey) }
        nonmutating set { defaults.set(newValue, forKey: Self.experimentKey) }
    }

    /// "Open anyway" uses per contract day.
    func opensUsed(_ key: String) -> Int {
        (defaults.dictionary(forKey: Self.opensKey) as? [String: Int])?[key] ?? 0
    }

    func noteOpen(_ key: String) {
        var all = (defaults.dictionary(forKey: Self.opensKey) as? [String: Int]) ?? [:]
        all[key, default: 0] += 1
        if all.count > 30 { for old in all.keys.sorted().prefix(all.count - 30) { all[old] = nil } }
        defaults.set(all, forKey: Self.opensKey)
    }

    private func decode<T: Decodable>(_ type: T.Type, _ key: String) -> T? {
        guard let data = defaults.data(forKey: key) else { return nil }
        return try? JSONDecoder().decode(type, from: data)
    }

    private func encode<T: Encodable>(_ value: T?, _ key: String) {
        guard let value else {
            defaults.removeObject(forKey: key)
            return
        }
        if let data = try? JSONEncoder().encode(value) { defaults.set(data, forKey: key) }
    }
}
