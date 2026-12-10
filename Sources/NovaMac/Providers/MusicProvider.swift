import AppKit
import Observation
import CoreGraphics
import OSLog

struct MusicSnapshot: Sendable, Equatable {
    let title: String
    let artist: String
    let album: String
    let isPlaying: Bool
    let artworkData: Data?
    let artworkURL: URL?
    /// Tried when `artworkURL` fails: a page's largest artwork (e.g. `maxresdefault`) may not exist, the
    /// video's own thumbnail always does.
    let artworkFallbackURL: URL?
    let trackIdentifier: String?
    /// Playback position when read and track length, both seconds; nil when the player did not report them.
    let position: TimeInterval?
    let duration: TimeInterval?
    let sampledAt: Date
    /// False when the player can be read but not controlled (browser without JavaScript from Apple Events).
    let canControl: Bool
    /// Where it plays when that is not the track's own app (e.g. "Chrome").
    let sourceName: String?
    init(title: String, artist: String, album: String, isPlaying: Bool, artworkData: Data?, artworkURL: URL?,
         artworkFallbackURL: URL? = nil, trackIdentifier: String? = nil,
         position: TimeInterval? = nil, duration: TimeInterval? = nil, sampledAt: Date = Date(), canControl: Bool = true, sourceName: String? = nil) {
        self.title = title; self.artist = artist; self.album = album; self.isPlaying = isPlaying
        self.artworkData = artworkData; self.artworkURL = artworkURL; self.artworkFallbackURL = artworkFallbackURL
        self.trackIdentifier = trackIdentifier
        self.position = position; self.duration = duration; self.sampledAt = sampledAt
        self.canControl = canControl; self.sourceName = sourceName
    }

    /// Position extrapolated from the last read while playing, clamped to the track.
    func position(at now: Date) -> TimeInterval? {
        guard let position else { return nil }
        let value = isPlaying ? position + max(0, now.timeIntervalSince(sampledAt)) : position
        return duration.map { min(value, $0) } ?? value
    }

    func with(artworkData: Data?) -> MusicSnapshot {
        MusicSnapshot(title: title, artist: artist, album: album, isPlaying: isPlaying, artworkData: artworkData, artworkURL: artworkURL,
                      artworkFallbackURL: artworkFallbackURL, trackIdentifier: trackIdentifier, position: position, duration: duration, sampledAt: sampledAt,
                      canControl: canControl, sourceName: sourceName)
    }

    /// The same track at a new position, read now (an optimistic seek).
    func seeked(to seconds: TimeInterval, at now: Date = Date()) -> MusicSnapshot {
        MusicSnapshot(title: title, artist: artist, album: album, isPlaying: isPlaying, artworkData: artworkData, artworkURL: artworkURL,
                      artworkFallbackURL: artworkFallbackURL, trackIdentifier: trackIdentifier, position: seconds, duration: duration, sampledAt: now,
                      canControl: canControl, sourceName: sourceName)
    }

    func sameTrack(as other: MusicSnapshot?) -> Bool {
        guard let other else { return false }
        if let a = trackIdentifier, let b = other.trackIdentifier { return a == b }
        return title == other.title && artist == other.artist
    }
}

/// An Apple Music user playlist, addressed by its persistent ID.
struct MusicPlaylist: Identifiable, Equatable, Sendable {
    let id: String
    let name: String
}

typealias MusicDictionaryValidator = @Sendable (String, [String], [String]) async -> Bool

/// Music state comes from three official sources:
/// - Spotify and Music post public distributed notifications on every play/track change; those fill the
///   snapshot immediately with no Automation access and keep a light "now playing" state without demand.
/// - Scripting (Automation) adds artwork, position and controls, and is the only way to read browsers.
/// - Browser polling runs only while a music surface is visible.
@MainActor @Observable final class MusicProvider {
    struct PlayerRow: Identifiable, Equatable {
        let player: MusicPlayer
        let status: MusicPlayerStatus
        let isRunning: Bool
        let isBusy: Bool
        var id: MusicPlayer { player }
    }

    private(set) var snapshot: MusicSnapshot?
    private(set) var artworkImage: CGImage?
    private(set) var status: ProviderAccessState = .disconnected
    /// The player the shown track comes from ("Spotify", "Apple Music", "YouTube · Chrome").
    private(set) var playerName = ""
    /// Installed players and their connection state, for the connections list.
    private(set) var rows: [PlayerRow] = []
    private(set) var activePlayer: MusicPlayer?
    /// The browser whose track is shown (or, with none shown, a running one) while its
    /// "Allow JavaScript from Apple Events" is off: readable, but without controls or page artwork.
    private(set) var javaScriptOffPlayer: MusicPlayer?
    /// Players that have a track now, in catalog order; the card offers a switch when there are several.
    private(set) var sources: [MusicPlayer] = []
    /// The player the user picked to follow; see `MusicTargetSelection.keeps` for when it lets go.
    private(set) var preferredPlayer: MusicPlayer?
    /// Apple Music user playlists (at most four), read only while the music tab shows Apple Music.
    private(set) var playlists: [MusicPlaylist] = []

    private struct Record {
        var status: MusicPlayerStatus = .unknown
        var snapshot: MusicSnapshot?
        var changedAt = Date.distantPast
        /// Last time it went from not playing to playing.
        var startedAt = Date.distantPast
        /// Last known play state. A transient read failure clears `snapshot` but not this, so the next good read
        /// does not count as a fresh start; only a reading (or the app quitting) changes it.
        var lastKnownPlaying = false
        var tab: BrowserMedia.Tab?
        var site: WebMediaSite?
        var lastScriptRead: Date?
        /// Browsers: recent media tabs, which pick the playing tab and keep its artwork without page JavaScript.
        var tabs = WebMediaTabMemory()
    }

