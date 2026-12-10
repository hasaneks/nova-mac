import CryptoKit
import Foundation

/// What a Railway token resolves to, looked up once per token and kept in memory: a project token's own project and
/// environment, and an account token's workspaces (refreshed hourly so joined or left workspaces show up).
actor RailwayProjectCache {
    static let shared = RailwayProjectCache()
    static let workspaceLifetime: TimeInterval = 60 * 60
    private var cached: (tokenDigest: String, projectID: String, environmentID: String?)?
    /// Empty for a workspace token, which `me` refuses and whose plain `projects` is its workspace.
    private var workspaces: (tokenDigest: String, ids: [String], fetchedAt: Date)?

    private static func digest(_ token: String) -> String {
        SHA256.hash(data: Data(token.utf8)).map { String(format: "%02x", $0) }.joined()
    }

    func context(token: String) async throws -> (projectID: String, environmentID: String?) {
        let digest = Self.digest(token)
        if let cached, cached.tokenDigest == digest { return (cached.projectID, cached.environmentID) }
        let data = try await MetricsHTTP.data(RailwayAPI.request(query: RailwayAPI.projectTokenQuery, token: token, kind: .project))
        let context = try RailwayAPI.decodeProjectToken(data)
        cached = (digest, context.projectID, context.environmentID)
        return context
    }

    /// The account token's workspaces; one extra request at most hourly.
    func workspaceIDs(token: String, now: Date) async throws -> [String] {
        let digest = Self.digest(token)
        if let workspaces, workspaces.tokenDigest == digest,
           MetricsSchedule.delayUntilDue(lastAttempt: workspaces.fetchedAt, now: now, interval: Self.workspaceLifetime) > 0 {
            return workspaces.ids
        }
        let ids: [String]
        do {
            ids = try RailwayAPI.decodeWorkspaces(try await MetricsHTTP.data(
                RailwayAPI.request(query: RailwayAPI.workspacesQuery, token: token, kind: .account)))
        } catch MetricsFailure.invalidKey, MetricsFailure.forbidden {
            // A workspace token cannot ask `me`; a wrong token fails the projects read that follows instead.
            ids = []
        }
        workspaces = (digest, ids, now)
        return ids
    }

    /// Asks for the workspaces again on the next read (a workspace stopped answering).
    func forgetWorkspaces() { workspaces = nil }

    func clear() { cached = nil; workspaces = nil }
}

/// Railway Public API (GraphQL v2): services with their latest deployment, one request per read.
/// Account tokens read personal projects plus up to five workspaces; workspace tokens their workspace; a project in
/// settings narrows either to that project; a project token reads its own project and environment.
struct RailwayProvider: MetricsProvider {
    var kind: MetricsProviderKind { .railway }

    func fetch(_ credentials: MetricsCredentials, scope: MetricsFetchScope, now: Date) async throws -> MetricsSnapshot {
        let token = credentials.key, project = credentials.projectID
        switch credentials.railwayTokenKind {
        case .account:
            if !project.isEmpty {
                let data = try await MetricsHTTP.data(RailwayAPI.projectRequest(id: project, token: token, kind: .account))
                return .deploys(try RailwayAPI.decodeSnapshot(data, fetchedAt: now))
            }
            let workspaces = try await RailwayProjectCache.shared.workspaceIDs(token: token, now: now)
            let data = try await MetricsHTTP.data(RailwayAPI.accountProjectsRequest(workspaceIDs: workspaces, token: token))
            let result = try RailwayAPI.decodeSnapshotReportingErrors(data, fetchedAt: now)
            if result.partial { await RailwayProjectCache.shared.forgetWorkspaces() }
            return .deploys(result.snapshot)
        case .project:
            let context = try await RailwayProjectCache.shared.context(token: token)
            let data = try await MetricsHTTP.data(RailwayAPI.projectRequest(id: context.projectID, token: token, kind: .project))
            return .deploys(try RailwayAPI.decodeSnapshot(data, environmentID: context.environmentID, fetchedAt: now))
        }
    }
}
