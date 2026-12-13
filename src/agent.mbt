///|
/// Freehand runtime: one ReAct loop; the model decides everything else, including what stays in its context.
/// Python original: src/freehand/runtime/agent.py (headless run() path; interactive submit/steer, WebSocket
/// transport and compaction orchestration are out of this port - see README.md).
pub const VERSION : String = "0.1.5"

///|
pub const NO_RESULT : String = "[harness] this tool call has no result: the agent process stopped before it returned"

///|
pub const IMAGE_TOKENS_EST : Int32 = 1500

///|
/// Error codes that retrying cannot fix.
let non_retryable_codes : Array[String] = [
  "subscription_sharing_usage_limit_exceeded", "subscription_sharing_user_not_eligible",
  "subscription_sharing_unsupported_capability", "subscription_sharing_route_not_supported",
  "subscription_sharing_invalid_user", "chatpass_v2_scope_not_authorized",
  "chatpass_v2_invalid_authorization_context", "insufficient_quota",
  "quota_exceeded", "usage_limit_reached", "billing_hard_limit_reached", "invalid_api_key",
  "authentication_error", "permission_error", "invalid_request_error", "context_length_exceeded",
  "model_not_found", "content_policy_violation",
]

///|
pub const USAGE_LIMIT_CODE : String = "subscription_sharing_usage_limit_exceeded"

///|
pub const LONG_CONTEXT_ABOVE : Int32 = 272000

///|
/// Official standard rates, USD per token (input, cached input, cache write, output).
pub fn per_million(inp : Double, cached : Double, write : Double, out : Double) -> Json {
  obj([
    ("input", jnum(inp / 1000000.0)),
    ("cached_input", jnum(cached / 1000000.0)),
    ("cache_write", jnum(write / 1000000.0)),
    ("output", jnum(out / 1000000.0)),
  ])
}

///|
let pricing : Map[String, Json] = build_pricing()

fn build_pricing() -> Map[String, Json] {
  let m : Map[String, Json] = Map([])
  m["gpt-6.2-astra"] = obj([("long", per_million(16, 0.80, 20, 60)), ("long_above", jnum(272000.0)), ("input", per_million(8, 0.40, 10, 40)), ("cached_input", per_million(8, 0.40, 10, 40)), ("cache_write", per_million(8, 0.40, 10, 40)), ("output", per_million(8, 0.40, 10, 40))])
  m["gpt-6.2-sol"] = obj([("long", per_million(4, 0.20, 5, 15)), ("long_above", jnum(272000.0)), ("input", per_million(2, 0.10, 2.50, 10)), ("cached_input", per_million(2, 0.10, 2.50, 10)), ("cache_write", per_million(2, 0.10, 2.50, 10)), ("output", per_million(2, 0.10, 2.50, 10))])
  m["gpt-6.1-sol"] = obj([("long", per_million(4, 0.20, 5, 15)), ("long_above", jnum(272000.0)), ("input", per_million(2, 0.10, 2.50, 10)), ("cached_input", per_million(2, 0.10, 2.50, 10)), ("cache_write", per_million(2, 0.10, 2.50, 10)), ("output", per_million(2, 0.10, 2.50, 10))])
  m["gpt-6.1-terra"] = obj([("long", per_million(2, 0.10, 2.50, 7.50)), ("long_above", jnum(272000.0)), ("input", per_million(1, 0.05, 1.25, 5)), ("cached_input", per_million(1, 0.05, 1.25, 5)), ("cache_write", per_million(1, 0.05, 1.25, 5)), ("output", per_million(1, 0.05, 1.25, 5))])
  m["gpt-6-astra"] = obj([("long", per_million(20, 2, 25, 75)), ("long_above", jnum(272000.0)), ("input", per_million(10, 1, 12.50, 50)), ("cached_input", per_million(10, 1, 12.50, 50)), ("cache_write", per_million(10, 1, 12.50, 50)), ("output", per_million(10, 1, 12.50, 50))])
  m["gpt-6-sol"] = obj([("long", per_million(4, 0.40, 5, 15)), ("long_above", jnum(272000.0)), ("input", per_million(2, 0.20, 2.50, 10)), ("cached_input", per_million(2, 0.20, 2.50, 10)), ("cache_write", per_million(2, 0.20, 2.50, 10)), ("output", per_million(2, 0.20, 2.50, 10))])
  m["gpt-6-luna"] = obj([("long", per_million(0.20, 0.02, 0.25, 0.75)), ("long_above", jnum(272000.0)), ("input", per_million(0.10, 0.01, 0.125, 0.50)), ("cached_input", per_million(0.10, 0.01, 0.125, 0.50)), ("cache_write", per_million(0.10, 0.01, 0.125, 0.50)), ("output", per_million(0.10, 0.01, 0.125, 0.50))])
  m["claude-fable-5-2"] = obj([("input", per_million(8, 0.20, 10, 40)), ("cached_input", per_million(8, 0.20, 10, 40)), ("cache_write", per_million(8, 0.20, 10, 40)), ("output", per_million(8, 0.20, 10, 40))])
  m["claude-fable-5-1"] = obj([("input", per_million(10, 0.25, 12.50, 50)), ("cached_input", per_million(10, 0.25, 12.50, 50)), ("cache_write", per_million(10, 0.25, 12.50, 50)), ("output", per_million(10, 0.25, 12.50, 50))])
  m["claude-fable-5"] = obj([("input", per_million(10, 1, 12.50, 50)), ("cached_input", per_million(10, 1, 12.50, 50)), ("cache_write", per_million(10, 1, 12.50, 50)), ("output", per_million(10, 1, 12.50, 50))])
  m["claude-opus-5-5"] = obj([("input", per_million(4, 0.20, 5, 20)), ("cached_input", per_million(4, 0.20, 5, 20)), ("cache_write", per_million(4, 0.20, 5, 20)), ("output", per_million(4, 0.20, 5, 20))])
  m["claude-opus-5"] = obj([("input", per_million(5, 0.50, 6.25, 25)), ("cached_input", per_million(5, 0.50, 6.25, 25)), ("cache_write", per_million(5, 0.50, 6.25, 25)), ("output", per_million(5, 0.50, 6.25, 25))])
  m["claude-opus-4-8"] = obj([("input", per_million(5, 0.50, 6.25, 25)), ("cached_input", per_million(5, 0.50, 6.25, 25)), ("cache_write", per_million(5, 0.50, 6.25, 25)), ("output", per_million(5, 0.50, 6.25, 25))])
  m["claude-opus-4-7"] = obj([("input", per_million(5, 0.50, 6.25, 25)), ("cached_input", per_million(5, 0.50, 6.25, 25)), ("cache_write", per_million(5, 0.50, 6.25, 25)), ("output", per_million(5, 0.50, 6.25, 25))])
  m["claude-opus-4-6"] = obj([("input", per_million(5, 0.50, 6.25, 25)), ("cached_input", per_million(5, 0.50, 6.25, 25)), ("cache_write", per_million(5, 0.50, 6.25, 25)), ("output", per_million(5, 0.50, 6.25, 25))])
  m
}

