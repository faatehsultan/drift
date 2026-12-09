<p align="center">
  <img src="Resources/brand/logo-1024.png" width="148" alt="Drift app icon">
</p>

<h1 align="center">Drift</h1>

<p align="center">
  <b>Your notch, finally useful.</b><br>
  A free, open-source control center that lives in your MacBook's notch:<br>
  music with synced lyrics, media from any app, a file tray, calendar, clipboard history, world clocks, AirPods and earbuds control, focus timer and AI agent approvals.
</p>

<p align="center">
  <a href="https://github.com/faatehsultan/drift/releases/latest"><img src="https://img.shields.io/github/v/release/faatehsultan/drift?label=download&color=8b6cff" alt="Latest release"></a>
  <img src="https://img.shields.io/badge/macOS-13%2B-black?logo=apple" alt="macOS 13+">
  <a href="LICENSE"><img src="https://img.shields.io/github/license/faatehsultan/drift?color=4fe3ff" alt="License: GPL-3.0"></a>
  <a href="https://github.com/faatehsultan/drift/actions/workflows/build.yml"><img src="https://github.com/faatehsultan/drift/actions/workflows/build.yml/badge.svg" alt="Build"></a>
  <a href="https://github.com/faatehsultan/drift/stargazers"><img src="https://img.shields.io/github/stars/faatehsultan/drift?style=flat&color=ff5fa8" alt="Stars"></a>
</p>

<p align="center">
  <a href="https://faatehsultan.github.io/drift/"><b>Website</b></a> ·
  <a href="https://github.com/faatehsultan/drift/releases/latest/download/Drift.dmg"><b>Download</b></a> ·
  <a href="#build-from-source">Build from source</a> ·
  <a href="CONTRIBUTING.md">Contribute</a>
</p>

<!-- Add a demo GIF here: docs/screenshots/demo.gif -->

---

## What it does

Point at the top of your screen and Drift springs out of the notch. Move away and it tucks itself back in.

