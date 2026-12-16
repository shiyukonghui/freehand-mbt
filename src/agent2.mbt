///|
/// The model call with its retries, and the recovery decisions of the turn loop.
pub enum Decision {
  OkValue(Json)
  RetryValue(Double, String)
  GiveUpValue(Error)
}

///|
pub enum Recovery {
  ContinueValue
  GiveUpValue(String, String)
}

fn now_seconds() -> Double {
  now_ms() / 1000.0
}

///|
pub async fn Agent::on_stream(self : Agent, kind : String, data : Json) -> Unit raise Error {
  self.check_cancel()
  if self.compacting.val {
    return
  }
  match kind {
    "response.reasoning_summary_text.delta" => match data {
      Json::Object(fields) => match fields.get("delta") {
          Some(Json::String(s)) => self.summary.val = self.summary.val + s
          _ => ()
        }
      _ => ()
    }
    "response.reasoning_summary_part.done" => {
      if self.summary.val.length() > 0 {
        match self.req.val {
          n if n >= 0 => self.trace.note(Some(n), "summary", obj([("text", jstrv(self.summary.val))]))
          _ => ()
        }
        self.pending_summaries.val.push(cut(self.summary.val, 20000))
        self.summary.val = ""
      }
    }
    _ => ()
  }
}

fn pow2d(n : Int32) -> Double {
  let mut out = 1.0
  let mut i = 0
  while i < n {
    out = out * 2.0
    i = i + 1
  }
  out
}

pub fn retry_delay(attempt : Int32) -> Double {
  let capped = if attempt > 32 { 32 } else if attempt < 0 { 0 } else { attempt }
  0.2 * pow2d(capped) * random_jitter()
}

fn retry_delay_fixed(attempt : Int32) -> Double {
  let capped = if attempt > 32 { 32 } else if attempt < 0 { 0 } else { attempt }
  0.2 * pow2d(capped)
}

fn connection_problem_text(kind : NetworkKind, msg : String) -> String {
  match kind {
    Stalled => "the service did not answer in time (" + msg + ")"
    Timeout => "the service did not answer in time"
    Refused => "the connection was refused (is the service running at that address?)"
    Dns => "the service's address could not be found (DNS); check the network or api_base"
    Tls => "the connection failed (" + msg + ")"
    ConnectionFailed => if msg.length() > 0 { "the connection failed (" + msg + ")" } else { "the connection failed" }
    Other => if msg.length() > 0 { msg } else { "no answer" }
  }
}

fn error_kind_name(e : Error) -> String {
  match e {
    ModelError(_, _, _, _) => "ModelError"
    HttpError(_, _, _) => "HTTPStatusError"
    StreamFailure(_, _, _) => "StreamFailure"
    StreamInterrupted(_) => "StreamInterrupted"
    NetworkError(_, _, _) => "NetworkError"
    JsonReadError(_) => "JSONDecodeError"
    Cancelled => "Cancelled"
    NeedLogin(_) => "NeedLogin"
    AuthError(_) => "AuthError"
    _ => "Error"
  }
}

fn error_status(e : Error) -> Int32? {
  match e {
    HttpError(status, _, _) => Some(status)
    ModelError(status, _, _, _) => if status > 0 { Some(status) } else { None }
    StreamFailure(_, _, _) => None
    NetworkError(k, _, _) => if k == Timeout || k == Stalled { None } else { None }
    _ => None
  }
}

fn error_code_of(e : Error) -> String? {
  match e {
    HttpError(_, body, _) => error_code(body)
    StreamFailure(code, _, _) => code
    ModelError(_, _, code, _) => code
    _ => None
  }
}

fn error_body_text(e : Error) -> String {
  match e {
    HttpError(status, body, _) => "HTTP " + status.to_string() + ": " + body
    StreamFailure(code, body, _) => cut(body, 2000)
    StreamInterrupted(msg) => msg
    NetworkError(_, msg, _) => msg
    JsonReadError(msg) => msg
    ModelError(status, body, _, _) => if status > 0 { "HTTP " + status.to_string() + ": " + body } else { body }
    NeedLogin(msg) => msg
    AuthError(msg) => msg
    Cancelled => "cancelled"
    _ => e.to_string()
  }
}

fn is_non_retryable(code : String?) -> Bool {
  match code {
    Some(c) => contains_str_arr(non_retryable_codes, c)
    None => false
  }
}

fn contains_str_arr(arr : Array[String], s : String) -> Bool {
  for x in arr {
    if x == s {
      return true
    }
  }
  false
}

