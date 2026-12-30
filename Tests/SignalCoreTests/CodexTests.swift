import Foundation
import SQLite3
import MacSignals
import SignalCore

func codexChecks() throws {
    let root = try tempFolder()
    defer { try? FileManager.default.removeItem(at:root) }
    equal(CodexSignals.snapshot(home:root),.unknown(.unavailable))
    let dbDir = root.appendingPathComponent("sqlite")
    try FileManager.default.createDirectory(at:dbDir,withIntermediateDirectories:true)
    let catalog = dbDir.appendingPathComponent("codex.db")
    let history = root.appendingPathComponent("thread_history_1.sqlite")
    var db: OpaquePointer?
    guard sqlite3_open(catalog.path,&db) == SQLITE_OK else { throw DeviceProblem.backup }
    defer { sqlite3_close(db) }
    func run(_ sql:String) throws {
        guard sqlite3_exec(db,sql,nil,nil,nil) == SQLITE_OK else { throw DeviceProblem.backup }
    }
    func value() -> Reading { CodexSignals.snapshot(home:root) }
    func addQuestion(_ chat:String,_ id:String,_ offset:Int) throws {
        try run("""
        INSERT INTO h.thread_items VALUES ('\(chat)','t','\(id)',\(offset),'agentMessage',
            json_object('id','\(id)','questions',json_array(json_object('header','test')),'delivery','async'));
        """)
    }
    func reply(_ chat:String,_ id:String,_ offset:Int, count:Int = 1) throws {
        let answers = try (0..<count).map { index in
            let qid = try JSONSerialization.data(withJSONObject:["request_user_input_async",id,index])
            return ["questionItemId":String(decoding:qid,as:UTF8.self),"answer":"fixture"]
        }
        let payload = try JSONSerialization.data(withJSONObject:answers)
        let response = "<send_user_message_question_reply>\n" + String(decoding:payload,as:UTF8.self) + "\n</send_user_message_question_reply>"
        let msg = try JSONSerialization.data(withJSONObject:["content":[["type":"text","text":response]]],options:[.withoutEscapingSlashes])
        try run("INSERT INTO h.thread_items(thread_id,turn_id,item_id,rollout_ordinal,item_type,item_json) VALUES ('\(chat)','t','u\(offset)',\(offset),'userMessage','\(String(decoding:msg,as:UTF8.self))')")
    }
    try run("""
    CREATE TABLE active_chat_turns(thread_id TEXT PRIMARY KEY,observed_at_ms INTEGER);
    ATTACH DATABASE '\(history.path)' AS h;
    CREATE TABLE h.thread_turns(thread_id TEXT, turn_id TEXT, status TEXT, rollout_ordinal INTEGER);
    CREATE TABLE h.thread_items(thread_id TEXT, turn_id TEXT, item_id TEXT, rollout_ordinal INTEGER, item_type TEXT, item_json TEXT);
    """)
    equal(value(),.clear)
    try run("INSERT INTO active_chat_turns VALUES ('A',(unixepoch()-7200)*1000)")
    equal(value(),.unknown(.stale))
    try run("INSERT INTO h.thread_turns VALUES ('A','t','inProgress',0)")
    try run("INSERT INTO h.thread_items VALUES ('A','t','text',0,'agentMessage','{\"text\":\"maybe?\",\"questions\":null}')")
    equal(value(),.clear)
    try addQuestion("A","call_1",1)
    equal(value(),.active)
    equal(CodexSignals.snapshot(home:root,launched:Date()),.clear)
    try run("INSERT INTO h.thread_items VALUES ('A','t','user',2,'userMessage','{}')")
    equal(value(),.active)
    try reply("A","call_11",3)
    equal(value(),.active)
    try addQuestion("A","call_2",4)
    try reply("A","call_1",5)
    equal(value(),.active)
    try run("INSERT INTO active_chat_turns VALUES ('B',unixepoch()*1000); INSERT INTO h.thread_turns VALUES ('B','t','inProgress',0)")
    try addQuestion("B","call_3",1)
    try reply("A","call_2",6)
    equal(value(),.active)
    try reply("B","call_3",2)
    equal(value(),.clear)
    try addQuestion("A","call_4",7)
    equal(value(),.active)
    try run("UPDATE h.thread_turns SET status='interrupted' where thread_id='A'")
    equal(value(),.clear)
    try run("UPDATE h.thread_turns SET status='inProgress' where thread_id='A'; INSERT INTO h.thread_turns VALUES ('A','new','completed',10)")
    equal(value(),.clear)
    try run("DROP TABLE h.thread_items")
    equal(value(),.unknown(.incompatible))

    try compactingTurnChecks()
    func compactingTurnChecks() throws {
        let logs = root.appendingPathComponent("logs_2.sqlite")
        try run("""
        DELETE FROM active_chat_turns;
        DELETE FROM h.thread_turns;
        INSERT INTO active_chat_turns VALUES ('A',(unixepoch()-600)*1000);
        INSERT INTO h.thread_turns VALUES ('A','t','inProgress',0);
        CREATE TABLE h.thread_items(thread_id TEXT, turn_id TEXT, item_id TEXT, rollout_ordinal INTEGER,
            item_type TEXT, item_json TEXT, created_at_ms INTEGER, completed_at_ms INTEGER);
        INSERT INTO h.thread_items VALUES ('A','t','call_5',1,'agentMessage',
            json_object('id','call_5','questions',json_array(json_object('header','one'),json_object('header','two')),'delivery','async'),
            (unixepoch()-130)*1000,(unixepoch()-129)*1000);
        """)
        equal(value(),.active) // No logs database.
        try run("ATTACH DATABASE '\(logs.path)' AS l; CREATE TABLE l.logs(thread_id TEXT)")
        equal(value(),.active) // Incompatible optional schema.
        try run("""
        DROP TABLE l.logs;
        CREATE TABLE l.logs(thread_id TEXT, ts INTEGER, ts_nanos INTEGER, target TEXT, process_uuid TEXT, feedback_log_body TEXT);
        """)
        func events(compact:Int? = 40, input:Int? = 20, turn:String = "t",
                    chat:String = "A", process:String = "P") throws {
            try run("DELETE FROM l.logs")
            if let compact {
                try run("""
                INSERT INTO l.logs VALUES ('A',unixepoch()-\(compact),100,'codex_core::compact_remote_v2::attempt','P',
                    'run_turn{conversation.id=A turn.id=\(turn)}:run_auto_compact{reason=ContextLimit phase=MidTurn}: ... turn_id=\(turn) rewritten_outputs=1');
                """)
            }
            if let input {
                try run("""
                INSERT INTO l.logs VALUES ('\(chat)',unixepoch()-\(input),200,'codex_core::session::handlers','\(process)',
                    'session_loop{thread_id=\(chat)}: Submission thread_id=\(chat) submission_id=S operation="turn_input" parent_turn_id=None root_turn_id=None op=TurnInput { }');
                """)
            }
        }
        try events(input:nil)
        equal(value(),.active)
        try events(compact:nil)
        equal(value(),.active)
        try events(chat:"B")
        equal(value(),.active)
        try events(turn:"t2")
        equal(value(),.active)
        try events(process:"Q")
        equal(value(),.active)
        try events(compact:150) // Before the question, within the pause window.
        equal(value(),.active)
        try events(input:60) // Before compaction.
        equal(value(),.active)
        try events()
        try run("""
        UPDATE l.logs SET feedback_log_body='no submission operation="turn_input"' WHERE target='codex_core::session::handlers';
        """)
        equal(value(),.active)
        try run("UPDATE h.thread_items SET created_at_ms=(unixepoch()-400)*1000")
        try events(compact:250,input:200)
        equal(value(),.active)
        try events(compact:102,input:86)
        equal(value(),.syncing) // Two questions in one request.
        try run("""
        INSERT INTO active_chat_turns VALUES ('B',unixepoch()*1000);
        INSERT INTO h.thread_turns VALUES ('B','t','inProgress',0);
        INSERT INTO h.thread_items SELECT 'B',turn_id,'call_6',1,item_type,json_set(item_json,'$.id','call_6'),
            created_at_ms,completed_at_ms FROM h.thread_items WHERE thread_id='A';
        """)
        equal(value(),.active)
        try run("DELETE FROM active_chat_turns WHERE thread_id='B'")
        equal(value(),.syncing)
        try run("""
        INSERT INTO h.thread_items VALUES ('A','t','compaction',2,'contextCompaction','{}',(unixepoch()-102)*1000,NULL);
        """)
        equal(value(),.syncing)
        try run("UPDATE h.thread_items SET completed_at_ms=unixepoch()*1000 WHERE item_id='compaction'")
        equal(value(),.active)
        try run("DELETE FROM h.thread_items WHERE item_id='compaction'")
        try run("""
        INSERT INTO h.thread_items VALUES ('A','t','u2',2,'userMessage','{}',(unixepoch()-10)*1000,(unixepoch()-10)*1000);
        """)
        equal(value(),.active)
        try run("DELETE FROM h.thread_items WHERE item_id='u2'")
        equal(value(),.syncing)
        try reply("A","call_5",3,count:2)
        equal(value(),.clear)
    }
}
