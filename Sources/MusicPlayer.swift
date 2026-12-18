import SwiftUI
import WebKit
import Foundation

// MARK: - Track model

struct MusicTrack: Identifiable, Equatable {
    let videoID: String
    let title: String
    let artist: String
    let artworkURL: String?

    var id: String { videoID }

    var youtubeURL: URL? {
        URL(string: "https://www.youtube.com/watch?v=\(videoID)")
    }
}

// MARK: - YouTube Data API search

@MainActor
final class MusicSearchService: ObservableObject {
    static let shared = MusicSearchService()

    @Published private(set) var isSearching = false
    @Published private(set) var errorMessage: String?

    func search(query: String, apiKey: String) async -> [MusicTrack] {
        let cleanQuery = query.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanKey = apiKey.trimmingCharacters(in: .whitespacesAndNewlines)

        guard !cleanQuery.isEmpty else { return [] }
        guard !cleanKey.isEmpty else {
            errorMessage = "Add a YouTube Data API key to search."
            return []
        }

        var components = URLComponents(string: "https://www.googleapis.com/youtube/v3/search")
        components?.queryItems = [
            URLQueryItem(name: "part", value: "snippet"),
            URLQueryItem(name: "type", value: "video"),
            URLQueryItem(name: "videoEmbeddable", value: "true"),
            URLQueryItem(name: "maxResults", value: "20"),
            URLQueryItem(name: "q", value: cleanQuery),
            URLQueryItem(name: "key", value: cleanKey)
        ]

        guard let url = components?.url else {
            errorMessage = "The search request could not be created."
            return []
        }

        isSearching = true
        errorMessage = nil
        defer { isSearching = false }

        do {
            var request = URLRequest(url: url)
            request.timeoutInterval = 20
            let (data, response) = try await URLSession.shared.data(for: request)

            guard let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode) else {
                errorMessage = Self.apiError(from: data) ?? "YouTube search failed. Check your API key and quota."
                return []
            }

            let payload = try JSONDecoder().decode(YouTubeSearchResponse.self, from: data)
            return payload.items.compactMap { item in
                guard let videoID = item.id.videoId, !videoID.isEmpty else { return nil }
                let thumbnails = item.snippet.thumbnails
                let artwork = thumbnails.high?.url ?? thumbnails.medium?.url ?? thumbnails.defaultThumbnail?.url
                return MusicTrack(
                    videoID: videoID,
                    title: item.snippet.title,
                    artist: item.snippet.channelTitle,
                    artworkURL: artwork
                )
            }
        } catch {
            errorMessage = "Search failed: \(error.localizedDescription)"
            return []
        }
    }

    private static func apiError(from data: Data) -> String? {
        guard
            let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
            let error = object["error"] as? [String: Any],
            let message = error["message"] as? String
        else { return nil }
        return message
    }
}

private struct YouTubeSearchResponse: Decodable {
    let items: [Item]

    struct Item: Decodable {
        let id: VideoID
        let snippet: Snippet
    }

    struct VideoID: Decodable {
        let videoId: String?
    }

    struct Snippet: Decodable {
        let title: String
        let channelTitle: String
        let thumbnails: Thumbnails
    }

    struct Thumbnails: Decodable {
        let high: Thumbnail?
        let medium: Thumbnail?
        let defaultThumbnail: Thumbnail?

        enum CodingKeys: String, CodingKey {
            case high, medium
            case defaultThumbnail = "default"
        }
    }

    struct Thumbnail: Decodable {
        let url: String
    }
}

// MARK: - Shared YouTube playback state

@MainActor
final class MusicPlayer: ObservableObject {
    static let shared = MusicPlayer()

    @Published var currentTrack: MusicTrack?
    @Published var isPlaying = false
    @Published var currentTime: Double = 0
    @Published var duration: Double = 0
    @Published var errorMessage: String?

    weak var webView: WKWebView?
    private var shouldAutoplay = false
    private var loadedVideoID: String?

    private init() {}

    func play(track: MusicTrack, queue: [MusicTrack] = [], startIndex: Int = 0) {
        currentTrack = track
        currentTime = 0
        duration = 0
        isPlaying = false
        errorMessage = nil
        // Keep autoplay disabled: the YouTube player is loaded visibly first,
        // and the user starts playback with YouTube's own controls.
        shouldAutoplay = false
        loadCurrentTrackIfPossible()
    }

