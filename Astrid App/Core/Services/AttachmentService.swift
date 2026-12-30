import Foundation
#if canImport(UIKit)
import UIKit
#endif
#if canImport(AppKit)
import AppKit   // PlatformImage is NSImage on macOS — the thumbnail seed decodes one (AITD-308)
#endif
import UniformTypeIdentifiers
import Combine

@MainActor
class AttachmentService: ObservableObject {
    static let shared = AttachmentService()

    @Published var isUploading = false
    @Published var uploadProgress: Double = 0
    @Published var errorMessage: String?
    @Published var pendingUploads: [String: PendingAttachment] = [:]  // tempFileId -> PendingAttachment

    private let fileManager = FileManager.default
    private let cacheDirectory: URL  // For pending uploads
    /// Downloaded/viewed attachments: bounded, LRU-evicted (AITD-344).
    private let downloadCache: DownloadedAttachmentCache

    // Map temp fileIds to real fileIds after upload
    private var fileIdMapping: [String: String] = [:]

    /// Every request this service makes goes through `session` — or, for the large-file Blob PUT
    /// that reports progress, a session built on `blobConfiguration` — reads its cookie from
    /// `keychain`, and persists pending uploads to `defaults` (AITD-535). Tests pass the stub's
    /// session and configuration, a scratch keychain, a temp `cachesDirectory` and a suite, so
    /// nothing reaches the server or the host app's session, caches and defaults.
    private let session: URLSession
    private let blobConfiguration: URLSessionConfiguration
    private let keychain: KeychainService
    private let defaults: UserDefaults

    init(session: URLSession = AstridHTTP.session, blobConfiguration: URLSessionConfiguration = .default,
         keychain: KeychainService = .shared, cachesDirectory: URL? = nil,
         defaults: UserDefaults = .standard) {
        self.session = session
        self.blobConfiguration = blobConfiguration
        self.keychain = keychain
        self.defaults = defaults
        // Setup local cache directory for pending attachments
        let cachesDirectory = cachesDirectory
            ?? fileManager.urls(for: .cachesDirectory, in: .userDomainMask).first!
        cacheDirectory = cachesDirectory.appendingPathComponent("PendingAttachments", isDirectory: true)
        let downloadCacheDirectory = cachesDirectory.appendingPathComponent("DownloadedAttachments", isDirectory: true)
        downloadCache = DownloadedAttachmentCache(
            directory: downloadCacheDirectory,
            previewRoot: FileManager.default.temporaryDirectory
                .appendingPathComponent("AstridPreview", isDirectory: true))

        // Create cache directories if needed
        try? fileManager.createDirectory(at: cacheDirectory, withIntermediateDirectories: true)

        AppLog.debug("📦 [AttachmentService] Pending cache: \(cacheDirectory.path)")
        AppLog.debug("📦 [AttachmentService] Download cache: \(downloadCacheDirectory.path)")

        // Load any pending uploads from previous session. Queued uploads are astrid-core's to
        // send; `AppCore.networkRestored` wakes them when the connection returns.
        loadPendingUploads()
    }

    // MARK: - Local File Cache

    /// Save file locally and return temp fileId immediately
    /// Upload happens asynchronously in background
    /// Save file locally and upload in background. Accepts a generic context dict.
    func saveLocallyAndUploadAsync(
        fileData: Data,
        fileName: String,
        mimeType: String,
        context: [String: String]
    ) -> String {
        let tempFileId = "temp_\(UUID().uuidString)"
        let localPath = cacheDirectory.appendingPathComponent(tempFileId).path

        // Save file locally
        do {
            try fileData.write(to: URL(fileURLWithPath: localPath))
            AppLog.debug("💾 [AttachmentService] Saved file locally: \(tempFileId) (\(fileData.count) bytes)")
        } catch {
            AppLog.debug("❌ [AttachmentService] Failed to save file locally: \(error)")
            return tempFileId
        }

        // Create pending attachment record
        let pending = PendingAttachment(
            tempFileId: tempFileId,
            localPath: localPath,
            fileName: fileName,
            mimeType: mimeType,
            fileSize: fileData.count,
            uploadContext: context,
            realFileId: nil,
            uploadStatus: .pending
        )

        pendingUploads[tempFileId] = pending
        savePendingUploads()

        // Seed the thumbnail with the bytes we are ALREADY holding (AITD-308).
        //
        // Two things were paying for not doing this. The compose surface drops its copy of the
        // bytes when the comment posts, so the new bubble asked an empty cache, drew a grey
        // placeholder, and re-read the same file off disk asynchronously. And `recordOutboxUpload`
        // aliases temp→real, but `ThumbnailCache.alias` copies only what is there — so an upload
        // that finished before the bubble's own load aliased NOTHING, and the server's copy of the
        // comment made us download an image we had just uploaded.
        //
        // Here rather than in a view because every compose path funnels through this call: the Mac
        // paperclip and ⌘V paste, the iOS picker, and chat.
        if mimeType.lowercased().hasPrefix("image/"), let image = PlatformImage(data: fileData) {
            ThumbnailCache.shared.set(image, for: tempFileId)
        }

        // No upload starts here: the comment/chat compose path builds an Outbox
        // upload→comment dependency chain from this pending record, so the Outbox
        // owns the upload. The local save + pending record above still happen so
        // the optimistic thumbnail shows and the chain can read
        // localPath/fileName/mimeType/context.
        return tempFileId
    }

