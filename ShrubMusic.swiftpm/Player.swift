import SwiftUI
import AVFoundation
import MediaPlayer
import UIKit

struct Song: Codable, Identifiable {
    var id = UUID()
    var file: String
    var title: String
    var artist = ""
    var album: String? = nil
    var length: Double
    var favorite = false
    var lyrics = ""
    var offset = 0.0
    var scale = 1.0
    var artVersion: Int? = nil
    var url: URL { URL.documentsDirectory.appendingPathComponent(file) }
    var cover: URL { URL.documentsDirectory.appendingPathComponent(id.uuidString+".jpg") }
    var query: String { (title+" "+artist).trimmingCharacters(in:.whitespaces) }
    var albumName: String { (album ?? "").trimmingCharacters(in:.whitespacesAndNewlines) }
}
func clock(_ seconds: Double) -> String {
    let n = Int(max(0,seconds))
    return String(format:"%d:%02d",n/60,n%60)
}

// MARK: - Metadata detection

func saveCover(_ image: UIImage, to url: URL) -> Bool {
    let prepared = image.preparingThumbnail(of:CGSize(width:900,height:900)) ?? image
    guard let data = prepared.jpegData(compressionQuality:0.88) else { return false }
    do { try data.write(to:url,options:.atomic); return true } catch { return false }
}

@MainActor func downloadImage(_ url: URL) async -> UIImage? {
    var request = URLRequest(url:url)
    request.timeoutInterval = 8
    guard let (data,response) = try? await URLSession.shared.data(for:request),
          (response as? HTTPURLResponse)?.statusCode == 200 else { return nil }
    return UIImage(data:data)
}

@MainActor func iTunesSearch(_ term: String) async -> [iTunesHit] {
    let clean = term.trimmingCharacters(in:.whitespacesAndNewlines)
    guard !clean.isEmpty, var parts = URLComponents(string:"https://itunes.apple.com/search") else { return [] }
    parts.queryItems = [
        URLQueryItem(name:"term",value:clean),
        URLQueryItem(name:"media",value:"music"),
        URLQueryItem(name:"entity",value:"song"),
        URLQueryItem(name:"limit",value:"10")
    ]
    guard let url = parts.url else { return [] }
    var request = URLRequest(url:url)
    request.timeoutInterval = 6
    guard let (data,response) = try? await URLSession.shared.data(for:request),
          (response as? HTTPURLResponse)?.statusCode == 200,
          let decoded = try? JSONDecoder().decode(iTunesResponse.self,from:data) else { return [] }
    return decoded.results
}

// Fills missing title, artist, album and artwork from the file name, then iTunes.
@MainActor func autoFillMetadata(_ item: inout Song, filename: String? = nil, fillTitle: Bool = true, replaceArtwork: Bool = false) async -> Bool {
    var changed = false
    let guess = parseTrackName(filename ?? item.title)
    if item.title.trimmingCharacters(in:.whitespaces).isEmpty, !guess.title.isEmpty {
        item.title = guess.title; changed = true
    }
    if item.artist.trimmingCharacters(in:.whitespaces).isEmpty, !guess.artist.isEmpty {
        item.artist = guess.artist; changed = true
    }
    let term = [item.title,item.artist].filter { !$0.trimmingCharacters(in:.whitespaces).isEmpty }.joined(separator:" ")
    guard !term.isEmpty else { return changed }
    let hits = await iTunesSearch(term)
    guard let hit = bestMetadataHit(hits,title:item.title,artist:item.artist,duration:item.length) else { return changed }
    if fillTitle, let title = hit.trackName, !title.isEmpty, title != item.title {
        item.title = title; changed = true
    }
    if item.artist.trimmingCharacters(in:.whitespaces).isEmpty, let artist = hit.artistName, !artist.isEmpty {
        item.artist = artist; changed = true
    }
    if item.albumName.isEmpty, let album = hit.collectionName, !album.isEmpty {
        item.album = album; changed = true
    }
    if (replaceArtwork || !FileManager.default.fileExists(atPath:item.cover.path)), let link = hit.artworkUrl100,
       let artURL = hiResArtwork(link), let image = await downloadImage(artURL), saveCover(image,to:item.cover) {
        item.artVersion = (item.artVersion ?? 0) + 1; changed = true
    }
    return changed
}

