import Foundation
import AVFoundation
import ShazamKit

struct Word: Identifiable {
    let id = UUID()
    let time: Double
    let text: String
}

struct Line: Identifiable {
    let id = UUID()
    let time: Double
    let words: String
    var parts: [Word] = []
    var end: Double? = nil
}

private func stampTime(_ tag: String) -> Double? {
    let pair = tag.trimmingCharacters(in:.whitespaces).split(separator: ":")
    guard pair.count == 2, let m = Int(pair[0]), let s = Double(pair[1]), m >= 0, s >= 0, s < 60 else { return nil }
    return Double(m)*60+s
}

private func wordTags(_ row: String) -> [(range: Range<String.Index>, time: Double)] {
    var tags = [(range: Range<String.Index>, time: Double)]()
    var search = row.startIndex
    while search < row.endIndex, let open = row[search...].firstIndex(of:"<"), let close = row[open...].firstIndex(of:">") {
        if let t = stampTime(String(row[row.index(after:open)..<close])) {
            tags.append((open..<row.index(after:close), t))
            search = row.index(after:close)
        } else {
            search = row.index(after:open)
        }
    }
    return tags
}

// Reads enhanced LRC word tags (<mm:ss.xx>) from one line. A trailing tag with no
// text after it marks where the line ends.
private func parseWords(_ row: String, offset: Double) -> (text: String, parts: [Word], end: Double?) {
    let tags = wordTags(row)
    guard !tags.isEmpty else { return (row, [], nil) }
    let lead = String(row[..<tags[0].range.lowerBound])
    var parts = [Word]()
    var end: Double?
    for (i, tag) in tags.enumerated() {
        let after = tag.range.upperBound
        let stop = i + 1 < tags.count ? tags[i+1].range.lowerBound : row.endIndex
        var text = String(row[after..<stop])
        if i == 0 && !lead.isEmpty { text = lead + text }
        if text.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty {
            if i == tags.count - 1 { end = tag.time - offset }
            continue
        }
        parts.append(Word(time: tag.time - offset, text: text))
    }
    guard !parts.isEmpty else { return (row, [], nil) }
    parts[0] = Word(time: parts[0].time, text: String(parts[0].text.drop(while: { $0 == " " || $0 == "\t" || $0 == "\r" || $0 == "\n" })))
    let last = parts.count - 1
    var tail = parts[last].text
    while let c = tail.last, c == " " || c == "\t" || c == "\r" || c == "\n" { tail.removeLast() }
    parts[last] = Word(time: parts[last].time, text: tail)
    let text = parts.map(\.text).joined().trimmingCharacters(in:.whitespacesAndNewlines)
    return (text, parts, end)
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
            if let t = stampTime(tag) { stamps.append(t) }
        }
        guard !row.isEmpty else { continue }
        let parsed = parseWords(row, offset: offset)
        if !stamps.isEmpty {
            for t in stamps { result.append(Line(time: t - offset, words: parsed.text, parts: parsed.parts, end: parsed.end)) }
        } else if !parsed.parts.isEmpty {
            result.append(Line(time: parsed.parts[0].time, words: parsed.text, parts: parsed.parts, end: parsed.end))
        }
    }
    return result.sorted { $0.time < $1.time }
}

private func lrcStamp(_ t: Double) -> String {
    let cs = Int((max(0,t)*100).rounded())
    return String(format:"%02d:%02d.%02d",cs/6000,cs/100%60,cs%100)
}

// Writes lines back as enhanced LRC so word timings survive in the saved text.
func enhancedLyrics(_ lines: [Line]) -> String {
    lines.map { line in
        var out = "[" + lrcStamp(line.time) + "]"
        if line.parts.isEmpty { return out + line.words }
        for word in line.parts { out += "<" + lrcStamp(word.time) + ">" + word.text }
        if let end = line.end, let last = line.parts.last, end > last.time { out += "<" + lrcStamp(end) + ">" }
        return out
    }.joined(separator:"\n")
}

// Line index that is playing at time t, or nil before the first line.
func activeLine(_ lines: [Line], at t: Double) -> Int? {
    lines.lastIndex { $0.time <= t }
}

