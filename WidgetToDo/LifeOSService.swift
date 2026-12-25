import Foundation

struct LifeRow: Identifiable, Codable, Equatable {
    var id: String
    var title: String
    var date: String
    var end: String = ""
    var done: Bool = false
    var value: Double? = nil
    var relatedPageIDs: [String]? = nil
    var priority: String? = nil
}

@MainActor
final class LifeOSService {
    private static let workspace: [String: String] = {
        guard let file = Bundle.main.url(forResource: "LifeOS", withExtension: "json"),
              let data = try? Data(contentsOf: file) else { return [:] }
        return (try? JSONDecoder().decode([String: String].self, from: data)) ?? [:]
    }()
    static let tasksDatabase = workspace["tasksDatabase"] ?? "00000000-0000-4000-8000-000000000005"
    static let tasks = workspace["tasks"] ?? "00000000-0000-4000-8000-000000000001"
    static let projects = workspace["projects"] ?? "00000000-0000-4000-8000-000000000002"
    static let projectsDatabase = workspace["projectsDatabase"] ?? "00000000-0000-4000-8000-000000000003"
    static let weights = workspace["weights"] ?? "00000000-0000-4000-8000-000000000004"
    let client: NotionClient
    let tokens: any TokenStore
    init(client: NotionClient = NotionClient(), tokens: any TokenStore = KeychainTokenStore()) {
        self.client = client; self.tokens = tokens
    }
    private var savingWeight = false
    private var relationName: String?
    private var relationLookup: Task<String, Error>?
    func invalidateProjectSchema() { relationName = nil; relationLookup = nil }