///|
/// The model name without a gateway or provider prefix.
pub fn base_model(model : String) -> String {
  let name = split_once(model, "@").0
  let slug = last_segment(name)
  let colon = str_find(slug, ":")
  let slug2 = if colon < 0 { slug } else { slug.unsafe_substring(start=0, end=colon) }
  let low = slug2.to_lower()
  match pricing.get(low) {
    Some(_) => low
    None => {
      let families : Array[String] = ["claude-", "gemini-", "deepseek-", "kimi-", "qwen", "glm-", "minimax-", "grok-"]
      for fam in families {
        let i = str_find(low, fam)
        if i >= 0 {
          return low.unsafe_substring(start=i, end=low.length())
        }
      }
      let mut best = ""
      let mut best_len = 0
      for k in pricing.keys() {
        if low.has_suffix("-" + k) && k.length() > best_len {
          best = k
          best_len = k.length()
        }
      }
      if best_len > 0 {
        best
      } else {
        slug2
      }
    }
  }
}

///|
suberror ModelError { ModelError(Int32, String, String?, Double) }

///|
suberror Cancelled

///|
suberror SessionBusy { SessionBusy(String) }

///|
pub struct Agent {
  h : String
  log_dir : String
  state_dir : String
  out_dir : String
  cfg : Ref[Json]
  prompt : Ref[String]
  items : Ref[Array[Json]]
  transcript_sha : Ref[String]
  saved_len : Ref[Int32]
  saved_bytes : Ref[Int32]
  edited_pending : Ref[Bool]
  context_est : Ref[Int32]
  notes : Ref[Array[String]]
  state_loaded : Ref[Bool]
  meta : Ref[Json]
  provider : Ref[Provider]
  trace : Trace
  req : Ref[Int32]
  cancel : Ref[Bool]
  user : String
  login_hint : String
  log_to_stderr : Ref[Bool]
  response_started : Ref[Bool]
  last_transport : Ref[String]
  retry_waited : Ref[Double]
  summary : Ref[String]
  pending_summaries : Ref[Array[String]]
  compacting : Ref[Bool]
  request_ends : Ref[Array[Int32]]
}

///|
pub async fn Agent::new(root : String) -> Agent {
  let log_dir = root + "/log"
  let state_dir = root + "/.state"
  let out_dir = log_dir + "/outputs"
  mkdirp(log_dir)
  mkdirp(state_dir)
  mkdirp(out_dir)
  {
    h: root,
    log_dir: log_dir, state_dir: state_dir, out_dir: out_dir,
    cfg: { val: default_config() },
    prompt: { val: "" },
    items: { val: [] },
    transcript_sha: { val: "" },
    saved_len: { val: 0 },
    saved_bytes: { val: 0 },
    edited_pending: { val: false },
    context_est: { val: -1 },
    notes: { val: [] },
    state_loaded: { val: false },
    meta: { val: new_meta() },
    provider: { val: Responses },
    trace: Trace::new(trace_dir(root)),
    req: { val: -1 },
    cancel: { val: false },
    user: "root",
    login_hint: "freehand login",
    log_to_stderr: { val: true },
    response_started: { val: false },
    last_transport: { val: "http" },
    retry_waited: { val: 0.0 },
    summary: { val: "" },
    pending_summaries: { val: [] },
    compacting: { val: false },
    request_ends: { val: [] },
  }
}

