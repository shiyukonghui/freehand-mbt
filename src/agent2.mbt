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
async fn classify_http(
  agent : Agent,
  status : Int32,
  body : String,
  ra : Double?,
  kind : String,
  refreshed : Bool
) -> Decision {
  let code = error_code(body)
  if status == 401 && (kind == "chatgpt" || kind == "google") && !refreshed {
    return RetryValue(0.0, "sign-in refresh")
  }
  match code {
    Some(c) => {
      for bad in non_retryable_codes {
        if bad == c {
          return GiveUpValue(ModelError(status, body, Some(c), agent.retry_waited.val))
        }
      }
    }
    _ => ()
  }
  let rate_limit = match code {
    Some(c) => c == "rate_limit_exceeded" || c == "rate_limit_error"
    _ => false
  }
  if status == 408 || status == 409 || (status == 429 && rate_limit) || ((status == 429 || status >= 500) && ra is Some(_)) {
    let wait = match ra {
      Some(w) => w
      _ => retry_delay(0)
    }
    return RetryValue(wait, "HTTP " + status.to_string())
  }
  GiveUpValue(agent.gave_up(status, body, code))
}
fn retry_delay(attempt : Int32) -> Double {
  let capped = if attempt > 32 { 32 } else { attempt }
  0.2 * (2 ^ capped).to_double()
}

///|
pub async fn Agent::gave_up(self : Agent, status : Int32, body : String, code : String?) -> Error {
  let err = ModelError(status, body, code, self.retry_waited.val)
  self.log("model call failed after retrying for " + self.retry_waited.val.to_string() + "s: " + cut(body, 200))
  err
}