// When a line stops being shown: its own end mark, else the next line, else the track end.
func lineEnd(_ lines: [Line], at index: Int, duration: Double) -> Double {
    let line = lines[index]
    let next = index + 1 < lines.count ? lines[index+1].time : nil
    if let end = line.end, end > line.time { return end }
    if !line.parts.isEmpty, let last = line.parts.last {
        let previous = line.parts.dropLast().last?.time
        let gap = previous.map { last.time - $0 } ?? 0.4
        var stop = last.time + min(1.4,max(0.35,gap))
        if let next, next > last.time { stop = min(stop,next) }
        else if next == nil, duration > last.time { stop = min(stop,duration) }
        return max(line.time,stop)
    }
    if let next, next > line.time { return next }
    return duration > line.time ? duration : line.time + 8
}

// Number of words in a line that have started by time t.
func sungWordCount(_ line: Line, at t: Double) -> Int {
    var count = 0
    for word in line.parts where word.time <= t { count += 1 }
    return count
}

// Minimal YAML reader for LRCLIB lyricsfile documents (lines, words, start_ms, end_ms).
private indirect enum YAMLNode {
    case scalar(String)
    case map([(String, YAMLNode)])
    case list([YAMLNode])
}

private struct YAMLLine {
    let indent: Int
    let content: String
}

private func yamlLines(_ text: String) -> [YAMLLine] {
    var out = [YAMLLine]()
    for raw in text.components(separatedBy: .newlines) {
        var n = 0
        var idx = raw.startIndex
        while idx < raw.endIndex, raw[idx] == " " { n += 1; idx = raw.index(after: idx) }
        let content = String(raw[idx...]).trimmingCharacters(in:.whitespaces)
        if content.isEmpty || content.hasPrefix("#") { continue }
        out.append(YAMLLine(indent: n, content: content))
    }
    return out
}

private func yamlPair(_ s: String) -> (String, String)? {
    guard let colon = s.firstIndex(of: ":") else { return nil }
    let key = String(s[..<colon]).trimmingCharacters(in:.whitespaces)
    guard !key.isEmpty, key.allSatisfy({ $0.isLetter || $0.isNumber || $0 == "_" || $0 == "-" }) else { return nil }
    let rest = String(s[s.index(after: colon)...])
    if !rest.isEmpty && !rest.hasPrefix(" ") { return nil }
    return (key, rest.trimmingCharacters(in:.whitespaces))
}

private func yamlScalar(_ raw: String) -> String {
    let s = raw.trimmingCharacters(in:.whitespaces)
    if s.count >= 2, s.hasPrefix("'"), s.hasSuffix("'") {
        return String(s.dropFirst().dropLast()).replacingOccurrences(of:"''", with:"'")
    }
    if s.count >= 2, s.hasPrefix("\""), s.hasSuffix("\"") {
        let chars = Array(s.dropFirst().dropLast())
        var out = ""
        var k = 0
        while k < chars.count {
            let c = chars[k]
            if c == "\\", k + 1 < chars.count {
                switch chars[k+1] {
                case "n": out.append("\n"); k += 2
                case "t": out.append("\t"); k += 2
                case "r": out.append("\r"); k += 2
                case "\"": out.append("\""); k += 2
                case "\\": out.append("\\"); k += 2
                case "/": out.append("/"); k += 2
                case "u":
                    if k + 5 < chars.count, let v = UInt32(String(chars[(k+2)...(k+5)]),radix:16), let u = UnicodeScalar(v) {
                        out.append(Character(u)); k += 6
                    } else { out.append(c); k += 1 }
                default: out.append(chars[k+1]); k += 2
                }
            } else { out.append(c); k += 1 }
        }
        return out
    }
    return s
}

private struct YAMLParser {
    let lines: [YAMLLine]
    var i = 0

    mutating func parse() -> YAMLNode {
        guard !lines.isEmpty else { return .scalar("") }
        let first = lines[0]
        return first.content.hasPrefix("-") ? parseList(first.indent) : parseMap(first.indent)
    }

    private func isItem(_ s: String) -> Bool { s == "-" || s.hasPrefix("- ") }

