import AppKit
import SQLite3
#if canImport(SignalCore)
import SignalCore
#endif

// Deliberately narrow read-only projection for the local desktop version.
// A missing database, unexpected schema, or stale active record is not a negative signal.
public enum CodexSignals {
    public static func read() -> Reading {
        let apps = NSRunningApplication.runningApplications(withBundleIdentifier: Origin.codex.bundleID)
        guard !apps.isEmpty else { return .closed }
        let launched = apps.compactMap(\.launchDate).min()
        return snapshot(home: FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".codex"), launched: launched)
    }

    private static func attach(_ file: URL, as schema: String, to db: OpaquePointer) -> Bool {
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(db,"ATTACH DATABASE ? AS \(schema)",-1,&statement,nil)==SQLITE_OK else { return false }
        defer { sqlite3_finalize(statement) }
        return (file.absoluteString+"?mode=ro").withCString { path in
            sqlite3_bind_text(statement,1,path,-1,nil)==SQLITE_OK && sqlite3_step(statement)==SQLITE_DONE
                && sqlite3_db_readonly(db,schema)==1
        }
    }

    public static func snapshot(home: URL, launched: Date? = nil) -> Reading {
        let catalog=home.appendingPathComponent("sqlite/codex.db")
        let history=home.appendingPathComponent("thread_history_1.sqlite")
        guard FileManager.default.isReadableFile(atPath: catalog.path),
              FileManager.default.isReadableFile(atPath: history.path) else {return .unknown(.unavailable)}
        var connection: OpaquePointer?
        let result=sqlite3_open_v2(catalog.path,&connection,SQLITE_OPEN_READONLY|SQLITE_OPEN_NOMUTEX|SQLITE_OPEN_URI,nil)
        defer { if connection != nil {sqlite3_close_v2(connection)} }
        guard result == SQLITE_OK,let db=connection else {return .unknown(.unavailable)}
        sqlite3_busy_timeout(db,120)
        guard sqlite3_exec(db,"PRAGMA query_only=ON; PRAGMA trusted_schema=OFF; PRAGMA temp_store=MEMORY",nil,nil,nil)==SQLITE_OK else {return .unknown(.incompatible)}
        guard sqlite3_db_readonly(db,"main")==1, attach(history,as:"history",to:db) else {return .unknown(.unavailable)}
        var query: OpaquePointer?
        // Keep identifiers in SQLite. No extraction of questions, text, options, answers or titles.
        // observed_at_ms is a snapshot time, not a heartbeat. Long-lived questions can
        // be quiet for hours. Ignore old desktop instances, not old questions.
        // The nested questionItemId is a JSON-encoded array in the reply envelope.
        // Match a quoted call id (including its boundaries), within the same turn.
        let sql="""
        WITH active AS MATERIALIZED (
            SELECT a.thread_id, a.observed_at_ms,
            (SELECT h.turn_id FROM history.thread_turns h WHERE h.thread_id=a.thread_id
             ORDER BY h.rollout_ordinal DESC LIMIT 1) AS latest
            FROM active_chat_turns a WHERE a.observed_at_ms >= ?1
        ), turns AS MATERIALIZED (
            SELECT t.thread_id,t.turn_id,t.status,
                   t.status IS NULL OR a.observed_at_ms > (unixepoch()+60)*1000 AS stale
            FROM active a LEFT JOIN history.thread_turns t
              ON t.thread_id=a.thread_id AND t.turn_id=a.latest
        ), pending AS MATERIALIZED (
            SELECT q.thread_id,q.turn_id,q.rollout_ordinal
            -- Keep the small list of turns on the outside of the indexed lookup.
            FROM turns t CROSS JOIN history.thread_items q
              ON q.thread_id=t.thread_id AND q.turn_id=t.turn_id
            WHERE NOT t.stale AND t.status='inProgress' AND q.item_type='agentMessage'
              AND json_array_length(q.item_json,'$.questions')>0
              AND NOT EXISTS (
                SELECT 1 FROM history.thread_items u
                WHERE u.thread_id=q.thread_id AND u.turn_id=q.turn_id AND u.item_type='userMessage'
                  AND u.rollout_ordinal>q.rollout_ordinal
                  AND instr(u.item_json, '<send_user_message_question_reply>')>0
                  AND instr(u.item_json, 'questionItemId')>0
                  AND instr(u.item_json, char(92,92,92,34) || q.item_id || char(92,92,92,34))>0
                  AND instr(u.item_json, '</send_user_message_question_reply>')>0)
            LIMIT 2
        )
        SELECT count(*), EXISTS(SELECT 1 FROM turns WHERE stale),
               max(thread_id),max(turn_id),max(rollout_ordinal)
        FROM pending
        """
        let rc=sqlite3_prepare_v2(db,sql,-1,&query,nil)
        guard rc==SQLITE_OK else {return .unknown(rc==SQLITE_BUSY ? .unavailable : .incompatible)}
        defer {sqlite3_finalize(query)}
        let cutoff = Int64((launched?.timeIntervalSince1970 ?? 0) * 1000) - 2000
        guard sqlite3_bind_int64(query,1,cutoff)==SQLITE_OK,
              sqlite3_stmt_readonly(query)==1,sqlite3_step(query)==SQLITE_ROW else {return .unknown(.unavailable)}
        let count = sqlite3_column_int(query,0)
        let stale = sqlite3_column_int(query,1) != 0
        if count == 0 { return stale ? .unknown(.stale) : .clear }
        guard count == 1, !stale, let query else { return .active }
        return awaitingHistory(home:home, db:db, pending:query) ? .syncing : .active
    }

    // While Codex compacts a turn, it can accept input well before the reply is
    // visible in history. A submission alone cannot prove which question it answers.
    // Pause only for one outstanding group, until history advances or the window
    // expires. Any missing, locked or incompatible optional log leaves the light on.
    private static func awaitingHistory(home: URL, db: OpaquePointer, pending: OpaquePointer) -> Bool {
        let events = home.appendingPathComponent("logs_2.sqlite")
        guard FileManager.default.isReadableFile(atPath:events.path),
              attach(events,as:"events",to:db) else { return false }
        let sql = """
        SELECT EXISTS (
            SELECT 1 FROM history.thread_items q
            JOIN events.logs c ON c.thread_id=q.thread_id
            JOIN events.logs s ON s.thread_id=c.thread_id AND s.process_uuid=c.process_uuid
            WHERE q.thread_id=?1 AND q.turn_id=?2 AND q.rollout_ordinal=?3
              AND c.ts BETWEEN unixepoch()-180 AND unixepoch()
              AND c.target='codex_core::compact_remote_v2::attempt'
              AND instr(c.feedback_log_body,'turn.id=' || q.turn_id || '}:run_auto_compact{')>0
              AND c.ts*1000 + c.ts_nanos/1000000 >= q.created_at_ms
              AND s.ts BETWEEN c.ts AND unixepoch()
              AND (s.ts,s.ts_nanos) > (c.ts,c.ts_nanos)
              AND s.target='codex_core::session::handlers'
              AND instr(s.feedback_log_body,'Submission thread_id=' || q.thread_id || ' submission_id=')>0
              AND instr(s.feedback_log_body,'operation="turn_input"')>0
              AND instr(s.feedback_log_body,'op=TurnInput {')>0
              AND NOT EXISTS (
                SELECT 1 FROM history.thread_items n
                WHERE n.thread_id=q.thread_id AND n.turn_id=q.turn_id
                  AND n.rollout_ordinal>q.rollout_ordinal
                  AND (n.item_type!='contextCompaction' OR n.completed_at_ms IS NOT NULL)
              )
        )
        """
        var check: OpaquePointer?
        guard sqlite3_prepare_v2(db,sql,-1,&check,nil)==SQLITE_OK else { return false }
        defer { sqlite3_finalize(check) }
        for index: Int32 in 1...3 {
            guard sqlite3_bind_value(check,index,sqlite3_column_value(pending,index+1))==SQLITE_OK else { return false }
        }
        return sqlite3_stmt_readonly(check)==1 && sqlite3_step(check)==SQLITE_ROW && sqlite3_column_int(check,0)==1
    }
}
