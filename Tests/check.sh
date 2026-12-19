#!/bin/bash
set -eu
cd "$(dirname "$0")/.."
dir=$(mktemp -d)
trap 'rm -rf "$dir"' EXIT
sed '/import AVFoundation/d; /import ShazamKit/d; /^func recognize/,$d' ShrubMusic.swiftpm/Lyrics.swift > "$dir/main.swift"
sed -n '/^struct Song:/,/^}/p' ShrubMusic.swiftpm/Player.swift >> "$dir/main.swift"
cat >> "$dir/main.swift" <<'SWIFT'
let lines = parse("[offset:250]\r\n[00:22.00][00:01.50]Again\n[00:05]Next\n[ar:Test]\n[00:99]Bad")
precondition(lines.map(\.words) == ["Again","Next","Again"])
precondition(lines.map(\.time) == [1.25,4.75,21.75])
precondition(parse("Just plain text").isEmpty)
let track = Song(file:"123.mp3",title:"Song!",artist:"Artist",length:120)
let good = Hit(id:1,trackName:"song",artistName:"Artist",duration:120,syncedLyrics:"test",plainLyrics:nil)
let bad = Hit(id:2,trackName:"Song Live",artistName:"Artist",duration:145,syncedLyrics:"test",plainLyrics:nil)
precondition(good.score(track) > bad.score(track))
let elrc = parse("[00:01.00]<00:01.00>Hello <00:01.50>world<00:02.50>\n[00:03.00]Plain line")
precondition(elrc.count == 2)
precondition(elrc[0].words == "Hello world")
precondition(elrc[0].parts.map(\.text) == ["Hello ","world"])
precondition(elrc[0].parts.map(\.time) == [1.0,1.5])
precondition(elrc[0].end == 2.5)
precondition(elrc[1].parts.isEmpty && elrc[1].words == "Plain line")
precondition(parse("I <3 this").isEmpty)
precondition(lineEnd(elrc,at:0,duration:60) == 2.5)
precondition(lineEnd(elrc,at:1,duration:60) == 60)
precondition(activeLine(elrc,at:2.0) == 0 && activeLine(elrc,at:0.5) == nil)
precondition(sungWordCount(elrc[0],at:1.2) == 1 && sungWordCount(elrc[0],at:1.6) == 2)
let lyricsfile = """
version: '1.0'
metadata:
  title: Test
  artist: Someone
lines:
- text: Stay until the morning
  start_ms: 4200
  end_ms: 6800
  words:
  - text: 'Stay '
    start_ms: 4200
  - text: 'until '
    start_ms: 4800
  - text: 'the '
    start_ms: 5400
  - text: morning
    start_ms: 5750
- text: Line two
  start_ms: 9000
  end_ms: 11000
- text: I'm "quoted": yes
  start_ms: 12000
  end_ms: 13000
  words:
  - text: 'I''m '
    start_ms: 12000
  - text: '"quoted": '
    start_ms: 12200
  - text: yes
    start_ms: 12500
plain: |
  Stay until the morning
  Line two
"""
let fileLines = parseLyricsfile(lyricsfile)
precondition(fileLines.count == 3)
precondition(fileLines[0].words == "Stay until the morning")
precondition(fileLines[0].parts.map(\.text) == ["Stay ","until ","the ","morning"])
precondition(fileLines[0].parts.map(\.time) == [4.2,4.8,5.4,5.75])
precondition(fileLines[0].time == 4.2 && fileLines[0].end == 6.8)
precondition(fileLines[1].parts.isEmpty && fileLines[1].words == "Line two")
precondition(fileLines[2].parts.map(\.text).joined() == "I'm \"quoted\": yes")
let round = parse(enhancedLyrics(fileLines))
precondition(round.map(\.words) == fileLines.map(\.words))
precondition(round[0].parts.map(\.time) == [4.2,4.8,5.4,5.75])
precondition(round[0].end == 6.8)
precondition(round[1].parts.isEmpty && round[1].end == nil)
precondition(lineEnd(round,at:0,duration:60) == 6.8 && lineEnd(round,at:1,duration:60) == 12.0)
let wordHit = Hit(id:3,trackName:"song",artistName:"Artist",duration:120,syncedLyrics:"[00:01.00]Line one",plainLyrics:nil,lyricsfile:lyricsfile,hasWordSync:true)
precondition(wordHit.lyrics.contains("<00:04.20>Stay "))
precondition(wordHit.syncLabel == "Word synced")
precondition(wordHit.score(track) > good.score(track))
precondition(Hit(id:4,trackName:"song",artistName:"Artist",duration:120,syncedLyrics:"[00:01.00]Line one",plainLyrics:nil).syncLabel == "Synced")
let est = karaokeWords(Line(time:10,words:"one two three"),end:13)
precondition(est.count == 3)
precondition(est.map(\.text).joined() == "one two three")
precondition(est[0].start == 10 && est[2].end == 13)
precondition(est[0].start < est[1].start && est[1].start < est[2].start)
let mid = karaokeProgress(est[0],at:(est[0].start+est[0].end)/2)
precondition(mid > 0.4 && mid < 0.6)
precondition(karaokeProgress(est[0],at:10) == 0 && karaokeProgress(est[0],at:12) == 1)
let realWords = karaokeWords(elrc[0],end:2.5)
precondition(realWords.map(\.text) == ["Hello ","world"])
precondition(abs(realWords[0].end-1.5) < 0.001 && realWords[1].end == 2.5)
let clean = parseTrackName("01 - The Kid LAROI - GO (Official Video)")
precondition(clean.title == "GO" && clean.artist == "The Kid LAROI")
precondition(parseTrackName("Artist_Name - Song [Official Audio]").title == "Song")
precondition(parseTrackName("Just A Song").title == "Just A Song" && parseTrackName("Just A Song").artist.isEmpty)
let itunesHits = [iTunesHit(trackName:"GO",artistName:"The Kid LAROI",collectionName:"Album",artworkUrl100:"https://x/100x100bb.jpg",trackTimeMillis:184000),iTunesHit(trackName:"Other",artistName:"Someone",collectionName:nil,artworkUrl100:nil,trackTimeMillis:100000)]
let matched = bestiTunesHit(itunesHits,title:"Go",artist:"The Kid LAROI",duration:185)
precondition(matched?.trackName == "GO" && matched?.collectionName == "Album")
precondition(hiResArtwork("https://x/100x100bb.jpg")?.absoluteString == "https://x/600x600bb.jpg")
let swapped = bestMetadataHit(itunesHits,title:"The Kid LAROI",artist:"GO",duration:185)
precondition(swapped?.trackName == "GO" && swapped?.artistName == "The Kid LAROI")
precondition(bestMetadataHit(itunesHits,title:"Nothing",artist:"",duration:0) == nil)
let rawSync = "[ar:Someone]\n[ti:Song]\n[00:01.00]One\n[Chorus]\nTwo\n[00:03.50]<00:03.50>Three <00:03.90>four<00:04.50>"
let syncEntries = parseSyncEntries(rawSync)
precondition(syncEntries.count == 3)
precondition(syncEntries.map(\.text) == ["One","Two","Three four"])
precondition(syncEntries.map(\.time) == [1.0,nil,3.5])
precondition(syncEntries[2].hasWordTags && !syncEntries[1].hasWordTags)
precondition(firstUnsyncedLine(in:rawSync) == syncEntries[1].line)
let stamped = stampLyricLine(rawSync,lineIndex:syncEntries[1].line,at:2.253)
let stampedEntries = parseSyncEntries(stamped)
precondition(stampedEntries.map(\.time) == [1.0,2.25,3.5])
precondition(stampedEntries[1].text == "Two")
precondition(stamped.contains("[ar:Someone]") && stamped.contains("[Chorus]"))
precondition(firstUnsyncedLine(in:stamped) == nil)
let restamped = stampLyricLine(stamped,lineIndex:syncEntries[2].line,at:5.0)
precondition(parseSyncEntries(restamped)[2].time == 5.0)
precondition(parseSyncEntries(restamped)[2].hasWordTags)
precondition(restamped.contains("<00:05.00>Three <00:05.40>four<00:06.00>"))
precondition(parseSyncEntries(restamped)[2].text == "Three four")
let cleared = clearLyricTimestamp(restamped,lineIndex:syncEntries[2].line)
precondition(parseSyncEntries(cleared)[2].time == nil)
precondition(parseSyncEntries(cleared)[2].text == "Three four")
precondition(firstUnsyncedLine(in:cleared) == syncEntries[2].line)
let crlf = stampLyricLine("One\r\nTwo\r\n",lineIndex:1,at:4.0)
precondition(crlf == "One\n[00:04.00]Two\n")
precondition(firstUnsyncedLine(in:crlf) == 0)
precondition(stampableTime(loaded:false,playing:false,liveTime:0) == nil)
precondition(stampableTime(loaded:false,playing:true,liveTime:3) == nil)
precondition(stampableTime(loaded:true,playing:false,liveTime:0) == nil)
precondition(stampableTime(loaded:true,playing:false,liveTime:42.4) == 42.4)
precondition(stampableTime(loaded:true,playing:true,liveTime:0) == 0)
precondition(stampableTime(loaded:true,playing:true,liveTime:7.5) == 7.5)
let plainSync = "[ar:X]\n[00:10.00]One\n[00:20.00]Two"
precondition(bakeLyricTiming(plainSync,offset:0,scale:1) == plainSync)
let tuned = "[ar:Someone]\n[offset:500]\n[00:10.00]<00:10.00>Hi <00:11.00>there<00:12.00>\n[00:20.00]Next"
let beforeTune = parse(tuned)
let bakedTune = bakeLyricTiming(tuned,offset:1.0,scale:1.25)
let afterTune = parse(bakedTune)
precondition(beforeTune.count == 2 && afterTune.count == 2)
precondition(abs((beforeTune[0].time-1.0)/1.25 - afterTune[0].time) < 0.011)
precondition(afterTune[0].parts.count == 2)
precondition(abs((beforeTune[0].parts[0].time-1.0)/1.25 - afterTune[0].parts[0].time) < 0.011)
precondition(abs((beforeTune[0].parts[1].time-1.0)/1.25 - afterTune[0].parts[1].time) < 0.011)
precondition(beforeTune[0].end != nil && afterTune[0].end != nil)
precondition(abs((beforeTune[0].end!-1.0)/1.25 - afterTune[0].end!) < 0.011)
precondition(abs((beforeTune[1].time-1.0)/1.25 - afterTune[1].time) < 0.011)
precondition(!bakedTune.contains("offset:") && bakedTune.contains("[ar:Someone]"))
precondition(bakeLyricTiming(bakedTune,offset:0,scale:1) == bakedTune)
let flatBaked = bakeLyricTiming(plainSync,offset:2,scale:2)
precondition(parseSyncEntries(flatBaked).map(\.time) == [4.0,9.0])
let flatStamped = stampLyricLine(flatBaked,lineIndex:2,at:12.5)
precondition(parse(flatStamped).map(\.time) == [4.0,12.5])
print("Lyric tests passed")
SWIFT
swift "$dir/main.swift"
