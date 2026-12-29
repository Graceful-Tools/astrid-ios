import CoreGraphics

/// How the iPad splits its window into panes (Task a34d0163).
///
/// The 2- and 3-column layouts were described one way in Settings and built another: the
/// list-messages pane was unreachable (`showChatPanel` was never set true), so "task list and
/// list messages" was really just a task list. The rule lived nowhere — widths and visibility
/// were inlined across two view builders that had already drifted apart.
///
/// Pure, so the layout can be pinned by tests instead of by looking at a simulator.
/// Companion to `HeaderViewToggle`, which decides the header's segments: that contract already
/// says `messages` is a rotator step ONLY in one-column layouts, precisely because on a wide
/// layout it is supposed to be a pane sitting beside the list rather than replacing it.
enum iPadPaneLayout {

    /// Does this window get the split (iPad) layout rather than the one-column phone layout?
    ///
    /// Every iPad does. A phone does when its window is regular in BOTH size classes — an
    /// unfolded foldable, which reports the phone idiom while showing a tablet-sized screen
    /// (AITD-521). Regular width alone is not enough: a Plus/Max phone in landscape is regular
    /// width and compact height, and a split there would leave a list a few rows tall.
    static func usesSplitLayout(isPad: Bool, horizontalRegular: Bool, verticalRegular: Bool) -> Bool {
        isPad || (horizontalRegular && verticalRegular)
    }

    /// Pane widths, in points, left to right. A pane that is not shown is 0 wide.
    struct Panes: Equatable {
        let sidebar: CGFloat     // list picker; 0 unless it is permanently visible (3-column)
        let list: CGFloat        // task list, or the board
        let messages: CGFloat    // list messages
    }

    /// The permanently-visible list picker's share of the window in 3-column. With
    /// `threeColumnMessagesShare` it makes near-equal thirds — about 32 / 35 / 33 (ADEV-877: on
    /// the unfolded Duo, 28 / 40 / 32 left a narrow picker and a task list across the fold).
    private static let sidebarShare: CGFloat = 0.32
    /// The messages pane's share of what is left after the picker in 3-column: just under half,
    /// so messages (and the task details that cover it) are about as wide as the picker, and the
    /// task list — the thing you came for — stays the widest by a hair.
    private static let threeColumnMessagesShare: CGFloat = 0.48
    /// In 2-column the list and messages split the window evenly, so the list ends at the
    /// middle: the fold on an unfolded foldable, with the details covering the other half
    /// (ADEV-877, Jon's option 1).
    private static let twoColumnMessagesShare: CGFloat = 0.5

    /// The gap between a docked details card and the screen edge. Smaller in 2-column, where
    /// the card fills the right half (ADEV-877).
    static func detailEdgeMargin(columns: Int) -> CGFloat {
        columns >= 3 ? 8 : 4
    }

    /// Selections that are not a list with a chat channel. `my-tasks` is deliberately absent:
    /// it is virtual but DOES have a channel, which `ChatPanelView` resolves from a virtual key,
    /// the same one web and Mac resolve. Showing an empty pane for the others would be worse
    /// than showing none.
    private static let selectionsWithoutChannel: Set<String> = [
        "search", "shared", "favorites", "settings", "profile",
    ]

    /// The messages pane's width beside a BOARD. Fixed and narrow, so the board's columns get
    /// the room — the same 320pt web gives it (AITD-485).
    static let messagesWidthBesideBoard: CGFloat = 320

    /// Does the list-messages pane belong on screen for this selection?
    ///
    /// Beside a list and beside a board. A board used to lose the pane outright, which left it
    /// with no route to its messages at all — the rotator has no messages step here (AITD-485).
    /// Messages replacing the list is a one-column behaviour; here it sits beside it.
    ///
    /// Whether the user has HIDDEN the pane is not asked here: a hidden pane still belongs to this
    /// selection, which is why the header offers the button that shows it (ADEV-1130).
    ///
    /// `hasMessages`: the list has messages for this person (`ListPermissions.hasMessages`, ADEV-1344).
    static func showsMessages(columns: Int, viewMode: HeaderToggleSegment,
                              listId: String?, hasMessages: Bool = true) -> Bool {
        guard hasMessages, viewMode == .list || viewMode == .board else { return false }
        guard let listId, !listId.isEmpty else { return false }
        return !selectionsWithoutChannel.contains(listId)
    }

    /// Is the list picker a sliding drawer right now — the thing the hamburger opens?
    ///
    /// It is wherever the picker has no pane of its own: in 2-column, where the drawer IS the
    /// picker. 3-column has the pane, which the hamburger hides and shows. A board used to have a
    /// full-screen button that took the pane away as well; it went in ADEV-1159, because the
    /// hamburger and the messages button already do both halves of it.
    static func showsSlidingPicker(columns: Int) -> Bool {
        columns < 3
    }

