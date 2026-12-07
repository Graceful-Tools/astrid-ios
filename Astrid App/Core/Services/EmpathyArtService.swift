import Combine
import Foundation
#if canImport(UIKit)
import UIKit
#else
import AppKit
#endif

/// The hi-fi empathy-state art (ADEV-127): fetched in downtime, drawn only once cached.
///
/// Jon, 2026-11-19: *"don't make it so we need the high-fi version by default. The current image
/// … is fine for built-in and download, but these versions are great to pull during downtime so
/// future use can see them … for different lists rotating through daily."*
///
/// So: after a successful sync, on Wi-Fi/Ethernet outside Low Data Mode and at most every
/// `EmpathyArt.recheckInterval`, ask `GET /api/v1/empathy-art` for the manifest and download any
/// frame whose checksum is not already on disk. A board column asks `frame(listId:column:)`,
/// which answers from memory only — never the network, never a synchronous disk read in a body —
/// and nil until today's metaphor for that list is fully on disk. Nil means the built-in
/// character, exactly as before.
@MainActor
final class EmpathyArtService: ObservableObject {
    static let shared = EmpathyArtService()

    let store: EmpathyArtStore
    private let defaults: UserDefaults
    private let mayShow: Bool
    private static let lastCheckedKey = "EmpathyArt.lastChecked.v1"

    /// Decoded frames. A 1024² frame is ~4 MB decoded, so only a handful are kept: a board's
    /// columns, each one still or bare.
    private let memory: NSCache<NSString, PlatformImage> = {
        let cache = NSCache<NSString, PlatformImage>()
        cache.countLimit = 16
        return cache
    }()
    /// The marker sprites (ADEV-604): six small images every board shares, kept.
    private var sprites: [String: PlatformImage] = [:]
    private var loading: Set<String> = []
    /// Metaphors whose every required frame is on disk, so a body never stats files.
    private var completeMetaphors: Set<String> = []
    /// "<metaphor>-<state>" for every frame on disk, so a later state (deciding) is drawn only
    /// once it is there.
    private var framesOnDisk: Set<String> = []
    /// "<metaphor>-<state>" whose marker can move: its bare frame and sprites are on disk.
    private var movingMarkers: [String: (kind: EmpathyMarkerKind, box: EmpathyMarkerBox, sprites: [String])] = [:]
    private var isPrefetching = false

    /// Bumped when a frame lands in memory or the set changes, so observing views redraw.
    @Published private(set) var generation = 0

    init(store: EmpathyArtStore = EmpathyArtStore(directory: EmpathyArtStore.defaultDirectory()),
         defaults: UserDefaults = .standard,
         mayShow: Bool = EmpathyArt.brandMayShow(characterImage: Brand.characterImage)) {
        self.store = store
        self.defaults = defaults
        self.mayShow = mayShow
        refreshCompleteness()
    }

    // MARK: - Drawing

    /// This column's art today, or nil for the built-in character: the frame, and when its marker
    /// moves (Inbox's bulb, Doing's gear, Waiting's hourglass, ADEV-604), the frame without it and
    /// the marker's sprites to animate in its place. Answers from memory only; nil while loading.
    func art(listId: String?, column: ProjectBoardColumn, now: Date = Date()) -> EmpathyColumnArt? {
        guard mayShow, let listId, let state = EmpathyArt.state(for: column),
              let metaphor = EmpathyArt.metaphor(listId: listId, at: now, metaphors: store.metaphors),
              completeMetaphors.contains(metaphor) else { return nil }
        let key = "\(metaphor)-\(state.rawValue)"
        guard framesOnDisk.contains(key) else { return nil }
        let store = store
        if let moving = movingMarkers[key] {
            let bare = image(key + "-bare") { store.bareData(metaphor: metaphor, state: state) }
            let images = moving.sprites.map { name in sprite(name) { store.spriteData(name: name) } }
            guard let bare else { return nil }
            let loaded = images.compactMap { $0 }
            guard loaded.count == images.count else { return nil }
            return EmpathyColumnArt(image: bare, marker: EmpathyMarkerArt(kind: moving.kind, box: moving.box, sprites: loaded))
        }
        return image(key) { store.frameData(metaphor: metaphor, state: state) }
            .map { EmpathyColumnArt(image: $0, marker: nil) }
    }

    /// The still frame, marker painted in, for this column today.
    func frame(listId: String?, column: ProjectBoardColumn, now: Date = Date()) -> PlatformImage? {
        guard mayShow, let listId, let state = EmpathyArt.state(for: column),
              let metaphor = EmpathyArt.metaphor(listId: listId, at: now, metaphors: store.metaphors),
              completeMetaphors.contains(metaphor) else { return nil }
        let key = "\(metaphor)-\(state.rawValue)"
        guard framesOnDisk.contains(key) else { return nil }
        let store = store
        return image(key) { store.frameData(metaphor: metaphor, state: state) }
    }

    private func image(_ key: String, read: @escaping @Sendable () -> Data?) -> PlatformImage? {
        if let image = memory.object(forKey: key as NSString) { return image }
        load(key, read: read) { [weak self] image in self?.memory.setObject(image, forKey: key as NSString) }
        return nil
    }

    private func sprite(_ name: String, read: @escaping @Sendable () -> Data?) -> PlatformImage? {
        let key = "marker-\(name)"
        if let image = sprites[key] { return image }
        load(key, read: read) { [weak self] image in self?.sprites[key] = image }
        return nil
    }

