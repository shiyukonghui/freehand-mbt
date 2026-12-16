///|
/// Model providers: how the transcript is sent to an API and how the reply is added back to it.
/// Python original: src/freehand/runtime/providers.py (WebSocket mode is not ported: headless runs use
/// HTTP SSE, which is the transport the Python code falls back to).
pub const RESPONSES : String = "openai-responses"

///|
pub const ANTHROPIC : String = "anthropic"

///|
pub const CHAT : String = "openai-chat"

///|
pub const IMAGE_REMOVED : String = "[harness] an attached image was removed because the API rejected it as invalid image data]"

///|
pub const OTHER_URL_IMAGE : String = "[harness] image not sent: only data: URLs can be viewed; this URL cannot be fetched by the model]"

///|
suberror HttpError { HttpError(Int32, String, Double?) }

///|
suberror StreamFailure { StreamFailure(String?, String, Double?) }

///|
suberror StreamInterrupted { StreamInterrupted(String) }

///|
#derive(Eq)
pub enum NetworkKind {
  Timeout
  Stalled
  Refused
  Dns
  Tls
  ConnectionFailed
  Other
}

///|
suberror NetworkError { NetworkError(NetworkKind, String, Double?) }

///|
suberror JsonReadError { JsonReadError(String) }

///|
pub fn network_kind_name(k : NetworkKind) -> String {
  match k {
    Timeout => "timeout"
    Stalled => "stalled"
    Refused => "refused"
    Dns => "dns"
    Tls => "tls"
    ConnectionFailed => "connection"
    Other => "other"
  }
}

///|
/// (event, data) pairs from a server-sent-events line stream.
pub fn iter_sse(lines : Array[String]) -> Array[(String?, String)] {
  let out : Array[(String?, String)] = []
  let mut event : String? = None
  let mut data : Array[String] = []
  // A closure that rebinds data would not be seen by the caller, so the
  // flush is written out at both places a frame can end.
  for raw in lines {
    let line = trim_right(trim_right(raw, "\r"), "\n")
    if line.length() == 0 {
      if data.length() > 0 {
        out.push((event, join_lines(data)))
        event = None
        data = []
      }
      continue
    }
    if line.unsafe_substring(start=0, end=1) == ":" {
      continue
    }
    let (field, rest) = split_once(line, ":")
    let value = if rest.starts_with(" ") { rest.unsafe_substring(start=1, end=rest.length()) } else { rest }
    match field {
      "event" => event = Some(value)
      "data" => data.push(value)
      _ => ()
    }
  }
  if data.length() > 0 {
    out.push((event, join_lines(data)))
  }
  out
}
fn join_lines(items : Array[String]) -> String {
  let mut out = ""
  let mut first = true
  for item in items {
    if !first {
      out = out + "\n"
    }
    out  = out + item
    first = false
  }
  out
}

///|
/// Assemble a streamed Responses API call into the response object a non-streamed call returns.
pub async fn read_stream(lines : Array[String], agent : Agent) -> Json raise Error {
  let items : Array[(Int32, Json)] = []
  let mut final_resp = jnullv()
  for (event, data) in iter_sse(lines) {
    if data.trim() == "[DONE]" {
      break
    }
    let d = match parse(data.to_string_view()) {
      Some(v) => v
      None => continue
    }
    let kind = match d {
      Json::Object(fields) => match fields.get("type") {
        Some(Json::String(t)) => t
        _ => match event {
          Some(e) => e
          None => ""
        }
      }
      _ => match event {
        Some(e) => e
        None => ""
      }
    }
    Agent::on_stream(agent, kind, d)
    match d {
      Json::Object(fields) => match fields.get("type") {
        Some(Json::String("response.output_item.done")) => match fields.get("item") {
          Some(item) => match item {
            Json::Object(_) => {
              let idx = match fields.get("output_index") {
                Some(Json::Number(n, ..)) => n.to_int()
                _ => items.length()
              }
              items.push((idx, item))
            }
            _ => ()
          }
          _ => ()
        }
        Some(Json::String("response.completed")) => final_resp = json_option(fields.get("response"))
        Some(Json::String("response.incomplete")) => final_resp = json_option(fields.get("response"))
        Some(Json::String("response.failed")) => {
          let err = match json_option(fields.get("response")) {
            Json::Object(rf) => json_option(rf.get("error"))
            _ => jnullv()
          }
          let code = match jget(err, "code") {
            Some(Json::String(s)) => Some(s)
            _ => match jget(err, "type") { Some(Json::String(s)) => Some(s); _ => None }
          }
          raise StreamFailure(code, obj([("error", err)]).stringify(), None)
        }
        Some(Json::String("error")) => {
          let code = match fields.get("code") {
            Some(Json::String(s)) => Some(s)
            _ => match fields.get("error") {
              Some(Json::Object(ef)) => match ef.get("code") { Some(Json::String(s)) => Some(s); _ => None }
              _ => None
            }
          }
          raise StreamFailure(code, data, None)
        }
        _ => ()
      }
      _ => ()
    }
  }
  match final_resp {
    Json::Object(fields) => {
      let sorted : Array[(Int32, Json)] = []
      for (idx, item) in items {
        sorted.push((idx, item))
      }
      // insertion sort by index (the streams are nearly sorted)
      let mut i = 1
      while i < sorted.length() {
        let key = sorted[i]
        let mut j = i - 1
        while j >= 0 && sorted[j].0 > key.0 {
          sorted[j + 1] = sorted[j]
          j = j - 1
        }
        sorted[j + 1]  = key
        i = i + 1
      }
      let output : Array[Json] = []
      for (_, item) in sorted {
        output.push(item)
      }
      let fields2 : Map[String, Json] = Map([])
      for k in fields.keys() {
        fields2[k] = fields[k]
      }
      if output.length() > 0 || fields2.get("output") is None {
        fields2["output"] = jarr(output)
      }
      jobj(fields2)
    }
    _ => raise StreamInterrupted("the stream ended before its final event")
  }
}

