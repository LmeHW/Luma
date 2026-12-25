import Foundation
import SQLite3

public struct TaskMarkdownSnapshot: Sendable, Equatable {
    public let taskID: String
    public let remoteMarkdown: String
    public let localMarkdown: String
    public let syncStatus: SyncStatus
    public let fetchedAt: Date
    public let updatedAt: Date

    public func isFresh(now: Date = Date(), lifetime: TimeInterval = 60) -> Bool {
        let age = now.timeIntervalSince(fetchedAt)
        return age >= 0 && age < lifetime
    }
}

public struct TaskHeatmapDay: Identifiable, Sendable, Equatable {
    public let id: String
    public let date: Date
    public let totalCount: Int
    public let completedCount: Int
    public let hasJournal: Bool

    public var completionRate: Double {
        guard totalCount > 0 else { return 0 }
        return Double(completedCount) / Double(totalCount)
    }
}

public final class SQLiteCache: @unchecked Sendable {
    private let db: OpaquePointer?
    private let iso8601 = ISO8601DateFormatter()
    private let calendar = Calendar(identifier: .gregorian)

    public init(baseURL: URL? = nil) throws {
        let fileURL = try Self.resolveDatabaseURL(baseURL: baseURL)
        try FileManager.default.createDirectory(
            at: fileURL.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )

        var handle: OpaquePointer?
        guard sqlite3_open(fileURL.path, &handle) == SQLITE_OK else {
            throw SQLiteCacheError.openFailed(message: String(cString: sqlite3_errmsg(handle)))
        }

        db = handle
        try execute(
            """
            CREATE TABLE IF NOT EXISTS tasks (
                id TEXT PRIMARY KEY,
                title TEXT NOT NULL,
                is_done INTEGER NOT NULL,
                priority TEXT,
                estimated_minutes INTEGER,
                notion_date TEXT NOT NULL,
                url TEXT,
                sync_status TEXT NOT NULL,
                local_updated_at TEXT NOT NULL
            );
            """
        )
        try ensureTaskEstimatedMinutesColumn()
        let columns = try query("PRAGMA table_info(tasks);") { Self.readString(from: $0, at: 1) }
        if !columns.contains("related_page_ids") { try execute("ALTER TABLE tasks ADD COLUMN related_page_ids TEXT NOT NULL DEFAULT '[]';") }
        try execute("CREATE TABLE IF NOT EXISTS task_cache_days (day TEXT PRIMARY KEY, fetched_at TEXT NOT NULL);")
        try execute("CREATE TABLE IF NOT EXISTS task_cache_scope (id INTEGER PRIMARY KEY CHECK(id = 1), database_id TEXT NOT NULL);")
        try execute(
            """
            CREATE TABLE IF NOT EXISTS task_markdowns (
                task_id TEXT PRIMARY KEY,
                remote_markdown TEXT NOT NULL,
                local_markdown TEXT NOT NULL,
                sync_status TEXT NOT NULL,
                fetched_at TEXT NOT NULL,
                updated_at TEXT NOT NULL
            );
            """
        )
        try execute(
            """
            CREATE TABLE IF NOT EXISTS journal_entries (
                id TEXT PRIMARY KEY,
                title TEXT NOT NULL,
                notion_date TEXT NOT NULL,
                content_text TEXT NOT NULL,
                url TEXT,
                sync_status TEXT NOT NULL,
                local_updated_at TEXT NOT NULL
            );
            """
        )
        try execute(
            """
            CREATE TABLE IF NOT EXISTS pending_mutations (
                id TEXT PRIMARY KEY,
                target_type TEXT NOT NULL,
                target_id TEXT NOT NULL,
                mutation_type TEXT NOT NULL,
                payload TEXT NOT NULL,
                retry_count INTEGER NOT NULL,
                status TEXT NOT NULL,
                last_error TEXT,
                created_at TEXT NOT NULL
            );
            """
        )
        try execute(
            """
            CREATE TABLE IF NOT EXISTS task_day_totals (
                day TEXT PRIMARY KEY,
                max_total INTEGER NOT NULL
            );
            """
        )
    }