    private static let log = Logger(subsystem: "com.limoncreatif.nova", category: "Music")
    /// A track starts playing: first play or a track change, once per track (a pause and resume
    /// of the same track stays quiet). Not called for what already plays when the source is set up.
    @ObservationIgnored var onTrackStarted: ((MusicSnapshot) -> Void)?
    @ObservationIgnored private var announcedTrack: String?
    @ObservationIgnored private var quietUntil = Date.distantPast
    @ObservationIgnored private let bridge: AutomationBridge
    @ObservationIgnored private let artworks: MusicArtworkStore
    @ObservationIgnored private let dictionaryValidator: MusicDictionaryValidator
    @ObservationIgnored private var source: MusicSource = .none
    @ObservationIgnored private var demand = false
    @ObservationIgnored private var revision = UUID()
    @ObservationIgnored private var records: [MusicPlayer: Record] = [:]
    @ObservationIgnored private var installed: [MusicPlayer: URL] = [:]
    @ObservationIgnored private var inFlight: Set<MusicPlayer> = []
    @ObservationIgnored private var requesting: Set<MusicPlayer> = []
    @ObservationIgnored private var verifiedTargets: Set<MusicPlayer> = []
    /// Automatic consent prompts already shown this launch; never more than one per native player, none for browsers.
    @ObservationIgnored private var autoAsked: Set<MusicPlayer> = []
    @ObservationIgnored private var pollingTask: Task<Void, Never>?
    @ObservationIgnored private var readTasks: [MusicPlayer: Task<Void, Never>] = [:]
    @ObservationIgnored private var artworkTask: Task<Void, Never>?
    /// The track the artwork belongs to (`artworkTrackKey`), its failed attempts, and whether it ended without artwork.
    @ObservationIgnored private var artworkTrack: String?
    @ObservationIgnored private var artworkAttempts = 0
    @ObservationIgnored private var artworkSettled = false
    /// The track whose missing artwork URL was already logged, so polls do not repeat it.
    @ObservationIgnored private var artworkMissLogged: String?
    @ObservationIgnored private var artworkRevision = UUID()
    @ObservationIgnored private var playbackObserver: PlaybackNotificationObserver?
    @ObservationIgnored private var workspaceTokens: [NSObjectProtocol] = []
    @ObservationIgnored private var playlistsReadAt = Date.distantPast
    @ObservationIgnored private var playlistTask: Task<Void, Never>?
    @ObservationIgnored private var siteNames: [MusicPlayer: String] = [:]
    @ObservationIgnored private var pickedAt = Date.distantPast
    @ObservationIgnored private var pickExpiryTask: Task<Void, Never>?
    @ObservationIgnored private var pickExpiryAt: Date?
    /// Seeks are coalesced: only the last target of a burst (held arrow key, VoiceOver steps) is sent.
    @ObservationIgnored private var seekTask: Task<Void, Never>?
    @ObservationIgnored private var seekingPlayer: MusicPlayer?
    @ObservationIgnored private var seekRevision = UUID()
    static let seekDebounce: Duration = .milliseconds(250)

    init(bridge: AutomationBridge = AutomationBridge(),
         dictionaryValidator: @escaping MusicDictionaryValidator = AutomationDictionary.supports,
         artworks: MusicArtworkStore = MusicArtworkStore()) {
        self.bridge = bridge
        self.dictionaryValidator = dictionaryValidator
        self.artworks = artworks
    }

    #if DEBUG
    /// Development gallery only: a disposable store shows a fixed track without Automation access.
    func galleryFixture(_ snapshot: MusicSnapshot?, artwork: CGImage?, javaScriptOff: MusicPlayer? = nil,
                        player: MusicPlayer? = nil, sources: [MusicPlayer] = [], playlists: [MusicPlaylist] = []) {
        stop()
        self.snapshot = snapshot; artworkImage = artwork
        status = snapshot == nil ? .disconnected : .ready
        javaScriptOffPlayer = javaScriptOff
        if let javaScriptOff { playerName = "YouTube Music · " + javaScriptOff.displayName }
        activePlayer = snapshot == nil ? nil : (player ?? javaScriptOff)
        if let player, javaScriptOff == nil, snapshot != nil { playerName = player.displayName }
        if let player, let snapshot { records[player] = Record(status: .ready, snapshot: snapshot) }
        self.sources = sources
        self.playlists = playlists
        if !playlists.isEmpty { playlistsReadAt = .distantFuture }
    }
    #endif

    // MARK: - Lifecycle

    /// `active` is presentation demand (a visible music surface). Notifications are observed regardless.
    func configure(source: MusicSource, active: Bool) {
        if source != self.source {
            reset()
            self.source = source
            // Launch and a source switch read what already plays; that is not a new track.
            quietUntil = Date().addingTimeInterval(4)
            if source == .none { tearDownObservers(); publish(); return }
            installObservers()
            refreshInstalled()
            primeNativePlayers()
            publish()
        }
        let wanted = active && source != .none
        guard wanted != demand || (wanted && pollingTask == nil) else { return }
        demand = wanted
        if demand { startPolling() } else { pollingTask?.cancel(); pollingTask = nil }
    }

    /// Re-reads every running player without prompting (e.g. when the connections list appears).
    func refresh() {
        guard source != .none else { return }
        refreshInstalled()
        for player in allowedPlayers where Self.isRunning(player) { scheduleRead(player, requestPermission: false) }
        publish()
    }

    /// Legacy single Connect action: asks the players that need consent and are running.
    func connect(source: MusicSource) {
        if source != self.source { configure(source: source, active: demand) }
        let targets = allowedPlayers.filter { Self.isRunning($0) && [.unknown, .permissionRequired].contains(records[$0]?.status ?? .unknown) }
        for player in targets { requestAccess(player) }
        if targets.isEmpty { refresh() }
    }

    /// Explicit user action: shows the system consent prompt for this player (it must be running).
    func requestAccess(_ player: MusicPlayer) {
        guard Self.isRunning(player) else { update(player) { $0.status = .notRunning }; return }
        requesting.insert(player)
        publish()
        scheduleRead(player, requestPermission: true)
    }

