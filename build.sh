#!/bin/bash
# Builds StreamFM.app into /Applications (or the folder given as the first argument): a menu bar app that plays live focus and chill music streams from YouTube and internet radio, sound only. Claude FM is the default station.
# Click the menu bar icon to play or pause. Right click (or Control click) for more options.
# Needs only Apple's Command Line Tools (xcode-select --install).
set -euo pipefail

APP_VERSION="2.4.3"
VIDEO_ID="tRsQsTMvPNg"
APP_NAME="StreamFM"
DEST="${1:-/Applications}"
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

if ! command -v swiftc >/dev/null 2>&1; then
  echo "Swift is not installed. Run:  xcode-select --install  then run this script again."
  exit 1
fi

WORK="$(mktemp -d)"
trap 'rm -rf "${WORK:?}"' EXIT
APP="$WORK/$APP_NAME.app"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"

printf 'let defaultVideoID = "%s"\n' "$VIDEO_ID" > "$WORK/config.swift"

cat > "$WORK/main.swift" <<'SWIFT'
import Cocoa
import WebKit
import AVFoundation
import ServiceManagement

let repo = "declangrindrod/StreamFM-macOS"
let stationsURL = URL(string: "https://raw.githubusercontent.com/\(repo)/main/stations.json")!
let latestReleaseURL = URL(string: "https://api.github.com/repos/\(repo)/releases/latest")!
let releasesPage = URL(string: "https://github.com/\(repo)/releases/latest")!

/// A YouTube live stream (id is its 11 character video ID) or an internet radio station
/// (id is its stream address, starting with http).
struct Station: Codable {
    let key: String
    let name: String
    let id: String
    let mood: String?
    var homepage: String? = nil
    var isRadio: Bool { id.hasPrefix("http") }
}

struct StationList: Codable {
    let stations: [Station]
    let pool: [Station]?    // hidden YouTube streams that only Surprise Me picks from
    let radio: [Station]?   // SomaFM channels, shown in their own menu
}

/// Radio Browser (radio-browser.info): a free, open directory of internet radio stations.
let radioBrowserServers = ["de1.api.radio-browser.info", "nl1.api.radio-browser.info", "at1.api.radio-browser.info"]
let radioBrowserTags = ["lofi", "chillout", "ambient", "downtempo", "lounge", "chillhop"]

struct RadioBrowserStation: Codable {
    let stationuuid: String
    let name: String
    let url_resolved: String
    let homepage: String?
    let codec: String?
    let lastcheckok: Int?
}

struct Update {
    let version: String
    let dmg: URL
}

final class AppDelegate: NSObject, NSApplicationDelegate, WKNavigationDelegate, WKUIDelegate, WKScriptMessageHandler {
    var statusItem: NSStatusItem!
    var window: NSWindow!
    var webView: WKWebView!
    var isPlaying = false
    var wantsToPlay = false
    var activity: NSObjectProtocol?
    var startCheck: DispatchWorkItem?
    var stations: [Station] = []
    var pool: [Station] = []
    var soma: [Station] = []
    var radioBrowser: [Station] = []
    var radioPlayer: AVPlayer?
    var radioObservers: [NSKeyValueObservation] = []
    var radioRecovery: DispatchWorkItem?   // reconnects a radio stream that dropped while playing
    var randomChoices: [Station]?   // set while a random pick is being tried
    var surpriseTries = 0
    var pendingStream: Station?      // an added stream, saved once it plays live
    var previousKey: String?
    var availableUpdate: Update?
    var isUpdating = false

    // MARK: Stations

    let defaults = UserDefaults.standard

    /// The chosen station, by its key: a station or pool key from stations.json, or "my-…" for an added stream.
    var stationKey: String {
        get { defaults.string(forKey: "stationKey") ?? "claude-fm" }
        set { defaults.set(newValue, forKey: "stationKey") }
    }

    /// The station StreamFM opens on, chosen with Make Default Station. Claude FM until you choose one.
    var defaultKey: String {
        get { defaults.string(forKey: "defaultStationKey") ?? "claude-fm" }
        set { defaults.set(newValue == "claude-fm" ? nil : newValue, forKey: "defaultStationKey") }
    }

    /// Opens on the default station. Older versions opened on the last station played,
    /// so the first time, that station becomes the default and nothing changes for you.
    func applyDefaultStation() {
        if !defaults.bool(forKey: "defaultStationSet") {
            defaults.set(true, forKey: "defaultStationSet")
            if defaults.string(forKey: "defaultStationKey") == nil, station(stationKey) != nil {
                defaultKey = stationKey
            }
        }
        if station(defaultKey) == nil { defaultKey = "claude-fm" }   // a default that no longer exists
        stationKey = defaultKey
    }

    /// Streams added with Add Stream…, saved on this Mac.
    var myStreams: [Station] {
        get { (defaults.data(forKey: "myStreams")).flatMap { try? JSONDecoder().decode([Station].self, from: $0) } ?? [] }
        set { defaults.set(try? JSONEncoder().encode(newValue), forKey: "myStreams") }
    }
    /// Keys of built-in or Surprise Me stations saved as favourites.
    var favouriteKeys: [String] {
        get { defaults.stringArray(forKey: "favouriteKeys") ?? [] }
        set { defaults.set(newValue, forKey: "favouriteKeys") }
    }
    /// Keys left out of Surprise Me and Shuffle.
    var excludedKeys: Set<String> {
        get { Set(defaults.stringArray(forKey: "excludedKeys") ?? []) }
        set { defaults.set(Array(newValue).sorted(), forKey: "excludedKeys") }
    }
    /// Names chosen with Rename…, by key.
    var customNames: [String: String] {
        get { defaults.dictionary(forKey: "customNames") as? [String: String] ?? [:] }
        set { defaults.set(newValue, forKey: "customNames") }
    }

    var everyStation: [Station] { stations + soma + pool + radioBrowser + myStreams }
    /// Everything Surprise Me can pick from.
    var surpriseList: [Station] { stations + soma + pool + radioBrowser }
    func station(_ key: String) -> Station? { everyStation.first { $0.key == key } }
    func name(of key: String) -> String {
        if let custom = customNames[key], !custom.isEmpty { return custom }
        if let s = station(key), !s.name.isEmpty { return s.name }
        return "Live stream"
    }
    var favourites: [Station] {
        favouriteKeys.compactMap { key in (stations + soma + pool).first { $0.key == key } } + myStreams
    }
    func isFavourite(_ key: String) -> Bool { favouriteKeys.contains(key) || myStreams.contains { $0.key == key } }

    var currentStation: Station? { station(stationKey) }
    var stationName: String { name(of: stationKey) }
    var videoID: String { currentStation?.id ?? defaultVideoID }

