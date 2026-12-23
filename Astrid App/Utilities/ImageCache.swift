import Foundation
import SwiftUI
import Combine

/// Coalesces simultaneous work for the same URL. A list can render the same person dozens of
/// times before the first network response returns; URL-keyed in-flight work ensures those rows
/// await one fetch instead of each starting their own (AITD-283).
@MainActor
final class URLLoadCoordinator<Value> {
    private var inFlight: [URL: _Concurrency.Task<Value?, Never>] = [:]

    /// Outstanding loads are pointless once nobody is left to receive them, so cancel them.
    ///
    /// This deinit is also load-bearing for the BUILD: with the synthesized one, Swift 6.3.3
    /// crashes in the optimizer (`EarlyPerfInliner` on `URLLoadCoordinator.deinit`) whenever this
    /// file is compiled with `-O`, which is every Release archive. Giving the deinit a body avoids
    /// the crashing path. Verified 2026-08-23 against `swiftc -O` for both the macOS and iOS
    /// targets; if that compiler bug is ever fixed, this is still correct code to keep.
    deinit {
        for task in inFlight.values { task.cancel() }
    }

    func load(for url: URL, operation: @escaping @MainActor () async -> Value?) async -> Value? {
        if let existing = inFlight[url] {
            return await existing.value
        }

        let task = _Concurrency.Task { @MainActor in
            await operation()
        }
        inFlight[url] = task
        let value = await task.value
        inFlight.removeValue(forKey: url)
        return value
    }
}

