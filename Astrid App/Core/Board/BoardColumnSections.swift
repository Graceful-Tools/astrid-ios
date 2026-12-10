//  BoardColumnSections.swift
//  Sections inside a board column (ADEV-763; spec astrid-web `docs/specs/PROJECT_VIEW.md`): a project
//  board sorted by List shows, on a phone, a section per list in the column you are looking at. A
//  card in two lists is in both sections, so a column can hold one task twice. This turns the
//  column's cards into slots, each with its own identity, with its section's header on the first.

import Foundation

enum BoardColumnSections {
    struct Slot: Identifiable {
        /// The task's id in a column without sections, as the board has always keyed its cards;
        /// with sections, the section and the task, so a card in two sections is two rows.
        let id: String
        let task: Task
        /// The section's title, on the section's first card only.
        let header: String?
    }

    /// `starts` maps a slot index to the title of the section that begins there.
    static func slots(tasks: [Task], starts: [Int: String]) -> [Slot] {
        guard !starts.isEmpty else { return tasks.map { Slot(id: $0.id, task: $0, header: nil) } }
        var section = 0
        return tasks.enumerated().map { index, task in
            if starts[index] != nil { section = index }
            return Slot(id: "\(section):\(task.id)", task: task, header: starts[index])
        }
    }

    /// What the column's count says: its cards, each once.
    static func cardCount(_ tasks: [Task]) -> Int { Set(tasks.map(\.id)).count }

    /// One section of a column: a list's title and its cards there.
    struct Section: Equatable {
        let title: String?
        let tasks: [Task]
    }

    /// The sections of a project board column, or nil for a flat one (a single untitled section),
    /// which draws as an ordinary column.
    static func sections(of column: ProjectViewRule.BoardColumn) -> [Section]? {
        guard column.sections.contains(where: { $0.title != nil }) else { return nil }
        return column.sections.map { Section(title: $0.title, tasks: $0.tasks) }
    }

    /// The column's cards, sections in order, with each section's title where its first card sits.
    /// `keep` filters within each section first (Done's window), so the starts match what is drawn;
    /// a section left empty gets no header.
    static func flatten(_ sections: [Section], keep: ([Task]) -> [Task] = { $0 }) -> (tasks: [Task], starts: [Int: String]) {
        var tasks: [Task] = []
        var starts: [Int: String] = [:]
        for section in sections {
            let kept = keep(section.tasks)
            if let title = section.title, !kept.isEmpty { starts[tasks.count] = title }
            tasks += kept
        }
        return (tasks, starts)
    }
}
