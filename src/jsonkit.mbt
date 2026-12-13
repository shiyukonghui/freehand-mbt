///|
/// Small Json helpers shared by the ported modules (the Python original used dict[str, Any] everywhere).
pub fn jget(j : Json, key : String) -> Json? {
  match j {
    Json::Object(fields) => fields.get(key)
    _ => None
  }
}

///|
pub fn jstr(j : Json?) -> String? {
  match j {
    Some(v) => match v {
      Json::String(s) => Some(s)
      _ => None
    }
    None => None
  }
}

///|
pub fn jbool(j : Json?) -> Bool? {
  match j {
    Some(v) => match v {
      Json::True => Some(true)
      Json::False => Some(false)
      _ => None
    }
    None => None
  }
}

///|
pub fn jint(j : Json?) -> Int32? {
  match j {
    Some(v) => match v {
      Json::Number(d, ..) => Some(d.to_int())
      _ => None
    }
    None => None
  }
}

///|
pub fn jdouble(j : Json?) -> Double? {
  match j {
    Some(v) => match v {
      Json::Number(d, ..) => Some(d)
      _ => None
    }
    None => None
  }
}

///|
/// A JSON object from ordered (key, value) pairs.
pub fn obj(pairs : Array[(String, Json)]) -> Json {
  let m : Map[String, Json] = Map([])
  for p in pairs {
    m[p.0] = p.1
  }
  Json::object(m)
}

///|
/// A JSON string value.
pub fn jstrv(s : String) -> Json {
  Json::Json(s)
}

///|
/// Case-insensitive substring.
pub fn contains_ci(text : String, needle : String) -> Bool {
  if needle.length() == 0 {
    return true
  }
  let n = text.length() - needle.length() + 1
  let mut i = 0
  while i < n {
    if text.unsafe_substring(start=i, end=i + needle.length()).to_lower() == needle.to_lower() {
      return true
    }
    i = i + 1
  }
  false
}

///|
/// Whether any of these words occurs in *text* (case-insensitive).
pub fn ci_any(text : String, words : Array[String]) -> Bool {
  for word in words {
    if contains_ci(text, word) {
      return true
    }
  }
  false
}

///|
/// The first n characters; unsafe_substring would abort on a shorter string.
pub fn cut(text : String, n : Int32) -> String {
  if text.length() <= n {
    text
  } else {
    text.unsafe_substring(start=0, end=n)
  }
}

///|
pub fn split_lines(text : String) -> Array[String] {
  let out : Array[String] = []
  let mut start = 0
  let mut i = 0
  while i < text.length() {
    if text.at(i) == 10 {
      out.push(text.unsafe_substring(start=start, end=i))
      start = i + 1
    }
    i = i + 1
  }
  // A trailing newline ends the last line rather than starting an empty one.
  if start < text.length() {
    out.push(text.unsafe_substring(start=start, end=text.length()))
  }
  out
}

///|
/// The text of a content value: a string, or the text blocks of a part list.
pub fn text_of(content : Json?) -> String {
  match content {
    Some(v) => match v {
      Json::String(s) => s
      Json::Array(items) => {
        let mut out = ""
        for item in items {
          match item {
            Json::Object(fields) => {
              // Responses names its text blocks output_text, Anthropic text.
              let is_text = match fields.get("type") {
                Some(Json::String(t)) =>
                  t == "text" || t == "input_text" || t == "output_text"
                _ => true
              }
              if is_text {
                match fields.get("text") {
                  Some(Json::String(s)) => out = out + s
                  _ => ()
                }
              }
            }
            _ => ()
          }
        }
        out
      }
      _ => ""
    }
    None => ""
  }
}

///|
/// Split on the first occurrence of *sep*.
pub fn split_once(text : String, sep : String) -> (String, String) {
  // The first separator: an SSE line keeps its colons inside the JSON payload.
  let mut i = 0
  while i + sep.length() <= text.length() {
    if text.unsafe_substring(start=i, end=i + sep.length()) == sep {
      let head = text.unsafe_substring(start=0, end=i)
      let tail = text.unsafe_substring(start=i + sep.length(), end=text.length())
      return (head, tail)
    }
    i = i + 1
  }
  (text, "")
}

///|
/// A JSON number value from an Int32.
pub fn jnumi(i : Int32) -> Json {
  Json::number(i.to_double())
}

///|
/// A field of a JSON Map.
pub fn mget(m : Map[String, Json], key : String) -> Json? {
  m.get(key)
}

///|
/// The labels of a JSON Map.
pub fn map_keys(m : Map[String, Json]) -> Array[String] {
  let out : Array[String] = []
  for k in m.keys() {
    out.push(k)
  }
  out
}

///|
/// Rounded to one decimal place.
pub fn round1(d : Double) -> Double {
  (d * 10.0).round() / 10.0
}

///|
/// Rounded to six decimal places.
pub fn round6(d : Double) -> Double {
  (d * 1000000.0).round() / 1000000.0
}

///|
/// A JSON number value (the core enum's Number carries an optional raw repr).
pub fn jnum(d : Double) -> Json {
  Json::number(d)
}

///|
/// Parse JSON text; None when the text is not JSON.
pub fn parse(text : StringView) -> Json? {
  Some(@json.parse(text)) catch { _ => None }
}

///|
/// A field of a JSON Map, as a JSON value.
pub fn mgetv(m : Map[String, Json], key : String) -> Json {
  match m.get(key) {
    Some(v) => v
    None => jnullv()
  }
}

///|
/// A JSON null value.
pub fn jnullv() -> Json {
  Json::null()
}

///|
/// A JSON boolean value.
pub fn jboolv(b : Bool) -> Json {
  Json::boolean(b)
}

///|
/// A JSON array value.
pub fn jarr(items : Array[Json]) -> Json {
  Json::array(items)
}

///|
/// A JSON object value.
pub fn jobj(m : Map[String, Json]) -> Json {
  Json::object(m)
}

///|
/// A JSON array value from an array view (a slice of an array).
pub fn jarrv(items : ArrayView[Json]) -> Json {
  Json::array(items.to_array())
}
