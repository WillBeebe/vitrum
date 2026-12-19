import AppKit
import Foundation

@MainActor
private var passedChecks = 0
@MainActor
private var failedChecks: [String] = []

@MainActor
private func check(_ condition: @autoclosure () -> Bool, _ message: String, file: StaticString = #fileID, line: UInt = #line) {
    if condition() {
        passedChecks += 1
    } else {
        failedChecks.append("FAIL [\(file):\(line)] \(message)")
    }
}

@MainActor
private func checkEqual<T: Equatable>(_ actual: T, _ expected: T, _ message: String, file: StaticString = #fileID, line: UInt = #line) {
    if actual == expected {
        passedChecks += 1
    } else {
        failedChecks.append("FAIL [\(file):\(line)] \(message): expected \(expected), got \(actual)")
    }
}

@MainActor
private func runAppStateTests() throws {
    // 1. Launch & open-URL disposition
    checkEqual(try FariAppState.openUrlDisposition(phase: .booting), .queuePending, "booting queues open-URL")
    checkEqual(try FariAppState.openUrlDisposition(phase: .ready), .loadImmediately, "ready loads open-URL immediately")

    checkEqual(try FariAppState.initialLaunchAction(hasPendingUrl: true, hasArgUrl: true), .loadPending, "pending URL overrides CLI arg")
    checkEqual(try FariAppState.initialLaunchAction(hasPendingUrl: true, hasArgUrl: false), .loadPending, "pending URL loads")
    checkEqual(try FariAppState.initialLaunchAction(hasPendingUrl: false, hasArgUrl: true), .loadArgument, "CLI arg loads when no pending URL")
    checkEqual(try FariAppState.initialLaunchAction(hasPendingUrl: false, hasArgUrl: false), .showURLBar, "empty launch shows URL bar")

    // 2. URL classification & scheme rules
    checkEqual(try FariAppState.urlSchemeRule(kind: .empty), .rejectEmpty, "empty URL rejected")
    checkEqual(try FariAppState.urlSchemeRule(kind: .hasScheme), .preserveExisting, "explicit scheme preserved")
    checkEqual(try FariAppState.urlSchemeRule(kind: .aboutScheme), .preserveExisting, "about: scheme preserved")
    checkEqual(try FariAppState.urlSchemeRule(kind: .localhost), .prependHTTP, "localhost uses http")
    checkEqual(try FariAppState.urlSchemeRule(kind: .loopbackIPv4), .prependHTTP, "127.0.0.1 uses http")
    checkEqual(try FariAppState.urlSchemeRule(kind: .loopbackIPv6), .prependHTTP, "[::1] uses http")
    checkEqual(try FariAppState.urlSchemeRule(kind: .remoteHost), .prependHTTPS, "remote host uses https")

    checkEqual(VitrumURLHelper.normalize("   \n\t "), .empty, "whitespace-only URL is empty")
    checkEqual(VitrumURLHelper.normalize("https://example.com/a"), .valid(URL(string: "https://example.com/a")!), "https preserved")
    checkEqual(VitrumURLHelper.normalize("about:blank"), .valid(URL(string: "about:blank")!), "about:blank preserved")
    checkEqual(VitrumURLHelper.normalize("localhost"), .valid(URL(string: "http://localhost")!), "bare localhost gets http")
    checkEqual(VitrumURLHelper.normalize("localhost:8080/app"), .valid(URL(string: "http://localhost:8080/app")!), "localhost:port gets http")
    checkEqual(VitrumURLHelper.normalize("localhost/test"), .valid(URL(string: "http://localhost/test")!), "localhost/path gets http")
    checkEqual(VitrumURLHelper.normalize("127.0.0.1:3000"), .valid(URL(string: "http://127.0.0.1:3000")!), "127.0.0.1 gets http")
    checkEqual(VitrumURLHelper.normalize("[::1]:9000"), .valid(URL(string: "http://[::1]:9000")!), "[::1] gets http")
    checkEqual(VitrumURLHelper.normalize("example.com"), .valid(URL(string: "https://example.com")!), "remote host gets https")
    if case .invalid = VitrumURLHelper.normalize("http://exa mple.com") {
        passedChecks += 1
    } else {
        failedChecks.append("FAIL invalid URL with unescaped space did not return .invalid")
    }

    // 3. URL bar dismissal, provisional error, cancellation, popup, window title rules
    checkEqual(try FariAppState.canDismissUrlBar(hasLoadedUrl: false, hasPendingLoad: false), false, "cannot dismiss on blank")
    checkEqual(try FariAppState.canDismissUrlBar(hasLoadedUrl: false, hasPendingLoad: true), true, "can dismiss during initial load")
    checkEqual(try FariAppState.canDismissUrlBar(hasLoadedUrl: true, hasPendingLoad: false), true, "can dismiss when page loaded")
    checkEqual(try FariAppState.canDismissUrlBar(hasLoadedUrl: true, hasPendingLoad: true), true, "can dismiss during subsequent load")

    checkEqual(try FariAppState.shouldHandleProvisionalError(isCancelled: true), false, "cancelled provisional error ignored")
    checkEqual(try FariAppState.shouldHandleProvisionalError(isCancelled: false), true, "real provisional error handled")

    checkEqual(try FariAppState.shouldClearPendingOnCancel(matchesActiveNav: true, isStillLoading: false), true, "matching stopped cancel clears pending")
    checkEqual(try FariAppState.shouldClearPendingOnCancel(matchesActiveNav: true, isStillLoading: true), false, "still loading does not clear pending")
    checkEqual(try FariAppState.shouldClearPendingOnCancel(matchesActiveNav: false, isStillLoading: false), false, "stale navigation cancel ignored")
    checkEqual(try FariAppState.shouldClearPendingOnCancel(matchesActiveNav: false, isStillLoading: true), false, "superseded navigation cancel ignored")

    checkEqual(try FariAppState.shouldShowErrorTitle(hasLoadedUrl: false), true, "blank provisional failure shows error title")
    checkEqual(try FariAppState.shouldShowErrorTitle(hasLoadedUrl: true), false, "loaded page preserves title on failure")

    checkEqual(try FariAppState.shouldOpenPopupInSameWindow(hasTargetFrame: false), true, "nil targetFrame loads in same window")
    checkEqual(try FariAppState.shouldOpenPopupInSameWindow(hasTargetFrame: true), false, "existing targetFrame not hijacked")

    checkEqual(VitrumTitleResolver.windowTitle(pageTitle: "  Docs  ", host: "example.com", isFailedBlank: true), "Docs", "page title wins")
    checkEqual(VitrumTitleResolver.windowTitle(pageTitle: "  ", host: "example.com", isFailedBlank: false), "example.com", "host fallback wins over default")
    checkEqual(VitrumTitleResolver.windowTitle(pageTitle: nil, host: nil, isFailedBlank: true), "Vitrum - Failed to load", "failed blank shows banner")
    checkEqual(VitrumTitleResolver.windowTitle(pageTitle: nil, host: nil, isFailedBlank: false), "Vitrum", "default window title")

    // 4. Checked zoom bounds [50, 300]
    checkEqual(try FariAppState.nextZoomPercent(current: 100, action: .zoomIn), 110, "zoom in 100 -> 110")
    checkEqual(try FariAppState.nextZoomPercent(current: 295, action: .zoomIn), 300, "zoom in clamps at 300")
    checkEqual(try FariAppState.nextZoomPercent(current: 300, action: .zoomIn), 300, "zoom in stays at 300")
    checkEqual(try FariAppState.nextZoomPercent(current: 100, action: .zoomOut), 90, "zoom out 100 -> 90")
    checkEqual(try FariAppState.nextZoomPercent(current: 55, action: .zoomOut), 50, "zoom out clamps at 50")
    checkEqual(try FariAppState.nextZoomPercent(current: 50, action: .zoomOut), 50, "zoom out stays at 50")
    checkEqual(try FariAppState.nextZoomPercent(current: 240, action: .reset), 100, "zoom reset -> 100")

    checkEqual(try FariAppState.canZoomIn(current: 299), true, "canZoomIn at 299")
    checkEqual(try FariAppState.canZoomIn(current: 300), false, "cannot zoom in at 300")
    checkEqual(try FariAppState.canZoomOut(current: 51), true, "canZoomOut at 51")
    checkEqual(try FariAppState.canZoomOut(current: 50), false, "cannot zoom out at 50")
    checkEqual(try FariAppState.isDefaultZoom(current: 100), true, "100 is default zoom")
    checkEqual(try FariAppState.isDefaultZoom(current: 110), false, "110 is not default zoom")

    var rejectedLow = false
    do {
        _ = try FariAppState.nextZoomPercent(current: 49, action: .zoomIn)
    } catch is FariAppState.FariError {
        rejectedLow = true
    }
    check(rejectedLow, "Range<50,300> rejects 49")

    var rejectedHigh = false
    do {
        _ = try FariAppState.nextZoomPercent(current: 301, action: .zoomOut)
    } catch is FariAppState.FariError {
        rejectedHigh = true
    }
    check(rejectedHigh, "Range<50,300> rejects 301")

    // 5. FariTheme tokens, shortcuts, responder routing, and URL-bar command projection
    checkEqual(FariTheme.windowWidth, 1280, "FariTheme windowWidth == 1280")
    checkEqual(FariTheme.windowHeight, 840, "FariTheme windowHeight == 840")
    checkEqual(FariTheme.windowMinWidth, 320, "FariTheme windowMinWidth == 320")
    checkEqual(FariTheme.windowMinHeight, 240, "FariTheme windowMinHeight == 240")
    checkEqual(FariTheme.urlBarWidth, 620, "FariTheme urlBarWidth == 620")
    checkEqual(FariTheme.urlBarHeight, 42, "FariTheme urlBarHeight == 42")
    checkEqual(FariTheme.urlBarRadius, 10, "FariTheme urlBarRadius == 10")
    checkEqual(FariTheme.urlBarShadowOffsetY, -4, "FariTheme urlBarShadowOffsetY == -4")
    checkEqual(FariTheme.urlBarShadowAlpha, 0.25, "FariTheme urlBarShadowAlpha == 0.25")
    checkEqual(try FariAppState.appWindowTitle(), "Vitrum", "FariAppState appWindowTitle")
    checkEqual(try FariAppState.urlPlaceholder(), "Enter URL and press Return", "FariAppState urlPlaceholder")
    checkEqual(try FariAppState.frameAutosaveName(), "VitrumMainWindow", "FariAppState frameAutosaveName")
    checkEqual(try FariAppState.urlSchemePrefix(rule: .prependHTTP), "http://", "http prefix")
    checkEqual(try FariAppState.urlSchemePrefix(rule: .prependHTTPS), "https://", "https prefix")
    checkEqual(try FariAppState.urlBarCommand(wasVisible: false, nowVisible: true, forceFocus: false, hasPrefill: true), .showWithPrefill, "hidden->visible with prefill")
    checkEqual(try FariAppState.urlBarCommand(wasVisible: false, nowVisible: true, forceFocus: false, hasPrefill: false), .showAndFocus, "hidden->visible focuses")
    checkEqual(try FariAppState.urlBarCommand(wasVisible: true, nowVisible: false, forceFocus: false, hasPrefill: false), .hideAndFocusWebView, "visible->hidden focuses webview")
    checkEqual(try FariAppState.urlBarCommand(wasVisible: true, nowVisible: true, forceFocus: false, hasPrefill: false), .noChange, "steady visible is noChange")
    checkEqual(try FariAppState.shouldBeepOnEvent(event: .submitInvalidURL), true, "beep on invalid URL")
    checkEqual(try FariAppState.shouldBeepOnEvent(event: .didFailProvisional), true, "beep on provisional fail")
    checkEqual(try FariAppState.shouldBeepOnEvent(event: .didCommit), false, "no beep on commit")
    checkEqual(try FariAppState.menuShortcutKey(cmd: .openLocation), "l", "Cmd+L shortcut from Fari")
    checkEqual(try FariAppState.menuShortcutModifiers(cmd: .hideOthers), .cmdOpt, "Hide Others uses Cmd+Opt")
    checkEqual(try FariAppState.menuShortcutModifiers(cmd: .toggleFullScreen), .cmdCtrl, "Toggle Full Screen uses Cmd+Ctrl")
    checkEqual(try FariAppState.menuShortcutKey(cmd: .showAll), "", "Show All has no shortcut")
    checkEqual(try FariAppState.menuEffect(cmd: .copy), .sendFirstResponder, "Copy routes to first responder")
    checkEqual(try FariAppState.menuResponderSelector(cmd: .copy), "copy:", "Copy selector from Fari")
    checkEqual(try FariAppState.menuResponderSelector(cmd: .toggleFullScreen), "toggleFullScreen:", "FullScreen selector from Fari")
    checkEqual(try FariAppState.menuEffect(cmd: .quitVitrum), .terminateApp, "Quit routes to terminateApp")
    checkEqual(try FariAppState.nextZoomStep(step: .z100, action: .zoomIn), .z110, "ZoomStep z100->z110")
    checkEqual(try FariAppState.nextZoomStep(step: .z300, action: .zoomIn), .z300, "ZoomStep z300 clamps")
    checkEqual(try FariAppState.nextZoomStep(step: .z50, action: .zoomOut), .z50, "ZoomStep z50 clamps")
    checkEqual(try FariAppState.nextZoomStep(step: .z240, action: .reset), .z100, "ZoomStep reset->z100")
}

