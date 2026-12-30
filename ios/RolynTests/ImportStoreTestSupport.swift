@testable import Rolyn

/// Legacy import fixtures predate workspaces. Keep their implicit default owner
/// in test support so production callers must always name the workspace scope.
extension ImportStore {
    func resolve(plan: ImportPlan) async throws -> ImportPlan {
        try await resolve(plan: plan, workspaceId: Workspace.defaultId)
    }

    func apply(plan: ImportPlan) async throws -> ImportResult {
        try await apply(plan: plan, workspaceId: Workspace.defaultId)
    }
}