    static func day(_ date: Date = Date()) -> String {
        let f = DateFormatter(); f.locale = Locale(identifier: "en_US_POSIX")
        f.calendar = Calendar(identifier: .gregorian); f.timeZone = .current; f.dateFormat = "yyyy-MM-dd"
        return f.string(from: date)
    }
    func request(_ path: String, _ method: String = "GET", _ body: [String: Any]? = nil) async throws -> [String: Any] {
        guard let token = try tokens.loadToken(), !token.isEmpty else { throw LifeError.message("请先在设置中填写 Notion Integration Token。") }
        let payload = try body.map { try JSONSerialization.data(withJSONObject: $0) }
        let data = try await client.lifeRequest(path: path, method: method, bodyData: payload, token: token.trimmingCharacters(in:.whitespacesAndNewlines))
        guard let object = try JSONSerialization.jsonObject(with: data) as? [String: Any] else { throw LifeError.message("Notion 响应格式无效。") }
        return object
    }
    func validate() async throws {
        let specs: [(String, [String: String])] = [
            (Self.tasks, ["Name":"title", "Date":"date", "Done":"checkbox"]),
            (Self.projects, ["Name":"title", "Date":"date", "Progress Bar":"rollup"]),
            (Self.weights, ["Tracker":"title", "date":"date", "Weight":"number"])
        ]
        for (id, fields) in specs {
            let schema = try await request("data_sources/\(id)")
            let properties = schema["properties"] as? [String: [String: Any]] ?? [:]
            for (name, type) in fields where properties[name]?["type"] as? String != type {
                throw LifeError.message("数据库字段 \(name) 应为 \(type)，请检查连接；应用不会更改数据库结构。")
            }
        }
    }
    func query(_ id: String, filter: [String: Any]? = nil) async throws -> [[String: Any]] {
        var all: [[String: Any]] = []; var cursor: String?
        repeat {
            var body: [String: Any] = ["page_size":100]
            if let filter { body["filter"] = filter }
            if let cursor { body["start_cursor"] = cursor }
            let response = try await request("data_sources/\(id)/query", "POST", body)
            all += response["results"] as? [[String: Any]] ?? []
            cursor = response["has_more"] as? Bool == true ? response["next_cursor"] as? String : nil
        } while cursor != nil
        return all
    }
    static func row(_ page: [String: Any], title: String, date: String, value: String? = nil) -> LifeRow {
        let p = page["properties"] as? [String: [String: Any]] ?? [:]
        let text = (p[title]?["title"] as? [[String: Any]] ?? []).map { ($0["plain_text"] as? String) ?? (($0["text"] as? [String: Any])?["content"] as? String ?? "") }.joined()
        let d = p[date]?["date"] as? [String: Any] ?? [:]
        let v = value.flatMap { p[$0] }
        let rollup = v?["rollup"] as? [String: Any]
        return LifeRow(id: page["id"] as? String ?? "", title: text, date: d["start"] as? String ?? "", end: d["end"] as? String ?? "", done: p["Done"]?["checkbox"] as? Bool ?? false, value: (v?["number"] as? Double) ?? (rollup?["number"] as? Double), relatedPageIDs: p.values.flatMap { ($0["relation"] as? [[String: Any]] ?? []).compactMap { $0["id"] as? String } }, priority: (p["Priority"]?["select"] as? [String: Any])?["name"] as? String)
    }
    func loadTasks() async throws -> [LifeRow] { try await query(Self.tasks).map { Self.row($0, title:"Name", date:"Date") }.sorted { $0.date < $1.date } }
    func loadProjects() async throws -> [LifeRow] { try await query(Self.projects).map { Self.row($0, title:"Name", date:"Date", value:"Progress Bar") } }
    // Resolve the existing relation from its target, never create or rename properties.
    func projectRelation() async throws -> String {
        if let relationName { return relationName }
        if let relationLookup { return try await relationLookup.value }
        let lookup = Task { try await self.resolveProjectRelation() }
        relationLookup = lookup
        defer { relationLookup = nil }
        let name = try await lookup.value; relationName = name
        return name
    }
    private func resolveProjectRelation() async throws -> String {
        let schema = try await request("data_sources/\(Self.tasks)")
        let properties = schema["properties"] as? [String: [String: Any]] ?? [:]
        let matches = properties.compactMap { name, property -> String? in
            guard property["type"] as? String == "relation",
                  let relation = property["relation"] as? [String: Any] else { return nil }
            let target = (relation["data_source_id"] as? String) ?? (relation["database_id"] as? String) ?? ""
            let normalized = target.replacingOccurrences(of: "-", with: "").lowercased()
            return [Self.projects, Self.projectsDatabase].contains(where: {
                $0.replacingOccurrences(of: "-", with: "").lowercased() == normalized
            }) ? name : nil
        }
        guard matches.count == 1, let name = matches.first else {
            throw LifeError.message("未能唯一识别 Tasks → Projects 的现有关联，请检查 Notion 连接；数据库结构未改动。")
        }
        return name
    }
    func projectTasks(_ projectID: String) async throws -> [LifeRow] {
        let relation = try await projectRelation()
        return try await query(Self.tasks, filter: ["property": relation, "relation": ["contains": projectID]])
            .map { Self.row($0, title: "Name", date: "Date") }
            .sorted {
                if $0.done != $1.done { return !$0.done }
                let left = $0.date.isEmpty ? "9999" : $0.date
                let right = $1.date.isEmpty ? "9999" : $1.date
                return left == right ? $0.id < $1.id : left < right
            }
    }
    @discardableResult
    func createProjectAction(title: String, projectID: String) async throws -> LifeRow {
        let title = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty, title.count <= 2000 else { throw LifeError.message("请输入 1–2000 字的行动名称。") }
        let relation = try await projectRelation()
        // Unscheduled action: only title, completion and the existing relation are written.
        let page = try await request("pages", "POST", ["parent": ["data_source_id": Self.tasks], "properties": [
            "Name": Self.title(title), "Done": ["checkbox": false], relation: ["relation": [["id": projectID]]]
        ]])
        guard let id = page["id"] as? String, !id.isEmpty else { throw LifeError.message("创建结果未确认，请刷新核对。") }
        var row = Self.row(page, title: "Name", date: "Date")
        row.relatedPageIDs = [projectID]
        return row
    }
    @discardableResult
    func addProjectActionToToday(id: String, now: Date = Date()) async throws -> LifeRow {
        let page = try await request("pages/\(id)")
        let row = Self.row(page, title: "Name", date: "Date")
        guard page["archived"] as? Bool != true, page["in_trash"] as? Bool != true, !row.done else {
            throw LifeError.message("任务已完成或已删除，请刷新项目。")
        }
        let day = Self.day(now)
        if String(row.date.prefix(10)) == day { return row }
        // A range may represent a deadline: do not silently discard it.
        guard row.end.isEmpty, !row.date.contains("T") else { throw LifeError.message("此任务有日期范围或具体时间，请先在 Notion 中确认安排；原日期未改动。") }
        let response = try await request("pages/\(id)", "PATCH", ["properties": ["Date": ["date": ["start": day]]]])
        var updated = Self.row(response, title: "Name", date: "Date")
        if updated.id.isEmpty { updated = row }
        updated.date = day
        return updated
    }
    @discardableResult
    func saveProject(id: String?, title: String, date: String?, end: String?, writeDate: Bool) async throws -> LifeRow {
        let title = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty, title.count <= 2000 else { throw LifeError.message("请输入 1–2000 字的项目名称。") }
        var properties: [String: Any] = ["Name": Self.title(title)]
        if writeDate {
            if let date {
                if let end, end < date { throw LifeError.message("截止日期不能早于项目开始日期。") }
                var value = ["start": date]; if let end { value["end"] = end }
                properties["Date"] = ["date": value]
            } else { properties["Date"] = ["date": NSNull()] }
        }
        let page: [String: Any]
        if let id { page = try await request("pages/\(id)", "PATCH", ["properties": properties]) }
        else { page = try await request("pages", "POST", ["parent": ["data_source_id": Self.projects], "properties": properties]) }
        guard let pageID = page["id"] as? String, !pageID.isEmpty else { throw LifeError.message("保存结果未确认，请刷新核对。") }
        return Self.row(page, title: "Name", date: "Date", value: "Progress Bar")
    }
    func loadWeights() async throws -> [LifeRow] { try await query(Self.weights).map { Self.row($0, title:"Tracker", date:"date", value:"Weight") }.sorted { $0.date > $1.date } }
    static func title(_ text: String) -> [String: Any] { ["title": [["text":["content":text]]]] }
    func saveTask(id: String?, title: String, date: String, done: Bool) async throws {
        guard !title.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty, title.count <= 2000 else { throw LifeError.message("任务标题须为 1–2000 个字符。") }
        let properties: [String: Any] = ["Name":Self.title(title), "Date":["date":["start":date]], "Done":["checkbox":done]]
        if let id { _ = try await request("pages/\(id)", "PATCH", ["properties":properties]) }
        else { _ = try await request("pages", "POST", ["parent":["data_source_id":Self.tasks], "properties":properties]) }
    }
    func toggle(_ row: LifeRow) async throws { _ = try await request("pages/\(row.id)", "PATCH", ["properties":["Done":["checkbox":!row.done]]]) }
    func saveWeight(_ value: Double, day: String) async throws {
        guard value.isFinite, value > 0, value <= 500 else { throw LifeError.message("请输入有效体重（大于 0 且不超过 500）。") }
        guard !savingWeight else { throw LifeError.message("正在保存体重，请稍候。") }
        savingWeight = true; defer { savingWeight = false }
        let pages = try await query(Self.weights, filter:["property":"date", "date":["equals":day]])
        guard pages.count <= 1 else { throw LifeError.message("今天已有多条体重记录，请先在 Notion 中核对，避免覆盖错误记录。") }
        let properties: [String: Any] = ["Tracker":Self.title("Weight \(day)"), "date":["date":["start":day]], "Weight":["number":value]]
        if let id = pages.first?["id"] as? String {
            // Preserve the user's existing title and all unrelated properties.
            _ = try await request("pages/\(id)", "PATCH", ["properties":["Weight":["number":value]]])
        } else {
            // Never blindly retry creates: an ambiguous response must be reconciled by querying again.
            _ = try await request("pages", "POST", ["parent":["data_source_id":Self.weights], "properties":properties])
        }
    }
}
enum LifeError: LocalizedError {
    case message(String)
    var errorDescription: String? { if case let .message(s) = self { return s }; return nil }
}
