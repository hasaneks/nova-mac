import Foundation

// MARK: - Snapshot

/// Account and workspace tokens go in `Authorization: Bearer`; project tokens in `Project-Access-Token`.
public enum RailwayTokenKind: String, Codable, CaseIterable, Sendable {
    case account, project
}

/// A Railway deployment status. Docs list BUILDING, DEPLOYING, SUCCESS, FAILED, CRASHED, REMOVED, SLEEPING,
/// SKIPPED, WAITING, QUEUED; anything else is kept as `other` and shown neutral.
public enum DeployStatus: Equatable, Sendable {
    case success, building, deploying, initializing, queued, waiting, failed, crashed, removed, sleeping, skipped
    case other(String)

    public enum Phase: Equatable, Sendable { case live, inProgress, failed, idle, unknown }

    public init(raw: String) {
        switch raw.uppercased() {
        case "SUCCESS": self = .success
        case "BUILDING": self = .building
        case "DEPLOYING": self = .deploying
        case "INITIALIZING": self = .initializing
        case "QUEUED": self = .queued
        case "WAITING": self = .waiting
        case "FAILED": self = .failed
        case "CRASHED": self = .crashed
        case "REMOVED": self = .removed
        case "SLEEPING": self = .sleeping
        case "SKIPPED": self = .skipped
        default: self = .other(String(raw.prefix(32)))
        }
    }

    public var phase: Phase {
        switch self {
        case .success: .live
        case .building, .deploying, .initializing, .queued, .waiting: .inProgress
        case .failed, .crashed: .failed
        case .removed, .sleeping, .skipped: .idle
        case .other: .unknown
        }
    }

    /// Localization key suffix ("deploy.status.<key>").
    public var key: String {
        switch self {
        case .success: "success"
        case .building: "building"
        case .deploying: "deploying"
        case .initializing, .queued, .waiting: "queued"
        case .failed: "failed"
        case .crashed: "crashed"
        case .removed: "removed"
        case .sleeping: "sleeping"
        case .skipped: "skipped"
        case .other: "unknown"
        }
    }
}

/// One service in one environment with its latest deployment.
public struct DeployService: Equatable, Sendable, Identifiable {
    public var projectID: String
    public var projectName: String
    public var serviceID: String
    public var serviceName: String
    public var environmentID: String
    /// Set only when the project has instances in more than one environment, so rows stay short otherwise.
    public var environmentName: String?
    public var deploymentID: String?
    public var status: DeployStatus?
    public var createdAt: Date?

    public var id: String { serviceID + ":" + environmentID }

    public init(projectID: String, projectName: String, serviceID: String, serviceName: String, environmentID: String,
                environmentName: String? = nil, deploymentID: String? = nil, status: DeployStatus? = nil, createdAt: Date? = nil) {
        self.projectID = projectID; self.projectName = projectName; self.serviceID = serviceID; self.serviceName = serviceName
        self.environmentID = environmentID; self.environmentName = environmentName
        self.deploymentID = deploymentID; self.status = status; self.createdAt = createdAt
    }
}

public struct DeploySnapshot: Equatable, Sendable {
    public var services: [DeployService]
    public var projectCount: Int
    public var fetchedAt: Date

    public init(services: [DeployService], projectCount: Int, fetchedAt: Date) {
        self.services = services; self.projectCount = projectCount; self.fetchedAt = fetchedAt
    }

    /// Failures first, then work in progress, then the most recent deployments.
    public var displayOrder: [DeployService] {
        func rank(_ service: DeployService) -> Int {
            switch service.status?.phase {
            case .failed?: 0
            case .inProgress?: 1
            case .live?: 2
            default: 3
            }
        }
        return services.sorted { a, b in
            let (ra, rb) = (rank(a), rank(b))
            if ra != rb { return ra < rb }
            let (da, db) = (a.createdAt ?? .distantPast, b.createdAt ?? .distantPast)
            if da != db { return da > db }
            return a.serviceName.localizedStandardCompare(b.serviceName) == .orderedAscending
        }
    }
}

