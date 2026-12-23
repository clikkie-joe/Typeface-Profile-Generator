import CoreText
import Foundation
import Security

enum ExtractionOrigin: Hashable {
    case none
    case mobileConfig
    case collection
}

struct FontInfo: Identifiable, Hashable {
    let id = UUID()
    let url: URL
    let fileName: String
    let fileSize: Int64
    let familyName: String
    let subfamilyName: String
    let fullName: String
    let postScriptName: String
    let version: String?
    let manufacturer: String?
    let isItalic: Bool
    let weightClass: Int
    let extractionOrigin: ExtractionOrigin
    let sourceLabel: String

    var isExtractable: Bool {
        extractionOrigin != .none
    }

    var formatExtension: String {
        url.pathExtension.lowercased()
    }
}

struct SkippedFont: Identifiable, Hashable {
    let id = UUID()
    let fileName: String
    let reason: String
}

struct FontBookFamily: Identifiable, Hashable {
    let id: String
    let familyName: String
    let previewPostScriptName: String?
    let staticURLs: [URL]
    let variableCount: Int

    var isVariableOnly: Bool { staticURLs.isEmpty && variableCount > 0 }
    var staticCount: Int { staticURLs.count }
}

enum FontInspector {
    private struct Candidate {
        let url: URL
        let extractionOrigin: ExtractionOrigin
        let sourceLabel: String
    }

    private static let fontExtensions: Set<String> = ["ttf", "otf", "ttc", "otc"]

    static func scanFontBook() -> [FontBookFamily] {
        let fm = FileManager.default
        let searchRoots = [
            fm.homeDirectoryForCurrentUser.appendingPathComponent("Library/Fonts", isDirectory: true),
            URL(fileURLWithPath: "/Library/Fonts", isDirectory: true),
        ]

        struct Bucket {
            var displayName: String
            var preferredPS: String?
            var fallbackPS: String?
            var staticURLs: [URL] = []
            var seenStaticPaths: Set<String> = []
            var variableCount: Int = 0
        }

        var buckets: [String: Bucket] = [:]
        var seenFilePaths: Set<String> = []

        for root in searchRoots {
            guard fm.fileExists(atPath: root.path),
                  let enumerator = fm.enumerator(
                      at: root,
                      includingPropertiesForKeys: [.isRegularFileKey, .isDirectoryKey],
                      options: [.skipsHiddenFiles]
                  ) else { continue }

            for case let fileURL as URL in enumerator {
                if fileURL.lastPathComponent == "__MACOSX" {
                    enumerator.skipDescendants()
                    continue
                }
                if fileURL.pathComponents.contains("__MACOSX") { continue }
                let ext = fileURL.pathExtension.lowercased()
                guard fontExtensions.contains(ext) else { continue }

                let stdPath = fileURL.standardizedFileURL.path
                guard seenFilePaths.insert(stdPath).inserted else { continue }

                guard let data = try? Data(contentsOf: fileURL, options: .mappedIfSafe),
                      data.count >= 12 else { continue }

                let magic = readUInt32(data, offset: 0)
                var faces: [(family: String, psName: String?, isVariable: Bool, isRegularLike: Bool)] = []

                if magic == 0x74746366, data.count >= 16 {
                    let numFonts = Int(readUInt32(data, offset: 8))
                    if numFonts > 0 && data.count >= 12 + numFonts * 4 {
                        for idx in 0..<numFonts {
                            let faceOff = Int(readUInt32(data, offset: 12 + idx * 4))
                            if let face = peekSFNTFace(data: data, faceOffset: faceOff) {
                                faces.append(face)
                            }
                        }
                    }
                } else if let face = peekSFNTFace(data: data, faceOffset: 0) {
                    faces.append(face)
                }

                for face in faces {
                    let key = face.family.lowercased()
                    var bucket = buckets[key] ?? Bucket(displayName: face.family)
                    if let ps = face.psName, !ps.isEmpty {
                        if bucket.fallbackPS == nil {
                            bucket.fallbackPS = ps
                        }
                        if face.isRegularLike && bucket.preferredPS == nil {
                            bucket.preferredPS = ps
                        }
                    }
                    if face.isVariable {
                        bucket.variableCount += 1
                    } else if bucket.seenStaticPaths.insert(stdPath).inserted {
                        bucket.staticURLs.append(fileURL)
                    }
                    buckets[key] = bucket
                }
            }
        }

        return buckets.map { key, bucket in
            FontBookFamily(
                id: key,
                familyName: bucket.displayName,
                previewPostScriptName: bucket.preferredPS ?? bucket.fallbackPS,
                staticURLs: bucket.staticURLs,
                variableCount: bucket.variableCount
            )
        }
        .sorted { $0.familyName.localizedStandardCompare($1.familyName) == .orderedAscending }
    }