    deinit {
        sqlite3_close(db)
    }

    /// Existing rows are preserved, but snapshots are only served for the active database.
    public func ensureTaskCacheScope(_ databaseID: String) throws {
        let current = try query("SELECT database_id FROM task_cache_scope WHERE id = 1;") { Self.readString(from: $0, at: 0) }.first
        guard current != databaseID else { return }
        try execute("DELETE FROM task_cache_days;")
        try execute("DELETE FROM task_markdowns;")
        try execute("DELETE FROM task_day_totals;")
        try execute("INSERT OR REPLACE INTO task_cache_scope (id, database_id) VALUES (1, ?);", bindings: [databaseID])
    }

    public func cachedTaskDay(for date: Date) throws -> TaskDaySnapshot? {
        let key = try dayBounds(for: date).start
        let timestamps = try query("SELECT fetched_at FROM task_cache_days WHERE day = ?;", bindings: [key]) { Self.readString(from: $0, at: 0) }
        guard let raw = timestamps.first, let fetchedAt = iso8601.date(from: raw) else { return nil }
        return TaskDaySnapshot(tasks: TaskSorting.sort(try loadTasks(for: date)), fetchedAt: fetchedAt)
    }

    public func loadHeatmap(days: Int = 98) throws -> [TaskHeatmapDay] {
        let count = max(7, days)
        let today = calendar.startOfDay(for: Date())
        guard let startDay = calendar.date(byAdding: .day, value: -(count - 1), to: today) else {
            return []
        }
        let startBound = iso8601.string(from: startDay)
        let dayFormatter = DateFormatter()
        dayFormatter.calendar = calendar
        dayFormatter.locale = Locale(identifier: "en_US_POSIX")
        dayFormatter.dateFormat = "yyyy-MM-dd"

        var totalsByDay: [String: Int] = [:]
        var completedByDay: [String: Int] = [:]
        let taskRows = try query(
            "SELECT notion_date, is_done FROM tasks WHERE notion_date >= ?;",
            bindings: [startBound]
        ) { statement in
            (Self.readString(from: statement, at: 0), sqlite3_column_int(statement, 1) != 0)
        }
        for (rawDate, isDone) in taskRows {
            guard let parsed = try? parseDate(rawDate) else { continue }
            let key = dayFormatter.string(from: calendar.startOfDay(for: parsed))
            totalsByDay[key, default: 0] += 1
            if isDone {
                completedByDay[key, default: 0] += 1
            }
        }

        var journalDays: Set<String> = []
        let journalRows = try query(
            "SELECT notion_date FROM journal_entries WHERE notion_date >= ? AND length(trim(content_text)) > 0;",
            bindings: [startBound]
        ) { statement in
            Self.readString(from: statement, at: 0)
        }
        for rawDate in journalRows {
            guard let parsed = try? parseDate(rawDate) else { continue }
            journalDays.insert(dayFormatter.string(from: calendar.startOfDay(for: parsed)))
        }

        let startDayKey = dayFormatter.string(from: startDay)
        let todayKey = dayFormatter.string(from: today)
        var recordedTotals: [String: Int] = [:]
        let totalRows = try query(
            "SELECT day, max_total FROM task_day_totals WHERE day >= ?;",
            bindings: [startDayKey]
        ) { statement in
            (Self.readString(from: statement, at: 0), Int(sqlite3_column_int(statement, 1)))
        }
        for (dayKey, maxTotal) in totalRows {
            recordedTotals[dayKey] = maxTotal
        }

        return try (0..<count).compactMap { offset in
            guard let date = calendar.date(byAdding: .day, value: offset, to: startDay) else { return nil }
            let key = dayFormatter.string(from: date)
            let liveTotal = totalsByDay[key] ?? 0
            let completed = completedByDay[key] ?? 0
            let recorded = recordedTotals[key] ?? 0
            let effectiveTotal: Int
            if key >= todayKey {
                effectiveTotal = max(liveTotal, completed)
                if effectiveTotal != recorded {
                    try execute(
                        "INSERT OR REPLACE INTO task_day_totals (day, max_total) VALUES (?, ?);",
                        bindings: [key, effectiveTotal]
                    )
                }
            } else {
                // Past days preserve their high-water task count so rolled-over incomplete tasks don't inflate completion rate to 100%.
                effectiveTotal = max(liveTotal, max(recorded, completed))
                if effectiveTotal > recorded {
                    try execute(
                        "INSERT OR REPLACE INTO task_day_totals (day, max_total) VALUES (?, ?);",
                        bindings: [key, effectiveTotal]
                    )
                }
            }
            return TaskHeatmapDay(
                id: key,
                date: date,
                totalCount: effectiveTotal,
                completedCount: completed,
                hasJournal: journalDays.contains(key)
            )
        }
    }