struct IdentifyResult {
    var title = ""
    var artist = ""
    var album = ""
    var artworkImage: UIImage? = nil
    var source = "file name"
}

// Offline-friendly fallback when Shazam cannot match: file name plus iTunes catalog.
@MainActor func fallbackIdentify(url: URL, duration: Double) async -> IdentifyResult {
    let guess = parseTrackName(url.deletingPathExtension().lastPathComponent)
    var result = IdentifyResult(title:guess.title, artist:guess.artist, album:"", artworkImage:nil, source:"file name")
    let term = [guess.artist,guess.title].filter { !$0.isEmpty }.joined(separator:" ")
    guard !term.isEmpty else { return result }
    let hits = await iTunesSearch(term)
    if let hit = bestMetadataHit(hits,title:guess.title,artist:guess.artist,duration:duration) {
        if let title = hit.trackName, !title.isEmpty { result.title = title }
        if let artist = hit.artistName, !artist.isEmpty { result.artist = artist }
        if let album = hit.collectionName { result.album = album }
        if let link = hit.artworkUrl100, let artURL = hiResArtwork(link) { result.artworkImage = await downloadImage(artURL) }
        result.source = "iTunes"
    }
    return result
}

// MARK: - Player

@MainActor final class Player: NSObject, ObservableObject, AVAudioPlayerDelegate {
    @Published var songs = [Song]()
    @Published var current: UUID?
    @Published var playing = false
    @Published var message = ""
    @Published var importing = false
    @Published var shuffle = false
    @Published var looping = false
    @Published var lines = [Line]()
    var song: Song? { songs.first { $0.id == current } }
    private var artwork: MPMediaItemArtwork?
    private var audio: AVAudioPlayer?
    private let indexURL = URL.documentsDirectory.appendingPathComponent("library.json")
    private var history = [UUID]()
    private var queue = [UUID]()
    // Not published: views read liveTime from their own TimelineView so the
    // library does not redraw many times a second while a song plays.
    var position = 0.0
    var liveTime: Double { audio?.currentTime ?? position }
    var upcoming: [Song] {
        let lookup = Dictionary(uniqueKeysWithValues:songs.map { ($0.id,$0) })
        return queue.compactMap { lookup[$0] }
    }
    func enqueue(_ item: Song) {
        if current == nil { play(item); return }
        objectWillChange.send()
        queue.removeAll { $0 == item.id }
        queue.append(item.id)
    }
    func dequeue(_ id: UUID) {
        objectWillChange.send()
        queue.removeAll { $0 == id }
    }
    func clearQueue() {
        objectWillChange.send()
        queue.removeAll()
    }
    func playRandom() {
        let pool = songs.filter { $0.id != current }
        if let pick = pool.randomElement() ?? songs.randomElement() { play(pick) }
    }
    private var writable = true
    override init() {
        super.init()
        if FileManager.default.fileExists(atPath:indexURL.path) {
            do { songs = try JSONDecoder().decode([Song].self,from:Data(contentsOf:indexURL)) }
            catch { writable = false; message = "Library unreadable. Import is disabled to preserve your files."
                try? FileManager.default.copyItem(at:indexURL,to:indexURL.deletingLastPathComponent().appendingPathComponent(UUID().uuidString+".backup"))
            }
        }
        NotificationCenter.default.addObserver(self, selector:#selector(interrupted(_:)), name:AVAudioSession.interruptionNotification, object:nil)
        NotificationCenter.default.addObserver(self, selector:#selector(routeChanged(_:)), name:AVAudioSession.routeChangeNotification, object:nil)
        let remote = MPRemoteCommandCenter.shared()
        remote.changePlaybackPositionCommand.addTarget { [weak self] event in
            guard let t = (event as? MPChangePlaybackPositionCommandEvent)?.positionTime else { return .commandFailed }
            Task { @MainActor in self?.seek(t) }
            return .success
        }
        remote.playCommand.addTarget { [weak self] _ in Task { @MainActor in self?.resume() }; return .success }
        remote.pauseCommand.addTarget { [weak self] _ in Task { @MainActor in self?.pause() }; return .success }
        remote.togglePlayPauseCommand.addTarget { [weak self] _ in Task { @MainActor in self?.toggle() }; return .success }
        remote.nextTrackCommand.addTarget { [weak self] _ in Task { @MainActor in self?.skip(1) }; return .success }
        remote.previousTrackCommand.addTarget { [weak self] _ in Task { @MainActor in self?.skip(-1) }; return .success }
    }
    @objc private func interrupted(_ note: Notification) {
        if (note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt) == AVAudioSession.InterruptionType.began.rawValue { pause() }
    }
    @objc private func routeChanged(_ note: Notification) {
        if (note.userInfo?[AVAudioSessionRouteChangeReasonKey] as? UInt) == AVAudioSession.RouteChangeReason.oldDeviceUnavailable.rawValue { pause() }
    }
    func save() {
        guard writable else { return }
        do { try JSONEncoder().encode(songs).write(to:indexURL,options:.atomic) }
        catch { message = error.localizedDescription }
    }
    func update(_ item: Song) {
        guard let i = songs.firstIndex(where: { $0.id == item.id }) else { return }
        songs[i] = item
        if current == item.id {
            lines = parse(item.lyrics)
            if let cover = UIImage(contentsOfFile:item.cover.path) {
                artwork = MPMediaItemArtwork(boundsSize:cover.size) { _ in cover }
            }
            info()
        }
        save()
    }
    func remove(_ item: Song) {
        if current == item.id {
            pause(); audio = nil; current = nil; lines = []
            MPNowPlayingInfoCenter.default().nowPlayingInfo = nil
        }
        dequeue(item.id)
        history.removeAll { $0 == item.id }
        songs.removeAll { $0.id == item.id }
        save()
        try? FileManager.default.removeItem(at:item.url)
        try? FileManager.default.removeItem(at:item.cover)
    }
    func add(_ urls: [URL]) async {
        guard writable, !importing else { return }
        importing = true
        defer { importing = false }
        for url in urls {
            let access = url.startAccessingSecurityScopedResource()
            defer { if access { url.stopAccessingSecurityScopedResource() } }
            let originalName = url.deletingPathExtension().lastPathComponent
            var item = Song(file:UUID().uuidString+"."+url.pathExtension,title:originalName,length:0)
            do {
                let target = item.url
                try await Task.detached { try FileManager.default.copyItem(at:url,to:target) }.value
                let asset = AVURLAsset(url:target)
                let duration = (try await asset.load(.duration)).seconds
                guard duration.isFinite, duration > 0, !(try await asset.loadTracks(withMediaType:.audio)).isEmpty else { throw URLError(.cannotDecodeContentData) }
                item.length = duration
                var taggedTitle = "", taggedArtist = "", taggedAlbum = ""
                var hasArtwork = false
                for tag in (try? await asset.load(.commonMetadata)) ?? [] {
                    if tag.commonKey == AVMetadataKey.commonKeyTitle, let name = try? await tag.load(.stringValue), !name.trimmingCharacters(in:.whitespaces).isEmpty { taggedTitle = name }
                    if tag.commonKey == AVMetadataKey.commonKeyArtist, let name = try? await tag.load(.stringValue), !name.trimmingCharacters(in:.whitespaces).isEmpty { taggedArtist = name }
                    if tag.commonKey == AVMetadataKey.commonKeyAlbumName, let name = try? await tag.load(.stringValue), !name.trimmingCharacters(in:.whitespaces).isEmpty { taggedAlbum = name }
                    if tag.commonKey == AVMetadataKey.commonKeyArtwork, let data = try? await tag.load(.dataValue), let image = UIImage(data:data),
                       saveCover(image,to:item.cover) { hasArtwork = true; item.artVersion = (item.artVersion ?? 0) + 1 }
                }
                let guess = parseTrackName(originalName)
                item.title = taggedTitle.isEmpty ? (guess.title.isEmpty ? originalName : guess.title) : taggedTitle
                item.artist = taggedArtist.isEmpty ? guess.artist : taggedArtist
                if !taggedAlbum.isEmpty { item.album = taggedAlbum }
                if taggedTitle.isEmpty || taggedArtist.isEmpty || taggedAlbum.isEmpty || !hasArtwork {
                    _ = await autoFillMetadata(&item, filename:originalName, fillTitle:taggedTitle.isEmpty)
                }
                songs.insert(item,at:0); save()
            } catch {
                try? FileManager.default.removeItem(at:item.url)
                try? FileManager.default.removeItem(at:item.cover)
                message = url.lastPathComponent+" • "+error.localizedDescription
            }
        }
    }
    func play(_ item: Song, remember: Bool = true) {
        do {
            let next = try AVAudioPlayer(contentsOf:item.url)
            if remember, let id = current, id != item.id { history.append(id) }
            audio?.stop()
            dequeue(item.id); next.delegate = self
            artwork = nil
            if let cover = UIImage(contentsOfFile:item.cover.path) {
                artwork = MPMediaItemArtwork(boundsSize:cover.size) { _ in cover }
            }
            audio = next; current = item.id; position = 0; playing = false; lines = parse(item.lyrics)
            resume()
        } catch { message = error.localizedDescription }
    }
    func resume() {
        guard let audio else { return }
        do {
            let session = AVAudioSession.sharedInstance()
            try session.setCategory(.playback)
            try session.setActive(true)
            if audio.currentTime >= audio.duration - 0.05 { audio.currentTime = 0; position = 0 }
            guard audio.play() else { throw URLError(.cannotDecodeContentData) }
            playing = true; info()
        } catch { message = error.localizedDescription }
    }
    nonisolated func audioPlayerDidFinishPlaying(_ player: AVAudioPlayer, successfully flag: Bool) {
        let token = ObjectIdentifier(player)
        Task { @MainActor in
            guard let selected = self.audio, ObjectIdentifier(selected) == token else { return }
            self.pause()
            if !flag { self.message = "Playback failed."; return }
            if self.looping { self.seek(0); self.resume() }
            else { self.skip(1) }
        }
    }
    nonisolated func audioPlayerDecodeErrorDidOccur(_ player: AVAudioPlayer, error: Error?) {
        Task { @MainActor in self.pause(); self.message = "Couldn’t decode this track." }
    }
    func pause() { position = liveTime; audio?.pause(); playing = false; info() }
    func toggle() { if playing { pause() } else { resume() } }
    func seek(_ t: Double) {
        position = max(0,min(t,audio?.duration ?? 0)); audio?.currentTime = position; info()
    }
    func skip(_ d: Int) {
        guard let i = songs.firstIndex(where: { $0.id == current }) else { return }
        if d < 0 {
            if liveTime > 3 { seek(0); return }
            if let id = history.popLast(), let last = songs.first(where: { $0.id == id }) { play(last,remember:false); return }
        }
        if d > 0, let id = queue.first, let item = songs.first(where: { $0.id == id }) { play(item); return }
        if shuffle && d > 0, let random = songs.filter({ $0.id != current }).randomElement() { play(random) }
        else { play(songs[(i+d+songs.count)%songs.count],remember:d > 0) }
    }
    func info() {
        guard let song else { return }
        var details: [String:Any] = [
            MPMediaItemPropertyTitle:song.title, MPMediaItemPropertyArtist:song.artist,
            MPMediaItemPropertyPlaybackDuration:song.length,
            MPNowPlayingInfoPropertyElapsedPlaybackTime:liveTime,
            MPNowPlayingInfoPropertyPlaybackRate:playing ? 1.0 : 0.0]
        if !song.albumName.isEmpty { details[MPMediaItemPropertyAlbumTitle] = song.albumName }
        details[MPMediaItemPropertyArtwork] = artwork
        MPNowPlayingInfoCenter.default().nowPlayingInfo = details
    }
}
