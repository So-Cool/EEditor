import CoreGraphics
import EEditorCore
import Foundation
import ImageIO

/// Item and spell icons and portraits, decoded off the main actor and kept in memory for the
/// open save. Missing art is cached too, so it's only looked up once.
@MainActor
final class ImageCache {
    private var text: GameText?
    private var images: [String: CGImage?] = [:]
    /// Bumped by `reset`: an image still decoding for the previous game data isn't kept.
    private var generation = 0

    /// Switches game data (e.g. a new save or game); drops everything cached.
    func reset(text: GameText?) {
        self.text = text
        images = [:]
        generation &+= 1
    }

    func itemIcon(_ item: String) async -> CGImage? {
        await load("item:\(item.uppercased())") { text in
            guard let itm = try text.resources.item(item) else { return nil }
            return try text.itemIcon(itm.inventoryIcon).flatMap(Self.cgImage)
        }
    }

    func spellIcon(_ spell: String) async -> CGImage? {
        await load("spell:\(spell.uppercased())") { text in
            guard let spl = try text.resources.spell(spell) else { return nil }
            return try text.spellIcon(spl.spellbookIcon).flatMap(Self.cgImage)
        }
    }

    /// A BMP file from a save folder (`PORTRT<n>.bmp`, the `BALDUR.bmp` screenshot).
    func bitmapFile(_ url: URL) async -> CGImage? {
        if let cached = images["file:\(url.path)"] { return cached }
        let started = generation
        let image = await Task.detached(priority: .userInitiated) { () -> CGImage? in
            guard let data = try? Data(contentsOf: url) else { return nil }
            return Self.decodeBitmap(data)
        }.value
        guard generation == started else { return nil }
        images["file:\(url.path)"] = image
        return image
    }

    /// Not found isn't remembered: a custom portrait can be added to the portraits folder while
    /// EEditor is open.
    func portrait(_ ref: ResRef) async -> CGImage? {
        await load("portrait:\(ref.name.uppercased())", cachesMisses: false) { text in
            switch try text.portrait(ref) {
            case let .bitmap(bytes): return Self.decodeBitmap(Data(bytes))
            case let .image(image): return Self.cgImage(image)
            case nil: return nil
            }
        }
    }

    private func load(_ key: String, cachesMisses: Bool = true,
                      _ decode: @escaping @Sendable (GameText) throws -> CGImage?) async -> CGImage? {
        if let cached = images[key] { return cached }
        guard let text else { return nil }
        let started = generation
        let image = await Task.detached(priority: .userInitiated) { try? decode(text) }.value ?? nil
        guard generation == started else { return nil }
        if image != nil || cachesMisses { images[key] = image }
        return image
    }

    /// RGBA with straight alpha → CGImage.
    nonisolated static func cgImage(_ image: RGBAImage) -> CGImage? {
        guard !image.isEmpty, let provider = CGDataProvider(data: Data(image.pixels) as CFData) else { return nil }
        return CGImage(width: image.width, height: image.height, bitsPerComponent: 8, bitsPerPixel: 32,
                       bytesPerRow: image.width * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                       bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.last.rawValue),
                       provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent)
    }

    /// BMP → CGImage. Core's decoder first: ImageIO rejects the games' 24-bit BMPs (they claim
    /// 16,777,216 palette colours). ImageIO is the fallback for anything else.
    nonisolated static func decodeBitmap(_ data: Data) -> CGImage? {
        if let image = try? BMP.decode(Array(data)) { return cgImage(image) }
        guard let source = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
        return CGImageSourceCreateImageAtIndex(source, 0, nil)
    }
}