    private static func peekSFNTFace(data: Data, faceOffset: Int) -> (family: String, psName: String?, isVariable: Bool, isRegularLike: Bool)? {
        guard faceOffset >= 0, faceOffset + 12 <= data.count else { return nil }
        let sfntVersion = readUInt32(data, offset: faceOffset)
        guard sfntVersion == 0x00010000 || sfntVersion == 0x4F54544F || sfntVersion == 0x74727565 else {
            return nil
        }
        let numTables = Int(readUInt16(data, offset: faceOffset + 4))
        guard numTables > 0, faceOffset + 12 + numTables * 16 <= data.count else { return nil }

        var isVariable = false
        var nameTbl: (offset: Int, length: Int)?

        for t in 0..<numTables {
            let recOff = faceOffset + 12 + t * 16
            guard let tag = String(bytes: data[recOff..<(recOff + 4)], encoding: .ascii) else { continue }
            if tag == "fvar" {
                isVariable = true
            } else if tag == "name" {
                let tblOffset = Int(readUInt32(data, offset: recOff + 8))
                let tblLength = Int(readUInt32(data, offset: recOff + 12))
                if tblOffset >= 0 && tblLength >= 0 && tblOffset + tblLength <= data.count {
                    nameTbl = (tblOffset, tblLength)
                }
            }
        }

        guard let nt = nameTbl else { return nil }
        let names = parseNameTable(data: data, offset: nt.offset, length: nt.length)
        guard let rawFamily = (names[16] ?? names[1])?.trimmingCharacters(in: .whitespacesAndNewlines),
              !rawFamily.isEmpty else { return nil }
        let psName = names[6]?.trimmingCharacters(in: .whitespacesAndNewlines)
        let sub = (names[17] ?? names[2] ?? "").trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let isItalic = sub.contains("italic") || sub.contains("oblique")
        let isRegularLike = !isItalic && (sub == "regular" || sub == "book" || sub == "normal" || sub == "roman" || sub.isEmpty)
        return (rawFamily, psName, isVariable, isRegularLike)
    }

