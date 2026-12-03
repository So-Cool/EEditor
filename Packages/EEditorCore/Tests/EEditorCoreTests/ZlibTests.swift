import Testing
@testable import EEditorCore

@Suite("zlib")
struct ZlibTests {
    static let text = Array(String(repeating: "AREA V1.0 Unedited Edward was here. ", count: 200).utf8)

    @Test func roundTripsAtLevel9() throws {
        let compressed = try Zlib.deflate(Self.text)
        #expect(Array(compressed.prefix(2)) == [0x78, 0xDA])
        #expect(compressed.count < Self.text.count)
        #expect(try Zlib.inflate(compressed, expectedSize: Self.text.count) == Self.text)
    }

    @Test func emptyInput() throws {
        let compressed = try Zlib.deflate([])
        #expect(try Zlib.inflate(compressed, expectedSize: 0) == [])
    }

    @Test func sizeMismatchesAreErrors() throws {
        let compressed = try Zlib.deflate(Self.text)
        #expect(throws: FormatError.self) { try Zlib.inflate(compressed, expectedSize: Self.text.count - 1) }
        #expect(throws: FormatError.self) { try Zlib.inflate(compressed, expectedSize: Self.text.count + 1) }
    }

    @Test func corruptStreamIsAnError() throws {
        var compressed = try Zlib.deflate(Self.text)
        compressed[compressed.count / 2] ^= 0xFF
        #expect(throws: FormatError.self) { try Zlib.inflate(compressed, expectedSize: Self.text.count) }
        #expect(throws: FormatError.self) { try Zlib.inflate([1, 2, 3], expectedSize: 10) }
    }
}
