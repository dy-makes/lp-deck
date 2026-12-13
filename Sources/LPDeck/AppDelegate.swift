import AppKit
import Carbon.HIToolbox
import MusicCore
import SwiftUI

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuItemValidation {
    private let model = AppModel()
    private var statusItem: NSStatusItem?
    private var keyMonitor: Any?
    private lazy var lpModel = LPModel(app: model)
    private var lpPanel: NSPanel?
    /// Editor windows by title; while any is open the app is regular so it can take the keyboard.
    private var windows: [String: NSWindow] = [:]
    private var hotKey: EventHotKeyRef?
    /// Hidden shows the desktop again; music and the playlist queue keep going.
    private var hidden = UserDefaults.standard.bool(forKey: Defaults.lpHidden) {
        didSet { UserDefaults.standard.set(hidden, forKey: Defaults.lpHidden) }
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        installStatusItem()
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self, event.window === self.lpPanel, self.lpKey(event) else { return event }
            return nil
        }
        model.start()
        NotificationCenter.default.addObserver(
            self, selector: #selector(screensChanged),
            name: NSApplication.didChangeScreenParametersNotification, object: nil
        )
        lpModel.editLyrics = { [weak self] in self?.showLyricsEditor() }
        lpModel.findLyrics = { [weak self] in self?.showLyricsSearch() }
        installEditMenu()
        installHotKey()
        showLP()
        log.info("LP Deck started")
    }

    func validateMenuItem(_ item: NSMenuItem) -> Bool {
        if item.action == #selector(toggleShown) {
            item.title = hidden ? "Show Turntable" : "Hide Turntable"
            return true
        }
        if item.action == #selector(pickFinish(_:)) {
            item.state = item.representedObject as? String == lpModel.finish.rawValue ? .on : .off
            return true
        }
        if item.action == #selector(showRecordEditor) { return lpModel.current != nil }
        if item.action == #selector(showLyricsEditor) || item.action == #selector(showLyricsSearch) {
            return lpModel.current.map { MusicID.isValid($0.id) } ?? false
        }
        return true
    }

    /// Menu-bar apps have no Edit menu, and without one ⌘V and friends do nothing.
    private func installEditMenu() {
        let edit = NSMenu(title: "Edit")
        edit.addItem(withTitle: "Undo", action: Selector(("undo:")), keyEquivalent: "z")
        edit.addItem(withTitle: "Cut", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        edit.addItem(withTitle: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        edit.addItem(withTitle: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        edit.addItem(withTitle: "Select All", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        let app = NSMenuItem(), item = NSMenuItem()
        app.submenu = NSMenu()
        item.submenu = edit
        let menu = NSMenu()
        menu.addItem(app)
        menu.addItem(item)
        NSApp.mainMenu = menu
    }

    @objc private func showLyricsEditor() {
        guard let track = lpModel.current, MusicID.isValid(track.id) else { return }
        open("Lyrics", LyricsEditor(model: lpModel, track: track) { [weak self] in self?.windows["Lyrics"]?.close() })
    }

    @objc private func showLyricsSearch() {
        guard let track = lpModel.current, MusicID.isValid(track.id) else { return }
        open("Find Lyrics", LyricsSearch(model: lpModel, track: track) { [weak self] in self?.windows["Find Lyrics"]?.close() })
    }

    @objc private func showRecordEditor() {
        guard let track = lpModel.current else { return }
        open("Record Design", RecordEditor(model: lpModel, track: track) { [weak self] in self?.windows["Record Design"]?.close() })
    }

    private func open(_ title: String, _ view: some View) {
        windows[title]?.close()
        let window = NSWindow(contentViewController: NSHostingController(rootView: view))
        window.title = title
        window.styleMask = [.titled, .closable]
        window.isReleasedWhenClosed = false
        window.center()
        windows[title] = window
        // A menu-bar app may not take the keyboard from others, so it is a regular app while typing.
        NSApp.setActivationPolicy(.regular)
        NotificationCenter.default.addObserver(self, selector: #selector(windowClosed), name: NSWindow.willCloseNotification, object: window)
        window.makeKeyAndOrderFront(nil)
        DispatchQueue.main.async { NSApp.activate(ignoringOtherApps: true) }
    }

    @objc private func windowClosed(_ note: Notification) {
        guard let window = note.object as? NSWindow, let title = windows.first(where: { $0.value === window })?.key else { return }
        NotificationCenter.default.removeObserver(self, name: NSWindow.willCloseNotification, object: window)
        windows[title] = nil
        if windows.isEmpty { NSApp.setActivationPolicy(.accessory) }
    }

    private func installStatusItem() {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        item.button?.image = AppIcon.menuBar
        item.button?.image?.accessibilityDescription = "LP Deck"
        let menu = NSMenu()
        let shown = NSMenuItem(title: "Hide Turntable", action: #selector(toggleShown), keyEquivalent: "l")
        shown.keyEquivalentModifierMask = [.control, .option]
        shown.target = self
        menu.addItem(shown)
        menu.addItem(.separator())
        let colors = NSMenu()
        for finish in DeckFinish.allCases {
            let option = NSMenuItem(title: finish.title, action: #selector(pickFinish(_:)), keyEquivalent: "")
            option.target = self
            option.representedObject = finish.rawValue
            colors.addItem(option)
        }
        let color = NSMenuItem(title: "Turntable Color", action: nil, keyEquivalent: "")
        color.submenu = colors
        menu.addItem(color)
        let edit = NSMenuItem(title: "Edit Lyrics…", action: #selector(showLyricsEditor), keyEquivalent: "e")
        edit.target = self
        menu.addItem(edit)
        let find = NSMenuItem(title: "Find Lyrics…", action: #selector(showLyricsSearch), keyEquivalent: "f")
        find.target = self
        menu.addItem(find)
        let design = NSMenuItem(title: "Edit Record Design…", action: #selector(showRecordEditor), keyEquivalent: "d")
        design.target = self
        menu.addItem(design)
        menu.addItem(.separator())
        menu.addItem(NSMenuItem(title: "Quit LP Deck", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q"))
        item.menu = menu
        statusItem = item
    }

    // MARK: Scene

    @objc private func pickFinish(_ item: NSMenuItem) {
        guard let raw = item.representedObject as? String, let finish = DeckFinish(rawValue: raw) else { return }
        lpModel.finish = finish
    }

    /// The scene covers the desktop and its icons, but stays below every normal window.
    private func showLP() {
        guard let screen = NSScreen.screens.first else { return }
        lpPanel?.orderOut(nil)
        let panel = KeyPanel(
            contentRect: screen.frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false
        )
        panel.level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.desktopIconWindow)) + 1)
        panel.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle]
        panel.hasShadow = false
        panel.backgroundColor = .black
        let insets = EdgeInsets(
            top: screen.frame.maxY - screen.visibleFrame.maxY, leading: 0,
            bottom: screen.visibleFrame.minY - screen.frame.minY, trailing: 0
        )
        let host = NSHostingView(rootView: LPView(model: lpModel, app: model, insets: insets).ignoresSafeArea())
        host.sizingOptions = []
        panel.contentView = host
        panel.setFrame(screen.frame, display: true)
        // Behind other desktop-level widgets (sticky notes).
        if !hidden { panel.orderBack(nil) }
        lpPanel = panel
        lpModel.active = true
        lpModel.start()
    }

    /// Shortcuts while the LP scene has been clicked: Space, ← →, L for lyrics, P for playlists.
    private func lpKey(_ event: NSEvent) -> Bool {
        guard !event.isARepeat, event.modifierFlags.intersection([.command, .control, .option]).isEmpty else { return false }
        switch event.keyCode {
        case 49: lpModel.togglePlay()
        case 123: lpModel.step(-1)
        case 124: lpModel.step(1)
        // Key positions, not letters: with a Korean input source S and L type ㄴ and ㅣ.
        case 37: lpModel.toggleLyrics()
        case 35: withAnimation(.spring(duration: 0.6, bounce: 0.15)) { lpModel.shelfShown.toggle() }
        default: return false
        }
        return true
    }

    /// Fades the scene out to show the desktop, or back in.
    @objc private func toggleShown() {
        hidden.toggle()
        guard let panel = lpPanel else { return }
        if hidden {
            NSAnimationContext.runAnimationGroup({ $0.duration = 0.35; panel.animator().alphaValue = 0 }) { [weak self] in
                MainActor.assumeIsolated { if self?.hidden == true { panel.orderOut(nil) } }
            }
        } else {
            panel.alphaValue = 0
            panel.orderBack(nil)
            NSAnimationContext.runAnimationGroup { $0.duration = 0.35; panel.animator().alphaValue = 1 }
        }
    }

    /// ⌃⌥L from any app. A Carbon hot key needs no Accessibility permission.
    private func installHotKey() {
        var pressed = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        InstallEventHandler(GetApplicationEventTarget(), { _, _, context in
            guard let context else { return noErr }
            let me = Unmanaged<AppDelegate>.fromOpaque(context).takeUnretainedValue()
            MainActor.assumeIsolated { me.toggleShown() }
            return noErr
        }, 1, &pressed, Unmanaged.passUnretained(self).toOpaque(), nil)
        RegisterEventHotKey(UInt32(kVK_ANSI_L), UInt32(controlKey | optionKey),
                            EventHotKeyID(signature: 0x4C50_444B, id: 1), GetApplicationEventTarget(), 0, &hotKey)
    }

    @objc private func screensChanged() {
        showLP()
    }

}

/// A borderless panel may take the keyboard once clicked, without bringing the app forward.
private final class KeyPanel: NSPanel {
    override var canBecomeKey: Bool { true }
}
