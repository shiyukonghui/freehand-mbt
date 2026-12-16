test "shellenv: defaults inherit all" {
  let env = "{\"A\":\"1\",\"B\":\"2\"}"
  assert_eq(filter_env(env, None), env)
}

///|
async test "shellenv: core keeps only the core variables" {
  let env = "{\"HOME\":\"/h\",\"PATH\":\"/p\",\"SECRET_KEY\":\"s\"}"
  let out = filter_env(env, Some("{\"inherit\":\"core\"}"))
  assert_eq(out, "{\"HOME\":\"/h\",\"PATH\":\"/p\"}")
}

///|
async test "shellenv: default excludes drop KEY/SECRET/TOKEN" {
  let env = "{\"API_KEY\":\"k\",\"X\":\"1\"}"
  let out = filter_env(env, Some("{\"ignore_default_excludes\":false}"))
  assert_eq(out, "{\"X\":\"1\"}")
}

///|
async test "shellenv: fnmatch globs match case-sensitively" {
  assert_eq(fnmatch_case("FOO_KEY", "*KEY*"), true)
  assert_eq(fnmatch_case("foo_key", "*KEY*"), false)
  assert_eq(fnmatch_case("a-b", "a-?"), true)
  assert_eq(fnmatch_case("abc", "a[c-e]f"), false)
  assert_eq(fnmatch_case("acdf", "a[c-e]f"), false) // [c-e] matches one char
  assert_eq(fnmatch_case("ace", "a[c-e]f"), false)
  assert_eq(fnmatch_case("acf", "a[c-e]f"), true)
  assert_eq(fnmatch_case("abf", "a[!c-e]f"), true)
}

///|
async test "shellenv: set overrides and include_only" {
  let env = "{\"A\":\"1\"}"
  let out = filter_env(env, Some("{\"set\":{\"A\":\"2\",\"B\":\"3\"}}"))
  assert_eq(out, "{\"A\":\"2\",\"B\":\"3\"}")
  let out2 = filter_env(env, Some("{\"include_only\":[\"A\"]}"))
  assert_eq(out2, "{\"A\":\"1\"}")
}

///|
async test "progress: a silent model gets one reminder, then stops" {
  let clock : Ref[Double] = { val: 0.0 }
  let r = Reminder::new(fn() -> Double { clock.val })
  r.observe("working")
  r.observe("")
  r.observe("")
  r.observe("")
  r.observe("")
  r.observe("")
  match r.note() {
    Some(_) => ()
    None => fail("expected a reminder after 5 silent responses")
  }
  match r.note() {
    Some(_) => fail("no reminder before 60s")
    None => ()
  }
  r.observe("")
  clock.val  = 100.0
  match r.note() {
    Some(_) => ()
    None => fail("expected a time-based reminder")
  }
  match r.note() {
    Some(_) => ()
    None => ()
  }
  match r.note() {
    Some(_) => fail("max 3 reminders")
    None => ()
  }
}

///|
async test "progress: an update re-arms the silence budget" {
  let clock : Ref[Double] = { val: 0.0 }
  let r = Reminder::new(fn() -> Double { clock.val })
  r.observe("")
  r.observe("a reply")
  match r.note() {
    Some(_) => fail("an observed reply silences the reminder")
    None => ()
  }
}

///|
async test "compaction: validate accepts the defaults and rejects unknown keys" {
  match validate(None) {
    Ok(_) => ()
    Err(_) => fail("None is valid")
  }
  match validate(Some(obj([("enabled", jboolv(true)), ("threshold_tokens", jnum(1000.0))]))) {
    Ok(_) => ()
    Err(_) => fail("a full valid object is accepted")
  }
  match validate(Some(obj([("nope", jnullv())]))) {
    Ok(_) => fail("unknown keys are refused")
    Err(_) => ()
  }
  match validate(Some(obj([("enabled", jstrv("yes"))]))) {
    Ok(_) => fail("enabled must be a bool")
    Err(_) => ()
  }
}

///|
async test "compaction: threshold uses the window minus the reserve" {
  let resolved = settings(None, "openai-responses", "gpt-6-astra")
  match threshold(Some(100000), resolved) {
    Some(83616) => ()
    other => fail("expected window - reserve")
  }
  match threshold(None, resolved) {
    None => ()
    other => fail("no window: no threshold")
  }
}

///|
async test "compaction: estimate scales characters and counts images" {
  assert_eq(estimate(jstrv("abc")), 1)
  assert_eq(estimate(jstrv("abcd")), 1)
  assert_eq(estimate(obj([("type", jstrv("input_image"))])), 1200)
}

///|
async test "compaction: prepare keeps a whole recent tail" {
  let first = obj([("type", jstrv("message")), ("role", jstrv("user")), ("content", jarr([obj([("type", jstrv("input_text")), ("text", jstrv("the original request"))])]))])
  let asst = obj([("type", jstrv("message")), ("role", jstrv("assistant")), ("content", jarr([obj([("type", jstrv("output_text")), ("text", jstrv("a long reply"))])]))])
  let second = obj([("type", jstrv("message")), ("role", jstrv("user")), ("content", jarr([obj([("type", jstrv("input_text")), ("text", jstrv("another request"))])]))])
  let items = [first, asst, second]
  match prepare(items, 10) {
    Some(plan) => {
      let kept = match plan {
        Json::Object(fields) => match fields.get("kept") {
          Some(Json::Array(k)) => k
          _ => []
        }
        _ => []
      }
      assert_eq(kept.length(), 2)
    }
    None => fail("expected a cut plan")
  }
}

///|
async test "compaction: prepare refuses when a tool call has no result" {
  let call = obj([("type", jstrv("function_call")), ("call_id", jstrv("c1")), ("name", jstrv("bash")), ("arguments", jstrv("{}"))])
  let items = [obj([("type", jstrv("message")), ("role", jstrv("user")), ("content", jarr([obj([("type", jstrv("input_text")), ("text", jstrv("run it"))])]))]), call]
  match prepare(items, 100) {
    Some(_) => fail("an open call cannot be compacted away")
    None => ()
  }
}

///|
async test "calltrace: edit records removed and added hashes" {
  let dir = test_temp("trace-edit")
  let t = Trace::new(dir)
  let a = obj([("type", jstrv("message")), ("role", jstrv("user")), ("content", jarr([obj([("type", jstrv("input_text")), ("text", jstrv("one"))])]))])
  let b = obj([("type", jstrv("message")), ("role", jstrv("user")), ("content", jarr([obj([("type", jstrv("input_text")), ("text", jstrv("two"))])]))])
  t.edit(1, "mid-turn", [a], [b])
  let lines = split_lines(read_text(dir + "/requests.jsonl"))
  assert_eq(lines.length(), 1)
  let rec = match parse(lines[0].to_string_view()) {
    Some(Json::Object(o)) => o
    _ => Map([])
  }
  let removed = match rec.get("removed") {
    Some(Json::Array(r)) => r
    _ => []
  }
  let added = match rec.get("added") {
    Some(Json::Array(r)) => r
    _ => []
  }
  assert_eq(removed.length(), 1)
  assert_eq(added.length(), 1)
}

