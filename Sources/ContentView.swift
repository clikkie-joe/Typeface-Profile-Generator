import AppKit
import QuartzCore
import SwiftUI
import UniformTypeIdentifiers

enum InterfaceFontChoice: String, CaseIterable, Identifiable {
    case redHatText = "Red Hat Text"
    case inter = "Inter"

    var id: String { rawValue }

    func swiftUIFont(_ size: CGFloat, weight: Font.Weight = .regular, scale: CGFloat = AppViewModel.shared.fontScale) -> Font {
        switch self {
        case .redHatText:
            return .custom("Red Hat Text", size: (size + 1.5) * scale).weight(weight)
        case .inter:
            return .custom("Inter", size: (size + 1.0) * scale).weight(weight)
        }
    }

    func nsFont(size: CGFloat, scale: CGFloat = AppViewModel.shared.fontScale) -> NSFont {
        switch self {
        case .redHatText:
            return NSFont(name: "Red Hat Text", size: size * scale) ?? NSFont.systemFont(ofSize: (size - 1) * scale)
        case .inter:
            return NSFont(name: "Inter", size: (size - 0.5) * scale) ?? NSFont.systemFont(ofSize: (size - 1) * scale)
        }
    }

    var creditMarkdown: LocalizedStringKey {
        switch self {
        case .redHatText:
            return "Designed by Jeremy Mickel. Copyright 2024 The Red Hat Project Authors ([https://github.com/RedHatOfficial/RedHatFont](https://github.com/RedHatOfficial/RedHatFont))"
        case .inter:
            return "Designed by Rasmus Andersson. Copyright 2016 The Inter Project Authors ([https://github.com/rsms/inter](https://github.com/rsms/inter))"
        }
    }
}

extension Font {
    static func ui(_ size: CGFloat, weight: Font.Weight = .regular) -> Font {
        AppViewModel.shared.uiFont.swiftUIFont(size, weight: weight)
    }
}

enum AppTheme: String, CaseIterable, Identifiable {
    case system = "System"
    case light = "Light"
    case dark = "Dark"

    var id: String { rawValue }
}

struct DuplicateConflict: Identifiable {
    let id = UUID()
    let postScriptName: String
    let candidates: [FontInfo]
    var selectedID: UUID

    var hasBothFormats: Bool {
        let exts = Set(candidates.map { $0.formatExtension })
        return exts.contains("ttf") && exts.contains("otf")
    }
}

final class DuplicateResolutionState: ObservableObject, Identifiable {
    let id = UUID()
    @Published var conflicts: [DuplicateConflict]

    init(conflicts: [DuplicateConflict]) {
        self.conflicts = conflicts
    }

    var hasFormatPairs: Bool {
        !conflicts.isEmpty && conflicts.allSatisfy { $0.candidates.count == 2 && $0.hasBothFormats }
    }

    func preferFormat(_ ext: String) {
        guard hasFormatPairs else { return }
        for i in conflicts.indices {
            if let match = conflicts[i].candidates.first(where: { $0.formatExtension == ext }) {
                conflicts[i].selectedID = match.id
            }
        }
    }
}

struct ShareQueueItem: Identifiable {
    let id: String
    let index: Int
    let planned: PlannedProfile
    let organization: String?
    let completionKey: String
}

struct ReplaceFontItem: Identifiable {
    let id = UUID()
    let existing: FontInfo
    let incoming: FontInfo
}

final class ReplaceFontsState: ObservableObject, Identifiable {
    let id = UUID()
    let items: [ReplaceFontItem]

    init(items: [ReplaceFontItem]) {
        self.items = items
    }
}

final class FontBookPickerState: ObservableObject {
    @Published var isScanning: Bool = false
    @Published var families: [FontBookFamily] = []
    @Published var searchText: String = ""
    @Published var selectedFamilyIDs: Set<String> = []
    private var lastClickedFamilyID: String?
    private var lastClickSelected: Bool = true

    var filteredFamilies: [FontBookFamily] {
        let query = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else { return families }
        return families.filter { $0.familyName.localizedCaseInsensitiveContains(query) }
    }

    var selectedURLs: [URL] {
        var seen = Set<String>()
        var urls: [URL] = []
        for fam in families where selectedFamilyIDs.contains(fam.id) {
            for u in fam.staticURLs {
                if seen.insert(u.standardizedFileURL.path).inserted {
                    urls.append(u)
                }
            }
        }
        return urls
    }

    func isAlreadyAdded(_ family: FontBookFamily, loadedPaths: Set<String>, loadedCollectionNames: Set<String>) -> Bool {
        guard !family.staticURLs.isEmpty else { return false }
        return family.staticURLs.allSatisfy { url in
            let ext = url.pathExtension.lowercased()
            if ext == "ttc" || ext == "otc" {
                return loadedCollectionNames.contains(url.lastPathComponent.lowercased())
            }
            return loadedPaths.contains(url.standardizedFileURL.path)
        }
    }

    func handleClick(_ family: FontBookFamily, isShiftPressed: Bool, loadedPaths: Set<String>, loadedCollectionNames: Set<String>) {
        guard !family.isVariableOnly && !isAlreadyAdded(family, loadedPaths: loadedPaths, loadedCollectionNames: loadedCollectionNames) else { return }
        let visible = filteredFamilies
        if isShiftPressed,
           let anchorID = lastClickedFamilyID,
           let anchorIdx = visible.firstIndex(where: { $0.id == anchorID }),
           let targetIdx = visible.firstIndex(where: { $0.id == family.id }) {
            let range = min(anchorIdx, targetIdx)...max(anchorIdx, targetIdx)
            for i in range {
                let item = visible[i]
                guard !item.isVariableOnly && !isAlreadyAdded(item, loadedPaths: loadedPaths, loadedCollectionNames: loadedCollectionNames) else { continue }
                if lastClickSelected {
                    selectedFamilyIDs.insert(item.id)
                } else {
                    selectedFamilyIDs.remove(item.id)
                }
            }
            lastClickedFamilyID = family.id
        } else {
            let willSelect = !selectedFamilyIDs.contains(family.id)
            if willSelect {
                selectedFamilyIDs.insert(family.id)
            } else {
                selectedFamilyIDs.remove(family.id)
            }
            lastClickedFamilyID = family.id
            lastClickSelected = willSelect
        }
    }

    func load(resetFilters: Bool = true, loadedPaths: Set<String> = [], loadedCollectionNames: Set<String> = []) {
        if resetFilters {
            searchText = ""
            selectedFamilyIDs = []
            lastClickedFamilyID = nil
            lastClickSelected = true
        }
        isScanning = true
        DispatchQueue.global(qos: .userInitiated).async {
            let scanned = FontInspector.scanFontBook()
            DispatchQueue.main.async {
                self.families = scanned
                if !resetFilters {
                    let validIDs = Set(scanned.filter { !$0.isVariableOnly && !self.isAlreadyAdded($0, loadedPaths: loadedPaths, loadedCollectionNames: loadedCollectionNames) }.map { $0.id })
                    self.selectedFamilyIDs = self.selectedFamilyIDs.intersection(validIDs)
                }
                self.isScanning = false
            }
        }
    }
}

final class AppViewModel: NSObject, ObservableObject, NSSharingServicePickerDelegate, NSSharingServiceDelegate {
    static let shared = AppViewModel()

    @Published var validFonts: [FontInfo] = []
    @Published var skippedFonts: [SkippedFont] = []
    @Published var groups: [ProfileGroup] = []
    @Published var combineAllIntoOne: Bool = false {
        didSet {
            clearStatus()
            completedKeys.removeAll()
            rebuildGroups()
        }
    }
    @Published var theme: AppTheme {
        didSet {
            UserDefaults.standard.set(theme.rawValue, forKey: "appTheme")
            applyAppearance(animated: true)
        }
    }
    @Published var uiFont: InterfaceFontChoice {
        didSet {
            UserDefaults.standard.set(uiFont.rawValue, forKey: "interfaceFont")
        }
    }
    @Published var fontScalePercent: Int {
        didSet {
            UserDefaults.standard.set(fontScalePercent, forKey: "interfaceFontScale")
        }
    }
    var fontScale: CGFloat {
        CGFloat(fontScalePercent) / 100.0
    }
    @Published var isExporting: Bool = false
    @Published var isLoading: Bool = false
    @Published var isDropTargeted: Bool = false
    @Published var statusMessage: String?
    @Published var errorMessage: String?
    @Published var lastSavedURLs: [URL] = []
    @Published var completedKeys: Set<String> = []
    @Published var duplicateResolution: DuplicateResolutionState?
    @Published var replaceFontsState: ReplaceFontsState?
    private var queuedReplaceFontsState: ReplaceFontsState?
    @Published var showExtractBanner: Bool = false
    @Published var showInterfaceSheet: Bool = false
    @Published var showShareAllSheet: Bool = false
    @Published var showFontBookSheet: Bool = false
    let fontBookState = FontBookPickerState()
    private var activeSharingPicker: NSSharingServicePicker?
    private var pendingShareKey: String?

