import AppKit
import WebKit

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, WKNavigationDelegate, WKUIDelegate, NSTextFieldDelegate {
    private var window: NSWindow!
    private var webView: WKWebView!
    private var urlBar: NSVisualEffectView!
    private var urlField: NSTextField!
    private var titleObservation: NSKeyValueObservation?
    private var loadingObservation: NSKeyValueObservation?
    private var backObservation: NSKeyValueObservation?
    private var forwardObservation: NSKeyValueObservation?
    private weak var activeNavigation: WKNavigation?
    private let state = VitrumStateController()
    private var lastMenuModel: FariMenus.MenuModel?

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.regular)
        setupMenus()
        setupWindow()
        state.markReady()

        let argURL = CommandLine.arguments.dropFirst().first { !$0.hasPrefix("-") }
        let launch = state.consumeInitialLaunch(argURL: argURL)
        switch launch.action {
        case .loadPending, .loadArgument:
            if let initial = launch.url {
                load(initial)
            } else {
                showURLBar()
            }
        case .showURLBar:
            showURLBar()
        }

        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    func application(_ application: NSApplication, open urls: [URL]) {
        guard let url = urls.first else { return }
        switch state.receiveOpenURL(url.absoluteString) {
        case .loadImmediately:
            load(url.absoluteString)
            window.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
        case .queuePending:
            break
        }
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        window.makeKeyAndOrderFront(nil)
        return true
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        true
    }

    private func setupWindow() {
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .default()
        config.preferences.isElementFullscreenEnabled = true

        webView = WKWebView(frame: .zero, configuration: config)
        webView.translatesAutoresizingMaskIntoConstraints = false
        webView.navigationDelegate = self
        webView.uiDelegate = self
        webView.allowsBackForwardNavigationGestures = true
        webView.underPageBackgroundColor = .windowBackgroundColor

        urlBar = NSVisualEffectView()
        urlBar.translatesAutoresizingMaskIntoConstraints = false
        urlBar.material = .popover
        urlBar.blendingMode = .withinWindow
        urlBar.state = .active
        urlBar.wantsLayer = true
        urlBar.layer?.cornerRadius = 10
        urlBar.layer?.borderWidth = 0.5
        urlBar.layer?.borderColor = NSColor.separatorColor.cgColor
        urlBar.shadow = {
            let s = NSShadow()
            s.shadowBlurRadius = 16
            s.shadowOffset = NSSize(width: 0, height: -4)
            s.shadowColor = NSColor.black.withAlphaComponent(0.25)
            return s
        }()
        urlBar.isHidden = !state.isURLBarVisible

        urlField = NSTextField()
        urlField.translatesAutoresizingMaskIntoConstraints = false
        urlField.isBordered = false
        urlField.drawsBackground = false
        urlField.focusRingType = .none
        urlField.font = .systemFont(ofSize: 15)
        urlField.placeholderString = "Enter URL and press Return"
        urlField.usesSingleLineMode = true
        urlField.lineBreakMode = .byTruncatingHead
        urlField.delegate = self
        urlField.target = self
        urlField.action = #selector(submitURL)
        urlBar.addSubview(urlField)

        let root = NSView()
        root.addSubview(webView)
        root.addSubview(urlBar)

        let preferredWidth = urlBar.widthAnchor.constraint(equalToConstant: 620)
        preferredWidth.priority = .defaultHigh

        NSLayoutConstraint.activate([
            webView.topAnchor.constraint(equalTo: root.topAnchor),
            webView.bottomAnchor.constraint(equalTo: root.bottomAnchor),
            webView.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            webView.trailingAnchor.constraint(equalTo: root.trailingAnchor),

            urlBar.topAnchor.constraint(equalTo: root.topAnchor, constant: 16),
            urlBar.centerXAnchor.constraint(equalTo: root.centerXAnchor),
            urlBar.leadingAnchor.constraint(greaterThanOrEqualTo: root.leadingAnchor, constant: 24),
            urlBar.trailingAnchor.constraint(lessThanOrEqualTo: root.trailingAnchor, constant: -24),
            preferredWidth,
            urlBar.heightAnchor.constraint(equalToConstant: 42),

            urlField.leadingAnchor.constraint(equalTo: urlBar.leadingAnchor, constant: 14),
            urlField.trailingAnchor.constraint(equalTo: urlBar.trailingAnchor, constant: -14),
            urlField.centerYAnchor.constraint(equalTo: urlBar.centerYAnchor),
        ])

        window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 1280, height: 840),
            styleMask: [.titled, .closable, .miniaturizable, .resizable],
            backing: .buffered,
            defer: false
        )
        window.title = "Vitrum"
        window.tabbingMode = .disallowed
        window.backgroundColor = .windowBackgroundColor
        window.contentView = root
        window.isReleasedWhenClosed = false
        window.minSize = NSSize(width: 320, height: 240)
        window.center()
        window.setFrameAutosaveName("VitrumMainWindow")

        titleObservation = webView.observe(\.title, options: [.new]) { [weak self] _, _ in
            Task { @MainActor [weak self] in
                self?.updateWindowTitle()
            }
        }
        loadingObservation = webView.observe(\.isLoading, options: [.new]) { [weak self] _, _ in
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.state.updateWebKitFlags(isLoading: self.webView.isLoading)
                self.syncMenusIfNeeded()
            }
        }
        backObservation = webView.observe(\.canGoBack, options: [.new]) { [weak self] _, _ in
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.state.updateWebKitFlags(canGoBack: self.webView.canGoBack)
                self.syncMenusIfNeeded()
            }
        }
        forwardObservation = webView.observe(\.canGoForward, options: [.new]) { [weak self] _, _ in
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.state.updateWebKitFlags(canGoForward: self.webView.canGoForward)
                self.syncMenusIfNeeded()
            }
        }
    }

    private func setupMenus() {
        let model = state.buildMenuModel()
        let (_, mainMenu) = VitrumMenuBuilder.buildMainMenu(model: model) { [weak self] intent in
            self?.handleMenuIntent(intent)
        }
        NSApp.mainMenu = mainMenu
        lastMenuModel = model
    }

    private func syncMenusIfNeeded() {
        guard let mainMenu = NSApp.mainMenu else {
            setupMenus()
            return
        }
        let model = state.buildMenuModel()
        guard model != lastMenuModel else { return }
        let (_, freshMenu) = VitrumMenuBuilder.buildMainMenu(model: model) { [weak self] intent in
            self?.handleMenuIntent(intent)
        }
        VitrumMenuBuilder.syncMainMenu(mainMenu, from: freshMenu)
        lastMenuModel = model
    }

    private func handleMenuIntent(_ intent: FariMenus.MenuIntent) {
        state.dispatchMenuIntent(intent)

        switch intent {
        case .hideVitrum:
            NSApp.hide(nil)
        case .hideOthers:
            NSApp.hideOtherApplications(nil)
        case .showAll:
            NSApp.unhideAllApplications(nil)
        case .quitVitrum:
            NSApp.terminate(nil)
        case .openLocation:
            focusURLBar()
        case .closeWindow:
            if !NSApp.sendAction(#selector(NSWindow.performClose(_:)), to: nil, from: nil) {
                window?.performClose(nil)
            }
        case .undo:
            _ = NSApp.sendAction(Selector(("undo:")), to: nil, from: nil)
        case .redo:
            _ = NSApp.sendAction(Selector(("redo:")), to: nil, from: nil)
        case .cut:
            _ = NSApp.sendAction(#selector(NSText.cut(_:)), to: nil, from: nil)
        case .copy:
            _ = NSApp.sendAction(#selector(NSText.copy(_:)), to: nil, from: nil)
        case .paste:
            _ = NSApp.sendAction(#selector(NSText.paste(_:)), to: nil, from: nil)
        case .selectAll:
            _ = NSApp.sendAction(#selector(NSText.selectAll(_:)), to: nil, from: nil)
        case .reloadPage:
            reloadPage()
        case .stopLoading:
            stopLoading()
        case .zoomReset:
            applyZoom(.reset)
        case .zoomIn:
            applyZoom(.zoomIn)
        case .zoomOut:
            applyZoom(.zoomOut)
        case .toggleFullScreen:
            if !NSApp.sendAction(#selector(NSWindow.toggleFullScreen(_:)), to: nil, from: nil) {
                window?.toggleFullScreen(nil)
            }
        case .goBack:
            goBack()
        case .goForward:
            goForward()
        }
    }

    private func updateWindowTitle() {
        window.title = VitrumTitleResolver.windowTitle(
            pageTitle: webView.title,
            host: webView.url?.host(),
            isFailedBlank: state.isFailedBlank
        )
    }

    private func load(_ raw: String) {
        switch VitrumURLHelper.normalize(raw) {
        case .empty:
            if !state.isURLBarVisible && !state.canDismissURLBar(webViewHasURL: webView.url != nil) {
                showURLBar()
            }
            return
        case .invalid:
            let wasHidden = !state.isURLBarVisible
            state.apply(.submitInvalidURL)
            NSSound.beep()
            if wasHidden && state.isURLBarVisible {
                applyURLBarVisibility(prefill: raw, forceFocus: true)
            }
            return
        case .valid(let url):
            state.apply(.submitValidURL)
            applyURLBarVisibility()
            activeNavigation = webView.load(URLRequest(url: url))
            syncMenusIfNeeded()
        }
    }

    private func applyURLBarVisibility(prefill: String? = nil, forceFocus: Bool = false) {
        if state.isURLBarVisible {
            let wasHidden = urlBar.isHidden
            if wasHidden || prefill != nil || forceFocus {
                urlField.stringValue = prefill ?? webView.url?.absoluteString ?? urlField.stringValue
                urlBar.isHidden = false
                window.makeFirstResponder(urlField)
                urlField.currentEditor()?.selectAll(nil)
            }
        } else if !urlBar.isHidden {
            urlBar.isHidden = true
            window.makeFirstResponder(webView)
        }
    }

    private func showURLBar(prefill: String? = nil) {
        if !state.isURLBarVisible {
            state.apply(.focusURLBar)
        }
        applyURLBarVisibility(prefill: prefill, forceFocus: true)
    }

    private func focusURLBar() {
        state.apply(.focusURLBar)
        applyURLBarVisibility(forceFocus: true)
    }

    @objc private func submitURL() {
        load(urlField.stringValue)
    }

    private func reloadPage() {
        if let nav = webView.reload() {
            activeNavigation = nav
            state.apply(.reload)
            syncMenusIfNeeded()
        }
    }

    private func stopLoading() {
        activeNavigation = nil
        webView.stopLoading()
        state.updateWebKitFlags(isLoading: false)
        state.apply(.stop)
        applyURLBarVisibility()
        syncMenusIfNeeded()
    }

    private func goBack() {
        if let nav = webView.goBack() {
            activeNavigation = nav
            state.apply(.goBack)
            syncMenusIfNeeded()
        }
    }

    private func goForward() {
        if let nav = webView.goForward() {
            activeNavigation = nav
            state.apply(.goForward)
            syncMenusIfNeeded()
        }
    }

    private func applyZoom(_ action: FariAppState.ZoomAction) {
        state.applyZoom(action)
        webView.pageZoom = state.pageZoom
        syncMenusIfNeeded()
    }

    func controlTextDidEndEditing(_ obj: Notification) {
        if state.canDismissURLBar(webViewHasURL: webView.url != nil) {
            state.apply(.endEditingURLBar)
            applyURLBarVisibility()
        }
    }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
        if commandSelector == #selector(NSResponder.cancelOperation(_:)),
           state.canDismissURLBar(webViewHasURL: webView.url != nil)
        {
            state.apply(.cancelURLBar)
            applyURLBarVisibility()
            return true
        }
        return false
    }

    // Keep popups / target="_blank" inside the single window.
    func webView(
        _ webView: WKWebView,
        createWebViewWith configuration: WKWebViewConfiguration,
        for navigationAction: WKNavigationAction,
        windowFeatures: WKWindowFeatures
    ) -> WKWebView? {
        if (try? FariAppState.shouldOpenPopupInSameWindow(
            hasTargetFrame: navigationAction.targetFrame != nil
        )) == true {
            state.apply(.submitValidURL)
            applyURLBarVisibility()
            activeNavigation = webView.load(navigationAction.request)
            syncMenusIfNeeded()
        }
        return nil
    }

    func webView(_ webView: WKWebView, didCommit navigation: WKNavigation!) {
        state.apply(.didCommit)
        if let url = webView.url?.absoluteString {
            urlField.stringValue = url
        }
        syncMenusIfNeeded()
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        if navigation != nil && navigation === activeNavigation {
            activeNavigation = nil
        }
        state.updateWebKitFlags(
            isLoading: webView.isLoading,
            canGoBack: webView.canGoBack,
            canGoForward: webView.canGoForward
        )
        state.apply(.didFinish)
        updateWindowTitle()
        syncMenusIfNeeded()
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        if navigation != nil && navigation === activeNavigation {
            activeNavigation = nil
        }
        state.updateWebKitFlags(
            isLoading: webView.isLoading,
            canGoBack: webView.canGoBack,
            canGoForward: webView.canGoForward
        )
        state.apply(.didFinish)
        syncMenusIfNeeded()
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        let nsError = error as NSError
        let isCancelled = nsError.domain == NSURLErrorDomain && nsError.code == NSURLErrorCancelled
        if !((try? FariAppState.shouldHandleProvisionalError(isCancelled: isCancelled)) ?? true) {
            let matchesActive = navigation != nil && navigation === activeNavigation
            if matchesActive {
                activeNavigation = nil
            }
            if (try? FariAppState.shouldClearPendingOnCancel(
                matchesActiveNav: matchesActive,
                isStillLoading: webView.isLoading
            )) == true {
                state.apply(.didCancelNavigation)
                applyURLBarVisibility()
                syncMenusIfNeeded()
            }
            return
        }

        if navigation != nil && navigation === activeNavigation {
            activeNavigation = nil
        }
        state.updateWebKitFlags(isLoading: webView.isLoading)
        state.apply(.didFailProvisional)
        NSSound.beep()
        if (try? FariAppState.shouldShowErrorTitle(hasLoadedUrl: webView.url != nil)) == true {
            updateWindowTitle()
        }
        let failingURL = (nsError.userInfo[NSURLErrorFailingURLErrorKey] as? URL)?.absoluteString
        applyURLBarVisibility(prefill: failingURL, forceFocus: true)
        syncMenusIfNeeded()
    }
}

MainActor.assumeIsolated {
    let app = NSApplication.shared
    let delegate = AppDelegate()
    app.delegate = delegate
    withExtendedLifetime(delegate) {
        app.run()
    }
}
