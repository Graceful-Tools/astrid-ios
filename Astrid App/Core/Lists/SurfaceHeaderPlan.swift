//  SurfaceHeaderPlan.swift
//  The header over a list, a project and a board, on iOS and the Mac: astrid-core's
//  `surfaceHeader` rule (core ADEV-945, Apple ADEV-958). Since ADEV-997 core's rule IS iOS's header
//  (iOS wins a divergence), so the core decides which controls show and in what order:
//  sidebarToggle, title, copy, viewSwitch, fullScreen, funnel, gear. Each platform draws the
//  control it has for each id:
//  - a list's gear is iOS's one settings button (it turns into a funnel while filters hide tasks);
//  - a list's viewSwitch is the rotator list → messages → board;
//  - the hamburger is the header's own (`SurfaceHeader`), so `sidebarToggle` is not drawn here.
//  A core that cannot answer leaves the header to the platform's inputs (`fallback`).

import AstridCore
import Foundation

enum SurfaceHeaderPlan {

    /// Core's one order for every control it has. Every core answer is in this order
    /// (`SurfaceHeaderPlanTests` holds each to it), so a platform control placed on a slot core
    /// left out on that surface (the Mac's sort on a list) still has its place.
    static let slotOrder: [HeaderControl.ID] = [.sidebarToggle, .title, .copy, .viewSwitch, .fullScreen, .funnel, .gear]

    /// What the core offers on this surface, in order; nil when it cannot answer.
    static func offered(_ request: SurfaceHeaderRequest) -> [HeaderControl.ID]? {
        (try? CoreRules.surfaceHeader(request))?.map(\.id).filter { $0 != .unknown }
    }

    /// The platform's controls in core's order: each stands in for one core id (`slot`). Controls
    /// on one slot keep the order given.
    static func arrange<Control>(_ controls: [(slot: HeaderControl.ID, control: Control)]) -> [Control] {
        func rank(_ id: HeaderControl.ID) -> Int { slotOrder.firstIndex(of: id) ?? slotOrder.count }
        return controls.enumerated()
            .sorted { (rank($0.element.slot), $0.offset) < (rank($1.element.slot), $1.offset) }
            .map(\.element.control)
    }

    // MARK: - iOS list header (`TaskListView`)

    /// The controls an iOS list's header draws after its title.
    enum ListControl: Hashable {
        /// Copy a featured list: core's copy.
        case copyList
        /// List → messages → board: core's viewSwitch.
        case viewModeRotator
        /// iPad board full screen: core's fullScreen.
        case boardFullScreen
        /// My Tasks' sort and filters: core's funnel.
        case myTasksFilter
        /// A list's settings and filters: core's gear.
        case listSettings
    }

    /// What the iOS list header shows: core's answer, in its order.
    /// - Parameters:
    ///   - isMyTasks: My Tasks (core's system list) rather than a named list.
    ///   - hasList: a named list is loaded (nothing to copy or configure before it is).
    ///   - canOpenSettings: the viewer has a role on the list (`ListPermissions.canOpenSettings`).
    ///   - hasBoard: the list belongs to a project, so it has a board.
    ///   - messagesPinnedBeside: the messages have their own pane beside this one (iPad).
    static func listHeader(isMyTasks: Bool, hasList: Bool, featured: Bool, isPublic: Bool,
                           canOpenSettings: Bool, hasBoard: Bool, onBoard: Bool,
                           messagesPinnedBeside: Bool) -> [ListControl] {
        let request = SurfaceHeaderRequest(
            surface: isMyTasks ? .systemList : .list, view: onBoard ? .board : .list,
            // Messages pinned beside are the three-column iPad, the only wide header.
            width: messagesPinnedBeside ? .regular : .compact,
            member: canOpenSettings, public: isPublic, featured: featured,
            chatPaneHidden: !messagesPinnedBeside, hasBoard: hasBoard)
        let ids = offered(request) ?? fallback(request)
        return ids.compactMap { id -> ListControl? in
            switch id {
            case .copy: return hasList ? .copyList : nil
            case .viewSwitch: return .viewModeRotator
            case .fullScreen: return .boardFullScreen
            case .funnel: return isMyTasks ? .myTasksFilter : nil
            case .gear: return hasList ? .listSettings : nil
            case .sidebarToggle, .title, .unknown: return nil
            }
        }
    }

    // MARK: - iOS project header (`ProjectTasksView`)

    /// The controls an iOS project's header draws after its title.
    enum ProjectControl: Hashable {
        /// List / board: core's viewSwitch.
        case viewSwitch
        /// iPad board full screen: core's fullScreen.
        case boardFullScreen
        /// The project's sort: core's funnel.
        case sort
        /// Project Settings: core's gear.
        case settings
    }

    /// What the iOS project header shows: core's answer, in its order. `wide` is the split
    /// layout, where a board can go full screen; `settingsOffered` is Project Mode
    /// (`ProjectSettings.showsGear`).
    static func projectHeader(canManage: Bool, onBoard: Bool, wide: Bool,
                              settingsOffered: Bool) -> [ProjectControl] {
        let request = SurfaceHeaderRequest(surface: .project, view: onBoard ? .board : .list,
                                           width: wide ? .regular : .compact, canManage: canManage,
                                           projectModeOffered: settingsOffered)
        let ids = offered(request) ?? fallback(request)
        return ids.compactMap { id -> ProjectControl? in
            switch id {
            case .viewSwitch: return .viewSwitch
            case .fullScreen: return .boardFullScreen
            case .funnel: return .sort
            case .gear: return .settings
            case .sidebarToggle, .title, .copy, .unknown: return nil
            }
        }
    }

    // MARK: - when the core cannot answer

    /// The header without the core: every control the request could have, so nothing the person
    /// needs goes missing. Visibility is the core's; this only keeps the screen usable.
    static func fallback(_ request: SurfaceHeaderRequest) -> [HeaderControl.ID] {
        switch request.surface {
        case .list:
            if request.featured { return [.title, .copy] }
            return [.title, .viewSwitch] + (request.view == .board ? [.fullScreen] : []) + [.gear]
        case .project:
            return [.title, .viewSwitch] + (request.view == .board ? [.fullScreen] : []) + [.funnel, .gear]
        case .systemList, .savedView:
            return [.title, .funnel]
        }
    }
}