    override init() {
        if let raw = UserDefaults.standard.string(forKey: "appTheme"),
           let saved = AppTheme(rawValue: raw) {
            self.theme = saved
        } else {
            self.theme = .system
        }
        if let rawFont = UserDefaults.standard.string(forKey: "interfaceFont"),
           let savedFont = InterfaceFontChoice(rawValue: rawFont) {
            self.uiFont = savedFont
        } else {
            self.uiFont = .redHatText
        }
        let savedScale = UserDefaults.standard.integer(forKey: "interfaceFontScale")
        if (85...125).contains(savedScale) && savedScale % 5 == 0 {
            self.fontScalePercent = savedScale
        } else {
            self.fontScalePercent = 100
        }
        super.init()
    }

    func applyAppearance(animated: Bool = true) {
        if animated {
            let transition = CATransition()
            transition.type = .fade
            transition.duration = 0.22
            transition.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
            for window in NSApp.windows {
                let targetView = window.contentView?.superview ?? window.contentView
                targetView?.wantsLayer = true
                targetView?.layer?.add(transition, forKey: "themeFade")
            }
        }
        let appearance: NSAppearance?
        switch theme {
        case .system: appearance = nil
        case .light: appearance = NSAppearance(named: .aqua)
        case .dark: appearance = NSAppearance(named: .darkAqua)
        }
        NSApp.appearance = appearance
    }

    var distinctFamilyCount: Int {
        Set(validFonts.map { $0.familyName }).count
    }

    var totalPlannedCount: Int {
        groups.reduce(0) { $0 + $1.plannedProfiles(for: $1.splitMode).count }
    }

    var extractableFonts: [FontInfo] {
        validFonts.filter { $0.isExtractable }
    }

    var allShareQueueItems: [ShareQueueItem] {
        let pairs: [(PlannedProfile, String?, String)] = groups.flatMap { group in
            group.plannedProfiles(for: group.splitMode).map {
                ($0, group.organizationString, "\(group.id.uuidString)::\($0.fileName)")
            }
        }
        return pairs.enumerated().map { idx, entry in
            ShareQueueItem(
                id: entry.2,
                index: idx + 1,
                planned: entry.0,
                organization: entry.1,
                completionKey: entry.2
            )
        }
    }

    func startShareAll() {
        let items = allShareQueueItems
        guard !items.isEmpty else { return }
        if items.count == 1, let only = items.first {
            shareSingle(only.planned, completionKey: only.completionKey, organization: only.organization)
        } else {
            showShareAllSheet = true
        }
    }

    var loadedFontPaths: Set<String> {
        Set(validFonts.map { $0.url.standardizedFileURL.path })
    }

    var loadedCollectionNames: Set<String> {
        Set(validFonts.filter { $0.extractionOrigin == .collection }.map { $0.sourceLabel.lowercased() })
    }

    func openFontBookPicker() {
        fontBookState.load(resetFilters: true, loadedPaths: loadedFontPaths, loadedCollectionNames: loadedCollectionNames)
        showFontBookSheet = true
    }

    func clearStatus() {
        lastSavedURLs = []
        statusMessage = nil
        errorMessage = nil
    }

    func clearCompleted(for groupID: UUID) {
        let prefix = "\(groupID.uuidString)::"
        completedKeys = completedKeys.filter { !$0.hasPrefix(prefix) }
    }

    func addURLs(_ urls: [URL]) {
        guard !urls.isEmpty else { return }
        clearStatus()
        isLoading = true

        DispatchQueue.global(qos: .userInitiated).async {
            let result = FontInspector.inspect(urls: urls)
            DispatchQueue.main.async {
                self.isLoading = false

                if result.valid.isEmpty && result.skipped.isEmpty {
                    self.statusMessage = "No supported fonts found."
                    return
                }

                var existingSkipped = Set(self.skippedFonts.map { $0.fileName })
                for s in result.skipped {
                    if existingSkipped.insert(s.fileName).inserted {
                        self.skippedFonts.append(s)
                    }
                }

                var replacements: [ReplaceFontItem] = []
                var matchedExistingIDs = Set<UUID>()
                var incoming: [FontInfo] = []

                for inc in result.valid {
                    let incPath = inc.url.standardizedFileURL.path
                    let incPS = inc.postScriptName.lowercased()
                    let incFile = inc.fileName.lowercased()
                    let incSrc = inc.sourceLabel.lowercased()

                    if let existing = self.validFonts.first(where: { ex in
                        ex.url.standardizedFileURL.path == incPath ||
                        (ex.postScriptName.lowercased() == incPS &&
                         ex.fileName.lowercased() == incFile &&
                         ex.sourceLabel.lowercased() == incSrc)
                    }) {
                        if matchedExistingIDs.insert(existing.id).inserted {
                            replacements.append(ReplaceFontItem(existing: existing, incoming: inc))
                        }
                    } else {
                        incoming.append(inc)
                    }
                }

                if !incoming.isEmpty {
                    var byPS: [String: [FontInfo]] = [:]
                    var psOrder: [String] = []
                    for f in self.validFonts + incoming {
                        let key = f.postScriptName.lowercased()
                        if byPS[key] == nil { psOrder.append(key) }
                        byPS[key, default: []].append(f)
                    }

                    var existingIDs = Set(self.validFonts.map { $0.id })
                    var conflicts: [DuplicateConflict] = []

                    for key in psOrder {
                        let items = byPS[key] ?? []
                        if items.count == 1, let single = items.first {
                            if !existingIDs.contains(single.id) {
                                self.validFonts.append(single)
                                existingIDs.insert(single.id)
                                if single.isExtractable { self.showExtractBanner = true }
                            }
                        } else if items.count > 1, let first = items.first {
                            conflicts.append(DuplicateConflict(
                                postScriptName: first.postScriptName,
                                candidates: items,
                                selectedID: first.id
                            ))
                        }
                    }

                    self.rebuildGroups()

                    if !conflicts.isEmpty {
                        self.duplicateResolution = DuplicateResolutionState(conflicts: conflicts)
                    }
                }

                if !replacements.isEmpty {
                    let repState = ReplaceFontsState(items: replacements)
                    if self.duplicateResolution != nil {
                        self.queuedReplaceFontsState = repState
                    } else {
                        self.replaceFontsState = repState
                    }
                }
            }
        }
    }

    func commitDuplicateResolution(_ state: DuplicateResolutionState) {
        for conflict in state.conflicts {
            let psKey = conflict.postScriptName.lowercased()
            guard let chosen = conflict.candidates.first(where: { $0.id == conflict.selectedID }) else { continue }
            validFonts.removeAll { $0.postScriptName.lowercased() == psKey && $0.id != chosen.id }
            if !validFonts.contains(where: { $0.id == chosen.id }) {
                validFonts.append(chosen)
            }
            if chosen.isExtractable {
                showExtractBanner = true
            }
        }
        duplicateResolution = nil
        rebuildGroups()
        if let queued = queuedReplaceFontsState {
            queuedReplaceFontsState = nil
            replaceFontsState = queued
        }
    }

    func cancelDuplicateResolution() {
        duplicateResolution = nil
        if let queued = queuedReplaceFontsState {
            queuedReplaceFontsState = nil
            replaceFontsState = queued
        }
    }

    func commitReplaceFonts(_ state: ReplaceFontsState) {
        let replacementMap = Dictionary(uniqueKeysWithValues: state.items.map { ($0.existing.id, $0.incoming) })
        for i in validFonts.indices {
            if let fresh = replacementMap[validFonts[i].id] {
                validFonts[i] = fresh
                if fresh.isExtractable {
                    showExtractBanner = true
                }
            }
        }
        completedKeys.removeAll()
        clearStatus()
        replaceFontsState = nil
        rebuildGroups()
    }

    func cancelReplaceFonts() {
        replaceFontsState = nil
    }

    func removeFont(_ font: FontInfo) {
        clearStatus()
        validFonts.removeAll { $0.id == font.id }
        if extractableFonts.isEmpty { showExtractBanner = false }
        rebuildGroups()
    }

    func removeGroup(_ group: ProfileGroup) {
        clearStatus()
        clearCompleted(for: group.id)
        let idsToRemove = Set(group.fonts.map { $0.id })
        validFonts.removeAll { idsToRemove.contains($0.id) }
        if extractableFonts.isEmpty { showExtractBanner = false }
        rebuildGroups()
    }

    func clearAll() {
        validFonts.removeAll()
        skippedFonts.removeAll()
        groups.removeAll()
        completedKeys.removeAll()
        lastSavedURLs.removeAll()
        duplicateResolution = nil
        replaceFontsState = nil
        queuedReplaceFontsState = nil
        combineAllIntoOne = false
        showExtractBanner = false
        statusMessage = nil
        errorMessage = nil
    }