    private func load(_ key: String, read: @escaping @Sendable () -> Data?, keep: @escaping (PlatformImage) -> Void) {
        guard !loading.contains(key) else { return }
        loading.insert(key)
        _Concurrency.Task {
            let image = await Self.decode(read)
            loading.remove(key)
            guard let image else { return }
            keep(image)
            generation += 1
        }
    }

    @concurrent
    private nonisolated static func decode(_ read: @Sendable () -> Data?) async -> PlatformImage? {
        read().flatMap { PlatformImage(data: $0) }
    }

    private func refreshCompleteness() {
        completeMetaphors = Set(store.metaphors.filter { store.isComplete(metaphor: $0) })
        var onDisk: Set<String> = []
        var moving: [String: (kind: EmpathyMarkerKind, box: EmpathyMarkerBox, sprites: [String])] = [:]
        for metaphor in completeMetaphors {
            for state in EmpathyArtState.allCases where store.hasFrame(metaphor: metaphor, state: state) {
                onDisk.insert("\(metaphor)-\(state.rawValue)")
                if let marker = store.movingMarker(metaphor: metaphor, state: state) {
                    moving["\(metaphor)-\(state.rawValue)"] = marker
                }
            }
        }
        framesOnDisk = onDisk
        movingMarkers = moving
    }

    // MARK: - Downtime fetch

    /// Fetch the art if the device is idle on an unmetered network and a check is due. Safe to
    /// call often; it returns at once when there is nothing to do.
    func prefetchIfIdle(now: Date = Date()) async {
        guard mayShow, !isPrefetching else { return }
        let network = NetworkMonitor.shared
        guard network.isConnected,
              EmpathyArt.isIdleNetwork(type: network.connectionType, constrained: network.isConstrained),
              EmpathyArt.isDue(lastChecked: defaults.object(forKey: Self.lastCheckedKey) as? Date, now: now,
                               missingFrames: store.isMissingFrames)
        else { return }

        isPrefetching = true
        defer { isPrefetching = false }
        do {
            let manifest = try await AstridAPIClient.shared.getEmpathyArtManifest()
            defaults.set(now, forKey: Self.lastCheckedKey)
            guard manifest.isSupported else { return }
            let fetched = await Self.download(manifest, into: store)
            store.saveManifest(manifest)
            refreshCompleteness()
            memory.removeAllObjects()
            sprites = [:]
            generation += 1
            AppLog.debug("🎨 [EmpathyArt] revision \(manifest.revision.prefix(8)): \(fetched) new frames")
        } catch {
            // An older server has no such route; the built-in art stays. Try again next interval.
            defaults.set(now, forKey: Self.lastCheckedKey)
            AppLog.debug("🎨 [EmpathyArt] manifest unavailable: \(error)")
        }
    }

    /// Download every frame not already on disk, one at a time at low priority.
    @concurrent
    private nonisolated static func download(_ manifest: EmpathyArtManifest,
                                             into store: EmpathyArtStore) async -> Int {
        var fetched = 0
        for frame in manifest.frames {
            guard let state = EmpathyArtState(rawValue: frame.state),
                  !store.has(metaphor: frame.metaphor, state: state, sha256: frame.sha256),
                  let url = try? AstridHTTP.remoteURL(frame.url), url.scheme == "https"
            else { continue }
            guard let (data, response) = try? await AstridHTTP.session.data(from: url),
                  (response as? HTTPURLResponse)?.statusCode == 200
            else { continue }
            if store.save(data, metaphor: frame.metaphor, state: state, sha256: frame.sha256) { fetched += 1 }
        }
        // The moving markers (ADEV-604): each such frame's bare copy, and the sprites.
        for frame in manifest.frames {
            guard let bare = frame.bare, let state = EmpathyArtState(rawValue: frame.state),
                  !store.hasBare(metaphor: frame.metaphor, state: state, sha256: bare.sha256),
                  let data = await fetch(bare.url)
            else { continue }
            if store.saveBare(data, metaphor: frame.metaphor, state: state, sha256: bare.sha256) { fetched += 1 }
        }
        for sprite in manifest.markers?.files ?? [] {
            guard !store.hasSprite(name: sprite.name, sha256: sprite.sha256), let data = await fetch(sprite.url)
            else { continue }
            if store.saveSprite(data, name: sprite.name, sha256: sprite.sha256) { fetched += 1 }
        }
        return fetched
    }

    @concurrent
    private nonisolated static func fetch(_ address: String) async -> Data? {
        guard let url = try? AstridHTTP.remoteURL(address), url.scheme == "https",
              let (data, response) = try? await AstridHTTP.session.data(from: url),
              (response as? HTTPURLResponse)?.statusCode == 200
        else { return nil }
        return data
    }

    // MARK: - Sign-out

    /// The art came from the server being left; a server switch must not carry it over.
    func clear() {
        store.removeAll()
        defaults.removeObject(forKey: Self.lastCheckedKey)
        memory.removeAllObjects()
        sprites = [:]
        completeMetaphors = []
        framesOnDisk = []
        movingMarkers = [:]
        generation += 1
    }
}

/// A board column's hi-fi art (ADEV-604): the frame to draw and, when its marker moves, the
/// marker to animate over it. With a marker, `image` is the frame without one.
struct EmpathyColumnArt {
    let image: PlatformImage
    let marker: EmpathyMarkerArt?
}

/// A moving marker, ready to draw: where it sits and its decoded sprites, the first being the
/// still pose (what reduced motion shows).
struct EmpathyMarkerArt {
    let kind: EmpathyMarkerKind
    let box: EmpathyMarkerBox
    let sprites: [PlatformImage]
}