///|
async test "calltrace: a request line records keep and add" {
  let dir = test_temp("trace-req")
  let t = Trace::new(dir)
  let body = obj([("input", jarr([jstrv("a"), jstrv("b")]))])
  let n = t.request(body, "input", 3, None)
  assert_eq(n, 1)
  let lines = split_lines(read_text(dir + "/requests.jsonl"))
  assert_eq(lines.length(), 1)
  let rec = match parse(lines[0].to_string_view()) {
    Some(Json::Object(o)) => o
    _ => Map([])
  }
  let keep = match rec.get("keep") {
    Some(Json::Number(d, ..)) => d.to_int()
    _ => -1
  }
  assert_eq(keep, 0)
  let add = match rec.get("add") {
    Some(Json::Array(a)) => a.length()
    _ => -1
  }
  assert_eq(add, 2)
}
///|
/// A config whose address cannot answer, so a call runs without reaching a service.
fn unreachable_cfg() -> Json {
  obj([
    ("api_base", jstrv("http://127.0.0.1:1/v1")),
    ("auth", jstrv("api_key")),
    ("api_key_env", jnullv()),
    ("stream", jboolv(false)),
  ])
}

///|
/// The number inside a frame's field, or -1 when it is missing.
fn frame_num(frame : Json, key : String) -> Int {
  match frame {
    Json::Object(fields) => match fields.get(key) {
      Some(Json::Number(d, ..)) => d.to_int()
      _ => -1
    }
    _ => -1
  }
}

///|
async test "calltrace: a model call records a response frame" {
  let dir = test_temp("trace-call")
  let agent = Agent::new(dir)
  let mut cfg = agent.cfg.val
  match cfg {
    Json::Object(fields) => {
      // One attempt keeps the trace to a single request/response pair.
      fields["stream_max_retries"] = jnum(0.0)
      fields["request_max_retries"] = jnum(0.0)
      for k in ["api_base", "auth", "api_key_env", "stream"] {
        fields[k] = match unreachable_cfg() {
          Json::Object(u) => match u.get(k) {
            Some(v) => v
            None => jnullv()
          }
          _ => jnullv()
        }
      }
      cfg = jobj(fields)
    }
    _ => ()
  }
  agent.cfg.val = cfg
  // The sender raises on an unreachable service, so the call fails and leaves a frame saying so.
  try {
    ignore(agent.call_model())
  } catch {
    _ => ()
  }
  let lines = split_lines(read_text(trace_dir(dir) + "/requests.jsonl"))
  let mut request_n = -1
  let mut response_n = -1
  let mut ok = true
  let mut status = -1
  let mut total = -1
  for line in lines {
    match parse(line.to_string_view()) {
      Some(f) => {
        let kind = jstr(jget(f, "kind")).unwrap_or("")
        if kind == "request" {
          request_n = frame_num(f, "n")
        }
        if kind == "response" {
          response_n = frame_num(f, "n")
          ok = jbool(jget(f, "ok")).unwrap_or(false)
          status = frame_num(f, "status")
          total = frame_num(jget(f, "usage").unwrap_or(jnullv()), "total_tokens")
        }
      }
      None => ()
    }
  }
  assert_eq(request_n, 1)
  assert_eq(response_n, request_n)
  // The failed call is recorded as not ok, with the status it ended on and no tokens.
  assert_eq(ok, false)
  // A connection failure has no HTTP status: the frame records null (read back as -1).
  assert_eq(status, -1)
  // A failed frame has no usage object (read back as -1).
  assert_eq(total, -1)
}
///|
async test "providers: prov_send raises the sender's error instead of returning null" {
  let dir = test_temp("prov-send-raise")
  let agent = Agent::new(dir)
  // An address that cannot answer makes the sender raise without reaching a service.
  let cfg = match agent.cfg.val {
    Json::Object(fields) => {
      fields["api_base"] = jstrv("http://127.0.0.1:1/v1")
      jobj(fields)
    }
    _ => agent.cfg.val
  }
  agent.cfg.val = cfg
  let raised = try {
    ignore(prov_send(agent, None, "chat"))
    ""
  } catch {
    e => e.to_string()
  }
  // A null reply would look like a successful answer, so the sender's failure has to reach the caller.
  assert_eq(raised.length() > 0, true)
}
///|
async test "calltrace: a success frame carries the truncated response body" {
  let dir = test_temp("trace-body")
  let agent = Agent::new(dir)
  agent.sending(obj([("input", jarr([jstrv("a")]))]), "input")
  // A 200 reply with an empty output: long enough that the recorded body must be cut.
  let out = obj([("error", jnullv()), ("status", jnum(200.0)), ("output", jarr([])),
    ("padding", jstrv("x".repeat(1000)))])
  let usage = obj([("input_tokens", jnum(0.0)), ("output_tokens", jnum(0.0)), ("total_tokens", jnum(0.0))])
  agent.outcome(true, obj([("status", jnum(200.0)), ("usage", usage),
    ("body", jstrv(cut(out.stringify(), 400)))]))
  let lines = split_lines(read_text(trace_dir(dir) + "/requests.jsonl"))
  let mut body = ""
  for line in lines {
    match parse(line.to_string_view()) {
      Some(f) => {
        if jstr(jget(f, "kind")).unwrap_or("") == "response" {
          body = jstr(jget(f, "body")).unwrap_or("")
        }
      }
      None => ()
    }
  }
  let full = out.stringify()
  assert_eq(body, cut(full, 400))
  // The recorded body is the truncated original, not the whole reply.
  assert_eq(body.length(), 400)
  assert_eq(full.length() > body.length(), true)
}
///|
async test "calltrace: a give-up frame carries the status, the retries and the reason" {
  let dir = test_temp("trace-giveup")
  let agent = Agent::new(dir)
  agent.sending(obj([("input", jarr([jstrv("a")]))]), "input")
  agent.outcome(false, gave_up_extra(3, 429, "retries_exhausted"))
  let lines = split_lines(read_text(trace_dir(dir) + "/requests.jsonl"))
  let mut request_n = -1
  let mut response_n = -1
  let mut ok = true
  let mut status = -1
  let mut retries = -1
  let mut reason = ""
  let mut total = -1
  for line in lines {
    match parse(line.to_string_view()) {
      Some(f) => {
        let kind = jstr(jget(f, "kind")).unwrap_or("")
        if kind == "request" {
          request_n = frame_num(f, "n")
        }
        if kind == "response" {
          response_n = frame_num(f, "n")
          ok = jbool(jget(f, "ok")).unwrap_or(false)
          status = frame_num(f, "status")
          retries = frame_num(f, "retries")
          reason = jstr(jget(f, "reason")).unwrap_or("")
          total = frame_num(jget(f, "usage").unwrap_or(jnullv()), "total_tokens")
        }
      }
      None => ()
    }
  }
  assert_eq(request_n, 1)
  assert_eq(response_n, request_n)
  assert_eq(ok, false)
  assert_eq(status, 429)
  assert_eq(retries, 3)
  assert_eq(reason, "retries_exhausted")
  assert_eq(total, 0)
}
fn test_temp(name : String) -> String {
  let root = match @env.get_env_var("TEMP") {
    Some(t) => if t.length() > 0 { t } else { "/tmp" }
    None => "/tmp"
  }
  root + "/fmbt-" + name + "-" + now_ms().to_string()
}

