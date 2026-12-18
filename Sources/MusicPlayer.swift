import SwiftUI
import AVFoundation
import Combine
import MediaPlayer
import UIKit

// MARK: - Music Track Model

struct MusicTrack: Identifiable, Equatable, Codable {
    let id: String
    let title: String
    let artist: String
    let artworkURL: String?
    let streamURL: String?
    let duration: TimeInterval
    let collectionName: String?

    init(id: String, title: String, artist: String, artworkURL: String?, streamURL: String?, duration: TimeInterval, collectionName: String?) {
        self.id = id
        self.title = title
        self.artist = artist
        self.artworkURL = artworkURL
        self.streamURL = streamURL
        self.duration = duration
        self.collectionName = collectionName
    }

    // For iTunes compatibility (preview only)
    static func from(iTunesResult: [String: Any]) -> MusicTrack? {
        guard let trackId = iTunesResult["trackId"] as? Int,
              let trackName = iTunesResult["trackName"] as? String,
              let artistName = iTunesResult["artistName"] as? String,
              let trackTimeMillis = iTunesResult["trackTimeMillis"] as? Int,
              let previewUrl = iTunesResult["previewUrl"] as? String else { return nil }

        let artworkUrl = iTunesResult["artworkUrl100"] as? String
        let collectionName = iTunesResult["collectionName"] as? String

        return MusicTrack(
            id: "\(trackId)",
            title: trackName,
            artist: artistName,
            artworkURL: artworkUrl,
            streamURL: previewUrl,  // iTunes only has preview
            duration: TimeInterval(trackTimeMillis) / 1000,
            collectionName: collectionName
        )
    }

    // For Invidious/YouTube results (full audio)
    static func from(invidiousResult: [String: Any], baseURL: String = "https://yewtu.be") -> MusicTrack? {
        // Try multiple possible field names for compatibility across instances
        let videoId = (invidiousResult["videoId"] as? String)
            ?? (invidiousResult["id"] as? String)
        let title = (invidiousResult["title"] as? String)
            ?? (invidiousResult["name"] as? String)
        let author = (invidiousResult["author"] as? String)
            ?? (invidiousResult["channel"] as? String)
            ?? (invidiousResult["authorName"] as? String)
        let lengthSeconds = (invidiousResult["lengthSeconds"] as? Int)
            ?? (invidiousResult["duration"] as? Int)
            ?? (invidiousResult["length"] as? Int)

        guard let videoId = videoId, !videoId.isEmpty,
              let title = title, !title.isEmpty,
              let author = author, !author.isEmpty,
              let lengthSeconds = lengthSeconds, lengthSeconds > 0 else { return nil }

        // Thumbnails
        let videoThumbnails = invidiousResult["videoThumbnails"] as? [[String: Any]]
        let artworkUrl = videoThumbnails?.first?["url"] as? String
            ?? "https://img.youtube.com/vi/\(videoId)/hqdefault.jpg"

        // Stream URL - use the instance's base URL for consistency
        let cleanBaseURL = baseURL.replacingOccurrences(of: "/api/v1", with: "")
        let streamURL = "\(cleanBaseURL)/api/v1/streams/\(videoId)"

        return MusicTrack(
            id: videoId,
            title: title,
            artist: author,
            artworkURL: artworkUrl,
            streamURL: streamURL,
            duration: TimeInterval(lengthSeconds),
            collectionName: nil
        )
    }
}

// MARK: - Music Search Service (Invidious / YouTube)

@MainActor
final class MusicSearchService: ObservableObject {
    static let shared = MusicSearchService()

    // Public Invidious instances (open-source YouTube frontends)
    private let instances = [
        "https://yewtu.be",
        "https://inv.nadeko.net",
        "https://yewtu.heberfast.fr",
        "https://inv.vern.cc",
        "https://y.artemislena.eu"
    ]
    private var currentInstanceIndex = 0
    private var cancellables = Set<AnyCancellable>()

    private var currentBaseURL: String {
        instances[currentInstanceIndex]
    }

    func search(query: String) async throws -> [MusicTrack] {
        guard !query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return [] }

        let encodedQuery = query.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? ""
        // Try without type=music filter first (broader results), fallback to with filter
        let urls = [
            "\(currentBaseURL)/api/v1/search?q=\(encodedQuery)&sort_by=relevance",
            "\(currentBaseURL)/api/v1/search?q=\(encodedQuery)&type=music&sort_by=relevance"
        ]

        for urlString in urls {
            guard let url = URL(string: urlString) else { continue }

            do {
                let (data, _) = try await URLSession.shared.data(from: url)

                guard let json = try JSONSerialization.jsonObject(with: data) as? [String: Any],
                      let results = json["items"] as? [[String: Any]] else {
                    continue
                }

                let tracks = results.compactMap { MusicTrack.from(invidiousResult: $0, baseURL: currentBaseURL) }
                if !tracks.isEmpty { return tracks }
            } catch {
                print("Search failed on \(urlString): \(error)")
                continue
            }
        }

        // Try next instance on failure
        await tryNextInstance()
        if currentInstanceIndex > 0 {
            return try await search(query: query)
        }
        throw URLError(.badServerResponse)
    }

    private func tryNextInstance() async {
        currentInstanceIndex = (currentInstanceIndex + 1) % instances.count
        print("Switching to Invidious instance: \(instances[currentInstanceIndex])")
    }
}

// MARK: - Background Music Player

final class MusicPlayer: ObservableObject {
    static let shared = MusicPlayer()

    @Published var currentTrack: MusicTrack?
    @Published var isPlaying = false
    @Published var progress: Double = 0
    @Published var currentTime: TimeInterval = 0
    @Published var volume: Float = 1.0
    @Published var queue: [MusicTrack] = []
    @Published var currentIndex: Int = 0
    @Published var repeatMode: RepeatMode = .off
    @Published var shuffleMode: Bool = false

    private var player: AVPlayer?
    private var timeObserver: Any?
    private var playerItemContext = 0
    private var cancellables = Set<AnyCancellable>()

    enum RepeatMode: Int, CaseIterable {
        case off = 0
        case all = 1
        case one = 2

        var icon: String {
            switch self {
            case .off: return "repeat"
            case .all: return "repeat"
            case .one: return "repeat.1"
            }
        }

        var color: Color {
            switch self {
            case .off: return .white.opacity(0.5)
            case .all: return Color(hex: 0x1DB954)
            case .one: return Color(hex: 0x1DB954)
            }
        }
    }

    private init() {
        setupAudioSession()
        setupRemoteCommands()
        loadPersistedState()
    }

    private func setupAudioSession() {
        do {
            let session = AVAudioSession.sharedInstance()
            try session.setCategory(.playback, mode: .default, options: [.mixWithOthers, .allowAirPlay])
            try session.setActive(true)
        } catch {
            print("Failed to setup audio session: \(error)")
        }
    }

    private func setupRemoteCommands() {
        let commandCenter = MPRemoteCommandCenter.shared()

        commandCenter.playCommand.addTarget { [weak self] _ in
            self?.play()
            return .success
        }

        commandCenter.pauseCommand.addTarget { [weak self] _ in
            self?.pause()
            return .success
        }

        commandCenter.nextTrackCommand.addTarget { [weak self] _ in
            self?.next()
            return .success
        }

        commandCenter.previousTrackCommand.addTarget { [weak self] _ in
            self?.previous()
            return .success
        }

        commandCenter.changePlaybackPositionCommand.addTarget { [weak self] event in
            if let event = event as? MPChangePlaybackPositionCommandEvent {
                self?.seek(to: event.positionTime)
                return .success
            }
            return .commandFailed
        }
    }