fn new_meta() -> Json {
  obj([
    ("turn", jnum(0.0)),
    ("t0", jnum(now_ts())),
    ("status", jstrv("running")),
    ("finish_summary", jnullv()),
    ("model_calls", jnum(0.0)),
    ("input_tokens", jnum(0.0)),
    ("cached_tokens", jnum(0.0)),
    ("cache_write_tokens", jnum(0.0)),
    ("output_tokens", jnum(0.0)),
    ("reasoning_tokens", jnum(0.0)),
    ("cost_usd", jnum(0.0)),
    ("last_context_tokens", jnum(0.0)),
    ("model_latency_s", jnum(0.0)),
    ("throttle_waits", jnum(0.0)),
    ("throttle_wait_s", jnum(0.0)),
    ("tool_calls", jnum(0.0)),
    ("bash_calls", jnum(0.0)),
    ("patches", jnum(0.0)),
    ("images", jnum(0.0)),
    ("restarts", jnum(0.0)),
    ("crashes", jnum(0.0)),
    ("transcript_edits", jnum(0.0)),
    ("config_reloads", jnum(0.0)),
    ("prompt_reloads", jnum(0.0)),
    ("src_hash", jstrv("")),
    ("transcript_sha", jstrv("")),
    ("version", jstrv(VERSION)),
    ("cost_known", jboolv(true)),
    ("session_id", jstrv(session_id())),
    ("auth", jnullv()),
  ])
}

fn session_id() -> String {
  let raw = sha256_hex(@utf8.encode(now_ts().to_string() + "freehand"))
  raw.unsafe_substring(start=0, end=32)
}


///|
fn default_config() -> Json {
  obj([
    ("model", jstrv("gpt-6-astra")),
    ("api_base", jstrv("https://api.openai.com/v1")),
    ("provider", jstrv(RESPONSES)),
    ("api_key_env", jstrv("OPENAI_API_KEY")),
    ("auth", jstrv("auto")),
    ("stream", jboolv(true)),
    ("prompt_cache_key", jboolv(true)),
    ("reasoning_effort", jstrv("high")),
    ("reasoning_summary", jnullv()),
    ("service_tier", jnullv()),
    ("progress_updates", jboolv(false)),
    ("max_output_tokens", jnullv()),
    ("parallel_tool_calls", jboolv(true)),
    ("keep_reasoning_items", jboolv(true)),
    ("compaction", settings(None, RESPONSES, "gpt-6-astra")),
    ("workdir", jstrv("/app")),
    ("bash_timeout_s", jnum(120.0)),
    ("tool_output_max_chars", jnum(40000.0)),
    ("image_max_bytes", jnum(4000000.0)),
    ("status_line", jboolv(true)),
    ("max_turns", jnum(1000.0)),
    ("max_cost_usd", jnullv()),
    ("pricing_per_token", jnullv()),
    ("context_window", jnullv()),
    ("shell_environment_policy", jnullv()),
    ("send_reasoning", jstrv("auto")),
    ("request_extra", jnullv()),
    ("accounts", jnullv()),
    ("retry_budget_s", jnullv()),
    ("request_max_retries", jnum(4.0)),
    ("stream_max_retries", jnum(5.0)),
    ("unbounded_connection_retries", jboolv(true)),
    ("stream_idle_timeout_ms", jnum(300000.0)),
  ])
}

///|
pub fn Agent::cfg_of(self : Agent) -> Json {
  self.cfg.val
}

///|
pub fn Agent::prompt_of(self : Agent) -> String {
  self.prompt.val
}

///|
pub fn Agent::meta_of(self : Agent) -> Json {
  self.meta.val
}

///|
pub fn Agent::tools_json(self : Agent) -> Json {
  jarr(tool_specs(self.user))
}

///|
pub fn Agent::tools_json_items(self : Agent) -> Array[Json] {
  tool_specs(self.user)
}

///|
pub async fn Agent::log(self : Agent, msg : String) -> Unit {
  let line = time_str() + " " + msg
  let harness_path = self.log_dir + "/harness.log"
  let cur = read_text(harness_path)
  write_text(harness_path, cur + line + "\n")
  if self.log_to_stderr.val {
    write_stderr(line + "\n")
  }
}

