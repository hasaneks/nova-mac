import Foundation
import Security
import Testing
@testable import NovaCore

private let now = Date(timeIntervalSince1970: 1_792_400_000)

// MARK: - Helpers

/// A throwaway RSA key made for the test run; nothing is stored.
private func makeKey() throws -> (pem: String, publicKey: SecKey) {
    let attributes: [String: Any] = [kSecAttrKeyType as String: kSecAttrKeyTypeRSA, kSecAttrKeySizeInBits as String: 2048]
    var error: Unmanaged<CFError>?
    let privateKey = try #require(SecKeyCreateRandomKey(attributes as CFDictionary, &error))
    let pkcs1 = try #require(SecKeyCopyExternalRepresentation(privateKey, &error) as Data?)
    let publicKey = try #require(SecKeyCopyPublicKey(privateKey))
    let base64 = PKCS8.wrap(rsaPrivateKey: pkcs1).base64EncodedString(options: .lineLength64Characters)
        .replacingOccurrences(of: "\r\n", with: "\n")
    return ("-----BEGIN PRIVATE KEY-----\n" + base64 + "\n-----END PRIVATE KEY-----\n", publicKey)
}

private func json(_ request: URLRequest) throws -> [String: Any] {
    let data = try #require(request.httpBody)
    return try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
}

private func base64URLDecode(_ text: String) -> Data? {
    var base64 = text.replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
    while base64.count % 4 != 0 { base64 += "=" }
    return Data(base64Encoded: base64)
}

private func keyFile(email: String = "nova-reader@demo-project.iam.gserviceaccount.com", pem: String) throws -> String {
    // Shaped like a downloaded key file, with the PEM's newlines escaped by JSON.
    let object: [String: Any] = ["type": "service_account", "project_id": "demo-project", "private_key_id": "abc123def456",
                                 "private_key": pem, "client_email": email, "client_id": "1234567890",
                                 "auth_uri": "https://accounts.google.com/o/oauth2/auth",
                                 "token_uri": "https://evil.example/token"]
    return String(decoding: try JSONSerialization.data(withJSONObject: object, options: [.prettyPrinted]), as: UTF8.self)
}

// MARK: - Google Analytics

@Test func pkcs8PEMUnwrapsToPKCS1AndRejectsOtherInput() throws {
    let key = try makeKey()
    let der = try #require(PKCS8.der(fromPEM: key.pem))
    let pkcs1 = try #require(PKCS8.rsaPrivateKey(fromPKCS8: der))
    #expect(PKCS8.wrap(rsaPrivateKey: pkcs1) == der)
    // JSON-escaped newlines decode the same once JSON has unescaped them; whitespace inside the body is ignored.
    #expect(PKCS8.rsaPrivateKey(fromPEM: key.pem.replacingOccurrences(of: "\n", with: "\r\n")) == pkcs1)
    #expect(PKCS8.der(fromPEM: "-----BEGIN RSA PRIVATE KEY-----\nAAAA\n-----END RSA PRIVATE KEY-----") == nil)
    #expect(PKCS8.rsaPrivateKey(fromPKCS8: Data([0x30, 0x03, 0x02, 0x01, 0x00])) == nil)
    #expect(PKCS8.rsaPrivateKey(fromPKCS8: Data([0x30, 0x84, 0xFF, 0xFF, 0xFF, 0xFF])) == nil)
    // An EC algorithm identifier is not an RSA key.
    var ec = Array(der)
    if let index = ec.firstIndex(of: 0x2A) { ec[index + 8] = 0x02 }
    #expect(PKCS8.rsaPrivateKey(fromPKCS8: Data(ec)) == nil)
}

