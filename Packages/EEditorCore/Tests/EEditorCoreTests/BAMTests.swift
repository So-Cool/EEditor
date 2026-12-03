import Testing
@testable import EEditorCore

@Suite("BAM")
struct BAMTests {
    /// A 2-frame, 2-cycle BAM V1. Frame 0 (2×2) is RLE, frame 1 (3×1) raw. Palette: index 0
    /// black, 1 red, 2 pure green (the transparent colour), 3 blue at half alpha.
    /// Cycle 0 shows frame 1 then 0; cycle 1 shows frame 1 (lookup entries are shared).
    static func v1(transparentGreen: Bool = true) -> [UInt8] {
        let header = 0x18
        let frameEntries = header
        let cycleEntries = frameEntries + 2 * 12
        let palette = cycleEntries + 2 * 4
        let lookup = palette + 1024
        let lookupTable: [UInt16] = [1, 0]
        let frame0 = lookup + lookupTable.count * 2
        // RLE with compressed index 2: [1, 2, 1] → red, then 2 copies of index 2.
        let frame0Data: [UInt8] = [1, 2, 1, 3]
        let frame1 = frame0 + frame0Data.count
        let frame1Data: [UInt8] = [3, 1, 0]

        var w = ByteWriter()
        w.bytes(Array("BAM V1  ".utf8))
        w.u16(2); w.u8(2); w.u8(2)
        w.u32(UInt32(frameEntries)); w.u32(UInt32(palette)); w.u32(UInt32(lookup))
        w.u16(2); w.u16(2); w.i16(1); w.i16(1); w.u32(UInt32(frame0))                // RLE
        w.u16(3); w.u16(1); w.i16(0); w.i16(0); w.u32(UInt32(frame1) | 0x8000_0000)  // raw
        w.u16(2); w.u16(0)  // cycle 0: lookup[0...1]
        w.u16(1); w.u16(0)  // cycle 1: lookup[0]
        var pal = [UInt8](repeating: 0, count: 1024)
        pal.replaceSubrange(4 ..< 8, with: [0, 0, 255, 0])                            // 1: red (BGRA)
        pal.replaceSubrange(8 ..< 12, with: transparentGreen ? [0, 255, 0, 0] : [9, 9, 9, 0]) // 2
        pal.replaceSubrange(12 ..< 16, with: [255, 0, 0, 128])                       // 3: blue, alpha 128
        w.bytes(pal)
        lookupTable.forEach { w.u16($0) }
        w.bytes(frame0Data)
        w.bytes(frame1Data)
        return w.bytes
    }

    @Test func decodesV1RLEAndRawFrames() throws {
        let bam = try BAM(bytes: Self.v1())
        #expect(bam.frames.count == 2)
        #expect(bam.cycleCount == 2)
        let rle = try bam.image(frame: 0)
        #expect(rle.width == 2 && rle.height == 2)
        #expect(rle.pixel(x: 0, y: 0) == [255, 0, 0, 255])  // red, alpha 0 → opaque
        #expect(rle.pixel(x: 1, y: 0) == [0, 0, 0, 0])      // green → transparent
        #expect(rle.pixel(x: 0, y: 1) == [0, 0, 0, 0])
        #expect(rle.pixel(x: 1, y: 1) == [0, 0, 255, 128])  // EE partial alpha
        let raw = try bam.image(frame: 1)
        #expect(raw.pixel(x: 0, y: 0) == [0, 0, 255, 128])
        #expect(raw.pixel(x: 2, y: 0) == [0, 0, 0, 255])    // index 0 is opaque black when green exists
    }

    @Test func cyclesUseTheLookupTable() throws {
        let bam = try BAM(bytes: Self.v1())
        #expect(bam.frameIndex(cycle: 0, index: 0) == 1)
        #expect(bam.frameIndex(cycle: 0, index: 1) == 0)
        #expect(bam.frameIndex(cycle: 1, index: 0) == 1)
        #expect(bam.frameIndex(cycle: 2, index: 0) == nil)
        #expect(try bam.image(cycle: 0)?.width == 3)
    }

    @Test func withoutGreenIndexZeroIsTransparent() throws {
        let bam = try BAM(bytes: Self.v1(transparentGreen: false))
        #expect(try bam.image(frame: 1).pixel(x: 2, y: 0) == [0, 0, 0, 0])
    }

    @Test func decodesBAMC() throws {
        let inner = Self.v1()
        var w = ByteWriter()
        w.bytes(Array("BAMCV1  ".utf8)); w.u32(UInt32(inner.count)); w.bytes(try Zlib.deflate(inner))
        let bam = try BAM(bytes: w.bytes)
        #expect(try bam.image(frame: 0) == (try BAM(bytes: inner).image(frame: 0)))
    }

    @Test func v2FramesComeFromPages() throws {
        // One 2×2 frame built from two 1×2 blocks of page 7 and page 8.
        var w = ByteWriter()
        w.bytes(Array("BAM V2  ".utf8))
        w.u32(1); w.u32(1); w.u32(2)
        w.u32(0x20); w.u32(0x20 + 12); w.u32(0x20 + 12 + 4)
        w.u16(2); w.u16(2); w.i16(0); w.i16(0); w.u16(0); w.u16(2)
        w.u16(1); w.u16(0)
        for (page, target) in [(7, 0), (8, 1)] {
            w.u32(UInt32(page)); w.u32(0); w.u32(0); w.u32(1); w.u32(2); w.u32(UInt32(target)); w.u32(0)
        }
        let bam = try BAM(bytes: w.bytes)
        let pages: [Int: RGBAImage] = [
            7: RGBAImage(width: 1, height: 2, pixels: [255, 0, 0, 255, 255, 0, 0, 255]),
            8: RGBAImage(width: 1, height: 2, pixels: [0, 0, 255, 255, 0, 0, 255, 255]),
        ]
        let image = try #require(try bam.image(cycle: 0) { pages[$0] })
        #expect(image.pixel(x: 0, y: 1) == [255, 0, 0, 255])
        #expect(image.pixel(x: 1, y: 0) == [0, 0, 255, 255])
        #expect(throws: FormatError.self) { try bam.image(frame: 0) { _ in nil } }
    }

    @Test func rejectsMalformedFiles() throws {
        #expect(throws: FormatError.self) { try BAM(bytes: Array("BAM V9  ".utf8) + [UInt8](repeating: 0, count: 20)) }
        #expect(throws: FormatError.self) { try BAM(bytes: Array("XAM V1  ".utf8)) }
        var bad = Self.v1()
        bad.setU32(0xFFFF_0000, at: 0x10) // palette offset
        #expect(throws: FormatError.self) { try BAM(bytes: bad) }
        // RLE data running off the end.
        bad = Self.v1()
        bad.removeLast(5)
        let truncated = try BAM(bytes: bad)
        #expect(throws: FormatError.self) { try truncated.image(frame: 0) }
        #expect(throws: FormatError.self) { try truncated.image(frame: 5) }
    }
}
