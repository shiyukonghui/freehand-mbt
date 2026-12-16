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

///|
pub async fn write_text_atomic(path : String, content : String) -> Unit {
  let tmp = path + ".tmp"
  @fs.write_text(tmp, content) catch {
    _ => {
      @fs.write_text(path, content) catch { _ => () }
      return
    }
  }
  @fs.rename(tmp, path, replace=true) catch {
    _ => {
      @fs.write_text(path, content) catch { _ => () }
      @fs.remove(tmp, allow_missing=true) catch { _ => () }
    }
  }
}

///|
pub async fn append_text(path : String, content : String) -> Unit {
  @fs.write_text(path, content, append=true, create_mode=@fs.CreateMode::OpenOrCreate) catch {
    _ => ()
  }
}

///|
pub async fn write_private(path : String, content : String, mode : Int32) -> Unit {
  let parent = parent_of(path)
  if parent.length() > 0 {
    mkdirp(parent)
    @fs.chmod(parent, 0x1C0) catch { _ => () }
  }
  @fs.write_text(path, content, create_mode=@fs.CreateMode::CreateOrTruncate) catch {
    _ => ()
  }
  @fs.chmod(path, mode) catch { _ => () }
}

///|
pub async fn mkdir_private(path : String) -> Unit {
  mkdirp(path)
  @fs.chmod(path, 0x1C0) catch { _ => () }
}

///|
pub async fn try_lock_exclusive(path : String) -> @fs.File? {
  let parent = parent_of(path)
  if parent.length() > 0 {
    mkdirp(parent)
  }
  let f = @fs.open(path, mode=@fs.Mode::ReadWrite, create_mode=@fs.CreateMode::OpenOrCreate) catch {
    _ => return None
  }
  let ok = f.try_lock(@fs.Lock::Exclusive) catch { _ => false }
  if ok {
    Some(f)
  } else {
    f.close()
    None
  }
}

///|
pub fn unlock_file(f : @fs.File) -> Unit {
  f.unlock() catch { _ => () }
  f.close()
}

///|
pub async fn lock_exclusive(path : String) -> @fs.File? {
  let parent = parent_of(path)
  if parent.length() > 0 {
    mkdirp(parent)
  }
  let f = @fs.open(path, mode=@fs.Mode::ReadWrite, create_mode=@fs.CreateMode::OpenOrCreate) catch {
    _ => return None
  }
  f.lock(@fs.Lock::Exclusive) catch {
    _ => {
      f.close()
      return None
    }
  }
  Some(f)
}

///|
pub fn classify_net_error(message : String) -> NetworkKind {
  let low = message.to_lower()
  if contains_ci(low, "refused") || contains_ci(low, "econnrefused") || contains_ci(low, "errno 61") || contains_ci(low, "errno 111") {
    Refused
  } else if contains_ci(low, "dns") || contains_ci(low, "resolve") || contains_ci(low, "no such host") || contains_ci(low, "name or service") {
    Dns
  } else if contains_ci(low, "tls") || contains_ci(low, "ssl") || contains_ci(low, "certificate") {
    Tls
  } else if contains_ci(low, "timed out") || contains_ci(low, "timeout") {
    Timeout
  } else if contains_ci(low, "connect") || contains_ci(low, "reset") || contains_ci(low, "broken pipe") || contains_ci(low, "unexpected eof") || contains_ci(low, "closed") {
    ConnectionFailed
  } else {
    Other
  }
}

fn make_http_headers(headers : Map[String, String]) -> Map[@http.CaseInsensitiveString, String] {
  let out : Map[@http.CaseInsensitiveString, String] = Map([])
  for k in headers.keys() {
    out[@http.CaseInsensitiveString(k)] = headers[k]
  }
  out
}

fn json_headers(headers : Map[@http.CaseInsensitiveString, String]) -> Json {
  let out : Map[String, Json] = Map([])
  for k in headers.keys() {
    out[k.to_string()] = jstrv(headers[k])
  }
  jobj(out)
}

