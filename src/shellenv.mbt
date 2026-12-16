///|
/// The environment bash commands get (shell_environment_policy). The Python original is
/// src/freehand/runtime/shellenv.py: filter_env() plus fnmatch.fnmatchcase().
let core_env : Array[String] = [
  "HOME", "LANG", "LC_ALL", "LC_CTYPE", "LOGNAME", "PATH", "SHELL", "TERM", "TMPDIR", "USER", "TZ",
  "FREEHAND_HOME", "FREEHAND_SESSION",
]

///|
let default_env_excludes : Array[String] = ["*KEY*", "*SECRET*", "*TOKEN*"]

///|
/// fnmatch.fnmatchcase: glob matching with star, question mark and [seq] (also [!seq]), no case folding.
pub fn fnmatch_case(name : String, pattern : String) -> Bool {
  match glob_match(name, pattern, 0, 0) {
    Some(_) => true
    None => false
  }
}

///|
/// Greedy glob matcher over (name, pattern) cursors; Some(true) only when the whole name matched.
fn glob_match(name : String, pattern : String, ni : Int32, pi : Int32) -> Bool? {
  let mut ni = ni
  let mut pi = pi
  // Every exit is an explicit return; nobreak only satisfies the tail-position value the loop would otherwise owe.
  while true {
    if pi == pattern.length() {
      return Some(ni == name.length())
    }
    let pc = pattern.at(pi)
    if pc == 42 {
      // star
      while ni <= name.length() {
        match glob_match(name, pattern, if ni == name.length() { ni } else { ni + 1 }, pi + 1) {
          Some(true) => return Some(true)
          _ => ni = ni + 1
        }
      }
      return None
    }
    if ni == name.length() {
      return None
    }
    if pc == 63 {
      ni = ni + 1
      pi = pi + 1
      continue
    }
    if pc == 91 {
      // [seq] or [!seq]
      let mut j = pi + 1
      let negated = j < pattern.length() && pattern.at(j) == 33
      if negated {
        j = j + 1
      }
      let mut matched = false
      let mut closed = false
      while j < pattern.length() {
        if pattern.at(j) == 93 {
          closed = true
          break
        }
        if j + 2 < pattern.length() && pattern.at(j + 1) == 45 {
          let lo = pattern.at(j)
          let hi = pattern.at(j + 2)
          let c = name.at(ni)
          if lo <= c && c <= hi {
            matched = true
          }
          j = j + 3
          continue
        }
        if pattern.at(j) == name.at(ni) {
          matched = true
        }
        j = j + 1
      }
      if !closed {
        return None
      }
      if negated {
        matched = !matched
      }
      if !matched {
        return None
      }
      ni = ni + 1
      pi = j + 1
      continue
    }
    if pc != name.at(ni) {
      return None
    }
    ni = ni + 1
    pi = pi + 1
  } nobreak {
    None
  }
}

///|
/// Subprocess environment filtering according to shell_environment_policy.
pub fn filter_env(env_json : String, policy_json : String?) -> String {
  let env = parse_env_map(env_json)
  let out : Map[String, Json] = Map([])
  match policy_json {
    Some(text) => match parse(text.to_string_view()) {
      Some(p) => apply_policy(env, p, out)
      None => copy_all(env, out)
    }
    None => copy_all(env, out)
  }
  Json::object(out).stringify()
}

///|
fn copy_all(env : Map[String, Json], out : Map[String, Json]) -> Unit {
  for key in env.keys() {
    out[key] = env[key]
  }
}

///|
fn apply_policy(env : Map[String, Json], policy : Json, out : Map[String, Json]) -> Unit {
  let mode = match jget(policy, "inherit") {
    Some(v) => match v {
      Json::String(s) => s.to_lower()
      _ => ""
    }
    None => "all"
  }
  match mode {
    "none" => ()
    "core" => {
      for key in env.keys() {
        if contains_elem(core_env, key) {
          out[key] = env[key]
        }
      }
    }
    _ => copy_all(env, out)
  }
  let ignore_defaults = match jget(policy, "ignore_default_excludes") {
    Some(v) => match v {
      Json::False => false
      _ => true
    }
    None => true
  }
  let excludes : Array[String] = []
  if !ignore_defaults {
    for p in default_env_excludes {
      excludes.push(p)
    }
  }
  match jget(policy, "exclude") {
    Some(v) => match v {
      Json::Array(items) => for item in items {
        match item {
          Json::String(s) => excludes.push(s)
          _ => ()
        }
      }
      _ => ()
    }
    None => ()
  }
  if excludes.length() > 0 {
    // The Python original rebuilds the dict, so excluded names must leave *out*, not be copied to a side map.
    let kept : Map[String, Json] = Map([])
    for key in out.keys() {
      let mut keep = true
      for p in excludes {
        if fnmatch_case(key.to_upper(), p.to_upper()) {
          keep = false
        }
      }
      if keep {
        kept[key] = out[key]
      }
    }
    out.clear()
    for key in kept.keys() {
      out[key] = kept[key]
    }
  }
  let only : Array[String] = []
  match jget(policy, "include_only") {
    Some(v) => match v {
      Json::Array(items) => for item in items {
        match item {
          Json::String(s) => only.push(s.to_upper())
          _ => ()
        }
      }
      _ => ()
    }
    None => ()
  }
  if only.length() > 0 {
    let kept : Map[String, Json] = Map([])
    for key in out.keys() {
      let mut keep = false
      for p in only {
        if fnmatch_case(key.to_upper(), p) {
          keep = true
        }
      }
      if keep {
        kept[key] = out[key]
      }
    }
    out.clear()
    for key in kept.keys() {
      out[key] = kept[key]
    }
  }
  match jget(policy, "set") {
    Some(v) => match v {
      Json::Object(fields) => {
        for key in fields.keys() {
          match fields[key] {
            Json::Null => ()
            Json::String(s) => out[key] = Json::Json(s)
            other => out[key] = jstrv(python_str(other))
          }
        }
      }
      _ => ()
    }
    None => ()
  }
}

///|
fn contains_elem(list : Array[String], key : String) -> Bool {
  for word in list {
    if word == key {
      return true
    }
  }
  false
}

///|
fn parse_env_map(text : String) -> Map[String, Json] {
  match parse(text.to_string_view()) {
    Some(j) => match j {
      Json::Object(fields) => fields
      _ => Map([])
    }
    None => Map([])
  }
}