    /// Record a temp→real fileId mapping produced by the Outbox upload handler so
    /// thumbnail display (getRealFileId) and any legacy resolver path see it.
    /// Mirrors the legacy completion side effects: thumbnail alias + the
    /// `.attachmentUploadCompleted` notification (any waiter resolves).
    func recordOutboxUpload(tempFileId: String, realFileId: String) {
        fileIdMapping[tempFileId] = realFileId
        if var pending = pendingUploads[tempFileId] {
            pending.realFileId = realFileId
            pending.uploadStatus = .completed
            pendingUploads[tempFileId] = pending
            savePendingUploads()
        }
        ThumbnailCache.shared.alias(from: tempFileId, to: realFileId)
        NotificationCenter.default.post(
            name: .attachmentUploadCompleted,
            object: nil,
            userInfo: ["tempFileId": tempFileId, "realFileId": realFileId]
        )
    }

    /// Convenience wrapper: save file with taskId context (existing callers)
    func saveLocallyAndUploadAsync(
        fileData: Data,
        fileName: String,
        mimeType: String,
        taskId: String
    ) -> String {
        return saveLocallyAndUploadAsync(fileData: fileData, fileName: fileName, mimeType: mimeType, context: ["taskId": taskId])
    }

    /// Get the real fileId for a temp fileId (if upload completed)
    func getRealFileId(for tempFileId: String) -> String? {
        return fileIdMapping[tempFileId] ?? pendingUploads[tempFileId]?.realFileId
    }

    /// Get local file data for a temp fileId
    func getLocalFileData(for tempFileId: String) -> Data? {
        guard let pending = pendingUploads[tempFileId] else { return nil }
        return try? Data(contentsOf: URL(fileURLWithPath: pending.localPath))
    }

    // MARK: - Downloaded Attachments Cache (for offline viewing)
    //
    // The cache itself is `DownloadedAttachmentCache` — a directory, a budget and an eviction
    // rule, lifted out of this file in AITD-344. These stay as the names the rest of the app
    // already calls.

    func getCachedDownload(for fileId: String) -> Data? { downloadCache.data(for: fileId) }

    func cacheDownload(fileId: String, data: Data) { downloadCache.store(data, for: fileId) }

    /// Get cached file URL for QuickLook preview
    func getCachedFileURL(for fileId: String, fileName: String) -> URL? {
        downloadCache.previewCopy(fileId: fileId, fileName: fileName)
    }

    /// Get the signed download URL for a secure file
    func getSecureFileDownloadURL(for fileId: String) async throws -> URL? {
        guard let url = try? AstridHTTP.apiURL("/api/v1/secure-files/\(fileId)",
                                               query: [URLQueryItem(name: "info", value: "true")])
        else { return nil }
        
        var request = URLRequest(url: url)
        AnalyticsPlatformHeader.apply(to: &request)
        if let sessionCookie = try? keychain.getSessionCookie() {
            request.setValue(sessionCookie, forHTTPHeaderField: "Cookie")
        }
        
        let (infoData, infoResponse) = try await session.data(for: request)
        guard let httpResponse = infoResponse as? HTTPURLResponse, (200...299).contains(httpResponse.statusCode) else {
            return nil
        }
        
        struct FileInfo: Codable { let url: String }
        let fileInfo = try JSONDecoder().decode(FileInfo.self, from: infoData)
        
        return URL(string: fileInfo.url)
    }

    /// The bytes of a secure file, wherever they already are: the local staging copy of a file
    /// that has not finished uploading, then the download cache, then the server.
    ///
    /// One ladder, two platforms. iOS's chat attachment view and the Mac comment bubble both
    /// need exactly this, and the Mac copy was written by transcribing the iOS one — which is
    /// how the two drift. Returns nil rather than throwing: a thumbnail that cannot load is a
    /// placeholder, not an error to surface.
    func fileData(for fileId: String) async -> Data? {
        #if DEBUG
        if let picture = await UITestMessages.picture(for: fileId) { return picture }
        #endif
        // 1. Staged locally and not uploaded yet — the bytes are on this machine.
        if fileId.hasPrefix("temp_") {
            return getLocalFileData(for: fileId)
        }
        // 2. Already downloaded once.
        if let cached = getCachedDownload(for: fileId) {
            return cached
        }
        // 3. Ask the server for a signed URL, then fetch it and cache the result.
        do {
            guard let downloadURL = try await getSecureFileDownloadURL(for: fileId) else { return nil }
            let (data, _) = try await session.data(from: downloadURL)
            cacheDownload(fileId: fileId, data: data)
            return data
        } catch {
            AppLog.debug("❌ [AttachmentService] Failed to load file data for \(fileId): \(error)")
            return nil
        }
    }