/// A deployment that failed or finished between two reads.
public struct DeployEvent: Equatable, Sendable {
    public enum Kind: Equatable, Sendable { case failed, finished }
    public var kind: Kind
    public var service: DeployService
    public init(kind: Kind, service: DeployService) { self.kind = kind; self.service = service }
}

public enum DeployChangeDetector {
    /// Compares the same service/environment across reads. A first read or a newly seen service is not an event.
    /// Failed (or crashed): a new failing deployment, or a deployment that turned failed.
    /// Finished: a deployment that was in progress and is now live, or a new deployment already live.
    public static func events(previous: DeploySnapshot?, current: DeploySnapshot) -> [DeployEvent] {
        guard let previous else { return [] }
        let before = Dictionary(previous.services.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        var events: [DeployEvent] = []
        for service in current.services {
            guard let old = before[service.id], let status = service.status else { continue }
            let sameDeployment = old.deploymentID != nil && old.deploymentID == service.deploymentID
            switch status.phase {
            case .failed:
                if !sameDeployment || old.status?.phase != .failed { events.append(DeployEvent(kind: .failed, service: service)) }
            case .live:
                if !sameDeployment && service.deploymentID != nil || sameDeployment && old.status?.phase == .inProgress {
                    events.append(DeployEvent(kind: .finished, service: service))
                }
            case .inProgress, .idle, .unknown:
                break
            }
        }
        // Failures lead.
        return events.filter { $0.kind == .failed } + events.filter { $0.kind == .finished }
    }
}

// MARK: - Public API (GraphQL)

/// Railway Public API, GraphQL v2. Rate limits are per hour (Free 100, Hobby 1000, Pro 10000), so a read is one request
/// (plus an hourly workspace lookup for account tokens).
/// Docs: https://docs.railway.com/integrations/api, https://docs.railway.com/integrations/api/graphql-overview,
/// https://docs.railway.com/integrations/api/manage-projects, https://docs.railway.com/integrations/api/manage-deployments
public enum RailwayAPI {
    public static let endpoint = URL(string: "https://backboard.railway.com/graphql/v2")!

    static let projectFields = "id name environments { edges { node { id name } } } services { edges { node { id name "
        + "serviceInstances { edges { node { environmentId latestDeployment { id status createdAt } } } } } } }"
    /// `projects` without arguments: the personal account's projects, or a workspace token's own workspace.
    public static let projectsQuery = "query NovaProjects { projects { edges { node { \(projectFields) } } } }"
    /// The workspaces an account token belongs to. Account-only: workspace and project tokens are refused.
    public static let workspacesQuery = "query NovaWorkspaces { me { workspaces { id name } } }"
    /// Workspaces read per account; more are left out to keep a read small.
    public static let maximumWorkspaces = 5

    /// Personal projects plus each workspace's (`projects(workspaceId:)`), aliased `w0`… in one request.
    public static func accountProjectsQuery(workspaceCount: Int) -> String {
        let count = min(max(workspaceCount, 0), maximumWorkspaces)
        guard count > 0 else { return projectsQuery }
        let variables = (0..<count).map { "$w\($0): String!" }.joined(separator: ", ")
        let lists = (0..<count).map { " w\($0): projects(workspaceId: $w\($0)) { edges { node { \(projectFields) } } }" }.joined()
        return "query NovaAccountProjects(\(variables)) { projects { edges { node { \(projectFields) } } }\(lists) }"
    }

    /// The account read: personal projects and, when known, up to `maximumWorkspaces` workspaces.
    public static func accountProjectsRequest(workspaceIDs: [String], token: String) -> URLRequest? {
        let ids = Array(workspaceIDs.filter { MetricsCredentialValidation.isValidProjectID($0, for: .railway) }.prefix(maximumWorkspaces))
        let variables = ids.isEmpty ? nil : Dictionary(uniqueKeysWithValues: ids.enumerated().map { ("w\($0.offset)", $0.element) })
        return request(query: accountProjectsQuery(workspaceCount: ids.count), variables: variables, token: token, kind: .account)
    }
    /// One project by ID.
    public static let projectQuery = "query NovaProject($id: String!) { project(id: $id) { \(projectFields) } }"
    /// A project token's own project and environment.
    public static let projectTokenQuery = "query NovaProjectToken { projectToken { projectId environmentId } }"