    private func loadPersistedState() {
        volume = UserDefaults.standard.float(forKey: "musicVolume")
        if volume == 0 { volume = 1.0 }
        repeatMode = RepeatMode(rawValue: UserDefaults.standard.integer(forKey: "musicRepeatMode")) ?? .off
        shuffleMode = UserDefaults.standard.bool(forKey: "musicShuffleMode")
    }

    func play(track: MusicTrack, queue: [MusicTrack] = [], startIndex: Int = 0) {
        self.queue = queue.isEmpty ? [track] : queue
        self.currentIndex = startIndex
        self.currentTrack = track
        playCurrentTrack()
    }

    func playCurrentTrack() {
        guard currentIndex < queue.count else { return }
        let track = queue[currentIndex]
        currentTrack = track

        // Use streamURL (full audio from Invidious) - no more previewURL
        guard let urlString = track.streamURL, let url = URL(string: urlString) else {
            print("No stream URL available for track: \(track.title)")
            return
        }

        // Clean up previous player
        cleanup()

        let playerItem = AVPlayerItem(url: url)
        player = AVPlayer(playerItem: playerItem)
        player?.volume = volume

        // Add observer for playback progress
        addPeriodicTimeObserver()

        // Observe player item status
        playerItem.publisher(for: \AVPlayerItem.status)
            .sink { [weak self] status in
                if status == .readyToPlay {
                    self?.player?.play()
                    self?.isPlaying = true
                    self?.updateNowPlayingInfo()
                } else if status == .failed {
                    self?.isPlaying = false
                    print("Player item failed: \(playerItem.error?.localizedDescription ?? "unknown")")
                }
            }
            .store(in: &cancellables)

        // Observe end of playback
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(playerDidFinishPlaying),
            name: .AVPlayerItemDidPlayToEndTime,
            object: playerItem
        )

        // Update now playing info
        updateNowPlayingInfo()
    }

    private func addPeriodicTimeObserver() {
        guard let player = player else { return }
        let interval = CMTime(seconds: 0.5, preferredTimescale: CMTimeScale(NSEC_PER_SEC))
        timeObserver = player.addPeriodicTimeObserver(forInterval: interval, queue: .main) { [weak self] time in
            self?.currentTime = time.seconds
            if let duration = self?.player?.currentItem?.duration.seconds, duration > 0 {
                self?.progress = time.seconds / duration
            }
            self?.updateNowPlayingInfo()
        }
    }

    @objc private func playerDidFinishPlaying() {
        handleTrackFinished()
    }

    private func handleTrackFinished() {
        switch repeatMode {
        case .one:
            seek(to: 0)
            play()
        case .all, .off:
            next()
        }
    }

    func play() {
        player?.play()
        isPlaying = true
        updateNowPlayingInfo()
    }

    func pause() {
        player?.pause()
        isPlaying = false
        updateNowPlayingInfo()
    }

    func togglePlayPause() {
        if isPlaying { pause() } else { play() }
    }

    func next() {
        guard !queue.isEmpty else { return }

        if shuffleMode {
            currentIndex = Int.random(in: 0..<queue.count)
        } else {
            currentIndex = (currentIndex + 1) % queue.count
        }
        playCurrentTrack()
    }

    func previous() {
        guard !queue.isEmpty else { return }

        if shuffleMode {
            currentIndex = Int.random(in: 0..<queue.count)
        } else {
            currentIndex = (currentIndex - 1 + queue.count) % queue.count
        }
        playCurrentTrack()
    }

    func seek(to time: TimeInterval) {
        let cmTime = CMTime(seconds: time, preferredTimescale: CMTimeScale(NSEC_PER_SEC))
        player?.seek(to: cmTime)
    }

    func setVolume(_ volume: Float) {
        self.volume = max(0, min(1, volume))
        player?.volume = self.volume
        UserDefaults.standard.set(self.volume, forKey: "musicVolume")
    }

    func toggleRepeat() {
        repeatMode = RepeatMode(rawValue: (repeatMode.rawValue + 1) % RepeatMode.allCases.count) ?? .off
        UserDefaults.standard.set(repeatMode.rawValue, forKey: "musicRepeatMode")
    }

    func toggleShuffle() {
        shuffleMode.toggle()
        UserDefaults.standard.set(shuffleMode, forKey: "musicShuffleMode")
    }

    func addToQueue(_ track: MusicTrack) {
        queue.append(track)
    }

    func removeFromQueue(at index: Int) {
        guard index < queue.count else { return }
        queue.remove(at: index)
        if index < currentIndex { currentIndex -= 1 }
    }

    func clearQueue() {
        queue.removeAll()
        currentIndex = 0
    }

    private func updateNowPlayingInfo() {
        guard let track = currentTrack else { return }

        var nowPlayingInfo = [String: Any]()
        nowPlayingInfo[MPMediaItemPropertyTitle] = track.title
        nowPlayingInfo[MPMediaItemPropertyArtist] = track.artist
        nowPlayingInfo[MPMediaItemPropertyAlbumTitle] = track.collectionName ?? ""
        nowPlayingInfo[MPNowPlayingInfoPropertyElapsedPlaybackTime] = currentTime
        nowPlayingInfo[MPMediaItemPropertyPlaybackDuration] = track.duration
        nowPlayingInfo[MPNowPlayingInfoPropertyPlaybackRate] = isPlaying ? 1.0 : 0.0

        if let artworkURL = track.artworkURL, let url = URL(string: artworkURL) {
            // Load artwork asynchronously
            Task {
                do {
                    let (data, _) = try await URLSession.shared.data(from: url)
                    if let image = UIImage(data: data) {
                        let artwork = MPMediaItemArtwork(boundsSize: image.size) { _ in image }
                        nowPlayingInfo[MPMediaItemPropertyArtwork] = artwork
                        MPNowPlayingInfoCenter.default().nowPlayingInfo = nowPlayingInfo
                    }
                } catch {
                    print("Failed to load artwork: \(error)")
                }
            }
        }

        MPNowPlayingInfoCenter.default().nowPlayingInfo = nowPlayingInfo
    }

    private func cleanup() {
        if let observer = timeObserver, let player = player {
            player.removeTimeObserver(observer)
        }
        timeObserver = nil
        NotificationCenter.default.removeObserver(self, name: .AVPlayerItemDidPlayToEndTime, object: nil)
        cancellables.removeAll()
        player?.pause()
        player = nil
    }

    deinit {
        cleanup()
    }
}

// MARK: - Music Player UI (MusicSim)

final class MusicSim: ToySim {
    @ObservedObject private var player = MusicPlayer.shared
    @ObservedObject private var searchService = MusicSearchService.shared
    @State private var searchQuery = ""
    @State private var searchResults: [MusicTrack] = []
    @State private var isSearching = false
    @State private var showSearch = true
    @State private var selectedTrack: MusicTrack?
    @State private var dragOffset: CGFloat = 0
    @State private var nowPlayingExpanded = false

    // Visualization
    private var waveformBars: [CGFloat] = Array(repeating: 0.1, count: 32)
    private var lastUpdate = 0.0

    override init(color: Color) {
        super.init(color: color)
        // Load any cached search results or queue
    }

    override func update(_ dt: Double) {
        time += dt

        // Animate waveform bars when playing
        if player.isPlaying {
            for i in waveformBars.indices {
                let target = CGFloat.random(in: 0.15...1.0)
                waveformBars[i] = waveformBars[i] * 0.6 + target * 0.4
            }
        } else {
            for i in waveformBars.indices {
                waveformBars[i] = waveformBars[i] * 0.9 + 0.1 * 0.1
            }
        }

        // Auto-hide search after selecting a track
        if !showSearch && searchResults.isEmpty {
            showSearch = true
        }
    }

