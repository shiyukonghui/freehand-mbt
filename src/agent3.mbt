///|
/// The turn loop, the bash tool, the headless run and the entry point.
pub fn invalid_arguments(name : String, args : Json) -> String? {
  match args {
    Json::Object(fields) => {
      if name == "bash" {
        match fields.get("command") {
          Some(Json::String(_)) => ()
          _ => {
            let received = cut(json_python_default(args, false), 500)
            return Some(name + ": missing or invalid argument(s) command; nothing was run. Received: " + received)
          }
        }
        match fields.get("timeout_s") {
          None => ()
          Some(Json::Null) => ()
          Some(Json::Number(_)) => ()
          Some(Json::String(s)) => {
            let t = s.trim().to_owned()
            let mut digits = t.length() > 0
            for ch in t {
              if ch.to_int() < 48 || ch.to_int() > 57 {
                digits = false
              }
            }
            if !digits {
              return Some("bash: timeout_s must be a number of seconds; nothing was run")
            }
          }
          Some(_) => return Some("bash: timeout_s must be a number of seconds; nothing was run")
        }
      }
      None
    }
    _ => Some(name + ": arguments must be a JSON object; nothing was run")
  }
}

///|
/// Record one finished tool call; bash_calls is incremented by tool_bash after an actual run.
pub fn Agent::count_tool_call(self : Agent, name : String) -> Unit {
  meta_add_double(self, "tool_calls", 1.0)
}

fn format_fixed(d : Double, digits : Int32) -> String {
  let neg = d < 0.0
  let x = if neg { -d } else { d }
  let scale = if digits == 1 { 10.0 } else if digits == 2 { 100.0 } else { 1.0 }
  let scaled = (x * scale).round().to_int()
  let whole = scaled / scale.to_int()
  if digits <= 0 {
    return (if neg { "-" } else { "" }) + whole.to_string()
  }
  let denom = if digits == 1 { 10 } else { 100 }
  let frac = scaled % denom
  let frac_s = if digits == 1 { frac.to_string() } else if frac < 10 { "0" + frac.to_string() } else { frac.to_string() }
  (if neg { "-" } else { "" }) + whole.to_string() + "." + frac_s
}

fn comma(v : Int32) -> String {
  let neg = v < 0
  let s = (if neg { -v } else { v }).to_string()
  let mut out = ""
  let mut n = 0
  let mut i = s.length() - 1
  while i >= 0 {
    if n > 0 && n % 3 == 0 {
      out = "," + out
    }
    out = s.unsafe_substring(start=i, end=i + 1) + out
    n = n + 1
    i = i - 1
  }
  (if neg { "-" } else { "" }) + out
}

fn fmt_commas(v : Int32) -> String {
  comma(v)
}

fn fmt_commas_d(v : Double) -> String {
  comma(v.to_int())
}

fn window_text(self : Agent) -> String {
  match jget(self.cfg.val, "context_window") {
    Some(Json::Number(d, ..)) => {
      if d.to_int() > 0 {
        " of " + comma(d.to_int())
      } else {
        ""
      }
    }
    _ => ""
  }
}

fn context_full_message(self : Agent) -> String {
  let ctx = meta_double(self, "last_context_tokens").to_int()
  "the context no longer fits the model's window" + window_text(self) + " tokens (last request: " + comma(ctx) + " tokens before this turn)"
}

const MAX_TURNS_DEFAULT : Int32 = 200
const MAX_TURNS_UNLIMITED : Int32 = 1000000000

fn max_turns_value(cfg : Json) -> Int32 {
  match jget(cfg, "max_turns") {
    Some(Json::Number(d, ..)) => {
      let v = d.to_int()
      if v > 0 { v } else { MAX_TURNS_UNLIMITED }
    }
    _ => MAX_TURNS_DEFAULT
  }
}