| | |
|---|---|
| 🎵 **Music** | A native YouTube Music player: search, albums, artists, queue, likes, and colors that follow the album art. |
| 💬 **Synced lyrics** | Lines highlight and scroll with the song. Tap a line to jump to it. |
| 🌐 **Any app** | Music or video playing in Chrome, Safari, Arc, Spotify or Apple Music shows up too, with play, pause, skip and seek. Drift's own player always takes priority, and only one thing plays at a time. |
| 📥 **File tray** | Drag files onto the notch to park them. AirDrop them, merge PDFs, or convert images, PDFs, video and documents. |
| 📅 **Calendar** | Your next meeting with a live countdown and a one-click Join for Zoom, Meet, Teams and Webex. |
| 📋 **Stash** | Everything you copy, one hotkey away. `⌃⌘V` opens your clipboard history in the notch with search ready. See [Stash](#stash). |
| 🌍 **World clocks** | Working with clients in other time zones? `⌃⌥T` shows up to three of your zones right in the notch, and `⌃⌥Z` hops your Mac between them. See [World clocks](#world-clocks). |
| 🎧 **Earbuds** | Switch noise cancelling, transparency and adaptive on AirPods and Soundcore with `⌃⌥N`, and see battery for each bud and the case. Pick your product in Settings, or request one. See [Earbuds](#earbuds). |
| ⏱️ **Focus tools** | Timer and Pomodoro (counting down in the notch), notes, to-dos, Shortcuts and a camera mirror. |
| ✨ **AI approvals** | Claude Code permission requests pop up in the notch with Allow and Deny. |
| 🏝️ **Live activities** | Now playing, timers, meetings, charging and new files show around the camera, like the Dynamic Island. |
| 🎨 **Make it yours** | Liquid Glass or solid black. Show, hide and reorder every section, widget, tool and live activity. |

Works on Macs without a notch too: a slim pill takes its place.

## Install

**Easiest:** paste this in Terminal. It downloads the latest Drift, installs it and opens it, with no Gatekeeper warning ([read the script](docs/install.sh)):

```sh
curl -fsSL https://faatehsultan.github.io/drift/install.sh | bash
```

**Or download it:**

1. Get **[Drift.dmg](https://github.com/faatehsultan/drift/releases/latest/download/Drift.dmg)** and drag Drift into Applications.
2. Open it. macOS will say **"Drift Not Opened"** because Drift isn't signed with Apple's paid developer certificate. Click **Done**.
3. Go to **System Settings → Privacy & Security**, scroll down and click **Open Anyway**. You only do this once.

Requires macOS 13 or later on Apple silicon. Drift updates itself after that.

### Hotkeys

| Keys | Action |
|---|---|
| `⌥ Space` | Show or hide Drift |
| `⌥⌘ F` | Search music |
| `⌥⌘ P` | Play or pause (Drift or the app that's playing) |
| `⌥⌘ ← / →` | Previous / next |
| `⌥⌘ ↑ / ↓` | Volume |
| `⌥⌘ L` | Like the current song |
| `⌃⌘ V` | Open Stash (clipboard history) |
| `⌃⌥ T` | Show or hide your world clocks |
| `⌃⌥ Z` | Switch this Mac to your next saved time zone |
| `⌃⌥ N` | Next earbuds listening mode (only while earbuds are selected) |
| `⌃⌥ 1` `2` `3` `4` | Noise Cancelling, Transparency, Off, Adaptive (as your earbuds support) |

### Earbuds

**Noise cancelling, one hotkey away.** Drift talks to your earbuds directly, so you can switch modes and check battery without your phone. Nothing Bluetooth runs, and macOS doesn't ask for permission, until you pick a product.

1. Connect your earbuds to the Mac as usual (Drift never pairs or connects them itself).
2. Open **Settings → Earbuds** and choose your product. Drift finds the paired device by name, or you can pick one by hand.
3. Use **Tools → Earbuds** in the notch, or the hotkeys. Each switch flashes its result beside the camera, even over fullscreen apps.

| Product | Modes | Battery |
|---|---|---|
| AirPods Pro 3, Pro 2, AirPods 4 (ANC) | Noise Cancelling, Transparency, Off, Adaptive | Left, right, case |
| AirPods Pro, AirPods Max | Noise Cancelling, Transparency, Off | Left, right, case |
| AirPods 4, 3, 2 | none (no noise control) | Left, right, case |
| Soundcore R60i NC (and P31i) | Noise Cancelling (Manual with strength, Adaptive, Scenes), Transparency (Full, Voice focus), Off | Left, right, case |

- Hotkeys only exist while your selected earbuds support them, so the keys stay free for other apps otherwise.
- **Not in the list?** Type the model under **Not in the list?** in Settings → Earbuds and press **Request on GitHub…**. It opens a pre-filled issue in your browser that you review and submit yourself; nothing is sent from the app.
- **Beta.** Both drivers follow reverse-engineered protocols ([OpenSCQ30](https://github.com/Oppzippy/OpenSCQ30) for Soundcore, [LibrePods](https://github.com/kavishdevar/librepods) for AirPods) and aren't yet confirmed on every device. If something's off, open an issue with the error Drift shows.
- Adding a product that speaks an existing protocol is one line. See [docs/earbuds.md](docs/earbuds.md) for the protocols and how to add a brand.

### Stash

**Everything you copy. One hotkey away.** Stash is Drift's clipboard manager, inspired by [Maccy](https://maccy.app). Press `⌃⌘V` and it opens in the notch with the search box focused. Type to search your history instantly.

| Keys | Action |
|---|---|
| `⌃⌘ V` | Open Stash |
| `↑ / ↓` | Move through items |
| `↩` | Copy the selection |
| `⌥ ↩` | Paste it straight into the app you were in |
| `⌘ 1–9` | Copy the Nth item |
| `⌥ 1–9` | Paste the Nth item |
| `⌥ ⌫` | Delete an item |
| `⌥ P` | Pin or unpin (pinned items stay on top and survive Clear) |
| `Esc` | Clear the search, then close |

- Pasting needs Accessibility permission, asked once. Without it, Stash just copies.
- The pause button stops recording. Copies from password managers (1Password, Bitwarden, Keychain Access and others) and items marked concealed or transient are never saved.
- Stash keeps text, images (screenshots, “Copy Image”) and files. Images are saved in `~/Library/Application Support/Drift/Stash`; files are remembered by location, not copied.
- History stays on your Mac: 50 items plus pinned. You can turn it off in Settings.
- The Home card also shows your latest copies.

### World clocks

**Every client's time, at a glance.** Add the places you work with in **Settings → Time zones**, then press `⌃⌥T` to see them without opening anything.

**Adding places.** Type in the search box and pick a result (or press `↩` for the first). It understands:

| You type | You get |
|---|---|
| `PST`, `EDT`, `CET`, `IST`… | The zone itself, like "Pacific Time" |
| `Virginia` or `VA` | The state, with its time zone |
| `Woodbridge VA`, `Karachi`, `Japan` | A real place with its own label, time and zone |

You can mix cities, states and zones, and rename any of them. Drag to reorder. Turn on **In notch** for up to three zones to choose what the strip shows.

**What `⌃⌥T` does** (pick one in Settings → Time zones):

| Style | Behavior |
|---|---|
| **In the notch** (default) | The notch keeps its height and widens, like when music plays, with your zones on either side of the camera. Stays until you press `⌃⌥T` again. |
| **Compact strip** | A slim strip drops below the notch with your zones. Press again to hide. |
| **Open notch** | Opens the notch on **Tools → World clock** with every zone listed. |

An optional **Hide on its own after 8 seconds** applies to the first two. It works over fullscreen apps too.

**Switching this Mac's time zone.** On a call and need your clock on the client's zone? Press `⌃⌥Z` and your Mac moves to the next saved zone, or use the Mac button on any row in **Tools → World clock**. The notch steps aside for about two seconds and shows the new zone (place, time and abbreviation) inside its normal size, then goes back to what it was doing.

- Changing the system time zone needs administrator rights, so it's off until you click **Allow…** in Settings → Time zones. That asks for your password once and installs a small helper, `/usr/local/libexec/drift-set-timezone`, plus a sudoers rule for just that helper. The helper accepts a single real zone name and nothing else. **Turn off** removes both.
- Turn off **Set time zone automatically** in System Settings → General → Date & Time, or macOS will switch it back.
- Searching for a place uses Apple Maps. Zones, abbreviations and US states work offline.

## Build from source

You need macOS 13+ and Xcode (or the Command Line Tools) with Swift 5.9 or later.

```sh
git clone https://github.com/faatehsultan/drift.git
cd drift
make run
```

`make run` builds `build/Drift.app` (including the bundled Sparkle and MediaRemote adapter frameworks) and launches it.

| Command | What it does |
|---|---|
| `make build` | Build `build/Drift.app` |
| `make run` | Build and launch |
| `make patch` / `minor` / `major` | Bump the version, commit and tag `vX.Y.Z` |
| `make setup-updates` | One-time: Sparkle tools and update-signing key |
| `make release` | Bump, build, publish a GitHub release and update the appcast |

## How it works

```
Sources/Drift
├── App/        App delegate, global hotkeys, Google sign-in window
├── Notch/      The panel over the notch, its shape, hover/peek logic, all UI state
├── Music/      YouTube Music's internal API client and JSON parsers
├── Playback/   Audio engine, player and queue, media from other apps
├── Features/   Calendar, tray and converter, tools, lyrics, Claude Code bridge
├── Earbuds/    Product catalog, AirPods and Soundcore drivers, protocols, notch and settings UI
├── Settings/   Preferences and the settings window
└── UI/         Every screen (SwiftUI)
```

- **The notch** is a borderless panel above the menu bar, placed in its own window space so it doesn't blink during space swipes. Hover detection is a lightweight poll of the mouse position.
- **Music UI** is native SwiftUI. Search, browse and queue data come from YouTube Music's internal `youtubei` API, the same one the web app uses. Audio plays through a YouTube Music page that's never shown.
- **Other apps' media** is read through [mediaremote-adapter](https://github.com/ungive/mediaremote-adapter), which lets Apple's own `perl` read system Now Playing on macOS 15.4+.
- **Lyrics** come from [LRCLIB](https://lrclib.net).
- **Claude Code approvals** use a `PermissionRequest` hook that posts to a small server listening on `127.0.0.1:47823` only.
- **Updates** use [Sparkle](https://sparkle-project.org) with EdDSA-signed releases. The feed is `docs/appcast.xml`, served by GitHub Pages.

## Privacy

- No accounts, no analytics, no tracking.
- Notes, to-dos, the tray and Stash clipboard history stay on your Mac. Copies from password managers are never recorded.
- Calendar, camera and Bluetooth stay off until you allow them. Drift only talks to earbuds after you pick a product, and only to ones already connected to your Mac.
- Network calls go only to YouTube Music, LRCLIB (song name and artist, for lyrics), Apple Maps (only when you search for a place to add as a time zone) and the update feed.

## Roadmap

- [ ] Spotify as a full source (search, queue, library)
- [ ] Universal build for Intel Macs
- [ ] Notarized builds
- [ ] Hotkey remapping
- [ ] More earbuds brands (request yours with the button in Settings)
- [ ] Weather and more Home widgets

Ideas welcome: [open an issue](https://github.com/faatehsultan/drift/issues/new/choose).

## Contributing

Bug reports, ideas and pull requests are very welcome. Start with [CONTRIBUTING.md](CONTRIBUTING.md), and please follow the [Code of Conduct](CODE_OF_CONDUCT.md).

## Acknowledgements

- [Sparkle](https://github.com/sparkle-project/Sparkle) for updates
- [mediaremote-adapter](https://github.com/ungive/mediaremote-adapter) by Jonas van den Berg for system Now Playing
- [LRCLIB](https://lrclib.net) for lyrics
- [ytmusicapi](https://github.com/sigma67/ytmusicapi), whose work documenting YouTube Music's API made this possible
- [Maccy](https://maccy.app) for inspiring Stash
- [OpenSCQ30](https://github.com/Oppzippy/OpenSCQ30) and [LibrePods](https://github.com/kavishdevar/librepods), whose protocol work made earbuds control possible
- Inspired by the Dynamic Island and by notch apps like NotchNook and boring.notch

See [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md) for licenses.

## Disclaimer

Drift is an independent project. It isn't affiliated with or endorsed by Apple, Anker/Soundcore, Google/YouTube or Anthropic. It uses YouTube Music's unofficial API, which can change at any time.

## License

[GPL-3.0](LICENSE). You're free to use, study, change and share Drift. If you distribute a modified version, it must stay open source under the same license.
