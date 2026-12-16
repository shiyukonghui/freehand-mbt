///|
/// Python-compatible JSON/text helpers and error predicates shared by the runtime.

pub fn char_len(s : String) -> Int32 {
  // Python len() counts Unicode code points; MoonBit String.length() counts code units in this toolchain.
  let mut n = 0
  for _ch in s {
    n = n + 1
  }
  n
}

fn json_str_literal(s : String) -> String {
  jstrv(s).stringify()
}

fn json_key_literal(s : String) -> String {
  json_str_literal(s)
}

fn json_scalar_python(v : Json) -> String {
  match v {
    Json::String(s) => json_str_literal(s)
    Json::Number(_) | Json::True | Json::False | Json::Null => v.stringify()
    _ => v.stringify()
  }
}

/// Python json.dumps(value, ensure_ascii=False) default separators (", ", ": "), optionally sort_keys.
pub fn json_python_default(v : Json, sort_keys : Bool) -> String {
  match v {
    Json::Array(items) => {
      let parts : Array[String] = []
      for it in items {
        parts.push(json_python_default(it, sort_keys))
      }
      "[" + join_strings(parts, ", ") + "]"
    }
    Json::Object(fields) => {
      let keys : Array[String] = []
      for k in fields.keys() {
        keys.push(k)
      }
      if sort_keys {
        sort_strings(keys)
      }
      let parts : Array[String] = []
      for k in keys {
        match fields.get(k) {
          Some(val) => parts.push(json_key_literal(k) + ": " + json_python_default(val, sort_keys))
          None => ()
        }
      }
      "{" + join_strings(parts, ", ") + "}"
    }
    _ => json_scalar_python(v)
  }
}

/// Python json.dumps(value, ensure_ascii=False, separators=(",", ":")).
pub fn json_compact(v : Json) -> String {
  v.stringify()
}

/// Python json.dumps(value, indent=1, ensure_ascii=False) + trailing newline handled by callers.
pub fn json_indent1(v : Json) -> String {
  match v {
    Json::Array(items) => {
      if items.length() == 0 {
        "[]"
      } else {
        let parts : Array[String] = []
        for it in items {
          parts.push(" " + json_indent1(it).replace_all(old="\n", new="\n "))
        }
        "[\n" + join_strings(parts, ",\n") + "\n]"
      }
    }
    Json::Object(fields) => {
      let keys : Array[String] = []
      for k in fields.keys() {
        keys.push(k)
      }
      if keys.length() == 0 {
        "{}"
      } else {
        let parts : Array[String] = []
        for k in keys {
          match fields.get(k) {
            Some(val) => parts.push(json_key_literal(k) + ": " + json_indent1(val).replace_all(old="\n", new="\n "))
            None => ()
          }
        }
        "{\n" + " " + join_strings(parts, ",\n ") + "\n}"
      }
    }
    _ => json_scalar_python(v)
  }
}

