import Foundation

final class FixtureProtocol: URLProtocol, @unchecked Sendable {
    static var responses: [(Int, String)] = []
    static var requests: [URLRequest] = []
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        Self.requests.append(request)
        guard !Self.responses.isEmpty else { fatalError("Unexpected API request") }
        let (status,json)=Self.responses.removeFirst()
        let response=HTTPURLResponse(url:request.url!,statusCode:status,httpVersion:nil,headerFields:["Content-Type":"application/json","Retry-After":"1"])!
        client?.urlProtocol(self,didReceive:response,cacheStoragePolicy:.notAllowed)
        client?.urlProtocol(self,didLoad:Data(json.utf8)); client?.urlProtocolDidFinishLoading(self)
    }
    override func stopLoading() {}
}
final class FixtureToken: TokenStore, @unchecked Sendable {
    func save(token:String) throws {}
    func loadToken() throws -> String? { " fixture-token\n" }
    func deleteToken() {}
}
@main struct Tests {
    @MainActor static func main() async throws {
        let config=URLSessionConfiguration.ephemeral; config.protocolClasses=[FixtureProtocol.self]
        let service=LifeOSService(client:NotionClient(session:URLSession(configuration:config)),tokens:FixtureToken())
        func setup(_ responses:[(Int,String)]) { FixtureProtocol.responses=responses; FixtureProtocol.requests=[] }
        func expect(_ value:Bool,_ message:String) { precondition(value,message) }
        let cacheRoot = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let dayCache = try SQLiteCache(baseURL: cacheRoot)
        try dayCache.ensureTaskCacheScope("tasks-db")
        let cacheDay = Calendar.current.startOfDay(for: Date())
        expect(try dayCache.cachedTaskDay(for: cacheDay) == nil, "Never-visited day is a cache miss")
        try dayCache.saveTasks([], for: cacheDay)
        let emptySnapshot = try dayCache.cachedTaskDay(for: cacheDay)
        expect(emptySnapshot != nil && emptySnapshot!.tasks.isEmpty, "Empty days are cached")
        expect(emptySnapshot!.isFresh(now: emptySnapshot!.fetchedAt.addingTimeInterval(30)), "Recent day skips network refresh")
        expect(!emptySnapshot!.isFresh(now: emptySnapshot!.fetchedAt.addingTimeInterval(61)), "Stale days require background refresh")
        let restartedCache = try SQLiteCache(baseURL: cacheRoot)
        expect(try restartedCache.cachedTaskDay(for: cacheDay) != nil, "Empty day cache survives restart")
        var cachedTask = TaskItem(id:"cache-test",title:"cached",isDone:false,priority:nil,date:cacheDay,url:nil,syncStatus:.synced)
        try dayCache.upsert(cachedTask)
        expect(try dayCache.cachedTaskDay(for: cacheDay)!.tasks.count == 1,"New tasks appear in an already cached day")
        cachedTask.isDone = true
        try dayCache.upsert(cachedTask)
        expect(try dayCache.cachedTaskDay(for: cacheDay)!.tasks.first!.isDone,"Completion is reflected immediately on revisit")
        cachedTask.date = Calendar.current.date(byAdding:.day,value:1,to:cacheDay)!
        try dayCache.upsert(cachedTask)
        expect(try dayCache.cachedTaskDay(for: cacheDay)!.tasks.isEmpty,"Rollover removes task from its old cached day")
        try dayCache.saveTasks([cachedTask],for:cachedTask.date)
        try dayCache.deleteTask(id:cachedTask.id)
        expect(try dayCache.cachedTaskDay(for: cachedTask.date)!.tasks.isEmpty,"Deletion updates cached days")
        try dayCache.ensureTaskCacheScope("another-db")
        expect(try dayCache.cachedTaskDay(for: cacheDay) == nil,"Switching database invalidates cached snapshots")
        try FileManager.default.removeItem(at:cacheRoot)
        let markdownClient = NotionClient(session: URLSession(configuration: config))
        let fixedDay = ISO8601DateFormatter().date(from: "2026-12-01T00:00:00Z")!
        let priorDay = Calendar.current.date(byAdding: .day, value: -2, to: Calendar.current.startOfDay(for: fixedDay))!
        let dayFormat = DateFormatter(); dayFormat.dateFormat = "yyyy-MM-dd"; dayFormat.timeZone = .current
        let page: [String: Any] = ["id":"rollover-test", "properties": ["Name":["title":[["plain_text":"test"]]], "Date":["date":["start":dayFormat.string(from: priorDay)]], "Done":["checkbox":false]]]
        let pageJSON = String(data: try JSONSerialization.data(withJSONObject: page), encoding: .utf8)!
        let rolloverTask = TaskItem(id: "rollover-test", title: "test", isDone: false, priority: nil, date: priorDay, url: nil, syncStatus: .synced)
        setup([(200,pageJSON),(200,pageJSON)])
        let carried = try await markdownClient.carryTaskForward(rolloverTask, to: fixedDay, fields: .legacyDefault, token: "fixture")
        expect(carried && FixtureProtocol.requests.count == 2 && FixtureProtocol.requests[1].httpMethod == "PATCH", "Overdue incomplete task date is updated")
        var completedPage = page
        var properties = page["properties"] as! [String: Any]
        properties["Done"] = ["checkbox":true]; completedPage["properties"] = properties
        setup([(200,String(data:try JSONSerialization.data(withJSONObject: completedPage),encoding:.utf8)!)])
        let skipped = try await markdownClient.carryTaskForward(rolloverTask, to: fixedDay, fields:.legacyDefault, token:"fixture")
        expect(!skipped && FixtureProtocol.requests.count == 1,"Completed tasks are never rescheduled")
        setup([(200,#"{"results":[],"has_more":true,"next_cursor":"cursor"}"#),(200,#"{"results":[],"has_more":false}"#)])
        _ = try await markdownClient.queryOverdueTasks(before:fixedDay,databaseID:"fixture",fields:.legacyDefault,token:"fixture")
        expect(FixtureProtocol.requests.count == 2,"Overdue query is fully paginated")
        let ledgerRoot = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let ledger = try SettingsStore(baseURL: ledgerRoot)
        try await ledger.rememberRollover(taskID:"task",originalDate:priorDay,databaseID:"db")
        try await ledger.rememberRollover(taskID:"task",originalDate:fixedDay,databaseID:"db")
        let restoredLedger = try SettingsStore(baseURL:ledgerRoot)
        let dates = try await restoredLedger.rolloverOrigins(databaseID:"db")
        expect(dates["task"] == priorDay,"Original date survives repeated rollover and restart")
        try FileManager.default.removeItem(at:ledgerRoot)
        setup([(200,##"{"markdown":"# Title\n\n- [ ] Task","truncated":false,"unknown_block_ids":[]}"##)])
        let markdown = try await markdownClient.taskMarkdown(pageID: "test", token: "fixture")
        expect(markdown.contains("# Title"), "Markdown body retained")
        expect(FixtureProtocol.requests[0].value(forHTTPHeaderField: "Notion-Version") == "2026-12-01", "Markdown API uses explicit version")
        setup([(200,#"{"markdown":"partial","truncated":true,"unknown_block_ids":[]}"#)])
        do { _ = try await markdownClient.taskMarkdown(pageID: "test", token: "fixture"); fatalError("Truncated pages must be protected") } catch {}
        setup([(200,#"{"markdown":"unknown","truncated":false,"unknown_block_ids":["block"]}"#)])
        do { _ = try await markdownClient.taskMarkdown(pageID: "test", token: "fixture"); fatalError("Unknown blocks must be protected") } catch {}
        setup([(503,#"{"message":"unavailable"}"#)])
        do { _ = try await markdownClient.taskMarkdown(pageID: "test", token: "fixture", body: ["type": "insert_content"]); fatalError("Expected failure") } catch {}
        expect(FixtureProtocol.requests.count == 1, "Markdown mutation is never blindly repeated")
        setup([(200,#"{"results":[],"has_more":true,"next_cursor":"next"}"#),(200,#"{"results":[],"has_more":false}"#)])
        _ = try await service.loadWeights()
        expect(FixtureProtocol.requests.count == 2,"Pagination follows next cursor")
        expect(FixtureProtocol.requests[0].value(forHTTPHeaderField:"Authorization") == "Bearer fixture-token","Token whitespace must be normalized")
        expect(FixtureProtocol.requests[0].value(forHTTPHeaderField:"Notion-Version") == "2025-09-03","Use data-source API")
        setup([(200,#"{"results":[{"id":"existing"}],"has_more":false}"#),(200,"{}")])
        try await service.saveWeight(70.1,day:"2026-11-30")
        let update=FixtureProtocol.requests.last!
        expect(update.httpMethod == "PATCH" && update.url!.path.hasSuffix("pages/existing"),"Same-day weight must update existing page")
        // URLProtocol exposes request body through a stream on some Foundation versions.
        expect(FixtureProtocol.requests.count == 2,"Only query + PATCH for same-day update")
        setup([(200,#"{"results":[],"has_more":false}"#),(200,"{}")])
        try await service.saveWeight(70.2,day:"2026-11-30")
        expect(FixtureProtocol.requests.last!.httpMethod == "POST" && FixtureProtocol.requests.last!.url!.path.hasSuffix("/pages"),"Missing day creates page")
        setup([(200,#"{"results":[{"id":"a"},{"id":"b"}],"has_more":false}"#)])
        do { try await service.saveWeight(70.1,day:"2026-11-30"); fatalError("Duplicate day must be rejected") } catch {}
        expect(FixtureProtocol.requests.count == 1,"Duplicate day does not overwrite arbitrary page")
        setup([(200,#"{"results":[],"has_more":false}"#),(503,#"{"message":"unavailable"}"#)])
        do { try await service.saveWeight(70.1,day:"2026-11-30"); fatalError("Expected 503") } catch {}
        expect(FixtureProtocol.requests.count == 2,"Never blindly retry ambiguous create")
        setup([(401,#"{"message":"unauthorized"}"#)])
        do { _ = try await service.loadWeights(); fatalError("Expected 401") } catch {}
        expect(FixtureProtocol.requests.count == 1,"Authentication failures are not retried")
        setup([(429,#"{"message":"rate limited"}"#),(200,#"{"results":[],"has_more":false}"#)])
        _ = try await service.loadWeights()
        expect(FixtureProtocol.requests.count == 2,"429 honors retry")
        setup([])
        do { try await service.saveWeight(.nan,day:"2026-11-30"); fatalError("NaN must fail") } catch {}
        expect(FixtureProtocol.requests.isEmpty,"Invalid values never reach network")
        var calendar=Calendar(identifier:.gregorian); calendar.timeZone=TimeZone(identifier:"Asia/Shanghai")!
        let morning=ISO8601DateFormatter().date(from:"2026-11-30T00:00:00Z")!
        func due(_ now:Date,_ hasRecord:Bool=false,_ last:String?=nil) -> Bool {
            WeightReminderPolicy.shouldRemind(now:now,calendar:calendar,hour:8,minute:0,enabled:true,authorized:true,hasRecordToday:hasRecord,lastReminderDay:last)
        }
        expect(due(morning),"Remind at 08:00 local time")
        expect(!due(morning.addingTimeInterval(-1)),"No reminder before 08:00")
        expect(!due(morning,true),"Already recorded means no reminder")
        expect(!due(morning,false,"2026-11-30"),"No second reminder on same day")
        expect(due(morning.addingTimeInterval(86400),false,"2026-11-30"),"Next day resets reminder")
        print("PASS: pagination, token normalization, API version, same-day update, daily create, duplicate protection, ambiguous-create safety, 401, 429 retry, invalid input, reminder timing and suppression")
    }
}
