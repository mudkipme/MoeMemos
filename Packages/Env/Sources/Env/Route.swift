//
//  Route.swift
//  MoeMemos
//
//  Created by Mudkip on 2022/10/30.
//

import Foundation
import Models
import Observation
import FactoryKit
import SwiftData

public enum Route: Hashable {
    case memos
    case resources
    case archived
    case tag(Tag)
    case settings
    case explore
    case memosAccount(String)
    case memo(PersistentIdentifier)
}

public enum SheetDestination: Identifiable, Hashable {
    case newMemo
    case editMemo(PersistentIdentifier)
    case addAccount
    
    public var id: String {
        switch self {
        case .newMemo:
            return "newMemo"
        case .editMemo:
            return "editMemo"
        case .addAccount:
            return "addAccount"
        }
    }
}

@Observable public final class AppPath: Sendable {
    private struct SearchHandler {
        let id: UUID
        let action: @MainActor () -> Void
    }

    @MainActor
    public var presentedSheet: SheetDestination?
    @MainActor
    public var navigationRequest: NavigationRequest?
    @MainActor
    private var searchHandlers: [SearchHandler] = []
    @MainActor
    private var modalBlockers: Set<UUID> = []

    public init() {}

    @MainActor
    public var isModalPresented: Bool {
        presentedSheet != nil || !modalBlockers.isEmpty
    }

    @MainActor
    public var canSearch: Bool {
        !searchHandlers.isEmpty && !isModalPresented
    }

    @MainActor
    public func registerSearch(id: UUID, action: @escaping @MainActor () -> Void) {
        searchHandlers.removeAll { $0.id == id }
        searchHandlers.append(SearchHandler(id: id, action: action))
    }

    @MainActor
    public func unregisterSearch(id: UUID) {
        searchHandlers.removeAll { $0.id == id }
    }

    @MainActor
    public func triggerSearch() {
        guard !isModalPresented else { return }
        searchHandlers.last?.action()
    }

    @MainActor
    public func beginModal(id: UUID) {
        modalBlockers.insert(id)
    }

    @MainActor
    public func endModal(id: UUID) {
        modalBlockers.remove(id)
    }
}

public enum NavigationRequest: Hashable {
    case replace(root: Route, path: [Route])
    case push(Route)

    public init(root: Route, path: [Route] = []) {
        self = .replace(root: root, path: path)
    }

    public init(push route: Route) {
        self = .push(route)
    }
}

public extension Container {
    var appPath: Factory<AppPath> {
        self { AppPath() }.shared
    }
}