@Test func serviceAccountParsesMinimizesAndIgnoresTokenURI() throws {
    let key = try makeKey()
    let file = try keyFile(pem: key.pem)
    let account = try #require(GoogleServiceAccount.parse(file))
    #expect(account.client_email == "nova-reader@demo-project.iam.gserviceaccount.com")
    #expect(account.private_key_id == "abc123def456")
    let stored = account.minimizedJSON
    #expect(!stored.contains("token_uri") && !stored.contains("evil") && !stored.contains("project_id"))
    #expect(GoogleServiceAccount.parse(stored) == account)
    #expect(MetricsCredentialValidation.isValidKey(stored, for: .googleAnalytics))
    #expect(GoogleServiceAccount.parse(try keyFile(email: "not-an-email", pem: key.pem)) == nil)
    #expect(GoogleServiceAccount.parse("{\"type\":\"authorized_user\",\"client_email\":\"a@b.c\",\"private_key\":\"x\"}") == nil)
    #expect(GoogleServiceAccount.parse("sk_live") == nil)
    #expect(!MetricsCredentialValidation.isValidKey("sk_abcdef", for: .googleAnalytics))
}

@Test func jwtHeaderAndClaimsAreDeterministic() throws {
    let account = GoogleServiceAccount(client_email: "reader@demo.iam.gserviceaccount.com", private_key: "", private_key_id: "k1")
    let input = GoogleJWT.signingInput(account: account, now: now.addingTimeInterval(0.75))
    let parts = input.split(separator: ".").map(String.init)
    #expect(parts.count == 2)
    #expect(!input.contains("=") && !input.contains("+") && !input.contains("/"))
    let header = String(decoding: try #require(base64URLDecode(parts[0])), as: UTF8.self)
    #expect(header == "{\"alg\":\"RS256\",\"kid\":\"k1\",\"typ\":\"JWT\"}")
    let claims = String(decoding: try #require(base64URLDecode(parts[1])), as: UTF8.self)
    #expect(claims == "{\"aud\":\"https://oauth2.googleapis.com/token\",\"exp\":1792403600,\"iat\":1792400000,"
            + "\"iss\":\"reader@demo.iam.gserviceaccount.com\",\"scope\":\"https://www.googleapis.com/auth/analytics.readonly\"}")
    #expect(GoogleJWT.signingInput(account: account, now: now) == input)
    var anonymous = account; anonymous.private_key_id = nil
    let bare = GoogleJWT.signingInput(account: anonymous, now: now).split(separator: ".").map(String.init)
    #expect(String(decoding: try #require(base64URLDecode(bare[0])), as: UTF8.self) == "{\"alg\":\"RS256\",\"typ\":\"JWT\"}")
}

@Test func assertionSignatureVerifiesWithThePublicKey() throws {
    let key = try makeKey()
    let account = try #require(GoogleServiceAccount.parse(try keyFile(pem: key.pem)))
    let assertion = try GoogleJWT.assertion(account: account, now: now)
    let parts = assertion.split(separator: ".").map(String.init)
    #expect(parts.count == 3)
    let signature = try #require(base64URLDecode(parts[2]))
    let message = Data((parts[0] + "." + parts[1]).utf8)
    var error: Unmanaged<CFError>?
    #expect(SecKeyVerifySignature(key.publicKey, .rsaSignatureMessagePKCS1v15SHA256, message as CFData, signature as CFData, &error))
    // A changed claim no longer verifies.
    let tampered = Data((parts[0] + "." + parts[1] + "x").utf8)
    #expect(!SecKeyVerifySignature(key.publicKey, .rsaSignatureMessagePKCS1v15SHA256, tampered as CFData, signature as CFData, &error))
    #expect(throws: MetricsFailure.invalidKey) { try RSASigner.sign(message, pkcs1DER: Data([0x30, 0x00])) }
}

@Test func tokenRequestAndResponseFollowTheDocumentedShape() throws {
    let request = GoogleJWT.tokenRequest(assertion: "aaa.bbb.ccc")
    #expect(request.url?.absoluteString == "https://oauth2.googleapis.com/token")
    #expect(request.httpMethod == "POST")
    #expect(request.value(forHTTPHeaderField: "Content-Type") == "application/x-www-form-urlencoded")
    #expect(String(decoding: try #require(request.httpBody), as: UTF8.self)
            == "grant_type=urn%3Aietf%3Aparams%3Aoauth%3Agrant-type%3Ajwt-bearer&assertion=aaa.bbb.ccc")
    let token = try GoogleJWT.decodeToken(Data("{\"access_token\":\"ya29.x\",\"scope\":\"s\",\"token_type\":\"Bearer\",\"expires_in\":3599}".utf8),
                                          now: now)
    #expect(token.value == "ya29.x" && token.expiresAt == now.addingTimeInterval(3599))
    #expect(token.isUsable(at: now.addingTimeInterval(3000)))
    #expect(!token.isUsable(at: now.addingTimeInterval(3560)))
    // Longer lifetimes than documented are clamped.
    #expect(try GoogleJWT.decodeToken(Data("{\"access_token\":\"t\",\"expires_in\":99999}".utf8), now: now).expiresAt
            == now.addingTimeInterval(3600))
    #expect(throws: MetricsFailure.invalidResponse) {
        try GoogleJWT.decodeToken(Data("{\"error\":\"invalid_grant\"}".utf8), now: now)
    }
}

