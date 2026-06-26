import Foundation
import SQLite3

private let SQLITE_TRANSIENT = unsafeBitCast(-1, to: sqlite3_destructor_type.self)

/// Thin wrapper over the system SQLite library. All access is funneled through a
/// single serial queue so the tracking engine (writes) and the UI (reads) never race.
final class Database {
    static let shared = Database()

    private var db: OpaquePointer?
    private let queue = DispatchQueue(label: "com.local.rizeclone.db")

    var fileURL: URL

    private init() {
        let dir = FileManager.default
            .urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("RizeClone", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        fileURL = dir.appendingPathComponent("rize.sqlite")

        queue.sync {
            if sqlite3_open(fileURL.path, &db) != SQLITE_OK {
                fatalError("Unable to open database at \(fileURL.path)")
            }
            exec("PRAGMA journal_mode=WAL;")
            exec("PRAGMA synchronous=NORMAL;")
            createSchema()
        }
    }

    private func createSchema() {
        exec("""
        CREATE TABLE IF NOT EXISTS segments (
            id INTEGER PRIMARY KEY AUTOINCREMENT,
            start REAL NOT NULL,
            end REAL NOT NULL,
            app_bundle TEXT NOT NULL,
            app_name TEXT NOT NULL,
            title TEXT NOT NULL,
            url TEXT NOT NULL,
            domain TEXT NOT NULL,
            category TEXT NOT NULL,
            productivity INTEGER NOT NULL
        );
        """)
        exec("CREATE INDEX IF NOT EXISTS idx_segments_start ON segments(start);")
        exec("""
        CREATE TABLE IF NOT EXISTS category_rules (
            id INTEGER PRIMARY KEY AUTOINCREMENT,
            kind TEXT NOT NULL,        -- 'bundle' or 'domain'
            pattern TEXT NOT NULL,
            category TEXT NOT NULL,
            productivity INTEGER NOT NULL,
            UNIQUE(kind, pattern)
        );
        """)
        exec("""
        CREATE TABLE IF NOT EXISTS ai_cache (
            signature TEXT PRIMARY KEY,
            category TEXT NOT NULL,
            intent TEXT NOT NULL,
            productivity INTEGER NOT NULL,
            confidence REAL NOT NULL,
            updated_at REAL NOT NULL
        );
        """)
        migrate()
    }

    /// Add columns introduced after the first release. Safe to run every launch.
    private func migrate() {
        for (col, decl) in [
            ("intent", "TEXT DEFAULT ''"),
            ("confidence", "REAL DEFAULT 0"),
            ("source", "TEXT DEFAULT 'rule'"),
            ("signature", "TEXT DEFAULT ''")
        ] where !columnExists(table: "segments", column: col) {
            exec("ALTER TABLE segments ADD COLUMN \(col) \(decl);")
        }
        exec("CREATE INDEX IF NOT EXISTS idx_segments_signature ON segments(signature);")
    }

    private func columnExists(table: String, column: String) -> Bool {
        var found = false
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, "PRAGMA table_info(\(table));", -1, &stmt, nil) == SQLITE_OK else { return false }
        defer { sqlite3_finalize(stmt) }
        while sqlite3_step(stmt) == SQLITE_ROW {
            if let c = sqlite3_column_text(stmt, 1), String(cString: c) == column { found = true; break }
        }
        return found
    }

    @discardableResult
    private func exec(_ sql: String) -> Bool {
        var err: UnsafeMutablePointer<CChar>?
        if sqlite3_exec(db, sql, nil, nil, &err) != SQLITE_OK {
            if let err = err { NSLog("SQL error: \(String(cString: err))"); sqlite3_free(err) }
            return false
        }
        return true
    }

    // MARK: - Segment writes

    private static let insertSQL = """
    INSERT INTO segments (start,end,app_bundle,app_name,title,url,domain,category,productivity,intent,confidence,source,signature)
    VALUES (?,?,?,?,?,?,?,?,?,?,?,?,?);
    """

