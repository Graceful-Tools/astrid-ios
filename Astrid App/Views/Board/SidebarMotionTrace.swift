#if os(iOS) && DEBUG
import QuartzCore
import UIKit

/// A UI test's view of how the sidebar moves as it opens, frame by frame (ADEV-1161).
///
/// XCUITest polls an element's frame a few times a second, too coarse for a jump a frame long. So
/// the app records it: from the moment the drawer opens, every display frame writes down where the
/// sidebar's first row is drawn (the presentation layers, not where the row is heading), and the
/// list's own top edge, scroll offset and top inset. Only in Debug builds under `-uiTesting` with
/// this launch argument.
@MainActor
final class SidebarMotionTrace: NSObject {
    /// Must match `UITestLaunch.sidebarTraceArgument`.
    static let argument = "-uiTestSidebarTrace"
    /// The element whose value is the recorded trace. Must match `UITestLaunch.sidebarTraceIdentifier`.
    static let identifier = "uitest.sidebarTrace"

    private static let isOn = UITestSession.isUITesting
        && ProcessInfo.processInfo.arguments.contains(argument)
    private static var current: SidebarMotionTrace?
    /// Longer than the spring and whatever follows it.
    private static let length: CFTimeInterval = 1.5

    private var link: CADisplayLink?
    private var start: CFTimeInterval = 0
    private var samples: [String] = []

    static func begin() {
        guard isOn else { return }
        current?.stop()
        removeReport()
        let trace = SidebarMotionTrace()
        current = trace
        trace.run()
    }

    /// Reopens the drawer this many seconds after each close, one value per close. XCUITest waits
    /// for the app to settle before it taps, so it cannot reopen a drawer that is still closing.
    /// Must match `UITestLaunch.sidebarReopenArgument`.
    static let reopenArgument = "-uiTestSidebarReopen"
    private static var reopenDelays: [TimeInterval] = {
        let arguments = ProcessInfo.processInfo.arguments
        guard let index = arguments.firstIndex(of: reopenArgument), index + 1 < arguments.count else { return [] }
        return arguments[index + 1].split(separator: ",").compactMap { TimeInterval($0) }
    }()

    static func didClose(reopen: @escaping @MainActor () -> Void) {
        guard isOn, !reopenDelays.isEmpty else { return }
        let delay = reopenDelays.removeFirst()
        DispatchQueue.main.asyncAfter(deadline: .now() + delay) { reopen() }
    }

    private func run() {
        start = CACurrentMediaTime()
        let link = CADisplayLink(target: self, selector: #selector(tick))
        link.add(to: .main, forMode: .common)
        self.link = link
    }

    private func stop() {
        link?.invalidate()
        link = nil
    }

    @objc private func tick() {
        let elapsed = CACurrentMediaTime() - start
        guard elapsed < Self.length else {
            stop()
            return report()
        }
        guard let window = Self.window, let list = Self.sidebarList(in: window),
              let row = list.visibleCells.min(by: { $0.frame.minY < $1.frame.minY }),
              let screen = window.layer.presentation(),
              let drawnRow = row.layer.presentation(),
              let drawnList = list.layer.presentation() else { return }
        let rowTop = drawnRow.convert(drawnRow.bounds, to: screen).minY
        let listTop = drawnList.convert(drawnList.bounds, to: screen).minY
        samples.append(String(format: "%.0f,%.2f,%.2f,%.2f,%.2f", elapsed * 1000, rowTop, listTop,
                              list.contentOffset.y, list.adjustedContentInset.top))
    }

    /// "ms,row top,list top,scroll offset,top inset" for each frame, `;` between frames.
    private func report() {
        let report = UIView(frame: CGRect(x: 0, y: 0, width: 1, height: 1))
        report.isUserInteractionEnabled = false
        report.isAccessibilityElement = true
        report.accessibilityIdentifier = Self.identifier
        report.accessibilityValue = samples.joined(separator: ";")
        Self.window?.addSubview(report)
    }

    private static func removeReport() {
        window?.subviews.filter { $0.accessibilityIdentifier == identifier }.forEach { $0.removeFromSuperview() }
    }

    private static var window: UIWindow? {
        UIApplication.shared.connectedScenes.compactMap { ($0 as? UIWindowScene)?.keyWindow }.first
    }

    /// The sidebar's list: the one at the window's leading edge that is narrower than the window.
    private static func sidebarList(in window: UIWindow) -> UICollectionView? {
        var queue: [UIView] = [window]
        while !queue.isEmpty {
            let view = queue.removeFirst()
            if let list = view as? UICollectionView, !list.visibleCells.isEmpty {
                let frame = list.convert(list.bounds, to: window)
                if frame.minX < window.bounds.width * 0.1, frame.width < window.bounds.width * 0.9 { return list }
            }
            queue.append(contentsOf: view.subviews)
        }
        return nil
    }
}
#endif
