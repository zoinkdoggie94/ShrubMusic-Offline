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
    let source = file.processingFormat
    guard source.sampleRate > 0, file.length > 0,
          let target = AVAudioFormat(standardFormatWithSampleRate:44_100,channels:1) else { throw URLError(.cannotDecodeContentData) }
    let excerpt = min(file.length,AVAudioFramePosition(source.sampleRate * 12))
    let maxStart = file.length - excerpt
    let starts = [min(maxStart,file.length / 4),min(maxStart,file.length * 3 / 5),0]
    var seen = Set<AVAudioFramePosition>()
    for start in starts where seen.insert(start).inserted {
        try Task.checkCancellation()
        let generator = SHSignatureGenerator()
        file.framePosition = start
        let end = start + excerpt
        if source.isEqual(target) {
            guard let buffer = AVAudioPCMBuffer(pcmFormat:target,frameCapacity:8192) else { throw URLError(.cannotDecodeContentData) }
            while file.framePosition < end {
                try file.read(into:buffer,frameCount:AVAudioFrameCount(min(8192,end-file.framePosition)))
                guard buffer.frameLength > 0 else { break }
                try generator.append(buffer,at:nil)
            }
        } else {
            guard let converter = AVAudioConverter(from:source,to:target),
                  let output = AVAudioPCMBuffer(pcmFormat:target,frameCapacity:8192) else { throw URLError(.cannotDecodeContentData) }
            var inputError: Error?
            var done = false
            while !done {
                output.frameLength = 0
                var conversionError: NSError?
                let status = converter.convert(to:output,error:&conversionError) { requested, state in
                    let count = min(AVAudioFramePosition(requested),end-file.framePosition)
                    guard count > 0 else { state.pointee = .endOfStream; return nil }
                    guard let input = AVAudioPCMBuffer(pcmFormat:source,frameCapacity:AVAudioFrameCount(count)) else {
                        inputError = URLError(.cannotDecodeContentData)
                        state.pointee = .endOfStream
                        return nil
                    }
                    do {
                        try file.read(into:input,frameCount:AVAudioFrameCount(count))
                        guard input.frameLength > 0 else { state.pointee = .endOfStream; return nil }
                        state.pointee = .haveData
                        return input
                    } catch {
                        inputError = error
                        state.pointee = .endOfStream
                        return nil
                    }
                }
                if let inputError { throw inputError }
                if let conversionError { throw conversionError }
                if output.frameLength > 0 { try generator.append(output,at:nil) }
                switch status {
                case .haveData: done = output.frameLength == 0
                case .endOfStream, .inputRanDry: done = true
                case .error: throw URLError(.cannotDecodeContentData)
                @unknown default: throw URLError(.cannotDecodeContentData)
                }
            }
        }
        let session = SHSession()
        switch await session.result(from:generator.signature()) {
        case .match(let match):
            if let item = match.mediaItems.first(where:{ !($0.title ?? "").isEmpty }), let title = item.title {
                return (title,item.artist ?? "")
            }
        case .noMatch: continue
        case .error(let error, _):
            throw NSError(domain:"ShrubMusic.Shazam",code:2,userInfo:[NSLocalizedDescriptionKey:"Shazam couldn’t finish: " + error.localizedDescription + " Shazam requires signing with an Apple App ID that has ShazamKit enabled."])
        @unknown default: continue
        }
    }
    throw NSError(domain:"ShrubMusic.Shazam",code:1,userInfo:[NSLocalizedDescriptionKey:"Shazam didn’t recognize this track. Search for its title and artist instead."])
}
