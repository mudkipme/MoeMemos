//
//  MoeMemosApp.swift
//  MoeMemos
//
//  Created by Mudkip on 2022/9/3.
//

import MemoSystem
import MemoData
import SwiftUI
import Account
import Models
import FactoryKit
import AppIntents
import Env
import SwiftData
import UIKit
import CoreSpotlight

private enum AppShortcutAction {
    static let newMemoSuffix = ".new-memo"

    static var newMemoType: String {
        "\(Bundle.main.bundleIdentifier ?? "me.mudkip.MoeMemos")\(newMemoSuffix)"
    }

    @MainActor
    static func configureShortcutItems() {
        UIApplication.shared.shortcutItems = [
            UIApplicationShortcutItem(
                type: newMemoType,
                localizedTitle: NSLocalizedString("input.compose", comment: "Compose"),
                localizedSubtitle: nil,
                icon: UIApplicationShortcutIcon(type: .compose),
                userInfo: nil
            )
        ]
    }

    @MainActor
    static func handle(_ shortcutItem: UIApplicationShortcutItem) -> Bool {
        guard shortcutItem.type.hasSuffix(newMemoSuffix) else {
            return false
        }

        Container.shared.appPath().presentedSheet = .newMemo
        return true
    }
}

final class AppDelegate: NSObject, UIApplicationDelegate {
    func application(
        _ application: UIApplication,
        didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil
    ) -> Bool {
        AppShortcutAction.configureShortcutItems()
        return true
    }

    func application(
        _ application: UIApplication,
        configurationForConnecting connectingSceneSession: UISceneSession,
        options: UIScene.ConnectionOptions
    ) -> UISceneConfiguration {
        let configuration = UISceneConfiguration(
            name: "Default Configuration",
            sessionRole: connectingSceneSession.role
        )
        configuration.delegateClass = SceneDelegate.self
        return configuration
    }
}

@MainActor
final class SceneDelegate: NSObject, UIWindowSceneDelegate {
    private weak var windowScene: UIWindowScene?
    private var lockWindow: UIWindow?
    private var coverStateObserverID: UUID?

    private var appLockManager: AppLockManager {
        Container.shared.appLockManager()
    }

    func scene(
        _ scene: UIScene,
        willConnectTo session: UISceneSession,
        options connectionOptions: UIScene.ConnectionOptions
    ) {
        if let windowScene = scene as? UIWindowScene {
            self.windowScene = windowScene
            coverStateObserverID = appLockManager.addCoverStateObserver { [weak self] in
                self?.syncLockWindow()
            }
            syncLockWindow()
        }

        guard let shortcutItem = connectionOptions.shortcutItem else {
            return
        }
        _ = AppShortcutAction.handle(shortcutItem)
    }

    func sceneDidDisconnect(_ scene: UIScene) {
        if let id = coverStateObserverID {
            appLockManager.removeCoverStateObserver(id)
            coverStateObserverID = nil
        }
        lockWindow?.isHidden = true
        lockWindow = nil
        windowScene = nil
    }

    func sceneDidBecomeActive(_ scene: UIScene) {
        appLockManager.handleSceneDidBecomeActive(
            unlockReason: NSLocalizedString("settings.app-lock.reason.unlock", comment: "")
        )
        syncLockWindow()
    }

    func sceneWillResignActive(_ scene: UIScene) {
        let hasOtherActiveScene = UIApplication.shared.connectedScenes.contains {
            $0 !== scene && $0.activationState == .foregroundActive
        }
        if !hasOtherActiveScene {
            appLockManager.handleSceneWillResignActive()
        }
        syncLockWindow()
    }

    func sceneDidEnterBackground(_ scene: UIScene) {
        let hasForegroundScene = UIApplication.shared.connectedScenes.contains {
            $0 !== scene && ($0.activationState == .foregroundActive || $0.activationState == .foregroundInactive)
        }
        if !hasForegroundScene {
            appLockManager.handleSceneDidEnterBackground()
        }
        syncLockWindow()
    }

    func windowScene(
        _ windowScene: UIWindowScene,
        performActionFor shortcutItem: UIApplicationShortcutItem,
        completionHandler: @escaping (Bool) -> Void
    ) {
        completionHandler(AppShortcutAction.handle(shortcutItem))
    }

    private func syncLockWindow() {
        guard let windowScene else { return }

        if appLockManager.shouldCoverContent {
            let window = ensureLockWindow(in: windowScene)
            for existingWindow in windowScene.windows where existingWindow !== window {
                existingWindow.accessibilityElementsHidden = true
                if appLockManager.isLocked {
                    existingWindow.endEditing(true)
                }
            }
            if appLockManager.isLocked {
                if window.isHidden || (!window.isKeyWindow && !appLockManager.isAuthenticating) {
                    window.makeKeyAndVisible()
                }
            } else if window.isHidden {
                window.isHidden = false
            }
        } else {
            for existingWindow in windowScene.windows where existingWindow !== lockWindow {
                existingWindow.accessibilityElementsHidden = false
            }
            if let lockWindow, !lockWindow.isHidden {
                lockWindow.isHidden = true
                windowScene.windows
                    .first { $0 !== lockWindow && !$0.isHidden }?
                    .makeKey()
            }
        }
    }

