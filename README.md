# ShrubMusic Offline
Unzip in Files on iPad. Open ShrubMusic.swiftpm in Swift Playgrounds and tap Run. The project targets iOS 17+. The Playgrounds version uses a placeholder icon. Background audio is configured in the Xcode build only.

Choose audio files, then tap a song. The top-right sliders open track details. Search LRCLIB, select a result and save. Search is opt-in. Shazam recognition requires the ShazamKit service on the signed app ID and compatible audio. If unavailable, enter the song and artist in the search field. You can also import UTF-8 LRC or TXT. For plain lyrics, play the song and tap Stamp as each line begins. Save, then open Lyrics. Positive timing advance highlights lines earlier. Speed adjusts gradual drift. Tap a timed line to seek.

The app copies files and stores edits locally. Keep originals. No billing, accounts or streaming. Track searches send the query to LRCLIB. Identify sends a signature to Shazam and looks up the result through LRCLIB.

[Download ShrubMusic.ipa from the latest release](https://github.com/zoinkdoggie94/ShrubMusic-Offline/releases/latest/download/ShrubMusic.ipa). Sign the IPA before installing.

Every push to main or manual run on main tests the lyrics code, builds the shared ShrubMusic scheme from ShrubMusic.xcodeproj, checks the ARM64 executable, publishes a GitHub Release and downloads the asset to compare it with the local IPA. For a local build open ShrubMusic.xcodeproj, select a signing team and run on device. Run bash Tests/check.sh on macOS to test parsing and matching.

Device checks: import tagged and untagged music, check artwork, correct metadata, sync and save lyrics, relaunch offline, seek between lines, then delete a copied track and confirm the original remains in Files.