    func loadCurrentTrackIfPossible() {
        guard let track = currentTrack,
              let webView,
              loadedVideoID != track.videoID else { return }

        let bundleID = (
            Bundle.main.bundleIdentifier ?? "com.red4.calmfidgetgame"
        ).lowercased()

        let appOrigin = "https://\(bundleID)"

        let html = Self.playerHTML(
            videoID: track.videoID,
            autoplay: false,
            origin: appOrigin
        )

        loadedVideoID = track.videoID

        webView.loadHTMLString(
            html,
            baseURL: URL(string: appOrigin)
        )
    }

    func play() {
        webView?.evaluateJavaScript("if (window.orbytPlayer) { window.orbytPlayer.playVideo(); }")
    }

    func pause() {
        webView?.evaluateJavaScript("if (window.orbytPlayer) { window.orbytPlayer.pauseVideo(); }")
        isPlaying = false
    }

    func togglePlayPause() {
        if isPlaying { pause() } else { play() }
    }

    func seek(to seconds: Double) {
        let safeTime = max(0, seconds)
        webView?.evaluateJavaScript("if (window.orbytPlayer) { window.orbytPlayer.seekTo(\(safeTime), true); }")
    }

    func receivePlayerEvent(_ body: Any) {
        guard let values = body as? [String: Any] else { return }
        if let state = values["state"] as? Int {
            // YouTube IFrame Player states: 1 playing, 2 paused, 0 ended.
            isPlaying = state == 1
            if state == 0 { isPlaying = false }
        }
        if let time = values["currentTime"] as? Double { currentTime = time }
        if let length = values["duration"] as? Double { duration = length }
        if let error = values["error"] as? Int {
            errorMessage = "YouTube could not play this video (error \(error)). Try another result."
            isPlaying = false
        }
    }

    func resetLoadedVideo() {
        loadedVideoID = nil
    }

    private static func playerHTML(
        videoID: String,
        autoplay: Bool,
        origin: String
    ) -> String {

        let safeID = String(
            videoID.filter {
                $0.isLetter || $0.isNumber ||
                $0 == "_" || $0 == "-"
            }
        )

        let safeOrigin = String(
            origin.filter {
                $0.isLetter || $0.isNumber ||
                $0 == "." || $0 == "-" ||
                $0 == ":" || $0 == "/"
            }
        )

        let auto = autoplay ? 1 : 0

        return """
        <!DOCTYPE html>
        <html>
        <head>
          <meta name="viewport"
            content="width=device-width, initial-scale=1">
          <meta name="referrer"
            content="strict-origin-when-cross-origin">

          <style>
            html, body {
              margin: 0;
              padding: 0;
              width: 100%;
              height: 100%;
              background: #000;
              overflow: hidden;
            }

            #player {
              width: 100%;
              height: 100%;
            }
          </style>
        </head>

        <body>
          <div id="player"></div>

          <script>
            var tag = document.createElement('script');
            tag.src = 'https://www.youtube.com/iframe_api';
            document.head.appendChild(tag);

            var orbytPlayer;

            function onYouTubeIframeAPIReady() {
              orbytPlayer = new YT.Player('player', {
                width: '100%',
                height: '100%',
                videoId: '\(safeID)',

                playerVars: {
                  autoplay: \(auto),
                  controls: 1,
                  playsinline: 1,
                  rel: 0,
                  enablejsapi: 1,
                  origin: '\(safeOrigin)'
                },

                events: {
                  onReady: function() {
                    reportState();
                  },

                  onStateChange: function() {
                    reportState();
                  },

                  onError: function(event) {
                    window.webkit.messageHandlers.playerState
                      .postMessage({error: event.data});
                  }
                }
              });

              window.orbytPlayer = orbytPlayer;
              setInterval(reportState, 1000);
            }

            function reportState() {
              if (!orbytPlayer ||
                  !orbytPlayer.getPlayerState) return;

              window.webkit.messageHandlers.playerState
                .postMessage({
                  state: orbytPlayer.getPlayerState(),
                  currentTime: orbytPlayer.getCurrentTime(),
                  duration: orbytPlayer.getDuration()
                });
            }
          </script>
        </body>
        </html>
        """
    }
}

// MARK: - Embedded YouTube player (official IFrame Player API in WKWebView)

struct YouTubeEmbeddedPlayerView: UIViewRepresentable {
    @ObservedObject var player: MusicPlayer

    func makeCoordinator() -> Coordinator {
        Coordinator(player: player)
    }

