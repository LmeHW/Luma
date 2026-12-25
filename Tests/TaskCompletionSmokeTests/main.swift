import Foundation

final class CompletionProtocol: URLProtocol, @unchecked Sendable {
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
        let body = try! JSONSerialization.jsonObject(with: data) as! [String: Any]
        let properties = body["properties"] as! [String: Any]
        let done = properties["Done"] as! [String: Any]
        Self.values.append(done["checkbox"] as! Bool)
        let status = Self.nextStatus; Self.nextStatus = 200
        let complete = { [self] in
            let response = HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: nil, headerFields: nil)!
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            let json = status == 200 ? #"{"id":"task","properties":{}}"# : #"{"message":"temporary failure"}"#
            client?.urlProtocol(self, didLoad: Data(json.utf8)); client?.urlProtocolDidFinishLoading(self)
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
        let capture = MiniCapture(folder: root)
        capture.receive(" https://example.com/abc ", todo: false, model: vm)
        let reopened = MiniCapture(folder: root)
        precondition(reopened.notes.first?.text == "https://example.com/abc")
        reopened.receive(String(repeating: "a", count: 2001), todo: true, model: vm)
        precondition(reopened.notes.count == 2 && vm.pendingTask == nil)
        reopened.remove(reopened.notes[0])
        precondition(MiniCapture(folder: root).notes.count == 1)
        print("PASS memo persistence, long text fallback, removal")
        var task = TaskItem(id: "task", title: "fixture", isDone: true, priority: nil, date: Date(), url: nil, syncStatus: .synced)
        try cache.upsert(task); vm.tasks = [task]
        await vm.toggleTask(task)
        precondition(vm.tasks.first?.isDone == false && CompletionProtocol.values == [false], "Completed tasks must reopen")
        precondition(vm.completingTaskIDs.isEmpty)
        for failFirst in [false, true] {
            task.isDone = false; try cache.upsert(task); vm.tasks = [task]
            CompletionProtocol.values = []; CompletionProtocol.holdNext = true
            CompletionProtocol.nextStatus = failFirst ? 503 : 200
            let captured = task
            let first = Task { await vm.toggleTask(captured) }
            for _ in 0..<10000 {
                if CompletionProtocol.held != nil { break }
                await Task.yield()
            }
            precondition(CompletionProtocol.held != nil, "First write should be held")
            await vm.toggleTask(captured)
            precondition(vm.tasks.first?.isDone == false, "Undo must update immediately while completion syncs")
            let release = CompletionProtocol.held!; CompletionProtocol.held = nil; release()
            await first.value
            precondition(CompletionProtocol.values == [true, false], "Last click must reach Notion even after earlier failure")
            precondition(vm.tasks.first?.isDone == false && vm.tasks.first?.syncStatus == .synced)
            let cached = try cache.task(id: "task")
            precondition(cached?.isDone == false)
            precondition(vm.completingTaskIDs.isEmpty && vm.completionCelebration == nil)
        }
        print("PASS: reopen completed task, immediate undo during sync, stale row capture, failed-first-write recovery, final cache state and no false celebration")
    }
}
