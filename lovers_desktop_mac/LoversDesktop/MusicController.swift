import Foundation
import AVFoundation
import Combine

struct MusicTrack: Identifiable, Hashable {
    let fileName: String
    let title: String
    let remoteURL: URL

    var id: String { fileName }
}

/// Downloads the soundtrack once into Application Support and plays it while
/// the app runs. Files live in Application Support (not Caches) because they
/// are user-chosen content rather than disposable data: macOS may purge the
/// Caches directory at any time, which would force a re-download.
final class MusicController: NSObject, ObservableObject, AVAudioPlayerDelegate {
    static let shared = MusicController()

    static let tracks: [MusicTrack] = [
        MusicTrack(fileName: "Jingle_Bells",
                   title: "Jingle Bells",
                   remoteURL: URL(string: "https://lovers-wallpaper-1255750634.cos.ap-guangzhou.myqcloud.com/music/Jingle_Bells.mp3")!),
        MusicTrack(fileName: "We_wish_you_a_merry_christmas",
                   title: "We Wish You a Merry Christmas",
                   remoteURL: URL(string: "https://lovers-wallpaper-1255750634.cos.ap-guangzhou.myqcloud.com/music/We_wish_you_a_merry_christmas.mp3")!)
    ]

    @Published private(set) var isPlaying = false
    @Published private(set) var currentTrack: MusicTrack?
    @Published private(set) var isDownloading = false
    @Published private(set) var status = ""

    private let settings = SnowController.shared.settings
    private var player: AVAudioPlayer?
    private var cancellables = Set<AnyCancellable>()
    private var started = false
    private var waiters: [String: [(Bool) -> Void]] = [:]
    private var downloadsInFlight: Set<String> = []

    private var musicDirectory: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        return base.appendingPathComponent("LoversDesktop/Music", isDirectory: true)
    }

    private func migrateMusicDirectoryIfNeeded() {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        let legacy = base.appendingPathComponent("LoversWallpaper/Music", isDirectory: true)
        let current = musicDirectory
        let fileManager = FileManager.default
        guard fileManager.fileExists(atPath: legacy.path),
              !fileManager.fileExists(atPath: current.path) else { return }
        do {
            try fileManager.createDirectory(at: current.deletingLastPathComponent(), withIntermediateDirectories: true)
            try fileManager.moveItem(at: legacy, to: current)
        } catch {
            print("无法迁移音乐目录：\(error.localizedDescription)")
        }
    }

    private override init() {
        super.init()
    }

    // MARK: Lifecycle

    func start() {
        guard !started else { return }
        started = true
        migrateMusicDirectoryIfNeeded()

        settings.$musicEnabled
            .dropFirst()
            .removeDuplicates()
            .receive(on: RunLoop.main)
            .sink { [weak self] enabled in
                guard let self = self else { return }
                if enabled { self.applySettings() } else { self.stop() }
            }
            .store(in: &cancellables)

        // Warm the cache so switching tracks or shuffling needs no wait. Only
        // do this when music is on, so a user who disabled it never pays for
        // the download.
        if settings.musicEnabled {
            for track in Self.tracks {
                downloadIfNeeded(track) { _ in }
            }
        }
        applySettings()
    }

    /// Plays the configured track (or a random one in shuffle mode).
    func applySettings() {
        guard settings.musicEnabled else {
            stop()
            return
        }
        if settings.musicMode == .shuffle {
            playRandomTrack()
        } else {
            play(index: min(max(0, settings.musicTrackIndex), Self.tracks.count - 1))
        }
    }

    func togglePlay() {
        if let player = player, player.isPlaying {
            player.pause()
            isPlaying = false
        } else if let player = player {
            player.play()
            isPlaying = true
        } else {
            applySettings()
        }
    }

    func playNext() {
        guard settings.musicEnabled else { return }
        if settings.musicMode == .shuffle {
            playRandomTrack()
            return
        }
        let next = (min(max(0, settings.musicTrackIndex), Self.tracks.count - 1) + 1) % Self.tracks.count
        settings.musicTrackIndex = next
        play(index: next)
    }

    // MARK: Playback

    private func playRandomTrack() {
        var index = Int.random(in: 0..<Self.tracks.count)
        if Self.tracks.count > 1, let current = currentTrack,
           let playing = Self.tracks.firstIndex(of: current) {
            while index == playing {
                index = Int.random(in: 0..<Self.tracks.count)
            }
        }
        play(index: index)
    }

    private func play(index: Int) {
        guard Self.tracks.indices.contains(index) else { return }
        let track = Self.tracks[index]
        guard let url = fileURL(for: track) else {
            downloadIfNeeded(track) { [weak self] success in
                guard let self = self, success else { return }
                self.play(index: index)
            }
            return
        }

        player?.stop()
        do {
            let player = try AVAudioPlayer(contentsOf: url)
            player.delegate = self
            player.volume = 0.55
            // A fixed track loops forever; in shuffle mode it stops at the end
            // so the delegate can pick the next random one.
            player.numberOfLoops = settings.musicMode == .shuffle ? 0 : -1
            player.play()
            self.player = player
            currentTrack = track
            isPlaying = true
            status = ""
        } catch {
            status = "无法播放音乐：\(error.localizedDescription)"
            print("Music playback failed: \(error.localizedDescription)")
        }
    }

    func stop() {
        player?.stop()
        player = nil
        isPlaying = false
    }

    func audioPlayerDidFinishPlaying(_ player: AVAudioPlayer, successfully flag: Bool) {
        guard settings.musicEnabled, settings.musicMode == .shuffle else { return }
        playRandomTrack()
    }

    // MARK: Local cache

    private func fileURL(for track: MusicTrack) -> URL? {
        let url = musicDirectory.appendingPathComponent(track.fileName + ".mp3")
        let attributes = try? FileManager.default.attributesOfItem(atPath: url.path)
        let size = (attributes?[.size] as? Int) ?? 0
        return size > 0 ? url : nil
    }

    /// Downloads a track into the local cache. Multiple callers asking for the
    /// same file share a single request.
    private func downloadIfNeeded(_ track: MusicTrack, completion: @escaping (Bool) -> Void) {
        if fileURL(for: track) != nil {
            completion(true)
            return
        }
        waiters[track.fileName, default: []].append(completion)
        guard !downloadsInFlight.contains(track.fileName) else { return }
        downloadsInFlight.insert(track.fileName)
        isDownloading = true
        status = "正在下载音乐…"

        let destination = musicDirectory.appendingPathComponent(track.fileName + ".mp3")
        let directory = musicDirectory
        URLSession.shared.downloadTask(with: track.remoteURL) { [weak self] tempURL, _, error in
            var success = false
            if let tempURL = tempURL, error == nil {
                do {
                    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
                    if FileManager.default.fileExists(atPath: destination.path) {
                        try FileManager.default.removeItem(at: destination)
                    }
                    try FileManager.default.moveItem(at: tempURL, to: destination)
                    success = true
                } catch {
                    print("Music cache write failed: \(error.localizedDescription)")
                }
            } else if let error = error {
                print("Music download failed: \(error.localizedDescription)")
            }

            DispatchQueue.main.async {
                guard let self = self else { return }
                self.downloadsInFlight.remove(track.fileName)
                let callbacks = self.waiters.removeValue(forKey: track.fileName) ?? []
                callbacks.forEach { $0(success) }
                if self.downloadsInFlight.isEmpty {
                    self.isDownloading = false
                    self.status = success ? "" : "音乐下载失败，请检查网络连接。"
                }
            }
        }.resume()
    }
}