/// In-memory and disk image cache for fast loading
///
/// `nonisolated` (AITD-455): under the target's MainActor default this class was main-actor
/// isolated, so `getAsync` read the file and decoded the image on main. NSCache and
/// FileManager.default are thread-safe, the directory is a `let`, and the one counter is locked.
nonisolated final class ImageCache: @unchecked Sendable {
    static let shared = ImageCache()

    private let memoryCache = NSCache<NSURL, PlatformImage>()
    private let fileManager = FileManager.default
    private let cacheDirectory: URL

    /// Bytes written since the directory was last swept, and how many sweeps have run (tests).
    private let sweepLock = NSLock()
    private var bytesSinceSweep = 0
    private var sweeps = 0
    var sweepCount: Int { sweepLock.withLock { sweeps } }

    /// How much may be written before the directory is scanned again (AITD-455). Every store used
    /// to list and stat the whole directory; the cap is a budget, not an exact line, so it may run
    /// over by this much between sweeps.
    static let sweepEveryBytes = diskByteLimit / 10

    /// How much disk the image cache may occupy (AITD-345). The memory cache has always been
    /// bounded; the disk one only ever shrank on sign-out.
    static let diskByteLimit = 100 * 1024 * 1024

    private init() {
        // Setup memory cache limits
        memoryCache.countLimit = 100 // Max 100 images in memory
        memoryCache.totalCostLimit = 50 * 1024 * 1024 // 50 MB memory limit

        // Setup disk cache directory
        let cachesDirectory = fileManager.urls(for: .cachesDirectory, in: .userDomainMask).first!
        cacheDirectory = cachesDirectory.appendingPathComponent("ListImageCache", isDirectory: true)

        // Create cache directory if needed
        try? fileManager.createDirectory(at: cacheDirectory, withIntermediateDirectories: true)

        AppLog.debug("📦 [ImageCache] Initialized with cache directory: \(cacheDirectory.path)")

        // A cache that grew before the limit existed is the case to fix, so sweep at launch.
        enforceDiskLimit()
    }

    /// Memory only — no disk, no decode, safe to call during a SwiftUI body evaluation.
    ///
    /// The fast path `CachedImageLoader` uses. It used to call `get(url:)`, which reads and
    /// decodes from disk synchronously, so every memory miss did file I/O and an image decode
    /// inside a render pass (AITD-345).
    func memoryImage(for url: URL) -> PlatformImage? {
        memoryCache.object(forKey: url as NSURL)
    }

    /// Drop least-recently-used images until the disk cache is inside its budget.
    ///
    /// Same policy as the attachment cache — `FileCacheEviction`, written once and shared
    /// (AITD-344 built it for exactly this).
    func enforceDiskLimit(cap: Int = ImageCache.diskByteLimit) {
        sweepLock.lock()
        bytesSinceSweep = 0
        sweeps += 1
        sweepLock.unlock()
        let removed = FileCacheEviction.sweep(directory: cacheDirectory, cap: cap, fileManager: fileManager)
        guard removed > 0 else { return }
        AppLog.debug("🧹 [ImageCache] Evicted \(removed) images over the \(cap) byte cap")
    }

    /// Memory, then a SYNCHRONOUS disk read and decode.
    ///
    /// Deliberately kept for `UserImageCache.prepareForLaunch`, which warms exactly one avatar
    /// before the first My Tasks frame so the row does not visibly flip from initials to a photo
    /// (AITD-283). That is a considered trade of a single blocking read for a visual glitch.
    ///
    /// It is NOT the general path — `CachedImageLoader` uses `memoryImage(for:)` and then the
    /// async disk read, because doing this per image inside a render is what AITD-345 was about.
    /// `ImageCacheLoadPathTests` keeps it that way.
    /// WARNING: Only call from main thread to avoid "visual style disabled" warnings
    func get(url: URL) -> PlatformImage? {
        // Check memory cache first
        if let cached = memoryCache.object(forKey: url as NSURL) {
            AppLog.debug("✅ [ImageCache] Memory hit: \(url.lastPathComponent)")
            return cached
        }

        // Check disk cache
        let fileURL = diskCacheURL(for: url)
        if let data = try? Data(contentsOf: fileURL),
           let image = PlatformImage(data: data) {
            // Store in memory cache for next time
            remember(image, for: url)
            AppLog.debug("💾 [ImageCache] Disk hit: \(url.lastPathComponent)")
            return image
        }

        return nil
    }

    /// Memory, then the disk read and decode — OFF the main actor (`@concurrent`, AITD-455).
    ///
    /// This used to hop to `MainActor.run` to build the image, and because the class itself was
    /// main-actor isolated the file read happened there too. Decoding from data is thread-safe;
    /// on iOS the bitmap is also prepared here, so the first draw on main does not decode lazily.
    @concurrent func getAsync(url: URL) async -> PlatformImage? {
        // Check memory cache first (thread-safe)
        if let cached = memoryCache.object(forKey: url as NSURL) {
            AppLog.debug("✅ [ImageCache] Memory hit: \(url.lastPathComponent)")
            return cached
        }

        // Read data from disk on current thread (background-safe)
        let fileURL = diskCacheURL(for: url)
        guard let data = try? Data(contentsOf: fileURL) else {
            return nil
        }

        // A PARTIAL file is a miss, and goes (AITD-551). `PlatformImage(data:)` accepts a PNG from
        // its header alone, so half-written bytes surfaced later, as UIKit's "Error -17102
        // decompressing image -- possibly corrupt", once per row that read them.
        guard Self.isCompleteImage(data), let decoded = PlatformImage(data: data) else {
            try? FileManager.default.removeItem(at: fileURL)
            return nil
        }
        let image = Self.preparedForDisplay(decoded)
        remember(image, for: url)
        AppLog.debug("💾 [ImageCache] Disk hit: \(url.lastPathComponent)")
        return image
    }

    /// Whether `data` holds a whole image rather than the start of one (AITD-551).
    ///
    /// The TRAILER is the test, because nothing else notices: `UIImage(data:)` and ImageIO's
    /// `CGImageSourceGetStatusAtIndex` both read the header and call half a PNG complete. A PNG
    /// ends with its `IEND` chunk. Only PNG is checked: JPEGs legitimately carry bytes after their
    /// end marker, and a false "partial" would refetch that image on every read. The atomic write
    /// in `store` is what keeps every format whole; this catches a file left from before it.
    static func isCompleteImage(_ data: Data) -> Bool {
        guard data.starts(with: [0x89, 0x50, 0x4E, 0x47]) else { return !data.isEmpty }
        return data.suffix(12).starts(with: [0x00, 0x00, 0x00, 0x00, 0x49, 0x45, 0x4E, 0x44])
    }

    /// The image with its bitmap decoded, so the first draw on main does not decode lazily.
    ///
    /// A PALETTE image is drawn into an RGB bitmap instead (AITD-551). `preparingForDisplay()`
    /// cannot decompress an 8-bit colormap PNG — the agent avatars are exactly that — so it
    /// logged "Error -17102 decompressing image -- possibly corrupt" and returned nil, once per
    /// row that showed the avatar, and the image was left to decode lazily on main after all.
    /// The renderer is thread-safe, so this stays off the main actor with the rest of `getAsync`.
    static func preparedForDisplay(_ image: PlatformImage) -> PlatformImage {
        #if canImport(UIKit)
        if image.cgImage?.colorSpace?.model == .indexed {
            let format = UIGraphicsImageRendererFormat()
            format.scale = image.scale
            format.opaque = false
            return UIGraphicsImageRenderer(size: image.size, format: format).image { _ in
                image.draw(in: CGRect(origin: .zero, size: image.size))
            }
        }
        return image.preparingForDisplay() ?? image
        #else
        return image
        #endif
    }

    /// What an image costs NSCache: its decoded bitmap, not its file size (AITD-455).
    ///
    /// Without a cost every image counted as zero, so `totalCostLimit` never evicted anything —
    /// only the 100-image count did, however large those images were.
    static func decodedCost(of image: PlatformImage) -> Int {
        #if canImport(UIKit)
        if let cg = image.cgImage { return cg.bytesPerRow * cg.height }
        let pixels = image.size.width * image.scale * image.size.height * image.scale
        return Int(pixels) * 4
        #else
        if let rep = image.representations.first {
            return rep.pixelsWide * rep.pixelsHigh * 4
        }
        return Int(image.size.width * image.size.height) * 4
        #endif
    }

    private func remember(_ image: PlatformImage, for url: URL) {
        memoryCache.setObject(image, forKey: url as NSURL, cost: Self.decodedCost(of: image))
    }

    /// Store an image and the bytes it was decoded from.
    ///
    /// The BYTES are what goes to disk (AITD-345). This used to write `image.pngDataCompat()` —
    /// a lossless PNG re-encode of whatever came down, so a 200 KB JPEG avatar became a
    /// multi-megabyte PNG, and the encode ran on the main actor. The original response bytes are
    /// both smaller and free, and they are already in hand at the one call site.
    func store(_ data: Data, image: PlatformImage, for url: URL) {
        remember(image, for: url)
        // Atomic, so a row reading this URL from disk while it is written never sees half of it —
        // rows coalesce the fetch but each does its own disk read (AITD-551).
        try? data.write(to: diskCacheURL(for: url), options: .atomic)
        AppLog.debug("💾 [ImageCache] Cached: \(url.lastPathComponent) (\(data.count / 1024) KB)")

        // Sweep once enough has been written to matter, not after every store (AITD-455).
        sweepLock.lock()
        bytesSinceSweep += data.count
        let due = bytesSinceSweep >= Self.sweepEveryBytes
        sweepLock.unlock()
        if due { enforceDiskLimit() }
    }



    /// Clear all caches
    func clearCache() {
        memoryCache.removeAllObjects()
        try? fileManager.removeItem(at: cacheDirectory)
        try? fileManager.createDirectory(at: cacheDirectory, withIntermediateDirectories: true)
        AppLog.debug("🗑️ [ImageCache] Cache cleared")
    }

    /// Clear memory cache only (keeps disk cache for offline)
    /// Call this when app becomes active to refresh images from server
    func clearMemoryCache() {
        memoryCache.removeAllObjects()
        AppLog.debug("🗑️ [ImageCache] Memory cache cleared")
    }

    /// Remove a specific URL from cache
    func remove(url: URL) {
        memoryCache.removeObject(forKey: url as NSURL)
        let fileURL = diskCacheURL(for: url)
        try? fileManager.removeItem(at: fileURL)
        AppLog.debug("🗑️ [ImageCache] Removed: \(url.lastPathComponent)")
    }

    /// Clear all secure-files entries (user uploads that may have changed)
    func clearSecureFilesCache() {
        // Clear from memory - need to enumerate
        // Since NSCache doesn't support enumeration, clear all memory
        memoryCache.removeAllObjects()

        // Clear secure-files from disk
        if let files = try? fileManager.contentsOfDirectory(at: cacheDirectory, includingPropertiesForKeys: nil) {
            for file in files {
                if file.lastPathComponent.contains("api_secure-files") {
                    try? fileManager.removeItem(at: file)
                }
            }
        }
        AppLog.debug("🗑️ [ImageCache] Secure files cache cleared")
    }

    /// Get disk cache URL for a remote URL
    private func diskCacheURL(for url: URL) -> URL {
        let filename = url.absoluteString
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: ":", with: "_")
        return cacheDirectory.appendingPathComponent(filename)
    }
}

