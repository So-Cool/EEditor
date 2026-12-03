import Foundation

/// BAM animation/icon file (read-only): V1 (paletted, optionally RLE), `BAMC` (zlib-wrapped V1)
/// and V2 (frames built from PVRZ texture pages).
/// https://gibberlings3.github.io/iesdp/file_formats/ie_formats/bam_v1.htm
/// https://gibberlings3.github.io/iesdp/file_formats/ie_formats/bam_v2.htm
public struct BAM: Sendable {
    public static let format = "BAM"

    public struct Frame: Sendable, Equatable {
        public let width: Int
        public let height: Int
        public let centerX: Int
        public let centerY: Int
        /// V1: data offset (bits 0–30) and whether it's RLE. V2: data block range.
        let dataOffset: Int
        let isRLE: Bool
        let blockStart: Int
        let blockCount: Int
    }

    struct Cycle: Sendable {
        let count: Int
        let start: Int
    }

    /// A rectangle copied from a PVRZ page into a V2 frame.
    struct DataBlock: Sendable {
        let page: Int
        let sourceX, sourceY, width, height, targetX, targetY: Int
    }

    public enum Version: Sendable { case v1, v2 }

    public let version: Version
    public let frames: [Frame]
    let cycles: [Cycle]
    /// V1 only: cycle entries index into this table of frame numbers.
    let lookup: [Int]
    /// V1 only: RGBA for each palette index (transparency applied).
    let palette: [[UInt8]]
    let compressedIndex: UInt8
    let blocks: [DataBlock]
    /// The (decompressed) file.
    let bytes: [UInt8]

    public var cycleCount: Int { cycles.count }

    public init(bytes input: [UInt8]) throws {
        var r = ByteReader(input, format: Self.format)
        let signature = try r.fixedString(4)
        let version = try r.fixedString(4)
        var bytes = input
        if signature == "BAMC" {
            guard version == "V1  " else { throw FormatError.unsupportedVersion(format: "BAMC", found: version) }
            let size = Int(try r.u32())
            guard size <= 64 << 20 else { throw FormatError.countTooLarge(format: "BAMC", field: "size", count: size) }
            bytes = try Zlib.inflate(Array(input.dropFirst(12)), expectedSize: size)
            r = ByteReader(bytes, format: Self.format)
            guard try r.fixedString(4) == "BAM " else { throw FormatError.badSignature(format: "BAMC", found: "inner file") }
            let inner = try r.fixedString(4)
            guard inner == "V1  " else { throw FormatError.unsupportedVersion(format: "BAMC", found: inner) }
            try self.init(v1: bytes)
        } else if signature == "BAM " {
            switch version {
            case "V1  ": try self.init(v1: bytes)
            case "V2  ": try self.init(v2: bytes)
            default: throw FormatError.unsupportedVersion(format: Self.format, found: version)
            }
        } else {
            throw FormatError.badSignature(format: Self.format, found: signature)
        }
    }

