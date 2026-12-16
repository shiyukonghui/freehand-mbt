///|
/// Sign in with ChatGPT: credential storage and refresh for the headless runtime.
/// Python original: src/freehand/runtime/auth.py (Store, access_token refresh).
/// The browser sign-in flow (login/logout, the loopback callback) is not ported:
/// run the original freehand login to store credentials.
pub const RESOURCE : String = "https://api.openai.com/v1"

///|
pub const REFRESH_MARGIN_S : Double = 300.0

///|
pub const DEFAULT_PORT : Int32 = 1455

///|
suberror AuthError { AuthError(String) }

///|
suberror NeedLogin { NeedLogin(String) }

///|
pub fn auth_error_kind(e : Error) -> String {
  match e {
    NeedLogin(_) => "NeedLogin"
    AuthError(_) => "AuthError"
    _ => "Other"
  }
}

///|
pub fn auth_error_text(e : Error) -> String {
  match e {
    NeedLogin(m) => m
    AuthError(m) => m
    NetworkError(_, m, _) => m
    _ => e.to_string()
  }
}

///|
/// auth.json: {"active": <subject>, "accounts": {<subject>: record}, "api_keys": {...}}.
pub struct Store {
  root : String
  path : String
}

///|
/// $FREEHAND_HOME (default ~/.freehand).
pub fn home_dir() -> String {
  let dir = match @env.get_env_var("FREEHAND_HOME") {
    Some(s) => if s.length() > 0 { s } else { user_home() + "/.freehand" }
    None => user_home() + "/.freehand"
  }
  dir
}

fn user_home() -> String {
  match @env.get_env_var("HOME") {
    Some(s) => if s.length() > 0 { s } else { "/home/user" }
    None => match @env.get_env_var("USERPROFILE") {
      Some(s) => if s.length() > 0 { s } else { "/home/user" }
      None => "/home/user"
    }
  }
}

///|
pub async fn Store::new(root : String?) -> Store {
  match root {
    Some(r) => { root: r, path: r + "/auth.json" }
    None => {
      let h = home_dir()
      mkdirp(h)
      { root: h, path: h + "/auth.json" }
    }
  }
}

///|
pub async fn Store::load(self : Store) -> Json {
  match read_text(self.path) {
    text => match parse(text.to_string_view()) {
      Some(Json::Object(fields)) => {
        let f2 : Map[String, Json] = Map([])
        for k in fields.keys() {
          f2[k] = fields[k]
        }
        if jget(jobj(f2), "active") is None {
          f2["active"] = jnullv()
        }
        if jget(jobj(f2), "accounts") is None {
          f2["accounts"] = jobj(Map([]))
        }
        jobj(f2)
      }
      _ => obj([("active", jnullv()), ("accounts", jobj(Map([])))])
    }
    _ => obj([("active", jnullv()), ("accounts", jobj(Map([])))])
  }
}

///|
pub async fn Store::save(self : Store, data : Json) -> Unit {
  write_private(self.path, json_python_default(data, false) + "\n", 0x180)
}

///|
pub fn auth_base() -> String {
  let raw = match @env.get_env_var("FREEHAND_AUTH_BASE") {
    Some(s) => if s.length() > 0 { s } else { "https://auth.openai.com" }
    None => "https://auth.openai.com"
  }
  trim_right(raw, "/")
}

fn is_terminal_refresh_error(code : String) -> Bool {
  code == "invalid_grant" || code == "invalid_refresh_token" || code == "token_expired" ||
    code == "refresh_token_expired" || code == "refresh_token_invalidated" || code == "refresh_token_reused"
}

///|
pub async fn Store::active(self : Store) -> Json? {
  let data = self.load()
  let active = match data {
    Json::Object(fields) => match fields.get("active") {
      Some(Json::String(s)) => s
      _ => ""
    }
    _ => ""
  }
  match data {
    Json::Object(fields) => match fields.get("accounts") {
      Some(Json::Object(accounts)) => match accounts.get(active) {
        Some(v) => Some(v)
        None => None
      }
      _ => None
    }
    _ => None
  }
}

///|
pub async fn Store::has_login(self : Store) -> Bool {
  match self.active() {
    Some(acct) => {
      let has_refresh = match acct {
        Json::Object(fields) => match fields.get("refresh_token") {
          Some(Json::String(s)) => s.length() > 0
          _ => false
        }
        _ => false
      }
      let has_usage = match acct {
        Json::Object(fields) => match fields.get("plan_usage") {
          Some(Json::True) => true
          _ => false
        }
        _ => false
      }
      has_refresh && has_usage
    }
    None => false
  }
}

