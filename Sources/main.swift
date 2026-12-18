import Carbon.HIToolbox
import Cocoa
import ServiceManagement
import WebKit

// MARK: - 設定

let defaultTranslateURL = "https://translate.google.co.jp/?hl=ja&sl=ja&tl=en&op=translate"
let maxTextLength = 5000 // Google翻訳の入力上限

enum Prefs {
    static let d = UserDefaults.standard
    static var keyCode: UInt32 {
        get { d.object(forKey: "hotKeyCode") as? UInt32 ?? UInt32(kVK_ANSI_T) }
        set { d.set(newValue, forKey: "hotKeyCode") }
    }
    static var modifiers: UInt32 { // Carbon modifier flags
        get { d.object(forKey: "hotKeyModifiers") as? UInt32 ?? UInt32(cmdKey | optionKey) }
        set { d.set(newValue, forKey: "hotKeyModifiers") }
    }
    static var keyLabel: String {
        get { d.string(forKey: "hotKeyLabel") ?? "T" }
        set { d.set(newValue, forKey: "hotKeyLabel") }
    }
    static var doubleCopy: Bool {
        get { d.bool(forKey: "doubleCopyEnabled") }
        set { d.set(newValue, forKey: "doubleCopyEnabled") }
    }
    /// 言語の自動切り替え（未設定なら ON）
    static var autoLanguage: Bool {
        get { d.object(forKey: "autoLanguage") as? Bool ?? true }
        set { d.set(newValue, forKey: "autoLanguage") }
    }
    static var lastURL: String? {
        get { d.string(forKey: "lastURL") }
        set { d.set(newValue, forKey: "lastURL") }
    }
    static var shortcutDisplay: String { modifierSymbols(modifiers) + keyLabel }
}

func modifierSymbols(_ m: UInt32) -> String {
    var s = ""
    if m & UInt32(controlKey) != 0 { s += "⌃" }
    if m & UInt32(optionKey) != 0 { s += "⌥" }
    if m & UInt32(shiftKey) != 0 { s += "⇧" }
    if m & UInt32(cmdKey) != 0 { s += "⌘" }
    return s
}

/// ひらがな・カタカナ・漢字を含むか
func containsJapanese(_ text: String) -> Bool {
    text.unicodeScalars.contains { u in
        switch u.value {
        case 0x3040...0x30FF, // ひらがな・カタカナ
             0x31F0...0x31FF, // カタカナ拡張
             0x3400...0x4DBF, 0x4E00...0x9FFF, // 漢字
             0xFF66...0xFF9F: // 半角カナ
            return true
        default:
            return false
        }
    }
}

func carbonModifiers(_ f: NSEvent.ModifierFlags) -> UInt32 {
    var m: UInt32 = 0
    if f.contains(.command) { m |= UInt32(cmdKey) }
    if f.contains(.option) { m |= UInt32(optionKey) }
    if f.contains(.control) { m |= UInt32(controlKey) }
    if f.contains(.shift) { m |= UInt32(shiftKey) }
    return m
}

func keyLabel(for event: NSEvent) -> String {
    let special: [Int: String] = [
        kVK_Space: "Space", kVK_Return: "↩", kVK_Tab: "⇥", kVK_Delete: "⌫",
        kVK_LeftArrow: "←", kVK_RightArrow: "→", kVK_UpArrow: "↑", kVK_DownArrow: "↓",
        kVK_F1: "F1", kVK_F2: "F2", kVK_F3: "F3", kVK_F4: "F4", kVK_F5: "F5", kVK_F6: "F6",
        kVK_F7: "F7", kVK_F8: "F8", kVK_F9: "F9", kVK_F10: "F10", kVK_F11: "F11", kVK_F12: "F12",
    ]
    if let s = special[Int(event.keyCode)] { return s }
    return (event.charactersIgnoringModifiers ?? "?").uppercased()
}

// MARK: - グローバルホットキー（Carbon / アクセシビリティ権限不要）

final class HotKey {
    static let shared = HotKey()
    private var ref: EventHotKeyRef?
    private var handlerInstalled = false
    var onPress: (() -> Void)?

    @discardableResult
    func register(keyCode: UInt32, modifiers: UInt32) -> Bool {
        unregister()
        if !handlerInstalled {
            var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
            InstallEventHandler(GetApplicationEventTarget(), { _, _, _ in
                DispatchQueue.main.async { HotKey.shared.onPress?() }
                return noErr
            }, 1, &spec, nil, nil)
            handlerInstalled = true
        }
        let id = EventHotKeyID(signature: OSType(0x5452_5050), id: 1)
        return RegisterEventHotKey(keyCode, modifiers, id, GetApplicationEventTarget(), 0, &ref) == noErr
    }

