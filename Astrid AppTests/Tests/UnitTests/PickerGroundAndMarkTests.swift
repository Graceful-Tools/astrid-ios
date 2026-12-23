import SwiftUI
import XCTest
@testable import Astrid_App

/// ADEV-1149 — task details' pickers. A picker sheet set no ground, so in Dark the due date sheet
/// was the system's neutral black among the theme's navy; and a row whose editor opens in place
/// centred its icon on the whole open editor. These draw the real views and read the pixels.
@MainActor
final class PickerGroundAndMarkTests: XCTestCase {

    private var window: UIWindow?
    private var savedTheme: String?

    override func setUp() async throws {
        savedTheme = UserDefaults.standard.string(forKey: "themeMode")
    }

    override func tearDown() async throws {
        window?.rootViewController?.presentedViewController?.dismiss(animated: false)
        window?.isHidden = true
        window = nil
        UserDefaults.standard.set(savedTheme, forKey: "themeMode")
    }

    // MARK: - The ground behind a picker sheet

    /// Presents `content` as a sheet, as the pickers do.
    private struct SheetProbe<Content: View>: View {
        @ViewBuilder let content: () -> Content
        @State private var isPresented = false

        var body: some View {
            Color.clear
                .onAppear { isPresented = true }
                .sheet(isPresented: $isPresented) { content().presentationDetents([.large]) }
        }
    }

    /// Each theme and the task details' face in it: Dark's navy, Light's white, Ocean's cyan
    /// washed with white.
    private let themes: [(mode: ThemeMode, ground: [Int])] = [
        (.dark, [17, 24, 39]), (.light, [255, 255, 255]), (.ocean, [231, 248, 254]),
    ]

    func test_ADEV1149_theDateSheetStandsOnTheThemesGround() throws {
        for theme in themes {
            let image = try sheet(theme.mode, named: "date-sheet") {
                PickerSheet(title: "When", onClose: {}) {
                    DueEditor(date: nil, isAllDay: true) { _ in }.padding(.vertical, Theme.spacing16)
                }
            }
            // The gutter left of the rows, and under the calendar's last week.
            assertGround(image, x: 6, y: image.size.height * 0.4, theme.ground, "\(theme.mode) beside the rows")
            assertGround(image, x: image.size.width / 2, y: image.size.height - 60, theme.ground,
                         "\(theme.mode) under the calendar")
        }
    }

    func test_ADEV1149_quickAddsSheetStandsOnTheThemesGround() throws {
        for theme in themes {
            let image = try sheet(theme.mode, named: "quick-add-sheet") {
                QuickAddPickerSheet(selectedPriority: .constant(.none), selectedAssigneeId: .constant(nil),
                                    colorScheme: .light, offersDue: true)
                    .environmentObject(AuthManager.shared)
            }
            assertGround(image, x: 6, y: image.size.height - 60, theme.ground, "\(theme.mode)")
        }
    }

    func test_ADEV1149_theWaitingPromptStandsOnTheThemesGround() throws {
        let task = Task(id: "t1", title: "Book the van")
        for theme in themes {
            let image = try sheet(theme.mode, named: "waiting-prompt") {
                WaitingConditionPrompt(request: .init(task: task, send: { _ in }), presenter: .shared)
            }
            // Beside the prompt and on the sheet below it: one ground, not two.
            assertGround(image, x: 6, y: image.size.height / 2, theme.ground, "\(theme.mode) beside")
            assertGround(image, x: 6, y: image.size.height - 60, theme.ground, "\(theme.mode) below")
        }
    }

    // MARK: - The ground behind a form in a sheet (ADEV-1151)

    private struct FormSheet {
        let name: String
        var hasRows = true
        let view: AnyView
    }

    private var formSheets: [FormSheet] {
        let project = Project(id: "p1", name: "Launch", ownerId: "me")
        let task = Task(id: "t1", title: "Book the van")
        return [
            .init(name: "edit-project", view: AnyView(EditProjectSheet(project: project))),
            .init(name: "new-list-in-project", view: AnyView(NewListInProjectSheet(project: project) { _ in })),
            .init(name: "add-member", view: AnyView(AddMemberSheet(onAdd: { _, _ in }))),
            .init(name: "copy-task", view: AnyView(CopyTaskView(task: task))),
            .init(name: "decision-composer", view: AnyView(DecisionComposerView { _, _ in })),
            .init(name: "share", hasRows: false, view: AnyView(ShareTargetView(task: task))),
        ]
    }