    func rebuildGroups() {
        guard !validFonts.isEmpty else {
            groups = []
            return
        }
        if combineAllIntoOne {
            groups = [ProfileGroup(fonts: validFonts)]
        } else {
            let byFamily = Dictionary(grouping: validFonts, by: { $0.familyName })
            let sortedFamilies = byFamily.keys.sorted {
                $0.localizedStandardCompare($1) == .orderedAscending
            }
            groups = sortedFamilies.map { ProfileGroup(fonts: byFamily[$0] ?? []) }
        }
    }

    func exportAllToDisk() {
        let allPlanned = groups.flatMap { group in
            group.plannedProfiles(for: group.splitMode).map {
                ($0, group.organizationString, "\(group.id.uuidString)::\($0.fileName)")
            }
        }
        guard !allPlanned.isEmpty else { return }

        if allPlanned.count == 1, let first = allPlanned.first {
            let panel = NSSavePanel()
            panel.nameFieldStringValue = first.0.fileName
            panel.allowedContentTypes = [UTType(filenameExtension: "mobileconfig") ?? .xml]
            panel.canCreateDirectories = true
            guard panel.runModal() == .OK, let dest = panel.url else { return }
            writeProfiles([(first.0, first.1, dest, first.2)])
        } else {
            let panel = NSOpenPanel()
            panel.canChooseFiles = false
            panel.canChooseDirectories = true
            panel.canCreateDirectories = true
            panel.prompt = "Save \(allPlanned.count) Profiles Here"
            guard panel.runModal() == .OK, let folder = panel.url else { return }
            var usedNames = Set<String>()
            let jobs: [(PlannedProfile, String?, URL, String)] = allPlanned.map { item in
                let rawName = item.0.fileName
                let stem = (rawName as NSString).deletingPathExtension
                let ext = (rawName as NSString).pathExtension
                var candidate = rawName
                var suffix = 2
                while !usedNames.insert(candidate.lowercased()).inserted {
                    candidate = ext.isEmpty ? "\(stem)-\(suffix)" : "\(stem)-\(suffix).\(ext)"
                    suffix += 1
                }
                return (item.0, item.1, folder.appendingPathComponent(candidate), item.2)
            }
            writeProfiles(jobs)
        }
    }

    func exportSingle(_ planned: PlannedProfile, completionKey: String, organization: String?) {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = planned.fileName
        panel.allowedContentTypes = [UTType(filenameExtension: "mobileconfig") ?? .xml]
        panel.canCreateDirectories = true
        guard panel.runModal() == .OK, let dest = panel.url else { return }
        writeProfiles([(planned, organization, dest, completionKey)])
    }

    func shareSingle(_ planned: PlannedProfile, completionKey: String, organization: String?) {
        let targetWindow = NSApp.keyWindow ?? NSApp.mainWindow
        let screenPt = NSEvent.mouseLocation

        pendingShareKey = completionKey
        isExporting = true
        errorMessage = nil
        lastSavedURLs = []
        statusMessage = "Preparing profile for Share / AirDrop…"

        DispatchQueue.global(qos: .userInitiated).async {
            let tempDir = FileManager.default.temporaryDirectory
                .appendingPathComponent("TypefaceProfileShare-\(UUID().uuidString)", isDirectory: true)
            try? FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)

            do {
                let data = try ProfileBuilder.buildMobileConfigData(planned: planned, organization: organization)
                let outURL = tempDir.appendingPathComponent(planned.fileName)
                try data.write(to: outURL)

                DispatchQueue.main.async {
                    self.isExporting = false
                    self.statusMessage = nil

                    let win = targetWindow ?? NSApp.keyWindow ?? NSApp.mainWindow
                    guard let win = win, let contentView = win.contentView else { return }

                    let winPt = win.convertPoint(fromScreen: screenPt)
                    let viewPt = contentView.convert(winPt, from: nil)
                    let clampedX = min(max(viewPt.x, 8), max(8, contentView.bounds.width - 8))
                    let clampedY = min(max(viewPt.y, 8), max(8, contentView.bounds.height - 8))

                    let picker = NSSharingServicePicker(items: [outURL])
                    picker.delegate = self
                    self.activeSharingPicker = picker
                    picker.show(
                        relativeTo: CGRect(x: clampedX, y: clampedY, width: 1, height: 1),
                        of: contentView,
                        preferredEdge: .minY
                    )
                }
            } catch {
                DispatchQueue.main.async {
                    self.isExporting = false
                    self.errorMessage = "Failed to prepare profile: \(error.localizedDescription)"
                    self.statusMessage = nil
                }
            }
        }
    }

    func sharingServicePicker(_ sharingServicePicker: NSSharingServicePicker, delegateFor sharingService: NSSharingService) -> NSSharingServiceDelegate? {
        self
    }

    func sharingService(_ sharingService: NSSharingService, didShareItems items: [Any]) {
        DispatchQueue.main.async {
            if let key = self.pendingShareKey {
                self.completedKeys.insert(key)
                self.pendingShareKey = nil
            }
        }
    }

    func sharingService(_ sharingService: NSSharingService, didFailToShareItems items: [Any], error: Error) {
        DispatchQueue.main.async {
            self.pendingShareKey = nil
        }
    }

    func extractFonts() {
        let fonts = extractableFonts
        guard !fonts.isEmpty else { return }

        if fonts.count == 1, let font = fonts.first {
            let panel = NSSavePanel()
            panel.nameFieldStringValue = font.fileName
            panel.allowedContentTypes = [UTType(filenameExtension: font.formatExtension) ?? .font]
            panel.canCreateDirectories = true
            guard panel.runModal() == .OK, let dest = panel.url else { return }

            isExporting = true
            errorMessage = nil
            lastSavedURLs = []
            statusMessage = "Extracting 1 font…"

            DispatchQueue.global(qos: .userInitiated).async {
                do {
                    if FileManager.default.fileExists(atPath: dest.path) {
                        try FileManager.default.removeItem(at: dest)
                    }
                    try FileManager.default.copyItem(at: font.url, to: dest)
                    DispatchQueue.main.async {
                        self.isExporting = false
                        self.lastSavedURLs = [dest]
                        self.statusMessage = "Extracted 1 font."
                    }
                } catch {
                    DispatchQueue.main.async {
                        self.isExporting = false
                        self.errorMessage = "Extract failed: \(error.localizedDescription)"
                        self.statusMessage = nil
                    }
                }
            }
            return
        }

        let uniqueFamilies = Set(fonts.map { $0.familyName })
        let defaultZipName: String
        if uniqueFamilies.count == 1, let fam = uniqueFamilies.first {
            defaultZipName = "\(ProfileGroup.sanitizeFileName(fam))-Fonts.zip"
        } else {
            defaultZipName = "Extracted-Fonts.zip"
        }

        let panel = NSSavePanel()
        panel.nameFieldStringValue = defaultZipName
        panel.allowedContentTypes = [.zip]
        panel.canCreateDirectories = true
        guard panel.runModal() == .OK, let dest = panel.url else { return }

        isExporting = true
        errorMessage = nil
        lastSavedURLs = []
        statusMessage = "Extracting \(fonts.count) fonts…"

        DispatchQueue.global(qos: .userInitiated).async {
            let stagingDir = FileManager.default.temporaryDirectory
                .appendingPathComponent("TypefaceProfileExtract-\(UUID().uuidString)", isDirectory: true)
            do {
                try FileManager.default.createDirectory(at: stagingDir, withIntermediateDirectories: true)
                var usedNames = Set<String>()
                for font in fonts {
                    let rawName = font.fileName
                    let stem = (rawName as NSString).deletingPathExtension
                    let ext = (rawName as NSString).pathExtension
                    var candidate = rawName
                    var suffix = 2
                    while !usedNames.insert(candidate.lowercased()).inserted {
                        candidate = ext.isEmpty ? "\(stem)-\(suffix)" : "\(stem)-\(suffix).\(ext)"
                        suffix += 1
                    }
                    let dst = stagingDir.appendingPathComponent(candidate)
                    try FileManager.default.copyItem(at: font.url, to: dst)
                }

                if FileManager.default.fileExists(atPath: dest.path) {
                    try FileManager.default.removeItem(at: dest)
                }

                let proc = Process()
                proc.executableURL = URL(fileURLWithPath: "/usr/bin/ditto")
                proc.arguments = ["-c", "-k", "--sequesterRsrc", stagingDir.path, dest.path]
                try proc.run()
                proc.waitUntilExit()

                try? FileManager.default.removeItem(at: stagingDir)

                guard proc.terminationStatus == 0 else {
                    throw NSError(domain: "ExtractFonts", code: Int(proc.terminationStatus), userInfo: [
                        NSLocalizedDescriptionKey: "Zip creation failed (exit \(proc.terminationStatus))."
                    ])
                }

                DispatchQueue.main.async {
                    self.isExporting = false
                    self.lastSavedURLs = [dest]
                    self.statusMessage = "Extracted \(fonts.count) fonts."
                }
            } catch {
                try? FileManager.default.removeItem(at: stagingDir)
                DispatchQueue.main.async {
                    self.isExporting = false
                    self.errorMessage = "Extract failed: \(error.localizedDescription)"
                    self.statusMessage = nil
                }
            }
        }
    }

    private func writeProfiles(_ jobs: [(PlannedProfile, String?, URL, String)]) {
        isExporting = true
        errorMessage = nil
        lastSavedURLs = []
        statusMessage = "Generating \(jobs.count) \(jobs.count == 1 ? "profile" : "profiles")…"

        DispatchQueue.global(qos: .userInitiated).async {
            do {
                var saved: [URL] = []
                var keys: [String] = []
                for (planned, org, dest, key) in jobs {
                    let data = try ProfileBuilder.buildMobileConfigData(planned: planned, organization: org)
                    try data.write(to: dest)
                    saved.append(dest)
                    keys.append(key)
                }
                DispatchQueue.main.async {
                    self.isExporting = false
                    self.lastSavedURLs = saved
                    for key in keys {
                        self.completedKeys.insert(key)
                    }
                    self.statusMessage = "Saved \(jobs.count) \(jobs.count == 1 ? "profile" : "profiles")."
                }
            } catch {
                DispatchQueue.main.async {
                    self.isExporting = false
                    self.errorMessage = "Save failed: \(error.localizedDescription)"
                    self.statusMessage = nil
                }
            }
        }
    }
}

