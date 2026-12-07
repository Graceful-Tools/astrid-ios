import CryptoKit
import Foundation

// MARK: - Empathy-state art (ADEV-127)
//
// The octopus acting out a board column's state, in five metaphors (race, wall, chef, garden,
// hike). The hi-fi frames live on the server (`GET /api/v1/empathy-art`, astrid-web ADEV-142) and
// are fetched quietly when the device is idle on an unmetered connection. The built-in character
// stays the default: a frame is drawn only once its whole metaphor is on disk, so nothing waits
// on the network and a board never mixes hi-fi and built-in art across its columns.
//
// The rotation and column rules are a cross-platform contract: astrid-web
// `contracts/fixtures/empathy-art.json`, copied into `Astrid AppTests/Tests/Fixtures/`.

/// A board column's state, as the art names it.
nonisolated enum EmpathyArtState: String, CaseIterable, Sendable {
    case inbox, ready, doing, waiting, done
    /// A testing or experimenting column someone added: Astrid deciding, A or B (ADEV-604).
    case deciding

    /// What must be on disk before a metaphor is drawn at all: the five states the art has always
    /// had. A later state is drawn once it is there and is the built-in character until then, so a
    /// server without it never costs a board its hi-fi art.
    static let required: [EmpathyArtState] = [.inbox, .ready, .doing, .waiting, .done]
}

nonisolated enum EmpathyArt {
    /// The server's metaphors, in its order — the order the rotation indexes into. A cached
    /// manifest's list wins; this is only the fallback the fixture pins.
    static let defaultMetaphors = ["race", "wall", "chef", "garden", "hike"]

    /// How often an idle device asks the server whether the art changed.
    static let recheckInterval: TimeInterval = 12 * 60 * 60

    /// FNV-1a 32 over the UTF-8 bytes — the hash the server's rule uses.
    static func fnv1a32(_ text: String) -> UInt32 {
        var hash: UInt32 = 2_166_136_261
        for byte in text.utf8 {
            hash ^= UInt32(byte)
            hash = hash &* 16_777_619
        }
        return hash
    }

    /// Whole UTC days since 1970 — the day turns over at 00:00 UTC on every client.
    static func daysSinceEpochUTC(_ date: Date) -> Int {
        Int((date.timeIntervalSince1970 * 1000 / 86_400_000).rounded(.down))
    }

    /// Today's metaphor for a list: `metaphors[(fnv1a32(listId) + days) % count]`, summed in 64
    /// bits so it never wraps the way a 32-bit sum would.
    static func metaphor(listId: String, at date: Date, metaphors: [String]) -> String? {
        guard !metaphors.isEmpty else { return nil }
        let sum = Int64(fnv1a32(listId)) + Int64(daysSinceEpochUTC(date))
        let index = Int(((sum % Int64(metaphors.count)) + Int64(metaphors.count)) % Int64(metaphors.count))
        return metaphors[index]
    }

    /// The fixture's column rule: Done wins, Inbox is no role, ready/doing/waiting are
    /// themselves. A column someone added shows Astrid deciding when its name (or, without one,
    /// its role) reads as testing or experimenting, and has no art otherwise (ADEV-604). The
    /// built-in columns never change: Jon, 2026-12-06, "the existing board images are great".
    static func state(completed: Bool, statusRole: String?, name: String? = nil) -> EmpathyArtState? {
        if completed { return .done }
        guard let statusRole else { return .inbox }
        switch statusRole {
        case "ready": return .ready
        case "doing": return .doing
        case "waiting": return .waiting
        default:
            return isDecidingColumnName(name) || isDecidingColumnName(statusRole) ? .deciding : nil
        }
    }

    /// Whether a column someone added is a testing or experimenting one (ADEV-604). Jon,
    /// 2026-12-06: "the art can be in any column named experiment or testing … don't be so rigid".
    /// A loose match on words, as web's `isDecidingColumnName`: a word starting "test",
    /// "experiment" or "trial", the word "qa", or A/B ("ab", or "a" then "b").
    static func isDecidingColumnName(_ name: String?) -> Bool {
        guard let name else { return false }
        let words = name.lowercased()
            .components(separatedBy: CharacterSet.alphanumerics.inverted)
            .filter { !$0.isEmpty }
        return words.indices.contains { i in
            let word = words[i]
            return word.hasPrefix("test") || word.hasPrefix("experiment") || word.hasPrefix("trial")
                || word == "qa" || word == "ab"
                || (word == "a" && i + 1 < words.count && words[i + 1] == "b")
        }
    }

    /// The same rule for a board column, whose id is its role and whose name is what the board
    /// calls it.
    static func state(for column: ProjectBoardColumn) -> EmpathyArtState? {
        switch column.kind {
        case .done: return .done
        case .inbox: return .inbox
        case .status: return state(completed: false, statusRole: column.id, name: column.name)
        }
    }

    /// The art is Astrid's octopus, so only a build showing Astrid's own character may draw it —
    /// a partner's board showing our mascot is the leak `Brand.characterImage` exists to stop.
    static func brandMayShow(characterImage: String?) -> Bool {
        characterImage == Brand.astridCharacterAsset
    }

    /// "Downtime": Wi-Fi or Ethernet, and not Low Data Mode. Never spend someone's cellular plan
    /// on art the app does not need.
    static func isIdleNetwork(type: NetworkMonitor.ConnectionType, constrained: Bool) -> Bool {
        guard !constrained else { return false }
        return type == .wifi || type == .ethernet
    }

    /// A check is due every `recheckInterval`, or at once when frames the store had are gone
    /// (ADEV-547). The frames live in Caches, which iOS purges under storage pressure; throttled
    /// to 12 hours, the board showed the built-in art until the next check.
    /// A frame that will not download must not cost a manifest request on every sync pass.
    static func isDue(lastChecked: Date?, now: Date, missingFrames: Bool = false) -> Bool {
        guard let lastChecked else { return true }
        let elapsed = now.timeIntervalSince(lastChecked)
        return elapsed >= (missingFrames ? missingFramesRetryInterval : recheckInterval)
    }

    /// How soon a store with missing frames asks again (ADEV-547).
    static let missingFramesRetryInterval: TimeInterval = 10 * 60
}