@Test func realtimeRequestBodiesFollowTheDocumentedShape() throws {
    let total = try #require(GoogleAnalyticsAPI.request(propertyID: "123456789", report: .total, accessToken: "ya29.x"))
    #expect(total.url?.absoluteString == "https://analyticsdata.googleapis.com/v1beta/properties/123456789:runRealtimeReport")
    #expect(total.httpMethod == "POST")
    #expect(total.value(forHTTPHeaderField: "Authorization") == "Bearer ya29.x")
    #expect(String(decoding: try #require(total.httpBody), as: UTF8.self) == "{\"metrics\":[{\"name\":\"activeUsers\"}]}")
    let minutes = try #require(GoogleAnalyticsAPI.request(propertyID: "123456789", report: .perMinute, accessToken: "t"))
    #expect(String(decoding: try #require(minutes.httpBody), as: UTF8.self)
            == "{\"dimensions\":[{\"name\":\"minutesAgo\"}],\"limit\":\"30\",\"metrics\":[{\"name\":\"activeUsers\"}]}")
    let top = try #require(GoogleAnalyticsAPI.request(propertyID: "123456789", report: .top(.countries), accessToken: "t"))
    let body = try json(top)
    #expect((body["dimensions"] as? [[String: String]]) == [["name": "country"]])
    #expect(body["limit"] as? String == "3")
    let order = try #require((body["orderBys"] as? [[String: Any]])?.first)
    #expect(order["desc"] as? Bool == true)
    #expect((order["metric"] as? [String: String]) == ["metricName": "activeUsers"])
    #expect(AnalyticsBreakdown.pages.dimension == "unifiedScreenName")
    // Only numeric property IDs build a URL.
    #expect(GoogleAnalyticsAPI.request(propertyID: "properties/1", report: .total, accessToken: "t") == nil)
    #expect(GoogleAnalyticsAPI.request(propertyID: "12a", report: .total, accessToken: "t") == nil)
    #expect(GoogleAnalyticsAPI.request(propertyID: "123", report: .total, accessToken: "") == nil)
}