    mutating func parseList(_ indent: Int) -> YAMLNode {
        var items = [YAMLNode]()
        while i < lines.count {
            let line = lines[i]
            if line.indent < indent || (line.indent == indent && !isItem(line.content)) { break }
            if line.indent > indent { i += 1; continue }
            let rest = String(line.content.dropFirst()).trimmingCharacters(in:.whitespaces)
            if rest.isEmpty {
                i += 1
                if i < lines.count && lines[i].indent > indent { items.append(parseBlock(lines[i].indent)) }
                else { items.append(.scalar("")) }
            } else if let (key, value) = yamlPair(rest) {
                i += 1
                var pairs = [(key, parseValue(value, keyIndent: indent + 2))]
                if i < lines.count && lines[i].indent > indent {
                    let child = lines[i].indent
                    if case .map(let more) = parseMap(child) { pairs.append(contentsOf: more) }
                }
                items.append(.map(pairs))
            } else {
                i += 1
                items.append(.scalar(yamlScalar(rest)))
            }
        }
        return .list(items)
    }

    mutating func parseMap(_ indent: Int) -> YAMLNode {
        var pairs = [(String, YAMLNode)]()
        while i < lines.count {
            let line = lines[i]
            if line.indent < indent { break }
            if line.indent > indent || isItem(line.content) { break }
            guard let (key, value) = yamlPair(line.content) else { break }
            i += 1
            pairs.append((key, parseValue(value, keyIndent: indent)))
        }
        return .map(pairs)
    }

    mutating func parseBlock(_ indent: Int) -> YAMLNode {
        if i < lines.count && isItem(lines[i].content) { return parseList(indent) }
        return parseMap(indent)
    }

    mutating func parseValue(_ raw: String, keyIndent: Int) -> YAMLNode {
        let v = raw.trimmingCharacters(in:.whitespaces)
        if v.hasPrefix("|") || v.hasPrefix(">") {
            var parts = [String]()
            while i < lines.count && lines[i].indent > keyIndent { parts.append(lines[i].content); i += 1 }
            return .scalar(parts.joined(separator:"\n"))
        }
        if !v.isEmpty { return .scalar(yamlScalar(v)) }
        guard i < lines.count else { return .scalar("") }
        let next = lines[i]
        if next.indent > keyIndent { return parseBlock(next.indent) }
        if next.indent == keyIndent && isItem(next.content) { return parseList(next.indent) }
        return .scalar("")
    }
}

private func mapValue(_ node: YAMLNode, _ key: String) -> YAMLNode? {
    if case .map(let pairs) = node { return pairs.first { $0.0 == key }?.1 }
    return nil
}

private func nodeText(_ node: YAMLNode?) -> String? {
    if case .scalar(let s)? = node { return s }
    return nil
}

private func nodeNumber(_ node: YAMLNode?) -> Double? {
    guard let s = nodeText(node) else { return nil }
    return Double(s.trimmingCharacters(in:.whitespaces))
}

// Reads LRCLIB's Lyricsfile YAML into timed lines, including per-word start times.
func parseLyricsfile(_ yaml: String) -> [Line] {
    var parser = YAMLParser(lines: yamlLines(yaml))
    let root = parser.parse()
    guard let listNode = mapValue(root,"lines"), case .list(let items) = listNode else { return [] }
    var result = [Line]()
    for item in items {
        let rawText = nodeText(mapValue(item,"text")) ?? ""
        var words = [Word]()
        if let wordsNode = mapValue(item,"words"), case .list(let entries) = wordsNode {
            for entry in entries {
                guard let text = nodeText(mapValue(entry,"text")), let ms = nodeNumber(mapValue(entry,"start_ms")) else { continue }
                words.append(Word(time: ms/1000, text: text))
            }
        }
        let start = nodeNumber(mapValue(item,"start_ms")).map { $0/1000 } ?? words.first?.time
        guard let start else { continue }
        let end = nodeNumber(mapValue(item,"end_ms")).map { $0/1000 }
        let joined = words.map(\.text).joined().trimmingCharacters(in:.whitespacesAndNewlines)
        let text = joined.isEmpty ? rawText.trimmingCharacters(in:.whitespacesAndNewlines) : joined
        guard !text.isEmpty else { continue }
        result.append(Line(time: start, words: text, parts: words, end: end))
    }
    return result.sorted { $0.time < $1.time }
}

