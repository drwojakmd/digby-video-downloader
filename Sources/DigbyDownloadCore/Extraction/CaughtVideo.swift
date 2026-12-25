import Foundation

/// One video on a page, with every stream of it that was caught (the full stream, a whole file, single qualities).
/// People choose videos, not streams, so the same video is listed once.
public struct CaughtVideo: Sendable, Hashable, Identifiable {
    public var streams: [CaughtStream]
    public var id: String { streams[0].id }
    /// The stream to download: every quality first, then the sharpest and biggest.
    public var best: CaughtStream { CaughtStream.best(streams)! }
    public var duration: Double? { streams.compactMap(\.duration).first }
    public var maxHeight: Int? { streams.compactMap(\.maxHeight).max() }
    public var isAudio: Bool { streams.allSatisfy { $0.kind == .audio } }

    /// Groups streams into videos, in the order the page showed them.
    public static func group(_ list: [CaughtStream]) -> [CaughtVideo] {
        var out: [CaughtVideo] = []
        // Full streams first, so files and single qualities can join the video they belong to; the page's order is restored after.
        let order = list.enumerated().sorted { a, b in a.element.kind != b.element.kind ? a.element.kind < b.element.kind : a.offset < b.offset }
        for (_, s) in order {
            if let i = out.firstIndex(where: { v in v.streams.contains { same($0, s) } }) { out[i].streams.append(s); continue }
            // A single quality whose length isn't known, from the same service as a full stream: part of it, not a new video.
            if s.kind == .stream, s.duration == nil, let i = out.firstIndex(where: { $0.streams[0].kind == .adaptive && SiteKey.of($0.streams[0].url) == SiteKey.of(s.url) }) {
                out[i].streams.append(s); continue
            }
            out.append(CaughtVideo(streams: [s]))
        }
        func first(_ v: CaughtVideo) -> Int { v.streams.compactMap { s in list.firstIndex { $0.id == s.id } }.min() ?? .max }
        return out.sorted { first($0) < first($1) }
    }

    static func same(_ a: CaughtStream, _ b: CaughtStream) -> Bool {
        if (a.kind == .audio) != (b.kind == .audio) { return false }
        if let k = assetKey(a.url), k == assetKey(b.url) { return true }
        // Two full streams are two videos, even when equally long. Otherwise equal length means the same video in another form.
        if a.kind == .adaptive && b.kind == .adaptive { return false }
        if let x = a.duration, let y = b.duration { return abs(x - y) <= 0.25 }
        return false
    }

    /// The parts of an address that look like an identifier, joined ("…/9OEqGPnj…/high.mp4" and "…/9OEqGPnj….m3u8" match).
    /// All of them, because the first one is often the site's account number, shared by every video.
    static func assetKey(_ url: URL) -> String? {
        let ids = url.path.split(separator: "/").map { c -> String in
            let s = String(c); return s.lastIndex(of: ".").map { String(s[..<$0]) } ?? s
        }.filter { c in
            guard c.count >= 10, c.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-" || $0 == "_") }) else { return false }
            return c.contains(where: \.isNumber) && (c.count >= 16 || c.allSatisfy(\.isNumber))
        }
        return ids.isEmpty ? nil : (url.host ?? "") + "/" + ids.joined(separator: "/")
    }
}

extension CaughtStream {
    /// The length of a single-quality playlist: its pieces added up (nil for a live or partial list).
    public static func playlistDuration(_ text: String) -> Double? {
        guard text.contains("#EXT-X-ENDLIST") else { return nil }
        let total = text.split(whereSeparator: \.isNewline).filter { $0.hasPrefix("#EXTINF:") }
            .compactMap { Double($0.dropFirst(8).prefix { $0.isNumber || $0 == "." }) }.reduce(0, +)
        return total > 0 ? total : nil
    }
    /// The first quality listed in a full stream's playlist.
    public static func firstVariant(_ text: String, base: URL) -> URL? {
        let lines = text.split(whereSeparator: \.isNewline).map(String.init)
        guard let i = lines.firstIndex(where: { $0.hasPrefix("#EXT-X-STREAM-INF") }) else { return nil }
        return lines[(i + 1)...].first { !$0.hasPrefix("#") }.flatMap { URL(string: $0, relativeTo: base)?.absoluteURL }
    }
}

/// A quick look inside a stream before downloading it: its length and one picture, so you can recognise the video.
public struct StreamPeek: Sendable {
    var tools: EngineTools
    public init(tools: EngineTools = .managed) { self.tools = tools }

    public func duration(_ url: URL, headers: [String: String]) async -> Double? {
        await FormatInspector(ffprobe: tools.ffprobe).probe(url, headers: headers)?.duration
    }
    /// A small JPEG from about a second in (many videos open on black).
    public func picture(_ url: URL, headers: [String: String]) async -> Data? {
        let out = FileManager.default.temporaryDirectory.appendingPathComponent("digby-peek-\(UUID().uuidString).jpg")
        defer { try? FileManager.default.removeItem(at: out) }
        for at in ["1", "0"] {
            var handle: RunningProcess?
            let timer = DispatchWorkItem { handle?.cancel(grace: 1) }
            DispatchQueue.global().asyncAfter(deadline: .now() + 15, execute: timer)
            defer { timer.cancel() }
            _ = try? await ProcessRunner.run(tools.ffmpeg, ["-v", "error", "-nostdin", "-y", "-ss", at] + SystemNetwork.ffmpegNetworkOptions
                + FormatInspector.headerOptions(headers) + ["-i", url.absoluteString, "-frames:v", "1", "-vf", "scale=320:-2", out.path],
                environment: SystemNetwork.ffmpegEnvironment, started: { handle = $0 })
            if let d = try? Data(contentsOf: out), !d.isEmpty { return d }
        }
        return nil
    }
}
