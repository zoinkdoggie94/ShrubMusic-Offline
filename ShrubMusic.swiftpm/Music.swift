import SwiftUI
import UniformTypeIdentifiers
import UIKit

let leaf = Color(red:0.18,green:0.62,blue:0.38)
let ink = Color(red:0.055,green:0.063,blue:0.068)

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
    var body: some View {
        Color.clear.aspectRatio(1,contentMode:.fit).overlay {
            if let art { Image(uiImage:art).resizable().scaledToFill() }
            else {
                let hue = Double(song.id.uuid.0)/255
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
        }.clipped()
        .task(id:song.id) { art = UIImage(contentsOfFile:song.cover.path) }
    }
}

struct Library: View {
    enum Sort: String, CaseIterable, Identifiable {
        case recent = "Recently added", title = "Song title", artist = "Artist"
        var id: Self { self }
    }
    @EnvironmentObject var p: Player
    @AppStorage("librarySort") private var sort: Sort = .recent
    @State private var query = ""
    @State private var favorites = false
    @State private var picking = false
    @State private var expanded = false
    @State private var deleting: Song?

    private var filtered: [Song] {
        let term = query.trimmingCharacters(in:.whitespacesAndNewlines)
        let matches = p.songs.filter { (!favorites || $0.favorite) && (term.isEmpty || $0.query.localizedCaseInsensitiveContains(term)) }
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
        ScrollView {
            VStack(alignment:.leading,spacing:17) {
                header
                if p.songs.isEmpty { emptyLibrary }
                else {
                    searchField
                    filters
                    songList
                }
            }
            .padding(.horizontal,22)
            .padding(.top,22)
            .padding(.bottom,30)
            .frame(maxWidth:860)
            .frame(maxWidth:.infinity)
        }
        .scrollDismissesKeyboard(.interactively)
        .frame(maxWidth:.infinity,maxHeight:.infinity)
        .background(ink.ignoresSafeArea())
        .safeAreaInset(edge:.bottom,spacing:4) {
            if let song = p.song { miniPlayer(song) }
        }
        .sheet(isPresented:$picking) {
            AudioImportPicker { urls in
                picking = false
                guard !urls.isEmpty else { return }
                Task { await p.add(urls) }
            }
        }
        .confirmationDialog("Delete this copy?",isPresented:Binding(get:{ deleting != nil },set:{ if !$0 { deleting = nil } }),presenting:deleting) { item in
            Button("Delete " + item.title,role:.destructive) { p.remove(item) }
        }
        .fullScreenCover(isPresented:$expanded) { NowPlaying().tint(leaf) }
        .alert("ShrubMusic",isPresented:Binding(get:{ !p.message.isEmpty && !expanded && !picking },set:{ if !$0 { p.message = "" } })) {
            Button("OK") {}
        } message: { Text(p.message) }
    }

    private var header: some View {
        HStack(alignment:.center) {
            VStack(alignment:.leading,spacing:4) {
                Label("SHRUBMUSIC",systemImage:"leaf.fill")
                    .font(.caption.weight(.semibold)).tracking(1.6).foregroundStyle(leaf)
                Text("Library").font(.largeTitle.bold()).accessibilityAddTraits(.isHeader)
                if !p.songs.isEmpty {
                    Text(p.songs.count == 1 ? "1 song on this device" : "\(p.songs.count) songs on this device")
                        .font(.subheadline).foregroundStyle(.secondary)
                }
            }
            Spacer(minLength:8)
            Button { picking = true } label: {
                HStack(spacing:8) {
                    if p.importing { ProgressView().controlSize(.small) }
                    else { Image(systemName:"plus") }
                    Text(p.importing ? "Importing…" : "Import")
                }
                .font(.subheadline.weight(.semibold)).padding(.horizontal,14).frame(minHeight:44)
                .shrubGlass(radius:22,interactive:true)
            }
            .buttonStyle(.plain).disabled(p.importing)
        }
        .padding(.bottom,4)
    }

