import SwiftUI
import AppKit
import DigbyDownloadCore

/// The Trouble Log, and "is this the right video?".
extension AppModel {
    var appVersion: String { Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "dev" }

    var troubles: [TroubleEntry] { _ = troubleVersion; return troubleLog?.all() ?? mockTroubles }
    var openTroubles: Int { troubles.filter { $0.status == .open }.count }

    /// Notes a problem as it happens. Nothing leaves this Mac.
    func trouble(_ url: URL, _ problem: TroubleEntry.Problem, _ summary: String, detail: String = "", failure: Failure.Kind? = nil, title: String? = nil) {
        guard let troubleLog else { return }
        troubleLog.record(TroubleEntry(site: SiteKey.of(url) ?? "?", link: url, title: title, problem: problem, summary: summary, detail: detail,
                                       failure: failure, appVersion: appVersion, engineVersion: ytdlpVersion))
        troubleVersion += 1
    }
    func addTrouble(_ e: TroubleEntry) { troubleLog?.record(e); troubleVersion += 1 }
    func updateTrouble(_ e: TroubleEntry) { troubleLog?.update(e); troubleVersion += 1 }
    func removeTroubles(_ ids: Set<String>) { troubleLog?.remove(ids); troubleVersion += 1 }

    /// The first time, earlier failures in Downloaded start the list, so it isn't empty.
    func seedTroubles() {
        guard let troubleLog, troubleLog.isNew else { return }
        for h in history.reversed() where !h.succeeded {
            troubleLog.record(TroubleEntry(site: SiteKey.of(h.url) ?? h.site, link: h.url, title: h.title, problem: .downloadFailed, summary: h.detail,
                                           date: h.date, notes: ""))
        }
        for h in history where h.succeeded { troubleLog.worked(h.url) }
        troubleVersion += 1
    }

    /// Reads the open entries' links again (nothing is downloaded) and moves the ones that work now to Worked Later.
    func recheckTroubles() {
        guard troubleRecheck == nil, troubleLog != nil else { return }
        let list = troubles.filter { $0.status == .open }
        guard !list.isEmpty else { return }
        troubleRecheck = "Checking 1 of \(list.count)…"
        Task { @MainActor in
            var works = 0, unsure = 0
            for (i, e) in list.enumerated() {
                troubleRecheck = "Checking \(i + 1) of \(list.count)…"
                switch await TroubleLog.recheck(e) {
                case .works:
                    // It may have been edited while this ran: only its status changes.
                    if var now = troubles.first(where: { $0.id == e.id }), now.status == .open { now.status = .worksNow; updateTrouble(now); works += 1 }
                case .needsYou: unsure += 1
                case .stillFails: break
                }
            }
            troubleRecheck = "\(works) of \(list.count) can be read now" + (unsure > 0 ? "; \(unsure) need you to look" : "")
            try? await Task.sleep(nanoseconds: 8_000_000_000)
            troubleRecheck = nil
        }
    }

    func troubleBrief(_ list: [TroubleEntry], links: Bool) -> String {
        TroubleLog.brief(list, appVersion: appVersion, engineVersion: ytdlpVersion, includeLinks: links)
    }

    // MARK: Is this the right video?

    var toConfirm: [HistoryEntry] { _ = historyVersion; return history.filter { $0.succeeded && $0.details?.match?.answer == .ask } }

    func answerMatch(_ e: HistoryEntry, right: Bool) {
        var e = e
        let reason = e.details?.match?.reason ?? "You said this wasn’t the video you wanted."
        e.details?.match = MatchCheck(answer: right ? .right : .wrong, reason: reason)
        historyStore?.add(e)
        if let i = history.firstIndex(where: { $0.id == e.id }) { history[i] = e }
        historyVersion += 1
        guard !right else { return }
        trouble(e.url, .wrongVideo, "Digby downloaded a different video from the page.", detail: reason, title: e.title)
        // Get the right one: straight from the site when it can name the video; otherwise you point at it on the page.
        if SubstackNote.noteID(e.url) != nil, e.details?.route != "substack-note" {
            nextChoices = e.choices; urlText = e.url.absoluteString; analyse()
        } else { findOnPage(e.url) }
    }

    // MARK: Download All from a page

    /// Every video given, straight to Downloading. `choices` nil: your default profile. Compresses only when asked to here,
    /// never because an earlier download did: there's no options screen on this path to show it.
    func downloadAll(_ list: [(stream: CaughtStream, page: CaughtPage)], choices: Choices? = nil, compress: CompressAfter? = nil) {
        guard !list.isEmpty else { return }
        let choices = choices ?? profileChoices()
        for (i, v) in list.enumerated() {
            let base = v.page.title.map { CaughtPage.cleanTitle($0, host: v.page.pageURL.host) } ?? v.page.pageURL.host ?? "Video"
            let item = QueueItem(title: list.count > 1 ? "\(base) (video \(i + 1))" : base,
                                 site: v.page.siteName ?? v.page.pageURL.host?.replacingOccurrences(of: "www.", with: "") ?? "", summary: "Waiting to be read")
            item.caught = v; item.wasCaught = true
            item.work = .unplanned(url: v.page.pageURL, choices: choices, playlist: nil, index: i + 1)
            item.destination = project(currentProjectID)?.folderURL
            item.overnight = alwaysOvernight
            item.compressAfter = choices.kind != .audioOnly && compressorInstalled ? compress : nil
            // Older first in the list's order: the queue starts from its end.
            queue.insert(item, at: 0)
        }
        section = .queue
        pump()
    }
}