struct ContentView: View {
    @ObservedObject var vm: AppViewModel

    var body: some View {
        VStack(spacing: 0) {
            headerBar
            Divider()

            if vm.isLoading && !vm.validFonts.isEmpty {
                HStack(spacing: 10) {
                    ProgressView()
                        .controlSize(.small)
                    Text("Loading fonts…")
                        .font(.ui(12, weight: .medium))
                        .foregroundStyle(.secondary)
                    ProgressView()
                        .progressViewStyle(.linear)
                        .frame(maxWidth: 180)
                    Spacer()
                }
                .padding(.horizontal, 18)
                .padding(.vertical, 8)
                .background(Color.accentColor.opacity(0.08))
                Divider()
            }

            if vm.validFonts.isEmpty {
                emptyDropZone
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: 14) {
                        if vm.showExtractBanner && !vm.extractableFonts.isEmpty {
                            extractInfoBanner
                        }
                        if !vm.skippedFonts.isEmpty {
                            skippedBanner
                        }
                        ForEach(vm.groups) { group in
                            ProfileGroupCard(
                                group: group,
                                uiFont: vm.uiFont,
                                fontScalePercent: vm.fontScalePercent,
                                isExporting: vm.isExporting || vm.isLoading,
                                completedKeys: vm.completedKeys,
                                onRemoveFont: vm.removeFont,
                                onRemoveGroup: { vm.removeGroup(group) },
                                onSavePlanned: { planned in
                                    vm.exportSingle(planned, completionKey: "\(group.id.uuidString)::\(planned.fileName)", organization: group.organizationString)
                                },
                                onSharePlanned: { planned in
                                    vm.shareSingle(planned, completionKey: "\(group.id.uuidString)::\(planned.fileName)", organization: group.organizationString)
                                },
                                onLayoutChanged: {
                                    vm.clearStatus()
                                    vm.clearCompleted(for: group.id)
                                    vm.objectWillChange.send()
                                }
                            )
                        }
                    }
                    .padding(18)
                }
            }

            Divider()
            footerBar
        }
        .background(Color(nsColor: .windowBackgroundColor))
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(Color.accentColor, lineWidth: 2.5)
                .padding(6)
                .opacity(vm.isDropTargeted && !vm.validFonts.isEmpty ? 1 : 0)
                .allowsHitTesting(false)
        )
        .onDrop(of: [.fileURL], isTargeted: $vm.isDropTargeted) { providers in
            handleDrop(providers: providers)
        }
        .sheet(item: $vm.duplicateResolution) { state in
            DuplicateResolverSheet(
                state: state,
                onCancel: { vm.cancelDuplicateResolution() },
                onConfirm: { vm.commitDuplicateResolution(state) }
            )
        }
        .sheet(isPresented: $vm.showInterfaceSheet) {
            InterfaceSheet(vm: vm)
        }
        .sheet(isPresented: $vm.showShareAllSheet) {
            ShareAllProfilesSheet(vm: vm)
        }
        .sheet(isPresented: $vm.showFontBookSheet) {
            FontBookPickerSheet(vm: vm, state: vm.fontBookState)
        }
        .sheet(item: $vm.replaceFontsState) { state in
            ReplaceFontsSheet(
                state: state,
                onKeep: { vm.cancelReplaceFonts() },
                onReplace: { vm.commitReplaceFonts(state) }
            )
        }
    }

    private var headerBar: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text("Typeface Profile Generator")
                    .font(.ui(17, weight: .semibold))
                Text("Create .mobileconfig font profiles for iOS, iPadOS, and visionOS")
                    .font(.ui(12))
                    .foregroundStyle(.secondary)
            }

            Spacer()

            if vm.distinctFamilyCount > 1 {
                Toggle("Combine all into one set", isOn: $vm.combineAllIntoOne)
                    .toggleStyle(.checkbox)
                    .font(.ui(12))
            }

            Button("From Font Book…") {
                vm.openFontBookPicker()
            }
            .font(.ui(12.5, weight: .medium))
            .disabled(vm.isLoading)

            Button("Add Fonts…") {
                openPanel()
            }
            .font(.ui(12.5, weight: .medium))
            .disabled(vm.isLoading)

            if !vm.validFonts.isEmpty || !vm.skippedFonts.isEmpty {
                Button("Clear") {
                    vm.clearAll()
                }
                .font(.ui(12.5))
                .disabled(vm.isLoading)
            }
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 12)
    }

    private var emptyDropZone: some View {
        VStack(spacing: 14) {
            Spacer()
            Picker("Appearance", selection: $vm.theme) {
                ForEach(AppTheme.allCases) { mode in
                    Text(mode.rawValue).tag(mode)
                }
            }
            .labelsHidden()
            .pickerStyle(.segmented)
            .frame(width: 240)
            .padding(.bottom, 12)
            ZStack {
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .strokeBorder(
                        vm.isDropTargeted ? Color.accentColor : Color.secondary.opacity(0.35),
                        style: StrokeStyle(lineWidth: 2, dash: [8, 6])
                    )
                    .background(
                        RoundedRectangle(cornerRadius: 16, style: .continuous)
                            .fill(vm.isDropTargeted ? Color.accentColor.opacity(0.08) : Color.secondary.opacity(0.04))
                    )
                    .frame(maxWidth: 520, maxHeight: 280)

                if vm.isLoading {
                    VStack(spacing: 12) {
                        ProgressView()
                            .controlSize(.regular)
                        Text("Loading fonts…")
                            .font(.ui(14, weight: .medium))
                            .foregroundStyle(.secondary)
                    }
                    .padding(24)
                } else {
                    VStack(spacing: 10) {
                        Image(systemName: "doc.badge.plus")
                            .font(.system(size: 38))
                            .foregroundStyle(vm.isDropTargeted ? Color.accentColor : .secondary)
                        Text("Drop .ttf / .otf files or folders here")
                            .font(.ui(15, weight: .medium))
                        VStack(spacing: 3) {
                            Text("Automatically splits .ttc / .otc files, and skips variable fonts")
                                .font(.ui(12))
                                .foregroundStyle(.secondary)
                            Text("Also accepts .zip and .mobileconfig files")
                                .font(.ui(12))
                                .foregroundStyle(.secondary)
                        }
                        Button("Choose Files or Folders…") {
                            openPanel()
                        }
                        .font(.ui(12.5, weight: .medium))
                        .padding(.top, 4)
                    }
                    .padding(24)
                }
            }
            if !vm.isLoading {
                Button("Or choose from Font Book…") {
                    vm.openFontBookPicker()
                }
                .buttonStyle(.link)
                .font(.ui(13.5, weight: .medium))
                .padding(.top, 6)
            }

            if !vm.skippedFonts.isEmpty {
                skippedBanner
                    .frame(maxWidth: 520)
            }
            Spacer()
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(24)
    }

    private var extractInfoBanner: some View {
        let fonts = vm.extractableFonts
        let origins = Set(fonts.map { $0.extractionOrigin })
        let message: String
        if origins.contains(.mobileConfig) && origins.contains(.collection) {
            message = "Profile and collection fonts loaded. Use Extract Fonts below to export the font files as a .zip archive."
        } else if origins.contains(.collection) {
            message = fonts.count == 1
                ? "Collection font split. Use Extract Font below to export the split font file."
                : "Collection fonts split. Use Extract Fonts below to export the split font files as a .zip archive."
        } else {
            message = fonts.count == 1
                ? "Profile font loaded. Use Extract Font below to export the original font file."
                : "Profile fonts loaded. Use Extract Fonts below to export the original font files as a .zip archive."
        }

        return HStack(spacing: 10) {
            Image(systemName: "info.circle.fill")
                .foregroundStyle(.blue)
            Text(message)
                .font(.ui(12))
                .foregroundStyle(.primary)
            Spacer()
            Button("Dismiss") {
                vm.showExtractBanner = false
            }
            .buttonStyle(.link)
            .font(.ui(11.5))
        }
        .padding(12)
        .background(RoundedRectangle(cornerRadius: 10).fill(Color.blue.opacity(0.10)))
    }

    private var skippedBanner: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Image(systemName: "exclamationmark.triangle.fill")
                    .foregroundStyle(.orange)
                Text("Skipped \(vm.skippedFonts.count) unsupported \(vm.skippedFonts.count == 1 ? "file" : "files"):")
                    .font(.ui(12.5, weight: .semibold))
                Spacer()
                Button("Dismiss") {
                    vm.skippedFonts.removeAll()
                }
                .buttonStyle(.link)
                .font(.ui(11.5))
            }
            ForEach(vm.skippedFonts.prefix(5)) { item in
                Text("• \(item.fileName) — \(item.reason)")
                    .font(.ui(11.5))
                    .foregroundStyle(.secondary)
            }
            if vm.skippedFonts.count > 5 {
                Text("• …and \(vm.skippedFonts.count - 5) more")
                    .font(.ui(11.5))
                    .foregroundStyle(.secondary)
            }
        }
        .padding(12)
        .background(RoundedRectangle(cornerRadius: 10).fill(Color.orange.opacity(0.10)))
    }

    private var footerBar: some View {
        HStack(spacing: 12) {
            if vm.isExporting {
                ProgressView()
                    .controlSize(.small)
            }
            if let err = vm.errorMessage {
                Text(err)
                    .font(.ui(12))
                    .foregroundStyle(.red)
                    .lineLimit(1)
            } else if let msg = vm.statusMessage {
                Text(msg)
                    .font(.ui(12))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                if !vm.lastSavedURLs.isEmpty {
                    Button("Show in Finder") {
                        NSWorkspace.shared.activateFileViewerSelecting(vm.lastSavedURLs)
                    }
                    .buttonStyle(.link)
                    .font(.ui(12, weight: .medium))
                }
            } else if vm.validFonts.isEmpty {
                Text("0 fonts ready")
                    .font(.ui(12))
                    .foregroundStyle(.secondary)
            } else {
                Text("\(vm.validFonts.count) \(vm.validFonts.count == 1 ? "font" : "fonts") • \(vm.totalPlannedCount) \(vm.totalPlannedCount == 1 ? "profile" : "profiles")")
                    .font(.ui(12))
                    .foregroundStyle(.secondary)
            }

            Spacer()

            if !vm.extractableFonts.isEmpty {
                Button(vm.extractableFonts.count == 1 ? "Extract Font" : "Extract Fonts") {
                    vm.extractFonts()
                }
                .font(.ui(12.5, weight: .medium))
                .disabled(vm.isExporting || vm.isLoading)
            }

            Button("Save All") {
                vm.exportAllToDisk()
            }
            .font(.ui(12.5, weight: .medium))
            .disabled(vm.groups.isEmpty || vm.isExporting || vm.isLoading)

            Button("Share / AirDrop All") {
                vm.startShareAll()
            }
            .font(.ui(12.5, weight: .semibold))
            .buttonStyle(.borderedProminent)
            .disabled(vm.groups.isEmpty || vm.isExporting || vm.isLoading)
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 12)
    }

    private func openPanel() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = true
        panel.allowedContentTypes = [
            UTType(filenameExtension: "ttf") ?? .font,
            UTType(filenameExtension: "otf") ?? .font,
            UTType(filenameExtension: "ttc") ?? .font,
            UTType(filenameExtension: "otc") ?? .font,
            .zip,
            UTType(filenameExtension: "mobileconfig") ?? .xml,
            .folder,
        ]
        if panel.runModal() == .OK {
            vm.addURLs(panel.urls)
        }
    }

    private func handleDrop(providers: [NSItemProvider]) -> Bool {
        var collected: [URL] = []
        let group = DispatchGroup()
        for provider in providers where provider.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) {
            group.enter()
            provider.loadItem(forTypeIdentifier: UTType.fileURL.identifier, options: nil) { item, _ in
                if let data = item as? Data, let url = URL(dataRepresentation: data, relativeTo: nil) {
                    DispatchQueue.main.async { collected.append(url) }
                } else if let url = item as? URL {
                    DispatchQueue.main.async { collected.append(url) }
                }
                group.leave()
            }
        }
        group.notify(queue: .main) {
            if !collected.isEmpty {
                vm.addURLs(collected)
            }
        }
        return true
    }
}