    public func loadTasks() throws -> [TaskItem] {
        let sql = "SELECT id, title, is_done, priority, estimated_minutes, notion_date, url, sync_status, related_page_ids FROM tasks;"
        return try query(sql) { statement in
            try readTask(from: statement)
        }
    }

    public func loadTasks(for date: Date) throws -> [TaskItem] {
        let sql = """
        SELECT id, title, is_done, priority, estimated_minutes, notion_date, url, sync_status, related_page_ids
        FROM tasks
        WHERE notion_date >= ? AND notion_date < ?;
        """
        let bounds = try dayBounds(for: date)
        return try query(sql, bindings: [bounds.start, bounds.end]) { statement in
            try readTask(from: statement)
        }
    }

    public func task(id: String) throws -> TaskItem? {
        let sql = "SELECT id, title, is_done, priority, estimated_minutes, notion_date, url, sync_status, related_page_ids FROM tasks WHERE id = ? LIMIT 1;"
        let rows = try query(sql, bindings: [id]) { statement in
            try readTask(from: statement)
        }
        return rows.first
    }

    public func saveTasks(_ tasks: [TaskItem]) throws {
        let days = Set(tasks.map { calendar.startOfDay(for: $0.date) })
        guard !days.isEmpty else { return }
        try replaceTasks(tasks, for: days)
    }

    public func saveTasks(_ tasks: [TaskItem], for date: Date) throws {
        try execute("BEGIN IMMEDIATE TRANSACTION;")
        do {
            try replaceTasks(tasks, for: [calendar.startOfDay(for: date)])
            try execute("INSERT OR REPLACE INTO task_cache_days (day, fetched_at) VALUES (?, ?);", bindings: [try dayBounds(for: date).start, iso8601.string(from: Date())])
            try execute("COMMIT;")
        } catch {
            try? execute("ROLLBACK;")
            throw error
        }
    }

    private func replaceTasks(_ tasks: [TaskItem], for dates: Set<Date>) throws {
        for date in dates {
            let bounds = try dayBounds(for: date)
            try execute(
                "DELETE FROM tasks WHERE notion_date >= ? AND notion_date < ?;",
                bindings: [bounds.start, bounds.end]
            )
        }
        for task in tasks {
            try upsert(task)
        }
    }

    public func upsert(_ task: TaskItem) throws {
        try execute(
            """
            INSERT INTO tasks (id, title, is_done, priority, estimated_minutes, notion_date, url, sync_status, local_updated_at, related_page_ids)
            VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
            ON CONFLICT(id) DO UPDATE SET
                title = excluded.title,
                is_done = excluded.is_done,
                priority = excluded.priority,
                estimated_minutes = excluded.estimated_minutes,
                notion_date = excluded.notion_date,
                url = excluded.url,
                sync_status = excluded.sync_status,
                local_updated_at = excluded.local_updated_at,
                related_page_ids = excluded.related_page_ids;
            """,
            bindings: [
                task.id,
                task.title,
                task.isDone ? "1" : "0",
                task.priority ?? NSNull(),
                task.estimatedMinutes.map { NSNumber(value: $0) } as Any? ?? NSNull(),
                iso8601.string(from: task.date),
                task.url?.absoluteString ?? NSNull(),
                task.syncStatus.rawValue,
                iso8601.string(from: Date()),
                String(data: try JSONEncoder().encode(task.relatedPageIDs), encoding: .utf8)!
            ]
        )
    }