    override func draw(_ ctx: inout GraphicsContext) {
        var g = ctx
        g.addFilter(glow)

        if showSearch || player.currentTrack == nil {
            drawSearchView(&g)
        } else {
            drawNowPlayingView(&g)
        }

        // Draw search results overlay
        if showSearch && !searchResults.isEmpty {
            drawSearchResults(&g)
        }
    }

    private func drawSearchView(_ ctx: inout GraphicsContext) {
        let iconSize = R * 0.35

        // Search icon background
        var iconBg = ctx
        iconBg.opacity = 0.15
        iconBg.fill(circlePath(CGPoint(x: 0, y: -R * 0.15), iconSize), with: .color(color))

        // Search icon
        var searchIcon = Path()
        let iconR = R * 0.14
        searchIcon.addEllipse(in: CGRect(x: -iconR, y: -R * 0.15 - iconR, width: iconR * 2, height: iconR * 2))
        searchIcon.move(to: CGPoint(x: iconR * 0.7, y: -R * 0.15 + iconR * 0.7))
        searchIcon.addLine(to: CGPoint(x: iconR * 1.3, y: -R * 0.15 + iconR * 1.3))
        ctx.stroke(searchIcon, with: .color(color), style: StrokeStyle(lineWidth: 3, lineCap: .round))

        // "Search Music" text
        label(ctx, "Search Music", size: R * 0.09, at: CGPoint(x: 0, y: R * 0.25), color: color)
        label(ctx, "Tap to search iTunes", size: R * 0.055, at: CGPoint(x: 0, y: R * 0.38), opacity: 0.5)
    }

    private func drawSearchResults(_ ctx: inout GraphicsContext) {
        // This would be better handled by SwiftUI overlay
        // Drawing here for visual feedback
        let resultCount = min(searchResults.count, 5)
        let itemHeight = R * 0.18
        let startY = -R * 0.6

        for i in 0..<resultCount {
            let track = searchResults[i]
            let y = startY + CGFloat(i) * itemHeight
            let rect = CGRect(x: -R * 0.85, y: y, width: R * 1.7, height: itemHeight * 0.9)

            var itemCtx = ctx
            itemCtx.opacity = 0.9
            itemCtx.fill(Path(roundedRect: rect, cornerRadius: 8), with: .color(Color.black.opacity(0.6)))
            itemCtx.stroke(Path(roundedRect: rect, cornerRadius: 8), with: .color(color.opacity(0.3)), lineWidth: 1)

            // Track title
            label(itemCtx, track.title, size: R * 0.06, at: CGPoint(x: -R * 0.75, y: y + itemHeight * 0.2), color: .white)
            // Artist
            label(itemCtx, track.artist, size: R * 0.045, at: CGPoint(x: -R * 0.75, y: y + itemHeight * 0.55), opacity: 0.6, color: color)
            // Duration
            label(itemCtx, formatDuration(track.duration), size: R * 0.04, at: CGPoint(x: R * 0.7, y: y + itemHeight * 0.35), opacity: 0.5, color: .white)
        }
    }

    private func drawNowPlayingView(_ ctx: inout GraphicsContext) {
        guard let track = player.currentTrack else { return }

        // Artwork background
        let artworkSize = R * (nowPlayingExpanded ? 0.7 : 0.5)

        // Pulsing glow behind artwork
        if player.isPlaying {
            let pulse = 1 + 0.1 * CGFloat(sin(time * 4))
            var glowCtx = ctx
            glowCtx.opacity = 0.3
            glowCtx.addFilter(.shadow(color: color, radius: 30 * pulse))
            glowCtx.fill(circlePath(CGPoint(x: 0, y: -R * 0.1), artworkSize * pulse), with: .color(color))
        }

        // Artwork placeholder / album art
        let artCtx = ctx
        artCtx.fill(circlePath(CGPoint(x: 0, y: -R * 0.1), artworkSize), with: .color(Color.black.opacity(0.4)))
        artCtx.stroke(circlePath(CGPoint(x: 0, y: -R * 0.1), artworkSize), with: .color(color.opacity(0.5)), lineWidth: 2)

        // Music note icon in center
        let noteSize = artworkSize * 0.4
        drawMusicNote(&ctx, at: CGPoint(x: 0, y: -R * 0.1), size: noteSize)

        // Waveform visualization
        if player.isPlaying {
            drawWaveform(&ctx)
        }

        // Track info
        let infoY = R * 0.25
        label(ctx, track.title, size: R * 0.08, at: CGPoint(x: 0, y: infoY), color: .white)
        label(ctx, track.artist, size: R * 0.055, at: CGPoint(x: 0, y: infoY + R * 0.1), opacity: 0.7, color: color)

        // Progress bar
        let progressWidth = R * 1.4
        let progressY = infoY + R * 0.22
        let progressRect = CGRect(x: -progressWidth/2, y: progressY, width: progressWidth, height: 4)

        // Background
        var bgCtx = ctx
        bgCtx.opacity = 0.3
        bgCtx.fill(Path(roundedRect: progressRect, cornerRadius: 2), with: .color(.white))

        // Progress fill
        let fillWidth = progressWidth * CGFloat(player.progress)
        if fillWidth > 0 {
            var fillCtx = ctx
            fillCtx.addFilter(.shadow(color: color, radius: 4))
            fillCtx.fill(Path(roundedRect: CGRect(x: -progressWidth/2, y: progressY, width: fillWidth, height: 4), cornerRadius: 2), with: .color(color))
        }

        // Time labels
        label(ctx, formatDuration(player.currentTime), size: R * 0.035, at: CGPoint(x: -progressWidth/2 - 10, y: progressY + 12), opacity: 0.5)
        label(ctx, formatDuration(track.duration), size: R * 0.035, at: CGPoint(x: progressWidth/2 + 10, y: progressY + 12), opacity: 0.5)

        // Control buttons
        drawControls(&ctx, at: progressY + R * 0.15)

        // Queue indicator
        if player.queue.count > 1 {
            label(ctx, "Queue: \(player.queue.count) tracks", size: R * 0.04, at: CGPoint(x: 0, y: R * 0.75), opacity: 0.5, color: color)
        }
    }

    private func drawWaveform(_ ctx: inout GraphicsContext) {
        let barCount = waveformBars.count
        let barWidth = (R * 1.5) / CGFloat(barCount)
        let maxHeight = R * 0.35
        let centerY = -R * 0.1

        for i in 0..<barCount {
            let height = maxHeight * waveformBars[i]
            let x = -R * 0.75 + CGFloat(i) * barWidth
            let rect = CGRect(x: x, y: centerY - height/2, width: barWidth * 0.6, height: height)

            var barCtx = ctx
            barCtx.opacity = 0.7
            barCtx.addFilter(.shadow(color: color, radius: 3))
            barCtx.fill(Path(roundedRect: rect, cornerRadius: 1), with: .color(color))
        }
    }

    private func drawMusicNote(_ ctx: inout GraphicsContext, at point: CGPoint, size: CGFloat) {
        var noteCtx = ctx
        noteCtx.opacity = 0.8

        let path = Path { p in
            // Note head
            p.addEllipse(in: CGRect(x: point.x - size * 0.3, y: point.y + size * 0.15, width: size * 0.6, height: size * 0.45).offsetBy(dx: size * 0.25, dy: 0))
            // Stem
            p.move(to: CGPoint(x: point.x + size * 0.45, y: point.y + size * 0.15))
            p.addLine(to: CGPoint(x: point.x + size * 0.45, y: point.y - size * 0.6))
            // Flag
            p.move(to: CGPoint(x: point.x + size * 0.45, y: point.y - size * 0.6))
            p.addQuadCurve(to: CGPoint(x: point.x + size * 0.85, y: point.y - size * 0.4), control: CGPoint(x: point.x + size * 0.7, y: point.y - size * 0.5))
        }
        noteCtx.stroke(path, with: .color(.white), style: StrokeStyle(lineWidth: max(2, size * 0.08), lineCap: .round, lineJoin: .round))
    }