// MARK: - Moving markers (ADEV-604)

/// A frame's state marker that moves: Inbox's bulb blinks, Doing's gear turns, Waiting's hourglass
/// runs through its sand and turns over. The column draws the frame without its marker and lays
/// the marker's 3D sprites in the square the still frame has it painted in.
nonisolated enum EmpathyMarkerKind: String, Sendable {
    case bulb, gear, hourglass
}

/// Where a marker sits, as fractions of the frame's side, from its top-left corner.
nonisolated struct EmpathyMarkerBox: Codable, Equatable, Sendable {
    let left: Double
    let top: Double
    let size: Double
}

/// How each marker moves, from the wall clock so every marker on screen keeps the same time, in
/// step with web (`.empathy-marker-*` in astrid-web `styles/components.css`).
nonisolated enum EmpathyMarkerMotion {
    /// One gear turn, as the column header's gear (`BoardColumnSymbolView.secondsPerTurn`).
    static let gearSecondsPerTurn: Double = 8
    static let hourglassCycle: Double = 5
    static let bulbCycle: Double = 4

    private static func phase(_ date: Date, _ cycle: Double) -> Double {
        date.timeIntervalSince1970.truncatingRemainder(dividingBy: cycle) / cycle
    }

    static func gearAngle(at date: Date) -> Double { phase(date, gearSecondsPerTurn) * 360 }

    /// Which hourglass sprite shows and how far it has turned over. Sprites are named in the
    /// manifest's order: 0 half (the still pose), 1 full, 2 empty. Full, half, run through, then
    /// it turns over, and run through upside down is full again, so the loop has no jump.
    struct HourglassPose: Equatable {
        let sprite: Int
        let degrees: Double
    }

    static func hourglass(at date: Date) -> HourglassPose {
        let p = phase(date, hourglassCycle)
        let sprite = p < 0.255 ? 1 : p < 0.495 ? 0 : 2
        let turn = min(max((p - 0.78) / 0.18, 0), 1)
        return HourglassPose(sprite: sprite, degrees: turn * turn * (3 - 2 * turn) * 180)
    }

    /// The unlit bulb's opacity over the lit one: lit, then a double flicker off and back.
    static func bulbOffOpacity(at date: Date) -> Double {
        // Percent of the cycle, as web's `@keyframes empathy-bulb-off` writes them.
        let p = phase(date, bulbCycle) * 100
        let keys: [(Double, Double)] = [(0, 0), (74, 0), (76, 1), (80, 1), (82, 0),
                                        (85, 0), (87, 1), (91, 1), (93, 0), (100, 0)]
        guard let upper = keys.firstIndex(where: { $0.0 >= p }), upper > 0 else { return 0 }
        let (x0, y0) = keys[upper - 1], (x1, y1) = keys[upper]
        return x1 == x0 ? y1 : y0 + (y1 - y0) * (p - x0) / (x1 - x0)
    }
}

