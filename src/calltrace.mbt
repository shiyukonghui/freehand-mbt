///|
/// A lossless record of what the model was sent and what came back, cheap enough to keep for every call.
/// Python original: src/freehand/runtime/calltrace.py.
pub const HOLE : String = "<items>"

///|
/// Where the trace of a run rooted at *root* goes: beside it, never inside.
pub fn trace_dir(root : String) -> String {
  parent_dir(root) + "." + base_name(root) + ".trace"
}
fn parent_dir(path : String) -> String {
  let mut idx = -1
  let mut i = 0
  while i < path.length() {
    if path.at(i) == 47 {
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
    if path.at(i) == 47 {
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
        let mut out : Array[Json] = []
        for i = 0; i < items.length(); i = i + 1 {
          if contains_int(pts, i) {
            out.push(mark_one(items[i]))
          } else {
            out.push(items[i])
          }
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
          for i = 0; i < content.length(); i = i + 1 {
            if i == content.length() - 1 {
              content2.push(jobj(f2))
            } else {
              content2.push(content[i])
            }
          }
          let mut fields2 : Map[String, Json] = Map([])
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
  blob_text : String
  request_text : String
  seen : Array[String]
  n : Ref[Int32]
  last : Array[String]
}

///|
pub fn Trace::new(directory : String) -> Trace {
  let mut t = {
    dir: directory,
    blobs_path: directory + "/blobs.jsonl"
    requests_path: directory + "/requests.jsonl"
    blob_text: "",
    request_text: "",
    seen: [],
    n: { val: 0 }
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
        Some(rec) => match rec {
          Json::Object(fields) => match fields.get("kind") {
            Some(Json::String("request")) => {
              let keep = match fields.get("keep") {
                Some(Json::Number(d, ..)) => d.to_int()
                _ => 0
              }
              last_list = keep_prefix(last_list, keep) + str_array_of_opt(fields.get("add"))
              t.n.val = match fields.get("n") {
                Some(Json::Number(d, ..)) => d.to_int()
                _ => t.n.val
              }
            }
            _ => ()
          }
          _ => ()
        }
        None => ()
      }
    }
    t.last = last_list
  }
  t
}
fn keep_prefix(list : Array[String], keep : Int32) -> Array[String] {
  let out : Array[String] = []
  for i in 0 .. keep {
    out.push(list[i])
  }
  out
}
fn str_array_of_opt(j : Json?) -> Array[String] {
  match j {
    Some(Json::Array(items)) => {
      let out : Array[String] = []
      for item in items {
        match item {
          Json::String(s)  => out.push(s)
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
pub fn Trace::put(self : Trace, value : Json) -> String {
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
pub fn Trace::request(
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
    Some(pts) => set_field(body, key, jarr(mark_cache_points(items, pts)))
    None => body
  }
  let raw = sent.stringify()
  self.n.val  = self.n.val + 1
  let add : Array[Json] = []
  for i in keep .. hs.length() {
    add.push(Json::Json(hs[i]))
  }
  let frame = obj([
    ("n", jnum(int_to_d(self.n.val)))
    ("kind", jstrv("request"))
    ("ts", jnum(now_ts()))
    ("turn", jnum(int_to_d(turn)))
    ("frame", self.put(set_field(body, key, jstrv(HOLE))))
    ("key", jstrv(key))
    ("keep", jnum(int_to_d(keep)))
    ("add", jarr(add))
    ("items", jnum(int_to_d(items.length())))
    ("sha", jstrv(sha256_hex(@utf8.encode(raw))))
    ("bytes", jnum(raw.length().to_double()))
  ])
  match cache_points {
    Some(pts) => {
      let mut f2 : Map[String, Json] = Map([])
      for kk in frame_keys(frame) {
        f2[kk] = frame[kk]
      }
      f2["cache_points"] = jarr(int_array_of_json(pts))
      self.request_text = self.request_text + jobj(f2).stringify() + "\n"
    }
    None => self.request_text = self.request_text + frame.stringify() + "\n"
  }
  self.last  = hs
  write_text(self.requests_path, self.request_text)
  self.n.val
}
fn frame_keys(f : Json) -> Array[String] {
  match f {
    Json::Object(fields) => {
      let out : Array[String] = []
      for key in fields.keys() {
        out.push(key)
      }
      out
    }
    _ => []
  }
}
fn int_array_of_json(items : Array[Int32]) -> Array[Json] {
  let out : Array[Json] = []
  for item in items {
    out.push(jnum(int_to_d(item)))
  }
  out
}
fn int_to_d(v : Int32) -> Double {
  v.to_double()
}
fn set_field(body : Json, key : String, value : Json) -> Json {
  match body {
    Json::Object(fields) => {
      let mut out : Map[String, Json] = Map([])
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
/// Record the outcome of request *n*; *extra* carries status/error/usage/output hashes.
pub fn Trace::response(self : Trace, n : Int32, ok : Bool, extra : Json) -> Unit {
  let mut fields : Array[(String, Json)] = [
    ("n", jnum(int_to_d(n)))
    ("kind", jstrv("response"))
    ("ts", jnum(now_ts()))
    ("ok", if ok { jboolv(true) } else { jboolv(false) })
  ]
  for key in json_keys(extra) {
    fields.push((key, extra[key]))
  }
  self.request_text = self.request_text + obj(fields).stringify() + "\n"
  write_text(self.requests_path, self.request_text)
}
fn json_keys(j : Json) -> Array[String] {
  match j {
    Json::Object(fields) => {
      let out : Array[String] = []
      for key in fields.keys() {
        out.push(key)
      }
      out
    }
    _ => []
  }
}



///|
/// Something else about request n, e.g. a streamed reasoning summary.
pub fn Trace::note(self : Trace, n : Int32?, kind : String, extra : Json) -> Unit {
  let mut fields : Array[(String, Json)] = [
    ("ts", jnum(now_ts()))
    ("kind", jstrv(kind))
  ]
  match n {
    Some(v) => fields.push(("n", jnum(int_to_d(v))))
    None => ()
  }
  for key in json_keys(extra) {
    fields.push((key, extra[key]))
  }
  self.request_text = self.request_text + obj(fields).stringify() + "\n"
  write_text(self.requests_path, self.request_text)
}

///|
/// A context edit: the items before it and after it.
pub fn Trace::edit(
  self : Trace,
  turn : Int32,
  when : String,
  old : Array[Json],
  new : Array[Json]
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
    ("kind", jstrv("edit"))
    ("ts", jnum(now_ts()))
    ("turn", jnum(int_to_d(turn)))
    ("when", jstrv(when))
    ("removed", jarr(removed))
    ("added", jarr(added))
    ("after", jarr(str_array_of_json(after)))
  ]
  self.request_text = self.request_text + obj(fields).stringify() + "\n"
  write_text(self.requests_path, self.request_text)
}
fn str_array_of_json(items : Array[String]) -> Array[Json] {
  let out : Array[Json] = []
  for s in items {
    out.push(Json::Json(s))
  }
  out
}

///|
pub struct Reader {
  blobs : Map[String, Json]
  requests : Map[Int32, Json]
  edits : Array[Json]
  notes : Array[Json]
  lists : Map[Int32, Array[String]]
}

///|
/// Rebuilds what a run's model calls sent and received, and what its context edits did.
pub fn Reader::new(directory : String) -> Reader {
  let mut blobs : Map[String, Json] = Map([])
  let mut requests : Map[Int32, Json] = Map([])
  let mut edits : Array[Json] = []
  let mut notes : Array[Json] = []
  let mut lists : Map[Int32, Array[String]> = Map([])
  let blobs_path = directory + "/blobs.jsonl"
  let requests_path = directory + "/requests.jsonl"
  if exists(blobs_path) {
    for line in split_lines(read_text(blobs_path)) {
      match parse(line.to_string_view()) {
        Some(Json::Object(fields)) => match fields.get("h") {
          Some(Json::String(h)) => match fields.get("v") {
            Some(v) => blobs[h] = v
            None => ()
          }
          _ => ()
        }
        _ => ()
      }
    }
  }
  if exists(requests_path) {
    let mut last : Array[String] = []
    for line in split_lines(read_text(requests_path)) {
      match parse(line.to_string_view()) {
        Some(rec) => match rec {
          Json::Object(fields) => match fields.get("kind") {
            Some(Json::String("request")) => {
              let n = match fields.get("n") {
                Some(Json::Number(d, ..)) => d.to_int()
                _ => 0
              }
              let keep = match fields.get("keep") {
                Some(Json::Number(d, ..)) => d.to_int()
                _ => 0
              }
              last = keep_prefix(last, keep) + str_array_of_opt(fields.get("add"))
              requests[n]  = fields
              lists[n] = last
            }
            Some(Json::String("edit")) => edits.push(fields)
            Some(Json::String("note")) => notes.push(fields)
            _ => ()
          }
          _ => ()
        }
        None => ()
      }
    }
  }
  { blobs, requests, edits, notes, lists, }
}

///|
/// Request n exactly as it was sent.
pub fn Reader::body(self : Reader, n : Int32) -> Json {
  match self.requests.get(n) {
    Some(r) => {
      let frame_hash = match r {
        Json::Object(fields) => match fields.get("frame") {
          Some(Json::String(h)) => h
          _ => ""
        }
        _ => ""
      }
      let frame = match self.blobs.get(frame_hash) {
        Some(f) => f
        None => jnullv()
      }
      let key = match r {
        Json::Object(fields) => match fields.get("key") {
          Some(Json::String(k)) => k
          _ => ""
        }
        _ => ""
      }
      let points : Array[Int32]? = match r {
        Json::Object(fields) => match fields.get("cache_points") {
          Some(Json::Array(items)) => Some(int_array_of(items))
          _ => None
        }
        _ => None
      }
      let list = match self.lists.get(n) {
        Some(items) => items
        None => []
      }
      let items : Array[Json] = []
      for h in list {
        match self.blobs.get(h) {
          Some(v) => items.push(v)
          None => ()
        }
      }
      set_field(frame, key, jarr(mark_cache_points(items, points)))
    }
    None => jnullv()
  }
}
fn int_array_of(items : Array[Json]) -> Array[Int32] {
  let out : Array[Int32] = []
  for item in items {
    match item {
      Json::Number(d, ..)  => out.push(d.to_int())
      _ => ()
    }
  }
  out
}

///|
/// Whether the rebuilt request still hashes to the recorded sha.
pub fn Reader::check(self : Reader, n : Int32) -> Bool {
  match self.requests.get(n) {
    Some(r) => match r {
      Json::Object(fields) => match fields.get("sha") {
        Some(Json::String(sha)) => sha == sha256_hex(@utf8.encode(self.body(n).stringify()))
        _ => false
      }
      _ => false
    }
    None => false
  }
}
