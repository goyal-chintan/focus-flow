import Foundation

/// A goal plan written outside the app (a JSON file) and applied through the same code the Goals
/// screens use (13 Dec 2026: "set my goals for me" without hand-editing the store).
///
/// Launch with `FOCUSFLOW_APPLY_GOAL_PLAN=<file.json>` (release builds too). The app applies it once
/// the store is open and writes `<file>.result.json`. Applying the same plan again changes nothing:
/// goals are matched by project + title, tasks by day + title.
struct GoalPlan: Codable, Equatable {
    struct ProjectChange: Codable, Equatable {
        var project: String
        /// Minutes a day; 0 turns the target off.
        var dailyTargetMinutes: Int
    }

    struct KeyResult: Codable, Equatable {
        var title: String
        var target: Double
        var unit: String?
    }

    struct Goal: Codable, Equatable {
        var project: String
        var title: String
        var why: String?
        /// "yyyy-MM-dd", local day.
        var start: String?
        var deadline: String
        /// The main goal (★). Setting it clears ★ on every other goal.
        var main: Bool?
        var keyResults: [KeyResult]
    }

    struct StatusChange: Codable, Equatable {
        var project: String
        var title: String
        var status: GoalStatus
    }

    struct Task: Codable, Equatable {
        var project: String
        var title: String
        /// Link to a number: goal title and key result title (same project).
        var goal: String?
        var keyResult: String?
        /// "yyyy-MM-dd"; nil = today.
        var day: String?
    }

    var projects: [ProjectChange] = []
    var goals: [Goal] = []
    var statusChanges: [StatusChange] = []
    var tasks: [Task] = []

    static let environmentKey = "FOCUSFLOW_APPLY_GOAL_PLAN"

    /// Local "yyyy-MM-dd" → start of that day; nil for an impossible day such as 2027-13-40
    /// (the calendar would otherwise roll it over).
    static func day(_ text: String, calendar: Calendar = .current) -> Date? {
        guard let date = CoachContract.midnight(of: text, calendar: calendar) else { return nil }
        let parts = calendar.dateComponents([.year, .month, .day], from: date)
        let same = String(format: "%04d-%02d-%02d", parts.year ?? 0, parts.month ?? 0, parts.day ?? 0)
        return same == text ? date : nil
    }

    /// Every name the plan refers to must exist, and every date must parse, before anything is written.
    /// `projects` are the names of live projects; `goals` are (project, title) of existing goals.
    func problems(projects: Set<String>, goals: Set<GoalKey>) -> [String] {
        var out: [String] = []
        func needProject(_ name: String) {
            if !projects.contains(name) { out.append("no project named \(name)") }
        }
        let planned = Set(self.goals.map { GoalKey(project: $0.project, title: $0.title) })
        self.projects.forEach { needProject($0.project) }
        for goal in self.goals {
            needProject(goal.project)
            if goal.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { out.append("a goal has no title") }
            let deadline = Self.day(goal.deadline)
            let start = goal.start.map { Self.day($0) }
            if deadline == nil { out.append("\(goal.title): bad deadline \(goal.deadline)") }
            if let text = goal.start, start == .some(nil) {
                out.append("\(goal.title): bad start \(text)")
            } else if let deadline, let begin = start ?? nil, deadline <= begin {
                out.append("\(goal.title): deadline is not after start")
            }
            if goal.keyResults.isEmpty { out.append("\(goal.title): no numbers") }
            for kr in goal.keyResults where kr.target < 1 || kr.title.trimmingCharacters(in: .whitespaces).isEmpty {
                out.append("\(goal.title): number \"\(kr.title)\" needs a title and a target of 1 or more")
            }
        }
        for change in statusChanges where !goals.contains(GoalKey(project: change.project, title: change.title)) {
            out.append("no goal \(change.title) in \(change.project)")
        }
        for task in tasks {
            needProject(task.project)
            if let day = task.day, Self.day(day) == nil { out.append("\(task.title): bad day \(day)") }
            if let goal = task.goal {
                let key = GoalKey(project: task.project, title: goal)
                if !goals.contains(key) && !planned.contains(key) { out.append("\(task.title): no goal \(goal)") }
                if task.keyResult == nil { out.append("\(task.title): names a goal but no number") }
            }
        }
        return out
    }

    struct GoalKey: Hashable {
        var project: String
        var title: String
    }

    /// What applying the plan did, written next to the plan file.
    struct Report: Codable, Equatable {
        var ok: Bool
        var problems: [String] = []
        var created: [String] = []
        var updated: [String] = []
        var statusChanged: [String] = []
        var projectsChanged: [String] = []
        var tasksAdded: [String] = []
        var unchanged: [String] = []
    }
}

extension GoalPlan {
    /// Any section may be left out of the file.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        projects = try c.decodeIfPresent([ProjectChange].self, forKey: .projects) ?? []
        goals = try c.decodeIfPresent([Goal].self, forKey: .goals) ?? []
        statusChanges = try c.decodeIfPresent([StatusChange].self, forKey: .statusChanges) ?? []
        tasks = try c.decodeIfPresent([Task].self, forKey: .tasks) ?? []
    }
}
