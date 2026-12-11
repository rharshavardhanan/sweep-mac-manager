import CYara
import Foundation

/// YARA rules compiled by the vendored libyara, ready to scan files and bytes. Sweep compiles Apple's own XProtect
/// rules plus its EICAR test rule, and optionally a folder of the user's rules.
///
/// Compiled rules are read-only and libyara lets many scans share them at once, so one value serves every scan.
public final class YaraRules: @unchecked Sendable {
    /// A rule file's name (shown to the user and used as its YARA namespace) and its text.
    public struct Source: Sendable {
        public let name: String
        public let text: String
        public init(name: String, text: String) { self.name = name; self.text = text }
    }

    /// A rule file libyara refused, with its first error. The other files still compile.
    public struct CompileError: Sendable, Equatable {
        public let file: String
        public let message: String
    }

    public struct Match: Sendable, Equatable, Hashable {
        /// The rule file's name, such as "XProtect.yara".
        public let namespace: String
        public let rule: String
    }

    public enum ScanError: Error, Sendable, Equatable {
        case couldNotOpen
        case timedOut
        case failed(Int32)
    }

    public let ruleCount: Int
    public let errors: [CompileError]
    private let rules: UnsafeMutablePointer<YR_RULES>

    /// libyara keeps process-wide state; it's set up once and never torn down.
    private static let ready: Bool = yr_initialize() == 0

    /// Compiles each source in its own namespace. A source that doesn't compile is left out and reported in `errors`.
    /// Nil only when libyara itself can't start, or nothing compiled at all.
    public static func compile(_ sources: [Source]) -> YaraRules? {
        guard ready else { return nil }
        var errors: [CompileError] = []
        // libyara can't continue after an error, so each file is first tried in a compiler of its own.
        let good = sources.filter { source in
            let problems = compileErrors(of: [source])
            if let first = problems.first { errors.append(CompileError(file: source.name, message: first)) }
            return problems.isEmpty
        }
        guard !good.isEmpty, let rules = build(good) else { return nil }
        var stats = YR_RULES_STATS()
        _ = yr_rules_get_stats(rules, &stats)
        return YaraRules(rules: rules, ruleCount: Int(stats.num_rules), errors: errors)
    }

    private init(rules: UnsafeMutablePointer<YR_RULES>, ruleCount: Int, errors: [CompileError]) {
        self.rules = rules
        self.ruleCount = ruleCount
        self.errors = errors
    }

    deinit { yr_rules_destroy(rules) }

    /// Sweep's EICAR-only test rule, bundled with SweepCore.
    public static var testRule: Source? {
        guard let url = Bundle.module.url(forResource: "sweep-test", withExtension: "yar"),
              let text = try? String(contentsOf: url, encoding: .utf8) else { return nil }
        return Source(name: "Sweep test rule", text: text)
    }

    /// Apple's XProtect rule files, from the copy macOS keeps updated, falling back to the one in the system image.
    public static func xprotectSources() -> [Source] {
        let folders = ["/var/protected/xprotect/XProtect.bundle/Contents/Resources",
                       "/Library/Apple/System/Library/CoreServices/XProtect.bundle/Contents/Resources"]
        for folder in folders {
            let found = ["XProtect.yara", "XPScripts.yr"].compactMap { name -> Source? in
                guard let text = try? String(contentsOfFile: folder + "/" + name, encoding: .utf8) else { return nil }
                return Source(name: name, text: text)
            }
            if !found.isEmpty { return found }
        }
        return []
    }

    // MARK: Scanning

    /// The rules that match these bytes.
    public func scan(_ bytes: Data) -> Result<[Match], ScanError> {
        let collector = Collector()
        let code = bytes.withUnsafeBytes { buffer -> Int32 in
            guard let base = buffer.bindMemory(to: UInt8.self).baseAddress else { return 0 }   // empty: nothing to match
            return yr_rules_scan_mem(rules, base, buffer.count, Int32(SCAN_FLAGS_FAST_MODE), onScanMessage,
                                     Unmanaged.passUnretained(collector).toOpaque(), Self.timeoutSeconds)
        }
        return result(code, collector)
    }

