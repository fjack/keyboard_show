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
    func reply(_ chat:String,_ id:String,_ offset:Int) throws {
        let qid = try JSONSerialization.data(withJSONObject:["request_user_input_async",id,0])
        let payload = try JSONSerialization.data(withJSONObject:[["questionItemId":String(decoding:qid,as:UTF8.self),"answer":"fixture"]])
        let response = "<send_user_message_question_reply>\n" + String(decoding:payload,as:UTF8.self) + "\n</send_user_message_question_reply>"
        let msg = try JSONSerialization.data(withJSONObject:["content":[["type":"text","text":response]]],options:[.withoutEscapingSlashes])
        try run("INSERT INTO h.thread_items VALUES ('\(chat)','t','u\(offset)',\(offset),'userMessage','\(String(decoding:msg,as:UTF8.self))')")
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
}
