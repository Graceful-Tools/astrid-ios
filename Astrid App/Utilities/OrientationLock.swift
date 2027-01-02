//  OrientationLock.swift
//  Which way the app may face (ADEV-233). An iPhone stays upright everywhere, as Info.plist says,
//  except while a trade-off grid opened full screen asks to turn (a quarter either way, ADEV-991): a wide decision matrix is
//  read sideways, and the app otherwise never turns (Jon, 2026-11-23: "we should enable a rotate
//  it ... through a button"). The iPad turns freely, as before.
//
//  The app delegate answers `supportedInterfaceOrientationsFor` from here, which takes precedence
//  over Info.plist's list, so the plist keeps describing the default.

#if os(iOS)
import UIKit

@MainActor
enum OrientationLock {
    /// Which way a full-screen grid has asked to face (ADEV-991: any quarter turn, either way).
    private(set) static var turn: TradeOffGridTurn = .upright

    static func mask(idiom: UIUserInterfaceIdiom, turn: TradeOffGridTurn) -> UIInterfaceOrientationMask {
        if idiom == .pad { return .all }
        switch turn {
        case .right: return .landscapeRight
        case .left: return .landscapeLeft
        case .upright, .upsideDown: return [.portrait, .portraitUpsideDown]
        }
    }

    /// The orientation a turn asks UIKit for. Upside down stays upright: a Face ID iPhone refuses
    /// `.portraitUpsideDown`, so the grid is drawn turned instead (`TradeOffGridTurn.gridRotation`).
    static func interfaceOrientation(for turn: TradeOffGridTurn) -> UIInterfaceOrientation {
        switch turn {
        case .right: return .landscapeRight
        case .left: return .landscapeLeft
        case .upright, .upsideDown: return .portrait
        }
    }

    static var current: UIInterfaceOrientationMask {
        mask(idiom: UIDevice.current.userInterfaceIdiom, turn: turn)
    }

    /// Only an iPhone needs the buttons; an iPad already turns.
    static var canRotateOnRequest: Bool { UIDevice.current.userInterfaceIdiom == .phone }

    /// Face the way `turn` says, and tell UIKit the allowed set has changed.
    static func set(_ turn: TradeOffGridTurn) {
        guard self.turn != turn else { return }
        self.turn = turn
        guard let scene = UIApplication.shared.connectedScenes
            .compactMap({ $0 as? UIWindowScene })
            .first(where: { $0.activationState == .foregroundActive }) else { return }
        var controller = scene.keyWindow?.rootViewController
        while let shown = controller {
            shown.setNeedsUpdateOfSupportedInterfaceOrientations()
            controller = shown.presentedViewController
        }
        let request: UIInterfaceOrientationMask = switch interfaceOrientation(for: turn) {
        case .landscapeRight: .landscapeRight
        case .landscapeLeft: .landscapeLeft
        default: .portrait
        }
        scene.requestGeometryUpdate(.iOS(interfaceOrientations: request)) { error in
            AppLog.debug("⚠️ [OrientationLock] Rotation refused: \(error)")
        }
    }
}

/// Answers which way the app may face, and starts what has to listen before the first window is
/// shown; everything else stays on SwiftUI's side.
final class AstridAppDelegate: NSObject, UIApplicationDelegate {
    func application(_ application: UIApplication,
                     didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil) -> Bool {
        if !AppCore.isRunningUnitTests { AppActivityMonitor.shared.start() }
        if !AppCore.isRunningUnitTests, !UITestSession.isUITesting { PushRegistration.shared.start() }
        return true
    }

    // Pushes (ADEV-1745): `PushRegistration` decides, this only passes on what the system says.
    func application(_ application: UIApplication, didRegisterForRemoteNotificationsWithDeviceToken deviceToken: Data) {
        _Concurrency.Task { await PushRegistration.shared.received(token: deviceToken) }
    }

    func application(_ application: UIApplication, didFailToRegisterForRemoteNotificationsWithError error: Error) {
        PushRegistration.shared.failed(error)
    }

    func application(_ application: UIApplication,
                     didReceiveRemoteNotification userInfo: [AnyHashable: Any]) async -> UIBackgroundFetchResult {
        await NotificationsCleared.handle(userInfo: userInfo) ? .newData : .noData
    }

    func application(_ application: UIApplication,
                     supportedInterfaceOrientationsFor window: UIWindow?) -> UIInterfaceOrientationMask {
        OrientationLock.current
    }
}
#endif
