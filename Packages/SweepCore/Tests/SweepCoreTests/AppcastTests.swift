import Foundation
import Testing
@testable import SweepCore

struct AppcastTests {
    @Test func parsesSparkleAppcast() throws {
        let feed = """
        <?xml version="1.0" encoding="utf-8"?>
        <rss version="2.0" xmlns:sparkle="http://www.andymatuschak.org/xml-namespaces/sparkle">
          <channel>
            <title>Fake</title>
            <item>
              <title>1.2</title>
              <enclosure url="https://example.com/Fake-1.2.zip" sparkle:version="12" sparkle:shortVersionString="1.2" length="1" type="application/octet-stream"/>
            </item>
            <item>
              <title>1.10</title>
              <enclosure url="https://example.com/Fake-1.10.zip" sparkle:version="110" sparkle:shortVersionString="1.10" length="1" type="application/octet-stream"/>
            </item>
          </channel>
        </rss>
        """
        let latest = try #require(Appcast.latest(in: Data(feed.utf8)))
        #expect(latest.version == "1.10")
        #expect(latest.build == "110")
    }

    /// Newer feeds put the versions in elements; some leave out the short version, so the build stands in for it.
    @Test func parsesShortVersionAttributeAndElement() throws {
        let feed = """
        <rss xmlns:sparkle="http://www.andymatuschak.org/xml-namespaces/sparkle"><channel>
          <item><sparkle:version>200</sparkle:version><sparkle:shortVersionString>2.0</sparkle:shortVersionString>
            <enclosure url="https://example.com/a.zip"/></item>
          <item><enclosure url="https://example.com/b.zip" sparkle:version="150"/></item>
        </channel></rss>
        """
        let latest = try #require(Appcast.latest(in: Data(feed.utf8)))
        #expect(latest.version == "2.0")
        #expect(latest.build == "200")

        let buildOnly = #"<rss xmlns:sparkle="http://www.andymatuschak.org/xml-namespaces/sparkle"><channel><item><enclosure sparkle:version="3.1"/></item></channel></rss>"#
        let only = try #require(Appcast.latest(in: Data(buildOnly.utf8)))
        #expect(only.version == "3.1")
        #expect(only.build == "3.1")
    }

    /// A beta channel item is not an update for someone on the default channel.
    @Test func skipsBetaChannel() throws {
        let feed = """
        <rss xmlns:sparkle="http://www.andymatuschak.org/xml-namespaces/sparkle"><channel>
          <item><sparkle:channel>beta</sparkle:channel><enclosure sparkle:version="300" sparkle:shortVersionString="3.0b1"/></item>
          <item><enclosure sparkle:version="200" sparkle:shortVersionString="2.0"/></item>
        </channel></rss>
        """
        #expect(try #require(Appcast.latest(in: Data(feed.utf8))).version == "2.0")
    }

    @Test func notAFeedIsNil() {
        #expect(Appcast.latest(in: Data("<html><body>nope</body></html>".utf8)) == nil)
        #expect(Appcast.latest(in: Data("not xml".utf8)) == nil)
    }

    @Test func versionCompare() {
        #expect(Version.isNewer("1.10", than: "1.9"))
        #expect(!Version.isNewer("1.9", than: "1.10"))
        #expect(!Version.isNewer("2.0", than: "2"))
        #expect(!Version.isNewer("2", than: "2.0"))
        #expect(Version.isNewer("1.2.4", than: "1.2.3b"))
        #expect(!Version.isNewer("1.2.3b", than: "1.2.3"))
        #expect(Version.isNewer("10", than: "9"))
        #expect(!Version.isNewer("", than: "1"))
    }
}
