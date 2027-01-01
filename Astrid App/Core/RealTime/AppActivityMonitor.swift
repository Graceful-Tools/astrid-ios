//  AppActivityMonitor.swift
//  Tells astrid-core when the iPhone or iPad app is shown, used and hidden (ADEV-1676), so the live
//  connection closes when nobody is using it. What to say is `AppActivityLog`'s; this only listens.
//
//  One monitor for the app. `UIApplication` says "entered background" once every window has, where
//  a window's own scene phase is heard once per window.

#if os(iOS)
import UIKit

@MainActor
final class AppActivityMonitor {
    static let shared = AppActivityMonitor()

    private var log = AppActivityLog()
    private var observers: [NSObjectProtocol] = []
    private let send: @MainActor ([LiveConnectionStep]) -> Void
    private let now: () -> Date

    init(now: @escaping () -> Date = Date.init,
         send: @escaping @MainActor ([LiveConnectionStep]) -> Void = { AppCore.shared.tellCore($0) }) {
        self.now = now
        self.send = send
    }

    /// Start listening. The app counts as hidden until it is shown, so a launch in the background
    /// gives its connection up too. A second call changes nothing.
    func start(center: NotificationCenter = .default) {
        guard observers.isEmpty else { return }
        tell(log.hidden(at: now()))
        observe(center, UIApplication.didBecomeActiveNotification) { monitor, _ in
            monitor.tell(monitor.log.shown(at: monitor.now()))
        }
        observe(center, UIApplication.didEnterBackgroundNotification) { monitor, _ in
            monitor.tell(monitor.log.hidden(at: monitor.now()))
        }
        // The keyboard is a window of its own, and VoiceOver acts without a touch.
        for use in [UITextField.textDidChangeNotification, UITextView.textDidChangeNotification,
                    UIAccessibility.elementFocusedNotification] {
            observe(center, use) { monitor, _ in monitor.used() }
        }
        observe(center, UIWindow.didBecomeVisibleNotification) { monitor, note in
            guard let window = note.object as? UIWindow else { return }
            monitor.watch(window)
        }
    }

    func used() { tell(log.used(at: now())) }

    /// Hear every touch in `window`, once however often it is shown.
    func watch(_ window: UIWindow) {
        guard window.windowLevel == .normal,
              window.gestureRecognizers?.contains(where: { $0 is UseRecognizer }) != true else { return }
        window.addGestureRecognizer(UseRecognizer { [weak self] in self?.used() })
    }

    private func tell(_ steps: [LiveConnectionStep]) {
        if !steps.isEmpty { send(steps) }
    }

    private func observe(_ center: NotificationCenter, _ name: Notification.Name,
                         _ act: @escaping @MainActor (AppActivityMonitor, Notification) -> Void) {
        observers.append(center.addObserver(forName: name, object: nil, queue: .main) { [weak self] note in
            MainActor.assumeIsolated {
                if let self { act(self, note) }
            }
        })
    }
}

/// Sees every touch begin and never recognises one, so no gesture waits for it or loses to it.
private final class UseRecognizer: UIGestureRecognizer {
    private let onUse: () -> Void

    init(onUse: @escaping () -> Void) {
        self.onUse = onUse
        super.init(target: nil, action: nil)
        cancelsTouchesInView = false
        delaysTouchesBegan = false
        delaysTouchesEnded = false
    }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent) {
        onUse()
        state = .failed
    }

    override func canPrevent(_ other: UIGestureRecognizer) -> Bool { false }
    override func canBePrevented(by other: UIGestureRecognizer) -> Bool { false }
}
#endif