    private func drawControls(_ ctx: inout GraphicsContext, at y: CGFloat) {
        let buttonSize = R * 0.13
        let spacing = R * 0.22
        let centerX: CGFloat = 0

        // Shuffle
        drawIconButton(&ctx, icon: "shuffle", at: CGPoint(x: centerX - spacing * 2, y: y), size: buttonSize * 0.7, active: player.shuffleMode)

        // Previous
        drawIconButton(&ctx, icon: "backward.fill", at: CGPoint(x: centerX - spacing, y: y), size: buttonSize, isMain: true)

        // Play/Pause
        let playIcon = player.isPlaying ? "pause.fill" : "play.fill"
        drawIconButton(&ctx, icon: playIcon, at: CGPoint(x: centerX, y: y), size: buttonSize * 1.3, isMain: true, highlighted: true)

        // Next
        drawIconButton(&ctx, icon: "forward.fill", at: CGPoint(x: centerX + spacing, y: y), size: buttonSize, isMain: true)

        // Repeat
        drawIconButton(&ctx, icon: player.repeatMode.icon, at: CGPoint(x: centerX + spacing * 2, y: y), size: buttonSize * 0.7, active: player.repeatMode != .off, badge: player.repeatMode == .one)

        // Volume indicator
        let volX = centerX + spacing * 2.8
        drawVolumeIndicator(&ctx, at: CGPoint(x: volX, y: y), size: buttonSize * 0.6)
    }

    private func drawIconButton(_ ctx: inout GraphicsContext, icon: String, at point: CGPoint, size: CGFloat, isMain: Bool = false, highlighted: Bool = false, active: Bool = false, badge: Bool = false) {
        // Background circle for main buttons
        if isMain {
            var bg = ctx
            if highlighted {
                bg.addFilter(.shadow(color: color, radius: 15))
                bg.fill(circlePath(point, size * 0.7), with: .color(color))
            } else {
                bg.opacity = 0.2
                bg.fill(circlePath(point, size * 0.7), with: .color(color))
            }
        }

        // Icon
        let iconSize = isMain ? size * 0.55 : size * 0.45

        // We can't draw SwiftUI Image directly in GraphicsContext, so draw a placeholder
        // For actual icons, we'd use SF Symbols rendering
        var iconCtx = ctx
        iconCtx.opacity = highlighted || active ? 1 : (active ? 0.9 : 0.7)
        if icon.contains("play") {
            // Play triangle
            let triangle = Path { p in
                let r = iconSize * 0.5
                p.move(to: CGPoint(x: point.x - r * 0.3, y: point.y - r))
                p.addLine(to: CGPoint(x: point.x + r, y: point.y))
                p.addLine(to: CGPoint(x: point.x - r * 0.3, y: point.y + r))
                p.closeSubpath()
            }
            iconCtx.fill(triangle, with: .color(highlighted ? .black : (active ? color : .white)))
        } else if icon.contains("pause") {
            // Pause bars
            let barW = iconSize * 0.15
            iconCtx.fill(circlePath(CGPoint(x: point.x - barW * 1.5, y: point.y), barW), with: .color(highlighted ? .black : (active ? color : .white)))
            iconCtx.fill(circlePath(CGPoint(x: point.x + barW * 1.5, y: point.y), barW), with: .color(highlighted ? .black : (active ? color : .white)))
        } else if icon.contains("backward") {
            // Previous
            let path = Path { p in
                let r = iconSize * 0.5
                p.move(to: CGPoint(x: point.x + r * 0.3, y: point.y - r))
                p.addLine(to: CGPoint(x: point.x - r, y: point.y))
                p.addLine(to: CGPoint(x: point.x + r * 0.3, y: point.y + r))
                p.closeSubpath()
                p.move(to: CGPoint(x: point.x - r * 0.2, y: point.y - r))
                p.addLine(to: CGPoint(x: point.x - r * 0.2, y: point.y + r))
            }
            iconCtx.fill(path, with: .color(highlighted ? .black : (active ? color : .white)))
        } else if icon.contains("forward") {
            // Next
            let path = Path { p in
                let r = iconSize * 0.5
                p.move(to: CGPoint(x: point.x - r * 0.3, y: point.y - r))
                p.addLine(to: CGPoint(x: point.x + r, y: point.y))
                p.addLine(to: CGPoint(x: point.x - r * 0.3, y: point.y + r))
                p.closeSubpath()
                p.move(to: CGPoint(x: point.x + r * 0.2, y: point.y - r))
                p.addLine(to: CGPoint(x: point.x + r * 0.2, y: point.y + r))
            }
            iconCtx.fill(path, with: .color(highlighted ? .black : (active ? color : .white)))
        } else if icon.contains("repeat") {
            // Repeat icon
            let r = iconSize * 0.45
            let path = Path { p in
                p.move(to: CGPoint(x: point.x + r, y: point.y - r * 0.5))
                p.addLine(to: CGPoint(x: point.x + r, y: point.y + r * 0.5))
                p.addArc(center: CGPoint(x: point.x, y: point.y + r * 0.5), radius: r, startAngle: .degrees(0), endAngle: .degrees(180), clockwise: false)
                p.addLine(to: CGPoint(x: point.x - r, y: point.y - r * 0.5))
                // Arrow head
                p.move(to: CGPoint(x: point.x + r * 0.7, y: point.y - r * 0.5))
                p.addLine(to: CGPoint(x: point.x + r, y: point.y - r))
                p.addLine(to: CGPoint(x: point.x + r, y: point.y))
            }
            iconCtx.stroke(path, with: .color(active ? color : .white.opacity(0.7)), style: StrokeStyle(lineWidth: max(1.5, iconSize * 0.1), lineCap: .round, lineJoin: .round))
            if badge {
                // "1" badge
                label(iconCtx, "1", size: iconSize * 0.35, at: CGPoint(x: point.x - r * 0.3, y: point.y + r * 0.1), color: active ? color : .white.opacity(0.7))
            }
        } else if icon.contains("shuffle") {
            // Shuffle icon
            let r = iconSize * 0.5
            let path = Path { p in
                p.move(to: CGPoint(x: point.x - r, y: point.y - r * 0.3))
                p.addLine(to: CGPoint(x: point.x + r * 0.3, y: point.y + r))
                p.addLine(to: CGPoint(x: point.x - r * 0.3, y: point.y - r))
                p.move(to: CGPoint(x: point.x + r, y: point.y + r * 0.3))
                p.addLine(to: CGPoint(x: point.x - r * 0.3, y: point.y - r))
                p.addLine(to: CGPoint(x: point.x + r * 0.3, y: point.y + r))
            }
            iconCtx.stroke(path, with: .color(active ? color : .white.opacity(0.7)), style: StrokeStyle(lineWidth: max(1.5, iconSize * 0.1), lineCap: .round, lineJoin: .round))
        }
    }

    private func drawVolumeIndicator(_ ctx: inout GraphicsContext, at point: CGPoint, size: CGFloat) {
        let level = player.volume
        let bars = 4
        let barWidth = size * 0.15
        let maxHeight = size * 0.5
        let spacing = size * 0.1

        for i in 0..<bars {
            let barHeight = maxHeight * CGFloat(i + 1) / CGFloat(bars)
            let isActive = Float(i) < level * Float(bars)
            let x = point.x + CGFloat(i) * (barWidth + spacing)

            var barCtx = ctx
            barCtx.opacity = isActive ? 0.8 : 0.3
            let rect = CGRect(x: x, y: point.y - barHeight, width: barWidth, height: barHeight)
            barCtx.fill(Path(rect), with: .color(isActive ? color : .white))
        }
    }

