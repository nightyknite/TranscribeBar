import Foundation
import SQLite3

// Meeting headers contain metadata and chat only. Lines are stored independently
// so each final speech result costs one small transaction, regardless of duration.
final class History: @unchecked Sendable {
    enum Change {
        case create(Meeting, open: Bool)
        case header(Meeting)
        case insert(UUID, [Line], at: Int)
        case edit(UUID, Line)
        case finish(UUID)
        case delete(UUID)
    }

    private let db: OpaquePointer
    private let queue = DispatchQueue(label: "transcribebar.history", qos: .utility)
    private let encoder = JSONEncoder()
    private let decoder = JSONDecoder()

    init(legacy: URL) throws {
        let url = legacy.deletingPathExtension().appendingPathExtension("sqlite3")
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        var connection: OpaquePointer?
        guard sqlite3_open(url.path, &connection) == SQLITE_OK, let connection else {
            sqlite3_close(connection)
            throw Issue(ui("保存先を開けません。"))
        }
        db = connection
        sqlite3_busy_timeout(db, 2000)
        try query("PRAGMA foreign_keys = ON")
        try query("PRAGMA journal_mode = WAL")
        try query("PRAGMA synchronous = FULL")
        try transaction {
            var version: Int32 = 0
            try query("PRAGMA user_version") { version = sqlite3_column_int($0,0) }
            guard version == 0 else {
                guard version == 1 else { throw Issue(ui("この履歴には新しいバージョンのアプリが必要です。")) }
                return
            }
            // Schema and initial import commit together. A failed import can be retried.
            var old = [Meeting]()
            if FileManager.default.fileExists(atPath: legacy.path) {
                old = try decoder.decode([Meeting].self, from: Data(contentsOf:legacy))
            }
            try query("CREATE TABLE meetings (id TEXT PRIMARY KEY, header TEXT NOT NULL, unfinished INTEGER NOT NULL)")
            try query("""
                CREATE TABLE lines (
                    meeting TEXT NOT NULL REFERENCES meetings(id) ON DELETE CASCADE,
                    id TEXT NOT NULL, position INTEGER NOT NULL, body TEXT NOT NULL,
                    PRIMARY KEY(meeting,id))
                """)
            try query("CREATE INDEX line_order ON lines(meeting,position)")
            for meeting in old.reversed() { try apply(.create(meeting, open:false)) }
            try query("PRAGMA user_version = 1")
        }
    }

    deinit { sqlite3_close(db) }

    private func query(_ sql: String, _ values: [String] = [], row: (OpaquePointer) throws -> Void = { _ in }) throws {
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &statement, nil) == SQLITE_OK, let statement else { throw failure }
        defer { sqlite3_finalize(statement) }
        for (i, value) in values.enumerated() {
            guard sqlite3_bind_text(statement, Int32(i+1), value, -1, unsafeBitCast(-1, to: sqlite3_destructor_type.self)) == SQLITE_OK else { throw failure }
        }
        while true {
            switch sqlite3_step(statement) {
            case SQLITE_ROW: try row(statement)
            case SQLITE_DONE: return
            default: throw failure
            }
        }
    }

    private struct Busy: LocalizedError {
        let errorDescription: String?
    }
    private var failure: Error {
        let message = String(cString:sqlite3_errmsg(db))
        switch sqlite3_errcode(db) {
        case SQLITE_BUSY, SQLITE_LOCKED: return Busy(errorDescription:message)
        default: return Issue(message)
        }
    }

    private func transaction(_ work: () throws -> Void) throws {
        try query("BEGIN IMMEDIATE")
        do {
            try work()
            try query("COMMIT")
        } catch {
            try? query("ROLLBACK")
            throw error
        }
    }

    // Called once at launch before the writer is started.
    func load() throws -> ([Meeting], Set<UUID>) { try queue.sync { try readAll() } }
    private func readAll() throws -> ([Meeting], Set<UUID>) {
        var meetings = [Meeting]()
        var interrupted = Set<UUID>()
        try query("SELECT header, unfinished, id FROM meetings ORDER BY rowid DESC") { row in
            var meeting = try decode(Meeting.self, row)
            guard meeting.id.uuidString == String(cString:sqlite3_column_text(row,2)), meeting.lines.isEmpty else {
                throw Issue(ui("会議データが一致しません。"))
            }
            if sqlite3_column_int(row,1) != 0 { interrupted.insert(meeting.id) }
            try query("SELECT body,id FROM lines WHERE meeting=? ORDER BY position", [meeting.id.uuidString]) { record in
                let line = try decode(Line.self, record)
                guard line.id.uuidString == String(cString:sqlite3_column_text(record,1)) else { throw Issue(ui("発言データが一致しません。")) }
                meeting.lines.append(line)
            }
            meetings.append(meeting)
        }
        return (meetings, interrupted)
    }

    private func decode<T: Decodable>(_ type: T.Type, _ row: OpaquePointer) throws -> T {
        guard let bytes = sqlite3_column_blob(row,0) else { throw Issue(ui("空の履歴データです。")) }
        return try decoder.decode(type, from: Data(bytes:bytes,count:Int(sqlite3_column_bytes(row,0))))
    }

    private func json<T: Encodable>(_ value: T) throws -> String {
        String(decoding:try encoder.encode(value), as:UTF8.self)
    }

    private func apply(_ change: Change) throws {
        switch change {
        case .create(var meeting, let open):
            let lines = meeting.lines
            meeting.lines = []
            try query("INSERT INTO meetings VALUES (?,?,?)", [meeting.id.uuidString,try json(meeting),open ? "1" : "0"])
            if !lines.isEmpty { try apply(.insert(meeting.id,lines,at:0)) }
        case .header(let meeting):
            try query("UPDATE meetings SET header=? WHERE id=?", [try json(meeting),meeting.id.uuidString])
        case .insert(let id, let lines, let position):
            try query("UPDATE lines SET position=position+? WHERE meeting=? AND position>=?",
                      [String(lines.count),id.uuidString,String(position)])
            for (offset,line) in lines.enumerated() {
                try query("INSERT INTO lines VALUES (?,?,?,?)",
                          [id.uuidString,line.id.uuidString,String(position+offset),try json(line)])
            }
        case .edit(let id, let line):
            try query("UPDATE lines SET body=? WHERE meeting=? AND id=?", [try json(line),id.uuidString,line.id.uuidString])
        case .finish(let id):
            try query("UPDATE meetings SET unfinished=0 WHERE id=?", [id.uuidString])
        case .delete(let id):
            try query("DELETE FROM meetings WHERE id=?", [id.uuidString])
        }
        if sqlite3_changes(db) == 0 { throw Issue(ui("保存対象が見つかりません。")) }
    }

    func write(_ changes: [Change]) async throws {
        do {
            try await commit(changes)
        } catch is Busy {
            // The transaction either never began or rolled back. Retry the same
            // batch once, without letting newer changes overtake it.
            try await Task.sleep(for:.milliseconds(250))
            try await commit(changes)
        }
    }

    private func commit(_ changes: [Change]) async throws {
        try await withCheckedThrowingContinuation { completion in
            queue.async { [self] in
                do {
                    try transaction { for change in changes { try apply(change) } }
                    completion.resume()
                } catch { completion.resume(throwing:error) }
            }
        }
    }
}
