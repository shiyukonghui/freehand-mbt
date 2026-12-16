///|
/// The OpenAI Responses API provider (also the ChatGPT sign-in route).
/// Python original: providers.Responses.
let responses_unsent_id : Array[String] = ["message", "reasoning", "function_call"]

///|
pub fn responses_user(parts : Array[Json]) -> Json {
  obj([("type", jstrv("message")), ("role", jstrv("user")), ("content", jarr(parts))])
}

///|
pub fn responses_note(text : String) -> Json {
  obj([
    ("type", jstrv("message")),
    ("role", jstrv("developer")),
    ("content", jarr([obj([("type", jstrv("input_text")), ("text", jstrv(text))])]))
  ])
}

///|
pub fn responses_add_note(agent : Agent, text : String) -> Unit {
  agent.items.val.push(responses_note(text))
}

///|
/// Each output goes after the run of calls and outputs its call belongs to.
pub fn responses_pair_calls(items : Array[Json], text : String) -> (Array[Json], Int32) {
  let have : Array[String] = []
  for it in items {
    match it {
      Json::Object(fields) => match fields.get("type") {
        Some(Json::String("function_call_output")) => match fields.get("call_id") {
          Some(Json::String(s)) => push_str(have, s)
          _ => ()
        }
        _ => ()
      }
      _ => ()
    }
  }
  let out : Array[Json] = []
  let mut pending : Array[String] = []
  let mut added = 0
  let mut i = 0
  while i <= items.length() {
    let it = if i < items.length() { items[i] } else { jnullv() }
    let is_call_output = match it {
      Json::Object(fields) => match fields.get("type") {
        Some(Json::String("function_call_output")) => true
        _ => false
      }
      _ => false
    }
    let is_call = match it {
      Json::Object(fields) => match fields.get("type") {
        Some(Json::String("function_call")) => true
        _ => false
      }
      _ => false
    }
    if pending.length() > 0 && !is_call_output && !is_call {
      for c in pending {
        out.push(obj([("type", jstrv("function_call_output")), ("call_id", Json::Json(c)), ("output", jstrv(text))]))
        added = added + 1
      }
      pending = []
    }
    let is_null = match it {
      Json::Null => true
      _ => false
    }
    if !is_null {
      out.push(it)
    }
    if is_call {
      let call_id = match it {
        Json::Object(fields) => match fields.get("call_id") {
          Some(Json::String(s)) => s
          _ => ""
        }
        _ => ""
      }
      if !contains_str(have, call_id) {
        push_str(pending, call_id)
      }
    }
    i = i + 1
  }
  (out, added)
}
fn push_str(list : Array[String], s : String) -> Unit {
  let mut found = false
  for item in list {
    if item == s {
      found = true
    }
  }
  if !found {
    list.push(s)
  }
}

///|
pub fn responses_tool_result(call_id : String, output : String) -> Json {
  obj([("type", jstrv("function_call_output")), ("call_id", Json::Json(call_id)), ("output", jstrv(output))])
}

///|
pub fn responses_digest(resp : Json, keep_reasoning : Bool) -> (Array[Json], Array[Json], String) {
  let output = match resp {
    Json::Object(fields) => match fields.get("output") {
      Some(Json::Array(items)) => items
      _ => []
    }
    _ => []
  }
  let kept : Array[Json] = []
  let mut text = ""
  for it in output {
    match it {
      Json::Object(fields) => {
        let t = match fields.get("type") {
          Some(Json::String(s)) => s
          _ => ""
        }
        match t {
          "reasoning" => {
            if keep_reasoning {
              match fields.get("encrypted_content") {
                Some(Json::String(_)) => kept.push(pick_keys(fields, [
                  "type", "id", "summary", "encrypted_content", "content",
                ]))
                _ => ()
              }
            }
          }
          "message" => {
            let role = match fields.get("role") {
              Some(Json::String("user")) => "user"
              _ => match fields.get("role") {
                Some(Json::String(s)) => s
                _ => "assistant"
              }
            }
            if role == "user" {
              // steered in mid-turn: the person's words
              kept.push(it)
            } else {
              kept.push(obj([
                ("type", jstrv("message")),
                ("role", jstrv(role)),
                ("id", json_option(fields.get("id"))),
                ("content", json_option(fields.get("content")))
              ]))
              text = text + text_of_parts(fields.get("content"))
            }
          }
          "function_call" => kept.push(pick_keys(fields, ["type", "id", "call_id", "name", "arguments"]))
          _ => kept.push(it)
        }
      }
      _ => ()
    }
  }
  let calls : Array[Json] = []
  for it in output {
    match it {
      Json::Object(fields) => match fields.get("type") {
        Some(Json::String("function_call")) => {
          let call_id = json_option(fields.get("call_id"))
          let name = json_option(fields.get("name"))
          let arguments = match fields.get("arguments") {
            Some(Json::String(s)) => s
            _ => "{}"
          }
          calls.push(obj([("call_id", call_id), ("name", name), ("arguments", jstrv(arguments))]))
        }
        _ => ()
      }
      _ => ()
    }
  }
  (kept, calls, text)
}
fn pick_keys(fields : Map[String, Json], keys : Array[String]) -> Json {
  let pairs : Array[(String, Json)] = []
  for key in keys {
    match fields.get(key) {
      Some(v) => pairs.push((key, v))
      None => ()
    }
  }
  obj(pairs)
}