    /// The last list fetched from GitHub, or the one built into the app.
    func loadStations() {
        if let data = defaults.data(forKey: "stationsJSON"), use(data) {
        } else if let url = Bundle.main.url(forResource: "stations", withExtension: "json"),
                  let data = try? Data(contentsOf: url) {
            _ = use(data)
        }
        // Before 2.3 there was one custom stream. It becomes the first saved stream.
        if stationKey == "custom" || (defaults.string(forKey: "stationKey") == nil && defaults.string(forKey: "videoID") != nil),
           let id = defaults.string(forKey: "videoID"), id != defaultVideoID {
            let saved = Station(key: "my-\(id)", name: "", id: id, mood: nil)
            if !myStreams.contains(where: { $0.id == id }) { myStreams.append(saved) }
            stationKey = saved.key
        } else if stationKey == "custom" {
            stationKey = "claude-fm"
        }
        defaults.removeObject(forKey: "videoID")
    }

    @discardableResult
    func use(_ data: Data) -> Bool {
        guard let list = try? JSONDecoder().decode(StationList.self, from: data), !list.stations.isEmpty else { return false }
        stations = list.stations
        pool = list.pool ?? []
        soma = list.radio ?? []
        return true
    }

    // MARK: Weekly checks

    /// Whether a weekly check should go online now. `reachedKey` holds when it last got through,
    /// `triedKey` when it last tried. Once it gets through it waits a week. If it could not get
    /// through (no internet, server down), it tries again at most once a day, not every time.
    func isDue(reachedKey: String, triedKey: String) -> Bool {
        let now = Date()
        if let reached = defaults.object(forKey: reachedKey) as? Date,
           now.timeIntervalSince(reached) < 7 * 24 * 3600 { return false }
        if let tried = defaults.object(forKey: triedKey) as? Date,
           now.timeIntervalSince(tried) < 24 * 3600 { return false }
        return true
    }

    /// Fetches the latest station list from GitHub once a week, or straight away when a station
    /// fails to play. Live streams sometimes restart under a new link; the list on GitHub follows them.
    func refreshStations(force: Bool = false) {
        if !force && !isDue(reachedKey: "stationsFetched", triedKey: "stationsTried") { return }
        defaults.set(Date(), forKey: "stationsTried")
        var request = URLRequest(url: stationsURL)
        request.cachePolicy = .reloadIgnoringLocalCacheData
        URLSession.shared.dataTask(with: request) { data, response, _ in
            guard let data = data, (response as? HTTPURLResponse)?.statusCode == 200 else { return }
            DispatchQueue.main.async {
                self.defaults.set(Date(), forKey: "stationsFetched")
                let before = self.videoID
                guard self.use(data) else { return }
                self.defaults.set(data, forKey: "stationsJSON")
                if self.videoID != before { self.reconnect() }   // the station moved to a new link
                self.updateTooltip()
            }
        }.resume()
    }

    @objc func chooseStation(_ sender: NSMenuItem) {
        guard let key = sender.representedObject as? String else { return }
        switchTo(key)
    }

    /// A random live stream from the built-in stations and the larger hidden pool.
    @objc func surpriseMe() {
        surpriseTries = 0
        surpriseFrom(surpriseList)
    }

    /// A random one of your favourites.
    @objc func shuffleFavourites() {
        surpriseTries = 0
        surpriseFrom(favourites)
    }

    func surpriseFrom(_ list: [Station]) {
        let excluded = excludedKeys
        let choices = list.filter { $0.key != stationKey && !excluded.contains($0.key) }
        guard let pick = choices.randomElement() else { return }
        randomChoices = list
        switchTo(pick.key)
    }

    /// Changes station and starts playing it.
    func switchTo(_ key: String) {
        previousKey = stationKey
        stationKey = key
        setPlaying(false)
        wantsToPlay = true
        loadPlayer()
        scheduleStartCheck()
        updateTooltip()
    }

    func updateTooltip() {
        statusItem?.button?.toolTip = "StreamFM: \(stationName). Click to play or pause, right click for options"
    }

    /// YouTube could not play the station, or it is not a live stream.
    func stationFailed(_ message: String) {
        guard wantsToPlay else { return }
        startCheck?.cancel()
        let notLive = message == "not live"

        // A random pick that will not play: quietly try another one.
        if let list = randomChoices, surpriseTries < 5 {
            surpriseTries += 1
            surpriseFrom(list)
            return
        }
        randomChoices = nil
        wantsToPlay = false
        setPlaying(false)
        webView.evaluateJavaScript("fmPause()")

        if let added = pendingStream {
            pendingStream = nil
            myStreams = myStreams.filter { $0.key != added.key }
            stationKey = previousKey ?? defaultKey
            loadPlayer()
            let alert = NSAlert()
            alert.messageText = notLive ? "That isn't a live stream" : "That stream won't play"
            alert.informativeText = notLive
                ? "StreamFM only plays live streams, such as 24/7 focus and chill music. Find the stream's live link on YouTube and try again."
                : (added.isRadio ? "The station at \(added.id) isn't answering. Check the address and try again."
                   : "YouTube could not play \(added.id) here. It may have ended, or its owner may not allow it outside YouTube.")
            NSApp.activate(ignoringOtherApps: true)
            alert.runModal()
            return
        }

        let code = message.replacingOccurrences(of: "error ", with: "")
        let alert = NSAlert()
        alert.messageText = "\(stationName) isn't playing right now"
        alert.informativeText = notLive ? "This stream is no longer live. It may have ended or moved to a new link."
            : ["radio": "This station isn't answering right now. It may be down for a while, or it may have moved.",
               "100": "YouTube says this stream no longer exists. It may have ended or moved to a new link.",
               "101": "This stream can't be played outside YouTube.",
               "150": "This stream can't be played outside YouTube."][code]
            ?? "YouTube could not play this stream (error \(code))."
        alert.addButton(withTitle: "Surprise Me")
        alert.addButton(withTitle: "OK")
        NSApp.activate(ignoringOtherApps: true)
        if alert.runModal() == .alertFirstButtonReturn { surpriseMe() }
        refreshStations(force: true)
    }

