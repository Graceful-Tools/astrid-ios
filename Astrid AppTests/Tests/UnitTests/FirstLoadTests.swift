import AstridCore
import XCTest
@testable import Astrid_App

/// ADEV-1326: with nothing cached and the server out of reach, My Tasks said "You're all caught
/// up!". The core reports such a pass as `fetched: false`, not as an error, and the app took it for
/// a success.
@MainActor
final class FirstLoadTests: XCTestCase {

    private let stampKey = "last_sync_timestamp"
    private var savedStamp: Any?

    override func setUp() async throws {
        savedStamp = UserDefaults.standard.object(forKey: stampKey)
        UserDefaults.standard.removeObject(forKey: stampKey)
    }

    override func tearDown() async throws {
        UserDefaults.standard.set(savedStamp, forKey: stampKey)
    }

    /// A sync manager whose server is an address nothing answers.
    private func unreachable() throws -> SyncManager {
        SyncManager(core: try CoreSession(cachePath: ":memory:", baseURL: "http://127.0.0.1:9",
                                          credentials: CoreSearchFixture.NoCredentials(), background: false))
    }

    func testADEV1326_aPassThatFetchedNothingIsNotASync() async throws {
        let sync = try unreachable()
        XCTAssertEqual(sync.firstLoad, .loading, "nothing has been tried yet")

        try await sync.performFullSync()

        XCTAssertNil(sync.lastSyncDate, "Settings would say it synced just now")
        XCTAssertNil(UserDefaults.standard.object(forKey: stampKey))
        XCTAssertFalse(sync.hasLoadedOnce)
        XCTAssertTrue(sync.hasCompletedInitialSync, "a first launch offline must not load for ever")
        XCTAssertEqual(sync.firstLoad, .failed)
    }

    func testADEV1326_theRecheckMakesTheFirstAttemptWhenNobodyDid() async throws {
        let sync = try unreachable()
        await sync.recheckFirstLoad()
        XCTAssertEqual(sync.firstLoad, .failed)
    }

    func testADEV1326_emptyIsBelievedOnlyOnceSomethingLoaded() {
        func state(loaded: Bool = false, syncing: Bool = false, attempted: Bool = true,
                   localOnly: Bool = false) -> FirstLoad {
            .state(hasLoaded: loaded, isSyncing: syncing, attempted: attempted, localOnly: localOnly)
        }
        XCTAssertEqual(state(), .failed)
        XCTAssertEqual(state(syncing: true), .loading, "trying again says so")
        XCTAssertEqual(state(attempted: false), .loading)
        XCTAssertEqual(state(loaded: true), .done)
        XCTAssertEqual(state(loaded: true, syncing: true), .done, "a refresh does not hide a real empty list")
        XCTAssertEqual(state(attempted: false, localOnly: true), .done, "no account, no server to load from")
    }

    /// The core's own shapes: a renamed key would otherwise read as a failed load for everyone.
    func testADEV1326_aStampFromAnOlderBuildIsNotBelievedOverTheCore() async throws {
        UserDefaults.standard.set(Date(), forKey: stampKey)
        let sync = try unreachable()
        await sync.recheckFirstLoad()
        XCTAssertFalse(sync.hasLoadedOnce, "older builds stamped passes that fetched nothing")
        XCTAssertEqual(sync.firstLoad, .failed)
    }

    func testADEV1326_theCoresAnswersDecode() async throws {
        let decoder = JSONDecoder()
        XCTAssertEqual(try decoder.decode(SyncPassAnswer.self, from: Data(#"{"fetched":true,"skipped":false,"delta":true}"#.utf8)),
                       SyncPassAnswer(fetched: true, skipped: false))
        let core = try CoreSearchFixture.session(seeding: [])
        let last = try await core.run(CoreCommand(kind: "outboxStats"), as: CoreLastPass.self)
        XCTAssertNil(last.lastSync)
    }

    func testADEV1326_theWordsExistInEveryLanguage() throws {
        for lang in ["en", "es", "fr", "de", "it", "ja", "ko", "nl", "pt", "ru", "zh-Hans", "zh-Hant"] {
            let path = try XCTUnwrap(Bundle.main.path(forResource: lang, ofType: "lproj"), lang)
            let bundle = try XCTUnwrap(Bundle(path: path))
            for key in ["empty.load_failed", "tasks.loading", "actions.retry"] {
                XCTAssertNotEqual(bundle.localizedString(forKey: key, value: nil, table: nil), key, "\(lang): \(key)")
            }
        }
    }
}
