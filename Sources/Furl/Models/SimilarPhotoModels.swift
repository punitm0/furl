import Foundation

/// One image Similar photos looked at. `id` is the path.
struct SimilarPhoto: Identifiable, Hashable, Sendable {
    var id: String { path }
    let path: String
    let sizeBytes: Int64
    let modified: Date?
    /// EXIF DateTimeOriginal (or the TIFF date) when the file has one.
    let captureDate: Date?
    let pixelWidth: Int
    let pixelHeight: Int
    /// Variance of the Laplacian on a small greyscale copy: higher is sharper.
    let sharpness: Double

    var name: String { (path as NSString).lastPathComponent }
    var pixels: Int { pixelWidth * pixelHeight }
    var dimensions: String { "\(pixelWidth)×\(pixelHeight)" }
    /// The best date we have for "newest": when it was taken, else when it was last changed.
    var bestDate: Date? { captureDate ?? modified }
}

/// How a photo relates to its group's keeper.
enum SimilarMatch: Sendable, Hashable {
    /// The photo Furl suggests keeping. Never ticked.
    case keeper
    /// Very close to the keeper (strict threshold): ticked after a scan.
    case close
    /// A looser match: shown with a Review chip, never ticked by Furl.
    case review
}

struct SimilarPhotoGroup: Identifiable, Sendable {
    enum Kind: Sendable { case burst, edits, similar }

    let id: String
    let kind: Kind
    /// Keeper first, then the rest by name.
    var photos: [SimilarPhoto]
    var matches: [String: SimilarMatch]

    var keeper: SimilarPhoto? { photos.first { matches[$0.path] == .keeper } }
    func match(_ photo: SimilarPhoto) -> SimilarMatch { matches[photo.path] ?? .review }
    var closePaths: [String] { photos.filter { matches[$0.path] == .close }.map(\.path) }
    /// Everything but the keeper.
    var reclaimableBytes: Int64 { photos.filter { matches[$0.path] != .keeper }.reduce(0) { $0 + $1.sizeBytes } }

    /// "IMG_2201 – IMG_2207" for a burst, else the keeper's name.
    var title: String {
        if kind == .burst {
            let stems = photos.map { ($0.name as NSString).deletingPathExtension }.sorted {
                $0.localizedStandardCompare($1) == .orderedAscending
            }
            if let first = stems.first, let last = stems.last, first != last { return "\(first) – \(last)" }
        }
        return keeper?.name ?? photos.first?.name ?? ""
    }

    var subtitle: String {
        let count = "\(photos.count) photos"
        switch kind {
        case .burst:
            if let date = photos.compactMap(\.captureDate).min() {
                return "Burst · \(count) · \(date.formatted(date: .abbreviated, time: .omitted))"
            }
            return "Burst · \(count)"
        case .edits: return "Edits and re-saves · \(count)"
        case .similar: return "Similar shots · \(count)"
        }
    }
}

/// Everything one Similar photos scan found.
struct SimilarPhotosResult: Sendable {
    var groups: [SimilarPhotoGroup] = []
    /// Screenshots older than `SimilarPhotoScanner.screenshotAge`, oldest first.
    var screenshots: [SimilarPhoto] = []
    /// Photos libraries found in the scanned folders. Never opened; shown as out of scope.
    var photoLibraries: [String] = []
    var imagesChecked = 0
}