///|
pub fn responses_open_calls(items : Array[Json]) -> Array[String] {
  let answered : Array[String] = []
  for i in items {
    match i {
      Json::Object(fields) => match fields.get("type") {
        Some(Json::String("function_call_output")) => match fields.get("call_id") {
          Some(Json::String(s)) => push_str(answered, s)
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
      Json::Object(fields) => match fields.get("type") {
        Some(Json::String("function_call")) => match fields.get("call_id") {
          Some(Json::String(s)) => if !contains_str(answered, s) {
            out.push(s)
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
pub fn responses_strip_images(items : Array[Json]) -> Int32 {
  let mut removed = 0
  for idx = 0; idx < items.length(); idx = idx + 1 {
    match items[idx] {
      Json::Object(fields) => {
        match fields.get("content") {
          Some(Json::Array(content)) => {
            let kept : Array[Json] = []
            for part in content {
              match part {
                Json::Object(pf) => match pf.get("type") {
                  Some(Json::String("input_image")) => {
                    removed  = removed + 1
                    kept.push(obj([("type", jstrv("input_text")), ("text", jstrv(IMAGE_REMOVED))]))
                  }
                  _ => kept.push(part)
                }
                _ => kept.push(part)
              }
            }
            fields["content"] = jarr(kept)
          }
          _ => ()
        }
      }
      _ => ()
    }
  }
  removed
}

///|
pub fn responses_strip_reasoning(items : Array[Json]) -> (Array[Json], Int32) {
  let kept : Array[Json] = []
  for it in items {
    match it {
      Json::Object(fields) => match fields.get("type") {
        Some(Json::String("reasoning")) => ()
        _ => kept.push(it)
      }
      _ => kept.push(it)
    }
  }
  (kept, items.length() - kept.length())
}

///|
/// What of the transcript can go out with store=false.
pub fn responses_sendable(items : Array[Json]) -> Array[Json] {
  let out : Array[Json] = []
  for it in items {
    match it {
      Json::Object(fields) => match fields.get("type") {
        Some(Json::String("reasoning")) => match fields.get("encrypted_content") {
          Some(Json::String(_)) => out.push(it)
          _ => ()
        }
        _ => out.push(it)
      }
      _ => out.push(it)
    }
  }
  out
}

///|
pub fn responses_body(agent : Agent, plan : Bool) -> Json {
  let cfg = agent.request_cfg()
  let items = responses_sendable(agent.request_items())
  let stripped : Array[Json] = []
  for it in items {
    match it {
      Json::Object(fields) => {
        let t = match fields.get("type") {
          Some(Json::String(s)) => s
          _ => ""
        }
        let in_unsent = contains_str(responses_unsent_id, t) && fields.get("id") is Some(_)
        if in_unsent {
          stripped.push(pick_keys(fields, object_keys_without(fields, "id")))
        } else {
          stripped.push(it)
        }
      }
      _ => stripped.push(it)
    }
  }
  let effort = match jget(cfg, "reasoning_effort") {
    Some(Json::String(s)) => if s.length() == 0 { "medium" } else { s }
    _ => "medium"
  }
  let pairs : Array[(String, Json)] = [
    ("model", jstrv(deployment(str_of_json(jgetv(cfg, "model")), jget(cfg, "accounts")))),
    ("instructions", jstrv(agent.request_prompt())),
    ("input", jarr(stripped)),
    ("tools", jarr(agent.request_tools())),
    ("parallel_tool_calls", if bool_of_cfg(cfg, "parallel_tool_calls", true) { jboolv(true) } else { jboolv(false) }),
    ("reasoning", obj([("effort", jstrv(effort))])),
    ("store", jboolv(false)),
    ("include", jarr([jstrv("reasoning.encrypted_content")])),
    ("stream", if bool_of_cfg(cfg, "stream", true) || plan {
      jboolv(true)
    } else {
      jboolv(false)
    }),
  ]
  if bool_of_cfg(cfg, "prompt_cache_key", true) {
    let sid = match jget(agent.meta_of(), "session_id") {
      Some(Json::String(s)) => s
      _ => ""
    }
    pairs.push(("prompt_cache_key", jstrv(sid)))
  }
  if !plan {
    match jget(cfg, "max_output_tokens") {
      Some(Json::Number(d, ..)) => if d > 0.0 { pairs.push(("max_output_tokens", jnumi(d.to_int()))) }
      _ => ()
    }
  }
  match jget(cfg, "service_tier") {
    Some(v) => {
      let is_null = match v {
        Json::Null => true
        _ => false
      }
      if !is_null {
        pairs.push(("service_tier", v))
      }
    }
    None => ()
  }
  match jstr(jget(cfg, "reasoning_summary")) {
    Some(s) => {
      // reasoning.summary is nested: rebuild the reasoning object
      let body = obj(pairs)
      let reasoning = match body {
        Json::Object(fields) => match fields.get("reasoning") {
          Some(Json::Object(rf)) => rf
          _ => Map([])
        }
        _ => Map([])
      }
      let r2 : Map[String, Json] = Map([])
      for k in reasoning.keys() {
        r2[k] = reasoning[k]
      }
      r2["summary"] = jstrv(s)
      let b2 : Map[String, Json] = Map([])
      for k in match body {
        Json::Object(fields)  => fields.keys()
        _ => []
      } {
        b2[k] = match body {
          Json::Object(fields)  => fields[k]
          _ => jnullv()
        }
      }
      b2["reasoning"] = jobj(r2)
      jobj(b2)
    }
    None => obj(pairs)
  }
}
fn object_keys_without(fields : Map[String, Json], drop : String) -> Array[String] {
  let out : Array[String] = []
  for key in fields.keys() {
    if key != drop {
      out.push(key)
    }
  }
  out
}
fn str_of_json(j : Json) -> String {
  match jstr(Some(j)) {
    Some(s) => s
    None => ""
  }
}
fn bool_of_cfg(cfg : Json, key : String, default : Bool) -> Bool {
  match jget(cfg, key) {
    Some(Json::True) => true
    Some(Json::False) => false
    _ => default
  }
}
fn agent_kind_of(agent : Agent) -> String {
  match jget(agent.cfg_of(), "auth") {
    Some(Json::String(s)) => s
    _ => ""
  }
}

///|
pub async fn responses_send(agent : Agent, token : String?, kind : String) -> Json raise Error {
  let cfg = agent.request_cfg()
  let body = responses_body(agent, kind == "chatgpt")
  let mut headers = obj([("Content-Type", jstrv("application/json")), ("User-Agent", jstrv("freehand/" + VERSION))])
  match token {
    Some(t) => {
      let h : Map[String, Json] = Map([])
      for k in match headers {
        Json::Object(fields)  => fields.keys()
        _ => []
      } {
        h[k] = match headers {
          Json::Object(fields)  => fields[k]
          _ => jnullv()
        }
      }
      h["Authorization"] = jstrv("Bearer " + t)
      headers = jobj(h)
    }
    None => ()
  }
  if bool_of_cfg(cfg, "prompt_cache_key", true) {
    let session_id = match jget(agent.meta_of(), "session_id") {
      Some(Json::String(s)) => uuid_dashed(s)
      _ => ""
    }
    let h : Map[String, Json] = Map([])
    for k in match headers {
      Json::Object(fields)  => fields.keys()
      _ => []
    } {
      h[k] = match headers {
        Json::Object(fields)  => fields[k]
        _ => jnullv()
      }
    }
    h["session_id"] = jstrv(session_id)
    headers = jobj(h)
  }
  let base = str_of_json(jgetv(cfg, "api_base"))
  let url = trim_right(base, "/") + "/responses"
  agent.sending(body, "input")
  let out = post(agent, url, headers, body, RESPONSES)
  check_json_reply(out, is_completed_response)
}
fn is_completed_response(d : Json) -> Bool {
  match d {
    Json::Object(fields) => {
      let status = match fields.get("status") {
        Some(Json::String(s)) => s
        _ => ""
      }
      let output = match fields.get("output") {
        Some(Json::Array(_)) => true
        _ => false
      }
      (status == "completed" || status == "incomplete") && output
    }
    _ => false
  }
}
