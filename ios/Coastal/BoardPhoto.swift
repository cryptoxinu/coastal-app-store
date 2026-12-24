import CoreImage
import OSLog
import UIKit
import Vision

/// The rider's own picture of their board, shown in place of the model's top view. It stays on this iPhone.
@MainActor
enum BoardPhoto {
    /// The longest side kept, enough for the Board tab at 3x.
    nonisolated static let maxSide: CGFloat = 1536

    nonisolated static func file(_ id: UUID) -> URL {
        URL.applicationSupportDirectory.appending(path: "Board-\(id).png")
    }

    static func image(_ id: UUID) -> UIImage? {
        UIImage(contentsOfFile: file(id).path(percentEncoded: false))
    }

    private nonisolated static let log = Logger(subsystem: "Coastal", category: "BoardPhoto")

    /// Saves a picked photo, cut out from its background when Vision finds the board. False when it can't be read.
    private(set) static var generation = 0
    static func cancelImports() { generation += 1 }

    /// Photos picked in a demo. The list outlives the app, so a demo that ends with Coastal closed leaves none behind.
    private static let temporaryKey = "temporaryBoardPhotos"

    static func removeTemporary(in defaults: UserDefaults = .standard) {
        guard let ids = defaults.stringArray(forKey: temporaryKey) else { return }
        let left = ids.filter { text in
            guard let id = UUID(uuidString: text) else { return false }
            remove(id)
            return FileManager.default.fileExists(atPath: file(id).path(percentEncoded: false))
        }
        if left.isEmpty { defaults.removeObject(forKey: temporaryKey) } else { defaults.set(left, forKey: temporaryKey) }
    }

    /// `temporary` is for the demo's photos, which go when it ends.
    static func set(_ data: Data, id: UUID, temporary: Bool = false, defaults: UserDefaults = .standard) async -> Bool {
        let started = generation
        guard let png = await Task.detached(priority: .userInitiated, operation: { Self.prepare(data) }).value,
              generation == started, UIImage(data: png) != nil else { return false }
        if temporary {
            defaults.set((defaults.stringArray(forKey: temporaryKey) ?? []) + [id.uuidString], forKey: temporaryKey)
        }
        do {
            try FileManager.default.createDirectory(at: .applicationSupportDirectory, withIntermediateDirectories: true)
            try png.write(to: file(id), options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
            var destination = file(id)
            var values = URLResourceValues()
            values.isExcludedFromBackup = true
            try destination.setResourceValues(values)
        } catch {
            remove(id)
            Self.log.error("Board photo not saved, code \((error as NSError).code).")
            return false
        }
        return true
    }

    static func remove(_ id: UUID) {
        do {
            try FileManager.default.removeItem(at: file(id))
        } catch CocoaError.fileNoSuchFile {
        } catch {
            Self.log.error("Board photo not removed, code \((error as NSError).code).")
        }
    }

    /// Upright, scaled down and, when Vision separates a subject, cut out. PNG keeps the transparency.
    nonisolated static func prepare(_ data: Data) -> Data? {
        guard let source = CIImage(data: data, options: [.applyOrientationProperty: true]) else { return nil }
        let scale = min(1, maxSide / max(source.extent.width, source.extent.height))
        let scaled = source.transformed(by: CGAffineTransform(scaleX: scale, y: scale))
        let picture = cutout(scaled) ?? scaled
        guard let space = CGColorSpace(name: CGColorSpace.sRGB) else { return nil }
        return CIContext().pngRepresentation(of: picture, format: .RGBA8, colorSpace: space)
    }

    /// The photo's subjects on a clear background, cropped to them. Nil when Vision finds none or isn't
    /// available, as on some simulators; the whole photo is used then.
    nonisolated static func cutout(_ image: CIImage) -> CIImage? {
        let request = VNGenerateForegroundInstanceMaskRequest()
        let handler = VNImageRequestHandler(ciImage: image)
        do {
            try handler.perform([request])
            guard let result = request.results?.first, !result.allInstances.isEmpty else { return nil }
            let buffer = try result.generateMaskedImage(ofInstances: result.allInstances, from: handler,
                                                        croppedToInstancesExtent: true)
            return CIImage(cvPixelBuffer: buffer)
        } catch {
            log.info("No cut-out for the board photo, code \((error as NSError).code).")
            return nil
        }
    }
}
