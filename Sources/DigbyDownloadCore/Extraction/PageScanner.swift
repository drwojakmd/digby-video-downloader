import Foundation

/// Digby's own look at a page the engine doesn't recognise: finds the media an ordinary page plainly offers
/// (a `<video>` or `<audio>` tag, social-card video tags, structured data, a player embedded from a known site,
/// or a stream address in the page's scripts) so the engine can read that instead. Reads public HTML only:
/// no sign-in, no scripts run, nothing protected.
public enum PageScanner {
    public struct Candidate: Sendable, Hashable {
        public enum Source: Int, Sendable, Hashable, Comparable {
            case metaTag = 0, structuredData, mediaTag, embed, scriptText
            public static func < (a: Source, b: Source) -> Bool { a.rawValue < b.rawValue }
        }
        public var url: URL
        public var source: Source
    }

    /// Pages whose players come from these hosts are handed to the engine as embeds.
    static let embedHosts = ["youtube.com/embed/", "youtube-nocookie.com/embed/", "player.vimeo.com/video/", "dailymotion.com/embed/",
                             "geo.dailymotion.com/player", "players.brightcove.net/", "fast.wistia.net/embed/", "fast.wistia.com/embed/",
                             "cdnapisec.kaltura.com/", "player.twitch.tv/", "streamable.com/e/", "w.soundcloud.com/player",
                             "bandcamp.com/EmbeddedPlayer", "facebook.com/plugins/video", "jwplayer.com/players/", "cdn.jwplayer.com/",
                             "rumble.com/embed/", "loom.com/embed/", "vidyard.com/", "embed.ted.com/", "archive.org/embed/",
                             "spotify.com/embed/", "open.spotify.com/embed", "mixcloud.com/widget", "tiktok.com/embed", "bilibili.com/blackboard",
                             "player.bilibili.com/", "ok.ru/videoembed", "vk.com/video_ext", "rutube.ru/play/embed", "embed.music.apple.com"]
    static let mediaExtensions = ["m3u8", "mpd", "mp4", "m4v", "webm", "mov", "mp3", "m4a", "ogg", "oga", "ogv", "opus", "flac", "wav"]