    public func deleteTask(id: String) throws {
        try execute("DELETE FROM tasks WHERE id = ?;", bindings: [id])
        try execute("DELETE FROM task_markdowns WHERE task_id = ?;", bindings: [id])
    }

    public func cachedTaskMarkdown(taskID: String) throws -> TaskMarkdownSnapshot? {
        let sql = """
        SELECT task_id, remote_markdown, local_markdown, sync_status, fetched_at, updated_at
        FROM task_markdowns
        WHERE task_id = ?
        LIMIT 1;
        """
        return try query(sql, bindings: [taskID]) { statement in
            TaskMarkdownSnapshot(
                taskID: Self.readString(from: statement, at: 0),
                remoteMarkdown: Self.readString(from: statement, at: 1),
                localMarkdown: Self.readString(from: statement, at: 2),
                syncStatus: SyncStatus(rawValue: Self.readString(from: statement, at: 3)) ?? .synced,
                fetchedAt: (try? parseDate(Self.readString(from: statement, at: 4))) ?? Date.distantPast,
                updatedAt: (try? parseDate(Self.readString(from: statement, at: 5))) ?? Date.distantPast
            )
        }.first
    }

    @discardableResult
    public func saveRemoteTaskMarkdown(taskID: String, markdown: String) throws -> TaskMarkdownSnapshot {
        let now = Date()
        let nowText = iso8601.string(from: now)
        if let existing = try cachedTaskMarkdown(taskID: taskID), existing.syncStatus != .synced {
            try execute(
                "UPDATE task_markdowns SET remote_markdown = ?, fetched_at = ? WHERE task_id = ?;",
                bindings: [markdown, nowText, taskID]
            )
            return TaskMarkdownSnapshot(
                taskID: taskID,
                remoteMarkdown: markdown,
                localMarkdown: existing.localMarkdown,
                syncStatus: existing.syncStatus,
                fetchedAt: now,
                updatedAt: existing.updatedAt
            )
        }
        try execute(
            """
            INSERT INTO task_markdowns (task_id, remote_markdown, local_markdown, sync_status, fetched_at, updated_at)
            VALUES (?, ?, ?, ?, ?, ?)
            ON CONFLICT(task_id) DO UPDATE SET
                remote_markdown = excluded.remote_markdown,
                local_markdown = excluded.local_markdown,
                sync_status = excluded.sync_status,
                fetched_at = excluded.fetched_at,
                updated_at = excluded.updated_at;
            """,
            bindings: [taskID, markdown, markdown, SyncStatus.synced.rawValue, nowText, nowText]
        )
        return TaskMarkdownSnapshot(
            taskID: taskID,
            remoteMarkdown: markdown,
            localMarkdown: markdown,
            syncStatus: .synced,
            fetchedAt: now,
            updatedAt: now
        )
    }

    public func saveLocalTaskMarkdown(taskID: String, markdown: String) throws {
        let nowText = iso8601.string(from: Date())
        try execute(
            """
            INSERT INTO task_markdowns (task_id, remote_markdown, local_markdown, sync_status, fetched_at, updated_at)
            VALUES (?, ?, ?, ?, ?, ?)
            ON CONFLICT(task_id) DO UPDATE SET
                local_markdown = excluded.local_markdown,
                sync_status = excluded.sync_status,
                updated_at = excluded.updated_at;
            """,
            bindings: [taskID, "", markdown, SyncStatus.localPending.rawValue, nowText, nowText]
        )
    }