    func unregister() {
        if let r = ref { UnregisterEventHotKey(r); ref = nil }
    }
}

// MARK: - ⌘C 2回検知（クリップボードの変更回数を監視。権限不要）

final class DoubleCopyWatcher {
    private var timer: Timer?
    private var lastCount = NSPasteboard.general.changeCount
    private var lastChange: Date = .distantPast
    var onDoubleCopy: (() -> Void)?

    func start() {
        guard timer == nil else { return }
        lastCount = NSPasteboard.general.changeCount
        let t = Timer(timeInterval: 0.05, repeats: true) { [weak self] _ in self?.tick() }
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }

    func stop() { timer?.invalidate(); timer = nil }

    private func tick() {
        let c = NSPasteboard.general.changeCount
        guard c != lastCount else { return }
        lastCount = c
        let now = Date()
        if now.timeIntervalSince(lastChange) < 0.6 {
            lastChange = .distantPast
            onDoubleCopy?()
        } else {
            lastChange = now
        }
    }
}

// MARK: - 翻訳ウィンドウ

final class TranslateWindowController: NSWindowController, NSWindowDelegate, WKNavigationDelegate {
    let webView: WKWebView

    init() {
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .default() // Cookie等を保持
        webView = WKWebView(frame: .zero, configuration: config)
        webView.customUserAgent =
            "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.0 Safari/605.1.15"

        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 1000, height: 640),
            styleMask: [.titled, .closable, .resizable, .miniaturizable],
            backing: .buffered, defer: false)
        window.title = "Google翻訳"
        window.isReleasedWhenClosed = false
        window.level = .floating
        window.collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary]
        window.contentView = webView
        window.setFrameAutosaveName("TransPopWindow")
        super.init(window: window)
        window.delegate = self
        webView.navigationDelegate = self
        load(URL(string: Prefs.lastURL ?? defaultTranslateURL) ?? URL(string: defaultTranslateURL)!)
    }

    required init?(coder: NSCoder) { fatalError() }

    private func load(_ url: URL) {
        webView.load(URLRequest(url: url))
    }

    /// 現在の言語設定(sl/tl)を維持したまま text を差し替えたURLを作る
    private func translateURL(for text: String) -> URL? {
        var base = URLComponents(string: defaultTranslateURL)!
        if let cur = webView.url, cur.host?.contains("translate.google") == true,
           let c = URLComponents(url: cur, resolvingAgainstBaseURL: false) {
            base = c
        }
        let allowed = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-._~")
        var drop: Set<String> = ["text", "op"]
        if Prefs.autoLanguage { drop.formUnion(["sl", "tl"]) }
        var items = (base.percentEncodedQueryItems ?? []).filter { !drop.contains($0.name) }
        if Prefs.autoLanguage {
            // 日本語を含む → 日本語→英語、含まない → 自動検出→日本語
            let ja = containsJapanese(text)
            items.append(URLQueryItem(name: "sl", value: ja ? "ja" : "auto"))
            items.append(URLQueryItem(name: "tl", value: ja ? "en" : "ja"))
        }
        items.append(URLQueryItem(name: "text", value: text.addingPercentEncoding(withAllowedCharacters: allowed)))
        items.append(URLQueryItem(name: "op", value: "translate"))
        base.percentEncodedQueryItems = items
        return base.url
    }

    func translateClipboard() {
        let raw = NSPasteboard.general.string(forType: .string)?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if !raw.isEmpty, let url = translateURL(for: String(raw.prefix(maxTextLength))) {
            load(url)
        }
        present()
    }

    func present() {
        guard let window else { return }
        if !window.isVisible {
            // マウスのあるスクリーンの中央に出す
            let screen = NSScreen.screens.first { NSMouseInRect(NSEvent.mouseLocation, $0.frame, false) } ?? NSScreen.main
            if let vf = screen?.visibleFrame, !vf.intersects(window.frame) || screen != window.screen {
                let f = window.frame
                window.setFrameOrigin(NSPoint(x: vf.midX - f.width / 2, y: vf.midY - f.height / 2))
            }
        }
        // macOS 14+ は他アプリからの前面化が拒否されることがあるため、
        // アクティブ化の成否に関係なくウィンドウを最前面に出す
        window.orderFrontRegardless()
        NSApp.unhide(nil)
        if #available(macOS 14.0, *) { NSApp.activate() }
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
        window.makeFirstResponder(webView)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) {
            if !window.isKeyWindow { NSApp.activate(ignoringOtherApps: true); window.makeKeyAndOrderFront(nil) }
        }
    }

    func dismiss() {
        window?.orderOut(nil)
        NSApp.hide(nil) // 直前のアプリにフォーカスを戻す
    }

    func windowShouldClose(_ sender: NSWindow) -> Bool {
        dismiss()
        return false
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        // 言語選択だけ記憶（text は保存しない）
        guard let url = webView.url, url.host?.contains("translate.google") == true,
              var c = URLComponents(url: url, resolvingAgainstBaseURL: false) else { return }
        c.queryItems = c.queryItems?.filter { $0.name != "text" }
        Prefs.lastURL = c.url?.absoluteString
    }
}