    /// The player says what it is playing: refuse anything that is not live, and finish saving an added stream.
    func received(info json: String) {
        guard let data = json.data(using: .utf8),
              let info = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return }
        if info["isLive"] as? Bool == false { stationFailed("not live"); return }
        randomChoices = nil
        let title = Self.tidy(info["title"] as? String ?? "")
        if let added = pendingStream {
            pendingStream = nil
            var list = myStreams
            list.removeAll { $0.key == added.key }
            list.append(Station(key: added.key, name: added.name.isEmpty ? title : added.name, id: added.id, mood: nil))
            myStreams = list
        } else if stationKey.hasPrefix("my-"), let mine = currentStation, mine.name.isEmpty, !title.isEmpty {
            myStreams = myStreams.map { $0.key == mine.key ? Station(key: $0.key, name: title, id: $0.id, mood: nil) : $0 }
        }
        updateTooltip()
    }

    /// Keeps the readable start of a YouTube title: no emoji, no "24/7" or "LIVE" tags, no long tails.
    static func tidy(_ title: String) -> String {
        let hidden: Set<UInt32> = [0xFE0F, 0x200D]
        var t = String(String.UnicodeScalarView(title.unicodeScalars.filter {
            !$0.properties.isEmojiPresentation && $0.properties.generalCategory != .otherSymbol && !hidden.contains($0.value)
        }))
        let rules: [(String, String)] = [
            ("[\\[\\(【][^\\]\\)】]*[\\]\\)】]", " "),       // anything in brackets
            ("24 ?/ ?7", " "), ("\\b(LIVE|Live|live)\\b", " "),
        ]
        for (pattern, with) in rules { t = t.replacingOccurrences(of: pattern, with: with, options: .regularExpression) }
        // Keep the part before the first separator, such as " | " or " - ".
        if let cut = t.range(of: "\\s+[|•·–—-]\\s+|\\s*[|•]\\s*|:\\s", options: .regularExpression),
           !t[..<cut.lowerBound].trimmingCharacters(in: .whitespaces).isEmpty {
            t = String(t[..<cut.lowerBound])
        }
        t = t.replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression)
            .trimmingCharacters(in: CharacterSet.whitespaces.union(CharacterSet(charactersIn: "-–—|•·")))
        if t.count > 40 { t = String(t.prefix(40)).trimmingCharacters(in: .whitespaces) + "…" }
        return t.isEmpty ? "Live stream" : t
    }

    // MARK: Station options

    @objc func toggleFavourite(_ sender: NSMenuItem) {
        guard let key = sender.representedObject as? String else { return }
        if key.hasPrefix("rb-"), !isFavourite(key), let s = station(key) {
            myStreams = myStreams + [s]
        } else if key.hasPrefix("rb-") {
            myStreams = myStreams.filter { $0.key != key }
            if defaultKey == key { defaultKey = "claude-fm" }   // it may drop out of Radio Browser's list
        } else if key.hasPrefix("my-") {
            let alert = NSAlert()
            alert.messageText = "Remove \(name(of: key)) from your favourites?"
            alert.informativeText = "You added this stream yourself, so removing it forgets its link. You can add it again with Add Stream…"
            alert.addButton(withTitle: "Remove")
            alert.addButton(withTitle: "Cancel")
            NSApp.activate(ignoringOtherApps: true)
            guard alert.runModal() == .alertFirstButtonReturn else { return }
            myStreams = myStreams.filter { $0.key != key }
            customNames[key] = nil
            if defaultKey == key { defaultKey = "claude-fm" }
            if stationKey == key { stationKey = defaultKey; reconnect() }
        } else if favouriteKeys.contains(key) {
            favouriteKeys = favouriteKeys.filter { $0 != key }
        } else {
            favouriteKeys = favouriteKeys + [key]
        }
    }

    /// Surprise Me always keeps at least this many streams to choose from.
    let minimumRandomChoices = 10

    @objc func toggleRandom(_ sender: NSMenuItem) {
        guard let key = sender.representedObject as? String else { return }
        var set = excludedKeys
        if set.contains(key) {
            set.remove(key)
            if defaults.string(forKey: "lastExcluded") == key { defaults.removeObject(forKey: "lastExcluded") }
        } else {
            let surprise = surpriseList.map(\.key)
            let left = surprise.filter { !set.contains($0) && $0 != key }.count
            if surprise.contains(key) && left < minimumRandomChoices {
                let alert = NSAlert()
                alert.messageText = "Surprise Me needs at least \(minimumRandomChoices) streams"
                alert.informativeText = "Removing \(name(of: key)) would leave only \(left) to choose from. Add one back first, or choose Reset Random Choices in the Stations menu."
                NSApp.activate(ignoringOtherApps: true)
                alert.runModal()
                return
            }
            set.insert(key)
            defaults.set(key, forKey: "lastExcluded")
        }
        excludedKeys = set
    }

    @objc func undoLastExclusion() {
        guard let key = defaults.string(forKey: "lastExcluded") else { return }
        excludedKeys = excludedKeys.subtracting([key])
        defaults.removeObject(forKey: "lastExcluded")
    }

    @objc func resetRandomChoices() {
        excludedKeys = []
        defaults.removeObject(forKey: "lastExcluded")
    }

    @objc func openInYouTube(_ sender: NSMenuItem) {
        guard let key = sender.representedObject as? String, let s = station(key),
              let url = URL(string: s.isRadio ? (s.homepage ?? "") : "https://www.youtube.com/watch?v=\(s.id)") else { return }
        if key == stationKey && (isPlaying || wantsToPlay) { pause() }   // so it does not play twice
        NSWorkspace.shared.open(url)
    }

    /// StreamFM opens on this station from now on.
    @objc func makeDefaultStation(_ sender: NSMenuItem) {
        guard let key = sender.representedObject as? String else { return }
        // Radio Browser's list changes week to week, so keep the station by saving it to Favourites.
        if key.hasPrefix("rb-"), !isFavourite(key), let s = station(key) { myStreams = myStreams + [s] }
        defaultKey = key
    }

    @objc func renameStation(_ sender: NSMenuItem) {
        guard let key = sender.representedObject as? String else { return }
        let alert = NSAlert()
        alert.messageText = "Rename \(name(of: key))"
        let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 300, height: 24))
        field.stringValue = name(of: key)
        alert.accessoryView = field
        alert.addButton(withTitle: "Rename")
        alert.addButton(withTitle: "Cancel")
        alert.window.initialFirstResponder = field
        NSApp.activate(ignoringOtherApps: true)
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        let new = field.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        customNames[key] = new.isEmpty ? nil : new
        updateTooltip()
    }

    /// Play, Add to Favourites, Remove from Random Choices, Open in YouTube (and Rename… for favourites).
    func optionsMenu(for key: String, includePlay: Bool) -> NSMenu {
        let menu = NSMenu()
        func add(_ title: String, _ action: Selector) {
            let i = item(title, action)
            i.representedObject = key
            menu.addItem(i)
        }
        if includePlay {
            add(key == stationKey && (isPlaying || wantsToPlay) ? "Playing" : "Play", #selector(chooseStation(_:)))
            menu.addItem(.separator())
        }
        add(isFavourite(key) ? "Remove from Favourites" : "Add to Favourites", #selector(toggleFavourite(_:)))
        if isFavourite(key) { add("Rename…", #selector(renameStation(_:))) }
        if key == defaultKey {
            let isDefault = NSMenuItem(title: "Default Station", action: nil, keyEquivalent: "")
            isDefault.state = .on
            isDefault.isEnabled = false
            menu.addItem(isDefault)
        } else {
            add("Make Default Station", #selector(makeDefaultStation(_:)))
            menu.items.last?.toolTip = "StreamFM opens on this station"
        }
        add(excludedKeys.contains(key) ? "Add Back to Random Choices" : "Remove from Random Choices", #selector(toggleRandom(_:)))
        if let s = station(key) {
            if !s.isRadio { add("Open in YouTube", #selector(openInYouTube(_:))) }
            else if let home = s.homepage, home.hasPrefix("http") { add("Open Station Website", #selector(openInYouTube(_:))) }
        }
        return menu
    }

    func stationEntry(_ s: Station) -> NSMenuItem {
        let entry = NSMenuItem(title: name(of: s.key), action: nil, keyEquivalent: "")
        entry.state = s.key == stationKey ? .on : .off
        entry.toolTip = s.mood
        entry.submenu = optionsMenu(for: s.key, includePlay: true)
        return entry
    }

    // MARK: Radio Browser

    /// Fetches well liked focus and chill stations from Radio Browser once a week, for Surprise Me.
    func refreshRadioBrowser(fetch: Bool = true) {
        if let data = defaults.data(forKey: "radioBrowserJSON"),
           let saved = try? JSONDecoder().decode([Station].self, from: data) { radioBrowser = saved }
        guard fetch, isDue(reachedKey: "radioBrowserFetched", triedKey: "radioBrowserTried") else { return }
        defaults.set(Date(), forKey: "radioBrowserTried")
        fetchRadioBrowser(servers: radioBrowserServers)
    }

    func fetchRadioBrowser(servers: [String]) {
        guard let server = servers.first else { return }
        let group = DispatchGroup()
        var found: [RadioBrowserStation] = []
        var reached = false
        let lock = NSLock()
        for tag in radioBrowserTags {
            var parts = URLComponents()
            parts.scheme = "https"
            parts.host = server
            parts.path = "/json/stations/search"
            parts.queryItems = [URLQueryItem(name: "tag", value: tag), URLQueryItem(name: "hidebroken", value: "true"),
                                URLQueryItem(name: "order", value: "votes"), URLQueryItem(name: "reverse", value: "true"),
                                URLQueryItem(name: "limit", value: "15")]
            guard let url = parts.url else { continue }
            group.enter()
            URLSession.shared.dataTask(with: radioBrowserRequest(url)) { data, response, _ in
                defer { group.leave() }
                guard let data = data, (response as? HTTPURLResponse)?.statusCode == 200,
                      let list = try? JSONDecoder().decode([RadioBrowserStation].self, from: data) else { return }
                lock.lock(); found += list; reached = true; lock.unlock()
            }.resume()
        }
        group.notify(queue: .main) {
            guard reached else { self.fetchRadioBrowser(servers: Array(servers.dropFirst())); return }
            // A server answered, so this week's check is done, even if nothing suitable came back.
            self.defaults.set(Date(), forKey: "radioBrowserFetched")
            var seen = Set<String>()
            var list: [Station] = []
            for r in found where r.lastcheckok != 0 && r.url_resolved.hasPrefix("http")
                && ["MP3", "AAC", "AAC+"].contains((r.codec ?? "").uppercased()) {
                let name = Self.tidy(r.name)
                guard name != "Live stream", seen.insert(name.lowercased()).inserted else { continue }
                list.append(Station(key: "rb-\(r.stationuuid)", name: name, id: r.url_resolved,
                                    mood: "Internet radio from Radio Browser", homepage: r.homepage))
            }
            guard !list.isEmpty else { return }
            self.radioBrowser = Array(list.prefix(60))
            self.defaults.set(try? JSONEncoder().encode(self.radioBrowser), forKey: "radioBrowserJSON")
        }
    }

    /// Radio Browser asks apps to say who they are.
    func radioBrowserRequest(_ url: URL) -> URLRequest {
        var request = URLRequest(url: url)
        request.setValue("StreamFM/\(appVersion)", forHTTPHeaderField: "User-Agent")
        return request
    }

    // MARK: Updates

    var appVersion: String { Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0" }

    static func isNewer(_ a: String, than b: String) -> Bool {
        let x = a.split(separator: ".").map { Int($0) ?? 0 }, y = b.split(separator: ".").map { Int($0) ?? 0 }
        for i in 0..<max(x.count, y.count) {
            let p = i < x.count ? x[i] : 0, q = i < y.count ? y[i] : 0
            if p != q { return p > q }
        }
        return false
    }

    @objc func checkForUpdatesFromMenu() { checkForUpdates(userInitiated: true) }

    @objc func installUpdateFromMenu() { if let u = availableUpdate { installUpdate(u) } }

    /// Runs the automatic update check if the last one that reached GitHub was a week or more ago.
    func weeklyUpdateCheck() {
        guard isDue(reachedKey: "lastUpdateCheck", triedKey: "updateCheckTried") else { return }
        defaults.set(Date(), forKey: "updateCheckTried")
        checkForUpdates(userInitiated: false)
    }

    /// Asks GitHub for the latest release and offers it if it is newer than this copy.
    func checkForUpdates(userInitiated: Bool) {
        var request = URLRequest(url: latestReleaseURL)
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        let mine = appVersion
        URLSession.shared.dataTask(with: request) { data, response, _ in
            var reached = false
            var found: Update?
            if let data = data, (response as? HTTPURLResponse)?.statusCode == 200,
               let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
               let tag = json["tag_name"] as? String {
                reached = true
                let version = tag.hasPrefix("v") ? String(tag.dropFirst()) : tag
                let assets = json["assets"] as? [[String: Any]] ?? []
                if Self.isNewer(version, than: mine),
                   let link = assets.first(where: { ($0["name"] as? String)?.hasSuffix(".dmg") == true })?["browser_download_url"] as? String,
                   let dmg = URL(string: link) {
                    found = Update(version: version, dmg: dmg)
                }
            }
            DispatchQueue.main.async {
                if reached { self.defaults.set(Date(), forKey: "lastUpdateCheck") }
                self.availableUpdate = found
                if let update = found {
                    let skipped = UserDefaults.standard.string(forKey: "skippedVersion") == update.version
                    if userInitiated || !skipped { self.offerUpdate(update) }
                } else if userInitiated {
                    let alert = NSAlert()
                    alert.messageText = reached ? "You're up to date" : "Couldn't check for updates"
                    alert.informativeText = reached
                        ? "StreamFM \(mine) is the latest version."
                        : "GitHub could not be reached. Check your internet connection and try again."
                    NSApp.activate(ignoringOtherApps: true)
                    alert.runModal()
                }
            }
        }.resume()
    }

    func offerUpdate(_ update: Update) {
        let alert = NSAlert()
        alert.messageText = "StreamFM \(update.version) is available"
        alert.informativeText = "You have version \(appVersion). Install the new version now? StreamFM will close and reopen in a few seconds."
        alert.addButton(withTitle: "Install Update")
        alert.addButton(withTitle: "Later")
        alert.addButton(withTitle: "Skip This Version")
        NSApp.activate(ignoringOtherApps: true)
        switch alert.runModal() {
        case .alertFirstButtonReturn: installUpdate(update)
        case .alertThirdButtonReturn: UserDefaults.standard.set(update.version, forKey: "skippedVersion")
        default: break
        }
    }

    /// Downloads the new DMG, unpacks the app from it while this copy keeps running,
    /// then swaps the two once this copy has quit and opens the new one.
    func installUpdate(_ update: Update) {
        guard !isUpdating else { return }
        isUpdating = true
        URLSession.shared.downloadTask(with: update.dmg) { file, response, _ in
            let fm = FileManager.default
            let dmg = fm.temporaryDirectory.appendingPathComponent("StreamFM-\(update.version).dmg")
            guard let file = file, (response as? HTTPURLResponse)?.statusCode == 200 else {
                DispatchQueue.main.async { self.updateFailed("The download did not finish.") }
                return
            }
            try? fm.removeItem(at: dmg)
            do { try fm.moveItem(at: file, to: dmg) } catch {
                DispatchQueue.main.async { self.updateFailed(error.localizedDescription) }
                return
            }

            let stage = fm.temporaryDirectory.appendingPathComponent("StreamFM-update-\(UUID().uuidString)")
            try? fm.createDirectory(at: stage, withIntermediateDirectories: true)
            let unpack = Process()
            unpack.executableURL = URL(fileURLWithPath: "/bin/sh")
            unpack.arguments = ["-c", """
                set -e
                MNT="$(mktemp -d)"
                hdiutil attach -nobrowse -readonly -mountpoint "$MNT" "$0" >/dev/null
                ditto "$MNT/StreamFM.app" "$1/StreamFM.app"
                hdiutil detach "$MNT" >/dev/null 2>&1 || hdiutil detach -force "$MNT" >/dev/null 2>&1 || true
                rm -f "$0"
                """, dmg.path, stage.path]
            try? unpack.run()
            unpack.waitUntilExit()
            let newApp = stage.appendingPathComponent("StreamFM.app/Contents/MacOS/StreamFM")
            guard unpack.terminationStatus == 0, fm.fileExists(atPath: newApp.path) else {
                DispatchQueue.main.async { self.updateFailed("The new version could not be unpacked.") }
                return
            }

            DispatchQueue.main.async {
                let current = self.originalBundleURL()
                let inPlace = !current.path.hasPrefix("/Volumes/") && !current.path.contains("/AppTranslocation/")
                let destination = inPlace ? current.path : "/Applications/StreamFM.app"
                let swap = Process()
                swap.executableURL = URL(fileURLWithPath: "/bin/sh")
                swap.arguments = ["-c", """
                    while kill -0 "$2" 2>/dev/null; do sleep 0.2; done
                    case "$1" in *.app) ;; *) exit 1 ;; esac
                    rm -rf "$1"
                    mv "$0/StreamFM.app" "$1"
                    case "$0" in */StreamFM-update-*) rm -rf "$0" ;; esac
                    open "$1"
                    """, stage.path, destination, String(ProcessInfo.processInfo.processIdentifier)]
                do { try swap.run() } catch {
                    self.updateFailed(error.localizedDescription)
                    return
                }
                NSApp.terminate(nil)
            }
        }.resume()
    }

    func updateFailed(_ reason: String) {
        isUpdating = false
        let alert = NSAlert()
        alert.messageText = "Couldn't install the update"
        alert.informativeText = "\(reason) You can download the new version from GitHub instead."
        alert.addButton(withTitle: "Open Download Page")
        alert.addButton(withTitle: "OK")
        NSApp.activate(ignoringOtherApps: true)
        if alert.runModal() == .alertFirstButtonReturn { NSWorkspace.shared.open(releasesPage) }
    }

    // MARK: Launch

    func applicationDidFinishLaunching(_ notification: Notification) {
        buildHiddenMainMenu()
        if offerMoveToApplications() { return }
        migrateFromClaudeFM()
        loadStations()
        refreshRadioBrowser(fetch: false)   // the saved list, so Surprise Me has it straight away
        applyDefaultStation()

        let config = WKWebViewConfiguration()
        config.mediaTypesRequiringUserActionForPlayback = []
        config.userContentController.add(self, name: "fm")

        webView = WKWebView(frame: NSRect(x: 0, y: 0, width: 480, height: 270), configuration: config)
        webView.navigationDelegate = self
        webView.uiDelegate = self
        webView.customUserAgent = "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.0 Safari/605.1.15"

        // The stream plays in a hidden window. It only appears if YouTube will not start by itself.
        window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 480, height: 270),
                          styleMask: [.titled, .closable],
                          backing: .buffered, defer: false)
        window.title = "Click play to start StreamFM"
        window.backgroundColor = .black
        window.isReleasedWhenClosed = false
        window.contentView = webView
        window.center()

        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        if let button = statusItem.button {
            button.target = self
            button.action = #selector(statusClicked)
            button.sendAction(on: [.leftMouseUp, .rightMouseUp])
        }
        updateIcon()
        updateTooltip()
        loadPlayer()

        // No timer runs in the background. The weekly checks happen when the app opens,
        // when the Mac wakes from sleep and when you open the menu, and each one only
        // goes online if a week has passed since it last did.
        DispatchQueue.main.asyncAfter(deadline: .now() + 10) { self.weeklyChecks() }
        NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didWakeNotification,
                                                          object: nil, queue: .main) { _ in
            // Give the Wi-Fi a moment to reconnect after waking.
            DispatchQueue.main.asyncAfter(deadline: .now() + 30) { self.weeklyChecks() }
        }
    }

    /// The update check, the station list and the Radio Browser list, each at most once a week.
    func weeklyChecks() {
        weeklyUpdateCheck()
        refreshStations()
        refreshRadioBrowser()
    }

    // MARK: Coming from Claude FM

    /// This app used to be called ClaudeFM. On the first launch, copy its settings across
    /// and offer to put the old app in the Bin so there are not two players in the menu bar.
    func migrateFromClaudeFM() {
        let defaults = UserDefaults.standard
        if defaults.bool(forKey: "checkedForClaudeFM") { return }
        defaults.set(true, forKey: "checkedForClaudeFM")

        if let old = UserDefaults(suiteName: "com.claudefm.player") {
            for key in ["stationKey", "videoID", "stationsJSON", "dontAskToMove"] where defaults.object(forKey: key) == nil {
                if let value = old.object(forKey: key) { defaults.set(value, forKey: key) }
            }
        }

        let fm = FileManager.default
        let oldApps = ["/Applications/ClaudeFM.app", NSHomeDirectory() + "/Applications/ClaudeFM.app"]
            .filter { fm.fileExists(atPath: $0) }
        guard !oldApps.isEmpty else { return }

        let alert = NSAlert()
        alert.messageText = "Claude FM is now StreamFM"
        alert.informativeText = "Your station and settings have come across. Move the old ClaudeFM app to the Bin?"
        alert.addButton(withTitle: "Move to Bin")
        alert.addButton(withTitle: "Keep It")
        NSApp.activate(ignoringOtherApps: true)
        guard alert.runModal() == .alertFirstButtonReturn else { return }

        for app in NSRunningApplication.runningApplications(withBundleIdentifier: "com.claudefm.player") { app.terminate() }
        for path in oldApps { try? fm.trashItem(at: URL(fileURLWithPath: path), resultingItemURL: nil) }
    }

    // MARK: Move to Applications

    /// Where the app really is. macOS runs apps opened from a download at a hidden,
    /// randomised copy (App Translocation), so ask it for the original location.
    func originalBundleURL() -> URL {
        let url = Bundle.main.bundleURL.resolvingSymlinksInPath()
        guard url.path.contains("/AppTranslocation/"),
              let handle = dlopen("/System/Library/Frameworks/Security.framework/Security", RTLD_LAZY),
              let symbol = dlsym(handle, "SecTranslocateCreateOriginalPathForURL") else { return url }
        typealias Original = @convention(c) (CFURL, UnsafeMutablePointer<Unmanaged<CFError>?>?) -> Unmanaged<CFURL>?
        let original = unsafeBitCast(symbol, to: Original.self)
        if let result = original(url as CFURL, nil)?.takeRetainedValue() { return result as URL }
        return url
    }

    /// If the app is not in /Applications, offer to put it there and reopen it from there.
    /// Returns true when the app is about to quit and reopen.
    func offerMoveToApplications() -> Bool {
        let current = originalBundleURL()
        let applications = URL(fileURLWithPath: "/Applications", isDirectory: true)
        if current.deletingLastPathComponent().standardizedFileURL.path == applications.path { return false }
        if UserDefaults.standard.bool(forKey: "dontAskToMove") { return false }

        let fromDisk = current.path.hasPrefix("/Volumes/")
        let alert = NSAlert()
        alert.messageText = "Move StreamFM to your Applications folder?"
        alert.informativeText = fromDisk
            ? "StreamFM is running from the disk image. Put it in Applications so it is there after you eject the disk."
            : "StreamFM is running from \(current.deletingLastPathComponent().path). Apps belong in Applications, where Spotlight and Launchpad find them."
        alert.addButton(withTitle: "Move to Applications")
        alert.addButton(withTitle: "Not Now")
        alert.showsSuppressionButton = true
        alert.suppressionButton?.title = "Don't ask again"
        NSApp.activate(ignoringOtherApps: true)
        let answer = alert.runModal()
        if alert.suppressionButton?.state == .on { UserDefaults.standard.set(true, forKey: "dontAskToMove") }
        guard answer == .alertFirstButtonReturn else { return false }

        let destination = applications.appendingPathComponent(current.lastPathComponent)
        let fm = FileManager.default
        do {
            if fm.fileExists(atPath: destination.path) { try fm.trashItem(at: destination, resultingItemURL: nil) }
            if fromDisk { try fm.copyItem(at: current, to: destination) }   // a disk image is read only
            else { try fm.moveItem(at: current, to: destination) }
        } catch {
            let failed = NSAlert()
            failed.messageText = "Could not move StreamFM"
            failed.informativeText = "Drag StreamFM into Applications in Finder instead.\n\n\(error.localizedDescription)"
            failed.runModal()
            return false
        }

        // Reopen from Applications once this copy has quit, and eject the disk image if it came from one.
        var script = "sleep 1; open \"$0\""
        var args = [destination.path]
        if fromDisk {
            let volume = "/" + current.pathComponents.dropFirst().prefix(2).joined(separator: "/")
            script += "; hdiutil detach \"$1\" >/dev/null 2>&1"
            args.append(volume)
        }
        let relaunch = Process()
        relaunch.executableURL = URL(fileURLWithPath: "/bin/sh")
        relaunch.arguments = ["-c", script] + args
        try? relaunch.run()
        NSApp.terminate(nil)
        return true
    }

    // MARK: Menu bar icon

    @objc func statusClicked() {
        let event = NSApp.currentEvent
        let wantsMenu = event?.type == .rightMouseUp || event?.modifierFlags.contains(.control) == true
        if wantsMenu {
            statusItem.menu = buildMenu()
            statusItem.button?.performClick(nil)
            statusItem.menu = nil
        } else {
            togglePlay()
        }
    }

    func updateIcon() {
        let name = isPlaying ? "waveform" : "radio"
        let image = NSImage(systemSymbolName: name, accessibilityDescription: isPlaying ? "StreamFM playing" : "StreamFM paused")
        image?.isTemplate = true
        statusItem.button?.image = image
    }

    func buildMenu() -> NSMenu {
        weeklyChecks()
        let menu = NSMenu()
        let now = NSMenuItem(title: (isPlaying ? "Playing: " : "Station: ") + stationName, action: nil, keyEquivalent: "")
        now.submenu = optionsMenu(for: stationKey, includePlay: false)
        menu.addItem(now)
        menu.addItem(item(isPlaying || wantsToPlay ? "Pause" : "Play", #selector(togglePlay)))
        menu.addItem(.separator())

        let stationsMenu = NSMenu()
        for station in stations { stationsMenu.addItem(stationEntry(station)) }
        if !soma.isEmpty {
            let somaMenu = NSMenu()
            for station in soma { somaMenu.addItem(stationEntry(station)) }
            let somaItem = NSMenuItem(title: "SomaFM", action: nil, keyEquivalent: "")
            somaItem.state = soma.contains { $0.key == stationKey } ? .on : .off
            somaItem.toolTip = "Listener supported internet radio from San Francisco, without adverts"
            somaItem.submenu = somaMenu
            stationsMenu.addItem(somaItem)
        }
        let favs = favourites
        if !favs.isEmpty {
            stationsMenu.addItem(.separator())
            let heading = NSMenuItem(title: "Favourites", action: nil, keyEquivalent: "")
            heading.isEnabled = false
            stationsMenu.addItem(heading)
            for station in favs { stationsMenu.addItem(stationEntry(station)) }
        }
        stationsMenu.addItem(.separator())
        let surprise = item("Surprise Me", #selector(surpriseMe))
        surprise.toolTip = "A random live focus or chill stream"
        stationsMenu.addItem(surprise)
        let shuffle = item("Shuffle Favourites", #selector(shuffleFavourites))
        shuffle.isEnabled = favs.contains { $0.key != stationKey && !excludedKeys.contains($0.key) }
        shuffle.toolTip = "A random one of your favourites"
        stationsMenu.addItem(shuffle)
        stationsMenu.addItem(item("Add Stream…", #selector(addStream)))
        if let last = defaults.string(forKey: "lastExcluded"), excludedKeys.contains(last) {
            stationsMenu.addItem(.separator())
            stationsMenu.addItem(item("Undo Removing \(name(of: last))", #selector(undoLastExclusion)))
        }
        if !excludedKeys.isEmpty {
            if defaults.string(forKey: "lastExcluded") == nil { stationsMenu.addItem(.separator()) }
            stationsMenu.addItem(item("Reset Random Choices", #selector(resetRandomChoices)))
        }
        let stationsItem = NSMenuItem(title: "Stations", action: nil, keyEquivalent: "")
        stationsItem.submenu = stationsMenu
        menu.addItem(stationsItem)

        menu.addItem(item("Reconnect Stream", #selector(reconnect)))
        if #available(macOS 13.0, *) {
            let login = item("Open at Login", #selector(toggleLogin))
            login.state = SMAppService.mainApp.status == .enabled ? .on : .off
            menu.addItem(login)
        }
        menu.addItem(.separator())
        if isUpdating {
            let busy = NSMenuItem(title: "Installing Update…", action: nil, keyEquivalent: "")
            busy.isEnabled = false
            menu.addItem(busy)
        } else if let update = availableUpdate {
            menu.addItem(item("Install Update \(update.version)…", #selector(installUpdateFromMenu)))
        } else {
            menu.addItem(item("Check for Updates…", #selector(checkForUpdatesFromMenu)))
        }
        let version = NSMenuItem(title: "Version \(appVersion)", action: nil, keyEquivalent: "")
        version.isEnabled = false
        menu.addItem(version)
        menu.addItem(item("Quit StreamFM", #selector(quit), key: "q"))
        return menu
    }

    func item(_ title: String, _ action: Selector, key: String = "") -> NSMenuItem {
        let i = NSMenuItem(title: title, action: action, keyEquivalent: key)
        i.target = self
        return i
    }

    // MARK: Playback

    func loadPlayer() {
        if let s = currentStation, s.isRadio {
            webView.loadHTMLString("<html></html>", baseURL: nil)
            startRadio(s, play: wantsToPlay)
            return
        }
        stopRadio()
        let html = """
        <!DOCTYPE html><html><head><meta name="viewport" content="width=device-width">
        <meta name="referrer" content="strict-origin-when-cross-origin">
        <style>html,body{margin:0;height:100%;background:#000;overflow:hidden}
        #p,iframe{border:0;width:100%;height:100%;display:block}</style></head>
        <body><div id="p"></div><script>
        var player, ready = false, want = false;
        function post(m){ try { webkit.messageHandlers.fm.postMessage(String(m)); } catch(e) {} }
        var tag = document.createElement('script');
        tag.src = 'https://www.youtube.com/iframe_api';
        document.head.appendChild(tag);
        function onYouTubeIframeAPIReady(){
          player = new YT.Player('p', {
            width: '100%', height: '100%', videoId: '\(videoID)',
            playerVars: { autoplay: 0, rel: 0, playsinline: 1, origin: location.origin },
            events: {
              onReady: function(){ ready = true; post('ready'); if (want) fmPlay(); },
              onStateChange: function(e){ post(e.data); if (e.data === 1) info(); },
              onError: function(e){ post('error ' + e.data); }
            }
          });
        }
        function fmPlay(){
          want = true;
          if (!ready) return;
          try { var d = player.getDuration(); if (d > 0) player.seekTo(d, true); } catch(e) {}
          player.unMute(); player.setVolume(100); player.playVideo();
        }
        function info(){ try { var d = player.getVideoData() || {}; post('info ' + JSON.stringify({ isLive: d.isLive, title: d.title })); } catch(e) {} }
        function fmPause(){ want = false; if (ready) player.pauseVideo(); }
        </script></body></html>
        """
        // YouTube asks embedding apps to identify themselves with an https origin.
        webView.loadHTMLString(html, baseURL: URL(string: "https://com.streamfm.player"))
    }

    @objc func togglePlay() { isPlaying || wantsToPlay ? pause() : play() }

    func play() {
        wantsToPlay = true
        if let s = currentStation, s.isRadio {
            startRadio(s, play: true)   // a fresh connection, so you hear what is on now
        } else {
            // Jumps to the live point, so after a pause you hear what is on now.
            webView.evaluateJavaScript("fmPlay()")
        }
        scheduleStartCheck()
    }

    // MARK: Internet radio

    /// Connects to a radio station. Nothing connects until you press play: a paused station
    /// has no player at all, and play always starts a fresh connection.
    func startRadio(_ s: Station, play: Bool) {
        stopRadio()
        guard play, let url = URL(string: s.id) else { return }
        let item = AVPlayerItem(url: url)
        let player = AVPlayer(playerItem: item)
        radioObservers = [
            player.observe(\.timeControlStatus) { [weak self] p, _ in
                DispatchQueue.main.async { self?.radioStatusChanged(p) }
            },
            item.observe(\.status) { [weak self] i, _ in
                DispatchQueue.main.async { if i.status == .failed { self?.stationFailed("error radio") } }
            },
        ]
        radioPlayer = player
        player.play()
    }

    func stopRadio() {
        radioRecovery?.cancel()
        radioRecovery = nil
        radioObservers.forEach { $0.invalidate() }
        radioObservers = []
        radioPlayer?.pause()
        radioPlayer = nil
    }

    func radioStatusChanged(_ player: AVPlayer) {
        guard player === radioPlayer else { return }
        guard player.timeControlStatus == .playing else {
            // The stream dropped or stalled while playing (pressing pause clears wantsToPlay first).
            // Show it as not playing, and reconnect if it has not come back by itself.
            if isPlaying && wantsToPlay {
                setPlaying(false)
                scheduleRadioRecovery()
            }
            return
        }
        radioRecovery?.cancel()
        radioRecovery = nil
        guard !isPlaying else { return }
        setPlaying(true)
        randomChoices = nil
        if let added = pendingStream {
            pendingStream = nil
            let name = added.name.isEmpty ? (URL(string: added.id)?.host ?? "Internet radio") : added.name
            myStreams = myStreams.filter { $0.key != added.key } + [Station(key: added.key, name: name, id: added.id, mood: nil)]
        }
        updateTooltip()
    }

    /// Gives a dropped radio stream 10 seconds to come back by itself, then connects again once.
    /// If that does not play either, the usual start check says the station isn't answering.
    func scheduleRadioRecovery() {
        radioRecovery?.cancel()
        let recovery = DispatchWorkItem { [weak self] in
            guard let self = self, self.wantsToPlay, !self.isPlaying,
                  let s = self.currentStation, s.isRadio else { return }
            self.startRadio(s, play: true)
            self.scheduleStartCheck()
        }
        radioRecovery = recovery
        DispatchQueue.main.asyncAfter(deadline: .now() + 10, execute: recovery)
    }

    func scheduleStartCheck() {
        startCheck?.cancel()
        let check = DispatchWorkItem { [weak self] in
            guard let self = self, self.wantsToPlay, !self.isPlaying else { return }
            if self.currentStation?.isRadio == true { self.stationFailed("error radio"); return }
            // YouTube would not start by itself: show the player so one click on it starts the music.
            NSApp.activate(ignoringOtherApps: true)
            self.window.makeKeyAndOrderFront(nil)
        }
        startCheck = check
        DispatchQueue.main.asyncAfter(deadline: .now() + (currentStation?.isRadio == true ? 15 : 8), execute: check)
    }

    func pause() {
        wantsToPlay = false
        startCheck?.cancel()
        stopRadio()   // disconnects too; play connects afresh to what is on now
        webView.evaluateJavaScript("fmPause()")
        setPlaying(false)
    }

    func setPlaying(_ playing: Bool) {
        isPlaying = playing
        if playing {
            wantsToPlay = true
            startCheck?.cancel()
            window.orderOut(nil)
            if activity == nil {
                // Stops macOS from napping the app while music plays.
                activity = ProcessInfo.processInfo.beginActivity(options: [.userInitiated], reason: "Playing StreamFM")
            }
        } else if let a = activity {
            ProcessInfo.processInfo.endActivity(a)
            activity = nil
        }
        updateIcon()
    }

    func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
        guard let body = message.body as? String else { return }
        switch body {
        case "1": setPlaying(true)                                  // playing
        case "2", "0": wantsToPlay = false; setPlaying(false)       // paused or ended
        case "ready": if wantsToPlay { webView.evaluateJavaScript("fmPlay()") }
        default:
            if body.hasPrefix("error") { stationFailed(body) }      // buffering and cued need nothing
            else if body.hasPrefix("info ") { received(info: String(body.dropFirst(5))) }
        }
    }

    @objc func reconnect() {
        let resume = wantsToPlay || isPlaying
        setPlaying(false)
        wantsToPlay = resume
        loadPlayer()
    }

    @objc func quit() { NSApp.terminate(nil) }

    @available(macOS 13.0, *)
    @objc func toggleLogin() {
        do {
            if SMAppService.mainApp.status == .enabled { try SMAppService.mainApp.unregister() }
            else { try SMAppService.mainApp.register() }
        } catch {
            let alert = NSAlert()
            alert.messageText = "Could not change Open at Login"
            alert.informativeText = "Add StreamFM in System Settings, General, Login Items instead."
            NSApp.activate(ignoringOtherApps: true)
            alert.runModal()
        }
    }

    /// Add any live YouTube stream. It is saved to Favourites once it plays live.
    @objc func addStream() {
        let alert = NSAlert()
        alert.messageText = "Add a live stream"
        alert.informativeText = "Paste the YouTube link of a 24/7 live stream, or the address of an internet radio stream, for focus or chill music. Leave the name empty to use the stream's own title."
        let box = NSView(frame: NSRect(x: 0, y: 0, width: 360, height: 56))
        let link = NSTextField(frame: NSRect(x: 0, y: 32, width: 360, height: 24))
        link.placeholderString = "https://www.youtube.com/watch?v=…"
        let label = NSTextField(frame: NSRect(x: 0, y: 0, width: 360, height: 24))
        label.placeholderString = "Name (optional)"
        box.addSubview(link)
        box.addSubview(label)
        alert.accessoryView = box
        alert.addButton(withTitle: "Add and Play")
        alert.addButton(withTitle: "Cancel")
        alert.window.initialFirstResponder = link
        NSApp.activate(ignoringOtherApps: true)
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        let typed = link.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        let radio = Self.extractID(typed) == nil && typed.range(of: "^https?://[^ ]+$", options: .regularExpression) != nil
        guard let id = radio ? typed : Self.extractID(typed) else {
            let bad = NSAlert()
            bad.messageText = "That doesn't look like a stream link"
            bad.informativeText = "Copy the address of a live stream on YouTube, or of an internet radio stream, and paste it in."
            bad.runModal()
            return
        }
        if let known = everyStation.first(where: { $0.id == id }) {
            if !isFavourite(known.key) { favouriteKeys = favouriteKeys + [known.key] }
            switchTo(known.key)
            return
        }
        // The key comes from the link itself, so the same stream always gets the same key.
        let key = "my-\(id)"
        pendingStream = Station(key: key, name: label.stringValue.trimmingCharacters(in: .whitespacesAndNewlines), id: id, mood: nil)
        myStreams = myStreams.filter { $0.key != key } + [pendingStream!]
        randomChoices = nil
        switchTo(key)
    }

    static func extractID(_ text: String) -> String? {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let pattern = "(?:v=|youtu\\.be/|/live/|/embed/)([A-Za-z0-9_-]{11})"
        if let r = try? NSRegularExpression(pattern: pattern),
           let m = r.firstMatch(in: t, range: NSRange(t.startIndex..., in: t)),
           let range = Range(m.range(at: 1), in: t) {
            return String(t[range])
        }
        return t.range(of: "^[A-Za-z0-9_-]{11}$", options: .regularExpression) != nil ? t : nil
    }

    // MARK: Links

    // Links that would leave the stream open in your browser instead.
    func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction,
                 decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
        if action.targetFrame?.isMainFrame == true && action.navigationType == .linkActivated {
            if let url = action.request.url { NSWorkspace.shared.open(url) }
            decisionHandler(.cancel)
            return
        }
        decisionHandler(.allow)
    }

    func webView(_ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration,
                 for action: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? {
        if let url = action.request.url { NSWorkspace.shared.open(url) }
        return nil
    }

    // Keyboard shortcuts for the Add Stream… and Rename… boxes (not shown, as there is no Dock icon).
    private func buildHiddenMainMenu() {
        let main = NSMenu()
        let editItem = NSMenuItem()
        let edit = NSMenu(title: "Edit")
        edit.addItem(withTitle: "Cut", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        edit.addItem(withTitle: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        edit.addItem(withTitle: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        edit.addItem(withTitle: "Select All", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        editItem.submenu = edit
        main.addItem(editItem)
        let winItem = NSMenuItem()
        let win = NSMenu(title: "Window")
        win.addItem(withTitle: "Close", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        winItem.submenu = win
        main.addItem(winItem)
        NSApp.mainMenu = main
    }
}

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.accessory)
app.run()
SWIFT

cat > "$APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>CFBundleName</key><string>$APP_NAME</string>
  <key>CFBundleDisplayName</key><string>StreamFM</string>
  <key>CFBundleExecutable</key><string>$APP_NAME</string>
  <key>CFBundleIdentifier</key><string>com.streamfm.player</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>$APP_VERSION</string>
  <key>CFBundleVersion</key><string>$APP_VERSION</string>
  <key>LSMinimumSystemVersion</key><string>12.0</string>
  <key>LSUIElement</key><true/>
  <key>NSAppTransportSecurity</key><dict><key>NSAllowsArbitraryLoadsForMedia</key><true/></dict>
  <key>NSPrincipalClass</key><string>NSApplication</string>
  <key>NSHighResolutionCapable</key><true/>
  <key>CFBundleIconFile</key><string>AppIcon</string>
</dict></plist>
PLIST

# Built in list of stations, used until the app fetches the latest list from GitHub.
if [ -f "$HERE/stations.json" ]; then cp "$HERE/stations.json" "$APP/Contents/Resources/stations.json"; fi

# App icon, made from art/AppIcon.png.
if [ -f "$HERE/art/AppIcon.png" ]; then
  ICONSET="$WORK/AppIcon.iconset"
  mkdir -p "$ICONSET"
  for SIZE in 16 32 128 256 512; do
    sips -z $SIZE $SIZE "$HERE/art/AppIcon.png" --out "$ICONSET/icon_${SIZE}x${SIZE}.png" >/dev/null
    DOUBLE=$((SIZE * 2))
    sips -z $DOUBLE $DOUBLE "$HERE/art/AppIcon.png" --out "$ICONSET/icon_${SIZE}x${SIZE}@2x.png" >/dev/null
  done
  iconutil -c icns "$ICONSET" -o "$APP/Contents/Resources/AppIcon.icns"
fi

echo "Compiling…"
# Built for Apple silicon Macs.
swiftc -O -target arm64-apple-macos12.0 "$WORK/main.swift" "$WORK/config.swift" \
  -o "$APP/Contents/MacOS/$APP_NAME" -framework Cocoa -framework WebKit -framework ServiceManagement
codesign --force --sign - "$APP" >/dev/null 2>&1 || true

# On GitHub (CI is set), only build: do not touch running copies or open the app.
if [ -z "${CI:-}" ]; then
  pkill -x "$APP_NAME" 2>/dev/null || true
  sleep 1
fi

mkdir -p "$DEST"
rm -rf "${DEST:?}/${APP_NAME:?}.app"
cp -R "$APP" "$DEST/"
echo "Done: $DEST/$APP_NAME.app"
if [ -z "${CI:-}" ]; then
  echo "Look for the radio icon in your menu bar. Click it to play or pause; right click for options."
  open "$DEST/$APP_NAME.app"
fi