    /// The rules that match the file at `path`. The caller passes regular files only; libyara opens the path as given.
    public func scan(file path: String) -> Result<[Match], ScanError> {
        let collector = Collector()
        let code = yr_rules_scan_file(rules, path, Int32(SCAN_FLAGS_FAST_MODE), onScanMessage,
                                      Unmanaged.passUnretained(collector).toOpaque(), Self.timeoutSeconds)
        return result(code, collector)
    }

    private static let timeoutSeconds: Int32 = 30

    private func result(_ code: Int32, _ collector: Collector) -> Result<[Match], ScanError> {
        switch code {
        case 0: .success(collector.matches)
        case Int32(ERROR_COULD_NOT_OPEN_FILE), Int32(ERROR_COULD_NOT_MAP_FILE): .failure(.couldNotOpen)
        case Int32(ERROR_SCAN_TIMEOUT): .failure(.timedOut)
        default: .failure(.failed(code))
        }
    }

    // MARK: Compiling

    private static func compileErrors(of sources: [Source]) -> [String] {
        var compiler: UnsafeMutablePointer<YR_COMPILER>?
        guard yr_compiler_create(&compiler) == 0, let compiler else { return ["libyara couldn't start a compiler"] }
        defer { yr_compiler_destroy(compiler) }
        let messages = Messages()
        yr_compiler_set_callback(compiler, onCompilerMessage, Unmanaged.passUnretained(messages).toOpaque())
        for source in sources where yr_compiler_add_string(compiler, source.text, source.name) != 0 {
            return messages.errors.isEmpty ? ["couldn't compile"] : messages.errors
        }
        return []
    }

    private static func build(_ sources: [Source]) -> UnsafeMutablePointer<YR_RULES>? {
        var compiler: UnsafeMutablePointer<YR_COMPILER>?
        guard yr_compiler_create(&compiler) == 0, let compiler else { return nil }
        defer { yr_compiler_destroy(compiler) }
        for source in sources where yr_compiler_add_string(compiler, source.text, source.name) != 0 { return nil }
        var rules: UnsafeMutablePointer<YR_RULES>?
        guard yr_compiler_get_rules(compiler, &rules) == 0 else { return nil }
        return rules
    }
}

/// Collects one scan's matches; lives only for the duration of that scan call.
private final class Collector {
    var matches: [YaraRules.Match] = []
}

private final class Messages {
    var errors: [String] = []
}

private func onScanMessage(_ context: UnsafeMutablePointer<YR_SCAN_CONTEXT>?, _ message: Int32,
                           _ data: UnsafeMutableRawPointer?, _ userData: UnsafeMutableRawPointer?) -> Int32 {
    if message == CALLBACK_MSG_RULE_MATCHING, let data, let userData {
        let rule = data.assumingMemoryBound(to: YR_RULE.self).pointee
        let collector = Unmanaged<Collector>.fromOpaque(userData).takeUnretainedValue()
        collector.matches.append(YaraRules.Match(namespace: rule.ns.map { String(cString: $0.pointee.name) } ?? "",
                                                 rule: rule.identifier.map { String(cString: $0) } ?? ""))
    }
    return CALLBACK_CONTINUE
}

private func onCompilerMessage(_ level: Int32, _ file: UnsafePointer<CChar>?, _ line: Int32,
                               _ rule: UnsafePointer<YR_RULE>?, _ message: UnsafePointer<CChar>?,
                               _ userData: UnsafeMutableRawPointer?) {
    guard level == YARA_ERROR_LEVEL_ERROR, let message, let userData else { return }
    Unmanaged<Messages>.fromOpaque(userData).takeUnretainedValue().errors.append("line \(line): \(String(cString: message))")
}