@MainActor
private func runNavigationAndFailureRecoveryTests() {
    let ctrl = VitrumStateController()

    // Sequence A: open-URL while booting -> consumed on launch
    checkEqual(ctrl.receiveOpenURL("https://queued.example"), .queuePending, "booting queues URL")
    ctrl.markReady()
    checkEqual(ctrl.receiveOpenURL("https://live.example"), .loadImmediately, "ready does not queue")
    let launchQueued = ctrl.consumeInitialLaunch(argURL: "https://arg.example")
    checkEqual(launchQueued.action, .loadPending, "queued URL beats CLI arg")
    checkEqual(launchQueued.url, "https://queued.example", "queued URL value preserved")
    checkEqual(ctrl.pendingURL, nil, "pending URL cleared after consumption")

    // Sequence A2: Invalid CLI arg URL at startup must reveal URL bar (never strand on blank hidden bar)
    let badStartCtrl = VitrumStateController()
    badStartCtrl.markReady()
    let badArgLaunch = badStartCtrl.consumeInitialLaunch(argURL: "http://bad host")
    checkEqual(badArgLaunch.action, .loadArgument, "bad arg selects loadArgument")
    checkEqual(badStartCtrl.urlBarPhase, .hidden, "bar starts hidden before load")
    badStartCtrl.apply(.submitInvalidURL)
    checkEqual(badStartCtrl.navigationPhase, .blank, "bad startup arg keeps nav blank")
    checkEqual(badStartCtrl.urlBarPhase, .visibleError, "bad startup arg reveals URL bar in visibleError")
    checkEqual(badStartCtrl.isURLBarVisible, true, "URL bar visible after invalid startup URL")

    // Sequence B: Empty launch -> Esc blocked -> invalid URL stays open -> failed provisional -> retry -> commit
    let blankCtrl = VitrumStateController()
    blankCtrl.markReady()
    let emptyLaunch = blankCtrl.consumeInitialLaunch(argURL: nil)
    checkEqual(emptyLaunch.action, .showURLBar, "empty launch shows URL bar")
    checkEqual(blankCtrl.navigationPhase, .blank, "empty launch nav is blank")
    checkEqual(blankCtrl.urlBarPhase, .visibleInitial, "empty launch url bar is visibleInitial")
    checkEqual(blankCtrl.canDismissURLBar(webViewHasURL: false), false, "cannot dismiss on blank")

    blankCtrl.apply(.cancelURLBar)
    checkEqual(blankCtrl.urlBarPhase, .visibleInitial, "Escape on blank keeps URL bar visible")

    blankCtrl.apply(.submitInvalidURL)
    checkEqual(blankCtrl.navigationPhase, .blank, "invalid URL leaves nav blank")
    checkEqual(blankCtrl.urlBarPhase, .visibleInitial, "invalid URL keeps URL bar open")

    blankCtrl.apply(.submitValidURL)
    checkEqual(blankCtrl.navigationPhase, .loadingInitial, "valid URL transitions to loadingInitial")
    checkEqual(blankCtrl.urlBarPhase, .hidden, "valid URL hides URL bar")
    checkEqual(blankCtrl.hasPendingLoad, true, "loadingInitial has pending load")

    // Provisional failure on blank page
    blankCtrl.apply(.didFailProvisional)
    checkEqual(blankCtrl.navigationPhase, .failedBlank, "provisional failure from blank enters failedBlank")
    checkEqual(blankCtrl.urlBarPhase, .visibleError, "provisional failure reopens URL bar in visibleError")
    checkEqual(blankCtrl.isFailedBlank, true, "isFailedBlank true")
    checkEqual(blankCtrl.hasPendingLoad, false, "pending load cleared on provisional failure")
    checkEqual(blankCtrl.canDismissURLBar(webViewHasURL: false), false, "cannot dismiss URL bar on failedBlank")

    blankCtrl.apply(.cancelURLBar)
    checkEqual(blankCtrl.urlBarPhase, .visibleError, "Escape on failedBlank keeps URL bar visible")

    // Retry valid URL -> Stop mid-flight -> URL bar reappears cleanly
    blankCtrl.apply(.submitValidURL)
    checkEqual(blankCtrl.navigationPhase, .loadingInitial, "retry enters loadingInitial")
    checkEqual(blankCtrl.urlBarPhase, .hidden, "retry hides URL bar")
    blankCtrl.apply(.stop)
    checkEqual(blankCtrl.navigationPhase, .blank, "stop during loadingInitial returns to blank")
    checkEqual(blankCtrl.urlBarPhase, .visibleInitial, "stop during loadingInitial reopens URL bar")
    checkEqual(blankCtrl.hasPendingLoad, false, "stop clears pending load")

    // Retry again -> commit -> finish -> loaded
    blankCtrl.apply(.submitValidURL)
    blankCtrl.apply(.didCommit)
    checkEqual(blankCtrl.navigationPhase, .loaded, "didCommit transitions to loaded")
    checkEqual(blankCtrl.hasLoadedURL, true, "hasLoadedURL true after commit")
    checkEqual(blankCtrl.hasPendingLoad, false, "hasPendingLoad false after commit")
    checkEqual(blankCtrl.isFailedBlank, false, "isFailedBlank false after commit")

    // Cmd+L on loaded page -> Esc dismisses cleanly back to page
    blankCtrl.apply(.focusURLBar)
    checkEqual(blankCtrl.urlBarPhase, .visibleEditing, "focus on loaded page enters visibleEditing")
    checkEqual(blankCtrl.canDismissURLBar(webViewHasURL: true), true, "can dismiss on loaded page")
    blankCtrl.apply(.cancelURLBar)
    checkEqual(blankCtrl.urlBarPhase, .hidden, "Esc hides URL bar on loaded page")

    // Sequence C: Loaded page -> navigate to bad URL -> provisional failure keeps loaded page + allows Esc
    blankCtrl.apply(.focusURLBar)
    blankCtrl.apply(.submitValidURL)
    checkEqual(blankCtrl.navigationPhase, .loadingPage, "load from loaded enters loadingPage")
    checkEqual(blankCtrl.hasLoadedURL, true, "loadingPage still remembers loaded page")
    checkEqual(blankCtrl.hasPendingLoad, true, "loadingPage has pending load")
    blankCtrl.apply(.didFailProvisional)
    checkEqual(blankCtrl.navigationPhase, .loaded, "provisional failure from loadingPage returns to loaded")
    checkEqual(blankCtrl.isFailedBlank, false, "loaded page does not enter failedBlank")
    checkEqual(blankCtrl.urlBarPhase, .visibleError, "URL bar opens with failing URL for editing")
    blankCtrl.apply(.cancelURLBar)
    checkEqual(blankCtrl.urlBarPhase, .hidden, "Esc dismisses error bar back to loaded page")

    // Sequence D: Loaded page -> Reload -> Stop returns cleanly to loaded without popping URL bar
    blankCtrl.apply(.reload)
    checkEqual(blankCtrl.navigationPhase, .loadingPage, "reload enters loadingPage")
    blankCtrl.apply(.stop)
    checkEqual(blankCtrl.navigationPhase, .loaded, "stop during loadingPage returns to loaded")
    checkEqual(blankCtrl.urlBarPhase, .hidden, "stop during loadingPage keeps URL bar hidden")

    // Zoom state updates MenuModel flags accurately
    checkEqual(blankCtrl.buildMenuModel().atDefaultZoom, true, "default menu model has atDefaultZoom")
    checkEqual(blankCtrl.buildMenuModel().atMaxZoom, false, "default menu model has !atMaxZoom")
    checkEqual(blankCtrl.buildMenuModel().atMinZoom, false, "default menu model has !atMinZoom")
    for _ in 0..<25 {
        blankCtrl.applyZoom(.zoomIn)
    }
    checkEqual(blankCtrl.zoomPercent, 300, "zoom caps at 300")
    checkEqual(blankCtrl.buildMenuModel().atMaxZoom, true, "atMaxZoom true at 300")
    checkEqual(blankCtrl.buildMenuModel().atDefaultZoom, false, "atDefaultZoom false at 300")
    blankCtrl.applyZoom(.reset)
    checkEqual(blankCtrl.zoomPercent, 100, "zoom reset restores 100")
    for _ in 0..<10 {
        blankCtrl.applyZoom(.zoomOut)
    }
    checkEqual(blankCtrl.zoomPercent, 50, "zoom floors at 50")
    checkEqual(blankCtrl.buildMenuModel().atMinZoom, true, "atMinZoom true at 50")
}

