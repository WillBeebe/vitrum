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
        if trimmed.isEmpty {
            return (trimmed, .empty)
        }
        if trimmed.contains("://") {
            return (trimmed, .hasScheme)
        }
        if trimmed.hasPrefix("about:") {
            return (trimmed, .aboutScheme)
        }
        if trimmed == "localhost"
            || trimmed.hasPrefix("localhost:")
            || trimmed.hasPrefix("localhost/")
        {
            return (trimmed, .localhost)
        }
        if trimmed.hasPrefix("127.0.0.1") {
            return (trimmed, .loopbackIPv4)
        }
        if trimmed.hasPrefix("[::1]") {
            return (trimmed, .loopbackIPv6)
        }
        return (trimmed, .remoteHost)
    }

    public static func normalize(_ raw: String) -> VitrumURLNormalizeResult {
        let (trimmed, kind) = classify(raw)
        let rule = (try? FariAppState.urlSchemeRule(kind: kind)) ?? .rejectEmpty
        let target: String
        switch rule {
        case .rejectEmpty:
            return .empty
        case .preserveExisting:
            target = trimmed
        case .prependHTTP:
            target = "http://\(trimmed)"
        case .prependHTTPS:
            target = "https://\(trimmed)"
        }
        guard let url = URL(string: target) else {
            return .invalid(target)
        }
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
        case .failedToLoad:
            return "Vitrum — Failed to load"
        case .defaultVitrum:
            return "Vitrum"
        }
    }
}

@MainActor
public enum VitrumMenuBuilder {
    public static func shortcut(forClasses classes: [String]) -> VitrumMenuShortcut? {
        for token in classes {
            switch token {
            case "shortcut-cmd-h":
                return VitrumMenuShortcut(keyEquivalent: "h", modifierMask: [.command])
            case "shortcut-cmd-opt-h":
                return VitrumMenuShortcut(keyEquivalent: "h", modifierMask: [.command, .option])
            case "shortcut-cmd-q":
                return VitrumMenuShortcut(keyEquivalent: "q", modifierMask: [.command])
            case "shortcut-cmd-l":
                return VitrumMenuShortcut(keyEquivalent: "l", modifierMask: [.command])
            case "shortcut-cmd-w":
                return VitrumMenuShortcut(keyEquivalent: "w", modifierMask: [.command])
            case "shortcut-cmd-z":
                return VitrumMenuShortcut(keyEquivalent: "z", modifierMask: [.command])
            case "shortcut-cmd-shift-z":
                return VitrumMenuShortcut(keyEquivalent: "Z", modifierMask: [.command])
            case "shortcut-cmd-x":
                return VitrumMenuShortcut(keyEquivalent: "x", modifierMask: [.command])
            case "shortcut-cmd-c":
                return VitrumMenuShortcut(keyEquivalent: "c", modifierMask: [.command])
            case "shortcut-cmd-v":
                return VitrumMenuShortcut(keyEquivalent: "v", modifierMask: [.command])
            case "shortcut-cmd-a":
                return VitrumMenuShortcut(keyEquivalent: "a", modifierMask: [.command])
            case "shortcut-cmd-r":
                return VitrumMenuShortcut(keyEquivalent: "r", modifierMask: [.command])
            case "shortcut-cmd-dot":
                return VitrumMenuShortcut(keyEquivalent: ".", modifierMask: [.command])
            case "shortcut-cmd-0":
                return VitrumMenuShortcut(keyEquivalent: "0", modifierMask: [.command])
            case "shortcut-cmd-eq":
                return VitrumMenuShortcut(keyEquivalent: "=", modifierMask: [.command])
            case "shortcut-cmd-minus":
                return VitrumMenuShortcut(keyEquivalent: "-", modifierMask: [.command])
            case "shortcut-cmd-ctrl-f":
                return VitrumMenuShortcut(keyEquivalent: "f", modifierMask: [.command, .control])
            case "shortcut-cmd-lbracket":
                return VitrumMenuShortcut(keyEquivalent: "[", modifierMask: [.command])
            case "shortcut-cmd-rbracket":
                return VitrumMenuShortcut(keyEquivalent: "]", modifierMask: [.command])
            default:
                continue
            }
        }
        return nil
    }

    public static func buildMainMenu(
        model: FariMenus.MenuModel,
        onIntent: @escaping @MainActor (FariMenus.MenuIntent) -> Void
    ) -> (frame: FariMenus.Frame, menu: NSMenu) {
        let frame = (try? FariMenus.render(model)) ?? FariMenus.Frame()
        let menu = FariMenus.buildNSMenu(from: frame, title: "MainMenu", onIntent: onIntent)
        applyShortcuts(nodes: frame.nodes, to: menu)
        return (frame, menu)
    }

    public static func syncMainMenu(_ targetMenu: NSMenu, from freshMenu: NSMenu) {
        guard targetMenu.items.count == freshMenu.items.count else {
            let freshItems = freshMenu.items
            freshMenu.removeAllItems()
            targetMenu.removeAllItems()
            for item in freshItems {
                targetMenu.addItem(item)
            }
            return
        }

        for (existingTop, freshTop) in zip(targetMenu.items, freshMenu.items) {
            guard let existingSub = existingTop.submenu,
                  let freshSub = freshTop.submenu,
                  existingSub.title == freshSub.title
            else {
                continue
            }
            if !submenuMatches(existing: existingSub, fresh: freshSub) {
                let replacementItems = freshSub.items
                freshSub.removeAllItems()
                existingSub.removeAllItems()
                for item in replacementItems {
                    existingSub.addItem(item)
                }
            }
        }
    }

