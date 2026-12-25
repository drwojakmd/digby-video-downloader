import SwiftUI
import AppKit
import UniformTypeIdentifiers
import DigbyDesign
import DigbyDownloadCore

/// Every site and link Digby struggled with: written by itself, edited by you, ready to hand to whoever improves Digby.
struct TroubleView: View {
    @Environment(AppModel.self) private var model
    @State private var filter: TroubleEntry.Status? = .open
    @State private var search = ""
    @State private var expanded: Set<String> = []
    @State private var includeLinks = true
    @State private var copied = false
    @State private var adding = false

    var shown: [TroubleEntry] {
        model.troubles.filter { e in
            (filter == nil || e.status == filter)
                && (search.isEmpty || [e.site, e.title ?? "", e.summary, e.notes, e.link?.absoluteString ?? ""].contains { $0.localizedCaseInsensitiveContains(search) })
        }
    }

    var body: some View {
        let list = shown
        VStack(spacing: 0) {
            HStack(alignment: .top, spacing: 14) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Trouble Log").font(TypeStyle.title)
                    if let s = model.troubleRecheck { Text(s).font(.callout.weight(.medium)).foregroundStyle(Brand.accent) }
                    Text("Sites and links Digby struggled with. It fills in by itself; copy it for an AI or a developer to fix in the next version. Nothing is sent from here.")
                        .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 12)
                HStack(spacing: 8) {
                    Button("Add…") { adding = true }.buttonStyle(QuietButtonStyle(tint: .secondary)).help("Write down a problem Digby didn’t notice")
                    Menu {
                        Button("Check These Links Again") { model.recheckTroubles() }.disabled(model.openTroubles == 0 || model.troubleRecheck != nil)
                            .help("Reads every entry still to fix again, without downloading. Useful after an update.")
                        Divider()
                        Button("Save as a File…") { save(list) }
                        Toggle("Include Links and Titles", isOn: $includeLinks)
                        Divider()
                        Button("Mark These as Fixed") { for var e in list { e.status = .fixed; model.updateTrouble(e) } }.disabled(list.isEmpty)
                        Button("Remove These…", role: .destructive) { removeAll(list) }.disabled(list.isEmpty)
                    } label: { Image(systemName: "ellipsis.circle") }
                        .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize().help("Save, choose what’s included, or tidy up")
                    Button(copied ? "Copied" : "Copy for AI") { copy(list) }.buttonStyle(QuietButtonStyle()).disabled(list.isEmpty)
                        .help("Copies the entries shown below as a to-do list, worst sites first. " + (includeLinks ? "It includes the links and titles." : "Links and titles are left out."))
                }
                .fixedSize()
            }
            .padding(.horizontal, 24).padding(.top, 16).padding(.bottom, 10)
            HStack(spacing: 7) {
                ForEach(TroubleEntry.Status.allCases, id: \.self) { s in
                    let n = model.troubles.filter { $0.status == s }.count
                    PillButton(n > 0 ? "\(s.label) \(n)" : s.label, selected: filter == s) { filter = s }
                }
                PillButton("All", selected: filter == nil) { filter = nil }
                Spacer(minLength: 12)
                SearchField(text: $search, prompt: "Search sites and notes").frame(width: 200)
            }
            .padding(.horizontal, 24).padding(.bottom, 12)
            Divider()
            if list.isEmpty {
                if search.isEmpty {
                    ContentUnavailableView(filter == .open ? "Nothing to fix" : "Nothing here", systemImage: "checkmark.seal",
                                           description: Text("When a link won’t download, loses its sound or turns out to be the wrong video, it’s listed here."))
                } else { ContentUnavailableView.search(text: search) }
            } else {
                ScrollView {
                    LazyVStack(spacing: 8) {
                        ForEach(list) { e in
                            TroubleRow(entry: e, expanded: expanded.contains(e.id)) {
                                withAnimation(.easeOut(duration: 0.16)) { if expanded.contains(e.id) { expanded.remove(e.id) } else { expanded.insert(e.id) } }
                            }
                        }
                    }
                    .padding(20)
                    .frame(maxWidth: Metrics.contentMaxWidth + 160).frame(maxWidth: .infinity)
                }
            }
        }
        .onAppear { if ProcessInfo.processInfo.environment["DIGBY_DL_RENDER"] != nil, let f = list.first { expanded = [f.id] } }
        .sheet(isPresented: $adding) { AddTroubleSheet().environment(model) }
    }

    func copy(_ list: [TroubleEntry]) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(model.troubleBrief(list, links: includeLinks), forType: .string)
        copied = true
        Task { @MainActor in try? await Task.sleep(nanoseconds: 2_000_000_000); copied = false }
    }
    func save(_ list: [TroubleEntry]) {
        let p = NSSavePanel()
        p.nameFieldStringValue = "Digby Trouble Log.md"
        p.allowedContentTypes = [UTType(filenameExtension: "md") ?? .plainText]
        guard p.runModal() == .OK, let u = p.url else { return }
        do { try model.troubleBrief(list, links: includeLinks).write(to: u, atomically: true, encoding: .utf8) }
        catch { NSAlert(error: error).runModal() }
    }
    func removeAll(_ list: [TroubleEntry]) {
        let a = NSAlert()
        a.messageText = "Remove \(list.count) entr\(list.count == 1 ? "y" : "ies") from the log?"
        a.informativeText = "Your downloads aren’t touched. This can’t be undone."
        a.addButton(withTitle: "Remove"); a.addButton(withTitle: "Cancel")
        if a.runModal() == .alertFirstButtonReturn { model.removeTroubles(Set(list.map(\.id))) }
    }
}