/// Async image loader with caching
@MainActor
class CachedImageLoader: ObservableObject {
    private static let loadCoordinator = URLLoadCoordinator<PlatformImage>()

    @Published var image: PlatformImage?
    @Published var isLoading = false

    /// NOT a `let`. A `@StateObject` lives as long as the view's identity, so a loader that owned
    /// its URL forever would ignore every later change — the list image you just picked, the avatar
    /// after a profile photo change, an assignee swapped on a row (Task 16f39f36).
    private var url: URL
    private var loadTask: _Concurrency.Task<Void, Never>?
    /// The session images are fetched on — the app's hardened one; a test passes a stub so a cache
    /// miss never opens a socket (AITD-534).
    private let session: URLSession

    init(url: URL, session: URLSession = AstridHTTP.session) {
        self.url = url
        self.session = session
    }

    /// Point the loader at `url` and fetch it.
    ///
    /// Re-pointing drops the previous picture rather than leaving it up: the old list's image under
    /// the new list's name is a worse answer than the placeholder for a moment.
    func load(url newURL: URL) {
        guard newURL != url else {
            if image == nil { load() }   // idempotent — a redraw must not blank what we already have
            return
        }
        loadTask?.cancel()
        url = newURL
        image = nil
        load()
    }

    /// No URL to show (the model's image was removed) — stop and fall back to the placeholder.
    func clear() {
        loadTask?.cancel()
        image = nil
        isLoading = false
    }