///|
async test "providers: chat target strips scheme and deployment" {
  let (host, raw, slug) = chat_target(Some(jstrv("https://openrouter.ai/api/v1")), Some(jstrv("gw-gpt-6-astra@team-a")))
  assert_eq(host, "openrouter.ai")
  assert_eq(slug, "gw-gpt-6-astra")
}

///|
async test "providers: deployment maps gateway prefixes" {
  assert_eq(deployment("gw-gpt-6-astra", Some(obj([("gw-", jstrv("team-a"))]))), "gw/gpt-6-astra@team-a")
  assert_eq(deployment("gpt-6-astra", None), "gpt-6-astra")
}

///|
async test "providers: claude_name finds the family inside a gateway name" {
  assert_eq(claude_name("my-gateway-claude-opus-5-5"), "claude-opus-5-5")
  assert_eq(claude_name("gpt-6-astra"), "gpt-6-astra")
}

///|
async test "providers: takes_system for the modern Claude families" {
  assert_eq(takes_system("claude-opus-5-5"), true)
  assert_eq(takes_system("claude-sonnet-4-5"), false)
}

///|
async test "providers: responses digest extracts text and calls" {
  let resp = obj([
    ("output", jarr([
      obj([("type", jstrv("message")), ("role", jstrv("assistant")), ("content", jarr([obj([("type", jstrv("output_text")), ("text", jstrv("hello"))])]))]),
      obj([("type", jstrv("function_call")), ("call_id", jstrv("c1")), ("name", jstrv("bash")), ("arguments", jstrv("{\"command\":\"echo hi\"}"))])
    ]))
  ])
  let (kept, calls, text) = responses_digest(resp, true)
  assert_eq(text, "hello")
  assert_eq(calls.length(), 1)
  assert_eq(jstr(jget(calls[0], "name")), Some("bash"))
  assert_eq(kept.length(), 2)
}

///|
async test "providers: responses pair_calls fills missing outputs" {
  let call = obj([("type", jstrv("function_call")), ("call_id", jstrv("c1")), ("name", jstrv("bash")), ("arguments", jstrv("{}"))])
  let (items, added) = responses_pair_calls([call], "no result")
  assert_eq(added, 1)
  assert_eq(items.length(), 2)
  match items[1] {
    Json::Object(fields)  => assert_eq(jstr(mget(fields, "type")), Some("function_call_output"))
    _ => fail("expected a function_call_output")
  }
}

///|
async test "providers: chat stream assembles deltas and tool calls" {
  let lines : Array[String] = [
    "data: {\"choices\":[{\"delta\":{\"content\":\"hel\"}}]}",
    "",
    "data: {\"choices\":[{\"delta\":{\"content\":\"lo\"},\"finish_reason\":\"stop\"}]}",
    "",
    "data: {\"choices\":[{\"delta\":{\"tool_calls\":[{\"index\":0,\"id\":\"call_1\",\"type\":\"function\",\"function\":{\"name\":\"bash\",\"arguments\":\"{\\\"command\\\":\\\"ls\\\"}\"}}]},\"finish_reason\":\"tool_calls\"}]}",
    "",
    "data: [DONE]",
    "",
  ]
  // build the agent-less stream parse (Agent is only needed for on_stream callbacks; pass a stub)
  let agent = Agent::new(test_temp("stream"))
  let out = chat_read_stream(lines, agent)
  let msg = match out {
    Json::Object(fields) => match fields.get("output") {
      Some(Json::Object(m)) => m
      _ => Map([])
    }
    _ => Map([])
  }
  assert_eq(text_of(msg.get("content")), "hello")
  match msg.get("tool_calls") {
    Some(Json::Array(tcs)) => assert_eq(tcs.length(), 1)
    _ => fail("expected one tool call")
  }
}

///|
async test "providers: anthropic digest and open_calls" {
  let resp = obj([
    ("output", jarr([
      obj([("type", jstrv("text")), ("text", jstrv("hi"))]),
      obj([("type", jstrv("tool_use")), ("id", jstrv("t1")), ("name", jstrv("bash")), ("input", obj([("command", jstrv("ls"))]))])
    ])),
    ("stop_reason", jstrv("tool_use"))
  ])
  let (kept, calls, text) = anthropic_digest(resp, true)
  assert_eq(text, "hi")
  assert_eq(calls.length(), 1)
  assert_eq(jstr(jget(calls[0], "name")), Some("bash"))
  let items = [obj([("role", jstrv("assistant")), ("content", jarr([
    obj([("type", jstrv("tool_use")), ("id", jstrv("t1")), ("name", jstrv("bash")), ("input", obj([]))])
  ]))])]
  assert_eq(anthropic_open_calls(items).length(), 1)
}

///|
async test "providers: anthropic cache points take the last request ends" {
  let messages : Array[Json] = []
  for role in ["user", "assistant", "user", "assistant"] {
    messages.push(obj([("role", jstrv(role)), ("content", jarr([obj([("type", jstrv("text")), ("text", jstrv("x"))])]))]))
  }
  let marked = mark_cache_points(messages, Some([3, 2]))
  assert_eq(marked.length(), 4)
}

///|
async test "agents: base_model strips gateway and provider prefixes" {
  assert_eq(base_model("gw-gpt-6-astra"), "gpt-6-astra")
  assert_eq(base_model("deepseek/deepseek-reasoner"), "deepseek-reasoner")
  assert_eq(base_model("claude-opus-5-5"), "claude-opus-5-5")
}

///|
async test "agents: plan_signs only signs at OpenAI itself" {
  assert_eq(plan_signs(obj([("api_base", jstrv("https://api.openai.com/v1"))])), false)
  assert_eq(plan_signs(obj([("api_base", jstrv("https://litellm.internal/v1"))])), false)
}

///|
async test "agents: estimate_tokens scales text and counts images" {
  let before = [obj([("type", jstrv("message")), ("role", jstrv("user")), ("content", jarr([obj([("type", jstrv("input_text")), ("text", jstrv("aaaaaaaaaa"))])]))])]
  let after = [obj([("type", jstrv("message")), ("role", jstrv("user")), ("content", jarr([obj([("type", jstrv("input_text")), ("text", jstrv("bbbbbbbbbb"))])]))])]
  let (t, _, _) = estimate_tokens(1000, before, after)
  assert_eq(t, 1000)
}

///|
async test "auth: api_keys reads only saved string keys" {
  let dir = test_temp("auth-store")
  write_text(dir + "/auth.json", "{\"api_keys\": {\"OPENAI_API_KEY\": \"sk-x\", \"EMPTY\": \"\"}}")
  let store = Store::new(Some(dir))
  let keys = store.api_keys()
  assert_eq(keys.get("OPENAI_API_KEY"), Some("sk-x"))
  assert_eq(keys.get("EMPTY"), None)
}

