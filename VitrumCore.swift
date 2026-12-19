import AppKit
import Foundation

public struct VitrumMenuShortcut: Equatable, Sendable {
    public let keyEquivalent: String
    public let modifierMask: NSEvent.ModifierFlags

    public init(keyEquivalent: String, modifierMask: NSEvent.ModifierFlags = [.command]) {
        self.keyEquivalent = keyEquivalent
        self.modifierMask = modifierMask
    }
}

public enum VitrumURLNormalizeResult: Equatable, Sendable {
    case empty
    case invalid(String)
    case valid(URL)
}

public enum VitrumURLHelper: Sendable {
    public static func classify(_ raw: String) -> (trimmed: String, kind: FariAppState.URLInputKind) {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty { return (trimmed, .empty) }
        if trimmed.contains("://") { return (trimmed, .hasScheme) }
        if trimmed.hasPrefix("about:") { return (trimmed, .aboutScheme) }
        if trimmed == "localhost" || trimmed.hasPrefix("localhost:") || trimmed.hasPrefix("localhost/") {
            return (trimmed, .localhost)
        }
        if trimmed.hasPrefix("127.0.0.1") { return (trimmed, .loopbackIPv4) }
        if trimmed.hasPrefix("[::1]") { return (trimmed, .loopbackIPv6) }
        return (trimmed, .remoteHost)
    }

    public static func normalize(_ raw: String) -> VitrumURLNormalizeResult {
        let (trimmed, kind) = classify(raw)
        let rule = (try? FariAppState.urlSchemeRule(kind: kind)) ?? .rejectEmpty
        if rule == .rejectEmpty { return .empty }
        let prefix = (try? FariAppState.urlSchemePrefix(rule: rule)) ?? ""
        let target = prefix + trimmed
        guard let url = URL(string: target) else { return .invalid(target) }
        return .valid(url)
    }
}

public enum VitrumTitleResolver: Sendable {
    public static func windowTitle(pageTitle: String?, host: String?, isFailedBlank: Bool) -> String {
        let trimmedTitle = pageTitle?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let trimmedHost = host?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let kind = (try? FariAppState.resolveWindowTitleKind(
            hasPageTitle: !trimmedTitle.isEmpty,
            hasHost: !trimmedHost.isEmpty,
            hasLoadError: isFailedBlank
        )) ?? .defaultVitrum

        switch kind {
        case .pageTitle:
            return trimmedTitle
        case .hostFallback:
            return trimmedHost
        case .failedToLoad, .defaultVitrum:
            return (try? FariAppState.staticWindowTitle(kind: kind)) ?? "Vitrum"
        }
    }
}

@MainActor
public enum VitrumMenuBuilder {
    private static let allEnabledFrame: FariMenus.Frame = {
        let model = FariMenus.MenuModel(
            notLoading: false,
            atDefaultZoom: false,
            atMaxZoom: false,
            atMinZoom: false,
            cannotGoBack: false,
            cannotGoForward: false
        )
        return (try? FariMenus.render(model)) ?? FariMenus.Frame()
    }()

    public static func modifierFlags(for kind: FariAppState.ModifierKind) -> NSEvent.ModifierFlags {
        switch kind {
        case .none: return []
        case .cmd: return [.command]
        case .cmdOpt: return [.command, .option]
        case .cmdCtrl: return [.command, .control]
        }
    }

    public static func shortcut(for intent: FariMenus.MenuIntent) -> VitrumMenuShortcut? {
        guard let cmd = FariAppState.MenuCommand(rawValue: intent.fariTag) else { return nil }
        let key = (try? FariAppState.menuShortcutKey(cmd: cmd)) ?? ""
        guard !key.isEmpty else { return nil }
        let modKind = (try? FariAppState.menuShortcutModifiers(cmd: cmd)) ?? .none
        return VitrumMenuShortcut(keyEquivalent: key, modifierMask: modifierFlags(for: modKind))
    }

    public static func buildMainMenu(
        model: FariMenus.MenuModel,
        onIntent: @escaping @MainActor (FariMenus.MenuIntent) -> Void
    ) -> (frame: FariMenus.Frame, menu: NSMenu) {
        let frame = (try? FariMenus.render(model)) ?? FariMenus.Frame()
        let menu = FariMenus.buildNSMenu(from: frame, title: "MainMenu", onIntent: onIntent)
        applyShortcuts(nodes: frame.nodes, templateNodes: allEnabledFrame.nodes, to: menu)
        return (frame, menu)
    }

    public static func syncMainMenu(_ targetMenu: NSMenu, from freshMenu: NSMenu) {
        guard targetMenu.items.count == freshMenu.items.count else {
            let freshItems = freshMenu.items
            freshMenu.removeAllItems()
            targetMenu.removeAllItems()
            for item in freshItems { targetMenu.addItem(item) }
            return
        }
        for (existingTop, freshTop) in zip(targetMenu.items, freshMenu.items) {
            guard let existingSub = existingTop.submenu,
                  let freshSub = freshTop.submenu,
                  existingSub.title == freshSub.title
            else { continue }
            if !submenuMatches(existing: existingSub, fresh: freshSub) {
                let replacementItems = freshSub.items
                freshSub.removeAllItems()
                existingSub.removeAllItems()
                for item in replacementItems { existingSub.addItem(item) }
            }
        }
    }

    private static func submenuMatches(existing: NSMenu, fresh: NSMenu) -> Bool {
        guard existing.items.count >= fresh.items.count else { return false }
        for idx in 0..<fresh.items.count {
            let lhs = existing.items[idx]
            let rhs = fresh.items[idx]
            if lhs.isSeparatorItem != rhs.isSeparatorItem
                || lhs.title != rhs.title
                || lhs.isEnabled != rhs.isEnabled
                || lhs.keyEquivalent != rhs.keyEquivalent
                || lhs.keyEquivalentModifierMask != rhs.keyEquivalentModifierMask
            {
                return false
            }
        }
        return true
    }

