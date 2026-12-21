//
//  File.swift
//  
//
//  Created by Mudkip on 2024/6/9.
//

import Foundation
import OpenAPIRuntime
import HTTPTypes

public struct AccessTokenAuthenticationMiddleware: ClientMiddleware {
    var accessToken: String?
    
    public init(accessToken: String? = nil) {
        self.accessToken = accessToken
    }

    public func intercept(
        _ request: HTTPRequest,
        body: HTTPBody?,
        baseURL: URL,
        operationID: String,
        next: (HTTPRequest, HTTPBody?, URL) async throws -> (HTTPResponse, HTTPBody?)
    ) async throws -> (HTTPResponse, HTTPBody?) {
        var request = request
        if let accessToken = accessToken {
            request.headerFields[.authorization] = "Bearer \(accessToken)"
        }
        return try await next(request, body, baseURL)
    }
}

private func effectivePort(for url: URL) -> Int? {
    if let port = url.port {
        return port
    }
    switch url.scheme?.lowercased() {
    case "http":
        return 80
    case "https":
        return 443
    default:
        return nil
    }
}

private func matchesOrigin(_ url: URL?, hostURL: URL) -> Bool {
    guard let url,
          let host = url.host?.lowercased(),
          let expectedHost = hostURL.host?.lowercased(),
          host == expectedHost else {
        return false
    }
    return url.scheme?.lowercased() == hostURL.scheme?.lowercased()
        && effectivePort(for: url) == effectivePort(for: hostURL)
}

public func rawAccessTokenMiddlware(hostURL: URL, accessToken: String?) -> @Sendable (URLRequest) async throws -> URLRequest {
    return { request in
        var request = request
        if let accessToken = accessToken, !accessToken.isEmpty && matchesOrigin(request.url, hostURL: hostURL) {
            request.setValue("Bearer \(accessToken)", forHTTPHeaderField: "Authorization")
        }
        return request
    }
}
