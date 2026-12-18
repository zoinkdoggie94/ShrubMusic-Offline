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
print("Lyric tests passed")
SWIFT
swift "$dir/main.swift"