    /// Media found in a page's HTML, best first, without duplicates.
    public static func scan(html: String, base: URL) -> [Candidate] {
        var found: [Candidate] = []
        func add(_ raw: String, _ s: Candidate.Source) {
            let t = decode(raw).trimmingCharacters(in: .whitespacesAndNewlines)
            guard !t.isEmpty, !t.hasPrefix("data:"), !t.hasPrefix("blob:"), !t.hasPrefix("javascript:"),
                  let u = URL(string: t.hasPrefix("//") ? "\(base.scheme ?? "https"):\(t)" : t, relativeTo: base)?.absoluteURL,
                  let scheme = u.scheme?.lowercased(), scheme == "http" || scheme == "https", u != base,
                  !found.contains(where: { $0.url == u }) else { return }
            found.append(Candidate(url: u, source: s))
        }
        // <meta property="og:video" content="…"> and friends (either attribute order).
        for (_, attrs) in tags(html, "meta") {
            let key = (attrs["property"] ?? attrs["name"] ?? attrs["itemprop"] ?? "").lowercased()
            guard let c = attrs["content"] else { continue }
            if ["og:video", "og:video:url", "og:video:secure_url", "twitter:player:stream", "contenturl", "og:audio", "og:audio:secure_url"].contains(key) {
                add(c, .metaTag)
            } else if ["twitter:player", "embedurl"].contains(key), isEmbed(c) || hasMediaExtension(c) { add(c, .embed) }
        }
        // JSON-LD VideoObject / AudioObject.
        for m in matches(html, #""(?:contentUrl|contentURL)"\s*:\s*"([^"]+)""#) { add(m.replacingOccurrences(of: "\\/", with: "/"), .structuredData) }
        for m in matches(html, #""embedUrl"\s*:\s*"([^"]+)""#) { add(m.replacingOccurrences(of: "\\/", with: "/"), .embed) }
        // <video src>, <audio src>, <source src>, and lazy-loading data-src.
        for name in ["video", "audio", "source"] {
            for (_, attrs) in tags(html, name) {
                for k in ["src", "data-src", "data-video-src", "data-hls", "data-mp4"] { if let v = attrs[k] { add(v, .mediaTag) } }
            }
        }
        // Players embedded from known sites.
        for name in ["iframe", "embed"] {
            for (_, attrs) in tags(html, name) {
                if let v = attrs["src"] ?? attrs["data-src"], isEmbed(v) { add(v, .embed) }
            }
        }
        // Stream addresses written into scripts (players configured in JavaScript).
        let ext = mediaExtensions.joined(separator: "|")
        for m in matches(html, #"(https?:(?:\\?/){2}[^\s"'<>()\\]+?\.(?:"# + ext + #")(?:\?[^\s"'<>()\\]*)?)(?=["'\s<>\\)])"#) {
            add(m.replacingOccurrences(of: "\\/", with: "/"), .scriptText)
        }
        // Best first: what the page says about itself, then tags, embeds, scripts; streams and full files before others.
        return found.enumerated().sorted { a, b in
            if a.element.source != b.element.source { return a.element.source < b.element.source }
            return a.offset < b.offset
        }.map(\.element).filter { !isJunk($0.url) }
    }

    static func isEmbed(_ s: String) -> Bool { let l = s.lowercased(); return embedHosts.contains { l.contains($0.lowercased()) } }
    static func hasMediaExtension(_ s: String) -> Bool {
        let p = (URL(string: s)?.path ?? s).lowercased()
        return mediaExtensions.contains { p.hasSuffix("." + $0) }
    }
    /// Advertising, tracking and tiny UI clips are not "the video on the page".
    static func isJunk(_ u: URL) -> Bool {
        let l = u.absoluteString.lowercased()
        return ["doubleclick", "googlesyndication", "/ads/", "adserver", "imasdk", "analytics", "pixel", "beacon", "preroll", "vast"]
            .contains { l.contains($0) } || CaughtStream.classify(u) == nil && !isEmbed(l) && !hasMediaExtension(l)
            && !(l.contains("contenturl") || l.contains("/video") || l.contains("/embed") || l.contains("/player"))
    }

    // MARK: tiny HTML reading (attributes only; no scripts run)

    static func tags(_ html: String, _ name: String) -> [(String, [String: String])] {
        matches(html, "<\(name)\\b([^>]*)>", options: [.caseInsensitive]).map { (name, attributes($0)) }
    }
    static func attributes(_ s: String) -> [String: String] {
        var d: [String: String] = [:]
        guard let re = try? NSRegularExpression(pattern: #"([A-Za-z_:][-A-Za-z0-9_:.]*)\s*=\s*(?:"([^"]*)"|'([^']*)'|([^\s"'>]+))"#) else { return d }
        for m in re.matches(in: s, range: NSRange(s.startIndex..., in: s)) {
            guard let k = Range(m.range(at: 1), in: s) else { continue }
            let v = [2, 3, 4].compactMap { Range(m.range(at: $0), in: s) }.first.map { String(s[$0]) } ?? ""
            d[s[k].lowercased()] = d[s[k].lowercased()] ?? v
        }
        return d
    }
    static func matches(_ s: String, _ pattern: String, options: NSRegularExpression.Options = []) -> [String] {
        guard let re = try? NSRegularExpression(pattern: pattern, options: options) else { return [] }
        return re.matches(in: s, range: NSRange(s.startIndex..., in: s)).compactMap { Range($0.range(at: 1), in: s).map { String(s[$0]) } }
    }
    static func decode(_ s: String) -> String {
        var s = s
        // Numeric character references (&#39; &#x27; &#x26BD;).
        if let re = try? NSRegularExpression(pattern: "&#(x?)([0-9A-Fa-f]+);") {
            for m in re.matches(in: s, range: NSRange(s.startIndex..., in: s)).reversed() {
                guard let r = Range(m.range, in: s), let hx = Range(m.range(at: 1), in: s), let n = Range(m.range(at: 2), in: s),
                      let v = UInt32(s[n], radix: s[hx].isEmpty ? 10 : 16), let u = Unicode.Scalar(v) else { continue }
                s.replaceSubrange(r, with: String(Character(u)))
            }
        }
        return s.replacingOccurrences(of: "&amp;", with: "&").replacingOccurrences(of: "&#38;", with: "&")
            .replacingOccurrences(of: "&quot;", with: "\"").replacingOccurrences(of: "&#x2F;", with: "/").replacingOccurrences(of: "&lt;", with: "<").replacingOccurrences(of: "&gt;", with: ">")
    }

    /// A link to a specific page that the site redirected to its home page: whatever plays there isn't what was asked for.
    public static func redirectedHome(from original: URL, to final: URL) -> Bool {
        let o = original.path.trimmingCharacters(in: CharacterSet(charactersIn: "/")), f = final.path.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        return !o.isEmpty && (f.isEmpty || ["home", "index.html", "en", "de", "fr", "es"].contains(f.lowercased()))
    }

    /// The page's own title, for naming what the scanner found.
    public static func title(html: String) -> String? {
        for (_, a) in tags(html, "meta") where ["og:title", "twitter:title"].contains((a["property"] ?? a["name"] ?? "").lowercased()) {
            if let c = a["content"], !c.isEmpty { return decode(c) }
        }
        return matches(html, #"<title[^>]*>([^<]+)</title>"#, options: [.caseInsensitive]).first
            .map { decode($0).trimmingCharacters(in: .whitespacesAndNewlines) }.flatMap { $0.isEmpty ? nil : $0 }
    }

    /// Fetches a page's HTML the way a browser would (system network settings, no cookies), up to 4 MB.
    public static func fetch(_ url: URL, timeout: TimeInterval = 20) async -> (html: String, finalURL: URL)? {
        var req = URLRequest(url: url, timeoutInterval: timeout)
        req.setValue("Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.0 Safari/605.1.15", forHTTPHeaderField: "User-Agent")
        req.setValue("text/html,application/xhtml+xml,*/*;q=0.8", forHTTPHeaderField: "Accept")
        req.httpShouldHandleCookies = false
        let cfg = URLSessionConfiguration.ephemeral
        cfg.httpCookieStorage = nil
        guard let (d, r) = try? await URLSession(configuration: cfg).data(for: req), let h = r as? HTTPURLResponse,
              (200..<300).contains(h.statusCode), (h.value(forHTTPHeaderField: "Content-Type") ?? "text/html").lowercased().contains("html") else { return nil }
        return (String(decoding: d.prefix(4 << 20), as: UTF8.self), h.url ?? url)
    }
}
