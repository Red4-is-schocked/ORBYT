# ORBYT (iPhone, SwiftUI)

A collection of 13 interactive toys + Orby (AI chat) + Music Player with embedded YouTube video playback.

## Features

### Interactive Toys (13)
| Toy | Description |
|-----|-------------|
| **Spin Dial** | Spin it with your finger and let it fly |
| **Zipper** | Drag the slider down to unzip |
| **Glow Ball** | Drag the ball around, tap for ripples |
| **Shatter** | Tap anywhere to crack the ice |
| **Buddy** | Hold your finger on Buddy to make him happy |
| **Bubble Wrap** | Pop every bubble, slide to pop many |
| **Tilt Maze** | Tilt your phone to roll the ball into the glowing centre |
| **Gravity Ball** | Tilt your phone, or hold the ball with your finger |
| **Newton's Cradle** | Pull a ball sideways, let go, and listen |
| **Mini Pool** | Drag back from the orange ball and let go to shoot |
| **Chat with Orby** | Chat with Orby. Tap the face to say hi (Gemini AI) |
| **Music Player** | Search and play YouTube videos inside ORBYT 🎵 |

### Music Player
- YouTube search via the official YouTube Data API v3.
- Full-length video playback through YouTube's official embedded IFrame Player API in `WKWebView`, where embedding is allowed.
- YouTube's visible player controls, branding, ads, and playback restrictions are retained.
- Playback is foreground-only; the app does not extract audio streams or provide audio-only/background playback.
- Add a YouTube Data API key in the Music Player search screen. Restrict the key to YouTube Data API v3 in Google Cloud Console.
- Enable **YouTube Data API v3** in a Google Cloud project and create an API key. Search uses `search.list`; its quota cost is documented by Google.
- The key is entered on-device and saved in `UserDefaults`. This is convenient for personal testing, but client-side keys are extractable; use a restricted key or a backend proxy before public distribution.


### Orby (AI Friend)
- Powered by Google Gemini
- Animated face that reacts to conversation
- Blinks, follows finger, shows emotions

## Build the .ipa (GitHub Actions)

1. Create a **new empty GitHub repo**
2. Upload everything in this folder:
   - `Sources/` (all Swift files)
   - `project.yml` (XcodeGen config)
   - `.github/workflows/build-ipa.yml` (CI workflow)
   - `.gitignore`
3. Push to `main` branch
4. Go to **Actions** tab → "Build IPA" workflow runs automatically
5. Download the **ORBYT-ipa** artifact (unsigned .ipa, 30-day retention)
6. Install with **Sideloadly** or **AltStore**

### Workflow Details
- **Trigger**: Push to `main` or manual `workflow_dispatch`
- **Runner**: `macos-latest` (Xcode 26.x)
- **No code signing** — builds unsigned `.ipa` for sideloading
- **XcodeGen** — generates `.xcodeproj` from `project.yml` on CI
- **Artifact**: `ORBYT.ipa` (30-day retention)

See [`YOUTUBE_SETUP.md`](YOUTUBE_SETUP.md) for API-key setup and playback limitations.

## Requirements
- iOS 16.0+
- Xcode 26.x (Swift 6)

## Project Structure
```
ORBYT-ios/
├── .github/workflows/build-ipa.yml   # CI workflow
├── project.yml                        # XcodeGen config
├── Sources/
│   ├── App.swift                      # App entry point
│   ├── ContentView.swift              # Main UI + toy switcher
│   ├── MusicPlayer.swift              # YouTube embedded player + official API search
│   ├── ChatFace.swift                 # Orby animated face (fixed Swift 6 concurrency)
│   ├── Chat.swift                     # Orby AI chat (Gemini)
│   ├── ChatPanel.swift                # Chat UI
│   ├── Toys.swift                     # Base ToySim + 6 toys
│   ├── NewToys.swift                  # 3 more toys
│   ├── Games2.swift                   # 3 physics toys (Maze, Gravity, Pool)
│   ├── Engine.swift                   # Particle/spark engine
│   ├── Synth.swift                    # Audio synthesis
│   ├── Haptics.swift                  # Haptic feedback
│   ├── Maze.swift                     # Maze generation
│   └── Util.swift                     # Extensions (Color hex, CGPoint math)
└── .gitignore
```

## Tech Stack
- **SwiftUI** + **Canvas/TimelineView** for 60fps real-time graphics
- **WebKit (`WKWebView`)** for the official YouTube embedded player
- **XcodeGen** for project generation (no `.xcodeproj` in repo)
- **Swift 6** concurrency (`@MainActor`, `nonisolated(unsafe)`)
- **YouTube Data API v3** for public video search (API key required)

## License
MIT — free to use, modify, distribute.