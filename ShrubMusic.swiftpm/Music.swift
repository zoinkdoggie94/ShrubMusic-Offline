import SwiftUI
import Foundation
import UniformTypeIdentifiers
import UIKit

let leaf = Color(red:0.18,green:0.62,blue:0.38)
let leafLight = Color(red:0.33,green:0.80,blue:0.53)
let ink = Color(red:0.047,green:0.055,blue:0.062)

func haptic(_ style: UIImpactFeedbackGenerator.FeedbackStyle = .light) {
    UIImpactFeedbackGenerator(style:style).impactOccurred()
}
func hapticSuccess() { UINotificationFeedbackGenerator().notificationOccurred(.success) }

@main struct ShrubMusic: App {
    @StateObject var player = Player()
    var body: some Scene {
        WindowGroup {
            Library().environmentObject(player).preferredColorScheme(.dark).tint(leaf)
        }
    }
}

struct Sleeve: View {
    let song: Song
    @State private var art: UIImage?
    private var artKey: String { "\(song.id.uuidString)-\(song.artVersion ?? 0)" }
    var body: some View {
        Color.clear.aspectRatio(1,contentMode:.fit).overlay {
            ZStack {
                placeholder
                if let art {
                    Image(uiImage:art).resizable().scaledToFill()
                        .id(artKey)
                        .transition(.opacity)
                }
            }
        }
        .clipped()
        .animation(.easeInOut(duration:0.35),value:art)
        .task(id:artKey) {
            let loaded = UIImage(contentsOfFile:song.cover.path)
            art = loaded
        }
    }
    private var placeholder: some View {
        let hue = Double(song.id.uuid.0)/255
        return ZStack {
            Color(hue:hue,saturation:0.5,brightness:0.48)
            Canvas { ctx,size in
                let w = size.width
                for i in 0..<16 {
                    let x = CGFloat(i)*w/21
                    let rect = CGRect(x:x-w*0.32,y:w*0.15-x*0.35,width:w*0.83,height:w*1.13)
                    ctx.stroke(Path(ellipseIn:rect),with:.color(.white.opacity(0.52)),lineWidth:w/145)
                }
            }
        }
    }
}

// MARK: - Library

struct Library: View {
    enum Sort: String, CaseIterable, Identifiable {
        case recent = "Recently added", title = "Song title", artist = "Artist"
        var id: Self { self }
    }
    private enum Sheet: Identifiable {
        case importer
        case edit(Song)
        var id: String {
            switch self {
            case .importer: return "importer"
            case .edit(let song): return "edit-" + song.id.uuidString
            }
        }
    }
    @EnvironmentObject var p: Player
    @AppStorage("librarySort") private var sort: Sort = .recent
    @State private var query = ""
    @State private var favorites = false
    @State private var sheet: Sheet?
    @State private var expanded = false
    @State private var deleting: Song?

    private var filtered: [Song] {
        let term = query.trimmingCharacters(in:.whitespacesAndNewlines)
        let matches = p.songs.filter { song in
            guard !favorites || song.favorite else { return false }
            guard !term.isEmpty else { return true }
            return song.title.localizedCaseInsensitiveContains(term)
                || song.artist.localizedCaseInsensitiveContains(term)
                || song.albumName.localizedCaseInsensitiveContains(term)
        }
        switch sort {
        case .recent: return matches
        case .title: return matches.sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
        case .artist: return matches.sorted {
            let order = $0.artist.localizedStandardCompare($1.artist)
            return order == .orderedSame ? $0.title.localizedStandardCompare($1.title) == .orderedAscending : order == .orderedAscending
        }
        }
    }

    var body: some View {
        ZStack {
            background
            ScrollView {
                VStack(alignment:.leading,spacing:18) {
                    header
                    if p.songs.isEmpty { emptyLibrary }
                    else {
                        searchField
                        filters
                        songList
                    }
                }
                .padding(.horizontal,22)
                .padding(.top,18)
                .padding(.bottom,30)
                .frame(maxWidth:860)
                .frame(maxWidth:.infinity)
            }
            .scrollDismissesKeyboard(.interactively)
        }
        .frame(maxWidth:.infinity,maxHeight:.infinity)
        .safeAreaInset(edge:.bottom,spacing:4) {
            if let song = p.song {
                MiniPlayer(song:song) { expanded = true }
                    .transition(.move(edge:.bottom).combined(with:.opacity))
            }
        }
        .animation(.spring(response:0.45,dampingFraction:0.85),value:p.current)
        .animation(.easeInOut(duration:0.25),value:p.songs.isEmpty)
        .sheet(item:$sheet) { item in
            switch item {
            case .importer:
                AudioImportPicker { urls in
                    sheet = nil
                    guard !urls.isEmpty else { return }
                    Task { await p.add(urls) }
                }
            case .edit(let song):
                Editor(draft:song)
            }
        }
        .confirmationDialog("Delete this copy?",isPresented:Binding(get:{ deleting != nil },set:{ if !$0 { deleting = nil } }),presenting:deleting) { item in
            Button("Delete " + item.title,role:.destructive) { p.remove(item) }
        }
        .fullScreenCover(isPresented:$expanded) { NowPlaying().tint(leaf) }
        .alert("ShrubMusic",isPresented:Binding(get:{ !p.message.isEmpty && !expanded && sheet == nil },set:{ if !$0 { p.message = "" } })) {
            Button("OK") {}
        } message: { Text(p.message) }
    }

    private var background: some View {
        ZStack {
            ink
            RadialGradient(colors:[leaf.opacity(0.17),ink.opacity(0)],center:.top,startRadius:0,endRadius:430)
        }
        .ignoresSafeArea()
    }

