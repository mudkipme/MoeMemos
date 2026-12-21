//
//  Account.swift
//  
//
//  Created by Mudkip on 2023/11/12.
//

import Foundation

public enum Account: Codable, Sendable {
    case local
    case memosV0(host: String, id: String, accessToken: String)
    case memosV1(host: String, id: String, accessToken: String)
    
    public var key: String {
        switch self {
        case .local:
            return "local"
        case let .memosV0(host: host, id: id, accessToken: _):
            return "memos:\(host):\(id)"
        case let .memosV1(host: host, id: id, accessToken: _):
            return "memos:\(host):\(id)"
        }
    }

    public var hostURL: URL? {
        switch self {
        case .local:
            return nil
        case let .memosV0(host: host, id: _, accessToken: _),
             let .memosV1(host: host, id: _, accessToken: _):
            return URL(string: host)
        }
    }
}

extension Account: Equatable {
    public static func == (lhs: Self, rhs: Self) -> Bool {
        return lhs.key == rhs.key
    }
}
