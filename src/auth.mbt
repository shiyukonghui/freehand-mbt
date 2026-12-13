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
/// auth.json: {"active": <subject>, "accounts": {<subject>: record}, "api_keys": {...}}.
pub struct Store {
  root : String
  path : String
}

///|
/// $FREEHAND_HOME (default ~/.freehand).
pub fn home_dir() -> String {
  match @env.get_env_var("FREEHAND_HOME") {
    Some(s) => if s.length() > 0 { s } else { user_home() + "/.freehand" }
    None => user_home() + "/.freehand"
  }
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
  write_text(self.path, data.stringify() + "\n")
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
  match self.active() {
    None => Err(NeedLogin("not signed in with ChatGPT; run \"freehand login\""))
    Some(acct) => {
      let expires_at = match acct {
        Json::Object(fields) => match fields.get("expires_at") {
          Some(Json::Number(d, ..)) => d
          _ => 0.0
        }
        _ => 0.0
      }
      if !force_refresh && expires_at - REFRESH_MARGIN_S > now_ts() {
        match acct {
          Json::Object(fields) => match fields.get("access_token") {
            Some(Json::String(s)) => Ok(s)
            _ => Err(NeedLogin("not signed in with ChatGPT; run \"freehand login\""))
          }
          _ => Err(NeedLogin("not signed in with ChatGPT; run \"freehand login\""))
        }
      } else {
        let client_id = match acct {
          Json::Object(fields) => match fields.get("client_id") {
            Some(Json::String(s)) => s
            _ => ""
          }
          _ => ""
        }
        let refresh_token = match acct {
          Json::Object(fields) => match fields.get("refresh_token") {
            Some(Json::String(s)) => s
            _ => ""
          }
          _ => ""
        }
        if client_id.length() == 0 || refresh_token.length() == 0 {
          Err(NeedLogin("not signed in with ChatGPT; run \"freehand login\""))
        } else {
          match post_form("https://auth.openai.com/api/accounts/oauth/token", obj([
            ("grant_type", jstrv("refresh_token")),
            ("client_id", jstrv(client_id)),
            ("refresh_token", jstrv(refresh_token)),
            ("resource", jstrv(RESOURCE)),
          ])) {
            Some(token) => {
              let access = match token {
                Json::Object(fields) => match fields.get("access_token") {
                  Some(Json::String(s)) => s
                  _ => ""
                }
                _ => ""
              }
              let new_refresh = match token {
                Json::Object(fields) => match fields.get("refresh_token") {
                  Some(Json::String(s)) => s
                  _ => refresh_token
                }
                _ => refresh_token
              }
              let expires_in = match token {
                Json::Object(fields) => match fields.get("expires_in") {
                  Some(Json::Number(d, ..)) => d
                  _ => 0.0
                }
                _ => 0.0
              }
              match acct {
                Json::Object(fields) => {
                  let f2 : Map[String, Json] = Map([])
                  for k in fields.keys() {
                    f2[k] = fields[k]
                  }
                  f2["access_token"] = jstrv(access)
                  f2["refresh_token"] = jstrv(new_refresh)
                  f2["expires_at"] = jnum(now_ts() + expires_in)
                  match token {
                    Json::Object(t) => match t.get("scope") {
                      Some(Json::String(s)) => {
                        if s.trim().length() > 0 {
                          f2["scopes"] = jstrv(s)
                        }
                      }
                      _ => ()
                    }
                    _ => ()
                  }
                  self.save(jobj(f2))
                }
                _ => ()
              }
              Ok(access)
            }
            None => Err(AuthError("token refresh failed (HTTP error)"))
          }
        }
      }
    }
  }
}

///|
/// POST an x-www-form-urlencoded body; the JSON response, or None on an error status.
async fn post_form(url : String, fields : Json) -> Json? {
  let mut body = ""
  let keys : Array[String] = map_keys(as_map(fields))
  let mut i = 0
  while i < keys.length() {
    if i > 0 {
      body = body + "&"
    }
    body = body + url_encode(keys[i]) + "=" + url_encode(str_of_json(mgetv(as_map(fields), keys[i])))
    i = i + 1
  }
  let res = http_post(url, obj([("Content-Type", jstrv("application/x-www-form-urlencoded"))]).stringify(), body, false)
  match jget(res, "status") {
    Some(Json::Number(d, ..)) => {
      if d.to_int() >= 400 {
        None
      } else {
        match jget(res, "body") {
          Some(Json::String(s)) => match parse(s.to_string_view()) {
            Some(j) => Some(j)
            None => None
          }
          _ => None
        }
      }
    }
    _ => None
  }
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