    private var header: some View {
        HStack(alignment:.center,spacing:10) {
            VStack(alignment:.leading,spacing:4) {
                Label("SHRUBMUSIC",systemImage:"leaf.fill")
                    .font(.caption.weight(.bold)).tracking(1.8).foregroundStyle(leafLight)
                Text("Library").font(.largeTitle.bold()).accessibilityAddTraits(.isHeader)
                if !p.songs.isEmpty {
                    Text(p.songs.count == 1 ? "1 song on this device" : "\(p.songs.count) songs on this device")
                        .font(.subheadline).foregroundStyle(.secondary)
                        .contentTransition(.numericText())
                }
            }
            Spacer(minLength:8)
            if !p.songs.isEmpty {
                Button { haptic(); p.playRandom() } label: {
                    Image(systemName:"shuffle").font(.subheadline.weight(.semibold))
                        .frame(width:44,height:44).contentShape(Circle())
                }
                .buttonStyle(PressStyle())
                .shrubGlass(radius:22,interactive:true)
                .accessibilityLabel("Shuffle all songs")
            }
            Button { haptic(); sheet = .importer } label: {
                HStack(spacing:8) {
                    if p.importing { ProgressView().controlSize(.small) }
                    else { Image(systemName:"plus") }
                    Text(p.importing ? "Importing…" : "Import")
                }
                .font(.subheadline.weight(.semibold)).padding(.horizontal,14).frame(minHeight:44)
                .contentShape(Capsule())
            }
            .buttonStyle(PressStyle())
            .shrubGlass(radius:22,interactive:true)
            .disabled(p.importing)
        }
        .padding(.bottom,4)
    }

    private var emptyLibrary: some View {
        VStack(spacing:16) {
            ZStack {
                Circle().fill(LinearGradient(colors:[leaf.opacity(0.38),leaf.opacity(0.08)],startPoint:.topLeading,endPoint:.bottomTrailing))
                Image(systemName:"music.note.list").font(.system(size:28,weight:.semibold)).foregroundStyle(leafLight)
            }
            .frame(width:84,height:84)
            .overlay(Circle().strokeBorder(.white.opacity(0.10),lineWidth:1))
            Text("Your music, offline").font(.title2.bold())
            Text("Import songs from Files. They stay on this device, and missing artwork, album and artist details fill in automatically.")
                .font(.subheadline).foregroundStyle(.secondary)
                .multilineTextAlignment(.center).frame(maxWidth:320)
            Button { haptic(); sheet = .importer } label: {
                Label("Choose audio files",systemImage:"plus").font(.subheadline.weight(.semibold))
                    .padding(.horizontal,18).frame(minHeight:48).contentShape(Capsule())
            }
            .buttonStyle(PressStyle())
            .shrubGlass(radius:24,interactive:true)
            .disabled(p.importing)
        }
        .padding(30).frame(maxWidth:.infinity)
        .background(Color.white.opacity(0.045),in:RoundedRectangle(cornerRadius:26,style:.continuous))
        .overlay(RoundedRectangle(cornerRadius:26,style:.continuous).strokeBorder(.white.opacity(0.06),lineWidth:1))
    }

    private var searchField: some View {
        HStack(spacing:10) {
            Image(systemName:"magnifyingglass").foregroundStyle(.secondary).accessibilityHidden(true)
            TextField("Search songs, artists or albums",text:$query).autocorrectionDisabled().submitLabel(.search)
            if !query.isEmpty {
                Button { query = ""; haptic(.rigid) } label: {
                    Image(systemName:"xmark.circle.fill").foregroundStyle(.secondary)
                        .frame(width:40,height:40).contentShape(Circle())
                }
                .buttonStyle(PressStyle(scale:0.86))
                .accessibilityLabel("Clear search")
                .transition(.opacity.combined(with:.scale))
            }
        }
        .font(.body).padding(.leading,14).padding(.trailing,query.isEmpty ? 14 : 4).frame(minHeight:48)
        .background(Color.white.opacity(0.07),in:RoundedRectangle(cornerRadius:16,style:.continuous))
        .overlay(RoundedRectangle(cornerRadius:16,style:.continuous).strokeBorder(.white.opacity(0.06),lineWidth:1))
        .animation(.easeInOut(duration:0.18),value:query.isEmpty)
    }

    private var filters: some View {
        HStack(spacing:6) {
            filter("All songs",selected:!favorites) { favorites = false }
            filter("Favorites",selected:favorites) { favorites = true }
            Spacer(minLength:0)
            Menu {
                Picker("Sort songs",selection:$sort) {
                    ForEach(Sort.allCases) { option in Text(option.rawValue).tag(option) }
                }
            } label: {
                Image(systemName:"arrow.up.arrow.down").font(.subheadline.weight(.semibold))
                    .frame(width:44,height:44).contentShape(Circle())
            }
            .accessibilityLabel("Sort songs")
            .accessibilityValue(sort.rawValue)
        }
    }

    private func filter(_ title: String,selected: Bool,action: @escaping () -> Void) -> some View {
        Button {
            haptic(.soft)
            action()
        } label: {
            Text(title).font(.subheadline.weight(.semibold)).lineLimit(1)
                .padding(.horizontal,13).frame(minHeight:44)
                .foregroundStyle(selected ? leafLight : Color.white.opacity(0.70))
                .background(selected ? leaf.opacity(0.20) : Color.clear,in:Capsule())
                .overlay(Capsule().strokeBorder(selected ? leaf.opacity(0.35) : Color.clear,lineWidth:1))
                .contentShape(Capsule())
        }
        .buttonStyle(PressStyle(scale:0.95))
        .accessibilityAddTraits(selected ? .isSelected : [])
        .animation(.spring(response:0.3,dampingFraction:0.8),value:selected)
    }

