///|
/// A lossless record of what the model was sent and what came back, cheap enough to keep for every call.
/// Python original: src/freehand/runtime/calltrace.py.
pub const HOLE : String = "<items>"

///|
/// Where the trace of a run rooted at root goes: beside it, never inside.
pub fn trace_dir(root : String) -> String {
  let parent = parent_dir(root)
  let base = base_name(root)
  let cut = if base.length() > 0 { base } else { "session" }
  // A rooted parent would give ".C:\...", and an empty one a leading "./.".
  if parent.length() == 0 {
    "." + cut + ".trace"
  } else {
    parent + "/." + cut + ".trace"
  }
}

fn parent_dir(path : String) -> String {
  let mut idx = -1
  let mut i = 0
  while i < path.length() {
    let c = path.at(i)
    if c == 47 || c == 92 {
      idx = i
    }
    i = i + 1
  }
  if idx < 0 {
    return ""
  }
  path.unsafe_substring(start=0, end=idx)
}

fn base_name(path : String) -> String {
  let mut idx = -1
  let mut i = 0
  while i < path.length() {
    let c = path.at(i)
    if c == 47 || c == 92 {
      idx = i
    }
    i = i + 1
  }
  if idx < 0 {
    return path
  }
  path.unsafe_substring(start=idx + 1, end=path.length())
}

///|
/// *items* with a prompt-cache breakpoint on the last content block of each item in *points*;
/// the items passed in are not changed.
pub fn mark_cache_points(items : Array[Json], points : Array[Int32]?) -> Array[Json] {
  match points {
    Some(pts) => {
      if pts.length() == 0 {
        items
      } else {
        let out : Array[Json] = []
        let mut i = 0
        while i < items.length() {
          if contains_int(pts, i) {
            out.push(mark_one(items[i]))
          } else {
            out.push(items[i])
          }
          i = i + 1
        }
        out
      }
    }
    None => items
  }
}

fn contains_int(list : Array[Int32], v : Int32) -> Bool {
  for item in list {
    if item == v {
      return true
    }
  }
  false
}

fn mark_one(item : Json) -> Json {
  match item {
    Json::Object(fields) => {
      let content = match fields.get("content") {
        Some(Json::Array(items)) => items
        _ => []
      }
      if content.length() == 0 {
        return item
      }
      let last = content[content.length() - 1]
      match last {
        Json::Object(f) => {
          let f2 : Map[String, Json] = Map([])
          for key in f.keys() {
            f2[key] = f[key]
          }
          f2["cache_control"] = obj([("type", jstrv("ephemeral"))])
          let content2 : Array[Json] = []
          let mut i = 0
          while i < content.length() {
            if i == content.length() - 1 {
              content2.push(jobj(f2))
            } else {
              content2.push(content[i])
            }
            i = i + 1
          }
          let fields2 : Map[String, Json] = Map([])
          for key in fields.keys() {
            fields2[key] = fields[key]
          }
          fields2["content"] = jarr(content2)
          jobj(fields2)
        }
        _ => item
      }
    }
    _ => item
  }
}

///|
pub struct Trace {
  dir : String
  blobs_path : String
  requests_path : String
  mut blob_text : String
  mut request_text : String
  seen : Array[String]
  n : Ref[Int32]
  mut last : Array[String]
}

///|
pub async fn Trace::new(directory : String) -> Trace {
  let t = {
    dir: directory,
    blobs_path: directory + "/blobs.jsonl",
    requests_path: directory + "/requests.jsonl",
    blob_text: "",
    request_text: "",
    seen: [],
    n: { val: 0 },
    last: [],
  }
  mkdirp(directory)
  if exists(t.blobs_path) {
    t.blob_text = read_text(t.blobs_path)
    for line in split_lines(t.blob_text) {
      if line.length() >= 70 && line.unsafe_substring(start=0, end=6) == "{\"h\":\"" {
        t.seen.push(line.unsafe_substring(start=6, end=70))
      }
    }
  }
  if exists(t.requests_path) {
    t.request_text = read_text(t.requests_path)
    let mut last_list : Array[String] = []
    for line in split_lines(t.request_text) {
      match parse(line.to_string_view()) {
        Some(Json::Object(fields)) =>
          match fields.get("kind") {
            Some(Json::String("request")) => {
              let keep = match fields.get("keep") {
                Some(Json::Number(d, ..)) => d.to_int()
                _ => 0
              }
              last_list = last_list[:keep].to_owned() + str_array_of_opt(fields.get("add"))
              t.n.val = match fields.get("n") {
                Some(Json::Number(d, ..)) => d.to_int()
                _ => t.n.val
              }
            }
            _ => ()
          }
        _ => ()
      }
    }
    t.last = last_list
  }
  t
}

fn str_array_of_opt(j : Json?) -> Array[String] {
  match j {
    Some(Json::Array(items)) => {
      let out : Array[String] = []
      for item in items {
        match item {
          Json::String(s) => out.push(s)
          _ => ()
        }
      }
      out
    }
    _ => []
  }
}

///|
/// Record a value once, keyed by the sha256 of its JSON; returns the hash.
pub async fn Trace::put(self : Trace, value : Json) -> String {
  let text = value.stringify()
  let h = sha256_hex(@utf8.encode(text))
  if !contains_str(self.seen, h) {
    self.seen.push(h)
    self.blob_text = self.blob_text + "{\"h\":\"" + h + "\",\"v\":" + text + "}\n"
    write_text(self.blobs_path, self.blob_text)
  }
  h
}