    func makeUIView(context: Context) -> WKWebView {
        let configuration = WKWebViewConfiguration()
        configuration.allowsInlineMediaPlayback = true
        configuration.mediaTypesRequiringUserActionForPlayback = []
        configuration.userContentController.add(context.coordinator, name: "playerState")

        let webView = WKWebView(frame: .zero, configuration: configuration)
        webView.backgroundColor = .black
        webView.isOpaque = false
        webView.scrollView.isScrollEnabled = false
        webView.scrollView.bounces = false
        player.webView = webView
        player.loadCurrentTrackIfPossible()
        return webView
    }

    func updateUIView(_ webView: WKWebView, context: Context) {
        player.webView = webView
        player.loadCurrentTrackIfPossible()
    }

    static func dismantleUIView(_ webView: WKWebView, coordinator: Coordinator) {
        webView.configuration.userContentController.removeScriptMessageHandler(forName: "playerState")
        if coordinator.player.webView === webView {
            coordinator.player.webView = nil
            coordinator.player.resetLoadedVideo()
        }
    }

    final class Coordinator: NSObject, WKScriptMessageHandler {
        let player: MusicPlayer
        init(player: MusicPlayer) {
            self.player = player
        }

        func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
            guard message.name == "playerState" else { return }
            Task { @MainActor in
                player.receivePlayerEvent(message.body)
            }
        }
    }
}

// MARK: - Music toy visual

final class MusicSim: ToySim {
    override func update(_ dt: Double) {
        flash = max(flash, 0.12)
    }

    override func draw(_ ctx: inout GraphicsContext) {
        let radius = R * 0.72
        for index in 0..<5 {
            let inset = CGFloat(index) * 12
            let rect = CGRect(x: -radius + inset, y: -radius + inset,
                              width: (radius - inset) * 2, height: (radius - inset) * 2)
            ctx.stroke(Path(ellipseIn: rect),
                       with: .color(color.opacity(0.10 + Double(index) * 0.035)),
                       lineWidth: 1.5)
        }

        let barCount = 28
        for index in 0..<barCount {
            let angle = Double(index) / Double(barCount) * .pi * 2
            let inner = radius * 0.58
            let outer = inner + CGFloat((sin(time * 2.4 + Double(index) * 0.7) + 1) * 8 + 5)
            let start = CGPoint(x: cos(angle) * inner, y: sin(angle) * inner)
            let end = CGPoint(x: cos(angle) * outer, y: sin(angle) * outer)
            var path = Path()
            path.move(to: start)
            path.addLine(to: end)
            ctx.stroke(path, with: .color(color.opacity(0.8)), style: StrokeStyle(lineWidth: 2.5, lineCap: .round))
        }

        ctx.draw(Text("ORBYT").font(.system(size: 22, weight: .bold, design: .rounded))
            .tracking(4).foregroundColor(.white.opacity(0.9)),
            at: .zero)
    }
}

// MARK: - Main music screen

struct MusicToyView: View {
    let accent: Color
    @Binding var showSearch: Bool
    @ObservedObject private var player = MusicPlayer.shared

    var body: some View {
        VStack(spacing: 12) {
            if player.currentTrack != nil {
                YouTubeEmbeddedPlayerView(player: player)
                    .frame(height: 220)
                    .frame(maxWidth: .infinity)
                    .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 14).stroke(Color.white.opacity(0.08), lineWidth: 1))
            } else {
                ZStack {
                    RoundedRectangle(cornerRadius: 14).fill(Color.white.opacity(0.045))
                    VStack(spacing: 8) {
                        Image(systemName: "play.rectangle")
                            .font(.system(size: 32, weight: .light))
                            .foregroundColor(accent)
                        Text("Find something to play")
                            .font(.subheadline)
                            .foregroundColor(.white.opacity(0.65))
                        Text("Search YouTube for music and videos")
                            .font(.caption)
                            .foregroundColor(.white.opacity(0.38))
                    }
                }
                .frame(height: 220)
            }

            if let track = player.currentTrack {
                VStack(alignment: .leading, spacing: 3) {
                    Text(track.title)
                        .font(.subheadline.weight(.semibold))
                        .foregroundColor(.white)
                        .lineLimit(1)
                    Text(track.artist)
                        .font(.caption)
                        .foregroundColor(.white.opacity(0.5))
                        .lineLimit(1)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 2)
            }