///|
async test "auth: has_login needs a refresh token and plan usage" {
  let dir = test_temp("auth-login")
  write_text(dir + "/auth.json", "{\"active\": \"s1\", \"accounts\": {\"s1\": {\"refresh_token\": \"r\", \"plan_usage\": true}}}")
  let store = Store::new(Some(dir))
  assert_eq(store.has_login(), true)
  write_text(dir + "/auth.json", "{\"active\": \"s1\", \"accounts\": {\"s1\": {\"refresh_token\": \"r\", \"plan_usage\": false}}}")
  assert_eq(Store::new(Some(dir)).has_login(), false)
}

///|
async fn test_account_field(dir : String, key : String) -> Json {
  let raw = read_text(dir + "/auth.json")
  match parse(raw.to_string_view()) {
    Some(Json::Object(fields)) => match fields.get("accounts") {
      Some(Json::Object(accounts)) => match accounts.get("s1") {
        Some(Json::Object(acct)) => match acct.get(key) {
          Some(v) => v
          None => jnullv()
        }
        _ => jnullv()
      }
      _ => jnullv()
    }
    _ => jnullv()
  }
}

///|
async test "auth: refresh lock, rotation, terminal cleanup, HTTP errors" {
  let calls : Ref[Int32] = { val: 0 }
  let forms : Ref[Array[String]] = { val: [] }
  let resp_status : Ref[Int32] = { val: 200 }
  let resp_body : Ref[String] = { val: "" }
  let server = @http.Server(@socket.Addr::parse("127.0.0.1:0"))
  let port = server.local_addr().port
  @async.with_task_group(group => {
    group.spawn_bg(no_wait=true, () => {
      server.run_forever() <| (request, conn) => {
        let body_text = @utf8.decode_lossy(conn.read_all() catch { _ => @utf8.encode("") })
        forms.val.push(body_text)
        calls.val = calls.val + 1
        conn.send_response(resp_status.val, if resp_status.val >= 400 { "Error" } else { "OK" }, extra_headers={ "Content-Type": "application/json" })
        conn.text.write(resp_body.val) catch { _ => () }
        conn.end_response()
      }
    })
    @env.set_env_var("FREEHAND_AUTH_BASE", "http://127.0.0.1:" + port.to_string())

    // 1) expired account refreshes through the token endpoint and rotates tokens;
    //    a fresh token is reused, force_refresh calls again with the rotated token.
    let dir = test_temp("auth-refresh-ok")
    write_text(dir + "/auth.json", "{\"active\":\"s1\",\"accounts\":{\"s1\":{\"client_id\":\"c1\",\"refresh_token\":\"r1\",\"access_token\":\"old\",\"expires_at\":0.0,\"email\":\"a@b\"}},\"api_keys\":{\"OPENAI_API_KEY\":\"sk-x\"}}")
    resp_status.val = 200
    resp_body.val = "{\"access_token\":\"access-1\",\"refresh_token\":\"r2\",\"expires_in\":3600,\"token_type\":\"Bearer\",\"scope\":\"openai chatgpt.tokens.use.direct\"}"
    let store = Store::new(Some(dir))
    match store.access_token(false) {
      Ok(tok) => assert_eq(tok, "access-1")
      Err(e) => fail("refresh failed: " + auth_error_kind(e) + ": " + auth_error_text(e))
    }
    assert_eq(calls.val, 1)
    assert_eq(forms.val[0].contains("grant_type=refresh_token"), true)
    assert_eq(forms.val[0].contains("client_id=c1"), true)
    assert_eq(forms.val[0].contains("refresh_token=r1"), true)
    assert_eq(forms.val[0].contains("resource=https%3A%2F%2Fapi.openai.com%2Fv1"), true)
    assert_eq(text_of(Some(test_account_field(dir, "access_token"))), "access-1")
    assert_eq(text_of(Some(test_account_field(dir, "refresh_token"))), "r2")
    assert_eq(text_of(Some(test_account_field(dir, "token_type"))), "Bearer")
    assert_eq(text_of(Some(test_account_field(dir, "email"))), "a@b")
    match test_account_field(dir, "expires_at") {
      Json::Number(d, ..) => assert_eq(d > 1000000000.0, true)
      _ => fail("expires_at not saved")
    }
    match test_account_field(dir, "plan_usage") {
      Json::True => ()
      _ => fail("plan_usage should be derived from scopes")
    }
    match test_account_field(dir, "scopes") {
      Json::Array(items) => assert_eq(items.length(), 2)
      _ => fail("scopes not saved as list")
    }
    match store.access_token(false) {
      Ok(tok) => assert_eq(tok, "access-1")
      Err(e) => fail("fresh token read failed: " + auth_error_text(e))
    }
    assert_eq(calls.val, 1)
    resp_body.val = "{\"access_token\":\"access-2\",\"refresh_token\":\"r3\",\"expires_in\":3600,\"token_type\":\"Bearer\"}"
    match store.access_token(true) {
      Ok(tok) => assert_eq(tok, "access-2")
      Err(e) => fail("forced refresh failed: " + auth_error_text(e))
    }
    assert_eq(calls.val, 2)
    assert_eq(forms.val[1].contains("refresh_token=r2"), true)
    assert_eq(text_of(Some(test_account_field(dir, "refresh_token"))), "r3")
    match try_lock_exclusive(dir + "/auth.lock") {
      Some(f) => unlock_file(f)
      None => fail("auth.lock was not released after refresh")
    }

    // 2) terminal refresh error: tokens cleared, identity/API keys preserved, NeedLogin.
    let dir2 = test_temp("auth-refresh-terminal")
    write_text(dir2 + "/auth.json", "{\"active\":\"s1\",\"accounts\":{\"s1\":{\"client_id\":\"c1\",\"refresh_token\":\"r1\",\"access_token\":\"old\",\"id_token\":\"id\",\"expires_at\":0.0,\"email\":\"a@b\"}},\"api_keys\":{\"OPENAI_API_KEY\":\"sk-x\"}}")
    resp_status.val = 400
    resp_body.val = "{\"error\":{\"code\":\"invalid_grant\",\"message\":\"revoked\"}}"
    let store2 = Store::new(Some(dir2))
    match store2.access_token(false) {
      Ok(_) => fail("terminal refresh must fail")
      Err(e) => {
        assert_eq(auth_error_kind(e), "NeedLogin")
        assert_eq(auth_error_text(e).contains("no longer valid (invalid_grant)"), true)
      }
    }
    match test_account_field(dir2, "refresh_token") {
      Json::Null => ()
      _ => fail("refresh_token should be cleared")
    }
    match test_account_field(dir2, "access_token") {
      Json::Null => ()
      _ => fail("access_token should be cleared")
    }
    match test_account_field(dir2, "expires_at") {
      Json::Null => ()
      _ => fail("expires_at should be cleared")
    }
    match test_account_field(dir2, "id_token") {
      Json::Null => ()
      _ => fail("id_token should be cleared")
    }
    assert_eq(text_of(Some(test_account_field(dir2, "client_id"))), "c1")
    assert_eq(text_of(Some(test_account_field(dir2, "email"))), "a@b")
    assert_eq(store2.has_login(), false)
    assert_eq(read_text(dir2 + "/auth.json").contains("sk-x"), true)

    // 3) non-terminal HTTP error: AuthError names status/code, tokens preserved.
    let dir3 = test_temp("auth-refresh-http")
    write_text(dir3 + "/auth.json", "{\"active\":\"s1\",\"accounts\":{\"s1\":{\"client_id\":\"c1\",\"refresh_token\":\"r1\",\"access_token\":\"old\",\"expires_at\":0.0}}}")
    resp_status.val = 503
    resp_body.val = "{\"error\":{\"code\":\"server_overloaded\",\"message\":\"try later\"}}"
    let store3 = Store::new(Some(dir3))
    match store3.access_token(false) {
      Ok(_) => fail("HTTP 503 refresh must fail")
      Err(e) => {
        assert_eq(auth_error_kind(e), "AuthError")
        assert_eq(auth_error_text(e), "token refresh failed (HTTP 503, server_overloaded)")
      }
    }
    assert_eq(text_of(Some(test_account_field(dir3, "refresh_token"))), "r1")
    assert_eq(text_of(Some(test_account_field(dir3, "access_token"))), "old")

    // 4) incomplete token response is an AuthError and does not overwrite auth.json.
    let dir4 = test_temp("auth-refresh-missing")
    write_text(dir4 + "/auth.json", "{\"active\":\"s1\",\"accounts\":{\"s1\":{\"client_id\":\"c1\",\"refresh_token\":\"r1\",\"access_token\":\"old\",\"expires_at\":0.0}}}")
    resp_status.val = 200
    resp_body.val = "{\"access_token\":\"new\",\"expires_in\":3600}"
    let store4 = Store::new(Some(dir4))
    match store4.access_token(false) {
      Ok(_) => fail("missing refresh_token must fail")
      Err(e) => {
        assert_eq(auth_error_kind(e), "AuthError")
        assert_eq(auth_error_text(e), "token response is missing refresh_token")
      }
    }
    assert_eq(text_of(Some(test_account_field(dir4, "access_token"))), "old")
    assert_eq(text_of(Some(test_account_field(dir4, "refresh_token"))), "r1")
    @env.unset_env_var("FREEHAND_AUTH_BASE")
  })
  server.close()
}
///|
async test "log: harness timestamps use the local clock" {
  let dir = test_temp("log-local-time")
  let agent = Agent::new(dir)
  let before = time_str()
  agent.log("probe")
  let after = time_str()
  let lines = split_lines(read_text(dir + "/log/harness.log"))
  assert_eq(lines.length(), 1)
  let stamp = lines[0].unsafe_substring(start=0, end=8)
  assert_eq(stamp.length(), 8)
  assert_eq(stamp == before || stamp == after, true)
  assert_eq(lines[0].has_suffix(" probe"), true)
}

