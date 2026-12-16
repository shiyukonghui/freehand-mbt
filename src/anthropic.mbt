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
pub async fn anthropic_params(agent : Agent) -> Json {
  let cfg = agent.request_cfg()
  let model = str_of_json(jgetv(cfg, "model"))
  let old = starts_with_any(claude_name(model), no_adaptive_thinking)
  let max_tokens = match jget(cfg, "max_output_tokens") {
    Some(Json::Number(d, ..)) => if d > 0.0 { d.to_int() } else if old { 64000 } else { MAX_TOKENS }
    _ => if old { 64000 } else { MAX_TOKENS }
  }
  let workdir = match jget(cfg, "workdir") {
    Some(Json::String(s)) => if s.length() > 0 { s } else { "/app" }
    _ => "/app"
  }
  let messages = anthropic_materialize_images(anthropic_joined_results(anthropic_sendable(agent.request_items())), workdir)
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
    ("system", jstrv(agent.request_prompt())),
    ("messages", jarr(fixed)),
    ("tools", jarr(anthropic_tools(agent.request_tools()))),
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
      Some(s) => {
        if s.length() > 0 {
          thinking = set_obj_key(thinking, "display", jstrv("summarized"))
        }
      }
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
  let cfg = agent.request_cfg()
  let tok = match token {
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
    Some(t) => t
  }
  let base = match jget(cfg, "api_base") {
    Some(Json::String(s)) => s
    _ => "https://api.anthropic.com"
  }
  let params = anthropic_params(agent)
  let messages = match jget(params, "messages") {
    Some(Json::Array(items)) => items
    _ => []
  }
  let messages_len = messages.length()
  let points = anthropic_cache_points(agent.request_ends.val, messages)
  agent.sending(params, "messages", cache_points=points)
  let sent = if points.length() > 0 {
    set_obj_key(params, "messages", jarr(mark_cache_points(messages, Some(points))))
  } else {
    params
  }
  let headers = obj([
    ("Content-Type", jstrv("application/json")),
    ("x-api-key", jstrv(tok)),
    ("anthropic-version", jstrv("2023-06-01")),
    ("User-Agent", jstrv("freehand/" + VERSION)),
  ])
  let url = trim_right(base, "/") + "/v1/messages"
  let out = post(agent, url, headers, sent, "anthropic")
  let ends : Array[Int32] = []
  for e in agent.request_ends.val {
    ends.push(e)
  }
  ends.push(messages_len)
  while ends.length() > 3 {
    let _ = ends.remove(0)
  }
  agent.request_ends.val = ends
  out
}

///|
pub fn anthropic_joined_results(messages : Array[Json]) -> Array[Json] {
  let out : Array[Json] = []
  for m in messages {
    let mut merged = false
    if out.length() > 0 {
      let prev = out[out.length() - 1]
      if is_tool_results_msg(prev) && is_tool_results_msg(m) {
        let pc = match jget(prev, "content") {
          Some(Json::Array(c)) => c
          _ => []
        }
        let mc = match jget(m, "content") {
          Some(Json::Array(c)) => c
          _ => []
        }
        let all : Array[Json] = []
        for b in pc { all.push(b) }
        for b in mc { all.push(b) }
        out[out.length() - 1] = set_obj_key(prev, "content", jarr(all))
        merged = true
      }
    }
    if !merged {
      out.push(m)
    }
  }
  out
}

fn is_tool_results_msg(m : Json) -> Bool {
  match m {
    Json::Object(fields) => match fields.get("role") {
      Some(Json::String("user")) => match fields.get("content") {
        Some(Json::Array(c)) => {
          if c.length() == 0 { return false }
          for b in c {
            match b {
              Json::Object(bf) => match bf.get("type") {
                Some(Json::String("tool_result")) => ()
                _ => return false
              }
              _ => return false
            }
          }
          true
        }
        _ => false
      }
      _ => false
    }
    _ => false
  }
}

