///|
/// The OpenAI-compatible Chat Completions provider.
/// Python original: providers.Chat (plus _chat_target/_chat_sends_reasoning/_chat_effort/_mistral_id/
/// _merge_stream_list/_chat_mark_anthropic_cache).
let interleaved_hosts : Array[String] = [
  "deepseek.com", "moonshot.ai", "moonshot.cn", "kimi.ai", "kimi.com", "bigmodel.cn", "z.ai"
  "minimax.io", "minimax.cn", "minimaxi.com", "aliyuncs.com", "qwencloud.com"
]

///|
let mistral_models : Array[String] = ["mistral", "codestral", "devstral", "ministral", "pixtral"]

///|
pub fn chat_target(api_base : Json?, model : Json?) -> (String, String, String) {
  let base = str_of_json(jgetv(api_base, ""))
  let host = str_find_host(base)
  let raw = str_of_json(model).to_lower()
  let slug = last_segment(raw).split_once("@").0
  (host, raw, slug)
}
fn str_find_host(base : String) -> String {
  // strip scheme:// then take up to the first '/'
  let mut s = base
  match split_once(s, "://") {
    (scheme, rest) => s = rest
    _ => ()
  }
  let idx = str_find(s, "/")
  if idx < 0 {
    s
  } else {
    s.unsafe_substring(start=0, end=idx)
  }
}
fn last_segment(s : String) -> String {
  let idx = str_find(s, "/")
  if idx < 0 {
    s
  } else {
    s.unsafe_substring(start=idx + 1, end=s.length())
  }
}

///|
/// (send_reasoning, fill_empty_on_tool_calls) for this host and model.
pub fn chat_sends_reasoning(setting : Json?, host : String, slug : String, items : Array[Json]) -> (Bool, Bool) {
  let interleaved = host_ends(host, interleaved_hosts) || slug_matches(slug, [
    "deepseek-reasoner", "deepseek-r", "deepseek-v3.2", "deepseek-v4", "deepseek-v5", "deepseek-v6"
    "deepseek-v7", "deepseek-v8", "deepseek-v9"
  ]) || any_item_has(items, "reasoning_details")
  let fill_empty = host_ends(host, ["deepseek.com", "moonshot.ai", "moonshot.cn", "kimi.ai", "kimi.com", "bigmodel.cn", "z.ai"])
    || slug_matches(slug, ["deepseek-reasoner", "deepseek-r", "deepseek-r0", "deepseek-r1", "deepseek-r2"
      "deepseek-r3", "deepseek-r4", "deepseek-r5", "deepseek-r6", "deepseek-r7", "deepseek-r8", "deepseek-r9"
      "deepseek-v4", "deepseek-v5", "deepseek-v6", "deepseek-v7", "deepseek-v8", "deepseek-v9"
      "kimi-k2", "kimi-k3", "kimi-k4", "kimi-k5", "kimi-k6", "kimi-k7", "kimi-k8", "kimi-k9", "glm-"])
  match setting {
    Some(Json::True) => (true, fill_empty)
    Some(Json::String(s)) => match s {
      "on" | "true" | "always" => (true, fill_empty)
      "off" | "false" | "never" => (false, false)
      _ => (interleaved || contains_ci(host, "openrouter.ai"), fill_empty)
    }
    _ => (interleaved || contains_ci(host, "openrouter.ai"), fill_empty)
  }
}
fn host_ends(host : String, list : Array[String]) -> Bool {
  for suffix in list {
    if host.length() >= suffix.length() && host.unsafe_substring(start=host.length() - suffix.length(), end=host.length()) == suffix {
      return true
    }
  }
  false
}
fn slug_matches(slug : String, prefixes : Array[String]) -> Bool {
  for prefix in prefixes {
    if str_starts_with(slug, prefix) {
      return true
    }
  }
  false
}
fn any_item_has(items : Array[Json], key : String) -> Bool {
  for it in items {
    match it {
      Json::Object(fields) => match fields.get(key) {
        Some(Json::Array(items)) => if items.length() > 0 { return true }
        Some(other) => if other is not None { return true }
        None => ()
      }
      _ => ()
    }
  }
  false
}