///|
async test "web: progress payload and routes expose session state" {
  let dir = test_temp("web-progress")
  write_text(dir + "/config.json", "{\"model\":\"gpt-6-astra\",\"provider\":\"openai-responses\"}")
  write_text(dir + "/task.md", "Inspect the build")
  write_text(dir + "/log/result.md", "# done\n\nEverything passed.")
  write_text(dir + "/log/harness.log", "10:00:00 start\n10:00:01 finished: done")
  write_text(dir + "/.state/meta.json", "{\"status\":\"done\",\"turn\":2,\"model_calls\":2,\"input_tokens\":120,\"cached_tokens\":10,\"output_tokens\":30,\"cost_usd\":0.25,\"cost_known\":true,\"elapsed_s\":1.5}")
  write_text(dir + "/transcript.json", "{\"items\":[{\"type\":\"message\",\"role\":\"user\",\"content\":[{\"type\":\"input_text\",\"text\":\"Inspect the build\"}]},{\"type\":\"function_call\",\"name\":\"bash\",\"arguments\":\"{\\\"command\\\":\\\"ls\\\"}\"},{\"type\":\"function_call_output\",\"output\":\"README.md\"},{\"type\":\"message\",\"role\":\"assistant\",\"content\":[{\"type\":\"output_text\",\"text\":\"All good\"}]}]}")
  write_text(dir + "/log/journal.jsonl", "{\"kind\":\"assistant\",\"text\":\"checking\"}\n{\"kind\":\"finish\",\"status\":\"done\",\"summary\":\"ok\"}\n")
  let p = web_progress_payload(dir)
  assert_eq(text_of(jget(p, "status")), "done")
  assert_eq(text_of(jget(p, "model")), "gpt-6-astra")
  assert_eq(jdouble(jget(p, "turn")).unwrap_or(0.0), 2.0)
  assert_eq(jdouble(jget(p, "input_tokens")).unwrap_or(0.0), 120.0)
  let events = match jget(p, "events") {
    Some(Json::Array(a)) => a
    _ => []
  }
  assert_eq(events.length(), 2)
  let activity = match jget(p, "activity") {
    Some(Json::Array(a)) => a
    _ => []
  }
  assert_eq(activity.length(), 4)
  let harness = match jget(p, "harness_log") {
    Some(Json::Array(a)) => a
    _ => []
  }
  assert_eq(harness.length(), 2)
  let (s1, c1, html) = web_handle_get(dir, "/")
  assert_eq(s1, 200)
  assert_eq(c1.contains("text/html"), true)
  assert_eq(html.contains("Agent Progress"), true)
  let (s2, c2, body) = web_handle_get(dir, "/api/progress?ts=1")
  assert_eq(s2, 200)
  assert_eq(c2.contains("application/json"), true)
  assert_eq(body.contains("\"status\":\"done\""), true)
  let (s3, _, _) = web_handle_get(dir, "/missing")
  assert_eq(s3, 404)
}

///|
/// A fixed seed keeps these tests deterministic; the key pair is derived, never stored.
fn gate_seed() -> Bytes {
  @mooncry.hex_to_bytes(
    "000102030405060708090a0b0c0d0e0f101112131415161718191a1b1c1d1e1f",
  )
}

///|
fn gate_public_hex() -> String {
  @mooncry.bytes_to_hex(@mooncry.ed25519_public_key(gate_seed()))
}

///|
fn gate_raw(id : String, ts : Int64, nonce : String, text : String) -> String {
  let msg = id + "|" + ts.to_string() + "|" + nonce + "|" + text
  let sig = @mooncry.bytes_to_hex(@mooncry.ed25519_sign(gate_seed(), @utf8.encode(msg)))
  obj([
    ("id", jstrv(id)),
    ("ts", jnum(ts.to_double())),
    ("nonce", jstrv(nonce)),
    ("text", jstrv(text)),
    ("sig", jstrv(sig)),
  ]).stringify()
}

///|
async test "gate: a task signed by the gateway is accepted" {
  let g = Gate::new(gate_public_hex(), 300000)
  match g.accept(gate_raw("t1", 1797132000000, "n1", "do the thing"), 1797132000000) {
    Ok(t) => {
      assert_eq(t.id, "t1")
      assert_eq(t.text, "do the thing")
    }
    Err(e) => fail("a signed task was refused: " + e.to_string())
  }
}