///|
pub fn anthropic_cache_points(ends : Array[Int32], messages : Array[Json]) -> Array[Int32] {
  let mut used = 0
  for m in messages {
    match jget(m, "content") {
      Some(Json::Array(c)) => {
        for b in c {
          if jget(b, "cache_control") is Some(_) {
            used = used + 1
          }
        }
      }
      _ => ()
    }
  }
  let unique : Array[Int32] = []
  for e in ends {
    if !contains_i32(unique, e) {
      unique.push(e)
    }
  }
  sort_i32_desc(unique)
  let points : Array[Int32] = []
  let limit = CACHE_BREAKPOINTS - 1 - used
  for end in unique {
    if points.length() >= limit {
      break
    }
    let mut i = if end - 1 < messages.length() - 2 { end - 1 } else { messages.length() - 2 }
    while i >= 0 && !cacheable_message(messages[i]) {
      i = i - 1
    }
    if i >= 0 && !contains_i32(points, i) {
      points.push(i)
    }
  }
  sort_i32_asc(points)
  points
}

fn cacheable_message(m : Json) -> Bool {
  let role = match jget(m, "role") {
    Some(Json::String(s)) => s
    _ => ""
  }
  if role != "user" && role != "assistant" {
    return false
  }
  match jget(m, "content") {
    Some(Json::Array(c)) => {
      if c.length() == 0 {
        return false
      }
      let last = c[c.length() - 1]
      match last {
        Json::Object(fields) => {
          let t = match fields.get("type") {
            Some(Json::String(s)) => s
            _ => ""
          }
          if t == "thinking" || t == "redacted_thinking" {
            return false
          }
          if t == "text" {
            match fields.get("text") {
              Some(Json::String(s)) => if s.length() == 0 { return false }
              _ => return false
            }
          }
          if fields.get("cache_control") is Some(_) {
            return false
          }
          true
        }
        _ => false
      }
    }
    _ => false
  }
}

fn contains_i32(list : Array[Int32], v : Int32) -> Bool {
  for x in list {
    if x == v {
      return true
    }
  }
  false
}

fn sort_i32_asc(items : Array[Int32]) -> Unit {
  let mut i = 1
  while i < items.length() {
    let key = items[i]
    let mut j = i - 1
    while j >= 0 && items[j] > key {
      items[j + 1] = items[j]
      j = j - 1
    }
    items[j + 1] = key
    i = i + 1
  }
}

fn sort_i32_desc(items : Array[Int32]) -> Unit {
  let mut i = 1
  while i < items.length() {
    let key = items[i]
    let mut j = i - 1
    while j >= 0 && items[j] < key {
      items[j + 1] = items[j]
      j = j - 1
    }
    items[j + 1] = key
    i = i + 1
  }
}

fn valid_image_source(source : Json?) -> Bool {
  match source {
    Some(Json::Object(fields)) => {
      let t = match fields.get("type") {
        Some(Json::String(s)) => s
        _ => ""
      }
      if t == "url" {
        match fields.get("url") {
          Some(Json::String(s)) => s.length() > 0
          _ => false
        }
      } else if t == "base64" {
        let mt = match fields.get("media_type") {
          Some(Json::String(s)) => s
          _ => ""
        }
        let data = match fields.get("data") {
          Some(Json::String(s)) => s
          _ => ""
        }
        (mt == "image/png" || mt == "image/jpeg" || mt == "image/gif" || mt == "image/webp") && data.length() > 0
      } else {
        false
      }
    }
    _ => false
  }
}

fn image_mime_bytes(data : Bytes) -> String? {
  let n = data.length()
  if n >= 8 && data[0].to_int() == 0x89 && data[1].to_int() == 0x50 && data[2].to_int() == 0x4E && data[3].to_int() == 0x47 {
    Some("image/png")
  } else if n >= 3 && data[0].to_int() == 0xFF && data[1].to_int() == 0xD8 && data[2].to_int() == 0xFF {
    Some("image/jpeg")
  } else if n >= 6 && data[0].to_int() == 71 && data[1].to_int() == 73 && data[2].to_int() == 70 && data[3].to_int() == 56 {
    Some("image/gif")
  } else if n >= 12 && data[0].to_int() == 82 && data[1].to_int() == 73 && data[2].to_int() == 70 && data[3].to_int() == 70 &&
    data[8].to_int() == 87 && data[9].to_int() == 69 && data[10].to_int() == 66 && data[11].to_int() == 80 {
    Some("image/webp")
  } else {
    None
  }
}

fn unavailable_image(reason : String, cache : Json?) -> Json {
  let pairs : Array[(String, Json)] = [
    ("type", jstrv("text")),
    ("text", jstrv("[harness] image not sent: " + reason)),
  ]
  match cache {
    Some(c) => pairs.push(("cache_control", c))
    None => ()
  }
  obj(pairs)
}