    struct Body: Encodable {
        var query: String
        var variables: [String: String]?
    }

    public static func request(query: String, variables: [String: String]? = nil, token: String,
                               kind: RailwayTokenKind) -> URLRequest? {
        guard MetricsCredentialValidation.isValidKey(token, for: .railway) else { return nil }
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        guard let data = try? encoder.encode(Body(query: query, variables: variables)) else { return nil }
        var request = URLRequest(url: endpoint, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 15)
        request.httpMethod = "POST"
        request.httpBody = data
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        switch kind {
        case .account: request.setValue("Bearer " + token, forHTTPHeaderField: "Authorization")
        case .project: request.setValue(token, forHTTPHeaderField: "Project-Access-Token")
        }
        return request
    }

    public static func projectRequest(id: String, token: String, kind: RailwayTokenKind) -> URLRequest? {
        guard MetricsCredentialValidation.isValidProjectID(id, for: .railway) else { return nil }
        return request(query: projectQuery, variables: ["id": id], token: token, kind: kind)
    }

    // Response shapes
    struct Connection<Node: Decodable>: Decodable {
        struct Edge: Decodable { var node: Node }
        var edges: [Edge]
        var nodes: [Node] { edges.map(\.node) }
    }
    struct Deployment: Decodable { var id: String?; var status: String?; var createdAt: String? }
    struct Instance: Decodable { var environmentId: String?; var latestDeployment: Deployment? }
    struct Service: Decodable { var id: String; var name: String?; var serviceInstances: Connection<Instance>? }
    struct Environment: Decodable { var id: String; var name: String? }
    struct Project: Decodable {
        var id: String
        var name: String?
        var environments: Connection<Environment>?
        var services: Connection<Service>?
    }
    struct GraphQLError: Decodable {
        struct Extensions: Decodable { var code: String? }
        var message: String?
        var extensions: Extensions?
    }
    struct Envelope<Payload: Decodable>: Decodable {
        var data: Payload?
        var errors: [GraphQLError]?
    }
    /// `project`, `projects` and the aliased `w0`… lists; a null list (a refused workspace) is skipped.
    struct ProjectsPayload: Decodable {
        struct Key: CodingKey {
            var stringValue: String
            var intValue: Int? { nil }
            init(stringValue: String) { self.stringValue = stringValue }
            init?(intValue: Int) { nil }
        }
        var lists: [[Project]] = []
        var project: Project?
        var hasProjectKey = false

        init(from decoder: Decoder) throws {
            let values = try decoder.container(keyedBy: Key.self)
            for key in values.allKeys.sorted(by: { $0.stringValue < $1.stringValue }) {
                if key.stringValue == "project" {
                    hasProjectKey = true
                    project = try values.decodeIfPresent(Project.self, forKey: key)
                } else if key.stringValue == "projects" || key.stringValue.hasPrefix("w") {
                    if let list = try values.decodeIfPresent(Connection<Project>.self, forKey: key) { lists.append(list.nodes) }
                }
            }
        }
    }
    struct WorkspacesPayload: Decodable {
        struct Workspace: Decodable { var id: String; var name: String? }
        struct Me: Decodable { var workspaces: [Workspace]? }
        var me: Me?
    }
    struct TokenPayload: Decodable {
        struct Token: Decodable { var projectId: String; var environmentId: String? }
        var projectToken: Token?
    }

    /// GraphQL answers errors with HTTP 200; the messages are read only to pick a label and never stored.
    static func failure(_ errors: [GraphQLError]) -> MetricsFailure {
        let text = errors.map { (($0.message ?? "") + " " + ($0.extensions?.code ?? "")).lowercased() }.joined(separator: " ")
        if text.contains("not authorized") || text.contains("unauthorized") || text.contains("unauthenticated")
            || text.contains("invalid token") { return .invalidKey }
        if text.contains("forbidden") || text.contains("permission") { return .forbidden }
        if text.contains("not found") { return .notFound }
        if text.contains("rate limit") || text.contains("too many") { return .rateLimited }
        return .invalidResponse
    }

