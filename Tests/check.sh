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
print("Lyric tests passed")
SWIFT
swift "$dir/main.swift"
