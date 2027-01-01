import Foundation

/// Finding a task inside a goal (1 Jan 2027): a goal's numbers can gather dozens of tasks and
/// reminders, so the goal card and the "Add reminders to a goal" sheet both take a search.
/// Every word typed must appear somewhere in the title, in any order ("sql join" finds
/// "JOIN practice — SQL set 3"); each word matches like Finder's search
/// (`localizedStandardContains`: ignores case and accents, follows the user's locale).
enum GoalTaskSearch {
    /// The words of a query; empty when the query is blank.
    static func terms(_ query: String) -> [String] {
        query.split(whereSeparator: { $0.isWhitespace }).map(String.init)
    }

    static func matches(_ title: String, terms: [String]) -> Bool {
        terms.allSatisfy { title.localizedStandardContains($0) }
    }

    static func matches(_ title: String, query: String) -> Bool {
        matches(title, terms: terms(query))
    }

    static func filter<Item>(_ items: [Item], query: String, title: (Item) -> String) -> [Item] {
        let words = terms(query)
        guard !words.isEmpty else { return items }
        return items.filter { matches(title($0), terms: words) }
    }

    /// Every task counting toward any of a goal's numbers, one row per task: an open copy that
    /// carry-over or the Reminders import replaced is left out (`DailyTaskPlanner.supersededOpenIDs`),
    /// so it can't be ticked by mistake; done copies always stay, they are logged progress.
    /// Open first (soonest day first), then done (most recently done first); ties by creation.
    static func goalTasks(_ tasks: [DailyTask], keyResultIDs: Set<UUID>) -> [DailyTask] {
        let linked = tasks.filter { task in task.keyResultID.map(keyResultIDs.contains) ?? false }
        let superseded = DailyTaskPlanner.supersededOpenIDs(linked)
        return linked.filter { !superseded.contains($0.id) }.sorted { lhs, rhs in
            if lhs.isDone != rhs.isDone { return !lhs.isDone }
            if lhs.isDone {
                let (l, r) = (lhs.doneAt ?? lhs.day, rhs.doneAt ?? rhs.day)
                if l != r { return l > r }
            } else {
                if lhs.day != rhs.day { return lhs.day < rhs.day }
                if lhs.order != rhs.order { return lhs.order < rhs.order }
            }
            return lhs.createdAt < rhs.createdAt
        }
    }

    /// `goalTasks` narrowed by a query.
    static func goalTasks(_ tasks: [DailyTask], keyResultIDs: Set<UUID>, query: String) -> [DailyTask] {
        filter(goalTasks(tasks, keyResultIDs: keyResultIDs), query: query, title: \.title)
    }
}