            HStack(spacing: 10) {
                Button { showSearch = true } label: {
                    Label("Search YouTube", systemImage: "magnifyingglass")
                        .font(.subheadline.weight(.semibold))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 13)
                        .background(Color.white, in: Capsule())
                        .foregroundColor(.black)
                }

            }
        }
        .padding(.horizontal, 20)
        .onDisappear {
            // YouTube's embedded player is not an audio-only background player.
            player.pause()
        }
    }
}

// MARK: - Search sheet

struct MusicSearchView: View {
    @Binding var isPresented: Bool
    let accentColor: Color
    let onSelect: () -> Void

    @State private var query = ""
    @State private var apiKey = UserDefaults.standard.string(forKey: "orbytYouTubeAPIKey") ?? ""
    @State private var results: [MusicTrack] = []
    @State private var isSearching = false
    @State private var errorMessage: String?
    @ObservedObject private var player = MusicPlayer.shared

    var body: some View {
        NavigationView {
            VStack(spacing: 12) {
                VStack(spacing: 8) {
                    HStack {
                        Image(systemName: "key.fill").foregroundColor(.white.opacity(0.45))
                        SecureField("YouTube Data API key", text: $apiKey)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                            .onChange(of: apiKey) { value in
                                UserDefaults.standard.set(value, forKey: "orbytYouTubeAPIKey")
                            }
                    }
                    .padding(12)
                    .background(Color.white.opacity(0.07), in: RoundedRectangle(cornerRadius: 12))

                    HStack(spacing: 8) {
                        Image(systemName: "magnifyingglass").foregroundColor(.white.opacity(0.45))
                        TextField("Search songs, artists, videos…", text: $query)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                            .submitLabel(.search)
                            .onSubmit { Task { await search() } }
                        if !query.isEmpty {
                            Button { query = "" } label: {
                                Image(systemName: "xmark.circle.fill").foregroundColor(.white.opacity(0.4))
                            }
                        }
                    }
                    .padding(12)
                    .background(Color.white.opacity(0.07), in: RoundedRectangle(cornerRadius: 12))

                    Button { Task { await search() } } label: {
                        HStack {
                            if isSearching { ProgressView().tint(.black) }
                            Text(isSearching ? "Searching…" : "Search YouTube")
                        }
                        .font(.subheadline.weight(.semibold))
                        .foregroundColor(.black)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 12)
                        .background(Color.white, in: Capsule())
                    }
                    .disabled(isSearching || query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
                .padding(.horizontal)

                if let errorMessage {
                    Text(errorMessage)
                        .font(.caption)
                        .foregroundColor(.orange)
                        .multilineTextAlignment(.center)
                        .padding(.horizontal)
                }

                List(results) { track in
                    Button {
                        player.play(track: track)
                        onSelect()
                    } label: {
                        HStack(spacing: 12) {
                            AsyncImage(url: URL(string: track.artworkURL ?? "")) { image in
                                image.resizable().scaledToFill()
                            } placeholder: {
                                RoundedRectangle(cornerRadius: 8).fill(Color.white.opacity(0.08))
                                    .overlay(Image(systemName: "music.note").foregroundColor(.white.opacity(0.35)))
                            }
                            .frame(width: 64, height: 48)
                            .clipShape(RoundedRectangle(cornerRadius: 8))

                            VStack(alignment: .leading, spacing: 4) {
                                Text(track.title)
                                    .font(.subheadline.weight(.medium))
                                    .foregroundColor(.white)
                                    .lineLimit(2)
                                Text(track.artist)
                                    .font(.caption)
                                    .foregroundColor(.white.opacity(0.5))
                                    .lineLimit(1)
                            }
                            Spacer()
                            Image(systemName: "play.circle")
                                .font(.title2)
                                .foregroundColor(accentColor)
                        }
                        .padding(.vertical, 4)
                    }
                    .listRowBackground(Color.clear)
                }
                .listStyle(.plain)
            }
            .padding(.top, 12)
            .background(Color.black.ignoresSafeArea())
            .navigationTitle("Discover")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button("Done") { isPresented = false }
                        .foregroundColor(.white)
                }
            }
        }
        .preferredColorScheme(.dark)
    }

    @MainActor
    private func search() async {
        isSearching = true
        errorMessage = nil
        let found = await MusicSearchService.shared.search(query: query, apiKey: apiKey)
        results = found
        errorMessage = MusicSearchService.shared.errorMessage
        isSearching = false
        if found.isEmpty && errorMessage == nil {
            errorMessage = "No embeddable videos found. Try another search."
        }
    }
}

