import Foundation

/// Reads a Sparkle update feed (an RSS "appcast") and finds its newest release on the default channel.
/// Sparkle's `version` is the build number (`CFBundleVersion`); `shortVersionString` is the one people see.
/// Both may sit on the item's `<enclosure>` as attributes or in `<sparkle:…>` elements.
public enum Appcast {
    public static func latest(in data: Data) -> (version: String, build: String?)? {
        let reader = Reader()
        let parser = XMLParser(data: data)
        parser.shouldProcessNamespaces = false
        parser.delegate = reader
        guard parser.parse() else { return nil }
        let releases = reader.items.filter { $0.channel == nil }.compactMap { item -> (version: String, build: String?)? in
            guard let shown = item.short ?? item.build else { return nil }
            return (shown, item.build)
        }
        return releases.max { Version.isNewer($1.build ?? $1.version, than: $0.build ?? $0.version) }
    }

    private struct Item {
        var build: String?, short: String?, channel: String?
    }

    private final class Reader: NSObject, XMLParserDelegate {
        var items: [Item] = []
        private var current: Item?
        private var text = ""

        func parser(_ parser: XMLParser, didStartElement name: String, namespaceURI: String?,
                    qualifiedName: String?, attributes: [String: String] = [:]) {
            text = ""
            switch name {
            case "item": current = Item()
            case "enclosure":
                guard var item = current else { break }
                item.build = item.build ?? nonEmpty(attributes["sparkle:version"])
                item.short = item.short ?? nonEmpty(attributes["sparkle:shortVersionString"])
                current = item
            default: break
            }
        }

        func parser(_ parser: XMLParser, foundCharacters string: String) { text += string }

        func parser(_ parser: XMLParser, didEndElement name: String, namespaceURI: String?, qualifiedName: String?) {
            switch name {
            case "item": if let current { items.append(current) }; current = nil
            case "sparkle:version": current?.build = nonEmpty(text) ?? current?.build
            case "sparkle:shortVersionString": current?.short = nonEmpty(text) ?? current?.short
            case "sparkle:channel": current?.channel = nonEmpty(text)
            default: break
            }
        }

        private func nonEmpty(_ value: String?) -> String? {
            let trimmed = value?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            return trimmed.isEmpty ? nil : trimmed
        }
    }
}

/// Compares version strings the way people read them: number by number, so 1.10 is newer than 1.9 and 2.0 equals 2.
/// Each part counts only its leading digits ("3b" counts as 3).
public enum Version {
    public static func isNewer(_ a: String, than b: String) -> Bool {
        let left = parts(a), right = parts(b)
        for index in 0..<max(left.count, right.count) {
            let l = index < left.count ? left[index] : 0, r = index < right.count ? right[index] : 0
            if l != r { return l > r }
        }
        return false
    }

    private static func parts(_ version: String) -> [Int] {
        version.split(separator: ".").map { Int($0.prefix { $0.isNumber }) ?? 0 }
    }
}