    func test_ADEV1151_formSheetsStandOnTheThemesGroundWithTheirRowsOnItsSecondary() throws {
        // The palettes' bgSecondary.
        let rows: [ThemeMode: [Int]] = [.dark: [31, 41, 55], .light: [249, 250, 251], .ocean: [249, 250, 251]]
        for form in formSheets {
            for theme in themes {
                let image = try sheet(theme.mode, named: "\(form.name)-sheet") { form.view }
                let pixels = try XCTUnwrap(Pixels(image))
                // Down the gutter beside the rows, inside a half-height sheet's inset edge.
                let gutter = pixels.column(x: 14, from: image.size.height * 0.65, to: image.size.height - 60)
                XCTAssertTrue(gutter.allSatisfy { Self.near($0, theme.ground) },
                              "\(form.name) in \(theme.mode): drew \(Set(gutter)), expected \(theme.ground)")
                guard form.hasRows else { continue }
                let row = try XCTUnwrap(rows[theme.mode])
                // Inside the rows' trailing edge, past their text.
                let drawn = pixels.column(x: image.size.width - 28, from: 0, to: image.size.height)
                XCTAssertGreaterThan(drawn.filter { Self.near($0, row, within: 1) }.count, 20,
                                     "\(form.name) in \(theme.mode) has no row on \(row)")
            }
        }
    }

    // MARK: - The icon beside a row that opens in place

    /// Closed, the icon is at the middle of the row, as every other row's is.
    func test_ADEV1149_aClosedRowKeepsItsIconInTheMiddle() throws {
        for (name, row) in [("assignee", AnyView(assigneeRow(open: false))), ("lists", AnyView(listsRow(open: false)))] {
            let drawn = try draw(row, named: "\(name)-row-closed")
            XCTAssertEqual(drawn.iconMidY, drawn.height / 2, accuracy: 1.5, name)
        }
    }

    /// Open, it is level with the first choice: the row's padding, the editor's, then half a row.
    func test_ADEV1149_theOpenAssigneeRowKeepsItsIconBesideTheFirstChoice() throws {
        let drawn = try draw(assigneeRow(open: true), named: "assignee-row-open")
        XCTAssertGreaterThan(drawn.height, 150, "the editor is open")
        XCTAssertEqual(drawn.iconMidY, 8 + 12 + 8 + 16, accuracy: 1.5)
    }

    /// The Lists editor opens the same way; its first line is the search field.
    func test_ADEV1149_theOpenListsRowKeepsItsIconBesideTheSearchField() throws {
        let drawn = try draw(listsRow(open: true), named: "lists-row-open")
        XCTAssertGreaterThan(drawn.height, 100, "the editor is open")
        XCTAssertEqual(drawn.iconMidY, 8 + 12 + 8 + 11, accuracy: 3)
    }

    /// A reader's long description: its label is beside the first line.
    func test_ADEV1149_aLongReadOnlyDescriptionKeepsItsLabelAtTheTop() throws {
        let text = Array(repeating: "A line of the plan.", count: 8).joined(separator: "\n\n")
        let drawn = try draw(ReadOnlyDescriptionRow(text: .constant(text)), named: "description-row")
        XCTAssertGreaterThan(drawn.height, 150)
        XCTAssertLessThan(drawn.iconMidY, 40)
    }

    private func assigneeRow(open: Bool) -> some View {
        TwoColumnRow(label: "Who", icon: TaskFieldMark.who.symbolName) {
            InlineAssigneePicker(label: "Who", assigneeId: .constant(nil), taskListIds: [], taskId: nil,
                                 availableLists: [], onSave: nil, showLabel: false, isEditing: open)
        }
        .environmentObject(AuthManager.shared)
    }

    private func listsRow(open: Bool) -> some View {
        TwoColumnRow(label: "Lists", icon: TaskFieldMark.lists.symbolName) {
            InlineListsPicker(label: "Lists", selectedListIds: .constant([]), availableLists: [],
                              onSave: nil, showLabel: false, isEditing: open)
        }
    }

    // MARK: - Drawing