struct Hit: Decodable, Identifiable {
    let id: Int
    let trackName, artistName: String
    let duration: Double?
    let syncedLyrics, plainLyrics: String?
    var lyricsfile: String? = nil
    var hasWordSync: Bool? = nil
    // Word-synced lines come from LRCLIB's lyricsfile and are kept as enhanced LRC.
    var wordSynced: String? {
        guard hasWordSync != false, let file = lyricsfile else { return nil }
        let lines = parseLyricsfile(file)
        guard lines.contains(where: { !$0.parts.isEmpty }) else { return nil }
        let text = enhancedLyrics(lines)
        return text.isEmpty ? nil : text
    }
    var lyrics: String { wordSynced ?? syncedLyrics ?? plainLyrics ?? "" }
    var syncLabel: String {
        if wordSynced != nil { return "Word synced" }
        return syncedLyrics == nil ? "Plain" : "Synced"
    }
    func score(_ song: Song) -> Double {
        textSimilarity(trackName,song.title)*5 + textSimilarity(artistName,song.artist)*3
            + max(0,2-abs((duration ?? 0)-song.length)/4) + (hasWordSync == true ? 0.4 : (syncedLyrics == nil ? 0 : 0.3))
    }
}

// One word with a time span, used for smooth karaoke filling.
struct TimedWord: Identifiable {
    let id = UUID()
    let text: String
    let start: Double
    let end: Double
}

// Word timings for display: real word-synced timings, else words spread across the line.
func karaokeWords(_ line: Line, end: Double) -> [TimedWord] {
    let stop = max(end, line.time + 0.4)
    if !line.parts.isEmpty {
        var out = [TimedWord]()
        for (i, word) in line.parts.enumerated() {
            let next = i + 1 < line.parts.count ? line.parts[i + 1].time : stop
            out.append(TimedWord(text: word.text, start: word.time, end: max(next, word.time + 0.06)))
        }
        return out
    }
    let pieces = line.words.split(separator: " ", omittingEmptySubsequences: true).map(String.init)
    guard !pieces.isEmpty else { return [] }
    let weights = pieces.map { Double(max(1, $0.count)) }
    let total = max(1, weights.reduce(0, +))
    var t = line.time
    var out = [TimedWord]()
    for (i, piece) in pieces.enumerated() {
        let span = (stop - line.time) * weights[i] / total
        let finish = i == pieces.count - 1 ? stop : t + span
        out.append(TimedWord(text: piece + (i == pieces.count - 1 ? "" : " "), start: t, end: max(finish, t + 0.06)))
        t = finish
    }
    return out
}

func karaokeProgress(_ word: TimedWord, at t: Double) -> Double {
    guard word.end > word.start else { return t >= word.start ? 1 : 0 }
    return min(1, max(0, (t - word.start) / (word.end - word.start)))
}

func textSimilarity(_ a: String, _ b: String) -> Double {
    func tokens(_ s: String) -> Set<String> {
        Set(s.folding(options:[.diacriticInsensitive,.caseInsensitive], locale:.current)
            .components(separatedBy: CharacterSet.alphanumerics.inverted).filter { !$0.isEmpty })
    }
    let x = tokens(a), y = tokens(b)
    guard !x.isEmpty, !y.isEmpty else { return 0 }
    return Double(x.intersection(y).count) / Double(x.union(y).count)
}

struct SongGuess {
    var title = ""
    var artist = ""
}

