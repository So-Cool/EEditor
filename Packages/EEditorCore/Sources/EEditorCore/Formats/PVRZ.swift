/// PVRZ texture page (read-only): a 4-byte uncompressed size, then a zlib stream holding a PVR v3
/// texture. The EE games use pixel formats 7 (DXT1/BC1) and 11 (DXT5/BC3), one mip level.
/// PVR v3 header: Imagination's "PVR File Format Specification" (52 bytes + metadata).
public enum PVRZ {
    public static let format = "PVRZ"
    static let pvrVersion: UInt32 = 0x0352_5650 // "PVR\x03"
    static let rgba8888: UInt64 = 0x0808_0808_6162_6772 // channels 'r','g','b','a', 8 bits each

    public static func decode(_ bytes: [UInt8]) throws -> RGBAImage {
        var r = ByteReader(bytes, format: format)
        let size = Int(try r.u32())
        guard size <= 64 << 20 else { throw FormatError.countTooLarge(format: format, field: "size", count: size) }
        return try decodePVR(try Zlib.inflate(Array(bytes.dropFirst(4)), expectedSize: size))
    }

    static func decodePVR(_ bytes: [UInt8]) throws -> RGBAImage {
        var r = ByteReader(bytes, format: "PVR")
        guard try r.u32() == pvrVersion else { throw FormatError.badSignature(format: "PVR", found: "not PVR v3") }
        try r.skip(4) // flags
        let pixelFormat = UInt64(try r.u32()) | UInt64(try r.u32()) << 32
        try r.skip(8) // colour space, channel type
        let height = Int(try r.u32())
        let width = Int(try r.u32())
        try r.skip(16) // depth, surfaces, faces, mipmaps
        let metadata = Int(try r.u32())
        guard width <= RGBAImage.maxDimension, height <= RGBAImage.maxDimension else {
            throw FormatError.countTooLarge(format: "PVR", field: "dimensions", count: width * height)
        }
        let dataStart = 52 + metadata
        let blocksX = (width + 3) / 4, blocksY = (height + 3) / 4

        switch pixelFormat {
        case 7:
            let data = Array(try r.slice(offset: dataStart, count: blocksX * blocksY * 8, field: "BC1 blocks"))
            return decodeBlocks(data, width: width, height: height, blockSize: 8, alpha: false)
        case 11:
            let data = Array(try r.slice(offset: dataStart, count: blocksX * blocksY * 16, field: "BC3 blocks"))
            return decodeBlocks(data, width: width, height: height, blockSize: 16, alpha: true)
        case rgba8888:
            let data = try r.slice(offset: dataStart, count: width * height * 4, field: "RGBA data")
            return RGBAImage(width: width, height: height, pixels: Array(data))
        default:
            throw FormatError.unsupported(format: "PVR", reason: "pixel format \(pixelFormat)")
        }
    }

    /// Decodes BC1 (`alpha: false`, 8-byte blocks) or BC3 (`alpha: true`, 16-byte blocks: an
    /// alpha block, then a colour block that always uses four colours). Tables are reused
    /// across blocks, so large pages decode without per-block allocations.
    private static func decodeBlocks(_ data: [UInt8], width: Int, height: Int, blockSize: Int, alpha: Bool) -> RGBAImage {
        var pixels = [UInt8](repeating: 0, count: width * height * 4)
        var colors = [UInt8](repeating: 0, count: 16) // 4 × RGBA
        var alphas = [UInt8](repeating: 255, count: 8)
        let blocksX = (width + 3) / 4, blocksY = (height + 3) / 4
        for by in 0 ..< blocksY {
            for bx in 0 ..< blocksX {
                let block = (by * blocksX + bx) * blockSize
                let colorAt = alpha ? block + 8 : block
                fillColorTable(data, at: colorAt, into: &colors, allowTransparent: !alpha)
                let colorBits = UInt32(data[colorAt + 4]) | UInt32(data[colorAt + 5]) << 8
                    | UInt32(data[colorAt + 6]) << 16 | UInt32(data[colorAt + 7]) << 24
                var alphaBits: UInt64 = 0
                if alpha {
                    fillAlphaTable(data, at: block, into: &alphas)
                    for k in 0 ..< 6 { alphaBits |= UInt64(data[block + 2 + k]) << (8 * UInt64(k)) }
                }
                for p in 0 ..< 16 {
                    let x = bx * 4 + p % 4, y = by * 4 + p / 4
                    guard x < width, y < height else { continue }
                    let c = Int((colorBits >> (2 * UInt32(p))) & 0x3) * 4
                    let d = (y * width + x) * 4
                    pixels[d] = colors[c]
                    pixels[d + 1] = colors[c + 1]
                    pixels[d + 2] = colors[c + 2]
                    pixels[d + 3] = alpha ? alphas[Int((alphaBits >> (3 * UInt64(p))) & 0x7)] : colors[c + 3]
                }
            }
        }
        return RGBAImage(width: width, height: height, pixels: pixels)
    }

    /// The four colours of a BC1/BC3 colour block. In BC1, `c0 <= c1` means three colours plus
    /// transparent black.
    private static func fillColorTable(_ data: [UInt8], at i: Int, into colors: inout [UInt8], allowTransparent: Bool) {
        let c0 = UInt16(data[i]) | UInt16(data[i + 1]) << 8
        let c1 = UInt16(data[i + 2]) | UInt16(data[i + 3]) << 8
        let (r0, g0, b0) = rgb565(c0), (r1, g1, b1) = rgb565(c1)
        func set(_ k: Int, _ r: Int, _ g: Int, _ b: Int, _ a: UInt8) {
            colors[k * 4] = UInt8(r); colors[k * 4 + 1] = UInt8(g); colors[k * 4 + 2] = UInt8(b); colors[k * 4 + 3] = a
        }
        set(0, r0, g0, b0, 255)
        set(1, r1, g1, b1, 255)
        if c0 > c1 || !allowTransparent {
            set(2, (2 * r0 + r1) / 3, (2 * g0 + g1) / 3, (2 * b0 + b1) / 3, 255)
            set(3, (r0 + 2 * r1) / 3, (g0 + 2 * g1) / 3, (b0 + 2 * b1) / 3, 255)
        } else {
            set(2, (r0 + r1) / 2, (g0 + g1) / 2, (b0 + b1) / 2, 255)
            set(3, 0, 0, 0, 0)
        }
    }

    /// The eight alpha values of a BC3 alpha block.
    private static func fillAlphaTable(_ data: [UInt8], at i: Int, into alphas: inout [UInt8]) {
        let a0 = Int(data[i]), a1 = Int(data[i + 1])
        alphas[0] = UInt8(a0)
        alphas[1] = UInt8(a1)
        if a0 > a1 {
            for k in 1 ... 6 { alphas[k + 1] = UInt8(((7 - k) * a0 + k * a1) / 7) }
        } else {
            for k in 1 ... 4 { alphas[k + 1] = UInt8(((5 - k) * a0 + k * a1) / 5) }
            alphas[6] = 0
            alphas[7] = 255
        }
    }

    private static func rgb565(_ v: UInt16) -> (Int, Int, Int) {
        let r = Int(v >> 11) & 0x1F, g = Int(v >> 5) & 0x3F, b = Int(v) & 0x1F
        return (r << 3 | r >> 2, g << 2 | g >> 4, b << 3 | b >> 2)
    }
}