    private var songList: some View {
        let songs = filtered
        return LazyVStack(alignment:.leading,spacing:0) {
            if songs.isEmpty {
                ContentUnavailableView(favorites && query.isEmpty ? "No favorites yet" : "No songs found",
                    systemImage:favorites ? "heart" : "magnifyingglass",
                    description:Text(query.isEmpty ? "Save tracks using the heart in Now Playing." : "Try a different song title, artist or album."))
                    .padding(.vertical,10)
            } else {
                ForEach(songs) { song in
                    if song.id != songs.first?.id { Divider().padding(.leading,72).opacity(0.6) }
                    songRow(song)
                        .transition(.opacity)
                }
            }
        }
        .background(Color.white.opacity(0.04),in:RoundedRectangle(cornerRadius:22,style:.continuous))
        .overlay(RoundedRectangle(cornerRadius:22,style:.continuous).strokeBorder(.white.opacity(0.05),lineWidth:1))
        .animation(.easeInOut(duration:0.22),value:favorites)
        .animation(.easeInOut(duration:0.2),value:sort)
    }

    private func subtitle(_ song: Song) -> String {
        var parts = [song.artist.isEmpty ? "Unknown artist" : song.artist]
        if !song.albumName.isEmpty { parts.append(song.albumName) }
        return parts.joined(separator:" • ")
    }

    private func songRow(_ song: Song) -> some View {
        let isCurrent = p.current == song.id
        return HStack(spacing:2) {
            Button {
                if p.current != song.id {
                    haptic()
                    p.play(song)
                    expanded = true
                } else {
                    expanded = true
                }
            } label: {
                HStack(spacing:13) {
                    Sleeve(song:song).frame(width:48,height:48).clipShape(.rect(cornerRadius:11))
                        .shadow(color:.black.opacity(0.3),radius:5,y:2)
                    VStack(alignment:.leading,spacing:3) {
                        Text(song.title).font(.body.weight(.semibold))
                            .foregroundStyle(isCurrent ? leafLight : Color.white)
                        Text(subtitle(song)).font(.subheadline).foregroundStyle(.secondary)
                    }.lineLimit(1)
                    Spacer(minLength:4)
                    if isCurrent {
                        PlayingBars(playing:p.playing).frame(width:16,height:14)
                            .transition(.opacity.combined(with:.scale))
                    }
                    Text(clock(song.length)).font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                }
                .frame(maxWidth:.infinity,alignment:.leading)
                .padding(.vertical,8)
                .contentShape(Rectangle())
            }
            .buttonStyle(RowPressStyle())
            .accessibilityHint(isCurrent ? "Opens Now Playing" : "Plays this song")
            Menu {
                Button { p.enqueue(song); haptic() } label: { Label("Add to queue",systemImage:"text.line.first.and.arrowtriangle.forward") }
                Button {
                    var copy = song; copy.favorite.toggle(); p.update(copy); haptic()
                } label: { Label(song.favorite ? "Remove from favorites" : "Add to favorites",systemImage:song.favorite ? "heart.slash" : "heart") }
                Button { haptic(); sheet = .edit(song) } label: { Label("Edit details and lyrics",systemImage:"slider.horizontal.3") }
                Button(role:.destructive) { deleting = song } label: { Label("Delete local copy",systemImage:"trash") }
            } label: {
                Image(systemName:"ellipsis").font(.body.weight(.semibold)).foregroundStyle(.white.opacity(0.7))
                    .frame(width:44,height:44).contentShape(Rectangle())
            }
            .accessibilityLabel("Actions for \(song.title)")
        }
        .padding(.leading,12).padding(.trailing,2)
        .background(isCurrent ? leaf.opacity(0.08) : Color.clear)
        .animation(.easeInOut(duration:0.25),value:isCurrent)
    }
}

struct PlayingBars: View {
    let playing: Bool
    var body: some View {
        TimelineView(.animation(minimumInterval:1/20,paused:!playing)) { context in
            let t = context.date.timeIntervalSinceReferenceDate
            HStack(alignment:.bottom,spacing:2) {
                ForEach(0..<3,id:\.self) { i in
                    let level = playing ? (0.45 + 0.55*abs(sin(t*5 + Double(i)*1.7))) : 0.45
                    Capsule().fill(playing ? leafLight : Color.white.opacity(0.55))
                        .frame(width:3,height:14*CGFloat(level))
                }
            }
        }
        .frame(width:16,height:14,alignment:.bottom)
        .accessibilityHidden(true)
    }
}

struct MiniPlayer: View {
    @EnvironmentObject var p: Player
    let song: Song
    let open: () -> Void
    var body: some View {
        VStack(spacing:7) {
            HStack(spacing:6) {
                Button(action:open) {
                    HStack(spacing:11) {
                        Sleeve(song:song).frame(width:44,height:44).clipShape(.rect(cornerRadius:10))
                        VStack(alignment:.leading,spacing:2) {
                            Text(song.title).font(.subheadline.weight(.semibold)).lineLimit(1)
                            Text(song.artist.isEmpty ? "Unknown artist" : song.artist).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                        }
                        Spacer(minLength:4)
                    }
                    .frame(minHeight:44).contentShape(Rectangle())
                }
                .buttonStyle(RowPressStyle())
                .accessibilityHint("Opens Now Playing")
                Button { haptic(); p.toggle() } label: {
                    Image(systemName:p.playing ? "pause.fill" : "play.fill")
                        .font(.headline).contentTransition(.symbolEffect(.replace))
                        .frame(width:44,height:44).contentShape(Circle())
                }
                .buttonStyle(PressStyle(scale:0.85))
                .animation(.snappy(duration:0.25),value:p.playing)
                .accessibilityLabel(p.playing ? "Pause" : "Play")
                Button { haptic(); p.skip(1) } label: {
                    Image(systemName:"forward.fill").font(.headline).frame(width:44,height:44).contentShape(Circle())
                }
                .buttonStyle(PressStyle(scale:0.85))
                .accessibilityLabel("Next track")
            }
            TimelineView(.periodic(from:.now,by:0.2)) { _ in
                let fraction = song.length > 0 ? min(1,max(0,p.liveTime/song.length)) : 0
                Capsule().fill(.white.opacity(0.16)).frame(height:2.5)
                    .overlay(alignment:.leading) {
                        GeometryReader { geo in
                            Capsule().fill(leaf).frame(width:max(2.5,geo.size.width*CGFloat(fraction)))
                        }
                    }
                    .animation(.linear(duration:0.2),value:fraction)
            }
            .frame(height:3)
        }
        .padding(.horizontal,13).padding(.vertical,10)
        .shrubGlass(radius:24,interactive:true)
        .frame(maxWidth:610)
        .padding(.horizontal,14).padding(.bottom,5)
        .frame(maxWidth:.infinity)
    }
}

