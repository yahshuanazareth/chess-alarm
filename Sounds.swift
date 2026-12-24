import AudioToolbox
import AVFoundation
import UIKit

struct SoundItem: Codable, Identifiable, Equatable {
    var id: String
    var name: String
    /// File iOS plays when the alarm goes off (under 30 seconds).
    var alarmFile: String
    /// Full-length original, played once the app is open. Nil for built-in sounds.
    var fullFile: String?
}

enum SoundLibrary {
    static let builtIn = [
        SoundItem(id: "Siren", name: "Siren", alarmFile: "Siren.caf", fullFile: nil),
        SoundItem(id: "Beeper", name: "Beeper", alarmFile: "Beeper.caf", fullFile: nil),
        SoundItem(id: "Chime", name: "Chime", alarmFile: "Chime.caf", fullFile: nil)
    ]

    static var custom: [SoundItem] {
        get { Store.load([SoundItem].self, "customSounds") ?? [] }
        set { Store.save(newValue, "customSounds") }
    }

    static var all: [SoundItem] { builtIn + custom }

    static func find(_ id: String) -> SoundItem { all.first { $0.id == id } ?? builtIn[0] }

    static func playbackURL(_ sound: SoundItem) -> URL? {
        if let full = sound.fullFile {
            let url = originalsFolder.appendingPathComponent(full)
            if FileManager.default.fileExists(atPath: url.path) { return url }
        }
        return Bundle.main.url(forResource: sound.alarmFile, withExtension: nil)
            ?? Bundle.main.url(forResource: "Siren", withExtension: "caf")
    }

    static var originalsFolder: URL { folder(.documentDirectory, "Sounds") }
    /// iOS looks here for sounds an app adds after it was installed.
    static var alertFolder: URL { folder(.libraryDirectory, "Sounds") }

    private static func folder(_ base: FileManager.SearchPathDirectory, _ name: String) -> URL {
        let url = FileManager.default.urls(for: base, in: .userDomainMask)[0].appendingPathComponent(name, isDirectory: true)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    /// Copies the picked file in and makes a 29-second looped version for the alarm itself.
    static func importSound(from picked: URL) throws -> SoundItem {
        let scoped = picked.startAccessingSecurityScopedResource()
        defer { if scoped { picked.stopAccessingSecurityScopedResource() } }
        let id = UUID().uuidString
        let full = id + "." + picked.pathExtension
        let fullURL = originalsFolder.appendingPathComponent(full)
        try FileManager.default.copyItem(at: picked, to: fullURL)
        do {
            try makeAlertVersion(of: fullURL, at: alertFolder.appendingPathComponent(id + ".caf"))
        } catch {
            try? FileManager.default.removeItem(at: fullURL)
            throw error
        }
        let item = SoundItem(id: id, name: picked.deletingPathExtension().lastPathComponent, alarmFile: id + ".caf", fullFile: full)
        custom.append(item)
        return item
    }

    static func delete(_ sound: SoundItem) {
        guard let full = sound.fullFile else { return }
        try? FileManager.default.removeItem(at: originalsFolder.appendingPathComponent(full))
        try? FileManager.default.removeItem(at: alertFolder.appendingPathComponent(sound.alarmFile))
        custom.removeAll { $0.id == sound.id }
    }

    private static func makeAlertVersion(of source: URL, at destination: URL) throws {
        struct BadAudio: LocalizedError { var errorDescription: String? { "That file has no audio I can read." } }
        let input = try AVAudioFile(forReading: source)
        let format = input.processingFormat
        let total = AVAudioFrameCount(format.sampleRate * 29)
        guard let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: total) else { throw BadAudio() }
        try input.read(into: buffer, frameCount: total)
        let clip = buffer.frameLength
        guard clip > 0 else { throw BadAudio() }
        let settings: [String: Any] = [
            AVFormatIDKey: kAudioFormatLinearPCM,
            AVSampleRateKey: format.sampleRate,
            AVNumberOfChannelsKey: format.channelCount,
            AVLinearPCMBitDepthKey: 16,
            AVLinearPCMIsFloatKey: false,
            AVLinearPCMIsBigEndianKey: false
        ]
        let output = try AVAudioFile(forWriting: destination, settings: settings,
                                     commonFormat: format.commonFormat, interleaved: format.isInterleaved)
        var written: AVAudioFrameCount = 0
        while written < total {
            buffer.frameLength = min(clip, total - written)
            try output.write(from: buffer)
            written += buffer.frameLength
        }
    }
}

/// Plays the alarm inside the app. It ignores the silent switch and carries on if you leave the app.
@MainActor
final class Ringer {
    private var player: AVAudioPlayer?
    var isOn: Bool { player != nil }

    func start(_ sound: SoundItem, loop: Bool = true) {
        try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .default)
        try? AVAudioSession.sharedInstance().setActive(true)
        guard let url = SoundLibrary.playbackURL(sound) else { return }
        var made = try? AVAudioPlayer(contentsOf: url)
        if made == nil, let fallback = Bundle.main.url(forResource: "Siren", withExtension: "caf") {
            made = try? AVAudioPlayer(contentsOf: fallback)
        }
        player = made
        player?.numberOfLoops = loop ? -1 : 0
        player?.play()
    }

    /// Restarts after a phone call or other interruption, and dips while you're solving.
    func keepAlive(quiet: Bool) {
        guard let player else { return }
        player.volume = quiet ? 0.25 : 1
        if !player.isPlaying {
            try? AVAudioSession.sharedInstance().setActive(true)
            player.play()
        }
        if !quiet { AudioServicesPlaySystemSound(kSystemSoundID_Vibrate) }
    }

    func stop() {
        player?.stop()
        player = nil
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }
}
