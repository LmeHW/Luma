import Foundation

final class PriorityProtocol: URLProtocol, @unchecked Sendable {
    static var values: [String] = []
    static var holdNext = false
    static var held: (() -> Void)?
    static var nextStatus = 200
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        var data = request.httpBody ?? Data()
        if data.isEmpty, let stream = request.httpBodyStream {
            stream.open(); defer { stream.close() }
            var bytes = [UInt8](repeating: 0, count: 4096)
            while stream.hasBytesAvailable {
                let count = stream.read(&bytes, maxLength: bytes.count)
                if count <= 0 { break }; data.append(contentsOf: bytes.prefix(count))
            }
        }
        let body = try! JSONSerialization.jsonObject(with: data) as! [String: Any]
        let properties = body["properties"] as! [String: Any]
        let priority = properties["Priority"] as! [String: Any]
        let value = (priority["select"] as? [String: String])?["name"] ?? "clear"
        precondition(priority["select"] != nil)
        Self.values.append(value)
        let output = try! JSONSerialization.data(withJSONObject: ["id":"task", "properties":["Name":["title":[["plain_text":"fixture"]]], "Priority":priority]])
        let status = Self.nextStatus; Self.nextStatus = 200
        let complete = { [self] in
            let response = HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: nil, headerFields: nil)!
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            let json = status == 200 ? #"{"id":"task","properties":{}}"# : #"{"message":"temporary failure"}"#
            client?.urlProtocol(self, didLoad: status == 200 ? output : Data(json.utf8)); client?.urlProtocolDidFinishLoading(self)
        }
        if Self.holdNext { Self.holdNext = false; Self.held = complete } else { complete() }
    }
    override func stopLoading() {}
}
struct PriorityToken: TokenStore {
    func save(token: String) throws {}
    func loadToken() throws -> String? { "fixture-only" }
    func deleteToken() {}
}
@main struct PrioritySmokeTests {
    @MainActor static func main() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let settings = try SettingsStore(baseURL: root)
        try await settings.save(AppSettings(tasksDatabaseID: "fixture", journalDatabaseID: "fixture", lastValidatedAt: Date(), tasksFieldMapping: .init(title: "Name", date: "Date", done: "Done", priority: "Priority", priorityOptions: [.init(name: "High", color: .red), .init(name: "Low", color: .green)])))
        let cache = try SQLiteCache(baseURL: root)
        let config = URLSessionConfiguration.ephemeral; config.protocolClasses = [PriorityProtocol.self]
        let repository = NotionRepository(tokenStore: PriorityToken(), settingsStore: settings, cache: cache, notionClient: NotionClient(session: URLSession(configuration: config)))
        try cache.upsert(TaskItem(id:"task", title:"fixture", isDone:false, priority:nil, date:Date(), url:nil, syncStatus:.synced))
        for last: String? in ["Low", nil] {
            PriorityProtocol.values = []
            PriorityProtocol.held = nil
            PriorityProtocol.holdNext = true
            _ = try await repository.saveTaskTitleLocally(id:"task", title:"fixture", priority:"High", estimatedMinutes:nil)
            let first = Task { await repository.drainPendingMutations() }
            for _ in 0..<10000 {
                if PriorityProtocol.held != nil { break }
                await Task.yield()
            }
            precondition(PriorityProtocol.held != nil)
            _ = try await repository.saveTaskTitleLocally(id:"task", title:"fixture", priority:last, estimatedMinutes:nil)
            let second = Task { await repository.drainPendingMutations() }
            await Task.yield()
            PriorityProtocol.held?()
            _ = await first.value
            _ = await second.value
            let row = try cache.task(id:"task")
            precondition(row?.priority == last && row?.syncStatus == .synced)
            precondition(PriorityProtocol.values == ["High", last ?? "clear"])
        }
        print("PASS: delayed high priority response followed by switch or clear, final cache and PATCH")
    }
}
