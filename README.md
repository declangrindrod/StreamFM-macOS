<p align="center">
  <img src="art/banner.png" alt="StreamFM: 24/7 music streams, in your menu bar" width="100%">
</p>

<p align="center">
  <img src="https://img.shields.io/badge/macOS-12%2B-1f1c1a?style=flat-square&logo=apple&logoColor=white" alt="macOS 12 or later">
  <img src="https://img.shields.io/badge/Apple%20silicon-native-c96442?style=flat-square" alt="Apple silicon">
  <img src="https://img.shields.io/badge/Swift-AppKit%20%2B%20WebKit-f05138?style=flat-square&logo=swift&logoColor=white" alt="Swift, AppKit and WebKit">
  <img src="https://img.shields.io/badge/size-~50%20KB-f4ece0?style=flat-square" alt="About 50 KB">
  <a href="LICENSE"><img src="https://img.shields.io/badge/licence-MIT-f4ece0?style=flat-square" alt="MIT licence"></a>
</p>

<p align="center">
  <b>A tiny menu bar app for the Mac that plays 24/7 focus and chill music streams, sound only.</b><br>
  No window, no Dock icon, no video. One click to play, one click to pause.<br>
  No more scrambling to find which browser window is playing your music.<br>
  <sub>Made for the Claude FM live stream, which plays out of the box, and it plays live focus and chill streams from YouTube and internet radio. No account needed.</sub>
</p>

<p align="center">
  <a href="https://github.com/declangrindrod/StreamFM-macOS/releases/latest/download/StreamFM.dmg"><b>⬇&nbsp;&nbsp;Download StreamFM.dmg</b></a>
</p>

<p align="center">
  <a href="https://ko-fi.com/declangrindrod"><img src="https://img.shields.io/badge/Support%20me%20on-Ko--fi-ff5e5b?style=for-the-badge&logo=ko-fi&logoColor=white" alt="Support me on Ko-fi"></a>
</p>

---

## Features

<table>
  <tr><td>📻 <b>Lives in your menu bar</b></td><td>A small radio icon at the top of your screen. No Dock icon, no windows to manage.</td></tr>
  <tr><td>▶️ <b>One click play and pause</b></td><td>Click the icon to start. It turns into a sound wave while music plays. Click again to pause.</td></tr>
  <tr><td>🔴 <b>Always live</b></td><td>Press play after a pause and it jumps to what is on the stream now, not where you left off.</td></tr>
  <tr><td>🎧 <b>Sound only</b></td><td>The video never shows, so it costs you nothing on screen.</td></tr>
  <tr><td>🔁 <b>Reconnect</b></td><td>If the stream stalls, reconnect from the menu without quitting.</td></tr>
  <tr><td>📡 <b>Stations</b></td><td>Claude FM, other well known 24/7 YouTube streams and SomaFM's internet radio channels, kept up to date from this repository.</td></tr>
  <tr><td>🎲 <b>Surprise Me</b></td><td>Picks a random live stream: over 30 hidden YouTube streams (lofi, jazz, piano, ambient, synthwave and bossa nova) plus well liked internet radio stations from Radio Browser.</td></tr>
  <tr><td>⭐ <b>Favourites</b></td><td>Save any station, rename it, shuffle between your favourites, and choose which station it opens on.</td></tr>
  <tr><td>🔗 <b>Add your own</b></td><td>Paste in any YouTube live stream or internet radio address and it joins your favourites.</td></tr>
  <tr><td>👤 <b>No login</b></td><td>No YouTube or other account needed. Install it and press play.</td></tr>
  <tr><td>⬆️ <b>Updates itself</b></td><td>Checks for a new version once a week, and installs it with one click.</td></tr>
  <tr><td>📂 <b>Moves itself into Applications</b></td><td>Opened from the disk image or anywhere else, it offers to put itself in your Applications folder.</td></tr>
  <tr><td>🚀 <b>Open at login</b></td><td>Optional, so the radio is there every time you start your Mac (macOS 13 or later).</td></tr>
