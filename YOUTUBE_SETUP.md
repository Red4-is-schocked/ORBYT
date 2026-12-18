# ORBYT YouTube Music Setup

The Music Player uses the official YouTube Data API v3 for search and YouTube's
official IFrame Player API embedded in `WKWebView` for playback.

## 1. Create a YouTube Data API key

1. Open the [Google Cloud Console](https://console.cloud.google.com/).
2. Create or select a project.
3. Enable **YouTube Data API v3** in **APIs & Services → Library**.
4. Open **APIs & Services → Credentials** and create an API key.
5. Restrict the key to **YouTube Data API v3**. For personal iOS testing, also apply an iOS app restriction for the app's bundle identifier: `com.red4.calmfidget`.

## 2. Add the key in ORBYT

1. Build and install the app.
2. Open **Music Player → Search YouTube**.
3. Paste the API key into the **YouTube Data API key** field.
4. Search for a song or artist and select an embeddable result.
5. Start playback using the visible YouTube player controls.

The key is saved locally in `UserDefaults` on that device.

## Playback limitations

- Playback is the full YouTube video, not an extracted audio stream or 30-second preview.
- The official YouTube player remains visible and retains YouTube controls, branding, and ads.
- Some videos cannot be embedded; the search request filters for embeddable videos, but YouTube can still reject a video at playback time.
- Playback is foreground-only. The app does not claim audio-only or background playback.
- The app does not download, extract, or proxy YouTube audio.

## Before public distribution

A key stored in a client app can be extracted. Restrict it in Google Cloud and consider moving search requests behind a server-side proxy before distributing ORBYT publicly. Follow the current YouTube API Services Terms and Developer Policies.
