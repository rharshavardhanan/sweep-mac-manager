import Foundation

/// A fresh empty folder for one test, returned as its fully resolved real path
/// (`/var/folders/...` becomes `/private/var/folders/...`), so expected values
/// can be compared with what `CanonicalPath` produces. Tests never delete it;
/// macOS clears its temporary folder on its own.
func scratch() throws -> String {
    let url = FileManager.default.temporaryDirectory
        .appendingPathComponent("SweepCoreTests-\(UUID().uuidString)", isDirectory: true)
    try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    guard let real = realpath(url.path, nil) else { throw POSIXError(.ENOENT) }
    defer { free(real) }
    return String(cString: real)
}

/// Writes `text` to a new file at `path`, creating parent folders.
func makeFile(_ path: String, _ text: String = "x") throws {
    let url = URL(fileURLWithPath: path)
    try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
    try Data(text.utf8).write(to: url)
}

/// Sets a file's modification time to an exact second and nanosecond,
/// leaving its access time alone.
func setModificationTime(_ path: String, seconds: Int64, nanoseconds: Int64) {
    var times = [timespec(tv_sec: 0, tv_nsec: Int(UTIME_OMIT)), timespec(tv_sec: Int(seconds), tv_nsec: Int(nanoseconds))]
    utimensat(AT_FDCWD, path, &times, AT_SYMLINK_NOFOLLOW)
}

/// True if anything (even a broken link) exists at `path`.
func exists(_ path: String) -> Bool {
    var info = stat()
    return lstat(path, &info) == 0
}

/// What `du -skx` reports for `path`, in KiB: allocated space, hard links
/// counted once, links not followed, never leaving the volume.
func duKiB(_ path: String) throws -> Int64 {
    let du = Process()
    du.executableURL = URL(fileURLWithPath: "/usr/bin/du")
    du.arguments = ["-skx", path]
    let output = Pipe()
    du.standardOutput = output
    du.standardError = FileHandle.nullDevice
    try du.run()
    let text = String(decoding: output.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
    du.waitUntilExit()
    return Int64(text.split(separator: "\t").first ?? "") ?? -1
}

/// Creates a symbolic link at `path` that points to `target`.
func makeLink(_ path: String, to target: String) throws {
    try FileManager.default.createSymbolicLink(atPath: path, withDestinationPath: target)
}