    func load() {
        // MEMORY only. Reading and decoding from disk here meant file I/O inside a SwiftUI
        // render on every memory miss; the disk check moved into the async task below (AITD-345).
        if let cached = ImageCache.shared.memoryImage(for: url) {
            self.image = cached
            return
        }

        // Load from network
        let requested = url          // a slow response for a URL we have since left must not land
        isLoading = true
        loadTask = _Concurrency.Task {
            // First check disk cache asynchronously (safe from background)
            if let cached = await ImageCache.shared.getAsync(url: requested) {
                guard !_Concurrency.Task.isCancelled, requested == self.url else { return }
                self.image = cached
                isLoading = false
                return
            }

            let session = self.session
            let loadedImage = await Self.loadCoordinator.load(for: requested) {
                do {
                    let data: Data

                    if SecureFilesURL.needsSession(requested) {
                        var request = URLRequest(url: requested)
                        // Add session cookie for authentication
                        if let sessionCookie = try? KeychainService.shared.getSessionCookie() {
                            request.setValue(sessionCookie, forHTTPHeaderField: "Cookie")
                        }
                        let (responseData, _) = try await session.data(for: request)
                        data = responseData
                    } else {
                        // Public URL, no auth needed
                        let (responseData, _) = try await session.data(from: requested)
                        data = responseData
                    }

                    // Create PlatformImage on main thread to avoid "visual style disabled" warning
                    guard let image = PlatformImage(data: data) else { return nil }
                    // Store the bytes we were served, not a PNG re-encode of them (AITD-345).
                    ImageCache.shared.store(data, image: image, for: requested)
                    return image
                } catch {
                    AppLog.debug("❌ [CachedImageLoader] Failed to load image: \(error)")
                    return nil
                }
            }
            // The shared request intentionally survives one row disappearing, but that row's
            // cancelled waiter must not paint the image after its URL was cleared or replaced.
            guard !_Concurrency.Task.isCancelled, requested == self.url else { return }
            if let loadedImage {
                self.image = loadedImage
            }
            isLoading = false
        }
    }