@Test func realtimeResponsesParse() throws {
    // Shaped like the realtime basics sample response.
    let byCountry = Data("""
    {"dimensionHeaders":[{"name":"country"}],"metricHeaders":[{"name":"activeUsers","type":"TYPE_INTEGER"}],
     "rows":[{"dimensionValues":[{"value":"Japan"}],"metricValues":[{"value":"2541"}]},
             {"dimensionValues":[{"value":"France"}],"metricValues":[{"value":"12"}]}],
     "rowCount":2,"kind":"analyticsData#runRealtimeReport"}
    """.utf8)
    #expect(try GoogleAnalyticsAPI.top(byCountry) == [AnalyticsTopItem(name: "Japan", users: 2541), AnalyticsTopItem(name: "France", users: 12)])
    let total = Data("{\"metricHeaders\":[{\"name\":\"activeUsers\",\"type\":\"TYPE_INTEGER\"}],\"rows\":[{\"metricValues\":[{\"value\":\"57\"}]}],\"rowCount\":1}".utf8)
    #expect(try GoogleAnalyticsAPI.total(total) == 57)
    // Nobody active: the API omits rows.
    #expect(try GoogleAnalyticsAPI.total(Data("{\"metricHeaders\":[{\"name\":\"activeUsers\"}],\"kind\":\"analyticsData#runRealtimeReport\"}".utf8)) == 0)
    let minutes = Data("""
    {"rows":[{"dimensionValues":[{"value":"00"}],"metricValues":[{"value":"4"}]},
             {"dimensionValues":[{"value":"29"}],"metricValues":[{"value":"9"}]},
             {"dimensionValues":[{"value":"03"}],"metricValues":[{"value":"2"}]},
             {"dimensionValues":[{"value":"45"}],"metricValues":[{"value":"7"}]}]}
    """.utf8)
    let perMinute = try GoogleAnalyticsAPI.perMinute(minutes)
    #expect(perMinute.count == 30)
    #expect(perMinute[29] == 4 && perMinute[0] == 9 && perMinute[26] == 2 && perMinute.reduce(0, +) == 15)
    #expect(throws: MetricsFailure.invalidResponse) { try GoogleAnalyticsAPI.total(Data("<html>".utf8)) }
    #expect(throws: MetricsFailure.invalidResponse) {
        try GoogleAnalyticsAPI.total(Data("{\"rows\":[{\"metricValues\":[{\"value\":\"many\"}]}]}".utf8))
    }
}

// MARK: - Railway

private func railwayJSON(projects: [(id: String, name: String, environments: [(String, String)],
                                     services: [(id: String, name: String, instances: [(env: String, deployment: String?, status: String?, at: String?)])])],
                         single: Bool = false) -> Data {
    func project(_ p: (id: String, name: String, environments: [(String, String)],
                       services: [(id: String, name: String, instances: [(env: String, deployment: String?, status: String?, at: String?)])])) -> String {
        let environments = p.environments.map { "{\"node\":{\"id\":\"\($0.0)\",\"name\":\"\($0.1)\"}}" }.joined(separator: ",")
        let services = p.services.map { service in
            let instances = service.instances.map { instance -> String in
                let deployment = instance.deployment.map { id in
                    "{\"id\":\"\(id)\",\"status\":\"\(instance.status ?? "")\",\"createdAt\":\"\(instance.at ?? "")\"}"
                } ?? "null"
                return "{\"node\":{\"environmentId\":\"\(instance.env)\",\"latestDeployment\":\(deployment)}}"
            }.joined(separator: ",")
            return "{\"node\":{\"id\":\"\(service.id)\",\"name\":\"\(service.name)\",\"serviceInstances\":{\"edges\":[\(instances)]}}}"
        }.joined(separator: ",")
        return "{\"id\":\"\(p.id)\",\"name\":\"\(p.name)\",\"environments\":{\"edges\":[\(environments)]},\"services\":{\"edges\":[\(services)]}}"
    }
    if single, let first = projects.first { return Data("{\"data\":{\"project\":\(project(first))}}".utf8) }
    let edges = projects.map { "{\"node\":\(project($0))}" }.joined(separator: ",")
    return Data("{\"data\":{\"projects\":{\"edges\":[\(edges)]}}}".utf8)
}