    public func markTaskMarkdownSynced(taskID: String, remoteMarkdown: String, syncedLocalMarkdown: String) throws {
        let nowText = iso8601.string(from: Date())
        guard let existing = try cachedTaskMarkdown(taskID: taskID) else {
            try execute(
                """
                INSERT INTO task_markdowns (task_id, remote_markdown, local_markdown, sync_status, fetched_at, updated_at)
                VALUES (?, ?, ?, ?, ?, ?);
                """,
                bindings: [taskID, remoteMarkdown, remoteMarkdown, SyncStatus.synced.rawValue, nowText, nowText]
            )
            return
        }
        let stillDirty = existing.localMarkdown != syncedLocalMarkdown
        let nextStatus: SyncStatus = stillDirty ? .localPending : .synced
        try execute(
            """
            UPDATE task_markdowns
            SET remote_markdown = ?, sync_status = ?, fetched_at = ?
            WHERE task_id = ?;
            """,
            bindings: [remoteMarkdown, nextStatus.rawValue, nowText, taskID]
        )
    }

    public func markTaskMarkdownFailed(taskID: String) throws {
        try execute(
            "UPDATE task_markdowns SET sync_status = ? WHERE task_id = ? AND sync_status != ?;",
            bindings: [SyncStatus.failed.rawValue, taskID, SyncStatus.synced.rawValue]
        )
    }

    public func journalEntry(for date: Date) throws -> JournalEntry? {
        // 按本地自然日范围匹配，而非完整时间戳等值：历史数据的 notion_date 存在
        // 「本地午夜」（如 2026-08-10T16:00:00Z，东八区）与「UTC 午夜」（2026-05-22T00:00:00Z）
        // 两种格式，等值匹配会让其中一种永远查不到（印记丢失的根因之一）；范围匹配两者都能命中。
        // 同一天可能存在多个日记页（历史自动建页竞态）：优先返回有正文的——
        // LIMIT 1 无排序时随机命中，空页会让印记/编辑回退误判「无内容」。
        let bounds = try dayBounds(for: date)
        let sql = "SELECT id, title, notion_date, content_text, url, sync_status FROM journal_entries WHERE notion_date >= ? AND notion_date < ? ORDER BY length(content_text) DESC LIMIT 1;"
        let rows = try query(sql, bindings: [bounds.start, bounds.end]) { statement in
            try readJournalEntry(from: statement)
        }
        return rows.first
    }

    public func journalEntry(id: String) throws -> JournalEntry? {
        let sql = "SELECT id, title, notion_date, content_text, url, sync_status FROM journal_entries WHERE id = ? LIMIT 1;"
        let rows = try query(sql, bindings: [id]) { statement in
            try readJournalEntry(from: statement)
        }
        return rows.first
    }

    public func upsert(_ entry: JournalEntry) throws {
        try execute(
            """
            INSERT INTO journal_entries (id, title, notion_date, content_text, url, sync_status, local_updated_at)
            VALUES (?, ?, ?, ?, ?, ?, ?)
            ON CONFLICT(id) DO UPDATE SET
                title = excluded.title,
                notion_date = excluded.notion_date,
                content_text = excluded.content_text,
                url = excluded.url,
                sync_status = excluded.sync_status,
                local_updated_at = excluded.local_updated_at;
            """,
            bindings: [
                entry.id,
                entry.title,
                iso8601.string(from: entry.date),
                entry.contentText,
                entry.url?.absoluteString ?? NSNull(),
                entry.syncStatus.rawValue,
                iso8601.string(from: Date())
            ]
        )
    }

