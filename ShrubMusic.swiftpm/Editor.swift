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
    @State var started = false

    private var lyricState: (label: String, word: Bool) {
        let lines = parse(draft.lyrics)
        if lines.isEmpty {
            return (draft.lyrics.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty ? "No lyrics" : "Plain text", false)
        }
        if lines.contains(where: { !$0.parts.isEmpty }) { return ("Word synced", true) }
        return ("Line synced", false)
    }

    func replace(_ text: String) {
        draft.lyrics = text; draft.offset = 0; draft.scale = 1
    }

    private var syncSummary: String {
        let entries = parseSyncEntries(draft.lyrics)
        if entries.isEmpty { return "No lyric lines yet" }
        let done = entries.filter { $0.time != nil }.count
        if done == 0 { return "No lines timed yet" }
        if done == entries.count { return "All \(entries.count) lines timed" }
        return "\(done) of \(entries.count) lines timed"
    }

    // Saves timing right away so closing the menu never loses syncing work.
    func persistLyrics(_ text: String, offset: Double, scale: Double) {
        guard var copy = p.songs.first(where: { $0.id == draft.id }) else { return }
        copy.lyrics = text
        copy.offset = offset
        copy.scale = scale
        p.update(copy)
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
                    NavigationLink {
                        SyncScreen(lyrics:$draft.lyrics,offset:$draft.offset,scale:$draft.scale,song:draft) { text, offset, scale in persistLyrics(text, offset: offset, scale: scale) }
                    } label: {
                        HStack(spacing:12) {
                            Image(systemName:"hand.tap.fill").font(.title3).foregroundStyle(leaf)
                            VStack(alignment:.leading,spacing:2) {
                                Text("Sync lyrics by tapping").font(.body.weight(.semibold))
                                Text(syncSummary).font(.caption).foregroundStyle(.secondary)
                            }
                        }
                        .padding(.vertical,4)
                    }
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
                    Text("Tap Sync lyrics by tapping to time every line as the song plays. Timestamps save as you stamp. Shift moves every line earlier or later. Speed stretches or squeezes the timing to fix slow drift.")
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

// MARK: - Tap to sync

struct SyncScreen: View {
    private struct UndoStamp {
        let line: Int
        let raw: String
    }

    @EnvironmentObject private var p: Player
    @Binding var lyrics: String
    @Binding var offset: Double
    @Binding var scale: Double
    let song: Song
    let onPersist: (String, Double, Double) -> Void

    @State private var selectedLine: Int?
    @State private var undoStack: [UndoStamp] = []
    @State private var notice = ""

    private var entries: [SyncEntry] { parseSyncEntries(lyrics) }
    private var doneCount: Int { entries.reduce(0) { $0 + ($1.time == nil ? 0 : 1) } }
    private var currentLine: Int? {
        if let selected = selectedLine, entries.contains(where: { $0.line == selected }) { return selected }
        return firstUnsyncedLine(in: lyrics)
    }
    private var currentEntry: SyncEntry? {
        guard let line = currentLine else { return nil }
        return entries.first { $0.line == line }
    }
    private var currentIndex: Int? {
        guard let line = currentLine else { return nil }
        return entries.firstIndex { $0.line == line }
    }
    private var stampTimeNow: Double? {
        stampableTime(loaded:p.current == song.id,playing:p.playing,liveTime:p.liveTime)
    }
    private var clockText: String {
        if p.current != song.id { return "Song not started" }
        if p.playing { return clock(p.liveTime) }
        return p.liveTime > 0 ? "Paused at " + clock(p.liveTime) : "Paused at the start"
    }
    private var stampTitle: String {
        guard stampTimeNow != nil else { return "Start the song" }
        return currentEntry?.time == nil ? "Stamp this line" : "Update this line's time"
    }

    var body: some View {
        ScrollView {
            VStack(spacing:14) {
                progressHeader
                promptCard
                transport
                if !entries.isEmpty { lineList }
            }
            .padding(.horizontal,16)
            .padding(.top,8)
            .padding(.bottom,32)
        }
        .background(Color(uiColor:.systemGroupedBackground))
        .navigationTitle("Sync lyrics")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear {
            if p.current != song.id { p.play(song) }
            // Bake old shift and speed into the lyric times so new stamps are
            // plain song time and play back at the exact moment they were tapped.
            let baked = bakeLyricTiming(lyrics, offset:offset, scale:scale)
            if baked != lyrics {
                lyrics = baked
                offset = 0
                scale = 1
                onPersist(baked, 0, 1)
            }
            if let line = currentLine {
                let list = entries
                if let index = list.firstIndex(where: { $0.line == line }), index > 0,
                   let previous = list[..<index].last(where: { $0.time != nil })?.time, p.liveTime < 0.5 {
                    // Continue from just before the last timed line.
                    p.seek(max(0, previous - 0.5))
                }
            }
        }
    }

    private var progressHeader: some View {
        VStack(alignment:.leading,spacing:8) {
            HStack(alignment:.firstTextBaseline) {
                Text("\(doneCount) of \(entries.count) lines synced").font(.subheadline.weight(.semibold))
                Spacer(minLength:8)
                Text("Saved as you go").font(.caption).foregroundStyle(.secondary)
            }
            ProgressView(value:entries.isEmpty ? 0 : Double(doneCount) / Double(entries.count))
                .tint(leaf)
            Text("Play the song and tap the green button when the bold line starts. Tap any line below to fix it or to continue where you stopped.")
                .font(.footnote).foregroundStyle(.secondary)
        }
        .padding(.horizontal,4)
    }

    @ViewBuilder private var promptCard: some View {
        VStack(spacing:12) {
            if entries.isEmpty {
                VStack(spacing:8) {
                    Image(systemName:"text.badge.plus").font(.title).foregroundStyle(leafLight)
                    Text("No lyric lines yet").font(.headline)
                    Text("Go back and paste or find lyrics first.").font(.footnote).foregroundStyle(.secondary).multilineTextAlignment(.center)
                }
                .frame(maxWidth:.infinity)
                .padding(.vertical,10)
            } else if let entry = currentEntry {
                if let previous = neighbor(-1) {
                    Text(previous.text).font(.subheadline).foregroundStyle(.secondary.opacity(0.75))
                        .multilineTextAlignment(.center).lineLimit(2)
                }
                Text(entry.text)
                    .font(.title2.weight(.bold))
                    .multilineTextAlignment(.center)
                    .lineLimit(4)
                    .minimumScaleFactor(0.7)
                    .id("current-"+String(entry.line))
                    .transition(.opacity)
                if let next = neighbor(1) {
                    Text(next.text).font(.subheadline).foregroundStyle(.secondary)
                        .multilineTextAlignment(.center).lineLimit(2)
                }
                Button { stampCurrent() } label: {
                    HStack(spacing:12) {
                        Image(systemName:stampTimeNow == nil ? "play.fill" : "hand.tap.fill").font(.title2)
                        VStack(alignment:.leading,spacing:2) {
                            Text(stampTitle).font(.headline)
                            TimelineView(.periodic(from:.now,by:0.1)) { _ in
                                Text((stampTimeNow == nil ? "" : "Tap when it starts • ") + clockText)
                                    .font(.caption.monospacedDigit()).opacity(0.85)
                            }
                        }
                        Spacer(minLength:0)
                    }
                    .padding(.horizontal,16)
                    .frame(maxWidth:.infinity,minHeight:64)
                    .foregroundStyle(ink)
                    .background(LinearGradient(colors:[leafLight,leaf],startPoint:.topLeading,endPoint:.bottomTrailing),in:RoundedRectangle(cornerRadius:18))
                    .contentShape(RoundedRectangle(cornerRadius:18))
                }
                .buttonStyle(PressStyle(scale:0.97))
                .accessibilityLabel(stampTitle == "Stamp this line" ? "Stamp this line at the current time" : stampTitle)
                if !notice.isEmpty {
                    Text(notice).font(.footnote).foregroundStyle(.secondary)
                        .multilineTextAlignment(.center).frame(maxWidth:.infinity)
                }
                HStack(spacing:10) {
                    Button { undo() } label: {
                        Label("Undo",systemImage:"arrow.uturn.backward")
                            .font(.subheadline.weight(.semibold)).frame(maxWidth:.infinity,minHeight:40)
                    }
                    .buttonStyle(.bordered)
                    .disabled(undoStack.isEmpty)
                    if entry.time != nil {
                        Button { clearCurrent() } label: {
                            Label("Clear time",systemImage:"xmark.circle")
                                .font(.subheadline.weight(.semibold)).frame(maxWidth:.infinity,minHeight:40)
                        }
                        .buttonStyle(.bordered)
                    }
                }
            } else {
                VStack(spacing:8) {
                    Image(systemName:"checkmark.seal.fill").font(.largeTitle).foregroundStyle(leafLight)
                    Text("All \(entries.count) lines are synced").font(.headline)
                    Text("Tap any line below to fix its time.").font(.footnote).foregroundStyle(.secondary).multilineTextAlignment(.center)
                }
                .frame(maxWidth:.infinity)
                .padding(.vertical,10)
                if !undoStack.isEmpty {
                    Button { undo() } label: {
                        Label("Undo",systemImage:"arrow.uturn.backward")
                            .font(.subheadline.weight(.semibold)).frame(maxWidth:.infinity,minHeight:40)
                    }
                    .buttonStyle(.bordered)
                }
            }
        }
        .padding(16)
        .frame(maxWidth:.infinity)
        .background(Color(uiColor:.secondarySystemGroupedBackground),in:RoundedRectangle(cornerRadius:22))
    }

    private var transport: some View {
        VStack(spacing:10) {
            TimelineView(.periodic(from:.now,by:0.15)) { _ in
                let total = max(0.01,song.length)
                let active = p.current == song.id
                let now = active ? min(max(0,p.liveTime),total) : 0
                VStack(spacing:2) {
                    Slider(value:Binding(get:{ now },set:{ value in
                        if p.current != song.id { p.play(song) }
                        p.seek(min(max(0,value),max(0,song.length)))
                    }),in:0...total)
                    .accessibilityLabel("Playback position")
                    HStack {
                        Text(clock(now))
                        Spacer()
                        Text(clock(song.length))
                    }
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
                }
            }
            HStack(spacing:28) {
                Button { skip(-5) } label: {
                    Image(systemName:"gobackward.5").font(.title2.weight(.semibold))
                        .frame(width:52,height:52).contentShape(Circle())
                }
                .buttonStyle(PressStyle(scale:0.88))
                .accessibilityLabel("Back 5 seconds")
                Button { haptic(.medium); togglePlay() } label: {
                    Image(systemName:(p.current == song.id && p.playing) ? "pause.fill" : "play.fill")
                        .font(.title.weight(.bold))
                        .foregroundStyle(ink)
                        .frame(width:66,height:66)
                        .background(LinearGradient(colors:[leafLight,leaf],startPoint:.topLeading,endPoint:.bottomTrailing),in:Circle())
                        .contentShape(Circle())
                }
                .buttonStyle(PressStyle(scale:0.9))
                .accessibilityLabel(p.playing ? "Pause" : "Play")
                Button { skip(5) } label: {
                    Image(systemName:"goforward.5").font(.title2.weight(.semibold))
                        .frame(width:52,height:52).contentShape(Circle())
                }
                .buttonStyle(PressStyle(scale:0.88))
                .accessibilityLabel("Forward 5 seconds")
            }
            .padding(.top,4)
        }
        .padding(16)
        .background(Color(uiColor:.secondarySystemGroupedBackground),in:RoundedRectangle(cornerRadius:22))
    }

    private var lineList: some View {
        let current = currentLine
        return VStack(alignment:.leading,spacing:8) {
            Text("All lines").font(.subheadline.weight(.semibold)).foregroundStyle(.secondary).padding(.horizontal,4)
            LazyVStack(spacing:6) {
                ForEach(entries,id:\.line) { entry in
                    Button { select(entry) } label: {
                        HStack(alignment:.top,spacing:10) {
                            Image(systemName:entry.line == current ? "largecircle.fill.circle" : (entry.time == nil ? "circle" : "checkmark.circle.fill"))
                                .font(.body)
                                .foregroundStyle(entry.line == current ? leafLight : (entry.time == nil ? Color.secondary : leaf))
                            Text(entry.text)
                                .font(.callout.weight(entry.line == current ? .semibold : .regular))
                                .foregroundStyle(entry.line == current ? Color.primary : Color.secondary)
                                .multilineTextAlignment(.leading)
                                .frame(maxWidth:.infinity,alignment:.leading)
                            VStack(alignment:.trailing,spacing:2) {
                                Text(entry.time.map { clock($0) } ?? "—")
                                    .font(.caption.monospacedDigit())
                                    .foregroundStyle(entry.time == nil ? Color.secondary.opacity(0.7) : leafLight)
                                if entry.hasWordTags {
                                    Text("word sync").font(.caption2).foregroundStyle(.secondary)
                                }
                            }
                        }
                        .padding(.horizontal,12)
                        .padding(.vertical,10)
                        .background(entry.line == current ? leaf.opacity(0.16) : Color(uiColor:.secondarySystemGroupedBackground),in:RoundedRectangle(cornerRadius:14))
                        .overlay(RoundedRectangle(cornerRadius:14).strokeBorder(entry.line == current ? leaf.opacity(0.6) : Color.clear,lineWidth:1))
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(PressStyle(scale:0.98))
                    .id(entry.line)
                }
            }
        }
    }

    private func neighbor(_ offset: Int) -> SyncEntry? {
        guard let index = currentIndex else { return nil }
        let other = index + offset
        return other >= 0 && other < entries.count ? entries[other] : nil
    }

    private func rawLine(at index: Int) -> String {
        let rows = lyrics.replacingOccurrences(of:"\r\n",with:"\n").replacingOccurrences(of:"\r",with:"\n").components(separatedBy:"\n")
        return index < rows.count ? rows[index] : ""
    }

    private func select(_ entry: SyncEntry) {
        selectedLine = entry.line
        notice = ""
        haptic()
        if let time = entry.time, p.current == song.id { p.seek(max(0,time - 1.0)) }
    }

    private func stampCurrent() {
        guard let line = currentLine, let index = currentIndex else { return }
        if p.current != song.id {
            // Not loaded yet: start the song and wait for the next tap.
            p.play(song)
            notice = p.message.isEmpty ? "Starting the song. Tap again when the bold line starts." : p.message
            haptic()
            return
        }
        guard let time = stampTimeNow else {
            // Paused at the start: play first, never stamp 0:00 by mistake.
            p.resume()
            notice = p.message.isEmpty ? "Song is playing. Tap again when the bold line starts." : p.message
            haptic()
            return
        }
        let before = rawLine(at: line)
        let updated = stampLyricLine(lyrics,lineIndex:line,at:time)
        undoStack.append(UndoStamp(line:line,raw:before))
        if undoStack.count > 40 { undoStack.removeFirst() }
        lyrics = updated
        onPersist(updated, offset, scale)
        hapticSuccess()
        notice = p.playing ? "" : "Stamped at " + clock(time) + ". Playing on."
        if !p.playing { p.resume() }
        selectedLine = index + 1 < entries.count ? entries[index+1].line : nil
    }

    private func undo() {
        guard let last = undoStack.popLast() else { return }
        var rows = lyrics.replacingOccurrences(of:"\r\n",with:"\n").replacingOccurrences(of:"\r",with:"\n").components(separatedBy:"\n")
        guard last.line >= 0, last.line < rows.count else { return }
        rows[last.line] = last.raw
        let updated = rows.joined(separator:"\n")
        lyrics = updated
        onPersist(updated, offset, scale)
        selectedLine = last.line
        haptic(.rigid)
    }

    private func clearCurrent() {
        guard let line = currentLine, currentEntry?.time != nil else { return }
        let before = rawLine(at: line)
        let updated = clearLyricTimestamp(lyrics,lineIndex:line)
        undoStack.append(UndoStamp(line:line,raw:before))
        lyrics = updated
        onPersist(updated, offset, scale)
        selectedLine = line
        haptic()
    }

    private func togglePlay() {
        notice = ""
        if p.current != song.id { p.play(song) } else { p.toggle() }
    }

    private func skip(_ delta: Double) {
        if p.current != song.id { p.play(song) }
        p.seek(min(max(0,p.liveTime + delta),max(0,song.length)))
    }
}
