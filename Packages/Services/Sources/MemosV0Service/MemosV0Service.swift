//
//  MemosService.swift
//
//
//  Created by Mudkip on 2023/11/12.
//

import Foundation
import OpenAPIRuntime
import OpenAPIURLSession
import HTTPTypes
import Models
import ServiceUtils

@MainActor
public final class MemosV0Service: RemoteService {
    private let hostURL: URL
    private let urlSession: URLSession
    private let client: Client
    private let accessToken: String?

    public nonisolated init(hostURL: URL, accessToken: String?) {
        self.hostURL = hostURL
        self.accessToken = accessToken
        urlSession = URLSession(configuration: URLSessionConfiguration.default)
        client = Client(
            serverURL: hostURL,
            transport: URLSessionTransport(configuration: .init(session: urlSession)),
            middlewares: [
                HTTPStatusErrorMiddleware(),
                AccessTokenAuthenticationMiddleware(accessToken: accessToken)
            ]
        )
    }
    
    public func memoVisibilities() -> [MemoVisibility] {
        return [.private, .local, .public]
    }
    
    public func listMemos() async throws -> [Memo] {
        let resp = try await normalizeClientError {
            try await client.listMemos(query: .init(rowStatus: .NORMAL))
        }
        let memos = try resp.ok.body.json
        return memos.map { $0.toMemo(host: hostURL) }
    }
    
    public func listArchivedMemos() async throws -> [Memo] {
        let resp = try await normalizeClientError {
            try await client.listMemos(query: .init(rowStatus: .ARCHIVED))
        }
        let memos = try resp.ok.body.json
        return memos.map { $0.toMemo(host: hostURL) }
    }
    
    public func listWorkspaceMemos(pageSize: Int, pageToken: String?, query: String? = nil) async throws -> (list: [Memo], nextPageToken: String?) {
        var offset = 0
        if let pageToken = pageToken, let pageTokenNumber = Int(pageToken) {
            offset = pageTokenNumber
        }
        let normalizedQuery = query?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if normalizedQuery.isEmpty {
            let resp = try await normalizeClientError {
                try await client.listPublicMemos(query: .init(limit: pageSize, offset: offset))
            }
            let memos = try resp.ok.body.json
            let nextPageToken = memos.count >= pageSize ? String(offset + pageSize) : nil
            return (memos.map { $0.toMemo(host: hostURL) }, nextPageToken)
        }

        let batchSize = max(pageSize, 100)
        var matches: [Memo] = []
        while matches.count < pageSize {
            try Task.checkCancellation()
            let resp = try await normalizeClientError {
                try await client.listPublicMemos(query: .init(limit: batchSize, offset: offset))
            }
            let rawMemos = try resp.ok.body.json
            for (index, rawMemo) in rawMemos.enumerated() {
                let memo = rawMemo.toMemo(host: hostURL)
                if memo.content.localizedCaseInsensitiveContains(normalizedQuery) {
                    matches.append(memo)
                    if matches.count == pageSize {
                        return (matches, String(offset + index + 1))
                    }
                }
            }
            if rawMemos.count < batchSize {
                return (matches, nil)
            }
            offset += rawMemos.count
        }
        return (matches, String(offset))
    }
    
    public func createMemo(
        content: String,
        visibility: MemoVisibility?,
        resources: [Resource],
        tags: [String]?,
        createdAt: Date?,
        updatedAt: Date?,
        location: MemoLocation? = nil
    ) async throws -> Memo {
        if location != nil { throw MoeMemosError.locationUnsupported }
        _ = updatedAt
        var memosVisibility: MemosV0Visibility? = nil
        if let visibility = visibility {
            memosVisibility = .init(memoVisibility: visibility)
        }
        let resp = try await normalizeClientError {
            try await client.createMemo(body: .json(.init(
                content: content,
                createdTs: createdAt.map { Int(floor($0.timeIntervalSince1970)) },
                resourceIdList: resources.compactMap { if let remoteId = $0.remoteId { return Int(remoteId) } else { return nil } },
                visibility: memosVisibility
            )))
        }
        let memo = try resp.ok.body.json
        
        if let tags = tags {
            for tag in tags {
                _ = try? await client.createTag(body: .json(.init(name: tag)))
            }
        }
        return memo.toMemo(host: hostURL)
    }
    
    public func updateMemo(
        remoteId: String,
        content: String?,
        resources: [Resource]?,
        visibility: MemoVisibility?,
        tags: [String]?,
        pinned: Bool?,
        createdAt: Date? = nil,
        updatedAt: Date?,
        location: MemoLocationUpdate? = nil
    ) async throws -> Memo {
        if location != nil { throw MoeMemosError.locationUnsupported }
        guard let id = Int(remoteId) else { throw MoeMemosError.invalidParams }
        var memo: MemosV0Memo?
        if let pinned = pinned {
            let resp = try await normalizeClientError {
                try await client.organizeMemo(path: .init(memoId: id), body: .json(.init(pinned: pinned)))
            }
            memo = try resp.ok.body.json
            // the response might be incorrect
            memo?.pinned = pinned
        }
        
        if content != nil || resources != nil || visibility != nil || createdAt != nil {
            var memosVisibility: MemosV0Visibility? = nil
            if let visibility = visibility {
                memosVisibility = .init(memoVisibility: visibility)
            }
            let resp = try await normalizeClientError {
                try await client.updateMemo(path: .init(memoId: id), body: .json(.init(
                    content: content,
                    createdTs: createdAt.map { Int(floor($0.timeIntervalSince1970)) },
                    resourceIdList: resources?.compactMap { if let remoteId = $0.remoteId { return Int(remoteId) } else { return nil } },
                    updatedTs: updatedAt.map { Int(floor($0.timeIntervalSince1970)) },
                    visibility: memosVisibility
                )))
            }
            memo = try resp.ok.body.json
        }
        
        if let tags = tags {
            for tag in tags {
                _ = try? await client.createTag(body: .json(.init(name: tag)))
            }
        }
        
        guard let memo = memo else { throw MoeMemosError.invalidParams }
        return memo.toMemo(host: hostURL)
    }
    