    public func enqueue(_ mutation: PendingMutation) throws {
        try execute(
            """
            INSERT INTO pending_mutations (id, target_type, target_id, mutation_type, payload, retry_count, status, last_error, created_at)
            VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?)
            ON CONFLICT(id) DO UPDATE SET
                retry_count = excluded.retry_count,
                status = excluded.status,
                last_error = excluded.last_error;
            """,
            bindings: [
                mutation.id,
                mutation.target.rawValue,
                mutation.targetID,
                mutation.type.rawValue,
                mutation.payload,
                "\(mutation.retryCount)",
                mutation.status.rawValue,
                mutation.lastError ?? NSNull(),
                iso8601.string(from: mutation.createdAt)
            ]
        )
    }

    /// 读取待重放的待定变更（默认 queued + failed），按创建时间升序返回。
    public func pendingMutations(statuses: [PendingMutationStatus] = [.queued, .failed]) throws -> [PendingMutation] {
        guard !statuses.isEmpty else { return [] }
        let placeholders = statuses.map { _ in "?" }.joined(separator: ", ")
        let sql = """
        SELECT id, target_type, target_id, mutation_type, payload, retry_count, status, last_error, created_at
        FROM pending_mutations
        WHERE status IN (\(placeholders))
        ORDER BY created_at ASC, rowid ASC;
        """
        return try query(sql, bindings: statuses.map { $0.rawValue }) { statement in
            try readPendingMutation(from: statement)
        }
    }

    public func markMutation(id: String, status: PendingMutationStatus, lastError: String?) throws {
        try execute(
            "UPDATE pending_mutations SET status = ?, last_error = ?, retry_count = retry_count + 1 WHERE id = ?;",
            bindings: [status.rawValue, lastError ?? NSNull(), id]
        )
    }

    private func readPendingMutation(from statement: OpaquePointer) throws -> PendingMutation {
        PendingMutation(
            id: Self.readString(from: statement, at: 0),
            target: PendingMutationTarget(rawValue: Self.readString(from: statement, at: 1)) ?? .task,
            targetID: Self.readString(from: statement, at: 2),
            type: PendingMutationType(rawValue: Self.readString(from: statement, at: 3)) ?? .toggleCheckbox,
            payload: Self.readString(from: statement, at: 4),
            retryCount: Int(sqlite3_column_int64(statement, 5)),
            status: PendingMutationStatus(rawValue: Self.readString(from: statement, at: 6)) ?? .failed,
            lastError: Self.readOptionalString(from: statement, at: 7),
            createdAt: try parseDate(Self.readString(from: statement, at: 8))
        )
    }

    private func execute(_ sql: String, bindings: [Any] = []) throws {
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &statement, nil) == SQLITE_OK else {
            throw SQLiteCacheError.statementFailed(message: String(cString: sqlite3_errmsg(db)))
        }
        defer { sqlite3_finalize(statement) }

