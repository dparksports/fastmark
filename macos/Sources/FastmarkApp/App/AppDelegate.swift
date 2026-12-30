import AppKit

final class AppDelegate: NSObject, NSApplicationDelegate {
    private var mainWindowController: MainWindowController?

    func applicationDidFinishLaunching(_ notification: Notification) {
        AppSettings.shared.applyAppearance()
        buildMainMenu()

        let wc = MainWindowController()
        mainWindowController = wc
        wc.showWindow(nil)
        NSApp.activate(ignoringOtherApps: true)

        // Check CLI file argument (skip executable name and macOS -psn flags)
        let args = CommandLine.arguments.dropFirst().filter { !$0.hasPrefix("-psn_") }
        if let firstArg = args.first {
            let url = URL(fileURLWithPath: firstArg)
            wc.openURL(url)
            return
        }

        // Restore last opened document/folder if still present
        if let lastFile = AppSettings.shared.lastFileURL,
           FileManager.default.fileExists(atPath: lastFile.path) {
            wc.openURL(lastFile)
        } else if let lastFolder = AppSettings.shared.lastFolderURL,
                  FileManager.default.fileExists(atPath: lastFolder.path) {
            wc.openFolder(lastFolder)
        }
    }

    func application(_ sender: NSApplication, openFile filename: String) -> Bool {
        mainWindowController?.openURL(URL(fileURLWithPath: filename))
        return true
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        true
    }

    private func buildMainMenu() {
        let mainMenu = NSMenu()

        // App menu
        let appItem = NSMenuItem()
        let appMenu = NSMenu()
        appMenu.addItem(withTitle: "About Fastmark", action: #selector(NSApplication.orderFrontStandardAboutPanel(_:)), keyEquivalent: "")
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
        let openFile = fileMenu.addItem(withTitle: "Open File…", action: #selector(MainWindowController.promptOpenFile), keyEquivalent: "o")
        openFile.target = nil
        let openFolder = fileMenu.addItem(withTitle: "Open Folder…", action: #selector(MainWindowController.promptOpenFolder), keyEquivalent: "o")
        openFolder.keyEquivalentModifierMask = [.command, .shift]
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
        let wideTables = viewMenu.addItem(withTitle: "Toggle Wide Tables", action: #selector(MainWindowController.toggleWideTablesAction), keyEquivalent: "t")
        wideTables.keyEquivalentModifierMask = [.command, .shift]
        let tableSub = NSMenuItem(title: "Table Width", action: nil, keyEquivalent: "")
        let tableSubMenu = NSMenu(title: "Table Width")
        tableSubMenu.addItem(withTitle: "Auto (Fit Monitor)", action: #selector(MainWindowController.setTableWidthAuto), keyEquivalent: "")
        tableSubMenu.addItem(withTitle: "Always Wide", action: #selector(MainWindowController.setTableWidthWide), keyEquivalent: "")
        tableSubMenu.addItem(withTitle: "Reading Column", action: #selector(MainWindowController.setTableWidthColumn), keyEquivalent: "")
        tableSub.submenu = tableSubMenu
        viewMenu.addItem(tableSub)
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