///|
/// Persist the effective turn budget and remaining turns for progress snapshots.
fn Agent::update_turn_budget_meta(self : Agent, max_turns : Int32, start_turn : Int32) -> Unit {
  let turn = json_number_of(jget(self.meta.val, "turn"))
  if max_turns >= MAX_TURNS_UNLIMITED {
    meta_set(self, "max_turns", jnullv())
    meta_set(self, "turns_remaining", jnullv())
  } else {
    meta_set(self, "max_turns", jnumi(max_turns))
    let remaining = max_turns - (turn - start_turn)
    meta_set(self, "turns_remaining", jnumi(if remaining > 0 { remaining } else { 0 }))
  }
}

fn max_cost_reached(self : Agent) -> Bool {
  match jget(self.cfg.val, "max_cost_usd") {
    Some(Json::Number(limit, ..)) => meta_double(self, "cost_usd") >= limit
    _ => false
  }
}

fn max_cost_text(self : Agent) -> String {
  match jget(self.cfg.val, "max_cost_usd") {
    Some(Json::Number(d, ..)) => "max_cost_usd=" + json_python_default(jnum(d), false) + " reached"
    _ => "max_cost_usd reached"
  }
}

///|
pub async fn Agent::handle_refusal(self : Agent, resp : Json) -> String? {
  let details_opt = jget(resp, "refusal")
  let mut details : Json? = match details_opt {
    Some(Json::Null) => None
    Some(v) => Some(v)
    None => None
  }
  if details is None {
    match jget(resp, "output") {
      Some(Json::Array(items)) => {
        for item in items {
          match jget(item, "type") {
            Some(Json::String("message")) => match jget(item, "content") {
              Some(Json::Array(parts)) => {
                for part in parts {
                  match jget(part, "type") {
                    Some(Json::String("refusal")) => {
                      details = Some(obj([("type", jstrv("refusal"))]))
                    }
                    _ => ()
                  }
                }
              }
              _ => ()
            }
            _ => ()
          }
        }
      }
      _ => ()
    }
  }
  match details {
    None => None
    Some(d) => {
      let category = match jget(d, "category") {
        Some(Json::String(s)) => s
        _ => ""
      }
      let discarded = match jget(resp, "output") {
        Some(Json::Array(items)) => items.length()
        _ => 0
      }
      self.journal("refusal", obj([("details", d), ("discarded_blocks", jnum(discarded.to_double()))]))
      if self.req.val >= 0 {
        self.trace.note(Some(self.req.val), "refusal", obj([
          ("category", if category.length() > 0 { jstrv(category) } else { jnullv() }),
          ("discarded_blocks", jnum(discarded.to_double())),
        ]))
      }
      let model = str_of_json(jgetv(self.cfg.val, "model"))
      self.log("classifier refusal [" + (if category.length() > 0 { category } else { "unknown" }) + "] on " + model + ": stopped")
      Some("the model's safety classifier declined this turn" + (if category.length() > 0 { " (" + category + ")" } else { "" }) + "; nothing from that response was kept or run")
    }
  }
}