    private func bindInsert(_ stmt: OpaquePointer?, _ s: Segment) {
        sqlite3_bind_double(stmt, 1, s.start.timeIntervalSince1970)
        sqlite3_bind_double(stmt, 2, s.end.timeIntervalSince1970)
        bindText(stmt, 3, s.appBundleId)
        bindText(stmt, 4, s.appName)
        bindText(stmt, 5, s.title)
        bindText(stmt, 6, s.url)
        bindText(stmt, 7, s.domain)
        bindText(stmt, 8, s.category)
        sqlite3_bind_int(stmt, 9, Int32(s.productivity.rawValue))
        bindText(stmt, 10, s.intent)
        sqlite3_bind_double(stmt, 11, s.confidence)
        bindText(stmt, 12, s.source)
        bindText(stmt, 13, Categorizer.shared.signature(bundleId: s.appBundleId, domain: s.domain, title: s.title))
    }

    func insertSegment(_ s: Segment) {
        queue.sync {
            var stmt: OpaquePointer?
            guard sqlite3_prepare_v2(db, Database.insertSQL, -1, &stmt, nil) == SQLITE_OK else { return }
            defer { sqlite3_finalize(stmt) }
            bindInsert(stmt, s)
            sqlite3_step(stmt)
        }
    }

    /// Insert and return the new row id (used for the live "open" segment).
    func insertSegmentReturningId(_ s: Segment) -> Int64 {
        queue.sync {
            var stmt: OpaquePointer?
            guard sqlite3_prepare_v2(db, Database.insertSQL, -1, &stmt, nil) == SQLITE_OK else { return 0 }
            defer { sqlite3_finalize(stmt) }
            bindInsert(stmt, s)
            guard sqlite3_step(stmt) == SQLITE_DONE else { return 0 }
            return sqlite3_last_insert_rowid(db)
        }
    }

    func updateSegmentEnd(id: Int64, end: Date) {
        queue.sync {
            let sql = "UPDATE segments SET end=? WHERE id=?;"
            var stmt: OpaquePointer?
            guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else { return }
            defer { sqlite3_finalize(stmt) }
            sqlite3_bind_double(stmt, 1, end.timeIntervalSince1970)
            sqlite3_bind_int64(stmt, 2, id)
            sqlite3_step(stmt)
        }
    }

    func deleteSegment(id: Int64) {
        queue.sync {
            let sql = "DELETE FROM segments WHERE id=?;"
            var stmt: OpaquePointer?
            guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else { return }
            defer { sqlite3_finalize(stmt) }
            sqlite3_bind_int64(stmt, 1, id)
            sqlite3_step(stmt)
        }
    }

    // MARK: - Segment reads

    func segments(from: Date, to: Date) -> [Segment] {
        queue.sync {
            var result: [Segment] = []
            let sql = "SELECT id,start,end,app_bundle,app_name,title,url,domain,category,productivity,intent,confidence,source FROM segments WHERE end > ? AND start < ? ORDER BY start ASC;"
            var stmt: OpaquePointer?
            guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else { return result }
            defer { sqlite3_finalize(stmt) }
            sqlite3_bind_double(stmt, 1, from.timeIntervalSince1970)
            sqlite3_bind_double(stmt, 2, to.timeIntervalSince1970)
            while sqlite3_step(stmt) == SQLITE_ROW {
                let seg = Segment(
                    id: sqlite3_column_int64(stmt, 0),
                    start: Date(timeIntervalSince1970: sqlite3_column_double(stmt, 1)),
                    end: Date(timeIntervalSince1970: sqlite3_column_double(stmt, 2)),
                    appBundleId: colText(stmt, 3),
                    appName: colText(stmt, 4),
                    title: colText(stmt, 5),
                    url: colText(stmt, 6),
                    domain: colText(stmt, 7),
                    category: colText(stmt, 8),
                    productivity: Productivity(rawValue: Int(sqlite3_column_int(stmt, 9))) ?? .neutral,
                    intent: colText(stmt, 10),
                    confidence: sqlite3_column_double(stmt, 11),
                    source: colText(stmt, 12)
                )
                result.append(seg)
            }
            return result
        }
    }

