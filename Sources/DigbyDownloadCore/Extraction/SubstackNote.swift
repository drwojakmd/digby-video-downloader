import Foundation

/// Substack Notes. A note's page also loads the videos of other notes around it, so playing the page can catch
/// the wrong one. Substack's public note data names the note's own video, so Digby asks for exactly that.
public enum SubstackNote {
    public struct Video: Sendable, Hashable {
        public var uploadID: String
        public var duration: Double?
        public var width: Int?, height: Int?
    }
    public struct Note: Sendable, Hashable {
        public var author: String?
        public var body: String?
        public var date: Date?
        public var videos: [Video]
    }

    /// The note's number in a link such as substack.com/@author/note/c-123456 (nil: not a note).
    public static func noteID(_ url: URL) -> String? {
        guard let host = url.host?.lowercased(), host == "substack.com" || host.hasSuffix(".substack.com") else { return nil }
        let parts = url.path.split(separator: "/").map(String.init)
        guard let i = parts.firstIndex(of: "note"), i + 1 < parts.count, parts[i + 1].hasPrefix("c-") else { return nil }
        let id = String(parts[i + 1].dropFirst(2))
        return !id.isEmpty && id.allSatisfy { $0.isASCII && $0.isNumber } ? id : nil
    }

    /// Reads Substack's answer for one note. Nil when it isn't the expected shape.
    public static func parse(_ data: Data) -> Note? {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let item = root["item"] as? [String: Any], let c = item["comment"] as? [String: Any] else { return nil }
        var videos: [Video] = []
        // Only this note's own attachments (including a note or post it quotes): never the replies or the feed.
        func look(_ v: Any) {
            if let a = v as? [Any] { a.forEach(look); return }
            guard let d = v as? [String: Any] else { return }
            if let id = d["id"] as? String, d["media_type"] as? String == "video", UUID(uuidString: id) != nil {
                if !videos.contains(where: { $0.uploadID == id }) {
                    videos.append(Video(uploadID: id, duration: YtDlpDecoder.num(d["duration"]), width: YtDlpDecoder.int(d["width"]), height: YtDlpDecoder.int(d["height"])))
                }
                return
            }
            for k in d.keys.sorted() { look(d[k]!) }
        }
        look(c["attachments"] ?? [])
        let iso = ISO8601DateFormatter(); iso.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return Note(author: c["name"] as? String, body: c["body"] as? String, date: (c["date"] as? String).flatMap(iso.date(from:)), videos: videos)
    }

    /// Substack's own address for a video. It leads to a freshly signed stream each time, so it never goes stale.
    public static func streamURL(_ v: Video) -> URL { URL(string: "https://substack.com/api/v1/video/upload/\(v.uploadID)/src?type=hls")! }

    /// The same video as one complete file.
    public static func fileURL(_ v: Video) -> URL { URL(string: "https://substack.com/api/v1/video/upload/\(v.uploadID)/src?type=mp4")! }

    /// "Author Name - The first words of the note…", so files from one author can be told apart.
    public static func title(_ n: Note, index: Int? = nil) -> String {
        let words = (n.body ?? "").split(whereSeparator: \.isWhitespace).joined(separator: " ")
        let short = words.count <= 80 ? words : (words.prefix(80).split(separator: " ").dropLast().joined(separator: " ") + "…")
        let base = [n.author, short.isEmpty ? nil : short].compactMap { $0 }.joined(separator: " - ")
        return (base.isEmpty ? "Substack note" : base) + (index.map { " (video \($0 + 1))" } ?? "")
    }

    static func fetch(_ id: String) async -> Note? {
        var req = URLRequest(url: URL(string: "https://substack.com/api/v1/reader/comment/\(id)")!, timeoutInterval: 20)
        req.setValue("application/json", forHTTPHeaderField: "Accept")
        req.httpShouldHandleCookies = false
        guard let (d, r) = try? await URLSession.shared.data(for: req), (r as? HTTPURLResponse)?.statusCode == 200 else { return nil }
        return parse(d)
    }
}

extension YtDlpEngine {
    /// The video of a Substack note, or nil to carry on the ordinary way (not a note, or Substack didn't answer).
    func analyseNote(_ url: URL, cancel: CancelToken?) async throws -> AnalysisResult? {
        guard let id = SubstackNote.noteID(url), let note = await SubstackNote.fetch(id) else { return nil }
        Log.write("substack note \(id): \(note.videos.count) video(s) of its own")
        guard !note.videos.isEmpty else {
            var f = failure(.unavailable, "This note has no video of its own",
                            "Substack says there’s no video in this note. If you saw one near it, it belongs to another note: open that one and copy its link.")
            f.noPageRoutes = true     // the page would only offer other notes' videos
            throw f
        }
        // One video of several is named by the link's ending (#video-2).
        let chosen = url.fragment.flatMap { $0.hasPrefix("video-") ? Int($0.dropFirst(6)) : nil }.map { $0 - 1 }
        if note.videos.count > 1, chosen == nil {
            var c = URLComponents(url: url, resolvingAgainstBaseURL: false)!
            return .collection(MediaCollection(id: id, title: SubstackNote.title(note), uploader: note.author, site: "Substack",
                                               entries: note.videos.enumerated().compactMap { i, v in
                c.fragment = "video-\(i + 1)"
                return c.url.map { .init(id: v.uploadID, title: SubstackNote.title(note, index: i), url: $0, duration: v.duration, thumbnail: nil) }
            }))
        }
        let i = min(max(chosen ?? 0, 0), note.videos.count - 1), v = note.videos[i]
        var stream = SubstackNote.streamURL(v); let extra = ["--referer", "https://substack.com/"]
        guard case .single(var m) = try await analyseDirect(stream, cancel: cancel, extraArguments: extra) else { return nil }
        // No sound in the streams: Substack's complete file settles whether the video is silent or its sound was missed.
        if !m.formats.contains(where: \.hasAudio) {
            let file = SubstackNote.fileURL(v)
            if let p = await FormatInspector(ffprobe: tools.ffprobe).probe(file, headers: ["Referer": "https://substack.com/"]), p.video != nil {
                Log.write("substack note \(id): complete file \(p.audio == nil ? "has no sound either" : "has the sound")")
                if p.audio == nil { m.silentAtSource = true }
                else if case .single(let whole)? = try? await analyseDirect(file, cancel: cancel, extraArguments: extra), whole.formats.contains(where: \.hasAudio) { m = whole; stream = file }
            }
        }
        m.id = v.uploadID
        m.engineURL = stream; m.engineArguments = extra; m.route = "substack-note"
        m.webpageURL = url
        m.title = SubstackNote.title(note, index: note.videos.count > 1 ? i : nil)
        m.uploader = note.author; m.site = "Substack"; m.uploadDate = note.date; m.description = note.body
        m.duration = v.duration ?? m.duration          // the finished file must be this long: a different video is caught
        m.thumbnailURL = URL(string: "https://substack.com/note/c-\(id)/preview.jpeg")
        return .single(m)
    }
}