// Use import (copy) mode: Files hands us temporary local copies, not
// in-place references to documents owned by a Files provider.
@MainActor
private struct AudioImportPicker: UIViewControllerRepresentable {
    let didFinish: ([URL]) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(didFinish:didFinish) }

    func makeUIViewController(context: Context) -> UIDocumentPickerViewController {
        let picker = UIDocumentPickerViewController(forOpeningContentTypes:[.audio],asCopy:true)
        picker.allowsMultipleSelection = true
        picker.delegate = context.coordinator
        return picker
    }

    func updateUIViewController(_ picker: UIDocumentPickerViewController, context: Context) {
        context.coordinator.didFinish = didFinish
    }

    @MainActor
    final class Coordinator: NSObject, UIDocumentPickerDelegate {
        var didFinish: ([URL]) -> Void

        init(didFinish: @escaping ([URL]) -> Void) { self.didFinish = didFinish }

        func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
            didFinish(urls)
        }

        func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController) {
            didFinish([])
        }
    }
}

// MARK: - Now Playing

struct NowPlaying: View {
    private enum Panel: Identifiable {
        case queue
        case edit(Song)
        var id: String {
            switch self {
            case .queue: return "queue"
            case .edit(let song): return "edit-" + song.id.uuidString
            }
        }
    }
    @EnvironmentObject var p: Player
    @Environment(\.dismiss) private var dismiss
    @State private var panel: Panel?
    @State private var showWords = false
    @State private var showRemaining = false

    var body: some View {
        GeometryReader { geo in
            if let song = p.song {
                let split = geo.size.width >= 620 && (geo.size.width > geo.size.height || geo.size.width >= 1000)
                let margin: CGFloat = geo.size.width < 400 ? 20 : 30
                let lyricSpace: CGFloat = p.lines.isEmpty ? 0 : 62
                let coverSize = split
                    ? max(140,min(geo.size.width*0.37,geo.size.height-120-lyricSpace,450))
                    : max(118,min(geo.size.width-margin*2,max(150,geo.size.height-330-lyricSpace),460))
                VStack(spacing:0) {
                    header
                        .frame(maxWidth:980)
                        .padding(.horizontal,margin)
                        .padding(.vertical,6)
                    ScrollView {
                        let layout = split ? AnyLayout(HStackLayout(spacing:34)) : AnyLayout(VStackLayout(spacing:20))
                        layout {
                            VStack(spacing:12) {
                                Sleeve(song:song)
                                    .frame(width:coverSize,height:coverSize)
                                    .clipShape(.rect(cornerRadius:26))
                                    .shadow(color:.black.opacity(0.42),radius:24,y:12)
                                    .overlay(RoundedRectangle(cornerRadius:26,style:.continuous).strokeBorder(.white.opacity(0.08),lineWidth:1))
                                    .accessibilityHidden(true)
                                if !p.lines.isEmpty {
                                    CurrentLyric(song:song)
                                        .frame(width:coverSize)
                                        .transition(.opacity)
                                }
                            }
                            controls(song,tight:split && geo.size.height < 420)
                                .frame(maxWidth:split ? 390 : min(460,geo.size.width-margin*2))
                        }
                        .padding(.horizontal,margin)
                        .padding(.vertical,12)
                        .frame(maxWidth:.infinity,minHeight:max(0,geo.size.height-68))
                    }
                    .scrollBounceBehavior(.basedOnSize)
                }
                .frame(maxWidth:.infinity,maxHeight:.infinity)
                .background { AlbumBackdrop(song:song,opacity:0.72) }
                .animation(.easeInOut(duration:0.3),value:p.lines.isEmpty)
            } else {
                VStack { header; Spacer() }
                    .padding(.horizontal,22)
                    .background(ink.ignoresSafeArea())
            }
        }
        .foregroundStyle(.white)
        .alert("Playback",isPresented:Binding(get:{ !p.message.isEmpty && !showWords },set:{ if !$0 { p.message = "" } })) {
            Button("OK") {}
        } message: { Text(p.message) }
        .fullScreenCover(isPresented:$showWords) { LyricsScreen() }
        .sheet(item:$panel) { item in
            switch item {
            case .queue: queueSheet
            case .edit(let song): Editor(draft:song)
            }
        }
    }

    private var header: some View {
        ZStack {
            Text("NOW PLAYING").font(.caption.weight(.semibold)).tracking(2.2)
                .foregroundStyle(.white.opacity(0.72)).accessibilityAddTraits(.isHeader)
            HStack {
                Button { haptic(); dismiss() } label: {
                    Image(systemName:"chevron.down").font(.subheadline.weight(.bold))
                        .frame(width:46,height:46).contentShape(Circle())
                }
                .buttonStyle(PressStyle(scale:0.9))
                .shrubGlass(radius:23,interactive:true)
                .accessibilityLabel("Close Now Playing")
                Spacer()
            }
        }
    }

    private func subtitle(_ song: Song) -> String {
        var parts = [song.artist.isEmpty ? "Unknown artist" : song.artist]
        if !song.albumName.isEmpty { parts.append(song.albumName) }
        return parts.joined(separator:" • ")
    }