fn time_str() -> String {
  let secs = now_ts().to_int()
  let h = (secs / 3600) % 24
  let m = (secs / 60) % 60
  let s = secs % 60
  pad2((h / 1).to_string()) + ":" + pad2((m / 1).to_string()) + ":" + pad2((s / 1).to_string())
}

fn pad2(s : String) -> String {
  if s.length() == 1 {
    "0" + s
  } else {
    s
  }
}

///|
pub async fn Agent::journal(self : Agent, kind : String, fields : Json) -> Unit {
  let rec : Array[(String, Json)] = [
    ("ts", jnum(now_ts())),
    ("turn", json_meta_turn(self)),
    ("kind", jstrv(kind)),
  ]
  let f = match fields {
    Json::Object(m) => m
    _ => Map([])
  }
  for k in map_keys(f) {
    rec.push((k, jgetv(fields, k)))
  }
  let path = self.log_dir + "/journal.jsonl"
  let cur = read_text(path)
  write_text(path, cur + obj(rec).stringify() + "\n")
}

fn json_meta_turn(agent : Agent) -> Json {
  match agent.meta.val {
    Json::Object(fields) => match fields.get("turn") {
      Some(Json::Number(d, ..)) => jnum(d)
      _ => jnum(0.0)
    }
    _ => jnum(0.0)
  }
}

///|
pub fn Agent::check_cancel(self : Agent) -> Unit raise Error {
  if self.cancel.val {
    raise Cancelled
  }
}

///|
pub fn Agent::append_note(self : Agent, text : String) -> Unit {
  self.notes.val.push(text)
}

///|
pub fn Agent::flush_notes(self : Agent) -> Unit {
  if self.notes.val.length() > 0 {
    let joined = join_str(self.notes.val, "\n")
    self.notes.val = []
    prov_add_note(self, joined)
  }
}

fn join_str(items : Array[String], sep : String) -> String {
  let mut out = ""
  let mut first = true
  for item in items {
    if !first {
      out = out + sep
    }
    out = out + item
    first = false
  }
  out
}

///|
pub async fn Agent::load_config(self : Agent) -> Unit {
  let p = self.h + "/config.json"
  let raw = read_text(p)
  if raw.length() == 0 {
    write_text(p, default_config().stringify() + "\n")
    return
  }
  match parse(raw.to_string_view()) {
    Some(Json::Object(data)) => {
      match validate(mget(data, "compaction")) {
        Err(msg) => self.append_note("[harness] compaction settings are invalid (" + msg + "); the defaults stay in effect.")
        Ok(_) => ()
      }
      match mget(data, "progress_updates") {
        Some(Json::True) => ()
        Some(Json::False) => ()
        Some(_) => self.append_note("[harness] progress_updates must be true or false; the previous setting stays in effect.")
        None => ()
      }
      let cfg : Map[String, Json] = Map([])
      let def = default_config()
      match def {
        Json::Object(d) => {
          for k in map_keys(d) {
            cfg[k] = d[k]
          }
        }
        _ => ()
      }
      for k in map_keys(data) {
        cfg[k] = data[k]
      }
      match jstr(mget(cfg, "api_key_env")) {
        Some(s) => {
          if s.length() == 0 {
            cfg["api_key_env"] = jnullv()
          }
        }
        None => cfg["api_key_env"] = jnullv()
      }
      self.cfg.val = jobj(cfg)
    }
    _ => self.append_note("[harness] config.json is not valid JSON; the previous settings stay in effect.")
  }
}

///|
///|
/// The prompt FreeHand ships, written to prompt.md when a session has none. A fresh session used to
/// get a one-line stub, so the model never saw the editable-context instructions and could not manage its
/// own transcript. The {transcript_path} and {image_part} placeholders are filled in by load_prompt.
pub const DEFAULT_PROMPT : String =
  "You are a coding agent. You run inside a minimal framework: one loop that sends this " +
  "conversation to you, executes the tools you call, and appends their results. Nothing else is " +
  "decided for you. How you approach the task, how you use your context, and so on are all yours to " +
  "manage. We do not restrict how you complete the task; your goal is to complete it as efficiently " +
  "and accurately as possible, giving it your best effort.\n" +
  "\n" +
  "Tool: bash.\n" +
  "\n" +
  "Your editable context is stored in {transcript_path}. The framework writes it after every turn. " +
  "You can edit it to remove, shorten or reorganize anything; if the file changes, your version is " +
  "what gets sent next. Good context management should reduce overhead and remove irrelevant " +
  "information from the context so you can stay more focused and do better work. To view an image, " +
  "add it as {image_part} to {transcript_path}; you will see it on the next turn.\n" +
  "\n" +
  "After each turn the framework appends one line with the turn number, the current context size, " +
  "tokens and cost so far, and elapsed time. When the task is done, reply without calling a tool: " +
  "that reply ends the task, so say what was produced and where.\n"