    static func decode<Payload: Decodable>(_ data: Data, as: Payload.Type) throws -> Payload {
        guard let envelope = try? JSONDecoder().decode(Envelope<Payload>.self, from: data) else { throw MetricsFailure.invalidResponse }
        if let errors = envelope.errors, !errors.isEmpty { throw failure(errors) }
        guard let payload = envelope.data else { throw MetricsFailure.invalidResponse }
        return payload
    }

    /// Workspace IDs from `workspacesQuery`, at most `maximumWorkspaces`.
    public static func decodeWorkspaces(_ data: Data) throws -> [String] {
        guard let me = try decode(data, as: WorkspacesPayload.self).me else { throw MetricsFailure.invalidResponse }
        var seen = Set<String>()
        return Array((me.workspaces ?? []).map(\.id)
            .filter { MetricsCredentialValidation.isValidProjectID($0, for: .railway) && seen.insert($0).inserted }
            .prefix(maximumWorkspaces))
    }

    public static func decodeProjectToken(_ data: Data) throws -> (projectID: String, environmentID: String?) {
        guard let token = try decode(data, as: TokenPayload.self).projectToken,
              MetricsCredentialValidation.isValidProjectID(token.projectId, for: .railway) else { throw MetricsFailure.invalidResponse }
        return (token.projectId, token.environmentId)
    }

    /// Services with their latest deployment from any of the queries. `environmentID` keeps only that environment
    /// (a project token's own); services without an instance there are left out.
    public static func decodeSnapshot(_ data: Data, environmentID: String? = nil, fetchedAt: Date) throws -> DeploySnapshot {
        try decodeSnapshotReportingErrors(data, environmentID: environmentID, fetchedAt: fetchedAt).snapshot
    }

    /// As `decodeSnapshot`; `partial` is true when GraphQL refused some lists (a workspace left or lost access)
    /// but answered others. Projects listed more than once (personal and workspace) appear once.
    public static func decodeSnapshotReportingErrors(_ data: Data, environmentID: String? = nil,
                                                     fetchedAt: Date) throws -> (snapshot: DeploySnapshot, partial: Bool) {
        guard let envelope = try? JSONDecoder().decode(Envelope<ProjectsPayload>.self, from: data) else {
            throw MetricsFailure.invalidResponse
        }
        let errors = envelope.errors ?? []
        guard let payload = envelope.data, !(payload.lists.isEmpty && payload.project == nil) else {
            if !errors.isEmpty { throw failure(errors) }
            if envelope.data?.hasProjectKey == true { throw MetricsFailure.notFound }
            throw MetricsFailure.invalidResponse
        }
        var seen = Set<String>()
        let projects = (payload.lists.flatMap { $0 } + (payload.project.map { [$0] } ?? [])).filter { seen.insert($0.id).inserted }
        var services: [DeployService] = []
        for project in projects {
            let names = Dictionary((project.environments?.nodes ?? []).map { ($0.id, $0.name ?? "") }, uniquingKeysWith: { a, _ in a })
            var rows: [DeployService] = []
            for service in project.services?.nodes ?? [] {
                for instance in service.serviceInstances?.nodes ?? [] {
                    guard let environment = instance.environmentId, environmentID == nil || environment == environmentID else { continue }
                    let deployment = instance.latestDeployment
                    rows.append(DeployService(projectID: project.id, projectName: project.name ?? "", serviceID: service.id,
                                              serviceName: service.name ?? "", environmentID: environment,
                                              environmentName: names[environment],
                                              deploymentID: deployment?.id, status: deployment?.status.map(DeployStatus.init(raw:)),
                                              createdAt: deployment?.createdAt.flatMap(date)))
                }
            }
            if Set(rows.map(\.environmentID)).count < 2 { for index in rows.indices { rows[index].environmentName = nil } }
            services += rows
        }
        return (DeploySnapshot(services: services, projectCount: projects.count, fetchedAt: fetchedAt), !errors.isEmpty)
    }

    /// ISO 8601 with or without fractional seconds.
    static func date(_ text: String) -> Date? {
        if let date = try? Date(text, strategy: Date.ISO8601FormatStyle(includingFractionalSeconds: true)) { return date }
        return try? Date(text, strategy: Date.ISO8601FormatStyle())
    }
}
