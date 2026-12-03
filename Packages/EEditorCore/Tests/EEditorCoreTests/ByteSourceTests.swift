import Foundation
import Testing
@testable import EEditorCore

@Suite("Byte sources and resource types")
struct ByteSourceTests {
    @Test func memoryAndSubrangeReads() throws {
        let base = MemorySource(Array(0 ..< 100), name: "mem")
        #expect(try base.read(offset: 10, count: 3) == [10, 11, 12])
        let sub = try SubrangeSource(base: base, offset: 50, size: 10, name: "sub")
        #expect(try sub.read(offset: 0, count: 2) == [50, 51])
        #expect(try sub.read(offset: 8, count: 2) == [58, 59])
        #expect(throws: FormatError.self) { try sub.read(offset: 9, count: 2) }
        #expect(throws: FormatError.self) { try SubrangeSource(base: base, offset: 95, size: 10, name: "bad") }
        #expect(throws: FormatError.self) { try base.read(offset: Int.max, count: 1) }
    }

    @Test func fileSourceReadsRegions() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("EEditorCoreTests-\(UUID().uuidString).bin")
        defer { try? FileManager.default.removeItem(at: url) }
        try Data((0 ..< 200).map { UInt8($0) }).write(to: url)

        let source = try FileSource(url: url)
        #expect(source.size == 200)
        #expect(try source.read(offset: 198, count: 2) == [198, 199])
        #expect(try source.read(offset: 0, count: 0) == [])
        #expect(throws: FormatError.self) { try source.read(offset: 199, count: 2) }
    }

    @Test func fileSourceMissingFileThrows() {
        #expect(throws: (any Error).self) { try FileSource(url: URL(fileURLWithPath: "/nonexistent/x.bif")) }
    }

    @Test func resourceTypeExtensions() {
        #expect(ResourceType.twoDA.fileExtension == "2da")
        #expect(ResourceType(extension: "ITM") == .itm)
        #expect(ResourceType(extension: "wav") == .wav)
        #expect(ResourceType(extension: "xyz") == nil)
        #expect(ResourceType(rawValue: 0x1234).fileExtension == nil)
        #expect(ResourceType.cre.description == "CRE")
        #expect(ResourceType(rawValue: 0x1234).description == "0x1234")
    }
}
