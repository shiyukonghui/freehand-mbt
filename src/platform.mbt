///|
/// OS primitives for the js backend, reached through the Node host shim (host/freehand-mbt.mjs)
/// on globalThis.__fmb_host. FFI stubs accept only String / Int / Bool / Double / Unit, so lists
/// travel as JSON strings and binary as base64 (the moonbit-anything platform pattern).
extern "js" fn host_exists(path : String) -> Bool = "__fmb_host" "exists"

///|
extern "js" fn host_is_dir(path : String) -> Bool = "__fmb_host" "isDir"

///|
extern "js" fn host_read_text(path : String) -> String = "__fmb_host" "readText"

///|
extern "js" fn host_write_text(path : String, content : String) -> Bool = "__fmb_host" "writeText"

///|
extern "js" fn host_mkdirp(path : String) -> Bool = "__fmb_host" "mkdirp"

///|
extern "js" fn host_remove_file(path : String) -> Bool = "__fmb_host" "removeFile"

///|
extern "js" fn host_list_dir(path : String) -> String = "__fmb_host" "listDir"

///|
extern "js" fn host_read_stdin_line() -> String = "__fmb_host" "readStdinLine"

///|
extern "js" fn host_write_stdout(text : String) -> Unit = "__fmb_host" "writeStdout"

///|
extern "js" fn host_write_stderr(text : String) -> Unit = "__fmb_host" "writeStderr"

///|
extern "js" fn host_exit(code : Int32) -> Unit = "__fmb_host" "exit"

///|
extern "js" fn host_env_all() -> String = "__fmb_host" "envAll"

///|
extern "js" fn host_now_ms() -> Double = "__fmb_host" "nowMs"

///|
/// Run a process to completion; args and env travel as JSON strings.
/// Returns {"code":Int,"out":String,"err":String,"error":String?}.
extern "js" fn host_spawn(
  cmd : String,
  args_json : String,
  cwd : String,
  stdin : String,
  env_json : String
) -> String = "__fmb_host" "spawn"

///|
/// POST a JSON body. stream=true returns the SSE events instead of the body.
/// Returns {"status":Int,"ok":Bool,"body":String,"events":[[String,String]],"headers":{String:String},"error":String?}.
extern "js" fn host_http_post(
  url : String,
  headers_json : String,
  body_json : String,
  stream : Bool
) -> String = "__fmb_host" "httpPost"

///|
pub fn exists(path : String) -> Bool {
  host_exists(path)
}

///|
pub fn is_dir(path : String) -> Bool {
  host_is_dir(path)
}

///|
/// File contents as text; "" when the file is missing or unreadable.
pub fn read_text(path : String) -> String {
  host_read_text(path)
}

///|
pub fn write_text(path : String, content : String) -> Unit {
  let _ = host_write_text(path, content)
}

///|
pub fn mkdirp(path : String) -> Unit {
  let _ = host_mkdirp(path)
}

///|
pub fn remove_file(path : String) -> Unit {
  let _ = host_remove_file(path)
}

///|
/// Entry names of a directory; empty when it is missing.
pub fn list_dir(path : String) -> Array[String] {
  let out : Array[String] = []
  let raw = host_list_dir(path)
  if raw.length() == 0 {
    return out
  }
  match parse(raw.to_string_view()) {
    Some(Json::Array(items)) => {
      for item in items {
        match item {
          Json::String(name)  => out.push(name)
          _ => ()
        }
      }
    }
    _ => ()
  }
  out
}

///|
/// One line from stdin without its terminator; None at end of input.
pub fn read_stdin_line() -> String? {
  let raw = host_read_stdin_line()
  if raw == "0" {
    None
  } else {
    Some(raw.unsafe_substring(start=1, end=raw.length()))
  }
}

///|
pub fn write_stdout(text : String) -> Unit {
  host_write_stdout(text)
}

///|
pub fn write_stderr(text : String) -> Unit {
  host_write_stderr(text)
}

///|
pub fn exit(code : Int32) -> Unit {
  host_exit(code)
}

///|
/// Milliseconds since the epoch (the clock the trace and meta timestamps use).
pub fn now_ms() -> Double {
  host_now_ms()
}

///|
/// The whole environment as a JSON object.
pub fn env_all() -> String {
  host_env_all()
}

///|
pub struct SpawnResult {
  code : Int32
  out : String
  err : String
  error : String?
}

///|
pub fn SpawnResult::ok(self : SpawnResult) -> Bool {
  self.code == 0 && self.error is None
}

///|
pub fn spawn(
  cmd : String,
  args : Array[String],
  cwd : String,
  stdin : String,
  env_json : String
) -> SpawnResult {
  let raw = host_spawn(cmd, json_strings(args), cwd, stdin, env_json)
  parse_spawn(raw)
}

///|
/// Run with no working directory, input or environment overrides.
pub fn spawn_simple(cmd : String, args : Array[String]) -> SpawnResult {
  spawn(cmd, args, "", "", "{}")
}

///|
fn json_strings(items : Array[String]) -> String {
  let arr : Array[Json] = []
  for item in items {
    arr.push(Json::Json(item))
  }
  Json::array(arr).stringify(),
}

///|
fn parse_spawn(raw : String) -> SpawnResult {
  let mut code = -1
  let mut out = ""
  let mut err = ""
  let mut error : String? = None
  match parse(raw.to_string_view()) {
    Some(j) => {
      match jget(j, "code") {
        Some(Json::Number(d, ..)) => code = d.to_int()
        _ => ()
      }
      match jget(j, "out") {
        Some(Json::String(s)) => out = s
        _ => ()
      }
      match jget(j, "err") {
        Some(Json::String(s)) => err = s
        _ => ()
      }
      match jget(j, "error") {
        Some(Json::String(s)) => error = Some(s)
        _ => ()
      }
    }
    None => error = Some("unparsable spawn result: " + raw)
  }
  { code, out, err, error, }
}

///|
/// POST a JSON body; returns the parsed host result as JSON.
pub fn http_post(
  url : String,
  headers_json : String,
  body_json : String,
  stream : Bool
) -> Json {
  match parse(host_http_post(url, headers_json, body_json, stream).to_string_view()) {
    Some(j) => j
    None => obj([("error", jstrv("unparsable http result")), ("status", jnum(0.0)), ("ok", jboolv(false))])
  }
}