    private var emptyLibrary: some View {
        VStack(spacing:14) {
            Image(systemName:"music.note.list").font(.largeTitle.weight(.semibold))
                .foregroundStyle(leaf).frame(width:72,height:72)
                .background(leaf.opacity(0.13),in:RoundedRectangle(cornerRadius:22))
            Text("Your music, offline").font(.title2.bold())
            Text("Import songs from Files. They’ll stay on this device so you can listen anywhere.")
                .font(.subheadline).foregroundStyle(.secondary)
                .multilineTextAlignment(.center).frame(maxWidth:300)
            Button { picking = true } label: {
                Text("Choose audio files").font(.subheadline.weight(.semibold))
                    .padding(.horizontal,16).frame(minHeight:44).shrubGlass(radius:22,interactive:true)
            }
            .buttonStyle(.plain).disabled(p.importing)
        }
        .padding(28).frame(maxWidth:.infinity)
        .background(Color.white.opacity(0.045),in:RoundedRectangle(cornerRadius:24))
    }

    private var searchField: some View {
        HStack(spacing:10) {
            Image(systemName:"magnifyingglass").foregroundStyle(.secondary).accessibilityHidden(true)
            TextField("Search songs or artists",text:$query).autocorrectionDisabled()
            if !query.isEmpty {
                Button { query = "" } label: {
                    Image(systemName:"xmark.circle.fill").foregroundStyle(.secondary).frame(width:44,height:44)
                }.buttonStyle(.plain).accessibilityLabel("Clear search")
            }
        }
        .font(.body).padding(.horizontal,14).frame(minHeight:46)
        .background(Color.white.opacity(0.07),in:RoundedRectangle(cornerRadius:15))
    }

    private var filters: some View {
        HStack(spacing:4) {
            filter("All songs",selected:!favorites) { favorites = false }
            filter("Favorites",selected:favorites) { favorites = true }
            Spacer(minLength:0)
            Menu {
                Picker("Sort songs",selection:$sort) {
                    ForEach(Sort.allCases) { option in Text(option.rawValue).tag(option) }
                }
            } label: {
                Image(systemName:"arrow.up.arrow.down").font(.subheadline.weight(.semibold)).frame(width:44,height:44)
            }
            .accessibilityLabel("Sort songs")
            .accessibilityValue(sort.rawValue)
        }
    }