    /// Explicit user action: opens the player, waits for it, then asks for consent.
    func launchAndRequestAccess(_ player: MusicPlayer) {
        guard let url = installed[player] ?? Self.applicationURL(player) else { return }
        requesting.insert(player)
        publish()
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.activates = false
        NSWorkspace.shared.openApplication(at: url, configuration: configuration) { _, _ in }
        let token = revision
        Task { [weak self] in
            for _ in 0..<40 where !Self.isRunning(player) {
                do { try await Task.sleep(for: .milliseconds(250)) } catch { return }
            }
            // Give the app a moment to finish launching before it receives events.
            try? await Task.sleep(for: .seconds(1))
            guard let self, revision == token else { return }
            if Self.isRunning(player) { requestAccess(player) } else { requesting.remove(player); publish() }
        }
    }

    static func applicationURL(_ player: MusicPlayer) -> URL? {
        NSWorkspace.shared.urlForApplication(withBundleIdentifier: player.bundleID)
    }

    func openAutomationSettings() {
        guard let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Automation") else { return }
        NSWorkspace.shared.open(url)
    }

    func stop() {
        reset()
        source = .none
        demand = false
        tearDownObservers()
        status = .disconnected
        let artworks = self.artworks
        Task { await artworks.clear() }
    }

    private func reset() {
        revision = UUID()
        pollingTask?.cancel(); pollingTask = nil
        readTasks.values.forEach { $0.cancel() }; readTasks = [:]
        clearArtwork()
        records = [:]; inFlight = []; requesting = []; verifiedTargets = []
        snapshot = nil; activePlayer = nil; playerName = ""; javaScriptOffPlayer = nil
        sources = []; preferredPlayer = nil; siteNames = [:]
        pickedAt = .distantPast; pickExpiryTask?.cancel(); pickExpiryTask = nil; pickExpiryAt = nil
        seekTask?.cancel(); seekTask = nil; seekingPlayer = nil; seekRevision = UUID()
        playlistTask?.cancel(); playlistTask = nil; playlists = []; playlistsReadAt = .distantPast
    }

    // MARK: - Controls

    /// Playback commands run only in response to an explicit UI action.
    func control(_ control: MusicControl) {
        guard let player = activePlayer, let record = records[player] else { return }
        // A control tap is an explicit action: a player shown from notifications alone asks for access first.
        if !player.isBrowser, [.unknown, .permissionRequired].contains(record.status) { requestAccess(player); return }
        guard record.status == .ready else { return }
        // Checks come before any optimistic change.
        var tab: BrowserMedia.Tab?
        if player.isBrowser {
            guard record.snapshot?.canControl == true, let recordTab = record.tab else { return }
            tab = recordTab
        }
        func script(_ control: MusicControl) -> String {
            if let tab { BrowserMedia.controlScript(control, player: player, tab: tab) }
            else { Self.controlScript(control, target: player.bundleID) }
        }
        if case .seek(let seconds) = control {
            // The bar moves at once; the read after the command confirms it.
            guard let current = record.snapshot, current.canControl, let duration = current.duration, duration > 0 else { return }
            let target = MusicSeek.clamp(seconds, duration: duration)
            update(player) { $0.snapshot = current.seeked(to: target) }
            scheduleSeek(script(.seek(target)), player: player)
            return
        }
        let source = script(control)
        let token = revision, bridge = self.bridge
        Task { [weak self] in
            do {
                _ = try await bridge.execute(source: source, targetBundleID: player.bundleID, requestPermission: false)
                try? await Task.sleep(for: .milliseconds(350))
                guard let self, revision == token else { return }
                scheduleRead(player, requestPermission: false, force: true)
            } catch {
                guard let self, revision == token else { return }
                apply(error, to: player)
            }
        }
    }

    /// Sends only the last seek of a burst after a short pause; reads in between keep the optimistic position.
    private func scheduleSeek(_ source: String, player: MusicPlayer) {
        seekTask?.cancel()
        let seekToken = UUID()
        seekRevision = seekToken
        seekingPlayer = player
        let token = revision, bridge = self.bridge
        seekTask = Task { [weak self] in
            do { try await Task.sleep(for: Self.seekDebounce) } catch { return }
            var failure: Error?
            do {
                _ = try await bridge.execute(source: source, targetBundleID: player.bundleID, requestPermission: false)
                try? await Task.sleep(for: .milliseconds(350))
            } catch { failure = error }
            guard let self, revision == token, seekRevision == seekToken else { return }
            seekTask = nil; seekingPlayer = nil
            if let failure, Self.seekFailureChangesStatus(failure) {
                apply(failure, to: player)
                return
            }
            // A failed seek leaves the player usable; the read puts the bar back where the player really is.
            scheduleRead(player, requestPermission: false, force: true)
        }
    }

    /// A failed seek changes the player's state only when access is gone or the player quit.
    static func seekFailureChangesStatus(_ error: Error) -> Bool {
        switch error as? AutomationBridgeError {
        case .permissionRequired, .denied, .notRunning: true
        default: false
        }
    }

    /// While a seek waits to be sent, a read of the same track keeps the optimistic position.
    private func reconcilingSeek(_ value: MusicSnapshot?, for player: MusicPlayer) -> MusicSnapshot? {
        guard seekingPlayer == player, let value, let current = records[player]?.snapshot, value.sameTrack(as: current),
              let position = current.position(at: Date()) else { return value }
        return value.seeked(to: position)
    }

    static func controlScript(_ control: MusicControl, target: String) -> String {
        let command: String
        switch control {
        case .playPause: command = "app.playpause();"
        case .next: command = "app.nextTrack();"
        case .previous: command = "app.previousTrack();"
        // `player position` is read-write seconds in both Music's and Spotify's dictionaries.
        case .seek(let seconds): command = "app.playerPosition = \(String(format: "%.2f", seconds.isFinite ? max(0, seconds) : 0));"
        }
        return "const app=Application('\(target)'); if (!app.running()) throw Error('NOVA_NOT_RUNNING'); \(command) JSON.stringify({ok:true});"
    }