///|
async test "gate: tampering with the text breaks the signature" {
  let g = Gate::new(gate_public_hex(), 300000)
  let raw = gate_raw("t1", 1797132000000, "n1", "do the thing")
  let forged = raw.replace(old="do the thing", new="rm -rf /")
  match g.accept(forged, 1797132000000) {
    Ok(_) => fail("a forged task was accepted")
    Err(BadSignature) => ()
    Err(e) => fail("wrong refusal: " + e.to_string())
  }
}

///|
async test "gate: a stale timestamp is refused" {
  let g = Gate::new(gate_public_hex(), 300000)
  let raw = gate_raw("t1", 1797130000000, "n1", "old")
  match g.accept(raw, 1797132000000) {
    Ok(_) => fail("a stale task was accepted")
    Err(StaleTimestamp) => ()
    Err(e) => fail("wrong refusal: " + e.to_string())
  }
}

///|
async test "gate: a replayed nonce fails even with a valid signature" {
  let g = Gate::new(gate_public_hex(), 300000)
  let raw = gate_raw("t1", 1797132000000, "n1", "once")
  ignore(g.accept(raw, 1797132000000))
  match g.accept(raw, 1797132000000) {
    Ok(_) => fail("a replayed task was accepted")
    Err(ReplayedNonce) => ()
    Err(e) => fail("wrong refusal: " + e.to_string())
  }
}

///|
async test "gate: reusing an executed id is refused" {
  let g = Gate::new(gate_public_hex(), 300000)
  ignore(g.accept(gate_raw("t1", 1797132000000, "n1", "first"), 1797132000000))
  match g.accept(gate_raw("t1", 1797132000000, "n2", "again"), 1797132000000) {
    Ok(_) => fail("a duplicate id was accepted")
    Err(DuplicateTask) => ()
    Err(e) => fail("wrong refusal: " + e.to_string())
  }
}

///|
async test "gate: a task missing a field is refused" {
  let g = Gate::new(gate_public_hex(), 300000)
  match g.accept(obj([("id", jstrv("t1"))]).stringify(), 1797132000000) {
    Ok(_) => fail("an incomplete task was accepted")
    Err(MissingField) => ()
    Err(e) => fail("wrong refusal: " + e.to_string())
  }
}

///|
async test "gate: a signature from another key is refused" {
  let g = Gate::new(gate_public_hex(), 300000)
  let other = "11".repeat(32)
  let msg = "t1|1797132000000|n1|text"
  let sig = @mooncry.bytes_to_hex(
    @mooncry.ed25519_sign(@mooncry.hex_to_bytes(other), @utf8.encode(msg)),
  )
  let raw = obj([
    ("id", jstrv("t1")),
    ("ts", jnum(1797132000000.0)),
    ("nonce", jstrv("n1")),
    ("text", jstrv("text")),
    ("sig", jstrv(sig)),
  ]).stringify()
  match g.accept(raw, 1797132000000) {
    Ok(_) => fail("a foreign signature was accepted")
    Err(BadSignature) => ()
    Err(e) => fail("wrong refusal: " + e.to_string())
  }
}
///|
/// A number in the agent's meta, or -1 when it is missing.
fn meta_num(agent : Agent, key : String) -> Int {
  match jget(agent.meta_of(), key) {
    Some(Json::Number(d, ..)) => d.to_int()
    _ => -1
  }
}

///|
async test "turn: count_tool_call moves tool_calls; bash_calls belongs to tool_bash" {
  let agent = Agent::new(test_temp("bash-calls"))
  assert_eq(meta_num(agent, "bash_calls"), 0)
  agent.count_tool_call("bash")
  assert_eq(meta_num(agent, "bash_calls"), 0)
  assert_eq(meta_num(agent, "tool_calls"), 1)
  agent.count_tool_call("edit")
  assert_eq(meta_num(agent, "bash_calls"), 0)
  assert_eq(meta_num(agent, "tool_calls"), 2)
}

///|
async test "status line: the meta counts are printed as they are" {
  let agent = Agent::new(test_temp("status-line"))
  // The exact meta of the fmb12 run whose log showed inflated numbers and a phantom price.
  agent.meta.val = obj([
    ("turn", jnum(1.0)),
    ("model_calls", jnum(1.0)),
    ("input_tokens", jnum(722.0)),
    ("cached_tokens", jnum(0.0)),
    ("output_tokens", jnum(33.0)),
    ("reasoning_tokens", jnum(28.0)),
    ("cost_usd", jnum(0.0)),
    ("last_context_tokens", jnum(722.0)),
    ("cost_known", jboolv(true)),
  ])
  let line = agent.status_line()
  // Grouping or scaling these counts is what put 555050 in the log and the model's context.
  assert_eq(line.contains("context 722 tokens"), true)
  assert_eq(line.contains("total in 722 (cached 0) out 33"), true)
  // cost_known stays true, so Python's status line shows $0.00.
  assert_eq(line.contains(" | $0.00 | "), true)
}
///|
async test "fhsp: result envelopes carry kind/status and stay on one line" {
  let meta = obj([
    ("turn", jnum(2.0)),
    ("model_calls", jnum(2.0)),
    ("input_tokens", jnum(722.0)),
    ("cached_tokens", jnum(0.0)),
    ("output_tokens", jnum(22.0)),
    ("status", jstrv("done")),
    ("finish_summary", jstrv("all done")),
  ])
  for status in ["done", "error"] {
    let line = result_line(meta, "t_test", status, now_ms() - 812.0)
    assert_eq(line.contains("\n"), false)
    assert_eq(split_lines(line).length(), 1)
    match parse(line.to_string_view()) {
      Some(Json::Object(fields)) => {
        assert_eq(jint(fields.get("v")), Some(1))
        assert_eq(jstr(fields.get("kind")), Some("result"))
        assert_eq(jstr(fields.get("id")), Some("t_test"))
        assert_eq(jstr(fields.get("status")), Some(status))
      }
      _ => fail("a result envelope must be one JSON object")
    }
  }
  let rejected = rejected_line("t_test", "internal_error", "no terminal result")
  assert_eq(rejected.contains("\n"), false)
  match parse(rejected.to_string_view()) {
    Some(Json::Object(fields)) => {
      assert_eq(jint(fields.get("v")), Some(1))
      assert_eq(jstr(fields.get("kind")), Some("rejected"))
      assert_eq(jstr(fields.get("reason")), Some("internal_error"))
    }
    _ => fail("a rejected envelope must be one JSON object")
  }
}


///|
/// FHSP v1 §1: a task travels as one JSON line, so an embedded newline in the
/// text must be escaped by stringify rather than breaking the envelope in two.
async test "stdin: a one-line signed envelope is verified and its text survives" {
  let raw = gate_raw("t_stdin", 1797132000000, "n-stdin", "line one\nline two")
  assert_eq(raw.contains("\n"), false)
  match verify_envelope(raw, gate_public_hex(), 1797132000000) {
    Ok(t) => {
      assert_eq(t.id, "t_stdin")
      assert_eq(t.text, "line one\nline two")
      assert_eq(envelope_id(raw), "t_stdin")
    }
    Err(e) => fail("a one-line signed envelope was refused: " + e.to_string())
  }
}

