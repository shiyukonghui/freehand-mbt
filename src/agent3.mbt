///|
/// The turn loop, the bash tool, the headless run and the entry point.
pub fn invalid_arguments(name : String, args : Json) -> String? {
  match args {
    Json::Object(_)  => None
    _ => Some(name + ": arguments must be a JSON object; nothing was run")
  }
}

///|
/// Record one finished tool call; a bash call also moves bash_calls.
pub fn Agent::count_tool_call(self : Agent, name : String) -> Unit {
  meta_set(self, "tool_calls", jnumi(json_number_of(jget(self.meta.val, "tool_calls")) + 1))
  if name == "bash" {
    meta_set(self, "bash_calls", jnumi(json_number_of(jget(self.meta.val, "bash_calls")) + 1))
  }
}

///|
/// Call the model and run its tools until the turn ends; returns (status, reply).
pub async fn Agent::run_turn(self : Agent) -> (String, String) raise Error {
  let max_turns = match jget(self.cfg.val, "max_turns") {
    Some(Json::Number(d, ..)) => d.to_int()
    _ => 1000000000
  }
  let mut empty_replies = 0
  while true {
    let turn = match self.meta.val {
      Json::Object(fields)  => json_number_of(fields.get("turn"))
      _ => 0
    }
    if turn >= max_turns {
      return ("stopped_max_turns", "max_turns=" + max_turns.to_string() + " reached")
    }
    self.check_cancel()
    self.load_transcript_if_edited("before the call")
    self.flush_notes()
    meta_set(self, "turn", jnumi(json_number_of(jget(self.meta.val, "turn")) + 1))
    let resp = try self.call_model() catch {
      ModelError(status, body, code, _) => match classify_turn_error(self, status, body, code) {
        ContinueValue => continue
        GiveUpValue(st, msg) => return (st, msg)
      }
      e => raise e
    }
    let (new_items, calls, reply) = prov_digest(self, resp, bool_of_cfg(self.cfg.val, "keep_reasoning_items", true))
    if calls.length() == 0 && reply.trim().length() == 0 {
      empty_replies  = empty_replies + 1
      self.items.val  = new_items
      self.save_transcript(true)
      if empty_replies >= 3 {
        return ("error", "the model returned no assistant text or tool calls in 3 consecutive responses; no final answer was received")
      }
      self.log("model returned no assistant text or tool calls; retrying")
      continue
    }
    empty_replies  = 0
    self.items.val  = new_items
    for call in calls {
      self.check_cancel()
      let name = str_of_json(jgetv(call, "name"))
      let args_text = str_of_json(jgetv(call, "arguments"))
      let args = match parse(args_text.to_string_view()) {
        Some(Json::Object(o)) => o
        _ => Map([])
      }
      let invalid = invalid_arguments(name, jobj(args))
      let result = match invalid {
        Some(msg) => msg
        None => {
          if name == "bash" {
            try self.tool_bash(jobj(args), 1) catch {
        e => name + ": the tool call failed (" + describe_error(e) + ")"
      }
          } else {
            "unknown tool " + name
          }
        }
      }
      self.count_tool_call(name)
      self.journal("tool_call", obj([
        ("tool", jstrv(name)),
        ("args", jstrv(args_text)),
      ]))
      self.items.val.push(prov_tool_result(self.provider.val, str_of_json(jgetv(call, "call_id")), result))
    }
    self.load_transcript_if_edited("mid-turn")
    self.flush_notes()
    if bool_of_cfg(self.cfg.val, "status_line", true) {
      self.append_note(self.status_line())
    }
    self.save_transcript(true)
    self.log(self.status_line().unsafe_substring(start=10, end=self.status_line().length()))
    if calls.length() == 0 {
      return ("done", reply)
    }
  }
  ("error", "the turn loop ended unexpectedly")
}
fn describe_error(e : Error) -> String {
  match e {
    ModelError(status, body, _, _) => "HTTP " + status.to_string()
    HttpError(status, _, _) => "HTTP " + status.to_string()
    StreamFailure(code, _, _) => str_of_opt(code)
    StreamInterrupted(msg) => msg
    Cancelled => "cancelled"
    NeedLogin(msg) => msg
    AuthError(msg) => msg
    _ => "error"
  }
}

///|
/// One bash command: run it, capture the output, truncate in the middle when it is too long.
pub async fn Agent::tool_bash(self : Agent, args : Json, k : Int32) -> String raise Error {
  let cmd = match args {
    Json::Object(fields) => match fields.get("command") {
      Some(Json::String(s)) => s
      _ => ""
    }
    _ => ""
  }
  let raw_timeout = match args {
    Json::Object(fields)  => fields.get("timeout_s")
    _ => None
  }
  let timeout = match raw_timeout {
    Some(Json::Number(d, ..)) => d.to_int()
    _ => match jget(self.cfg.val, "bash_timeout_s") {
      Some(Json::Number(d, ..)) => d.to_int()
      _ => 120
    }
  }
  if timeout < 1 || timeout > 86400 {
    return "bash: timeout_s must be between 1 and 86400 seconds, got " + timeout.to_string() + "; the command was not run"
  }
  let workdir = match jget(self.cfg.val, "workdir") {
    Some(Json::String(s)) => s
    _ => "/app"
  }
  mkdirp(workdir)
  let env_json = match jget(self.cfg.val, "shell_environment_policy") {
    Some(p) => filter_env(env_all(), Some(p.stringify()))
    None => env_all()
  }
  let env_obj = match parse(env_json.to_string_view()) {
    Some(Json::Object(o)) => o
    _ => Map([])
  }
  let env2 : Map[String, Json] = Map([])
  for k in env_obj.keys() {
    env2[k] = env_obj[k]
  }
  env2["FREEHAND_SESSION"] = jstrv(self.h)
  let res = spawn("bash", ["-lc", cmd], workdir, "", jobj(env2).stringify())
  let text = res.out + (if res.err.length() > 0 { "\n" + res.err } else { "" })
  let shown = truncate_middle(text, json_number_of_opt(jget(self.cfg.val, "tool_output_max_chars")), self.out_dir + "/t" + json_turn_of(self).to_string() + "_c" + k.to_string() + ".txt")
  let tail = if res.code != 0 { "[exit " + res.code.to_string() + ", " + res.err.length().to_string() + "s]" } else { "[exit " + res.code.to_string() + "]" }
  let shown_trim = shown.trim().to_owned()
  let nl = if shown_trim.length() > 0 { "\n" } else { "" }
  (shown_trim + nl) + tail
}
fn truncate_middle(text : String, limit : Int32, full_path : String) -> String {
  if limit <= 0 || text.length() <= limit {
    return text
  }
  let head = limit / 2
  let tail = limit - head
  let removed = text.length() - head - tail
  let where_note = "; full output: " + full_path
  text.unsafe_substring(start=0, end=head) + "\n…[" + removed.to_string() + " chars truncated" + where_note + "]…\n" + text.unsafe_substring(start=text.length() - tail, end=text.length())
}

