/// Reads the shared feature-block (EFF V1) table of an ITM or SPL. Each user (the equipping or
/// casting set, and each ability) refers to it by index and count.
/// https://gibberlings3.github.io/iesdp/file_formats/ie_formats/itm_v1.htm#featureBlock
enum FeatureBlocks {
    struct Use {
        let index: Int
        let count: Int
        let label: String
    }

    /// Returns the effects for each use, in order. Every index+count must fit in the table, and
    /// the table (sized by the largest index+count of the uses that have effects) must fit in
    /// the file; a use with no effects may hold any index.
    static func read(_ r: ByteReader, tableOffset: Int, uses: [Use], format: String) throws -> [[Effect]] {
        let size = EffectVersion.v1.size
        let tableCount = uses.filter { $0.count > 0 }.map { $0.index + $0.count }.max() ?? 0
        guard tableCount > 0 else { return uses.map { _ in [] } }
        try r.checkRegion(offset: tableOffset, count: tableCount, size: size, field: "feature blocks")
        return try uses.map { use in
            try (0 ..< use.count).map { i in
                let start = tableOffset + (use.index + i) * size
                return try Effect(version: .v1, raw: Array(try r.slice(offset: start, count: size, field: use.label)))
            }
        }
    }
}

/// Checks the signature and version of an 8-byte ITM/SPL header prefix.
func checkSignature(_ raw: [UInt8], signature: String, version: String, format: String) throws {
    let foundSignature = fixedText(raw[0 ..< 4])
    guard raw[0 ..< 4].elementsEqual(signature.utf8) else {
        throw FormatError.badSignature(format: format, found: foundSignature)
    }
    guard raw[4 ..< 8].elementsEqual(version.utf8) else {
        throw FormatError.unsupportedVersion(format: format, found: fixedText(raw[4 ..< 8]))
    }
}

/// A strref that's set (not `0xFFFFFFFF`, and not 0, which is "<NO TEXT>" in every TLK).
func validStrRef(_ s: StrRef) -> StrRef? { s == TLK.noString || s == 0 ? nil : s }
