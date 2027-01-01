//  LiveConnectionPolicy.swift
//  What the app tells astrid-core about the live connection, and when it asks for a new one
//  (ADEV-1676). Pure: times and network paths are arguments.
//
//  The core owns the connection: it opens it at launch, retries it, and closes it when nobody is
//  using the app. Asking it to reconnect drops a connection that works and opens another, and the
//  server holds each one it is given for 285 seconds. The app used to ask on every activation
//  (Control Center included, once per iPad window), on every path report saying "connected", and
//  two or three times at launch.
import Foundation

/// What the core is told, in the order it is told.
enum LiveConnectionStep: Equatable {
    /// The connection is probably dead: send what waited, and connect again now.
    case reconnect
    /// The connection is probably fine: only send what waited.
    case sendWaiting
    /// `reportActivity`: the core closes the connection after 5 minutes hidden or 30 untouched.
    case report(Activity)

    enum Activity: String {
        case active, hidden
    }
}

/// Whether anybody is using the app, for the whole app rather than one window.
struct AppActivityLog {
    /// A use is reported at most this often. The core counts in half hours.
    nonisolated static let useInterval: TimeInterval = 60
    /// Off the screen for this long, iOS has suspended the app and the connection has missed the
    /// server's pings (one every 15 seconds), so it is taken for dead. A shorter trip keeps it.
    nonisolated static let staleAfter: TimeInterval = 30

    private var hiddenSince: Date?
    private var lastUse: Date?

    /// The app became active: launched, opened again, or back from Control Center or an alert.
    mutating func shown(at now: Date) -> [LiveConnectionStep] {
        defer { hiddenSince = nil; lastUse = now }
        guard let hiddenSince else { return [.report(.active)] }
        // Reconnect before the report: reported first, the core would already have connected a
        // paused stream, and this would drop that connection for a second one.
        let stale = now.timeIntervalSince(hiddenSince) >= Self.staleAfter
        return [stale ? .reconnect : .sendWaiting, .report(.active)]
    }

    /// Nothing of the app is on screen: every window is in the background.
    mutating func hidden(at now: Date) -> [LiveConnectionStep] {
        if hiddenSince == nil { hiddenSince = now }
        return [.report(.hidden)]
    }

    /// Somebody touched the app or typed in it. Nothing done while hidden counts.
    mutating func used(at now: Date) -> [LiveConnectionStep] {
        guard hiddenSince == nil else { return [] }
        if let lastUse, now.timeIntervalSince(lastUse) < Self.useInterval, now >= lastUse { return [] }
        lastUse = now
        return [.report(.active)]
    }
}

/// The network as one path report describes it.
nonisolated struct NetworkPathState: Equatable, Sendable {
    var isConnected: Bool
    /// The interface traffic leaves by, such as `en0`.
    var interface: String?
    var gateways: Set<String> = []

    /// Whether moving from `previous` to this path broke the connections open on it. iOS reports a
    /// path again for changes that break nothing. The first report breaks nothing either: the core
    /// connects at launch by itself.
    func breaksConnections(from previous: NetworkPathState?) -> Bool {
        guard isConnected, let previous else { return false }
        if !previous.isConnected || previous.interface != interface { return true }
        // Another Wi-Fi network on the same interface. A gateway joining the ones known is not one.
        return !previous.gateways.isEmpty && !gateways.isEmpty && previous.gateways.isDisjoint(with: gateways)
    }
}

/// Whether a confirmed sign-in needs a new connection.
enum SignInConnection {
    /// The core connects at launch with the session the last run left. Confirming that same session
    /// changes nothing; any other one is a new sign-in, which the core's retry would be slow to see.
    nonisolated static func needsReconnect(sessionAtStart: String?, sessionNow: String?) -> Bool {
        sessionAtStart == nil || sessionAtStart != sessionNow
    }
}