fn is_rate_limit_code(code : String?) -> Bool {
  match code {
    Some(c) => c == "rate_limit_exceeded" || c == "rate_limit_error"
    None => false
  }
}

fn is_local_base(cfg : Json) -> Bool {
  let base = match jget(cfg, "api_base") {
    Some(Json::String(s)) => s
    _ => ""
  }
  let host = host_of_dashed(base)
  host == "localhost" || host == "::1" || host == "0.0.0.0" || host.starts_with("127.")
}

fn host_of_dashed(base : String) -> String {
  let (_, rest) = split_once(base, "://")
  let s = if rest.length() > 0 { rest } else { base }
  let idx = match s.find("/") {
    Some(i) => i
    None => s.length()
  }
  let hp = s.unsafe_substring(start=0, end=idx).to_lower()
  let colon = match hp.find(":") {
    Some(i) => i
    None => hp.length()
  }
  hp.unsafe_substring(start=0, end=colon)
}

pub fn host_of_url(base : String) -> String {
  host_of_dashed(base)
}

///|
pub async fn Agent::gave_up(self : Agent, status : Int32, body : String, code : String?) -> Error {
  let err = ModelError(status, body, code, self.retry_waited.val)
  let waited = if self.retry_waited.val > 0.0 { " after retrying for " + self.retry_waited.val.to_string() + "s" } else { "" }
  self.log("model call failed" + waited + ": " + (if status > 0 { "HTTP " + status.to_string() + ": " + cut(body, 200) } else { cut(body, 200) }))
  err
}

fn gave_up_local_body(cfg : Json) -> String {
  let base = match jget(cfg, "api_base") {
    Some(Json::String(s)) => s
    _ => ""
  }
  let (_, rest) = split_once(base, "://")
  let s = if rest.length() > 0 { rest } else { base }
  let idx = match s.find("/") {
    Some(i) => i
    None => s.length()
  }
  let where_s = s.unsafe_substring(start=0, end=idx)
  let where2 = if where_s.length() > 0 { where_s } else { base }
  "nothing is listening at " + where2 + " (the connection was refused). That address is on this machine: start the server there (a gateway such as LiteLLM, or Ollama), or point api_base at the right port. Not retried for longer, because waiting does not start a server"
}

///|
/// A failed model call in words the person can act on.
pub fn Agent::failure_text(self : Agent, status : Int32, detail : String, code : String?) -> String {
  let base = match jget(self.cfg.val, "api_base") {
    Some(Json::String(s)) => host_of_url(s)
    _ => ""
  }
  let host = if base.length() > 0 { base } else { "the service" }
  let raw_detail = if detail.length() == 0 { "no details" } else { detail }
  let ends_ok = raw_detail.has_suffix(".") || raw_detail.has_suffix("!") || raw_detail.has_suffix("?")
  let ends_url = ends_with_url(raw_detail)
  let with_stop = if ends_ok || ends_url { raw_detail } else { raw_detail + "." }
  let chatgpt = match self.meta.val {
    Json::Object(fields) => match fields.get("auth") {
      Some(Json::String("chatgpt")) => true
      _ => false
    }
    _ => false
  }
  let env = key_env(self.cfg.val, self.provider.val)
  let retried = if self.retry_waited.val > 0.0 { ", still after retrying for " + self.retry_waited.val.to_string() + "s" } else { "" }
  match status {
    0 => "No answer from " + host + retried + ": " + with_stop
    401 => {
      match env {
        None => {
          if !chatgpt {
            host + " asked for an API key and none was sent (HTTP 401): " + with_stop + " Name the variable that holds the key for this address with --api-key-env (or \"api_key_env\" in config.json)."
          } else {
            host + " did not accept the ChatGPT sign-in (HTTP 401): " + with_stop + " Run " + self.login_hint + " to sign in again."
          }
        }
        Some(e) => {
          let fix = if chatgpt { "Run " + self.login_hint + " to sign in again." } else { "Check the key in $" + e + ", or save a new one with " + self.login_hint + "." }
          host + " did not accept the " + (if chatgpt { "ChatGPT sign-in" } else { "API key" }) + " (HTTP 401): " + with_stop + " " + fix
        }
      }
    }
    402 => host + " says the account has no credit or quota left (HTTP 402): " + with_stop
    403 => host + " refused the request (HTTP 403): " + with_stop
    404 => host + " does not know the model " + str_of_json(jgetv(self.cfg.val, "model")) + " or the address (HTTP 404): " + with_stop + " Pick another model with /model, or check api_base."
    413 => "The request is too large for " + host + " (HTTP 413): " + with_stop
    429 => host + " is limiting requests from this account (HTTP 429)" + retried + ": " + with_stop
    _ if status >= 500 => host + " is failing (HTTP " + status.to_string() + ")" + retried + ": " + with_stop
    200 => host + " sent a reply that could not be read" + retried + ": " + with_stop
    _ => {
      let c = match code {
        Some(c) => c
        None => ""
      }
      if status == 402 || c == "insufficient_quota" {
        host + " says the account has no credit or quota left (HTTP " + status.to_string() + "): " + with_stop
      } else {
        host + " answered HTTP " + status.to_string() + ": " + with_stop
      }
    }
  }
}

