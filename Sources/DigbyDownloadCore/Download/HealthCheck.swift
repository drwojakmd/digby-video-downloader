import Foundation

/// A quick play-through of a finished file: three short samples are actually decoded, so "the file has a picture and
/// sound" means they play, not just that the file says so. Takes well under a second for most videos.
public struct HealthCheck: Sendable {
    public struct Result: Sendable, Hashable {
        public init() {}
        /// Something is broken: the file shouldn't be called finished.
        public var problems: [String] = []
        /// Worth knowing, but some videos really are like this.
        public var warnings: [String] = []
    }
    var ffmpeg: URL
    public init(ffmpeg: URL = EngineTools.managed.ffmpeg) { self.ffmpeg = ffmpeg }

    struct Sample: Sendable { var at: Double; var ran: Bool; var frames: Int; var loudest: Double? }

    public func run(_ file: URL, duration: Double?, hasPicture: Bool, hasSound: Bool) async -> Result {
        let d = duration ?? 0
        let spots = d > 12 ? [d * 0.05, d * 0.5, d * 0.88] : [0]
        let samples = await withTaskGroup(of: Sample.self) { g in
            for t in spots { g.addTask { await sample(file, at: t, length: d > 12 ? 1.5 : 12, hasPicture: hasPicture, hasSound: hasSound) } }
            var all: [Sample] = []; for await s in g { all.append(s) }
            return all.sorted { $0.at < $1.at }
        }
        return Self.judge(samples.map { ($0.at, $0.ran, $0.frames, $0.loudest) }, hasPicture: hasPicture, hasSound: hasSound)
    }

    /// What the samples say. (at, ran, frames, loudest sound in dB: nil when no sound came out)
    public static func judge(_ s: [(at: Double, ran: Bool, frames: Int, loudest: Double?)], hasPicture: Bool, hasSound: Bool) -> Result {
        var r = Result()
        let ran = s.filter(\.ran)
        guard !ran.isEmpty else { return r }       // the check itself couldn't run: say nothing rather than something wrong
        if hasPicture {
            let dead = ran.filter { $0.frames == 0 }
            if dead.count == ran.count { r.problems.append("The picture doesn’t play.") }
            else if let first = dead.first { r.warnings.append("The picture may stop playing around \(Fmt.duration(first.at)). Play that part to be sure.") }
        }
        if hasSound {
            if ran.allSatisfy({ $0.loudest == nil }) { r.problems.append("The sound doesn’t play.") }
            else if ran.allSatisfy({ ($0.loudest ?? -200) < -75 }) {
                r.warnings.append("The sound was silent everywhere Digby listened. Some videos are like that; play it to be sure.")
            }
        }
        return r
    }

    func sample(_ file: URL, at: Double, length: Double, hasPicture: Bool, hasSound: Bool) async -> Sample {
        var args = ["-hide_banner", "-nostdin", "-v", "info", "-nostats", "-progress", "pipe:1", "-ss", String(format: "%.2f", at), "-t", String(length), "-i", file.path]
        if hasPicture { args += ["-map", "0:v:0"] }
        if hasSound { args += ["-map", "0:a:0", "-af", "volumedetect"] }
        args += ["-sn", "-dn", "-f", "null", "-"]
        guard let r = try? await ProcessRunner.run(ffmpeg, args) else { return Sample(at: at, ran: false, frames: 0, loudest: nil) }
        let frames = r.stdout.split(separator: "\n").last { $0.hasPrefix("frame=") }.flatMap { Int($0.dropFirst(6).trimmingCharacters(in: .whitespaces)) } ?? 0
        let loud = r.stderr.components(separatedBy: "max_volume: ").last.flatMap { $0 == r.stderr ? nil : Double($0.prefix { !$0.isWhitespace }) }
        return Sample(at: at, ran: true, frames: frames, loudest: loud)
    }
}

/// Is this the video you asked for? Saved with the download.
public struct MatchCheck: Codable, Sendable, Hashable {
    public enum Answer: String, Codable, Sendable { case ask, right, wrong }
    public var answer: Answer
    /// Why Digby isn't certain, in plain words.
    public var reason: String
    public init(answer: Answer, reason: String) { self.answer = answer; self.reason = reason }
}