///|
/// API keys saved with freehand login <provider>, each under the env var name it stands in for.
pub async fn Store::api_keys(self : Store) -> Map[String, String] {
  let out : Map[String, String] = Map([])
  match self.load() {
    Json::Object(fields) => match fields.get("api_keys") {
      Some(Json::Object(keys)) => {
        for k in keys.keys() {
          match keys[k] {
            Json::String(s) => {
              if s.length() > 0 {
                out[k] = s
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
  out
}

///|
/// The key saved under name.
pub async fn Store::home_key(self : Store, name : String) -> String? {
  match self.api_keys().get(name) {
    Some(s) => Some(s)
    None => None
  }
}

///|
/// A valid access token for the active account, refreshing it when it is near expiry.
pub async fn Store::access_token(self : Store, force_refresh : Bool) -> Result[String, Error] {
  let need_msg = "not signed in with ChatGPT; run \"freehand login\""
  let acct0 = match self.active() {
    Some(Json::Object(fields)) => fields
    _ => return Err(NeedLogin(need_msg))
  }
  let rt0 = match acct0.get("refresh_token") {
    Some(Json::String(s)) => s
    _ => ""
  }
  if rt0.length() == 0 {
    return Err(NeedLogin(need_msg))
  }
  let expires0 = match acct0.get("expires_at") {
    Some(Json::Number(d, ..)) => d
    _ => 0.0
  }
  let seen = match acct0.get("access_token") {
    Some(Json::String(s)) => s
    _ => ""
  }
  if !force_refresh && expires0 - REFRESH_MARGIN_S > now_ts() {
    return if seen.length() > 0 { Ok(seen) } else { Err(NeedLogin(need_msg)) }
  }
  // Serialize refreshes across processes: refresh tokens rotate, and a race invalidates one of them.
  let lockf = lock_exclusive(self.root + "/auth.lock")
  match lockf {
    None => Err(AuthError("token refresh failed (could not lock auth store)"))
    Some(lock_file) => {
      let res = try {
        let data = self.load()
        let active_name = match data {
          Json::Object(fields) => match fields.get("active") {
            Some(Json::String(s)) => s
            _ => ""
          }
          _ => ""
        }
        let accounts = match data {
          Json::Object(fields) => match fields.get("accounts") {
            Some(Json::Object(a)) => a
            _ => Map([])
          }
          _ => Map([])
        }
        let acct = match accounts.get(active_name) {
          Some(Json::Object(a)) => a
          _ => raise NeedLogin(need_msg)
        }
        let rt = match acct.get("refresh_token") {
          Some(Json::String(s)) => s
          _ => ""
        }
        if rt.length() == 0 {
          raise NeedLogin(need_msg)
        }
        let cur_exp = match acct.get("expires_at") {
          Some(Json::Number(d, ..)) => d
          _ => 0.0
        }
        let cur_token = match acct.get("access_token") {
          Some(Json::String(s)) => s
          _ => ""
        }
        let fresh = cur_exp - REFRESH_MARGIN_S > now_ts()
        if fresh && (!force_refresh || cur_token != seen) && cur_token.length() > 0 {
          Ok(cur_token)
        } else {
          let client_id = match acct.get("client_id") {
            Some(Json::String(s)) => s
            _ => ""
          }
          if client_id.length() == 0 {
            raise NeedLogin(need_msg)
          }
          let fields_json = obj([
            ("grant_type", jstrv("refresh_token")),
            ("client_id", jstrv(client_id)),
            ("refresh_token", jstrv(rt)),
            ("resource", jstrv(RESOURCE)),
          ])
          let raw = post_form_raw(auth_base() + "/api/accounts/oauth/token", fields_json)
          match raw.error {
            Some(err_text) => raise AuthError("token refresh failed (" + err_text + ")")
            None => {
              if raw.status >= 400 {
                let ec = error_code(raw.body)
                let code_s = match ec { Some(c) => c; None => "" }
                if ec is Some(code_val) && is_terminal_refresh_error(code_s) {
                  let acct2 : Map[String, Json] = Map([])
                  for k in acct.keys() {
                    if k != "access_token" && k != "refresh_token" && k != "id_token" && k != "expires_at" {
                      acct2[k] = acct[k]
                    }
                  }
                  let accts2 : Map[String, Json] = Map([])
                  for k in accounts.keys() {
                    accts2[k] = accounts[k]
                  }
                  accts2[active_name] = jobj(acct2)
                  let d2 : Map[String, Json] = Map([])
                  match data {
                    Json::Object(df) => { for k in df.keys() { d2[k] = df[k] } }
                    _ => ()
                  }
                  d2["accounts"] = jobj(accts2)
                  self.save(jobj(d2))
                  raise NeedLogin("the ChatGPT sign-in is no longer valid (" + code_val + "); run \"freehand login\"")
                }
                let suffix = if code_s.length() > 0 { code_s } else { "no error code" }
                raise AuthError("token refresh failed (HTTP " + raw.status.to_string() + ", " + suffix + ")")
              }
              let token = match parse(raw.body.to_string_view()) {
                Some(t) => t
                None => raise AuthError("token refresh failed (ValueError)")
              }
              let access = match jget(token, "access_token") {
                Some(Json::String(s)) if s.length() > 0 => s
                _ => raise AuthError("token response is missing access_token")
              }
              let new_refresh = match jget(token, "refresh_token") {
                Some(Json::String(s)) if s.length() > 0 => s
                _ => raise AuthError("token response is missing refresh_token")
              }
              let expires_in = match jget(token, "expires_in") {
                Some(Json::Number(d, ..)) if d > 0.0 => d
                Some(Json::String(s)) => {
                  match parse(s.trim().to_string_view()) {
                    Some(Json::Number(d, ..)) if d > 0.0 => d
                    _ => raise AuthError("token response is missing expires_in")
                  }
                }
                _ => raise AuthError("token response is missing expires_in")
              }
              let acct3 : Map[String, Json] = Map([])
              for k in acct.keys() {
                acct3[k] = acct[k]
              }
              acct3["access_token"] = jstrv(access)
              acct3["refresh_token"] = jstrv(new_refresh)
              acct3["expires_at"] = jnum(now_ts() + expires_in)
              let token_type = match jget(token, "token_type") {
                Some(Json::String(s)) if s.length() > 0 => s
                _ => "Bearer"
              }
              acct3["token_type"] = jstrv(token_type)
              let scope_str = match jget(token, "scope") {
                Some(Json::String(s)) => s
                _ => ""
              }
              let new_scopes : Array[Json] = []
              if scope_str.trim().length() > 0 {
                for part in scope_str.split(" ") {
                  if part.length() > 0 {
                    new_scopes.push(jstrv(part.to_owned()))
                  }
                }
              }
              if new_scopes.length() > 0 {
                let mut plan = false
                for sc in new_scopes {
                  match sc {
                    Json::String(s) => if s == "chatgpt.tokens.use.direct" { plan = true }
                    _ => ()
                  }
                }
                acct3["scopes"] = jarr(new_scopes)
                acct3["plan_usage"] = jboolv(plan)
              }
              match jget(token, "id_token") {
                Some(Json::String(s)) if s.length() > 0 => acct3["id_token"] = jstrv(s)
                _ => ()
              }
              let accts3 : Map[String, Json] = Map([])
              for k in accounts.keys() {
                accts3[k] = accounts[k]
              }
              accts3[active_name] = jobj(acct3)
              let d3 : Map[String, Json] = Map([])
              match data {
                Json::Object(df) => { for k in df.keys() { d3[k] = df[k] } }
                _ => ()
              }
              d3["accounts"] = jobj(accts3)
              self.save(jobj(d3))
              Ok(access)
            }
          }
        }
      } catch {
        e => Err(e)
      }
      unlock_file(lock_file)
      res
    }
  }
}

///|
struct FormResult {
  status : Int32
  body : String
  error : String?
}

async fn post_form_raw(url : String, fields : Json) -> FormResult {
  let body = url_encode_form(as_map(fields))
  let headers = obj([
    ("Content-Type", jstrv("application/x-www-form-urlencoded")),
    ("Accept", jstrv("application/json")),
    ("User-Agent", jstrv("freehand/" + VERSION)),
  ])
  let res = try Ok(http_post_simple(url, headers.stringify(), body, 60000)) catch { e => Err(e) }
  match res {
    Err(e) => {
      let cls = match e {
        NeedLogin(_) => "NeedLogin"
        AuthError(_) => "AuthError"
        NetworkError(k, _, _) => match k {
          Timeout => "TimeoutError"
          Tls => "SSLError"
          Refused | Dns | ConnectionFailed => "ConnectionError"
          _ => "ConnectionError"
        }
        _ => "ConnectionError"
      }
      { status: 0, body: "", error: Some(cls) }
    }
    Ok(http_res) => {
      let status = match jget(http_res, "status") {
        Some(Json::Number(d, ..)) => d.to_int()
        _ => 0
      }
      let text = match jget(http_res, "body") {
        Some(Json::String(s)) => s
        _ => ""
      }
      { status, body: text, error: None }
    }
  }
}

fn url_encode_form(fields : Map[String, Json]) -> String {
  let mut body = ""
  let mut first = true
  for k in fields.keys() {
    if !first {
      body = body + "&"
    }
    first = false
    let v = match fields[k] {
      Json::String(s) => s
      _ => ""
    }
    body = body + url_encode(k) + "=" + url_encode(v)
  }
  body
}


fn url_encode(s : String) -> String {
  let mut out = ""
  for ch in s {
    let code = ch.to_int()
    let ok = ((code >= 48 && code <= 57) || (code >= 65 && code <= 90) || (code >= 97 && code <= 122) ||
      (code == 45 || code == 46 || code == 95 || code == 126))
    if ok {
      out = out + ch.to_string()
    } else {
      out = out + "%" + hex2(code)
    }
  }
  out
}

fn hex2(v : Int32) -> String {
  let digits = "0123456789ABCDEF"
  let hi = (v >> 4) & 0xf
  let lo = v & 0xf
  digits.unsafe_substring(start=hi, end=hi + 1) + digits.unsafe_substring(start=lo, end=lo + 1)
}