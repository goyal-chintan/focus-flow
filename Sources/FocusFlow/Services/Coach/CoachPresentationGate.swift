import Foundation

/// P1 (13 Dec 2026): one decision at the moment of presentation.
///
/// Every coach panel passes through `decide` right before it is drawn, whichever producer raised
/// it (guard, rescue loop, idle starter, pseudo-work check, planned cue, invites, questions). The
/// producers keep their own timing; this gate only answers "may this go on screen now, and does it
/// beat what is already there?". It never starts a timer, queues work or picks a new prompt.
///
/// Pure policy: the view model builds one immutable `Snapshot` and owns every side effect.
/// Handoff: `focusflow-handoff.md` §P1, order table rows 1–7.
enum CoachPresentationGate {
    /// Priority lane of a candidate. Lower `rank` wins.
    enum Lane: Int, Sendable, Equatable, CaseIterable {
        /// The user's own block or break: landing cue, return from break, momentum, keep going,
        /// and confirmations of something the user just did. Row 2: preserved.
        case timerOwned = 0
        /// The in-session drift check of a block the user started.
        case sessionNudge = 1
        /// A reminder the user explicitly scheduled (planned start). Row 4.
        case scheduled = 4
        /// Clear sustained distraction: one compact return suggestion. Row 5.
        case returnSuggestion = 5
        /// Intent unclear: one classification question or check-in. Row 6.
        case question = 6
        /// Planning invites (daily plan card, plan tomorrow, weekly priorities). Row 7 territory:
        /// lowest priority, never stacked on anything else.
        case invite = 7

        /// A close, decline or ignored timeout here starts the passive period. Planning invites
        /// keep their own re-ask spacing; the user's timer and schedule are never affected.
        var pausesAfterDismissal: Bool { self == .returnSuggestion || self == .question }
    }

    /// Guard panel ids carry the context they are about: `guard.interrupt.<key>`, `guard.ask.<key>`.
    static let guardInterruptPrefix = "guard.interrupt."
    static let guardAskPrefix = "guard.ask."
    static let guardHourlyID = "guard.hourly"

    struct Candidate: Sendable, Equatable {
        var lane: Lane
        /// The foreground context the verdict was about (guard key such as `x.com`). Nil when the
        /// candidate is not about a specific context.
        var contextKey: String?
        /// The user asked for this surface (clicked a notification, picked a smaller size, a debug
        /// hook). Only privacy applies.
        var userRequested: Bool = false
    }

    struct Snapshot: Sendable, Equatable {
        var now: Date
        /// Screen shared or "Private now". Re-read live just before display.
        var isPrivate: Bool
        /// The on-screen prompt switch.
        var onScreenPromptsEnabled: Bool
        /// Done / Really done / explicit release, until the next coaching boundary.
        var offDuty: Bool
        /// A user-chosen snooze ("Not now", "Planned, leave me").
        var snoozed: Bool
        /// The configured quiet interval. A floor: learned timing never overrides it.
        var quietHours: Bool
        /// Focusing, on a break, in overtime or finishing.
        var sessionActive: Bool
        var userAway: Bool
        var inCall: Bool
        /// Lane of the panel on screen now, if any.
        var visibleLane: Lane?
        /// A pause screen, completion window or other non-panel surface owns the screen.
        var otherSurfaceShowing: Bool
        /// When the user last closed, declined or ignored an unsolicited panel.
        var lastDismissalAt: Date?
        /// The latest observed foreground context and when it was observed.
        var currentContextKey: String?
        var currentContextAt: Date?
    }

    enum Reason: String, Sendable, Equatable {
        case privacy
        case promptsOff
        case offDuty
        case snoozed
        case quietHours
        case sessionActive
        case away
        case onCall
        case occupied
        case otherSurface
        case justDismissed
        case staleContext

        var journalLabel: String {
            switch self {
            case .privacy: "screen shared or private"
            case .promptsOff: "on-screen prompts are off"
            case .offDuty: "done for today"
            case .snoozed: "you chose not now"
            case .quietHours: "quiet hours"
            case .sessionActive: "a block or break is running"
            case .away: "away from the desk"
            case .onCall: "on a call"
            case .occupied: "something more important is on screen"
            case .otherSurface: "another window owns the screen"
            case .justDismissed: "you closed the last one recently"
            case .staleContext: "you already switched away"
            }
        }
    }

    enum Verdict: Sendable, Equatable {
        /// Nothing is on screen: show it.
        case show
        /// Something lower priority is on screen: this replaces it.
        case replace
        /// Not now, and nothing is queued. The producer re-evaluates on its own cadence.
        case drop(Reason)
        /// Not now because the person is unavailable; fresh evidence is re-read at return.
        case deferred(Reason)

        var allowsDisplay: Bool {
            switch self {
            case .show, .replace: true
            case .drop, .deferred: false
            }
        }

        var reason: Reason? {
            switch self {
            case .show, .replace: nil
            case .drop(let reason), .deferred(let reason): reason
            }
        }
    }