struct TroubleRow: View {
    @Environment(AppModel.self) private var model
    var entry: TroubleEntry
    var expanded: Bool
    var toggle: () -> Void
    @State private var notes = ""
    @FocusState private var editingNotes: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .center, spacing: 12) {
                Image(systemName: entry.problem.symbol).font(.system(size: 15)).foregroundStyle(entry.status == .open ? Brand.warn : .secondary).frame(width: 24)
                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 6) {
                        Text(entry.site).font(TypeStyle.headline)
                        Chip(entry.problem.label, tint: entry.status == .open ? Brand.warn : .secondary)
                        if entry.count > 1 { Chip("\(entry.count) times") }
                        if entry.status != .open { Chip(entry.status.label, tint: entry.status == .ignored ? .secondary : Brand.good) }
                    }
                    Text([entry.title, entry.summary].compactMap { $0 }.joined(separator: " · ")).font(.callout).foregroundStyle(.secondary).lineLimit(expanded ? nil : 1)
                }
                Spacer(minLength: 8)
                Text(entry.lastSeen.formatted(.relative(presentation: .named))).font(.caption).foregroundStyle(.secondary).fixedSize()
                Image(systemName: "chevron.right").font(.caption.weight(.semibold)).foregroundStyle(.tertiary).rotationEffect(.degrees(expanded ? 90 : 0))
            }
            .contentShape(Rectangle())
            .onTapGesture(perform: toggle)
            .accessibilityElement(children: .combine).accessibilityAddTraits(.isButton)
            if expanded { details }
        }
        .padding(12)
        .background(Color(nsColor: .controlBackgroundColor).opacity(0.7), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Color(nsColor: .separatorColor).opacity(0.5), lineWidth: 0.5))
        .onAppear { notes = entry.notes }
        .onChange(of: entry.notes) { _, n in if !editingNotes { notes = n } }
        .onDisappear(perform: saveNotes)
    }

    var details: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 14) {
                Picker("Status", selection: Binding(get: { entry.status }, set: { var e = entry; e.status = $0; model.updateTrouble(e) })) {
                    ForEach(TroubleEntry.Status.allCases, id: \.self) { Text($0.label).tag($0) }
                }.fixedSize()
                Picker("Problem", selection: Binding(get: { entry.problem }, set: { var e = entry; e.problem = $0; model.updateTrouble(e) })) {
                    ForEach(TroubleEntry.Problem.allCases, id: \.self) { Text($0.label).tag($0) }
                }.fixedSize()
            }
            .font(.callout)
            TextField("Your notes: what you expected, what you saw…", text: $notes, axis: .vertical)
                .lineLimit(2...6).textFieldStyle(.roundedBorder).focused($editingNotes)
                .onChange(of: editingNotes) { _, on in if !on { saveNotes() } }
            if let l = entry.link { Text(l.absoluteString).font(.caption.monospaced()).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle).textSelection(.enabled) }
            if !entry.detail.isEmpty {
                Text(entry.detail).font(.caption.monospaced()).foregroundStyle(.secondary).lineLimit(5).textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading).padding(8).background(Color.secondary.opacity(0.07), in: RoundedRectangle(cornerRadius: 8))
            }
            HStack(spacing: 8) {
                if let l = entry.link {
                    Button("Try Again") { saveNotes(); model.urlText = l.absoluteString; model.analyse() }.buttonStyle(QuietButtonStyle())
                    Button("Open Page") { NSWorkspace.shared.open(l) }.buttonStyle(QuietButtonStyle(tint: .secondary))
                }
                Spacer()
                if let v = entry.appVersion { Text("Digby \(v) · yt-dlp \(entry.engineVersion ?? "?")").font(.caption).foregroundStyle(.tertiary) }
                Button("Remove") { model.removeTroubles([entry.id]) }.buttonStyle(QuietButtonStyle(tint: .secondary))
            }
        }
        .padding(.leading, 36)
    }

    func saveNotes() { guard notes != entry.notes else { return }; var e = entry; e.notes = notes; model.updateTrouble(e) }
}

