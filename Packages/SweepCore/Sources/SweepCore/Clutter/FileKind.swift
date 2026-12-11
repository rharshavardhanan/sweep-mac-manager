import Foundation

/// What a file is, from its name alone (the file is never opened).
public enum FileKind: String, Sendable, CaseIterable {
    case video, image, document, archive, diskImage, other

    public static func of(_ name: String) -> FileKind {
        switch (name as NSString).pathExtension.lowercased() {
        case "mov", "mp4", "m4v", "mkv", "avi", "webm", "mpg", "mpeg": .video
        case "heic", "heif", "jpg", "jpeg", "png", "gif", "tif", "tiff", "webp", "raw", "dng", "cr2", "nef", "arw": .image
        case "pdf", "doc", "docx", "pages", "key", "numbers", "xls", "xlsx", "ppt", "pptx", "txt", "md", "rtf", "csv", "epub": .document
        case "zip", "tar", "gz", "tgz", "7z", "rar", "xz", "bz2": .archive
        case "dmg", "iso", "sparseimage", "sparsebundle", "img": .diskImage
        default: .other
        }
    }
}

extension CleanupItem {
    /// An item a search found: listed for the person to decide, never ticked.
    static func listed(_ candidate: CleanupCandidate, rule: CleanupRule, bytes: Int64) -> CleanupItem {
        CleanupItem(candidate: candidate, rule: rule, bytes: bytes, safety: .review, owner: nil,
                    ownerIsRunning: false, protectedInside: nil)
    }

    /// The same, for the app's Duplicates list (its items come from `DuplicateFinder`'s files).
    public static func listedDuplicate(_ candidate: CleanupCandidate, rule: CleanupRule, bytes: Int64) -> CleanupItem {
        listed(candidate, rule: rule, bytes: bytes)
    }
}
