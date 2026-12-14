///|
/// OS primitives for the native backend, built on moonbitlang/core/async.
/// Every function that touches the outside world is async, and none of them
/// raises: the agent loop treats a failed read as missing and a failed write as
/// a no-op, so the async marker is the only thing that spreads through callers.

///|
pub async fn exists(path : String) -> Bool {
  @fs.exists(path)
}

///|
pub async fn is_dir(path : String) -> Bool {
  if !@fs.exists(path) {
    return false
  }
  @fs.kind(path) == @fs.FileKind::Directory catch {
    _ => false
  }
}

///|
/// File contents as text; "" when the file is missing or unreadable.
pub async fn read_text(path : String) -> String {
  if !@fs.exists(path) {
    return ""
  }
  @fs.read_text(path) catch {
    _ => ""
  }
}

///|
/// Write text, creating the parent directory the way the js host shim did.
pub async fn write_text(path : String, content : String) -> Unit {
  let parent = parent_of(path)
  if parent.length() > 0 {
    mkdirp(parent)
  }
  @fs.write_text(path, content) catch {
    _ => ()
  }
}

///|
pub async fn mkdirp(path : String) -> Unit {
  if path.length() == 0 || @fs.exists(path) {
    return
  }
  @fs.mkdir(path, recursive=true, allow_existing=true) catch {
    _ => ()
  }
}

///|
pub async fn remove_file(path : String) -> Unit {
  @fs.remove(path, allow_missing=true) catch {
    _ => ()
  }
}

///|
/// Entry names of a directory; empty when it is missing.
pub async fn list_dir(path : String) -> Array[String] {
  if !@fs.exists(path) {
    return []
  }
  @fs.readdir(path) catch {
    _ => []
  }
}

///|
/// Strip one leading UTF-8 BOM (U+FEFF). Some transports prepend it to guest
/// stdin; FHSP v1 requires the signed envelope to be the first character.
pub fn strip_stdin_bom(line : String) -> String {
  if line.has_prefix("\u{feff}") {
    line.unsafe_substring(start=1, end=line.length())
  } else {
    line
  }
}

///|
/// One line from stdin without its terminator; None at end of input.
pub async fn read_stdin_line() -> String? {
  let raw = @stdio.stdin.text.read_line(include_newline=false) catch {
    _ => return None
  }
  match raw {
    Some(line) => Some(strip_stdin_bom(line))
    None => None
  }
}

///|
pub async fn write_stdout(text : String) -> Unit {
  @stdio.stdout.text.write_string(text) catch {
    _ => ()
  }
}

///|
pub async fn write_stderr(text : String) -> Unit {
  @stdio.stderr.text.write_string(text) catch {
    _ => ()
  }
}

///|
pub fn exit(code : Int32) -> Unit {
  @env.exit(code)
}

///|
/// Milliseconds since the epoch (the clock the trace and meta timestamps use).
pub fn now_ms() -> Double {
  @env.now().to_double()
}

