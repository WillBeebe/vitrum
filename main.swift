import AppKit
import WebKit

// Thin macOS AppKit/WebKit shell. All menus, keyboard shortcuts, responder
// routing, layout metrics, URL rules, zoom steps, and state transitions are
// compiled from checked Fari 4 sources (fari/*.fari -> Fari*Gen.swift).
@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, WKNavigationDelegate, WKUIDelegate, NSTextFieldDelegate {
    private var window: NSWindow!
    private var webView: WKWebView!
    private var urlBar: NSVisualEffectView!
    private var urlField: NSTextField!
    private var observations: [NSKeyValueObservation] = []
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
            if let initial = launch.url { load(initial) } else { showURLBar() }
        case .showURLBar:
            showURLBar()
        }

        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    func application(_ application: NSApplication, open urls: [URL]) {
        guard let url = urls.first else { return }
        if state.receiveOpenURL(url.absoluteString) == .loadImmediately {
            load(url.absoluteString)
            window.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
        }
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        window.makeKeyAndOrderFront(nil)
        return true
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }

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
        urlBar.layer?.cornerRadius = FariTheme.urlBarRadius
        urlBar.layer?.borderWidth = FariTheme.urlBarBorderWidth
        urlBar.layer?.borderColor = NSColor.separatorColor.cgColor
        let shadow = NSShadow()
        shadow.shadowBlurRadius = FariTheme.urlBarShadowBlur
        shadow.shadowOffset = NSSize(width: 0, height: FariTheme.urlBarShadowOffsetY)
        shadow.shadowColor = NSColor.black.withAlphaComponent(FariTheme.urlBarShadowAlpha)
        urlBar.shadow = shadow
        urlBar.isHidden = !state.isURLBarVisible

        urlField = NSTextField()
        urlField.translatesAutoresizingMaskIntoConstraints = false
        urlField.isBordered = false
        urlField.drawsBackground = false
        urlField.focusRingType = .none
        urlField.font = .systemFont(ofSize: FariTheme.urlFieldFontSize)
        urlField.placeholderString = (try? FariAppState.urlPlaceholder()) ?? "Enter URL and press Return"
        urlField.usesSingleLineMode = true
        urlField.lineBreakMode = .byTruncatingHead
        urlField.delegate = self
        urlField.target = self
        urlField.action = #selector(submitURL)
        urlBar.addSubview(urlField)

        let root = NSView()
        root.addSubview(webView)
        root.addSubview(urlBar)

        let preferredWidth = urlBar.widthAnchor.constraint(equalToConstant: FariTheme.urlBarWidth)
        preferredWidth.priority = .defaultHigh

        NSLayoutConstraint.activate([
            webView.topAnchor.constraint(equalTo: root.topAnchor),
            webView.bottomAnchor.constraint(equalTo: root.bottomAnchor),
            webView.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            webView.trailingAnchor.constraint(equalTo: root.trailingAnchor),

            urlBar.topAnchor.constraint(equalTo: root.topAnchor, constant: FariTheme.urlBarTop),
            urlBar.centerXAnchor.constraint(equalTo: root.centerXAnchor),
            urlBar.leadingAnchor.constraint(greaterThanOrEqualTo: root.leadingAnchor, constant: FariTheme.urlBarInsetX),
            urlBar.trailingAnchor.constraint(lessThanOrEqualTo: root.trailingAnchor, constant: -FariTheme.urlBarInsetX),
            preferredWidth,
            urlBar.heightAnchor.constraint(equalToConstant: FariTheme.urlBarHeight),

            urlField.leadingAnchor.constraint(equalTo: urlBar.leadingAnchor, constant: FariTheme.urlFieldPadX),
            urlField.trailingAnchor.constraint(equalTo: urlBar.trailingAnchor, constant: -FariTheme.urlFieldPadX),
            urlField.centerYAnchor.constraint(equalTo: urlBar.centerYAnchor),
        ])

        window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: FariTheme.windowWidth, height: FariTheme.windowHeight),
            styleMask: [.titled, .closable, .miniaturizable, .resizable],
            backing: .buffered,
            defer: false
        )
        window.title = (try? FariAppState.appWindowTitle()) ?? "Vitrum"
        window.tabbingMode = .disallowed
        window.backgroundColor = .windowBackgroundColor
        window.contentView = root
        window.isReleasedWhenClosed = false
        window.minSize = NSSize(width: FariTheme.windowMinWidth, height: FariTheme.windowMinHeight)
        window.center()
        window.setFrameAutosaveName((try? FariAppState.frameAutosaveName()) ?? "VitrumMainWindow")

        observations = [
            webView.observe(\.title, options: [.new]) { [weak self] _, _ in
                Task { @MainActor [weak self] in self?.updateWindowTitle() }
            },
            webView.observe(\.isLoading, options: [.new]) { [weak self] _, _ in
                Task { @MainActor [weak self] in
                    guard let self else { return }
                    self.state.updateWebKitFlags(isLoading: self.webView.isLoading)
                    self.syncMenusIfNeeded()
                }
            },
            webView.observe(\.canGoBack, options: [.new]) { [weak self] _, _ in
                Task { @MainActor [weak self] in
                    guard let self else { return }
                    self.state.updateWebKitFlags(canGoBack: self.webView.canGoBack)
                    self.syncMenusIfNeeded()
                }
            },
            webView.observe(\.canGoForward, options: [.new]) { [weak self] _, _ in
                Task { @MainActor [weak self] in
                    guard let self else { return }
                    self.state.updateWebKitFlags(canGoForward: self.webView.canGoForward)
                    self.syncMenusIfNeeded()
                }
            },
        ]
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
        guard let cmd = FariAppState.MenuCommand(rawValue: intent.fariTag),
              let effect = try? FariAppState.menuEffect(cmd: cmd)
        else { return }

        switch effect {
        case .hideApp:
            NSApp.hide(nil)
        case .hideOtherApps:
            NSApp.hideOtherApplications(nil)
        case .unhideAllApps:
            NSApp.unhideAllApplications(nil)
        case .terminateApp:
            NSApp.terminate(nil)
        case .focusURLBar:
            state.apply(.focusURLBar)
            applyURLBarVisibility(forceFocus: true)
        case .sendFirstResponder:
            let selName = (try? FariAppState.menuResponderSelector(cmd: cmd)) ?? ""
            guard !selName.isEmpty else { return }
            let sel = Selector(selName)
            if !NSApp.sendAction(sel, to: nil, from: nil) {
                window?.perform(sel, with: nil)
            }
        case .reloadWebView:
            if let nav = webView.reload() {
                activeNavigation = nav
                state.apply(.reload)
                syncMenusIfNeeded()
            }
        case .stopWebView:
            activeNavigation = nil
            webView.stopLoading()
            state.updateWebKitFlags(isLoading: false)
            state.apply(.stop)
            applyURLBarVisibility()
            syncMenusIfNeeded()
        case .zoomReset:
            applyZoom(.reset)
        case .zoomIn:
            applyZoom(.zoomIn)
        case .zoomOut:
            applyZoom(.zoomOut)
        case .goBackWebView:
            if let nav = webView.goBack() {
                activeNavigation = nav
                state.apply(.goBack)
                syncMenusIfNeeded()
            }
        case .goForwardWebView:
            if let nav = webView.goForward() {
                activeNavigation = nav
                state.apply(.goForward)
                syncMenusIfNeeded()
            }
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
            let show = (try? FariAppState.emptyUrlShouldShowBar(
                isVisible: state.isURLBarVisible,
                canDismiss: state.canDismissURLBar(webViewHasURL: webView.url != nil)
            )) ?? false
            if show { showURLBar() }
        case .invalid:
            state.apply(.submitInvalidURL)
            if (try? FariAppState.shouldBeepOnEvent(event: .submitInvalidURL)) == true {
                NSSound.beep()
            }
            applyURLBarVisibility(prefill: raw, forceFocus: false)
        case .valid(let url):
            state.apply(.submitValidURL)
            applyURLBarVisibility()
            activeNavigation = webView.load(URLRequest(url: url))
            syncMenusIfNeeded()
        }
    }

    private func applyURLBarVisibility(prefill: String? = nil, forceFocus: Bool = false) {
        let cmd = (try? FariAppState.urlBarCommand(
            wasVisible: !urlBar.isHidden,
            nowVisible: state.isURLBarVisible,
            forceFocus: forceFocus,
            hasPrefill: prefill != nil
        )) ?? .noChange

        switch cmd {
        case .noChange:
            break
        case .showWithPrefill:
            urlField.stringValue = prefill ?? webView.url?.absoluteString ?? urlField.stringValue
            urlBar.isHidden = false
            window.makeFirstResponder(urlField)
            urlField.currentEditor()?.selectAll(nil)
        case .showAndFocus:
            urlField.stringValue = webView.url?.absoluteString ?? urlField.stringValue
            urlBar.isHidden = false
            window.makeFirstResponder(urlField)
            urlField.currentEditor()?.selectAll(nil)
        case .hideAndFocusWebView:
            urlBar.isHidden = true
            window.makeFirstResponder(webView)
        }
    }

    private func showURLBar(prefill: String? = nil) {
        if !state.isURLBarVisible { state.apply(.focusURLBar) }
        applyURLBarVisibility(prefill: prefill, forceFocus: true)
    }

    @objc private func submitURL() { load(urlField.stringValue) }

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

    func webView(
        _ webView: WKWebView,
        createWebViewWith configuration: WKWebViewConfiguration,
        for navigationAction: WKNavigationAction,
        windowFeatures: WKWindowFeatures
    ) -> WKWebView? {
        if (try? FariAppState.shouldOpenPopupInSameWindow(hasTargetFrame: navigationAction.targetFrame != nil)) == true {
            state.apply(.submitValidURL)
            applyURLBarVisibility()
            activeNavigation = webView.load(navigationAction.request)
            syncMenusIfNeeded()
        }
        return nil
    }

    func webView(_ webView: WKWebView, didCommit navigation: WKNavigation!) {
        state.apply(.didCommit)
        if let url = webView.url?.absoluteString { urlField.stringValue = url }
        syncMenusIfNeeded()
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        if navigation != nil && navigation === activeNavigation { activeNavigation = nil }
        state.updateWebKitFlags(isLoading: webView.isLoading, canGoBack: webView.canGoBack, canGoForward: webView.canGoForward)
        state.apply(.didFinish)
        updateWindowTitle()
        syncMenusIfNeeded()
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        if navigation != nil && navigation === activeNavigation { activeNavigation = nil }
        state.updateWebKitFlags(isLoading: webView.isLoading, canGoBack: webView.canGoBack, canGoForward: webView.canGoForward)
        state.apply(.didFinish)
        syncMenusIfNeeded()
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        let nsError = error as NSError
        let isCancelled = nsError.domain == NSURLErrorDomain && nsError.code == NSURLErrorCancelled
        if !((try? FariAppState.shouldHandleProvisionalError(isCancelled: isCancelled)) ?? true) {
            let matchesActive = navigation != nil && navigation === activeNavigation
            if matchesActive { activeNavigation = nil }
            if (try? FariAppState.shouldClearPendingOnCancel(matchesActiveNav: matchesActive, isStillLoading: webView.isLoading)) == true {
                state.apply(.didCancelNavigation)
                applyURLBarVisibility()
                syncMenusIfNeeded()
            }
            return
        }

        if navigation != nil && navigation === activeNavigation { activeNavigation = nil }
        state.updateWebKitFlags(isLoading: webView.isLoading)
        state.apply(.didFailProvisional)
        if (try? FariAppState.shouldBeepOnEvent(event: .didFailProvisional)) == true {
            NSSound.beep()
        }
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
    withExtendedLifetime(delegate) { app.run() }
}
