import SwiftUI
import UniformTypeIdentifiers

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
        if let latest = p.songs.first(where: { $0.id == draft.id }) { draft.favorite = latest.favorite }
        p.update(draft)
        dismiss()
    }
    func search(_ identify: Bool = false) {
        let term = query.trimmingCharacters(in:.whitespacesAndNewlines)
        guard !busy, identify || !term.isEmpty else { return }
        busy = true; results = []; note = identify ? "Identifying with Shazam…" : ""
        Task {
            defer { busy = false }
            do {
                if identify {
                    let pair = try await recognize(draft.url)
                    draft.title = pair.0; draft.artist = pair.1; query = draft.query
                }
                note = "Searching lyrics…"
                let hits = try await lookup(identify ? draft.query : term,song:draft)
                results = hits
                note = hits.isEmpty ? "No lyrics found. Try a shorter title or import an LRC file." : ""
            } catch { note = error.localizedDescription }
        }
    }
    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Song and artist",text:$query).submitLabel(.search).onSubmit { search() }
                    Button("Search lyrics") { search() }.disabled(busy || query.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty)
                    Button("Identify with Shazam") { search(true) }.disabled(busy)
                    Button("Import lyrics file") { picking = true }.disabled(busy)
                    if busy { ProgressView() }
                    if !note.isEmpty { Text(note).font(.footnote) }
                    ForEach(results.prefix(12)) { hit in
                        Button {
                            replace(hit.lyrics)
                            save()
                        } label: {
                            VStack(alignment:.leading) {
                                Text(hit.trackName).font(.headline)
                                Text(hit.artistName+" • "+clock(hit.duration ?? 0)+(hit.syncedLyrics == nil ? " • Plain" : " • Synced")).font(.caption)
                            }
                        }
                    }
                } footer: {
                    Text("Tap a result to save it offline. Search sends your query to LRCLIB. Shazam sends audio fingerprints and requires a ShazamKit-enabled signing profile.")
                }
                Section("Track details") {
                    DisclosureGroup("Edit title and artist") {
                        TextField("Title",text:$draft.title)
                        TextField("Artist",text:$draft.artist)
                    }
                }
                Section("Offline lyrics") {
                    DisclosureGroup("Edit lyrics by hand") {
                        TextEditor(text:$draft.lyrics).frame(minHeight:150).font(.body.monospaced())
                        if p.current == draft.id {
                            Button(p.playing ? "Pause" : "Play") { p.toggle() }
                            Slider(value:Binding(get:{ min(p.position,draft.length) },set:{ p.seek($0) }),in:0...draft.length)
                            if cursor < rows.count {
                                Button {
                                    var all = rows
                                    let time = Int((p.position*100).rounded())
                                    let stamp = String(format:"[%02d:%02d.%02d] ",time/6000,time/100%60,time%100)
                                    all[cursor] = stamp+all[cursor].replacingOccurrences(of:#"^(\[[^\]]*\]\s*)+"#,with:"",options:.regularExpression)
                                    draft.lyrics = all.joined(separator:"\n"); cursor += 1
                                } label: {
                                    VStack(alignment:.leading) {
                                        Text("Stamp at "+clock(p.position)).font(.caption)
                                        Text(rows[cursor]).lineLimit(2)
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
        }.tint(mint)
    }
}