    private func ensureLockWindow(in windowScene: UIWindowScene) -> UIWindow {
        if let lockWindow {
            return lockWindow
        }
        let window = UIWindow(windowScene: windowScene)
        window.windowLevel = .alert + 1
        window.backgroundColor = .clear
        window.accessibilityViewIsModal = true
        let hostingController = UIHostingController(
            rootView: AppLockOverlayView()
                .tint(.green)
                .environment(appLockManager)
        )
        hostingController.view.backgroundColor = .clear
        window.rootViewController = hostingController
        lockWindow = window
        return window
    }
}

@main
@MainActor
struct MoeMemosApp: App {
    @UIApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @Injected(\.appInfo) private var appInfo
    @Injected(\.accountManager) private var accountManager
    @Injected(\.appPath) private var appPath
    private let appLockManager = Container.shared.appLockManager()
    @Environment(\.scenePhase) private var scenePhase

    init() {
        MemoSpotlightIndex.shared.startObserving()

        let accountManager = self.accountManager
        let accountViewModel = Container.shared.accountViewModel()
        let appPath = self.appPath
        let navigator = MemoNavigator { [appInfo] identifier in
            try Self.navigateToMemo(identifier: identifier, accountManager: accountManager, appPath: appPath,
                                    context: appInfo.modelContext)
        }

        AppDependencyManager.shared.add(dependency: accountManager)
        AppDependencyManager.shared.add(dependency: accountViewModel)
        AppDependencyManager.shared.add(dependency: appPath)
        AppDependencyManager.shared.add(dependency: navigator)

        AppShortcuts.updateAppShortcutParameters()
    }

    var body: some Scene {
        WindowGroup {
            ContentView()
                .tint(.green)
                .withEnvironments()
                .task(id: scenePhase) {
                    guard scenePhase == .active else { return }
                    await MemoSpotlightIndex.shared.synchronize(container: appInfo.modelContext.container)
                }
                .onContinueUserActivity(CSSearchableItemActionType) { activity in
                    guard let identifier = activity.userInfo?[CSSearchableItemActivityIdentifier] as? String else { return }
                    openMemo(identifier: identifier)
                }
                .onOpenURL { url in
                    if let tagName = MemoTagMarkdownPreprocessor.tagName(from: url) {
                        appPath.navigationRequest = NavigationRequest(push: .tag(Tag(name: tagName)))
                        return
                    }

                    if url.host() == "new-memo" {
                        appPath.presentedSheet = .newMemo
                        return
                    }

                    if url.host() == "memos" {
                        appPath.navigationRequest = NavigationRequest(root: .memos)
                        return
                    }

                    if url.host() == "memo" {
                        let components = URLComponents(url: url, resolvingAgainstBaseURL: false)
                        if let identifier = components?.queryItems?.first(where: { $0.name == "entity_id" })?.value {
                            openMemo(identifier: identifier)
                            return
                        }
                        let encodedIdentifier = components?.queryItems?.first(where: { $0.name == "persistent_id" })?.value
                        guard
                            let encodedIdentifier,
                            !encodedIdentifier.isEmpty,
                            let entity = try? MemoEntityStore(context: appInfo.modelContext).entity(forLegacyIdentifier: encodedIdentifier)
                        else {
                            return
                        }
                        openMemo(identifier: entity.id)
                    }
                }
        }
        .commands {
            CommandGroup(replacing: .newItem) {
                Button("input.compose") {
                    guard !appLockManager.shouldCoverContent, accountManager.currentAccount != nil, !appPath.isModalPresented else { return }
                    appPath.presentedSheet = .newMemo
                }
                .keyboardShortcut("n", modifiers: .command)
                .disabled(appLockManager.shouldCoverContent || accountManager.currentAccount == nil || appPath.isModalPresented)
            }
            CommandGroup(after: .textEditing) {
                Button("search") {
                    guard !appLockManager.shouldCoverContent else { return }
                    appPath.triggerSearch()
                }
                .keyboardShortcut("f", modifiers: .command)
                .disabled(appLockManager.shouldCoverContent || !appPath.canSearch)
            }
        }
    }

    private func openMemo(identifier: String) {
        try? Self.navigateToMemo(identifier: identifier, accountManager: accountManager,
                                appPath: appPath, context: appInfo.modelContext)
    }

    private static func navigateToMemo(identifier: String, accountManager: AccountManager,
                                       appPath: AppPath, context: ModelContext) throws {
        guard let memo = try MemoEntityStore(context: context).memo(for: identifier) else { throw MemoIntentError.notFound }
        if accountManager.currentAccount?.key != memo.accountKey {
            try accountManager.selectAccount(key: memo.accountKey)
        }
        appPath.presentedSheet = nil
        appPath.navigationRequest = NavigationRequest(root: .memos, path: [.memo(memo.id)])
    }
}
