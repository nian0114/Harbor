import AppKit
import CryptoKit
import HarborKit

/// Only explicit program selections belong here. Launch arguments may contain secrets.
struct RemoteAppFavorites {
    let dataDir: URL
    let hostID: String
    let file: URL
    init(dataDir: URL, hostID: String) {
        self.dataDir = dataDir
        self.hostID = hostID
        let key = SHA256.hash(data:Data(hostID.utf8)).map { String(format:"%02x",$0) }.joined()
        file = dataDir.appendingPathComponent("remote-app-favorites").appendingPathComponent(key + ".json")
    }

    func load() throws -> [String] {
        let data: Data
        do { data = try Data(contentsOf:file) }
        catch CocoaError.fileReadNoSuchFile { return [] }
        let programs = try JSONDecoder().decode([String].self,from:data)
        guard programs.count <= 64, Set(programs).count == programs.count,
              programs.allSatisfy({ RemoteAppLaunchRequest(program:$0)?.program == $0 })
        else { throw CocoaError(.fileReadCorruptFile) }
        return programs
    }

    func update(_ raw: String, add: Bool) throws {
        guard let program = RemoteAppLaunchRequest(program:raw)?.program else { throw CocoaError(.validationMissingMandatoryProperty) }
        var programs = try load()
        if add {
            guard !programs.contains(program) else { return }
            guard programs.count < 64 else { throw CocoaError(.fileWriteOutOfSpace) }
            programs.insert(program,at:0)
        } else {
            guard let index = programs.firstIndex(of:program) else { return }
            programs.remove(at:index)
        }
        try FileManager.default.createDirectory(at:file.deletingLastPathComponent(),withIntermediateDirectories:true,
                                               attributes:[.posixPermissions:0o700])
        try JSONEncoder().encode(programs).write(to:file,options:.atomic)
    }
}

final class RemoteAppFavoritesMenu: NSPopUpButton, NSMenuDelegate {
    private let favorites: RemoteAppFavorites
    private let applications: URL
    private let program, arguments, directory, error: NSTextField
    private weak var sheet: HModal?
    private weak var windows: RemoteAppWindows?
    private weak var session: RdSession?
    private var selection: RemoteAppListing?
    private struct CatalogChoice {
        let value: String
        let entry: RemoteAppListing
    }
    var catalogAllowed: () -> Bool = { false }
    private let search = NSSearchField()

    init(_ favorites: RemoteAppFavorites, sheet: HModal, program: NSTextField, arguments: NSTextField,
         directory: NSTextField, error: NSTextField, windows: RemoteAppWindows? = nil, session: RdSession? = nil,
         applications: URL = RemoteAppShortcut.applications) {
        self.applications = applications
        self.session = session
        self.windows = windows
        self.favorites = favorites
        self.sheet = sheet
        self.program = program
        self.arguments = arguments
        self.directory = directory
        self.error = error
        super.init(frame:.zero,pullsDown:true)
        addItem(withTitle:L("此主机的收藏应用"))
        menu?.delegate = self
        menu?.autoenablesItems = false
        setAccessibilityIdentifier("remote-app-favorites")
        if session != nil {
            NotificationCenter.default.addObserver(self,selector:#selector(catalogChanged(_:)),
                                                   name:RdSession.catalogChanged,object:nil)
            refreshSearch()
        }
    }
    @objc private func catalogChanged(_ notification: Notification) {
        guard let owner = notification.object as? RdSession, owner === session else { return }
        refreshSearch()
    }
    private func refreshSearch() {
        guard let sheet else { return }
        let available = session?.catalog.entries.isEmpty == false
        if available && search.superview == nil {
            search.placeholderString = L("搜索 Helper 应用、路径或别名")
            search.setAccessibilityIdentifier("remote-app-catalog-search")
            search.target = self
            search.action = #selector(searchCatalog)
            search.sendsSearchStringImmediately = false
            search.sendsWholeSearchString = true
            sheet.addBody(search,before:self)
        }
        if !available { search.stringValue = "" }
        search.isHidden = !available
        let failure = L("Helper 应用目录刷新失败")
        if session?.catalog.refreshFailed == true {
            if error.stringValue.isEmpty { error.stringValue = failure }
        } else if error.stringValue == failure {
            error.stringValue = ""
        }
        if sheet.window != nil { sheet.refitToContent() }
    }
    required init?(coder: NSCoder) { fatalError() }

