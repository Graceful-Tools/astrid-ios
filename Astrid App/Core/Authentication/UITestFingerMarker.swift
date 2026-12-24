// The finger, seen in a film (ADEV-1219).
//
// `npm run parity:check` films an interaction in the app and on the web and says how long each took.
// Neither side can be timed from its first movement: the web's row shrinks under the finger, the
// app's shows nothing until its details move. So a filmed run draws a small square at the left edge,
// magenta while a finger is down and green once it lifts, and `scripts/parity-motion.swift` reads
// it from the frames. The web view stands in the same window, so both sides have the same clock.
//
// Debug builds only, and only a UI-test run that asks for it: a still capture never shows it.
#if DEBUG && os(iOS)
import UIKit

@MainActor
enum UITestFingerMarker {
    /// Where it is, in points: `height` is a share of the window's. Must match `markerArea` in
    /// `scripts/parity-motion.swift`.
    static let side: CGFloat = 10
    static let height: CGFloat = 0.45
    /// How long it stays green, so the next gesture starts without it.
    static let lingers: TimeInterval = 1

    static let down = CGColor(red: 1, green: 0, blue: 1, alpha: 1)
    static let lifted = CGColor(red: 0, green: 1, blue: 0, alpha: 1)

    private static var observer: NSObjectProtocol?
    private static weak var square: UIView?
    private static var clearing: DispatchWorkItem?

    static func startIfAsked() {
        guard UITestSession.marksFinger(arguments: ProcessInfo.processInfo.arguments), observer == nil else { return }
        observer = NotificationCenter.default.addObserver(
            forName: UIWindow.didBecomeKeyNotification, object: nil, queue: .main
        ) { note in
            MainActor.assumeIsolated {
                guard let window = note.object as? UIWindow, square == nil else { return }
                install(in: window)
            }
        }
    }

    static func install(in window: UIWindow) {
        let marker = UIView(frame: CGRect(x: 0, y: window.bounds.height * height, width: side, height: side))
        marker.isUserInteractionEnabled = false
        marker.isAccessibilityElement = false
        marker.layer.zPosition = .greatestFiniteMagnitude
        window.addSubview(marker)
        window.addGestureRecognizer(FingerRecognizer(target: nil, action: nil))
        square = marker
    }

    static func show(_ colour: CGColor?) {
        clearing?.cancel()
        square?.layer.backgroundColor = colour
        // On screen now, not at the end of this turn: the gesture's own work runs in it, and a page
        // that takes 400 ms to build would hold the square back and hide exactly that wait.
        CATransaction.flush()
        guard colour == lifted else { return }
        let clear = DispatchWorkItem { square?.layer.backgroundColor = nil }
        clearing = clear
        DispatchQueue.main.asyncAfter(deadline: .now() + lingers, execute: clear)
    }
}

/// Watches every touch and never recognises one, so no gesture waits for it or loses to it.
private final class FingerRecognizer: UIGestureRecognizer {
    override init(target: Any?, action: Selector?) {
        super.init(target: target, action: action)
        cancelsTouchesInView = false
        delaysTouchesBegan = false
        delaysTouchesEnded = false
    }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent) {
        UITestFingerMarker.show(UITestFingerMarker.down)
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent) { lift() }
    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent) { lift() }

    private func lift() {
        UITestFingerMarker.show(UITestFingerMarker.lifted)
        state = .failed
    }

    override func canPrevent(_ other: UIGestureRecognizer) -> Bool { false }
    override func canBePrevented(by other: UIGestureRecognizer) -> Bool { false }
}
#endif