    /// Distinct dates (start of day, local) that have any tracked data, newest first.
    func trackedDays(limit: Int = 60) -> [Date] {
        queue.sync {
            var result: [Date] = []
            let sql = "SELECT start FROM segments ORDER BY start DESC;"
            var stmt: OpaquePointer?
            guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else { return result }
            defer { sqlite3_finalize(stmt) }
            var seen = Set<Date>()
            let cal = Calendar.current
            while sqlite3_step(stmt) == SQLITE_ROW {
                let day = cal.startOfDay(for: Date(timeIntervalSince1970: sqlite3_column_double(stmt, 0)))
                if !seen.contains(day) {
                    seen.insert(day)
                    result.append(day)
                    if result.count >= limit { break }
                }
            }
            return result
        }
    }

    // MARK: - AI classification cache

    /// Distinct activity signatures not yet classified by AI or the user, with a
    /// representative app/domain/title and enough accumulated time to be worth a call.
    func distinctUnclassifiedSignatures(since: Date, minDuration: TimeInterval, limit: Int = 40) -> [ClassifyItem] {
        queue.sync {
            var result: [ClassifyItem] = []
            let sql = """
            SELECT signature, app_name, domain, title, SUM(end-start) AS dur
            FROM segments
            WHERE start >= ? AND signature != '' AND source != 'user'
              AND signature NOT IN (SELECT signature FROM ai_cache)
            GROUP BY signature
            HAVING dur >= ?
            ORDER BY dur DESC
            LIMIT ?;
            """
            var stmt: OpaquePointer?
            guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else { return result }
            defer { sqlite3_finalize(stmt) }
            sqlite3_bind_double(stmt, 1, since.timeIntervalSince1970)
            sqlite3_bind_double(stmt, 2, minDuration)
            sqlite3_bind_int(stmt, 3, Int32(limit))
            while sqlite3_step(stmt) == SQLITE_ROW {
                result.append(ClassifyItem(id: colText(stmt, 0),
                                           app: colText(stmt, 1),
                                           domain: colText(stmt, 2),
                                           title: colText(stmt, 3)))
            }
            return result
        }
    }

    func upsertAICache(signature: String, category: String, intent: String,
                       productivity: Productivity, confidence: Double) {
        queue.sync {
            let sql = """
            INSERT OR REPLACE INTO ai_cache (signature,category,intent,productivity,confidence,updated_at)
            VALUES (?,?,?,?,?,?);
            """
            var stmt: OpaquePointer?
            guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else { return }
            defer { sqlite3_finalize(stmt) }
            bindText(stmt, 1, signature)
            bindText(stmt, 2, category)
            bindText(stmt, 3, intent)
            sqlite3_bind_int(stmt, 4, Int32(productivity.rawValue))
            sqlite3_bind_double(stmt, 5, confidence)
            sqlite3_bind_double(stmt, 6, Date().timeIntervalSince1970)
            sqlite3_step(stmt)
        }
    }

    func loadAICache() -> [String: (category: String, intent: String, productivity: Productivity, confidence: Double)] {
        queue.sync {
            var out: [String: (String, String, Productivity, Double)] = [:]
            let sql = "SELECT signature,category,intent,productivity,confidence FROM ai_cache;"
            var stmt: OpaquePointer?
            guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else { return out }
            defer { sqlite3_finalize(stmt) }
            while sqlite3_step(stmt) == SQLITE_ROW {
                out[colText(stmt, 0)] = (colText(stmt, 1), colText(stmt, 2),
                                         Productivity(rawValue: Int(sqlite3_column_int(stmt, 3))) ?? .neutral,
                                         sqlite3_column_double(stmt, 4))
            }
            return out
        }
    }

