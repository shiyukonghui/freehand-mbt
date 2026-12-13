///|
/// A task the gateway signed, with the fields the signature covers.
pub struct Task {
  id : String
  ts : Int64
  nonce : String
  text : String
  sig : String
}

///|
/// Why a task was refused. Every reason is a refusal, never a retry hint.
pub enum Reject {
  UnsupportedVersion
  UnsupportedKind
  BadJson
  MissingField
  BadTimestamp
  StaleTimestamp
  ReplayedNonce
  DuplicateTask
  BadSignature
}

///|
pub fn Reject::to_string(self : Reject) -> String {
  match self {
    UnsupportedVersion => "v is not 1"
    UnsupportedKind => "kind is not task"
    BadJson => "the task is not a JSON object"
    MissingField => "a required field is missing or has the wrong type"
    BadTimestamp => "ts is not an integer"
    StaleTimestamp => "ts is outside the freshness window"
    ReplayedNonce => "nonce was already accepted"
    DuplicateTask => "id was already executed"
    BadSignature => "the signature does not match the gateway key"
  }
}

///|
/// The trust state of one communicator: the pinned gateway key and the
/// nonces and task ids already accepted. Keeping both is what makes a
/// replayed message fail even when its signature is still valid.
pub struct Gate {
  gateway : Bytes
  window_ms : Int64
  seen : Array[String]
  done : Array[String]
}

///|
/// The signature covers these fields in this order, so a task cannot be
/// replayed under a different id or text.
fn signed_text(t : Task) -> String {
  t.id + "|" + t.ts.to_string() + "|" + t.nonce + "|" + t.text
}

///|
pub fn Gate::new(gateway_public_key_hex : String, window_ms : Int64) -> Gate {
  {
    gateway: @mooncry.hex_to_bytes(gateway_public_key_hex),
    window_ms,
    seen: [],
    done: [],
  }
}

///|
fn field(fields : Map[String, Json], key : String) -> Json? {
  fields.get(key)
}

///|
/// Accept or refuse one raw task message. A refusal leaves the gate
/// unchanged, so a rejected message can be retried with a fresh nonce.
pub fn Gate::accept(self : Gate, raw : String, now_ms : Int64) -> Result[Task, Reject] {
  let j = match parse(raw.to_string_view()) {
    Some(Json::Object(fields)) => fields
    _ => return Err(BadJson)
  }
  // v/kind are outside the signature (§2.1): a present but wrong value is
  // refused before any signature work; an absent header takes the default.
  match field(j, "v") {
    Some(Json::Number(d, ..)) => {
      if d != 1.0 {
        return Err(UnsupportedVersion)
      }
    }
    Some(_) => return Err(UnsupportedVersion)
    None => ()
  }
  match field(j, "kind") {
    Some(Json::String(k)) => {
      if k != "task" {
        return Err(UnsupportedKind)
      }
    }
    Some(_) => return Err(UnsupportedKind)
    None => ()
  }
  let id = match field(j, "id") {
    Some(Json::String(s)) => s
    _ => return Err(MissingField)
  }
  let nonce = match field(j, "nonce") {
    Some(Json::String(s)) => s
    _ => return Err(MissingField)
  }
  let text = match field(j, "text") {
    Some(Json::String(s)) => s
    _ => return Err(MissingField)
  }
  let sig = match field(j, "sig") {
    Some(Json::String(s)) => s
    _ => return Err(MissingField)
  }
  let ts = match field(j, "ts") {
    Some(Json::Number(d, ..)) => d.to_int64()
    _ => return Err(BadTimestamp)
  }
  if self.window_ms > 0 && (now_ms - ts).abs() > self.window_ms {
    return Err(StaleTimestamp)
  }
  if contains_str(self.seen, nonce) {
    return Err(ReplayedNonce)
  }
  if contains_str(self.done, id) {
    return Err(DuplicateTask)
  }
  let t = { id, ts, nonce, text, sig, }
  let ok = @mooncry.ed25519_verify(
    self.gateway,
    @utf8.encode(signed_text(t)),
    @mooncry.hex_to_bytes(sig),
  )
  if !ok {
    return Err(BadSignature)
  }
  self.seen.push(nonce)
  self.done.push(id)
  Ok(t)
}

///|
/// The task text is written to task.md and never handed to a shell, so a
/// task cannot choose the command it runs under.
pub fn Task::to_request(self : Task) -> String {
  self.text
}