// Guesses artist and title from a file name like "Artist - Title (Official Video).mp3".
func parseTrackName(_ raw: String) -> SongGuess {
    var s = raw.replacingOccurrences(of:"_", with:" ")
    let noise = ["official","video","audio","lyric","visualizer","music video","m/v","mv","hd","hq","4k","explicit","clean","color coded","topic","full song","with lyrics"]
    let pattern = #"[\(\[\{][^\)\]\}]*[\)\]\}]"#
    if let re = try? NSRegularExpression(pattern:pattern) {
        let ns = s as NSString
        var result = ""
        var last = 0
        for m in re.matches(in:s, range:NSRange(location:0,length:ns.length)) {
            let content = ns.substring(with:m.range).lowercased()
            if noise.contains(where: { content.contains($0) }) {
                result += ns.substring(with:NSRange(location:last,length:m.range.location-last))
                last = m.range.location + m.range.length
            }
        }
        result += ns.substring(with:NSRange(location:last,length:ns.length-last))
        s = result
    }
    s = s.replacingOccurrences(of:#"^\s*(?:track\s*)?\d{1,3}\s*[-.\u2013\u2014._)]\s*"#, with:"", options:[.regularExpression,.caseInsensitive])
    s = s.trimmingCharacters(in: .whitespacesAndNewlines)
    let trimSet = CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn:"-\u{2013}\u{2014}"))
    for sep in [" - ", " \u{2013} ", " \u{2014} ", " ~ ", " | "] {
        if let r = s.range(of:sep) {
            let left = String(s[..<r.lowerBound]).trimmingCharacters(in:trimSet)
            let right = String(s[r.upperBound...]).trimmingCharacters(in:trimSet)
            if !left.isEmpty && !right.isEmpty { return SongGuess(title:right, artist:left) }
        }
    }
    return SongGuess(title:s, artist:"")
}

struct iTunesHit: Decodable {
    let trackName, artistName, collectionName, artworkUrl100: String?
    let trackTimeMillis: Double?
}

struct iTunesResponse: Decodable {
    let results: [iTunesHit]
}

func hiResArtwork(_ link: String) -> URL? {
    let fixed = link.replacingOccurrences(of:"100x100", with:"600x600")
    return URL(string:fixed) ?? URL(string:link)
}

func bestiTunesHit(_ hits: [iTunesHit], title: String, artist: String, duration: Double) -> iTunesHit? {
    var best: (hit: iTunesHit, score: Double)?
    for hit in hits {
        guard let name = hit.trackName, !name.isEmpty else { continue }
        let nameScore = textSimilarity(name, title)
        guard nameScore > 0.3 else { continue }
        let artistScore = artist.trimmingCharacters(in:.whitespaces).isEmpty ? 0 : textSimilarity(hit.artistName ?? "", artist)
        let length = (hit.trackTimeMillis ?? 0) / 1000
        let timeBonus: Double = duration > 0 && length > 0 ? max(0, 1.5 - abs(length - duration)/6) : 0
        let total = nameScore*5 + artistScore*3 + timeBonus
        if best == nil || total > best!.score { best = (hit, total) }
    }
    return best?.hit
}

// Picks the best iTunes hit. Also tries the swapped title and artist in case
// the file name was written as "Title - Artist".
func bestMetadataHit(_ hits: [iTunesHit], title: String, artist: String, duration: Double) -> iTunesHit? {
    if let hit = bestiTunesHit(hits,title:title,artist:artist,duration:duration) { return hit }
    guard !artist.trimmingCharacters(in:.whitespaces).isEmpty else { return nil }
    return bestiTunesHit(hits,title:artist,artist:title,duration:duration)
}

// MARK: - Manual lyric syncing

struct SyncEntry: Equatable {
    let line: Int        // physical line index in the lyric text
    let time: Double?    // line start time in seconds
    let text: String     // plain lyric text for display
    let hasWordTags: Bool
}