    static func inspect(urls: [URL]) -> (valid: [FontInfo], skipped: [SkippedFont]) {
        var candidates: [Candidate] = []
        var skipped: [SkippedFont] = []
        let fm = FileManager.default

        for url in urls {
            var isDir: ObjCBool = false
            if fm.fileExists(atPath: url.path, isDirectory: &isDir), isDir.boolValue {
                collectFolder(url, extractionOrigin: .none, rootLabel: nil, into: &candidates)
            } else {
                let ext = url.pathExtension.lowercased()
                if ext == "zip" {
                    if let extractedDir = extractZip(url) {
                        collectFolder(extractedDir, extractionOrigin: .none, rootLabel: url.lastPathComponent, into: &candidates)
                    } else {
                        skipped.append(SkippedFont(fileName: url.lastPathComponent, reason: "Unable to extract archive"))
                    }
                } else if ext == "mobileconfig" {
                    extractMobileConfig(url, into: &candidates, skipped: &skipped)
                } else if fontExtensions.contains(ext) {
                    candidates.append(Candidate(
                        url: url,
                        extractionOrigin: .none,
                        sourceLabel: url.deletingLastPathComponent().lastPathComponent
                    ))
                }
            }
        }

        // Deduplicate by standardized path
        var seen = Set<String>()
        let uniqueCandidates = candidates.filter { seen.insert($0.url.standardizedFileURL.path).inserted }

        var valid: [FontInfo] = []

        for item in uniqueCandidates {
            if isCollectionFile(url: item.url) {
                let split = splitCollection(url: item.url, parentOrigin: item.extractionOrigin, sourceLabel: item.sourceLabel)
                valid.append(contentsOf: split.valid)
                skipped.append(contentsOf: split.skipped)
            } else {
                switch inspectSingleFile(url: item.url, extractionOrigin: item.extractionOrigin, sourceLabel: item.sourceLabel) {
                case .success(let info):
                    valid.append(info)
                case .failure(let err):
                    skipped.append(SkippedFont(fileName: item.url.lastPathComponent, reason: err.reason))
                }
            }
        }

        return (valid, skipped)
    }

    private static func isCollectionFile(url: URL) -> Bool {
        let ext = url.pathExtension.lowercased()
        if ext == "ttc" || ext == "otc" { return true }
        guard let handle = try? FileHandle(forReadingFrom: url) else { return false }
        defer { try? handle.close() }
        let header = handle.readData(ofLength: 4)
        guard header.count == 4 else { return false }
        return readUInt32(header, offset: 0) == 0x74746366
    }

    private static func splitCollection(url: URL, parentOrigin: ExtractionOrigin, sourceLabel: String) -> (valid: [FontInfo], skipped: [SkippedFont]) {
        guard let data = try? Data(contentsOf: url, options: .mappedIfSafe), data.count >= 16 else {
            return ([], [SkippedFont(fileName: url.lastPathComponent, reason: "Unable to read font collection")])
        }

        guard readUInt32(data, offset: 0) == 0x74746366 else {
            return ([], [SkippedFont(fileName: url.lastPathComponent, reason: "Not a valid TrueType/OpenType collection")])
        }

        let numFonts = Int(readUInt32(data, offset: 8))
        guard numFonts > 0, data.count >= 12 + numFonts * 4 else {
            return ([], [SkippedFont(fileName: url.lastPathComponent, reason: "Corrupted collection header")])
        }

        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("TypefaceProfileTTC-\(UUID().uuidString)", isDirectory: true)
        guard (try? FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)) != nil else {
            return ([], [SkippedFont(fileName: url.lastPathComponent, reason: "Unable to create temporary directory")])
        }

        let faceOrigin: ExtractionOrigin = (parentOrigin == .mobileConfig) ? .mobileConfig : .collection
        let collectionLabel = (parentOrigin == .mobileConfig) ? sourceLabel : url.lastPathComponent
        let collectionStem = url.deletingPathExtension().lastPathComponent

        var valid: [FontInfo] = []
        var skipped: [SkippedFont] = []