fn join_strings(items : Array[String], sep : String) -> String {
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

fn sort_strings(items : Array[String]) -> Unit {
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

pub fn utf8_decode_lossy(bytes : Bytes) -> String {
  @utf8.decode_lossy(bytes)
}

let uid_counter : Ref[Int32] = { val: 0 }

pub fn uuid4_hex() -> String {
  uid_counter.val = uid_counter.val + 1
  let seed = now_ms().to_string() + ":" + uid_counter.val.to_string() + ":" + @env.get_env_var("RANDOM").unwrap_or("")
  let h = sha256_hex(@utf8.encode(seed))
  let mut out = ""
  // RFC 4122 v4 variant shapes are not required by the API; 32 lowercase hex is what uuid4().hex gives.
  for i = 0; i < 32; i = i + 1 {
    out = out + h.unsafe_substring(start=i, end=i + 1)
  }
  out
}

pub fn uuid_dashed(hex : String) -> String {
  if hex.length() != 32 {
    return hex
  }
  hex.unsafe_substring(start=0, end=8) + "-" +
    hex.unsafe_substring(start=8, end=12) + "-" +
    hex.unsafe_substring(start=12, end=16) + "-" +
    hex.unsafe_substring(start=16, end=20) + "-" +
    hex.unsafe_substring(start=20, end=32)
}

pub fn random_jitter() -> Double {
  uid_counter.val = uid_counter.val + 1
  let seed = now_ms().to_string() + ":" + uid_counter.val.to_string()
  let h = sha256_hex(@utf8.encode(seed))
  let hi = h.unsafe_substring(start=0, end=2)
  let byte = parse_hex_byte(hi).to_double() / 255.0
  0.9 + byte * 0.2
}

fn parse_hex_byte(s : String) -> Int32 {
  let mut v = 0
  for ch in s {
    let c = ch.to_int()
    let d = if c >= 48 && c <= 57 {
      c - 48
    } else if c >= 97 && c <= 102 {
      c - 97 + 10
    } else if c >= 65 && c <= 70 {
      c - 65 + 10
    } else {
      0
    }
    v = v * 16 + d
  }
  v
}


pub fn base64_encode(data : Bytes) -> String {
  let table = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/"
  let mut out = ""
  let n = data.length()
  let mut i = 0
  while i + 2 < n {
    let a = data[i].to_int()
    let b = data[i + 1].to_int()
    let c = data[i + 2].to_int()
    out = out + table.unsafe_substring(start=(a >> 2) & 63, end=((a >> 2) & 63) + 1)
    out = out + table.unsafe_substring(start=((a & 3) << 4) | ((b >> 4) & 15), end=((((a & 3) << 4) | ((b >> 4) & 15))) + 1)
    out = out + table.unsafe_substring(start=((b & 15) << 2) | ((c >> 6) & 3), end=((((b & 15) << 2) | ((c >> 6) & 3))) + 1)
    out = out + table.unsafe_substring(start=c & 63, end=(c & 63) + 1)
    i = i + 3
  }
  if i < n {
    let a = data[i].to_int()
    if i + 1 < n {
      let b = data[i + 1].to_int()
      out = out + table.unsafe_substring(start=(a >> 2) & 63, end=((a >> 2) & 63) + 1)
      out = out + table.unsafe_substring(start=((a & 3) << 4) | ((b >> 4) & 15), end=((((a & 3) << 4) | ((b >> 4) & 15))) + 1)
      out = out + table.unsafe_substring(start=(b & 15) << 2, end=(((b & 15) << 2)) + 1)
      out = out + "="
    } else {
      out = out + table.unsafe_substring(start=(a >> 2) & 63, end=((a >> 2) & 63) + 1)
      out = out + table.unsafe_substring(start=(a & 3) << 4, end=(((a & 3) << 4)) + 1)
      out = out + "=="
    }
  }
  out
}

pub fn python_str(v : Json) -> String {
  match v {
    Json::String(s) => s
    Json::Number(d, ..) => {
      if d.floor() == d && d >= -9007199254740992.0 && d <= 9007199254740992.0 {
        d.to_int().to_string()
      } else {
        d.to_string()
      }
    }
    Json::True => "True"
    Json::False => "False"
    Json::Null => "None"
    _ => v.stringify()
  }
}

pub fn is_word_char(c : Int32) -> Bool {
  (c >= 48 && c <= 57) || (c >= 65 && c <= 90) || (c >= 97 && c <= 122) || c == 95
}

/// Python regex: \b(?:messages|input)(?:\[\d+\]|\.\d+)(?:\.content)?(?=\s|:|$)
pub fn has_indexed_schema_path(message : String) -> Bool {
  let low = message.to_lower()
  let keys : Array[String] = ["messages", "input"]
  for key in keys {
    let mut i = 0
    while i + key.length() <= low.length() {
      if low.unsafe_substring(start=i, end=i + key.length()) == key {
        let before_ok = i == 0 || !is_word_char(low.at(i - 1).to_int())
        let after = i + key.length()
        let after_ok = after >= low.length() || !is_word_char(low.at(after).to_int())
        if before_ok && after_ok {
          let mut p = after
          let mut has_index = false
          if p < low.length() && low.at(p) == '[' {
            let mut q = p + 1
            while q < low.length() && low.at(q) >= '0' && low.at(q) <= '9' {
              q = q + 1
            }
            if q > p + 1 && q < low.length() && low.at(q) == ']' {
              p = q + 1
              has_index = true
            }
          } else if p + 1 < low.length() && low.at(p) == '.' && low.at(p + 1) >= '0' && low.at(p + 1) <= '9' {
            let mut q = p + 1
            while q < low.length() && low.at(q) >= '0' && low.at(q) <= '9' {
              q = q + 1
            }
            p = q
            has_index = true
          }
          if has_index {
            if p + 8 <= low.length() && low.unsafe_substring(start=p, end=p + 8) == ".content" {
              p = p + 8
            }
            if p >= low.length() || low.at(p) == ' ' || low.at(p) == ':' || low.at(p) == '\t' || low.at(p) == '\n' || low.at(p) == '\r' {
              return true
            }
          }
        }
      }
      i = i + 1
    }
  }
  false
}

/// Whether an error body is context overflow, matching compaction.py:251-261.
pub fn overflow(body : String, status : Int32?, code : String?) -> Bool {
  if ci_any(body, ["rate limit", "too many requests", "throttl"]) {
    return false
  }
  if status is Some(413) {
    return true
  }
  if code is Some("context_length_exceeded") {
    return true
  }
  let low = body.to_lower()
  let phrases = [
    "maximum context", "prompt is too long", "prompt too long", "maximum prompt length",
    "exceeded model token limit", "context window exceeds", "reduce the length of the messages",
    "exceeds the available context size", "exceeded the model's context size",
    "exceeds the context window", "exceeds the context length",
  ]
  for p in phrases {
    if contains_ci(low, p) {
      return true
    }
  }
  // context[_ ](length|window).*(exceed|limit)
  let has_ctx = contains_ci(low, "context length") || contains_ci(low, "context window") || contains_ci(low, "context_length") || contains_ci(low, "context_window")
  if has_ctx && (contains_ci(low, "exceed") || contains_ci(low, "limit")) {
    return true
  }
  if contains_ci(low, "exceeds") && (contains_ci(low, "context window") || contains_ci(low, "context length")) {
    return true
  }
  if contains_ci(low, "input token count") && contains_ci(low, "exceed") {
    return true
  }
  false
}

pub fn image_input_error_ext(body : String) -> Bool {
  if contains_ci(body, "input_image image_url normalization error") {
    return true
  }
  if contains_ci(body, "invalid_image") {
    return true
  }
  let low = body.to_lower()
  // \binvalid image\b
  let mut i = 0
  let key = "invalid image"
  while i + key.length() <= low.length() {
    if low.unsafe_substring(start=i, end=i + key.length()) == key {
      let bef = i == 0 || !is_word_char(low.at(i - 1).to_int())
      let aft = i + key.length() >= low.length() || !is_word_char(low.at(i + key.length()).to_int())
      if bef && aft {
        return true
      }
    }
    i = i + 1
  }
  if contains_ci(body, "image data") && (contains_ci(body, "invalid") || contains_ci(body, "valid image") || contains_ci(body, "decode")) {
    return true
  }
  ci_any(body, ["image_url", "vision", "multimodal"]) && contains_ci(body, "invalid")
}

pub fn reasoning_rejected(status : Int32, body : String) -> Bool {
  status == 400 && ci_any(body, ["reasoning", "encrypted", "thinking", "signature", "thought"])
}

pub fn image_rejected(status : Int32, body : String) -> Bool {
  let wrong_status = status == 400 || status == 422
  if wrong_status {
    if ci_any(body, ["image", "vision", "multimodal"]) || image_input_error_ext(body) {
      return true
    }
  }
  status == 200 && image_input_error_ext(body)
}

pub fn rejects_transcript_edit(status : Int32, body : String, code : String?) -> Bool {
  if status == 400 {
    return true
  }
  if status == 422 {
    let msg = error_detail(body)
    return has_indexed_schema_path(msg) &&
      ci_any(msg, ["missing field", "invalid type", "unknown variant", "unknown field"])
  }
  let code_ok = match code {
    Some(c) => c == "validation_error" || c == "invalid_request_error"
    None => false
  }
  if status != 200 || !code_ok {
    return false
  }
  let msg = error_detail(body)
  contains_ci(msg, "no tool call found for function call output") || unpaired_error(msg)
}