@Test func railwayRequestsFollowTheDocumentedShape() throws {
    let token = "0f1e2d3c-4b5a-6978-8a9b-acbdcedf0011"
    let account = try #require(RailwayAPI.request(query: RailwayAPI.projectsQuery, token: token, kind: .account))
    #expect(account.url?.absoluteString == "https://backboard.railway.com/graphql/v2")
    #expect(account.httpMethod == "POST")
    #expect(account.value(forHTTPHeaderField: "Authorization") == "Bearer " + token)
    #expect(account.value(forHTTPHeaderField: "Project-Access-Token") == nil)
    let body = try json(account)
    #expect(body["query"] as? String == RailwayAPI.projectsQuery)
    #expect(body["variables"] == nil)
    #expect(RailwayAPI.projectsQuery.hasPrefix("query NovaProjects { projects { edges { node { id name"))
    #expect(RailwayAPI.projectQuery.contains("latestDeployment { id status createdAt }"))

    let project = try #require(RailwayAPI.projectRequest(id: "7c1a2b3d-0000-4000-8000-123456789abc", token: token, kind: .project))
    #expect(project.value(forHTTPHeaderField: "Project-Access-Token") == token)
    #expect(project.value(forHTTPHeaderField: "Authorization") == nil)
    let projectBody = try json(project)
    #expect(projectBody["query"] as? String == RailwayAPI.projectQuery)
    #expect((projectBody["variables"] as? [String: String]) == ["id": "7c1a2b3d-0000-4000-8000-123456789abc"])
    #expect(RailwayAPI.projectRequest(id: "a\"}{", token: token, kind: .account) == nil)
    #expect(RailwayAPI.request(query: RailwayAPI.projectsQuery, token: "short", kind: .account) == nil)
}

@Test func railwayResponsesParseWithEnvironmentsAndErrors() throws {
    let data = railwayJSON(projects: [
        (id: "p1", name: "shop", environments: [("e1", "production"), ("e2", "staging")], services: [
            (id: "s1", name: "api", instances: [(env: "e1", deployment: "d1", status: "SUCCESS", at: "2026-10-19T08:00:00.123Z"),
                                                 (env: "e2", deployment: "d2", status: "BUILDING", at: "2026-10-19T08:05:00Z")]),
            (id: "s2", name: "worker", instances: [(env: "e1", deployment: nil, status: nil, at: nil)])
        ]),
        (id: "p2", name: "blog", environments: [("e3", "production")], services: [
            (id: "s3", name: "web", instances: [(env: "e3", deployment: "d3", status: "CRASHED", at: "2026-10-18T22:00:00Z")])
        ])
    ])
    let snapshot = try RailwayAPI.decodeSnapshot(data, fetchedAt: now)
    #expect(snapshot.projectCount == 2 && snapshot.services.count == 4)
    let api = try #require(snapshot.services.first { $0.id == "s1:e1" })
    #expect(api.status == .success && api.deploymentID == "d1" && api.environmentName == "production" && api.projectName == "shop")
    #expect(abs((api.createdAt?.timeIntervalSince1970 ?? 0) - 1_792_396_800.123) < 0.001)
    #expect(snapshot.services.first { $0.id == "s2:e1" }?.status == nil)
    // One environment: no environment label.
    #expect(snapshot.services.first { $0.id == "s3:e3" }?.environmentName == nil)
    #expect(snapshot.displayOrder.map(\.id) == ["s3:e3", "s1:e2", "s1:e1", "s2:e1"])

    // A project token's environment filters instances; the single-project query decodes the same way.
    let single = railwayJSON(projects: [(id: "p1", name: "shop", environments: [("e1", "production"), ("e2", "staging")], services: [
        (id: "s1", name: "api", instances: [(env: "e1", deployment: "d1", status: "SUCCESS", at: nil),
                                             (env: "e2", deployment: "d2", status: "FAILED", at: nil)])])], single: true)
    let filtered = try RailwayAPI.decodeSnapshot(single, environmentID: "e2", fetchedAt: now)
    #expect(filtered.services.map(\.id) == ["s1:e2"] && filtered.services.first?.environmentName == nil)

    let token = try RailwayAPI.decodeProjectToken(Data("{\"data\":{\"projectToken\":{\"projectId\":\"p-1\",\"environmentId\":\"e2\"}}}".utf8))
    #expect(token.projectID == "p-1" && token.environmentID == "e2")

    #expect(throws: MetricsFailure.invalidKey) {
        try RailwayAPI.decodeSnapshot(Data("{\"errors\":[{\"message\":\"Not Authorized\"}],\"data\":null}".utf8), fetchedAt: now)
    }
    #expect(throws: MetricsFailure.notFound) {
        try RailwayAPI.decodeSnapshot(Data("{\"errors\":[{\"message\":\"Project not found\"}]}".utf8), fetchedAt: now)
    }
    #expect(throws: MetricsFailure.notFound) { try RailwayAPI.decodeSnapshot(Data("{\"data\":{\"project\":null}}".utf8), fetchedAt: now) }
    #expect(throws: MetricsFailure.invalidResponse) { try RailwayAPI.decodeSnapshot(Data("<html>".utf8), fetchedAt: now) }
}

