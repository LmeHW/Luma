import Foundation
final class ProjectProtocol: URLProtocol, @unchecked Sendable {
    static var calls: [(String, String, [String: Any])] = []
    static var page: [String: Any] = ["id":"action", "properties":["Name":["title":[]], "Done":["checkbox":false], "Date":["date":NSNull()]]]
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        var data = request.httpBody ?? Data()
        if data.isEmpty, let stream = request.httpBodyStream {
            stream.open(); defer { stream.close() }; var bytes = [UInt8](repeating:0,count:4096)
            while stream.hasBytesAvailable { let n = stream.read(&bytes,maxLength:bytes.count); if n <= 0 { break }; data.append(contentsOf:bytes.prefix(n)) }
        }
        let body = (try? JSONSerialization.jsonObject(with:data)) as? [String:Any] ?? [:]
        let path = request.url!.path
        Self.calls.append((request.httpMethod!,path,body))
        var result: [String:Any] = [:]
        if path.hasSuffix("/data_sources/" + "00000000-0000-4000-8000-000000000001") {
            result = ["properties":["Existing Project Link":["type":"relation","relation":["database_id":"00000000-0000-4000-8000-000000000003"]]]]
        } else if path.hasSuffix("/query") {
            result = ["results":[Self.page],"has_more":false]
        } else { result = Self.page }
        client?.urlProtocol(self,didReceive:HTTPURLResponse(url:request.url!,statusCode:200,httpVersion:nil,headerFields:nil)!,cacheStoragePolicy:.notAllowed)
        client?.urlProtocol(self,didLoad:try! JSONSerialization.data(withJSONObject:result));client?.urlProtocolDidFinishLoading(self)
    }
    override func stopLoading() {}
}
struct ProjectToken: TokenStore {
    func save(token:String) throws {}
    func loadToken() throws -> String? { "fixture" }
    func deleteToken() {}
}
@main struct ProjectSmoke {
    @MainActor static func main() async throws {
        let config = URLSessionConfiguration.ephemeral;config.protocolClasses = [ProjectProtocol.self]
        let service = LifeOSService(client:NotionClient(session:URLSession(configuration:config)),tokens:ProjectToken())
        let rows = try await service.projectTasks("project")
        precondition(rows.count == 1)
        let query = ProjectProtocol.calls.last!.2["filter"] as! [String:Any]
        precondition(query["property"] as? String == "Existing Project Link")
        try await service.createProjectAction(title:"Next action",projectID:"project")
        let create = ProjectProtocol.calls.last!
        precondition(create.0 == "POST" && create.1.hasSuffix("/pages"))
        let properties = create.2["properties"] as! [String:Any]
        precondition(Set(properties.keys) == Set(["Name","Done","Existing Project Link"]))
        try await service.addProjectActionToToday(id:"action")
        let patch = ProjectProtocol.calls.last!
        precondition(patch.0 == "PATCH")
        let changed = patch.2["properties"] as! [String:Any]
        precondition(Set(changed.keys) == Set(["Date"]))
        ProjectProtocol.page["properties"] = ["Done":["checkbox":false],"Date":["date":["start":LifeOSService.day()]]]
        let count = ProjectProtocol.calls.count
        try await service.addProjectActionToToday(id:"action")
        precondition(ProjectProtocol.calls.count == count+1, "Already today must not write")
        for props: [String:Any] in [
            ["Done":["checkbox":true]],
            ["Done":["checkbox":false],"Date":["date":["start":"2026-01-01","end":"2026-02-01"]]]
        ] {
            ProjectProtocol.page["properties"] = props
            let count = ProjectProtocol.calls.count
            do { try await service.addProjectActionToToday(id:"action"); fatalError("Must reject completed/range") }
            catch { precondition(ProjectProtocol.calls.count == count+1) }
        }
        precondition(!ProjectProtocol.calls.contains { $0.0 == "PATCH" && $0.1.contains("data_sources") })
        print("PASS: existing relation, linked undated creation, same-record scheduling, idempotence, completed/range protection; no schema writes")
    }
}
