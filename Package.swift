// swift-tools-version:6.0
import PackageDescription

// CueCore is plain Swift + Foundation, so its tests also run on Linux and Windows.
// The Cue app target needs macOS 26 (on-device speech and Apple Intelligence).
var targets: [Target] = [
    .target(name: "CueCore", swiftSettings: [.swiftLanguageMode(.v5)]),
    .testTarget(name: "CueCoreTests", dependencies: ["CueCore"], swiftSettings: [.swiftLanguageMode(.v5)]),
]
var products: [Product] = [.library(name: "CueCore", targets: ["CueCore"])]

#if os(macOS)
targets.append(.executableTarget(
    name: "Cue",
    dependencies: ["CueCore"],
    swiftSettings: [.swiftLanguageMode(.v5)],
    linkerSettings: [
        .linkedFramework("AppKit"),
        .linkedFramework("AVFoundation"),
        .linkedFramework("Speech"),
        .linkedFramework("Carbon"),
        .linkedFramework("CoreAudio"),
        .linkedFramework("ServiceManagement"),
    ]
))
products.append(.executable(name: "Cue", targets: ["Cue"]))
#endif

let package = Package(
    name: "Cue",
    platforms: [.macOS("26.0")],
    products: products,
    targets: targets
)
