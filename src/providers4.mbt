///|
/// Provider dispatch, tool specs and the error-parsing helpers shared with the agent.
pub enum Provider {
  Responses
  Chat
  Anthropic
}

///|
pub fn get(name : String?) -> Provider {
  match name {
    Some(n) => match n {
      CHAT => Chat
      ANTHROPIC => Anthropic
      _ => Responses
    }
    None => Responses
  }
}

///|
pub fn prov_user(agent : Agent, parts : Array[Json]) -> Json {
  match agent.provider.val {
    Responses => responses_user(parts)
    Chat => chat_user(parts)
    Anthropic => anthropic_user(parts)
  }
}

///|
pub fn prov_note(agent : Agent, text : String) -> Json {
  match agent.provider.val {
    Responses => responses_note(text)
    Chat => chat_note(text)
    Anthropic => anthropic_note(text)
  }
}

///|
pub fn prov_add_note(agent : Agent, text : String) -> Unit {
  match agent.provider.val {
    Responses => responses_add_note(agent, text)
    Chat => chat_add_note(agent, text)
    Anthropic => anthropic_add_note(agent, text)
  }
}

///|
pub fn prov_tool_result(p : Provider, call_id : String, output : String) -> Json {
  match p {
    Responses => responses_tool_result(call_id, output)
    Chat => chat_tool_result(call_id, output)
    Anthropic => anthropic_tool_result(call_id, output)
  }
}

///|
pub fn prov_digest(agent : Agent, resp : Json, keep_reasoning : Bool) -> (Array[Json], Array[Json], String) {
  match agent.provider.val {
    Responses => responses_digest(resp, keep_reasoning)
    Chat => chat_digest(resp, keep_reasoning)
    Anthropic => anthropic_digest(resp, keep_reasoning)
  }
}

///|
pub fn prov_open_calls(agent : Agent) -> Array[String] {
  match agent.provider.val {
    Responses => responses_open_calls(agent.items.val)
    Chat => chat_open_calls(agent.items.val)
    Anthropic => anthropic_open_calls(agent.items.val)
  }
}

///|
pub fn prov_pair_calls(agent : Agent, text : String) -> (Array[Json], Int32) {
  match agent.provider.val {
    Responses => responses_pair_calls(agent.items.val, text)
    Chat => chat_pair_calls(agent.items.val, text)
    Anthropic => anthropic_pair_calls(agent.items.val, text)
  }
}

///|
pub fn prov_strip_images(agent : Agent) -> Int32 {
  match agent.provider.val {
    Responses => responses_strip_images(agent.items.val)
    Chat => chat_strip_images(agent.items.val)
    Anthropic => anthropic_strip_images(agent.items.val)
  }
}

///|
pub fn prov_strip_reasoning(agent : Agent) -> (Array[Json], Int32) {
  match agent.provider.val {
    Responses => responses_strip_reasoning(agent.items.val)
    Chat => chat_strip_reasoning(agent.items.val)
    Anthropic => anthropic_strip_reasoning(agent.items.val)
  }
}

///|
pub async fn prov_send(agent : Agent, token : String?, kind : String) -> Json raise Error {
  // Swallowing the senders' HttpError/StreamFailure here turned a real failure into a Json::Null reply that the
  // turn loop counted as a 200 answer, so the reason never reached harness.log or the response frame; raise instead.
  send_inner(agent, token, kind)
}

///|
async fn send_inner(agent : Agent, token : String?, kind : String) -> Json raise Error {
  match agent.provider.val {
    Responses => responses_send(agent, token, kind)
    Chat => chat_send(agent, token, kind)
    Anthropic => anthropic_send(agent, token, kind)
  }
}

///|
pub fn prov_image_part(p : Provider) -> String {
  match p {
    Responses => "an input_image part"
    Chat => "an image_url part"
    Anthropic => "an image block"
  }
}

///|
pub fn prov_name(p : Provider) -> String {
  match p {
    Responses => RESPONSES
    Chat => CHAT
    Anthropic => ANTHROPIC
  }
}