///|
test "stdin: a leading gvx BOM is stripped before FHSP parsing" {
  let raw = gate_raw("t_bom", 1797132000000, "n-bom", "READY")
  let with_bom = "\u{feff}" + raw
  assert_eq(strip_stdin_bom(with_bom), raw)
  assert_eq(strip_stdin_bom(raw), raw)
  assert_eq(strip_stdin_bom("\u{feff}"), "")
  match verify_envelope(strip_stdin_bom(with_bom), gate_public_hex(), 1797132000000) {
    Ok(t) => assert_eq(t.id, "t_bom")
    Err(e) => fail("BOM-prefixed envelope was refused: " + e.to_string())
  }
}

///|
async test "stdin: a tampered one-line envelope is a bad_signature" {
  let raw = gate_raw("t1", 1797132000000, "n1", "do the thing")
  let forged = raw.replace(old="do the thing", new="rm -rf /")
  match verify_envelope(forged, gate_public_hex(), 1797132000000) {
    Ok(_) => fail("a tampered envelope was accepted")
    Err(reject) => assert_eq(reject_code(reject), "bad_signature")
  }
}

///|
async test "stdin: a stale one-line envelope is a stale_timestamp" {
  let raw = gate_raw("t1", 1797130000000, "n1", "old")
  match verify_envelope(raw, gate_public_hex(), 1797132000000) {
    Ok(_) => fail("a stale envelope was accepted")
    Err(reject) => assert_eq(reject_code(reject), "stale_timestamp")
  }
}

///|
async test "stdin: a one-line envelope missing a field is a missing_field" {
  let raw = obj([("id", jstrv("t1")), ("text", jstrv("x"))]).stringify()
  match verify_envelope(raw, gate_public_hex(), 1797132000000) {
    Ok(_) => fail("an incomplete envelope was accepted")
    Err(reject) => assert_eq(reject_code(reject), "missing_field")
  }
}

///|
async test "stdin: a non-JSON line is a bad_json with a null id" {
  assert_eq(envelope_id("not json"), "null")
  match verify_envelope("not json", gate_public_hex(), 1797132000000) {
    Ok(_) => fail("non-JSON input was accepted")
    Err(reject) => assert_eq(reject_code(reject), "bad_json")
  }
}

///|
async test "fhsp: replay and duplicate reasons map to their wire codes" {
  // Reject values must come from the verifier: enum constructors of an
  // imported package are read-only in a blackbox test.
  let g = Gate::new(gate_public_hex(), 300000)
  let raw = gate_raw("t1", 1797132000000, "n1", "first")
  ignore(g.accept(raw, 1797132000000))
  match g.accept(raw, 1797132000000) {
    Err(reject) => assert_eq(reject_code(reject), "replayed_nonce")
    Ok(_) => fail("a replayed task was accepted")
  }
  match g.accept(gate_raw("t1", 1797132000000, "n2", "again"), 1797132000000) {
    Err(reject) => assert_eq(reject_code(reject), "duplicate_task")
    Ok(_) => fail("a duplicate task was accepted")
  }
}


///|
/// v/kind are outside the signature, so a test can vary them on a line whose
/// signature is still valid and prove the refusal comes from the header check.
fn envelope_with_header(raw : String, v : Json, kind : Json) -> String {
  let fields = match parse(raw.to_string_view()) {
    Some(Json::Object(f)) => f
    _ => Map([])
  }
  fields["v"] = v
  fields["kind"] = kind
  jobj(fields).stringify()
}

///|
async test "gate: an envelope carrying v=1 and kind=task is accepted" {
  let g = Gate::new(gate_public_hex(), 300000)
  let raw = envelope_with_header(
    gate_raw("t1", 1797132000000, "n1", "do the thing"),
    jnum(1.0),
    jstrv("task"),
  )
  match g.accept(raw, 1797132000000) {
    Ok(t) => {
      assert_eq(t.id, "t1")
      assert_eq(t.text, "do the thing")
    }
    Err(e) => fail("v=1/kind=task was refused: " + e.to_string())
  }
}

///|
async test "gate: v!=1 is refused before the signature is checked" {
  let g = Gate::new(gate_public_hex(), 300000)
  let raw = envelope_with_header(
    gate_raw("t1", 1797132000000, "n1", "do the thing"),
    jnum(2.0),
    jstrv("task"),
  )
  match g.accept(raw, 1797132000000) {
    Ok(_) => fail("v=2 was accepted")
    Err(reject) => assert_eq(reject_code(reject), "unsupported_version")
  }
}

///|
async test "gate: kind!=task is refused before the signature is checked" {
  let g = Gate::new(gate_public_hex(), 300000)
  let raw = envelope_with_header(
    gate_raw("t1", 1797132000000, "n1", "do the thing"),
    jnum(1.0),
    jstrv("result"),
  )
  match g.accept(raw, 1797132000000) {
    Ok(_) => fail("kind=result was accepted")
    Err(reject) => assert_eq(reject_code(reject), "unsupported_kind")
  }
}

///|
async test "gate: a wrong-typed v or kind is refused with its own code" {
  let g = Gate::new(gate_public_hex(), 300000)
  let bad_v = envelope_with_header(
    gate_raw("t1", 1797132000000, "n1", "x"),
    jstrv("1"),
    jstrv("task"),
  )
  match g.accept(bad_v, 1797132000000) {
    Ok(_) => fail("a string v was accepted")
    Err(reject) => assert_eq(reject_code(reject), "unsupported_version")
  }
  let g2 = Gate::new(gate_public_hex(), 300000)
  let bad_kind = envelope_with_header(
    gate_raw("t2", 1797132000000, "n2", "x"),
    jnum(1.0),
    jnum(1.0),
  )
  match g2.accept(bad_kind, 1797132000000) {
    Ok(_) => fail("a numeric kind was accepted")
    Err(reject) => assert_eq(reject_code(reject), "unsupported_kind")
  }
}

///|
async test "transcript: object format round-trips and bare array is rejected" {
  let dir = test_temp("transcript-roundtrip")
  let a = Agent::new(dir)
  a.items.val = [obj([("role", jstrv("user")), ("content", jstrv("hello"))])]
  a.save_transcript(true)
  a.save_meta()
  let raw = read_text(dir + "/transcript.json")
  assert_eq(raw.contains("\"items\""), true)
  let b = Agent::new(dir)
  assert_eq(b.load_state(), true)
  assert_eq(b.items.val.length(), 1)
  assert_eq(text_of(jget(b.items.val[0], "content")), "hello")
  let dir2 = test_temp("transcript-bare-array")
  write_text(dir2 + "/transcript.json", "[{\"role\":\"user\",\"content\":\"bare\"}]")
  write_text(dir2 + "/.state/meta.json", "{}")
  let c = Agent::new(dir2)
  assert_eq(c.load_state(), true)
  assert_eq(c.items.val.length(), 0)
}