    private func controls(_ song: Song,tight: Bool) -> some View {
        VStack(spacing:tight ? 10 : 16) {
            HStack(alignment:.center,spacing:6) {
                VStack(alignment:.leading,spacing:4) {
                    Text(song.title).font(.title2.weight(.bold)).lineLimit(2)
                        .contentTransition(.opacity)
                    Text(subtitle(song)).font(.subheadline)
                        .foregroundStyle(.white.opacity(0.72)).lineLimit(1)
                        .contentTransition(.opacity)
                }
                .frame(maxWidth:.infinity,alignment:.leading)
                .animation(.easeInOut(duration:0.25),value:song.id)
                Button {
                    haptic(.medium)
                    var copy = song; copy.favorite.toggle(); p.update(copy)
                } label: {
                    Image(systemName:song.favorite ? "heart.fill" : "heart")
                        .font(.body.weight(.semibold))
                        .foregroundStyle(song.favorite ? leafLight : Color.white)
                        .symbolEffect(.bounce,value:song.favorite)
                        .contentTransition(.symbolEffect(.replace))
                        .frame(width:44,height:44).contentShape(Circle())
                }
                .buttonStyle(PressStyle(scale:0.82))
                .animation(.spring(response:0.3,dampingFraction:0.6),value:song.favorite)
                .accessibilityLabel(song.favorite ? "Remove from favorites" : "Add to favorites")
            }
            VStack(spacing:4) {
                SeekBar(range:song.length)
                TimelineView(.periodic(from:.now,by:0.2)) { _ in
                    HStack {
                        Text(clock(p.liveTime))
                        Spacer()
                        Button { showRemaining.toggle(); haptic(.rigid) } label: {
                            Text(showRemaining ? "−" + clock(max(0,song.length-p.liveTime)) : clock(song.length))
                                .padding(.vertical,6).padding(.leading,12).contentShape(Rectangle())
                        }
                        .buttonStyle(PressStyle(scale:0.96))
                        .accessibilityHint("Toggles between duration and time remaining")
                    }
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.white.opacity(0.7))
                }
            }
            transportRow
            HStack(spacing:8) {
                action("Lyrics",icon:"quote.bubble") { haptic(); showWords = true }
                action("Up Next",icon:"list.bullet",badge:p.upcoming.count) { haptic(); panel = .queue }
                action("Edit",icon:"slider.horizontal.3") { haptic(); panel = .edit(song) }
            }
        }
    }

    private var transportRow: some View {
        HStack(spacing:2) {
            transport("shuffle",label:"Shuffle",active:p.shuffle) { haptic(); p.shuffle.toggle() }
            Spacer(minLength:0)
            transport("backward.fill",label:"Previous song",primary:true) { haptic(); p.skip(-1) }
            Spacer(minLength:0)
            Button { haptic(.medium); p.toggle() } label: {
                Image(systemName:p.playing ? "pause.fill" : "play.fill")
                    .font(.title2.weight(.bold))
                    .foregroundStyle(ink)
                    .contentTransition(.symbolEffect(.replace))
                    .frame(width:64,height:64)
                    .background(LinearGradient(colors:[leafLight,leaf],startPoint:.topLeading,endPoint:.bottomTrailing),in:Circle())
                    .overlay(Circle().strokeBorder(.white.opacity(0.22),lineWidth:1))
                    .shadow(color:leaf.opacity(0.45),radius:14,y:6)
                    .contentShape(Circle())
            }
            .buttonStyle(PressStyle(scale:0.9))
            .animation(.spring(response:0.3,dampingFraction:0.7),value:p.playing)
            .accessibilityLabel(p.playing ? "Pause" : "Play")
            Spacer(minLength:0)
            transport("forward.fill",label:"Next song",primary:true) { haptic(); p.skip(1) }
            Spacer(minLength:0)
            transport(p.looping ? "repeat.1" : "repeat",label:"Repeat current song",active:p.looping) { haptic(); p.looping.toggle() }
        }
    }

    private func transport(_ icon: String,label: String,primary: Bool = false,active: Bool = false,action: @escaping () -> Void) -> some View {
        Button(action:action) {
            Image(systemName:icon)
                .font(primary ? .title3.weight(.semibold) : .subheadline.weight(.semibold))
                .foregroundStyle(active ? leafLight : (primary ? Color.white : Color.white.opacity(0.64)))
                .contentTransition(.symbolEffect(.replace))
                .frame(width:44,height:44).contentShape(Circle())
        }
        .buttonStyle(PressStyle(scale:0.84))
        .animation(.easeInOut(duration:0.2),value:active)
        .accessibilityLabel(label)
        .accessibilityAddTraits(active ? .isSelected : [])
    }

    private func action(_ title: String,icon: String,badge: Int = 0,perform: @escaping () -> Void) -> some View {
        Button(action:perform) {
            HStack(spacing:7) {
                Label(title,systemImage:icon).font(.subheadline.weight(.semibold)).lineLimit(1).minimumScaleFactor(0.8)
                if badge > 0 {
                    Text("\(badge)").font(.caption2.weight(.bold)).foregroundStyle(ink)
                        .padding(.horizontal,6).padding(.vertical,2)
                        .background(leafLight,in:Capsule())
                        .contentTransition(.numericText())
                }
            }
            .frame(maxWidth:.infinity,minHeight:46)
            .contentShape(Capsule())
        }
        .buttonStyle(PressStyle(scale:0.97))
        .shrubGlass(radius:23,interactive:true)
    }

    private var queueSheet: some View {
        NavigationStack {
            List {
                if p.upcoming.isEmpty {
                    ContentUnavailableView("The queue is empty",systemImage:"list.bullet",
                        description:Text("Choose Add to queue from a song’s menu in the library."))
                        .listRowBackground(Color.clear)
                }
                ForEach(p.upcoming) { next in
                    Button { haptic(); p.play(next); panel = nil } label: {
                        HStack(spacing:12) {
                            Sleeve(song:next).frame(width:46,height:46).clipShape(.rect(cornerRadius:10))
                            VStack(alignment:.leading,spacing:3) {
                                Text(next.title).font(.body.weight(.medium)).foregroundStyle(.primary).lineLimit(2)
                                Text(next.artist.isEmpty ? "Unknown artist" : next.artist)
                                    .font(.caption).foregroundStyle(.secondary).lineLimit(1)
                            }
                            Spacer(minLength:4)
                            Image(systemName:"play.fill").font(.caption.weight(.bold)).foregroundStyle(leaf)
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(RowPressStyle())
                    .swipeActions { Button("Remove",role:.destructive) { p.dequeue(next.id) } }
                }
            }
            .listStyle(.insetGrouped)
            .navigationTitle("Up Next")
            .toolbar {
                if !p.upcoming.isEmpty {
                    ToolbarItem(placement:.topBarLeading) { Button("Clear") { p.clearQueue(); haptic() } }
                }
                ToolbarItem(placement:.confirmationAction) { Button("Done") { panel = nil } }
            }
        }
        .tint(leaf)
    }
}

// Thin seek bar with a small round knob. Reads live time in its own TimelineView.
struct SeekBar: View {
    @EnvironmentObject private var p: Player
    let range: Double
    @State private var dragging = false
    @State private var dragValue: Double?
    private let trackHeight: CGFloat = 3.5
    private let knob: CGFloat = 11

    var body: some View {
        let limit = max(0.01,range)
        TimelineView(.animation(minimumInterval:1/30,paused:dragging)) { _ in
            let shown = min(max(0,dragValue ?? p.liveTime),limit)
            let fraction = CGFloat(min(1,max(0,shown/limit)))
            GeometryReader { geo in
                let inset = knob/2 + 1
                let usable = max(1,geo.size.width - inset*2)
                let size = knob + (dragging ? 4 : 0)
                ZStack(alignment:.leading) {
                    Capsule().fill(.white.opacity(0.18))
                        .frame(width:usable,height:trackHeight).offset(x:inset)
                    Capsule().fill(LinearGradient(colors:[leaf,leafLight],startPoint:.leading,endPoint:.trailing))
                        .frame(width:max(trackHeight,usable*fraction),height:trackHeight).offset(x:inset)
                    Circle().fill(.white)
                        .frame(width:size,height:size)
                        .shadow(color:.black.opacity(0.35),radius:3,y:1)
                        .offset(x:inset + usable*fraction - size/2)
                }
                .frame(width:geo.size.width,height:geo.size.height)
                .contentShape(Rectangle())
                .gesture(DragGesture(minimumDistance:0)
                    .onChanged { g in
                        if !dragging { dragging = true; haptic(.soft) }
                        let f = min(1,max(0,(g.location.x - inset)/usable))
                        dragValue = Double(f)*limit
                    }
                    .onEnded { g in
                        let f = min(1,max(0,(g.location.x - inset)/usable))
                        dragValue = nil
                        dragging = false
                        haptic()
                        p.seek(Double(f)*limit)
                    })
            }
        }
        .frame(height:30)
        .animation(.spring(response:0.25,dampingFraction:0.7),value:dragging)
        .accessibilityElement()
        .accessibilityLabel("Playback position")
        .accessibilityValue(clock(dragValue ?? p.liveTime))
        .accessibilityAdjustableAction { direction in
            let current = dragValue ?? p.liveTime
            switch direction {
            case .increment: p.seek(min(limit,current + 5))
            case .decrement: p.seek(max(0,current - 5))
            @unknown default: break
            }
        }
    }
}

// Current lyric line shown under the album art. Words fill smoothly; old lines fade out.
struct CurrentLyric: View {
    @EnvironmentObject private var p: Player
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let song: Song

    var body: some View {
        TimelineView(.animation(minimumInterval:1/30)) { _ in
            let now = p.liveTime*song.scale+song.offset
            let index = activeLine(p.lines,at:now)
            let visible = index.flatMap { now < lineEnd(p.lines,at:$0,duration:song.length) ? $0 : nil }
            ZStack {
                if let i = visible {
                    let line = p.lines[i]
                    karaokeText(line,end:lineEnd(p.lines,at:i,duration:song.length),now:now,size:18,weight:.semibold)
                        .multilineTextAlignment(.center)
                        .lineLimit(2)
                        .lineSpacing(2)
                        .shadow(color:.black.opacity(0.4),radius:8,y:2)
                        .padding(.horizontal,4)
                        .id(line.id)
                        .transition(.opacity)
                }
            }
            .frame(maxWidth:.infinity)
            .frame(height:52)
            .animation(reduceMotion ? nil : .easeInOut(duration:0.45),value:visible.map { p.lines[$0].id })
        }
    }
}

// MARK: - Shared styles and backdrop

extension View {
    // Non-interactive glass: interactive glass can swallow taps on buttons.
    @ViewBuilder
    func shrubGlass(radius: CGFloat = 22, interactive: Bool = false) -> some View {
        let shape = RoundedRectangle(cornerRadius:radius,style:.continuous)
        if #available(iOS 26, *) {
            self.glassEffect(.regular,in:shape)
        } else {
            self.background(.ultraThinMaterial,in:shape)
                .overlay { shape.strokeBorder(.white.opacity(0.12),lineWidth:1).allowsHitTesting(false) }
        }
    }
}

