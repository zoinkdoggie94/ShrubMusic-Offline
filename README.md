# ShrubMusic Offline
Unzip in Files on iPad. Open ShrubMusic.swiftpm in Swift Playgrounds and tap Run. The project targets iOS 17+. The Playgrounds version uses a placeholder icon. Background audio is configured in the Xcode build only.

Choose audio files, then tap a song to open the full-screen player. Tap **Find lyrics**, tap **Search lyrics**, and choose a result to save it offline. The search starts with your track’s title and artist. You can also import UTF-8 LRC or TXT, or open **Edit lyrics by hand** to paste lyrics and stamp them while a track plays. **Adjust lyric timing** fixes offset and drift. Tap a timed line in the player to seek. When LRCLIB has word-level timings for a track, the result shows **Word synced** and each word lights up as it plays, both in the lyrics view and on the current line under the album art in Now Playing. Each word fills smoothly from left to right, active lines brighten and scroll with a spring, and old lines fade out. If an imported file has no title, artist, album or artwork, the app guesses from the file name, then fills gaps from the iTunes Search API and saves the artwork offline. **Identify song** tries Shazam first and falls back to the file name and iTunes when Shazam cannot match.

Shazam catalog recognition needs an internet connection and signing with an [Apple App ID that has ShazamKit enabled](https://developer.apple.com/help/account/services/shazamkit/). If Shazam is unavailable or can’t find your recording, search for the song and artist or import an LRC instead.

The app copies files and stores edits locally. Keep originals. No billing, accounts or streaming. Track searches send the query to LRCLIB. Identify sends a signature to Shazam, falls back to the iTunes Search API and the file name when Shazam cannot match, then looks up lyrics through LRCLIB. Importing an untagged file also asks the iTunes Search API for missing details.

[Download ShrubMusic.ipa from the latest release](https://github.com/zoinkdoggie94/ShrubMusic-Offline/releases/latest/download/ShrubMusic.ipa). Sign the IPA before installing.

Every push to main or manual run on main tests the lyrics code, builds the shared ShrubMusic scheme from ShrubMusic.xcodeproj, checks the ARM64 executable, publishes a GitHub Release and downloads the asset to compare it with the local IPA. For a local build open ShrubMusic.xcodeproj, select a signing team and run on device. Run bash Tests/check.sh on macOS to test parsing and matching.

Device checks: import tagged and untagged music, check artwork, correct metadata, sync and save lyrics, relaunch offline, seek between lines, then delete a copied track and confirm the original remains in Files.