    /// What the header's hamburger does (ADEV-879). In 3-column, where the picker has a pane, it
    /// hides and shows that pane, in list view and on a board alike. In 2-column, where the picker
    /// has no pane, it opens the drawer.
    enum MenuAction: Equatable { case togglePane, openDrawer }

    static func menuAction(columns: Int) -> MenuAction {
        showsSlidingPicker(columns: columns) ? .openDrawer : .togglePane
    }

    /// Is the shell laid out for landscape (ADEV-963)? Judged on the size with the keyboard
    /// ignored: the reader shrinks by the keyboard, and a portrait iPad under one (820 × 780) is
    /// wider than tall, so the shell swapped layouts mid-typing and dropped the focused field.
    /// `heightIgnoringKeyboard` is 0 until it has been measured; the reader stands in until then.
    static func isLandscape(width: CGFloat, height: CGFloat, heightIgnoringKeyboard: CGFloat) -> Bool {
        let fullHeight = heightIgnoringKeyboard > 0 ? max(height, heightIgnoringKeyboard) : height
        return width > fullHeight
    }

    /// Is this keyboard frame (screen coordinates) the iPad's floating keyboard (ADEV-963)? A
    /// docked keyboard, split or not, spans the screen's width; the floating one is a small panel
    /// over the content. It takes no room, so the screen must not shrink for it. A frame that is
    /// empty or entirely off screen (a dismissal) is not floating.
    static func keyboardIsFloating(frame: CGRect, screen: CGRect) -> Bool {
        guard !frame.isEmpty, frame.width.isFinite, frame.intersects(screen) else { return false }
        return frame.width < screen.width - 1
    }

    /// The keyboard frame a "will hide" leaves behind (ADEV-963). Floating the keyboard posts a
    /// frame change and then a "will hide" carrying the floating frame (measured on iPadOS 27.2):
    /// the docked keyboard went, the floating one stayed. Read as "no keyboard", that hide switched
    /// the floating state off and every pane shrank. A floating frame is kept; anything else (an
    /// off-screen or missing frame) is a real dismissal.
    static func keyboardFrameAfterHide(_ frame: CGRect?, screen: CGRect) -> CGRect? {
        guard let frame, keyboardIsFloating(frame: frame, screen: screen) else { return nil }
        return frame
    }

    /// The room the app keeps at the bottom of an iPad window for the keyboard (ADEV-963). SwiftUI's
    /// own keyboard avoidance kept a docked keyboard's room after the keyboard floated, and swallowed
    /// the home indicator's inset with it (iPadOS 27.2, build 1750 and the second pass). So on iPad
    /// the panes ignore the bottom safe area and pad by this: never less than the window's own
    /// bottom inset (the home indicator), and the part of the window a docked keyboard covers.
    /// A floating keyboard takes no room. `keyboardFrame` is in the window's coordinates.
    static func keyboardBottomRoom(keyboardFrame: CGRect?, window: CGRect, screen: CGRect,
                                   windowBottomInset: CGFloat) -> CGFloat {
        guard let keyboardFrame, !keyboardFrame.isEmpty,
              !keyboardIsFloating(frame: keyboardFrame, screen: screen) else { return windowBottomInset }
        return max(window.maxY - keyboardFrame.minY, windowBottomInset)
    }

    /// The smallest a modal is made to clear the keyboard. Under this (a short Stage Manager window)
    /// there is no room to stand in, and UIKit places the modal as it always has.
    private static let smallestModalHeight: CGFloat = 200

    /// The tallest a modal may be over the keyboard as it is now, or nil in a window with no room for
    /// one (ADEV-1446). With no docked keyboard that is the window, taller than any form sheet.
    /// UIKit moves a form sheet to the middle of the room above the keyboard, but only one that fits
    /// there: a taller one keeps its height and runs behind the keys. The same gap is left under the
    /// sheet as the status bar takes above it, so it stands in the middle.
    ///
    /// `keyboardRoom` is `keyboardBottomRoom`, which is the window's own bottom inset for a floating
    /// or missing keyboard.
    static func modalHeightAboveKeyboard(windowHeight: CGFloat, topInset: CGFloat,
                                         keyboardRoom: CGFloat) -> CGFloat? {
        let height = windowHeight - keyboardRoom - 2 * topInset
        return height >= smallestModalHeight ? height : nil
    }

    /// The content of a form sheet with room to spare: iPadOS makes the sheet 660 tall, and adds the
    /// home indicator's 20 under the content (measured, 27.2).
    private static let formSheetHeight: CGFloat = 640

    /// How tall a full form is: a form sheet's own height, or what `modalHeightAboveKeyboard` leaves.
    static func formSheetHeight(limit: CGFloat?) -> CGFloat {
        min(formSheetHeight, limit ?? formSheetHeight)
    }

