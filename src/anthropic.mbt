///|
/// Claude through the Messages API over plain HTTP (Python original: providers.Anthropic).
/// The transcript-conversion helpers are out of this port (switch_api is not ported);
/// convert() is identity-only here.
pub const MAX_TOKENS : Int32 = 128000

///|
pub const CACHE_BREAKPOINTS : Int32 = 4

///|
let system_messages : Array[String] = [
  "claude-opus-5-5", "claude-opus-5", "claude-opus-4-8", "claude-sonnet-5-5", "claude-haiku-5-5",
  "claude-fable-5-2", "claude-fable-5-1", "claude-fable-5", "claude-mythos",
]

///|
let no_adaptive_thinking : Array[String] = [
  "claude-haiku-4-5", "claude-sonnet-4-5", "claude-opus-4-5", "claude-opus-4-1", "claude-opus-4-0",
  "claude-sonnet-4-0", "claude-3",
]


///|
/// The fields of a Json object (an empty map for anything else).
fn as_map(j : Json) -> Map[String, Json] {
  match j {
    Json::Object(fields) => fields
    _ => Map([])
  }
}

///|
fn opt_str(s : String?) -> String {
  match s {
    Some(v) => v
    None => ""
  }
}

///|
pub fn anthropic_user(parts : Array[Json]) -> Json {
  let content : Array[Json] = []
  for p in parts {
    match p {
      Json::Object(fields) => {
        let t = match mget(fields, "type") {
          Some(Json::String(s)) => s
          _ => ""
        }
        if t == "input_image" {
          let url = match mget(fields, "image_url") {
            Some(Json::String(s)) => s
            _ => ""
          }
          let (media, data) = data_url(url)
          match media {
            Some(m) => content.push(obj([
              ("type", jstrv("image")),
              ("source", obj([
                ("type", jstrv("base64")),
                ("media_type", jstrv(m)),
                ("data", jstrv(opt_str(data))),
              ])),
            ]))
            None => content.push(obj([("type", jstrv("text")), ("text", jstrv(str_of_json(mgetv(fields, "text"))))]))
          }
        } else {
          content.push(obj([("type", jstrv("text")), ("text", jstrv(str_of_json(mgetv(fields, "text"))))]))
        }
      }
      _ => ()
    }
  }
  obj([("role", jstrv("user")), ("content", jarr(content))])
}

///|
pub fn anthropic_note(text : String) -> Json {
  obj([("role", jstrv("user")), ("content", jarr([obj([("type", jstrv("text")), ("text", jstrv(text))])]))])
}

///|
pub fn anthropic_add_note(agent : Agent, text : String) -> Unit {
  let items = agent.items.val
  let system = takes_system(str_of_json(jgetv(agent.cfg_of(), "model")))
  let last = if items.length() > 0 { items[items.length() - 1] } else { jnullv() }
  match last {
    Json::Object(fields) => match fields.get("role") {
      Some(Json::String("system")) => match fields.get("content") {
        Some(Json::String(s)) => {
          if system {
            items[items.length() - 1] = set_obj_key(last, "content", jstrv(s + "\n" + text))
          } else {
            items.push(anthropic_note(text))
          }
        }
        _ => items.push(anthropic_note(text))
      }
      Some(Json::String("user")) => {
        if system {
          items.push(obj([("role", jstrv("system")), ("content", jstrv(text))]))
        } else {
          items.push(anthropic_note(text))
        }
      }
      _ => items.push(anthropic_note(text))
    }
    _ => items.push(anthropic_note(text))
  }
}

///|
pub fn anthropic_pair_calls(items : Array[Json], text : String) -> (Array[Json], Int32) {
  let missing = anthropic_open_calls(items)
  let out : Array[Json] = []
  let mut added = 0
  let mut i = 0
  while i < items.length() {
    let item = items[i]
    let blocks : Array[Json] = []
    match item {
      Json::Object(fields) => match fields.get("content") {
        Some(Json::Array(content)) => {
          for b in content {
            match b {
              Json::Object(fields) => match fields.get("type") {
                Some(Json::String("tool_use")) => match fields.get("id") {
                  Some(Json::String(id)) => {
                    if contains_str(missing, id) {
                      blocks.push(obj([
                        ("type", jstrv("tool_result")),
                        ("tool_use_id", Json::Json(id)),
                        ("content", jstrv(text)),
                        ("is_error", jboolv(true)),
                      ]))
                    }
                  }
                  _ => ()
                }
                _ => ()
              }
              _ => ()
            }
          }
        }
        _ => ()
      }
      _ => ()
    }
    if blocks.length() > 0 {
      added = added + blocks.length()
      out.push(item)
      out.push(obj([("role", jstrv("user")), ("content", jarr(blocks))]))
      i = i + 2
      continue
    }
    out.push(item)
    i = i + 1
  }
  (out, added)
}