// True for tag-only rows such as [ar:Someone], [offset:0] or [Chorus].
private func isTagOnlyRow(_ row: String) -> Bool {
    let t = row.trimmingCharacters(in:.whitespacesAndNewlines)
    guard !t.isEmpty else { return false }
    return t.range(of:#"^(?:\[[^\]\n]+\]\s*)+$"#,options:.regularExpression) != nil
}

// First [mm:ss.xx] timestamp on a row, if it starts with one.
private func leadingLineTime(_ row: String) -> Double? {
    let s = row.trimmingCharacters(in:.whitespacesAndNewlines)
    guard s.hasPrefix("["), let end = s.firstIndex(of:"]") else { return nil }
    return stampTime(String(s[s.index(after:s.startIndex)..<end]))
}

// Removes leading line timestamps and inline word tags to get the sung text.
private func plainSyncText(_ row: String) -> String {
    var s = row.trimmingCharacters(in:.whitespacesAndNewlines)
    while s.hasPrefix("["), let end = s.firstIndex(of:"]") {
        let tag = String(s[s.index(after:s.startIndex)..<end])
        guard stampTime(tag) != nil else { break }
        s = String(s[s.index(after:end)...]).trimmingCharacters(in:.whitespacesAndNewlines)
    }
    let tags = wordTags(s)
    guard !tags.isEmpty else { return s }
    var out = ""
    var cursor = s.startIndex
    for tag in tags {
        out += s[cursor..<tag.range.lowerBound]
        cursor = tag.range.upperBound
    }
    out += s[cursor...]
    return out.trimmingCharacters(in:.whitespacesAndNewlines)
}

// Lists the lyric rows the user can time, skipping header tags and section labels.
func parseSyncEntries(_ lyrics: String) -> [SyncEntry] {
    var result = [SyncEntry]()
    for (index, raw) in normalizedSyncRows(lyrics).enumerated() {
        let row = raw
        let trimmed = row.trimmingCharacters(in:.whitespacesAndNewlines)
        if trimmed.isEmpty || isTagOnlyRow(trimmed) { continue }
        let text = plainSyncText(row)
        if text.isEmpty { continue }
        result.append(SyncEntry(line:index,time:leadingLineTime(row),text:text,hasWordTags:!wordTags(row).isEmpty))
    }
    return result
}

// Splits rows on any line ending. Swift treats "\r\n" as one character, so
// split it explicitly and work with plain "\n" rows.
private func normalizedSyncRows(_ lyrics: String) -> [String] {
    lyrics.replacingOccurrences(of:"\r\n",with:"\n")
        .replacingOccurrences(of:"\r",with:"\n")
        .components(separatedBy:"\n")
}

// First lyric row without a line timestamp, so syncing picks up where it stopped.
func firstUnsyncedLine(in lyrics: String) -> Int? {
    parseSyncEntries(lyrics).first { $0.time == nil }?.line
}

private func shiftWordTimings(in row: String, by delta: Double) -> String {
    let tags = wordTags(row)
    guard !tags.isEmpty else { return row }
    var out = ""
    var cursor = row.startIndex
    for tag in tags {
        out += row[cursor..<tag.range.lowerBound]
        out += "<" + lrcStamp(tag.time + delta) + ">"
        cursor = tag.range.upperBound
    }
    out += row[cursor...]
    return out
}

// Time to use for a stamp. Returns nil when the song is not loaded or is
// paused at the start, so a tap can never stamp 0:00 by mistake.
func stampableTime(loaded: Bool, playing: Bool, liveTime: Double) -> Double? {
    guard loaded else { return nil }
    let t = max(0, liveTime)
    if t > 0 { return t }
    return playing ? 0 : nil
}

// Sets the start time of one lyric row and keeps every other row, header or blank line as it was.
func stampLyricLine(_ lyrics: String, lineIndex: Int, at seconds: Double) -> String {
    var rows = normalizedSyncRows(lyrics)
    guard lineIndex >= 0, lineIndex < rows.count else { return lyrics }
    let row = rows[lineIndex]
    let time = max(0,seconds)
    var stamped = "[" + lrcStamp(time) + "]"
    if let old = leadingLineTime(row), !wordTags(row).isEmpty {
        // Re-timing a word-synced row: move its word tags by the same amount.
        var body = row.trimmingCharacters(in:.whitespacesAndNewlines)
        while body.hasPrefix("["), let end = body.firstIndex(of:"]"), stampTime(String(body[body.index(after:body.startIndex)..<end])) != nil {
            body = String(body[body.index(after:end)...]).trimmingCharacters(in:.whitespacesAndNewlines)
        }
        stamped += shiftWordTimings(in:body, by:time - old)
    } else {
        stamped += plainSyncText(row)
    }
    rows[lineIndex] = stamped
    return rows.joined(separator:"\n")
}

// Removes the line and word timestamps of one row, leaving plain text.
func clearLyricTimestamp(_ lyrics: String, lineIndex: Int) -> String {
    var rows = normalizedSyncRows(lyrics)
    guard lineIndex >= 0, lineIndex < rows.count else { return lyrics }
    rows[lineIndex] = plainSyncText(rows[lineIndex])
    return rows.joined(separator:"\n")
}

// Rewrites one row's leading [mm:ss.xx] and inline <mm:ss.xx> times to the
// player timeline. Leading [offset:...] tags are dropped because their effect
// is baked into the times.
private func rewriteTimes(in row: String, subtract: Double, scale: Double) -> String {
    var out = ""
    var index = row.startIndex
    var atStart = true
    while index < row.endIndex {
        let c = row[index]
        if c == " " || c == "\t" { out.append(c); index = row.index(after:index); continue }
        if c == "[", atStart, let close = row[row.index(after:index)...].firstIndex(of:"]") {
            let inner = String(row[row.index(after:index)..<close]).trimmingCharacters(in:.whitespaces)
            let next = row.index(after:close)
            if inner.lowercased().hasPrefix("offset:") { index = next; continue }
            if let t = stampTime(inner) {
                out += "[" + lrcStamp(max(0,(t - subtract) / scale)) + "]"
                index = next; continue
            }
            out += String(row[index...close]); index = next; continue
        }
        if c == "<", let close = row[row.index(after:index)...].firstIndex(of:">") {
            let inner = String(row[row.index(after:index)..<close])
            if let t = stampTime(inner.trimmingCharacters(in:.whitespaces)) {
                out += "<" + lrcStamp(max(0,(t - subtract) / scale)) + ">"
                index = row.index(after:close)
                atStart = false
                continue
            }
        }
        out.append(c)
        index = row.index(after:index)
        atStart = false
    }
    return out
}

// Applies the song's shift, speed and [offset:...] tags to the stored lyric
// times and returns lyrics that play the same with shift 0 and speed 1.
// Manual syncing then stamps plain audio time that cannot drift.
func bakeLyricTiming(_ lyrics: String, offset: Double, scale: Double) -> String {
    let safeScale = scale > 0 ? scale : 1
    let hasOffsetTag = lyrics.range(of:#"(?i)\[offset\s*:"#,options:.regularExpression) != nil
    if offset == 0 && safeScale == 1 && !hasOffsetTag { return lyrics }
    var rows = normalizedSyncRows(lyrics)
    var lrcOffset = 0.0
    for (index, row) in rows.enumerated() {
        var probe = row.trimmingCharacters(in:.whitespacesAndNewlines)
        while probe.hasPrefix("["), let end = probe.firstIndex(of:"]") {
            let tag = String(probe[probe.index(after:probe.startIndex)..<end])
            probe = String(probe[probe.index(after:end)...]).trimmingCharacters(in:.whitespaces)
            if tag.lowercased().hasPrefix("offset:") { lrcOffset = (Double(tag.dropFirst(7)) ?? 0) / 1000 }
        }
        rows[index] = rewriteTimes(in:row, subtract:lrcOffset + offset, scale:safeScale)
    }
    return rows.joined(separator:"\n")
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
    let excerpt = min(file.length,AVAudioFramePosition(source.sampleRate * 14))
    let maxStart = max(0,file.length - excerpt)
    let fractions = [0.33,0.6,0.1,0.5,0.8]
    var seen = Set<AVAudioFramePosition>()
    var lastError: Error?
    for fraction in fractions {
        let start = min(maxStart,AVAudioFramePosition(Double(maxStart) * fraction))
        guard seen.insert(start).inserted else { continue }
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
            lastError = error
            continue
        @unknown default: continue
        }
    }
    if let lastError {
        throw NSError(domain:"ShrubMusic.Shazam",code:2,userInfo:[NSLocalizedDescriptionKey:lastError.localizedDescription])
    }
    throw NSError(domain:"ShrubMusic.Shazam",code:1,userInfo:[NSLocalizedDescriptionKey:"Shazam didn’t recognize this track."])
}
