import Foundation

/// YouTube and YouTube Music playing in a browser, read through each browser's documented scripting
/// dictionary (Automation permission). Tab title and URL need nothing more; play state, progress and
/// controls additionally need the browser's "Allow JavaScript from Apple Events" setting.
/// Chromium browsers (Chrome, Brave, Edge, Arc) share Chrome's `execute javascript`; Safari uses `do JavaScript`.
enum BrowserMedia {
    /// Window reference (id when the browser reports one, otherwise 1-based position) and the tab: its id in
    /// Chromium browsers, its 1-based index in Safari.
    struct Tab: Equatable, Sendable {
        enum Window: Equatable, Sendable {
            case id(Int), name(String), position(Int)
            var key: String {
                switch self {
                case .id(let value): "id:\(value)"
                case .name(let value): "name:" + value
                case .position(let value): "position:\(value)"
                }
            }
        }
        enum ID: Equatable, Sendable { case number(Int), text(String) }
        var window: Window
        var index: Int
        var id: ID? = nil

        /// Stable text for the tab within its window: its id, or its index when the browser has none.
        var key: String {
            switch id {
            case .number(let value): "id:\(value)"
            case .text(let value): "id:" + value
            case nil: "index:\(index)"
            }
        }
    }

    struct Reading: Sendable, Equatable {
        var snapshot: MusicSnapshot?
        var tab: Tab?
        /// False when the browser refused page JavaScript.
        var javaScript: Bool
        var site: WebMediaSite?
    }

    /// Runs inside the page. Never throws; reads only the media element and the page's Media Session metadata.
    private static let probe = """
    (function(){try{var v=document.querySelector('video');var m=navigator.mediaSession&&navigator.mediaSession.metadata;\
    var a=null;if(m&&m.artwork&&m.artwork.length){a=m.artwork[m.artwork.length-1].src;}\
    return JSON.stringify({p:!!v&&!v.paused&&!v.ended,c:v?v.currentTime:null,d:v&&isFinite(v.duration)?v.duration:null,\
    t:m?m.title:null,ar:m?m.artist:null,al:m?m.album:null,art:a});}catch(e){return '';}})()
    """

    static func readScript(for player: MusicPlayer) -> String {
        let runProbe: String
        let title: String
        let keys: String
        let reference: String
        let selected: String
        switch player.family {
        case .safari:
            runProbe = "app.doJavaScript(probe, {in: tab})"
            title = "tab.name()"
            keys = "tabs.index()"
            selected = "win.currentTab.index()"
            reference = "const index = keys[i]; if (typeof index !== 'number') continue; const tabID = null;"
        default:
            runProbe = "tab.execute({javascript: probe})"
            title = "tab.title()"
            keys = "tabs.id()"
            selected = "win.activeTab.id()"
            reference = "const index = i + 1; const tabID = (typeof keys[i] === 'number' || typeof keys[i] === 'string') ? keys[i] : null;"
        }
        let filter = WebMediaURL.scriptPrefixes.map { "{url: {_beginsWith: \(javaScriptLiteral($0))}}" }.joined(separator: ", ")
        return """
        const app = Application('\(player.bundleID)');
        if (!app.running()) throw Error('NOVA_NOT_RUNNING');
        const pattern = /\(WebMediaURL.scriptPattern)/;
        const probe = \(javaScriptLiteral(probe));
        const filter = {_or: [\(filter)]};
        const items = []; let jsBlocked = false, found = false;
        const wins = app.windows();
        for (let w = 0; w < wins.length && !found && items.length < 8; w++) {
            const win = wins[w];
            // The browser filters its tabs; URLs of other tabs never reach Nova.
            let tabs, urls = [];
            try { tabs = win.tabs.whose(filter); urls = tabs.url(); } catch (e) { continue; }
            if (!Array.isArray(urls) || urls.length === 0) continue;
            let keys = []; try { keys = \(keys); } catch (e) {}
            let wid = null; try { wid = win.id(); } catch (e) {}
            // Only the selected tab's id or index; it decides which tab plays when page JavaScript is off.
            let selected = null; try { selected = \(selected); } catch (e) {}
            for (let i = 0; i < urls.length && items.length < 8; i++) {
                const url = urls[i];
                if (typeof url !== 'string' || !pattern.test(url)) continue;
                \(reference)
                const tab = tabs[i];
                let info = null;
                if (!jsBlocked) {
                    // The browser's refusal names JavaScript; any other failure (loading tab) only skips this probe.
                    try { const r = \(runProbe); if (r) info = JSON.parse(r); } catch (e) { if (/JavaScript/i.test(String(e && e.message))) jsBlocked = true; }
                }
                let name = ''; try { name = \(title) || ''; } catch (e) {}
                const active = selected !== null && (tabID !== null ? tabID === selected : index === selected);
                items.push({title: name, url: url, window: wid, position: w + 1, index: index, tab: tabID, active: active, info: info});
                if (info && info.p) { found = true; break; }
            }
        }
        JSON.stringify({items: items, js: !jsBlocked});
        """
    }