    /// The shown track can be moved: a controllable read with a known length from a player Nova may script.
    var canSeek: Bool {
        guard let player = activePlayer, let value = snapshot, value.canControl, (value.duration ?? 0) > 0 else { return false }
        return records[player]?.status == .ready
    }

    // MARK: - Sources and shortcuts

    /// Follow this player until it stops, even while another one plays.
    func follow(_ player: MusicPlayer) {
        guard sources.contains(player) else { return }
        preferredPlayer = player
        pickedAt = Date()
        publish()
    }

    /// "YouTube · Chrome" for a browser, the app name otherwise.
    func sourceName(_ player: MusicPlayer) -> String {
        player.isBrowser ? (siteNames[player] ?? "YouTube") + " · " + player.displayName : player.displayName
    }

    /// Brings the player's app forward (explicit tap).
    func openPlayer(_ player: MusicPlayer) {
        guard let url = installed[player] ?? Self.applicationURL(player) else { return }
        NSWorkspace.shared.openApplication(at: url, configuration: NSWorkspace.OpenConfiguration()) { _, _ in }
    }

    /// Reads Apple Music's user playlists while the music tab shows it; cached for a minute, never prompts.
    /// Private mode reads nothing: playlist names would say what the user listens to.
    func loadPlaylistsIfNeeded(isPrivate: Bool) {
        guard !isPrivate, activePlayer == .appleMusic, records[.appleMusic]?.status == .ready, playlistTask == nil,
              Date().timeIntervalSince(playlistsReadAt) > 60 else { return }
        let token = revision, bridge = self.bridge, validator = dictionaryValidator
        let bundleID = MusicPlayer.appleMusic.bundleID
        playlistTask = Task { [weak self] in
            let supported = await validator(bundleID, ["special kind", "smart"], ["play"])
            let data = supported ? try? await bridge.execute(source: Self.playlistsScript, targetBundleID: bundleID, requestPermission: false) : nil
            guard let self, revision == token else { return }
            playlistTask = nil
            // The shown player may have changed while reading.
            guard activePlayer == .appleMusic else { return }
            playlistsReadAt = Date()
            let value = data.flatMap { try? Self.decodePlaylists($0) } ?? []
            if playlists != value { playlists = value }
        }
    }

    /// Starts an Apple Music playlist (explicit tap).
    func play(_ playlist: MusicPlaylist) {
        guard records[.appleMusic]?.status == .ready else { return }
        let script = """
        const app=Application('\(MusicPlayer.appleMusic.bundleID)'); if (!app.running()) throw Error('NOVA_NOT_RUNNING');
        const found=app.userPlaylists.whose({persistentID: \(BrowserMedia.javaScriptLiteral(playlist.id))});
        if (found.length > 0) app.play(found[0]);
        JSON.stringify({ok: found.length > 0});
        """
        let token = revision, bridge = self.bridge
        Task { [weak self] in
            let data = try? await bridge.execute(source: script, targetBundleID: MusicPlayer.appleMusic.bundleID, requestPermission: false)
            let started = data.map(Self.decodeOK) ?? false
            try? await Task.sleep(for: .milliseconds(400))
            guard let self, revision == token else { return }
            // Follow Apple Music only when the playlist was found and started.
            if started { preferredPlayer = .appleMusic; pickedAt = Date() }
            scheduleRead(.appleMusic, requestPermission: false, force: true)
        }
    }

    /// Plain user playlists (not smart, not folders or the library), first four.
    static let playlistsScript = """
    const app=Application('com.apple.Music'); if (!app.running()) throw Error('NOVA_NOT_RUNNING');
    const lists=app.userPlaylists; const names=lists.name(); const ids=lists.persistentID();
    const kinds=lists.specialKind(); const smart=lists.smart(); const out=[];
    for (let i=0; i<names.length && out.length<4; i++) {
        if (kinds[i]!=='none' || smart[i]) continue;
        if (typeof names[i]==='string' && typeof ids[i]==='string') out.push({id: ids[i], name: names[i]});
    }
    JSON.stringify(out);
    """

    /// `{"ok": true}` from a control script; anything else is false.
    static func decodeOK(_ data: Data) -> Bool {
        struct Result: Decodable { let ok: Bool }
        guard data.count <= 1024 else { return false }
        return (try? JSONDecoder().decode(Result.self, from: data))?.ok == true
    }

    static func decodePlaylists(_ data: Data) throws -> [MusicPlaylist] {
        guard data.count <= 64 * 1024 else { throw AutomationBridgeError.outputTooLarge }
        struct Item: Decodable { let id: String; let name: String }
        let items = try JSONDecoder().decode([Item].self, from: data)
        return items.compactMap { item -> MusicPlaylist? in
            let name = item.name.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !name.isEmpty, name.utf8.count <= 512, !item.id.isEmpty, item.id.utf8.count <= 64 else { return nil }
            return MusicPlaylist(id: item.id, name: name)
        }.prefix(4).map { $0 }
    }

    // MARK: - Reading

    private var allowedPlayers: [MusicPlayer] {
        if let chosen = MusicPlayer(source: source) { return [chosen] }
        return source == .none ? [] : MusicPlayer.allCases
    }

    private func allows(_ player: MusicPlayer) -> Bool { allowedPlayers.contains(player) }

    static func isRunning(_ player: MusicPlayer) -> Bool {
        !NSRunningApplication.runningApplications(withBundleIdentifier: player.bundleID).isEmpty
    }

    private func refreshInstalled() {
        installed = MusicPlayer.allCases.reduce(into: [:]) { result, player in
            if let url = Self.applicationURL(player) { result[player] = url }
        }
    }

    /// One quiet read so surfaces open filled; never prompts.
    private func primeNativePlayers() {
        for player in allowedPlayers where player.family == .native && Self.isRunning(player) {
            scheduleRead(player, requestPermission: false)
        }
    }

