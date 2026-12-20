//  SurfaceHeaderPlan.swift
//  The header over a list, a project and a board, on iOS and the Mac: astrid-core's
//  `surfaceHeader` rule (core ADEV-945, Apple ADEV-958). The core names the controls and their
//  order — sidebarToggle, title, viewSwitch, funnel, gear, share, chatToggle — and each platform
//  draws the control it has for each id.
//
//  When the clients disagree, iOS wins (2026-10-03). Where iOS draws the header differently from
//  core's answer, the platform keeps its own control and the difference is a core change, not a
//  Swift one:
//  - funnel and gear are ONE button on an iOS list (the gear, turning to a funnel while filters
//    hide tasks); it opens List Settings, whose Filters tab is the funnel's editor;
//  - viewSwitch and chatToggle are ONE rotator (list → messages → board), offered on a list
//    without a board too, and to a passer-by on a public list, while messages are not pinned beside;
//  - a featured list has a Copy button (core: the title alone);
//  - an iPad board has a full-screen button beside the switch (core has no such id);
//  - no share in the header: sharing is in List Settings;
//  - the hamburger is the header's own (`SurfaceHeader`), not a control here.
//  `SurfaceHeaderPlanTests` pins each one, so a core that moves turns a test red.

import AstridCore
import Foundation

enum SurfaceHeaderPlan {

    /// Core's order for every control it has: its answer for a header that shows them all. One
    /// order across surfaces, as the core documents, so a control that core leaves out on a
    /// surface where a platform still draws it (iOS wins) still has its place. Empty when the
    /// core cannot answer.
    static let slotOrder: [HeaderControl.ID] = {
        let everything = SurfaceHeaderRequest(surface: .list, view: .board, width: .compact, canManage: true,
                                              chatPaneHidden: true, hasBoard: true)
        return offered(everything) ?? []
    }()

    /// What the core offers on this surface, in order; nil when it cannot answer.
    static func offered(_ request: SurfaceHeaderRequest) -> [HeaderControl.ID]? {
        (try? CoreRules.surfaceHeader(request))?.map(\.id).filter { $0 != .unknown }
    }

    /// The platform's controls in core's order: each stands in for one core id (`slot`). Controls
    /// on one slot keep the order given; a core that cannot answer keeps the platform's order.
    static func arrange<Control>(_ controls: [(slot: HeaderControl.ID, control: Control)]) -> [Control] {
        let order = slotOrder
        guard !order.isEmpty else { return controls.map(\.control) }
        func rank(_ id: HeaderControl.ID) -> Int { order.firstIndex(of: id) ?? order.count }
        return controls.enumerated()
            .sorted { (rank($0.element.slot), $0.offset) < (rank($1.element.slot), $1.offset) }
            .map(\.element.control)
    }

    // MARK: - iOS list header (`TaskListView`)

    /// The controls an iOS list's header draws after its title.
    enum ListControl: Hashable {
        /// Copy a featured list (no core id yet: it sits at the title's end).
        case copyList
        /// List → messages → board: core's viewSwitch and chatToggle in one button.
        case viewModeRotator
        /// iPad board full screen, beside the switch.
        case boardFullScreen
        /// My Tasks' sort and filters: core's funnel.
        case myTasksFilter
        /// A list's settings: core's funnel and gear in one button.
        case listSettings
    }

    /// What the iOS list header shows (iOS's own rules — iOS wins), in core's order.
    static func listHeader(copyList: Bool, viewModeRotator: Bool, boardFullScreen: Bool,
                           myTasksFilter: Bool, listSettings: Bool) -> [ListControl] {
        var controls: [(slot: HeaderControl.ID, control: ListControl)] = []
        if copyList { controls.append((.title, .copyList)) }
        if viewModeRotator { controls.append((.viewSwitch, .viewModeRotator)) }
        if boardFullScreen { controls.append((.viewSwitch, .boardFullScreen)) }
        if myTasksFilter { controls.append((.funnel, .myTasksFilter)) }
        if listSettings { controls.append((.funnel, .listSettings)) }
        return arrange(controls)
    }

    // MARK: - iOS project header (`ProjectTasksView`)

    /// The controls an iOS project's header draws after its title.
    enum ProjectControl: Hashable {
        /// List / board: core's viewSwitch.
        case viewSwitch
        /// iPad board full screen, beside the switch.
        case boardFullScreen
        /// The project's sort: core's funnel.
        case sort
        /// Project Settings: core's gear.
        case settings
    }

    /// What the iOS project header shows. Here iOS and core agree, so the core decides which; the
    /// gear also needs Project Mode on (`ProjectSettings.showsGear`). Share is not drawn (sharing
    /// a project is in its settings). A core that cannot answer leaves every control in.
    static func projectHeader(canManage: Bool, onBoard: Bool, boardFullScreen: Bool,
                              settingsOffered: Bool) -> [ProjectControl] {
        let request = SurfaceHeaderRequest(surface: .project, view: onBoard ? .board : .list, canManage: canManage)
        let core = offered(request).map(Set.init)
        func offers(_ id: HeaderControl.ID) -> Bool { core?.contains(id) ?? true }
        var controls: [(slot: HeaderControl.ID, control: ProjectControl)] = []
        if offers(.viewSwitch) { controls.append((.viewSwitch, .viewSwitch)) }
        if boardFullScreen { controls.append((.viewSwitch, .boardFullScreen)) }
        if offers(.funnel) { controls.append((.funnel, .sort)) }
        if offers(.gear), settingsOffered { controls.append((.gear, .settings)) }
        return arrange(controls)
    }
}