    static func controlScript(_ control: MusicControl, player: MusicPlayer, tab: Tab) -> String {
        let command: String
        switch control {
        case .playPause:
            command = "(function(){var v=document.querySelector('video');if(v){v.paused?v.play():v.pause();}})()"
        case .next:
            command = "(function(){var b=document.querySelector('ytmusic-player-bar .next-button, .ytp-next-button');if(b)b.click();})()"
        case .previous:
            command = "(function(){var b=document.querySelector('ytmusic-player-bar .previous-button');if(b){b.click();return;}var v=document.querySelector('video');if(v)v.currentTime=0;})()"
        case .seek(let seconds):
            let value = String(format: "%.2f", seconds.isFinite ? max(0, seconds) : 0)
            command = "(function(){var v=document.querySelector('video');if(v&&isFinite(v.duration)){v.currentTime=Math.min(\(value),v.duration);}})()"
        }
        let window: String = switch tab.window {
        case .id(let id): "app.windows.byId(\(id))"
        case .name(let id): "app.windows.byId(\(javaScriptLiteral(id)))"
        case .position(let position): "app.windows.at(\(max(0, position - 1)))"
        }
        let tabRef: String = switch tab.id {
        case .number(let id): "\(window).tabs.byId(\(id))"
        case .text(let id): "\(window).tabs.byId(\(javaScriptLiteral(id)))"
        case nil: "\(window).tabs.at(\(max(0, tab.index - 1)))"
        }
        let run = player.family == .safari
            ? "app.doJavaScript(js, {in: \(tabRef)})"
            : "\(tabRef).execute({javascript: js})"
        return """
        const app = Application('\(player.bundleID)');
        if (!app.running()) throw Error('NOVA_NOT_RUNNING');
        const js = \(javaScriptLiteral(command));
        try { \(run); } catch (e) { if (/JavaScript/i.test(String(e && e.message))) throw Error('NOVA_JS_BLOCKED'); throw e; }
        JSON.stringify({ok: true});
        """
    }

    private struct Payload: Decodable {
        struct Info: Decodable {
            var p: Bool?; var c: Double?; var d: Double?
            var t: String?; var ar: String?; var al: String?; var art: String?
            init(from decoder: any Decoder) throws {
                let c = try decoder.container(keyedBy: CodingKeys.self)
                p = try? c.decode(Bool.self, forKey: .p)
                self.c = try? c.decode(Double.self, forKey: .c)
                d = try? c.decode(Double.self, forKey: .d)
                t = try? c.decode(String.self, forKey: .t)
                ar = try? c.decode(String.self, forKey: .ar)
                al = try? c.decode(String.self, forKey: .al)
                art = try? c.decode(String.self, forKey: .art)
            }
            private enum CodingKeys: String, CodingKey { case p, c, d, t, ar, al, art }
        }
        struct Item: Decodable {
            var title: String?
            var url: String
            var window: Tab.Window?
            var position: Int
            var index: Int
            var tab: Tab.ID?
            var active = false
            var info: Info?
            private enum CodingKeys: String, CodingKey { case title, url, window, position, index, tab, active, info }
            init(from decoder: any Decoder) throws {
                let c = try decoder.container(keyedBy: CodingKeys.self)
                title = try? c.decode(String.self, forKey: .title)
                url = try c.decode(String.self, forKey: .url)
                if let id = try? c.decode(Int.self, forKey: .window) { window = .id(id) }
                else if let id = try? c.decode(String.self, forKey: .window), id.utf8.count <= 256 { window = .name(id) }
                position = try c.decode(Int.self, forKey: .position)
                index = try c.decode(Int.self, forKey: .index)
                if let id = try? c.decode(Int.self, forKey: .tab) { tab = .number(id) }
                else if let id = try? c.decode(String.self, forKey: .tab), !id.isEmpty, id.utf8.count <= 256 { tab = .text(id) }
                active = (try? c.decode(Bool.self, forKey: .active)) ?? false
                info = try? c.decode(Info.self, forKey: .info)
            }
        }
        var items: [Item]
        var js: Bool
    }