async fn materialize_image(block : Json, workdir : String) -> Json {
  match block {
    Json::Object(fields) => {
      if valid_image_source(fields.get("source")) {
        return block
      }
      let cache = match fields.get("cache_control") {
        Some(c) => Some(c)
        None => None
      }
      let raw = match fields.get("path") {
        Some(Json::String(s)) if s.length() > 0 => s
        _ => return unavailable_image("missing or invalid source and no local image path.", cache)
      }
      // NUL byte check
      let mut has_nul = false
      for ch in raw {
        if ch.to_int() == 0 {
          has_nul = true
        }
      }
      if has_nul {
        return unavailable_image("local image path contains a NUL byte.", cache)
      }
      let is_abs = raw.starts_with("/") || (raw.length() >= 3 && raw.at(1) == ':')
      let path = if is_abs { raw } else { workdir + "/" + raw }
      let fkind = @fs.kind(path) catch { _ => @fs.FileKind::Unknown }
      let kind_ok = exists(path) && fkind == @fs.FileKind::Regular
      if !kind_ok {
        return unavailable_image("'" + raw + "' does not exist or is not a regular file.", cache)
      }
      let data = @fs.read_binary(path) catch {
        e => return unavailable_image("could not read '" + raw + "': " + e.to_string(), cache)
      }
      match image_mime_bytes(data) {
        None => unavailable_image("'" + raw + "' is not a supported PNG, JPEG, GIF or WEBP image.", cache)
        Some(mime) => {
          let pairs : Array[(String, Json)] = [
            ("type", jstrv("image")),
            ("source", obj([
              ("type", jstrv("base64")),
              ("media_type", jstrv(mime)),
              ("data", jstrv(base64_encode(data))),
            ])),
          ]
          match cache {
            Some(c) => pairs.push(("cache_control", c))
            None => ()
          }
          obj(pairs)
        }
      }
    }
    _ => block
  }
}

async fn materialize_content(content : Array[Json], workdir : String) -> Array[Json] {
  let out : Array[Json] = []
  for b in content {
    let t = match jget(b, "type") {
      Some(Json::String(s)) => s
      _ => ""
    }
    if t == "image" {
      out.push(materialize_image(b, workdir))
    } else if t == "tool_result" {
      match jget(b, "content") {
        Some(Json::Array(sub)) => {
          let cleaned = materialize_content(sub, workdir)
          out.push(set_obj_key(b, "content", jarr(cleaned)))
        }
        _ => out.push(b)
      }
    } else {
      out.push(b)
    }
  }
  out
}

pub async fn anthropic_materialize_images(items : Array[Json], workdir : String) -> Array[Json] {
  let out : Array[Json] = []
  for m in items {
    match jget(m, "content") {
      Some(Json::Array(c)) => {
        let cleaned = materialize_content(c, workdir)
        out.push(set_obj_key(m, "content", jarr(cleaned)))
      }
      _ => out.push(m)
    }
  }
  out
}

///|
pub fn anthropic_complete(d : Json) -> Bool {
  match d {
    Json::Object(fields) => {
      let ok_content = match fields.get("content") {
        Some(Json::Array(_)) => true
        _ => false
      }
      let ok_stop = match fields.get("stop_reason") {
        Some(Json::String(_)) => true
        _ => false
      }
      ok_content && ok_stop
    }
    _ => false
  }
}

