import Foundation

/// Finding a task inside a goal (1 Jan 2027): a goal's numbers can gather dozens of tasks and
/// reminders, so the goal card and the "Add reminders to a goal" sheet both take a search.
/// Matching ignores case and accents, and every word typed must appear somewhere in the title,
/// in any order ("sql join" finds "JOIN practice — SQL set 3").
enum GoalTaskSearch {
    /// The words of a query, folded; empty when the query is blank.
    static func terms(_ query: String) -> [String] {
        query
            .folding(options: [.caseInsensitive, .diacriticInsensitive], locale: .current)
            .split(whereSeparator: { $0.isWhitespace })
            .map(String.init)
    }

    static func matches(_ title: String, query: String) -> Bool {
        let words = terms(query)
        guard !words.isEmpty else { return true }
        let folded = title.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: .current)
        return words.allSatisfy { folded.contains($0) }
    }

    static func filter<Item>(_ items: [Item], query: String, title: (Item) -> String) -> [Item] {
        guard !terms(query).isEmpty else { return items }
        return items.filter { matches(title($0), query: query) }
    }

    /// The tasks counting toward any of a goal's numbers that match the query: open ones first
    /// (soonest day first), then done ones (most recent first). A reminder carried over from day
    /// to day leaves one copy per day; only its latest copy is listed.
    static func goalTasks(_ tasks: [DailyTask], keyResultIDs: Set<UUID>, query: String) -> [DailyTask] {
        let linked = tasks.filter { task in task.keyResultID.map(keyResultIDs.contains) ?? false }
        var latestByReminder: [String: DailyTask] = [:]
        var plain: [DailyTask] = []
        for task in linked {
            guard let reminder = task.reminderID else { plain.append(task); continue }
            if let kept = latestByReminder[reminder], kept.day >= task.day { continue }
            latestByReminder[reminder] = task
        }
        let unique = plain + Array(latestByReminder.values)
        return filter(unique, query: query, title: \.title).sorted { lhs, rhs in
            if lhs.isDone != rhs.isDone { return !lhs.isDone }
            if lhs.isDone { return (lhs.doneAt ?? lhs.day) > (rhs.doneAt ?? rhs.day) }
            if lhs.day != rhs.day { return lhs.day < rhs.day }
            return lhs.order < rhs.order
        }
    }
}