fn ends_with_url(s : String) -> Bool {
  let i = s.length()
  let mut start = i
  while start > 0 && s.at(start - 1) != ' ' && s.at(start - 1) != '\n' && s.at(start - 1) != '\t' {
    start = start - 1
  }
  let last = s.unsafe_substring(start=start, end=i)
  last.starts_with("http://") || last.starts_with("https://")
}

///|
/// The usage of one reply in the shape the trace records; 0 when the reply carries none.
fn usage_of(resp : Json) -> Json {
  let usage = match jget(resp, "usage") {
    Some(Json::Object(u)) => u
    _ => Map([])
  }
  let inp = json_number_of_opt(usage.get("input_tokens"))
  let out = json_number_of_opt(usage.get("output_tokens"))
  obj([
    ("input_tokens", jnum(inp.to_double())),
    ("output_tokens", jnum(out.to_double())),
    ("total_tokens", jnum((inp + out).to_double())),
  ])
}

///|
fn status_of_err(err : Error) -> Int32 {
  match err {
    ModelError(status, _, _, _) => status
    HttpError(status, _, _) => status
    _ => 0
  }
}

///|
/// The extra of a frame for a call that gave up: the status it ended with, no tokens,
/// how many retries it used and why the retries stopped.
pub fn gave_up_extra(retries : Int32, status : Int32, reason : String) -> Json {
  obj([
    ("status", jnum(status.to_double())),
    ("usage", usage_of(jnullv())),
    ("retries", jnum(retries.to_double())),
    ("reason", jstrv(reason)),
  ])
}

fn add_latency(resp : Json, lat : Double) -> Json {
  match resp {
    Json::Object(fields) => {
      let m : Map[String, Json] = Map([])
      for k in fields.keys() {
        m[k] = fields[k]
      }
      m["_latency_s"] = jnum(lat)
      jobj(m)
    }
    _ => resp
  }
}

async fn send_once(self : Agent, token : String?, kind : String) -> Json raise Error {
  let t1 = now_seconds()
  self.req.val = -1
  self.summary.val = ""
  self.pending_summaries.val = []
  self.response_started.val = false
  self.last_transport.val = "http"
  let out = try prov_send(self, token, kind) catch {
    e => {
      let lat = round3(now_seconds() - t1)
      self.outcome(false, obj([
        ("latency_s", jnum(lat)),
        ("error_type", jstrv(error_kind_name(e))),
        ("status", match error_status(e) { Some(s) => jnum(s.to_double()); None => jnullv() }),
        ("code", match error_code_of(e) { Some(c) => jstrv(c); None => jnullv() }),
        ("error", jstrv(error_body_text(e))),
      ]))
      raise e
    }
  }
  let lat = now_seconds() - t1
  let out2 = add_latency(out, lat)
  let fields : Array[(String, Json)] = [
    ("latency_s", jnum(round3(lat))),
    ("status", json_option(jget(out2, "status"))),
    ("output", json_option(jget(out2, "output"))),
    ("usage", json_option(jget(out2, "usage"))),
  ]
  for key in ["incomplete_details", "refusal", "stop_reason"] {
    match jget(out2, key) {
      Some(v) => match v {
        Json::Null => ()
        _ => fields.push((key, v))
      }
      None => ()
    }
  }
  self.outcome(true, obj(fields))
  for summary in self.pending_summaries.val {
    self.journal("reasoning", obj([("text", jstrv(summary))]))
  }
  self.pending_summaries.val = []
  out2
}

fn round3(d : Double) -> Double {
  (d * 1000.0).round() / 1000.0
}