    /// What a left-to-right swipe on the list reveals (ADEV-967). The list picker, wherever it is
    /// out of sight: the drawer where it has no pane, or the hidden 3-column pane. In 2-column
    /// landscape with a task open the swipe closes the task instead, as it always has there.
    enum RevealSwipe: Equatable { case openDrawer, showPane, closeTask, none }

    static func revealSwipe(columns: Int, sidebarHidden: Bool,
                            drawerOpen: Bool, isLandscape: Bool, taskOpen: Bool) -> RevealSwipe {
        if drawerOpen { return .none }
        if columns >= 3 {
            return sidebarHidden ? .showPane : .none
        }
        return isLandscape && taskOpen ? .closeTask : .openDrawer
    }

    /// The 2-column drawer's share of the window: it IS the picker there, so it opens to the
    /// middle — the fold on an unfolded foldable (ADEV-877).
    static let twoColumnDrawerShare: CGFloat = 0.5

    /// How wide the picker is: the 3-column pane, or the 2-column drawer (ADEV-880).
    static func pickerWidth(total: CGFloat, columns: Int) -> CGFloat {
        frameDimension(total) * (columns >= 3 ? sidebarShare : twoColumnDrawerShare)
    }

    /// A width that is safe to hand `.frame(width:)`: finite and never negative (ADEV-447).
    ///
    /// While the keyboard moves or a window resizes, GeometryReader can report a zero, negative
    /// or non-finite size for a frame. Passed through, SwiftUI logs "Invalid frame dimension
    /// (negative or non-finite)" and lays the pane out with garbage. `widths` and `detailWidth`
    /// clamp their input and output with this; the view clamps the geometry it reads once.
    static func frameDimension(_ value: CGFloat) -> CGFloat {
        guard value.isFinite else { return 0 }
        return max(0, value)
    }

    /// `sidebarHidden`: the person hid the 3-column picker's pane with the hamburger (ADEV-879).
    static func widths(total: CGFloat, columns: Int,
                       showsMessages: Bool, messagesHidden: Bool = false,
                       besideBoard: Bool = false, sidebarHidden: Bool = false) -> Panes {
        let total = frameDimension(total)
        // In 2-column the picker is the sliding drawer, so it costs no width; hidden, neither.
        let sidebar = columns >= 3 && !sidebarHidden ? pickerWidth(total: total, columns: columns) : 0
        let remaining = total - sidebar
        // Hidden, the pane takes no room at all: its button is in the list's header (ADEV-1130).
        guard showsMessages, !messagesHidden else {
            return Panes(sidebar: sidebar, list: remaining, messages: 0)
        }
        let share = remaining * (columns >= 3 ? threeColumnMessagesShare : twoColumnMessagesShare)
        let messages = besideBoard ? min(messagesWidthBesideBoard, share) : share
        return Panes(sidebar: sidebar, list: remaining - messages, messages: messages)
    }

    /// How wide the task-detail panel is when it slides in.
    ///
    /// "Task details appearing over list messages" — so when there is a messages pane the detail
    /// is exactly as wide as it, and covers that pane and nothing else. The task list you are
    /// working in stays visible. With no messages pane there is nothing to cover, so the detail
    /// keeps the share it has always had.
    ///
    /// Expanded (task c5ba07ed) it fills the CONTENT AREA — everything but the list picker. That
    /// is what "full screen" means on the Mac, whose pop-out expands to fill the detail column
    /// and leaves its sidebar alone (42013da7); the iPad says the same thing with the same two
    /// glyphs. In 2-column the picker is a sliding drawer costing no width, so this is the window.
    ///
    /// A hidden pane has no width and a pane beside a board is deliberately narrow — neither is
    /// room for a task, so both fall back to that share too (AITD-485).
    static func detailWidth(total: CGFloat, columns: Int, showsMessages: Bool,
                            isFullScreen: Bool = false,
                            messagesHidden: Bool = false, besideBoard: Bool = false,
                            sidebarHidden: Bool = false) -> CGFloat {
        let total = frameDimension(total)
        if isFullScreen {
            return total - widths(total: total, columns: columns, showsMessages: false,
                                  sidebarHidden: sidebarHidden).sidebar
        }
        if showsMessages, !messagesHidden, !besideBoard {
            return widths(total: total, columns: columns, showsMessages: true,
                          sidebarHidden: sidebarHidden).messages
        }
        return columns >= 3 ? total * 0.40 : total * 0.50
    }
}

/// The messages pane's icon on iPad and the Mac: a window with a rail, and nothing drawn in the rail
/// (ADEV-1130; `sidebar.right` puts lines of content there).
enum MessagesPaneIcon {
    static let systemName = "rectangle.trailingthird.inset.filled"
}

/// The list picker's icon in every iOS header: the messages pane's, mirrored, so the two read as a
/// pair (ADEV-1243).
enum SidebarPaneIcon {
    static let systemName = "rectangle.leadingthird.inset.filled"
}