    private func show(_ host: UIViewController, _ mode: ThemeMode) throws -> UIWindow {
        UserDefaults.standard.set(mode.rawValue, forKey: "themeMode")
        window?.isHidden = true
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.first as? UIWindowScene)
        let window = UIWindow(windowScene: scene)
        // What AstridApp does with the theme.
        window.overrideUserInterfaceStyle = mode.colorScheme == .dark ? .dark : .light
        window.rootViewController = host
        window.makeKeyAndVisible()
        self.window = window
        return window
    }

    private func settle(_ seconds: TimeInterval) {
        RunLoop.main.run(until: Date().addingTimeInterval(seconds))
    }

    private func sheet<Content: View>(_ mode: ThemeMode, named name: String,
                                      @ViewBuilder _ content: @escaping () -> Content) throws -> UIImage {
        let host = UIHostingController(rootView: SheetProbe(content: content))
        let window = try show(host, mode)
        let deadline = Date().addingTimeInterval(5)
        while host.presentedViewController == nil, Date() < deadline { settle(0.05) }
        XCTAssertNotNil(host.presentedViewController, "the sheet never opened")
        settle(1.2)
        // The window, not the sheet's view: the ground is drawn behind that view.
        let image = picture(of: window, named: "\(name)-\(mode.rawValue)")
        host.dismiss(animated: false)
        settle(0.2)
        return image
    }

    private struct DrawnRow { let height: CGFloat; let iconMidY: CGFloat }

    /// Draws a row at phone width in a scroll view, as the task details do, on Light's white, and
    /// finds the ink in its icon column. The row starts below the bar at the top of the screen.
    private func draw<Row: View>(_ row: Row, named name: String) throws -> DrawnRow {
        var frame = CGRect.zero
        let host = UIHostingController(rootView: ScrollView {
            row.onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { frame = $0 }
        })
        let window = try show(host, .light)
        window.backgroundColor = .white
        settle(0.8)
        let pixels = try XCTUnwrap(Pixels(picture(of: host.view, named: name)))
        let inked = stride(from: frame.minY, to: min(frame.maxY, window.bounds.height), by: 0.5).filter { y in
            stride(from: CGFloat(18), to: 48, by: 0.5).contains { pixels.rgb($0, y).min()! < 160 }
        }
        let top = try XCTUnwrap(inked.first, "no icon drawn"), bottom = try XCTUnwrap(inked.last)
        return DrawnRow(height: frame.height, iconMidY: (top + bottom) / 2 - frame.minY)
    }

    private func picture(of view: UIView, named name: String) -> UIImage {
        let format = UIGraphicsImageRendererFormat()
        format.preferredRange = .standard
        let image = UIGraphicsImageRenderer(bounds: view.bounds, format: format).image { _ in
            view.drawHierarchy(in: view.bounds, afterScreenUpdates: true)
        }
        let attachment = XCTAttachment(image: image)
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
        return image
    }

    private func assertGround(_ image: UIImage, x: CGFloat, y: CGFloat, _ expected: [Int], _ message: String,
                              file: StaticString = #filePath, line: UInt = #line) {
        guard let drawn = Pixels(image)?.rgb(x, y) else { return XCTFail("no pixels", file: file, line: line) }
        XCTAssertTrue(Self.near(drawn, expected), "\(message): drew \(drawn), expected \(expected)",
                      file: file, line: line)
    }

    private static func near(_ drawn: [Int], _ expected: [Int], within tolerance: Int = 3) -> Bool {
        zip(drawn, expected).allSatisfy { abs($0 - $1) <= tolerance }
    }

    /// An image's sRGB pixels, read by point.
    private struct Pixels {
        private let bytes: [UInt8]
        private let width: Int, height: Int
        private let scale: CGFloat

        init?(_ image: UIImage) {
            guard let cg = image.cgImage, let space = CGColorSpace(name: CGColorSpace.sRGB) else { return nil }
            var bytes = [UInt8](repeating: 0, count: cg.width * cg.height * 4)
            let drawn = bytes.withUnsafeMutableBytes { buffer -> Bool in
                guard let context = CGContext(data: buffer.baseAddress, width: cg.width, height: cg.height,
                                              bitsPerComponent: 8, bytesPerRow: cg.width * 4, space: space,
                                              bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
                context.draw(cg, in: CGRect(x: 0, y: 0, width: cg.width, height: cg.height))
                return true
            }
            guard drawn else { return nil }
            (self.bytes, width, height, scale) = (bytes, cg.width, cg.height, image.scale)
        }

        func rgb(_ x: CGFloat, _ y: CGFloat) -> [Int] {
            let column = min(max(Int(x * scale), 0), width - 1), row = min(max(Int(y * scale), 0), height - 1)
            return (0..<3).map { Int(bytes[(row * width + column) * 4 + $0]) }
        }

        func column(x: CGFloat, from top: CGFloat, to bottom: CGFloat) -> [[Int]] {
            stride(from: top, to: bottom, by: 1).map { rgb(x, $0) }
        }
    }
}
