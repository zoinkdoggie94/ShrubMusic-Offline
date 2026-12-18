import Foundation
import AVFoundation
import ShazamKit

struct Line: Identifiable {
    let id = UUID()
    let time: Double
    let words: String
}

func parse(_ raw: String) -> [Line] {
    var result = [Line]()
    var offset = 0.0
    for part in raw.split(whereSeparator: { $0.isNewline }) {
        var row = part.trimmingCharacters(in: .whitespacesAndNewlines)
        var stamps = [Double]()
        while row.hasPrefix("["), let end = row.firstIndex(of: "]") {
            let tag = String(row[..<end].dropFirst())
            row = String(row[row.index(after: end)...]).trimmingCharacters(in: .whitespaces)
            if tag.lowercased().hasPrefix("offset:") {
                offset = (Double(tag.dropFirst(7)) ?? 0) / 1000
            }
            let pair = tag.split(separator: ":")
            if pair.count == 2, let m = Int(pair[0]), let s = Double(pair[1]), m >= 0, s >= 0, s < 60 {
                stamps.append(Double(m)*60+s)
            }
        }
        if !row.isEmpty { for t in stamps { result.append(Line(time:t, words:row)) } }
    }
    return result.map { Line(time:$0.time-offset, words:$0.words) }.sorted { $0.time < $1.time }
}

struct Hit: Decodable, Identifiable {
    let id: Int
    let trackName, artistName: String
    let duration: Double?
    let syncedLyrics, plainLyrics: String?
    var lyrics: String { syncedLyrics ?? plainLyrics ?? "" }
    func score(_ song: Song) -> Double {
        func similarity(_ a: String, _ b: String) -> Double {
            func tokens(_ s: String) -> Set<String> {
                Set(s.folding(options:[.diacriticInsensitive,.caseInsensitive], locale:.current)
                    .components(separatedBy: CharacterSet.alphanumerics.inverted).filter { !$0.isEmpty })
            }
            let x = tokens(a), y = tokens(b)
            return Double(x.intersection(y).count) / Double(max(1,x.union(y).count))
        }
        return similarity(trackName,song.title)*5 + similarity(artistName,song.artist)*3
            + max(0,2-abs((duration ?? 0)-song.length)/4) + (syncedLyrics == nil ? 0 : 0.3)
    }
}

func lookup(_ query: String, song: Song) async throws -> [Hit] {
    var parts = URLComponents(string:"https://lrclib.net/api/search")!
    parts.queryItems = [URLQueryItem(name:"q",value:query)]
    var request = URLRequest(url:parts.url!,timeoutInterval:12)
    request.setValue("ShrubMusic/1.0",forHTTPHeaderField:"User-Agent")
    let (data,response) = try await URLSession.shared.data(for:request)
    guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw URLError(.badServerResponse) }
    return try JSONDecoder().decode([Hit].self,from:data).filter { !$0.lyrics.isEmpty }
        .sorted { $0.score(song) > $1.score(song) }
}

func recognize(_ url: URL) async throws -> (String,String) {
    let file = try AVAudioFile(forReading:url)
    let format = file.processingFormat
    let generator = SHSignatureGenerator()
    file.framePosition = min(file.length/4,Int64(format.sampleRate*25))
    guard let buffer = AVAudioPCMBuffer(pcmFormat:format,frameCapacity:8192) else { throw URLError(.cannotDecodeRawData) }
    let start = file.framePosition
    while file.framePosition-start < Int64(format.sampleRate*12) {
        try file.read(into:buffer)
        if buffer.frameLength == 0 { break }
        try generator.append(buffer,at:nil)
    }
    let session = SHSession()
    switch await session.result(from:generator.signature()) {
    case .match(let match):
        if let item = match.mediaItems.first, let title = item.title { return (title,item.artist ?? "") }
    default: break
    }
    throw NSError(domain:"Music",code:1,userInfo:[NSLocalizedDescriptionKey:"No match. Try searching by title."])
}
