import Foundation

/// A known place where developer tools keep rebuildable caches and downloads.
public struct DeveloperJunk: Sendable, Identifiable, Equatable {
    public let id: String
    public let title: String
    /// Where it lives, relative to the home folder. Some tools have moved between versions.
    public let paths: [String]

    public static let all: [DeveloperJunk] = [
        .init(id: "xcode-derived-data", title: "Xcode build data", paths: ["Library/Developer/Xcode/DerivedData"]),
        .init(id: "xcode-archives", title: "Xcode archives", paths: ["Library/Developer/Xcode/Archives"]),
        .init(id: "xcode-device-support", title: "Device support files",
              paths: ["Library/Developer/Xcode/iOS DeviceSupport", "Library/Developer/Xcode/watchOS DeviceSupport",
                      "Library/Developer/Xcode/macOS DeviceSupport"]),
        .init(id: "simulators", title: "Simulators", paths: ["Library/Developer/CoreSimulator"]),
        .init(id: "npm", title: "npm cache", paths: [".npm"]),
        .init(id: "pnpm", title: "pnpm store", paths: ["Library/pnpm/store", ".local/share/pnpm", ".cache/pnpm"]),
        .init(id: "yarn", title: "Yarn cache", paths: ["Library/Caches/Yarn", ".yarn/berry/cache"]),
        .init(id: "pip", title: "pip cache", paths: ["Library/Caches/pip", ".cache/pip"]),
        .init(id: "uv", title: "uv cache", paths: [".cache/uv"]),
        .init(id: "gradle", title: "Gradle caches", paths: [".gradle"]),
        .init(id: "android-avd", title: "Android emulators", paths: [".android/avd"]),
        .init(id: "ollama", title: "Ollama models", paths: [".ollama/models"]),
        .init(id: "huggingface", title: "Hugging Face models", paths: [".cache/huggingface"]),
        .init(id: "docker", title: "Docker data", paths: ["Library/Containers/com.docker.docker"]),
    ]

    /// Sizes each location from a finished scan of the home folder, so it reads nothing from disk.
    /// Only the locations that exist, largest first.
    public static func measure(in home: ScanNode) -> [(item: DeveloperJunk, bytes: Int64)] {
        all.compactMap { item -> (item: DeveloperJunk, bytes: Int64)? in
            let bytes = item.paths.compactMap { home.descendant(at: $0)?.allocatedBytes }.reduce(0, +)
            return bytes > 0 ? (item, bytes) : nil
        }
        .sorted { $0.bytes > $1.bytes }
    }
}