///|
/// Record a request about to be sent; returns its number for response().
pub async fn Trace::request(
  self : Trace,
  body : Json,
  key : String,
  turn : Int32,
  cache_points : Array[Int32]?,
) -> Int32 {
  let items = match jget(body, key) {
    Some(Json::Array(items)) => items
    _ => []
  }
  let hs : Array[String] = []
  for it in items {
    hs.push(self.put(it))
  }
  let mut keep = 0
  while keep < items.length() && keep < self.last.length() && hs[keep] == self.last[keep] {
    keep = keep + 1
  }
  let sent = match cache_points {
    Some(pts) => set_field(body, key, jarr(mark_cache_points(items, Some(pts))))
    None => body
  }
  let raw = sent.stringify()
  self.n.val = self.n.val + 1
  let add : Array[Json] = []
  let mut i = keep
  while i < hs.length() {
    add.push(Json::Json(hs[i]))
    i = i + 1
  }
  let frame = obj([
    ("n", jnum(self.n.val.to_double())),
    ("kind", jstrv("request")),
    ("ts", jnum(now_ts())),
    ("turn", jnum(turn.to_double())),
    ("frame", jstrv(self.put(set_field(body, key, jstrv(HOLE))))),
    ("key", jstrv(key)),
    ("keep", jnum(keep.to_double())),
    ("add", jarr(add)),
    ("items", jnum(items.length().to_double())),
    ("sha", jstrv(sha256_hex(@utf8.encode(raw)))),
    ("bytes", jnum(raw.length().to_double())),
  ])
  match cache_points {
    Some(pts) => {
      let f2 : Map[String, Json] = Map([])
      for k in json_keys(frame) {
        f2[k] = match jget(frame, k) {
          Some(v) => v
          None => jnullv()
        }
      }
      f2["cache_points"] = jarr(int_array_of_json(pts))
      self.request_text = self.request_text + jobj(f2).stringify() + "\n"
    }
    None => self.request_text = self.request_text + frame.stringify() + "\n"
  }
  self.last = hs
  write_text(self.requests_path, self.request_text)
  self.n.val
}

fn int_array_of_json(items : Array[Int32]) -> Array[Json] {
  let out : Array[Json] = []
  for item in items {
    out.push(jnum(item.to_double()))
  }
  out
}

fn set_field(body : Json, key : String, value : Json) -> Json {
  match body {
    Json::Object(fields) => {
      let out : Map[String, Json] = Map([])
      for k in fields.keys() {
        out[k] = if k == key { value } else { fields[k] }
      }
      jobj(out)
    }
    _ => body
  }
}

fn now_ts() -> Double {
  now_ms() / 1000.0
}

///|
/// Record the outcome of request n; extra carries status/error/usage/output hashes.
pub async fn Trace::response(self : Trace, n : Int32, ok : Bool, extra : Json) -> Unit {
  let fields : Array[(String, Json)] = [
    ("n", jnum(n.to_double())),
    ("kind", jstrv("response")),
    ("ts", jnum(now_ts())),
    ("ok", jboolv(ok)),
  ]
  let f2 = merge_fields(fields, extra)
  self.request_text = self.request_text + obj(f2).stringify() + "\n"
  write_text(self.requests_path, self.request_text)
}

///|
/// Something else about request n, e.g. a streamed reasoning summary.
pub async fn Trace::note(self : Trace, n : Int32?, kind : String, extra : Json) -> Unit {
  let fields : Array[(String, Json)] = [
    ("ts", jnum(now_ts())),
    ("kind", jstrv(kind)),
  ]
  let with_n = fields
  match n {
    Some(v) => with_n.push(("n", jnum(v.to_double())))
    None => ()
  }
  let f2 = merge_fields(with_n, extra)
  self.request_text = self.request_text + obj(f2).stringify() + "\n"
  write_text(self.requests_path, self.request_text)
}

///|
/// The labels of a Json object.
fn json_keys(j : Json) -> Array[String] {
  match j {
    Json::Object(fields) => map_keys(fields)
    _ => []
  }
}

///|
/// The base pairs plus every key of *extra* that is not already present.
fn merge_fields(base : Array[(String, Json)], extra : Json) -> Array[(String, Json)] {
  let out : Array[(String, Json)] = []
  for p in base {
    out.push(p)
  }
  match extra {
    Json::Object(fields) =>
      for key in fields.keys() {
        let mut present = false
        for p in base {
          if p.0 == key {
            present = true
          }
        }
        if !present {
          out.push((key, fields[key]))
        }
      }
    _ => ()
  }
  out
}

///|
/// A context edit: the items before it and after it.
pub async fn Trace::edit(
  self : Trace,
  turn : Int32,
  when : String,
  old : Array[Json],
  new : Array[Json],
) -> Unit {
  let before : Array[String] = []
  for it in old {
    before.push(self.put(it))
  }
  let after : Array[String] = []
  for it in new {
    after.push(self.put(it))
  }
  let removed : Array[Json] = []
  for h in before {
    if !contains_str(after, h) {
      removed.push(Json::Json(h))
    }
  }
  let added : Array[Json] = []
  for h in after {
    if !contains_str(before, h) {
      added.push(Json::Json(h))
    }
  }
  let fields : Array[(String, Json)] = [
    ("kind", jstrv("edit")),
    ("ts", jnum(now_ts())),
    ("turn", jnum(turn.to_double())),
    ("when", jstrv(when)),
    ("removed", jarr(removed)),
    ("added", jarr(added)),
    ("after", jarr(str_array_of(after))),
  ]
  self.request_text = self.request_text + obj(fields).stringify() + "\n"
  write_text(self.requests_path, self.request_text)
}

fn str_array_of(items : Array[String]) -> Array[Json] {
  let out : Array[Json] = []
  for s in items {
    out.push(Json::Json(s))
  }
  out
}
