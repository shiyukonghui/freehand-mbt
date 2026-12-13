///|
/// Native entry point. The session directory holds prompt.md, config.json, task.md
/// and the transcript; flags arrive as --name value pairs.
async fn main {
  let argv = @env.args()
  let session = flag_value(argv, "session", ".")
  mkdirp(session)
  let agent = Agent::new(session)
  match flag_value_opt(argv, "task") {
    Some(task) => write_text(session + "/task.md", task)
    None => ()
  }
  // run() raises on a failed turn and returns 0 (done) or 1 (error). FHSP v1
  // §2/§6 require the process to finish with exactly one stdout record.
  let id = task_id(argv, session)
  let started = now_ms()
  let code = agent.run() catch { _ => -1 }
  if code < 0 {
    // No trustworthy result exists. Keep the detail generic: env and key
    // text must never reach the terminal line.
    write_stdout(rejected_line(id, "internal_error", "the run raised before a terminal result") + "\n")
    exit(2)
  }
  let status = if code == 0 { "done" } else { "error" }
  let rc : Int32 = if code == 0 { 0 } else { 3 }
  write_stdout(result_line(agent.meta_of(), id, status, started) + "\n")
  exit(rc)
}

///|
/// FHSP v1 §4 names the session directory sessions/<task-id>. --id is an
/// override for callers that do not use that layout.
fn task_id(argv : Array[String], session : String) -> String {
  match flag_value_opt(argv, "id") {
    Some(id) => id
    None => {
      let seg = session_leaf(session)
      if seg == "" || seg == "." || seg == ".." {
        "unknown"
      } else {
        seg
      }
    }
  }
}

///|
fn session_leaf(path : String) -> String {
  let mut idx = -1
  let mut i = 0
  while i < path.length() {
    let c = path.at(i)
    if c == 47 || c == 92 {
      idx = i
    }
    i = i + 1
  }
  if idx < 0 {
    path
  } else {
    path.unsafe_substring(start=idx + 1, end=path.length())
  }
}

///|
/// The result half of FHSP v1 §2. No newline here: the caller owns the single
/// terminator, so a test can assert the record itself is exactly one line.
pub fn result_line(meta : Json, id : String, status : String, started : Double) -> String {
  let usage = obj([
    ("input", jnum(json_field_num(meta, "input_tokens"))),
    ("cached", jnum(json_field_num(meta, "cached_tokens"))),
    ("output", jnum(json_field_num(meta, "output_tokens"))),
  ])
  // Only the fields the scheduler cross-checks (§5) are mirrored here.
  let crosscheck = obj([
    ("status", jstrv(json_field_str(meta, "status"))),
    ("model_calls", jnum(json_field_num(meta, "model_calls"))),
    ("input_tokens", jnum(json_field_num(meta, "input_tokens"))),
    ("cached_tokens", jnum(json_field_num(meta, "cached_tokens"))),
    ("output_tokens", jnum(json_field_num(meta, "output_tokens"))),
  ])
  obj([
    ("v", jnum(1.0)),
    ("kind", jstrv("result")),
    ("id", jstrv(id)),
    ("status", jstrv(status)),
    ("summary", jstrv(json_field_str(meta, "finish_summary"))),
    ("turns", jnum(json_field_num(meta, "turn"))),
    ("ms", jnum((now_ms() - started).to_int64().to_double())),
    ("usage", usage),
    ("meta", crosscheck),
    ("files", obj([
      ("result", jstrv("log/result.md")),
      ("meta", jstrv(".state/meta.json")),
    ])),
  ]).stringify()
}

///|
/// The rejected half of FHSP v1 §2, with a stable, non-retryable reason (§9).
pub fn rejected_line(id : String, reason : String, detail : String) -> String {
  obj([
    ("v", jnum(1.0)),
    ("kind", jstrv("rejected")),
    ("id", jstrv(id)),
    ("reason", jstrv(reason)),
    ("detail", jstrv(detail)),
  ]).stringify()
}

///|
fn json_field_num(j : Json, key : String) -> Double {
  match jget(j, key) {
    Some(Json::Number(d, ..)) => d
    _ => 0.0
  }
}

///|
fn json_field_str(j : Json, key : String) -> String {
  match jget(j, key) {
    Some(Json::String(s)) => s
    _ => ""
  }
}

///|
fn flag_value_opt(argv : Array[String], name : String) -> String? {
  let mut i = 0
  while i < argv.length() {
    let a = argv[i]
    if a == "--" + name && i + 1 < argv.length() {
      return Some(argv[i + 1])
    }
    i = i + 1
  }
  None
}

///|
fn flag_value(argv : Array[String], name : String, fallback : String) -> String {
  match flag_value_opt(argv, name) {
    Some(v) => v
    None => fallback
  }
}