// MARK: - ショートカット設定ウィンドウ

final class ShortcutWindowController: NSWindowController {
    private let label = NSTextField(labelWithString: "")
    private let button = NSButton(title: "変更…", target: nil, action: nil)
    private var monitor: Any?
    var onChange: (() -> Void)?

    init() {
        let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 360, height: 120),
                         styleMask: [.titled, .closable], backing: .buffered, defer: false)
        w.title = "ショートカット設定"
        w.isReleasedWhenClosed = false
        super.init(window: w)

        let caption = NSTextField(labelWithString: "クリップボードを翻訳するショートカット:")
        label.font = .monospacedSystemFont(ofSize: 18, weight: .medium)
        button.target = self
        button.action = #selector(startRecording)
        let note = NSTextField(labelWithString: "⌘ / ⌃ / ⌥ のいずれかを含む組み合わせ（Escでキャンセル）")
        note.font = .systemFont(ofSize: 11)
        note.textColor = .secondaryLabelColor

        let row = NSStackView(views: [label, button])
        row.spacing = 12
        let stack = NSStackView(views: [caption, row, note])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.edgeInsets = NSEdgeInsets(top: 16, left: 20, bottom: 16, right: 20)
        w.contentView = stack
        refresh()
    }

    required init?(coder: NSCoder) { fatalError() }

    private func refresh() { label.stringValue = Prefs.shortcutDisplay }

    @objc private func startRecording() {
        label.stringValue = "キーを押してください…"
        button.isEnabled = false
        HotKey.shared.unregister()
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] e in
            guard let self else { return e }
            if e.keyCode == UInt16(kVK_Escape) {
                self.finish(save: nil)
                return nil
            }
            let mods = carbonModifiers(e.modifierFlags)
            let needed = UInt32(cmdKey | controlKey | optionKey)
            let isFKey = (kVK_F1...kVK_F12).contains(Int(e.keyCode)) || [kVK_F13, kVK_F14, kVK_F15].contains(Int(e.keyCode))
            guard mods & needed != 0 || isFKey else { NSSound.beep(); return nil }
            self.finish(save: (UInt32(e.keyCode), mods, keyLabel(for: e)))
            return nil
        }
    }

    private func finish(save: (UInt32, UInt32, String)?) {
        if let m = monitor { NSEvent.removeMonitor(m); monitor = nil }
        if let (code, mods, lbl) = save {
            Prefs.keyCode = code
            Prefs.modifiers = mods
            Prefs.keyLabel = lbl
        }
        if !HotKey.shared.register(keyCode: Prefs.keyCode, modifiers: Prefs.modifiers) {
            let a = NSAlert()
            a.messageText = "このショートカットは登録できませんでした（他のアプリと競合している可能性があります）"
            a.runModal()
        }
        button.isEnabled = true
        refresh()
        onChange?()
    }

    func show() {
        refresh()
        window?.center()
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
    }
}

// MARK: - App

