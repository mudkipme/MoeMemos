//
//  MemosV1Service.swift
//
//
//  Created by Mudkip on 2024/6/9.
//

import Foundation
import OpenAPIRuntime
import OpenAPIURLSession
import HTTPTypes
import Models
import ServiceUtils

@MainActor
public final class MemosV1Service: RemoteService, MemoCommentService {
    private static let memoParentVersion = SemanticVersion(major: 26, minor: 11, patch: 2)

    private let hostURL: URL
    private let urlSession: URLSession
    private let client: Client
    private let accessToken: String?
    private let userId: String?
    private let grpcSetCookieMiddleware = GRPCSetCookieMiddleware()
    private var hasMemoParentAPI: Bool?
    
    public nonisolated init(hostURL: URL, accessToken: String?, userId: String?, transport: (any ClientTransport)? = nil) {
        self.hostURL = hostURL
        self.accessToken = accessToken
        self.userId = userId
        urlSession = URLSession(configuration: URLSessionConfiguration.default)
        client = Client(
            serverURL: hostURL,
            transport: transport ?? URLSessionTransport(configuration: .init(session: urlSession)),
            middlewares: [
                HTTPStatusErrorMiddleware(),
                AccessTokenAuthenticationMiddleware(accessToken: accessToken),
                MemosAPIRoutingMiddleware(),
                grpcSetCookieMiddleware
            ]
        )
    }
    
    public var supportsMemoLocations: Bool { true }

    public func memoVisibilities() -> [MemoVisibility] {
        return [.private, .local, .public]
    }
    
    public func listMemos() async throws -> [Memo] {
        try await listOwnMemos(state: .NORMAL)
    }

    public func listArchivedMemos() async throws -> [Memo] {
        try await listOwnMemos(state: .ARCHIVED)
    }

    private func listOwnMemos(state: Operations.MemoService_ListMemos.Input.Query.statePayload) async throws -> [Memo] {
        guard let userId = userId else { throw MoeMemosError.notLogin }
        let filter = try await topLevelMemoFilter("creator == \"users/\(userId)\"")
        var memos = [Memo]()
        var nextPageToken: String? = nil

        repeat {
            let data = try await listMemoPage(pageSize: 200, pageToken: nextPageToken, state: state, filter: filter)
            memos += data.memos?.map { $0.toMemo(host: hostURL) } ?? []
            nextPageToken = data.nextPageToken
        } while (nextPageToken?.isEmpty == false)
        
        return memos
    }
    
    public func listWorkspaceMemos(pageSize: Int, pageToken: String?, query: String? = nil) async throws -> (list: [Memo], nextPageToken: String?) {
        var conditions = ["visibility in [\"PUBLIC\", \"PROTECTED\"]"]
        if let normalizedQuery = query?.trimmingCharacters(in: .whitespacesAndNewlines), !normalizedQuery.isEmpty {
            conditions.append("content.contains(\(try celStringLiteral(normalizedQuery)))")
        }
        let filter = try await topLevelMemoFilter(conditions.joined(separator: " && "))
        let data = try await listMemoPage(pageSize: Int32(pageSize), pageToken: pageToken, filter: filter)
        let memos = data.memos ?? []
        let result = await memosWithUsers(memos)

        let nextPageToken = data.nextPageToken?.isEmpty == true ? nil : data.nextPageToken
        return (result, nextPageToken)
    }

    private func listMemoPage(
        pageSize: Int32,
        pageToken: String?,
        state: Operations.MemoService_ListMemos.Input.Query.statePayload? = nil,
        filter: String?
    ) async throws -> Components.Schemas.ListMemosResponse {
        let response = try await normalizeClientError {
            try await client.MemoService_ListMemos(query: .init(pageSize: pageSize, pageToken: pageToken, state: state, filter: filter))
        }
        return try response.ok.body.json
    }

