# ORBYT (iPhone, SwiftUI)

A collection of 13 interactive toys + Orby (AI chat) + Music Player with full YouTube audio.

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
| **Music Player** | Search & play full songs from YouTube (via Invidious) 🎵 |

### Music Player
- **Full songs** — Uses Invidious (open-source YouTube frontends) for full audio streams, not 30s previews
- **Background playback** — Music continues when you exit the app or lock screen
- **Lock screen controls** — Play/pause/next/prev from Control Center / lock screen
- **Queue, Shuffle, Repeat** — Full playback controls
- **Mini player bar** — Shows on other toys while music plays
- **Auto-failover** — 5 public Invidious instances with automatic switching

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
│   ├── MusicPlayer.swift              # Music player + Invidious search + UI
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
- **AVFoundation** for audio playback (background capable)
- **MediaPlayer** for lock screen / Control Center integration
- **XcodeGen** for project generation (no `.xcodeproj` in repo)
- **Swift 6** concurrency (`@MainActor`, `nonisolated(unsafe)`)
- **Invidious API** for YouTube audio (no API key needed)

## License
MIT — free to use, modify, distribute.