final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private var statusItem: NSStatusItem!
    private lazy var translator = TranslateWindowController()
    private lazy var shortcutWindow: ShortcutWindowController = {
        let c = ShortcutWindowController()
        c.onChange = { [weak self] in self?.rebuildMenu() }
        return c
    }()
    private let doubleCopy = DoubleCopyWatcher()
    private var escMonitor: Any?

    func applicationDidFinishLaunching(_ n: Notification) {
        setupMainMenu()

        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        if let b = statusItem.button {
            b.image = NSImage(systemSymbolName: "translate", accessibilityDescription: "TransPop")
                ?? NSImage(systemSymbolName: "character.bubble", accessibilityDescription: "TransPop")
            b.toolTip = "TransPop: クリップボードを翻訳 (\(Prefs.shortcutDisplay))"
        }
        rebuildMenu()

        HotKey.shared.onPress = { [weak self] in self?.translator.translateClipboard() }
        if !HotKey.shared.register(keyCode: Prefs.keyCode, modifiers: Prefs.modifiers) {
            NSLog("TransPop: hotkey registration failed")
        }

        doubleCopy.onDoubleCopy = { [weak self] in self?.translator.translateClipboard() }
        if Prefs.doubleCopy { doubleCopy.start() }

        // 翻訳ウィンドウ表示中は Esc で閉じる
        escMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] e in
            guard let self, e.keyCode == UInt16(kVK_Escape),
                  let w = self.translator.window, w.isKeyWindow else { return e }
            self.translator.dismiss()
            return nil
        }

        _ = translator // 起動時にページを先読みしておく
    }

    private func setupMainMenu() {
        // LSUIElement アプリでも ⌘C/⌘V/⌘A を WebView で効かせるために必要
        let main = NSMenu()
        let appItem = NSMenuItem()
        let appMenu = NSMenu()
        appMenu.addItem(withTitle: "TransPop を終了", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        appItem.submenu = appMenu
        main.addItem(appItem)

        let editItem = NSMenuItem()
        let edit = NSMenu(title: "編集")
        edit.addItem(withTitle: "取り消す", action: Selector(("undo:")), keyEquivalent: "z")
        let redo = edit.addItem(withTitle: "やり直す", action: Selector(("redo:")), keyEquivalent: "z")
        redo.keyEquivalentModifierMask = [.command, .shift]
        edit.addItem(.separator())
        edit.addItem(withTitle: "カット", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        edit.addItem(withTitle: "コピー", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        edit.addItem(withTitle: "ペースト", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        edit.addItem(withTitle: "すべてを選択", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        editItem.submenu = edit
        main.addItem(editItem)

        let winItem = NSMenuItem()
        let win = NSMenu(title: "ウインドウ")
        win.addItem(withTitle: "閉じる", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        win.addItem(withTitle: "再読み込み", action: #selector(reloadPage), keyEquivalent: "r").target = self
        winItem.submenu = win
        main.addItem(winItem)

        NSApp.mainMenu = main
    }

    private func rebuildMenu() {
        let m = NSMenu()
        let t = m.addItem(withTitle: "クリップボードを翻訳  (\(Prefs.shortcutDisplay))", action: #selector(translateNow), keyEquivalent: "")
        t.target = self
        m.addItem(withTitle: "翻訳ウィンドウを開く", action: #selector(openWindow), keyEquivalent: "").target = self
        m.addItem(.separator())
        m.addItem(withTitle: "ショートカットを変更…", action: #selector(openShortcut), keyEquivalent: "").target = self
        let dc = m.addItem(withTitle: "⌘C を2回押しでも起動", action: #selector(toggleDoubleCopy), keyEquivalent: "")
        dc.target = self
        dc.state = Prefs.doubleCopy ? .on : .off
        let al = m.addItem(withTitle: "翻訳の向きを自動で切り替え（日本語⇄英語）", action: #selector(toggleAutoLanguage), keyEquivalent: "")
        al.target = self
        al.state = Prefs.autoLanguage ? .on : .off
        let login = m.addItem(withTitle: "ログイン時に起動", action: #selector(toggleLogin), keyEquivalent: "")
        login.target = self
        login.state = SMAppService.mainApp.status == .enabled ? .on : .off
        m.addItem(withTitle: "言語設定を初期値に戻す", action: #selector(resetLanguage), keyEquivalent: "").target = self
        m.addItem(.separator())
        m.addItem(withTitle: "終了", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        statusItem.menu = m
    }

    @objc private func translateNow() { translator.translateClipboard() }
    @objc private func openWindow() { translator.present() }
    @objc private func openShortcut() { shortcutWindow.show() }
    @objc private func reloadPage() { translator.webView.reload() }

    @objc private func toggleDoubleCopy() {
        Prefs.doubleCopy.toggle()
        Prefs.doubleCopy ? doubleCopy.start() : doubleCopy.stop()
        rebuildMenu()
    }

    @objc private func toggleAutoLanguage() {
        Prefs.autoLanguage.toggle()
        rebuildMenu()
    }

    @objc private func toggleLogin() {
        do {
            if SMAppService.mainApp.status == .enabled {
                try SMAppService.mainApp.unregister()
            } else {
                try SMAppService.mainApp.register()
            }
        } catch {
            let a = NSAlert(error: error)
            a.runModal()
        }
        rebuildMenu()
    }

    @objc private func resetLanguage() {
        Prefs.lastURL = nil
        translator.webView.load(URLRequest(url: URL(string: defaultTranslateURL)!))
    }
}

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.accessory)
app.run()
