import Foundation

enum SplitMode: String, CaseIterable, Identifiable {
    case single = "Single Profile"
    case uprightItalic = "Split Upright / Italic"
    case maxSize = "Split by Max Size"

    var id: String { rawValue }
}

enum OrganizationMode: String, CaseIterable, Identifiable {
    case appName = "Typeface Profile Generator"
    case fontMaker = "Font's Original Maker"
    case empty = "Empty"

    var id: String { rawValue }
}

struct PlannedProfile: Identifiable {
    let id = UUID()
    let fileName: String
    let displayName: String
    let description: String
    let fonts: [FontInfo]
    let estimatedBytes: Int64

    var estimatedMiB: Double {
        Double(estimatedBytes) / (1024.0 * 1024.0)
    }
}

final class ProfileGroup: ObservableObject, Identifiable {
    let id = UUID()
    let title: String
    @Published var fonts: [FontInfo]
    @Published var profileName: String
    @Published var profileDescription: String
    @Published var splitMode: SplitMode = .single
    @Published var maxSizeMiB: Int = 200
    @Published var organizationMode: OrganizationMode {
        didSet {
            UserDefaults.standard.set(organizationMode.rawValue, forKey: "defaultOrganizationMode")
        }
    }
    @Published var showFontsList: Bool = false

    init(fonts: [FontInfo]) {
        let sorted = Self.sortFonts(fonts)
        self.fonts = sorted

        if let savedRaw = UserDefaults.standard.string(forKey: "defaultOrganizationMode"),
           let savedMode = OrganizationMode(rawValue: savedRaw) {
            let makers = Set(sorted.compactMap { $0.manufacturer })
            let hasCommonMaker = (makers.count == 1 && sorted.allSatisfy { $0.manufacturer != nil })
            self.organizationMode = (savedMode == .fontMaker && !hasCommonMaker) ? .appName : savedMode
        } else {
            self.organizationMode = .appName
        }

        let families = Self.uniqueOrdered(sorted.map { $0.familyName })
        if families.count == 1 {
            let fam = families[0]
            self.title = fam
            if let ver = sorted.compactMap({ $0.version }).first {
                self.profileName = "\(fam) \(ver)"
            } else {
                self.profileName = fam
            }
            self.profileDescription = Self.uniqueOrdered(sorted.map { $0.subfamilyName }).joined(separator: ", ")
        } else {
            self.title = families.count == 2 ? families.joined(separator: ", ") : "Multiple Fonts (\(families.count) families)"
            self.profileName = self.title
            let grouped = Dictionary(grouping: sorted, by: { $0.familyName })
            let parts = families.map { fam -> String in
                let subs = Self.uniqueOrdered((grouped[fam] ?? []).map { $0.subfamilyName }).joined(separator: ", ")
                return "\(fam) (\(subs))"
            }
            self.profileDescription = parts.joined(separator: ", ")
        }
    }

    var commonManufacturer: String? {
        let makers = Set(fonts.compactMap { $0.manufacturer })
        guard makers.count == 1, fonts.allSatisfy({ $0.manufacturer != nil }) else {
            return nil
        }
        return makers.first
    }

    var hasUprightAndItalic: Bool {
        let hasItalic = fonts.contains { $0.isItalic }
        let hasUpright = fonts.contains { !$0.isItalic }
        return hasItalic && hasUpright
    }

    var singleProfileEstimatedMiB: Double {
        Double(Self.estimateProfileBytes(fonts: fonts)) / (1024.0 * 1024.0)
    }

    var maxSizeDisabledReason: String? {
        if singleProfileEstimatedMiB <= 100.0 {
            return "Not needed (single profile ≤ 100 MiB)"
        }
        return nil
    }

    var organizationString: String? {
        switch organizationMode {
        case .appName:
            return "Typeface Profile Generator"
        case .fontMaker:
            return commonManufacturer
        case .empty:
            return nil
        }
    }