///|
/// The variable that holds the API key of a session with this config.
pub fn key_env(cfg : Json, p : Provider) -> String? {
  match jget(cfg, "api_key_env") {
    Some(Json::String(s)) => {
      if s.length() > 0 {
        Some(s)
      } else {
        None
      }
    }
    _ => {
      let base = match p {
        Responses => "https://api.openai.com/v1"
        Chat => ""
        Anthropic => "https://api.anthropic.com"
      }
      let own = trim_right(base, "/")
      let configured = str_of_json(jgetv(cfg, "api_base"))
      if own.length() > 0 && trim_right(configured, "/") == own {
        match p {
          Responses => Some("OPENAI_API_KEY")
          Chat => Some("OPENAI_API_KEY")
          Anthropic => Some("ANTHROPIC_API_KEY")
        }
      } else {
        None
      }
    }
  }
}

///|
/// The key named *env_name*: from the environment, else the one saved under that name.
pub async fn api_key(env_name : String?) -> String? {
  match env_name {
    Some(name) => {
      if name.length() == 0 {
        None
      } else {
        match @env.get_env_var(name) {
          Some(s) => if s.length() > 0 { Some(s) } else { saved_api_key(name) }
          None => saved_api_key(name)
        }
      }
    }
    None => None
  }
}

///|
async fn saved_api_key(name : String) -> String? {
  match Store::new(None).home_key(name) {
    Some(s) => Some(s)
    None => None
  }
}

///|
pub fn tool_specs(user : String) -> Array[Json] {
  // MoonBit has no implicit string concatenation, so every continuation line keeps its own trailing operator.
  let desc = "Run a bash command (bash -lc) as " + user +
    " in the workdir from config.json. Returns combined stdout+stderr and the " +
    "exit code; the process group is killed after timeout_s seconds " +
    "(default from config.json). For a job that should keep running, start it " +
    "detached and log to a file: nohup CMD > LOG 2>&1 &  then read LOG later."
  let descParam = "Required: a clear, concise description of what this command does, in active voice " +
    "and in the person's language. Never use words like 'complex' or 'risk'; just describe what " +
    "it does. Use plain words, not internal reasoning. Do not echo the command's text, flags or " +
    "file paths: the person often reads this description without seeing the command. For simple " +
    "commands (git, npm, standard CLI tools), keep it brief (about 5-10 English words, or " +
    "similarly concise in the person's language): ls to 'List files in current directory'; git " +
    "status to 'Show working tree status'; npm install to 'Install package dependencies'. For " +
    "commands harder to parse at a glance (pipes, obscure flags, etc.), add enough context to " +
    "clarify what they do: find . -name '.tmp' -delete to 'Find and delete temporary files " +
    "recursively'."
  // obj() takes (key, value) pairs while jobj() takes a Map, so the literal form here must be obj().
  let params = obj([
    ("type", jstrv("object")),
    ("properties", obj([
      ("command", obj([("type", jstrv("string"))])),
      ("timeout_s", obj([
        ("type", jstrv("integer")),
        ("description", jstrv("seconds before the command is killed")),
      ])),
      ("description", obj([
        ("type", jstrv("string")),
        ("description", jstrv(descParam)),
      ])),
    ])),
    ("required", jarr([jstrv("command"), jstrv("description")])),
    ("additionalProperties", jboolv(false)),
  ])
  [
    obj([
      ("type", jstrv("function")),
      ("name", jstrv("bash")),
      ("description", jstrv(desc)),
      ("parameters", params),
    ])
  ]
}

///|
/// The error code inside a service's error body.
pub fn error_code(body : String) -> String? {
  match parse(body.to_string_view()) {
    Some(Json::Object(data)) => match data.get("error") {
      Some(Json::Object(err)) => match err.get("code") {
        Some(Json::String(s)) => Some(s)
        _ => match err.get("type") {
          Some(Json::String(s)) => Some(s)
          _ => None
        }
      }
      Some(Json::String(s)) => Some(s)
      _ => match data.get("code") {
        Some(Json::String(s)) => Some(s)
        _ => None
      }
    }
    Some(Json::String(s)) => Some(s)
    _ => None
  }
}

