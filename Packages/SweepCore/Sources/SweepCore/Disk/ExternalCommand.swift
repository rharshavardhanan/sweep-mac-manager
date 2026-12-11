import Foundation

/// Runs a macOS tool by its absolute path with a fixed list of arguments,
/// never through a shell, and returns what it printed.
enum ExternalCommand {
    struct Failed: Error, Equatable {
        let executable: String
        let status: Int32
    }

    /// The tool's output. Throws if it exits with anything but success.
    /// `environment` adds variables to Sweep's own (Homebrew reads its switches from there).
    static func run(_ executable: String, _ arguments: [String], environment: [String: String] = [:]) throws -> Data {
        let (data, status) = try launch(executable, arguments, environment: environment)
        guard status == 0 else { throw Failed(executable: executable, status: status) }
        return data
    }

    /// The tool's output whatever its exit status, because some tools say "off" by
    /// exiting non-zero (`spctl --status`). Nil only if the tool couldn't start.
    static func output(_ executable: String, _ arguments: [String]) -> String? {
        (try? launch(executable, arguments)).map { String(decoding: $0.data, as: UTF8.self) }
    }

    private static func launch(_ executable: String, _ arguments: [String],
                               environment: [String: String] = [:]) throws -> (data: Data, status: Int32) {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: executable)
        process.arguments = arguments
        if !environment.isEmpty {
            process.environment = ProcessInfo.processInfo.environment.merging(environment) { $1 }
        }
        let output = Pipe()
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice
        // Nothing to type: a tool that asks a question (a disk image's licence) gets end-of-input, not a wait forever.
        process.standardInput = FileHandle.nullDevice
        try process.run()
        // Read everything before waiting: a tool that fills the pipe would otherwise stall forever.
        let data = output.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        return (data, process.terminationStatus)
    }
}