    private func startPolling() {
        pollingTask?.cancel()
        let token = revision
        pollingTask = Task { [weak self] in
            while !Task.isCancelled {
                guard let self, revision == token, demand else { return }
                await pollOnce()
                let interval = pollInterval
                do { try await Task.sleep(for: .seconds(interval)) } catch { return }
            }
        }
    }

    /// Fast only while a browser tab plays (position and play state come from polling there); otherwise slow.
    private var pollInterval: Int {
        let browserPlaying = allowedPlayers.contains { $0.isBrowser && records[$0]?.snapshot?.isPlaying == true && Self.isRunning($0) }
        return browserPlaying ? 3 : 15
    }

    /// Runs only under presentation demand. Running browsers every round; native players only when
    /// notifications have not kept them fresh. Never prompts.
    private func pollOnce() async {
        for player in allowedPlayers {
            guard demand, !Task.isCancelled else { return }
            guard Self.isRunning(player) else {
                if records[player]?.status != .notRunning || records[player]?.snapshot != nil {
                    update(player) { $0 = Record(status: .notRunning) }
                }
                continue
            }
            if !player.isBrowser, let last = records[player]?.lastScriptRead,
               Date().timeIntervalSince(last) < 15, records[player]?.status == .ready { continue }
            guard !inFlight.contains(player) else { continue }
            scheduleRead(player, requestPermission: false)
            await readTasks[player]?.value
        }
    }

    /// The one automatic consent request per launch: native players only, on a real "playing" notification.
    /// Browsers ask only through the explicit allow action.
    private func claimAutoAsk(_ player: MusicPlayer) -> Bool {
        guard player.family == .native, !autoAsked.contains(player), Self.isRunning(player),
              [.unknown, .permissionRequired].contains(records[player]?.status ?? .unknown) else { return false }
        autoAsked.insert(player)
        return true
    }

    private func scheduleRead(_ player: MusicPlayer, requestPermission: Bool, force: Bool = false) {
        guard allows(player) || requestPermission || requesting.contains(player) else { return }
        if inFlight.contains(player) && !force && !requestPermission { return }
        // The pending seek ends with its own forced read.
        if seekingPlayer == player && !force && !requestPermission { return }
        inFlight.insert(player)
        let previous = readTasks[player]
        readTasks[player] = Task { [weak self] in
            await previous?.value
            await self?.read(player, requestPermission: requestPermission)
        }
    }

    private func read(_ player: MusicPlayer, requestPermission: Bool) async {
        let token = revision
        inFlight.insert(player)
        defer {
            if revision == token { inFlight.remove(player) }
        }
        do {
            if player.isBrowser {
                let data = try await bridge.execute(source: BrowserMedia.readScript(for: player), targetBundleID: player.bundleID,
                                                    requestPermission: requestPermission)
                guard revision == token else { return }
                var tabs = records[player]?.tabs ?? WebMediaTabMemory()
                let reading = try BrowserMedia.decode(data, player: player, memory: &tabs)
                let readSnapshot = reconcilingSeek(reading.snapshot, for: player)
                update(player) { record in
                    record.tabs = tabs
                    record.status = reading.javaScript ? .ready : .javaScriptOff
                    record.lastScriptRead = Date()
                    Self.store(readSnapshot, in: &record)
                    record.tab = reading.tab
                    record.site = reading.site
                }
            } else {
                if !verifiedTargets.contains(player) {
                    let supported = await dictionaryValidator(player.bundleID,
                        ["current track", "player state", "name", "artist", "album"],
                        ["playpause", "next track", "previous track"])
                    guard revision == token else { return }
                    guard supported else { throw AutomationBridgeError.notScriptable }
                    verifiedTargets.insert(player)
                }
                let data = try await bridge.execute(source: Self.readScript(target: player.bundleID, spotify: player == .spotify),
                                                    targetBundleID: player.bundleID, requestPermission: requestPermission)
                guard revision == token else { return }
                let value = reconcilingSeek(try Self.decode(data), for: player)
                update(player) { record in
                    record.status = .ready
                    record.lastScriptRead = Date()
                    Self.store(value, in: &record)
                }
            }
            requesting.remove(player)
        } catch {
            guard revision == token else { return }
            requesting.remove(player)
            apply(error, to: player)
        }
        publish()
    }

    private static func store(_ value: MusicSnapshot?, in record: inout Record) {
        let previous = record.snapshot
        if value?.isPlaying != previous?.isPlaying || !(value?.sameTrack(as: previous) ?? (previous == nil)) {
            record.changedAt = Date()
        }
        let isPlaying = value?.isPlaying == true
        record.startedAt = MusicTargetSelection.startedAt(previous: record.startedAt, wasPlaying: record.lastKnownPlaying,
                                                          isPlaying: isPlaying, now: Date())
        record.lastKnownPlaying = isPlaying
        record.snapshot = value
    }

    private func apply(_ error: Error, to player: MusicPlayer) {
        let bridgeError = error as? AutomationBridgeError
        if bridgeError == .cancelled { return }
        update(player) { record in
            switch bridgeError {
            case .notRunning: record = Record(status: .notRunning)
            case .permissionRequired: record.status = .permissionRequired
            case .denied: record.status = .denied
            case .javaScriptBlocked: record.status = .javaScriptOff
            case .notScriptable, .unavailable, .targetNotAllowed: record.status = .failed(.notScriptable)
            case .timedOut: record.status = .failed(.timeout)
            default: record.status = .failed(.unreadable)
            }
            // Browsers have no other source; native players keep notification data, which needs no access.
            if player.isBrowser && bridgeError != .javaScriptBlocked { record.snapshot = nil; record.tab = nil }
        }
    }

    private func update(_ player: MusicPlayer, _ change: (inout Record) -> Void) {
        var record = records[player] ?? Record()
        change(&record)
        records[player] = record
        publish()
    }

    // MARK: - Notifications

