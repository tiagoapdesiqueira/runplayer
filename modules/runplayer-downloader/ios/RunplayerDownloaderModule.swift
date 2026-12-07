import AVFoundation
import CoreMedia
import CryptoKit
import ExpoModulesCore
import Foundation

private enum DownloaderFailure: LocalizedError {
    case message(String)

    var errorDescription: String? {
        switch self {
        case .message(let text): return text
        }
    }
}

private struct GitHubRelease: Decodable {
    struct Asset: Decodable {
        let name: String
        let browserDownloadURL: URL

        enum CodingKeys: String, CodingKey {
            case name
            case browserDownloadURL = "browser_download_url"
        }
    }

    let tagName: String
    let assets: [Asset]

    enum CodingKeys: String, CodingKey {
        case tagName = "tag_name"
        case assets
    }
}

private final class ExtractorUpdater {
    static let shared = ExtractorUpdater()
    private let defaults = UserDefaults.standard
    private let versionKey = "runplayer.extractor.version"
    private let archiveKey = "runplayer.extractor.archive"
    private let checkedKey = "runplayer.extractor.lastChecked"
    private let availableKey = "runplayer.extractor.available"
    private let interval: TimeInterval = 24 * 60 * 60

    private init() {}

    var activeArchivePath: String? {
        guard let path = defaults.string(forKey: archiveKey),
              FileManager.default.fileExists(atPath: path) else { return nil }
        return path
    }

    private var bundledVersion: String {
        guard let resources = Bundle.main.resourceURL else { return "incluída no app" }
        let url = resources.appendingPathComponent("app/yt-dlp-version.txt")
        return ((try? String(contentsOf: url, encoding: .utf8)) ?? "incluída no app")
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    func status(updated: Bool = false, restartRequired: Bool = false, message: String? = nil) -> [String: Any] {
        let checked = defaults.double(forKey: checkedKey)
        let defaultMessage = checked > 0 && Date().timeIntervalSince1970 - checked < interval
            ? "Verificado nas últimas 24 horas"
            : "Será verificado no próximo uso"
        var result: [String: Any] = [
            "installedVersion": defaults.string(forKey: versionKey) ?? bundledVersion,
            "updated": updated,
            "restartRequired": restartRequired,
            "message": message ?? defaultMessage,
        ]
        if checked > 0 { result["lastCheckedAt"] = checked * 1000 }
        if let available = defaults.string(forKey: availableKey) {
            result["availableVersion"] = available
        }
        return result
    }

    func check(force: Bool, runtimeInitialized: Bool) async throws -> [String: Any] {
        let lastCheck = defaults.double(forKey: checkedKey)
        if !force, lastCheck > 0, Date().timeIntervalSince1970 - lastCheck < interval {
            return status(message: "Verificado nas últimas 24 horas")
        }

        do {
            var request = URLRequest(url: URL(string: "https://api.github.com/repos/yt-dlp/yt-dlp/releases/latest")!)
            request.setValue("RunPlayer/1.0", forHTTPHeaderField: "User-Agent")
            request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
            let (data, response) = try await URLSession.shared.data(for: request)
            guard (response as? HTTPURLResponse)?.statusCode == 200 else {
                throw DownloaderFailure.message("O GitHub não respondeu à verificação")
            }
            let release = try JSONDecoder().decode(GitHubRelease.self, from: data)
            defaults.set(Date().timeIntervalSince1970, forKey: checkedKey)
            defaults.set(release.tagName, forKey: availableKey)

            if release.tagName == (defaults.string(forKey: versionKey) ?? bundledVersion) {
                return status(message: "O extrator já está atualizado")
            }
            guard let program = release.assets.first(where: { $0.name == "yt-dlp" }),
                  let sums = release.assets.first(where: { $0.name == "SHA2-256SUMS" }) else {
                throw DownloaderFailure.message("Arquivos oficiais da atualização não encontrados")
            }

            let (temporary, _) = try await URLSession.shared.download(from: program.browserDownloadURL)
            let (sumsData, _) = try await URLSession.shared.data(from: sums.browserDownloadURL)
            guard let sumsText = String(data: sumsData, encoding: .utf8),
                  let expected = sumsText
                    .split(separator: "\n")
                    .first(where: { $0.hasSuffix("  yt-dlp") })?
                    .split(separator: " ").first.map(String.init) else {
                throw DownloaderFailure.message("Checksum oficial do yt-dlp não encontrado")
            }
            let archiveData = try Data(contentsOf: temporary)
            let actual = SHA256.hash(data: archiveData).map { String(format: "%02x", $0) }.joined()
            guard actual.caseInsensitiveCompare(expected) == .orderedSame else {
                throw DownloaderFailure.message("A atualização baixada falhou na verificação")
            }

            let base = try FileManager.default.url(
                for: .applicationSupportDirectory,
                in: .userDomainMask,
                appropriateFor: nil,
                create: true
            ).appendingPathComponent("RunPlayer/Extractor", isDirectory: true)
            try FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
            let destination = base.appendingPathComponent("yt-dlp-\(release.tagName).pyz")
            let staging = base.appendingPathComponent("yt-dlp.update")
            try? FileManager.default.removeItem(at: staging)
            try archiveData.write(to: staging, options: .atomic)
            try? FileManager.default.removeItem(at: destination)
            try FileManager.default.moveItem(at: staging, to: destination)

            defaults.set(release.tagName, forKey: versionKey)
            defaults.set(destination.path, forKey: archiveKey)
            return status(
                updated: true,
                restartRequired: runtimeInitialized,
                message: runtimeInitialized
                    ? "Atualizado; será ativado ao reabrir o RunPlayer"
                    : "Extrator atualizado para \(release.tagName)"
            )
        } catch {
            if force { throw error }
            return status(message: "Não foi possível verificar; usando a versão instalada")
        }
    }
}

private struct MediaStream: Decodable {
    let url: String
    let headers: [String: String]
    let ext: String?
    let filesize: Double?
}

private struct ResolvedAudio: Decodable {
    let ok: Bool
    let title: String?
    let track: String?
    let artist: String?
    let uploader: String?
    let thumbnail: String?
    let duration: Double?
    let media: MediaStream?
    let errorKind: String?
    let detail: String?