        for idx in 0..<numFonts {
            let faceOffset = Int(readUInt32(data, offset: 12 + idx * 4))
            guard faceOffset >= 0, faceOffset + 12 <= data.count else {
                skipped.append(SkippedFont(fileName: "\(url.lastPathComponent) (face \(idx + 1))", reason: "Invalid font offset"))
                continue
            }

            let sfntVersion = readUInt32(data, offset: faceOffset)
            guard sfntVersion == 0x00010000 || sfntVersion == 0x4F54544F || sfntVersion == 0x74727565 else {
                skipped.append(SkippedFont(fileName: "\(url.lastPathComponent) (face \(idx + 1))", reason: "Not a valid TrueType/OpenType font"))
                continue
            }

            let numTables = Int(readUInt16(data, offset: faceOffset + 4))
            guard numTables > 0, faceOffset + 12 + numTables * 16 <= data.count else {
                skipped.append(SkippedFont(fileName: "\(url.lastPathComponent) (face \(idx + 1))", reason: "Corrupted SFNT table directory"))
                continue
            }

            struct RawRecord {
                let tagBytes: Data
                let tag: String
                let offset: Int
                let length: Int
            }

            var records: [RawRecord] = []
            var hasFvar = false
            var psNameFromFace: String?

            for t in 0..<numTables {
                let recOff = faceOffset + 12 + t * 16
                let tagBytes = Data(data[recOff..<(recOff + 4)])
                let tag = String(bytes: tagBytes, encoding: .ascii) ?? ""
                let tblOffset = Int(readUInt32(data, offset: recOff + 8))
                let tblLength = Int(readUInt32(data, offset: recOff + 12))
                guard tblOffset >= 0, tblLength >= 0, tblOffset + tblLength <= data.count else {
                    continue
                }
                if tag == "fvar" { hasFvar = true }
                if tag == "name" {
                    let names = parseNameTable(data: data, offset: tblOffset, length: tblLength)
                    psNameFromFace = names[6]?.trimmingCharacters(in: .whitespacesAndNewlines)
                }
                records.append(RawRecord(tagBytes: tagBytes, tag: tag, offset: tblOffset, length: tblLength))
            }

            let baseStem = (psNameFromFace?.isEmpty == false ? psNameFromFace! : "\(collectionStem)-\(idx + 1)")
                .replacingOccurrences(of: "/", with: "-")
                .replacingOccurrences(of: ":", with: "-")
            let ext = (sfntVersion == 0x4F54544F) ? "otf" : "ttf"
            let faceFileName = "\(baseStem).\(ext)"

            if hasFvar {
                skipped.append(SkippedFont(fileName: faceFileName, reason: "Variable font is not supported"))
                continue
            }

            guard records.count == numTables else {
                skipped.append(SkippedFont(fileName: faceFileName, reason: "Corrupted table bounds"))
                continue
            }

            records.sort { $0.tag < $1.tag }

            // Compute SFNT header fields
            var entrySelector = 0
            var power = 1
            while power * 2 <= numTables {
                power *= 2
                entrySelector += 1
            }
            let searchRange = power * 16
            let rangeShift = numTables * 16 - searchRange

            let dirSize = 12 + numTables * 16
            var outData = Data(count: dirSize)
            writeUInt32(&outData, offset: 0, value: sfntVersion)
            writeUInt16(&outData, offset: 4, value: UInt16(numTables))
            writeUInt16(&outData, offset: 6, value: UInt16(searchRange))
            writeUInt16(&outData, offset: 8, value: UInt16(entrySelector))
            writeUInt16(&outData, offset: 10, value: UInt16(rangeShift))

            var headNewOffset: Int?
            var dirEntries: [(tagBytes: Data, checkSum: UInt32, offset: UInt32, length: UInt32)] = []

            for rec in records {
                let newOffset = outData.count
                var tableBytes = Data(data[rec.offset..<(rec.offset + rec.length)])
                if rec.tag == "head", tableBytes.count >= 12 {
                    tableBytes[8] = 0
                    tableBytes[9] = 0
                    tableBytes[10] = 0
                    tableBytes[11] = 0
                    headNewOffset = newOffset
                }
                let checkSum = sfntCheckSum(tableBytes)
                outData.append(tableBytes)
                let pad = (4 - (tableBytes.count % 4)) % 4
                if pad > 0 {
                    outData.append(Data(count: pad))
                }
                dirEntries.append((rec.tagBytes, checkSum, UInt32(newOffset), UInt32(rec.length)))
            }

            for (i, entry) in dirEntries.enumerated() {
                let pos = 12 + i * 16
                outData.replaceSubrange(pos..<(pos + 4), with: entry.tagBytes)
                writeUInt32(&outData, offset: pos + 4, value: entry.checkSum)
                writeUInt32(&outData, offset: pos + 8, value: entry.offset)
                writeUInt32(&outData, offset: pos + 12, value: entry.length)
            }

            if let headOff = headNewOffset, headOff + 12 <= outData.count {
                let wholeSum = sfntCheckSum(outData)
                let adj = UInt32(0xB1B0AFBA) &- wholeSum
                writeUInt32(&outData, offset: headOff + 8, value: adj)
            }

            let slotDir = tempDir.appendingPathComponent("\(idx)", isDirectory: true)
            guard (try? FileManager.default.createDirectory(at: slotDir, withIntermediateDirectories: true)) != nil else {
                continue
            }
            let outURL = slotDir.appendingPathComponent(faceFileName)
            do {
                try outData.write(to: outURL)
            } catch {
                skipped.append(SkippedFont(fileName: faceFileName, reason: "Failed to write split font"))
                continue
            }

            switch inspectSingleFile(url: outURL, extractionOrigin: faceOrigin, sourceLabel: collectionLabel) {
            case .success(let info):
                valid.append(info)
            case .failure(let err):
                skipped.append(SkippedFont(fileName: faceFileName, reason: err.reason))
            }
        }