@MainActor
private func runMenuSurfaceAndMachineTests() throws {
    _ = NSApplication.shared

    // 1. FariMenus.MachineStore transitions
    let machine = FariMenus.MachineStore()
    checkEqual(machine.state, .locationPrompt, "initial menu surface state is locationPrompt")
    checkEqual(machine.send(.reloadPage), true, "send reloadPage succeeds")
    checkEqual(machine.state, .loading, "reloadPage -> loading")
    checkEqual(machine.send(.zoomIn), true, "send zoomIn preserves loading")
    checkEqual(machine.state, .loading, "zoomIn preserves state")
    checkEqual(machine.send(.stopLoading), true, "send stopLoading succeeds")
    checkEqual(machine.state, .browsing, "stopLoading -> browsing")
    checkEqual(machine.send(.copy), true, "copy preserves browsing")
    checkEqual(machine.state, .browsing, "copy preserves state")
    checkEqual(machine.send(.goBack), true, "goBack -> loading")
    checkEqual(machine.state, .loading, "goBack sets loading")
    checkEqual(machine.send(.goForward), true, "goForward -> loading")
    checkEqual(machine.state, .loading, "goForward sets loading")
    checkEqual(machine.send(.openLocation), true, "openLocation -> locationPrompt")
    checkEqual(machine.state, .locationPrompt, "openLocation sets locationPrompt")
    checkEqual(machine.send(.closeWindow), true, "closeWindow -> closing")
    checkEqual(machine.state, .closing, "closeWindow sets closing")
    machine.reset()
    checkEqual(machine.state, .locationPrompt, "reset restores locationPrompt")
    checkEqual(machine.send(.quitVitrum), true, "quitVitrum -> closing")
    checkEqual(machine.state, .closing, "quitVitrum sets closing")

    // Strict JSON state/intent codec roundtrips
    let stateJSON = try FariMenus.encodeState(.loading)
    checkEqual(try FariMenus.decodeState(stateJSON), .loading, "state JSON roundtrip")
    let intentJSON = try FariMenus.encodeIntent(.openLocation)
    checkEqual(try FariMenus.decodeIntent(intentJSON), .openLocation, "intent JSON roundtrip")

    // 2. Disabled-binding invariant when all dynamic items are disabled
    let restrictedModel = FariMenus.MenuModel(
        notLoading: true,
        atDefaultZoom: true,
        atMaxZoom: true,
        atMinZoom: true,
        cannotGoBack: true,
        cannotGoForward: true
    )
    let restrictedFrame = try FariMenus.render(restrictedModel)
    let forbiddenIntents: Set<FariMenus.MenuIntent> = [
        .stopLoading, .zoomReset, .zoomIn, .zoomOut, .goBack, .goForward,
    ]
    for binding in restrictedFrame.bindings {
        check(!forbiddenIntents.contains(binding.intent), "disabled menu item must emit zero bindings (\(binding.intent))")
    }
    func assertDisabledNodesHaveNoBinding(_ nodes: [FariMenus.Node]) {
        for node in nodes {
            if node.kind == .button && node.disabled {
                check(node.bindingSlot == nil, "disabled button \(node.label ?? "") has nil bindingSlot")
            }
            assertDisabledNodesHaveNoBinding(node.children)
        }
    }
    assertDisabledNodesHaveNoBinding(restrictedFrame.nodes)

    // Verify disabled NSMenuItems still retain key equivalents while having isEnabled == false and nil action.
    let (_, restrictedMenu) = VitrumMenuBuilder.buildMainMenu(model: restrictedModel) { _ in }
    let viewSubRestricted = restrictedMenu.items[3].submenu!
    let stopRestricted = viewSubRestricted.items[1]
    checkEqual(stopRestricted.title, "Stop", "View[1] is Stop")
    checkEqual(stopRestricted.isEnabled, false, "disabled Stop has isEnabled == false")
    check(stopRestricted.action == nil, "disabled Stop has nil action")
    checkEqual(stopRestricted.keyEquivalent, ".", "disabled Stop preserves '.' keyEquivalent")
    checkEqual(stopRestricted.keyEquivalentModifierMask, [.command], "disabled Stop preserves Cmd modifier")

    let navSubRestricted = restrictedMenu.items[4].submenu!
    checkEqual(navSubRestricted.items[0].isEnabled, false, "disabled Back has isEnabled == false")
    checkEqual(navSubRestricted.items[0].keyEquivalent, "[", "disabled Back preserves '[' keyEquivalent")
    checkEqual(navSubRestricted.items[1].isEnabled, false, "disabled Forward has isEnabled == false")
    checkEqual(navSubRestricted.items[1].keyEquivalent, "]", "disabled Forward preserves ']' keyEquivalent")

    // 3. Fully enabled menu bar structure, titles, shortcuts, separators, and action dispatch
    let allEnabledModel = FariMenus.MenuModel(
        notLoading: false,
        atDefaultZoom: false,
        atMaxZoom: false,
        atMinZoom: false,
        cannotGoBack: false,
        cannotGoForward: false
    )
    var firedIntents: [FariMenus.MenuIntent] = []
    let ctrl = VitrumStateController()
    let (enabledFrame, mainMenu) = VitrumMenuBuilder.buildMainMenu(model: allEnabledModel) { intent in
        firedIntents.append(intent)
        ctrl.dispatchMenuIntent(intent)
    }

    checkEqual(enabledFrame.bindings.count, 20, "all 20 menu actions bound when enabled")
    checkEqual(mainMenu.items.count, 5, "main menu has 5 top-level menus")
    checkEqual(mainMenu.items.map { $0.submenu?.title ?? "" }, ["Vitrum", "File", "Edit", "View", "Navigate"], "top-level menu titles match")

    struct ExpectedItem {
        let title: String
        let isSeparator: Bool
        let key: String
        let mods: NSEvent.ModifierFlags
        let intent: FariMenus.MenuIntent?
    }

    let expectedMenus: [(String, [ExpectedItem])] = [
        ("Vitrum", [
            ExpectedItem(title: "Hide Vitrum", isSeparator: false, key: "h", mods: [.command], intent: .hideVitrum),
            ExpectedItem(title: "Hide Others", isSeparator: false, key: "h", mods: [.command, .option], intent: .hideOthers),
            ExpectedItem(title: "Show All", isSeparator: false, key: "", mods: [.command], intent: .showAll),
            ExpectedItem(title: "", isSeparator: true, key: "", mods: [], intent: nil),
            ExpectedItem(title: "Quit Vitrum", isSeparator: false, key: "q", mods: [.command], intent: .quitVitrum),
        ]),
        ("File", [
            ExpectedItem(title: "Open Location…", isSeparator: false, key: "l", mods: [.command], intent: .openLocation),
            ExpectedItem(title: "", isSeparator: true, key: "", mods: [], intent: nil),
            ExpectedItem(title: "Close", isSeparator: false, key: "w", mods: [.command], intent: .closeWindow),
        ]),
        ("Edit", [
            ExpectedItem(title: "Undo", isSeparator: false, key: "z", mods: [.command], intent: .undo),
            ExpectedItem(title: "Redo", isSeparator: false, key: "Z", mods: [.command], intent: .redo),
            ExpectedItem(title: "", isSeparator: true, key: "", mods: [], intent: nil),
            ExpectedItem(title: "Cut", isSeparator: false, key: "x", mods: [.command], intent: .cut),
            ExpectedItem(title: "Copy", isSeparator: false, key: "c", mods: [.command], intent: .copy),
            ExpectedItem(title: "Paste", isSeparator: false, key: "v", mods: [.command], intent: .paste),
            ExpectedItem(title: "Select All", isSeparator: false, key: "a", mods: [.command], intent: .selectAll),
        ]),
        ("View", [
            ExpectedItem(title: "Reload", isSeparator: false, key: "r", mods: [.command], intent: .reloadPage),
            ExpectedItem(title: "Stop", isSeparator: false, key: ".", mods: [.command], intent: .stopLoading),
            ExpectedItem(title: "", isSeparator: true, key: "", mods: [], intent: nil),
            ExpectedItem(title: "Actual Size", isSeparator: false, key: "0", mods: [.command], intent: .zoomReset),
            ExpectedItem(title: "Zoom In", isSeparator: false, key: "=", mods: [.command], intent: .zoomIn),
            ExpectedItem(title: "Zoom Out", isSeparator: false, key: "-", mods: [.command], intent: .zoomOut),
            ExpectedItem(title: "", isSeparator: true, key: "", mods: [], intent: nil),
            ExpectedItem(title: "Toggle Full Screen", isSeparator: false, key: "f", mods: [.command, .control], intent: .toggleFullScreen),
        ]),
        ("Navigate", [
            ExpectedItem(title: "Back", isSeparator: false, key: "[", mods: [.command], intent: .goBack),
            ExpectedItem(title: "Forward", isSeparator: false, key: "]", mods: [.command], intent: .goForward),
        ]),
    ]

    var expectedFired: [FariMenus.MenuIntent] = []
    for (menuIdx, (menuTitle, expectedItems)) in expectedMenus.enumerated() {
        let sub = mainMenu.items[menuIdx].submenu!
        checkEqual(sub.title, menuTitle, "submenu \(menuIdx) title")
        checkEqual(sub.items.count, expectedItems.count, "\(menuTitle) item count")
        for (itemIdx, exp) in expectedItems.enumerated() {
            let item = sub.items[itemIdx]
            checkEqual(item.isSeparatorItem, exp.isSeparator, "\(menuTitle)[\(itemIdx)] separator")
            if !exp.isSeparator {
                checkEqual(item.title, exp.title, "\(menuTitle)[\(itemIdx)] title")
                checkEqual(item.isEnabled, true, "\(menuTitle)[\(itemIdx)] enabled")
                checkEqual(item.keyEquivalent, exp.key, "\(menuTitle)[\(itemIdx)] keyEquivalent")
                if !exp.key.isEmpty {
                    checkEqual(item.keyEquivalentModifierMask, exp.mods, "\(menuTitle)[\(itemIdx)] modifierMask")
                }
                sub.performActionForItem(at: itemIdx)
                if let intent = exp.intent {
                    expectedFired.append(intent)
                }
            }
        }
    }

    checkEqual(firedIntents, expectedFired, "performing all 20 menu items dispatches exact FariMenus.MenuIntent sequence")
    checkEqual(ctrl.menuMachine.state, .loading, "final action (.goForward) leaves MachineStore in .loading")

    // 4. In-place menu syncing preserves top-level NSMenu identities while updating View & Navigate
    let paneSubBefore = mainMenu.items[0].submenu!
    let editSubBefore = mainMenu.items[2].submenu!
    let viewSubBefore = mainMenu.items[3].submenu!
    let navSubBefore = mainMenu.items[4].submenu!

    VitrumMenuBuilder.syncMainMenu(mainMenu, from: restrictedMenu)
    check(mainMenu.items[0].submenu === paneSubBefore, "syncMainMenu preserves Vitrum submenu object")
    check(mainMenu.items[2].submenu === editSubBefore, "syncMainMenu preserves Edit submenu object")
    check(mainMenu.items[3].submenu === viewSubBefore, "syncMainMenu preserves View submenu object")
    check(mainMenu.items[4].submenu === navSubBefore, "syncMainMenu preserves Navigate submenu object")
    checkEqual(viewSubBefore.items[1].isEnabled, false, "syncMainMenu disables View > Stop")
    checkEqual(viewSubBefore.items[3].isEnabled, false, "syncMainMenu disables View > Actual Size")
    checkEqual(navSubBefore.items[0].isEnabled, false, "syncMainMenu disables Navigate > Back")
    checkEqual(navSubBefore.items[1].isEnabled, false, "syncMainMenu disables Navigate > Forward")
}

@main
@MainActor
struct FariVitrumTestRunner {
    static func main() {
        do {
            try runAppStateTests()
            runNavigationAndFailureRecoveryTests()
            try runMenuSurfaceAndMachineTests()
        } catch {
            failedChecks.append("UNCAUGHT ERROR: \(error)")
        }

        if failedChecks.isEmpty {
            print("PASS: \(passedChecks) checks passed across FariAppState, FariMenus, MachineStore, VitrumStateController, and AppKit NSMenu.")
            exit(0)
        } else {
            for failure in failedChecks {
                fputs("\(failure)\n", stderr)
            }
            fputs("SUMMARY: \(passedChecks) passed, \(failedChecks.count) failed\n", stderr)
            exit(1)
        }
    }
}