///|
/// Call the model and run its tools until the turn ends; returns (status, reply).
pub async fn Agent::run_turn(self : Agent) -> (String, String) raise Error {
  let start_turn = json_number_of(jget(self.meta.val, "turn"))
  let max_turns = max_turns_value(self.cfg.val)
  self.update_turn_budget_meta(max_turns, start_turn)
  self.save_meta()
  let mut empty_replies = 0
  let mut overflow_compacted = false
  let progress_on = match jget(self.cfg.val, "progress_updates") {
    Some(Json::True) => true
    _ => false
  }
  let progress : Ref[Reminder?] = { val: if progress_on { Some(Reminder::new(fn() -> Double { now_ms() / 1000.0 })) } else { None } }
  while true {
    let turn = json_number_of(jget(self.meta.val, "turn"))
    if turn - start_turn >= max_turns {
      self.update_turn_budget_meta(max_turns, start_turn)
      self.save_meta()
      return ("stopped_max_turns", "max_turns=" + max_turns.to_string() + " reached")
    }
    if max_cost_reached(self) {
      return ("stopped_max_cost", max_cost_text(self))
    }
    self.check_cancel()
    self.load_transcript_if_edited("before the call")
    self.flush_notes()
    // queued messages (headless has no interactive queue, kept for parity of the field API)
    meta_set(self, "turn", jnumi(turn + 1))
    self.update_turn_budget_meta(max_turns, start_turn)
    if !overflow_compacted {
      let _ = self.compact_context(false)
    }
    if max_cost_reached(self) {
      return ("stopped_max_cost", max_cost_text(self))
    }
    match progress.val {
      Some(pr) => match pr.note() {
        Some(note) => {
          self.append_note(note)
          self.journal("progress_reminder", obj([("count", jnum(pr.sent.val.to_double()))]))
          self.save_transcript(true)
        }
        None => ()
      }
      None => ()
    }
    let checkpoint = if self.compaction_enabled() { Some(self.usage_checkpoint_now()) } else { None }
    let resp_res = try Ok(self.call_model()) catch { e => Err(e) }
    let resp = match resp_res {
      Ok(r) => r
      Err(Cancelled) => raise Cancelled
      Err(ModelError(status, body, code, _)) => {
        if status == 400 && ci_any(body, ["effort", "reasoning_effort"]) {
          return ("error", self.failure_text(status, error_detail(body), code))
        }
        if overflow(body, Some(status), code) {
          if !overflow_compacted && self.compact_context(true) {
            overflow_compacted = true
            continue
          }
          return ("context_full", context_full_message(self))
        }
        let last_good = self.state_dir + "/transcript.last_good.json"
        if self.edited_pending.val && rejects_transcript_edit(status, body, code) && exists(last_good) {
          let raw = read_text(last_good)
          match parse_transcript_items(raw) {
            Some(items) => {
              self.items.val = items
              let reason = if status == 400 || status == 422 { "HTTP " + status.to_string() } else { "stream validation" }
              self.append_note("[harness] the API rejected your edited transcript (" + reason + "); the last accepted transcript was restored. Error: " + cut(body, 1500))
              self.journal("transcript_revert", obj([("error", jstrv(cut(body, 1500)))]))
              self.edited_pending.val = false
              self.save_transcript(true)
              self.save_meta()
              continue
            }
            None => ()
          }
        }
        if status == 400 && unpaired_error(error_detail(body)) && self.repair_tool_pairs() > 0 {
          continue
        }
        if image_rejected(status, body) && prov_strip_images_agent(self) > 0 {
          if status == 400 || status == 422 {
            self.append_note("[harness] the API rejected an attached image (HTTP " + status.to_string() + "), so every image attached so far was removed from your transcript. Inspect such files with bash before viewing them. Error: " + cut(body, 1000))
          }
          self.journal("image_strip", obj([("error", jstrv(cut(body, 1000)))]))
          self.save_transcript(true)
          self.save_meta()
          continue
        }
        if status == 400 && ci_any(body, ["reasoning", "encrypted", "thinking", "signature", "thought"]) {
          let stripped = prov_strip_reasoning_agent(self)
          if stripped > 0 {
            self.append_note("[harness] the API rejected earlier reasoning items (HTTP 400), so they were removed from your transcript. Error: " + cut(body, 1000))
            self.journal("reasoning_strip", obj([("error", jstrv(cut(body, 1000)))]))
            self.save_transcript(true)
            self.save_meta()
            continue
          }
        }
        if code == Some(USAGE_LIMIT_CODE) {
          return ("stopped_usage_limit", "Usage limit reached on your ChatGPT plan (or on Freehand's share of it). Manage usage: https://chatgpt.com/settings/usage")
        }
        let low_ctx = ci_any(body, ["context length", "context window", "maximum context", "prompt is too long",
          "input token count", "exceeded the model's context size"]) || code == Some("context_length_exceeded")
        if low_ctx {
          return ("context_full", context_full_message(self))
        }
        return ("error", self.failure_text(status, error_detail(body), code))
      }
      Err(NeedLogin(msg)) => return ("error", msg)
      Err(e) => {
        self.check_cancel()
        raise e
      }
    }
    self.edited_pending.val = false
    self.account(resp)
    overflow_compacted = false
    match checkpoint {
      Some(cp) => {
        let cp2 = set_obj_field(cp, "tokens", jnum(meta_double(self, "last_context_tokens")))
        meta_set(self, "compaction_usage", cp2)
      }
      None => ()
    }
    match self.handle_refusal(resp) {
      Some(refused) => {
        self.save_transcript(true)
        self.save_meta()
        return ("stopped_refusal", refused)
      }
      None => ()
    }
    let keep_reasoning = match jget(self.cfg.val, "keep_reasoning_items") {
      Some(Json::False) => false
      _ => true
    }
    let (new_items, calls, reply) = prov_digest(self, resp, keep_reasoning)
    let status_str = match jget(resp, "status") {
      Some(Json::String(s)) => s
      _ => ""
    }
    if calls.length() == 0 && reply.trim().length() == 0 && status_str != "incomplete" {
      empty_replies = empty_replies + 1
      for item in new_items {
        match jget(item, "role") {
          Some(Json::String("user")) => self.items.val.push(item)
          _ => ()
        }
      }
      self.save_transcript(true)
      self.save_meta()
      if empty_replies >= 3 {
        return ("error", "the model returned no assistant text or tool calls in 3 consecutive responses; no final answer was received")
      }
      self.log("model returned no assistant text or tool calls; retrying in 0.2s (" + empty_replies.to_string() + "/2)")
      observe_retry_empty(self, empty_replies)
      self.sleep_seconds(0.2)
      continue
    }
    empty_replies = 0
    match progress.val {
      Some(pr) => pr.observe(reply)
      None => ()
    }
    for item in new_items {
      self.items.val.push(item)
    }
    if status_str == "incomplete" {
      let details = json_python_default(jgetv(resp, "incomplete_details"), false)
      self.append_note("[harness] the model response was cut off: " + details)
    }
    if reply.length() > 0 {
      self.journal("assistant", obj([("text", jstrv(reply))]))
    }
    match jget(resp, "input_transformations") {
      Some(Json::Null) | None => ()
      Some(v) => self.journal("input_transformations", obj([("entries", v)]))
    }
    let mut k = 1
    for call in calls {
      self.check_cancel()
      let name = str_of_json(jgetv(call, "name"))
      let args_text = str_of_json(jgetv(call, "arguments"))
      let mut args : Json = obj([])
      let mut result : String? = None
      match parse(args_text.to_string_view()) {
        Some(parsed) => args = parsed
        None => result = Some(name + ": arguments are not valid JSON; nothing was run")
      }
      if result is None {
        match jget(call, "invalid") {
          Some(Json::String(s)) => result = Some(s)
          _ => ()
        }
      }
      if result is None {
        result = invalid_arguments(name, args)
      }
      self.count_tool_call(name)
      self.journal("tool_call", obj([("tool", jstrv(name)), ("args", jstrv(json_python_default(args, false)))]))
      if result is None {
        if name == "bash" {
          let call_res = try Ok(self.tool_bash(args, k)) catch { e => Err(e) }
          match call_res {
            Ok(s) => result = Some(s)
            Err(Cancelled) => raise Cancelled
            Err(e) => {
              let msg = name + ": the tool call failed (" + error_kind_name(e) + ": " + describe_error(e) + ")"
              self.journal("tool_error", obj([("tool", jstrv(name)), ("error", jstrv(cut(msg, 3000)))]))
              result = Some(msg)
            }
          }
        } else {
          result = Some("unknown tool " + name)
        }
      }
      let res_text = match result {
        Some(s) => s
        None => ""
      }
      let call_id = str_of_json(jgetv(call, "call_id"))
      self.items.val.push(prov_tool_result(self.provider.val, call_id, res_text))
      k = k + 1
    }
    self.load_transcript_if_edited("mid-turn")
    self.flush_notes()
    let status_line_on = match jget(self.cfg.val, "status_line") {
      Some(Json::False) => false
      _ => true
    }
    if status_line_on {
      self.append_note(self.status_line())
    }
    self.save_transcript(true)
    self.save_meta()
    let sl = self.status_line()
    let tail_sl = if sl.length() >= 10 { sl.unsafe_substring(start=10, end=sl.length()) } else { sl }
    self.log(tail_sl + " | " + calls.length().to_string() + " tool calls | " + self.items.val.length().to_string() + " items")
    if calls.length() == 0 && status_str != "incomplete" {
      return ("done", reply)
    }
  }
  ("error", "the turn loop ended unexpectedly")
}