    private func formatDuration(_ duration: TimeInterval) -> String {
        let minutes = Int(duration) / 60
        let seconds = Int(duration) % 60
        return String(format: "%d:%02d", minutes, seconds)
    }

    // Touch handling
    override func began(_ p: CGPoint) {
        handleTouch(p)
    }

    override func moved(_ p: CGPoint) {
        handleTouch(p)
    }

    private func handleTouch(_ p: CGPoint) {
        // Convert to local coordinates (center is 0,0)
        let local = p

        // Check if tapping on search area
        if showSearch || player.currentTrack == nil {
            let searchButtonRect = CGRect(x: -R * 0.35, y: -R * 0.5, width: R * 0.7, height: R * 0.7)
            if searchButtonRect.contains(local) {
                // Trigger search UI - in real app this would show a search sheet
                Haptics.shared.tap()
                Synth.shared.tone(600, 0.1, .triangle, 0.1, to: 900)
            }
            return
        }

        // Check control buttons
        let controlY = R * 0.25 + R * 0.22 + R * 0.15
        let buttonSize = R * 0.13
        let spacing = R * 0.22
        let centerX: CGFloat = 0

        // Play/Pause button (largest)
        let playRect = CGRect(x: centerX - buttonSize * 0.65, y: controlY - buttonSize * 0.65, width: buttonSize * 1.3, height: buttonSize * 1.3)
        if playRect.contains(local) {
            player.togglePlayPause()
            Haptics.shared.tap()
            Synth.shared.tone(player.isPlaying ? 800 : 600, 0.08, .triangle, 0.1)
            return
        }

        // Previous
        let prevRect = CGRect(x: centerX - spacing - buttonSize/2, y: controlY - buttonSize/2, width: buttonSize, height: buttonSize)
        if prevRect.contains(local) {
            player.previous()
            Haptics.shared.tap()
            Synth.shared.tone(700, 0.08, .triangle, 0.1)
            return
        }

        // Next
        let nextRect = CGRect(x: centerX + spacing - buttonSize/2, y: controlY - buttonSize/2, width: buttonSize, height: buttonSize)
        if nextRect.contains(local) {
            player.next()
            Haptics.shared.tap()
            Synth.shared.tone(700, 0.08, .triangle, 0.1)
            return
        }

        // Shuffle
        let shuffleRect = CGRect(x: centerX - spacing * 2 - buttonSize * 0.35, y: controlY - buttonSize * 0.35, width: buttonSize * 0.7, height: buttonSize * 0.7)
        if shuffleRect.contains(local) {
            player.toggleShuffle()
            Haptics.shared.select()
            Synth.shared.tone(900, 0.06, .sine, 0.1)
            return
        }

        // Repeat
        let repeatRect = CGRect(x: centerX + spacing * 2 - buttonSize * 0.35, y: controlY - buttonSize * 0.35, width: buttonSize * 0.7, height: buttonSize * 0.7)
        if repeatRect.contains(local) {
            player.toggleRepeat()
            Haptics.shared.select()
            Synth.shared.tone(900, 0.06, .sine, 0.1)
            return
        }

        // Progress bar seek
        let progressY = R * 0.25 + R * 0.22
        let progressWidth = R * 1.4
        let progressRect = CGRect(x: -progressWidth/2, y: progressY - 10, width: progressWidth, height: 20)
        if progressRect.contains(local) {
            let progress = (local.x + progressWidth/2) / progressWidth
            let clampedProgress = max(0, min(1, progress))
            if let track = player.currentTrack {
                player.seek(to: track.duration * clampedProgress)
                Haptics.shared.tick(0.3)
            }
        }
    }
}

// MARK: - Search View (SwiftUI Overlay)

struct MusicSearchView: View {
    @ObservedObject var player = MusicPlayer.shared
    private let searchService = MusicSearchService.shared
    @State private var searchQuery = ""
    @State private var searchResults: [MusicTrack] = []
    @State private var isSearching = false
    @State private var recentSearches: [String] = []
    @Binding var isPresented: Bool
    let accentColor: Color
    let onDismiss: () -> Void

    var body: some View {
        NavigationView {
            ZStack {
                Color(hex: 0x0E0D0B).ignoresSafeArea()

                VStack(spacing: 0) {
                    // Search bar
                    HStack {
                        Image(systemName: "magnifyingglass")
                            .foregroundColor(.white.opacity(0.5))
                        TextField("Search songs, artists, albums...", text: $searchQuery)
                            .foregroundColor(.white)
                            .font(.system(.body, design: .rounded))
                            .onSubmit { performSearch() }
                            .submitLabel(.search)

                        if !searchQuery.isEmpty {
                            Button(action: { searchQuery = "" }) {
                                Image(systemName: "xmark.circle.fill")
                                    .foregroundColor(.white.opacity(0.5))
                            }
                        }
                    }
                    .padding(14)
                    .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 14))
                    .padding(.horizontal, 20)
                    .padding(.top, 10)

                    if isSearching {
                        Spacer()
                        ProgressView()
                            .tint(accentColor)
                            .scaleEffect(1.2)
                        Spacer()
                    } else if !searchResults.isEmpty {
                        List {
                            ForEach(searchResults) { track in
                                TrackRow(track: track, accent: accentColor) {
                                    playTrack(track)
                                }
                                .listRowBackground(Color.clear)
                                .listRowSeparator(.hidden)
                            }
                        }
                        .listStyle(.plain)
                        .scrollContentBackground(.hidden)
                    } else if !searchQuery.isEmpty {
                        Spacer()
                        VStack(spacing: 12) {
                            Image(systemName: "music.note.list")
                                .font(.system(size: 48))
                                .foregroundColor(.white.opacity(0.3))
                            Text("No results for \"\(searchQuery)\"")
                                .font(.system(.body, design: .rounded))
                                .foregroundColor(.white.opacity(0.5))
                        }
                        Spacer()
                    } else {
                        // Recent searches
                        if !recentSearches.isEmpty {
                            VStack(alignment: .leading, spacing: 12) {
                                HStack {
                                    Text("Recent Searches")
                                        .font(.system(.headline, design: .rounded))
                                        .foregroundColor(.white)
                                    Spacer()
                                    Button("Clear") {
                                        recentSearches.removeAll()
                                        UserDefaults.standard.set([], forKey: "recentMusicSearches")
                                    }
                                    .font(.system(.subheadline, design: .rounded))
                                    .foregroundColor(accentColor)
                                }
                                .padding(.horizontal, 20)

                                ScrollView(.horizontal, showsIndicators: false) {
                                    HStack(spacing: 10) {
                                        ForEach(recentSearches, id: \.self) { term in
                                            Button(action: { searchQuery = term; performSearch() }) {
                                                Text(term)
                                                    .font(.system(.subheadline, design: .rounded))
                                                    .padding(.horizontal, 16)
                                                    .padding(.vertical, 8)
                                                    .background(.ultraThinMaterial, in: Capsule())
                                                    .foregroundColor(.white)
                                            }
                                        }
                                    }
                                    .padding(.horizontal, 20)
                                }
                            }
                            .padding(.top, 20)
                        }

                        Spacer()

                        // Trending / suggestions
                        VStack(alignment: .leading, spacing: 12) {
                            Text("Popular Searches")
                                .font(.system(.headline, design: .rounded))
                                .foregroundColor(.white)
                                .padding(.horizontal, 20)

                            ScrollView(.horizontal, showsIndicators: false) {
                                HStack(spacing: 10) {
                                    ForEach(["Pop", "Rock", "Hip Hop", "Electronic", "Jazz", "Classical", "Indie", "Lo-fi"], id: \.self) { genre in
                                        Button(action: { searchQuery = genre; performSearch() }) {
                                            Text(genre)
                                                .font(.system(.subheadline, design: .rounded).weight(.medium))
                                                .padding(.horizontal, 18)
                                                .padding(.vertical, 10)
                                                .background(
                                                    LinearGradient(
                                                        colors: [accentColor.opacity(0.3), accentColor.opacity(0.1)],
                                                        startPoint: .topLeading, endPoint: .bottomTrailing
                                                    ),
                                                    in: Capsule()
                                                )
                                                .foregroundColor(.white)
                                        }
                                    }
                                }
                                .padding(.horizontal, 20)
                                .padding(.bottom, 30)
                            }
                        }
                    }
                }
            }
            .navigationTitle("Search Music")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) {
                    Button("Cancel") { onDismiss() }
                        .foregroundColor(accentColor)
                }
            }
        }
        .onAppear {
            loadRecentSearches()
        }
    }

    private func performSearch() {
        let query = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else { return }

        isSearching = true
        saveRecentSearch(query)

        Task {
            do {
                let results = try await searchService.search(query: query)
                await MainActor.run {
                    self.searchResults = results
                    self.isSearching = false
                }
            } catch {
                await MainActor.run {
                    self.searchResults = []
                    self.isSearching = false
                }
            }
        }
    }

    private func playTrack(_ track: MusicTrack) {
        player.play(track: track, queue: searchResults, startIndex: searchResults.firstIndex(of: track) ?? 0)
        onDismiss()
        Haptics.shared.success()
    }

    private func saveRecentSearch(_ query: String) {
        var searches = recentSearches
        searches.removeAll { $0.lowercased() == query.lowercased() }
        searches.insert(query, at: 0)
        if searches.count > 10 { searches = Array(searches.prefix(10)) }
        recentSearches = searches
        UserDefaults.standard.set(searches, forKey: "recentMusicSearches")
    }

    private func loadRecentSearches() {
        recentSearches = UserDefaults.standard.stringArray(forKey: "recentMusicSearches") ?? []
    }
}

