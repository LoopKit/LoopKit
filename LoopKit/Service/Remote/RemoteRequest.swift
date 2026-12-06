//
//  RemoteRequest.swift
//  LoopKit
//
//  Copyright © 2026 LoopKit Authors. All rights reserved.
//

import Foundation

/// A remote command from a service: who sent it, when, and who approved it on the phone
public struct RemoteRequest: Codable, Hashable {
    public struct Approver: Codable, Hashable {
        /// nil for the person using this phone
        public var name: String?

        public init(name: String? = nil) {
            self.name = name
        }
    }

    public var serviceIdentifier: String
    /// The service's id for the command
    public var requestId: String?
    /// Who sent the command, for display
    public var requester: String?
    /// When the command was sent, by the service's clock
    public var requestedAt: Date?
    /// Who approved the command on the phone; nil when it needed no approval
    public var approvedBy: Approver?

    public init(serviceIdentifier: String, requestId: String? = nil, requester: String? = nil, requestedAt: Date? = nil, approvedBy: Approver? = nil) {
        self.serviceIdentifier = serviceIdentifier
        self.requestId = requestId
        self.requester = requester
        self.requestedAt = requestedAt
        self.approvedBy = approvedBy
    }
}