pub async fn Agent::load_prompt(self : Agent) -> Unit {
  let p = self.h + "/prompt.md"
  let raw = read_text(p)
  let body = if raw.length() == 0 {
    write_text(p, DEFAULT_PROMPT)
    DEFAULT_PROMPT
  } else {
    raw
  }
  let prompt = body.replace(old="{transcript_path}", new=self.h + "/transcript.json")
    .replace(old="{image_part}", new=prov_image_part(self.provider.val))
  match jget(self.cfg.val, "progress_updates") {
    Some(Json::True) => self.prompt.val = prompt + PROMPT
    _ => self.prompt.val = prompt
  }
}

///|
pub async fn Agent::repair_tool_pairs(self : Agent) -> Int32 {
  let (items, added) = prov_pair_calls(self, NO_RESULT)
  if added > 0 {
    self.items.val = items
    self.append_note("[harness] " + added.to_string() + " tool call(s) had no result because the agent process stopped before they returned; each got an error result. Re-run them if still needed.")
    self.journal("tool_result_repair", obj([("added", jnum(added.to_double()))]))
    self.save_transcript(true)
  }
  added
}

///|
pub async fn Agent::save_transcript(self : Agent, good : Bool) -> Unit {
  let path = self.h + "/transcript.json"
  let raw = jarr(self.items.val).stringify() + "\n"
  write_text(path, raw)
  self.saved_bytes.val = raw.length().to_int()
  self.transcript_sha.val = sha256_hex(@utf8.encode(raw))
  self.saved_len.val = self.items.val.length()
  self.meta.val = set_obj_field(self.meta.val, "transcript_sha", jstrv(self.transcript_sha.val))
  if good && !self.edited_pending.val {
    write_text(self.state_dir + "/transcript.last_good.json", raw)
  }
}

///|
pub async fn Agent::load_transcript_if_edited(self : Agent, when : String) -> Unit {
  let p = self.h + "/transcript.json"
  let raw = read_text(p)
  if raw.length() == 0 {
    return
  }
  if sha256_hex(@utf8.encode(raw)) == self.transcript_sha.val {
    return
  }
  let tail : Array[Json] = []
  let mut i = self.saved_len.val
  while i < self.items.val.length() {
    tail.push(self.items.val[i])
    i = i + 1
  }
  let parsed = match parse(raw.to_string_view()) {
    Some(Json::Object(data)) => match data.get("items") {
      Some(Json::Array(items)) => Some(items)
      _ => None
    }
    Some(Json::Array(items)) => Some(items)
    _ => None
  }
  match parsed {
    None => {
      self.append_note("[harness] transcript.json was edited but could not be loaded; the previous transcript is used.")
      self.transcript_sha.val = sha256_hex(@utf8.encode(raw))
      return
    }
    Some(items) => {
      let before = self.saved_len.val
      let old : Array[Json] = []
      let mut i = 0
      while i < before {
        old.push(self.items.val[i])
        i = i + 1
      }
      self.trace.edit(json_turn_of(self), when, old, items)
      let all : Array[Json] = []
      for it in items {
        all.push(it)
      }
      for it in tail {
        all.push(it)
      }
      self.items.val = all
      self.transcript_sha.val = sha256_hex(@utf8.encode(raw))
      self.edited_pending.val = true
      self.meta.val = set_obj_field(self.meta.val, "transcript_edits", jnumi(json_number_of(jget(self.meta.val, "transcript_edits")) + 1))
      let kept = if tail.length() > 0 { "; the " + tail.length().to_string() + " items of the current turn were appended after them" } else { "" }
      self.append_note("[harness] loaded your edited transcript.json (" + before.to_string() + " -> " + items.length().to_string() + " items" + kept + ").")
      let t0 = if self.context_est.val >= 0 { self.context_est.val } else { json_number_of(jget(self.meta.val, "last_context_tokens")) }
      let (t1, _, _) = estimate_tokens(t0, old, items)
      self.context_est.val = t1
      self.journal("transcript_edit", obj([
        ("when", jstrv(when)),
        ("items_before", jnum(before.to_double())),
        ("items_after", jnum(items.length().to_double())),
        ("tail", jnum(tail.length().to_double())),
        ("tokens_after_est", jnum(t1.to_double())),
      ]))
    }
  }
}

fn json_number_of(j : Json?) -> Int32 {
  match j {
    Some(Json::Number(d, ..)) => d.to_int()
    _ => 0
  }
}

fn json_number_of_opt(j : Json?) -> Int32 {
  match j {
    Some(Json::Number(d, ..)) => d.to_int()
    _ => 0
  }
}

fn json_turn_of(agent : Agent) -> Int32 {
  json_number_of(jget(agent.meta.val, "turn"))
}

///|
/// The context size after an edit, from the context before it.
pub fn estimate_tokens(t0 : Int32, before : Array[Json], after : Array[Json]) -> (Int32, Int32, Int32) {
  let (b, bi) = text_size(before)
  let (a, ai) = text_size(after)
  if t0 == 0 || b == 0 {
    (-1, bi, ai)
  } else {
    let text = if t0 - bi * IMAGE_TOKENS_EST < 0 { 0 } else { t0 - bi * IMAGE_TOKENS_EST }
    let scaled = (text.to_double() * (a.to_double() / (b.to_double())) + ai.to_double() * IMAGE_TOKENS_EST.to_double()).to_int()
    (scaled, bi, ai)
  }
}