///|
pub fn Agent::status_line(self : Agent) -> String {
  let m = self.meta.val
  // A zero cost is not a measurement, so it is left out instead of printed as a price.
  let cost = match m {
    Json::Object(fields) => match fields.get("cost_known") {
      Some(Json::True) => {
        let usd = json_number_of_opt(fields.get("cost_usd"))
        if usd > 0 { " | $" + format_num(usd) } else { "" }
      }
      _ => ""
    }
    _ => ""
  }
  let window = match jget(self.cfg.val, "context_window") {
    Some(Json::Number(w, ..)) => " / " + comma(w.to_int())
    _ => ""
  }
  let turn = json_number_of_opt(match m {
    Json::Object(fields)  => fields.get("turn")
    _ => None
  })
  let ctx = json_number_of_opt(match m {
    Json::Object(fields)  => fields.get("last_context_tokens")
    _ => None
  })
  let inp = json_number_of_opt(match m {
    Json::Object(fields)  => fields.get("input_tokens")
    _ => None
  })
  let cached = json_number_of_opt(match m {
    Json::Object(fields)  => fields.get("cached_tokens")
    _ => None
  })
  let out = json_number_of_opt(match m {
    Json::Object(fields)  => fields.get("output_tokens")
    _ => None
  })
  let t0 = json_number_of_opt(match m {
    Json::Object(fields)  => fields.get("t0")
    _ => None
  })
  let elapsed_s = ((now_ts() - t0.to_double()) / 60.0).to_string()
  // The meta counts are reported as they are; grouping or scaling them would misreport the usage.
  "[harness] turn " + turn.to_string() + " | context " + ctx.to_string() + window + " tokens | total in " +
    inp.to_string() + " (cached " + cached.to_string() + ") out " + out.to_string() + cost + " | " +
    elapsed_s + " min elapsed"
}
fn format_num(v : Int32) -> String {
  comma(v)
}
fn comma(v : Int32) -> String {
  let s = v.to_string()
  let mut out = ""
  let mut n = 0
  let mut i = s.length() - 1
  while i >= 0 {
    if n > 0 && n % 3 == 0 {
      out = "," + out
    }
    out  = s.at(i).to_string() + out
    n  = n + 1
    i = i - 1
  }
  out
}

///|
/// Headless: work on task.md until the model replies without a tool call or a stop condition is reached.
pub async fn Agent::run(self : Agent) -> Int32 raise Error {
  let resumed = self.start()
  if !resumed {
    let task_path = self.h + "/task.md"
    let task = read_text(task_path)
    let task_text = if task.length() == 0 { "No task given." } else { task }
    self.items.val = [prov_user(self, [obj([("type", jstrv("input_text")), ("text", jstrv(task_text))])])]
    self.save_transcript(true)
    self.log("start: model=" + str_of_json(jgetv(self.cfg.val, "model")) + " effort=" + str_of_json(jgetv(self.cfg.val, "reasoning_effort")) + " api=" + str_of_json(jgetv(self.cfg.val, "api_base")))
  } else {
    self.log("resumed at turn " + json_number_of_opt(match self.meta.val {
      Json::Object(fields)  => fields.get("turn")
      _ => None
    }).to_string() + " (" + self.items.val.length().to_string() + " items)")
  }
  let (status, summary) = self.run_turn()
  self.finish(status, summary)
  if status == "error" || status == "stopped_usage_limit" {
    return 1
  }
  0
}

///|
pub async fn Agent::start(self : Agent) -> Bool {
  let resumed = self.load_state()
  self.state_loaded.val  = true
  self.load_config()
  self.provider.val = get(Some(str_of_json(jgetv(self.cfg.val, "provider"))))
  self.load_prompt()
  if resumed {
    let _ = self.repair_tool_pairs()
  }
  resumed
}

///|
pub async fn Agent::finish(self : Agent, status : String, summary : String) -> Unit {
  meta_set(self, "status", jstrv(status))
  meta_set(self, "finish_summary", jstrv(cut(summary, 2000)))
  write_text(self.log_dir + "/result.md", "# " + status + "\n\n" + summary + "\n")
  self.journal("finish", obj([
    ("status", jstrv(status)),
    ("summary", jstrv(cut(summary, 2000))),
  ]))
  self.save_transcript(true)
  self.save_meta()
  self.log("finished: " + status + " after " + json_number_of_opt(match self.meta.val {
    Json::Object(fields)  => fields.get("turn")
    _ => None
  }).to_string() + " turns")
}