    private static func submenuMatches(existing: NSMenu, fresh: NSMenu) -> Bool {
        guard existing.items.count >= fresh.items.count else { return false }
        for idx in 0..<fresh.items.count {
            let lhs = existing.items[idx]
            let rhs = fresh.items[idx]
            if lhs.isSeparatorItem != rhs.isSeparatorItem { return false }
            if lhs.title != rhs.title { return false }
            if lhs.isEnabled != rhs.isEnabled { return false }
            if lhs.keyEquivalent != rhs.keyEquivalent { return false }
            if lhs.keyEquivalentModifierMask != rhs.keyEquivalentModifierMask { return false }
        }
        return true
    }

    private static func applyShortcuts(nodes: [FariMenus.Node], to menu: NSMenu) {
        let count = min(nodes.count, menu.items.count)
        for idx in 0..<count {
            let node = nodes[idx]
            let item = menu.items[idx]
            switch node.kind {
            case .group:
                if let sub = item.submenu {
                    applyShortcuts(nodes: node.children, to: sub)
                }
            case .button:
                if let shortcut = shortcut(forClasses: node.classes) {
                    item.keyEquivalent = shortcut.keyEquivalent
                    item.keyEquivalentModifierMask = shortcut.modifierMask
                }
            case .text, .image, .progress:
                break
            }
        }
    }
}

@MainActor
public final class VitrumStateController {
    public private(set) var launchPhase: FariAppState.LaunchPhase = .booting
    public private(set) var navigationPhase: FariAppState.NavigationPhase = .blank
    public private(set) var urlBarPhase: FariAppState.URLBarPhase = .hidden
    public private(set) var zoomPercent: UInt64 = 100
    public private(set) var webViewIsLoading: Bool = false
    public private(set) var canGoBack: Bool = false
    public private(set) var canGoForward: Bool = false
    public private(set) var pendingURL: String? = nil

    public let menuMachine = FariMenus.MachineStore()

    public init() {}

    public var hasPendingLoad: Bool {
        (try? FariAppState.navigationHasPendingLoad(phase: navigationPhase)) ?? false
    }

    public var hasLoadedURL: Bool {
        (try? FariAppState.navigationHasLoadedUrl(phase: navigationPhase)) ?? false
    }

    public var isFailedBlank: Bool {
        (try? FariAppState.navigationIsFailedBlank(phase: navigationPhase)) ?? false
    }

    public var isURLBarVisible: Bool {
        (try? FariAppState.urlBarIsVisible(phase: urlBarPhase)) ?? false
    }

    public var isLoading: Bool {
        hasPendingLoad || webViewIsLoading
    }

    public var pageZoom: CGFloat {
        CGFloat(zoomPercent) / 100.0
    }

    public func canDismissURLBar(webViewHasURL: Bool) -> Bool {
        (try? FariAppState.canDismissUrlBar(
            hasLoadedUrl: webViewHasURL || hasLoadedURL,
            hasPendingLoad: hasPendingLoad
        )) ?? false
    }

    public func markReady() {
        launchPhase = .ready
    }

    public func receiveOpenURL(_ urlString: String) -> FariAppState.OpenURLDisposition {
        let disposition = (try? FariAppState.openUrlDisposition(phase: launchPhase)) ?? .queuePending
        if disposition == .queuePending {
            pendingURL = urlString
        }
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
        let nextBar = (try? FariAppState.nextUrlBarPhase(
            bar: urlBarPhase,
            nav: navigationPhase,
            event: event
        )) ?? urlBarPhase
        let nextNav = (try? FariAppState.nextNavigationPhase(
            phase: navigationPhase,
            event: event
        )) ?? navigationPhase
        urlBarPhase = nextBar
        navigationPhase = nextNav
    }

    @discardableResult
    public func applyZoom(_ action: FariAppState.ZoomAction) -> UInt64 {
        zoomPercent = (try? FariAppState.nextZoomPercent(current: zoomPercent, action: action)) ?? 100
        return zoomPercent
    }

    public func updateWebKitFlags(
        isLoading: Bool? = nil,
        canGoBack: Bool? = nil,
        canGoForward: Bool? = nil
    ) {
        if let isLoading { self.webViewIsLoading = isLoading }
        if let canGoBack { self.canGoBack = canGoBack }
        if let canGoForward { self.canGoForward = canGoForward }
    }

    public func buildMenuModel() -> FariMenus.MenuModel {
        let atDefaultZoom = (try? FariAppState.isDefaultZoom(current: zoomPercent)) ?? true
        let canZoomIn = (try? FariAppState.canZoomIn(current: zoomPercent)) ?? true
        let canZoomOut = (try? FariAppState.canZoomOut(current: zoomPercent)) ?? true
        return FariMenus.MenuModel(
            notLoading: !isLoading,
            atDefaultZoom: atDefaultZoom,
            atMaxZoom: !canZoomIn,
            atMinZoom: !canZoomOut,
            cannotGoBack: !canGoBack,
            cannotGoForward: !canGoForward
        )
    }

    @discardableResult
    public func dispatchMenuIntent(_ intent: FariMenus.MenuIntent) -> FariMenus.MenuSurfaceState {
        _ = menuMachine.send(intent)
        return menuMachine.state
    }
}
