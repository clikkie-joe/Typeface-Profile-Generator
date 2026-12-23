import AppKit
import CoreText
import SwiftUI

@main
struct TypefaceProfileGeneratorApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) var appDelegate
    @ObservedObject private var vm = AppViewModel.shared

    var body: some Scene {
        WindowGroup("Typeface Profile Generator") {
            ContentView(vm: vm)
                .frame(minWidth: 780, minHeight: 580)
        }
        .windowStyle(.titleBar)
        .defaultSize(width: 860, height: 720)
        .commands {
            CommandGroup(replacing: .appInfo) {
                Button("About Typeface Profile Generator") {
                    let profileURL = URL(string: "https://github.com/clikkie-joe")!
                    let style = NSMutableParagraphStyle()
                    style.alignment = .center
                    let credits = NSAttributedString(
                        string: "github.com/clikkie-joe",
                        attributes: [
                            .link: profileURL,
                            .font: NSFont.systemFont(ofSize: 11),
                            .paragraphStyle: style,
                        ]
                    )
                    NSApp.orderFrontStandardAboutPanel(options: [
                        .applicationName: "Typeface Profile Generator",
                        .applicationVersion: "1.032",
                        .version: "33",
                        .credits: credits,
                    ])
                }
                Divider()
                Button("Visit GitHub Page…") {
                    if let url = URL(string: "https://github.com/clikkie-joe/Typeface-Profile-Generator") {
                        NSWorkspace.shared.open(url)
                    }
                }
            }
            CommandGroup(after: .toolbar) {
                Menu("Appearance") {
                    Picker("", selection: $vm.theme) {
                        ForEach(AppTheme.allCases) { mode in
                            Text(mode.rawValue).tag(mode)
                        }
                    }
                    .labelsHidden()
                    .pickerStyle(.inline)
                }
                Button("Interface…") {
                    vm.showInterfaceSheet = true
                }
            }
        }
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.regular)
        AppViewModel.shared.applyAppearance(animated: false)
        for fontFile in ["RedHatText-VariableFont_wght", "Inter-VariableFont_opsz,wght"] {
            if let fontURL = Bundle.main.url(forResource: fontFile, withExtension: "ttf") {
                CTFontManagerRegisterFontsForURL(fontURL as CFURL, .process, nil)
            }
        }
        NSApp.activate(ignoringOtherApps: true)
    }

    func application(_ application: NSApplication, open urls: [URL]) {
        DispatchQueue.main.async {
            AppViewModel.shared.addURLs(urls)
        }
    }

    func applicationWillTerminate(_ notification: Notification) {
        let fm = FileManager.default
        let tmp = fm.temporaryDirectory
        if let entries = try? fm.contentsOfDirectory(at: tmp, includingPropertiesForKeys: nil) {
            for item in entries where item.lastPathComponent.hasPrefix("TypefaceProfile") {
                try? fm.removeItem(at: item)
            }
        }
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        true
    }
}
