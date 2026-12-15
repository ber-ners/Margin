//
//  AgentIntegrationRuntime+Settings.swift
//  Calendr
//
//  Settings-facing projection of the agent integration runtime.
//  Public macOS APIs only.
//

import Foundation
import RxSwift

extension AgentIntegrationRuntime: AgentIntegrationControlling {
    var serverStatus: Observable<AgentServerStatus> {
        serverStatusStream.map { status in
            switch status.state {
            case .stopped:
                return .stopped
            case .listening:
                return .listening(port: status.port ?? AgentIntegrationPolicy.defaultPortForBuild)
            case .failed:
                return .failed(status.message ?? "Unknown error")
            }
        }
    }

    var recentOperations: Observable<[AgentSettingsOperationItem]> {
        recentOperationsStream.map { operations in
            operations.map { operation in
                AgentSettingsOperationItem(
                    id: operation.id,
                    method: operation.method,
                    summary: operation.summary,
                    createdAt: operation.createdAt,
                    isUndone: operation.undoneAt != nil
                )
            }
        }
    }
}
