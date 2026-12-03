@testable import EEditorCore

/// A CRE embedded in a fixture save's GAM, located without the GAM parser (milestone 4) by
/// reading the NPC tables directly. IESDP GAM V2.0: party at 0x20/0x24, non-party at
/// 0x30/0x34; each NPC struct is 0x160 bytes with the CRE offset/size at +4/+8.
struct EmbeddedCRE: CustomStringConvertible {
    let fixture: Fixture
    let inParty: Bool
    let index: Int
    let bytes: [UInt8]

    var description: String { "\(fixture.rawValue) \(inParty ? "party" : "non-party") #\(index)" }
}

extension Fixture {
    func embeddedCREs() throws -> [EmbeddedCRE] {
        let gam = try read("BALDUR.gam")
        var r = ByteReader(gam, format: "GAM (test helper)")
        var result: [EmbeddedCRE] = []
        for (inParty, tableField) in [(true, 0x20), (false, 0x30)] {
            try r.seek(to: tableField)
            let tableOffset = Int(try r.u32())
            let count = Int(try r.u32())
            try r.checkRegion(offset: tableOffset, count: count, size: 0x160, field: "NPC table")
            for i in 0 ..< count {
                try r.seek(to: tableOffset + i * 0x160 + 4)
                let creOffset = Int(try r.u32())
                let creSize = Int(try r.u32())
                let bytes = Array(try r.slice(offset: creOffset, count: creSize, field: "CRE \(i)"))
                result.append(EmbeddedCRE(fixture: self, inParty: inParty, index: i, bytes: bytes))
            }
        }
        return result
    }

    func partyCRE(_ index: Int) throws -> CRE {
        let embedded = try embeddedCREs().filter(\.inParty)
        return try CRE(bytes: embedded[index].bytes)
    }
}