        return (valid, skipped)
    }

    private static func collectFolder(_ folderURL: URL, extractionOrigin: ExtractionOrigin, rootLabel: String?, into candidates: inout [Candidate]) {
        let fm = FileManager.default
        guard let enumerator = fm.enumerator(
            at: folderURL,
            includingPropertiesForKeys: [.isRegularFileKey, .isDirectoryKey],
            options: [.skipsHiddenFiles]
        ) else { return }

        for case let fileURL as URL in enumerator {
            if fileURL.lastPathComponent == "__MACOSX" {
                enumerator.skipDescendants()
                continue
            }
            if fileURL.pathComponents.contains("__MACOSX") { continue }

            let ext = fileURL.pathExtension.lowercased()
            if fontExtensions.contains(ext) {
                let parentName = fileURL.deletingLastPathComponent().lastPathComponent
                let label: String
                if let root = rootLabel {
                    label = (fileURL.deletingLastPathComponent().standardizedFileURL == folderURL.standardizedFileURL)
                        ? root
                        : "\(root)/\(parentName)"
                } else {
                    label = parentName
                }
                candidates.append(Candidate(url: fileURL, extractionOrigin: extractionOrigin, sourceLabel: label))
            }
        }
    }

    private static func extractZip(_ zipURL: URL) -> URL? {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("TypefaceProfileZip-\(UUID().uuidString)", isDirectory: true)
        do {
            try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        } catch {
            return nil
        }

        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: "/usr/bin/ditto")
        proc.arguments = ["-xk", zipURL.path, tempDir.path]
        do {
            try proc.run()
            proc.waitUntilExit()
            return proc.terminationStatus == 0 ? tempDir : nil
        } catch {
            return nil
        }
    }

    private static func unwrapCMSData(_ data: Data) -> Data? {
        var decoder: CMSDecoder?
        guard CMSDecoderCreate(&decoder) == errSecSuccess, let dec = decoder else { return nil }
        let updateStatus = data.withUnsafeBytes { rawBuf -> OSStatus in
            guard let base = rawBuf.baseAddress else { return errSecParam }
            return CMSDecoderUpdateMessage(dec, base, rawBuf.count)
        }
        guard updateStatus == errSecSuccess,
              CMSDecoderFinalizeMessage(dec) == errSecSuccess else {
            return nil
        }
        var content: CFData?
        guard CMSDecoderCopyContent(dec, &content) == errSecSuccess,
              let unwrapped = content as Data? else {
            return nil
        }
        return unwrapped
    }

    private static func extractMobileConfig(_ profileURL: URL, into candidates: inout [Candidate], skipped: inout [SkippedFont]) {
        guard let rawData = try? Data(contentsOf: profileURL) else {
            skipped.append(SkippedFont(fileName: profileURL.lastPathComponent, reason: "Unable to read configuration profile"))
            return
        }

        let parsedPlist: [String: Any]?
        if let direct = try? PropertyListSerialization.propertyList(from: rawData, options: [], format: nil) as? [String: Any] {
            parsedPlist = direct
        } else if let unwrapped = unwrapCMSData(rawData),
                  let decoded = try? PropertyListSerialization.propertyList(from: unwrapped, options: [], format: nil) as? [String: Any] {
            parsedPlist = decoded
        } else {
            parsedPlist = nil
        }

        guard let plist = parsedPlist,
              let payloads = plist["PayloadContent"] as? [[String: Any]] else {
            skipped.append(SkippedFont(fileName: profileURL.lastPathComponent, reason: "Unable to read configuration profile"))
            return
        }

        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("TypefaceProfileMC-\(UUID().uuidString)", isDirectory: true)
        guard (try? FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)) != nil else {
            skipped.append(SkippedFont(fileName: profileURL.lastPathComponent, reason: "Unable to read configuration profile"))
            return
        }

        let sourceLabel = profileURL.lastPathComponent
        var foundFontPayload = false
        for (idx, payload) in payloads.enumerated() {
            guard let payloadType = payload["PayloadType"] as? String,
                  payloadType == "com.apple.font",
                  let fontData = payload["Font"] as? Data else {
                continue
            }
            foundFontPayload = true

            let rawName = (payload["Name"] as? String)
                ?? (payload["PayloadDisplayName"] as? String)
                ?? "Font-\(idx + 1)"
            var fileName = rawName
                .trimmingCharacters(in: .whitespacesAndNewlines)
                .replacingOccurrences(of: "/", with: "-")
                .replacingOccurrences(of: ":", with: "-")
            if fileName.isEmpty { fileName = "Font-\(idx + 1)" }

            let ext = (fileName as NSString).pathExtension.lowercased()
            if !fontExtensions.contains(ext) {
                let detectedExt: String
                if fontData.count >= 4 {
                    let magic = readUInt32(fontData, offset: 0)
                    if magic == 0x4F54544F {
                        detectedExt = "otf"
                    } else if magic == 0x74746366 {
                        detectedExt = "ttc"
                    } else {
                        detectedExt = "ttf"
                    }
                } else {
                    detectedExt = "ttf"
                }
                fileName += ".\(detectedExt)"
            }

            let slotDir = tempDir.appendingPathComponent("\(idx)", isDirectory: true)
            guard (try? FileManager.default.createDirectory(at: slotDir, withIntermediateDirectories: true)) != nil else {
                continue
            }
            let outURL = slotDir.appendingPathComponent(fileName)
            if (try? fontData.write(to: outURL)) != nil {
                candidates.append(Candidate(url: outURL, extractionOrigin: .mobileConfig, sourceLabel: sourceLabel))
            }
        }

        if !foundFontPayload {
            skipped.append(SkippedFont(fileName: profileURL.lastPathComponent, reason: "No font payloads found in the profile"))
        }
    }

    private struct InspectError: Error {
        let reason: String
    }

    private static func inspectSingleFile(url: URL, extractionOrigin: ExtractionOrigin, sourceLabel: String) -> Result<FontInfo, InspectError> {
        let ext = url.pathExtension.lowercased()
        let fileName = url.lastPathComponent

        guard fontExtensions.contains(ext) else {
            return .failure(InspectError(reason: "Unsupported file extension (.\(ext))"))
        }

        guard let data = try? Data(contentsOf: url, options: .mappedIfSafe) else {
            return .failure(InspectError(reason: "Unable to read file"))
        }

        guard data.count >= 12 else {
            return .failure(InspectError(reason: "File too small to be a valid font"))
        }

        let sfntVersion = readUInt32(data, offset: 0)
        // 'ttcf' = 0x74746366
        if sfntVersion == 0x74746366 || ext == "ttc" || ext == "otc" {
            return .failure(InspectError(reason: "Font collection is not supported"))
        }

        // 0x00010000 (TTF), 'OTTO' (0x4F54544F), 'true' (0x74727565)
        guard sfntVersion == 0x00010000 || sfntVersion == 0x4F54544F || sfntVersion == 0x74727565 else {
            return .failure(InspectError(reason: "Not a valid TrueType/OpenType font"))
        }

        let numTables = Int(readUInt16(data, offset: 4))
        guard data.count >= 12 + numTables * 16 else {
            return .failure(InspectError(reason: "Corrupted SFNT table directory"))
        }

        var tables: [String: (offset: Int, length: Int)] = [:]
        for i in 0..<numTables {
            let entryOffset = 12 + i * 16
            if let tag = String(bytes: data[entryOffset..<(entryOffset + 4)], encoding: .ascii) {
                let tblOffset = Int(readUInt32(data, offset: entryOffset + 8))
                let tblLength = Int(readUInt32(data, offset: entryOffset + 12))
                tables[tag] = (tblOffset, tblLength)
            }
        }

        if tables["fvar"] != nil {
            return .failure(InspectError(reason: "Variable font is not supported"))
        }

        guard let descriptors = CTFontManagerCreateFontDescriptorsFromURL(url as CFURL) as? [CTFontDescriptor],
              !descriptors.isEmpty else {
            return .failure(InspectError(reason: "Font file is corrupted or unreadable"))
        }

        var names: [UInt16: String] = [:]
        if let nameTbl = tables["name"], nameTbl.offset + nameTbl.length <= data.count {
            names = parseNameTable(data: data, offset: nameTbl.offset, length: nameTbl.length)
        }

        var weightClass = 400
        if let os2 = tables["OS/2"], os2.offset + 6 <= data.count {
            let w = Int(readUInt16(data, offset: os2.offset + 4))
            if w > 0 { weightClass = w }
        }

        var headItalic = false
        if let head = tables["head"], head.offset + 46 <= data.count {
            let macStyle = readUInt16(data, offset: head.offset + 44)
            headItalic = (macStyle & 0x02) != 0
        }

        let fallbackName = url.deletingPathExtension().lastPathComponent
        let family = (names[16] ?? names[1] ?? fallbackName).trimmingCharacters(in: .whitespacesAndNewlines)
        let subfamily = (names[17] ?? names[2] ?? "Regular").trimmingCharacters(in: .whitespacesAndNewlines)
        let fullName = (names[4] ?? "\(family) \(subfamily)").trimmingCharacters(in: .whitespacesAndNewlines)
        let psName = (names[6] ?? fallbackName).trimmingCharacters(in: .whitespacesAndNewlines)
        let version = parseVersion(names[5])

        let rawManufacturer = names[8]?.trimmingCharacters(in: .whitespacesAndNewlines)
        let manufacturer = (rawManufacturer?.isEmpty == false) ? rawManufacturer : nil

        let lowerSub = subfamily.lowercased()
        let lowerFile = fileName.lowercased()
        let isItalic = headItalic || lowerSub.contains("italic") || lowerSub.contains("oblique") || lowerFile.contains("italic")

        let fileSize = Int64(data.count)

        return .success(FontInfo(
            url: url,
            fileName: fileName,
            fileSize: fileSize,
            familyName: family.isEmpty ? fallbackName : family,
            subfamilyName: subfamily.isEmpty ? "Regular" : subfamily,
            fullName: fullName.isEmpty ? fallbackName : fullName,
            postScriptName: psName.isEmpty ? fallbackName : psName,
            version: version,
            manufacturer: manufacturer,
            isItalic: isItalic,
            weightClass: weightClass,
            extractionOrigin: extractionOrigin,
            sourceLabel: sourceLabel
        ))
    }

    private static func parseNameTable(data: Data, offset: Int, length: Int) -> [UInt16: String] {
        guard length >= 6 else { return [:] }
        let count = Int(readUInt16(data, offset: offset + 2))
        let stringOffset = Int(readUInt16(data, offset: offset + 4))
        guard length >= 6 + count * 12 else { return [:] }

        // Score records so Windows English (3,1,1033) > Unicode (0,*,*) > Mac Roman (1,0,0) > other
        var best: [UInt16: (score: Int, value: String)] = [:]

        for i in 0..<count {
            let recOff = offset + 6 + i * 12
            let platformID = readUInt16(data, offset: recOff)
            let encID = readUInt16(data, offset: recOff + 2)
            let langID = readUInt16(data, offset: recOff + 4)
            let nameID = readUInt16(data, offset: recOff + 6)
            let strLen = Int(readUInt16(data, offset: recOff + 8))
            let strOff = Int(readUInt16(data, offset: recOff + 10))

            let absStart = offset + stringOffset + strOff
            let absEnd = absStart + strLen
            guard absStart >= offset, absEnd <= offset + length, absEnd <= data.count, strLen > 0 else {
                continue
            }

            let slice = data[absStart..<absEnd]
            let decoded: String?
            if platformID == 3 || platformID == 0 {
                decoded = String(data: slice, encoding: .utf16BigEndian)
            } else if platformID == 1 && encID == 0 {
                decoded = String(data: slice, encoding: .macOSRoman)
            } else {
                decoded = String(data: slice, encoding: .utf8)
            }

            guard let text = decoded?.trimmingCharacters(in: .controlCharacters), !text.isEmpty else {
                continue
            }

            var score = 1
            if platformID == 3 && encID == 1 && langID == 1033 {
                score = 100
            } else if platformID == 3 && encID == 1 {
                score = 80
            } else if platformID == 0 {
                score = 60
            } else if platformID == 1 && encID == 0 && langID == 0 {
                score = 40
            }

            if let existing = best[nameID] {
                if score > existing.score {
                    best[nameID] = (score, text)
                }
            } else {
                best[nameID] = (score, text)
            }
        }

        return best.mapValues { $0.value }
    }

    private static func parseVersion(_ raw: String?) -> String? {
        guard let raw = raw else { return nil }
        // Match something like 1.015 or 1.3.9
        let pattern = #"\d+\.\d+(?:\.\d+)?"#
        if let range = raw.range(of: pattern, options: .regularExpression) {
            return String(raw[range])
        }
        return nil
    }

    private static func readUInt16(_ data: Data, offset: Int) -> UInt16 {
        UInt16(data[offset]) << 8 | UInt16(data[offset + 1])
    }

    private static func readUInt32(_ data: Data, offset: Int) -> UInt32 {
        (UInt32(data[offset]) << 24)
        | (UInt32(data[offset + 1]) << 16)
        | (UInt32(data[offset + 2]) << 8)
        | UInt32(data[offset + 3])
    }

    private static func writeUInt16(_ data: inout Data, offset: Int, value: UInt16) {
        data[offset] = UInt8((value >> 8) & 0xFF)
        data[offset + 1] = UInt8(value & 0xFF)
    }

    private static func writeUInt32(_ data: inout Data, offset: Int, value: UInt32) {
        data[offset] = UInt8((value >> 24) & 0xFF)
        data[offset + 1] = UInt8((value >> 16) & 0xFF)
        data[offset + 2] = UInt8((value >> 8) & 0xFF)
        data[offset + 3] = UInt8(value & 0xFF)
    }

    private static func sfntCheckSum(_ data: Data) -> UInt32 {
        var sum: UInt32 = 0
        let count = data.count
        var i = 0
        while i < count {
            let b0 = UInt32(data[i])
            let b1 = (i + 1 < count) ? UInt32(data[i + 1]) : 0
            let b2 = (i + 2 < count) ? UInt32(data[i + 2]) : 0
            let b3 = (i + 3 < count) ? UInt32(data[i + 3]) : 0
            let word = (b0 << 24) | (b1 << 16) | (b2 << 8) | b3
            sum = sum &+ word
            i += 4
        }
        return sum
    }
}