struct ProfileGroupCard: View {
    @ObservedObject var group: ProfileGroup
    let uiFont: InterfaceFontChoice
    let fontScalePercent: Int
    let isExporting: Bool
    let completedKeys: Set<String>
    let onRemoveFont: (FontInfo) -> Void
    let onRemoveGroup: () -> Void
    let onSavePlanned: (PlannedProfile) -> Void
    let onSharePlanned: (PlannedProfile) -> Void
    let onLayoutChanged: () -> Void

    var body: some View {
        let popUpScale = max(1.0, CGFloat(fontScalePercent) / 100.0)

        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text(group.title)
                    .font(.ui(15, weight: .semibold))
                Spacer()
                Text("\(group.fonts.count) \(group.fonts.count == 1 ? "font" : "fonts")")
                    .font(.ui(12))
                    .foregroundStyle(.secondary)
                Button(group.showFontsList ? "Hide Fonts" : "Show Fonts") {
                    group.showFontsList.toggle()
                }
                .buttonStyle(.link)
                .font(.ui(12))
                Button {
                    onRemoveGroup()
                } label: {
                    Image(systemName: "xmark.circle")
                        .font(.system(size: 14))
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
                .help("Remove this font family")
            }

            Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 8) {
                GridRow {
                    Text("Profile Name")
                        .font(.ui(12.5, weight: .medium))
                        .foregroundStyle(.secondary)
                        .frame(width: 110, alignment: .leading)
                    TextField("Profile Name", text: $group.profileName)
                        .textFieldStyle(.roundedBorder)
                        .font(.ui(12.5))
                        .onChange(of: group.profileName) { _ in
                            onLayoutChanged()
                        }
                }

                GridRow(alignment: .firstTextBaseline) {
                    Text("Description")
                        .font(.ui(12.5, weight: .medium))
                        .foregroundStyle(.secondary)
                    TextField("Description", text: $group.profileDescription, axis: .vertical)
                        .textFieldStyle(.roundedBorder)
                        .font(.ui(12.5))
                        .lineLimit(1...5)
                        .disabled(group.splitMode != .single)
                        .onChange(of: group.profileDescription) { _ in
                            onLayoutChanged()
                        }
                }

                if group.splitMode != .single {
                    GridRow {
                        Color.clear
                            .frame(width: 110, height: 1)
                        Text("Each split profile uses its own weight list below")
                            .font(.ui(11))
                            .foregroundStyle(.secondary)
                    }
                }

                GridRow {
                    Text("Organization")
                        .font(.ui(12.5, weight: .medium))
                        .foregroundStyle(.secondary)
                    OrganizationPopUpButton(
                        selection: $group.organizationMode,
                        manufacturer: group.commonManufacturer,
                        uiFont: uiFont,
                        fontScalePercent: fontScalePercent
                    )
                    .frame(height: ceil(24 * popUpScale))
                    .onChange(of: group.organizationMode) { _ in
                        onLayoutChanged()
                    }
                }
            }

            Divider()

