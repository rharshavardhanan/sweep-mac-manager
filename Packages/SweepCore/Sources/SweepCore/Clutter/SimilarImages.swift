import CoreGraphics
import Darwin
import Foundation
import ImageIO
import Vision

/// What auto-select needs to know about one picture to suggest the best copy.
public struct ImagePrint: Sendable, Identifiable {
    public let id: String
    public let pixels: Int
    /// Variance of the Laplacian at a fixed size: higher is crisper.
    public let sharpness: Double
    public let bytes: Int64

    public init(id: String, pixels: Int, sharpness: Double, bytes: Int64) {
        self.id = id; self.pixels = pixels; self.sharpness = sharpness; self.bytes = bytes
    }
}

/// One picture in a group of look-alikes.
public struct SimilarFile: Sendable, Identifiable {
    public let candidate: CleanupCandidate
    public let pixels: Int
    public let sharpness: Double
    public let bytes: Int64
    public var id: UUID { candidate.id }
    public var path: String { candidate.snapshot.path }
    public var name: String { (path as NSString).lastPathComponent }
}

public struct SimilarGroup: Sendable, Identifiable {
    public let id: String
    public let files: [SimilarFile]
    /// The copy Sweep suggests keeping: most pixels, then sharpest, then largest file.
    public let keeperID: UUID
}

/// Finds pictures that look almost the same, on this Mac only (Vision's image feature prints).
/// Read-only: it reads pictures to look at them and never changes one.
public enum SimilarImages {
    /// Calibrated 2026-12-10: the fixture's near-copies measure 0.003–0.034; among 20 real pictures,
    /// one near-copy pair measured 0.029 and the closest different pictures 0.111. Missing a near-copy
    /// costs nothing; grouping two different photos would steer someone to remove one, so this stays tight.
    public static let threshold = 0.06
    static let extensions: Set<String> = ["jpg", "jpeg", "png", "heic", "tif", "tiff"]
    public static let side = 512

    public static func fingerprint(_ image: CGImage) async throws -> FeaturePrintObservation {
        try await GenerateImageFeaturePrintRequest().perform(on: image)
    }

    /// Variance of the 4-neighbour Laplacian on a 256-pixel-wide grey copy, so sizes compare fairly.
    public static func sharpness(of image: CGImage) -> Double {
        let width = 256, height = max(1, Int(Double(image.height) * 256 / Double(max(1, image.width))))
        var grey = [UInt8](repeating: 0, count: width * height)
        let drawn = grey.withUnsafeMutableBytes { buffer -> Bool in
            guard let context = CGContext(data: buffer.baseAddress, width: width, height: height, bitsPerComponent: 8,
                                          bytesPerRow: width, space: CGColorSpaceCreateDeviceGray(),
                                          bitmapInfo: CGImageAlphaInfo.none.rawValue) else { return false }
            context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
            return true
        }
        guard drawn, width > 2, height > 2 else { return 0 }
        var sum = 0.0, squares = 0.0, count = 0.0
        for y in 1..<(height - 1) {
            for x in 1..<(width - 1) {
                let i = y * width + x
                let value = 4 * Double(grey[i]) - Double(grey[i - 1]) - Double(grey[i + 1])
                    - Double(grey[i - width]) - Double(grey[i + width])
                sum += value; squares += value * value; count += 1
            }
        }
        let mean = sum / count
        return squares / count - mean * mean
    }

    /// Single-link groups: anything close to any member joins. Items close to nothing are left out.
    public static func cluster<T>(_ items: [T], close: (T, T) -> Bool) -> [[T]] {
        var parent = Array(items.indices)
        func root(_ i: Int) -> Int { parent[i] == i ? i : root(parent[i]) }
        for i in items.indices {
            for j in items.indices where j > i && close(items[i], items[j]) { parent[root(j)] = root(i) }
        }
        return Dictionary(grouping: items.indices, by: root).values
            .filter { $0.count > 1 }.sorted { $0[0] < $1[0] }
            .map { $0.sorted().map { items[$0] } }
    }

    public static func keeper(of group: [ImagePrint]) -> ImagePrint {
        group.max { ($0.pixels, $0.sharpness, $0.bytes) < ($1.pixels, $1.sharpness, $1.bytes) }!
    }

    /// Look-alike pictures in these folders (walked the same safe way as duplicates).
    public static func groups(in folders: [String], home: String, pathGuard: PathGuard) async -> [SimilarGroup] {
        struct Seen { let path: String; let print: FeaturePrintObservation; let info: ImagePrint; let aspect: Int }
        var paths: [String] = []
        for folder in folders {
            FileWalk.regularFiles(under: folder, home: home, pathGuard: pathGuard, minimumBytes: 1024) { path, _ in
                if extensions.contains((path as NSString).pathExtension.lowercased()) { paths.append(path) }
            }
        }
        var seen: [Seen] = []
        for path in Set(paths).sorted() {
            if Task.isCancelled { return [] }
            guard let source = CGImageSourceCreateWithURL(URL(fileURLWithPath: path) as CFURL, nil),
                  let thumb = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                      kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceThumbnailMaxPixelSize: side,
                      kCGImageSourceCreateThumbnailWithTransform: true] as CFDictionary),
                  let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
                  let width = properties[kCGImagePropertyPixelWidth] as? Int,
                  let height = properties[kCGImagePropertyPixelHeight] as? Int,
                  let print = try? await fingerprint(thumb) else { continue }
            var info = stat()
            guard lstat(path, &info) == 0 else { continue }
            seen.append(Seen(path: path, print: print,
                             info: ImagePrint(id: path, pixels: width * height, sharpness: sharpness(of: thumb),
                                              bytes: Int64(info.st_blocks) * 512),
                             // Look-alikes share a shape: compare only within the same rounded aspect ratio.
                             aspect: Int((Double(thumb.width) / Double(max(1, thumb.height)) * 10).rounded())))
        }
        var groups: [SimilarGroup] = []
        for bucket in Dictionary(grouping: seen, by: \.aspect).values {
            for members in cluster(bucket, close: { ((try? $0.print.distance(to: $1.print)) ?? .infinity) < threshold }) {
                let files = members.compactMap { member -> SimilarFile? in
                    guard let candidate = try? CleanupCandidate.make(path: member.path, ruleID: "similar-image", guard: pathGuard)
                    else { return nil }
                    return SimilarFile(candidate: candidate, pixels: member.info.pixels, sharpness: member.info.sharpness,
                                       bytes: member.info.bytes)
                }
                guard files.count > 1 else { continue }
                let best = keeper(of: files.map { ImagePrint(id: $0.path, pixels: $0.pixels, sharpness: $0.sharpness, bytes: $0.bytes) })
                groups.append(SimilarGroup(id: files[0].path, files: files, keeperID: files.first { $0.path == best.id }!.id))
            }
        }
        return groups.sorted { $0.id < $1.id }
    }
}