    func menuNeedsUpdate(_ menu: NSMenu) {
        while menu.numberOfItems > 1 { menu.removeItem(at:1) }
        if let inbox = session?.catalog {
            if catalogAllowed() {
                let title = inbox.waiting ? L("取消接收 Helper 应用列表") : L("接收一次 Helper 应用列表")
                let toggle = menu.addItem(withTitle:title,action:#selector(changeReception(_:)),keyEquivalent:"")
                toggle.target = self
                toggle.tag = inbox.waiting ? 0 : 1
                if !inbox.entries.isEmpty || inbox.refreshFailed {
                    menu.addItem(withTitle:L("清除本次连接的 Helper 应用列表"),action:#selector(clearCatalog),keyEquivalent:"").target = self
                }
            }
            if inbox.refreshFailed {
                menu.addItem(withTitle:L("Helper 应用目录刷新失败"),action:nil,keyEquivalent:"").isEnabled = false
            }
            if !inbox.entries.isEmpty {
                let title = inbox.refreshFailed ? L("上次收到的 Helper 应用") : L("本次连接的 Helper 应用")
                menu.addItem(withTitle:title,action:nil,keyEquivalent:"").submenu = results(inbox.entries)
            }
        }
        guard let programs = try? favorites.load() else {
            menu.addItem(withTitle:L("无法读取收藏应用"),action:nil,keyEquivalent:"").isEnabled = false
            return
        }
        let current = RemoteAppLaunchRequest(program:program.stringValue)?.program
        let saved = current.map(programs.contains) ?? false
        let command = menu.addItem(withTitle:saved ? L("取消收藏当前应用") : L("在本机收藏当前路径或别名"),
                                   action:saved ? #selector(removeFavorite) : #selector(saveFavorite),keyEquivalent:"")
        command.target = self
        command.isEnabled = current != nil && (saved || programs.count < 64)
        let installed = current.map { RemoteAppShortcut.installed($0,favorites:favorites,applications:applications) } ?? false
        if saved, let current {
            let action = installed ? #selector(updateShortcut(_:)) : #selector(createShortcut(_:))
            let shortcut = menu.addItem(withTitle:installed ? L("更新 Mac 启动应用…") : L("创建 Mac 启动应用…"),action:action,keyEquivalent:"")
            shortcut.target = self
            shortcut.representedObject = session?.catalog.entries.first { entry in
                entry.alias.map { "||" + $0.lowercased() == current.lowercased() } ?? false
            }?.icon
            if let windows, !windows.invalidated {
                let choices = NSMenu()
                for (_,entry) in windows.entries.sorted(by:{ $0.key < $1.key }) {
                    guard let icon = entry.icon, entry.state.extendedStyle & 0x08000080 == 0 else { continue }
                    let name = entry.state.title.isEmpty ? L("未命名窗口") : String(entry.state.title.prefix(80))
                    let item = choices.addItem(withTitle:name,action:action,keyEquivalent:"")
                    item.target = self
                    item.image = NSImage(cgImage:icon.pixels,size:NSSize(width:20,height:20))
                    item.representedObject = icon
                }
                if !choices.items.isEmpty {
                    menu.addItem(withTitle:installed ? L("使用窗口图标更新启动应用") : L("使用窗口图标创建启动应用"),action:nil,keyEquivalent:"").submenu = choices
                }
            }
        }
        if installed {
            menu.addItem(withTitle:L("将 Mac 启动应用移到废纸篓"),action:#selector(trashShortcut),keyEquivalent:"").target = self
        }
        if programs.count == 64 {
            menu.addItem(withTitle:L("已达到 64 个收藏上限"),action:nil,keyEquivalent:"").isEnabled = false
        }
        menu.addItem(withTitle:L("从剪贴板导入 Helper 应用列表…"),action:#selector(importCatalog),keyEquivalent:"").target = self
        if !programs.isEmpty { menu.addItem(.separator()) }
        for path in programs {
            let item = menu.addItem(withTitle:path,action:#selector(choose(_:)),keyEquivalent:"")
            item.target = self
            if let entry = session?.catalog.entries.first(where: {
                $0.alias.map { path.caseInsensitiveCompare("||" + $0) == .orderedSame } ?? false
            }) {
                item.representedObject = CatalogChoice(value:path,entry:entry)
                item.toolTip = entry.path.isEmpty ? path : entry.path
                item.image = entry.icon?.image
            } else {
                item.representedObject = path
                item.toolTip = path
            }
        }
    }

    @objc private func changeReception(_ sender:NSMenuItem) {
        guard catalogAllowed(), let session, !session.exited else { return }
        let allow = sender.tag == 1
        guard allow != session.catalog.waiting else { return }
        session.allowCatalog(allow)
    }

    @objc private func clearCatalog() {
        guard catalogAllowed(), let session, !session.exited else { return }
        session.clearCatalog()
    }

    @objc private func searchCatalog() {
        results(session?.catalog.entries ?? []).popUp(positioning:nil,at:NSPoint(x:0,y:search.bounds.maxY),in:search)
    }

    var publicationPasteboard: NSPasteboard = .general
    @objc private func copyPublicationValue(_ item: NSMenuItem) {
        let choice = item.representedObject as? CatalogChoice
        if let choice, !current(choice.entry) { return }
        guard let value = choice?.value ?? (item.representedObject as? String), !value.isEmpty else { return }
        publicationPasteboard.clearContents()
        publicationPasteboard.setString(value,forType:.string)
    }

    func results(_ entries: [RemoteAppListing]) -> NSMenu {
        let menu = NSMenu()
        menu.autoenablesItems = false
        for entry in entries where entry.matches(search.stringValue) {
            let title = entry.alias == nil ? String(format:L("%@（未发布）"),entry.name) : entry.name
            let item = menu.addItem(withTitle:title,action:#selector(choose(_:)),keyEquivalent:"")
            item.target = self
            item.image = entry.icon?.image
            item.toolTip = entry.path
            if let alias = entry.alias {
                let path = "||" + alias
                item.representedObject = session == nil ? path as Any : CatalogChoice(value:path,entry:entry) as Any
            } else {
                item.action = nil
                let publication = NSMenu()
                for (title,value) in [(L("复制程序路径"),entry.path),
                                      (L("复制 RDS 单应用发布命令"),RemoteAppPolicy.allowListCommand)] where !value.isEmpty {
                    let copy = publication.addItem(withTitle:title,action:#selector(copyPublicationValue(_:)),keyEquivalent:"")
                    copy.target = self
                    copy.representedObject = session == nil ? value as Any : CatalogChoice(value:value,entry:entry) as Any
                }
                item.submenu = publication
            }
        }
        if menu.items.isEmpty {
            menu.addItem(withTitle:L("没有匹配的应用"),action:nil,keyEquivalent:"").isEnabled = false
        }
        return menu
    }

    @objc private func importCatalog() {
        guard let choices = catalogMenu(from:.general) else {
            error.stringValue = L("剪贴板中没有有效的 Harbor Helper 应用列表。")
            sheet?.refitToContent()
            return
        }
        choices.popUp(positioning:nil,at:NSPoint(x:0,y:bounds.maxY),in:self)
    }
    func catalogMenu(from pasteboard: NSPasteboard) -> NSMenu? {
        guard let text = pasteboard.string(forType:.string), let aliases = RemoteAppCatalog.decode(text) else { return nil }
        return catalogMenu(aliases)
    }
    func catalogMenu(_ aliases: [String]) -> NSMenu {
        let choices = NSMenu()
        for name in aliases {
            let item = choices.addItem(withTitle:name,action:#selector(choose(_:)),keyEquivalent:"")
            item.representedObject = "||" + name
            item.target = self
        }
        return choices
    }

    private func current(_ entry:RemoteAppListing) -> Bool {
        guard session?.catalog.entries.contains(where:{
            $0.id == entry.id && $0.alias == entry.alias && $0.path == entry.path
        }) == true else {
            error.stringValue = L("应用目录已更新，请重新选择应用。")
            sheet?.refitToContent()
            return false
        }
        return true
    }
    func validateSelection(_ value:String) -> Bool {
        guard let selection, let alias=selection.alias,
              value.trimmingCharacters(in:.whitespaces).caseInsensitiveCompare("||"+alias) == .orderedSame else { return true }
        return current(selection)
    }
    @objc private func choose(_ sender: NSMenuItem) {
        let path: String
        let choice = sender.representedObject as? CatalogChoice
        if let choice {
            guard current(choice.entry) else { return }
            path = choice.value
        } else if let value = sender.representedObject as? String { path = value }
        else { return }
        selection = choice?.entry
        window?.makeFirstResponder(nil)
        program.stringValue = path
        arguments.stringValue = ""
        directory.stringValue = ""
        error.stringValue = ""
        program.selectText(nil)
        sheet?.refitToContent()
    }
    @objc private func removeFavorite() { update(false) }
    @objc private func createShortcut(_ sender: NSMenuItem) {
        installShortcut(sender,replacing:false)
    }
    @objc private func updateShortcut(_ sender: NSMenuItem) {
        installShortcut(sender,replacing:true)
    }
    @objc private func trashShortcut() {
        guard let request = RemoteAppLaunchRequest(program:program.stringValue) else { return }
        do {
            try RemoteAppShortcut.trash(request.program,favorites:favorites,applications:applications)
            error.stringValue = ""
        } catch {
            self.error.stringValue = L("无法移除启动应用，请检查应用目录。")
        }
        sheet?.refitToContent()
    }
    private func installShortcut(_ sender:NSMenuItem,replacing:Bool) {
        guard let request = RemoteAppLaunchRequest(program:program.stringValue), validateSelection(request.program) else { return }
        do {
            let app = try RemoteAppShortcut.install(request.program,favorites:favorites,icon:sender.representedObject as? RemoteAppIcon,replacing:replacing,applications:applications)
            NSWorkspace.shared.activateFileViewerSelecting([app])
            error.stringValue = ""
        } catch {
            self.error.stringValue = L("无法创建启动应用，请检查应用目录及同名文件。")
        }
        sheet?.refitToContent()
    }
    @objc private func saveFavorite() { update(true) }
    private func update(_ add: Bool) {
        guard !add || validateSelection(program.stringValue) else { return }
        do {
            try favorites.update(program.stringValue,add:add)
            error.stringValue = ""
        } catch {
            self.error.stringValue = L("无法更新收藏应用，请检查本机数据目录。")
        }
        sheet?.refitToContent()
    }
}
