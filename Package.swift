// swift-tools-version: 5.9
import Foundation
import PackageDescription

var testSwiftSettings: [SwiftSetting] = []
let cltTestingPluginsDir = "/Library/Developer/CommandLineTools/usr/lib/swift/host/plugins/testing"
let cltPluginServer = "/Library/Developer/CommandLineTools/usr/bin/swift-plugin-server"
if FileManager.default.fileExists(atPath: cltTestingPluginsDir),
   FileManager.default.fileExists(atPath: cltPluginServer)
{
    testSwiftSettings.append(.unsafeFlags([
        "-external-plugin-path",
        "\(cltTestingPluginsDir)#\(cltPluginServer)",
    ]))
}

let package = Package(
    name: "PureRemoteMic",
    platforms: [
        .macOS(.v14),
    ],
    products: [
        .executable(name: "PureRemoteMic", targets: ["PureRemoteMic"]),
    ],
    targets: [
        .target(
            name: "AudioGuard",
            path: "Sources/AudioGuard",
            publicHeadersPath: "include",
            linkerSettings: [
                .linkedFramework("AVFoundation"),
                .linkedFramework("IOKit"),
                .linkedFramework("CoreFoundation"),
            ]
        ),
        .target(
            name: "PureRemoteMicCore",
            dependencies: ["AudioGuard"],
            path: "Sources/PureRemoteMicCore",
            linkerSettings: [
                .linkedFramework("AppKit"),
                .linkedFramework("SwiftUI"),
                .linkedFramework("CoreBluetooth"),
                .linkedFramework("CoreAudio"),
                .linkedFramework("AudioToolbox"),
                .linkedFramework("AVFoundation"),
                .linkedFramework("IOKit"),
                .linkedFramework("ApplicationServices"),
                .linkedFramework("ServiceManagement"),
                .linkedFramework("Carbon"),
            ]
        ),
        .executableTarget(
            name: "PureRemoteMic",
            dependencies: ["PureRemoteMicCore"],
            path: "Sources/PureRemoteMic"
        ),
        .testTarget(
            name: "PureRemoteMicTests",
            dependencies: ["PureRemoteMicCore"],
            path: "Tests/PureRemoteMicTests",
            swiftSettings: testSwiftSettings
        ),
    ],
    swiftLanguageVersions: [.v5]
)
