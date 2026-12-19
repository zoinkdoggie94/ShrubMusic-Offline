import SwiftUI
import Foundation
import UniformTypeIdentifiers

struct SyncBadge: View {
    let label: String
    private var isWord: Bool { label == "Word synced" }
    private var isLine: Bool { label == "Synced" || label == "Line synced" }
    var body: some View {
        Text(label).font(.caption2.weight(.bold)).lineLimit(1)
            .padding(.horizontal,8).padding(.vertical,4)
            .foregroundStyle(isWord ? ink : (isLine ? leafLight : Color.white.opacity(0.75)))
            .background(isWord ? leafLight : (isLine ? leaf.opacity(0.22) : Color.white.opacity(0.08)),in:Capsule())
            .overlay(Capsule().strokeBorder(isLine ? leaf.opacity(0.35) : Color.clear,lineWidth:1))
    }
}

struct Editor: View {
    @EnvironmentObject var p: Player
    @Environment(\.dismiss) var dismiss
    @State var draft: Song
    @State var query = ""
    @State var results = [Hit]()
    @State var busy = false
    @State var busyArea = ""
    @State var note = ""
    @State var detailNote = ""
    @State var picking = false
    @State var cursor = 0
    @State var started = false

    var rows: [String] { draft.lyrics.components(separatedBy:.newlines).filter { !$0.trimmingCharacters(in:.whitespaces).isEmpty } }

    private var lyricState: (label: String, word: Bool) {
        let lines = parse(draft.lyrics)
        if lines.isEmpty {
            return (draft.lyrics.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty ? "No lyrics" : "Plain text", false)
        }
        if lines.contains(where: { !$0.parts.isEmpty }) { return ("Word synced", true) }
        return ("Line synced", false)
    }

    func replace(_ text: String) {
        draft.lyrics = text; cursor = 0; draft.offset = 0; draft.scale = 1
    }

    func save() {
        if let latest = p.songs.first(where: { $0.id == draft.id }) {
            draft.favorite = latest.favorite
            if (draft.artVersion ?? 0) == 0, let v = latest.artVersion, v > 0 { draft.artVersion = v }
            if draft.albumName.isEmpty, !latest.albumName.isEmpty { draft.album = latest.album }
        }
        p.update(draft)
        dismiss()
    }