    /// The bytes of a file we hold the whole record for.
    ///
    /// `fileData(for fileId:)` can only take an id, and an id is not enough for a legacy MCP
    /// attachment — those have no secure-files record, so the id resolves to a 404 (AITD-355).
    /// Callers that have the `SecureFile` should come through here.
    func fileData(for file: SecureFile) async -> Data? {
        if case .directURL(let direct) = file.source {
            if let cached = getCachedDownload(for: file.id) { return cached }
            guard let data = await bytes(atDirectURL: direct) else { return nil }
            cacheDownload(fileId: file.id, data: data)
            return data
        }
        return await fileData(for: file.id)
    }

    /// Fetch a stored attachment URL directly.
    ///
    /// Carries the session cookie, because a stored `/api/...` URL is an authenticated endpoint
    /// even though it is not the secure-files route — the same reason `ImageCache` attaches it
    /// for both path shapes.
    private func bytes(atDirectURL url: URL) async -> Data? {
        var request = URLRequest(url: url)
        AnalyticsPlatformHeader.apply(to: &request)
        if url.path.hasPrefix("/api/"), let cookie = try? keychain.getSessionCookie() {
            request.setValue(cookie, forHTTPHeaderField: "Cookie")
        }
        guard let (data, response) = try? await session.data(for: request),
              let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode)
        else {
            AppLog.debug("❌ [AttachmentService] Direct attachment fetch failed: \(url)")
            return nil
        }
        return data
    }

    /// Prepare multiple files for preview.
    ///
    /// The downloads run CONCURRENTLY (AITD-344). This was a `for` loop of sequential `await`s,
    /// so a task with several attachments opened its preview one file at a time. Results are
    /// re-ordered to match `files` afterwards: callers index into this to pick which page of the
    /// QuickLook preview to show, so completion order is not an acceptable order.
    func prepareFilesForPreview(files: [SecureFile]) async -> [(fileId: String, url: URL)] {
        let prepared = await withTaskGroup(
            of: (offset: Int, result: (fileId: String, url: URL)?).self
        ) { group in
            for (offset, file) in files.enumerated() {
                group.addTask { @MainActor in
                    (offset, await self.prepareFileForPreview(file))
                }
            }
            var collected: [(offset: Int, result: (fileId: String, url: URL)?)] = []
            for await outcome in group { collected.append(outcome) }
            return collected
        }

        return prepared
            .sorted { $0.offset < $1.offset }
            .compactMap(\.result)
    }

    /// One file's route to a previewable URL: staged local copy, then disk cache, then the server.
    private func prepareFileForPreview(_ file: SecureFile) async -> (fileId: String, url: URL)? {
        // 1. Staged locally and not uploaded yet — the bytes are already on this machine.
        if file.id.hasPrefix("temp_") {
            guard let localData = getLocalFileData(for: file.id) else { return nil }
            let tempFileURL = downloadCache.previewURL(fileId: file.id, fileName: file.name)
            try? localData.write(to: tempFileURL)
            return (fileId: file.id, url: tempFileURL)
        }

        // 2. Already downloaded once.
        if let cachedURL = getCachedFileURL(for: file.id, fileName: file.name) {
            return (fileId: file.id, url: cachedURL)
        }

        // 3. A legacy MCP attachment carries its own URL and has NO secure-files record, so the
        //    signed-URL route below would 404 on it (AITD-355). Fetch what it points at.
        if case .directURL(let direct) = file.source {
            guard let data = await bytes(atDirectURL: direct) else { return nil }
            cacheDownload(fileId: file.id, data: data)
            let fileURL = downloadCache.previewURL(fileId: file.id, fileName: file.name)
            try? data.write(to: fileURL)
            return (fileId: file.id, url: fileURL)
        }

        // 4. Ask the server for a signed URL, fetch it, and cache the result.
        do {
            guard let url = try? AstridHTTP.apiURL("/api/v1/secure-files/\(file.id)",
                                                   query: [URLQueryItem(name: "info", value: "true")])
            else { return nil }

            var request = URLRequest(url: url)
            AnalyticsPlatformHeader.apply(to: &request)
            if let sessionCookie = try? keychain.getSessionCookie() {
                request.setValue(sessionCookie, forHTTPHeaderField: "Cookie")
            }

            let (infoData, infoResponse) = try await session.data(for: request)
            guard let httpResponse = infoResponse as? HTTPURLResponse,
                  (200...299).contains(httpResponse.statusCode) else { return nil }

            struct FileInfo: Codable { let url: String }
            let fileInfo = try JSONDecoder().decode(FileInfo.self, from: infoData)

            guard let downloadURL = try? AstridHTTP.remoteURL(fileInfo.url) else { return nil }
            let (fileData, _) = try await session.data(from: downloadURL)

            cacheDownload(fileId: file.id, data: fileData)

            let tempFileURL = downloadCache.previewURL(fileId: file.id, fileName: file.name)
            try? fileData.write(to: tempFileURL)
            return (fileId: file.id, url: tempFileURL)
        } catch {
            AppLog.debug("❌ [AttachmentService] Failed to download file for multi-preview: \(error)")
            return nil
        }
    }

    /// Cancel a pending upload and clean up local file
    func cancelUpload(tempFileId: String) {
        guard let pending = pendingUploads[tempFileId] else {
            AppLog.debug("⚠️ [AttachmentService] No pending upload to cancel: \(tempFileId)")
            return
        }

        AppLog.debug("🗑️ [AttachmentService] Cancelling upload: \(tempFileId)")

        // Delete local file
        try? fileManager.removeItem(atPath: pending.localPath)

        // Remove from pending uploads
        pendingUploads.removeValue(forKey: tempFileId)
        fileIdMapping.removeValue(forKey: tempFileId)
        savePendingUploads()

        AppLog.debug("✅ [AttachmentService] Upload cancelled and cleaned up: \(tempFileId)")
    }

    // MARK: - Persistence

    private func savePendingUploads() {
        let encoder = JSONEncoder()
        if let data = try? encoder.encode(pendingUploads) {
            defaults.set(data, forKey: "pendingAttachments")
        }
    }

    private func loadPendingUploads() {
        guard let data = defaults.data(forKey: "pendingAttachments") else { return }
        let decoder = JSONDecoder()
        if let loaded = try? decoder.decode([String: PendingAttachment].self, from: data) {
            pendingUploads = loaded

            // Build fileId mapping from completed uploads
            for (tempId, pending) in loaded {
                if let realId = pending.realFileId {
                    fileIdMapping[tempId] = realId
                }
            }

            // No launch auto-retry: the Outbox journal owns upload retries, and a
            // side-channel upload here would steal the file out from under the
            // upload→comment chain.
            AppLog.debug("📦 [AttachmentService] Loaded \(loaded.count) pending uploads")
        }
    }
    
    // MARK: - Upload

    func uploadAttachment(taskId: String, fileData: Data, fileName: String, mimeType: String) async throws -> Attachment {
        isUploading = true
        uploadProgress = 0
        errorMessage = nil

        defer { isUploading = false }

        // Create multipart form data
        let boundary = UUID().uuidString
        var body = Data()

        // Add file data
        body.append("--\(boundary)\r\n".data(using: .utf8)!)
        body.append("Content-Disposition: form-data; name=\"file\"; filename=\"\(AstridHTTP.multipartFilename(fileName))\"\r\n".data(using: .utf8)!)
        body.append("Content-Type: \(mimeType)\r\n\r\n".data(using: .utf8)!)
        body.append(fileData)
        body.append("\r\n".data(using: .utf8)!)
        body.append("--\(boundary)--\r\n".data(using: .utf8)!)

        // Create request
        let url = try AstridHTTP.apiURL("/api/v1/tasks/\(taskId)/attachments")
        var request = URLRequest(url: url)
        AnalyticsPlatformHeader.apply(to: &request)
        request.httpMethod = "POST"
        request.setValue("multipart/form-data; boundary=\(boundary)", forHTTPHeaderField: "Content-Type")
        // Note: Do NOT set httpBody when using upload(for:from:) - pass body data directly to upload method

        // Add session cookie
        if let sessionCookie = try? keychain.getSessionCookie() {
            request.setValue(sessionCookie, forHTTPHeaderField: "Cookie")
        }

        // Upload with progress - body is passed here, not set on request.httpBody
        let (data, response) = try await session.upload(for: request, from: body)

        guard let httpResponse = response as? HTTPURLResponse,
              (200...299).contains(httpResponse.statusCode) else {
            throw AstridAPIError.invalidResponse
        }

        // Parse response
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let attachment = try decoder.decode(Attachment.self, from: data)

        uploadProgress = 1.0
        return attachment
    }

    // MARK: - Secure Upload (for comments)

    /// Upload file to secure storage endpoint for use with comments
    /// Returns fileId that can be associated with a comment
    ///
    /// For files larger than 4MB, uses direct upload to Vercel Blob:
    /// 1. Request upload URL from server (validates permissions, generates token)
    /// 2. PUT file directly to Vercel Blob (bypasses serverless size limits)
    /// 3. Server callback stores metadata
    func uploadToSecureEndpoint(fileData: Data, fileName: String, mimeType: String, context: [String: String]) async throws -> String {
        isUploading = true
        uploadProgress = 0
        errorMessage = nil

        defer { isUploading = false }

        // For files larger than 4MB, use direct upload to bypass serverless limits
        let fileSizeMB = Double(fileData.count) / (1024 * 1024)
        if fileSizeMB > 4.0 {
            AppLog.debug("📦 [AttachmentService] Large file detected (\(String(format: "%.1f", fileSizeMB)) MB), using direct upload")
            return try await uploadDirectToBlob(fileData: fileData, fileName: fileName, mimeType: mimeType, context: context)
        }

        // For smaller files, use the original server-side upload
        return try await uploadViaServer(fileData: fileData, fileName: fileName, mimeType: mimeType, context: context)
    }

    /// Convenience wrapper for existing callers that pass taskId
    func uploadToSecureEndpoint(fileData: Data, fileName: String, mimeType: String, taskId: String) async throws -> String {
        return try await uploadToSecureEndpoint(fileData: fileData, fileName: fileName, mimeType: mimeType, context: ["taskId": taskId])
    }

    /// Upload directly to Vercel Blob using a client token (for large files)
    private func uploadDirectToBlob(fileData: Data, fileName: String, mimeType: String, context: [String: String]) async throws -> String {
        // Step 1: Get upload URL and token from server
        AppLog.debug("📡 [AttachmentService] Step 1: Requesting upload URL...")

        let getUrlEndpoint = try AstridHTTP.apiURL("/api/v1/secure-upload/get-upload-url")
        var getUrlRequest = URLRequest(url: getUrlEndpoint)
        AnalyticsPlatformHeader.apply(to: &getUrlRequest)
        getUrlRequest.httpMethod = "POST"
        getUrlRequest.setValue("application/json", forHTTPHeaderField: "Content-Type")

        // Add session cookie
        if let sessionCookie = try? keychain.getSessionCookie() {
            getUrlRequest.setValue(sessionCookie, forHTTPHeaderField: "Cookie")
        } else {
            AppLog.debug("⚠️ [AttachmentService] WARNING: No session cookie found!")
            throw AttachmentError.uploadFailed
        }

        // Request body with file metadata
        let requestBody: [String: Any] = [
            "fileName": fileName,
            "fileType": mimeType,
            "fileSize": fileData.count,
            "context": context
        ]
        getUrlRequest.httpBody = try JSONSerialization.data(withJSONObject: requestBody)

        let (urlData, urlResponse) = try await session.data(for: getUrlRequest)

        guard let httpResponse = urlResponse as? HTTPURLResponse,
              (200...299).contains(httpResponse.statusCode) else {
            PrivacyLogger.error("AttachmentService", code: "upload_url_failed", status: (urlResponse as? HTTPURLResponse)?.statusCode)
            throw AttachmentError.uploadFailed
        }

        // Parse response to get upload URL and token. Two shapes, either or both (AITD-558):
        // `presigned` is the whole request, composed server-side with `@vercel/blob`'s
        // `presignUrl` — its signed query is the credential, so no bearer token goes with it.
        // `uploadToken` + `uploadUrl` is the legacy shape, derived from the server's
        // `BLOB_READ_WRITE_TOKEN`; it stays until every build that reads only it has drained.
        struct UploadUrlResponse: Codable {
            struct Presigned: Codable {
                let uploadUrl: String
                let headers: [String: String]?
            }
            let uploadToken: String?
            let pathname: String
            let fileId: String
            let uploadUrl: String?
            let presigned: Presigned?
        }

        let decoder = JSONDecoder()
        let uploadUrlResponse = try decoder.decode(UploadUrlResponse.self, from: urlData)

        var blobRequest: URLRequest
        if let presigned = uploadUrlResponse.presigned {
            blobRequest = URLRequest(url: try AstridHTTP.remoteURL(presigned.uploadUrl))
            for (key, value) in presigned.headers ?? [:] {
                blobRequest.setValue(value, forHTTPHeaderField: key)
            }
        } else if let uploadToken = uploadUrlResponse.uploadToken, let uploadUrl = uploadUrlResponse.uploadUrl {
            blobRequest = URLRequest(url: try AstridHTTP.remoteURL(uploadUrl))
            // Vercel Blob expects the client token in the Authorization header
            blobRequest.setValue("Bearer \(uploadToken)", forHTTPHeaderField: "Authorization")
            // A presigned PUT may not set this — `uploadPresigned` refuses `cacheControlMaxAge`
            // client-side, since it is part of what the server signs — so only the legacy path does.
            blobRequest.setValue("public, max-age=31536000", forHTTPHeaderField: "x-cache-control-max-age")
        } else {
            PrivacyLogger.error("AttachmentService", code: "upload_url_unusable", status: httpResponse.statusCode)
            throw AttachmentError.uploadFailed
        }

        PrivacyLogger.debug("AttachmentService", "upload_url=received")
        uploadProgress = 0.1

        // Step 2: Upload file directly to Vercel Blob
        AppLog.debug("📡 [AttachmentService] Step 2: Uploading to Vercel Blob...")

        // No platform header: Vercel Blob is a third party, and our analytics contract is
        // with our own server only (AITD-301).
        blobRequest.httpMethod = "PUT"
        blobRequest.setValue(mimeType, forHTTPHeaderField: "Content-Type")

        // Use upload delegate to track progress
        let delegate = UploadProgressDelegate(onProgress: { [weak self] progress in
            _Concurrency.Task { @MainActor in
                // Progress from 0.1 to 0.9 during upload
                self?.uploadProgress = 0.1 + (progress * 0.8)
            }
        })

        let blobSession = URLSession(configuration: blobConfiguration, delegate: delegate, delegateQueue: nil)
        let (_, blobResponse) = try await blobSession.upload(for: blobRequest, from: fileData)

        guard let blobHttpResponse = blobResponse as? HTTPURLResponse else {
            AppLog.debug("❌ [AttachmentService] Invalid blob response type")
            throw AttachmentError.uploadFailed
        }

        AppLog.debug("📡 [AttachmentService] Blob upload status: \(blobHttpResponse.statusCode)")

        guard (200...299).contains(blobHttpResponse.statusCode) else {
            PrivacyLogger.error("AttachmentService", code: "blob_upload_failed", status: blobHttpResponse.statusCode)
            throw AttachmentError.uploadFailed
        }

        AppLog.debug("✅ [AttachmentService] File uploaded directly to Vercel Blob")
        uploadProgress = 1.0

        return uploadUrlResponse.fileId
    }

    /// Download a URL-backed attachment to a local file Quick Look can open.
    ///
    /// The `SecureFile` equivalent is `prepareFilesForPreview`; this is the older `Attachment`
    /// shape, which the Mac's attachment list still uses (task AITD-353). Each preview gets its
    /// own directory, so two attachments sharing a name cannot share a path — the same rule
    /// `DownloadedAttachmentCache.previewURL` applies for secure files (AITD-344).
    func previewURL(for attachment: Attachment) async throws -> URL {
        let data = try await downloadAttachment(attachment)
        let fileURL = downloadCache.previewURL(fileId: attachment.id, fileName: attachment.name)
        try data.write(to: fileURL)
        return fileURL
    }

    /// Upload one file through the server and return its `/api/v1/secure-files/<id>` path.
    ///
    /// The public door onto `uploadViaServer` (task AITD-353). `ImagePickerView` had its own copy
    /// of that multipart request — same body, same endpoint, same response shape — which meant
    /// AITD-338's hardening reached the original and not the duplicate. A view should ask for an
    /// upload, not compose one.
    func uploadSecureFile(data: Data,
                          fileName: String,
                          mimeType: String,
                          context: [String: String]) async throws -> String {
        let fileId = try await uploadViaServer(
            fileData: data, fileName: fileName, mimeType: mimeType, context: context)
        return "/api/v1/secure-files/\(fileId)"
    }

    /// Upload via server (for smaller files)
    private func uploadViaServer(fileData: Data, fileName: String, mimeType: String, context: [String: String]) async throws -> String {
        // Create multipart form data
        let boundary = UUID().uuidString
        var body = Data()

        // Add file field
        body.append("--\(boundary)\r\n".data(using: .utf8)!)
        body.append("Content-Disposition: form-data; name=\"file\"; filename=\"\(AstridHTTP.multipartFilename(fileName))\"\r\n".data(using: .utf8)!)
        body.append("Content-Type: \(mimeType)\r\n\r\n".data(using: .utf8)!)
        body.append(fileData)
        body.append("\r\n".data(using: .utf8)!)

        // Add context field (serialize dict to JSON)
        let contextJSON = (try? JSONSerialization.data(withJSONObject: context))
            .flatMap { String(data: $0, encoding: .utf8) } ?? "{}"
        body.append("--\(boundary)\r\n".data(using: .utf8)!)
        body.append("Content-Disposition: form-data; name=\"context\"\r\n\r\n".data(using: .utf8)!)
        body.append(contextJSON.data(using: .utf8)!)
        body.append("\r\n".data(using: .utf8)!)
        body.append("--\(boundary)--\r\n".data(using: .utf8)!)

        // Create request to secure upload endpoint
        let url = try AstridHTTP.apiURL("/api/v1/secure-upload/request-upload")
        var request = URLRequest(url: url)
        AnalyticsPlatformHeader.apply(to: &request)
        request.httpMethod = "POST"
        request.setValue("multipart/form-data; boundary=\(boundary)", forHTTPHeaderField: "Content-Type")
        // Note: Do NOT set httpBody when using upload(for:from:) - pass body data directly to upload method

        // Add session cookie
        if let sessionCookie = try? keychain.getSessionCookie() {
            request.setValue(sessionCookie, forHTTPHeaderField: "Cookie")
        } else {
            AppLog.debug("⚠️ [AttachmentService] WARNING: No session cookie found!")
        }

        PrivacyLogger.request("AttachmentService", method: "POST", url: url)

        // Upload - body is passed here, not set on request.httpBody
        let (data, response) = try await session.upload(for: request, from: body)

        guard let httpResponse = response as? HTTPURLResponse else {
            AppLog.debug("❌ [AttachmentService] Invalid response type")
            throw AttachmentError.uploadFailed
        }

        AppLog.debug("📡 [AttachmentService] Upload response status: \(httpResponse.statusCode)")

        guard (200...299).contains(httpResponse.statusCode) else {
            PrivacyLogger.error("AttachmentService", code: "server_upload_failed", status: httpResponse.statusCode)
            throw AttachmentError.uploadFailed
        }

        // Parse response to get fileId
        struct SecureUploadResponse: Codable {
            let fileId: String
            let fileName: String
            let fileSize: Int
            let mimeType: String
            let success: Bool
        }

        let decoder = JSONDecoder()
        let uploadResponse = try decoder.decode(SecureUploadResponse.self, from: data)

        uploadProgress = 1.0
        return uploadResponse.fileId
    }
    
    // MARK: - Download
    
    func downloadAttachment(_ attachment: Attachment) async throws -> Data {
        guard let url = URL(string: attachment.url) else {
            throw AttachmentError.invalidURL
        }
        
        var request = URLRequest(url: url)
        
        // Add session cookie
        if let sessionCookie = try? keychain.getSessionCookie() {
            request.setValue(sessionCookie, forHTTPHeaderField: "Cookie")
        }
        
        let (data, response) = try await session.data(for: request)
        
        guard let httpResponse = response as? HTTPURLResponse,
              (200...299).contains(httpResponse.statusCode) else {
            throw AstridAPIError.invalidResponse
        }
        
        return data
    }
    
    // MARK: - Update (for edited attachments)

    /// Update an existing secure file with new content (e.g., after markup editing)
    /// Uses direct upload to Vercel Blob to bypass serverless function payload limits
    /// Returns the updated file info
    func updateAttachment(fileId: String, newFileData: Data, mimeType: String) async throws -> SecureFile {
        isUploading = true
        uploadProgress = 0
        errorMessage = nil

        defer { isUploading = false }

        PrivacyLogger.debug("AttachmentService", "update_started bytes=\(newFileData.count)")

        // Get session cookie
        guard let sessionCookie = try? keychain.getSessionCookie() else {
            AppLog.debug("⚠️ [AttachmentService] WARNING: No session cookie found!")
            throw AttachmentError.uploadFailed
        }

        // Step 1: Request upload URL from server
        AppLog.debug("📤 [AttachmentService] Step 1: Getting upload URL...")
        let uploadUrlEndpoint = try AstridHTTP.apiURL("/api/v1/secure-files/\(fileId)/upload-url")
        var uploadUrlRequest = URLRequest(url: uploadUrlEndpoint)
        AnalyticsPlatformHeader.apply(to: &uploadUrlRequest)
        uploadUrlRequest.httpMethod = "POST"
        uploadUrlRequest.setValue("application/json", forHTTPHeaderField: "Content-Type")
        uploadUrlRequest.setValue(sessionCookie, forHTTPHeaderField: "Cookie")
        uploadUrlRequest.httpBody = try JSONSerialization.data(withJSONObject: [
            "mimeType": mimeType,
            "fileSize": newFileData.count
        ])

        let (uploadUrlData, uploadUrlResponse) = try await session.data(for: uploadUrlRequest)

        guard let httpResponse = uploadUrlResponse as? HTTPURLResponse else {
            AppLog.debug("❌ [AttachmentService] Invalid response type")
            throw AttachmentError.uploadFailed
        }

        guard (200...299).contains(httpResponse.statusCode) else {
            PrivacyLogger.error("AttachmentService", code: "replacement_url_failed", status: httpResponse.statusCode)
            throw AttachmentError.uploadFailed
        }

        // Parse upload URL response
        struct UploadUrlResponse: Codable {
            let uploadUrl: String
            let pathname: String
            let headers: [String: String]
            let oldBlobUrl: String?
        }

        let decoder = JSONDecoder()
        let uploadUrlInfo = try decoder.decode(UploadUrlResponse.self, from: uploadUrlData)

        PrivacyLogger.debug("AttachmentService", "replacement_url=received")
        uploadProgress = 0.2

        // Step 2: Upload directly to Vercel Blob
        AppLog.debug("📤 [AttachmentService] Step 2: Uploading to Vercel Blob...")
        guard let blobUrl = URL(string: uploadUrlInfo.uploadUrl) else {
            AppLog.debug("❌ [AttachmentService] Invalid blob URL")
            throw AttachmentError.uploadFailed
        }

        var blobRequest = URLRequest(url: blobUrl)
        blobRequest.httpMethod = "PUT"
        for (key, value) in uploadUrlInfo.headers {
            blobRequest.setValue(value, forHTTPHeaderField: key)
        }

        let (blobData, blobResponse) = try await session.upload(for: blobRequest, from: newFileData)

        guard let blobHttpResponse = blobResponse as? HTTPURLResponse else {
            AppLog.debug("❌ [AttachmentService] Invalid blob response type")
            throw AttachmentError.uploadFailed
        }

        AppLog.debug("📡 [AttachmentService] Blob upload status: \(blobHttpResponse.statusCode)")

        guard (200...299).contains(blobHttpResponse.statusCode) else {
            PrivacyLogger.error("AttachmentService", code: "replacement_blob_failed", status: blobHttpResponse.statusCode)
            throw AttachmentError.uploadFailed
        }

        // Parse blob response to get the final URL
        struct BlobUploadResponse: Codable {
            let url: String
            let pathname: String
        }

        let blobResult = try decoder.decode(BlobUploadResponse.self, from: blobData)
        PrivacyLogger.debug("AttachmentService", "replacement_blob=uploaded")
        uploadProgress = 0.8

        // Step 3: Confirm upload with our server
        AppLog.debug("📤 [AttachmentService] Step 3: Confirming upload...")
        let confirmEndpoint = try AstridHTTP.apiURL("/api/v1/secure-files/\(fileId)/confirm-upload")
        var confirmRequest = URLRequest(url: confirmEndpoint)
        AnalyticsPlatformHeader.apply(to: &confirmRequest)
        confirmRequest.httpMethod = "POST"
        confirmRequest.setValue("application/json", forHTTPHeaderField: "Content-Type")
        confirmRequest.setValue(sessionCookie, forHTTPHeaderField: "Cookie")
        confirmRequest.httpBody = try JSONSerialization.data(withJSONObject: [
            "blobUrl": blobResult.url,
            "mimeType": mimeType,
            "fileSize": newFileData.count,
            "oldBlobUrl": uploadUrlInfo.oldBlobUrl ?? ""
        ])

        let (confirmData, confirmResponse) = try await session.data(for: confirmRequest)

        guard let confirmHttpResponse = confirmResponse as? HTTPURLResponse else {
            AppLog.debug("❌ [AttachmentService] Invalid confirm response type")
            throw AttachmentError.uploadFailed
        }

        guard (200...299).contains(confirmHttpResponse.statusCode) else {
            PrivacyLogger.error("AttachmentService", code: "confirm_failed", status: confirmHttpResponse.statusCode)
            throw AttachmentError.uploadFailed
        }

        // Parse confirm response
        struct ConfirmResponse: Codable {
            let id: String
            let originalName: String
            let mimeType: String
            let fileSize: Int
            let updatedAt: String
            let success: Bool
        }

        let confirmResult = try decoder.decode(ConfirmResponse.self, from: confirmData)

        // Invalidate cached download for this file
        invalidateCache(for: fileId)

        PrivacyLogger.debug("AttachmentService", "update=complete")
        uploadProgress = 1.0

        // Notify that file was updated
        NotificationCenter.default.post(
            name: .attachmentUpdated,
            object: nil,
            userInfo: ["fileId": fileId]
        )

        return SecureFile(
            id: confirmResult.id,
            name: confirmResult.originalName,
            size: confirmResult.fileSize,
            mimeType: confirmResult.mimeType
        )
    }

    /// Invalidate cached data for a file (used after updates)
    func invalidateCache(for fileId: String) {
        downloadCache.remove(fileId)
        AppLog.debug("🗑️ [AttachmentService] Invalidated cache for: \(fileId)")
    }

    // MARK: - Delete

    func deleteAttachment(taskId: String, attachmentId: String) async throws {
        let url = try AstridHTTP.apiURL("/api/v1/tasks/\(taskId)/attachments/\(attachmentId)")
        var request = URLRequest(url: url)
        AnalyticsPlatformHeader.apply(to: &request)
        request.httpMethod = "DELETE"
        
        // Add session cookie
        if let sessionCookie = try? keychain.getSessionCookie() {
            request.setValue(sessionCookie, forHTTPHeaderField: "Cookie")
        }
        
        let (_, response) = try await session.data(for: request)
        
        guard let httpResponse = response as? HTTPURLResponse,
              (200...299).contains(httpResponse.statusCode) else {
            throw AstridAPIError.invalidResponse
        }
    }
    
    // MARK: - Shared Files (from Share Extension)

    /// Upload file from shared container (created by Share Extension)
    /// Used by main app to process files shared via system share sheet
    func uploadSharedFile(fileURL: URL, fileName: String, mimeType: String, taskId: String) async throws -> Attachment {
        PrivacyLogger.debug("AttachmentService", "shared_upload=started")

        // Read file data from shared container
        let fileData = try Data(contentsOf: fileURL)

        // Upload using standard method
        let attachment = try await uploadAttachment(
            taskId: taskId,
            fileData: fileData,
            fileName: fileName,
            mimeType: mimeType
        )

        // Clean up shared file after successful upload
        try? ShareDataManager.shared.deleteSharedFile(at: fileURL)
        AppLog.debug("✅ [AttachmentService] Shared file uploaded and cleaned up")

        return attachment
    }

    // MARK: - Helpers

    func getMimeType(for fileExtension: String) -> String {
        if let type = UTType(filenameExtension: fileExtension) {
            return type.preferredMIMEType ?? "application/octet-stream"
        }
        return "application/octet-stream"
    }
}

enum AttachmentError: LocalizedError {
    case invalidURL
    case uploadFailed
    case downloadFailed

    var errorDescription: String? {
        switch self {
        case .invalidURL:
            return "Invalid attachment URL"
        case .uploadFailed:
            return "Failed to upload attachment"
        case .downloadFailed:
            return "Failed to download attachment"
        }
    }
}

// MARK: - Upload Progress Delegate

/// Delegate for tracking upload progress
class UploadProgressDelegate: NSObject, URLSessionTaskDelegate {
    private let onProgress: (Double) -> Void

    init(onProgress: @escaping (Double) -> Void) {
        self.onProgress = onProgress
        super.init()
    }

    func urlSession(
        _ session: URLSession,
        task: URLSessionTask,
        didSendBodyData bytesSent: Int64,
        totalBytesSent: Int64,
        totalBytesExpectedToSend: Int64
    ) {
        let progress = Double(totalBytesSent) / Double(totalBytesExpectedToSend)
        onProgress(progress)
    }
}