    private init(v1 bytes: [UInt8]) throws {
        var r = ByteReader(bytes, format: Self.format)
        try r.seek(to: 8)
        let frameCount = Int(try r.u16())
        let cycleCount = Int(try r.u8())
        let compressedIndex = try r.u8()
        let frameOffset = Int(try r.u32())
        let paletteOffset = Int(try r.u32())
        let lookupOffset = Int(try r.u32())

        try r.checkRegion(offset: frameOffset, count: frameCount * 12 + cycleCount * 4, size: 1, field: "frame and cycle entries")
        try r.seek(to: frameOffset)
        var frames: [Frame] = []
        for _ in 0 ..< frameCount {
            let w = Int(try r.u16()), h = Int(try r.u16())
            let cx = Int(try r.i16()), cy = Int(try r.i16())
            let data = try r.u32()
            frames.append(Frame(width: w, height: h, centerX: cx, centerY: cy, dataOffset: Int(data & 0x7FFF_FFFF),
                                isRLE: data & 0x8000_0000 == 0, blockStart: 0, blockCount: 0))
        }
        var cycles: [Cycle] = []
        for _ in 0 ..< cycleCount {
            cycles.append(Cycle(count: Int(try r.u16()), start: Int(try r.u16())))
        }

        // Palette: 256 BGRA entries. Transparent index: first RGB(0,255,0), else 0. EE alpha:
        // 0 means opaque (backwards compatibility), 1–255 partial.
        let paletteBytes = Array(try r.slice(offset: paletteOffset, count: 256 * 4, field: "palette"))
        var palette: [[UInt8]] = (0 ..< 256).map { i in
            let b = paletteBytes[i * 4], g = paletteBytes[i * 4 + 1], red = paletteBytes[i * 4 + 2], a = paletteBytes[i * 4 + 3]
            return [red, g, b, a == 0 ? 255 : a]
        }
        let transparent = (0 ..< 256).first { palette[$0][0] == 0 && palette[$0][1] == 255 && palette[$0][2] == 0 } ?? 0
        palette[transparent] = [0, 0, 0, 0]

        let lookupCount = cycles.map { $0.start + $0.count }.max() ?? 0
        let lookupBytes = try r.slice(offset: lookupOffset, count: lookupCount * 2, field: "frame lookup table")
        let lookup = stride(from: lookupBytes.startIndex, to: lookupBytes.endIndex, by: 2).map {
            Int(lookupBytes[$0]) | Int(lookupBytes[$0 + 1]) << 8
        }

        self.version = .v1
        self.frames = frames
        self.cycles = cycles
        self.lookup = lookup
        self.palette = palette
        self.compressedIndex = compressedIndex
        self.blocks = []
        self.bytes = bytes
    }

    private init(v2 bytes: [UInt8]) throws {
        var r = ByteReader(bytes, format: Self.format)
        try r.seek(to: 8)
        let frameCount = Int(try r.u32())
        let cycleCount = Int(try r.u32())
        let blockCount = Int(try r.u32())
        let frameOffset = Int(try r.u32())
        let cycleOffset = Int(try r.u32())
        let blockOffset = Int(try r.u32())
        try r.checkRegion(offset: frameOffset, count: frameCount, size: 12, field: "frame entries")
        try r.checkRegion(offset: cycleOffset, count: cycleCount, size: 4, field: "cycle entries")
        try r.checkRegion(offset: blockOffset, count: blockCount, size: 28, field: "data blocks")

        try r.seek(to: frameOffset)
        var frames: [Frame] = []
        for _ in 0 ..< frameCount {
            let w = Int(try r.u16()), h = Int(try r.u16())
            let cx = Int(try r.i16()), cy = Int(try r.i16())
            let start = Int(try r.u16()), count = Int(try r.u16())
            guard start + count <= blockCount else {
                throw FormatError.outOfBounds(format: Self.format, field: "frame data blocks", offset: start, length: count, fileSize: blockCount)
            }
            frames.append(Frame(width: w, height: h, centerX: cx, centerY: cy, dataOffset: 0, isRLE: false,
                                blockStart: start, blockCount: count))
        }
        try r.seek(to: cycleOffset)
        var cycles: [Cycle] = []
        for _ in 0 ..< cycleCount {
            cycles.append(Cycle(count: Int(try r.u16()), start: Int(try r.u16())))
        }
        try r.seek(to: blockOffset)
        var blocks: [DataBlock] = []
        for _ in 0 ..< blockCount {
            blocks.append(DataBlock(page: Int(try r.u32()), sourceX: Int(try r.u32()), sourceY: Int(try r.u32()),
                                    width: Int(try r.u32()), height: Int(try r.u32()),
                                    targetX: Int(try r.u32()), targetY: Int(try r.u32())))
        }

        self.version = .v2
        self.frames = frames
        self.cycles = cycles
        self.lookup = []
        self.palette = []
        self.compressedIndex = 0
        self.blocks = blocks
        self.bytes = bytes
    }

    /// The frame number shown at position `index` of `cycle`, or nil if out of range.
    public func frameIndex(cycle: Int, index: Int) -> Int? {
        guard cycles.indices.contains(cycle), index >= 0, index < cycles[cycle].count else { return nil }
        switch version {
        case .v1:
            let i = cycles[cycle].start + index
            return lookup.indices.contains(i) && frames.indices.contains(lookup[i]) ? lookup[i] : nil
        case .v2:
            let i = cycles[cycle].start + index
            return frames.indices.contains(i) ? i : nil
        }
    }