fn text_size(value : Array[Json]) -> (Int32, Int32) {
  strip_size(jarr(value))
}

fn strip_size(v : Json) -> (Int32, Int32) {
  match v {
    Json::String(s) => (s.length(), 0)
    Json::Array(items) => {
      let mut chars = 0
      let mut images = 0
      for item in items {
        let (c, i) = strip_size(item)
        chars = chars + c
        images = images + i
      }
      (chars, images)
    }
    Json::Object(fields) => {
      let t = match fields.get("type") {
        Some(Json::String(s)) => s
        _ => ""
      }
      if t == "input_image" || t == "image" || t == "image_url" {
        return (1, 1)
      }
      let mut chars = 0
      for k in fields.keys() {
        let (c, i) = strip_size(fields[k])
        chars = chars + c
      }
      (chars, 0)
    }
    _ => (0, 0)
  }
}

fn set_obj_field(v : Json, key : String, value : Json) -> Json {
  match v {
    Json::Object(fields) => {
      let f2 : Map[String, Json] = Map([])
      for k in fields.keys() {
        f2[k] = fields[k]
      }
      f2[key] = value
      jobj(f2)
    }
    _ => v
  }
}

fn meta_set(agent : Agent, key : String, value : Json) -> Unit {
  agent.meta.val = set_obj_field(agent.meta.val, key, value)
}

fn jgetv(j : Json, key : String) -> Json {
  match jget(j, key) {
    Some(v) => v
    None => jnullv()
  }
}

///|
pub async fn Agent::sync(self : Agent) -> Bool {
  let disk = read_json_opt(self.state_dir + "/meta.json")
  let theirs = match disk {
    Some(Json::Object(fields)) => match fields.get("transcript_sha") {
      Some(Json::String(s)) => Some(s)
      _ => None
    }
    _ => None
  }
  match theirs {
    None => false
    Some(t) => {
      if t == self.transcript_sha.val {
        return false
      }
      let disk_transcript = read_text(self.h + "/transcript.json")
      if sha256_hex(@utf8.encode(disk_transcript)) != t {
        return false
      }
      let _ = self.load_state()
      self.context_est.val = -1
      true
    }
  }
}

async fn read_json_opt(path : String) -> Json? {
  let raw = read_text(path)
  if raw.length() == 0 {
    None
  } else {
    match parse(raw.to_string_view()) {
      Some(j) => Some(j)
      None => None
    }
  }
}

///|
pub async fn Agent::save_meta(self : Agent) -> Unit {
  let t0 = match self.meta.val {
    Json::Object(fields) => json_number_of(fields.get("t0"))
    _ => 0
  }
  self.meta.val = set_obj_field(self.meta.val, "elapsed_s", jnum(round1(now_ts() - t0.to_double())))
  write_text(self.state_dir + "/meta.json", self.meta.val.stringify() + "\n")
}

///|
pub async fn Agent::load_state(self : Agent) -> Bool {
  match read_json_opt(self.state_dir + "/meta.json") {
    None => false
    Some(meta) => {
      match meta {
        Json::Object(fields) => {
          let merged : Map[String, Json] = Map([])
          let def = new_meta()
          match def {
            Json::Object(d) => {
              for k in map_keys(d) {
                merged[k] = d[k]
              }
            }
            _ => ()
          }
          for k in map_keys(fields) {
            merged[k] = fields[k]
          }
          self.meta.val = jobj(merged)
        }
        _ => ()
      }
      self.edited_pending.val = match self.meta.val {
        Json::Object(fields) => match fields.get("transcript_edit_pending") {
          Some(Json::True) => true
          _ => false
        }
        _ => false
      }
      let raw = read_text(self.h + "/transcript.json")
      if raw.length() > 0 {
        let loaded = match parse(raw.to_string_view()) {
          Some(Json::Object(data)) => match data.get("items") {
            Some(Json::Array(items)) => Some(items)
            _ => None
          }
          _ => None
        }
        match loaded {
          Some(items) => {
            self.items.val = items
            self.transcript_sha.val = sha256_hex(@utf8.encode(raw))
          }
          None => load_last_good(self)
        }
      }
      self.saved_len.val = self.items.val.length()
      true
    }
  }
}

async fn load_last_good(agent : Agent) -> Unit {
  let raw = read_text(agent.state_dir + "/transcript.last_good.json")
  if raw.length() == 0 {
    return
  }
  match parse(raw.to_string_view()) {
    Some(Json::Object(data)) => match data.get("items") {
      Some(Json::Array(items)) => agent.items.val = items
      _ => ()
    }
    _ => ()
  }
  agent.transcript_sha.val = ""
}