    enum CodingKeys: String, CodingKey {
        case ok, title, track, artist, uploader, thumbnail, duration, media, detail
        case errorKind = "error_kind"
    }
}

private final class ExtractorRuntime {
    static let shared = ExtractorRuntime()
    private let queue = DispatchQueue(label: "com.tiago.runplayer.extractor")
    private let stateLock = NSLock()
    private var initialized = false
    private var cache: [String: (Date, ResolvedAudio)] = [:]

    private init() {}

    var isInitialized: Bool {
        stateLock.lock()
        defer { stateLock.unlock() }
        return initialized
    }

    private func initializeIfNeeded() throws {
        stateLock.lock()
        let ready = initialized
        stateLock.unlock()
        if ready { return }
        guard let resources = Bundle.main.resourceURL else {
            throw DownloaderFailure.message("Recursos do extrator não encontrados")
        }
        let caPath = resources.appendingPathComponent("app/cacert.pem").path
        let updatePath = ExtractorUpdater.shared.activeArchivePath
        let result = resources.path.withCString { resourcesPointer in
            caPath.withCString { caPointer in
                if let updatePath {
                    return updatePath.withCString {
                        runplayer_python_init(resourcesPointer, caPointer, $0)
                    }
                }
                return runplayer_python_init(resourcesPointer, caPointer, nil)
            }
        }
        guard result == 0 else {
            throw DownloaderFailure.message("Não foi possível iniciar o extrator (\(result))")
        }
        stateLock.lock()
        initialized = true
        stateLock.unlock()
    }