struct PressStyle: ButtonStyle {
    var scale: CGFloat = 0.96
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? scale : 1)
            .opacity(configuration.isPressed ? 0.82 : 1)
            .animation(.spring(response:0.25,dampingFraction:0.7),value:configuration.isPressed)
    }
}

struct RowPressStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .background(configuration.isPressed ? Color.white.opacity(0.07) : Color.clear)
            .opacity(configuration.isPressed ? 0.9 : 1)
            .animation(.easeOut(duration:0.14),value:configuration.isPressed)
    }
}

struct AlbumBackdrop: View {
    let song: Song
    var opacity: Double = 0.65
    @State private var artwork: UIImage?
    private var artKey: String { "\(song.id.uuidString)-\(song.artVersion ?? 0)" }

    var body: some View {
        GeometryReader { geo in
            ZStack {
                ink
                if let artwork {
                    Image(uiImage:artwork)
                        .resizable()
                        .scaledToFill()
                        .frame(width:geo.size.width,height:geo.size.height)
                        .clipped()
                        .scaleEffect(1.22)
                        .blur(radius:48,opaque:true)
                        .transition(.opacity)
                } else {
                    RadialGradient(colors:[leaf.opacity(0.25),ink],center:.topLeading,
                                   startRadius:0,endRadius:max(geo.size.width,geo.size.height)*0.9)
                }
                LinearGradient(colors:[.black.opacity(max(0,opacity-0.18)),.black.opacity(opacity)],
                               startPoint:.top,endPoint:.bottom)
            }
            .frame(width:geo.size.width,height:geo.size.height)
            .clipped()
            .animation(.easeInOut(duration:0.4),value:artwork)
        }
        .ignoresSafeArea()
        .accessibilityHidden(true)
        .allowsHitTesting(false)
        .task(id:artKey) {
            let loaded = UIImage(contentsOfFile:song.cover.path)
            artwork = loaded
        }
    }
}