    /// Decodes a frame. V2 frames need `page` to supply PVRZ page N (`MOSnnnn.PVRZ`).
    public func image(frame index: Int, page: (Int) throws -> RGBAImage? = { _ in nil }) throws -> RGBAImage {
        guard frames.indices.contains(index) else {
            throw FormatError.missingEntry(format: Self.format, entry: "frame \(index)")
        }
        let frame = frames[index]
        guard frame.width <= RGBAImage.maxDimension, frame.height <= RGBAImage.maxDimension else {
            throw FormatError.countTooLarge(format: Self.format, field: "frame size", count: frame.width * frame.height)
        }
        switch version {
        case .v1: return try decodeV1(frame, palette: palette)
        case .v2: return try decodeV2(frame, page: page)
        }
    }

    /// First frame of a cycle (how icons are drawn), or nil if the cycle is empty or missing.
    public func image(cycle: Int, index: Int = 0, page: (Int) throws -> RGBAImage? = { _ in nil }) throws -> RGBAImage? {
        try frameIndex(cycle: cycle, index: index).map { try image(frame: $0, page: page) }
    }

    /// V1 only: the RGBA colour of each of the 256 palette entries (the transparent one cleared).
    public var paletteColors: [[UInt8]] { palette }

    /// Decodes a V1 frame with another palette (256 RGBA entries), as the game recolours
    /// creature animations; nil for V2 or a short palette.
    public func image(frame index: Int, palette replacement: [[UInt8]]) throws -> RGBAImage? {
        guard version == .v1, replacement.count == 256, frames.indices.contains(index) else { return nil }
        return try decodeV1(frames[index], palette: replacement)
    }

    /// The entry the file marks transparent (the first pure green, else 0).
    public var transparentIndex: Int { palette.firstIndex { $0[3] == 0 } ?? 0 }

    private func decodeV1(_ frame: Frame, palette: [[UInt8]]) throws -> RGBAImage {
        let count = frame.width * frame.height
        var indices = [UInt8](repeating: 0, count: count)
        if frame.isRLE {
            var source = frame.dataOffset
            var filled = 0
            while filled < count {
                guard source < bytes.count else {
                    throw FormatError.truncated(format: Self.format, offset: source, needed: 1, available: 0)
                }
                let value = bytes[source]
                source += 1
                if value == compressedIndex {
                    guard source < bytes.count else {
                        throw FormatError.truncated(format: Self.format, offset: source, needed: 1, available: 0)
                    }
                    let run = min(Int(bytes[source]) + 1, count - filled)
                    source += 1
                    for i in 0 ..< run { indices[filled + i] = value }
                    filled += run
                } else {
                    indices[filled] = value
                    filled += 1
                }
            }
        } else {
            let r = ByteReader(bytes, format: Self.format)
            indices = Array(try r.slice(offset: frame.dataOffset, count: count, field: "frame data"))
        }
        var pixels = [UInt8](repeating: 0, count: count * 4)
        for (i, index) in indices.enumerated() {
            let color = palette[Int(index)]
            pixels[i * 4] = color[0]
            pixels[i * 4 + 1] = color[1]
            pixels[i * 4 + 2] = color[2]
            pixels[i * 4 + 3] = color[3]
        }
        return RGBAImage(width: frame.width, height: frame.height, pixels: pixels)
    }

    private func decodeV2(_ frame: Frame, page: (Int) throws -> RGBAImage?) throws -> RGBAImage {
        var image = RGBAImage(width: frame.width, height: frame.height)
        for block in blocks[frame.blockStart ..< frame.blockStart + frame.blockCount] {
            guard let source = try page(block.page) else {
                throw FormatError.missingEntry(format: Self.format, entry: String(format: "MOS%04d.PVRZ", block.page))
            }
            image.blit(source, from: block.sourceX, block.sourceY, width: block.width, height: block.height,
                       to: block.targetX, block.targetY)
        }
        return image
    }
}