// MARK: - Wire shape

/// `GET /api/v1/empathy-art` (astrid-web `docs/API_CONTRACT.md`).
nonisolated struct EmpathyArtManifest: Codable, Equatable, Sendable {
    struct File: Codable, Equatable, Sendable {
        let url: String
        let sha256: String
        let bytes: Int
    }

    struct Frame: Codable, Equatable, Sendable {
        let metaphor: String
        let state: String
        let url: String
        let sha256: String
        let bytes: Int
        /// The marker painted in this frame, when it is one that moves (ADEV-604).
        var marker: String? = nil
        /// The same frame with no marker, to draw the moving one over.
        var bare: File? = nil
    }

    /// The moving markers (ADEV-604). Absent from an older server, which leaves every frame still.
    struct Markers: Codable, Equatable, Sendable {
        struct Sprite: Codable, Equatable, Sendable {
            let name: String
            let url: String
            let sha256: String
            let bytes: Int
        }

        let box: EmpathyMarkerBox
        /// Each marker's sprites by name, the first being the still pose painted into the frame.
        let sprites: [String: [String]]
        let files: [Sprite]
    }

    let version: Int
    let revision: String
    let metaphors: [String]
    let states: [String]
    let frames: [Frame]
    var markers: Markers? = nil

    /// The manifest version this client understands. A newer one is ignored and the built-in
    /// art stays, rather than guessing at a shape that changed.
    static let supportedVersion = 1
    var isSupported: Bool { version == Self.supportedVersion }
}

// MARK: - On-disk store