///|
pub fn anthropic_open_calls(items : Array[Json]) -> Array[String] {
  let answered : Array[String] = []
  for i in items {
    match i {
      Json::Object(fields) => match fields.get("role") {
        Some(Json::String("user")) => match fields.get("content") {
          Some(Json::Array(content)) => {
            for b in content {
              match b {
                Json::Object(fields) => match fields.get("type") {
                  Some(Json::String("tool_result")) => match fields.get("tool_use_id") {
                    Some(Json::String(s)) => push_str(answered, s)
                    _ => ()
                  }
                  _ => ()
                }
                _ => ()
              }
            }
          }
          _ => ()
        }
        _ => ()
      }
      _ => ()
    }
  }
  let out : Array[String] = []
  for i in items {
    match i {
      Json::Object(fields) => match fields.get("role") {
        Some(Json::String("assistant")) => match fields.get("content") {
          Some(Json::Array(content)) => {
            for b in content {
              match b {
                Json::Object(fields) => match fields.get("type") {
                  Some(Json::String("tool_use")) => match fields.get("id") {
                    Some(Json::String(id)) => {
                      if !contains_str(answered, id) {
                        out.push(id)
                      }
                    }
                    _ => ()
                  }
                  _ => ()
                }
                _ => ()
              }
            }
          }
          _ => ()
        }
        _ => ()
      }
      _ => ()
    }
  }
  out
}

///|
pub fn clean_block(block : Json) -> Json {
  match block {
    Json::Object(fields) => {
      let pairs : Array[(String, Json)] = []
      for k in fields.keys() {
        match fields[k] {
          Json::Null => ()
          v => pairs.push((k, v))
        }
      }
      obj(pairs)
    }
    _ => block
  }
}

///|
pub fn anthropic_digest(resp : Json, keep_reasoning : Bool) -> (Array[Json], Array[Json], String) {
  let output = match resp {
    Json::Object(fields) => match fields.get("output") {
      Some(Json::Array(items)) => items
      _ => []
    }
    _ => []
  }
  let blocks : Array[Json] = []
  for b in output {
    match b {
      Json::Object(fields) => {
        let t = match fields.get("type") {
          Some(Json::String(s)) => s
          _ => ""
        }
        if !keep_reasoning && (t == "thinking" || t == "redacted_thinking") {
          continue
        }
        blocks.push(clean_block(b))
      }
      _ => ()
    }
  }
  let mut text = ""
  for b in blocks {
    match b {
      Json::Object(fields) => match fields.get("type") {
        Some(Json::String("text")) => match fields.get("text") {
          Some(Json::String(s)) => text = text + s
          _ => ()
        }
        _ => ()
      }
      _ => ()
    }
  }
  let stop_reason = match resp {
    Json::Object(fields) => match fields.get("stop_reason") {
      Some(Json::String(s)) => s
      _ => ""
    }
    _ => ""
  }
  let cut = stop_reason == "max_tokens" || stop_reason == "refusal"
  let calls : Array[Json] = []
  for b in blocks {
    match b {
      Json::Object(fields) => match fields.get("type") {
        Some(Json::String("tool_use")) => {
          let input = match fields.get("input") {
            Some(Json::Object(o)) => jobj(o)
            _ => jobj(Map([]))
          }
          calls.push(obj([
            ("call_id", mgetv(fields, "id")),
            ("name", mgetv(fields, "name")),
            ("arguments", jstrv(input.stringify())),
            // The call was cut off mid-stream, so the model is told it was never run.
            ("invalid", if cut {
              jstrv("the response was cut off before this call was complete; it was not run")
            } else {
              jnullv()
            }),
          ]))
        }
        _ => ()
      }
      _ => ()
    }
  }
  if blocks.length() == 0 {
    ([], calls, text)
  } else {
    ([obj([("role", jstrv("assistant")), ("content", jarr(blocks))])], calls, text)
  }
}