///|
/// A non-streamed reply that came with HTTP 200 must be a finished response object.
pub fn check_json_reply(data : Json, complete : (Json) -> Bool) -> Json raise Error {
  match data {
    Json::Object(fields) => match fields.get("error") {
      Some(Json::Null) => ()
      Some(err) => {
        let (code, message) = error_of(err)
        raise StreamFailure(code, obj([("error", err)]).stringify(), None)
      }
      None => ()
    }
    _ => raise StreamInterrupted("the API returned a non-object instead of a response object")
  }
  if !complete(data) {
    raise StreamInterrupted("the API returned an unfinished response: " + cut(data.stringify(), 500))
  }
  data
}
fn json_option(j : Json?) -> Json {
  match j {
    Some(v) => v
    None => jnullv()
  }
}
fn error_of(err : Json) -> (String?, String) {
  match err {
    Json::Object(fields) => match fields.get("code") {
      Some(Json::String(c)) => (Some(c), "")
      _ => match fields.get("type") {
        Some(Json::String(t)) => (Some(t), "")
        _ => (None, "")
      }
    }
    Json::String(s)  => (None, s)
    _ => (None, "")
  }
}

///|
/// Seconds from a Retry-After header (numeric only; HTTP dates are not ported).
pub fn retry_after(headers : Json?) -> Double? {
  match headers {
    Some(Json::Object(fields)) => {
      let raw = match fields.get("Retry-After") {
        Some(Json::String(s)) => s
        _ => match fields.get("retry-after") {
          Some(Json::String(s)) => s
          _ => ""
        }
      }
      if raw.length() == 0 {
        return None
      }
      match parse(raw.to_string_view()) {
        Some(Json::Number(d, ..)) => {
          if d >= 0.0 {
            Some(d)
          } else {
            None
          }
        }
        _ => None
      }
    }
    _ => None
  }
}

///|
pub fn response_timeout_default(cfg : Json) -> Double {
  match jget(cfg, "stream_idle_timeout_ms") {
    Some(Json::Number(d, ..)) => if d > 0.0 { d / 1000.0 } else { 0.001 }
    _ => 300.0
  }
}

///|
/// POST a JSON body and normalize the reply for the selected provider.
/// The transport decides stream vs JSON by the response Content-Type; each provider parses its own format.
pub async fn post(agent : Agent, url : String, headers : Json, body : Json, kind : String) -> Json raise Error {
  let cfg = agent.cfg_of()
  let timeout_ms = (response_timeout_default(cfg) * 1000.0).to_int()
  let timeout_ms = if timeout_ms < 1 { 1 } else { timeout_ms }
  let stall_ms = if timeout_ms > 2000000000 / 4 { 2000000000 } else { timeout_ms * 4 }
  let res = http_post_ex(url, headers.stringify(), body.stringify(), timeout_ms, stall_ms)
  let status = match jget(res, "status") {
    Some(Json::Number(d, ..)) => d.to_int()
    _ => 0
  }
  let resp_headers = jgetv(res, "headers")
  if status >= 400 {
    let resp_body = match jget(res, "body") {
      Some(Json::String(s)) => s
      _ => ""
    }
    raise HttpError(status, resp_body, retry_after(Some(resp_headers)))
  }
  let sse = match jget(res, "sse") {
    Some(Json::True) => true
    _ => false
  }
  if sse {
    let lines : Array[String] = []
    match jget(res, "lines") {
      Some(Json::Array(items)) => {
        for it in items {
          match it {
            Json::String(s) => lines.push(s)
            _ => ()
          }
        }
      }
      _ => ()
    }
    match kind {
      RESPONSES => read_stream(lines, agent)
      CHAT => chat_read_stream(lines, agent)
      ANTHROPIC => anthropic_read_stream(lines, agent)
      _ => read_stream(lines, agent)
    }
  } else {
    let text = match jget(res, "body") {
      Some(Json::String(s)) => s
      _ => ""
    }
    let data = match parse(text.to_string_view()) {
      Some(j) => j
      None => raise JsonReadError("the API returned a response that could not be parsed")
    }
    match kind {
      RESPONSES => check_json_reply(data, is_completed_response)
      CHAT => {
        let checked = check_json_reply(data, is_chat_complete)
        chat_from_json(checked)
      }
      ANTHROPIC => {
        let checked = check_json_reply(data, anthropic_complete)
        anthropic_from_json(checked)
      }
      _ => data
    }
  }
}