    func plannedProfiles(for mode: SplitMode) -> [PlannedProfile] {
        let baseName = profileName.trimmingCharacters(in: .whitespacesAndNewlines)
        let safeBaseName = baseName.isEmpty ? "Fonts" : baseName
        let sanitizedFileBase = Self.sanitizeFileName(safeBaseName)

        switch mode {
        case .single:
            let est = Self.estimateProfileBytes(fonts: fonts)
            return [
                PlannedProfile(
                    fileName: "\(sanitizedFileBase).mobileconfig",
                    displayName: safeBaseName,
                    description: profileDescription,
                    fonts: fonts,
                    estimatedBytes: est
                )
            ]

        case .uprightItalic:
            let upright = fonts.filter { !$0.isItalic }
            let italic = fonts.filter { $0.isItalic }
            var result: [PlannedProfile] = []
            if !upright.isEmpty {
                result.append(PlannedProfile(
                    fileName: "\(sanitizedFileBase)-Upright.mobileconfig",
                    displayName: "\(safeBaseName) (Upright)",
                    description: Self.describeWeights(upright),
                    fonts: upright,
                    estimatedBytes: Self.estimateProfileBytes(fonts: upright)
                ))
            }
            if !italic.isEmpty {
                result.append(PlannedProfile(
                    fileName: "\(sanitizedFileBase)-Italic.mobileconfig",
                    displayName: "\(safeBaseName) (Italic)",
                    description: Self.describeWeights(italic),
                    fonts: italic,
                    estimatedBytes: Self.estimateProfileBytes(fonts: italic)
                ))
            }
            return result

        case .maxSize:
            let limitBytes = Int64(max(30, maxSizeMiB)) * 1024 * 1024
            var buckets: [[FontInfo]] = []
            var current: [FontInfo] = []
            for f in fonts {
                let candidate = current + [f]
                if !current.isEmpty && Self.estimateProfileBytes(fonts: candidate) > limitBytes {
                    buckets.append(current)
                    current = [f]
                } else {
                    current = candidate
                }
            }
            if !current.isEmpty {
                buckets.append(current)
            }

            if buckets.count <= 1 {
                return [
                    PlannedProfile(
                        fileName: "\(sanitizedFileBase).mobileconfig",
                        displayName: safeBaseName,
                        description: profileDescription,
                        fonts: fonts,
                        estimatedBytes: Self.estimateProfileBytes(fonts: fonts)
                    )
                ]
            }

            return buckets.enumerated().map { idx, chunk in
                let part = idx + 1
                return PlannedProfile(
                    fileName: "\(sanitizedFileBase)-Part\(part).mobileconfig",
                    displayName: "\(safeBaseName) (Part \(part))",
                    description: Self.describeWeights(chunk),
                    fonts: chunk,
                    estimatedBytes: Self.estimateProfileBytes(fonts: chunk)
                )
            }
        }
    }

    static func estimateProfileBytes(fonts: [FontInfo]) -> Int64 {
        // Base64 expands 3 bytes -> 4 bytes, plus ~76-char line wrapping & XML plist tags (~1.41x raw)
        let rawSum = fonts.reduce(Int64(0)) { $0 + $1.fileSize }
        let base64WithOverhead = Int64(Double(rawSum) * 1.41)
        let perPayloadHeader = Int64(fonts.count) * 450
        return 600 + base64WithOverhead + perPayloadHeader
    }

    private static func describeWeights(_ subset: [FontInfo]) -> String {
        let families = uniqueOrdered(subset.map { $0.familyName })
        if families.count <= 1 {
            return uniqueOrdered(subset.map { $0.subfamilyName }).joined(separator: ", ")
        }
        let grouped = Dictionary(grouping: subset, by: { $0.familyName })
        return families.map { fam in
            let subs = uniqueOrdered((grouped[fam] ?? []).map { $0.subfamilyName }).joined(separator: ", ")
            return "\(fam) (\(subs))"
        }.joined(separator: ", ")
    }

    private static func sortFonts(_ fonts: [FontInfo]) -> [FontInfo] {
        fonts.sorted { a, b in
            if a.familyName != b.familyName {
                return a.familyName.localizedStandardCompare(b.familyName) == .orderedAscending
            }
            if a.isItalic != b.isItalic {
                return !a.isItalic
            }
            if a.weightClass != b.weightClass {
                return a.weightClass < b.weightClass
            }
            return a.fileName.localizedStandardCompare(b.fileName) == .orderedAscending
        }
    }

    private static func uniqueOrdered(_ items: [String]) -> [String] {
        var seen = Set<String>()
        return items.filter { seen.insert($0).inserted }
    }

    static func sanitizeFileName(_ name: String) -> String {
        let invalid = CharacterSet(charactersIn: "/:\\?%*|\"<>")
        let cleaned = name.components(separatedBy: invalid).joined(separator: "-")
            .replacingOccurrences(of: " ", with: "-")
        return cleaned.isEmpty ? "Fonts" : cleaned
    }
}

enum ProfileBuilder {
    static func buildMobileConfigData(planned: PlannedProfile, organization: String?) throws -> Data {
        let profileIdentifier = "local.typefaceprofile.\(UUID().uuidString.lowercased())"

        var payloadContent: [[String: Any]] = []
        payloadContent.reserveCapacity(planned.fonts.count)

        for font in planned.fonts {
            let fontData = try Data(contentsOf: font.url)
            let stem = font.url.deletingPathExtension().lastPathComponent
            let entry: [String: Any] = [
                "Font": fontData,
                "Name": font.fileName,
                "PayloadDescription": "Font: \(stem)",
                "PayloadDisplayName": stem,
                "PayloadIdentifier": "\(profileIdentifier).\(UUID().uuidString.lowercased())",
                "PayloadType": "com.apple.font",
                "PayloadUUID": UUID().uuidString.uppercased(),
                "PayloadVersion": 1,
            ]
            payloadContent.append(entry)
        }

        var profile: [String: Any] = [
            "PayloadContent": payloadContent,
            "PayloadDescription": planned.description,
            "PayloadDisplayName": planned.displayName,
            "PayloadIdentifier": profileIdentifier,
            "PayloadRemovalDisallowed": false,
            "PayloadType": "Configuration",
            "PayloadUUID": UUID().uuidString.uppercased(),
            "PayloadVersion": 1,
        ]

        if let org = organization, !org.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            profile["PayloadOrganization"] = org
        }

        return try PropertyListSerialization.data(
            fromPropertyList: profile,
            format: .xml,
            options: 0
        )
    }
}
