/// Windows BMP (read-only), as used for portraits and save screenshots: BITMAPINFOHEADER (or a
/// larger header), uncompressed, 4/8-bit paletted or 24/32-bit.
///
/// The EE games write 24-bit save portraits with `biClrUsed` = 16,777,216, which macOS's decoder
/// rejects; colour counts are ignored above 8 bits per pixel and clamped to 256 below.
public enum BMP {
    public static let format = "BMP"

    public static func decode(_ bytes: [UInt8]) throws -> RGBAImage {
        var r = ByteReader(bytes, format: format)
        guard try r.fixedString(2) == "BM" else { throw FormatError.badSignature(format: format, found: "not BM") }
        try r.seek(to: 10)
        let dataOffset = Int(try r.u32())
        let headerSize = Int(try r.u32())
        guard headerSize >= 40 else { throw FormatError.unsupported(format: format, reason: "header size \(headerSize)") }
        let width = Int(try r.i32())
        let rawHeight = Int(try r.i32())
        try r.skip(2) // planes
        let bpp = Int(try r.u16())
        let compression = try r.u32()
        try r.skip(12) // image size, resolution
        let colorsUsed = Int(try r.u32())

        let topDown = rawHeight < 0
        let height = abs(rawHeight)
        guard width > 0, height > 0, width <= RGBAImage.maxDimension, height <= RGBAImage.maxDimension else {
            throw FormatError.countTooLarge(format: format, field: "dimensions", count: width * height)
        }
        // BI_RGB, or BI_BITFIELDS with the standard 32-bit masks.
        guard compression == 0 || (compression == 3 && bpp == 32) else {
            throw FormatError.unsupported(format: format, reason: "compression \(compression)")
        }

        var palette: [[UInt8]] = []
        if bpp <= 8 {
            guard bpp == 4 || bpp == 8 else { throw FormatError.unsupported(format: format, reason: "\(bpp) bits per pixel") }
            let maxColors = 1 << bpp
            let count = (1 ... maxColors).contains(colorsUsed) ? colorsUsed : maxColors
            let table = try r.slice(offset: 14 + headerSize, count: count * 4, field: "palette")
            palette = (0 ..< count).map { i in
                let o = table.startIndex + i * 4
                return [table[o + 2], table[o + 1], table[o], 255]
            }
        } else if bpp != 24 && bpp != 32 {
            throw FormatError.unsupported(format: format, reason: "\(bpp) bits per pixel")
        }

        let rowSize = (width * bpp + 31) / 32 * 4
        let data = try r.slice(offset: dataOffset, count: rowSize * height, field: "pixel data")
        var pixels = [UInt8](repeating: 0, count: width * height * 4)
        for y in 0 ..< height {
            let row = data.startIndex + (topDown ? y : height - 1 - y) * rowSize
            for x in 0 ..< width {
                let d = (y * width + x) * 4
                switch bpp {
                case 24, 32:
                    let s = row + x * (bpp / 8)
                    pixels[d] = data[s + 2]; pixels[d + 1] = data[s + 1]; pixels[d + 2] = data[s]
                    pixels[d + 3] = 255 // the alpha byte of 32-bit BMPs is unreliable; treat as opaque
                default:
                    let index = bpp == 8 ? Int(data[row + x])
                        : Int(x % 2 == 0 ? data[row + x / 2] >> 4 : data[row + x / 2] & 0x0F)
                    let color = index < palette.count ? palette[index] : [0, 0, 0, 255]
                    pixels[d] = color[0]; pixels[d + 1] = color[1]; pixels[d + 2] = color[2]; pixels[d + 3] = color[3]
                }
            }
        }
        return RGBAImage(width: width, height: height, pixels: pixels)
    }
}