fn anthropic_normalize(
  model : Json,
  content : Array[Json],
  stop_reason : String,
  stop_details : Json?,
  usage_raw : Map[String, Json],
  input_transformations : Json?
) -> Json {
  let read = int_field(usage_raw, "cache_read_input_tokens")
  let written = int_field(usage_raw, "cache_creation_input_tokens")
  let base_in = int_field(usage_raw, "input_tokens")
  let out_tokens = int_field(usage_raw, "output_tokens")
  let usage = obj([
    ("input_tokens", jnumi(base_in + read + written)),
    ("input_tokens_details", obj([
      ("cached_tokens", jnumi(read)),
      ("cache_write_tokens", jnumi(written)),
    ])),
    ("output_tokens", jnumi(out_tokens)),
    ("output_tokens_details", obj([("reasoning_tokens", jnumi(0))])),
  ])
  let status = if stop_reason == "max_tokens" || stop_reason == "model_context_window_exceeded" { "incomplete" } else { "completed" }
  let incomplete = if stop_reason == "max_tokens" || stop_reason == "refusal" || stop_reason == "model_context_window_exceeded" {
    let pairs : Array[(String, Json)] = [("reason", jstrv(stop_reason))]
    match stop_details {
      Some(Json::Object(sd)) => pairs.push(("stop_details", jobj(sd)))
      Some(Json::Null) | None => ()
      Some(other) => pairs.push(("stop_details", other))
    }
    obj(pairs)
  } else {
    jnullv()
  }
  let refusal = if stop_reason == "refusal" {
    match stop_details {
      Some(Json::Object(sd)) => jobj(sd)
      Some(_) => obj([("type", jstrv("refusal"))])
      None => obj([("type", jstrv("refusal"))])
    }
  } else {
    jnullv()
  }
  let pairs : Array[(String, Json)] = [
    ("model", model),
    ("stop_reason", jstrv(stop_reason)),
    ("status", jstrv(status)),
    ("incomplete_details", incomplete),
    ("refusal", refusal),
    ("output", jarr(content)),
    ("usage", usage),
  ]
  match input_transformations {
    Some(Json::Null) | None => ()
    Some(v) => pairs.push(("input_transformations", v))
  }
  obj(pairs)
}

fn int_field(fields : Map[String, Json], key : String) -> Int32 {
  match fields.get(key) {
    Some(Json::Number(d, ..)) => d.to_int()
    _ => 0
  }
}

///|
pub fn anthropic_from_json(d : Json) -> Json {
  let model = json_option(jget(d, "model"))
  let content = match jget(d, "content") {
    Some(Json::Array(items)) => items
    _ => []
  }
  let stop_reason = match jget(d, "stop_reason") {
    Some(Json::String(s)) => s
    _ => ""
  }
  let stop_details = jget(d, "stop_details")
  let usage_raw = match jget(d, "usage") {
    Some(Json::Object(fields)) => fields
    _ => Map([])
  }
  let input_transformations = jget(d, "input_transformations")
  anthropic_normalize(model, content, stop_reason, stop_details, usage_raw, input_transformations)
}

fn copy_map_with(fields : Map[String, Json], key : String, value : Json) -> Json {
  let m : Map[String, Json] = Map([])
  for k in fields.keys() {
    m[k] = fields[k]
  }
  m[key] = value
  jobj(m)
}