///|
pub fn anthropic_strip_images(items : Array[Json]) -> Int32 {
  let removed : Ref[Int32] = { val: 0 }
  for idx = 0; idx < items.length(); idx = idx + 1 {
    match items[idx] {
      Json::Object(fields) => match fields.get("content") {
        Some(Json::Array(content)) => {
          items[idx] = set_obj_key(items[idx], "content", jarr(clean_content(content, removed)))
        }
        _ => ()
      }
      _ => ()
    }
  }
  removed.val
}

fn clean_content(content : Array[Json], removed : Ref[Int32]) -> Array[Json] {
  let out : Array[Json] = []
  for b in content {
    match b {
      Json::Object(fields) => match fields.get("type") {
        Some(Json::String("image")) => {
          removed.val = removed.val + 1
          out.push(obj([("type", jstrv("text")), ("text", jstrv(IMAGE_REMOVED))]))
        }
        Some(Json::String("tool_result")) => match fields.get("content") {
          Some(Json::Array(sub)) => out.push(set_obj_key(b, "content", jarr(clean_content(sub, removed))))
          _ => out.push(b)
        }
        _ => out.push(b)
      }
      _ => out.push(b)
    }
  }
  out
}

///|
pub fn anthropic_strip_reasoning(items : Array[Json]) -> (Array[Json], Int32) {
  let mut removed = 0
  let out : Array[Json] = []
  for idx = 0; idx < items.length(); idx = idx + 1 {
    let item = items[idx]
    match item {
      Json::Object(fields) => match fields.get("role") {
        Some(Json::String("assistant")) => match fields.get("content") {
          Some(Json::Array(content)) => {
            let kept : Array[Json] = []
            for b in content {
              match b {
                Json::Object(fields) => match fields.get("type") {
                  Some(Json::String("thinking")) => ()
                  Some(Json::String("redacted_thinking")) => ()
                  _ => kept.push(b)
                }
                _ => kept.push(b)
              }
            }
            removed = removed + (content.length() - kept.length())
            out.push(set_obj_key(item, "content", jarr(kept)))
          }
          _ => out.push(item)
        }
        _ => out.push(item)
      }
      _ => out.push(item)
    }
  }
  (out, removed)
}

///|
pub fn anthropic_sendable(items : Array[Json]) -> Array[Json] {
  let out : Array[Json] = []
  for m in items {
    match m {
      Json::Object(fields) => match fields.get("content") {
        Some(Json::Array(c)) => {
          let kept : Array[Json] = []
          for b in c {
            match b {
              Json::Object(fields) => match fields.get("type") {
                Some(Json::String("thinking")) => match fields.get("signature") {
                  Some(Json::String(_)) => kept.push(b)
                  _ => ()
                }
                Some(Json::String("redacted_thinking")) => match fields.get("data") {
                  Some(Json::String(_)) => kept.push(b)
                  _ => ()
                }
                Some(Json::String("text")) => match fields.get("text") {
                  Some(Json::String(s)) => {
                    if s.length() > 0 { kept.push(b) }
                  }
                  _ => ()
                }
                _ => kept.push(b)
              }
              _ => kept.push(b)
            }
          }
          if kept.length() == 0 {
            continue
          }
          if kept.length() == c.length() {
            out.push(m)
          } else {
            out.push(set_obj_key(m, "content", jarr(kept)))
          }
        }
        Some(other) => {
          if text_of(Some(other)).length() > 0 {
            out.push(m)
          }
        }
        None => ()
      }
      _ => ()
    }
  }
  out
}

///|
pub fn anthropic_tools(specs : Array[Json]) -> Array[Json] {
  let out : Array[Json] = []
  for t in specs {
    match t {
      Json::Object(fields) => out.push(obj([
        ("name", mgetv(fields, "name")),
        ("description", mgetv(fields, "description")),
        ("input_schema", mgetv(fields, "parameters")),
        ("eager_input_streaming", jboolv(true)),
      ]))
      _ => ()
    }
  }
  out
}

///|
pub fn anthropic_tool_result(call_id : String, output : String) -> Json {
  obj([
    ("role", jstrv("user")),
    ("content", jarr([
      obj([
        ("type", jstrv("tool_result")),
        ("tool_use_id", Json::Json(call_id)),
        ("content", jstrv(output)),
      ]),
    ])),
  ])
}