            VStack(alignment: .leading, spacing: 6) {
                Text("Profile Split Mode")
                    .font(.ui(12.5, weight: .medium))
                    .foregroundStyle(.secondary)

                ForEach(SplitMode.allCases) { mode in
                    let maxReason = group.maxSizeDisabledReason
                    let isDisabled = (mode == .uprightItalic && !group.hasUprightAndItalic)
                        || (mode == .maxSize && maxReason != nil)
                    let planned = isDisabled ? [] : group.plannedProfiles(for: mode)
                    HStack(spacing: 8) {
                        Button {
                            if !isDisabled {
                                group.splitMode = mode
                                onLayoutChanged()
                            }
                        } label: {
                            HStack(spacing: 6) {
                                Image(systemName: group.splitMode == mode ? "largecircle.fill.circle" : "circle")
                                    .foregroundStyle(isDisabled ? Color.secondary.opacity(0.4) : (group.splitMode == mode ? Color.accentColor : .secondary))
                                Text(mode.rawValue)
                                    .font(.ui(12.5))
                                    .foregroundStyle(isDisabled ? .secondary : .primary)
                            }
                        }
                        .buttonStyle(.plain)
                        .disabled(isDisabled)

                        if mode == .maxSize {
                            MaxSizePopUpButton(
                                selection: $group.maxSizeMiB,
                                isEnabled: !isDisabled,
                                uiFont: uiFont,
                                fontScalePercent: fontScalePercent,
                                singleProfileMiB: group.singleProfileEstimatedMiB
                            )
                            .frame(width: ceil(152 * popUpScale), height: ceil(24 * popUpScale))
                        }

                        Spacer()

                        if isDisabled {
                            Text(mode == .uprightItalic ? "No upright + italic pair" : (maxReason ?? "Not needed"))
                                .font(.ui(11.5))
                                .foregroundStyle(.secondary)
                        } else {
                            let summary = planned.map { String(format: "~%.0f MiB", $0.estimatedMiB) }.joined(separator: ", ")
                            let hasLarge = planned.contains { $0.estimatedMiB > 200.0 }
                            HStack(spacing: 4) {
                                if hasLarge {
                                    Image(systemName: "exclamationmark.triangle.fill")
                                        .foregroundStyle(.orange)
                                        .font(.system(size: 11))
                                }
                                Text("\(planned.count) \(planned.count == 1 ? "profile" : "profiles"): \(summary)")
                                    .font(.ui(11.5))
                                    .foregroundStyle(hasLarge ? .orange : .secondary)
                            }
                        }
                    }
                }
                .onAppear {
                    if group.splitMode == .maxSize && group.maxSizeDisabledReason != nil {
                        group.splitMode = .single
                        onLayoutChanged()
                    }
                }
                .onChange(of: group.maxSizeMiB) { _ in
                    onLayoutChanged()
                }
            }

            Divider()

            VStack(alignment: .leading, spacing: 6) {
                Text("Output Profiles")
                    .font(.ui(12.5, weight: .medium))
                    .foregroundStyle(.secondary)

                ForEach(group.plannedProfiles(for: group.splitMode)) { planned in
                    PlannedProfileRow(
                        planned: planned,
                        isExporting: isExporting,
                        isCompleted: completedKeys.contains("\(group.id.uuidString)::\(planned.fileName)"),
                        onSave: { onSavePlanned(planned) },
                        onShare: { onSharePlanned(planned) }
                    )
                }
            }

            if group.showFontsList {
                Divider()
                VStack(alignment: .leading, spacing: 4) {
                    ForEach(group.fonts) { font in
                        HStack {
                            Text(font.fileName)
                                .font(.ui(11.5))
                            Spacer()
                            Text(String(format: "%.1f MiB", Double(font.fileSize) / (1024 * 1024)))
                                .font(.ui(11.5))
                                .foregroundStyle(.secondary)
                            Button {
                                onRemoveFont(font)
                            } label: {
                                Image(systemName: "xmark.circle.fill")
                                    .foregroundStyle(.secondary)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
            }
        }
        .padding(14)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(Color(nsColor: .controlBackgroundColor))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(Color.secondary.opacity(0.18), lineWidth: 1)
        )
    }
}

struct PlannedProfileRow: View {
    let planned: PlannedProfile
    let isExporting: Bool
    let isCompleted: Bool
    let onSave: () -> Void
    let onShare: () -> Void

    var body: some View {
        HStack(alignment: .center, spacing: 8) {
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(planned.fileName)
                        .font(.ui(12, weight: .medium))
                        .lineLimit(1)
                        .truncationMode(.middle)
                    Text("(~\(Int(planned.estimatedMiB.rounded())) MiB, \(planned.fonts.count) \(planned.fonts.count == 1 ? "font" : "fonts"))")
                        .font(.ui(11.5))
                        .foregroundStyle(planned.estimatedMiB > 200.0 ? .orange : .secondary)
                }
                if !planned.description.isEmpty {
                    Text(planned.description)
                        .font(.ui(11))
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                }
            }
            Spacer()
            if isCompleted {
                Image(systemName: "checkmark.circle.fill")
                    .foregroundStyle(.green)
                    .font(.system(size: 14))
                    .help("Saved or shared")
            }
            Button("Save") {
                onSave()
            }
            .font(.ui(11.5, weight: .medium))
            .controlSize(.small)
            .disabled(isExporting)

            Button("Share / AirDrop") {
                onShare()
            }
            .font(.ui(11.5, weight: .medium))
            .controlSize(.small)
            .disabled(isExporting)
        }
        .padding(.vertical, 3)
    }
}

struct DuplicateResolverSheet: View {
    @ObservedObject var state: DuplicateResolutionState
    let onCancel: () -> Void
    let onConfirm: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 4) {
                Text("Duplicate Fonts Found")
                    .font(.ui(16, weight: .semibold))
                Text("Multiple files share the same PostScript name. Choose which one to keep for each:")
                    .font(.ui(12))
                    .foregroundStyle(.secondary)
            }

            HStack(spacing: 10) {
                Button("Prefer .ttf") {
                    state.preferFormat("ttf")
                }
                .font(.ui(12, weight: .medium))
                .disabled(!state.hasFormatPairs)

                Button("Prefer .otf") {
                    state.preferFormat("otf")
                }
                .font(.ui(12, weight: .medium))
                .disabled(!state.hasFormatPairs)

                Spacer()
            }

            Divider()

            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    ForEach(Array(state.conflicts.enumerated()), id: \.element.id) { idx, conflict in
                        VStack(alignment: .leading, spacing: 6) {
                            Text(conflict.postScriptName)
                                .font(.ui(13, weight: .semibold))

                            ForEach(conflict.candidates) { item in
                                let selected = (state.conflicts[idx].selectedID == item.id)
                                Button {
                                    state.conflicts[idx].selectedID = item.id
                                } label: {
                                    HStack(spacing: 8) {
                                        Image(systemName: selected ? "largecircle.fill.circle" : "circle")
                                            .foregroundStyle(selected ? Color.accentColor : .secondary)
                                        Text(item.fileName)
                                            .font(.ui(12, weight: .medium))
                                            .foregroundStyle(.primary)
                                        Text(String(format: "%.1f MiB", Double(item.fileSize) / (1024 * 1024)))
                                            .font(.ui(11.5))
                                            .foregroundStyle(.secondary)
                                        Spacer()
                                        Text(item.sourceLabel)
                                            .font(.ui(11.5))
                                            .foregroundStyle(.secondary)
                                            .lineLimit(1)
                                    }
                                }
                                .buttonStyle(.plain)
                            }
                        }
                        .padding(10)
                        .background(RoundedRectangle(cornerRadius: 8).fill(Color(nsColor: .controlBackgroundColor)))
                    }
                }
            }
            .frame(minHeight: 220, maxHeight: 340)

            Divider()

            HStack {
                Spacer()
                Button("Cancel") {
                    onCancel()
                }
                .font(.ui(12.5))
                Button("Add Selected") {
                    onConfirm()
                }
                .font(.ui(12.5, weight: .semibold))
                .buttonStyle(.borderedProminent)
            }
        }
        .padding(18)
        .frame(width: 560)
    }
}

struct ReplaceFontsSheet: View {
    @ObservedObject var state: ReplaceFontsState
    let onKeep: () -> Void
    let onReplace: () -> Void

    var body: some View {
        let isSingle = (state.items.count == 1)

        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 4) {
                Text(isSingle ? "Font Already Loaded" : "\(state.items.count) Fonts Already Loaded")
                    .font(.ui(16, weight: .semibold))
                Text(isSingle ? "Do you want to replace it?" : "Do you want to replace them?")
                    .font(.ui(12))
                    .foregroundStyle(.secondary)
            }

            Divider()

            ScrollView {
                LazyVStack(alignment: .leading, spacing: 6) {
                    ForEach(state.items) { item in
                        HStack(spacing: 8) {
                            Image(systemName: "doc.text")
                                .font(.system(size: 12))
                                .foregroundStyle(.secondary)
                            Text(item.incoming.fileName)
                                .font(.ui(12, weight: .medium))
                                .lineLimit(1)
                                .truncationMode(.middle)
                            Text(String(format: "%.1f MiB", Double(item.incoming.fileSize) / (1024 * 1024)))
                                .font(.ui(11.5))
                                .foregroundStyle(.secondary)
                            Spacer()
                            Text(item.incoming.sourceLabel)
                                .font(.ui(11.5))
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        }
                        .padding(.horizontal, 10)
                        .padding(.vertical, 7)
                        .background(RoundedRectangle(cornerRadius: 8).fill(Color(nsColor: .controlBackgroundColor)))
                    }
                }
                .padding(.vertical, 2)
            }
            .frame(minHeight: 100, maxHeight: 300)

            Divider()

            HStack(spacing: 10) {
                Spacer()
                Button("Keep Existing") {
                    onKeep()
                }
                .font(.ui(12.5))

                Button(isSingle ? "Replace" : "Replace All") {
                    onReplace()
                }
                .font(.ui(12.5, weight: .semibold))
                .buttonStyle(.borderedProminent)
            }
        }
        .padding(18)
        .frame(width: 520)
    }
}