    private func installObservers() {
        guard playbackObserver == nil else { return }
        let observer = PlaybackNotificationObserver { [weak self] player, info in self?.received(info, from: player) }
        observer.start()
        playbackObserver = observer
        let center = NSWorkspace.shared.notificationCenter
        for (name, launched) in [(NSWorkspace.didLaunchApplicationNotification, true), (NSWorkspace.didTerminateApplicationNotification, false)] {
            workspaceTokens.append(center.addObserver(forName: name, object: nil, queue: .main) { [weak self] note in
                let bundleID = (note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication)?.bundleIdentifier
                guard let bundleID, let player = MusicPlayer(bundleID: bundleID) else { return }
                MainActor.assumeIsolated { self?.applicationChanged(player, launched: launched) }
            })
        }
    }

    private func tearDownObservers() {
        playbackObserver?.stop(); playbackObserver = nil
        workspaceTokens.forEach { NSWorkspace.shared.notificationCenter.removeObserver($0) }
        workspaceTokens = []
    }

    private func applicationChanged(_ player: MusicPlayer, launched: Bool) {
        guard source != .none else { return }
        if !launched {
            readTasks[player]?.cancel(); readTasks[player] = nil
            if records[player] != nil { update(player) { $0 = Record(status: .notRunning) } } else { publish() }
            return
        }
        refreshInstalled()
        if records[player]?.status == nil || records[player]?.status == .notRunning { update(player) { $0.status = .unknown } }
        guard allows(player), player.family == .native else { return }
        // The app needs a moment before it answers events. Quiet read: launching alone never prompts.
        let token = revision
        Task { [weak self] in
            try? await Task.sleep(for: .seconds(2))
            guard let self, revision == token, Self.isRunning(player) else { return }
            scheduleRead(player, requestPermission: false)
        }
    }

    private func received(_ info: PlayerNotificationInfo, from player: MusicPlayer) {
        guard allows(player) else { return }
        let previous = records[player]?.snapshot
        let now = Date()
        var value: MusicSnapshot?
        if info.hasTrack {
            let candidate = MusicSnapshot(title: info.title, artist: info.artist, album: info.album, isPlaying: info.state == .playing,
                                          artworkData: nil, artworkURL: nil, trackIdentifier: info.trackID,
                                          position: info.position, duration: info.duration, sampledAt: now)
            let same = candidate.sameTrack(as: previous)
            let position = info.position ?? (same ? previous?.position(at: now) : (info.state == .playing ? 0 : nil))
            value = MusicSnapshot(title: info.title, artist: info.artist, album: info.album, isPlaying: info.state == .playing,
                                  artworkData: same ? previous?.artworkData : nil, artworkURL: same ? previous?.artworkURL : nil,
                                  trackIdentifier: info.trackID ?? (same ? previous?.trackIdentifier : nil),
                                  position: position, duration: info.duration ?? (same ? previous?.duration : nil), sampledAt: now)
        }
        value = reconcilingSeek(value, for: player)
        let trackChanged = !(value?.sameTrack(as: previous) ?? (previous == nil))
        update(player) { record in
            if record.status == .notRunning { record.status = .unknown }
            Self.store(value, in: &record)
        }
        let ask = info.state == .playing && claimAutoAsk(player)
        let status = records[player]?.status ?? .unknown
        // Artwork and exact position come from scripting; only when access exists or the one automatic ask is due.
        if ask || (status == .ready && (trackChanged || player == .appleMusic && value?.position == nil)) || status == .unknown {
            scheduleRead(player, requestPermission: ask)
        }
    }

    // MARK: - Publishing

    private func publish() {
        let candidates = allowedPlayers.compactMap { player -> MusicCandidate? in
            guard let record = records[player], let value = record.snapshot else { return nil }
            return MusicCandidate(player: player, isPlaying: value.isPlaying, hasTrack: true,
                                  changedAt: record.changedAt, startedAt: record.startedAt)
        }
        let now = Date()
        if let preferred = preferredPlayer, !MusicTargetSelection.keeps(preferred, pickedAt: pickedAt, candidates, now: now) {
            preferredPlayer = nil
        }
        schedulePickExpiry(candidates)
        let chosen = MusicTargetSelection.choose(candidates, current: activePlayer, preferred: preferredPlayer, pickedAt: pickedAt, now: now)
        let newSources = candidates.map(\.player)
        if sources != newSources { sources = newSources }
        for player in newSources where player.isBrowser { siteNames[player] = records[player]?.site?.displayName }
        let previous = snapshot
        let previousPlayer = activePlayer
        activePlayer = chosen
        let value = chosen.flatMap { records[$0]?.snapshot }
        if let chosen, value != nil { playerName = sourceName(chosen) } else { playerName = "" }
        if chosen != .appleMusic, !playlists.isEmpty { playlists = []; playlistsReadAt = .distantPast }

        // Players not read yet (browsers without demand) do not decide the summary.
        let running = allowedPlayers.filter(Self.isRunning)
        var statuses: [MusicPlayer: MusicPlayerStatus] = [:]
        for player in running { if let known = records[player]?.status, known != .unknown { statuses[player] = known } }
        let newStatus: ProviderAccessState
        let javaScriptOff = chosen.flatMap { records[$0]?.status == .javaScriptOff ? $0 : nil }
            ?? (value == nil ? running.first { $0.isBrowser && records[$0]?.status == .javaScriptOff } : nil)
        if javaScriptOffPlayer != javaScriptOff { javaScriptOffPlayer = javaScriptOff }
        if source == .none { newStatus = .disconnected }
        else if let only = MusicPlayer(source: source), installed[only] == nil, !installed.isEmpty { newStatus = .notInstalled }
        else if value != nil { newStatus = .ready }
        else if statuses.isEmpty { newStatus = running.isEmpty ? .notRunning : (inFlight.isEmpty ? .disconnected : .connecting) }
        else { newStatus = MusicTargetSelection.overall(statuses, hasTrack: false) }

        // Keep rendered artwork data across reads of the same track.
        let shown = value.map { current in
            current.artworkData == nil && previousPlayer == chosen && current.sameTrack(as: previous)
                ? current.with(artworkData: previous?.artworkData) : current
        }
        if snapshot != shown { snapshot = shown }
        if status != newStatus { status = newStatus }
        updateArtwork(for: shown, player: chosen)
        announceIfStarted(shown, player: chosen)

        let newRows = MusicPlayer.allCases.filter { installed[$0] != nil }.map { player in
            let running = Self.isRunning(player)
            let status: MusicPlayerStatus = running ? (records[player]?.status ?? .unknown) : .notRunning
            return PlayerRow(player: player, status: status, isRunning: running,
                             isBusy: requesting.contains(player))
        }
        if rows != newRows { rows = newRows }
    }

