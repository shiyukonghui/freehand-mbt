///|
/// Native entry point. The session directory holds prompt.md, config.json, task.md
/// and the transcript; flags arrive as --name value pairs.
async fn main {
  let argv = @env.args()
  let session = flag_value(argv, "session", ".")
  mkdirp(session)
  let agent = Agent::new(session)
  // Read-only progress viewer: `--web PORT` serves the session files without running a task.
  match flag_value_opt(argv, "web") {
    Some(raw_port) => {
      let port = @string.parse_int(raw_port) catch { _ => -1 }
      if port < 1 || port > 65535 {
        write_stderr("freehand-mbt: --web needs a port between 1 and 65535\n")
        exit(2)
      }
      serve_progress_web(session, port)
      return
    }
    None => ()
  }
  // FHSP v1 §1/§3: the scheduler sends the signed task as one stdin line and
  // never through argv. --task stays as a fallback for unwrapped local runs.
  let mut task_text : String? = None
  let mut task_identity : String? = None
  match read_stdin_line() {
    Some(raw) => {
      // The id is unauthenticated while verification fails, so echo only the
      // envelope's own id -- never its text, which could carry a credential.
      let raw_id = envelope_id(raw)
      match flag_value_opt(argv, "gateway-key") {
        None => {
          write_stdout(rejected_line(raw_id, "bad_signature", "no pinned gateway key (--gateway-key)") + "\n")
          exit(2)
        }
        Some(key) => {
          if key.length() != 64 {
            write_stdout(rejected_line(raw_id, "bad_signature", "gateway key must be 32-byte hex") + "\n")
            exit(2)
          }
          match verify_envelope(raw, key, now_ms().to_int64()) {
            Ok(task) => {
              task_text = Some(task.text)
              task_identity = Some(task.id)
            }
            Err(reject) => {
              write_stdout(rejected_line(raw_id, reject_code(reject), reject.to_string()) + "\n")
              exit(2)
            }
          }
        }
      }
    }
    None => ()
  }
  match task_text {
    Some(text) => write_text(session + "/task.md", text)
    None => match flag_value_opt(argv, "task") {
      Some(task) => write_text(session + "/task.md", task)
      None => ()
    }
  }
  let id = match task_identity {
    Some(tid) => tid
    None => task_id(argv, session)
  }
  // Headless hooks run from the saved workdir, like FreeHand's run_headless.
  let hooks_cwd = match parse(read_text(session + "/config.json").to_string_view()) {
    Some(Json::Object(cf)) => match cf.get("workdir") {
      Some(Json::String(s)) => if s.length() > 0 { s } else { "." }
      _ => "."
    }
    _ => "."
  }
  hooks_attach(agent, session, hooks_cwd)
  let started = now_ms()
  let run_res = try Ok(agent.run()) catch { e => Err(e) }
  let code = match run_res {
    Ok(c) => c
    Err(e) => {
      // Protocol internal error (§6): no fabricated business rejection envelope.
      write_stderr("freehand-mbt internal error: " + describe_error(e) + "\n")
      exit(4)
      4
    }
  }
  let mut status = str_of_json(jgetv(agent.meta_of(), "status"))
  if code != 0 || status != "done" {
    status = "error"
    agent.meta.val = set_obj_field(agent.meta_of(), "status", jstrv("error"))
    let summary = str_of_json(jgetv(agent.meta_of(), "finish_summary"))
    write_text_atomic(agent.h + "/log/result.md", "# error\n\n" + summary + "\n")
    agent.save_meta()
  }
  let rc : Int32 = if code == 0 && status == "done" { 0 } else { 3 }
  write_stdout(result_line(agent.meta_of(), id, status, started) + "\n")
  exit(rc)
}

///|
/// FHSP v1 §2.2 fixes the freshness window at ±120 s. The scheduler signs with
/// the same clock, so no per-run tuning belongs here.
pub fn verify_envelope(raw : String, gateway_key_hex : String, now : Int64) -> Result[Task, Reject] {
  let window_ms : Int64 = 120000
  let gate = Gate::new(gateway_key_hex, window_ms)
  gate.accept(raw, now)
}

///|
/// The id is unauthenticated while verification fails (§9). Echo only the
/// envelope's own id, never its raw text, which could carry a credential.
pub fn envelope_id(raw : String) -> String {
  match parse(raw.to_string_view()) {
    Some(Json::Object(fields)) => match fields.get("id") {
      Some(Json::String(s)) => s
      _ => "null"
    }
    _ => "null"
  }
}

///|
/// Reject::to_string is human prose; the terminal line needs the stable wire
/// codes of §9. Keep the mapping next to the input side, not in the verifier.
pub fn reject_code(reject : Reject) -> String {
  match reject {
    UnsupportedVersion => "unsupported_version"
    UnsupportedKind => "unsupported_kind"
    BadJson => "bad_json"
    MissingField => "missing_field"
    BadTimestamp => "bad_timestamp"
    StaleTimestamp => "stale_timestamp"
    ReplayedNonce => "replayed_nonce"
    DuplicateTask => "duplicate_task"
    BadSignature => "bad_signature"
  }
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
