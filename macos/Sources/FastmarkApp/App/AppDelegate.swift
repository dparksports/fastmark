import AppKit

final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private var windowControllers: [MainWindowController] = []
    private var pendingOpenURLs: [URL] = []
    private var didFinishLaunching = false
    private var openRecentMenu: NSMenu?

    func applicationDidFinishLaunching(_ notification: Notification) {
        didFinishLaunching = true
        AppSettings.shared.applyAppearance()
        buildMainMenu()

        // Drain URLs delivered by macOS Apple Events before launch finished
        if !pendingOpenURLs.isEmpty {
            let urls = pendingOpenURLs
            pendingOpenURLs.removeAll()
            for url in urls {
                openExternalURL(url)
            }
            NSApp.activate(ignoringOtherApps: true)
            return
        }

        // Check CLI file argument (skip executable name and macOS -psn flags)
        let args = CommandLine.arguments.dropFirst().filter { !$0.hasPrefix("-psn_") }
        if let firstArg = args.first {
            let wc = makeNewWindowController()
            wc.showWindow(nil)
            wc.openURL(URL(fileURLWithPath: firstArg))
            NSApp.activate(ignoringOtherApps: true)
            return
        }

        // Restore all windows from the previous session
        let sessionURLs = AppSettings.shared.openSessionFileURLs
        if !sessionURLs.isEmpty {
            for (idx, url) in sessionURLs.enumerated() {
                let wc = makeNewWindowController()
                if idx > 0, let prevFrame = windowControllers.dropLast().last?.window?.frame, let win = wc.window {
                    win.setFrameOrigin(NSPoint(x: prevFrame.origin.x + 24, y: prevFrame.origin.y - 24))
                }
                wc.showWindow(nil)
                let savedByte = AppSettings.shared.readingByte(for: url)
                wc.openURL(url, jumpToByte: savedByte)
            }
            NSApp.activate(ignoringOtherApps: true)
            return
        }

        let wc = makeNewWindowController()
        wc.showWindow(nil)
        NSApp.activate(ignoringOtherApps: true)

        // Fallback: restore single last opened document/folder if still present
        if let lastFile = AppSettings.shared.lastFileURL,
           FileManager.default.fileExists(atPath: lastFile.path) {
            let savedByte = AppSettings.shared.readingByte(for: lastFile)
            wc.openURL(lastFile, jumpToByte: savedByte)
        } else if let lastFolder = AppSettings.shared.lastFolderURL,
                  FileManager.default.fileExists(atPath: lastFolder.path) {
            wc.openFolder(lastFolder)
        }
    }

    func applicationWillTerminate(_ notification: Notification) {
        persistSession()
    }

    func application(_ sender: NSApplication, open urls: [URL]) {
        guard didFinishLaunching else {
            pendingOpenURLs.append(contentsOf: urls)
            return
        }
        for url in urls {
            openExternalURL(url)
        }
        NSApp.activate(ignoringOtherApps: true)
    }

    func application(_ sender: NSApplication, openFile filename: String) -> Bool {
        let url = URL(fileURLWithPath: filename)
        if didFinishLaunching {
            openExternalURL(url)
            NSApp.activate(ignoringOtherApps: true)
        } else {
            pendingOpenURLs.append(url)
        }
        return true
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        true
    }

    @objc func showAboutPanel() {
        let credits = NSMutableAttributedString()
        let style = NSMutableParagraphStyle()
        style.alignment = .center
        style.lineSpacing = 4

        let baseAttrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: 11),
            .foregroundColor: NSColor.secondaryLabelColor,
            .paragraphStyle: style
        ]
        credits.append(NSAttributedString(string: "Released under the Apache License 2.0\nMade with ❤️ in California.\n", attributes: baseAttrs))

        let linkAttrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: 11, weight: .medium),
            .foregroundColor: NSColor.linkColor,
            .link: URL(string: "https://github.com/dparksports/fastmark")!,
            .paragraphStyle: style
        ]
        credits.append(NSAttributedString(string: "github.com/dparksports/fastmark", attributes: linkAttrs))

        NSApp.orderFrontStandardAboutPanel(options: [
            .credits: credits
        ])
    }

    @objc func newWindowAction() {
        let wc = makeNewWindowController()
        wc.showWindow(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    @objc private func openRecentItemAction(_ sender: NSMenuItem) {
        guard let url = sender.representedObject as? URL else { return }
        openExternalURL(url)
        NSApp.activate(ignoringOtherApps: true)
    }

    @objc private func clearRecentMenuAction() {
        AppSettings.shared.clearRecentFiles()
    }

    // MARK: NSMenuDelegate (Open Recent)
    func menuNeedsUpdate(_ menu: NSMenu) {
        guard menu === openRecentMenu else { return }
        menu.removeAllItems()

        let recents = AppSettings.shared.recentFileURLs
        if recents.isEmpty {
            let empty = menu.addItem(withTitle: "No Recent Files", action: nil, keyEquivalent: "")
            empty.isEnabled = false
        } else {
            for url in recents {
                let folder = url.deletingLastPathComponent().lastPathComponent
                let item = menu.addItem(
                    withTitle: "\(url.lastPathComponent) — \(folder)",
                    action: #selector(openRecentItemAction(_:)),
                    keyEquivalent: ""
                )
                item.target = self
                item.representedObject = url
            }
            menu.addItem(.separator())
            let clear = menu.addItem(withTitle: "Clear Menu", action: #selector(clearRecentMenuAction), keyEquivalent: "")
            clear.target = self
        }
    }

    private func openExternalURL(_ url: URL) {
        var isDir: ObjCBool = false
        let exists = FileManager.default.fileExists(atPath: url.path, isDirectory: &isDir)
        let targetFolder = (exists && isDir.boolValue ? url : url.deletingLastPathComponent())
            .resolvingSymlinksInPath()
            .standardizedFileURL

        if let matching = windowControllers.first(where: {
            $0.currentFolderURL?.resolvingSymlinksInPath().standardizedFileURL == targetFolder
        }) {
            matching.showWindow(nil)
            matching.window?.makeKeyAndOrderFront(nil)
            matching.openURL(url)
            return
        }

        if let empty = windowControllers.first(where: { !$0.hasDocumentOrFolder }) {
            empty.showWindow(nil)
            empty.window?.makeKeyAndOrderFront(nil)
            empty.openURL(url)
            return
        }

        let wc = makeNewWindowController()
        if let prevFrame = windowControllers.dropLast().last?.window?.frame, let win = wc.window {
            let cascaded = NSPoint(x: prevFrame.origin.x + 24, y: prevFrame.origin.y - 24)
            win.setFrameOrigin(cascaded)
        }
        wc.showWindow(nil)
        wc.window?.makeKeyAndOrderFront(nil)
        wc.openURL(url)
    }

    private func makeNewWindowController() -> MainWindowController {
        let wc = MainWindowController()
        wc.onWindowWillClose = { [weak self, weak wc] in
            guard let self, let wc else { return }
            self.windowControllers.removeAll { $0 === wc }
            self.persistSession()
        }
        wc.onSessionChanged = { [weak self] in
            self?.persistSession()
        }
        windowControllers.append(wc)
        return wc
    }

    private func persistSession() {
        let urls = windowControllers.compactMap(\.currentFileURL)
        AppSettings.shared.setOpenSessionFiles(urls)
    }

    private func buildMainMenu() {
        let mainMenu = NSMenu()

        // App menu
        let appItem = NSMenuItem()
        let appMenu = NSMenu()
        appMenu.addItem(withTitle: "About Fastmark", action: #selector(showAboutPanel), keyEquivalent: "")
        appMenu.addItem(.separator())
        appMenu.addItem(withTitle: "Hide Fastmark", action: #selector(NSApplication.hide(_:)), keyEquivalent: "h")
        let hideOthers = appMenu.addItem(withTitle: "Hide Others", action: #selector(NSApplication.hideOtherApplications(_:)), keyEquivalent: "h")
        hideOthers.keyEquivalentModifierMask = [.command, .option]
        appMenu.addItem(withTitle: "Show All", action: #selector(NSApplication.unhideAllApplications(_:)), keyEquivalent: "")
        appMenu.addItem(.separator())
        appMenu.addItem(withTitle: "Quit Fastmark", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        appItem.submenu = appMenu
        mainMenu.addItem(appItem)

        // File menu
        let fileItem = NSMenuItem()
        let fileMenu = NSMenu(title: "File")
        let newWin = fileMenu.addItem(withTitle: "New Window", action: #selector(newWindowAction), keyEquivalent: "n")
        newWin.target = self
        fileMenu.addItem(.separator())
        let openFile = fileMenu.addItem(withTitle: "Open File…", action: #selector(MainWindowController.promptOpenFile), keyEquivalent: "o")
        openFile.target = nil
        let openFolder = fileMenu.addItem(withTitle: "Open Folder…", action: #selector(MainWindowController.promptOpenFolder), keyEquivalent: "o")
        openFolder.keyEquivalentModifierMask = [.command, .shift]

        let recentItem = NSMenuItem(title: "Open Recent", action: nil, keyEquivalent: "")
        let recentMenu = NSMenu(title: "Open Recent")
        recentMenu.delegate = self
        recentItem.submenu = recentMenu
        openRecentMenu = recentMenu
        fileMenu.addItem(recentItem)

        fileMenu.addItem(.separator())
        fileMenu.addItem(withTitle: "Close Window", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        fileItem.submenu = fileMenu
        mainMenu.addItem(fileItem)

        // Edit / Find menu
        let editItem = NSMenuItem()
        let editMenu = NSMenu(title: "Edit")
        editMenu.addItem(withTitle: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        editMenu.addItem(withTitle: "Select All", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        editMenu.addItem(.separator())
        editMenu.addItem(withTitle: "Find…", action: #selector(MainWindowController.showFindAction), keyEquivalent: "f")
        let folderFind = editMenu.addItem(withTitle: "Search Folder…", action: #selector(MainWindowController.focusFolderSearchAction), keyEquivalent: "f")
        folderFind.keyEquivalentModifierMask = [.command, .shift]
        editMenu.addItem(withTitle: "Find Next", action: #selector(MainWindowController.findNextAction), keyEquivalent: "g")
        let findPrev = editMenu.addItem(withTitle: "Find Previous", action: #selector(MainWindowController.findPreviousAction), keyEquivalent: "g")
        findPrev.keyEquivalentModifierMask = [.command, .shift]
        editItem.submenu = editMenu
        mainMenu.addItem(editItem)

        // View menu
        let viewItem = NSMenuItem()
        let viewMenu = NSMenu(title: "View")
        let toggleSidebar = viewMenu.addItem(withTitle: "Toggle Files Sidebar", action: #selector(MainWindowController.toggleSidebarAction), keyEquivalent: "s")
        toggleSidebar.keyEquivalentModifierMask = [.command, .control]
        let toggleOutline = viewMenu.addItem(withTitle: "Toggle Document Navigator", action: #selector(MainWindowController.toggleOutlineAction), keyEquivalent: "i")
        toggleOutline.keyEquivalentModifierMask = [.command, .option]
        viewMenu.addItem(.separator())
        let serif = viewMenu.addItem(withTitle: "Toggle Sans / Serif Font", action: #selector(MainWindowController.toggleFontStyleAction), keyEquivalent: "r")
        serif.keyEquivalentModifierMask = [.command, .shift]
        viewMenu.addItem(.separator())
        viewMenu.addItem(withTitle: "Actual Size", action: #selector(MainWindowController.zoomResetAction), keyEquivalent: "0")
        viewMenu.addItem(withTitle: "Zoom In", action: #selector(MainWindowController.zoomInAction), keyEquivalent: "+")
        viewMenu.addItem(withTitle: "Zoom Out", action: #selector(MainWindowController.zoomOutAction), keyEquivalent: "-")
        viewMenu.addItem(.separator())
        let appSub = NSMenuItem(title: "Appearance", action: nil, keyEquivalent: "")
        let appSubMenu = NSMenu(title: "Appearance")
        appSubMenu.addItem(withTitle: "Match System", action: #selector(MainWindowController.setAppearanceSystem), keyEquivalent: "")
        appSubMenu.addItem(withTitle: "Light", action: #selector(MainWindowController.setAppearanceLight), keyEquivalent: "")
        appSubMenu.addItem(withTitle: "Dark", action: #selector(MainWindowController.setAppearanceDark), keyEquivalent: "")
        appSub.submenu = appSubMenu
        viewMenu.addItem(appSub)
        viewMenu.addItem(.separator())
        let fullScreen = viewMenu.addItem(withTitle: "Enter Full Screen", action: #selector(NSWindow.toggleFullScreen(_:)), keyEquivalent: "f")
        fullScreen.keyEquivalentModifierMask = [.command, .control]
        viewItem.submenu = viewMenu
        mainMenu.addItem(viewItem)

        // Window menu
        let windowItem = NSMenuItem()
        let windowMenu = NSMenu(title: "Window")
        windowMenu.addItem(withTitle: "Minimize", action: #selector(NSWindow.performMiniaturize(_:)), keyEquivalent: "m")
        windowMenu.addItem(withTitle: "Zoom", action: #selector(NSWindow.performZoom(_:)), keyEquivalent: "")
        windowItem.submenu = windowMenu
        mainMenu.addItem(windowItem)
        NSApp.windowsMenu = windowMenu

        NSApp.mainMenu = mainMenu
    }
}