    func resolve(_ url: String) async throws -> ResolvedAudio {
        _ = try await ExtractorUpdater.shared.check(force: false, runtimeInitialized: isInitialized)
        return try await withCheckedThrowingContinuation { continuation in
            queue.async {
                do {
                    if let cached = self.cache[url], Date().timeIntervalSince(cached.0) < 10 * 60 {
                        continuation.resume(returning: cached.1)
                        return
                    }
                    try self.initializeIfNeeded()
                    let pointer = url.withCString { runplayer_python_resolve($0) }
                    defer { free(pointer) }
                    let data = Data(String(cString: pointer).utf8)
                    let payload = try JSONDecoder().decode(ResolvedAudio.self, from: data)
                    guard payload.ok, payload.media != nil else {
                        throw DownloaderFailure.message(payload.detail ?? "Não foi possível encontrar o áudio")
                    }
                    self.cache[url] = (Date(), payload)
                    continuation.resume(returning: payload)
                } catch {
                    continuation.resume(throwing: error)
                }
            }
        }
    }
}

private final class FileDownloadDelegate: NSObject, URLSessionDownloadDelegate {
    private let expectedSize: Double?
    private let progress: (Double) -> Void
    private var continuation: CheckedContinuation<URL, Error>?
    private var finished = false
    private var session: URLSession?

    init(expectedSize: Double?, progress: @escaping (Double) -> Void) {
        self.expectedSize = expectedSize
        self.progress = progress
    }

    func start(_ request: URLRequest) async throws -> URL {
        try await withCheckedThrowingContinuation { continuation in
            self.continuation = continuation
            let configuration = URLSessionConfiguration.default
            configuration.timeoutIntervalForRequest = 30
            configuration.timeoutIntervalForResource = 30 * 60
            let session = URLSession(configuration: configuration, delegate: self, delegateQueue: nil)
            self.session = session
            session.downloadTask(with: request).resume()
        }
    }

    func urlSession(
        _ session: URLSession,
        downloadTask: URLSessionDownloadTask,
        didWriteData bytesWritten: Int64,
        totalBytesWritten: Int64,
        totalBytesExpectedToWrite: Int64
    ) {
        let total = totalBytesExpectedToWrite > 0
            ? Double(totalBytesExpectedToWrite)
            : expectedSize
        if let total, total > 0 {
            progress(min(Double(totalBytesWritten) / total, 1))
        }
    }

    func urlSession(
        _ session: URLSession,
        downloadTask: URLSessionDownloadTask,
        didFinishDownloadingTo location: URL
    ) {
        do {
            if let response = downloadTask.response as? HTTPURLResponse,
               !(200...299).contains(response.statusCode) {
                throw DownloaderFailure.message("O servidor de áudio respondeu com erro \(response.statusCode)")
            }
            let attributes = try FileManager.default.attributesOfItem(atPath: location.path)
            let downloadedSize = (attributes[.size] as? NSNumber)?.int64Value ?? 0
            guard downloadedSize > 0 else {
                throw DownloaderFailure.message("O download retornou um arquivo vazio")
            }
            let owned = FileManager.default.temporaryDirectory
                .appendingPathComponent(UUID().uuidString)
                .appendingPathExtension("m4a")
            try FileManager.default.moveItem(at: location, to: owned)
            finished = true
            continuation?.resume(returning: owned)
            continuation = nil
        } catch {
            finished = true
            continuation?.resume(throwing: error)
            continuation = nil
        }
        session.finishTasksAndInvalidate()
    }

    func urlSession(
        _ session: URLSession,
        task: URLSessionTask,
        didCompleteWithError error: Error?
    ) {
        guard !finished, let error else { return }
        finished = true
        continuation?.resume(throwing: error)
        continuation = nil
        session.invalidateAndCancel()
    }
}

private struct DownloadRequest: Record {
    @Field var url: String = ""
    @Field var fileBase: String = ""
    @Field var title: String = ""
    @Field var artist: String = ""
    @Field var albumArtist: String = ""
    @Field var artworkUrl: String?
}

public final class RunplayerDownloaderModule: Module {
    public func definition() -> ModuleDefinition {
        Name("RunplayerDownloader")
        Events("onDownloadProgress")

        AsyncFunction("getExtractorStatus") { () -> [String: Any] in
            ExtractorUpdater.shared.status()
        }

        AsyncFunction("checkForUpdate") { (force: Bool) async throws -> [String: Any] in
            try await ExtractorUpdater.shared.check(
                force: force,
                runtimeInitialized: ExtractorRuntime.shared.isInitialized
            )
        }

        AsyncFunction("inspect") { (url: String) async throws -> [String: Any] in
            let info = try await ExtractorRuntime.shared.resolve(url)
            var result: [String: Any] = ["title": info.title ?? ""]
            if let value = info.track, !value.isEmpty { result["track"] = value }
            if let value = info.artist, !value.isEmpty { result["artist"] = value }
            if let value = info.uploader, !value.isEmpty { result["uploader"] = value }
            if let value = info.thumbnail, !value.isEmpty { result["thumbnail"] = value }
            if let value = info.duration { result["duration"] = value }
            return result
        }

        AsyncFunction("download") { (request: DownloadRequest) async throws -> [String: Any] in
            try await self.download(request)
        }

        AsyncFunction("readEmbeddedMetadata") { (uri: String, key: String) throws -> [String: Any] in
            try self.readEmbeddedMetadata(uri: uri, key: key)
        }
    }

