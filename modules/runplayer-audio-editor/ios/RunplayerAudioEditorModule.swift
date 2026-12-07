import AVFoundation
import CoreMedia
import ExpoModulesCore
import Foundation

private enum AudioEditorFailure: LocalizedError {
    case message(String)

    var errorDescription: String? {
        switch self {
        case .message(let text): return text
        }
    }
}

public final class RunplayerAudioEditorModule: Module {
    private var previewPlayer: AVAudioPlayer?
    private var previewTimer: Timer?
    private var previewEnd: TimeInterval = 0

    public func definition() -> ModuleDefinition {
        Name("RunplayerAudioEditor")
        Events("onPreviewProgress")

        OnDestroy { self.stopPreviewOnMain(notify: false) }

        AsyncFunction("analyze") { (uri: String, barCount: Int) throws -> [String: Any] in
            try Self.analyzeAudio(uri: uri, barCount: barCount)
        }

        AsyncFunction("startPreview") { (uri: String, start: Double, end: Double) throws in
            try self.runOnMain {
                try self.startPreviewOnMain(uri: uri, start: start, end: end)
            }
        }

        AsyncFunction("stopPreview") {
            self.runOnMain { self.stopPreviewOnMain(notify: true) }
        }

        AsyncFunction("trim") { (uri: String, start: Double, end: Double) async throws -> [String: Any] in
            self.runOnMain { self.stopPreviewOnMain(notify: false) }
            return try await Self.trimAudio(uri: uri, start: start, end: end)
        }
    }

    private func runOnMain<T>(_ action: () throws -> T) rethrows -> T {
        if Thread.isMainThread { return try action() }
        return try DispatchQueue.main.sync(execute: action)
    }

    private static func fileURL(_ uri: String) throws -> URL {
        if let url = URL(string: uri), url.isFileURL { return url }
        let pathURL = URL(fileURLWithPath: uri)
        guard FileManager.default.fileExists(atPath: pathURL.path) else {
            throw AudioEditorFailure.message("Arquivo de áudio não encontrado")
        }
        return pathURL
    }

    private static func analyzeAudio(uri: String, barCount: Int) throws -> [String: Any] {
        let url = try fileURL(uri)
        let file = try AVAudioFile(forReading: url)
        let totalFrames = file.length
        let sampleRate = file.processingFormat.sampleRate
        guard totalFrames > 0, sampleRate > 0 else {
            throw AudioEditorFailure.message("O arquivo não possui áudio válido")
        }
        let count = max(48, min(barCount, 240))
        var peaks = [Float](repeating: 0, count: count)
        guard let buffer = AVAudioPCMBuffer(
            pcmFormat: file.processingFormat,
            frameCapacity: 8192
        ) else {
            throw AudioEditorFailure.message("Não foi possível analisar o áudio")
        }

        while file.framePosition < totalFrames {
            let firstFrame = file.framePosition
            let remaining = totalFrames - firstFrame
            let frames = AVAudioFrameCount(min(Int64(buffer.frameCapacity), remaining))
            try file.read(into: buffer, frameCount: frames)
            let frameCount = Int(buffer.frameLength)
            if frameCount == 0 { break }
            let channels = Int(file.processingFormat.channelCount)
            let interleaved = file.processingFormat.isInterleaved

            if let data = buffer.floatChannelData {
                for frame in 0..<frameCount {
                    let bucket = min(count - 1, Int((firstFrame + Int64(frame)) * Int64(count) / totalFrames))
                    var amplitude: Float = 0
                    for channel in 0..<channels {
                        let sample = interleaved
                            ? data[0][frame * channels + channel]
                            : data[channel][frame]
                        amplitude = max(amplitude, abs(sample))
                    }
                    peaks[bucket] = max(peaks[bucket], min(amplitude, 1))
                }
            } else if let data = buffer.int16ChannelData {
                for frame in 0..<frameCount {
                    let bucket = min(count - 1, Int((firstFrame + Int64(frame)) * Int64(count) / totalFrames))
                    var amplitude: Float = 0
                    for channel in 0..<channels {
                        let sample = interleaved
                            ? data[0][frame * channels + channel]
                            : data[channel][frame]
                        amplitude = max(amplitude, Float(abs(Int(sample))) / 32768)
                    }
                    peaks[bucket] = max(peaks[bucket], min(amplitude, 1))
                }
            } else if let data = buffer.int32ChannelData {
                for frame in 0..<frameCount {
                    let bucket = min(count - 1, Int((firstFrame + Int64(frame)) * Int64(count) / totalFrames))
                    var amplitude: Float = 0
                    for channel in 0..<channels {
                        let sample = interleaved
                            ? data[0][frame * channels + channel]
                            : data[channel][frame]
                        amplitude = max(amplitude, Float(abs(Int64(sample))) / 2_147_483_648)
                    }
                    peaks[bucket] = max(peaks[bucket], min(amplitude, 1))
                }
            } else {
                throw AudioEditorFailure.message("Formato de áudio não compatível com a forma de onda")
            }
        }

        return [
            "duration": Double(totalFrames) / sampleRate,
            "peaks": peaks.map(Double.init),
        ]
    }

