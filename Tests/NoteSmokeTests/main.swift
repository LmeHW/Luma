import Foundation

final class CompletionProtocol: URLProtocol, @unchecked Sendable {
    static var remote = "<ul>\n<li></li>\n</ul>"
    static var values: [Bool] = []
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
        if !data.isEmpty {
            let body = try! JSONSerialization.jsonObject(with: data) as! [String: Any]
            let update = body["update_content"] as! [String: Any]
            let patch = (update["content_updates"] as! [[String:String]])[0]
            precondition(patch["old_str"] == Self.remote)
            Self.remote = patch["new_str"]!
            Self.values.append(true)
        }
        let reply = try! JSONSerialization.data(withJSONObject: ["markdown": Self.remote])
        let status = Self.nextStatus; Self.nextStatus = 200
        let complete = { [self] in
            let response = HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: nil, headerFields: nil)!
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: reply); client?.urlProtocolDidFinishLoading(self)
        }
        if Self.holdNext { Self.holdNext = false; Self.held = complete } else { complete() }
    }
    override func stopLoading() {}
}
struct CompletionToken: TokenStore {
    func save(token: String) throws {}
    func loadToken() throws -> String? { "fixture-only" }
    func deleteToken() {}
}
@main struct CompletionSmokeTests {
    @MainActor static func main() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let settings = try SettingsStore(baseURL: root)
        try await settings.save(AppSettings(tasksDatabaseID: "fixture", journalDatabaseID: "fixture", lastValidatedAt: Date()))
        let cache = try SQLiteCache(baseURL: root)
        let config = URLSessionConfiguration.ephemeral; config.protocolClasses = [CompletionProtocol.self]
        let repository = NotionRepository(tokenStore: CompletionToken(), settingsStore: settings, cache: cache, notionClient: NotionClient(session: URLSession(configuration: config)))
        let vm = TodoListViewModel(repository: repository, hasPriorityField: false, openURL: { _ in }, frequencyStore: TaskNameFrequencyStore(baseURL: root))
        let task = TaskItem(id: "task", title: "fixture", isDone: true, priority: nil, date: Date(), url: nil, syncStatus: .synced)
        try cache.upsert(task); vm.tasks = [task]
        try await repository.saveTaskMarkdownLocally(id:"task", markdown:"draft")
        let result = await repository.drainPendingMutations()
        precondition(result.replayed == 1 && CompletionProtocol.remote == "draft")
        CompletionProtocol.holdNext = true
        let stale = Task { try await repository.fetchTaskMarkdown(id:"task") }
        while CompletionProtocol.held == nil { try await Task.sleep(for:.milliseconds(2)) }
        try await repository.saveTaskMarkdownLocally(id:"task", markdown:"new")
        _ = await repository.drainPendingMutations()
        CompletionProtocol.held?()
        let read = try await stale.value
        precondition(read == "new")
        vm.beginEditing(task)
        while vm.isLoadingMarkdown { await Task.yield() }
        precondition(vm.editingMarkdown == "new")
        vm.editingMarkdown = "intermediate"
        _ = await vm.performAutoSave()
        await vm.closeEditingAndFlush(latestMarkdown:"new")
        _ = await repository.drainPendingMutations()
        vm.beginEditing(task)
        while vm.isLoadingMarkdown { await Task.yield() }
        precondition(vm.editingMarkdown == "new" && CompletionProtocol.remote == "new")
        try await repository.saveTaskMarkdownLocally(id:"other",markdown:"private draft")
        CompletionProtocol.remote = "<ul><li>cloud text</li></ul>"
        let conflict = await repository.drainPendingMutations()
        let saved = try cache.cachedTaskMarkdown(taskID:"other")
        precondition(conflict.stopReason != nil && saved?.localMarkdown == "private draft" && saved?.syncStatus == .failed)
        print("PASS empty list recovery, delayed GET, immediate close and reopen, revert, conflict protection")
    }
}