    /// Picks the playing tab: the one its page reports playing, otherwise (page JavaScript off) the tab whose
    /// title changed or that was selected most recently (`memory`, kept by the caller across reads).
    static func decode(_ data: Data, player: MusicPlayer, memory: inout WebMediaTabMemory, now: Date = Date()) throws -> Reading {
        guard data.count <= 256 * 1024 else { throw AutomationBridgeError.outputTooLarge }
        let payload: Payload
        do { payload = try JSONDecoder().decode(Payload.self, from: data) } catch { throw AutomationBridgeError.failed }
        func text(_ value: String?) -> String? {
            guard let value = value?.trimmingCharacters(in: .whitespacesAndNewlines), !value.isEmpty, value.utf8.count <= 4096 else { return nil }
            return value
        }
        struct Matched { var item: Payload.Item; var match: WebMediaMatch; var tab: Tab; var key: String; var title: String? }
        let matched = payload.items.compactMap { item -> Matched? in
            guard item.index > 0, item.position > 0, let match = WebMediaURL.match(item.url) else { return nil }
            let tab = Tab(window: item.window ?? .position(item.position), index: item.index,
                          id: player.family == .safari ? nil : item.tab)
            let key = WebMediaURL.tabKey(browser: player.bundleID, window: tab.window.key, tab: tab.key)
            return Matched(item: item, match: match, tab: tab, key: key,
                           title: text(item.info?.t) ?? text(item.title).map(WebMediaURL.cleanTitle))
        }
        let candidates = matched.map {
            WebMediaTabCandidate(key: $0.key, title: $0.title ?? "", playing: $0.item.info?.p, active: $0.item.active)
        }
        memory.observe(candidates, at: now)
        guard let chosen = memory.choose(candidates).map({ matched[$0] }), let title = chosen.title else {
            return Reading(snapshot: nil, tab: nil, javaScript: payload.js, site: nil)
        }
        let (item, match, tab) = (chosen.item, chosen.match, chosen.tab)
        func seconds(_ value: Double?) -> TimeInterval? {
            guard let value, value.isFinite, value >= 0, value < 86_400 else { return nil }
            return value
        }
        let pageArtwork = text(item.info?.art).flatMap(URL.init(string:)).flatMap { safeArtwork($0) ? $0 : nil }
        if let pageArtwork { memory.rememberArtwork(pageArtwork.absoluteString, title: title, key: chosen.key) }
        // Without a usable page artwork or thumbnail (YouTube Music outside `/watch`, page JavaScript off),
        // the artwork this tab last published, while it still shows that track.
        let thumbnail = match.videoID.flatMap(WebMediaURL.thumbnailURL(videoID:))
        // On YouTube the page artwork is only a thumbnail size that may not exist; the video's own thumbnail
        // always does. YouTube Music's page artwork is the square album cover, with the thumbnail behind it.
        let primaryPage = match.site == .youtube && thumbnail != nil ? nil : pageArtwork
        let artwork = primaryPage ?? thumbnail
            ?? (item.info == nil ? memory.artwork(key: chosen.key, title: title).flatMap(URL.init(string:)) : nil)
        let info = item.info
        // Chromium tab indexes are relative to the filtered set, so a Chromium tab is controlled only by its id.
        let addressable = player.family == .safari || item.tab != nil
        let track = WebMediaURL.trackIdentity(videoID: match.videoID, title: title, browser: player.bundleID,
                                              window: tab.window.key, tab: tab.key)
        let snapshot = MusicSnapshot(title: title, artist: text(info?.ar) ?? match.site.displayName, album: text(info?.al) ?? "",
                                     isPlaying: info?.p ?? false, artworkData: nil, artworkURL: artwork,
                                     artworkFallbackURL: primaryPage == nil ? nil : thumbnail,
                                     trackIdentifier: track, position: seconds(info?.c), duration: seconds(info?.d),
                                     canControl: payload.js && info != nil && addressable, sourceName: player.displayName)
        return Reading(snapshot: snapshot, tab: tab, javaScript: payload.js, site: match.site)
    }

    /// Page-provided artwork is fetched only from YouTube's own image hosts.
    private static func safeArtwork(_ url: URL) -> Bool {
        guard MusicArtworkStore.safeURL(url), let host = url.host?.lowercased() else { return false }
        return ["ytimg.com", "googleusercontent.com", "ggpht.com"].contains { host == $0 || host.hasSuffix("." + $0) }
    }

    static func javaScriptLiteral(_ value: String) -> String {
        let data = (try? JSONSerialization.data(withJSONObject: [value])) ?? Data("[\"\"]".utf8)
        let array = String(decoding: data, as: UTF8.self)
        return String(array.dropFirst().dropLast())
    }
}
