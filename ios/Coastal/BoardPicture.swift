import SwiftUI

/// A board's picture by name. A build can carry its own pictures in a folder beside the app, and those win over the
/// ones in the asset catalog. The widgets read the same folder in the app around them.
enum BoardPicture {
    private static let folder = "BoardPictures"
    /// Drawn no larger than this. A widget refuses a picture much bigger than itself.
    private static let widgetSize = CGSize(width: 768, height: 512)
    private nonisolated(unsafe) static let cache = NSCache<NSString, UIImage>()

    static func image(_ name: String) -> Image {
        carried(name, in: app).map(Image.init(uiImage:)) ?? Image(name)
    }

    static func carried(_ name: String, in bundle: URL) -> UIImage? {
        let file = bundle.appending(path: "\(folder)/\(name).png")
        if let known = cache.object(forKey: file.path as NSString) { return known }
        guard var image = UIImage(contentsOfFile: file.path) else { return nil }
        if inWidget { image = image.preparingThumbnail(of: widgetSize) ?? image }
        cache.setObject(image, forKey: file.path as NSString)
        return image
    }

    private static var inWidget: Bool { Bundle.main.bundleURL.pathExtension == "appex" }

    /// Coastal.app, also from Coastal.app/PlugIns/Widgets.appex.
    private static var app: URL {
        let own = Bundle.main.bundleURL
        return inWidget ? own.deletingLastPathComponent().deletingLastPathComponent() : own
    }
}