    public func deleteMemo(remoteId: String) async throws {
        guard let id = Int(remoteId) else { throw MoeMemosError.invalidParams }
        let resp = try await normalizeClientError {
            try await client.deleteMemo(path: .init(memoId: id))
        }
        _ = try resp.ok
    }
    
    public func archiveMemo(remoteId: String) async throws {
        guard let id = Int(remoteId) else { throw MoeMemosError.invalidParams }
        let resp = try await normalizeClientError {
            try await client.updateMemo(path: .init(memoId: id), body: .json(.init(
                rowStatus: .ARCHIVED
            )))
        }
        _ = try resp.ok
    }
    
    public func restoreMemo(remoteId: String) async throws {
        guard let id = Int(remoteId) else { throw MoeMemosError.invalidParams }
        let resp = try await normalizeClientError {
            try await client.updateMemo(path: .init(memoId: id), body: .json(.init(
                rowStatus: .NORMAL
            )))
        }
        _ = try resp.ok
    }
    
    public func listTags() async throws -> [Tag] {
        let resp = try await normalizeClientError {
            try await client.listTags()
        }
        let tags = try resp.ok.body.json
        return tags.map { Tag(name: $0) }
    }
    
    public func listResources() async throws -> [Resource] {
        let resp = try await normalizeClientError {
            try await client.listResources()
        }
        let resources = try resp.ok.body.json
        return resources.map { $0.toResource(host: hostURL) }
    }
    
    public func createResource(filename: String, data: Data, type: String, memoRemoteId: String?) async throws -> Resource {
        let multipartBody: MultipartBody<Operations.uploadResource.Input.Body.multipartFormPayload> = [
            .undocumented(.init(name: "file", filename: filename, headerFields: [.contentType: type], body: .init(data)))
        ]
        let resp = try await normalizeClientError {
            try await client.uploadResource(body: .multipartForm(multipartBody))
        }
        let resource = try resp.ok.body.json
        return resource.toResource(host: hostURL)
    }
    
    public func deleteResource(remoteId: String) async throws {
        guard let id = Int(remoteId) else { throw MoeMemosError.invalidParams }
        let resp = try await normalizeClientError {
            try await client.deleteResource(path: .init(resourceId: id))
        }
        _ = try resp.ok
    }
    
    public func getCurrentUser() async throws -> Models.UserSnapshot {
        let resp = try await normalizeClientError {
            try await client.getCurrentUser()
        }
        switch resp {
        case .ok(let ok):
            let memosUser = try ok.body.json
            return await toUserSnapshot(memosUser)
        case .unauthorized(_):
            throw MoeMemosError.accessTokenExpired
        case .internalServerError(_):
            throw MoeMemosError.invalidStatusCode(500, nil)
        case .undocumented(statusCode: let statusCode, _):
            if statusCode == 401 || statusCode == 403 {
                throw MoeMemosError.accessTokenExpired
            }
            throw MoeMemosError.invalidStatusCode(statusCode, nil)
        }
    }
    
    public func getStatus() async throws -> MemosV0Status {
        let resp = try await normalizeClientError {
            try await client.getStatus()
        }
        return try resp.ok.body.json
    }
    
    public func download(url: URL, mimeType: String? = nil) async throws -> URL {
        return try await ServiceUtils.download(urlSession: urlSession, url: url, mimeType: mimeType, middleware: rawAccessTokenMiddlware(hostURL: hostURL, accessToken: accessToken))
    }
    
    func downloadData(url: URL) async throws -> Data {
        return try await ServiceUtils.downloadData(urlSession: urlSession, url: url, middleware: rawAccessTokenMiddlware(hostURL: hostURL, accessToken: accessToken))
    }
    
    func toUserSnapshot(_ memosUser: MemosV0User) async -> UserSnapshot {
        let key = "memos:\(hostURL.absoluteString):\(memosUser.id)"
        let createdAt: Date
        if let createdTs = memosUser.createdTs {
            createdAt = Date(timeIntervalSince1970: TimeInterval(createdTs))
        } else {
            createdAt = .now
        }
        var snapshot = UserSnapshot(
            accountKey: key,
            nickname: memosUser.nickname ?? memosUser.username ?? "",
            avatarData: nil,
            defaultVisibility: .private,
            creationDate: createdAt,
            email: memosUser.email,
            remoteId: String(memosUser.id)
        )
        if let avatarUrl = memosUser.avatarUrl, let url = URL(string: avatarUrl) {
            var url = url
            if url.host() == nil {
                url = hostURL.appending(path: avatarUrl)
            }
            snapshot.avatarData = try? await downloadData(url: url)
        }
        snapshot.isAdmin = memosUser.role == .HOST || memosUser.role == .ADMIN
        return snapshot
    }
}
