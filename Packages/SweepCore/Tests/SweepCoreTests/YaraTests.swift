import Foundation
import Testing
@testable import SweepCore

/// The EICAR test string, assembled at run time so no source file in the repo is itself a "test virus".
let eicar = "X5O!P%@AP[4\\PZX54(P^)7CC)7}$" + "EICAR-STANDARD-ANTIVIRUS-TEST-FILE!$H+H*"

@Suite struct YaraTests {
    @Test func testRuleMatchesEICARAndNothingElse() throws {
        let rule = try #require(YaraRules.testRule)
        let rules = try #require(YaraRules.compile([rule]))
        #expect(rules.ruleCount == 1)
        #expect(try rules.scan(Data(eicar.utf8)).get() == [.init(namespace: "Sweep test rule", rule: "Sweep_EICAR_Test_File")])
        #expect(try rules.scan(Data("hello, world".utf8)).get().isEmpty)
        #expect(try rules.scan(Data()).get().isEmpty)
        // Not at the start of the file: EICAR's own definition says that's not the test file.
        #expect(try rules.scan(Data(("x" + eicar).utf8)).get().isEmpty)
    }

    @Test func scansAFileOnDisk() throws {
        let rule = try #require(YaraRules.testRule)
        let rules = try #require(YaraRules.compile([rule]))
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("sweep-yara-\(UUID().uuidString).txt")
        try Data(eicar.utf8).write(to: file)
        defer { try? Data().write(to: file) }   // leave it harmless; the system clears the temporary folder
        #expect(try rules.scan(file: file.path).get().map(\.rule) == ["Sweep_EICAR_Test_File"])
        #expect(rules.scan(file: file.path + ".missing") == .failure(.couldNotOpen))
    }

    @Test func aBrokenFileIsReportedAndTheRestStillCompile() throws {
        let broken = YaraRules.Source(name: "broken.yar", text: "rule nope { condition: no_such_thing }")
        let rule = try #require(YaraRules.testRule)
        let rules = try #require(YaraRules.compile([broken, rule]))
        #expect(rules.ruleCount == 1)
        #expect(rules.errors.map(\.file) == ["broken.yar"])
        #expect(rules.errors.first?.message.contains("no_such_thing") == true)
        #expect(YaraRules.compile([broken]) == nil)
    }

    /// Read-only: Apple's own rules on this Mac compile, hash module included.
    @Test func xprotectRulesCompile() throws {
        let sources = YaraRules.xprotectSources()
        #expect(sources.map(\.name).contains("XProtect.yara"))
        let rules = try #require(YaraRules.compile(sources))
        #expect(rules.errors.isEmpty, "\(rules.errors)")
        #expect(rules.ruleCount > 400)
        // Apple ships an EICAR rule of its own, so this proves libyara runs Apple's rules end to end.
        #expect(try rules.scan(Data(eicar.utf8)).get() == [.init(namespace: "XProtect.yara", rule: "EICAR")])
        #expect(try rules.scan(Data("hello, world".utf8)).get().isEmpty)
    }
}