struct TrackRow: View {
    let track: MusicTrack
    let accent: Color
    let onTap: () -> Void

    var body: some View {
        Button(action: onTap) {
            HStack(spacing: 14) {
                // Artwork
                AsyncImage(url: URL(string: track.artworkURL ?? "")) { phase in
                    switch phase {
                    case .empty:
                        Circle()
                            .fill(accent.opacity(0.3))
                            .frame(width: 56, height: 56)
                            .overlay(Image(systemName: "music.note").foregroundColor(accent))
                    case .success(let image):
                        image.resizable().aspectRatio(contentMode: .fill)
                            .frame(width: 56, height: 56)
                            .clipShape(RoundedRectangle(cornerRadius: 8))
                    case .failure:
                        Circle()
                            .fill(Color.gray.opacity(0.3))
                            .frame(width: 56, height: 56)
                            .overlay(Image(systemName: "music.note").foregroundColor(.gray))
                    @unknown default:
                        EmptyView()
                    }
                }

                VStack(alignment: .leading, spacing: 4) {
                    Text(track.title)
                        .font(.system(.body, design: .rounded).weight(.semibold))
                        .foregroundColor(.white)
                        .lineLimit(1)

                    Text(track.artist)
                        .font(.system(.subheadline, design: .rounded))
                        .foregroundColor(.white.opacity(0.6))
                        .lineLimit(1)

                    if let album = track.collectionName {
                        Text(album)
                            .font(.system(.caption, design: .rounded))
                            .foregroundColor(.white.opacity(0.4))
                            .lineLimit(1)
                    }
                }

                Spacer()

                VStack(alignment: .trailing, spacing: 4) {
                    Text(formatDuration(track.duration))
                        .font(.system(.caption, design: .rounded).weight(.medium))
                        .foregroundColor(.white.opacity(0.5))

                    Image(systemName: "play.circle.fill")
                        .font(.title2)
                        .foregroundColor(accent)
                }
            }
            .padding(.vertical, 8)
        }
        .buttonStyle(.plain)
    }

    private func formatDuration(_ duration: TimeInterval) -> String {
        let minutes = Int(duration) / 60
        let seconds = Int(duration) % 60
        return String(format: "%d:%02d", minutes, seconds)
    }
}

// MARK: - Now Playing Sheet

struct NowPlayingSheet: View {
    @ObservedObject var player = MusicPlayer.shared
    @Binding var isPresented: Bool
    let accentColor: Color

    var body: some View {
        NavigationView {
            ZStack {
                Color(hex: 0x0E0D0B).ignoresSafeArea()

                if let track = player.currentTrack {
                    VStack(spacing: 24) {
                        // Artwork
                        AsyncImage(url: URL(string: track.artworkURL ?? "")) { phase in
                            switch phase {
                            case .empty:
                                RoundedRectangle(cornerRadius: 16)
                                    .fill(accentColor.opacity(0.3))
                                    .frame(width: 280, height: 280)
                                    .overlay(Image(systemName: "music.note").font(.system(size: 60)).foregroundColor(accentColor))
                            case .success(let image):
                                image.resizable().aspectRatio(contentMode: .fill)
                                    .frame(width: 280, height: 280)
                                    .clipShape(RoundedRectangle(cornerRadius: 16))
                                    .shadow(color: accentColor.opacity(0.4), radius: 30, x: 0, y: 20)
                            case .failure:
                                RoundedRectangle(cornerRadius: 16)
                                    .fill(Color.gray.opacity(0.3))
                                    .frame(width: 280, height: 280)
                            @unknown default:
                                EmptyView()
                            }
                        }

                        // Track info
                        VStack(spacing: 8) {
                            Text(track.title)
                                .font(.system(.title2, design: .rounded).weight(.bold))
                                .foregroundColor(.white)
                                .multilineTextAlignment(.center)

                            Text(track.artist)
                                .font(.system(.body, design: .rounded))
                                .foregroundColor(accentColor)

                            if let album = track.collectionName {
                                Text(album)
                                    .font(.system(.subheadline, design: .rounded))
                                    .foregroundColor(.white.opacity(0.5))
                            }
                        }
                        .padding(.horizontal, 30)

                        // Progress
                        VStack(spacing: 6) {
                            Slider(value: Binding(
                                get: { player.progress },
                                set: { player.seek(to: track.duration * $0) }
                            )) {
                                Text("Progress")
                            } minimumValueLabel: {
                                Text(formatDuration(player.currentTime))
                                    .font(.system(.caption, design: .rounded).weight(.medium))
                                    .foregroundColor(.white.opacity(0.5))
                            } maximumValueLabel: {
                                Text(formatDuration(track.duration))
                                    .font(.system(.caption, design: .rounded).weight(.medium))
                                    .foregroundColor(.white.opacity(0.5))
                            }
                            .tint(accentColor)
                            .padding(.horizontal, 30)
                        }

                        // Controls
                        HStack(spacing: 36) {
                            Button(action: { player.toggleShuffle() }) {
                                Image(systemName: "shuffle")
                                    .font(.system(.title3, design: .rounded).weight(.medium))
                                    .foregroundColor(player.shuffleMode ? accentColor : .white.opacity(0.5))
                            }

                            Button(action: { player.previous() }) {
                                Image(systemName: "backward.fill")
                                    .font(.system(.title, design: .rounded).weight(.semibold))
                                    .foregroundColor(.white)
                            }

                            Button(action: { player.togglePlayPause() }) {
                                Image(systemName: player.isPlaying ? "pause.fill" : "play.fill")
                                    .font(.system(.largeTitle, design: .rounded).weight(.bold))
                                    .foregroundColor(.black)
                                    .frame(width: 72, height: 72)
                                    .background(Circle().fill(accentColor))
                                    .shadow(color: accentColor.opacity(0.5), radius: 20, x: 0, y: 10)
                            }

                            Button(action: { player.next() }) {
                                Image(systemName: "forward.fill")
                                    .font(.system(.title, design: .rounded).weight(.semibold))
                                    .foregroundColor(.white)
                            }

                            Button(action: { player.toggleRepeat() }) {
                                Image(systemName: player.repeatMode.icon)
                                    .font(.system(.title3, design: .rounded).weight(.medium))
                                    .foregroundColor(player.repeatMode != .off ? accentColor : .white.opacity(0.5))
                            }
                        }

                        // Queue button
                        if player.queue.count > 1 {
                            Button(action: { /* show queue */ }) {
                                HStack(spacing: 6) {
                                    Image(systemName: "list.bullet")
                                    Text("Queue (\(player.queue.count))")
                                }
                                .font(.system(.subheadline, design: .rounded).weight(.medium))
                                .foregroundColor(.white.opacity(0.6))
                            }
                            .padding(.top, 8)
                        }

                        Spacer()
                    }
                    .padding(.top, 20)
                } else {
                    VStack(spacing: 16) {
                        Image(systemName: "music.note")
                            .font(.system(size: 60))
                            .foregroundColor(.white.opacity(0.3))
                        Text("Nothing Playing")
                            .font(.system(.title3, design: .rounded).weight(.semibold))
                            .foregroundColor(.white.opacity(0.5))
                    }
                }
            }
            .navigationTitle("Now Playing")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button("Done") { isPresented = false }
                        .foregroundColor(accentColor)
                }
            }
        }
        .presentationDetents([.large])
    }

    private func formatDuration(_ duration: TimeInterval) -> String {
        let minutes = Int(duration) / 60
        let seconds = Int(duration) % 60
        return String(format: "%d:%02d", minutes, seconds)
    }
}