///|
/// The whole environment as a JSON object.
pub fn env_all() -> String {
  let raw = @env.get_env_vars()
  let out : Map[String, Json] = Map([])
  for k in raw.keys() {
    out[k] = jstrv(raw[k])
  }
  jobj(out).stringify()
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
/// Run a command to completion and collect its output.
pub async fn spawn(
  cmd : String,
  args : Array[String],
  cwd : String,
  stdin : String,
  env_json : String
) -> SpawnResult {
  let extra = env_of(env_json)
  let input = if stdin.length() > 0 {
    let (shared, writer) = @process.write_to_process()
    @async.with_task_group <| tg => {
      tg.spawn_bg(fn() -> Unit {
        writer.text.write_string(stdin) catch {
          _ => ()
        }
        writer.close()
      })
    }
    @process.ProcessInput::Shared(shared)
  } else {
    @process.ProcessInput::Empty
  }
  run_collect(cmd, args, extra, input, cwd)
}

///|
async fn run_collect(
  cmd : String,
  args : Array[String],
  extra : Map[String, String],
  input : @process.ProcessInput,
  cwd : String
) -> SpawnResult {
  let res = if cwd.length() > 0 {
    @process.run(
      cmd,
      args,
      extra_env=extra,
      inherit_env=true,
      stdin=input,
      stdout=@process.ProcessOutput::Collect,
      stderr=@process.ProcessOutput::Collect,
      cwd=cwd,
      accepted_exit_code=fn(_c : Int32) -> Bool { true },
    )
  } else {
    @process.run(
      cmd,
      args,
      extra_env=extra,
      inherit_env=true,
      stdin=input,
      stdout=@process.ProcessOutput::Collect,
      stderr=@process.ProcessOutput::Collect,
      accepted_exit_code=fn(_c : Int32) -> Bool { true },
    )
  }
  let res = res catch {
    e => return { code: -1, out: "", err: "", error: Some(e.to_string()), }
  }
  let out = res.stdout_text() catch {
    _ => ""
  }
  let err = res.stderr_text() catch {
    _ => ""
  }
  { code: res.exit_code, out, err, error: None, }
}

///|
/// Run with no working directory, input or environment overrides.
pub async fn spawn_simple(cmd : String, args : Array[String]) -> SpawnResult {
  spawn(cmd, args, "", "", "{}")
}

///|
/// POST a JSON body. stream=true reads the SSE events instead of the body.
pub async fn http_post(
  url : String,
  headers_json : String,
  body_json : String,
  stream : Bool
) -> Json {
  let headers = request_headers(headers_json)
  if stream {
    let conn = @http.post_stream(url, headers=headers) catch {
      e => return http_error(e.to_string())
    }
    // end_request() is what reads the response header, so the status is only known after it.
    let header = conn.end_request()
    let text = conn.text.read_all() catch {
      _ => ""
    }
    conn.close()
    let status = header.code
    return obj([
      ("status", jnum(status.to_double())),
      ("ok", jboolv(status < 400)),
      ("body", jstrv(text)),
      ("events", jarr(collect_events(text))),
      ("headers", headers_json_of(header)),
      ("error", jnullv()),
    ])
  }
  let (header, body) = @http.post_text(url, body_json, headers=headers) catch {
    e => return http_error(e.to_string())
  }
  let text = body.text() catch {
    _ => ""
  }
  let status = header.code
  obj([
    ("status", jnum(status.to_double())),
    ("ok", jboolv(status < 400)),
    ("body", jstrv(text)),
    ("events", jarr([])),
    ("headers", headers_json_of(header)),
    ("error", jnullv()),
  ])
}

///|
fn http_error(message : String) -> Json {
  obj([
    ("status", jnum(0.0)),
    ("ok", jboolv(false)),
    ("body", jstrv("")),
    ("events", jarr([])),
    ("headers", jobj(Map([]))),
    ("error", jstrv(message)),
  ])
}

///|
fn headers_json_of(header : @http.ResponseHeader) -> Json {
  let out : Map[String, Json] = Map([])
  let raw = header.headers
  for k in raw.keys() {
    out[k.to_string()] = jstrv(raw[k])
  }
  jobj(out)
}

///|
/// The request headers, with the identity encoding pinned unless the caller chose one.
/// core asks for "gzip,identity" and decompresses only when it added the header itself, but a
/// proxy in between may answer gzip to a request core believes is plain, and the body then parses
/// as an empty reply rather than an error.
pub fn request_headers(headers_json : String) -> Map[@http.CaseInsensitiveString, String] {
  let out = headers_of(headers_json)
  let chosen = out.get(@http.CaseInsensitiveString("Accept-Encoding"))
  if chosen is None {
    out[@http.CaseInsensitiveString("Accept-Encoding")] = "identity"
  }
  out
}

///|
fn headers_of(headers_json : String) -> Map[@http.CaseInsensitiveString, String] {
  let out : Map[@http.CaseInsensitiveString, String] = Map([])
  match parse(headers_json.to_string_view()) {
    Some(Json::Object(fields)) =>
      for k in map_keys(fields) {
        match fields.get(k) {
          Some(Json::String(v)) => out[@http.CaseInsensitiveString(k)] = v
          _ => ()
        }
      }
    _ => ()
  }
  out
}

///|
fn env_of(env_json : String) -> Map[String, String] {
  let out : Map[String, String] = Map([])
  match parse(env_json.to_string_view()) {
    Some(Json::Object(fields)) =>
      for k in map_keys(fields) {
        match fields.get(k) {
          Some(Json::String(v)) => out[k] = v
          _ => ()
        }
      }
    _ => ()
  }
  out
}

///|
/// Split raw SSE text into (event, data) pairs, the shape providers.post expects.
fn collect_events(text : String) -> Array[Json] {
  let events : Array[Json] = []
  let data : Array[String] = []
  let mut name = ""
  for line in split_lines(text) {
    let l = if line.length() > 0 && line.at(line.length() - 1) == 13 {
      line.unsafe_substring(start=0, end=line.length() - 1)
    } else {
      line
    }
    if l.length() == 0 {
      if data.length() > 0 {
        events.push(jarr([jstrv(name), jstrv(join_sse_data(data))]))
        name = ""
        data.clear()
      }
      continue
    }
    if l.at(0) == 58 {
      continue
    }
    let (field, rest) = split_once(l, ":")
    let value = if rest.length() > 0 && rest.at(0) == 32 {
      rest.unsafe_substring(start=1, end=rest.length())
    } else {
      rest
    }
    if field == "event" {
      name = value
    } else if field == "data" {
      data.push(value)
    }
  }
  if data.length() > 0 {
    events.push(jarr([jstrv(name), jstrv(join_sse_data(data))]))
  }
  events
}

///|
fn join_sse_data(items : Array[String]) -> String {
  let mut out = ""
  let mut first = true
  for item in items {
    if !first {
      out = out + "\n"
    }
    out = out + item
    first = false
  }
  out
}

///|
/// The directory part of a path, "" when it has none.
fn parent_of(path : String) -> String {
  let mut idx = -1
  let mut i = 0
  while i < path.length() {
    let c = path.at(i)
    if c == 47 || c == 92 {
      idx = i
    }
    i = i + 1
  }
  if idx <= 0 {
    return ""
  }
  path.unsafe_substring(start=0, end=idx)
}