fn headers_string_map(headers_json : String) -> Map[String, String] {
  let out : Map[String, String] = Map([])
  match parse(headers_json.to_string_view()) {
    Some(Json::Object(fields)) => {
      for k in fields.keys() {
        match fields.get(k) {
          Some(Json::String(s)) => out[k] = s
          _ => ()
        }
      }
    }
    _ => ()
  }
  out
}

///|
pub async fn http_post_simple(url : String, headers_json : String, body : String, timeout_ms : Int32) -> Json raise Error {
  let hmap = headers_string_map(headers_json)
  let headers = make_http_headers(hmap)
  let pair = @async.with_timeout(timeout_ms, () => @http.post_text(url, body, headers=headers)) catch {
    @async.TimeoutError => raise NetworkError(Timeout, "the service did not answer in time", None)
    e => {
      let msg = e.to_string()
      raise NetworkError(classify_net_error(msg), msg, None)
    }
  }
  let header = pair.0
  let text = pair.1.text() catch {
    e => {
      let msg = e.to_string()
      raise NetworkError(classify_net_error(msg), msg, None)
    }
  }
  obj([
    ("status", jnum(header.code.to_double())),
    ("headers", json_headers(header.headers)),
    ("body", jstrv(text)),
  ])
}

///|
pub async fn http_post_ex(
  url : String,
  headers_json : String,
  body_json : String,
  timeout_ms : Int32,
  stall_ms : Int32
) -> Json raise Error {
  let body_bytes = @utf8.encode(body_json)
  if timeout_ms <= 0 {
    raise NetworkError(Timeout, "invalid timeout", None)
  }
  let opened = @async.with_timeout(timeout_ms, () => {
    let hmap = headers_string_map(headers_json)
    if hmap.get("Content-Length") is None {
      hmap["Content-Length"] = body_bytes.length().to_string()
    }
    if hmap.get("Accept-Encoding") is None {
      hmap["Accept-Encoding"] = "identity"
    }
    let headers = make_http_headers(hmap)
    let conn = @http.post_stream(url, headers=headers)
    conn.write(body_bytes) catch {
      e => {
        conn.close()
        raise e
      }
    }
    let header = conn.end_request()
    (conn, header)
  }) catch {
    @async.TimeoutError => raise NetworkError(Timeout, "the service did not answer in time", None)
    e => {
      let msg = e.to_string()
      raise NetworkError(classify_net_error(msg), msg, None)
    }
  }
  let conn = opened.0
  let header = opened.1
  let status = header.code
  let hdrs = json_headers(header.headers)
  let ct = match header.headers.get(@http.CaseInsensitiveString("content-type")) {
    Some(s) => s.to_lower()
    None => ""
  }
  let req_stream = match parse(body_json.to_string_view()) {
    Some(Json::Object(fields)) => match fields.get("stream") {
      Some(Json::True) => true
      _ => false
    }
    _ => false
  }
  let is_sse = contains_ci(ct, "event-stream") || (req_stream && !contains_ci(ct, "json"))
  if is_sse {
    let lines : Array[String] = []
    let t0 = now_ms()
    let mut last_data = t0
    while true {
      let line_opt = @async.with_timeout(timeout_ms, () => conn.text.read_line(include_newline=true)) catch {
        @async.TimeoutError => {
          conn.close()
          raise NetworkError(if last_data > t0 { Stalled } else { Timeout }, "the stream stopped sending reply data", None)
        }
        e => {
          conn.close()
          let msg = e.to_string()
          raise NetworkError(classify_net_error(msg), msg, None)
        }
      }
      match line_opt {
        Some(line) => {
          lines.push(line)
          let trimmed = line.trim().to_owned()
          if trimmed.has_prefix("data:") {
            let low = trimmed.to_lower()
            let keepalive = contains_ci(low, "ping") && contains_ci(low, "type")
            if !keepalive {
              last_data = now_ms()
            }
          }
          if now_ms() - last_data > stall_ms.to_double() {
            conn.close()
            raise NetworkError(Stalled, "only keep-alives and no reply data", None)
          }
        }
        None => break
      }
    }
    conn.close()
    obj([
      ("status", jnum(status.to_double())),
      ("headers", hdrs),
      ("body", jstrv("")),
      ("lines", jarr(lines.map(jstrv))),
      ("sse", jboolv(true)),
    ])
  } else {
    let text = @async.with_timeout(timeout_ms, () => conn.text.read_all()) catch {
      @async.TimeoutError => {
        conn.close()
        raise NetworkError(Timeout, "the service did not answer in time", None)
      }
      e => {
        conn.close()
        let msg = e.to_string()
        raise NetworkError(classify_net_error(msg), msg, None)
      }
    }
    conn.close()
    obj([
      ("status", jnum(status.to_double())),
      ("headers", hdrs),
      ("body", jstrv(text)),
      ("lines", jarr([])),
      ("sse", jboolv(false)),
    ])
  }
}

