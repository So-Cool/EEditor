import Testing
@testable import EEditorCore

@Suite("BMP")
struct BMPTests {
    static func bmp(width: Int, height: Int, bpp: Int, colorsUsed: UInt32 = 0, palette: [[UInt8]] = [], rows: [[UInt8]]) -> [UInt8] {
        let paletteBytes: [UInt8] = palette.flatMap { (c: [UInt8]) -> [UInt8] in [c[2], c[1], c[0], 0] }
        let rowSize = (width * bpp + 31) / 32 * 4
        let dataOffset = 14 + 40 + paletteBytes.count
        var w = ByteWriter()
        w.bytes(Array("BM".utf8)); w.u32(UInt32(dataOffset + rowSize * height)); w.u32(0); w.u32(UInt32(dataOffset))
        w.u32(40); w.i32(Int32(width)); w.i32(Int32(height)); w.u16(1); w.u16(UInt16(bpp)); w.u32(0)
        w.u32(0); w.u32(0); w.u32(0); w.u32(colorsUsed); w.u32(0)
        w.bytes(paletteBytes)
        for row in rows {
            let padding = [UInt8](repeating: 0, count: rowSize - row.count)
            w.bytes(row + padding)
        }
        return w.bytes
    }

    @Test func decodes24BitWithTheGamesColourCountQuirk() throws {
        // Bottom-up: the first stored row is the bottom one. BGR order.
        let bytes = Self.bmp(width: 2, height: 2, bpp: 24, colorsUsed: 16_777_216,
                             rows: [[0, 0, 255, 0, 255, 0], [255, 0, 0, 255, 255, 255]])
        let image = try BMP.decode(bytes)
        #expect(image.pixel(x: 0, y: 1) == [255, 0, 0, 255])
        #expect(image.pixel(x: 1, y: 1) == [0, 255, 0, 255])
        #expect(image.pixel(x: 0, y: 0) == [0, 0, 255, 255])
        #expect(image.pixel(x: 1, y: 0) == [255, 255, 255, 255])
    }

    @Test func decodesPaletted() throws {
        let palette: [[UInt8]] = [[10, 20, 30], [200, 100, 50]]
        let eight = try BMP.decode(Self.bmp(width: 2, height: 1, bpp: 8, colorsUsed: 2, palette: palette, rows: [[1, 0]]))
        #expect(eight.pixel(x: 0, y: 0) == [200, 100, 50, 255])
        let four = try BMP.decode(Self.bmp(width: 3, height: 1, bpp: 4, colorsUsed: 2, palette: palette, rows: [[0x10, 0x10]]))
        #expect(four.pixel(x: 0, y: 0) == [200, 100, 50, 255])
        #expect(four.pixel(x: 1, y: 0) == [10, 20, 30, 255])
    }

    @Test func rejectsBadFiles() throws {
        #expect(throws: FormatError.self) { try BMP.decode(Array("XX".utf8) + [UInt8](repeating: 0, count: 60)) }
        var truncated = Self.bmp(width: 4, height: 4, bpp: 24, rows: Array(repeating: Array(repeating: 1, count: 12), count: 4))
        truncated.removeLast(20)
        #expect(throws: FormatError.self) { try BMP.decode(truncated) }
        var compressed = Self.bmp(width: 1, height: 1, bpp: 8, palette: [[0, 0, 0]], rows: [[0]])
        compressed.setU32(1, at: 30) // BI_RLE8
        #expect(throws: FormatError.self) { try BMP.decode(compressed) }
    }

    @Test("Save portraits and screenshots decode", arguments: Fixture.allCases)
    func fixtureImages(_ fixture: Fixture) throws {
        let save = try SaveGame(at: fixture.directory)
        for url in save.portraitURLs + [save.screenshotURL].compactMap({ $0 }) {
            let image = try BMP.decode(try fixture.read(url.lastPathComponent))
            #expect(image.width >= 32 && image.height >= 32, "\(url.lastPathComponent)")
        }
    }
}