// MARK: - Music Toy View

struct MusicToyView: View {
    @ObservedObject var player = MusicPlayer.shared
    let accent: Color
    @Binding var showSearch: Bool
    @Binding var showNowPlaying: Bool

    var body: some View {
        VStack(spacing: 20) {
            if let track = player.currentTrack {
                // Now playing card
                VStack(spacing: 12) {
                    AsyncImage(url: URL(string: track.artworkURL ?? "")) { phase in
                        switch phase {
                        case .empty:
                            RoundedRectangle(cornerRadius: 12)
                                .fill(accent.opacity(0.3))
                                .frame(width: 120, height: 120)
                                .overlay(Image(systemName: "music.note").font(.system(size: 40)).foregroundColor(accent))
                        case .success(let image):
                            image.resizable().aspectRatio(contentMode: .fill)
                                .frame(width: 120, height: 120)
                                .clipShape(RoundedRectangle(cornerRadius: 12))
                        case .failure:
                            RoundedRectangle(cornerRadius: 12)
                                .fill(Color.gray.opacity(0.3))
                                .frame(width: 120, height: 120)
                        @unknown default:
                            EmptyView()
                        }
                    }

                    VStack(spacing: 4) {
                        Text(track.title)
                            .font(.system(.headline, design: .rounded).weight(.semibold))
                            .foregroundColor(.white)
                            .lineLimit(1)
                        Text(track.artist)
                            .font(.system(.subheadline, design: .rounded))
                            .foregroundColor(accent)
                            .lineLimit(1)
                    }

                    // Progress bar
                    Slider(value: Binding(
                        get: { player.progress },
                        set: { player.seek(to: track.duration * $0) }
                    ))
                    .tint(accent)
                    .padding(.horizontal, 20)

                    HStack {
                        Text(formatDuration(player.currentTime))
                            .font(.system(.caption, design: .rounded).weight(.medium))
                            .foregroundColor(.white.opacity(0.5))
                        Spacer()
                        Text(formatDuration(track.duration))
                            .font(.system(.caption, design: .rounded).weight(.medium))
                            .foregroundColor(.white.opacity(0.5))
                    }
                    .padding(.horizontal, 20)

                    // Controls
                    HStack(spacing: 28) {
                        Button(action: { player.toggleShuffle() }) {
                            Image(systemName: "shuffle")
                                .font(.system(.title3, design: .rounded).weight(.medium))
                                .foregroundColor(player.shuffleMode ? accent : .white.opacity(0.5))
                        }
                        Button(action: { player.previous() }) {
                            Image(systemName: "backward.fill")
                                .font(.system(.title2, design: .rounded).weight(.semibold))
                                .foregroundColor(.white)
                        }
                        Button(action: { player.togglePlayPause() }) {
                            Image(systemName: player.isPlaying ? "pause.fill" : "play.fill")
                                .font(.system(.title, design: .rounded).weight(.bold))
                                .foregroundColor(.black)
                                .frame(width: 56, height: 56)
                                .background(Circle().fill(accent))
                                .shadow(color: accent.opacity(0.5), radius: 15, x: 0, y: 8)
                        }
                        Button(action: { player.next() }) {
                            Image(systemName: "forward.fill")
                                .font(.system(.title2, design: .rounded).weight(.semibold))
                                .foregroundColor(.white)
                        }
                        Button(action: { player.toggleRepeat() }) {
                            Image(systemName: player.repeatMode.icon)
                                .font(.system(.title3, design: .rounded).weight(.medium))
                                .foregroundColor(player.repeatMode != .off ? accent : .white.opacity(0.5))
                        }
                    }
                }
                .padding(.vertical, 16)
                .padding(.horizontal, 20)
                .background(RoundedRectangle(cornerRadius: 20).fill(Color.white.opacity(0.05)))

                Button(action: { showNowPlaying = true }) {
                    HStack {
                        Image(systemName: "music.note.list")
                        Text("Open Full Player")
                    }
                    .font(.system(.subheadline, design: .rounded).weight(.semibold))
                    .foregroundColor(.white)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 14)
                    .background(RoundedRectangle(cornerRadius: 14).fill(accent))
                }

                Button(action: { showSearch = true }) {
                    HStack {
                        Image(systemName: "magnifyingglass")
                        Text("Search More Music")
                    }
                    .font(.system(.subheadline, design: .rounded).weight(.medium))
                    .foregroundColor(accent)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 12)
                    .background(RoundedRectangle(cornerRadius: 12).fill(Color.white.opacity(0.08)))
                }
            } else {
                // Empty state - Cute listening face
                VStack(spacing: 20) {
                    ListeningFace(accent: accent)
                        .frame(width: 140, height: 140)

                    Text("Nothing Playing")
                        .font(.system(.title3, design: .rounded).weight(.semibold))
                        .foregroundColor(.white.opacity(0.5))

                    Button(action: { showSearch = true }) {
                        HStack {
                            Image(systemName: "magnifyingglass")
                            Text("Search Music")
                        }
                        .font(.system(.subheadline, design: .rounded).weight(.semibold))
                        .foregroundColor(.white)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 14)
                        .background(RoundedRectangle(cornerRadius: 14).fill(accent))
                    }
                    .padding(.top, 8)
                }
                .padding(.vertical, 40)
            }
        }
        .padding(.horizontal, 20)
    }

    private func formatDuration(_ duration: TimeInterval) -> String {
        let minutes = Int(duration) / 60
        let seconds = Int(duration) % 60
        return String(format: "%d:%02d", minutes, seconds)
    }
}

// MARK: - Mini Player Bar

struct MiniPlayerBar: View {
    @ObservedObject var player = MusicPlayer.shared
    let accent: Color
    @Binding var showNowPlaying: Bool
    @Binding var showSearch: Bool

