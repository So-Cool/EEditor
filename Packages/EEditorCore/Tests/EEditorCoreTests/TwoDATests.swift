import Testing
@testable import EEditorCore

@Suite("2DA")
struct TwoDATests {
    /// The sample from the IESDP 2DA page.
    static let iesdpSample = """
        2DA V1.0
        1234
        NAME VALUE WEIGHT
        A alpha
        B
        C beta 2345 123
        """

    @Test func parsesIESDPSample() throws {
        let t = try TwoDA(text: Self.iesdpSample)
        #expect(t.defaultValue == "1234")
        #expect(t.columns == ["NAME", "VALUE", "WEIGHT"])
        #expect(t.rowLabels == ["A", "B", "C"])
        #expect(t.value(row: "A", column: "NAME") == "alpha")
        #expect(t.value(row: "A", column: "VALUE") == "1234")
        #expect(t.value(row: "B", column: "WEIGHT") == "1234")
        #expect(t.value(row: "C", column: "VALUE") == "2345")
        #expect(t.int(row: "C", column: "WEIGHT") == 123)
    }

    @Test func lookupsAreCaseInsensitiveAndMissingKeysGiveNil() throws {
        let t = try TwoDA(text: Self.iesdpSample)
        #expect(t.value(row: "c", column: "value") == "2345")
        #expect(t.value(row: "D", column: "VALUE") == nil)
        #expect(t.value(row: "A", column: "COLOUR") == nil)
        #expect(t.value(rowIndex: 9, columnIndex: 0) == nil)
    }

    @Test func extraCellsAreKept() throws {
        let t = try TwoDA(text: "2DA V1.0\n*\nX Y\nROW 1 2 3\n")
        #expect(t.rows[0].values == ["1", "2", "3"])
        #expect(t.value(rowIndex: 0, columnIndex: 2) == "3")
    }

    @Test func handlesCRLFTabsBlankLinesAndIndentedSignature() throws {
        let text = "  2DA   V1.0\r\n0\r\n\r\n\tLEVEL\tHP\r\nFIGHTER\t1\t10\r\n\r\nMAGE 1 4\r\n"
        let t = try TwoDA(text: text)
        #expect(t.columns == ["LEVEL", "HP"])
        #expect(t.rowLabels == ["FIGHTER", "MAGE"])
        #expect(t.int(row: "mage", column: "hp") == 4)
    }

    @Test func blankDefaultLine() throws {
        let t = try TwoDA(text: "2DA V1.0\n\nA B\nR 1\n")
        #expect(t.defaultValue == "")
        #expect(t.value(row: "R", column: "B") == "")
    }

    @Test func parsesHexAndSignedInts() {
        #expect(TwoDA.parseInt("0x4000") == 0x4000)
        #expect(TwoDA.parseInt("-5") == -5)
        #expect(TwoDA.parseInt("+7") == 7)
        #expect(TwoDA.parseInt("-0x10") == -16)
        #expect(TwoDA.parseInt("*") == nil)
        #expect(TwoDA.parseInt("12a") == nil)
    }

    @Test func decryptsEncryptedFiles() throws {
        let plain = Array(Self.iesdpSample.utf8)
        let encrypted: [UInt8] = [0xFF, 0xFF] + plain.enumerated().map { $0.element ^ TwoDA.xorKey[$0.offset % 64] }
        let t = try TwoDA(bytes: encrypted)
        #expect(t.value(row: "C", column: "NAME") == "beta")
    }

    @Test func rejectsMissingSignatureOrHeader() throws {
        #expect(throws: FormatError.malformedText(format: TwoDA.format, line: 1, reason: "missing '2DA V1.0' signature")) {
            try TwoDA(text: "NAME VALUE\nA 1\n")
        }
        #expect(throws: FormatError.malformedText(format: TwoDA.format, line: 3, reason: "missing column header line")) {
            try TwoDA(text: "2DA V1.0\n0\n")
        }
        #expect(throws: FormatError.self) { try TwoDA(bytes: []) }
    }
}
