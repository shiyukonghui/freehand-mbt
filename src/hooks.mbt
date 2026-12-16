///|
/// Human-side lifecycle hooks from ~/.freehand/config.json (headless: pre_bash, post_bash, on_session_start).
pub async fn hooks_config() -> Json {
  let raw = read_text(home_dir() + "/config.json")
  if raw.length() == 0 {
    return obj([])
  }
  let data = match parse(raw.to_string_view()) {
    Some(Json::Object(fields) as v) => v
    _ => return obj([])
  }
  match validate(jget(data, "compaction")) {
    Ok(_) => ()
    Err(_) => return obj([])
  }
  data
}

pub async fn hooks_configured(event : String) -> Array[(String, Double)] {
  let out : Array[(String, Double)] = []
  let cfg = hooks_config()
  let hooks = jgetv(cfg, "hooks")
  let entries = jgetv(hooks, event)
  let items : Array[Json] = match entries {
    Json::Array(a) => a
    Json::String(_) => [entries]
    Json::Object(_) => [entries]
    _ => []
  }
  for item in items {
    match item {
      Json::String(s) => {
        let c = s.trim().to_owned()
        if c.length() > 0 {
          out.push((c, 15.0))
        }
      }
      Json::Object(fields) => {
        let c = match fields.get("command") {
          Some(Json::String(s)) => s.trim().to_owned()
          _ => ""
        }
        if c.length() > 0 {
          let mut t = 15.0
          match fields.get("timeout_s") {
            Some(Json::Number(d, ..)) => t = d
            Some(Json::String(s)) => match parse(s.trim().to_string_view()) {
              Some(Json::Number(d, ..)) => t = d
              _ => ()
            }
            _ => ()
          }
          if t < 1.0 { t = 1.0 }
          if t > 120.0 { t = 120.0 }
          out.push((c, t))
        }
      }
      _ => ()
    }
  }
  out
}

async fn run_hook_cmd(cmd : String, cwd : String, stdin_path : String, stdout_path : String, stderr_path : String, timeout_ms : Int32) -> (Int32, String?) {
  let windows = @env.get_env_var("OS") is Some(_)
  let program = if windows { "cmd" } else {
    match which_command("sh") { Some(p) => p; None => "bash" }
  }
  let args : Array[String] = if windows { ["/C", cmd] } else { ["-c", cmd] }
  let code_ref : Ref[Int32] = { val: -1 }
  let err_ref : Ref[String?] = { val: None }
  let timed_out : Ref[Bool] = { val: false }
  let _ = @async.with_task_group(tg => {
    let proc = @process.spawn(
      tg,
      program,
      args,
      inherit_env=true,
      stdin=@process.ProcessInput::FromFile(stdin_path),
      stdout=@process.ProcessOutput::ToFile(stdout_path),
      stderr=@process.ProcessOutput::ToFile(stderr_path),
      cwd=cwd,
      no_console_window=true,
      cancel_handler=@process.hard_cancel(),
      accepted_exit_code=fn(_c : Int32) -> Bool { true },
    ) catch {
      e => {
        err_ref.val = Some(e.to_string())
        return
      }
    }
    let timer = tg.spawn(no_wait=true, () => {
      @async.sleep(timeout_ms)
      timed_out.val = true
      proc.cancel()
    })
    let c = proc.wait() catch {
      e => {
        err_ref.val = Some(e.to_string())
        -1
      }
    }
    code_ref.val = c
    timer.cancel()
  }) catch {
    e => err_ref.val = Some(e.to_string())
  }
  if timed_out.val {
    return (-1, Some("timeout"))
  }
  (code_ref.val, err_ref.val)
}

