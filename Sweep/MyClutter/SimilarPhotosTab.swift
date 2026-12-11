import ImageIO
import SwiftUI
import SweepCore

/// Pictures that look almost the same, one section per group, with the one Sweep suggests keeping marked.
/// Folder pictures can be ticked and reviewed like any other file; the Photos library is only looked at.
struct SimilarPhotosTab: View {
    @Bindable var model: MyClutterModel
    @Binding var focus: UUID?

    var body: some View {
        Group {
            if let groups = model.similar, !model.busy.contains(.similar) {
                if groups.isEmpty && model.photos.groups.isEmpty {
                    ClutterEmpty(title: "No look-alike pictures", symbol: "checkmark.circle", message: emptyMessage)
                } else {
                    let items = groups.flatMap { $0.files.compactMap { model.similarItems[$0.id] } }
                    List(selection: $focus) {
                        ForEach(groups) { group in
                            Section {
                                ForEach(group.files) { file in
                                    if let item = model.similarItems[file.id] {
                                        ClutterRow(item: item, detail: detail(file),
                                                   chip: file.id == group.keeperID ? "Suggested" : nil,
                                                   thumbnail: true, model: model)
                                            .tag(item.id)
                                    }
                                }
                            } header: {
                                Text("\(group.files.count) look-alikes · Sweep suggests keeping \(group.files.first { $0.id == group.keeperID }?.name ?? "one")")
                                    .lineLimit(1).truncationMode(.middle)
                            }
                        }
                        PhotosLibrarySections(photos: model.photos)
                    }
                    .quickLookOnSpace(focus, in: items, model: model)
                }
            } else {
                ProgressView("Comparing pictures…").frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .safeAreaBar(edge: .top, spacing: 0) { controls }
    }

    private var controls: some View {
        HStack(spacing: 14) {
            FoldersMenu(model: model)
            Button("Select All But Suggested") { model.selectAllButSuggested() }
                .disabled(model.similar?.isEmpty ?? true)
                .help("Tick every picture except the one Sweep suggests keeping in each group")
            Spacer()
            PhotosLibraryButton(photos: model.photos)
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 8)
    }

    private func detail(_ file: SimilarFile) -> String {
        let megapixels = (Double(file.pixels) / 1_000_000).formatted(.number.precision(.fractionLength(0...1)))
        return "\(megapixels) MP · " + ClutterPaths.folder(of: file.path, home: model.cleanup.home)
    }

    private var emptyMessage: String {
        "Sweep found no pictures that look almost the same in the folders it looked in. Scan Photos Library to look there too."
    }
}

/// Scan Photos Library, its progress, or why it can't.
private struct PhotosLibraryButton: View {
    let photos: PhotosLibrary

    var body: some View {
        switch photos.state {
        case .notAsked:
            Button("Scan Photos Library…") { Task { await photos.scan() } }
                .help("Sweep asks for access, then compares the photos' small previews on this Mac. It changes nothing.")
        case .scanning(let done, let total):
            HStack(spacing: 8) {
                ProgressView().controlSize(.small)
                Text("Photos: \(done.formatted()) of \(total.formatted())").monospacedDigit().foregroundStyle(.readableSecondary)
            }
        case .denied:
            Button("Allow Photos Access…") {
                NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Photos")!)
            }
            .help("Photos access is off for Sweep. Turn it on in System Settings, then scan again.")
        case .done:
            EmptyView()
        }
    }
}

/// The library's groups, below the folders'. No tick boxes: photos are deleted in Photos, not by Sweep.
private struct PhotosLibrarySections: View {
    let photos: PhotosLibrary

    var body: some View {
        if photos.state == .done {
            Section {
                if photos.groups.isEmpty {
                    Text("No look-alike photos in your library.").foregroundStyle(.readableSecondary)
                }
                if photos.notOnThisMac > 0 {
                    Text("\(photos.notOnThisMac.formatted()) photos are in iCloud, not on this Mac, so Sweep didn't compare them.")
                        .foregroundStyle(.readableSecondary)
                }
            } header: {
                Text("Photos library · delete the ones you don't want in Photos, which keeps them in Recently Deleted for 30 days")
            }
            ForEach(photos.groups) { group in
                Section {
                    ForEach(group.photos) { photo in
                        HStack(spacing: 10) {
                            Thumbnail(side: 44) { await PhotosLibrary.thumbnail(id: photo.id, side: 88) }
                            VStack(alignment: .leading, spacing: 1) {
                                Text(photo.created?.formatted(date: .abbreviated, time: .standard) ?? "No date")
                                Text("\((Double(photo.pixels) / 1_000_000).formatted(.number.precision(.fractionLength(0...1)))) MP")
                                    .font(.callout).foregroundStyle(.readableSecondary)
                            }
                            Spacer()
                            if photo.id == group.keeperID { Chip(text: "Suggested") }
                        }
                        .padding(.vertical, 2)
                    }
                } header: {
                    Text("\(group.photos.count) look-alikes in Photos")
                }
            }
        }
    }
}

/// A small square preview, loaded off the main thread.
struct Thumbnail: View {
    let side: CGFloat
    let load: () async -> CGImage?
    @State private var image: CGImage?

    var body: some View {
        Group {
            if let image {
                Image(decorative: image, scale: 2).resizable().scaledToFill()
            } else {
                Rectangle().fill(.fill.tertiary)
            }
        }
        .frame(width: side, height: side)
        .clipShape(.rect(cornerRadius: 6))
        .accessibilityHidden(true)
        .task { image = await load() }
    }

    /// A preview of a picture file, read with ImageIO (no app opens it).
    @concurrent static func file(_ path: String, side: Int) async -> CGImage? {
        guard let source = CGImageSourceCreateWithURL(URL(fileURLWithPath: path) as CFURL, nil) else { return nil }
        return CGImageSourceCreateThumbnailAtIndex(source, 0, [
            kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceThumbnailMaxPixelSize: side,
            kCGImageSourceCreateThumbnailWithTransform: true] as CFDictionary)
    }
}