struct AddTroubleSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var link = ""
    @State private var problem: TroubleEntry.Problem = .wrongVideo
    @State private var notes = ""
    var url: URL? { AppModel.links(in: link).first }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Add a Problem").font(TypeStyle.title)
            TextField("Link", text: $link).textFieldStyle(.roundedBorder)
            Picker("What went wrong", selection: $problem) { ForEach(TroubleEntry.Problem.allCases, id: \.self) { Text($0.label).tag($0) } }
            TextField("What you expected, and what happened", text: $notes, axis: .vertical).lineLimit(3...6).textFieldStyle(.roundedBorder)
            HStack {
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Add") {
                    guard let u = url else { return }
                    model.addTrouble(TroubleEntry(site: SiteKey.of(u) ?? "?", link: u, problem: problem, summary: "Added by you", appVersion: model.appVersion,
                                                  engineVersion: model.ytdlpVersion, notes: notes, addedByYou: true))
                    dismiss()
                }
                .keyboardShortcut(.defaultAction).disabled(url == nil)
            }
        }
        .padding(22).frame(width: 460)
    }
}

/// "Is this the right video?": asked only when Digby had to choose among several on the page.
struct ConfirmVideoCard: View {
    @Environment(AppModel.self) private var model
    var entry: HistoryEntry
    var body: some View {
        HStack(spacing: 14) {
            // The file's own picture, not the page's: it shows what was really downloaded.
            Thumbnail(url: nil, seed: entry.title, file: entry.file).frame(width: 128, height: 72)
                .onTapGesture { if let f = entry.file { NSWorkspace.shared.open(f) } }.help("Play it")
            VStack(alignment: .leading, spacing: 3) {
                Text("Is this the right video?").font(TypeStyle.headline)
                Text(entry.title).font(.callout).lineLimit(1)
                Text((entry.details?.match?.reason ?? "") + " It plays, but only you know if it’s the one you meant.")
                    .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 8)
            VStack(alignment: .trailing, spacing: 6) {
                Button("Yes, It’s Right") { model.answerMatch(entry, right: true) }.buttonStyle(QuietButtonStyle())
                Button("No, Find the Right One") { model.answerMatch(entry, right: false) }.buttonStyle(QuietButtonStyle(tint: .secondary))
                    .help("Keeps this file, notes the mix-up in the Trouble Log, and helps you get the right video")
            }
            .fixedSize()
        }
        .padding(12)
        .background(Brand.accent.opacity(0.08), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }
}
