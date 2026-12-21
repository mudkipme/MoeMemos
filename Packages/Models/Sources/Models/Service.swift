//
//  File.swift
//  
//
//  Created by Mudkip on 2023/11/19.
//

import Foundation
import SwiftData

@MainActor
public protocol RemoteService: Sendable {
    var supportsMemoLocations: Bool { get }
    func memoVisibilities() -> [MemoVisibility]
    func listMemos() async throws -> [Memo]
    func listArchivedMemos() async throws -> [Memo]
    func listWorkspaceMemos(pageSize: Int, pageToken: String?, query: String?) async throws -> (list: [Memo], nextPageToken: String?)
    func createMemo(
        content: String,
        visibility: MemoVisibility?,
        resources: [Resource],
        tags: [String]?,
        createdAt: Date?,
        updatedAt: Date?,
        location: MemoLocation?
    ) async throws -> Memo
    func updateMemo(
        remoteId: String,
        content: String?,
        resources: [Resource]?,
        visibility: MemoVisibility?,
        tags: [String]?,
        pinned: Bool?,
        createdAt: Date?,
        updatedAt: Date?,
        location: MemoLocationUpdate?
    ) async throws -> Memo
    func deleteMemo(remoteId: String) async throws
    func archiveMemo(remoteId: String) async throws
    func restoreMemo(remoteId: String) async throws
    func listTags() async throws -> [Tag]
    func listResources() async throws -> [Resource]
    func createResource(filename: String, data: Data, type: String, memoRemoteId: String?) async throws -> Resource
    func deleteResource(remoteId: String) async throws
    func getCurrentUser() async throws -> UserSnapshot
    func download(url: URL, mimeType: String?) async throws -> URL
}

/// Remote services that support memo comments (Memos v1 API).
@MainActor
public protocol MemoCommentService: RemoteService {
    func listMemoComments(memoRemoteId: String) async throws -> [Memo]
    func createMemoComment(memoRemoteId: String, content: String) async throws -> Memo
}

/// Local-first service used by the app UI for both Local and Remote accounts.
/// Identifiers are SwiftData `PersistentIdentifier`s, not server ids.
@MainActor
public protocol Service: Sendable {
    var supportsMemoLocations: Bool { get }
    func memoVisibilities() -> [MemoVisibility]
    func listMemos() async throws -> [StoredMemo]
    func listArchivedMemos() async throws -> [StoredMemo]
    func memo(id: PersistentIdentifier) -> StoredMemo?

    func createMemo(content: String, visibility: MemoVisibility?, resources: [PersistentIdentifier], tags: [String]?, createdAt: Date?, location: MemoLocation?) async throws -> StoredMemo
    func updateMemo(id: PersistentIdentifier, content: String?, resources: [PersistentIdentifier]?, visibility: MemoVisibility?, tags: [String]?, pinned: Bool?, createdAt: Date?, location: MemoLocationUpdate?) async throws -> StoredMemo
    func deleteMemo(id: PersistentIdentifier) async throws
    func archiveMemo(id: PersistentIdentifier) async throws
    func restoreMemo(id: PersistentIdentifier) async throws

    func listTags() async throws -> [Tag]
    func listResources() async throws -> [StoredResource]
    func resource(id: PersistentIdentifier) -> StoredResource?
    func createResource(filename: String, data: Data, type: String, memoId: PersistentIdentifier?) async throws -> StoredResource
    func deleteResource(id: PersistentIdentifier) async throws

    func getCurrentUser() async throws -> User
    func ensureLocalResourceFile(id: PersistentIdentifier) async throws -> URL
}

@MainActor
public protocol SyncableService: Sendable {
    func sync() async throws
    func pendingChangesCount() -> Int
    var lastSyncError: Error? { get }
    func setStateChangeHandler(_ handler: (@MainActor () -> Void)?)
}

@MainActor
public protocol PendingOperationsService: Sendable {
    func waitForPendingOperations() async
    func waitForPendingOperations(timeout: Duration) async
}

public extension SyncableService {
    func pendingChangesCount() -> Int { 0 }
    var lastSyncError: Error? { nil }
    func setStateChangeHandler(_ handler: (@MainActor () -> Void)?) {}
}

@MainActor
private final class PendingWaitState {
    private var continuation: CheckedContinuation<Void, Never>?
    private var timerTask: Task<Void, Never>?
    private var completed = false

    func start(
        continuation: CheckedContinuation<Void, Never>,
        timeout: Duration,
        operation: @escaping @MainActor () async -> Void
    ) {
        if completed {
            continuation.resume()
            return
        }
        self.continuation = continuation
        timerTask = Task { @MainActor [weak self] in
            do {
                try await Task.sleep(for: timeout)
            } catch {
                return
            }
            self?.finish()
        }
        Task { @MainActor [weak self] in
            await operation()
            self?.finish()
        }
    }

    func finish() {
        guard !completed else { return }
        completed = true
        timerTask?.cancel()
        timerTask = nil
        let continuation = self.continuation
        self.continuation = nil
        continuation?.resume()
    }
}

public extension PendingOperationsService {
    func waitForPendingOperations(timeout: Duration) async {
        guard !Task.isCancelled else { return }
        let state = PendingWaitState()
        await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                state.start(continuation: continuation, timeout: timeout) {
                    await self.waitForPendingOperations()
                }
            }
        } onCancel: {
            Task { @MainActor in
                state.finish()
            }
        }
    }
}

public extension RemoteService {
    var supportsMemoLocations: Bool { false }

    func listWorkspaceMemos(pageSize: Int, pageToken: String?) async throws -> (list: [Memo], nextPageToken: String?) {
        try await listWorkspaceMemos(pageSize: pageSize, pageToken: pageToken, query: nil)
    }

    func createMemo(content: String, visibility: MemoVisibility?, resources: [Resource], tags: [String]?, createdAt: Date?, updatedAt: Date?) async throws -> Memo {
        try await createMemo(content: content, visibility: visibility, resources: resources, tags: tags, createdAt: createdAt, updatedAt: updatedAt, location: nil)
    }

    func updateMemo(remoteId: String, content: String?, resources: [Resource]?, visibility: MemoVisibility?, tags: [String]?, pinned: Bool?, updatedAt: Date?, location: MemoLocationUpdate? = nil) async throws -> Memo {
        try await updateMemo(remoteId: remoteId, content: content, resources: resources, visibility: visibility, tags: tags, pinned: pinned, createdAt: nil, updatedAt: updatedAt, location: location)
    }
}

public extension Service {
    var supportsMemoLocations: Bool { true }

    func createMemo(content: String, visibility: MemoVisibility?, resources: [PersistentIdentifier], tags: [String]?, location: MemoLocation? = nil) async throws -> StoredMemo {
        try await createMemo(content: content, visibility: visibility, resources: resources, tags: tags, createdAt: nil, location: location)
    }

    func updateMemo(id: PersistentIdentifier, content: String?, resources: [PersistentIdentifier]?, visibility: MemoVisibility?, tags: [String]?, pinned: Bool?, location: MemoLocationUpdate? = nil) async throws -> StoredMemo {
        try await updateMemo(id: id, content: content, resources: resources, visibility: visibility, tags: tags, pinned: pinned, createdAt: nil, location: location)
    }
}
