import SwiftUI
import UniformTypeIdentifiers
import UIKit

let mint = Color(red:0.67,green:0.95,blue:0.74)
let ink = Color(red:0.055,green:0.063,blue:0.068)

@main struct ShrubMusic: App {
    @StateObject var player = Player()
    var body: some Scene {
        WindowGroup {
            Library().environmentObject(player).preferredColorScheme(.dark).tint(mint)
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
    @EnvironmentObject var p: Player
    @State var query = ""
    @State var favorites = false
    @State var picking = false
    @State var expanded = false
    @State var deleting: Song?
    var filtered: [Song] {
        p.songs.filter { (!favorites || $0.favorite) && (query.isEmpty || $0.query.localizedCaseInsensitiveContains(query)) }
    }
    var body: some View {
        NavigationStack {
            ScrollView {
                LazyVStack(alignment:.leading,spacing:18) {
                    HStack {
                        Label("ShrubMusic",systemImage:"leaf.fill").font(.headline).foregroundStyle(mint)
                        Spacer()
                        if p.importing { ProgressView() }
                        Button { picking = true } label: { Label("Import",systemImage:"plus") }
                            .buttonStyle(.bordered).buttonBorderShape(.capsule).disabled(p.importing)
                    }
                    Text("Library").font(.system(size:42,weight:.bold)).tracking(-1)
                    if p.songs.isEmpty {
                        VStack(spacing:18) {
                            Image(systemName:"waveform").font(.system(size:58)).foregroundStyle(mint)
                            Text("Bring your music").font(.title2.bold())
                            Text("Choose songs from Files. A copy stays on this device so you can listen offline.")
                                .multilineTextAlignment(.center).foregroundStyle(.secondary).frame(maxWidth:310)
                            Button("Choose audio files") { picking = true }.buttonStyle(.borderedProminent).foregroundStyle(ink).disabled(p.importing)
                        }.frame(maxWidth:.infinity).padding(.vertical,80)
                    } else {
                        HStack {
                            Image(systemName:"magnifyingglass")
                            TextField("Songs or artists",text:$query).autocorrectionDisabled()
                            if !query.isEmpty { Button { query = "" } label: { Image(systemName:"xmark.circle.fill") } }
                        }.padding(12).background(.white.opacity(0.07),in:.rect(cornerRadius:13))
                        if query.isEmpty && !favorites {
                            Text("Recently added").font(.title3.bold())
                            ScrollView(.horizontal) {
                                HStack(spacing:16) {
                                    ForEach(p.songs.prefix(10)) { s in
                                        Button { p.play(s); expanded = p.current == s.id } label: {
                                            VStack(alignment:.leading,spacing:6) {
                                                Sleeve(song:s).frame(width:155,height:155).clipShape(.rect(cornerRadius:12))
                                                Text(s.title).font(.subheadline.bold())
                                                Text(s.artist.isEmpty ? "Unknown artist" : s.artist).font(.caption).foregroundStyle(.secondary)
                                            }.frame(width:155,alignment:.leading).lineLimit(1)
                                        }.buttonStyle(.plain)
                                    }
                                }
                            }.scrollIndicators(.hidden)
                        }
                        HStack {
                            Text(favorites ? "Favorites" : "Songs").font(.title3.bold())
                            Text("\(filtered.count)").foregroundStyle(.secondary)
                            Spacer()
                            Button { favorites.toggle() } label: { Image(systemName:favorites ? "heart.fill" : "heart").padding(8) }
                        }
                        if filtered.isEmpty {
                            ContentUnavailableView(favorites ? "No matching favorites" : "No matching songs",systemImage:favorites ? "heart" : "magnifyingglass",description:Text(query.isEmpty ? "Tap the heart in Now Playing to save a song." : "Try another title or artist."))
                        }
                        ForEach(filtered) { s in
                            HStack(spacing:14) {
                                Button { p.play(s); expanded = p.current == s.id } label: {
                                    HStack(spacing:14) {
                                        Sleeve(song:s).frame(width:51,height:51).clipShape(.rect(cornerRadius:8))
                                        VStack(alignment:.leading,spacing:4) {
                                            Text(s.title).font(.body.weight(.medium)).foregroundStyle(p.current == s.id ? mint : .white)
                                            Text(s.artist.isEmpty ? "Unknown artist" : s.artist).font(.subheadline).foregroundStyle(.secondary)
                                        }.lineLimit(1)
                                        Spacer()
                                        Text(clock(s.length)).font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                                    }.contentShape(Rectangle())
                                }.buttonStyle(.plain)
                                Menu {
                                    Button("Add to queue") { p.enqueue(s) }
                                    Button(s.favorite ? "Remove from favorites" : "Add to favorites") {
                                        var copy = s; copy.favorite.toggle(); p.update(copy)
                                    }
                                    Button("Delete local copy",role:.destructive) { deleting = s }
                                } label: { Image(systemName:"ellipsis").frame(width:32,height:44) }
                            }
                        }
                    }
                }.padding(22).frame(maxWidth:950).frame(maxWidth:.infinity)
            }
            .frame(maxWidth:.infinity,maxHeight:.infinity)
            .background(ink.ignoresSafeArea())
            .safeAreaInset(edge:.bottom) {
                if let s = p.song {
                    HStack {
                        Button { expanded = true } label: {
                            HStack {
                                Sleeve(song:s).frame(width:44,height:44).clipShape(.rect(cornerRadius:9))
                                Text(s.title).font(.headline).lineLimit(1)
                                Spacer()
                            }.contentShape(Rectangle())
                        }
                        Button { p.toggle() } label: { Image(systemName:p.playing ? "pause.fill" : "play.fill").frame(width:44,height:44) }
                        Button { p.skip(1) } label: { Image(systemName:"forward.fill").frame(width:44,height:44) }
                    }.foregroundStyle(.white).padding(10).background(.thickMaterial,in:.rect(cornerRadius:22)).padding(.horizontal,14)
                }
            }
        }
        .frame(maxWidth:.infinity,maxHeight:.infinity)
        .background(ink.ignoresSafeArea())
        .sheet(isPresented:$picking) {
            AudioImportPicker { urls in
                picking = false
                guard !urls.isEmpty else { return }
                // Import this callback's URLs directly. UIKit and SwiftUI can
                // report sheet dismissal before the picker calls its delegate.
                Task { await p.add(urls) }
            }
        }
        .confirmationDialog("Delete this copy?",isPresented:Binding(get:{ deleting != nil },set:{ if !$0 { deleting = nil } }),presenting:deleting) { item in
            Button("Delete "+item.title,role:.destructive) { p.remove(item) }
        }
        .fullScreenCover(isPresented:$expanded) { NowPlaying().tint(mint) }
        .alert("ShrubMusic",isPresented:Binding(get:{ !p.message.isEmpty && !expanded && !picking },set:{ if !$0 { p.message = "" } })) { Button("OK") {} } message: { Text(p.message) }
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
    @Environment(\.dismiss) var dismiss
    @State var queueOpen = false
    @State var showWords = false
    @State var edit: Song?
    var body: some View {
        GeometryReader { geo in
            if let s = p.song {
                let compact = geo.size.height < 490 && geo.size.width > 510
                let wide = geo.size.width > 660 && !compact
                let words = wide || showWords
                let size: CGFloat = compact ? min(geo.size.width*0.32,max(100,geo.size.height-100)) : max(110,min(geo.size.width-60,wide ? min(geo.size.width*0.39,420) : 420,geo.size.height-365))
                ScrollView {
                VStack(spacing:16) {
                    HStack {
                        Button { dismiss() } label: { Image(systemName:"chevron.down").padding(10) }
                            .accessibilityLabel("Close Now Playing")
                        Spacer()
                        Button { queueOpen = true } label: {
                            Label("Up next",systemImage:"text.line.first.and.arrowtriangle.forward").font(.subheadline.bold())
                        }
                        Spacer()
                        Button { edit = s } label: {
                            Label("Find lyrics",systemImage:"magnifyingglass").font(.subheadline.bold())
                        }
                    }
                    let layout = compact ? AnyLayout(HStackLayout(spacing:20)) : AnyLayout(VStackLayout(spacing:16))
                    layout {
                    HStack(spacing:24) {
                        if wide || !words {
                            Sleeve(song:s).frame(width:size,height:size).clipShape(.rect(cornerRadius:19)).shadow(radius:22,y:12)
                        }
                        if words { LyricsPanel(song:s) { edit = s }.id(s.id) }
                    }.frame(width:compact ? size : nil,height:compact ? size : max(size,geo.size.height-365))
                    VStack(spacing:compact ? 5 : 12) {
                        HStack {
                            VStack(alignment:.leading) {
                                Text(s.title).font(.title2.bold())
                                Text(s.artist.isEmpty ? "Unknown artist" : s.artist).foregroundStyle(.secondary)
                            }.lineLimit(1)
                            Spacer()
                            Button { var copy = s; copy.favorite.toggle(); p.update(copy) } label: { Image(systemName:s.favorite ? "heart.fill" : "heart").font(.title2) }
                        }
                        Slider(value:Binding(get:{ min(p.position,s.length) },set:{ p.seek($0) }),in:0...s.length)
                        HStack { Text(clock(p.position)); Spacer(); Text(clock(s.length)) }.font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                        HStack {
                            Button { p.shuffle.toggle() } label: { Image(systemName:"shuffle").foregroundStyle(p.shuffle ? mint : .gray) }
                            Spacer()
                            Button { p.skip(-1) } label: { Image(systemName:"backward.fill") }
                            Spacer()
                            Button { p.toggle() } label: { Image(systemName:p.playing ? "pause.fill" : "play.fill").foregroundStyle(ink).frame(width:68,height:68).background(mint,in:Circle()) }
                            Spacer()
                            Button { p.skip(1) } label: { Image(systemName:"forward.fill") }
                            Spacer()
                            Button { p.looping.toggle() } label: { Image(systemName:"repeat.1").foregroundStyle(p.looping ? mint : .gray) }
                        }.font(.title2).tint(.white).dynamicTypeSize(...DynamicTypeSize.xLarge)
                        if !wide { Button(showWords ? "Artwork" : "Lyrics") { showWords.toggle() }.font(.headline).padding(6) }
                    }.frame(maxWidth:520)
                    }
                }.padding(.horizontal,geo.size.width < 350 ? 12 : 22).padding(.vertical,18).frame(maxWidth:1100).frame(maxWidth:.infinity,minHeight:geo.size.height)
                }.scrollBounceBehavior(.basedOnSize)
                .background(LinearGradient(colors:[Color(hue:Double(s.id.uuid.0)/255,saturation:0.4,brightness:0.28),ink],startPoint:.topLeading,endPoint:.bottom).ignoresSafeArea())
            }
        }
        .alert("Playback",isPresented:Binding(get:{ !p.message.isEmpty },set:{ if !$0 { p.message = "" } })) { Button("OK") {} } message: { Text(p.message) }
        .sheet(isPresented:$queueOpen) {
            NavigationStack {
                List {
                    if p.upcoming.isEmpty {
                        Text("Choose Add to queue from a song’s menu. When the queue ends, playback continues through your library.").foregroundStyle(.secondary)
                    }
                    ForEach(p.upcoming) { next in
                        Button { p.play(next); queueOpen = false } label: {
                            HStack {
                                Sleeve(song:next).frame(width:42,height:42).clipShape(.rect(cornerRadius:7))
                                Text(next.title).lineLimit(2)
                            }
                        }.swipeActions { Button("Remove",role:.destructive) { p.dequeue(next.id) } }
                    }
                }.navigationTitle("Up next").toolbar { Button("Done") { queueOpen = false } }
            }
        }
        .sheet(item:$edit) { item in Editor(draft:item) }
    }
}

struct LyricsPanel: View {
    @EnvironmentObject var p: Player
    let song: Song
    let edit: () -> Void
    var active: UUID? { p.lines.last { $0.time <= p.position*song.scale+song.offset }?.id }
    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                if p.lines.isEmpty {
                    if song.lyrics.isEmpty { Button("Find or import lyrics",action:edit).buttonStyle(.bordered).padding(.top,70) }
                    else { Text(song.lyrics).font(.title2.bold()) }
                } else {
                    LazyVStack(alignment:.leading,spacing:20) {
                        ForEach(p.lines) { line in
                            Button { p.seek((line.time-song.offset)/song.scale) } label: {
                                Text(line.words).font(.title2.bold()).multilineTextAlignment(.leading).foregroundStyle(active == line.id ? Color.white : Color.white.opacity(0.43))
                            }.id(line.id)
                        }
                    }.padding(.vertical,75)
                }
            }.frame(maxWidth:.infinity)
            .onChange(of:active,initial:true) { _,id in
                if let id { withAnimation(.easeOut(duration:0.25)) { proxy.scrollTo(id,anchor:.center) } }
            }
        }
    }
}