// MARK: - Lyric text

// Fills each word from left to right as it plays. Inactive lines pass now = end for full white text.
func karaokeText(_ line: Line, end: Double, now: Double, size: CGFloat, weight: Font.Weight) -> Text {
    let font = Font.system(size:size,weight:weight)
    let words = karaokeWords(line,end:end)
    guard !words.isEmpty else {
        return Text(line.words).font(font).foregroundColor(.white)
    }
    var out = Text(verbatim:"")
    for word in words {
        out = out + Text(word.text).font(font).foregroundStyle(wordFill(karaokeProgress(word,at:now)))
    }
    return out
}

func wordFill(_ progress: Double) -> LinearGradient {
    let p = CGFloat(min(1,max(0,progress)))
    let sung = Color.white
    let unsung = Color.white.opacity(0.45)
    let full = LinearGradient(gradient:Gradient(colors:[sung,sung]),startPoint:.leading,endPoint:.trailing)
    let none = LinearGradient(gradient:Gradient(colors:[unsung,unsung]),startPoint:.leading,endPoint:.trailing)
    if p <= 0 { return none }
    if p >= 1 { return full }
    return LinearGradient(gradient:Gradient(stops:[
        .init(color:sung,location:0),
        .init(color:sung,location:p),
        .init(color:unsung,location:p),
        .init(color:unsung,location:1)
    ]),startPoint:.leading,endPoint:.trailing)
}

struct LyricRow: View {
    @EnvironmentObject private var p: Player
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let line: Line
    let active: Bool
    let end: Double
    let size: CGFloat
    let weight: Font.Weight
    let song: Song

    var body: some View {
        TimelineView(.animation(minimumInterval:1/30,paused:!active || reduceMotion)) { _ in
            let now = active ? p.liveTime*song.scale+song.offset : end
            karaokeText(line,end:end,now:now,size:size,weight:weight)
                .lineSpacing(5)
                .multilineTextAlignment(.leading)
                .shadow(color:active ? Color.white.opacity(0.18) : Color.clear,radius:10)
        }
        .opacity(active ? 1 : 0.58)
        .animation(reduceMotion ? nil : .easeInOut(duration:0.4),value:active)
    }
}

// MARK: - Lyrics screen

struct LyricsScreen: View {
    @EnvironmentObject private var p: Player
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @ScaledMetric(relativeTo:.largeTitle) private var lyricSize = 34.0
    @State private var edit: Song?
    @State private var follow = true
    @State private var active: UUID?

    // Updates the active line only when it changes, so the list does not redraw every frame.
    private func updateActive() {
        guard let song = p.song else {
            if active != nil { active = nil }
            return
        }
        let now = p.liveTime*song.scale+song.offset
        let id = p.lines.last { $0.time <= now }?.id
        if id != active { active = id }
    }

    var body: some View {
        ZStack {
            ink.ignoresSafeArea()
            if let song = p.song {
                AlbumBackdrop(song:song,opacity:0.74)
                VStack(spacing:0) {
                    header(song)
                    if !p.lines.isEmpty {
                        timedLyrics(song)
                    } else if !song.lyrics.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty {
                        ScrollView {
                            Text(song.lyrics)
                                .font(.system(size:lyricSize,weight:.bold))
                                .lineSpacing(7)
                                .textSelection(.enabled)
                                .frame(maxWidth:720,alignment:.leading)
                                .padding(.horizontal,24)
                                .padding(.vertical,28)
                                .frame(maxWidth:.infinity)
                        }
                    } else {
                        VStack(spacing:12) {
                            Image(systemName:"quote.bubble")
                                .font(.title)
                                .foregroundStyle(leafLight)
                                .accessibilityHidden(true)
                            Text("No lyrics yet").font(.title2.bold())
                            Text("Find a match or import your own lyrics.")
                                .font(.subheadline)
                                .foregroundStyle(.white.opacity(0.74))
                                .multilineTextAlignment(.center)
                            Button { haptic(); edit = song } label: {
                                Label("Find lyrics",systemImage:"magnifyingglass")
                                    .font(.subheadline.weight(.semibold))
                                    .padding(.horizontal,18)
                                    .frame(minHeight:44)
                                    .contentShape(Capsule())
                            }
                            .buttonStyle(PressStyle())
                            .shrubGlass(radius:22,interactive:true)
                            .padding(.top,8)
                        }
                        .padding(24)
                        .frame(maxWidth:.infinity,maxHeight:.infinity)
                    }
                    transport
                }
            } else {
                Button("Back to player") { dismiss() }.buttonStyle(.bordered)
            }
        }
        .foregroundStyle(.white)
        .sheet(item:$edit) { Editor(draft:$0) }
        .task(id:p.current) {
            active = nil
            while !Task.isCancelled {
                updateActive()
                try? await Task.sleep(nanoseconds:p.playing ? 80_000_000 : 400_000_000)
            }
        }
        .onDisappear { active = nil }
    }