    private func startPreviewOnMain(uri: String, start: Double, end: Double) throws {
        stopPreviewOnMain(notify: false)
        let url = try Self.fileURL(uri)
        let player = try AVAudioPlayer(contentsOf: url)
        let safeStart = max(0, min(start, player.duration))
        let safeEnd = max(safeStart, min(end, player.duration))
        guard safeEnd - safeStart >= 0.05 else {
            throw AudioEditorFailure.message("Selecione um trecho maior para reproduzir")
        }
        try AVAudioSession.sharedInstance().setActive(true)
        player.prepareToPlay()
        player.currentTime = safeStart
        previewEnd = safeEnd
        previewPlayer = player
        player.play()
        sendEvent("onPreviewProgress", ["position": safeStart, "isPlaying": true])

        let timer = Timer(timeInterval: 0.1, repeats: true) { [weak self] timer in
            guard let self, let player = self.previewPlayer else {
                timer.invalidate()
                return
            }
            let position = player.currentTime
            if !player.isPlaying || position >= self.previewEnd {
                self.stopPreviewOnMain(notify: true)
                return
            }
            self.sendEvent("onPreviewProgress", [
                "position": position,
                "isPlaying": true,
            ])
        }
        RunLoop.main.add(timer, forMode: .common)
        previewTimer = timer
    }

    private func stopPreviewOnMain(notify: Bool) {
        previewTimer?.invalidate()
        previewTimer = nil
        let position = previewPlayer?.currentTime ?? 0
        previewPlayer?.stop()
        previewPlayer = nil
        if notify {
            sendEvent("onPreviewProgress", ["position": position, "isPlaying": false])
        }
    }

    private static func trimAudio(
        uri: String,
        start: Double,
        end: Double
    ) async throws -> [String: Any] {
        let source = try fileURL(uri)
        let asset = AVURLAsset(url: source)
        let sourceDuration = CMTimeGetSeconds(asset.duration)
        guard sourceDuration.isFinite, sourceDuration > 0 else {
            throw AudioEditorFailure.message("Não foi possível ler a duração da música")
        }
        let safeStart = max(0, min(start, sourceDuration))
        let safeEnd = max(0, min(end, sourceDuration))
        guard safeEnd - safeStart >= 0.5 else {
            throw AudioEditorFailure.message("O trecho precisa ter pelo menos meio segundo")
        }

        let compatible = AVAssetExportSession.exportPresets(compatibleWith: asset)
        let wantsPassthrough = source.pathExtension.lowercased() == "m4a"
        let preset = wantsPassthrough && compatible.contains(AVAssetExportPresetPassthrough)
            ? AVAssetExportPresetPassthrough
            : AVAssetExportPresetAppleM4A
        guard compatible.contains(preset),
              let exporter = AVAssetExportSession(asset: asset, presetName: preset) else {
            throw AudioEditorFailure.message("Este arquivo não pode ser recortado no iPhone")
        }

        let temporary = source.deletingLastPathComponent()
            .appendingPathComponent(".runplayer-trim-\(UUID().uuidString)")
            .appendingPathExtension("m4a")
        defer { try? FileManager.default.removeItem(at: temporary) }
        exporter.outputURL = temporary
        exporter.outputFileType = .m4a
        exporter.metadata = asset.commonMetadata
        exporter.timeRange = CMTimeRange(
            start: CMTime(seconds: safeStart, preferredTimescale: 600),
            end: CMTime(seconds: safeEnd, preferredTimescale: 600)
        )

        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            exporter.exportAsynchronously {
                switch exporter.status {
                case .completed:
                    continuation.resume()
                case .failed, .cancelled:
                    continuation.resume(throwing: exporter.error ?? AudioEditorFailure.message("Falha ao recortar o áudio"))
                default:
                    continuation.resume(throwing: AudioEditorFailure.message("Exportação incompleta"))
                }
            }
        }

        let newDuration = try validateTrimmedAudio(temporary)
        let target = source.pathExtension.lowercased() == "m4a"
            ? source
            : uniqueM4ATarget(for: source)
        try commitTrimmedAudio(temporary: temporary, source: source, target: target)
        return [
            "oldId": source.lastPathComponent,
            "newId": target.lastPathComponent,
            "uri": target.absoluteString,
            "duration": newDuration,
        ]
    }

    private static func validateTrimmedAudio(_ url: URL) throws -> Double {
        let attributes = try FileManager.default.attributesOfItem(atPath: url.path)
        let size = (attributes[.size] as? NSNumber)?.int64Value ?? 0
        guard size > 0 else {
            throw AudioEditorFailure.message("O recorte gerou um arquivo vazio")
        }
        let file = try AVAudioFile(forReading: url)
        let duration = Double(file.length) / file.processingFormat.sampleRate
        guard duration.isFinite, duration >= 0.45 else {
            throw AudioEditorFailure.message("O arquivo recortado não passou na validação")
        }
        return duration
    }

    private static func uniqueM4ATarget(for source: URL) -> URL {
        let folder = source.deletingLastPathComponent()
        let base = source.deletingPathExtension().lastPathComponent
        var target = folder.appendingPathComponent(base).appendingPathExtension("m4a")
        var suffix = 2
        while FileManager.default.fileExists(atPath: target.path) {
            target = folder.appendingPathComponent("\(base) (recortada \(suffix))")
                .appendingPathExtension("m4a")
            suffix += 1
        }
        return target
    }

    private static func commitTrimmedAudio(
        temporary: URL,
        source: URL,
        target: URL
    ) throws {
        let fm = FileManager.default
        if source == target {
            let backup = source.deletingLastPathComponent()
                .appendingPathComponent(".runplayer-backup-\(UUID().uuidString)")
                .appendingPathExtension(source.pathExtension)
            try fm.moveItem(at: source, to: backup)
            do {
                try fm.moveItem(at: temporary, to: source)
                try? fm.removeItem(at: backup)
            } catch {
                try? fm.removeItem(at: source)
                try? fm.moveItem(at: backup, to: source)
                throw error
            }
            return
        }

        try fm.moveItem(at: temporary, to: target)
        do {
            try fm.removeItem(at: source)
        } catch {
            try? fm.removeItem(at: target)
            throw error
        }
    }
}