@Test func deployStatusesMapToPhases() {
    #expect(DeployStatus(raw: "SUCCESS").phase == .live)
    for raw in ["BUILDING", "DEPLOYING", "INITIALIZING", "QUEUED", "WAITING"] { #expect(DeployStatus(raw: raw).phase == .inProgress) }
    #expect(DeployStatus(raw: "FAILED").phase == .failed && DeployStatus(raw: "CRASHED").phase == .failed)
    for raw in ["REMOVED", "SLEEPING", "SKIPPED"] { #expect(DeployStatus(raw: raw).phase == .idle) }
    #expect(DeployStatus(raw: "NEEDS_APPROVAL") == .other("NEEDS_APPROVAL"))
    #expect(DeployStatus(raw: "NEEDS_APPROVAL").phase == .unknown && DeployStatus(raw: "NEEDS_APPROVAL").key == "unknown")
    #expect(DeployStatus(raw: "success") == .success)
}

@Test func deployChangesAnnounceFailuresAndFinishesOnly() {
    func service(_ id: String, _ deployment: String?, _ status: DeployStatus?) -> DeployService {
        DeployService(projectID: "p", projectName: "shop", serviceID: id, serviceName: id, environmentID: "e",
                      deploymentID: deployment, status: status)
    }
    func snapshot(_ services: [DeployService]) -> DeploySnapshot { DeploySnapshot(services: services, projectCount: 1, fetchedAt: now) }
    let before = snapshot([service("api", "d1", .building), service("web", "d5", .success), service("job", "d7", .success),
                           service("cron", "d9", .failed)])
    #expect(DeployChangeDetector.events(previous: nil, current: before).isEmpty)
    #expect(DeployChangeDetector.events(previous: before, current: before).isEmpty)
    let after = snapshot([service("api", "d1", .success),     // finished
                          service("web", "d6", .failed),      // new deployment failed
                          service("job", "d7", .crashed),     // live deployment crashed
                          service("cron", "d9", .failed),     // still the same failure
                          service("new", "d0", .failed)])     // first seen
    let events = DeployChangeDetector.events(previous: before, current: after)
    #expect(events.map(\.kind) == [.failed, .failed, .finished])
    #expect(events.map(\.service.serviceName) == ["web", "job", "api"])
    // A new deployment already live between two reads finished; one still building did not.
    let redeployed = snapshot([service("web", "d8", .success), service("api", "d2", .deploying)])
    let more = DeployChangeDetector.events(previous: snapshot([service("web", "d6", .failed), service("api", "d1", .success)]),
                                           current: redeployed)
    #expect(more.map(\.kind) == [.finished] && more.first?.service.serviceName == "web")
    // A live deployment that stays live is not an event; a service with no deployment never is.
    #expect(DeployChangeDetector.events(previous: snapshot([service("x", nil, nil)]), current: snapshot([service("x", nil, nil)])).isEmpty)
}

// MARK: - Settings

@Test func newProvidersAreOffAndSettingsRoundTrip() throws {
    let legacy = try JSONDecoder().decode(MetricsSettings.self, from: Data(
        "{\"providers\":{\"adapty\":{\"enabled\":true}},\"newSaleMoments\":true,\"range\":\"week\"}".utf8))
    #expect(!legacy[.googleAnalytics].enabled && !legacy[.railway].enabled)
    #expect(legacy.analyticsBreakdown == .pages && legacy.railwayTokenKind == .account && !legacy.deployMoments)
    #expect(legacy.momentsEnabled(for: .adapty) && !legacy.momentsEnabled(for: .railway) && !legacy.momentsEnabled(for: .googleAnalytics))
    var settings = MetricsSettings(analyticsBreakdown: .countries, railwayTokenKind: .project, deployMoments: true)
    settings[.googleAnalytics] = MetricsProviderSettings(enabled: true, projectID: "123456789")
    settings[.railway] = MetricsProviderSettings(enabled: true)
    #expect(try JSONDecoder().decode(MetricsSettings.self, from: JSONEncoder().encode(settings)) == settings)
    let odd = try JSONDecoder().decode(MetricsSettings.self, from: Data(
        "{\"analyticsBreakdown\":\"cities\",\"railwayTokenKind\":\"team\",\"deployMoments\":\"yes\"}".utf8))
    #expect(odd == MetricsSettings())

    #expect(MetricsProviderKind.googleAnalytics.needsProjectID && !MetricsProviderKind.railway.needsProjectID)
    #expect(MetricsCredentialValidation.projectIDSatisfied("", for: .railway))
    #expect(MetricsCredentialValidation.projectIDSatisfied("7c1a2b3d-0000-4000-8000-123456789abc", for: .railway))
    #expect(!MetricsCredentialValidation.projectIDSatisfied("../x", for: .railway))
    #expect(!MetricsCredentialValidation.projectIDSatisfied("", for: .googleAnalytics))
    #expect(MetricsCredentialValidation.projectIDSatisfied("123456789", for: .googleAnalytics))
    #expect(MetricsCredentialValidation.projectIDSatisfied("", for: .adapty))
    #expect(MetricsCredentialValidation.isValidKey("0f1e2d3c-4b5a-6978-8a9b-acbdcedf0011", for: .railway))
    #expect(!MetricsCredentialValidation.isValidKey("short", for: .railway))
    #expect(MetricsSchedule.visibleInterval(for: .railway) == 60 && MetricsSchedule.visibleInterval(for: .googleAnalytics) == 300)
    #expect(MetricsSchedule.backgroundInterval(for: .googleAnalytics) == nil)
    #expect(MetricsSchedule.backgroundInterval(for: .railway) == 300 && MetricsSchedule.backgroundInterval(for: .revenueCat) == 900)
}

@Test func railwayAccountReadsPersonalAndWorkspaceProjectsInOneRequest() throws {
    let token = "0f1e2d3c-4b5a-6978-8a9b-acbdcedf0011"
    // Docs: `query { me { workspaces { id name } } }` (account tokens only).
    #expect(RailwayAPI.workspacesQuery == "query NovaWorkspaces { me { workspaces { id name } } }")
    let ids = try RailwayAPI.decodeWorkspaces(Data("""
    {"data":{"me":{"workspaces":[{"id":"ws-1","name":"Acme"},{"id":"ws-2","name":"Side"},{"id":"ws-1","name":"Acme"},
    {"id":"bad\\"id","name":"x"},{"id":"ws-3"},{"id":"ws-4"},{"id":"ws-5"},{"id":"ws-6"}]}}}
    """.utf8))
    #expect(ids == ["ws-1", "ws-2", "ws-3", "ws-4", "ws-5"])
    // A workspace or project token is refused `me`.
    #expect(throws: MetricsFailure.invalidKey) {
        try RailwayAPI.decodeWorkspaces(Data("{\"errors\":[{\"message\":\"Not Authorized\"}],\"data\":null}".utf8))
    }

    // No workspaces: the plain personal query.
    let personal = try #require(RailwayAPI.accountProjectsRequest(workspaceIDs: [], token: token))
    #expect(try json(personal)["query"] as? String == RailwayAPI.projectsQuery)

    // Docs: `projects(workspaceId: $workspaceId) { edges { node { … } } }`, aliased per workspace.
    let request = try #require(RailwayAPI.accountProjectsRequest(workspaceIDs: ["ws-1", "ws-2"], token: token))
    let body = try json(request)
    let query = try #require(body["query"] as? String)
    #expect(query.hasPrefix("query NovaAccountProjects($w0: String!, $w1: String!) { projects { edges { node { id name"))
    #expect(query.contains(" w0: projects(workspaceId: $w0) { edges { node { id name"))
    #expect(query.contains(" w1: projects(workspaceId: $w1) { edges { node { id name"))
    #expect((body["variables"] as? [String: String]) == ["w0": "ws-1", "w1": "ws-2"])
    #expect(RailwayAPI.accountProjectsQuery(workspaceCount: 9).components(separatedBy: "projects(workspaceId:").count - 1
            == RailwayAPI.maximumWorkspaces)

    // Personal and workspace lists merge; a project in both appears once; a refused workspace is partial, not a failure.
    let response = Data("""
    {"data":{
      "projects":{"edges":[{"node":{"id":"p1","name":"mine","services":{"edges":[{"node":{"id":"s1","name":"api","serviceInstances":{"edges":[{"node":{"environmentId":"e1","latestDeployment":{"id":"d1","status":"SUCCESS","createdAt":"2026-10-19T08:00:00Z"}}}]}}}]}}}]},
      "w0":{"edges":[{"node":{"id":"p2","name":"team","services":{"edges":[{"node":{"id":"s2","name":"web","serviceInstances":{"edges":[{"node":{"environmentId":"e2","latestDeployment":{"id":"d2","status":"FAILED","createdAt":"2026-10-19T09:00:00Z"}}}]}}}]}}},
                     {"node":{"id":"p1","name":"mine","services":{"edges":[]}}}]},
      "w1":null},
     "errors":[{"message":"Not Authorized","path":["w1"]}]}
    """.utf8)
    let result = try RailwayAPI.decodeSnapshotReportingErrors(response, fetchedAt: now)
    #expect(result.partial)
    #expect(result.snapshot.projectCount == 2)
    #expect(Set(result.snapshot.services.map(\.id)) == ["s1:e1", "s2:e2"])
    #expect(result.snapshot.displayOrder.first?.serviceName == "web")
    #expect(try RailwayAPI.decodeSnapshotReportingErrors(railwayJSON(projects: []), fetchedAt: now).partial == false)
}