///|
pub struct ShellCommandResult {
  code : Int32
  killed : Bool
  duration_s : Double
  error : String?
}

///|
fn env_map_of_json(env_json : String) -> Map[String, String] {
  let out : Map[String, String] = Map([])
  match parse(env_json.to_string_view()) {
    Some(Json::Object(fields)) => {
      for k in fields.keys() {
        match fields.get(k) {
          Some(Json::String(s)) => out[k] = s
          _ => ()
        }
      }
    }
    _ => ()
  }
  out
}

fn trim_slash(s : String) -> String {
  if s.length() > 0 && (s.at(s.length() - 1) == '/' || s.at(s.length() - 1) == 92) {
    s.unsafe_substring(start=0, end=s.length() - 1)
  } else {
    s
  }
}

///|
pub async fn which_command(name : String) -> String? {
  let path = match @env.get_env_var("PATH") {
    Some(s) => s
    None => ""
  }
  let windows = @env.get_env_var("OS") is Some(_)
  let sep = if windows { ";" } else { ":" }
  let parts = path.split(sep)
  for dir in parts {
    if dir.length() == 0 {
      continue
    }
    let base = trim_slash(dir.to_owned())
    if windows {
      let cand = base + "\\" + name + ".exe"
      if exists(cand) {
        return Some(cand)
      }
      let cand2 = base + "\\" + name
      if exists(cand2) {
        return Some(cand2)
      }
    } else {
      let cand = base + "/" + name
      if exists(cand) {
        return Some(cand)
      }
    }
  }
  None
}

///|
pub async fn run_shell_command(
  shell : String,
  flag : String,
  cmd : String,
  cwd : String,
  env_json : String,
  timeout_ms : Int32,
  stdout_path : String,
  stderr_path : String
) -> ShellCommandResult {
  let t0 = now_ms()
  let code_ref : Ref[Int32] = { val: -1 }
  let killed_ref : Ref[Bool] = { val: false }
  let error_ref : Ref[String?] = { val: None }
  let extra = env_map_of_json(env_json)
  let args : Array[String] = [flag, cmd]
  let _ = @async.with_task_group(tg => {
    let proc = @process.spawn(
      tg,
      shell,
      args,
      extra_env=extra,
      inherit_env=false,
      stdin=@process.ProcessInput::Empty,
      stdout=@process.ProcessOutput::AppendFile(stdout_path),
      stderr=if stderr_path == stdout_path { @process.ProcessOutput::DuplicateStdout } else { @process.ProcessOutput::ToFile(stderr_path) },
      cwd=cwd,
      no_console_window=true,
      cancel_handler=@process.hard_cancel(),
      accepted_exit_code=fn(_c : Int32) -> Bool { true },
    ) catch {
      e => {
        error_ref.val = Some(e.to_string())
        return
      }
    }
    let timer = tg.spawn(no_wait=true, () => {
      @async.sleep(timeout_ms)
      killed_ref.val = true
      proc.cancel()
    })
    let code = proc.wait() catch {
      e => {
        error_ref.val = Some(e.to_string())
        -1
      }
    }
    code_ref.val = code
    timer.cancel()
  }) catch {
    e => error_ref.val = Some(e.to_string())
  }
  {
    code: code_ref.val,
    killed: killed_ref.val,
    duration_s: (now_ms() - t0) / 1000.0,
    error: error_ref.val,
  }
}

