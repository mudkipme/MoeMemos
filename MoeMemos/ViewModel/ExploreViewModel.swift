//
//  ExploreViewModel.swift
//  MoeMemos
//
//  Created by Mudkip on 2023/3/26.
//

import MemoData
import Foundation
import Models
import FactoryKit

@MainActor
@Observable class ExploreViewModel {
    private static let pageSize = 20

    @ObservationIgnored
    @Injected(\.accountManager) private var accountManager
    @ObservationIgnored
    var service: RemoteService { get throws { try accountManager.mustCurrentRemoteService } }

    private(set) var memoList: [Memo] = []
    private(set) var loading = false
    private(set) var hasMore = false
    private(set) var inited = false
    private(set) var loadError: String?
    private(set) var currentQuery: String?
    @ObservationIgnored private var nextPageToken: String? = nil
    @ObservationIgnored private var loadGeneration = 0

    static func normalizeQuery(_ query: String?) -> String? {
        guard let trimmed = query?.trimmingCharacters(in: .whitespacesAndNewlines), !trimmed.isEmpty else {
            return nil
        }
        return trimmed
    }

    @MainActor
    func loadMemos(query: String? = nil) async {
        let normalizedQuery = Self.normalizeQuery(query)
        let queryChanged = normalizedQuery != currentQuery
        currentQuery = normalizedQuery
        loadGeneration += 1
        let generation = loadGeneration

        if queryChanged {
            memoList = []
            hasMore = false
            nextPageToken = nil
        }

        loading = true
        loadError = nil
        do {
            let (response, nextPageToken) = try await service.listWorkspaceMemos(
                pageSize: Self.pageSize,
                pageToken: nil,
                query: normalizedQuery
            )
            guard generation == loadGeneration else { return }
            memoList = response
            inited = true
            hasMore = nextPageToken != nil && !response.isEmpty
            self.nextPageToken = nextPageToken
            loading = false
        } catch {
            guard generation == loadGeneration else { return }
            loading = false
            if Self.isCancellation(error) {
                return
            }
            loadError = error.localizedDescription
            inited = true
        }
    }

    @MainActor
    func loadMoreMemos() async throws {
        guard !loading && hasMore else { return }
        let generation = loadGeneration
        let query = currentQuery
        let pageToken = nextPageToken
        loading = true
        do {
            let (response, nextPageToken) = try await service.listWorkspaceMemos(
                pageSize: Self.pageSize,
                pageToken: pageToken,
                query: query
            )
            guard generation == loadGeneration else { return }
            memoList += response
            hasMore = nextPageToken != nil && !response.isEmpty
            self.nextPageToken = nextPageToken
            loading = false
        } catch {
            guard generation == loadGeneration else { return }
            loading = false
            if Self.isCancellation(error) {
                return
            }
            throw error
        }
    }

    @MainActor
    func editMemo(remoteId: String, content: String, visibility: MemoVisibility) async throws {
        var updated = try await service.updateMemo(remoteId: remoteId, content: content, resources: nil, visibility: visibility, tags: nil, pinned: nil, updatedAt: nil)
        if let index = memoList.firstIndex(where: { $0.remoteId == remoteId }) {
            updated.user = memoList[index].user
            memoList[index] = updated
        }
    }

    private static func isCancellation(_ error: Error) -> Bool {
        if Task.isCancelled || error is CancellationError {
            return true
        }
        if let urlError = error as? URLError, urlError.code == .cancelled {
            return true
        }
        return false
    }
}
