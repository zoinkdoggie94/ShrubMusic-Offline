import SwiftUI
import UniformTypeIdentifiers

struct SyncBadge: View {
    let label: String
    var body: some View {
        Text(label).font(.caption2.weight(.bold)).lineLimit(1)
            .padding(.horizontal,8).padding(.vertical,4)
            .foregroundStyle(label == "Word synced" ? ink : Color.white.opacity(0.85))
            .background(label == "Word synced" ? leafLight : Color.white.opacity(0.10),in:Capsule())
    }
}

struct Editor: View {
    @EnvironmentObject var p: Player
    @Environment(\.dismiss) var dismiss
    @State var draft: Song
    @State var query = ""
    @State var results = [Hit]()
    @State var busy = false
    @State var note = ""
    @State var picking = false
    @State var cursor = 0
    @State var started = false
    var rows: [String] { draft.lyrics.components(separatedBy:.newlines).filter { !$0.trimmingCharacters(in:.whitespaces).isEmpty } }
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
        busy = true; results = []; note = "Searching lyrics…"
        Task {
            defer { busy = false }
            do {
                let hits = try await lookup(term,song:draft)
                results = hits
                note = hits.isEmpty ? "No lyrics found. Try a shorter title or import an LRC file." : ""
            } catch { note = error.localizedDescription }
        }
    }
    func identify() {
        guard !busy else { return }
        busy = true; results = []; note = "Listening for a match…"; haptic()
        Task {
            defer { busy = false }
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
                if await autoFillMetadata(&filled, fillTitle:false) {
                    draft.album = filled.album
                    if let v = filled.artVersion { draft.artVersion = v }
                    if draft.artist.isEmpty { draft.artist = filled.artist }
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
                    note = matched ? "Matched with \(source). Tap a result to save it with the new details." : "Tap a result to save it with the new details."
                }
            } catch {
                note = "Details updated, but the lyrics search failed: " + error.localizedDescription
            }
        }
    }
    func detectDetails() {
        guard !busy else { return }
        busy = true; note = "Checking the file name and iTunes…"; haptic()
        Task {
            defer { busy = false }
            var filled = draft
            let changed = await autoFillMetadata(&filled,filename:draft.url.deletingPathExtension().lastPathComponent,fillTitle:true,replaceArtwork:true)
            if changed {
                draft.title = filled.title
                draft.artist = filled.artist
                draft.album = filled.album
                draft.artVersion = filled.artVersion
                hapticSuccess()
                note = "Details updated."
            } else {
                note = "No extra details found."
            }
        }
    }
    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Song and artist",text:$query).submitLabel(.search).onSubmit { searchLyrics() }
                    Button { searchLyrics() } label: { Label("Search lyrics",systemImage:"magnifyingglass") }
                        .disabled(busy || query.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty)
                    Button { identify() } label: { Label("Identify song",systemImage:"waveform") }.disabled(busy)
                    Button { picking = true } label: { Label("Import lyrics file",systemImage:"doc") }.disabled(busy)
                    if busy {
                        HStack(spacing:10) {
                            ProgressView()
                            Text(note.isEmpty ? "Working…" : note).font(.footnote).foregroundStyle(.secondary)
                        }
                    } else if !note.isEmpty {
                        Text(note).font(.footnote).foregroundStyle(.secondary)
                    }
                    ForEach(results.prefix(12)) { hit in
                        Button {
                            hapticSuccess()
                            replace(hit.lyrics)
                            save()
                        } label: {
                            HStack(spacing:12) {
                                VStack(alignment:.leading,spacing:4) {
                                    Text(hit.trackName).font(.headline).foregroundStyle(.primary)
                                    Text(hit.artistName+" • "+clock(hit.duration ?? 0)).font(.caption).foregroundStyle(.secondary)
                                }
                                Spacer(minLength:6)
                                SyncBadge(label:hit.syncLabel)
                            }
                        }
                    }
                } header: {
                    Text("Lyrics")
                } footer: {
                    Text("Tap a result to save it offline. Search sends your query to LRCLIB. Identify tries Shazam first, then falls back to the file name and the iTunes catalog.")
                }
                Section("Track details") {
                    DisclosureGroup("Edit title, artist and album") {
                        TextField("Title",text:$draft.title)
                        TextField("Artist",text:$draft.artist)
                        TextField("Album",text:Binding(get:{ draft.album ?? "" },set:{ draft.album = $0.isEmpty ? nil : $0 }))
                        Button { detectDetails() } label: { Label("Detect details automatically",systemImage:"wand.and.stars") }.disabled(busy)
                    }
                }
                Section("Offline lyrics") {
                    DisclosureGroup("Edit lyrics by hand") {
                        TextEditor(text:$draft.lyrics).frame(minHeight:150).font(.body.monospaced())
                        if p.current == draft.id {
                            TimelineView(.periodic(from:.now,by:0.15)) { _ in
                                VStack(alignment:.leading,spacing:8) {
                                    HStack {
                                        Button(p.playing ? "Pause" : "Play") { haptic(); p.toggle() }
                                        Spacer()
                                        Text(clock(p.liveTime)).font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                                    }
                                    Slider(value:Binding(get:{ min(p.liveTime,draft.length) },set:{ p.seek($0) }),in:0...max(0.01,draft.length))
                                    if cursor < rows.count {
                                        Button { stamp() } label: {
                                            VStack(alignment:.leading) {
                                                Text("Stamp at "+clock(p.liveTime)).font(.caption)
                                                Text(rows[cursor]).lineLimit(2)
                                            }
                                        }
                                    }
                                }
                            }
                            if cursor > 0 { Button("Previous line") { cursor -= 1 } }
                        }
                    }
                }
                DisclosureGroup("Adjust lyric timing") {
                    Text("Advance by \(draft.offset, specifier:"%.2f") s")
                    Slider(value:$draft.offset,in:-15...15,step:0.05)
                    Text("Lyrics speed \(draft.scale, specifier:"%.3f")×")
                    Slider(value:$draft.scale,in:0.5...1.5,step:0.005)
                    Button("Reset timing") { draft.offset = 0; draft.scale = 1 }
                }
            }.navigationTitle("Choose lyrics").navigationBarTitleDisplayMode(.inline)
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
                    guard ["lrc","txt"].contains(url.pathExtension.lowercased()), (try url.resourceValues(forKeys:[.fileSizeKey]).fileSize ?? 0) < 2000000 else { note = "Choose a .lrc or .txt under 2 MB."; return }
                    replace(try String(contentsOf:url,encoding:.utf8))
                    note = "Lyrics loaded. Tap Save to keep them offline."
                } catch { note = error.localizedDescription }
            }
        }.tint(leaf)
    }
}