    private func topLevelMemoFilter(_ filter: String? = nil) async throws -> String? {
        guard try await usesMemoParentAPI() else { return filter }
        return filter.map { "\($0) && parent == null" } ?? "parent == null"
    }

    private func celStringLiteral(_ value: String) throws -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = .withoutEscapingSlashes
        return String(decoding: try encoder.encode(value), as: UTF8.self)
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
        if let location, !location.isValid { throw MoeMemosError.invalidParams }
        _ = tags
        let memosResources: [MemosV1Resource] = resources.compactMap {
            var resource: MemosV1Resource? = nil
            if let remoteId = $0.remoteId {
                resource = MemosV1Resource(name: getName(remoteId: remoteId))
            }
            return resource
        }
        
        let memo = try await createMemo(.init(
            createTime: createdAt,
            updateTime: updatedAt,
            content: content,
            visibility: visibility.map(MemosV1Visibility.init(memoVisibility:)),
            attachments: memosResources,
            location: location.map { .init(value1: .init(placeholder: $0.placeholder, latitude: $0.latitude, longitude: $0.longitude)) }
        ))
        return memo.toMemo(host: hostURL)
    }

    private func createMemo(_ memo: MemosV1Memo) async throws -> MemosV1Memo {
        let response = try await normalizeClientError {
            try await client.MemoService_CreateMemo(body: .json(memo))
        }
        return try response.ok.body.json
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
        if let value = location?.location, !value.isValid { throw MoeMemosError.invalidParams }
        _ = tags
        let memosResources: [MemosV1Resource]? = resources?.compactMap {
            var resource: MemosV1Resource? = nil
            if let remoteId = $0.remoteId {
                resource = MemosV1Resource(name: getName(remoteId: remoteId))
            }
            return resource
        }

        var mask = ["update_time"]
        if content != nil { mask.append("content") }
        if visibility != nil { mask.append("visibility") }
        if pinned != nil { mask.append("pinned") }
        if resources != nil { mask.append("attachments") }
        if createdAt != nil { mask.append("create_time") }
        if location != nil { mask.append("location") }
        let resp = try await normalizeClientError {
            try await client.MemoService_UpdateMemo(path: .init(memo: getId(remoteId: remoteId)), query: .init(updateMask: mask.joined(separator: ",")), body: .json(.init(
                createTime: createdAt,
                updateTime: updatedAt ?? .now,
                content: content,
                visibility: visibility.map(MemosV1Visibility.init(memoVisibility:)),
                pinned: pinned,
                attachments: memosResources,
                location: location?.location.map { .init(value1: .init(placeholder: $0.placeholder, latitude: $0.latitude, longitude: $0.longitude)) }
            )))
        }
        let memo = try resp.ok.body.json
        let result = memo.toMemo(host: hostURL)
        return result
    }
    
    public func deleteMemo(remoteId: String) async throws {
        let resp = try await normalizeClientError {
            try await client.MemoService_DeleteMemo(path: .init(memo: getId(remoteId: remoteId)))
        }
        _ = try resp.ok
    }

    public func listMemoComments(memoRemoteId: String) async throws -> [Memo] {
        let memoId = getId(remoteId: memoRemoteId)
        let filter: String?
        if try await usesMemoParentAPI() {
            let parent = try celStringLiteral("memos/\(memoId)")
            filter = "parent == \(parent)"
        } else {
            filter = nil
        }
        var comments = [MemosV1Memo]()
        var nextPageToken: String? = nil

        repeat {
            if let filter {
                let data = try await listMemoPage(pageSize: 200, pageToken: nextPageToken, filter: filter)
                comments += data.memos ?? []
                nextPageToken = data.nextPageToken
            } else {
                let resp = try await normalizeClientError {
                    try await client.MemoService_ListMemoComments(path: .init(memo: memoId), query: .init(pageSize: 200, pageToken: nextPageToken, orderBy: nil))
                }
                let data = try resp.ok.body.json
                comments += data.comments ?? data.memos ?? []
                nextPageToken = data.nextPageToken
            }
        } while (nextPageToken?.isEmpty == false)

        return await memosWithUsers(comments)
    }

    public func createMemoComment(memoRemoteId: String, content: String) async throws -> Memo {
        let memoId = getId(remoteId: memoRemoteId)
        let comment: MemosV1Memo
        if try await usesMemoParentAPI() {
            comment = try await createMemo(.init(content: content, parent: "memos/\(memoId)"))
        } else {
            let resp = try await normalizeClientError {
                try await client.MemoService_CreateMemoComment(path: .init(memo: memoId), query: .init(commentId: nil), body: .json(.init(content: content)))
            }
            comment = try resp.ok.body.json
        }
        return await memosWithUsers([comment]).first ?? comment.toMemo(host: hostURL)
    }
    
    public func archiveMemo(remoteId: String) async throws {
        let resp = try await normalizeClientError {
            try await client.MemoService_UpdateMemo(path: .init(memo: getId(remoteId: remoteId)), query: .init(updateMask: "state"), body: .json(.init(state: .ARCHIVED)))
        }
        _ = try resp.ok
    }

    public func restoreMemo(remoteId: String) async throws {
        let resp = try await normalizeClientError {
            try await client.MemoService_UpdateMemo(path: .init(memo: getId(remoteId: remoteId)), query: .init(updateMask: "state"), body: .json(.init(state: .NORMAL)))
        }
        _ = try resp.ok
    }

    public func listTags() async throws -> [Tag] {
        guard let userId = userId else { throw MoeMemosError.notLogin }
        let filter = try await topLevelMemoFilter()
        let resp = try await normalizeClientError {
            try await client.UserService_GetUserStats(path: .init(user: userId), query: .init(filter: filter))
        }
        let data = try resp.ok.body.json
        
        var tags = [Tag]()
        if let tagCount = data.tagCounts?.additionalProperties ?? data.tagCount?.additionalProperties {
            for (tag, _) in tagCount {
                tags.append(.init(name: tag))
            }
        }
        return tags
    }
    
    public func listResources() async throws -> [Resource] {
        let resp = try await normalizeClientError {
            try await client.AttachmentService_ListAttachments()
        }
        let data = try resp.ok.body.json
        return data.attachments?.map { $0.toResource(host: hostURL) } ?? []
    }
    
    public func createResource(filename: String, data: Data, type: String, memoRemoteId: String?) async throws -> Resource {
        let resp = try await normalizeClientError {
            try await client.AttachmentService_CreateAttachment(body: .json(.init(
                filename: filename,
                content: .init(data),
                _type: type,
                memo: memoRemoteId.map(getName(remoteId:))
            )))
        }
        let data = try resp.ok.body.json
        return data.toResource(host: hostURL)
    }
    
    public func deleteResource(remoteId: String) async throws {
        let resp = try await normalizeClientError {
            try await client.AttachmentService_DeleteAttachment(path: .init(attachment: getId(remoteId: remoteId)))
        }
        _ = try resp.ok
    }
    
    public func getCurrentUser() async throws -> UserSnapshot {
        let resp = try await normalizeClientError {
            try await client.AuthService_GetCurrentUser()
        }

        let user: MemosV1User
        switch resp {
        case .ok(let ok):
            let json = try ok.body.json
            guard let fetchedUser = json.user?.value1 else {
                throw MoeMemosError.notLogin
            }
            user = fetchedUser
        case .default(statusCode: let statusCode, let defaultResponse):
            if statusCode == 401 || statusCode == 403 {
                throw MoeMemosError.accessTokenExpired
            }
            let message = (try? defaultResponse.body.json.message)
            throw MoeMemosError.invalidStatusCode(statusCode, message)
        }
        
        guard let name = user.name else { throw MoeMemosError.unsupportedVersion }
        let userSettingResp = try await normalizeClientError {
            try await client.UserService_GetUserSetting(path: .init(user: getId(remoteId: name), setting: "GENERAL"))
        }
        
        let setting = try userSettingResp.ok.body.json
        return await toUserSnapshot(user, setting: setting)
    }
    
    public func getWorkspaceProfile() async throws -> MemosV1Profile {
        let resp = try await normalizeClientError {
            try await client.InstanceService_GetInstanceProfile()
        }
        let profile = try resp.ok.body.json
        let version = profile.version.flatMap(SemanticVersion.init)
        hasMemoParentAPI = version.map { $0 >= Self.memoParentVersion } ?? false
        return profile
    }

    private func usesMemoParentAPI() async throws -> Bool {
        if hasMemoParentAPI == nil {
            _ = try await getWorkspaceProfile()
        }
        return hasMemoParentAPI == true
    }
    
    public func download(url: URL, mimeType: String? = nil) async throws -> URL {
        return try await ServiceUtils.download(urlSession: urlSession, url: url, mimeType: mimeType, middleware: rawAccessTokenMiddlware(hostURL: hostURL, accessToken: accessToken))
    }
    
    func downloadData(url: URL) async throws -> Data {
        return try await ServiceUtils.downloadData(urlSession: urlSession, url: url, middleware: rawAccessTokenMiddlware(hostURL: hostURL, accessToken: accessToken))
    }
    
    private func getName(remoteId: String) -> String {
        return remoteId.split(separator: "|").first.map(String.init) ?? ""
    }
    
    private func getId(remoteId: String) -> String {
        return remoteId.split(separator: "|").first?.split(separator: "/").last.map(String.init) ?? ""
    }

    /// Converts raw memos to `Memo` models and fills in `user` from the creators' profiles.
    func memosWithUsers(_ memos: [MemosV1Memo]) async -> [Memo] {
        let creators = Set(memos.compactMap(\.creator))
        var userMap = [String: MemosV1User]()
        for creator in creators {
            let userId = getId(remoteId: creator)
            guard !userId.isEmpty else { continue }
            guard let userResp = try? await client.UserService_GetUser(path: .init(user: userId), query: .init(readMask: nil)) else { continue }
            guard let user = try? userResp.ok.body.json else { continue }
            guard let name = user.name else { continue }
            userMap[name] = user
        }

        return memos.map { rawMemo in
            var memo = rawMemo.toMemo(host: hostURL)
            if let creator = rawMemo.creator, let user = userMap[creator] {
                memo.user = RemoteUser(
                    nickname: user.displayName ?? user.username,
                    creationDate: user.createTime ?? .now,
                    remoteId: user.name.map { getId(remoteId: $0) }
                )
            }
            return memo
        }
    }
    
    func toUserSnapshot(_ memosUser: MemosV1User, setting: Components.Schemas.UserSetting? = nil) async -> UserSnapshot {
        let remoteId = getId(remoteId: memosUser.name ?? "0")
        let key = "memos:\(hostURL.absoluteString):\(remoteId)"
        var snapshot = UserSnapshot(
            accountKey: key,
            nickname: memosUser.displayName ?? memosUser.username,
            avatarData: nil,
            defaultVisibility: .private,
            creationDate: memosUser.createTime ?? .now,
            email: memosUser.email,
            remoteId: remoteId
        )
        if let avatarUrl = memosUser.avatarUrl, let url = URL(string: avatarUrl) {
            var url = url
            if url.host() == nil {
                url = hostURL.appending(path: avatarUrl)
            }
            snapshot.avatarData = try? await downloadData(url: url)
        }
        if let visibilityString = setting?.generalSetting?.memoVisibility, let visibility = MemosV1Visibility(rawValue: visibilityString) {
            snapshot.defaultVisibility = visibility.toMemoVisibility()
        }
        snapshot.isAdmin = memosUser.role == .ADMIN
        return snapshot
    }
}