///|
pub fn anthropic_params(agent : Agent) -> Json {
  let cfg = agent.cfg_of()
  let model = str_of_json(jgetv(cfg, "model"))
  let old = starts_with_any(claude_name(model), no_adaptive_thinking)
  let max_tokens = match jget(cfg, "max_output_tokens") {
    Some(Json::Number(d, ..)) => d.to_int()
    _ => if old { 64000 } else { MAX_TOKENS }
  }
  let messages = anthropic_sendable(agent.items.val)
  let system = takes_system(model)
  let fixed : Array[Json] = []
  let mut i = 0
  while i < messages.length() {
    let m = messages[i]
    let is_system = match m {
      Json::Object(fields) => match fields.get("role") {
        Some(Json::String("system")) => true
        _ => false
      }
      _ => false
    }
    let keep_system = is_system && system && (i + 1 == messages.length() || is_assistant(messages[i + 1]))
    if is_system && !keep_system {
      fixed.push(set_obj_key(m, "role", jstrv("user")))
    } else {
      fixed.push(m)
    }
    i = i + 1
  }
  let pairs : Array[(String, Json)] = [
    ("model", jstrv(deployment(model, jget(cfg, "accounts")))),
    ("max_tokens", jnum(max_tokens.to_double())),
    ("system", jstrv(agent.prompt_of())),
    ("messages", jarr(fixed)),
    ("tools", jarr(anthropic_tools(agent.tools_json_items()))),
    ("cache_control", obj([("type", jstrv("ephemeral"))])),
  ]
  let effort = match jget(cfg, "reasoning_effort") {
    Some(Json::String(s)) => if s.length() == 0 { "medium" } else { s }
    _ => "medium"
  }
  if !old && (effort == "none" || effort == "off") {
    pairs.push(("thinking", obj([("type", jstrv("disabled"))])))
  } else if !old {
    let mut thinking = obj([("type", jstrv("adaptive"))])
    match jstr(jget(cfg, "reasoning_summary")) {
      Some(s) => thinking = set_obj_key(thinking, "display", jstrv(s))
      _ => ()
    }
    pairs.push(("thinking", thinking))
    pairs.push(("output_config", obj([("effort", jstrv(effort))])))
  }
  if !bool_of_cfg(cfg, "parallel_tool_calls", true) {
    pairs.push(("tool_choice", obj([("type", jstrv("auto")), ("disable_parallel_tool_use", jboolv(true))])))
  }
  obj(pairs)
}

fn is_assistant(m : Json) -> Bool {
  match m {
    Json::Object(fields) => match fields.get("role") {
      Some(Json::String("assistant")) => true
      _ => false
    }
    _ => false
  }
}

fn starts_with_any(s : String, prefixes : Array[String]) -> Bool {
  for p in prefixes {
    if str_starts_with(s, p) {
      return true
    }
  }
  false
}

///|
/// One Messages API call over plain HTTP.
pub async fn anthropic_send(agent : Agent, token : String?, kind : String) -> Json raise Error {
  let cfg = agent.cfg_of()
  match token {
    None => {
      let env = match key_env(cfg, Anthropic) {
        Some(e) => Some(e)
        _ => None
      }
      let need = match env {
        Some(e) => "set " + e
        None => "name the variable that holds the key for this address (\"api_key_env\")"
      }
      raise HttpError(401, "{\"error\": {\"type\": \"authentication_error\", \"message\": \"" + need + "\"}}", None)
    }
    Some(t) => ()
  }
  let base = match jget(cfg, "api_base") {
    Some(Json::String(s)) => s
    _ => "https://api.anthropic.com"
  }
  let params = anthropic_params(agent)
  agent.sending(params, "messages")
  let sent = set_obj_key(params, "messages", jarr(anthropic_sendable(agent.items.val)))
  // mset_obj_key returns a Json, so the header map is seeded once and then rebuilt from it.
  let mut headers = mset_obj_key(Map([]), "Content-Type", jstrv("application/json"))
  match token {
    Some(t) => {
      headers = mset_obj_key(as_map(headers), "x-api-key", jstrv(t))
      headers = mset_obj_key(as_map(headers), "anthropic-version", jstrv("2023-06-01"))
      headers = mset_obj_key(as_map(headers), "authorization", jstrv("Bearer " + t))
    }
    None => ()
  }
  let url = trim_right(base, "/") + "/v1/messages"
  post(agent, url, headers, sent, "anthropic")
}

///|
/// *items* in the transcript format of *dst*; only identity is ported (switch_api is not).
pub fn convert(items : Array[Json], src : String, dst : String) -> Array[Json]? {
  if src == dst {
    Some(items)
  } else {
    None
  }
}