async fn observe_retry_empty(self : Agent, attempt : Int32) -> Unit {
  let _ = attempt
}

async fn prov_strip_images_agent(self : Agent) -> Int32 {
  match self.provider.val {
    Responses => responses_strip_images(self.items.val)
    Chat => chat_strip_images(self.items.val)
    Anthropic => anthropic_strip_images(self.items.val)
  }
}

async fn prov_strip_reasoning_agent(self : Agent) -> Int32 {
  let (items, removed) = match self.provider.val {
    Responses => responses_strip_reasoning(self.items.val)
    Chat => chat_strip_reasoning(self.items.val)
    Anthropic => anthropic_strip_reasoning(self.items.val)
  }
  if removed > 0 {
    self.items.val = items
  }
  removed
}

fn describe_error(e : Error) -> String {
  match e {
    ModelError(status, body, _, _) => "HTTP " + status.to_string()
    HttpError(status, _, _) => "HTTP " + status.to_string()
    StreamFailure(code, _, _) => str_of_opt(code)
    StreamInterrupted(msg) => msg
    NetworkError(_, msg, _) => msg
    JsonReadError(msg) => msg
    Cancelled => "cancelled"
    NeedLogin(msg) => msg
    AuthError(msg) => msg
    _ => e.to_string()
  }
}