struct FontBookPickerSheet: View {
    @ObservedObject var vm: AppViewModel
    @ObservedObject var state: FontBookPickerState

    var body: some View {
        let filtered = state.filteredFamilies
        let selectedURLs = state.selectedURLs
        let loadedPaths = vm.loadedFontPaths
        let loadedCollections = vm.loadedCollectionNames

        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .center) {
                VStack(alignment: .leading, spacing: 3) {
                    Text("Choose from Font Book")
                        .font(.ui(16, weight: .semibold))
                    Text("User-installed fonts on this Mac")
                        .font(.ui(12))
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Button {
                    state.load(resetFilters: false, loadedPaths: loadedPaths, loadedCollectionNames: loadedCollections)
                } label: {
                    Label("Refresh", systemImage: "arrow.clockwise")
                        .font(.ui(12, weight: .medium))
                }
                .disabled(state.isScanning)
            }

            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass")
                    .foregroundStyle(.secondary)
                TextField("Search fonts…", text: $state.searchText)
                    .textFieldStyle(.roundedBorder)
                    .font(.ui(12.5))
                if !state.searchText.isEmpty {
                    Button {
                        state.searchText = ""
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .foregroundStyle(.secondary)
                    }
                    .buttonStyle(.plain)
                }
            }

            Divider()

            Group {
                if state.isScanning {
                    VStack(spacing: 10) {
                        ProgressView()
                            .controlSize(.regular)
                        Text("Scanning Font Book…")
                            .font(.ui(13, weight: .medium))
                            .foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else if state.families.isEmpty {
                    Text("No user-installed fonts found.")
                        .font(.ui(13))
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else if filtered.isEmpty {
                    Text("No matching fonts.")
                        .font(.ui(13))
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: 6) {
                            ForEach(filtered) { family in
                                let selected = state.selectedFamilyIDs.contains(family.id)
                                let isAdded = state.isAlreadyAdded(family, loadedPaths: loadedPaths, loadedCollectionNames: loadedCollections)
                                let isDisabled = family.isVariableOnly || isAdded

                                Button {
                                    state.handleClick(
                                        family,
                                        isShiftPressed: NSEvent.modifierFlags.contains(.shift),
                                        loadedPaths: loadedPaths,
                                        loadedCollectionNames: loadedCollections
                                    )
                                } label: {
                                    HStack(spacing: 10) {
                                        Image(systemName: (isAdded || selected) ? "checkmark.square.fill" : "square")
                                            .font(.system(size: 14))
                                            .foregroundStyle(isDisabled ? Color.secondary.opacity(0.45) : (selected ? Color.accentColor : .secondary))

                                        Text(family.familyName)
                                            .font(previewFont(for: family))
                                            .foregroundStyle(isDisabled ? .secondary : .primary)
                                            .opacity(isDisabled ? 0.65 : 1.0)
                                            .lineLimit(1)

                                        Spacer()

                                        if family.isVariableOnly {
                                            Text("Variable font")
                                                .font(.ui(11.5))
                                                .foregroundStyle(.secondary)
                                                .opacity(0.8)
                                        } else if isAdded {
                                            Text("Already added")
                                                .font(.ui(11.5))
                                                .foregroundStyle(.secondary)
                                                .opacity(0.8)
                                        } else {
                                            Text("\(family.staticCount) \(family.staticCount == 1 ? "font" : "fonts")")
                                                .font(.ui(11.5))
                                                .foregroundStyle(.secondary)
                                        }
                                    }
                                    .padding(.horizontal, 10)
                                    .padding(.vertical, 8)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .background(RoundedRectangle(cornerRadius: 8).fill(Color(nsColor: .controlBackgroundColor)))
                                    .overlay(
                                        RoundedRectangle(cornerRadius: 8)
                                            .strokeBorder(selected ? Color.accentColor.opacity(0.6) : Color.clear, lineWidth: 1.5)
                                    )
                                }
                                .buttonStyle(.plain)
                                .disabled(isDisabled)
                            }
                        }
                        .padding(.vertical, 2)
                    }
                }
            }
            .frame(height: 320)

            Divider()

            HStack(spacing: 10) {
                Text("\(state.selectedFamilyIDs.count) \(state.selectedFamilyIDs.count == 1 ? "family" : "families") selected")
                    .font(.ui(12))
                    .foregroundStyle(.secondary)
                Spacer()
                Button("Cancel") {
                    vm.showFontBookSheet = false
                }
                .font(.ui(12.5))

                Button("Add Selected") {
                    let urls = selectedURLs
                    vm.showFontBookSheet = false
                    vm.addURLs(urls)
                }
                .font(.ui(12.5, weight: .semibold))
                .buttonStyle(.borderedProminent)
                .disabled(selectedURLs.isEmpty)
            }
        }
        .padding(18)
        .frame(width: 540)
    }

    private func previewFont(for family: FontBookFamily) -> Font {
        let size = 15.0 * vm.fontScale
        if let ps = family.previewPostScriptName, !ps.isEmpty, NSFont(name: ps, size: size) != nil {
            return .custom(ps, size: size)
        }
        return .ui(14, weight: .medium)
    }
}

struct ShareAllProfilesSheet: View {
    @ObservedObject var vm: AppViewModel

    var body: some View {
        let items = vm.allShareQueueItems
        let completedCount = items.filter { vm.completedKeys.contains($0.completionKey) }.count
        let nextItem = items.first { !vm.completedKeys.contains($0.completionKey) }

        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 4) {
                HStack(alignment: .firstTextBaseline) {
                    Text("Share / AirDrop Profiles")
                        .font(.ui(16, weight: .semibold))
                    Spacer()
                    if nextItem == nil && !items.isEmpty {
                        HStack(spacing: 4) {
                            Image(systemName: "checkmark.circle.fill")
                            Text("All \(items.count) shared")
                        }
                        .font(.ui(12, weight: .semibold))
                        .foregroundStyle(.green)
                    } else {
                        Text("\(completedCount) of \(items.count) shared")
                            .font(.ui(12, weight: .medium))
                            .monospacedDigit()
                            .foregroundStyle(.secondary)
                    }
                }
                Text("Share or AirDrop each profile one at a time so iOS, iPadOS, and visionOS can install them without errors.")
                    .font(.ui(12))
                    .foregroundStyle(.secondary)
            }

            Divider()

            ScrollViewReader { proxy in
                ScrollView {
                    VStack(alignment: .leading, spacing: 8) {
                        ForEach(items) { item in
                            let isCompleted = vm.completedKeys.contains(item.completionKey)
                            let isNext = (nextItem?.id == item.id)

                            HStack(spacing: 10) {
                                Text("\(item.index).")
                                    .font(.ui(12, weight: .semibold))
                                    .monospacedDigit()
                                    .foregroundStyle(isNext ? Color.accentColor : .secondary)
                                    .frame(width: 24, alignment: .trailing)

                                VStack(alignment: .leading, spacing: 2) {
                                    Text(item.planned.fileName)
                                        .font(.ui(12.5, weight: .medium))
                                        .lineLimit(1)
                                        .truncationMode(.middle)
                                    Text("~\(Int(item.planned.estimatedMiB.rounded())) MiB • \(item.planned.fonts.count) \(item.planned.fonts.count == 1 ? "font" : "fonts")")
                                        .font(.ui(11.5))
                                        .foregroundStyle(item.planned.estimatedMiB > 200.0 ? .orange : .secondary)
                                }

                                Spacer()

                                if isCompleted {
                                    Image(systemName: "checkmark.circle.fill")
                                        .foregroundStyle(.green)
                                        .font(.system(size: 14))
                                        .help("Saved or shared")
                                }

                                Button("Share / AirDrop") {
                                    vm.shareSingle(
                                        item.planned,
                                        completionKey: item.completionKey,
                                        organization: item.organization
                                    )
                                }
                                .font(.ui(11.5, weight: .medium))
                                .controlSize(.small)
                                .disabled(vm.isExporting)
                            }
                            .padding(10)
                            .background(RoundedRectangle(cornerRadius: 8).fill(Color(nsColor: .controlBackgroundColor)))
                            .overlay(
                                RoundedRectangle(cornerRadius: 8)
                                    .strokeBorder(isNext ? Color.accentColor.opacity(0.6) : Color.clear, lineWidth: 1.5)
                            )
                            .id(item.id)
                        }
                    }
                }
                .onChange(of: nextItem?.id) { targetID in
                    if let targetID {
                        withAnimation(.easeInOut(duration: 0.2)) {
                            proxy.scrollTo(targetID, anchor: .center)
                        }
                    }
                }
            }
            .frame(minHeight: 180, maxHeight: 340)

            Divider()