    /// A paused pick lets go on its own after a while, even when no player event arrives.
    private func schedulePickExpiry(_ candidates: [MusicCandidate]) {
        guard let preferred = preferredPlayer, let picked = candidates.first(where: { $0.player == preferred }),
              let release = MusicTargetSelection.pickReleaseDate(picked, pickedAt: pickedAt) else {
            pickExpiryTask?.cancel(); pickExpiryTask = nil; pickExpiryAt = nil
            return
        }
        guard release != pickExpiryAt else { return }
        pickExpiryTask?.cancel()
        pickExpiryAt = release
        let token = revision
        let delay = max(0, release.timeIntervalSinceNow) + 0.5
        pickExpiryTask = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(delay)) } catch { return }
            guard let self, revision == token else { return }
            pickExpiryTask = nil; pickExpiryAt = nil
            publish()
        }
    }

    private func announceIfStarted(_ value: MusicSnapshot?, player: MusicPlayer?) {
        guard let value, let player, value.isPlaying else { return }
        let track = Self.artworkTrackKey(value, player: player)
        guard track != announcedTrack else { return }
        announcedTrack = track
        guard Date() >= quietUntil else { return }
        onTrackStarted?(value)
    }

    // MARK: - Artwork

    /// Artwork belongs to the track, not to its metadata: a browser refines the title or swaps the
    /// thumbnail for the page's own artwork while the same video plays, and that must not blank the image.
    static func artworkTrackKey(_ value: MusicSnapshot, player: MusicPlayer) -> String {
        player.rawValue + "\u{0}" + (value.trackIdentifier ?? value.title + "\u{0}" + value.artist)
    }

    private func clearArtwork() {
        artworkTask?.cancel(); artworkTask = nil; artworkTrack = nil; artworkImage = nil
        artworkAttempts = 0; artworkSettled = false; artworkRevision = UUID()
    }

    private func updateArtwork(for value: MusicSnapshot?, player: MusicPlayer?) {
        guard let value, let player else { clearArtwork(); return }
        let track = Self.artworkTrackKey(value, player: player)
        if artworkTrack != track {
            clearArtwork()
            artworkTrack = track
        }
        // Loaded, finished without artwork, or already fetching (or waiting to retry) for this track.
        if artworkImage != nil || artworkSettled || artworkTask != nil { return }
        // Apple Music artwork needs Automation; wait for a ready read rather than marking this track done.
        if player == .appleMusic && records[player]?.status != .ready {
            Self.log.debug("Artwork waits for Music access")
            return
        }
        if player != .appleMusic && value.artworkURL == nil {
            // Names only the player: a URL or title would say what is playing.
            if artworkMissLogged != track {
                artworkMissLogged = track
                Self.log.debug("No artwork URL from \(player.rawValue, privacy: .public)")
            }
            return
        }
        let artworkToken = artworkRevision, token = revision, bridge = self.bridge, artworks = self.artworks
        artworkTask = Task { [weak self] in
            do {
                var rendered: DecodedMusicArtwork?
                if player == .appleMusic {
                    let supported = await self?.dictionaryValidator(player.bundleID, ["raw data"], []) == true
                    guard !Task.isCancelled else { return }
                    guard supported else {
                        // No raw artwork in this Music: the track settles on its placeholder.
                        if let self, artworkRevision == artworkToken { artworkTask = nil; artworkSettled = true }
                        return
                    }
                    let payload = try await bridge.execute(source: MusicArtworkScripts.appleMusic(expected: value),
                                                           targetBundleID: player.bundleID, requestPermission: false)
                    if let data = try Self.decodeArtwork(payload) { rendered = try await artworks.fromData(data) }
                } else if let url = value.artworkURL {
                    do {
                        rendered = try await artworks.fromURL(url)
                    } catch let error as MusicArtworkError {
                        // Only the error case and the image host are logged; the path names what is playing.
                        Self.log.notice("Artwork \(String(describing: error), privacy: .public) from \(url.host ?? "?", privacy: .public)")
                        guard let fallback = value.artworkFallbackURL, fallback != url else { throw error }
                        rendered = try await artworks.fromURL(fallback)
                    }
                }
                guard !Task.isCancelled, let self, revision == token, artworkRevision == artworkToken else {
                    Self.log.debug("Artwork result dropped: superseded")
                    return
                }
                artworkTask = nil
                // Empty artwork (common right after an Apple Music track change) retries like a failure.
                guard let rendered else { retryArtwork(token: artworkToken); return }
                guard let current = snapshot, current.sameTrack(as: value) else {
                    Self.log.debug("Artwork result dropped: track changed")
                    return
                }
                artworkImage = rendered.image
                snapshot = current.with(artworkData: rendered.pngData)
                if var record = records[player], let stored = record.snapshot, stored.sameTrack(as: value) {
                    record.snapshot = stored.with(artworkData: rendered.pngData)
                    records[player] = record
                }
            } catch {
                guard !Task.isCancelled, let self, revision == token, artworkRevision == artworkToken else { return }
                // Optional artwork failure never erases valid metadata or changes the access state. Only the
                // error's type is logged: artwork URLs name what is playing.
                Self.log.notice("Artwork fetch failed: \(String(describing: type(of: error)), privacy: .public)")
                retryArtwork(token: artworkToken)
            }
        }
    }

    /// Clears the in-flight mark and tries again later with the newest snapshot (its artwork URL may have refined).
    private func retryArtwork(token artworkToken: UUID) {
        guard case .retry(let delay) = MusicArtworkStep.afterMiss(attempts: artworkAttempts) else {
            artworkTask = nil; artworkSettled = true; return
        }
        artworkAttempts += 1
        let token = revision
        artworkTask = Task { [weak self] in
            do { try await Task.sleep(for: delay) } catch { return }
            guard let self, revision == token, artworkRevision == artworkToken else { return }
            artworkTask = nil
            updateArtwork(for: snapshot, player: activePlayer)
        }
    }

    // MARK: - Native scripts

    static func decodeArtwork(_ data: Data) throws -> Data? {
        guard data.count <= 256 * 1024 else { throw AutomationBridgeError.outputTooLarge }
        let payload = try JSONDecoder().decode(MusicArtworkPayload.self, from: data)
        guard let encoded = payload.artworkBase64 else { return nil }
        guard encoded.utf8.count <= 174_764, let result = Data(base64Encoded: encoded), !result.isEmpty, result.count <= 128 * 1024 else { throw MusicArtworkError.oversized }
        return result
    }

    static func decode(_ data: Data) throws -> MusicSnapshot? {
        guard data.count <= 256 * 1024 else { throw AutomationBridgeError.outputTooLarge }
        guard let payload = try? JSONDecoder().decode(MusicPayload.self, from: data) else { throw AutomationBridgeError.failed }
        guard payload.hasTrack else { return nil }
        guard let title = payload.title, let artist = payload.artist, let album = payload.album,
              let isPlaying = payload.isPlaying,
              [title, artist, album].allSatisfy({ $0.utf8.count <= 4096 }) else { throw AutomationBridgeError.failed }
        let artworkURL: URL?
        if let value = payload.artworkURL, !value.isEmpty {
            if let url = URL(string: value), MusicArtworkStore.safeURL(url) { artworkURL = url } else { artworkURL = nil }
        } else { artworkURL = nil }
        func seconds(_ value: Double?) -> TimeInterval? {
            guard let value, value.isFinite, value >= 0, value < 86_400 else { return nil }
            return value
        }
        return MusicSnapshot(title: title, artist: artist, album: album, isPlaying: isPlaying,
                             artworkData: nil, artworkURL: artworkURL, trackIdentifier: payload.trackID.flatMap { $0.utf8.count <= 1024 ? $0 : nil },
                             position: seconds(payload.position), duration: seconds(payload.duration))
    }

    static func readScript(target: String, spotify: Bool) -> String {
        let artwork = spotify ? "try { artworkURL=track.artworkUrl(); } catch (_) {}" : ""
        return """
        const app=Application('\(target)');
        if (!app.running()) throw Error('NOVA_NOT_RUNNING');
        let result;
        try {
            const state=app.playerState();
            if (state==='stopped') { result={hasTrack:false}; }
            else {
                const track=app.currentTrack();
                const title=track.name(); const artist=track.artist(); const album=track.album();
                let artworkURL=null; \(artwork)
                let trackID=null; try { trackID=\(spotify ? "track.id()" : "track.persistentID()"); } catch (_) {}
                let position=null, duration=null;
                try { position=app.playerPosition(); } catch (_) {}
                try { duration=track.duration()\(spotify ? "/1000" : ""); } catch (_) {}
                result={hasTrack:true,title:title,artist:artist,album:album,isPlaying:state==='playing',artworkURL:artworkURL,trackID:trackID,position:position,duration:duration};
            }
        } catch (error) {
            if (error.errorNumber===-1728 || error.errorNumber===-1719) result={hasTrack:false};
            else throw error;
        }
        JSON.stringify(result);
        """
    }
}