</table>

## Install

<p align="center">
  <img src="art/installer.png" alt="The StreamFM installer window: drag StreamFM into Applications" width="600">
</p>

1. Download **[StreamFM.dmg](https://github.com/declangrindrod/StreamFM-macOS/releases/latest/download/StreamFM.dmg)** from the latest release.
2. Open it and drag **StreamFM** onto **Applications**.
3. Open StreamFM from Applications. The radio icon appears in your menu bar.

If you open StreamFM straight from the disk image, or from anywhere outside Applications, it offers to move itself into Applications, reopens from there and ejects the disk image for you.

> [!NOTE]
> The app is not notarised by Apple, so macOS blocks it the first time you open it. Go to **System Settings → Privacy & Security**, scroll down and click **Open Anyway** next to the StreamFM message. You only need to do this once.

> [!WARNING]
> **Built with Claude.** This app was coded by prompting Claude, Anthropic's AI assistant. It is a personal project, provided as is with no warranty of any kind under the [MIT licence](LICENSE). You install and use it at your own risk.

## Stations

StreamFM only plays live streams of focus and chill music. It is a radio, not a music player. It plays Claude FM out of the box, and you can make any station your default instead. Right click the menu bar icon and open **Stations** for more:

| Station | Music |
|---|---|
| **Claude FM** | Music for thinking and building |
| **Lofi Girl** | Lofi hip hop beats to relax and study to |
| **Chillhop Radio** | Jazzy and lofi hip hop beats |
| **SomaFM** | A submenu of 12 [SomaFM](https://somafm.com) internet radio channels, such as Groove Salad, Drone Zone and Fluid. Listener supported and without adverts |

* **Surprise Me** plays a random live stream from the stations above, a larger hidden pool of more than 30 YouTube streams, and well liked lofi, chillout, ambient, downtempo, lounge and chillhop stations from [Radio Browser](https://www.radio-browser.info), a free, open directory of internet radio. If a pick won't play, it quietly tries another.
* **Shuffle Favourites** plays a random one of your favourites.
* **Add Stream…** adds any YouTube live stream or internet radio station. Paste a YouTube link (`youtube.com/watch?v=…`, `youtu.be/…` and `youtube.com/live/…` all work, as does the 11 character video ID on its own) or a radio stream address, and, if you like, a name. Leave the name empty and it uses the stream's own title. YouTube links that aren't live streams are turned away.

Favourites and your own streams are saved on your Mac only.

If a station can't play, StreamFM tells you and offers to surprise you with another one.

<details>
<summary><b>Each station's menu</b></summary>

Every station has its own little menu. So does the **Playing:** line at the top, which is handy for keeping a stream that Surprise Me found:

| Option | What it does |
|---|---|
| **Play** | Switches to that station |
| **Add to Favourites** | Saves it under Favourites in the Stations menu |
| **Rename…** | Gives a favourite a name of your choosing |
| **Make Default Station** | StreamFM opens on that station from then on, instead of Claude FM |
| **Remove from Random Choices** | Surprise Me and Shuffle skip it from now on |
| **Open in YouTube** or **Open Station Website** | Opens the stream or the station's website in your browser, and pauses StreamFM if it's playing that station, so it doesn't play twice |

Surprise Me always keeps at least 10 streams to choose from. Changed your mind? **Undo Removing…** brings back the last one you removed, and **Reset Random Choices** brings them all back.

</details>

## Using it

| Action | How |
|---|---|
| Play or pause | Click the menu bar icon |
| More options | Right click (or Control click) the icon |
| Reconnect the stream | Right click → **Reconnect Stream** |
| Change station | Right click → **Stations** |
| Random station | Right click → **Stations** → **Surprise Me** |
| Random favourite | Right click → **Stations** → **Shuffle Favourites** |
| Add your own stream | Right click → **Stations** → **Add Stream…** |
| Save, rename or skip a station | Right click → **Stations** → the station's own menu |
| Choose the station it opens on | Right click → **Stations** → the station's own menu → **Make Default Station** |
| Bring back skipped stations | Right click → **Stations** → **Undo Removing…** or **Reset Random Choices** |
| Update | Right click → **Check for Updates…** |
| Start with your Mac | Right click → **Open at Login** |
| Quit | Right click → **Quit StreamFM**, or ⌘Q |

If YouTube ever refuses to start the stream by itself, a small player window appears after about 8 seconds. One click on its play button starts the music, and the window hides itself again.

<details>
<summary><b>Updates</b></summary>

StreamFM checks GitHub for a new version once a week. When one is out, it asks whether to install it: click **Install Update** and it downloads the new version, swaps itself out in Applications and reopens a few seconds later. You can also choose **Check for Updates…** in its menu at any time, and see which version you have just below it.

</details>

<details>
<summary><b>A note on ads</b></summary>

StreamFM plays YouTube streams through YouTube's own player and does not block or skip ads. SomaFM has no adverts, and other radio stations may have their own. Some YouTube stations may run ads now and then, depending on the channel. Since the video is hidden, you would likely hear an ad without seeing a Skip button, so it may simply play to the end before the music carries on. An ad at the very start could occasionally bring up the small player window described above. Clicking the menu bar icon should still pause anything that is playing.

</details>

<details>
<summary><b>How it works</b></summary>

StreamFM is a single Swift file with no dependencies. It puts an `NSStatusItem` in the menu bar and plays YouTube streams through YouTube's official embedded player, inside a `WKWebView` that stays in a hidden window. Internet radio plays straight through macOS's own audio player (`AVPlayer`), with no web page at all. Clicks on the icon call the player's play and pause functions, and the player reports its state back so the icon always matches what you hear. While music plays, the app asks macOS not to put it to sleep (App Nap). The station list comes from `stations.json` on GitHub, Surprise Me's radio stations come from the Radio Browser directory once a week, and updates come from this repository's releases.

Live streams sometimes restart under a new YouTube link. The station list lives in [`stations.json`](stations.json) in this repository, and the app fetches it once a week, or straight away if a station fails to play, so when a station moves, updating that file moves everyone's app with it, no new version needed.

```
build.sh                    builds StreamFM.app (the whole app is inside this script)
stations.json               the station list the app fetches
dmg-settings.py             layout of the installer window
art/make-art.py             draws the app icon and the installer background
art/                        icon, installer background, banner and screenshot
.github/workflows/dmg.yml   builds the DMG on a Mac and publishes a release for each version
```

</details>

<details>
<summary><b>Building it yourself</b></summary>

You need an Apple silicon Mac with macOS 12 or later and Apple's Command Line Tools (`xcode-select --install`). From a copy of this repository:

```bash
bash build.sh
```

The app is built into your Applications folder and opens straight away. To build it somewhere else, pass a folder, for example `bash build.sh ~/Desktop`. The version number is `APP_VERSION` at the top of `build.sh`.

Builds are started by hand from the repository's **Actions** tab (**Build DMG** → **Run workflow**). GitHub then builds `StreamFM.dmg` on a Mac and attaches it to the release for that version. Raising `APP_VERSION` makes a new release, which everyone's app then offers to install.

</details>

## Support

If StreamFM keeps you company while you work, you can buy me a coffee on Ko-fi. Thank you!

<p align="center">
  <a href="https://ko-fi.com/declangrindrod"><img src="https://ko-fi.com/img/githubbutton_sm.svg" alt="Buy me a coffee on Ko-fi"></a>
</p>

---

<p align="center">
  <sub>An unofficial player, not affiliated with YouTube, SomaFM or Radio Browser. The streams and their music belong to their owners. YouTube streams play through YouTube's own embedded player, and radio stations through their own public streams.</sub>
</p>