///|
/// Account one model call: tokens, cost and the status line counters.
pub async fn Agent::account(self : Agent, resp : Json) -> Unit {
  let usage = match resp {
    Json::Object(fields) => match fields.get("usage") {
      Some(Json::Object(u)) => u
      _ => Map([])
    }
    _ => Map([])
  }
  let inp = json_number_of_opt(usage.get("input_tokens"))
  let details = match usage.get("input_tokens_details") {
    Some(Json::Object(d)) => d
    _ => Map([])
  }
  let cached = json_number_of_opt(details.get("cached_tokens"))
  let written = json_number_of_opt(details.get("cache_write_tokens"))
  let out = json_number_of_opt(usage.get("output_tokens"))
  let out_details = match usage.get("output_tokens_details") {
    Some(Json::Object(d)) => d
    _ => Map([])
  }
  let reasoning = json_number_of_opt(out_details.get("reasoning_tokens"))
  let priced = str_of_json(jgetv(self.cfg.val, "model"))
  let pr = match jget(self.cfg.val, "pricing_per_token") {
    Some(p) => Some(p)
    _ => pricing.get(base_model(priced))
  }
  let model_calls_add = 1.0
  let input_add = inp.to_double()
  let cached_add = cached.to_double()
  let written_add = written.to_double()
  let output_add = out.to_double()
  let reasoning_add = reasoning.to_double()
  match pr {
    Some(r) => {
      let use_long = match r {
        Json::Object(fields) => match fields.get("long") {
          Some(_) => inp > json_number_of_opt(fields.get("long_above"))
          _ => false
        }
        _ => false
      }
      let rate = match r {
        Json::Object(fields) => if use_long { fields.get("long") } else { Some(jobj(fields)) }
        _ => None
      }
      let plain = if inp - cached - written < 0 { 0 } else { inp - cached - written }
      let rate_in = json_number_of_opt(match rate {
        Some(Json::Object(f)) => f.get("input")
        _ => None
      })
      let rate_cached = json_number_of_opt(match rate {
        Some(Json::Object(f)) => f.get("cached_input")
        _ => None
      })
      let rate_write = json_number_of_opt(match rate {
        Some(Json::Object(f)) => f.get("cache_write")
        _ => None
      })
      let rate_out = json_number_of_opt(match rate {
        Some(Json::Object(f)) => f.get("output")
        _ => None
      })
      let write_rate = if rate_write == 0 { rate_in } else { rate_write }
      let term1 = plain.to_double() * rate_in.to_double()
      let term2 = cached.to_double() * rate_cached.to_double()
      let term3 = written.to_double() * write_rate.to_double()
      let term4 = out.to_double() * rate_out.to_double()
      let cost = term1 + term2 + term3 + term4
      let cost_usd = cost / 1000000.0
      meta_set(self, "model_calls", jnumi(json_number_of(jget(self.meta.val, "model_calls")) + model_calls_add.to_int()))
      meta_set(self, "input_tokens", jnumi(json_number_of(jget(self.meta.val, "input_tokens")) + inp))
      meta_set(self, "cached_tokens", jnumi(json_number_of(jget(self.meta.val, "cached_tokens")) + cached))
      meta_set(self, "cache_write_tokens", jnumi(json_number_of(jget(self.meta.val, "cache_write_tokens")) + written))
      meta_set(self, "output_tokens", jnumi(json_number_of(jget(self.meta.val, "output_tokens")) + out))
      meta_set(self, "reasoning_tokens", jnumi(json_number_of(jget(self.meta.val, "reasoning_tokens")) + reasoning))
      meta_set(self, "cost_usd", jnum(round6(json_number_of(jget(self.meta.val, "cost_usd")).to_double() + cost_usd)))
      meta_set(self, "last_context_tokens", jnum(inp.to_double()))
      self.context_est.val = -1
      self.journal("model_call", obj([
        ("request", jnum(self.req.val.to_double())),
        ("input_tokens", jnum(input_add)),
        ("cached_tokens", jnum(cached_add)),
        ("output_tokens", jnum(output_add)),
        ("cost_usd", jnum(cost_usd)),
      ]))
    }
    None => match resp {
      Json::Object(fields) => match fields.get("cost_usd") {
        Some(Json::Number(d, ..)) => {
          meta_set(self, "model_calls", jnumi(json_number_of(jget(self.meta.val, "model_calls")) + model_calls_add.to_int()))
          meta_set(self, "input_tokens", jnumi(json_number_of(jget(self.meta.val, "input_tokens")) + inp))
          meta_set(self, "cached_tokens", jnumi(json_number_of(jget(self.meta.val, "cached_tokens")) + cached))
          meta_set(self, "cache_write_tokens", jnumi(json_number_of(jget(self.meta.val, "cache_write_tokens")) + written))
          meta_set(self, "output_tokens", jnumi(json_number_of(jget(self.meta.val, "output_tokens")) + out))
          meta_set(self, "reasoning_tokens", jnumi(json_number_of(jget(self.meta.val, "reasoning_tokens")) + reasoning))
          meta_set(self, "cost_usd", jnum(round6(json_number_of(jget(self.meta.val, "cost_usd")).to_double() + d)))
          meta_set(self, "last_context_tokens", jnum(inp.to_double()))
          meta_set(self, "cost_known", jboolv(true))
          self.context_est.val = -1
        }
        _ => {
          meta_set(self, "model_calls", jnumi(json_number_of(jget(self.meta.val, "model_calls")) + model_calls_add.to_int()))
          meta_set(self, "input_tokens", jnumi(json_number_of(jget(self.meta.val, "input_tokens")) + inp))
          meta_set(self, "cached_tokens", jnumi(json_number_of(jget(self.meta.val, "cached_tokens")) + cached))
          meta_set(self, "cache_write_tokens", jnumi(json_number_of(jget(self.meta.val, "cache_write_tokens")) + written))
          meta_set(self, "output_tokens", jnumi(json_number_of(jget(self.meta.val, "output_tokens")) + out))
          meta_set(self, "reasoning_tokens", jnumi(json_number_of(jget(self.meta.val, "reasoning_tokens")) + reasoning))
          meta_set(self, "cost_known", jboolv(false))
        }
      }
      _ => ()
    }
  }
}