pub async fn hooks_run_event(event : String, payload : Json, cwd : String, blocking : Bool) -> String? {
  let specs = hooks_configured(event)
  if specs.length() == 0 {
    return None
  }
  let body_map : Map[String, Json] = Map([])
  body_map["event"] = jstrv(event)
  match payload {
    Json::Object(pf) => {
      for k in pf.keys() {
        body_map[k] = pf[k]
      }
    }
    _ => ()
  }
  let body = json_compact(jobj(body_map)) + "\n"
  for spec in specs {
    let cmd = spec.0
    let timeout_s = spec.1
    let dir = @fs.tmpdir(prefix="freehand-hook-") catch { _ => "" }
    if dir.length() == 0 {
      if blocking {
        return Some("hook could not run (no temporary directory)")
      }
      continue
    }
    let stdin_path = dir + "/stdin"
    let stdout_path = dir + "/stdout"
    let stderr_path = dir + "/stderr"
    write_text_atomic(stdin_path, body)
    write_text_atomic(stdout_path, "")
    write_text_atomic(stderr_path, "")
    let (code, err) = run_hook_cmd(cmd, cwd, stdin_path, stdout_path, stderr_path, (timeout_s * 1000.0).to_int())
    let mut result : String? = None
    if err is Some(e) {
      if e == "timeout" {
        if blocking {
          result = Some("hook timed out after " + format_timeout(timeout_s) + "s")
        }
      } else if blocking {
        result = Some("hook could not run (" + e + ")")
      }
    } else if blocking && code != 0 {
      let reason = hook_reason(stderr_path, stdout_path)
      result = Some(if reason.length() > 0 { reason } else { "hook exited with status " + code.to_string() })
    }
    @fs.remove(dir, recursive=true, allow_missing=true) catch { _ => () }
    if blocking && result is Some(r) {
      return result
    }
  }
  None
}

fn format_timeout(t : Double) -> String {
  if t == t.floor() {
    t.to_int().to_string()
  } else {
    t.to_string()
  }
}

async fn read_first_64k(path : String) -> String {
  let data = @fs.read_binary(path) catch { _ => @utf8.encode("") }
  let n = data.length()
  let m = if n > 65536 { 65536 } else { n }
  @utf8.decode_lossy(data[0:m])
}

async fn hook_reason(stderr_path : String, stdout_path : String) -> String {
  let err = read_first_64k(stderr_path).trim().to_owned()
  if err.length() > 0 {
    return cut(err, 1000)
  }
  let out = read_first_64k(stdout_path).trim().to_owned()
  if out.length() > 0 {
    return cut(out, 1000)
  }
  ""
}

pub async fn hooks_attach(agent : Agent, session_dir : String, cwd : String) -> Unit {
  agent.hooks_enabled.val = true
  agent.hook_cwd.val = cwd
  let sid = session_basename(session_dir)
  let payload = obj([("session", jstrv(sid)), ("cwd", jstrv(cwd))])
  let _ = hooks_run_event("on_session_start", payload, cwd, false)
}

fn session_basename(path : String) -> String {
  let mut idx = -1
  let mut i = 0
  while i < path.length() {
    let c = path.at(i)
    if c == '/' || c == 92 {
      idx = i
    }
    i = i + 1
  }
  if idx >= 0 && idx + 1 < path.length() {
    path.unsafe_substring(start=idx + 1, end=path.length())
  } else {
    path
  }
}

pub async fn hooks_pre_bash(agent : Agent, cmd : String) -> String? {
  if !agent.hooks_enabled.val {
    return None
  }
  let cwd = agent.hook_cwd.val
  let payload = obj([
    ("session", jstrv(session_basename(agent.h))),
    ("cwd", jstrv(cwd)),
    ("command", jstrv(cmd)),
  ])
  hooks_run_event("pre_bash", payload, cwd, true)
}

pub async fn hooks_post_bash(agent : Agent, cmd : String, exit_code : Int32, duration_s : Double) -> Unit {
  if !agent.hooks_enabled.val {
    return
  }
  let cwd = agent.hook_cwd.val
  let payload = obj([
    ("session", jstrv(session_basename(agent.h))),
    ("cwd", jstrv(cwd)),
    ("command", jstrv(cmd)),
    ("exit_code", jnumi(exit_code)),
    ("duration_s", jnum(round3(duration_s))),
  ])
  let _ = hooks_run_event("post_bash", payload, cwd, false)
}