    /// Stamp every matching segment with an AI classification (never overrides a user choice).
    func applyClassification(signature: String, category: String, intent: String,
                             productivity: Productivity, confidence: Double) {
        queue.sync {
            let sql = """
            UPDATE segments SET category=?, intent=?, productivity=?, confidence=?, source='ai'
            WHERE signature=? AND source!='user';
            """
            var stmt: OpaquePointer?
            guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else { return }
            defer { sqlite3_finalize(stmt) }
            bindText(stmt, 1, category)
            bindText(stmt, 2, intent)
            sqlite3_bind_int(stmt, 3, Int32(productivity.rawValue))
            sqlite3_bind_double(stmt, 4, confidence)
            bindText(stmt, 5, signature)
            sqlite3_step(stmt)
        }
    }

    /// Retroactively stamp existing segments when the user reclassifies an app/site,
    /// marking them source='user' so the AI pipeline leaves them alone.
    func applyUserOverride(isBundle: Bool, pattern: String, category: String, productivity: Productivity) {
        queue.sync {
            let col = isBundle ? "app_bundle" : "domain"
            let sql = "UPDATE segments SET category=?, productivity=?, source='user' WHERE \(col)=?;"
            var stmt: OpaquePointer?
            guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else { return }
            defer { sqlite3_finalize(stmt) }
            bindText(stmt, 1, category)
            sqlite3_bind_int(stmt, 2, Int32(productivity.rawValue))
            bindText(stmt, 3, pattern)
            sqlite3_step(stmt)
        }
    }

    // MARK: - Category rule overrides

    func upsertRule(kind: String, pattern: String, category: String, productivity: Productivity) {
        queue.sync {
            let sql = """
            INSERT INTO category_rules (kind,pattern,category,productivity) VALUES (?,?,?,?)
            ON CONFLICT(kind,pattern) DO UPDATE SET category=excluded.category, productivity=excluded.productivity;
            """
            var stmt: OpaquePointer?
            guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else { return }
            defer { sqlite3_finalize(stmt) }
            bindText(stmt, 1, kind)
            bindText(stmt, 2, pattern)
            bindText(stmt, 3, category)
            sqlite3_bind_int(stmt, 4, Int32(productivity.rawValue))
            sqlite3_step(stmt)
        }
    }

    /// Returns (bundleRules, domainRules) as pattern -> (category, productivity).
    func loadRules() -> (bundle: [String: (String, Productivity)], domain: [String: (String, Productivity)]) {
        queue.sync {
            var bundle: [String: (String, Productivity)] = [:]
            var domain: [String: (String, Productivity)] = [:]
            let sql = "SELECT kind,pattern,category,productivity FROM category_rules;"
            var stmt: OpaquePointer?
            guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else { return (bundle, domain) }
            defer { sqlite3_finalize(stmt) }
            while sqlite3_step(stmt) == SQLITE_ROW {
                let kind = colText(stmt, 0)
                let pattern = colText(stmt, 1)
                let cat = colText(stmt, 2)
                let prod = Productivity(rawValue: Int(sqlite3_column_int(stmt, 3))) ?? .neutral
                if kind == "bundle" { bundle[pattern] = (cat, prod) }
                else { domain[pattern] = (cat, prod) }
            }
            return (bundle, domain)
        }
    }

    // MARK: - helpers

    private func bindText(_ stmt: OpaquePointer?, _ idx: Int32, _ value: String) {
        sqlite3_bind_text(stmt, idx, value, -1, SQLITE_TRANSIENT)
    }
    private func colText(_ stmt: OpaquePointer?, _ idx: Int32) -> String {
        guard let c = sqlite3_column_text(stmt, idx) else { return "" }
        return String(cString: c)
    }
}