///|
/// The secret for the next call and which credential it is.
pub async fn Agent::credentials(self : Agent, force_refresh : Bool) -> (String?, String) raise Error {
  let mode = match jget(self.cfg.val, "auth") {
    Some(Json::String(s)) => s
    _ => "auto"
  }
  if mode == "google" {
    return (None, "google")
  }
  if plan_signs(self.cfg.val) {
    match Store::new(None).access_token(force_refresh) {
      Ok(t) => return (Some(t), "chatgpt")
      Err(e) => raise e
    }
  }
  if mode == "auto" || mode == "api_key" {
    match key_env(self.cfg.val, self.provider.val) {
      Some(env) => match api_key(Some(env)) {
        Some(k) => return (Some(k), "api_key")
        None => ()
      }
      None => ()
    }
  }
  (None, "none")
}

///|
/// Whether the ChatGPT sign-in signs this config calls.
pub async fn plan_signs(cfg : Json) -> Bool {
  match jget(cfg, "provider") {
    Some(Json::String(p)) => if p != RESPONSES { return false }
    _ => ()
  }
  let mode = match jget(cfg, "auth") {
    Some(Json::String(s)) => s
    _ => "auto"
  }
  if mode != "auto" {
    return mode == "chatgpt"
  }
  let default_base = "https://api.openai.com/v1"
  let configured = match jget(cfg, "api_base") {
    Some(Json::String(s)) => s
    _ => default_base
  }
  if trim_right(configured, "/") != trim_right(default_base, "/") {
    return false
  }
  match jget(cfg, "api_key_env") {
    Some(Json::String(env)) => {
      if env != "OPENAI_API_KEY" {
        match api_key(Some(env)) {
          Some(_) => return false
          None => ()
        }
      }
    }
    _ => ()
  }
  Store::new(None).has_login()
}

///|
pub fn Agent::retry_limit(self : Agent, key : String) -> Int32 {
  let value = jget(self.cfg.val, key)
  let def = match jget(default_config(), key) {
    Some(Json::Number(d, ..)) => d.to_int()
    _ => 0
  }
  let v = match value {
    Some(Json::Number(d, ..)) => d.to_int()
    _ => def
  }
  if v < 0 {
    0
  } else if v > 100 {
    100
  } else {
    v
  }
}

///|
pub async fn Agent::backoff(
  self : Agent,
  wait : Double,
  reason : String,
  attempt : Int32,
  status : Int32?,
  layer : String,
) -> Bool {
  match jget(self.cfg.val, "retry_budget_s") {
    Some(Json::Number(d, ..)) => {
      let budget = d
      if self.retry_waited.val + wait > budget {
        return false
      }
    }
    _ => ()
  }
  self.log("model call failed (" + reason + "); retrying in " + wait.to_string() + "s (" + layer + " retry " + (attempt + 1).to_string() + ")")
  self.retry_waited.val = self.retry_waited.val + wait
  if status == Some(429) || (status is Some(v) && v >= 500) {
    meta_set(self, "throttle_waits", jnumi(json_number_of(jget(self.meta.val, "throttle_waits")) + 1))
    meta_set(self, "throttle_wait_s", jnum(json_number_of(jget(self.meta.val, "throttle_wait_s")).to_double() + wait))
  }
  true
}

///|
pub async fn Agent::sending(self : Agent, body : Json, key : String) -> Unit {
  self.req.val = self.trace.request(body, key, json_turn_of(self), None)
}

///|
pub async fn Agent::outcome(self : Agent, ok : Bool, extra : Json) -> Unit {
  match self.req.val {
    n if n >= 0 => self.trace.response(n, ok, extra)
    _ => ()
  }
}