            HStack(spacing: 10) {
                Spacer()
                if let next = nextItem {
                    Button("Done") {
                        vm.showShareAllSheet = false
                    }
                    .font(.ui(12.5))

                    Button("Share / AirDrop \(next.index) of \(items.count)") {
                        vm.shareSingle(
                            next.planned,
                            completionKey: next.completionKey,
                            organization: next.organization
                        )
                    }
                    .font(.ui(12.5, weight: .semibold))
                    .buttonStyle(.borderedProminent)
                    .disabled(vm.isExporting)
                } else {
                    Button("Done") {
                        vm.showShareAllSheet = false
                    }
                    .font(.ui(12.5, weight: .semibold))
                    .buttonStyle(.borderedProminent)
                }
            }
        }
        .padding(18)
        .frame(width: 560)
    }
}

struct InterfaceSheet: View {
    @ObservedObject var vm: AppViewModel

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Interface")
                .font(.ui(16, weight: .semibold))

            VStack(spacing: 10) {
                HStack {
                    Text("Appearance")
                        .font(.ui(12.5, weight: .medium))
                        .foregroundStyle(.secondary)
                    Spacer()
                    Picker("", selection: $vm.theme) {
                        ForEach(AppTheme.allCases) { mode in
                            Text(mode.rawValue).tag(mode)
                        }
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    .fixedSize()
                }
                .frame(height: 28)

                HStack {
                    Text("Text Scale")
                        .font(.ui(12.5, weight: .medium))
                        .foregroundStyle(.secondary)
                    Spacer()
                    HStack(spacing: 8) {
                        Button {
                            vm.fontScalePercent = max(85, vm.fontScalePercent - 5)
                        } label: {
                            Image(systemName: "minus")
                                .frame(width: 16, height: 16)
                        }
                        .disabled(vm.fontScalePercent <= 85)

                        Button {
                            vm.fontScalePercent = 100
                        } label: {
                            Text("\(vm.fontScalePercent)%")
                                .font(.ui(12.5, weight: .medium))
                                .monospacedDigit()
                                .foregroundStyle(.primary)
                                .frame(width: 52, alignment: .center)
                        }
                        .buttonStyle(.plain)
                        .disabled(vm.fontScalePercent == 100)
                        .help(vm.fontScalePercent == 100 ? "Default text scale" : "Click to reset to 100%")

                        Button {
                            vm.fontScalePercent = min(125, vm.fontScalePercent + 5)
                        } label: {
                            Image(systemName: "plus")
                                .frame(width: 16, height: 16)
                        }
                        .disabled(vm.fontScalePercent >= 125)
                    }
                }
                .frame(height: 28)
            }

            Divider()

            VStack(alignment: .leading, spacing: 10) {
                Text("Font")
                    .font(.ui(12.5, weight: .medium))
                    .foregroundStyle(.secondary)

                ForEach(InterfaceFontChoice.allCases) { choice in
                    let selected = (vm.uiFont == choice)
                    VStack(alignment: .leading, spacing: 6) {
                        Button {
                            vm.uiFont = choice
                        } label: {
                            HStack(spacing: 8) {
                                Image(systemName: selected ? "largecircle.fill.circle" : "circle")
                                    .foregroundStyle(selected ? Color.accentColor : .secondary)
                                Text(choice.rawValue)
                                    .font(choice.swiftUIFont(13.5, weight: .semibold, scale: vm.fontScale))
                                    .foregroundStyle(.primary)
                                Spacer()
                            }
                        }
                        .buttonStyle(.plain)

                        Text(choice.creditMarkdown)
                            .font(choice.swiftUIFont(11.5, scale: vm.fontScale))
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                            .padding(.leading, 22)
                    }
                    .padding(11)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(RoundedRectangle(cornerRadius: 8).fill(Color(nsColor: .controlBackgroundColor)))
                    .overlay(
                        RoundedRectangle(cornerRadius: 8)
                            .strokeBorder(selected ? Color.accentColor.opacity(0.6) : Color.clear, lineWidth: 1.5)
                    )
                    .contentShape(Rectangle())
                    .onTapGesture {
                        vm.uiFont = choice
                    }
                }
            }

            Spacer(minLength: 0)

            Divider()

            HStack {
                Spacer()
                Button("Done") {
                    vm.showInterfaceSheet = false
                }
                .font(.ui(12.5, weight: .semibold))
                .buttonStyle(.borderedProminent)
            }
        }
        .padding(18)
        .frame(width: 540, height: 480)
    }
}

struct MaxSizePopUpButton: NSViewRepresentable {
    @Binding var selection: Int
    let isEnabled: Bool
    let uiFont: InterfaceFontChoice
    let fontScalePercent: Int
    let singleProfileMiB: Double
    private let options: [(value: Int, title: String)] = [
        (100, "100 MiB"),
        (150, "150 MiB"),
        (180, "180 MiB"),
        (200, "200 MiB (Default)"),
        (250, "250 MiB"),
        (300, "300 MiB"),
    ]

    func makeCoordinator() -> Coordinator {
        Coordinator(self)
    }

    func makeNSView(context: Context) -> NSPopUpButton {
        let button = NSPopUpButton(frame: .zero, pullsDown: false)
        button.autoenablesItems = false
        button.target = context.coordinator
        button.action = #selector(Coordinator.changed(_:))
        button.addItems(withTitles: options.map { $0.title })
        sync(button)
        return button
    }

    func updateNSView(_ button: NSPopUpButton, context: Context) {
        context.coordinator.parent = self
        sync(button)
    }

    private func sync(_ button: NSPopUpButton) {
        let scale = CGFloat(fontScalePercent) / 100.0
        button.font = uiFont.nsFont(size: 13, scale: scale)
        button.isEnabled = isEnabled
        button.menu?.autoenablesItems = false

        for i in options.indices {
            button.item(at: i)?.isEnabled = (Double(options[i].value) < singleProfileMiB)
        }

        if isEnabled && Double(selection) >= singleProfileMiB {
            let fallback = options.last(where: { Double($0.value) < singleProfileMiB }) ?? options[0]
            if let fallbackIdx = options.firstIndex(where: { $0.value == fallback.value }) {
                button.selectItem(at: fallbackIdx)
            }
            DispatchQueue.main.async { selection = fallback.value }
        } else if let idx = options.firstIndex(where: { $0.value == selection }) {
            button.selectItem(at: idx)
        } else if let idx = options.firstIndex(where: { $0.value == 200 }) {
            button.selectItem(at: idx)
        }
    }

    final class Coordinator: NSObject {
        var parent: MaxSizePopUpButton
        init(_ parent: MaxSizePopUpButton) { self.parent = parent }

        @objc func changed(_ sender: NSPopUpButton) {
            let idx = sender.indexOfSelectedItem
            if idx >= 0 && idx < parent.options.count,
               Double(parent.options[idx].value) < parent.singleProfileMiB {
                parent.selection = parent.options[idx].value
            }
        }
    }
}

struct OrganizationPopUpButton: NSViewRepresentable {
    @Binding var selection: OrganizationMode
    let manufacturer: String?
    let uiFont: InterfaceFontChoice
    let fontScalePercent: Int

    func makeCoordinator() -> Coordinator {
        Coordinator(self)
    }

    func makeNSView(context: Context) -> NSPopUpButton {
        let button = NSPopUpButton(frame: .zero, pullsDown: false)
        button.autoenablesItems = false
        button.target = context.coordinator
        button.action = #selector(Coordinator.changed(_:))
        configureMenu(button)
        return button
    }

    func updateNSView(_ button: NSPopUpButton, context: Context) {
        context.coordinator.parent = self
        configureMenu(button)
    }

    private func configureMenu(_ button: NSPopUpButton) {
        let scale = CGFloat(fontScalePercent) / 100.0
        button.font = uiFont.nsFont(size: 14, scale: scale)
        button.removeAllItems()
        let appTitle = "Typeface Profile Generator"
        let makerTitle = manufacturer.map { "\($0) (Font Manufacturer)" } ?? "Font Manufacturer (Unavailable)"
        let emptyTitle = "(None)"

        button.addItems(withTitles: [appTitle, makerTitle, emptyTitle])
        button.menu?.autoenablesItems = false
        if let makerItem = button.item(at: 1) {
            makerItem.isEnabled = (manufacturer != nil)
        }

        if selection == .fontMaker && manufacturer == nil {
            DispatchQueue.main.async { selection = .appName }
        }

        switch selection {
        case .appName: button.selectItem(at: 0)
        case .fontMaker: button.selectItem(at: manufacturer != nil ? 1 : 0)
        case .empty: button.selectItem(at: 2)
        }
    }

    final class Coordinator: NSObject {
        var parent: OrganizationPopUpButton
        init(_ parent: OrganizationPopUpButton) { self.parent = parent }

        @objc func changed(_ sender: NSPopUpButton) {
            switch sender.indexOfSelectedItem {
            case 0: parent.selection = .appName
            case 1:
                if parent.manufacturer != nil {
                    parent.selection = .fontMaker
                }
            case 2: parent.selection = .empty
            default: break
            }
        }
    }
}