/// Observes the players' public playback notifications. `.deliverImmediately` matters: by default Cocoa
/// suspends distributed notification delivery while the app is inactive, and Nova is almost never active.
@MainActor private final class PlaybackNotificationObserver: NSObject {
    private let handler: @MainActor @Sendable (MusicPlayer, PlayerNotificationInfo) -> Void

    init(handler: @escaping @MainActor @Sendable (MusicPlayer, PlayerNotificationInfo) -> Void) { self.handler = handler }

    func start() {
        for player in MusicPlayer.allCases {
            guard let name = player.playbackNotification else { continue }
            DistributedNotificationCenter.default().addObserver(self, selector: #selector(received(_:)), name: Notification.Name(name),
                                                                object: nil, suspensionBehavior: .deliverImmediately)
        }
    }

    func stop() { DistributedNotificationCenter.default().removeObserver(self) }

    @objc nonisolated private func received(_ notification: Notification) {
        guard let player = MusicPlayer.allCases.first(where: { $0.playbackNotification == notification.name.rawValue }),
              let info = PlayerNotificationInfo.parse(notification.userInfo, player: player) else { return }
        let handler = self.handler
        if Thread.isMainThread { MainActor.assumeIsolated { handler(player, info) } }
        else { Task { @MainActor in handler(player, info) } }
    }
}

private struct MusicPayload: Decodable {
    let hasTrack: Bool
    let title: String?
    let artist: String?
    let album: String?
    let isPlaying: Bool?
    let artworkURL: String?
    let trackID: String?
    let position: Double?
    let duration: Double?
    private enum CodingKeys: String, CodingKey { case hasTrack, title, artist, album, isPlaying, artworkURL, trackID, position, duration }
    init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        hasTrack = try c.decode(Bool.self, forKey: .hasTrack)
        title = try c.decodeIfPresent(String.self, forKey: .title)
        artist = try c.decodeIfPresent(String.self, forKey: .artist)
        album = try c.decodeIfPresent(String.self, forKey: .album)
        isPlaying = try c.decodeIfPresent(Bool.self, forKey: .isPlaying)
        artworkURL = try? c.decode(String.self, forKey: .artworkURL)
        trackID = try? c.decode(String.self, forKey: .trackID)
        position = try? c.decode(Double.self, forKey: .position)
        duration = try? c.decode(Double.self, forKey: .duration)
    }
}
private struct MusicArtworkPayload: Decodable { let artworkBase64: String? }