///|
/// The provider's own effort field names, without changing effort levels.
pub fn chat_effort(effort : Json?, host : String, slug : String) -> Json {
  match effort {
    Some(Json::String(e)) => {
      if e.length() == 0 {
        obj([])
      } else {
        let off = e == "none" || e == "off"
        if contains_ci(host, "openrouter.ai") {
          obj([("reasoning", obj([("effort", if off { jstrv("none") } else { jstrv(e) }]))])
        } else if host_ends(host, ".mistral.ai") && str_starts_with(slug, "deepseek-v4") {
          obj([("reasoning_effort", if off { jstrv("none") } else { jstrv(e) })])
        } else if host_ends(host, "deepseek.com") || str_starts_with(slug, "deepseek-reasoner")
            || str_starts_with(slug, "deepseek-v3.2") || str_starts_with(slug, "deepseek-v4") {
          if off {
            obj([("thinking", obj([("type", jstrv("disabled"))]))])
          } else {
            let mut out = obj([("thinking", obj([("type", jstrv("enabled"))]))])
            if str_starts_with(slug, "deepseek-v4") || str_starts_with(slug, "deepseek-flash") {
              let t : Map[String, Json] = Map([])
              for k in match out {
                Json::Object(fields)  => fields.keys()
                _ => []
              } {
                t[k] = match out {
                  Json::Object(fields)  => fields[k]
                  _ => jnullv()
                }
              }
              t["reasoning_effort"] = jstrv(e)
              out = jobj(t)
            }
            out
          }
        } else if host_ends(host, ["moonshot.ai", "moonshot.cn", "kimi.ai", "kimi.com"])
            || str_starts_with(slug, "kimi-k2") || str_starts_with(slug, "kimi-k3") {
          match slug {
            _ if str_starts_with(slug, "kimi-k3") => if off { obj([]) } else { obj([("reasoning_effort", jstrv(e))]) }
            _ if str_starts_with(slug, "kimi-k2.7") => obj([("thinking", obj([("type", jstrv("enabled"))]))])
            _ if str_starts_with(slug, "kimi-k2.5") || str_starts_with(slug, "kimi-k2.6") => obj([("thinking", obj([("type", if off { jstrv("disabled") } else { jstrv("enabled") }]))])
            _ => obj([])
          }
        } else if host_ends(host, ["bigmodel.cn", "z.ai"]) || str_starts_with(slug, "glm-4.5")
            || str_starts_with(slug, "glm-4.6") || str_starts_with(slug, "glm-4.7") || str_starts_with(slug, "glm-5") {
          if slug_matches_glm5x(slug) {
            if off {
              obj([("thinking", obj([("type", jstrv("enabled"))]))])
            } else {
              let mut out = obj([("thinking", obj([("type", jstrv("enabled"))]))])
              let t : Map[String, Json] = Map([])
              for k in match out {
                Json::Object(fields)  => fields.keys()
                _ => []
              } {
                t[k] = match out {
                  Json::Object(fields)  => fields[k]
                  _ => jnullv()
                }
              }
              t["reasoning_effort"] = jstrv(e)
              out = jobj(t)
            }
          } else if str_starts_with(slug, "glm-5.2") && !off {
            let mut out = obj([("thinking", obj([("type", jstrv("enabled"))]))])
            let t : Map[String, Json] = Map([])
            for k in match out {
              Json::Object(fields)  => fields.keys()
              _ => []
            } {
              t[k] = match out {
                Json::Object(fields)  => fields[k]
                _ => jnullv()
              }
            }
            t["reasoning_effort"] = jstrv(e)
            out = jobj(t)
          } else {
            obj([("thinking", obj([("type", if off { jstrv("disabled") } else { jstrv("enabled") }]))])
          }
        } else if slug == "minimax-m4" && (host == "api.minimax.io" || host == "api.minimax.cn" || host == "api.minimaxi.com") {
          if e == "low" || e == "medium" || e == "high" || e == "xhigh" || e == "max" {
            obj([("reasoning_effort", jstrv(e))])
          } else {
            obj([])
          }
        } else if host_ends(host, ["minimax.io", "minimax.cn", "minimaxi.com"]) || str_starts_with(slug, "minimax-m2")
            || str_starts_with(slug, "minimax-m3") {
          match slug {
            _ if str_starts_with(slug, "minimax-m3.1") => if off { obj([]) } else { obj([("reasoning_effort", jstrv(e))]) }
            _ if str_starts_with(slug, "minimax-m3") => obj([("thinking", obj([("type", if off { jstrv("disabled") } else { jstrv("adaptive") }]))])
            _ => obj([])
          }
        } else if host_ends(host, ["aliyuncs.com", "qwencloud.com"]) {
          if off {
            obj([("enable_thinking", jboolv(false))])
          } else {
            let mut out = obj([("enable_thinking", jboolv(true))])
            if str_starts_with(slug, "qwen3.8") || str_starts_with(slug, "qwen4") {
              let t : Map[String, Json] = Map([])
              for k in match out {
                Json::Object(fields)  => fields.keys()
                _ => []
              } {
                t[k] = match out {
                  Json::Object(fields)  => fields[k]
                  _ => jnullv()
                }
              }
              t["reasoning_effort"] = jstrv(e)
              out = jobj(t)
            }
            out
          }
        } else if host_ends(host, "mistral.ai") || str_starts_with(slug, "mistral-large-4")
            || str_starts_with(slug, "mistral-medium-26") || str_starts_with(slug, "mistral-medium-3") {
          match slug {
            _ if str_starts_with(slug, "mistral-large-4") => if off { obj([]) } else { obj([("reasoning_effort", jstrv(e))]) }
            _ if str_starts_with(slug, "mistral-medium-26") || str_starts_with(slug, "mistral-medium-3") => obj([("reasoning_effort", if off { jstrv("none") } else { jstrv(e) })])
            _ => obj([])
          }
        } else if host_ends(host, "groq.com") && (str_starts_with(slug, "gpt-oss") || str_starts_with(slug, "qwen3")) {
          if off {
            if str_starts_with(slug, "qwen3") {
              obj([("reasoning_effort", jstrv("none"))])
            } else {
              obj([])
            }
          } else {
            obj([("reasoning_effort", jstrv(e))])
          }
        } else if contains_ci(host, "generativelanguage.googleapis.com") || str_starts_with(slug, "gemini-2.5")
            || str_starts_with(slug, "gemini-3") || str_starts_with(slug, "gemini-4") || str_starts_with(slug, "o1")
            || str_starts_with(slug, "o3") || str_starts_with(slug, "o4") || str_starts_with(slug, "gpt-5")
            || str_starts_with(slug, "gpt-6") || str_starts_with(slug, "grok-3-mini") || str_starts_with(slug, "grok-4")
            || str_starts_with(slug, "qwen3") || str_starts_with(slug, "qwen4") {
          if off && contains_ci(host, "generativelanguage.googleapis.com") {
            obj([])
          } else {
            obj([("reasoning_effort", jstrv(e))])
          }
        } else {
          obj([])
        }
      }
    }
    _ => obj([])
  }
}
fn slug_matches_glm5x(slug : String) -> Bool {
  // glm-5.3 and later always think
  if !str_starts_with(slug, "glm-5.") {
    return false
  }
  let rest = slug.unsafe_substring(start=6, end=slug.length())
  if rest.length() == 0 {
    return false
  }
  let first = rest.at(0)
  if first >= 51 && first <= 54 {
    // glm-5.[3-9]
    return true
  }
  if first == 46 {
    return false
  }
  (first >= 48 && first <= 57) || (first >= 97 && first <= 122)
}

///|
pub fn mistral_id(raw : String, mapping : Map[String, String]) -> (String, Map[String, String]) {
  match mapping.get(raw) {
    Some(s) => (s, mapping)
    None => {
      let clean = keep_alnum(raw)
      let digest = sha256_hex(@utf8.encode(raw))
      let mut cand = if clean.length() >= 9 { clean.unsafe_substring(start=0, end=9) } else { clean + digest }
      cand = if cand.length() > 9 { cand.unsafe_substring(start=0, end=9) } else { cand }
      if cand.length() == 0 {
        cand = "call00001"
      }
      let mut used : Array[String] = []
      for v in mapping_values(mapping) {
        used.push(v)
      }
      while contains_str(used, cand) {
        cand = sha256_hex(@utf8.encode(cand + "x")).unsafe_substring(start=0, end=9)
      }
      let mut m2 : Map[String, String] = Map([])
      for k in mapping.keys() {
        m2[k] = match mapping.get(k) {
          Some(v) => v
          None => ""
        }
      }
      m2[raw]  = cand
      (cand, m2)
    }
  }
}
fn keep_alnum(s : String) -> String {
  let mut out = ""
  for ch in s {
    let code = ch.to_int()
    if (code >= 48 && code <= 57) || (code >= 65 && code <= 90) || (code >= 97 && code <= 122) {
      out = out + s.at_index_of(ch, out.length())
    }
  }
  out
}
fn mapping_values(m : Map[String, String]) -> Array[String] {
  let out : Array[String] = []
  for k in m.keys() {
    match m.get(k) {
      Some(v) => out.push(v)
      None => ()
    }
  }
  out
}

///|
pub fn chat_user(parts : Array[Json]) -> Json {
  let mut all_text = true
  for p in parts {
    match p {
      Json::Object(fields) => match fields.get("type") {
        Some(Json::String(t)) => if t != "input_text" { all_text = false }
        _ => all_text = false
      }
      _ => all_text = false
    }
  }
  if all_text {
    let mut content = ""
    for p in parts {
      match p {
        Json::Object(fields) => match fields.get("text") {
          Some(Json::String(s)) => content = content + s
          _ => ()
        }
        _ => ()
      }
    }
    return obj([("role", jstrv("user")), ("content", jstrv(content))])
  }
  let content : Array[Json] = []
  for p in parts {
    match p {
      Json::Object(fields) => match fields.get("type") {
        Some(Json::String("input_image")) => {
          let img = match fields.get("image_url") {
            Some(Json::String(s)) => s
            _ => ""
          }
          content.push(obj([("type", jstrv("image_url")), ("image_url", obj([("url", jstrv(img))]))]))
        }
        _ => match fields.get("text") {
          Some(Json::String(s)) => content.push(obj([("type", jstrv("text")), ("text", jstrv(s))]))
          _ => ()
        }
      }
      _ => ()
    }
  }
  obj([("role", jstrv("user")), ("content", jarr(content))])
}

///|
pub fn chat_note(text : String) -> Json {
  obj([("role", jstrv("user")), ("content", jstrv(text))])
}

///|
pub fn chat_add_note(agent : Agent, text : String) -> Unit {
  agent.items.val.push(chat_note(text))
}

///|
pub fn chat_tool_result(call_id : String, output : String) -> Json {
  obj([("role", jstrv("tool")), ("tool_call_id", Json::Json(call_id)), ("content", jstrv(output))])
}

///|
pub fn chat_pair_calls(items : Array[Json], text : String) -> (Array[Json], Int32) {
  let missing = chat_open_calls(items)
  let mut new_items : Array[Json] = []
  let mut added = 0
  let mut i = 0
  // rebuild with insertions
  let rebuilt : Array[Json] = []
  i  = 0
  while i < items.length() {
    let item = items[i]
    let new : Array[Json] = []
    match item {
      Json::Object(fields) => match fields.get("role") {
        Some(Json::String("assistant")) => match fields.get("tool_calls") {
          Some(Json::Array(tcs)) => {
            for tc in tcs {
              match tc {
                Json::Object(f) => match f.get("id") {
                  Some(Json::String(id)) => if contains_str(missing, id) {
                    new.push(obj([("role", jstrv("tool")), ("tool_call_id", Json::Json(id)), ("content", jstrv(text))]))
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
    for v = 0; v < new.length(); v = v + 1 {
      added = added + 1
    }
    rebuilt.push(item)
    for n in new {
      rebuilt.push(n)
    }
    i = i + 1
  }
  (rebuilt, added)
}

///|
pub fn chat_digest(resp : Json, keep_reasoning : Bool) -> (Array[Json], Array[Json], String) {
  let msg = match resp {
    Json::Object(fields) => match fields.get("output") {
      Some(Json::Object(o)) => o
      _ => Map([])
    }
    _ => Map([])
  }
  let msg_out = match msg {
    Json::Object(fields)  => fields
    _ => Map([])
  }
  let calls : Array[Json] = []
  match msg_out.get("tool_calls") {
    Some(Json::Array(tcs)) => {
      for c in tcs {
        match c {
          Json::Object(f) => {
            let fn_obj = match f.get("function") {
              Some(Json::Object(fnf)) => fnf
              _ => Map([])
            }
            let name = match fn_obj.get("name") {
              Some(Json::String(s)) => Json::Json(s)
              _ => jnullv()
            }
            let arguments = match fn_obj.get("arguments") {
              Some(Json::String(s)) => s
              _ => "{}"
            }
            calls.push(obj([
              ("call_id", json_option(f.get("id")))
              ("name", name)
              ("arguments", jstrv(arguments))
            ]))
          }
          _ => ()
        }
      }
    }
    _ => ()
  }
  ([jobj(msg_out)], calls, text_of_parts(msg_out.get("content")))
}

///|
pub fn chat_open_calls(items : Array[Json]) -> Array[String] {
  let answered : Array[String] = []
  for i in items {
    match i {
      Json::Object(fields) => match fields.get("role") {
        Some(Json::String("tool")) => match fields.get("tool_call_id") {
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
      Json::Object(fields) => match fields.get("role") {
        Some(Json::String("assistant")) => match fields.get("tool_calls") {
          Some(Json::Array(tcs)) => {
            for c in tcs {
              match c {
                Json::Object(f) => match f.get("id") {
                  Some(Json::String(id)) => if !contains_str(answered, id) {
                    out.push(id)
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
pub fn chat_strip_images(items : Array[Json]) -> Int32 {
  let mut removed = 0
  for idx = 0; idx < items.length(); idx = idx + 1 {
    match items[idx] {
      Json::Object(fields) => match fields.get("content") {
        Some(Json::Array(content)) => {
          let mut new_content : Array[Json] = []
          for part in content {
            match part {
              Json::Object(pf) => match pf.get("type") {
                Some(Json::String(t)) => {
                  if t == "image_url" || t == "input_image" || t == "image" {
                    removed  = removed + 1
                    new_content.push(obj([("type", jstrv("text")), ("text", jstrv(IMAGE_REMOVED))]))
                  } else {
                    new_content.push(part)
                  }
                }
                _ => new_content.push(part)
              }
              _ => new_content.push(part)
            }
          }
          items[idx] = set_obj_key(items[idx], "content", jarr(new_content))
        }
        _ => ()
      }
      _ => ()
    }
  }
  removed
}
fn mset_obj_key(item : Map[String, Json], key : String, value : Json) -> Json {
  let out : Map[String, Json] = Map([])
  for k in item.keys() {
    out[k] = item[k]
  }
  out[key] = value
  jobj(out)
}

fn set_obj_key(item : Json, key : String, value : Json) -> Json {
  match item {
    Json::Object(fields) => {
      let mut out : Map[String, Json] = Map([])
      for k in fields.keys() {
        out[k] = if k == key { value } else { fields[k] }
      }
      jobj(out)
    }
    _ => item
  }
}

///|
pub fn chat_strip_reasoning(items : Array[Json]) -> (Array[Json], Int32) {
  let mut removed = 0
  let out : Array[Json] = []
  for idx = 0; idx < items.length(); idx = idx + 1 {
    let item = items[idx]
    match item {
      Json::Object(fields) => {
        let mut f2 : Map[String, Json] = Map([])
        for k in fields.keys() {
          f2[k] = fields[k]
        }
        for key in ["reasoning_content", "reasoning", "reasoning_details"] {
          match f2.get(key) {
            Some(_) => {
              removed  = removed + 1
              let mut f3 : Map[String, Json] = Map([])
              for k in f2.keys() {
                if k != key {
                  f3[k] = f2[k]
                }
              }
              f2 = f3
            }
            None => ()
          }
        }
        out.push(jobj(f2))
      }
      _ => out.push(item)
    }
  }
  (out, removed)
}

///|
pub fn chat_tools(specs : Array[Json]) -> Array[Json] {
  let out : Array[Json] = []
  for t in specs {
    match t {
      Json::Object(fields) => {
        out.push(obj([
          ("type", jstrv("function"))
          ("function", obj([
            ("name", json_option(fields.get("name")))
            ("description", json_option(fields.get("description")))
            ("parameters", json_option(fields.get("parameters")))
          ]))
        ]))
      }
      _ => ()
    }
  }
  out
}

///|
pub fn chat_usage(u : Json?) -> Json {
  let u = match u {
    Some(v) => v
    None => jnullv()
  }
  let details = match u {
    Json::Object(fields) => match fields.get("prompt_tokens_details") {
      Some(Json::Object(d)) => d
      _ => Map([])
    }
    _ => Map([])
  }
  let cached = match details.get("cached_tokens") {
    Some(Json::Number(d, ..)) => d.to_int()
    _ => match u {
      Json::Object(fields) => match fields.get("prompt_cache_hit_tokens") {
        Some(Json::Number(d, ..)) => d.to_int()
        _ => 0
      }
      _ => 0
    }
  }
  let written = match details.get("cache_write_tokens") {
    Some(Json::Number(d, ..)) => d.to_int()
    _ => 0
  }
  let input = match u {
    Json::Object(fields) => match fields.get("prompt_tokens") {
      Some(Json::Number(d, ..)) => d.to_int()
      _ => 0
    }
    _ => 0
  }
  let output = match u {
    Json::Object(fields) => match fields.get("completion_tokens") {
      Some(Json::Number(d, ..)) => d.to_int()
      _ => 0
    }
    _ => 0
  }
  let completion_details = match u {
    Json::Object(fields) => match fields.get("completion_tokens_details") {
      Some(Json::Object(d)) => d
      _ => Map([])
    }
    _ => Map([])
  }
  let reasoning = match completion_details.get("reasoning_tokens") {
    Some(Json::Number(d, ..)) => d.to_int()
    _ => 0
  }
  let mut out = obj([
    ("input_tokens", jnum(int_to_d(input)))
    ("input_tokens_details", obj([
      ("cached_tokens", jnum(int_to_d(cached)))
      ("cache_write_tokens", jnum(int_to_d(written)))
    ]))
    ("output_tokens", jnum(int_to_d(output)))
    ("output_tokens_details", obj([("reasoning_tokens", jnum(int_to_d(reasoning)))]))
  ])
  match u {
    Json::Object(fields) => match fields.get("cost") {
      Some(Json::Number(d, ..)) => out = set_obj_key(out, "cost_usd", jnum(d))
      _ => ()
    }
    _ => ()
  }
  out
}

///|
pub fn chat_from_json(data : Json) -> Json {
  let choice = match data {
    Json::Object(fields) => match fields.get("choices") {
      Some(Json::Array(items)) => if items.length() > 0 {
        match items[0] {
          Json::Object(c)  => c
          _ => Map([])
        }
      } else { Map([]) }
      _ => Map([])
    }
    _ => Map([])
  }
  let msg = match choice.get("message") {
    Some(Json::Object(m)) => m
    _ => Map([])
  }
  let mut out = obj([("role", jstrv("assistant")), ("content", text_of_parts(msg.get("content")))])
  match msg.get("tool_calls") {
    Some(Json::Array(_)) => out = set_obj_key(out, "tool_calls", json_option(msg.get("tool_calls")))
    _ => ()
  }
  let has_reasoning = match msg.get("reasoning_content") {
    Some(Json::String(s)) => s.length() > 0
    Some(Json::Array(_)) => true
    _ => match msg.get("reasoning") {
      Some(Json::String(s)) => s.length() > 0
      Some(Json::Array(_)) => true
      _ => false
    }
  }
  if has_reasoning {
    let v = match msg.get("reasoning_content") {
      Some(x) => x
      _ => json_option(msg.get("reasoning"))
    }
    out = set_obj_key(out, "reasoning_content", v)
  }
  match msg.get("reasoning_details") {
    Some(Json::Array(_)) => out = set_obj_key(out, "reasoning_details", json_option(msg.get("reasoning_details")))
    _ => ()
  }
  let finish = match choice.get("finish_reason") {
    Some(Json::String(s)) => s
    _ => ""
  }
  let status = if finish == "length" { "incomplete" } else { "completed" }
  let incomplete = if finish == "length" { obj([("reason", jstrv("length"))]) } else { jnullv() }
  let refusal = if match msg.get("refusal") {
    Some(x) => x is not None
    None => false
  } || finish == "content_filter" {
    obj([("type", jstrv("refusal"))])
  } else {
    jnullv()
  }
  obj([
    ("output", out)
    ("usage", chat_usage(json_option(data_fields(data).get("usage"))))
    ("model", json_option(data_fields(data).get("model")))
    ("status", jstrv(status))
    ("refusal", refusal)
    ("incomplete_details", incomplete)
  ])
}
fn data_fields(d : Json) -> Map[String, Json] {
  match d {
    Json::Object(fields)  => fields
    _ => Map([])
  }
}

///|
/// Assemble a streamed Chat Completions call into the normalized response.
pub fn chat_read_stream(lines : Array[String], agent : Agent) -> Json {
  let mut content = ""
  let mut reasoning = ""
  let mut model : String? = None
  let mut finish : String? = None
  let mut usage = jnullv()
  let mut calls : Map[Int32, Json] = Map([])
  let mut done = false
  let mut started_reasoning = false
  let mut refused = false
  let mut reasoning_details : Array[Json] = []
  for (_event, data) in iter_sse(lines) {
    if data.trim() == "[DONE]" {
      done  = true
      break
    }
    let chunk = match parse(data.to_string_view()) {
      Some(v) => v
      None => continue
    }
    match chunk {
      Json::Object(fields) => {
        match fields.get("error") {
          Some(Json::Null) => ()
          Some(err) => {
            let (code, _) = error_of(err)
            raise StreamFailure(code, jobj([("error", err)]).stringify(), None)
          }
          None => ()
        }
        match fields.get("model") {
          Some(Json::String(s)) => model = Some(s)
          _ => ()
        }
        match fields.get("usage") {
          Some(u) => usage = u
          None => ()
        }
        match fields.get("choices") {
          Some(Json::Array(choices)) => {
            for choice in choices {
              match choice {
                Json::Object(cf) => {
                  let delta = match cf.get("delta") {
                    Some(Json::Object(d)) => d
                    _ => Map([])
                  }
                  match delta.get("refusal") {
                    Some(Json::Null) => ()
                    Some(_) => refused = true
                    None => ()
                  }
                  match delta.get("reasoning_details") {
                    Some(Json::Array(items)) => merge_stream_list(reasoning_details, items)
                    _ => ()
                  }
                  let piece = match delta.get("reasoning_content") {
                    Some(Json::String(s)) => Some(s)
                    _ => match delta.get("reasoning") {
                      Some(Json::String(s)) => Some(s)
                      _ => None
                    }
                  }
                  match piece {
                    Some(s) => {
                      if !started_reasoning {
                        started_reasoning  = true
                        Agent::on_stream(agent, "response.reasoning_summary_part.added", jnullv())
                      }
                      reasoning  = reasoning + s
                      Agent::on_stream(agent, "response.reasoning_summary_text.delta", obj([("delta", jstrv(s))]))
                    }
                    None => ()
                  }
                  match delta.get("content") {
                    Some(Json::String(s)) => {
                      content  = content + s
                      Agent::on_stream(agent, "response.output_text.delta", obj([("delta", jstrv(s))]))
                    }
                    _ => ()
                  }
                  match delta.get("tool_calls") {
                    Some(Json::Array(tcs)) => {
                      for tc in tcs {
                        match tc {
                          Json::Object(tf) => {
                            let index = match tf.get("index") {
                              Some(Json::Number(d, ..)) => d.to_int()
                              _ => calls_len(calls)
                            }
                            let mut slot : Map[String, Json] = Map([])
                            match calls.get(index) {
                              Some(Json::Object(sf)) => {
                                for k in sf.keys() {
                                  slot[k] = sf[k]
                                }
                              }
                              _ => {
                                slot["id"] = jnullv()
                                slot["type"] = jstrv("function")
                                slot["function"] = obj([("name", jstrv("")), ("arguments", jstrv(""))])
                              }
                            }
                            match tf.get("id") {
                              Some(Json::String(s)) => slot["id"] = Json::Json(s)
                              _ => ()
                            }
                            let fn_obj = match tf.get("function") {
                              Some(Json::Object(ff)) => ff
                              _ => Map([])
                            }
                            let cur_fn = match slot.get("function") {
                              Some(Json::Object(ff)) => ff
                              _ => Map([])
                            }
                            let mut fn2 : Map[String, Json] = Map([])
                            for k in cur_fn.keys() {
                              fn2[k] = cur_fn[k]
                            }
                            match fn_obj.get("name") {
                              Some(Json::String(s)) => fn2["name"] = jstrv(s + cur_fn_text(cur_fn, "name"))
                              _ => fn2["name"] = match cur_fn.get("name") {
                                Some(Json::String(s)) => jstrv(s)
                                _ => jstrv("")
                              }
                            }
                            match fn_obj.get("arguments") {
                              Some(Json::String(s)) => fn2["arguments"] = jstrv(s + cur_fn_text(cur_fn, "arguments"))
                              _ => fn2["arguments"] = match cur_fn.get("arguments") {
                                Some(Json::String(s)) => jstrv(s)
                                _ => jstrv("")
                              }
                            }
                            slot["function"] = jobj(fn2)
                            for k in tf.keys() {
                              if k != "index" && k != "id" && k != "type" && k != "function" {
                                match tf.get(k) {
                                  Some(Json::Null) => ()
                                  Some(v) => match slot.get(k) {
                                    Some(Json::Object(cur)) => match v {
                                      Json::Object(add) => {
                                        let mut merged : Map[String, Json] = Map([])
                                        for kk in cur.keys() {
                                          merged[kk] = cur[kk]
                                        }
                                        for kk in add.keys() {
                                          merged[kk] = add[kk]
                                        }
                                        slot[k] = jobj(merged)
                                      }
                                      _ => slot[k] = v
                                    }
                                    None => slot[k] = v
                                  }
                                  None => ()
                                }
                              }
                            }
                            calls[index] = jobj(slot)
                          }
                          _ => ()
                        }
                      }
                    }
                    _ => ()
                  }
                  match cf.get("finish_reason") {
                    Some(Json::String(s)) => finish = Some(s)
                    _ => ()
                  }
                }
                _ => ()
              }
            }
          }
          _ => ()
        }
      }
      _ => ()
    }
  }
  if !done && finish is None {
    raise StreamInterrupted("the stream ended before its final chunk")
  }
  if started_reasoning {
    Agent::on_stream(agent, "response.reasoning_summary_part.done", jnullv())
  }
  Agent::on_stream(agent, "response.output_item.done", jnullv())
  Agent::on_stream(agent, "response.completed", jnullv())
  let msg = obj([("role", jstrv("assistant")), ("content", jstrv(content))])
  if calls_len(calls) > 0 {
    let indices : Array[Int32] = calls_keys(calls)
    sort_ints(indices)
    let tool_calls : Array[Json] = []
    let mut n = 0
    for idx in indices {
      let c = match calls.get(idx) {
        Some(Json::Object(o)) => o
        _ => Map([])
      }
      let id = match c.get("id") {
        Some(Json::String(s)) => s
        _ => "call_" + n.to_string()
      }
      let mut cc : Map[String, Json] = Map([])
      for k in c.keys() {
        cc[k] = c[k]
      }
      cc["id"] = Json::Json(id)
      tool_calls.push(jobj(cc))
      n = n + 1
    }
    msg = set_obj_key(msg, "tool_calls", jarr(tool_calls))
  }
  if reasoning.length() > 0 {
    msg = set_obj_key(msg, "reasoning_content", jstrv(reasoning))
  }
  if reasoning_details.length() > 0 {
    msg = set_obj_key(msg, "reasoning_details", jarr(reasoning_details))
  }
  let status = match finish {
    Some(Json::String(s)) => s
    _ => ""
  }
  obj([
    ("output", msg)
    ("usage", chat_usage(usage_option(usage)))
    ("model", json_option(model))
    ("status", jstrv(if status == "length" { "incomplete" } else { "completed" }))
    ("refusal", if refused || status == "content_filter" { obj([("type", jstrv("refusal"))]) } else { jnullv() })
    ("incomplete_details", if status == "length" { obj([("reason", jstrv("length"))]) } else { jnullv() })
  ])
}
fn calls_len(m : Map[Int32, Json]) -> Int32 {
  let mut n = 0
  for _ in m.keys() {
    n = n + 1
  }
  n
}
fn calls_keys(m : Map[Int32, Json]) -> Array[Int32] {
  let out : Array[Int32] = []
  for k in m.keys() {
    out.push(k)
  }
  out
}
fn sort_ints(items : Array[Int32]) -> Unit {
  let mut i = 1
  while i < items.length() {
    let key = items[i]
    let mut j = i - 1
    while j >= 0 && items[j] > key {
      items[j + 1] = items[j]
      j = j - 1
    }
    items[j + 1]  = key
    i = i + 1
  }
}
fn cur_fn_text(fn_obj : Map[String, Json], key : String) -> String {
  match fn_obj.get(key) {
    Some(Json::String(s)) => s
    _ => ""
  }
}
fn usage_option(u : Json) -> Json? {
  match u {
    Json::Null  => None
    other => Some(other)
  }
}

///|
/// Accumulate streamed indexed dicts (such as OpenRouter reasoning_details).
pub fn merge_stream_list(acc : Array[Json], incoming : Array[Json]) -> Unit {
  for item in incoming {
    match item {
      Json::Object(fields) => {
        let idx = match fields.get("index") {
          Some(Json::Number(d, ..)) => Some(d.to_int())
          _ => None
        }
        match idx {
          Some(i) => {
            if i >= 0 && i < acc.length() {
              match acc[i] {
                Json::Object(cur) => {
                  if cur.get("type") == fields.get("type") {
                    let mut merged : Map[String, Json] = Map([])
                    for k in cur.keys() {
                      merged[k] = cur[k]
                    }
                    for k in fields.keys() {
                      match fields.get(k) {
                        Some(Json::String(s)) => match k {
                          "text" | "summary" | "data" | "signature" => {
                            merged[k] = jstrv(text_of(cur.get(k)) + s)
                          }
                          _ => merged[k] = fields[k]
                        }
                        Some(Json::Null) => ()
                        Some(v) => merged[k] = v
                        None => ()
                      }
                    }
                    acc[i] = jobj(merged)
                  }
                }
                _ => acc.push(item)
              }
            } else {
              acc.push(item)
            }
          }
          None => acc.push(item)
        }
      }
      _ => ()
    }
  }
}

///|
/// OpenRouter forwards Anthropic cache_control breakpoints on anthropic/* models.
pub fn chat_mark_anthropic_cache(messages : Array[Json]) -> Array[Json] {
  let mut out : Array[Json] = []
  for m in messages {
    out.push(m)
  }
  let targets : Array[Int32] = [0]
  if out.length() > 1 {
    targets.push(out.length() - 1)
  }
  for idx in targets {
    match out[idx] {
      Json::Object(fields) => match fields.get("content") {
        Some(Json::String(s)) => {
          if s.length() > 0 {
            out[idx] = set_obj_key(out[idx], "content", jarr([obj([
              ("type", jstrv("text"))
              ("text", jstrv(s))
              ("cache_control", obj([("type", jstrv("ephemeral"))]))
            ])]))
          }
        }
        Some(Json::Array(c)) => {
          if c.length() > 0 {
            match c[c.length() - 1] {
              Json::Object(last) => match last.get("cache_control") {
                Some(_) => ()
                None => {
                  let mut blocks : Array[Json] = []
                  for i = 0; i < c.length(); i = i + 1 {
                    if i == c.length() - 1 {
                      blocks.push(set_obj_key(c[i], "cache_control", obj([("type", jstrv("ephemeral"))])))
                    } else {
                      blocks.push(c[i])
                    }
                  }
                  out[idx] = set_obj_key(out[idx], "content", jarr(blocks))
                }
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
  out
}

///|
/// The Chat Completions request body.
pub fn chat_body(agent : Agent) -> Json {
  let cfg = agent.cfg_of()
  let (host, raw, slug) = chat_target(json_option(jget(cfg, "api_base")), json_option(jget(cfg, "model")))
  let (send_reasoning, fill_empty) = chat_sends_reasoning(jget(cfg, "send_reasoning"), host, slug, agent.items.val)
  let mistral = host_ends(host, "mistral.ai") || slug_starts_with_any(slug, mistral_models)
  let mut id_map : Map[String, String] = Map([])
  let mut messages : Array[Json] = [obj([("role", jstrv("system")), ("content", jstrv(agent.prompt_of()))])]
  let items = normalize_parts(agent.items.val)
  for it in items {
    match it {
      Json::Object(fields) => {
        let role = match fields.get("role") {
          Some(Json::String(s)) => s
          _ => ""
        }
        match role {
          "assistant" => {
            let m = if send_reasoning { fields } else { without_keys(fields, ["reasoning_content", "reasoning", "reasoning_details"]) }
            let has_reasoning = match m.get("reasoning_content") {
              Some(Json::String(s)) => s.length() > 0
              Some(Json::Array(_)) => true
              _ => match m.get("reasoning") {
                Some(Json::String(s)) => s.length() > 0
                Some(Json::Array(_)) => true
                _ => match m.get("reasoning_details") {
                  Some(Json::Array(_)) => true
                  _ => false
                }
              }
            }
            let has_content = match fields.get("content") {
              Some(Json::String(s)) => s.length() > 0
              Some(Json::Array(a)) => a.length() > 0
              _ => false
            }
            let has_tool_calls = match fields.get("tool_calls") {
              Some(Json::Array(a)) => a.length() > 0
              _ => false
            }
            if !has_content && !has_tool_calls && !(send_reasoning && has_reasoning) {
              continue
            }
            let mut m2 : Map[String, Json] = Map([])
            for k in m.keys() {
              m2[k] = m[k]
            }
            if m.get("content") is None {
              m2["content"] = jstrv("")
            }
            if send_reasoning && fill_empty && has_tool_calls {
              match m.get("reasoning_content") {
                None => match m.get("reasoning") {
                  Some(Json::String(s)) => m2["reasoning_content"] = jstrv(s)
                  _ => ()
                }
                _ => ()
              }
            }
            if mistral && has_tool_calls {
              let mut tcs : Array[Json] = []
              match m.get("tool_calls") {
                Some(Json::Array(tcs0)) => {
                  for tc in tcs0 {
                    match tc {
                      Json::Object(tf) => {
                        let (id, m3) = mistral_id(match tf.get("id") {
                          Some(Json::String(s)) => s
                          _ => ""
                        }, id_map)
                        id_map  = m3
                        let mut tf2 : Map[String, Json] = Map([])
                        for k in tf.keys() {
                          tf2[k] = if k == "id" { Json::Json(id) } else { tf[k] }
                        }
                        tcs.push(jobj(tf2))
                      }
                      _ => tcs.push(tc)
                    }
                  }
                }
                _ => ()
              }
              m2["tool_calls"] = jarr(tcs)
            }
            messages.push(jobj(m2))
          }
          "tool" => {
            if mistral {
              let (id, m3) = mistral_id(match fields.get("tool_call_id") {
                Some(Json::String(s)) => s
                _ => ""
              }, id_map)
              id_map  = m3
              let mut f2 : Map[String, Json] = Map([])
              for k in fields.keys() {
                f2[k] = if k == "tool_call_id" { Json::Json(id) } else { fields[k] }
              }
              messages.push(jobj(f2))
            } else {
              let content = match fields.get("content") {
                Some(Json::String(s)) => jstrv(s)
                other => jstrv(text_of(other))
              }
              messages.push(set_obj_key(fields, "content", content))
            }
          }
          _ => {
            if mistral && role == "user" && messages.length() > 0 {
              match messages[messages.length() - 1] {
                Json::Object(last) => match last.get("role") {
                  Some(Json::String("tool")) => messages.push(obj([("role", jstrv("assistant")), ("content", jstrv("Done."))]))
                  _ => ()
                }
                _ => ()
              }
            }
            messages.push(it)
          }
        }
      }
      _ => ()
    }
  }
  if contains_ci(host, "openrouter.ai") && (contains_ci(raw, "anthropic/") || str_starts_with(slug, "claude-")) {
    messages = chat_mark_anthropic_cache(messages)
  }
  let mut pairs : Array[(String, Json)] = [
    ("model", jstrv(deployment(str_of_json(jgetv(cfg, "model")), jget(cfg, "accounts"))))
    ("messages", jarr(messages))
    ("stream", if bool_of_cfg(cfg, "stream", true) { jboolv(true) } else { jboolv(false) })
  ]
  pairs.push(("tools", jarr(chat_tools(agent.tools_json_items()))))
  if bool_of_cfg(cfg, "stream", true) {
    pairs.push(("stream_options", obj([("include_usage", jboolv(true))])))
  }
  match jget(cfg, "max_output_tokens") {
    Some(Json::Number(d, ..)) => {
      let key = if str_starts_with(slug, "o1") || str_starts_with(slug, "o3") || str_starts_with(slug, "o4")
          || str_starts_with(slug, "gpt-5") || str_starts_with(slug, "gpt-6") {
        "max_completion_tokens"
      } else {
        "max_tokens"
      }
      pairs.push((key, jnum(d)))
    }
    _ => ()
  }
  let effort = chat_effort(jget(cfg, "reasoning_effort"), host, slug)
  match effort {
    Json::Object(fields) => {
      for k in fields.keys() {
        pairs.push((k, fields[k]))
      }
    }
    _ => ()
  }
  match jget(cfg, "request_extra") {
    Some(Json::Object(extra)) => {
      for k in extra.keys() {
        pairs.push((k, extra[k]))
      }
    }
    _ => ()
  }
  obj(pairs)
}
fn without_keys(fields : Map[String, Json], keys : Array[String]) -> Map[String, Json] {
  let out : Map[String, Json] = Map([])
  for k in fields.keys() {
    let mut drop = false
    for d in keys {
      if d == k {
        drop = true
      }
    }
    if !drop {
      out[k] = fields[k]
    }
  }
  out
}
fn slug_starts_with_any(slug : String, prefixes : Array[String]) -> Bool {
  for p in prefixes {
    if str_starts_with(slug, p) {
      return true
    }
  }
  false
}

///|
/// Repair known content-part wrappers on send; the editable transcript keeps the original attachments.
pub fn normalize_parts(items : Array[Json]) -> Array[Json] {
  let out : Array[Json] = []
  for it in items {
    match it {
      Json::Object(fields) => match fields.get("content") {
        Some(Json::Array(blocks)) => {
          let mut new_blocks : Array[Json] = []
          for b in blocks {
            new_blocks.push(part_of(b))
          }
          out.push(set_obj_key(it, "content", jarr(new_blocks)))
        }
        _ => out.push(it)
      }
      _ => out.push(it)
    }
  }
  out
}
fn part_of(block : Json) -> Json {
  match block {
    Json::Object(fields) => {
      let kind = match fields.get("type") {
        Some(Json::String(s)) => s
        _ => ""
      }
      let cache = match fields.get("cache_control") {
        Some(v) => obj([("cache_control", v)])
        None => obj([])
      }
      if kind == "input_text" || kind == "output_text" {
        match fields.get("text") {
          Some(Json::String(_)) => merge_objects(obj([("type", jstrv("text")), ("text", json_option(fields.get("text")))]), cache)
          _ => block
        }
      } else if kind == "image_url" || kind == "input_image" || kind == "image" {
        match anthropic_valid_image_source(fields.get("source")) {
          true => block
          _ => {
            let detail = match fields.get("detail") {
              Some(Json::String(s)) => s
              _ => ""
            }
            match fields.get("image_url") {
              Some(Json::String(s)) => {
                if s.length() > 0 {
                  let mut url = obj([("url", jstrv(s))])
                  if detail == "auto" || detail == "low" || detail == "high" {
                    url = set_obj_key(url, "detail", jstrv(detail))
                  }
                  merge_objects(obj([("type", jstrv("image_url")), ("image_url", url)]), cache)
                } else {
                  text_part("[harness] image not sent: missing or invalid image URL or source.", cache)
                }
              }
              _ => {
                let raw2 = dig_image_url(fields.get("image_url"))
                match raw2 {
                  Some(s) => {
                    if s.length() > 0 {
                      let mut url = obj([("url", jstrv(s))])
                      if detail == "auto" || detail == "low" || detail == "high" {
                        url = set_obj_key(url, "detail", jstrv(detail))
                      }
                      merge_objects(obj([("type", jstrv("image_url")), ("image_url", url)]), cache)
                    } else {
                      text_part("[harness] image not sent: missing or invalid image URL or source.", cache)
                    }
                  }
                  None => text_part("[harness] image not sent: missing or invalid image URL or source.", cache)
                }
              }
            }
          }
        }
      } else {
        block
      }
    }
    _ => block
  }
}
fn dig_image_url(raw : Json?) -> String? {
  match raw {
    Some(Json::String(s)) => Some(s)
    Some(Json::Object(fields)) => {
      match fields.get("url") {
        Some(Json::String(s)) => Some(s)
        _ => dig_image_url(fields.get("image_url"))
      }
    }
    _ => None
  }
}
fn text_part(text : String, cache : Json) -> Json {
  merge_objects(obj([("type", jstrv("text")), ("text", jstrv(text))]), cache)
}
fn merge_objects(a : Json, b : Json) -> Json {
  match a {
    Json::Object(fields) => match b {
      Json::Object(more) => {
        let mut out : Map[String, Json] = Map([])
        for k in fields.keys() {
          out[k] = fields[k]
        }
        for k in more.keys() {
          match out.get(k) {
            Some(Json::Object(cur)) => match more.get(k) {
              Some(Json::Object(add)) => {
                let mut merged : Map[String, Json] = Map([])
                for kk in cur.keys() {
                  merged[kk] = cur[kk]
                }
                for kk in add.keys() {
                  merged[kk] = add[kk]
                }
                out[k] = jobj(merged)
              }
              _ => out[k] = more[k]
            }
            None => out[k] = more[k]
          }
        }
        jobj(out)
      }
      _ => a
    }
    _ => a
  }
}

///|
pub fn chat_send(agent : Agent, token : String?, kind : String) -> Json {
  let cfg = agent.cfg_of()
  match jget(cfg, "api_base") {
    Some(_) => ()
    None => raise HttpError(400, "{\"error\": {\"message\": \"openai-chat needs api_base, e.g. https://openrouter.ai/api/v1\"}}", None)
  }
  let base = str_of_json(jgetv(cfg, "api_base"))
  let host = str_find_host(base)
  let mut headers = obj([("Content-Type", jstrv("application/json"))])
  match token {
    Some(t) => {
      let mut h : Map[String, Json] = Map([])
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
  if contains_ci(host, "openrouter.ai") {
    let session_id = match jget(agent.meta_of(), "session_id") {
      Some(Json::String(s)) => s
      _ => ""
    }
    let mut h : Map[String, Json] = Map([])
    for k in match headers {
      Json::Object(fields)  => fields.keys()
      _ => []
    } {
      h[k] = match headers {
        Json::Object(fields)  => fields[k]
        _ => jnullv()
      }
    }
    h["x-session-id"] = jstrv(session_id)
    headers = jobj(h)
  }
  let url = trim_right(base, "/") + "/chat/completions"
  let body = chat_body(agent)
  agent.sending(body, "messages")
  post(agent, url, headers, body, CHAT)
}
fn is_chat_complete(d : Json) -> Bool {
  match d {
    Json::Object(fields) => match fields.get("choices") {
      Some(Json::Array(items)) => {
        if items.length() == 0 {
          return false
        }
        match items[0] {
          Json::Object(c) => match c.get("message") {
            Some(Json::Object(_)) => match c.get("finish_reason") {
              Some(_) => true
              None => false
            }
            _ => false
          }
          _ => false
        }
      }
      _ => false
    }
    _ => false
  }
}