    private func emitProgress(_ value: Double, _ message: String) {
        sendEvent("onDownloadProgress", [
            "progress": max(0, min(value, 1)),
            "message": message,
        ])
    }

    private func download(_ options: DownloadRequest) async throws -> [String: Any] {
        emitProgress(0.03, "Localizando o áudio…")
        let resolved = try await ExtractorRuntime.shared.resolve(options.url)
        guard let media = resolved.media, let mediaURL = URL(string: media.url) else {
            throw DownloaderFailure.message("Endereço do áudio inválido")
        }

        var urlRequest = URLRequest(url: mediaURL)
        media.headers.forEach { urlRequest.setValue($1, forHTTPHeaderField: $0) }
        let delegate = FileDownloadDelegate(expectedSize: media.filesize) { [weak self] progress in
            self?.emitProgress(0.08 + progress * 0.68, "Baixando áudio…")
        }
        let rawAudio = try await delegate.start(urlRequest)
        defer { try? FileManager.default.removeItem(at: rawAudio) }

        emitProgress(0.78, "Áudio baixado. Buscando capa…")
        let artwork = try? await fetchArtwork(options.artworkUrl ?? resolved.thumbnail)
        emitProgress(0.84, "Salvando capa…")
        let artworkURI = try saveArtwork(artwork, key: options.fileBase)
        let destination = try uniqueDestination(for: options.fileBase)
        emitProgress(0.88, "Aplicando tags ao arquivo…")
        do {
            try await exportTaggedAudio(
                source: rawAudio,
                destination: destination,
                title: options.title,
                artist: options.artist,
                albumArtist: options.albumArtist,
                artwork: artwork
            )
        } catch {
            try? FileManager.default.removeItem(at: destination)
            try FileManager.default.copyItem(at: rawAudio, to: destination)
        }

        emitProgress(0.97, "Adicionando à biblioteca…")
        emitProgress(1, "Concluído")
        var result: [String: Any] = [
            "id": destination.lastPathComponent,
            "name": destination.deletingPathExtension().lastPathComponent,
            "uri": destination.absoluteString,
            "title": options.title,
            "artist": options.artist,
            "albumArtist": options.albumArtist,
        ]
        if let artworkURI {
            result["artworkUri"] = artworkURI.absoluteString
            result["artworkFileName"] = artworkURI.lastPathComponent
        }
        if let duration = resolved.duration { result["duration"] = duration }
        return result
    }

    private func fetchArtwork(_ rawURL: String?) async throws -> Data? {
        guard let rawURL, let url = URL(string: rawURL) else { return nil }
        let (data, response) = try await URLSession.shared.data(from: url)
        guard (response as? HTTPURLResponse)?.statusCode == 200, !data.isEmpty else { return nil }
        return data
    }