async fn send_request(self : Agent, token : String?, kind : String) -> Json raise Error {
  let limit = self.retry_limit("request_max_retries")
  let mut attempt = 0
  while attempt <= limit {
    self.check_cancel()
    let res = try Ok(send_once(self, token, kind)) catch { e => Err(e) }
    match res {
      Ok(out) => return out
      Err(e) => match e {
        HttpError(status, body, ra) => {
          let code = error_code(body)
          if status < 500 || is_non_retryable(code) || overflow(body, Some(status), code) || attempt == limit {
            if attempt == limit && status >= 500 && !is_non_retryable(code) && !overflow(body, Some(status), code) {
              raise self.gave_up(status, body, code)
            }
            raise ModelError(status, body, code, 0.0)
          }
          let wait = match ra {
            Some(w) => w
            None => retry_delay_fixed(attempt)
          }
          let ok = self.backoff(wait, "HTTP " + status.to_string(), attempt, Some(status), error_detail(body), "request", Some(limit))
          if !ok {
            raise self.gave_up(status, body, code)
          }
          attempt = attempt + 1
        }
        NetworkError(kind_n, msg, _ra) => {
          self.check_cancel()
          let cp = connection_problem_text(kind_n, msg)
          if kind_n == Tls {
            raise ModelError(0, cp, None, 0.0)
          }
          if self.response_started.val {
            raise StreamInterrupted(cp)
          }
          let local = kind_n == Refused && is_local_base(self.cfg.val)
          if local && attempt >= 2 {
            raise self.gave_up(0, gave_up_local_body(self.cfg.val), None)
          }
          if attempt == limit {
            raise StreamInterrupted(cp)
          }
          let wait = retry_delay_fixed(attempt)
          let maxr = if local { if limit < 2 { limit } else { 2 } } else { limit }
          let ok = self.backoff(wait, cp, attempt, None, msg, "request", Some(maxr))
          if !ok {
            raise self.gave_up(0, cp, None)
          }
          attempt = attempt + 1
        }
        JsonReadError(_) => raise e
        Cancelled => raise Cancelled
        else_e => raise else_e
      }
    }
  }
  raise StreamInterrupted("request retry loop exhausted")
}

