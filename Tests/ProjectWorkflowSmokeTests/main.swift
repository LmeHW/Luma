import Foundation

final class WorkflowProtocol: URLProtocol, @unchecked Sendable {
    static let projectID = "project-a"
    static var calls: [(String, String, [String: Any])] = []
    static var failPatch = false
    static var holdQuery = false
    static var held: (() -> Void)?
    static var tasks: [[String: Any]] = [task("task-a", title: "First action")]
    static func task(_ id: String, title: String, date: String? = nil) -> [String: Any] {
        ["id": id, "properties": ["Name": ["title": [["plain_text": title]]], "Done": ["checkbox": false], "Date": ["date": date.map { ["start": $0] } as Any? ?? NSNull()], "Project": ["relation": [["id": projectID]]]]]
    }
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        var data = request.httpBody ?? Data()
        if data.isEmpty, let stream = request.httpBodyStream {
            stream.open(); defer { stream.close() }; var bytes = [UInt8](repeating: 0, count: 4096)
            while stream.hasBytesAvailable { let n = stream.read(&bytes, maxLength: bytes.count); if n <= 0 { break }; data.append(contentsOf: bytes.prefix(n)) }
        }
        let body = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] ?? [:]
        let path = request.url!.path; let method = request.httpMethod!
        Self.calls.append((method, path, body))
        var result: [String: Any] = [:]; var status = 200
        if path.hasSuffix("/data_sources/00000000-0000-4000-8000-000000000001") {
            result = ["properties": ["Project": ["type": "relation", "relation": ["database_id": "00000000-0000-4000-8000-000000000003"]]]]
        } else if path.hasSuffix("/query") {
            result = ["results": path.contains("00000000-0000-4000-8000-000000000002") ? [["id": Self.projectID, "properties": ["Name": ["title": [["plain_text": "Long project"]]], "Progress Bar": ["rollup": ["number": 0.25]]]]] : (path.contains("00000000-0000-4000-8000-000000000004") ? [] : Self.tasks), "has_more": false]
        } else if path.hasSuffix("/pages") && method == "POST" {
            let props = body["properties"] as! [String: Any]
            let name = props["Name"] as? [String: Any] ?? [:]
            let texts = name["title"] as? [[String: Any]] ?? []
            let text = texts.first?["text"] as? [String: Any] ?? [:]
            let title = text["content"] as? String ?? ""
            if props["Done"] != nil {
                result = Self.task("task-new", title: title); Self.tasks.append(result)
            } else { result = ["id": "project-new", "properties": ["Name": ["title": [["plain_text": title]]], "Date": props["Date"] ?? ["date": NSNull()]]] }
        } else if method == "GET" { result = Self.tasks.first { $0["id"] as? String == request.url!.lastPathComponent } ?? [:] }
        else if method == "PATCH" {
            if Self.failPatch { status = 400; result = ["message": "fixture failure"]; Self.failPatch = false }
            else if let index = Self.tasks.firstIndex(where: { $0["id"] as? String == request.url!.lastPathComponent }) {
                var props = Self.tasks[index]["properties"] as! [String: Any]
                for (key, value) in body["properties"] as! [String: Any] { props[key] = value }
                Self.tasks[index]["properties"] = props; result = Self.tasks[index]
            } else {
                let props = body["properties"] as! [String: Any]
                let name = props["Name"] as? [String: Any] ?? [:]
                let texts = name["title"] as? [[String: Any]] ?? []
                let text = texts.first?["text"] as? [String: Any] ?? [:]
                let title = text["content"] as? String ?? ""
                result = ["id": Self.projectID, "properties": ["Name": ["title": [["plain_text": title]]]]]
            }
        }
        let output = try! JSONSerialization.data(withJSONObject: result)
        let respond = { [self] in
            client?.urlProtocol(self, didReceive: HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: nil, headerFields: nil)!, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: output); client?.urlProtocolDidFinishLoading(self)
        }
        if Self.holdQuery && path.hasSuffix("/query") { Self.holdQuery = false; Self.held = respond } else { respond() }
    }
    override func stopLoading() {}
}
struct WorkflowToken: TokenStore {
    func save(token: String) throws {}
    func loadToken() throws -> String? { "fixture-only" }
    func deleteToken() {}
}
@main struct WorkflowSmoke {
    @MainActor static func main() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let config = URLSessionConfiguration.ephemeral; config.protocolClasses = [WorkflowProtocol.self]
        let client = NotionClient(session: URLSession(configuration: config))
        let service = LifeOSService(client: client, tokens: WorkflowToken())
        let model = LifeOSModel(service: service, baseURL: root.appendingPathComponent("model"), startBackground: false)
        await model.refresh()
        precondition(WorkflowProtocol.calls.filter { $0.1.hasSuffix("/query") }.count == 2, "Periodic refresh must not scan all Tasks")
        WorkflowProtocol.holdQuery = true
        let first = Task { await model.loadProjectActions(WorkflowProtocol.projectID) }
        for _ in 0..<10000 { if WorkflowProtocol.held != nil { break }; await Task.yield() }
        precondition(WorkflowProtocol.held != nil)
        let second = Task { await model.loadProjectActions(WorkflowProtocol.projectID) }
        await Task.yield()
        WorkflowProtocol.held?(); WorkflowProtocol.held = nil
        await first.value; await second.value
        let initialCount = WorkflowProtocol.calls.count
        await model.loadProjectActions(WorkflowProtocol.projectID)
        precondition(WorkflowProtocol.calls.count == initialCount, "Fresh cached reopen makes zero requests")
        precondition(WorkflowProtocol.calls.filter { $0.1.hasSuffix("/data_sources/00000000-0000-4000-8000-000000000001") }.count == 1)
        let created = await model.createAction(title: "A small step", projectID: WorkflowProtocol.projectID)
        precondition(created && WorkflowProtocol.calls.count == initialCount+1, "Create must use response, no full refresh")
        precondition(model.projectActions[WorkflowProtocol.projectID]?.contains { $0.title == "A small step" } == true)
        let settings = try SettingsStore(baseURL: root.appendingPathComponent("core"))
        try await settings.save(AppSettings(tasksDatabaseID: "fixture", journalDatabaseID: "fixture", lastValidatedAt: Date()))
        let cache = try SQLiteCache(baseURL: root.appendingPathComponent("core"))
        let repository = NotionRepository(tokenStore: WorkflowToken(), settingsStore: settings, cache: cache, notionClient: client)
        let vm = TodoListViewModel(repository: repository, hasPriorityField: false, openURL: { _ in }, frequencyStore: TaskNameFrequencyStore(baseURL: root.appendingPathComponent("core")))
        var callbacks = 0
        model.onProjectTaskScheduled = { row in callbacks += 1; await vm.acceptScheduledProjectTask(row) }
        let row = model.projectActions[WorkflowProtocol.projectID]!.first { $0.id == "task-a" }!
        let beforeSchedule = WorkflowProtocol.calls.count
        await model.scheduleToday(row, projectID: WorkflowProtocol.projectID)
        precondition(WorkflowProtocol.calls.count == beforeSchedule+2 && callbacks == 1, "Schedule only GET+PATCH, no full reload")
        precondition(vm.tasks.first?.relatedPageIDs == [WorkflowProtocol.projectID])
        let cachedScheduled = try cache.task(id: row.id)
        precondition(cachedScheduled?.relatedPageIDs == [WorkflowProtocol.projectID])
        precondition(model.projectNames(for: [WorkflowProtocol.projectID]) == ["Long project"])
        let restored = LifeOSModel(service: service, baseURL: root.appendingPathComponent("model"), startBackground: false)
        let beforeRestore = WorkflowProtocol.calls.count
        await restored.loadProjectActions(WorkflowProtocol.projectID)
        precondition(WorkflowProtocol.calls.count == beforeRestore && restored.projectActions[WorkflowProtocol.projectID]?.count == 2)
        let other = model.projectActions[WorkflowProtocol.projectID]!.first { $0.id == "task-new" }!
        WorkflowProtocol.failPatch = true
        await model.scheduleToday(other, projectID: WorkflowProtocol.projectID)
        precondition(model.projectActions[WorkflowProtocol.projectID]!.first { $0.id == other.id }!.date.isEmpty, "Failed schedule rolls back")
        precondition(callbacks == 1 && model.projectError != nil)
        let original = LifeRow(id: WorkflowProtocol.projectID, title: "Old title", date: "2026-01-01", end: "2027-02-01", value: 0.25)
        let saved = await model.saveProject(original: original, title: "Renamed project", date: nil, end: nil, writeDate: false)
        precondition(saved)
        let rename = WorkflowProtocol.calls.last!.2["properties"] as! [String: Any]
        precondition(Set(rename.keys) == ["Name"], "Rename must preserve dates/rollup/relations")
        precondition(model.projects.first { $0.id == original.id }?.end == original.end)
        let newProject = await model.saveProject(original: nil, title: "New project", date: "2027-03-01", end: nil, writeDate: true)
        precondition(newProject && model.projects.contains { $0.title == "New project" })
        let newProperties = WorkflowProtocol.calls.last!.2["properties"] as! [String: Any]
        precondition(Set(newProperties.keys) == Set(["Name", "Date"]))
        let remote = try await client.queryTasks(on: Date(), databaseID: "fixture", fields: TaskDatabaseFieldMapping(title: "Name", date: "Date", done: "Done", priority: nil), token: "fixture")
        precondition(remote.first?.relatedPageIDs == [WorkflowProtocol.projectID], "Normal daily sync decodes relations")
        precondition(!WorkflowProtocol.calls.contains { $0.0 == "PATCH" && $0.1.contains("data_sources") })
        print("PASS: cached/deduplicated loading, one-request creation, two-request scheduling, immediate today/cache/badges, persisted cache, failure rollback, project CRUD preservation, relation decoding; no schema writes")
    }
}