        try bind(bindings, to: statement)
        guard sqlite3_step(statement) == SQLITE_DONE else {
            throw SQLiteCacheError.statementFailed(message: String(cString: sqlite3_errmsg(db)))
        }
    }

    private func query<T>(_ sql: String, bindings: [Any] = [], row: (OpaquePointer) throws -> T) throws -> [T] {
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &statement, nil) == SQLITE_OK else {
            throw SQLiteCacheError.statementFailed(message: String(cString: sqlite3_errmsg(db)))
        }
        defer { sqlite3_finalize(statement) }

        try bind(bindings, to: statement)

        var rows: [T] = []
        while sqlite3_step(statement) == SQLITE_ROW {
            try rows.append(row(statement!))
        }
        return rows
    }

    private func bind(_ bindings: [Any], to statement: OpaquePointer?) throws {
        for (index, value) in bindings.enumerated() {
            let parameterIndex = Int32(index + 1)
            switch value {
            case let string as String:
                sqlite3_bind_text(statement, parameterIndex, string, -1, SQLITE_TRANSIENT)
            case let number as NSString:
                sqlite3_bind_text(statement, parameterIndex, number.utf8String, -1, SQLITE_TRANSIENT)
            case is NSNull:
                sqlite3_bind_null(statement, parameterIndex)
            default:
                sqlite3_bind_text(statement, parameterIndex, "\(value)", -1, SQLITE_TRANSIENT)
            }
        }
    }

    private func parseDate(_ value: String) throws -> Date {
        guard let date = iso8601.date(from: value) else {
            throw SQLiteCacheError.invalidDate(value)
        }
        return date
    }

    private func dayBounds(for date: Date) throws -> (start: String, end: String) {
        let startDate = calendar.startOfDay(for: date)
        guard let endDate = calendar.date(byAdding: .day, value: 1, to: startDate) else {
            throw SQLiteCacheError.invalidDate("\(date)")
        }
        return (iso8601.string(from: startDate), iso8601.string(from: endDate))
    }

    private func readTask(from statement: OpaquePointer) throws -> TaskItem {
        let id = Self.readString(from: statement, at: 0)
        let title = Self.readString(from: statement, at: 1)
        let isDone = sqlite3_column_int(statement, 2) == 1
        let priority = Self.readOptionalString(from: statement, at: 3)
        let estimatedMinutes = Self.readOptionalInt(from: statement, at: 4)
        let date = try parseDate(Self.readString(from: statement, at: 5))
        let url = Self.readOptionalString(from: statement, at: 6).flatMap(URL.init(string:))
        let syncStatus = SyncStatus(rawValue: Self.readString(from: statement, at: 7)) ?? .synced
        return TaskItem(id: id, title: title, isDone: isDone, priority: priority, estimatedMinutes: estimatedMinutes, date: date, url: url, syncStatus: syncStatus, relatedPageIDs: (try? JSONDecoder().decode([String].self, from: Data(Self.readString(from: statement, at: 8).utf8))) ?? [])
    }

    private func readJournalEntry(from statement: OpaquePointer) throws -> JournalEntry {
        let id = Self.readString(from: statement, at: 0)
        let title = Self.readString(from: statement, at: 1)
        let entryDate = try parseDate(Self.readString(from: statement, at: 2))
        let content = Self.readString(from: statement, at: 3)
        let url = Self.readOptionalString(from: statement, at: 4).flatMap(URL.init(string:))
        let syncStatus = SyncStatus(rawValue: Self.readString(from: statement, at: 5)) ?? .synced
        return JournalEntry(id: id, title: title, date: entryDate, contentText: content, url: url, syncStatus: syncStatus)
    }

    private static func readString(from statement: OpaquePointer, at index: Int32) -> String {
        String(cString: sqlite3_column_text(statement, index))
    }

    private static func readOptionalString(from statement: OpaquePointer, at index: Int32) -> String? {
        guard let pointer = sqlite3_column_text(statement, index) else {
            return nil
        }
        return String(cString: pointer)
    }

    private static func readOptionalInt(from statement: OpaquePointer, at index: Int32) -> Int? {
        guard sqlite3_column_type(statement, index) != SQLITE_NULL else {
            return nil
        }
        return Int(sqlite3_column_int64(statement, index))
    }

    private func ensureTaskEstimatedMinutesColumn() throws {
        let columnNames = try query("PRAGMA table_info(tasks);") { statement in
            Self.readString(from: statement, at: 1)
        }
        guard !columnNames.contains("estimated_minutes") else {
            return
        }
        try execute("ALTER TABLE tasks ADD COLUMN estimated_minutes INTEGER;")
    }

    private static func resolveDatabaseURL(baseURL: URL?) throws -> URL {
        if let baseURL {
            return baseURL.appendingPathComponent("cache.sqlite")
        }

        guard let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first else {
            throw CocoaError(.fileNoSuchFile)
        }

        return appSupport
            .appendingPathComponent("NotionFloat", isDirectory: true)
            .appendingPathComponent("cache.sqlite")
    }
}

public enum SQLiteCacheError: Error {
    case openFailed(message: String)
    case statementFailed(message: String)
    case invalidDate(String)
}

private let SQLITE_TRANSIENT = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