    var body: some View {
        if let track = player.currentTrack {
            Button(action: { showNowPlaying = true }) {
                HStack(spacing: 12) {
                    AsyncImage(url: URL(string: track.artworkURL ?? "")) { phase in
                        switch phase {
                        case .empty:
                            RoundedRectangle(cornerRadius: 6)
                                .fill(accent.opacity(0.3))
                                .frame(width: 44, height: 44)
                                .overlay(Image(systemName: "music.note").font(.system(size: 20)).foregroundColor(accent))
                        case .success(let image):
                            image.resizable().aspectRatio(contentMode: .fill)
                                .frame(width: 44, height: 44)
                                .clipShape(RoundedRectangle(cornerRadius: 6))
                        case .failure:
                            RoundedRectangle(cornerRadius: 6)
                                .fill(Color.gray.opacity(0.3))
                                .frame(width: 44, height: 44)
                        @unknown default:
                            EmptyView()
                        }
                    }

                    VStack(alignment: .leading, spacing: 2) {
                        Text(track.title)
                            .font(.system(.subheadline, design: .rounded).weight(.semibold))
                            .foregroundColor(.white)
                            .lineLimit(1)
                        Text(track.artist)
                            .font(.system(.caption, design: .rounded))
                            .foregroundColor(.white.opacity(0.6))
                            .lineLimit(1)
                    }

                    Spacer()

                    Button(action: { showSearch = true }) {
                        Image(systemName: "magnifyingglass")
                            .font(.system(.title3, design: .rounded).weight(.semibold))
                            .foregroundColor(.white.opacity(0.8))
                            .frame(width: 36, height: 36)
                            .background(Circle().fill(Color.white.opacity(0.15)))
                    }
                    .buttonStyle(.plain)

                    Button(action: { player.togglePlayPause() }) {
                        Image(systemName: player.isPlaying ? "pause.fill" : "play.fill")
                            .font(.system(.title3, design: .rounded).weight(.semibold))
                            .foregroundColor(.black)
                            .frame(width: 36, height: 36)
                            .background(Circle().fill(accent))
                    }
                    .buttonStyle(.plain)

                    Button(action: { player.next() }) {
                        Image(systemName: "forward.fill")
                            .font(.system(.title3, design: .rounded).weight(.semibold))
                            .foregroundColor(.white.opacity(0.8))
                    }
                    .buttonStyle(.plain)
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 10)
                .background(
                    RoundedRectangle(cornerRadius: 16)
                        .fill(Color.white.opacity(0.08))
                        .overlay(RoundedRectangle(cornerRadius: 16).stroke(Color.white.opacity(0.1), lineWidth: 1))
                )
                .shadow(color: .black.opacity(0.3), radius: 20, x: 0, y: 10)
            }
            .buttonStyle(.plain)
            .padding(.horizontal, 20)
            .padding(.bottom, 16)
        }
    }
}

// MARK: - Cute Listening Face

struct ListeningFace: View {
    let accent: Color
    @State private var bounce = false
    @State private var earWiggle = false
    @State private var blink = false

    var body: some View {
        ZStack {
            // Head
            Circle()
                .fill(Color.white.opacity(0.08))
                .overlay(Circle().stroke(accent.opacity(0.3), lineWidth: 2))
                .frame(width: 140, height: 140)

            // Ears
            HStack(spacing: 80) {
                // Left ear
                EarShape()
                    .fill(Color.white.opacity(0.1))
                    .overlay(EarShape().stroke(accent.opacity(0.4), lineWidth: 1.5))
                    .frame(width: 30, height: 40)
                    .rotationEffect(.degrees(earWiggle ? -15 : 5))
                    .offset(x: -10, y: -55)

                // Right ear
                EarShape()
                    .fill(Color.white.opacity(0.1))
                    .overlay(EarShape().stroke(accent.opacity(0.4), lineWidth: 1.5))
                    .frame(width: 30, height: 40)
                    .rotationEffect(.degrees(earWiggle ? 15 : -5))
                    .offset(x: 10, y: -55)
            }

            // Face
            VStack(spacing: 16) {
                // Eyes
                HStack(spacing: 28) {
                    // Left eye
                    EyeView(isBlinking: blink, accent: accent)
                        .frame(width: 24, height: blink ? 4 : 24)

                    // Right eye
                    EyeView(isBlinking: blink, accent: accent)
                        .frame(width: 24, height: blink ? 4 : 24)
                }

                // Mouth - moves to music
                MouthView(accent: accent)
                    .frame(width: 40, height: 20)
            }
            .offset(y: bounce ? -4 : 4)
        }
        .onAppear {
            // Bounce animation (listening to beat)
            withAnimation(.easeInOut(duration: 0.6).repeatForever(autoreverses: true)) {
                bounce = true
            }
            // Ear wiggle
            withAnimation(.easeInOut(duration: 1.2).repeatForever(autoreverses: true)) {
                earWiggle = true
            }
            // Blink every 3-5 seconds
            Timer.scheduledTimer(withTimeInterval: Double.random(in: 3...5), repeats: true) { _ in
                withAnimation(.easeInOut(duration: 0.1)) {
                    blink = true
                }
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) {
                    withAnimation(.easeInOut(duration: 0.1)) {
                        blink = false
                    }
                }
            }
        }
    }
}

struct EarShape: Shape {
    func path(in rect: CGRect) -> Path {
        var path = Path()
        path.move(to: CGPoint(x: rect.midX, y: rect.maxY))
        path.addQuadCurve(
            to: CGPoint(x: rect.minX, y: rect.minY),
            control: CGPoint(x: rect.minX, y: rect.midY)
        )
        path.addQuadCurve(
            to: CGPoint(x: rect.midX, y: rect.maxY),
            control: CGPoint(x: rect.maxX, y: rect.midY)
        )
        path.closeSubpath()
        return path
    }
}

struct EyeView: View {
    let isBlinking: Bool
    let accent: Color

    var body: some View {
        ZStack {
            // Eye white
            RoundedRectangle(cornerRadius: isBlinking ? 2 : 12)
                .fill(Color.white)
                .shadow(color: .black.opacity(0.3), radius: 2, x: 0, y: 1)

            // Pupil (only when not blinking)
            if !isBlinking {
                Circle()
                    .fill(Color.black)
                    .frame(width: 10, height: 10)
                    .overlay(
                        Circle()
                            .fill(Color.white)
                            .frame(width: 4, height: 4)
                            .offset(x: -3, y: -3)
                    )
            }

            // Eyelashes (cute)
            if !isBlinking {
                VStack {
                    Spacer()
                    HStack(spacing: 2) {
                        ForEach(0..<3) { i in
                            Rectangle()
                                .fill(Color.black.opacity(0.6))
                                .frame(width: 1.5, height: 5)
                                .rotationEffect(.degrees(i == 1 ? 0 : (i == 0 ? -20 : 20)))
                        }
                    }
                    .offset(y: 2)
                }
            }
        }
    }
}

struct MouthView: View {
    let accent: Color
    @State private var openness: CGFloat = 0.3

    var body: some View {
        ZStack {
            // Mouth shape
            Path { path in
                let width: CGFloat = 40
                let height: CGFloat = 20 * openness
                path.move(to: CGPoint(x: -width/2, y: 0))
                path.addQuadCurve(
                    to: CGPoint(x: width/2, y: 0),
                    control: CGPoint(x: 0, y: height)
                )
            }
            .stroke(accent, style: StrokeStyle(lineWidth: 3, lineCap: .round, lineJoin: .round))
            .shadow(color: accent.opacity(0.5), radius: 4, x: 0, y: 2)

            // Tongue peek
            if openness > 0.5 {
                Ellipse()
                    .fill(Color.pink.opacity(0.8))
                    .frame(width: 12, height: 8)
                    .offset(y: 6)
            }
        }
        .onAppear {
            // Animate mouth to "listen" to music
            withAnimation(.easeInOut(duration: 0.4).repeatForever(autoreverses: true)) {
                openness = 0.7
            }
        }
    }
}
}
