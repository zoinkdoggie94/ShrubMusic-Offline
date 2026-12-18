// swift-tools-version: 5.9
import PackageDescription
import AppleProductTypes
let package = Package(
    name: "ShrubMusic",
    platforms: [.iOS("17.0")],
    products: [.iOSApplication(
        name: "ShrubMusic", targets: ["AppModule"],
        bundleIdentifier: "com.zoinkdoggie94.shrubmusic.offline",
        teamIdentifier: "", displayVersion: "1.0", bundleVersion: "1",
        appIcon: .placeholder(icon: .star), accentColor: .presetColor(.green),
        supportedDeviceFamilies: [.pad, .phone],
        supportedInterfaceOrientations: [.portrait, .landscapeLeft, .landscapeRight, .portraitUpsideDown(.when(deviceFamilies: [.pad]))]
    )],
    targets: [.executableTarget(name: "AppModule", path: ".")]
)