///|
/// The message inside a service's error body.
pub fn error_detail(body : String) -> String {
  let text = body.trim()
  let data = match parse(text.to_string_view()) {
    Some(Json::Array(items)) => if items.length() > 0 { items[0] } else { jnullv() }
    Some(j) => j
    None => jnullv()
  }
  match data {
    Json::Object(d) => {
      let inner = match d.get("error") {
        Some(Json::String(s)) => innermost(s)
        Some(Json::Object(e)) => {
          let keys : Array[String] = ["message", "detail", "error_description"]
          let mut found = ""
          for key in keys {
            match e.get(key) {
              Some(Json::String(s)) => {
                if s.trim().length() > 0 {
                  found = innermost(s)
                }
              }
              _ => ()
            }
          }
          if found.length() > 0 {
            found
          } else {
            match d.get("detail") {
              Some(Json::String(s)) => innermost(s)
              _ => ""
            }
          }
        }
        _ => match d.get("detail") {
          Some(Json::String(s)) => innermost(s)
          _ => ""
        }
      }
      if inner.length() > 0 {
        inner
      } else {
        strip_html(text.to_owned())
      }
    }
    _ => strip_html(text.to_owned())
  }
}

///|
fn innermost(message : String) -> String {
  let start = str_find(message, "{")
  if start >= 0 {
    let tail = message[start:].to_owned()
    match parse(tail.to_string_view()) {
      Some(Json::Object(_)) | Some(Json::Array(_)) => {
        let deeper = error_detail(tail)
        if deeper.length() > 0 && deeper[0:1] != "{" {
          return deeper
        }
      }
      _ => ()
    }
  }
  let flat = squash(message)
  flat[0:400].to_owned()
}

///|
fn strip_html(text : String) -> String {
  match extract_title(text) {
    Some(t) => t[0:200].to_owned()
    None => {
      let s = squash(text)
      if s.length() > 0 { s } else { "no details" }
    }
  }
}

///|
fn extract_title(text : String) -> String? {
  let lower = "<title>"
  let idx = str_find_ci(text, lower)
  if idx < 0 {
    return None
  }
  let rest = text[idx + lower.length():].to_owned()
  let end_idx = str_find_ci(rest, "</title>")
  if end_idx < 0 {
    return None
  }
  Some(rest[0:end_idx].trim().to_owned())
}

///|
fn str_find_ci(text : String, needle : String) -> Int32 {
  let upper = text.to_upper()
  str_find(upper, needle.to_upper())
}

///|
fn squash(text : String) -> String {
  // replace tags with spaces, then collapse whitespace
  let mut out = ""
  let mut in_tag = false
  for ch in text {
    if ch == '<' {
      in_tag = true
      out = out + " "
    } else if ch == '>' {
      in_tag = false
      out = out + " "
    } else if !in_tag {
      out = out + ch.to_string()
    }
  }
  collapse_ws(out).trim().to_owned()
}

///|
fn collapse_ws(text : String) -> String {
  let mut out = ""
  let mut prev_space = false
  for ch in text {
    if ch == ' ' || ch == '\t' || ch == '\n' || ch == '\r' {
      if !prev_space {
        out = out + " "
      }
      prev_space = true
    } else {
      out = out + ch.to_string()
      prev_space = false
    }
  }
  out
}

///|
/// Some gateways report image validation as an HTTP 200 stream with an unknown error code.
pub fn image_input_error(body : String) -> Bool {
  let has_word = ci_any(body, [
    "input_image image_url normalization error", "invalid_image", "invalid image", "image data"
  ])
  let has_invalid = contains_ci(body, "invalid_image") || contains_ci(body, "invalid image")
  let has_image_data = contains_ci(body, "image data") &&
    (contains_ci(body, "invalid") || contains_ci(body, "valid image") || contains_ci(body, "decode"))
  has_word && (has_invalid || has_image_data)
}

///|
/// The unpaired-tool-call error patterns of the three APIs.
pub fn unpaired_error(body : String) -> Bool {
  ci_any(body, [
    "tool_use ids were found without tool_result blocks",
    "No tool output found for function call",
    "must be followed by tool messages responding to each",
    "number of function response parts",
    "not the same number of function calls and responses"
  ])
}