    private static func applyShortcuts(
        nodes: [FariMenus.Node],
        templateNodes: [FariMenus.Node],
        to menu: NSMenu
    ) {
        let count = min(nodes.count, min(templateNodes.count, menu.items.count))
        for idx in 0..<count {
            let node = nodes[idx]
            let tmpl = templateNodes[idx]
            let item = menu.items[idx]
            switch node.kind {
            case .group:
                if let sub = item.submenu {
                    applyShortcuts(nodes: node.children, templateNodes: tmpl.children, to: sub)
                }
            case .button:
                if let slot = tmpl.bindingSlot,
                   Int(slot) < allEnabledFrame.bindings.count,
                   let sc = shortcut(for: allEnabledFrame.bindings[Int(slot)].intent)
                {
                    item.keyEquivalent = sc.keyEquivalent
                    item.keyEquivalentModifierMask = sc.modifierMask
                }
            case .text, .image, .progress:
                break
            }
        }
    }
}

@MainActor
public final class VitrumStateController {
    public private(set) var browser: FariAppState.BrowserState
    public private(set) var pendingURL: String? = nil
    public let menuMachine = FariMenus.MachineStore()

    public init() {
        self.browser = try! FariAppState.initialBrowserState()
    }

    public var launchPhase: FariAppState.LaunchPhase { browser.launch }
    public var navigationPhase: FariAppState.NavigationPhase { browser.nav }
    public var urlBarPhase: FariAppState.URLBarPhase { browser.urlBar }
    public var zoomStep: FariAppState.ZoomStep { browser.zoom }
    public var zoomPercent: UInt64 { (try? FariAppState.zoomStepPercent(step: browser.zoom)) ?? 100 }
    public var pageZoom: CGFloat { CGFloat(zoomPercent) / 100.0 }
    public var webViewIsLoading: Bool { browser.webviewLoading }
    public var canGoBack: Bool { browser.canGoBack }
    public var canGoForward: Bool { browser.canGoForward }

    public var hasPendingLoad: Bool { (try? FariAppState.navigationHasPendingLoad(phase: browser.nav)) ?? false }
    public var hasLoadedURL: Bool { (try? FariAppState.navigationHasLoadedUrl(phase: browser.nav)) ?? false }
    public var isFailedBlank: Bool { (try? FariAppState.navigationIsFailedBlank(phase: browser.nav)) ?? false }
    public var isURLBarVisible: Bool { (try? FariAppState.urlBarIsVisible(phase: browser.urlBar)) ?? false }
    public var isLoading: Bool { (try? FariAppState.isEffectivelyLoading(s: browser)) ?? false }

    public func canDismissURLBar(webViewHasURL: Bool) -> Bool {
        (try? FariAppState.browserCanDismissUrlBar(s: browser, webviewHasUrl: webViewHasURL)) ?? false
    }

    public func markReady() {
        if let next = try? FariAppState.markBrowserReady(s: browser) {
            browser = next
        }
    }

    public func receiveOpenURL(_ urlString: String) -> FariAppState.OpenURLDisposition {
        let disposition = (try? FariAppState.openUrlDisposition(phase: browser.launch)) ?? .queuePending
        if disposition == .queuePending { pendingURL = urlString }
        return disposition
    }

    public func consumeInitialLaunch(argURL: String?) -> (action: FariAppState.InitialLaunchAction, url: String?) {
        let action = (try? FariAppState.initialLaunchAction(
            hasPendingUrl: pendingURL != nil,
            hasArgUrl: argURL != nil
        )) ?? .showURLBar
        switch action {
        case .loadPending:
            let url = pendingURL
            pendingURL = nil
            return (.loadPending, url)
        case .loadArgument:
            return (.loadArgument, argURL)
        case .showURLBar:
            apply(.launchEmpty)
            return (.showURLBar, nil)
        }
    }

    public func apply(_ event: FariAppState.NavigationEvent) {
        if let next = try? FariAppState.stepBrowser(s: browser, event: event) {
            browser = next
        }
    }

    @discardableResult
    public func applyZoom(_ action: FariAppState.ZoomAction) -> UInt64 {
        if let next = try? FariAppState.applyBrowserZoom(s: browser, action: action) {
            browser = next
        }
        return zoomPercent
    }

    public func updateWebKitFlags(
        isLoading: Bool? = nil,
        canGoBack: Bool? = nil,
        canGoForward: Bool? = nil
    ) {
        if let next = try? FariAppState.updateBrowserWebkit(
            s: browser,
            webviewLoading: isLoading ?? browser.webviewLoading,
            canGoBack: canGoBack ?? browser.canGoBack,
            canGoForward: canGoForward ?? browser.canGoForward
        ) {
            browser = next
        }
    }

    public func buildMenuModel() -> FariMenus.MenuModel {
        let flags = try! FariAppState.computeMenuFlags(s: browser)
        return FariMenus.MenuModel(
            notLoading: flags.notLoading,
            atDefaultZoom: flags.atDefaultZoom,
            atMaxZoom: flags.atMaxZoom,
            atMinZoom: flags.atMinZoom,
            cannotGoBack: flags.cannotGoBack,
            cannotGoForward: flags.cannotGoForward
        )
    }

    @discardableResult
    public func dispatchMenuIntent(_ intent: FariMenus.MenuIntent) -> FariMenus.MenuSurfaceState {
        _ = menuMachine.send(intent)
        return menuMachine.state
    }
}