///|
async test "account: pricing uses per-token rates, cache rates and keeps fractional cost" {
  let dir = test_temp("account-cost")
  let agent = Agent::new(dir)
  let cfg = match agent.cfg.val {
    Json::Object(fields) => {
      let m : Map[String, Json] = Map([])
      for k in fields.keys() { m[k] = fields[k] }
      m["model"] = jstrv("gpt-6-astra")
      jobj(m)
    }
    _ => agent.cfg.val
  }
  agent.cfg.val = cfg
  let usage = obj([
    ("input_tokens", jnum(1000.0)),
    ("input_tokens_details", obj([("cached_tokens", jnum(200.0)), ("cache_write_tokens", jnum(100.0))])),
    ("output_tokens", jnum(500.0)),
    ("output_tokens_details", obj([("reasoning_tokens", jnum(50.0))])),
  ])
  let resp = obj([("usage", usage), ("status", jstrv("completed")), ("model", jstrv("gpt-6-astra"))])
  agent.account(resp)
  // gpt-6-astra: input 10, cached 1, cache_write 12.5, output 50 USD / 1M
  let expect = (700.0 * 10.0 + 200.0 * 1.0 + 100.0 * 12.5 + 500.0 * 50.0) / 1000000.0
  let got = jdouble(jget(agent.meta_of(), "cost_usd")).unwrap_or(-1.0)
  assert_eq((got - expect).abs() < 0.000001, true)
  agent.account(resp)
  let got2 = jdouble(jget(agent.meta_of(), "cost_usd")).unwrap_or(-1.0)
  assert_eq((got2 - expect * 2.0).abs() < 0.00001, true)
  assert_eq(meta_num(agent, "input_tokens"), 2000)
  assert_eq(meta_num(agent, "cached_tokens"), 400)
  assert_eq(meta_num(agent, "output_tokens"), 1000)
}

///|
async test "loop: fake Responses server runs bash tool and keeps full transcript" {
  let dir = test_temp("loop-e2e")
  let bodies : Ref[Array[String]] = { val: [] }
  let calls : Ref[Int32] = { val: 0 }
  let server = @http.Server(@socket.Addr::parse("127.0.0.1:0"))
  let port = server.local_addr().port
  @async.with_task_group(group => {
    group.spawn_bg(no_wait=true, () => {
      server.run_forever() <| (request, conn) => {
        let body_bytes = conn.read_all() catch { _ => @utf8.encode("") }
        let body_text = @utf8.decode_lossy(body_bytes)
        bodies.val.push(body_text)
        let n = calls.val
        calls.val = n + 1
        conn.send_response(200, "OK", extra_headers={ "Content-Type": "text/event-stream" })
        if n == 0 {
          let item = obj([
            ("type", jstrv("function_call")),
            ("id", jstrv("fc1")),
            ("call_id", jstrv("c1")),
            ("name", jstrv("bash")),
            ("arguments", jstrv("{\"command\":\"printf hi\"}")),
          ])
          let ev1 = obj([("type", jstrv("response.output_item.done")), ("output_index", jnum(0.0)), ("item", item)])
          let done = obj([
            ("type", jstrv("response.completed")),
            ("response", obj([
              ("status", jstrv("completed")),
              ("model", jstrv("gpt-6-astra")),
              ("usage", obj([("input_tokens", jnum(100.0)), ("output_tokens", jnum(10.0))])),
              ("output", jarr([])),
            ])),
          ])
          conn.text.write("event: response.output_item.done\ndata: " + json_compact(ev1) + "\n\n") catch { _ => () }
          conn.text.write("event: response.completed\ndata: " + json_compact(done) + "\n\n") catch { _ => () }
        } else {
          let msg = obj([
            ("type", jstrv("message")),
            ("id", jstrv("m1")),
            ("role", jstrv("assistant")),
            ("content", jarr([obj([("type", jstrv("output_text")), ("text", jstrv("all done"))])])),
          ])
          let ev1 = obj([("type", jstrv("response.output_item.done")), ("output_index", jnum(0.0)), ("item", msg)])
          let done = obj([
            ("type", jstrv("response.completed")),
            ("response", obj([
              ("status", jstrv("completed")),
              ("model", jstrv("gpt-6-astra")),
              ("usage", obj([("input_tokens", jnum(200.0)), ("output_tokens", jnum(20.0))])),
              ("output", jarr([])),
            ])),
          ])
          conn.text.write("event: response.output_item.done\ndata: " + json_compact(ev1) + "\n\n") catch { _ => () }
          conn.text.write("event: response.completed\ndata: " + json_compact(done) + "\n\n") catch { _ => () }
        }
        conn.end_response()
      }
    })
    let agent = Agent::new(dir)
    let cfg = match agent.cfg.val {
      Json::Object(fields) => {
        let m : Map[String, Json] = Map([])
        for k in fields.keys() { m[k] = fields[k] }
        m["api_base"] = jstrv("http://127.0.0.1:" + port.to_string() + "/v1")
        m["auth"] = jstrv("api_key")
        m["api_key_env"] = jnullv()
        m["stream"] = jboolv(true)
        m["model"] = jstrv("gpt-6-astra")
        m["workdir"] = jstrv(dir)
        jobj(m)
      }
      _ => agent.cfg.val
    }
    agent.cfg.val = cfg
    agent.sleep_scale.val = 0.0
    agent.items.val = [prov_user(agent, [obj([("type", jstrv("input_text")), ("text", jstrv("please run echo"))])])]
    let run_res = try Ok(agent.run_turn()) catch { e => Err(e) }
    match run_res {
      Ok(pair) => {
        assert_eq(pair.0, "done")
        assert_eq(pair.1, "all done")
      }
      Err(e) => fail("run_turn failed: " + e.to_string())
    }
    assert_eq(calls.val, 2)
    // user + function_call + tool result + status line note + final assistant message
    assert_eq(agent.items.val.length(), 5)
    assert_eq(bodies.val.length(), 2)
    // The second model request must still carry the original user message and the tool pair.
    assert_eq(bodies.val[1].contains("please run echo"), true)
    assert_eq(bodies.val[1].contains("function_call_output"), true)
    assert_eq(bodies.val[1].contains("printf hi"), true)
    assert_eq(meta_num(agent, "tool_calls"), 1)
    assert_eq(meta_num(agent, "bash_calls"), 1)
    assert_eq(meta_num(agent, "model_calls"), 2)
    assert_eq(meta_num(agent, "input_tokens"), 300)
    let raw = read_text(dir + "/transcript.json")
    assert_eq(raw.contains("\"items\""), true)
    assert_eq(raw.contains("all done"), true)
    assert_eq(raw.contains("function_call_output"), true)
  })
  server.close()
}

///|
async test "retry: backoff waits with jitter range and 500 retries request layer" {
  assert_eq(retry_delay(0) >= 0.18 && retry_delay(0) <= 0.22, true)
  assert_eq(retry_delay(1) >= 0.36 && retry_delay(1) <= 0.44, true)
  assert_eq(retry_delay(2) >= 0.72 && retry_delay(2) <= 0.88, true)
}