///|
pub async fn anthropic_read_stream(lines : Array[String], agent : Agent) -> Json raise Error {
  let mut model : Json = jnullv()
  let mut stop_reason = ""
  let mut stop_details : Json? = None
  let mut input_transformations : Json? = None
  let usage_raw : Map[String, Json] = Map([])
  let blocks : Map[Int32, Json] = Map([])
  let partials : Map[Int32, String] = Map([])
  let order : Array[Int32] = []
  let mut started = false
  let mut done = false
  for (_event, data) in iter_sse(lines) {
    if data.trim().length() == 0 {
      continue
    }
    let d = match parse(data.to_string_view()) {
      Some(v) => v
      None => continue
    }
    let kind = match jget(d, "type") {
      Some(Json::String(s)) => s
      _ => ""
    }
    match kind {
      "message_start" => {
        started = true
        match jget(d, "message") {
          Some(Json::Object(msg)) => {
            match msg.get("model") {
              Some(v) => model = v
              None => ()
            }
            match msg.get("usage") {
              Some(Json::Object(u)) => {
                for k in u.keys() {
                  usage_raw[k] = u[k]
                }
              }
              _ => ()
            }
            match msg.get("input_transformations") {
              Some(Json::Null) | None => ()
              Some(v) => input_transformations = Some(v)
            }
            // rare: non-empty content inside message_start
            match msg.get("content") {
              Some(Json::Array(c)) => {
                let mut idx = 0
                for b in c {
                  blocks[idx] = b
                  order.push(idx)
                  idx = idx + 1
                }
              }
              _ => ()
            }
          }
          _ => ()
        }
      }
      "content_block_start" => {
        let index = match jget(d, "index") { Some(Json::Number(n, ..)) => n.to_int(); _ => order.length() }
        let block = match jget(d, "content_block") { Some(v) => v; None => obj([]) }
        blocks[index] = block
        if !contains_i32(order, index) {
          order.push(index)
        }
      }
      "content_block_delta" => {
        let index = match jget(d, "index") { Some(Json::Number(n, ..)) => n.to_int(); _ => 0 }
        let delta = jgetv(d, "delta")
        let dtype = match jget(delta, "type") { Some(Json::String(s)) => s; _ => "" }
        match blocks.get(index) {
          Some(Json::Object(bf)) => {
            let base = blocks[index]
            let pair = match dtype {
              "text_delta" => {
                let piece = match jget(delta, "text") { Some(Json::String(s)) => s; _ => "" }
                let cur = match bf.get("text") { Some(Json::String(s)) => s; _ => "" }
                agent.on_stream("response.output_text.delta", obj([("delta", jstrv(piece))]))
                Some(("text", jstrv(cur + piece)))
              }
              "thinking_delta" => {
                let piece = match jget(delta, "thinking") { Some(Json::String(s)) => s; _ => "" }
                let cur = match bf.get("thinking") { Some(Json::String(s)) => s; _ => "" }
                agent.on_stream("response.reasoning_summary_text.delta", obj([("delta", jstrv(piece))]))
                Some(("thinking", jstrv(cur + piece)))
              }
              "signature_delta" => {
                let piece = match jget(delta, "signature") { Some(Json::String(s)) => s; _ => "" }
                let cur = match bf.get("signature") { Some(Json::String(s)) => s; _ => "" }
                Some(("signature", jstrv(cur + piece)))
              }
              "input_json_delta" => {
                let piece = match jget(delta, "partial_json") { Some(Json::String(s)) => s; _ => "" }
                let cur = match partials.get(index) { Some(s) => s; None => "" }
                partials[index] = cur + piece
                None
              }
              _ => None
            }
            match pair {
              Some((k, v)) => blocks[index] = set_obj_key(base, k, v)
              None => ()
            }
          }
          _ => ()
        }
      }
      "content_block_stop" => {
        let index = match jget(d, "index") { Some(Json::Number(n, ..)) => n.to_int(); _ => 0 }
        match blocks.get(index) {
          Some(Json::Object(bf)) => {
            let is_tool = match bf.get("type") { Some(Json::String("tool_use")) => true; _ => false }
            if is_tool {
              match partials.get(index) {
                Some(txt) => {
                  if txt.length() > 0 {
                    match parse(txt.to_string_view()) {
                      Some(parsed) => blocks[index] = set_obj_key(blocks[index], "input", parsed)
                      None => ()
                    }
                  }
                }
                None => ()
              }
            }
          }
          _ => ()
        }
      }
      "message_delta" => {
        match jget(d, "delta") {
          Some(Json::Object(df)) => {
            match df.get("stop_reason") {
              Some(Json::String(s)) => stop_reason = s
              _ => ()
            }
            match df.get("stop_details") {
              Some(v) => stop_details = Some(v)
              None => ()
            }
          }
          _ => ()
        }
        match jget(d, "stop_details") {
          Some(Json::Null) | None => ()
          Some(v) => stop_details = Some(v)
        }
        match jget(d, "usage") {
          Some(Json::Object(u)) => {
            for k in u.keys() {
              usage_raw[k] = u[k]
            }
          }
          _ => ()
        }
        match jget(d, "input_transformations") {
          Some(Json::Null) | None => ()
          Some(v) => input_transformations = Some(v)
        }
      }
      "message_stop" => {
        done = true
      }
      "ping" => ()
      "error" => {
        let err = jgetv(d, "error")
        let code = match jget(err, "code") {
          Some(Json::String(s)) => Some(s)
          _ => match jget(err, "type") {
            Some(Json::String(s)) => Some(s)
            _ => None
          }
        }
        raise StreamFailure(code, obj([("error", err)]).stringify(), None)
      }
      _ => ()
    }
  }
  if !started || !done || stop_reason.length() == 0 {
    raise StreamInterrupted("the stream ended before message_stop (no stop_reason)")
  }
  sort_i32_asc(order)
  let content : Array[Json] = []
  for idx in order {
    match blocks.get(idx) {
      Some(b) => content.push(b)
      None => ()
    }
  }
  anthropic_normalize(model, content, stop_reason, stop_details, usage_raw, input_transformations)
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