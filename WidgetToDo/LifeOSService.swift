import Foundation

struct LifeRow: Identifiable, Codable, Equatable {
    var id: String
    var title: String
    var date: String
    var end: String = ""
    var done: Bool = false
    var value: Double? = nil
}

@MainActor
final class LifeOSService {
    static let tasks = "310d29d3-2e44-8119-9244-000ba979d5ce"
    static let projects = "310d29d3-2e44-8164-8c40-000b7d814381"
    static let weights = "312d29d3-2e44-80df-ade9-000bca715a80"
    let client: NotionClient
    let tokens: any TokenStore
    init(client: NotionClient = NotionClient(), tokens: any TokenStore = KeychainTokenStore()) {
        self.client = client; self.tokens = tokens
    }
    private var savingWeight = false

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
        return LifeRow(id: page["id"] as? String ?? "", title: text, date: d["start"] as? String ?? "", end: d["end"] as? String ?? "", done: p["Done"]?["checkbox"] as? Bool ?? false, value: (v?["number"] as? Double) ?? (rollup?["number"] as? Double))
    }
    func loadTasks() async throws -> [LifeRow] { try await query(Self.tasks).map { Self.row($0, title:"Name", date:"Date") }.sorted { $0.date < $1.date } }
    func loadProjects() async throws -> [LifeRow] { try await query(Self.projects).map { Self.row($0, title:"Name", date:"Date", value:"Progress Bar") }.filter { ($0.value ?? 0) < 1 } }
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