    /// Minimum passive time after a dismissal before another unsolicited panel. Reuses the guard's
    /// ten-minute repeat gap as the floor (handoff: "keep the existing ten-minute repeat gap as a
    /// minimum"). A product default, not a research result.
    static let dismissalQuiet: TimeInterval = CoachGuard.reInterruptGap
    /// An observation older than this says nothing about the foreground now.
    static let contextFreshness: TimeInterval = 60

    static func decide(_ candidate: Candidate, _ s: Snapshot) -> Verdict {
        // Row 1: privacy beats everything, including the user's own timer surfaces.
        if s.isPrivate { return .drop(.privacy) }
        if candidate.userRequested { return occupancy(candidate.lane, s, userRequested: true) }

        switch candidate.lane {
        case .timerOwned, .sessionNudge:
            // Row 2: the user's block owns these; idle-coach gates do not apply.
            return occupancy(candidate.lane, s, userRequested: false)
        case .scheduled:
            if s.offDuty { return .drop(.offDuty) }
            if s.sessionActive { return .drop(.sessionActive) }
            if s.otherSurfaceShowing { return .drop(.otherSurface) }
            return occupancy(candidate.lane, s, userRequested: false)
        case .returnSuggestion, .question, .invite:
            // Row 1: explicit opt-outs and boundaries.
            if !s.onScreenPromptsEnabled { return .drop(.promptsOff) }
            if s.offDuty { return .drop(.offDuty) }
            if s.snoozed { return .drop(.snoozed) }
            if s.quietHours { return .drop(.quietHours) }
            // Row 2: no idle rescue while a block or break runs.
            if s.sessionActive { return .drop(.sessionActive) }
            if s.otherSurfaceShowing { return .drop(.otherSurface) }
            // Row 3: unavailable. Defer, never queue a burst.
            if s.userAway { return .deferred(.away) }
            if s.inCall { return .deferred(.onCall) }
            // Repeated dismissals reduce interruption instead of intensifying it.
            if let dismissed = s.lastDismissalAt, s.now >= dismissed, s.now.timeIntervalSince(dismissed) < dismissalQuiet {
                return .drop(.justDismissed)
            }
            // Ask about the active foreground, not a stale sample.
            if let key = candidate.contextKey, let current = s.currentContextKey, let at = s.currentContextAt,
               at <= s.now, s.now.timeIntervalSince(at) <= contextFreshness, current != key {
                return .drop(.staleContext)
            }
            return occupancy(candidate.lane, s, userRequested: false)
        }
    }

    /// One panel at a time: a candidate replaces the visible panel only when it ranks strictly
    /// higher. The user's own timer surfaces replace each other (the newest timer event wins).
    private static func occupancy(_ lane: Lane, _ s: Snapshot, userRequested: Bool) -> Verdict {
        guard let visible = s.visibleLane else { return .show }
        if userRequested { return .replace }
        if lane.rawValue < visible.rawValue { return .replace }
        if lane == .timerOwned && visible == .timerOwned { return .replace }
        return .drop(.occupied)
    }

    /// The lane a panel kind belongs to.
    static func lane(kind: CoachPanelPresentation.Kind, questionID: String?, level: DriftLevel?) -> Lane {
        switch kind {
        case .landing, .returnFromBreak, .momentum, .keepGoing, .notice:
            return .timerOwned
        case .inSessionDrift:
            return .sessionNudge
        case .plannedStart:
            return .scheduled
        case .rescue:
            return questionID == guardHourlyID ? .question : .returnSuggestion
        case .startNudge:
            return .returnSuggestion
        case .pseudoProductivity:
            return level == nil ? .question : .returnSuggestion
        case .question:
            return .question
        case .dailyPlan, .planTomorrow, .weeklyPriorities:
            return .invite
        }
    }

    /// The guard context a panel is about (`guard.interrupt.<key>`, `guard.ask.<key>`).
    static func contextKey(questionID: String?) -> String? {
        guard let id = questionID else { return nil }
        for prefix in [guardInterruptPrefix, guardAskPrefix] where id.hasPrefix(prefix) {
            let key = String(id.dropFirst(prefix.count))
            return key.isEmpty ? nil : key
        }
        return nil
    }

    static func lane(for presentation: CoachPanelPresentation) -> Lane {
        lane(kind: presentation.kind, questionID: presentation.questionID, level: presentation.level)
    }

    static func candidate(kind: CoachPanelPresentation.Kind, questionID: String?, level: DriftLevel?, userRequested: Bool = false) -> Candidate {
        Candidate(lane: lane(kind: kind, questionID: questionID, level: level),
                  contextKey: contextKey(questionID: questionID), userRequested: userRequested)
    }

    static func candidate(for presentation: CoachPanelPresentation, userRequested: Bool = false) -> Candidate {
        candidate(kind: presentation.kind, questionID: presentation.questionID, level: presentation.level, userRequested: userRequested)
    }
}