///|
/// A failed model call in words the person can act on.
pub fn Agent::failure_text(self : Agent, status : Int32, detail : String) -> String {
  let base = match jget(self.cfg.val, "api_base") {
    Some(Json::String(s)) => host_of(s)
    _ => ""
  }
  let host = if base.length() > 0 { base } else { "the service" }
  let detail2 = if detail.length() == 0 { "no details" } else { detail }
  let with_stop = if detail2.ends_with(".") || detail2.ends_with("!") || detail2.ends_with("?") { detail2 } else { detail2 + "." }
  let chatgpt = match self.meta.val {
    Json::Object(fields) => match fields.get("auth") {
      Some(Json::String("chatgpt")) => true
      _ => false
    }
    _ => false
  }
  let retried = if self.retry_waited.val > 0.0 { ", still after retrying for " + self.retry_waited.val.to_string() + "s" } else { "" }
  match status {
    0 => "No answer from " + host + retried + ": " + with_stop
    401 => {
      let env = match key_env(self.cfg.val, self.provider.val) {
        Some(e) => Some(e)
        _ => None
      }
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
    _ => host + " answered HTTP " + status.to_string() + ": " + with_stop
  }
}
fn host_of(base : String) -> String {
  let s = match split_once(base, "://") {
    (_, rest) => rest
    _ => base
  }
  let idx = str_find(s, "/")
  if idx < 0 {
    s
  } else {
    s.unsafe_substring(start=0, end=idx)
  }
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
/// The HTTP status an error carries, or 0 when it is not an HTTP failure.
fn status_of(err : Error) -> Int32 {
  match err {
    ModelError(status, _, _, _) => status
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

///|
/// One model call with all of its retries.
pub async fn Agent::call_model(self : Agent) -> Json raise Error {
  let limit = self.retry_limit("stream_max_retries")
  self.retry_waited.val  = 0.0
  let mut retries = 0
  let mut force_refresh = false
  let mut refreshed = false
  while true {
    self.check_cancel()
    let creds = self.credentials(force_refresh)
    let token = creds.0
    let kind = creds.1
    force_refresh = false
    meta_set(self, "auth", jstrv(kind))
    let step = try OkValue(prov_send(self, token, kind)) catch {
      HttpError(status, body, ra) => classify_http(self, status, body, ra, kind, refreshed)
      StreamFailure(code, body, ra) => {
        let is_usage = match code {
        Some(c) => c == USAGE_LIMIT_CODE
        None => false
      }
      let status = if is_usage { 429 } else { 200 }
        if code is Some(c) {
          for bad in non_retryable_codes {
            if bad == c {
              raise ModelError(status, body, Some(c), self.retry_waited.val)
            }
          }
        }
        if image_input_error(body) || overflow(body, Some(status), code) {
          raise ModelError(status, body, code, self.retry_waited.val)
        }
        if self.edited_pending.val && unpaired_error(body) {
          raise ModelError(status, body, code, self.retry_waited.val)
        }
        let wait = match ra {
          Some(w) => w
          _ => retry_delay(retries)
        }
        if !self.backoff(wait, "the stream failed (" + str_of_opt(code) + ")", retries, Some(status), "stream") {
          GiveUpValue(self.gave_up(status, body, code))
        } else {
          RetryValue(wait, "the stream failed")
        }
      }
      StreamInterrupted(msg) => {
        if !self.backoff(retry_delay(retries), msg, retries, None, "connection") {
          GiveUpValue(self.gave_up(0, msg, None))
        } else {
          RetryValue(retry_delay(retries), msg)
        }
      }
      // An error the recovery rules do not cover still has to leave its reason behind, else the turn ends
      // with no trace frame and no log line saying what went wrong.
      e => {
        let reason = describe_error(e)
        self.log("model call failed (" + reason + ")")
        self.outcome(false, gave_up_extra(retries, status_of(e), reason))
        raise e
      }
    }
    match step {
      OkValue(out) => {
        self.account(out)
        // The reply is in: record what came back before the turn loop moves on.
        // A 200 can still carry an empty reply; the truncated body makes that visible in the trace.
        self.outcome(
          true,
          obj([("status", jnum(200.0)), ("usage", usage_of(out)), ("body", jstrv(cut(out.stringify(), 400)))]),
        )
        self.edited_pending.val  = false
        return out
      }
      RetryValue(wait, reason) => {
        if !self.backoff(wait, reason, retries, None, "stream") {
          let e = self.gave_up(0, "the model call kept failing", None)
          self.outcome(false, gave_up_extra(retries, status_of(e), "backoff_budget"))
          raise e
        }
        retries  = retries + 1
        if retries > limit {
          let e = self.gave_up(0, "the model call kept failing", None)
          self.outcome(false, gave_up_extra(retries, status_of(e), "retries_exhausted"))
          raise e
        }
        if reason == "sign-in refresh" {
          refreshed = true
        }
      }
      GiveUpValue(e) => {
        // Giving up is an answer too: leave the status, no tokens and the reason behind.
        self.outcome(false, gave_up_extra(retries, status_of(e), "gave_up"))
        raise e
      }
    }
  }
  let e = self.gave_up(0, "the model call kept failing", None)
  self.outcome(false, gave_up_extra(retries, status_of(e), "loop_exit"))
  raise e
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
    return GiveUpValue("error", self.failure_text(status, error_detail(body)))
  }
  if code == Some(USAGE_LIMIT_CODE) {
    return GiveUpValue("stopped_usage_limit", "Usage limit reached on your ChatGPT plan (or on Freehand's share of it). Manage usage: https://chatgpt.com/settings/usage")
  }
  if overflow(body, Some(status), code) {
    return GiveUpValue("context_full", "the context no longer fits the model's window tokens (last request before this turn)")
  }
  if code == Some("context_length_exceeded") {
    return GiveUpValue("context_full", "the context no longer fits the model's window tokens (last request before this turn)")
  }
  if self.edited_pending.val && rejects_transcript_edit(status, body) && exists(self.state_dir + "/transcript.last_good.json") {
    return ContinueValue
  }
  if status == 400 && unpaired_error(body) && self.repair_tool_pairs() > 0 {
    return ContinueValue
  }
  GiveUpValue("error", self.failure_text(status, error_detail(body)))
}
fn rejects_transcript_edit(status : Int32, body : String) -> Bool {
  if status == 400 {
    return true
  }
  false
}
