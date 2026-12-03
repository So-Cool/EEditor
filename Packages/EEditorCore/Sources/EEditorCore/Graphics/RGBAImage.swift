/// A decoded image: `width × height` pixels, 4 bytes each (R, G, B, A, straight alpha), row by
/// row from the top. Platform-free so Core stays independent of AppKit/CoreGraphics.
public struct RGBAImage: Sendable, Equatable {
    public let width: Int
    public let height: Int
    public internal(set) var pixels: [UInt8]

    /// Largest image we'll allocate (icons and portraits are far smaller).
    static let maxDimension = 4096

    public init(width: Int, height: Int, pixels: [UInt8]) {
        precondition(pixels.count == width * height * 4, "pixel buffer size mismatch")
        self.width = width
        self.height = height
        self.pixels = pixels
    }

    /// A fully transparent image.
    init(width: Int, height: Int) {
        self.init(width: width, height: height, pixels: [UInt8](repeating: 0, count: width * height * 4))
    }

    /// The image drawn over a solid colour (fully opaque).
    public func flattened(onto rgb: [UInt8]) -> RGBAImage {
        var result = self
        for i in stride(from: 0, to: pixels.count, by: 4) {
            let a = Int(pixels[i + 3])
            for c in 0 ..< 3 { result.pixels[i + c] = UInt8((Int(pixels[i + c]) * a + Int(rgb[c]) * (255 - a) + 127) / 255) }
            result.pixels[i + 3] = 255
        }
        return result
    }

    /// The image flipped left to right.
    public func mirrored() -> RGBAImage {
        var result = self
        for y in 0 ..< height {
            for x in 0 ..< width {
                let from = (y * width + x) * 4, to = (y * width + width - 1 - x) * 4
                for c in 0 ..< 4 { result.pixels[to + c] = pixels[from + c] }
            }
        }
        return result
    }

    public var isEmpty: Bool { width == 0 || height == 0 }

    /// RGBA of one pixel.
    public func pixel(x: Int, y: Int) -> [UInt8] {
        let i = (y * width + x) * 4
        return Array(pixels[i ..< i + 4])
    }

    /// Copies a rectangle of `source` to (`x`, `y`) in this image, clipped to both images.
    mutating func blit(_ source: RGBAImage, from sx: Int, _ sy: Int, width w: Int, height h: Int, to x: Int, _ y: Int) {
        for row in 0 ..< h {
            let srcY = sy + row, dstY = y + row
            guard srcY >= 0, srcY < source.height, dstY >= 0, dstY < height else { continue }
            for col in 0 ..< w {
                let srcX = sx + col, dstX = x + col
                guard srcX >= 0, srcX < source.width, dstX >= 0, dstX < width else { continue }
                let s = (srcY * source.width + srcX) * 4, d = (dstY * width + dstX) * 4
                pixels[d] = source.pixels[s]
                pixels[d + 1] = source.pixels[s + 1]
                pixels[d + 2] = source.pixels[s + 2]
                pixels[d + 3] = source.pixels[s + 3]
            }
        }
    }

    /// Draws `source` at (`x`, `y`) over this image ("source over", straight alpha), clipped.
    mutating func draw(_ source: RGBAImage, atX x: Int, y: Int) {
        for row in 0 ..< source.height {
            let dstY = y + row
            guard dstY >= 0, dstY < height else { continue }
            for col in 0 ..< source.width {
                let dstX = x + col
                guard dstX >= 0, dstX < width else { continue }
                let s = (row * source.width + col) * 4, d = (dstY * width + dstX) * 4
                let sa = Int(source.pixels[s + 3])
                guard sa > 0 else { continue }
                if sa == 255 {
                    for c in 0 ..< 4 { pixels[d + c] = source.pixels[s + c] }
                    continue
                }
                let da = Int(pixels[d + 3])
                let outA = sa + da * (255 - sa) / 255
                guard outA > 0 else { continue }
                for c in 0 ..< 3 {
                    let value = (Int(source.pixels[s + c]) * sa + Int(pixels[d + c]) * da * (255 - sa) / 255) / outA
                    pixels[d + c] = UInt8(min(value, 255))
                }
                pixels[d + 3] = UInt8(outA)
            }
        }
    }

    /// Draws an ellipse outline, 2 pixels thick, opaque, clipped.
    mutating func drawEllipse(centerX: Int, centerY: Int, radiusX: Int, radiusY: Int, rgb: [UInt8]) {
        guard radiusX > 1, radiusY > 1 else { return }
        for y in (centerY - radiusY - 1) ... (centerY + radiusY + 1) {
            for x in (centerX - radiusX - 1) ... (centerX + radiusX + 1) {
                guard x >= 0, x < width, y >= 0, y < height else { continue }
                let dx = Double(x - centerX) / Double(radiusX), dy = Double(y - centerY) / Double(radiusY)
                let inner = Double(x - centerX) / Double(radiusX - 2), innerY = Double(y - centerY) / Double(radiusY - 2)
                guard dx * dx + dy * dy <= 1, inner * inner + innerY * innerY >= 1 else { continue }
                let d = (y * width + x) * 4
                pixels[d] = rgb[0]; pixels[d + 1] = rgb[1]; pixels[d + 2] = rgb[2]; pixels[d + 3] = 255
            }
        }
    }
}

