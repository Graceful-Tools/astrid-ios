import AstridCore
import XCTest

/// The "Filtered" line (ADEV-1708) against astrid-core's `contracts/fixtures/filtered-line.json`.
final class FilteredLineTests: XCTestCase {

    /// An answer on one line: the filters, how they are joined, and what Clear does.
    private func ask(_ list: String, live: String? = nil, view: String = "list") throws -> String? {
        let request = #"{"kind":"filteredLine","view":"\#(view)","list":{\#(list)}\#(live.map { ",\"live\":{\($0)}" } ?? "")}"#
        let line = try CoreRules.ask(JSONDecoder().decode(JSONValue.self, from: Data(request.utf8)), as: FilteredLine?.self)
        guard let line else { return nil }
        XCTAssertEqual(line.labelKey, "filtered.label")
        let names = line.filters.map { name in
            [name.titleKey, name.title, name.shown.map(String.init), name.total.map(String.init)]
                .compactMap { $0 }.joined(separator: " ")
        }
        var clear = "none"
        if let offered = line.clear {
            XCTAssertEqual(offered.titleKey, "filtered.clear")
            XCTAssertEqual(offered.sentenceKey, "filtered.clear_sentence")
            switch offered.action {
            case .returnToDefaultView: clear = "default"
            case .changes(let changes):
                clear = changes.sorted { $0.key < $1.key }.map { "\($0.key)=\($0.value ?? "null")" }.joined(separator: " ")
            }
        }
        return ([names.joined(separator: ", "), line.textKey, line.moreCount.map(String.init), line.sentenceKey, clear])
            .compactMap { $0 }.joined(separator: " | ")
    }

    private let work = #""id":"l1","name":"Work""#
    private let project = #""id":"project-view","name":"Work""#
    private let myTasks = #""id":"virtual:my-tasks","isVirtual":true,"name":"Work""#
    private let saved = #""id":"l1","isVirtual":true,"virtualListType":"custom","name":"Work","filterPriority":"3","filterDueDate":"overdue""#
    private let two = #""filterAssignee":"current_user","filterPriority":"2""#
    private let four = #""filterAssignee":"current_user","filterPriority":"2","filterDueDate":"today","filterAssignedBy":"current_user""#

    func test_adev1708_noFilterNoLine() throws {
        for surface in [work, project, myTasks, saved] {
            for view in ["list", "board"] {
                XCTAssertNil(try ask(surface, view: view), "\(surface) \(view)")
                XCTAssertNil(try ask(surface + #","sortBy":"priority""#, view: view), "a sort hides nothing")
            }
        }
    }

    func test_adev1708_theFiltersAreNamedAndClearTurnsOffOnlyThem() throws {
        for surface in [work, project, myTasks] {
            for view in ["list", "board"] {
                XCTAssertEqual(try ask(surface + #","filterPriority":"2","sortBy":"when""#, view: view),
                               "filtered.priority.high | filtered.sentence.one | filterPriority=all")
            }
        }
        for surface in [work, project] {
            XCTAssertEqual(try ask("\(surface),\(two)"),
                           "filtered.assignee.me, filtered.priority.high | filtered.two | filtered.sentence.two"
                           + " | filterAssignee=all filterPriority=all")
            XCTAssertEqual(try ask("\(surface),\(four)", view: "board"),
                           "filtered.assignee.me, filtered.due.today, filtered.priority.high, filtered.assigned_by.me"
                           + " | filtered.more | 3 | filtered.sentence.more"
                           + " | filterAssignedBy=all filterAssignee=all filterDueDate=all filterPriority=all")
        }
    }

    /// A board applies no completion filter, so its line neither names nor clears it.
    func test_adev1708_completionCountsInListViewOnly() throws {
        let list = work + #","filterCompletion":"incomplete""#
        XCTAssertEqual(try ask(list), "tasks.incomplete | filtered.sentence.one | filterCompletion=default")
        XCTAssertNil(try ask(list, view: "board"))
        XCTAssertEqual(try ask(list + #","filterPriority":"2""#, view: "board"),
                       "filtered.priority.high | filtered.sentence.one | filterPriority=all")
    }

    func test_adev1708_hiddenStatesAreClearedWithNull() throws {
        XCTAssertEqual(try ask(project + #","filterHiddenStatuses":"waiting""#, view: "board"),
                       "filter.states.shown 4 5 | filtered.sentence.one | filterHiddenStatuses=null")
    }

    func test_adev1708_everyPriorityOfMyTasksIsNamed() throws {
        XCTAssertEqual(try ask(myTasks + #","filterPriority":"3,2""#),
                       "filtered.priority.highest, filtered.priority.high | filtered.two | filtered.sentence.two | filterPriority=all")
    }

    func test_adev1708_aListsDefaultView() throws {
        XCTAssertEqual(try ask("\(work),\(two),\"followsDefaultView\":true"),
                       "filtered.assignee.me, filtered.priority.high | filtered.two | filtered.sentence.two | none")
        XCTAssertEqual(try ask("\(work),\(two),\"followsDefaultView\":false"),
                       "filtered.assignee.me, filtered.priority.high | filtered.two | filtered.sentence.two | default")
        XCTAssertEqual(try ask("\(work),\(two),\"followsDefaultView\":false,\"sortBy\":\"when\""),
                       "filtered.assignee.me, filtered.priority.high | filtered.two | filtered.sentence.two"
                       + " | filterAssignee=all filterPriority=all", "a chosen sort is kept")
    }

    /// Hide's words and what it remembers, and whether a hidden line stays hidden.
    func test_adev1754_hideAndWhetherTheLineStaysHidden() throws {
        func ask<Answer: Decodable>(_ request: String, as type: Answer.Type) throws -> Answer {
            try CoreRules.ask(JSONDecoder().decode(JSONValue.self, from: Data(request.utf8)), as: type)
        }
        let on = myTasks + #","filterPriority":"3,2","filterCompletion":"all""#
        let hide = try XCTUnwrap(ask(#"{"kind":"filteredLine","list":{\#(on)}}"#, as: FilteredLine?.self)).hide
        XCTAssertEqual(hide.titleKey, "filtered.hide")
        XCTAssertEqual(hide.sentenceKey, "filtered.hide_sentence")
        XCTAssertEqual(Set(hide.remember), ["filterCompletion=all", "filterPriority=3", "filterPriority=2"])

        func hidden(_ list: String) throws -> HiddenLine {
            try ask(#"{"kind":"filteredLineHidden","list":{\#(list)},"hidden":["filterPriority=3","filterPriority=2"]}"#,
                    as: HiddenLine.self)
        }
        XCTAssertEqual(try hidden(myTasks + #","filterPriority":"3""#), HiddenLine(hidden: true, remember: ["filterPriority=3"]))
        XCTAssertFalse(try hidden(on).hidden)
        XCTAssertEqual(try hidden(myTasks), HiddenLine(hidden: false, remember: []))
    }

    func test_adev1708_aSavedFilterNamesOnlyWhatDiffersFromItsOwn() throws {
        XCTAssertEqual(try ask(saved, live: #""id":"l1","name":"Work","filterPriority":"2","filterDueDate":"overdue""#),
                       "filtered.priority.high | filtered.sentence.one | filterPriority=3")
    }
}