///|
/// One model call with all of its retries.
pub async fn Agent::call_model(self : Agent) -> Json raise Error {
  let limit = self.retry_limit("stream_max_retries")
  self.retry_waited.val = 0.0
  let mut retries = 0
  let mut force_refresh = false
  let mut refreshed = false
  let mut unreadable = 0
  let mut connection_retries = 0
  let mut last_status = 0
  let mut last_body = "the model call kept failing"
  let mut last_code : String? = None
  while true {
    self.check_cancel()
    let mut retry_after : Double? = None
    let mut status : Int32? = None
    let mut detail = ""
    let mut reason = ""
    // credentials
    let cred_res = try Ok(self.credentials(force_refresh)) catch { e => Err(e) }
    let (token, kind) = match cred_res {
      Ok(v) => v
      Err(NeedLogin(msg)) => raise NeedLogin(msg)
      Err(AuthError(msg)) => {
        self.check_cancel()
        let ok = if retries >= limit { false } else {
          self.backoff(retry_delay(retries), "sign-in refresh: " + msg, retries, None, msg, "stream", Some(limit))
        }
        if !ok {
          raise self.gave_up(0, msg, None)
        }
        retries = retries + 1
        continue
      }
      Err(e) => raise e
    }
    force_refresh = false
    meta_set(self, "auth", jstrv(kind))
    let sent = try Ok(send_request(self, token, kind)) catch { e => Err(e) }
    match sent {
      Ok(out) => return out
      Err(e) => match e {
        Cancelled => raise Cancelled
        NeedLogin(msg) => raise NeedLogin(msg)
        AuthError(msg) => raise AuthError(msg)
        HttpError(st, body, ra) => {
          self.check_cancel()
          let code = error_code(body)
          let m = ModelError(st, body, code, 0.0)
          if st == 401 && (kind == "chatgpt" || kind == "google") && !refreshed {
            refreshed = true
            force_refresh = true
            continue
          }
          if is_non_retryable(code) {
            raise m
          }
          let rate_limit = is_rate_limit_code(code)
          let can_retry = st == 408 || st == 409 || (st == 429 && rate_limit) || ((st == 429 || st >= 500) && ra is Some(_))
          if !can_retry {
            raise self.gave_up(st, body, code)
          }
          retry_after = ra
          status = Some(st)
          reason = "HTTP " + st.to_string()
          detail = error_detail(body)
          last_status = st
          last_body = body
          last_code = code
        }
        StreamFailure(code, body, ra) => {
          self.check_cancel()
          let st = match code {
            Some(c) => if c == USAGE_LIMIT_CODE { 429 } else { 200 }
            None => 200
          }
          let m = ModelError(st, body, code, 0.0)
          if is_non_retryable(code) || image_input_error_ext(body) || overflow(body, Some(st), code) ||
            (self.edited_pending.val && rejects_transcript_edit(st, body, code)) {
            raise m
          }
          let fatal_capacity = match code {
            Some(c) => (c == "server_overloaded" || c == "policy_capacity_unavailable") && ra is None
            None => false
          }
          if fatal_capacity {
            raise m
          }
          retry_after = ra
          status = Some(st)
          reason = "the stream failed (" + str_of_opt(code) + ")"
          detail = error_detail(body)
          last_status = st
          last_body = body
          last_code = code
        }
        StreamInterrupted(msg) => {
          self.check_cancel()
          let cp = msg
          reason = cp
          detail = cp
          last_status = 0
          last_body = cp
          last_code = None
        }
        NetworkError(kind_n, msg, ra) => {
          self.check_cancel()
          let cp = connection_problem_text(kind_n, msg)
          if kind_n == Refused && is_local_base(self.cfg.val) {
            raise self.gave_up(0, gave_up_local_body(self.cfg.val), None)
          }
          let conn_fail = kind_n == Refused || kind_n == Dns || kind_n == ConnectionFailed
          let unbounded = match jget(self.cfg.val, "unbounded_connection_retries") {
            Some(Json::False) => false
            _ => true
          }
          last_status = 0
          last_body = cp
          last_code = None
          if conn_fail && unbounded {
            let cap = if connection_retries < 4 { connection_retries } else { 4 }
            let wait = 5.0 * pow2d(cap)
            let wait = if wait > 60.0 { 60.0 } else { wait }
            let ok = self.backoff(wait, cp, connection_retries, None, cp, "connection", None)
            if !ok {
              break
            }
            connection_retries = connection_retries + 1
            continue
          }
          status = None
          reason = cp
          detail = msg
          retry_after = ra
        }
        JsonReadError(msg) => {
          self.check_cancel()
          unreadable = unreadable + 1
          let body = "the API returned a response that could not be parsed (" + msg + ")"
          last_status = 200
          last_body = body
          last_code = None
          if unreadable > 1 {
            raise ModelError(200, body, None, self.retry_waited.val)
          }
          reason = "the response could not be read"
          status = Some(200)
          detail = msg
        }
        ModelError(st, body, code, retried) => raise ModelError(st, body, code, retried)
        else_e => {
          self.check_cancel()
          raise else_e
        }
      }
    }
    self.check_cancel()
    if retries >= limit {
      break
    }
    let wait = match retry_after {
      Some(w) => w
      None => retry_delay(retries)
    }
    let ok = self.backoff(wait, reason, retries, status, detail, "stream", Some(limit))
    if !ok {
      break
    }
    retries = retries + 1
  }
  raise ModelError(last_status, last_body, last_code, self.retry_waited.val)
}

fn str_of_opt(code : String?) -> String {
  match code {
    Some(s) => s
    None => "error"
  }
}

///|
/// An API error the turn loop can recover from, or a status/reason to finish with.
pub async fn classify_turn_error(self : Agent, status : Int32, body : String, code : String?) -> Recovery {
  if status == 400 && ci_any(body, ["effort", "reasoning_effort"]) {
    return GiveUpValue("error", self.failure_text(status, error_detail(body), code))
  }
  if code == Some(USAGE_LIMIT_CODE) {
    return GiveUpValue("stopped_usage_limit", "Usage limit reached on your ChatGPT plan (or on Freehand's share of it). Manage usage: https://chatgpt.com/settings/usage")
  }
  if overflow(body, Some(status), code) || code == Some("context_length_exceeded") {
    return GiveUpValue("context_full", "context_full")
  }
  if self.edited_pending.val && rejects_transcript_edit(status, body, code) && exists(self.state_dir + "/transcript.last_good.json") {
    return ContinueValue
  }
  if status == 400 && unpaired_error(error_detail(body)) && self.repair_tool_pairs() > 0 {
    return ContinueValue
  }
  GiveUpValue("error", self.failure_text(status, error_detail(body), code))
}
