import AppKit
import Photos
import SweepCore
import Vision

/// Look-alike photos in the Photos library, found on this Mac. Read only: it asks for access when the user
/// clicks Scan, looks at small thumbnails already on this Mac (never downloads from iCloud), and changes nothing.
/// Deleting is left to Photos itself, where Recently Deleted keeps photos for 30 days.
@MainActor @Observable
final class PhotosLibrary {
    enum State: Equatable {
        case notAsked, denied
        case scanning(done: Int, total: Int)
        case done
    }

    struct Photo: Identifiable, Sendable {
        let id: String   // PHAsset.localIdentifier
        let created: Date?
        let pixels: Int
    }

    struct Group: Identifiable {
        let id: String
        let photos: [Photo]
        let keeperID: String
    }

    private(set) var state: State = .notAsked
    private(set) var groups: [Group] = []
    /// Photos with no thumbnail on this Mac (kept only in iCloud), which were not compared.
    private(set) var notOnThisMac = 0

    func scan() async {
        if case .scanning = state { return }
        let status = await PHPhotoLibrary.requestAuthorization(for: .readWrite)
        guard status == .authorized || status == .limited else { state = .denied; return }
        let fetch = PHAsset.fetchAssets(with: .image, options: nil)
        var assets: [PHAsset] = []
        fetch.enumerateObjects { asset, _, _ in assets.append(asset) }
        state = .scanning(done: 0, total: assets.count)
        notOnThisMac = 0

        struct Seen { let photo: Photo; let print: FeaturePrintObservation; let sharpness: Double }
        var byDay: [Date: [Seen]] = [:]
        for (index, asset) in assets.enumerated() {
            if Task.isCancelled { state = .notAsked; return }
            if let image = await Self.thumbnail(for: asset, side: SimilarImages.side),
               let (print, sharpness) = await Self.analyse(image) {
                let photo = Photo(id: asset.localIdentifier, created: asset.creationDate,
                                  pixels: asset.pixelWidth * asset.pixelHeight)
                // Bursts and re-edits are taken together: compare only within one capture day.
                let day = Calendar.current.startOfDay(for: asset.creationDate ?? .distantPast)
                byDay[day, default: []].append(Seen(photo: photo, print: print, sharpness: sharpness))
            } else {
                notOnThisMac += 1
            }
            state = .scanning(done: index + 1, total: assets.count)
        }
        var found: [Group] = []
        for day in byDay.keys.sorted(by: >) {
            let close: (Seen, Seen) -> Bool = { ((try? $0.print.distance(to: $1.print)) ?? .infinity) < SimilarImages.threshold }
            for members in SimilarImages.cluster(byDay[day] ?? [], close: close) {
                let best = SimilarImages.keeper(of: members.map {
                    ImagePrint(id: $0.photo.id, pixels: $0.photo.pixels, sharpness: $0.sharpness, bytes: 0)
                })
                found.append(Group(id: members[0].photo.id, photos: members.map(\.photo), keeperID: best.id))
            }
        }
        groups = found
        state = .done
    }

    /// A small picture of the photo that is already on this Mac; nil if only iCloud has it.
    static func thumbnail(for asset: PHAsset, side: Int) async -> CGImage? {
        let options = PHImageRequestOptions()
        options.isNetworkAccessAllowed = false
        options.deliveryMode = .highQualityFormat
        options.resizeMode = .fast
        options.isSynchronous = false
        return await withCheckedContinuation { continuation in
            PHImageManager.default().requestImage(for: asset, targetSize: CGSize(width: side, height: side),
                                                  contentMode: .aspectFit, options: options) { image, _ in
                continuation.resume(returning: image?.cgImage(forProposedRect: nil, context: nil, hints: nil))
            }
        }
    }

    /// The thumbnail for a photo by its identifier, for the list.
    static func thumbnail(id: String, side: Int) async -> CGImage? {
        guard let asset = PHAsset.fetchAssets(withLocalIdentifiers: [id], options: nil).firstObject else { return nil }
        return await thumbnail(for: asset, side: side)
    }

    @concurrent private static func analyse(_ image: CGImage) async -> (FeaturePrintObservation, Double)? {
        guard let print = try? await SimilarImages.fingerprint(image) else { return nil }
        return (print, SimilarImages.sharpness(of: image))
    }
}