fn out_path(self : Agent, k : Int32) -> String {
  let turn = json_number_of(jget(self.meta.val, "turn"))
  self.out_dir + "/t" + pad3(turn) + "_c" + k.to_string() + ".txt"
}

fn pad3(v : Int32) -> String {
  let s = v.to_string()
  if s.length() == 1 {
    "00" + s
  } else if s.length() == 2 {
    "0" + s
  } else {
    s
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
  let raw_timeout : Json? = match args {
    Json::Object(fields) => match fields.get("timeout_s") {
      Some(Json::Null) | None => None
      Some(v) => Some(v)
    }
    _ => None
  }
  let timeout_raw_double : Double = match raw_timeout {
    None => match jget(self.cfg.val, "bash_timeout_s") {
      Some(Json::Number(d, ..)) => if d > 0.0 { d } else { 120.0 }
      _ => 120.0
    }
    Some(Json::Number(d, ..)) => d
    Some(Json::String(s)) => {
      match parse(s.trim().to_string_view()) {
        Some(Json::Number(d, ..)) => d
        _ => return "bash: timeout_s must be a number of seconds, got " + cut(json_python_default(json_option(raw_timeout), false), 200) + "; the command was not run"
      }
    }
    Some(v) => return "bash: timeout_s must be a number of seconds, got " + cut(json_python_default(v, false), 200) + "; the command was not run"
  }
  let timeout = timeout_raw_double.to_int()
  if timeout < 1 || timeout > 86400 {
    return "bash: timeout_s must be between 1 and 86400 seconds, got " + timeout.to_string() + "; the command was not run"
  }
  let workdir = match jget(self.cfg.val, "workdir") {
    Some(Json::String(s)) => if s.length() > 0 { s } else { "/app" }
    _ => "/app"
  }
  mkdirp(workdir)
  let env_base = match jget(self.cfg.val, "shell_environment_policy") {
    Some(p) => match p {
      Json::Null => env_all()
      _ => filter_env(env_all(), Some(p.stringify()))
    }
    None => env_all()
  }
  let env_map : Map[String, Json] = Map([])
  match parse(env_base.to_string_view()) {
    Some(Json::Object(o)) => {
      for key in o.keys() {
        env_map[key] = o[key]
      }
    }
    _ => ()
  }
  env_map["FREEHAND_SESSION"] = jstrv(self.h)
  let outfile = out_path(self, k)
  if self.hooks_enabled.val {
    match hooks_pre_bash(self, cmd) {
      Some(reason) => if reason.length() > 0 {
        return "bash: blocked by hook: " + reason
      }
      None => ()
    }
  }
  write_text_atomic(outfile, "$ " + cmd + "\n")
  let shell = match which_command("bash") {
    Some(p) => p
    None => match which_command("sh") {
      Some(p) => p
      None => "bash"
    }
  }
  let res = run_shell_command(shell, "-lc", cmd, workdir, jobj(env_map).stringify(), timeout * 1000, outfile, outfile)
  self.check_cancel()
  if self.hooks_enabled.val {
    hooks_post_bash(self, cmd, res.code, res.duration_s)
  }
  let bytes = @fs.read_binary(outfile) catch { _ => Bytes::new(0) }
  let size = bytes.length()
  let raw_text = if size <= 4000000 {
    utf8_decode_lossy(bytes)
  } else {
    let head = @utf8.decode_lossy(bytes[0:2000000])
    let tail_slice = @utf8.decode_lossy(bytes[size - 2000000:size])
    let omitted = size - 4000000
    head + "\n…[" + omitted.to_string() + " bytes omitted here; full output: " + outfile + "]…\n" + tail_slice
  }
  let prefix = "$ " + cmd + "\n"
  let text = if raw_text.has_prefix(prefix) { raw_text.unsafe_substring(start=prefix.length(), end=raw_text.length()) } else { raw_text }
  // Python rstrip only in shown; chars counts the decoded text after prefix strip
  meta_add_double(self, "bash_calls", 1.0)
  self.journal("tool_result", obj([
    ("tool", jstrv("bash")),
    ("exit_code", jnumi(res.code)),
    ("killed", jboolv(res.killed)),
    ("duration_s", jnum(round1(res.duration_s))),
    ("chars", jnumi(text.length())),
    ("output", jstrv(outfile)),
  ]))
  let limit = match jget(self.cfg.val, "tool_output_max_chars") {
    Some(Json::Number(d, ..)) => if d.to_int() > 0 { d.to_int() } else { 40000 }
    _ => 40000
  }
  let shown = truncate_middle(text, limit, outfile)
  let tail = if res.killed {
    "[killed after " + timeout.to_string() + "s timeout]"
  } else {
    "[exit " + res.code.to_string() + ", " + format_fixed(res.duration_s, 1) + "s]"
  }
  let shown_trim = shown.trim().to_owned()
  let nl = if shown_trim.length() > 0 { "\n" } else { "" }
  shown_trim + nl + tail
}

fn truncate_middle(text : String, limit : Int32, full_path : String) -> String {
  if limit <= 0 || text.length() <= limit {
    return text
  }
  let head = limit / 2
  let tail = limit - head
  let removed = text.length() - head - tail
  let where_note = if full_path.length() > 0 { "; full output: " + full_path } else { "" }
  text.unsafe_substring(start=0, end=head) + "\n…[" + removed.to_string() + " chars truncated" + where_note + "]…\n" + text.unsafe_substring(start=text.length() - tail, end=text.length())
}

///|
pub fn Agent::status_line(self : Agent) -> String {
  let turn = json_number_of(jget(self.meta.val, "turn"))
  let cfg_max = max_turns_value(self.cfg.val)
  let turns_left = match jget(self.meta.val, "turns_remaining") {
    Some(Json::Number(d, ..)) => {
      let r = d.to_int()
      if cfg_max >= MAX_TURNS_UNLIMITED {
        "unlimited"
      } else if r > 0 {
        r.to_string()
      } else {
        "0"
      }
    }
    Some(Json::Null) => "unlimited"
    _ =>
      if cfg_max >= MAX_TURNS_UNLIMITED {
        "unlimited"
      } else {
        let budget = match jget(self.meta.val, "max_turns") {
          Some(Json::Number(d, ..)) => d.to_int()
          _ => cfg_max
        }
        let rem = budget - turn
        if rem > 0 {
          rem.to_string()
        } else {
          "0"
        }
      }
  }
  let ctx = meta_double(self, "last_context_tokens").to_int()
  let inp = json_number_of(jget(self.meta.val, "input_tokens"))
  let cached = json_number_of(jget(self.meta.val, "cached_tokens"))
  let out = json_number_of(jget(self.meta.val, "output_tokens"))
  let elapsed = (now_ms() / 1000.0 - meta_double(self, "t0")) / 60.0
  "[harness] turn " + turn.to_string() + " | turns left " + turns_left + " | context " +
    comma(ctx) + window_text(self) + " tokens | total in " +
    comma(inp) + " (cached " + comma(cached) + ") out " + comma(out) + " | " +
    format_fixed(elapsed, 1) + " min elapsed"
}

///|
/// Headless: work on task.md until the model replies without a tool call or a stop condition is reached.
pub async fn Agent::run(self : Agent) -> Int32 raise Error {
  let lock = try_lock_exclusive(self.state_dir + "/session.lock")
  match lock {
    None => {
      self.log("not started: session already running in another Freehand process")
      2
    }
    Some(lock_file) => {
      let result = try Ok(run_locked(self)) catch { e => Err(e) }
      unlock_file(lock_file)
      match result {
        Ok(code) => code
        Err(e) => raise e
      }
    }
  }
}

async fn run_locked(self : Agent) -> Int32 raise Error {
  let resumed = self.start()
  if !resumed {
    let task_path = self.h + "/task.md"
    let task = read_text(task_path)
    let task_text = if task.length() == 0 && !exists(task_path) { "No task given." } else if task.length() == 0 { "" } else { task }
    self.items.val = [prov_user(self, [obj([("type", jstrv("input_text")), ("text", jstrv(task_text))])])]
    self.save_transcript(true)
    self.log("start: model=" + str_of_json(jgetv(self.cfg.val, "model")) + " effort=" + str_of_json(jgetv(self.cfg.val, "reasoning_effort")) + " api=" + str_of_json(jgetv(self.cfg.val, "api_base")))
  } else {
    let turn = json_number_of(jget(self.meta.val, "turn"))
    self.log("resumed at turn " + turn.to_string() + " (" + self.items.val.length().to_string() + " items)")
  }
  let (status, summary) = self.run_turn()
  self.finish(status, summary)
  if status == "error" || status == "stopped_usage_limit" {
    1
  } else {
    0
  }
}

///|
pub async fn Agent::start(self : Agent) -> Bool raise Error {
  let resumed = self.load_state()
  self.state_loaded.val = true
  self.load_config()
  let pname = match jget(self.cfg.val, "provider") {
    Some(Json::String(s)) => s
    _ => RESPONSES
  }
  if pname != RESPONSES && pname != CHAT && pname != ANTHROPIC {
    raise ModelError(0, "unknown provider '" + pname + "'; choose one of openai-responses, anthropic, openai-chat", None, 0.0)
  }
  self.provider.val = match pname {
    CHAT => Chat
    ANTHROPIC => Anthropic
    _ => Responses
  }
  self.load_prompt()
  let argv = @env.args()
  let exe = if argv.length() > 0 { argv[0] } else { "" }
  let hash = try {
    let bytes = @fs.read_binary(exe)
    sha256_hex(bytes)
  } catch { _ => "" }
  meta_set(self, "src_hash", jstrv(hash))
  if resumed {
    let _ = self.repair_tool_pairs()
  }
  resumed
}

///|
pub async fn Agent::finish(self : Agent, status : String, summary : String) -> Unit {
  meta_set(self, "status", jstrv(status))
  meta_set(self, "finish_summary", jstrv(summary))
  write_text(self.log_dir + "/result.md", "# " + status + "\n\n" + summary + "\n")
  self.journal("finish", obj([("status", jstrv(status)), ("summary", jstrv(cut(summary, 2000)))]))
  self.save_transcript(true)
  self.save_meta()
  let turn = json_number_of(jget(self.meta.val, "turn"))
  self.log("finished: " + status + " after " + turn.to_string() + " turns")
}