///|
/// png/jpeg/gif/webp from a file header.
pub fn image_mime(data : String) -> String? {
  if data.length() >= 8 && data.unsafe_substring(start=0, end=8) == "\u{89}PNG\r\n\u{1a}\n" {
    Some("image/png")
  } else if data.length() >= 3 && data.unsafe_substring(start=0, end=3) == "\u{ff}\u{d8}\u{ff}" {
    Some("image/jpeg")
  } else if data.length() >= 6 && (data.unsafe_substring(start=0, end=6) == "GIF87a" || data.unsafe_substring(start=0, end=6) == "GIF89a") {
    Some("image/gif")
  } else if data.length() >= 12 && data.unsafe_substring(start=0, end=4) == "RIFF" && data.unsafe_substring(start=8, end=12) == "WEBP" {
    Some("image/webp")
  } else {
    None
  }
}

///|
/// (media type, base64 data) of a data: URL.
pub fn data_url(url : String) -> (String?, String?) {
  if !str_starts_with(url, "data:") {
    return (None, None)
  }
  let (meta, b64) = split_once(url.unsafe_substring(start=5, end=url.length()), ",")
  (Some(meta), Some(b64))
}

///|
/// The text of a message content.
pub fn text_of_parts(parts : Json?) -> String {
  text_of(parts)
}

///|
/// The Claude model name inside a gateway's.
pub fn claude_name(model : String) -> String {
  let i = str_find(model, "claude-")
  if i >= 0 {
    model.unsafe_substring(start=i, end=model.length())
  } else {
    model
  }
}
fn str_find(text : String, needle : String) -> Int32 {
  // The first hit: callers cut a host or a model name at the earliest separator.
  let mut i = 0
  while i + needle.length() <= text.length() {
    if text.unsafe_substring(start=i, end=i + needle.length()) == needle {
      return i
    }
    i = i + 1
  }
  -1
}

///|
/// The name a request carries for *model* (LiteLLM deployment names via config "accounts").
pub fn deployment(model : String, accounts : Json?) -> String {
  match accounts {
    Some(Json::Object(fields)) => {
      let keys : Array[String] = []
      for key in fields.keys() {
        keys.push(key)
      }
      let mut i = 0
      while i < keys.length() {
        let prefix = keys[i]
        match fields.get(prefix) {
          Some(Json::String(account)) => {
            if prefix.length() > 0 && account.length() > 0 && str_starts_with(model, prefix) && model.length() > prefix.length() {
              let stripped = trim_right(prefix, "-")
              return stripped + "/" + model.unsafe_substring(start=prefix.length(), end=model.length()) + "@" + account
            }
          }
          _ => ()
        }
        i = i + 1
      }
      model
    }
    _ => model
  }
}
fn trim_right(s : String, cut : String) -> String {
  let mut end = s.length()
  while end > 0 && s.unsafe_substring(start=end - cut.length(), end=end) == cut {
    end = end - cut.length()
  }
  s.unsafe_substring(start=0, end=end)
}
fn str_starts_with(text : String, prefix : String) -> Bool {
  if prefix.length() > text.length() {
    return false
  }
  text.unsafe_substring(start=0, end=prefix.length()) == prefix
}

///|
/// Models that take mid-conversation system messages.
pub fn takes_system(model : String) -> Bool {
  let name = claude_name(model).to_lower()
  let families : Array[String] = [
    "claude-opus-5-5", "claude-opus-5", "claude-opus-4-8", "claude-sonnet-5-5", "claude-haiku-5-5",
    "claude-fable-5-2", "claude-fable-5-1", "claude-fable-5", "claude-mythos",
  ]
  for fam in families {
    if name.starts_with(fam) {
      return true
    }
  }
  false
}