@Test func googleTokenRefusalsSeparateClockSkewFromABadKey() {
    let skew = Data("""
    {"error":"invalid_grant","error_description":"Invalid JWT: Token must be a short-lived token (60 minutes) and in a reasonable timeframe. Check your iat and exp values in the JWT claim."}
    """.utf8)
    let badKey = Data("{\"error\":\"invalid_grant\",\"error_description\":\"Invalid JWT Signature.\"}".utf8)
    #expect(GoogleJWT.tokenFailure(status: 400, body: skew, serverDate: nil, now: now) == .clockSkew)
    #expect(GoogleJWT.tokenFailure(status: 400, body: badKey, serverDate: nil, now: now) == .invalidKey)
    #expect(GoogleJWT.tokenFailure(status: 401, body: Data("{}".utf8), serverDate: now, now: now) == .invalidKey)
    // The response's Date header far from the Mac's clock is skew even when the description says little.
    #expect(GoogleJWT.tokenFailure(status: 400, body: badKey, serverDate: now.addingTimeInterval(-3_600), now: now) == .clockSkew)
    #expect(GoogleJWT.tokenFailure(status: 500, body: skew, serverDate: nil, now: now) == .server)
    #expect(GoogleJWT.tokenFailure(status: 403, body: badKey, serverDate: nil, now: now) == .forbidden)
    #expect(GoogleJWT.httpDate("Mon, 19 Oct 2026 08:00:00 GMT") == Date(timeIntervalSince1970: 1_792_396_800))
    #expect(GoogleJWT.httpDate("yesterday") == nil)
}
