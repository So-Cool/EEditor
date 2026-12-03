import Testing
@testable import EEditorCore

@Suite("PVRZ")
struct PVRZTests {
    static func pvr(format: UInt64, width: Int, height: Int, data: [UInt8]) -> [UInt8] {
        var w = ByteWriter()
        w.u32(PVRZ.pvrVersion); w.u32(0)
        w.u32(UInt32(truncatingIfNeeded: format)); w.u32(UInt32(truncatingIfNeeded: format >> 32))
        w.u32(0); w.u32(0); w.u32(UInt32(height)); w.u32(UInt32(width))
        w.u32(1); w.u32(1); w.u32(1); w.u32(1); w.u32(0)
        w.bytes(data)
        return w.bytes
    }

    static func pvrz(_ pvr: [UInt8]) throws -> [UInt8] {
        var w = ByteWriter()
        w.u32(UInt32(pvr.count)); w.bytes(try Zlib.deflate(pvr))
        return w.bytes
    }

    @Test func decodesBC1() throws {
        // c0 = pure red (0xF800) > c1 = pure blue (0x001F): 4-colour mode. Indices: pixel 0 → c0,
        // pixel 1 → c1, pixel 2 → 2/3 red + 1/3 blue, rest → c0.
        let block: [UInt8] = [0x00, 0xF8, 0x1F, 0x00, 0b0010_0100, 0, 0, 0]
        let image = try PVRZ.decode(try Self.pvrz(Self.pvr(format: 7, width: 4, height: 4, data: block)))
        #expect(image.pixel(x: 0, y: 0) == [255, 0, 0, 255])
        #expect(image.pixel(x: 1, y: 0) == [0, 0, 255, 255])
        #expect(image.pixel(x: 2, y: 0) == [170, 0, 85, 255])
        #expect(image.pixel(x: 3, y: 3) == [255, 0, 0, 255])
    }

    @Test func bc1ThreeColourModeHasTransparency() throws {
        // c0 <= c1 → index 3 is transparent black.
        let block: [UInt8] = [0x1F, 0x00, 0x00, 0xF8, 0xFF, 0xFF, 0xFF, 0xFF]
        let image = try PVRZ.decode(try Self.pvrz(Self.pvr(format: 7, width: 4, height: 4, data: block)))
        #expect(image.pixel(x: 0, y: 0) == [0, 0, 0, 0])
    }

    @Test func decodesBC3AlphaAndClipsOddSizes() throws {
        // Alpha a0=255, a1=0 (8-value mode); index 1 (a1) for pixel 0, index 0 for the rest.
        // Colour: c0 = white, all indices 0.
        let alpha: [UInt8] = [255, 0, 0b001, 0, 0, 0, 0, 0]
        let color: [UInt8] = [0xFF, 0xFF, 0x00, 0x00, 0, 0, 0, 0]
        let image = try PVRZ.decode(try Self.pvrz(Self.pvr(format: 11, width: 3, height: 2, data: alpha + color)))
        #expect(image.width == 3 && image.height == 2)
        #expect(image.pixel(x: 0, y: 0) == [255, 255, 255, 0])
        #expect(image.pixel(x: 1, y: 0) == [255, 255, 255, 255])
    }

    @Test func decodesUncompressedRGBA() throws {
        let image = try PVRZ.decode(try Self.pvrz(Self.pvr(format: PVRZ.rgba8888, width: 1, height: 1, data: [1, 2, 3, 4])))
        #expect(image.pixel(x: 0, y: 0) == [1, 2, 3, 4])
    }

    @Test func rejectsBadFiles() throws {
        #expect(throws: FormatError.self) { try PVRZ.decode(try Self.pvrz(Self.pvr(format: 3, width: 4, height: 4, data: []))) }
        #expect(throws: FormatError.self) { try PVRZ.decode(try Self.pvrz(Self.pvr(format: 7, width: 8, height: 8, data: [0]))) }
        #expect(throws: FormatError.self) { try PVRZ.decode(try Self.pvrz(Array(repeating: 0, count: 52))) }
        #expect(throws: FormatError.self) { try PVRZ.decode([1, 2]) }
    }

    @Test(.enabled(if: Game.pstee.isInstalled, Game.pstee.skipReason))
    func pstPagesDecode() throws {
        // A spread of real pages (all 1,676 is slow in a debug build; icons cover the rest).
        let rm = try ResourceManager(installRoot: try #require(Game.pstee.installURL))
        let names = rm.names(of: .pvrz)
        #expect(names.count > 1000)
        for name in stride(from: 0, to: names.count, by: 40).map({ names[$0] }) {
            let image = try PVRZ.decode(try #require(try rm.data(name, .pvrz)))
            #expect(!image.isEmpty, "\(name)")
        }
    }
}