    func cancel() {
        loadTask?.cancel()
    }

    nonisolated deinit {
        loadTask?.cancel()
    }
}

/// Which image URLs are secure files, fetched with the session cookie rather than anonymously.
enum SecureFilesURL {
    /// Both `/api/v1/secure-files/` (what the app writes now) and `/api/secure-files/`: attachment
    /// URLs are persisted, so rows from before the v1 cutover hold the legacy form for good, and
    /// loading those anonymously would blank every pre-cutover image.
    nonisolated static func needsSession(_ url: URL) -> Bool {
        url.path.contains("/api/secure-files/") || url.path.contains("/api/v1/secure-files/")
    }
}

/// AI-agent endpoints serve SVGs, which PlatformImage cannot decode. Resolve known
/// agent slugs to bundled vector assets before starting a network image load.
enum AgentAvatarAsset {
    nonisolated static func assetName(for url: URL?) -> String? {
        guard let url else { return nil }
        let slug: String
        if url.path.hasPrefix("/api/v1/agent-icon/") {
            slug = url.lastPathComponent
        } else if url.path.hasPrefix("/images/ai-agents/") {
            // A custom OpenClaw agent's row names the static file, and only its SVG exists (ADEV-1138).
            slug = url.deletingPathExtension().lastPathComponent
        } else {
            return nil
        }
        guard let asset = User.brandImageAsset(forAgentSlug: slug) else { return nil }
        // Only claim the asset on a platform that actually ships it — the iOS catalog is on the
        // Mac target's exception list, so a name that resolves here can be missing there, and an
        // Image() of a missing name draws nothing at all where the placeholder would have drawn.
        return PlatformImage(named: asset) == nil ? nil : asset
    }
}

/// SwiftUI view for cached async images
struct CachedAsyncImage<Content: View, Placeholder: View>: View {
    let url: URL?
    @ViewBuilder let content: (Image) -> Content
    @ViewBuilder let placeholder: () -> Placeholder

    @StateObject private var loader: CachedImageLoader

    init(url: URL?, @ViewBuilder content: @escaping (Image) -> Content, @ViewBuilder placeholder: @escaping () -> Placeholder) {
        self.url = url
        self.content = content
        self.placeholder = placeholder

        if let url = url {
            _loader = StateObject(wrappedValue: CachedImageLoader(url: url))
        } else {
            _loader = StateObject(wrappedValue: CachedImageLoader(url: URL(string: "about:blank")!))
        }
    }

    var body: some View {
        Group {
            if let assetName = AgentAvatarAsset.assetName(for: url) {
                content(Image(assetName))
            } else if let image = loader.image {
                content(Image(platformImage: image))
            } else {
                placeholder()
            }
        }
        .onAppear {
            if let url, AgentAvatarAsset.assetName(for: url) == nil {
                loader.load(url: url)
            }
        }
        // The component follows its url rather than relying on ~25 call sites each remembering an
        // `.id(url)` — exactly one of them ever did, so a changed picture silently did not redraw
        // anywhere else (Task 16f39f36).
        .onChange(of: url) {
            if let url, AgentAvatarAsset.assetName(for: url) == nil {
                loader.load(url: url)
            } else {
                loader.clear()
            }
        }
        .onDisappear {
            loader.cancel()
        }
    }
}

// Convenience initializer matching AsyncImage API
extension CachedAsyncImage where Content == Image, Placeholder == Color {
    init(url: URL?) {
        self.init(
            url: url,
            content: { $0 },
            placeholder: { Color.gray.opacity(0.3) }
        )
    }
}