/// The cached frames and the manifest they came from, in Caches (the system may purge it; the
/// built-in art is the fallback, so that costs nothing). Its own directory rather than
/// `ImageCache`, whose LRU sweep would evict a set piecemeal.
nonisolated final class EmpathyArtStore: @unchecked Sendable {
    let directory: URL
    private let fileManager = FileManager.default
    private let lock = NSLock()
    private var cachedManifest: EmpathyArtManifest?

    init(directory: URL) {
        self.directory = directory
        try? fileManager.createDirectory(at: directory, withIntermediateDirectories: true)
        cachedManifest = (try? Data(contentsOf: manifestURL))
            .flatMap { try? JSONDecoder().decode(EmpathyArtManifest.self, from: $0) }
    }

    static func defaultDirectory() -> URL {
        let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first!
        return caches.appendingPathComponent("EmpathyArt", isDirectory: true)
    }

    private var manifestURL: URL { directory.appendingPathComponent("manifest.json") }

    private func frameURL(metaphor: String, state: EmpathyArtState) -> URL {
        // Names come from the server; keep them to a safe file name.
        let safe = metaphor.filter { $0.isLetter || $0.isNumber || $0 == "-" }
        return directory.appendingPathComponent("\(safe)-\(state.rawValue).img")
    }

    private func checksumURL(metaphor: String, state: EmpathyArtState) -> URL {
        frameURL(metaphor: metaphor, state: state).appendingPathExtension("sha256")
    }

    /// The frame with no marker (ADEV-604), beside the frame.
    private func bareURL(metaphor: String, state: EmpathyArtState) -> URL {
        let safe = metaphor.filter { $0.isLetter || $0.isNumber || $0 == "-" }
        return directory.appendingPathComponent("\(safe)-\(state.rawValue)-bare.img")
    }

    /// A moving marker's sprite (ADEV-604).
    private func spriteURL(name: String) -> URL {
        let safe = name.filter { $0.isLetter || $0.isNumber || $0 == "-" }
        return directory.appendingPathComponent("marker-\(safe).img")
    }

    private func has(_ url: URL, sha256: String) -> Bool {
        guard let stored = try? String(contentsOf: url.appendingPathExtension("sha256"), encoding: .utf8)
        else { return false }
        return stored == sha256.lowercased() && fileManager.fileExists(atPath: url.path)
    }

    private func save(_ data: Data, to url: URL, sha256: String) -> Bool {
        guard Self.sha256Hex(data) == sha256.lowercased() else { return false }
        do {
            try data.write(to: url, options: .atomic)
            try sha256.lowercased().write(to: url.appendingPathExtension("sha256"), atomically: true, encoding: .utf8)
            return true
        } catch {
            return false
        }
    }

    func hasBare(metaphor: String, state: EmpathyArtState, sha256: String) -> Bool {
        has(bareURL(metaphor: metaphor, state: state), sha256: sha256)
    }

    @discardableResult
    func saveBare(_ data: Data, metaphor: String, state: EmpathyArtState, sha256: String) -> Bool {
        save(data, to: bareURL(metaphor: metaphor, state: state), sha256: sha256)
    }

    func bareData(metaphor: String, state: EmpathyArtState) -> Data? {
        try? Data(contentsOf: bareURL(metaphor: metaphor, state: state))
    }

    func hasSprite(name: String, sha256: String) -> Bool { has(spriteURL(name: name), sha256: sha256) }

    @discardableResult
    func saveSprite(_ data: Data, name: String, sha256: String) -> Bool {
        save(data, to: spriteURL(name: name), sha256: sha256)
    }

    func spriteData(name: String) -> Data? { try? Data(contentsOf: spriteURL(name: name)) }

    /// How this frame's marker moves, when it does and everything to draw it is on disk: the
    /// bare frame and every sprite. Nil draws the still frame, marker painted in.
    func movingMarker(metaphor: String, state: EmpathyArtState) -> (kind: EmpathyMarkerKind, box: EmpathyMarkerBox, sprites: [String])? {
        guard let manifest, let markers = manifest.markers,
              let frame = manifest.frames.first(where: { $0.metaphor == metaphor && $0.state == state.rawValue }),
              let kind = frame.marker.flatMap(EmpathyMarkerKind.init(rawValue:)), frame.bare != nil,
              let sprites = markers.sprites[kind.rawValue], !sprites.isEmpty,
              fileManager.fileExists(atPath: bareURL(metaphor: metaphor, state: state).path),
              sprites.allSatisfy({ fileManager.fileExists(atPath: spriteURL(name: $0).path) })
        else { return nil }
        return (kind, markers.box, sprites)
    }

    /// This state's frame is on disk.
    func hasFrame(metaphor: String, state: EmpathyArtState) -> Bool {
        fileManager.fileExists(atPath: frameURL(metaphor: metaphor, state: state).path)
    }

    static func sha256Hex(_ data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    var manifest: EmpathyArtManifest? { lock.withLock { cachedManifest } }
    var metaphors: [String] { manifest?.metaphors ?? [] }
    var revision: String? { manifest?.revision }

    func saveManifest(_ manifest: EmpathyArtManifest) {
        guard let data = try? JSONEncoder().encode(manifest) else { return }
        try? data.write(to: manifestURL, options: .atomic)
        lock.withLock { cachedManifest = manifest }
    }

    /// Is this exact frame (by checksum) already on disk?
    func has(metaphor: String, state: EmpathyArtState, sha256: String) -> Bool {
        guard let stored = try? String(contentsOf: checksumURL(metaphor: metaphor, state: state), encoding: .utf8)
        else { return false }
        return stored == sha256.lowercased() && fileManager.fileExists(atPath: frameURL(metaphor: metaphor, state: state).path)
    }

    /// Keep a downloaded frame only when it is the bytes the manifest promised.
    @discardableResult
    func save(_ data: Data, metaphor: String, state: EmpathyArtState, sha256: String) -> Bool {
        guard Self.sha256Hex(data) == sha256.lowercased() else { return false }
        do {
            try data.write(to: frameURL(metaphor: metaphor, state: state), options: .atomic)
            try sha256.lowercased().write(to: checksumURL(metaphor: metaphor, state: state),
                                          atomically: true, encoding: .utf8)
            return true
        } catch {
            return false
        }
    }

    func frameData(metaphor: String, state: EmpathyArtState) -> Data? {
        try? Data(contentsOf: frameURL(metaphor: metaphor, state: state))
    }

    /// Every state this metaphor needs is on disk — the condition for drawing any of them. A
    /// later state (deciding) is not required, so a server without it keeps the rest.
    func isComplete(metaphor: String) -> Bool {
        EmpathyArtState.required.allSatisfy {
            fileManager.fileExists(atPath: frameURL(metaphor: metaphor, state: $0).path)
        }
    }

    /// The manifest names a metaphor whose frames are not all on disk any more: fetched once,
    /// then purged with Caches (ADEV-547). A store that never fetched anything is not missing
    /// frames; the throttle decides when it first asks.
    var isMissingFrames: Bool {
        metaphors.contains { !isComplete(metaphor: $0) }
    }

    func removeAll() {
        try? fileManager.removeItem(at: directory)
        try? fileManager.createDirectory(at: directory, withIntermediateDirectories: true)
        lock.withLock { cachedManifest = nil }
    }
}