    func stamp() {
        guard cursor < rows.count else { return }
        var all = rows
        let time = Int((p.liveTime*100).rounded())
        let stamp = String(format:"[%02d:%02d.%02d] ",time/6000,time/100%60,time%100)
        all[cursor] = stamp+all[cursor].replacingOccurrences(of:#"^(\[[^\]]*\]\s*)+"#,with:"",options:.regularExpression)
        draft.lyrics = all.joined(separator:"\n"); cursor += 1
        haptic()
    }

    func searchLyrics() {
        let term = query.trimmingCharacters(in:.whitespacesAndNewlines)
        guard !busy, !term.isEmpty else { return }
        busy = true; busyArea = "lyrics"; results = []; note = "Searching LRCLIB…"; detailNote = ""
        Task {
            defer { busy = false; busyArea = "" }
            do {
                let hits = try await lookup(term,song:draft)
                results = hits
                note = hits.isEmpty ? "No lyrics found. Try a shorter title, or tap Identify song from audio." : ""
            } catch { note = "Search failed: " + error.localizedDescription }
        }
    }

    func identify() {
        guard !busy else { return }
        busy = true; busyArea = "lyrics"; results = []; note = "Listening for a match…"; detailNote = ""; haptic()
        Task {
            defer { busy = false; busyArea = "" }
            var matched = false
            var source = ""
            do {
                note = "Listening with Shazam…"
                let pair = try await recognize(draft.url)
                if !pair.0.isEmpty { draft.title = pair.0 }
                if !pair.1.isEmpty { draft.artist = pair.1 }
                matched = true; source = "Shazam"
                note = "Matched with Shazam. Filling in details…"
            } catch {
                note = "Shazam could not match here. Trying the file name and iTunes…"
            }
            if matched {
                var filled = draft
                if await autoFillMetadata(&filled,fillTitle:false) {
                    draft.album = filled.album
                    if let v = filled.artVersion { draft.artVersion = v }
                    if draft.artist.isEmpty { draft.artist = filled.artist }
                    detailNote = "Details updated."
                }
            } else {
                let found = await fallbackIdentify(url:draft.url,duration:draft.length)
                let guessed = parseTrackName(draft.url.deletingPathExtension().lastPathComponent)
                let fallbackTitle = found.title.isEmpty ? guessed.title : found.title
                if !fallbackTitle.isEmpty { draft.title = fallbackTitle }
                if !found.artist.isEmpty { draft.artist = found.artist }
                if !found.album.isEmpty { draft.album = found.album }
                if let image = found.artworkImage, saveCover(image,to:draft.cover) {
                    draft.artVersion = (draft.artVersion ?? 0) + 1
                }
                source = found.source
                matched = found.source != "file name"
                note = matched ? "Matched with \(source)." : "Used the file name to guess the details."
                detailNote = matched ? "Details updated from \(source)." : "Details guessed from the file name."
            }
            query = draft.query
            guard !query.isEmpty else {
                note += " Add a title to search for lyrics."
                return
            }
            note += " Searching lyrics…"
            do {
                let hits = try await lookup(query,song:draft)
                results = hits
                if hits.isEmpty {
                    note = (matched ? "Matched with \(source)." : "Used the file name.") + " No lyrics found."
                } else {
                    note = (matched ? "Matched with \(source). " : "") + "Tap a result below to use its lyrics and save."
                }
            } catch {
                note = "Details updated, but the lyrics search failed: " + error.localizedDescription
            }
        }
    }

    func detectDetails() {
        guard !busy else { return }
        busy = true; busyArea = "details"; detailNote = "Checking the file name and iTunes…"; haptic()
        Task {
            defer { busy = false; busyArea = "" }
            var filled = draft
            let changed = await autoFillMetadata(&filled,filename:draft.url.deletingPathExtension().lastPathComponent,fillTitle:true,replaceArtwork:true)
            if changed {
                draft.title = filled.title
                draft.artist = filled.artist
                draft.album = filled.album
                draft.artVersion = filled.artVersion
                hapticSuccess()
                detailNote = "Details updated from the file name and iTunes."
            } else {
                detailNote = "No extra details found. You can type them above."
            }
        }
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    summary
                }
                Section {
                    HStack(spacing:10) {
                        Image(systemName:"magnifyingglass").foregroundStyle(.secondary).accessibilityHidden(true)
                        TextField("Song and artist",text:$query).submitLabel(.search).onSubmit { searchLyrics() }
                        if !query.isEmpty {
                            Button { query = "" } label: {
                                Image(systemName:"xmark.circle.fill").foregroundStyle(.secondary)
                                    .frame(width:32,height:32).contentShape(Circle())
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel("Clear search")
                        }
                    }
                    Button { searchLyrics() } label: { Label("Search LRCLIB for lyrics",systemImage:"magnifyingglass") }
                        .disabled(busy || query.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty)
                    Button { identify() } label: { Label("Identify song from audio",systemImage:"waveform") }
                        .disabled(busy)
                    Button { picking = true } label: { Label("Import lyrics from a .lrc or .txt file",systemImage:"doc") }
                        .disabled(busy)
                    if busy && busyArea == "lyrics" {
                        HStack(spacing:10) {
                            ProgressView()
                            Text(note.isEmpty ? "Working…" : note).font(.footnote).foregroundStyle(.secondary)
                        }
                    } else if !note.isEmpty {
                        Text(note).font(.footnote).foregroundStyle(.secondary)
                    }
                    if !results.isEmpty {
                        Divider()
                        Text("Results — tap one to use it and save").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                        ForEach(results.prefix(12)) { hit in
                            Button {
                                hapticSuccess()
                                replace(hit.lyrics)
                                save()
                            } label: {
                                HStack(spacing:12) {
                                    VStack(alignment:.leading,spacing:3) {
                                        Text(hit.trackName).font(.body.weight(.semibold)).foregroundStyle(.primary).lineLimit(2)
                                        Text(hit.artistName+" • "+clock(hit.duration ?? 0)).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                                    }
                                    Spacer(minLength:6)
                                    SyncBadge(label:hit.syncLabel)
                                    Image(systemName:"chevron.right").font(.caption.weight(.semibold)).foregroundStyle(.tertiary)
                                }
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(PressStyle(scale:0.98))
                        }
                    }
                } header: {
                    Label("Find lyrics",systemImage:"quote.bubble")
                } footer: {
                    Text("Identify tries Shazam first, then falls back to the file name and iTunes. Searching sends the text above to LRCLIB. Word synced results light up each word as it plays.")
                }
                Section {
                    TextField("Title",text:$draft.title)
                    TextField("Artist",text:$draft.artist)
                    TextField("Album",text:Binding(get:{ draft.album ?? "" },set:{ draft.album = $0.isEmpty ? nil : $0 }))
                    Button { detectDetails() } label: { Label("Auto-fill missing details",systemImage:"wand.and.stars") }
                        .disabled(busy)
                    if busy && busyArea == "details" {
                        HStack(spacing:10) {
                            ProgressView()
                            Text(detailNote.isEmpty ? "Looking up details…" : detailNote).font(.footnote).foregroundStyle(.secondary)
                        }
                    } else if !detailNote.isEmpty {
                        Text(detailNote).font(.footnote).foregroundStyle(.secondary)
                    }
                } header: {
                    Label("Song details",systemImage:"music.note")
                } footer: {
                    Text("Missing title, artist, album or artwork are filled from the file name and the iTunes catalog. Tap Save to keep your edits.")
                }
                Section {
                    if p.current == draft.id {
                        HStack(spacing:12) {
                            Button { haptic(); p.toggle() } label: {
                                Label(p.playing ? "Pause" : "Play",systemImage:p.playing ? "pause.fill" : "play.fill")
                                    .frame(minHeight:44)
                            }
                            .buttonStyle(.bordered)
                            TimelineView(.periodic(from:.now,by:0.2)) { _ in
                                Text(clock(p.liveTime)+" / "+clock(draft.length))
                                    .font(.subheadline.monospacedDigit()).foregroundStyle(.secondary)
                            }
                            Spacer(minLength:0)
                        }
                        TimelineView(.periodic(from:.now,by:0.15)) { _ in
                            Slider(value:Binding(get:{ min(p.liveTime,max(0.01,draft.length)) },set:{ p.seek($0) }),in:0...max(0.01,draft.length))
                                .accessibilityLabel("Playback position")
                        }
                        if cursor < rows.count {
                            Button { stamp() } label: {
                                VStack(alignment:.leading,spacing:2) {
                                    Text("Stamp next line at "+clock(p.liveTime)).font(.subheadline.weight(.semibold))
                                    Text(rows[cursor]).font(.caption).foregroundStyle(.secondary).lineLimit(2)
                                }
                            }
                        } else if !rows.isEmpty {
                            Text("All lines are stamped.").font(.footnote).foregroundStyle(.secondary)
                        }
                        if cursor > 0 {
                            Button("Undo last stamp") { cursor -= 1; haptic(.rigid) }
                        }
                    } else {
                        Button { haptic(); p.play(draft) } label: { Label("Play this song to stamp lines",systemImage:"play.fill") }
                        Text("Playback lets you seek and stamp each lyric line as it plays.").font(.footnote).foregroundStyle(.secondary)
                    }
                    Divider()
                    VStack(alignment:.leading,spacing:8) {
                        Text("Shift timing: \(draft.offset, specifier:"%.2f") s").font(.subheadline)
                        Slider(value:$draft.offset,in:-15...15,step:0.05).accessibilityLabel("Shift timing in seconds")
                    }
                    VStack(alignment:.leading,spacing:8) {
                        Text("Lyrics speed: \(draft.scale, specifier:"%.3f")×").font(.subheadline)
                        Slider(value:$draft.scale,in:0.5...1.5,step:0.005).accessibilityLabel("Lyrics speed")
                    }
                    Button("Reset timing") { draft.offset = 0; draft.scale = 1 }
                        .disabled(draft.offset == 0 && draft.scale == 1)
                } header: {
                    Label("Lyrics timing",systemImage:"timer")
                } footer: {
                    Text("Shift moves every line earlier or later. Speed stretches or squeezes the timing to fix slow drift.")
                }
                Section {
                    if draft.lyrics.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty {
                        Text("No lyrics yet. Search, identify or import above, or paste them here.").font(.footnote).foregroundStyle(.secondary)
                    }
                    TextEditor(text:$draft.lyrics).frame(minHeight:170).font(.callout.monospaced())
                } header: {
                    Label("Lyrics text",systemImage:"text.alignleft")
                } footer: {
                    Text("Paste or edit LRC lyrics here. [00:12.34] sets a line time. <00:12.34> sets a word time for word-synced lyrics. Tap Save to keep changes.")
                }
            }
            .scrollDismissesKeyboard(.interactively)
            .navigationTitle("Song settings")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement:.cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement:.confirmationAction) { Button("Save") { save() }.disabled(busy || draft.title.isEmpty) }
            }
            .onAppear { if !started { query = draft.query; started = true } }
            .fileImporter(isPresented:$picking,allowedContentTypes:[.data]) { result in
                do {
                    let url = try result.get()
                    let access = url.startAccessingSecurityScopedResource()
                    defer { if access { url.stopAccessingSecurityScopedResource() } }
                    guard ["lrc","txt"].contains(url.pathExtension.lowercased()), (try url.resourceValues(forKeys:[.fileSizeKey]).fileSize ?? 0) < 2000000 else { note = "Choose a .lrc or .txt file under 2 MB."; return }
                    replace(try String(contentsOf:url,encoding:.utf8))
                    note = "Lyrics loaded. Tap Save to keep them offline."
                } catch { note = error.localizedDescription }
            }
        }
        .tint(leaf)
    }

    private var summary: some View {
        let state = lyricState
        return HStack(spacing:14) {
            Sleeve(song:draft).frame(width:64,height:64).clipShape(.rect(cornerRadius:14))
                .shadow(color:.black.opacity(0.25),radius:6,y:3)
            VStack(alignment:.leading,spacing:4) {
                Text(draft.title.isEmpty ? "Untitled song" : draft.title).font(.headline).lineLimit(1)
                Text(draft.artist.isEmpty ? "Unknown artist" : draft.artist).font(.subheadline).foregroundStyle(.secondary).lineLimit(1)
                if !draft.albumName.isEmpty {
                    Text(draft.albumName).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                }
                HStack(spacing:6) {
                    SyncBadge(label:state.label)
                    if FileManager.default.fileExists(atPath:draft.cover.path) {
                        Label("Artwork",systemImage:"photo").font(.caption2.weight(.semibold))
                            .foregroundStyle(.secondary)
                    }
                }
            }
            Spacer(minLength:0)
        }
        .padding(.vertical,4)
    }
}