    private func header(_ song: Song) -> some View {
        VStack(spacing:8) {
            ZStack {
                Text("Lyrics").font(.headline).accessibilityAddTraits(.isHeader)
                HStack {
                    Button { haptic(); dismiss() } label: {
                        Image(systemName:"chevron.down")
                            .font(.body.weight(.semibold))
                            .frame(width:44,height:44)
                            .contentShape(Circle())
                    }
                    .buttonStyle(PressStyle(scale:0.9))
                    .shrubGlass(radius:22,interactive:true)
                    .accessibilityLabel("Close lyrics")
                    Spacer(minLength:0)
                    Button { haptic(); edit = song } label: {
                        Label("Edit",systemImage:"pencil")
                            .font(.subheadline.weight(.semibold))
                            .padding(.horizontal,14)
                            .frame(height:44)
                            .contentShape(Capsule())
                    }
                    .buttonStyle(PressStyle(scale:0.9))
                    .shrubGlass(radius:22,interactive:true)
                    .accessibilityLabel("Edit song details and lyrics")
                }
            }
            Text(song.title)
                .font(.subheadline.weight(.medium))
                .foregroundStyle(.white.opacity(0.76))
                .lineLimit(1)
                .padding(.horizontal,88)
        }
        .frame(maxWidth:800)
        .padding(.horizontal,20)
        .padding(.vertical,8)
    }

    private func timedLyrics(_ song: Song) -> some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment:.leading,spacing:20) {
                    ForEach(Array(p.lines.enumerated()),id:\.element.id) { index, line in
                        Button {
                            haptic(.light)
                            p.seek((line.time-song.offset)/song.scale)
                            active = line.id
                        } label: {
                            LyricRow(line:line,active:active == line.id,
                                     end:lineEnd(p.lines,at:index,duration:song.length),
                                     size:horizontalSizeClass == .regular ? lyricSize*1.12 : lyricSize,
                                     weight:.bold,song:song)
                                .frame(maxWidth:.infinity,alignment:.leading)
                                .padding(.vertical,4)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(RowPressStyle())
                        .id(line.id)
                        .accessibilityHint("Play from this line")
                        .accessibilityAddTraits(active == line.id ? .isSelected : [])
                    }
                }
                .padding(.vertical,130)
                .frame(maxWidth:720)
                .padding(.horizontal,24)
                .frame(maxWidth:.infinity)
            }
            .scrollIndicators(.hidden)
            .mask(LinearGradient(stops:[
                .init(color:.clear,location:0),
                .init(color:.black,location:0.14),
                .init(color:.black,location:0.84),
                .init(color:.clear,location:1)
            ],startPoint:.top,endPoint:.bottom))
            .onChange(of:active,initial:true) { _,id in
                if follow, let id {
                    withAnimation(reduceMotion ? nil : .spring(response:0.6,dampingFraction:0.86)) { proxy.scrollTo(id,anchor:.center) }
                }
            }
            .onChange(of:follow) { _,enabled in
                if enabled, let active {
                    withAnimation(reduceMotion ? nil : .spring(response:0.6,dampingFraction:0.86)) { proxy.scrollTo(active,anchor:.center) }
                }
            }
        }
    }

    private var transport: some View {
        HStack(spacing:8) {
            Button { haptic(); p.skip(-1) } label: {
                Image(systemName:"backward.fill").frame(minWidth:44,minHeight:44).contentShape(Rectangle())
            }
            .buttonStyle(PressStyle(scale:0.84))
            .accessibilityLabel("Previous track")
            Button { haptic(.medium); p.toggle() } label: {
                Image(systemName:p.playing ? "pause.fill" : "play.fill")
                    .contentTransition(.symbolEffect(.replace))
                    .frame(minWidth:52,minHeight:44).contentShape(Rectangle())
            }
            .buttonStyle(PressStyle(scale:0.84))
            .animation(.snappy(duration:0.25),value:p.playing)
            .accessibilityLabel(p.playing ? "Pause" : "Play")
            Button { haptic(); p.skip(1) } label: {
                Image(systemName:"forward.fill").frame(minWidth:44,minHeight:44).contentShape(Rectangle())
            }
            .buttonStyle(PressStyle(scale:0.84))
            .accessibilityLabel("Next track")
            if !p.lines.isEmpty {
                Divider().frame(height:24).overlay(.white.opacity(0.12))
                Button { haptic(); follow.toggle() } label: {
                    Image(systemName:follow ? "location.fill" : "location")
                        .foregroundStyle(follow ? leafLight : .white)
                        .frame(minWidth:44,minHeight:44).contentShape(Rectangle())
                }
                .buttonStyle(PressStyle(scale:0.84))
                .accessibilityLabel("Follow current lyric")
                .accessibilityValue(follow ? "On" : "Off")
            }
        }
        .font(.headline)
        .padding(.horizontal,10)
        .padding(.vertical,4)
        .shrubGlass(radius:30,interactive:true)
        .padding(.top,8)
        .padding(.bottom,8)
    }
}
