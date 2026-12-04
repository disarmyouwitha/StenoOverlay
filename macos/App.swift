import AppKit
import SwiftUI
import UniformTypeIdentifiers

@main
struct StenoOverlayApp {
    @MainActor static func main() {
        let app = NSApplication.shared
        let delegate = AppDelegate()
        app.setActivationPolicy(.accessory)
        app.delegate = delegate
        withExtendedLifetime(delegate) { app.run() }
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate {
    private let session = PracticeSession()
    private var panel: PracticePanel!
    private var progressWindow: NSWindow?
    private var libraryWindow: NSWindow?
    private var statusItem: NSStatusItem!
    private var toggleItem: NSMenuItem!
    private var hasPosition = false

    func applicationDidFinishLaunching(_ notification: Notification) {
        panel = PracticePanel(session: session)
        panel.delegate = self
        let content = NSHostingView(rootView: PracticeView(
            session: session,
            hide: { [weak self] in self?.hideOverlay() }
        ))
        content.sizingOptions = []
        panel.contentView = content

        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        statusItem.button?.title = "Steno"
        statusItem.button?.setAccessibilityLabel("Steno menu")

        let menu = NSMenu()
        toggleItem = menu.addItem(withTitle: "Show Overlay", action: #selector(toggleOverlay), keyEquivalent: "")
        toggleItem.target = self
        let progress = menu.addItem(withTitle: "Practice Progress…", action: #selector(showProgress), keyEquivalent: "")
        progress.target = self
        let library = menu.addItem(withTitle: "Practice Library…", action: #selector(showPracticeLibrary), keyEquivalent: "")
        library.target = self
        let log = menu.addItem(withTitle: "Choose Plover Stroke Log…", action: #selector(choosePloverLog), keyEquivalent: "")
        log.target = self
        let practiceData = menu.addItem(withTitle: "Practice Data", action: nil, keyEquivalent: "")
        let dataMenu = NSMenu(title: "Practice Data")
        for (title, action) in [
            ("Export Practice Events…", #selector(exportPractice)),
            ("Back Up Practice Database…", #selector(backUpPractice)),
            ("Start Fresh Practice Profile…", #selector(createPracticeProfile)),
            ("Switch Practice Profile…", #selector(selectPracticeProfile))
        ] {
            dataMenu.addItem(withTitle: title, action: action, keyEquivalent: "").target = self
        }
        practiceData.submenu = dataMenu
        menu.addItem(.separator())
        let quit = menu.addItem(withTitle: "Quit Steno Overlay", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        quit.target = NSApp
        statusItem.menu = menu
        showOverlay()
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows: Bool) -> Bool {
        showOverlay()
        return true
    }

    func applicationWillTerminate(_ notification: Notification) {
        session.suspendCapture()
    }

    func windowDidBecomeKey(_ notification: Notification) {
        session.reloadPloverSettings()
        session.capturing = true
        session.resumeDrillTiming()
    }

    func windowDidResignKey(_ notification: Notification) {
        session.suspendCapture()
    }

    private func showOverlay() {
        session.reloadPloverSettings()
        let oldFrame = panel.frame
        if !hasPosition || !NSScreen.screens.contains(where: { $0.visibleFrame.contains(oldFrame) }) {
            let pointer = NSEvent.mouseLocation
            let screen = NSScreen.screens.first { $0.frame.contains(pointer) } ?? NSScreen.main
            if let frame = screen?.visibleFrame {
                panel.setFrameOrigin(NSPoint(x: frame.maxX - oldFrame.width - 22,
                                             y: frame.maxY - oldFrame.height - 22))
                hasPosition = true
            }
        }
        panel.orderFrontRegardless()
        toggleItem.title = "Hide Overlay"
    }

    private func hideOverlay() {
        panel.orderOut(nil)
        session.suspendCapture()
        toggleItem.title = "Show Overlay"
    }

    @objc private func showProgress() {
        if progressWindow == nil {
            let window = NSWindow(
                contentRect: NSRect(x: 0, y: 0, width: 460, height: 440),
                styleMask: [.titled, .closable, .miniaturizable, .resizable],
                backing: .buffered, defer: false
            )
            window.title = "Practice Progress"
            window.contentMinSize = NSSize(width: 350, height: 280)
            window.isReleasedWhenClosed = false
            window.contentView = NSHostingView(rootView: PracticeProgressView(session: session, startPractice: { [weak self] in
                guard let self else { return }
                self.session.openRecommendedPractice()
                self.showOverlay()
                self.panel.makeKey()
            }))
            window.center()
            progressWindow = window
        }
        NSApp.activate()
        progressWindow?.makeKeyAndOrderFront(nil)
    }

    @objc private func showPracticeLibrary() {
        if libraryWindow == nil {
            let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 540, height: 400),
                                  styleMask: [.titled, .closable, .miniaturizable, .resizable],
                                  backing: .buffered, defer: false)
            window.title = "Practice Library"
            window.contentMinSize = NSSize(width: 395, height: 285)
            window.isReleasedWhenClosed = false
            window.contentView = NSHostingView(rootView: PracticeLibraryView(session: session, openPractice: { [weak self] id in
                guard let self else { return }
                self.session.startLibraryPractice(setID: id)
                self.showOverlay()
                self.panel.makeKey()
            }))
            window.center()
            libraryWindow = window
        }
        NSApp.activate()
        libraryWindow?.makeKeyAndOrderFront(nil)
    }

    @objc private func exportPractice() {
        exportPracticeFile(backup: false)
    }

    @objc private func backUpPractice() {
        exportPracticeFile(backup: true)
    }

    private func exportPracticeFile(backup: Bool) {
        let panel = NSSavePanel()
        panel.title = backup ? "Back Up Practice Database" : "Export Practice Events"
        panel.allowedContentTypes = backup ? [UTType(filenameExtension: "sqlite3") ?? .data] : [.json]
        panel.nameFieldStringValue = backup ? "StenoOverlay Practice.sqlite3" : "StenoOverlay Events.json"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            if backup { try session.backUpPractice(to: url) } else { try session.exportPractice(to: url) }
        } catch {
            NSAlert(error: error).runModal()
        }
    }

    @objc private func createPracticeProfile() {
        let alert = NSAlert()
        alert.messageText = "Start a fresh practice profile?"
        alert.informativeText = "Your existing history and current session will be available under Switch Practice Profile."
        alert.addButton(withTitle: "Start Fresh")
        alert.addButton(withTitle: "Cancel")
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        do {
            try session.createPracticeProfile()
        } catch {
            NSAlert(error: error).runModal()
        }
    }

    @objc private func selectPracticeProfile() {
        let profiles = session.profiles.profiles
        let activeID = session.profiles.activeID
        let alert = NSAlert()
        alert.messageText = "Switch Practice Profile"
        guard profiles.count > 1 else {
            alert.informativeText = "There is one practice profile on this Mac."
            alert.addButton(withTitle: "OK")
            alert.runModal()
            return
        }
        let choices = NSPopUpButton(frame: NSRect(x: 0, y: 0, width: 240, height: 26))
        choices.setAccessibilityLabel("Practice profile")
        choices.addItems(withTitles: profiles.map { $0.id == activeID ? $0.name + " (current)" : $0.name })
        choices.selectItem(at: profiles.firstIndex { $0.id == activeID } ?? 0)
        alert.accessoryView = choices
        alert.addButton(withTitle: "Switch")
        alert.addButton(withTitle: "Cancel")
        guard alert.runModal() == .alertFirstButtonReturn, profiles.indices.contains(choices.indexOfSelectedItem) else { return }
        do {
            try session.selectPracticeProfile(profiles[choices.indexOfSelectedItem].id)
        } catch {
            NSAlert(error: error).runModal()
        }
    }

    @objc private func choosePloverLog() {
        let picker = NSOpenPanel()
        picker.title = "Choose Plover Stroke Log"
        picker.message = "Select the stroke log file configured in Plover’s Logging settings."
        picker.directoryURL = session.logURL.deletingLastPathComponent()
        picker.allowsMultipleSelection = false
        if picker.runModal() == .OK, let url = picker.url {
            session.logOverride = url
            session.source = .plover
        }
    }

    @objc private func toggleOverlay() {
        if panel.isVisible {
            hideOverlay()
        } else {
            showOverlay()
        }
    }
}