    private func filter(_ title: String, selected: Bool, action: @escaping () -> Void) -> some View {
        Button(action:action) {
            Text(title).font(.subheadline.weight(.semibold)).lineLimit(1)
                .padding(.horizontal,12).frame(minHeight:44)
                .foregroundStyle(selected ? leaf : Color.white.opacity(0.70))
                .background(selected ? leaf.opacity(0.13) : Color.clear,in:Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private var songList: some View {
        let songs = filtered
        return LazyVStack(alignment:.leading,spacing:0) {
            if songs.isEmpty {
                ContentUnavailableView(favorites && query.isEmpty ? "No favorites yet" : "No songs found",
                    systemImage:favorites ? "heart" : "magnifyingglass",
                    description:Text(query.isEmpty ? "Save tracks using the heart in Now Playing." : "Try a different song title or artist."))
            } else {
                ForEach(songs) { song in
                    if song.id != songs.first?.id { Divider().padding(.leading,68) }
                    songRow(song)
                }
            }
        }
        .background(Color.white.opacity(0.04),in:RoundedRectangle(cornerRadius:19))
    }

    private func songRow(_ song: Song) -> some View {
        HStack(spacing:4) {
            Button {
                if p.current != song.id { p.play(song) }
                expanded = p.current == song.id
            } label: {
                HStack(spacing:12) {
                    Sleeve(song:song).frame(width:44,height:44).clipShape(.rect(cornerRadius:9))
                    VStack(alignment:.leading,spacing:3) {
                        Text(song.title).font(.body.weight(.semibold))
                            .foregroundStyle(p.current == song.id ? leaf : Color.white)
                        Text(song.artist.isEmpty ? "Unknown artist" : song.artist).font(.subheadline).foregroundStyle(.secondary)
                    }.lineLimit(1)
                    Spacer(minLength:4)
                    if p.current == song.id {
                        Image(systemName:p.playing ? "waveform" : "pause.fill")
                            .font(.caption.weight(.semibold)).foregroundStyle(leaf).accessibilityHidden(true)
                    }
                    Text(clock(song.length)).font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                }
                .frame(maxWidth:.infinity,alignment:.leading)
                .contentShape(Rectangle())
            }.buttonStyle(.plain)
            Menu {
                Button { p.enqueue(song) } label: { Label("Add to queue",systemImage:"text.line.first.and.arrowtriangle.forward") }
                Button {
                    var copy = song; copy.favorite.toggle(); p.update(copy)
                } label: { Label(song.favorite ? "Remove from favorites" : "Add to favorites",systemImage:song.favorite ? "heart.slash" : "heart") }
                Button(role:.destructive) { deleting = song } label: { Label("Delete local copy",systemImage:"trash") }
            } label: { Image(systemName:"ellipsis").frame(width:44,height:44) }
            .accessibilityLabel("Actions for \(song.title)")
        }
        .padding(.leading,12).padding(.trailing,4).padding(.vertical,7)
    }

    private func miniPlayer(_ song: Song) -> some View {
        VStack(spacing:6) {
            HStack(spacing:6) {
                Button { expanded = true } label: {
                    HStack(spacing:10) {
                        Sleeve(song:song).frame(width:42,height:42).clipShape(.rect(cornerRadius:9))
                        VStack(alignment:.leading,spacing:3) {
                            Text(song.title).font(.subheadline.weight(.semibold))
                            if !song.artist.isEmpty { Text(song.artist).font(.caption).foregroundStyle(.secondary) }
                        }.lineLimit(1)
                        Spacer(minLength:4)
                    }
                    .frame(minHeight:44).contentShape(Rectangle())
                }.accessibilityHint("Opens Now Playing")
                Button { p.toggle() } label: {
                    Image(systemName:p.playing ? "pause.fill" : "play.fill").frame(width:44,height:44)
                }.accessibilityLabel(p.playing ? "Pause" : "Play")
                Button { p.skip(1) } label: {
                    Image(systemName:"forward.fill").frame(width:44,height:44)
                }.accessibilityLabel("Next track")
            }
            .buttonStyle(.plain).font(.headline)
            ProgressView(value:song.length > 0 ? max(0,min(1,p.position/song.length)) : 0)
                .progressViewStyle(.linear).tint(leaf).accessibilityHidden(true)
        }
        .padding(.horizontal,12).padding(.vertical,8)
        .shrubGlass(radius:23,interactive:true)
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

struct NowPlaying: View {
    @EnvironmentObject var p: Player
    @Environment(\.dismiss) private var dismiss
    @State private var queueOpen = false
    @State private var showWords = false
    @State private var showRemaining = false

    var body: some View {
        GeometryReader { geo in
            if let song = p.song {
                let split = geo.size.width >= 620 && (geo.size.width > geo.size.height || geo.size.width >= 1000)
                let margin: CGFloat = geo.size.width < 400 ? 20 : 30
                let lyricSpace: CGFloat = p.lines.isEmpty ? 0 : 58
                let coverSize = split
                    ? max(140,min(geo.size.width*0.37,geo.size.height-110-lyricSpace,450))
                    : max(118,min(geo.size.width-margin*2,max(150,geo.size.height-315-lyricSpace),460))
                VStack(spacing:0) {
                    header
                        .frame(maxWidth:980)
                        .padding(.horizontal,margin)
                        .padding(.vertical,8)
                    ScrollView {
                        let layout = split ? AnyLayout(HStackLayout(spacing:34)) : AnyLayout(VStackLayout(spacing:22))
                        layout {
                            VStack(spacing:12) {
                                Sleeve(song:song).frame(width:coverSize,height:coverSize).id(song.id)
                                    .clipShape(.rect(cornerRadius:25))
                                    .shadow(color:.black.opacity(0.38),radius:20,y:11)
                                    .accessibilityHidden(true)
                                if !p.lines.isEmpty {
                                    CurrentLyric(song:song).frame(width:coverSize)
                                }
                            }
                            controls(song,tight:split && geo.size.height < 400)
                                .frame(maxWidth:split ? 390 : min(460,geo.size.width-margin*2))
                        }
                        .padding(.horizontal,margin)
                        .padding(.vertical,12)
                        .frame(maxWidth:.infinity,minHeight:max(0,geo.size.height-68))
                    }
                    .scrollBounceBehavior(.basedOnSize)
                }
                .frame(maxWidth:.infinity,maxHeight:.infinity)
                .background { AlbumBackdrop(song:song,opacity:0.70) }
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
        .sheet(isPresented:$queueOpen) { queueSheet }
    }

    private var header: some View {
        ZStack {
            Text("NOW PLAYING").font(.caption.weight(.semibold)).tracking(2)
                .foregroundStyle(.white.opacity(0.76)).accessibilityAddTraits(.isHeader)
            HStack {
                Button { dismiss() } label: {
                    Image(systemName:"chevron.down").font(.subheadline.weight(.semibold))
                        .frame(width:46,height:46).contentShape(Circle())
                }
                .buttonStyle(.plain).shrubGlass(radius:23,interactive:true)
                .accessibilityLabel("Close Now Playing")
                Spacer()
            }
        }
    }

    private func controls(_ song: Song,tight: Bool) -> some View {
        VStack(spacing:tight ? 9 : 15) {
            HStack(spacing:8) {
                VStack(alignment:.leading,spacing:4) {
                    Text(song.title).font(.title2.weight(.semibold)).lineLimit(2)
                    Text(song.artist.isEmpty ? "Unknown artist" : song.artist).font(.subheadline)
                        .foregroundStyle(.white.opacity(0.72)).lineLimit(1)
                }
                .frame(maxWidth:.infinity,alignment:.leading)
                Button {
                    var copy = song; copy.favorite.toggle(); p.update(copy)
                } label: {
                    Image(systemName:song.favorite ? "heart.fill" : "heart").font(.body.weight(.semibold))
                        .foregroundStyle(song.favorite ? leaf : Color.white).frame(width:44,height:44)
                        .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(song.favorite ? "Remove from favorites" : "Add to favorites")
            }
            VStack(spacing:2) {
                SeekBar(value:p.position,range:song.length) { p.seek($0) }
                HStack {
                    Text(clock(p.position))
                    Spacer()
                    Button { showRemaining.toggle() } label: {
                        Text(showRemaining ? "−" + clock(max(0,song.length-p.position)) : clock(song.length))
                            .padding(.vertical,5).contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityHint("Toggles between duration and time remaining")
                }
                .font(.caption.monospacedDigit())
                .foregroundStyle(.white.opacity(0.72))
            }
            HStack(spacing:2) {
                transport("shuffle",label:"Shuffle",active:p.shuffle) { p.shuffle.toggle() }
                Spacer(minLength:0)
                transport("backward.fill",label:"Previous song",primary:true) { p.skip(-1) }
                Spacer(minLength:0)
                Button { p.toggle() } label: {
                    Image(systemName:p.playing ? "pause.fill" : "play.fill").font(.title2.weight(.semibold))
                        .foregroundStyle(ink).frame(width:60,height:60)
                        .background(leaf,in:Circle()).contentShape(Circle())
                }
                .buttonStyle(.plain).accessibilityLabel(p.playing ? "Pause" : "Play")
                Spacer(minLength:0)
                transport("forward.fill",label:"Next song",primary:true) { p.skip(1) }
                Spacer(minLength:0)
                transport("repeat.1",label:"Repeat current song",active:p.looping) { p.looping.toggle() }
            }
            HStack(spacing:10) {
                action("Lyrics",icon:"quote.bubble") { showWords = true }
                action("Up Next",icon:"list.bullet") { queueOpen = true }
            }
        }
    }

    private func transport(_ icon: String,label: String,primary: Bool = false,active: Bool = false,action: @escaping () -> Void) -> some View {
        Button(action:action) {
            Image(systemName:icon).font(primary ? .title3.weight(.semibold) : .subheadline.weight(.semibold))
                .foregroundStyle(active ? leaf : (primary ? Color.white : Color.white.opacity(0.64)))
                .frame(width:44,height:44).contentShape(Circle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
        .accessibilityAddTraits(active ? .isSelected : [])
    }

    private func action(_ title: String,icon: String,perform: @escaping () -> Void) -> some View {
        Button(action:perform) {
            Label(title,systemImage:icon).font(.subheadline.weight(.semibold)).lineLimit(1)
                .frame(maxWidth:.infinity,minHeight:46).contentShape(Capsule())
        }
        .buttonStyle(.plain).shrubGlass(radius:23,interactive:true)
    }

    private var queueSheet: some View {
        NavigationStack {
            List {
                if p.upcoming.isEmpty {
                    ContentUnavailableView("The queue is empty",systemImage:"list.bullet",
                        description:Text("Choose Add to queue from a song’s menu in the library."))
                }
                ForEach(p.upcoming) { next in
                    Button { p.play(next); queueOpen = false } label: {
                        HStack(spacing:12) {
                            Sleeve(song:next).frame(width:44,height:44).clipShape(.rect(cornerRadius:9))
                            VStack(alignment:.leading,spacing:3) {
                                Text(next.title).font(.body.weight(.medium)).lineLimit(2)
                                Text(next.artist.isEmpty ? "Unknown artist" : next.artist)
                                    .font(.caption).foregroundStyle(.secondary).lineLimit(1)
                            }
                        }
                    }.swipeActions { Button("Remove",role:.destructive) { p.dequeue(next.id) } }
                }
            }
            .navigationTitle("Up Next")
            .toolbar { ToolbarItem(placement:.confirmationAction) { Button("Done") { queueOpen = false } } }
        }
        .tint(leaf)
    }
}

extension View {
    @ViewBuilder
    func shrubGlass(radius: CGFloat = 22, interactive: Bool = false) -> some View {
        let shape = RoundedRectangle(cornerRadius:radius,style:.continuous)
        if #available(iOS 26, *) {
            self.glassEffect(.regular.interactive(interactive),in:shape)
        } else {
            self.background(.ultraThinMaterial,in:shape)
                .overlay { shape.strokeBorder(.white.opacity(0.12),lineWidth:1).allowsHitTesting(false) }
        }
    }
}

struct AlbumBackdrop: View {
    let song: Song
    var opacity: Double = 0.65
    @State private var artwork: UIImage?
    @State private var artworkID: UUID?

    var body: some View {
        GeometryReader { geo in
            ZStack {
                ink
                if artworkID == song.id, let artwork {
                    Image(uiImage:artwork)
                        .resizable()
                        .scaledToFill()
                        .frame(width:geo.size.width,height:geo.size.height)
                        .clipped()
                        .scaleEffect(1.22)
                        .blur(radius:48,opaque:true)
                } else {
                    RadialGradient(colors:[leaf.opacity(0.25),ink],center:.topLeading,
                                   startRadius:0,endRadius:max(geo.size.width,geo.size.height)*0.9)
                }
                LinearGradient(colors:[.black.opacity(max(0,opacity-0.18)),.black.opacity(opacity)],
                               startPoint:.top,endPoint:.bottom)
            }
            .frame(width:geo.size.width,height:geo.size.height)
            .clipped()
        }
        .ignoresSafeArea()
        .accessibilityHidden(true)
        .allowsHitTesting(false)
        .task(id:song.id) {
            artwork = UIImage(contentsOfFile:song.cover.path)
            artworkID = song.id
        }
    }
}

struct LyricsScreen: View {
    @EnvironmentObject private var p: Player
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @ScaledMetric(relativeTo:.largeTitle) private var lyricSize = 34.0
    @State private var edit: Song?
    @State private var follow = true

    private var active: UUID? {
        guard let song = p.song else { return nil }
        return p.lines.last { $0.time <= p.position*song.scale+song.offset }?.id
    }

    var body: some View {
        ZStack {
            ink.ignoresSafeArea()
            if let song = p.song {
                AlbumBackdrop(song:song,opacity:0.74)
                VStack(spacing:0) {
                    header(song)
                    if !p.lines.isEmpty {
                        timedLyrics(song).id(song.id)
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
                        VStack(spacing:10) {
                            Image(systemName:"quote.bubble")
                                .font(.title)
                                .foregroundStyle(leaf)
                                .accessibilityHidden(true)
                            Text("No lyrics yet").font(.title2.bold())
                            Text("Find a match or import your own lyrics.")
                                .font(.subheadline)
                                .foregroundStyle(.white.opacity(0.74))
                                .multilineTextAlignment(.center)
                            Button { edit = song } label: {
                                Label("Find lyrics",systemImage:"magnifyingglass")
                                    .font(.subheadline.weight(.semibold))
                                    .padding(.horizontal,18)
                                    .frame(minHeight:44)
                                    .shrubGlass(radius:22,interactive:true)
                            }
                            .buttonStyle(.plain)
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
    }

    private func header(_ song: Song) -> some View {
        VStack(spacing:8) {
            HStack(spacing:10) {
                Button { dismiss() } label: {
                    Image(systemName:"chevron.down")
                        .font(.body.weight(.semibold))
                        .frame(width:44,height:44)
                        .shrubGlass(radius:22,interactive:true)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Close lyrics")

                Spacer(minLength:4)
                Text("Lyrics").font(.headline).accessibilityAddTraits(.isHeader)
                Spacer(minLength:4)

                Button { edit = song } label: {
                    Image(systemName:"magnifyingglass")
                        .font(.body.weight(.semibold))
                        .frame(width:44,height:44)
                        .shrubGlass(radius:22,interactive:true)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Find or edit lyrics")
            }
            Text(song.title)
                .font(.subheadline.weight(.medium))
                .foregroundStyle(.white.opacity(0.76))
                .lineLimit(1)
                .padding(.horizontal,44)
        }
        .frame(maxWidth:800)
        .padding(.horizontal,20)
        .padding(.vertical,8)
    }

    private func timedLyrics(_ song: Song) -> some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment:.leading,spacing:18) {
                    let now = p.position*song.scale+song.offset
                    ForEach(p.lines) { line in
                        Button { p.seek((line.time-song.offset)/song.scale) } label: {
                            lyricText(line,now:now,active:active == line.id,
                                      size:horizontalSizeClass == .regular ? lyricSize*1.14 : lyricSize,weight:.bold)
                                .lineSpacing(4)
                                .multilineTextAlignment(.leading)
                                .frame(maxWidth:.infinity,alignment:.leading)
                                .padding(.vertical,4)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .id(line.id)
                        .accessibilityHint("Play from this line")
                        .accessibilityAddTraits(active == line.id ? .isSelected : [])
                    }
                }
                .padding(.vertical,42)
                .frame(maxWidth:720)
                .padding(.horizontal,24)
                .frame(maxWidth:.infinity)
            }
            .scrollIndicators(.hidden)
            .onChange(of:active,initial:true) { _,id in
                if follow, let id {
                    withAnimation(reduceMotion ? nil : .easeOut(duration:0.22)) { proxy.scrollTo(id,anchor:.center) }
                }
            }
            .onChange(of:follow) { _,enabled in
                if enabled, let active {
                    withAnimation(reduceMotion ? nil : .easeOut(duration:0.22)) { proxy.scrollTo(active,anchor:.center) }
                }
            }
        }
    }

    private var transport: some View {
        HStack(spacing:8) {
            Button { p.skip(-1) } label: {
                Image(systemName:"backward.fill").frame(minWidth:44,minHeight:44)
            }
            .accessibilityLabel("Previous track")
            Button { p.toggle() } label: {
                Image(systemName:p.playing ? "pause.fill" : "play.fill").frame(minWidth:52,minHeight:44)
            }
            .accessibilityLabel(p.playing ? "Pause" : "Play")
            Button { p.skip(1) } label: {
                Image(systemName:"forward.fill").frame(minWidth:44,minHeight:44)
            }
            .accessibilityLabel("Next track")
            if !p.lines.isEmpty {
                Divider().frame(height:24).overlay(.white.opacity(0.12))
                Button { follow.toggle() } label: {
                    Image(systemName:follow ? "location.fill" : "location")
                        .foregroundStyle(follow ? leaf : .white)
                        .frame(minWidth:44,minHeight:44)
                }
                .accessibilityLabel("Follow current lyric")
                .accessibilityValue(follow ? "On" : "Off")
            }
        }
        .font(.headline)
        .buttonStyle(.plain)
        .padding(.horizontal,10)
        .padding(.vertical,4)
        .shrubGlass(radius:30)
        .padding(.top,8)
        .padding(.bottom,8)
    }
}

// Builds styled text for a lyric line. Word-synced lines highlight each word as it starts.
func lyricText(_ line: Line, now: Double, active: Bool, size: CGFloat, weight: Font.Weight) -> Text {
    let font = Font.system(size:size,weight:weight)
    if !active || line.parts.isEmpty {
        return Text(line.words).font(font)
            .foregroundColor(active ? Color.white : Color.white.opacity(0.61))
    }
    let count = sungWordCount(line,at:now)
    var out = Text(verbatim:"")
    for (i, word) in line.parts.enumerated() {
        out = out + Text(word.text).font(font)
            .foregroundColor(i < count ? Color.white : Color.white.opacity(0.42))
    }
    return out
}

// Thin seek bar with a small round knob.
struct SeekBar: View {
    let value: Double
    let range: Double
    let onSeek: (Double) -> Void
    @State private var dragging = false
    @State private var dragValue: Double?
    private let trackHeight: CGFloat = 3
    private let knob: CGFloat = 10

    init(value: Double, range: Double, onSeek: @escaping (Double) -> Void) {
        self.value = value
        self.range = range
        self.onSeek = onSeek
    }

    var body: some View {
        let limit = max(0.01,range)
        let shown = min(max(0,dragValue ?? value),limit)
        let fraction = CGFloat(min(1,max(0,shown/limit)))
        GeometryReader { geo in
            let inset = knob/2 + 1
            let usable = max(1,geo.size.width - inset*2)
            ZStack(alignment:.leading) {
                Capsule().fill(.white.opacity(0.20))
                    .frame(width:usable,height:trackHeight).offset(x:inset)
                Capsule().fill(leaf)
                    .frame(width:max(trackHeight,usable*fraction),height:trackHeight).offset(x:inset)
                Circle().fill(.white)
                    .frame(width:knob,height:knob)
                    .shadow(color:.black.opacity(0.35),radius:2,y:1)
                    .offset(x:inset + usable*fraction - knob/2)
            }
            .frame(width:geo.size.width,height:geo.size.height)
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance:0)
                .onChanged { g in
                    dragging = true
                    let f = min(1,max(0,(g.location.x - inset)/usable))
                    dragValue = Double(f)*limit
                }
                .onEnded { g in
                    let f = min(1,max(0,(g.location.x - inset)/usable))
                    dragValue = nil
                    dragging = false
                    onSeek(Double(f)*limit)
                })
        }
        .frame(height:28)
        .animation(.easeOut(duration:0.12),value:dragging)
        .accessibilityElement()
        .accessibilityLabel("Playback position")
        .accessibilityValue(clock(shown))
        .accessibilityAdjustableAction { direction in
            switch direction {
            case .increment: onSeek(min(limit,shown + 5))
            case .decrement: onSeek(max(0,shown - 5))
            @unknown default: break
            }
        }
    }
}

// Current lyric line shown under the album art in Now Playing. Old lines fade out.
struct CurrentLyric: View {
    @EnvironmentObject private var p: Player
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let song: Song

    private var now: Double { p.position*song.scale+song.offset }
    private var shown: Line? {
        guard let index = activeLine(p.lines,at:now) else { return nil }
        let line = p.lines[index]
        return now < lineEnd(p.lines,at:index,duration:song.length) ? line : nil
    }

    var body: some View {
        let current = shown
        ZStack {
            if let line = current {
                lyricText(line,now:now,active:true,size:18,weight:.semibold)
                    .multilineTextAlignment(.center)
                    .lineLimit(2)
                    .lineSpacing(2)
                    .padding(.horizontal,4)
                    .id(line.id)
                    .transition(.opacity)
            }
        }
        .frame(maxWidth:.infinity)
        .frame(height:50)
        .animation(reduceMotion ? nil : .easeInOut(duration:0.45),value:current?.id)
        .accessibilityElement(children:.ignore)
        .accessibilityLabel(current?.words ?? "")
    }
}
