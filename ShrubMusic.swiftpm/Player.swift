import SwiftUI
import AVFoundation
import MediaPlayer

struct Song: Codable, Identifiable {
    var id = UUID()
    var file: String
    var title: String
    var artist = ""
    var length: Double
    var favorite = false
    var lyrics = ""
    var offset = 0.0
    var scale = 1.0
    var url: URL { URL.documentsDirectory.appendingPathComponent(file) }
    var cover: URL { URL.documentsDirectory.appendingPathComponent(id.uuidString+".jpg") }
    var query: String { (title+" "+artist).trimmingCharacters(in:.whitespaces) }
}
func clock(_ seconds: Double) -> String {
    let n = Int(max(0,seconds))
    return String(format:"%d:%02d",n/60,n%60)
}
@MainActor final class Player: NSObject, ObservableObject, AVAudioPlayerDelegate {
    @Published var songs = [Song]()
    @Published var current: UUID?
    @Published var playing = false
    @Published var position = 0.0
    @Published var message = ""
    @Published var importing = false
    @Published var shuffle = false
    @Published var looping = false
    @Published var lines = [Line]()
    var song: Song? { songs.first { $0.id == current } }
    private var artwork: MPMediaItemArtwork?
    private var audio: AVAudioPlayer?
    private var timer: Timer?
    private let indexURL = URL.documentsDirectory.appendingPathComponent("library.json")
    private var history = [UUID]()
    private var queue = [UUID]()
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
        if current == item.id { lines = parse(item.lyrics); info() }
        save()
    }
    func remove(_ item: Song) {
        if current == item.id {
            pause(); audio = nil; current = nil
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
            var item = Song(file:UUID().uuidString+"."+url.pathExtension,title:url.deletingPathExtension().lastPathComponent,length:0)
            do {
                let target = item.url
                try await Task.detached { try FileManager.default.copyItem(at:url,to:target) }.value
                let asset = AVURLAsset(url:target)
                let duration = (try await asset.load(.duration)).seconds
                guard duration.isFinite, duration > 0, !(try await asset.loadTracks(withMediaType:.audio)).isEmpty else { throw URLError(.cannotDecodeContentData) }
                item.length = duration
                for tag in (try? await asset.load(.commonMetadata)) ?? [] {
                    if tag.commonKey == AVMetadataKey.commonKeyTitle, let name = try? await tag.load(.stringValue), !name.isEmpty { item.title = name }
                    if tag.commonKey == AVMetadataKey.commonKeyArtist, let name = try? await tag.load(.stringValue) { item.artist = name }
                    if tag.commonKey == AVMetadataKey.commonKeyArtwork, let data = try? await tag.load(.dataValue),
                       let image = UIImage(data:data)?.preparingThumbnail(of:CGSize(width:900,height:900)) {
                        try? image.jpegData(compressionQuality:0.88)?.write(to:item.cover)
                    }
                }
                songs.insert(item,at:0); save()
            } catch {
                try? FileManager.default.removeItem(at:item.url)
                message = url.lastPathComponent+" • "+error.localizedDescription
            }
        }
    }
    func play(_ item: Song, remember: Bool = true) {
        do {
            let next = try AVAudioPlayer(contentsOf:item.url)
            if remember, let id = current, id != item.id { history.append(id) }
            pause()
            dequeue(item.id); next.delegate = self
            artwork = nil
            if let cover = UIImage(contentsOfFile:item.cover.path) {
                artwork = MPMediaItemArtwork(boundsSize:cover.size) { _ in cover }
            }
            audio = next; current = item.id; position = 0; lines = parse(item.lyrics)
            resume()
        } catch { message = error.localizedDescription }
    }
    func resume() {
        guard let audio else { return }
        do {
            let session = AVAudioSession.sharedInstance()
            try session.setCategory(.playback)
            try session.setActive(true)
            guard audio.play() else { throw URLError(.cannotDecodeContentData) }
            playing = true; info()
            timer?.invalidate()
            timer = Timer.scheduledTimer(withTimeInterval:0.05,repeats:true) { [weak self] _ in
                Task { @MainActor in self?.tick() }
            }
        } catch { message = error.localizedDescription }
    }
    func tick() {
        guard let audio, playing else { return }
        position = audio.currentTime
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
    func pause() { timer?.invalidate(); audio?.pause(); playing = false; info() }
    func toggle() { if playing { pause() } else { resume() } }
    func seek(_ t: Double) {
        position = max(0,min(t,audio?.duration ?? 0)); audio?.currentTime = position; info()
    }
    func skip(_ d: Int) {
        guard let i = songs.firstIndex(where: { $0.id == current }) else { return }
        if d < 0 {
            if position > 3 { seek(0); return }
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
            MPNowPlayingInfoPropertyElapsedPlaybackTime:position,
            MPNowPlayingInfoPropertyPlaybackRate:playing ? 1.0 : 0.0]
        details[MPMediaItemPropertyArtwork] = artwork
        MPNowPlayingInfoCenter.default().nowPlayingInfo = details
    }
}
