import AstridCore
import Foundation

/// Whether an empty screen can be believed (ADEV-1326). An account that has never loaded on this
/// device has an empty cache whatever it holds on the server, so "You're all caught up" is a claim
/// the app may only make once a sync pass has fetched.
enum FirstLoad: Equatable {
    /// The account has loaded here, or lives only on this device: empty means empty.
    case done
    /// Nothing has loaded yet and a pass is running, or about to.
    case loading
    /// A pass finished without reaching the server, and none ever has.
    case failed

    static func state(hasLoaded: Bool, isSyncing: Bool, attempted: Bool, localOnly: Bool) -> FirstLoad {
        if hasLoaded || localOnly { return .done }
        return isSyncing || !attempted ? .loading : .failed
    }
}

/// The core's answer to `sync`. A pass that cannot reach the server is an ANSWER, not an error:
/// `fetched` is false and the cache is as it was. Taken for a success, it stamped "last sync" on
/// passes that fetched nothing.
struct SyncPassAnswer: Decodable, Equatable {
    let fetched: Bool
    /// The pass never ran: another held the slot for the whole wait.
    let skipped: Bool
    /// Why a pass that ran fetched nothing: no network, or a session the server refuses (ADEV-1329).
    var failure: CoreFailure?
}

/// When the core last finished a pass, its own background ones included. Nil if none ever has.
struct CoreLastPass: Decodable, Equatable {
    let lastSync: String?
}