    private func readEmbeddedMetadata(uri: String, key: String) throws -> [String: Any] {
        guard let url = URL(string: uri), url.isFileURL else {
            throw DownloaderFailure.message("Arquivo de áudio inválido")
        }
        let asset = AVURLAsset(url: url)
        let metadata = asset.commonMetadata
        var result: [String: Any] = [:]

        if let item = AVMetadataItem.metadataItems(
            from: metadata,
            filteredByIdentifier: .commonIdentifierTitle
        ).first, let value = item.stringValue, !value.isEmpty {
            result["title"] = value
        }
        if let item = AVMetadataItem.metadataItems(
            from: metadata,
            filteredByIdentifier: .commonIdentifierArtist
        ).first, let value = item.stringValue, !value.isEmpty {
            result["artist"] = value
        }
        var recoveredArtwork = false
        if let item = AVMetadataItem.metadataItems(
            from: metadata,
            filteredByIdentifier: .commonIdentifierArtwork
        ).first, let data = item.dataValue, let artworkURI = try saveArtwork(data, key: key) {
            result["artworkUri"] = artworkURI.absoluteString
            result["artworkFileName"] = artworkURI.lastPathComponent
            recoveredArtwork = true
        }
        if !recoveredArtwork {
            let originalKey = url.deletingPathExtension().lastPathComponent
                .replacingOccurrences(of: " \\(\\d+\\)$", with: "", options: .regularExpression)
            if let artworkURI = try? artworkDestination(key: originalKey),
               FileManager.default.fileExists(atPath: artworkURI.path) {
                result["artworkUri"] = artworkURI.absoluteString
                result["artworkFileName"] = artworkURI.lastPathComponent
            }
        }

        let duration = CMTimeGetSeconds(asset.duration)
        if duration.isFinite && duration > 0 { result["durationSec"] = duration }
        return result
    }

    private func saveArtwork(_ data: Data?, key: String) throws -> URL? {
        guard let data else { return nil }
        let destination = try artworkDestination(key: key)
        try data.write(to: destination, options: .atomic)
        return destination
    }

    private func artworkDestination(key: String) throws -> URL {
        let documents = try FileManager.default.url(
            for: .documentDirectory,
            in: .userDomainMask,
            appropriateFor: nil,
            create: true
        )
        let directory = documents.appendingPathComponent(".runplayer/artwork", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let hash = SHA256.hash(data: Data(key.utf8)).prefix(10)
            .map { String(format: "%02x", $0) }.joined()
        return directory.appendingPathComponent("download-\(hash).jpg")
    }

    private func uniqueDestination(for requestedName: String) throws -> URL {
        let documents = try FileManager.default.url(
            for: .documentDirectory,
            in: .userDomainMask,
            appropriateFor: nil,
            create: true
        )
        let clean = requestedName
            .replacingOccurrences(of: "[\\/:*?\"<>|]", with: "_", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let base = clean.isEmpty ? "Música" : String(clean.prefix(180))
        var destination = documents.appendingPathComponent(base).appendingPathExtension("m4a")
        var suffix = 2
        while FileManager.default.fileExists(atPath: destination.path) {
            destination = documents.appendingPathComponent("\(base) (\(suffix))").appendingPathExtension("m4a")
            suffix += 1
        }
        return destination
    }

    private func exportTaggedAudio(
        source: URL,
        destination: URL,
        title: String,
        artist: String,
        albumArtist: String,
        artwork: Data?
    ) async throws {
        let asset = AVURLAsset(url: source)
        guard let exporter = AVAssetExportSession(asset: asset, presetName: AVAssetExportPresetPassthrough) else {
            throw DownloaderFailure.message("Não foi possível criar as tags")
        }
        exporter.outputURL = destination
        exporter.outputFileType = .m4a

        func textItem(_ identifier: AVMetadataIdentifier, _ value: String) -> AVMutableMetadataItem {
            let item = AVMutableMetadataItem()
            item.identifier = identifier
            item.value = value as NSString
            return item
        }
        var metadata: [AVMetadataItem] = [
            textItem(.commonIdentifierTitle, title),
            textItem(.commonIdentifierArtist, artist),
            textItem(.iTunesMetadataAlbumArtist, albumArtist),
        ]
        if let artwork {
            let item = AVMutableMetadataItem()
            item.identifier = .commonIdentifierArtwork
            item.value = artwork as NSData
            item.dataType = kCMMetadataBaseDataType_JPEG as String
            metadata.append(item)
        }
        exporter.metadata = metadata

        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            exporter.exportAsynchronously {
                switch exporter.status {
                case .completed:
                    continuation.resume()
                case .failed, .cancelled:
                    continuation.resume(throwing: exporter.error ?? DownloaderFailure.message("Falha ao salvar tags"))
                default:
                    continuation.resume(throwing: DownloaderFailure.message("Exportação incompleta"))
                }
            }
        }
    }
}
