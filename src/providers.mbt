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
pub fn read_stream(lines : Array[String], agent : Agent) -> Json raise Error {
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
      fields2["output"] = jarr(output)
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
    raise StreamInterrupted("the API returned an unfinished response: " + data.stringify().unsafe_substring(start=0, end=500))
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
/// POST a JSON body; read a stream when one was asked for, else JSON.
pub fn post(agent : Agent, url : String, headers : Json, body : Json, kind : String) -> Json raise Error {
  let stream = want_stream(body, kind, agent)
  let res = http_post(url, headers.stringify(), body.stringify(), stream)
  match jget(res, "error") {
    Some(Json::String(e)) => raise StreamInterrupted("could not reach the service: " + e)
    _ => ()
  }
  let status = match jget(res, "status") {
    Some(Json::Number(d, ..)) => d.to_int()
    _ => 0
  }
  if status >= 400 {
    let resp_body = match jget(res, "body") {
      Some(Json::String(s)) => s
      _ => ""
    }
    raise HttpError(status, resp_body, retry_after(jget(res, "headers")))
  }
  match stream {
    true => match jget(res, "events") {
      Some(Json::Array(events)) => {
        let lines : Array[String] = []
        for ev in events {
          match ev {
            Json::Array(parts) => match parts[0] {
              Json::String(_)  => ()
              _ => ()
            }
            _ => ()
          }
        }
        // events carry (event, data); rebuild the raw SSE text read_stream expects
        let raw : Array[String] = []
        for ev in events {
          match ev {
            Json::Array(parts) => {
              let name = match parts[0] {
                Json::String(s)  => s
                _ => ""
              }
              let data = match parts[1] {
                Json::String(s)  => s
                _ => ""
              }
              if name.length() > 0 {
                raw.push("event: " + name)
              }
              raw.push("data: " + data)
              raw.push("")
            }
            _ => ()
          }
        }
        let (anth_items, _anth_calls, anth_text) = anthropic_digest(body, false)
        match kind {
          ANTHROPIC => obj([("output", jarr(anth_items)), ("text", jstrv(anth_text))])
          _ => read_stream(raw, agent)
        }
      }
      _ => raise StreamInterrupted("the service sent no events")
    }
    false => match jget(res, "body") {
      Some(Json::String(s)) => match parse(s.to_string_view()) {
        Some(j) => j
        None => raise StreamInterrupted("the API returned a response that could not be parsed")
      }
      _ => raise StreamInterrupted("the service sent no body")
    }
  }
}
fn want_stream(body : Json, kind : String, agent : Agent) -> Bool {
  match kind {
    ANTHROPIC => true
    _ => match jget(body, "stream") {
      Some(Json::True) => true
      _ => agent_is_chatgpt(agent)
    }
  }
}
fn agent_is_chatgpt(agent : Agent) -> Bool {
  match jget(agent.cfg_of(), "auth") {
    Some(Json::String("chatgpt")) => true
    _ => false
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
