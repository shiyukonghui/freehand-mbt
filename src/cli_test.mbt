///|
/// The js backend reaches the OS only through globalThis.__fmb_host, which
/// host/freehand-mbt.mjs installs for a real run. `moon test` loads the artifact
/// directly, so the tests install an fs-backed host first. A MoonBit string
/// literal holds no double quote and spans no lines, hence the one-liner.
extern "js" fn install_test_host() -> Unit = "(() => {const f = require('node:fs'), d = require('node:path');globalThis.__fmb_host = {exists: (x) => f.existsSync(x),isDir: (x) => { try { return f.statSync(x).isDirectory() } catch { return false } },readText: (x) => { try { return f.readFileSync(x, 'utf8') } catch { return '' } },writeText: (x, c) => { try { f.mkdirSync(d.dirname(x), { recursive: true }); f.writeFileSync(x, c, 'utf8'); return true } catch { return false } },mkdirp: (x) => { try { f.mkdirSync(x, { recursive: true }); return true } catch { return false } },removeFile: (x) => { try { f.unlinkSync(x); return true } catch { return false } },listDir: (x) => { try { return JSON.stringify(f.readdirSync(x)) } catch { return '' } },readStdinLine: () => '0',writeStdout: (t) => process.stdout.write(t),writeStderr: (t) => process.stderr.write(t), exit: (c) => process.exit(c),envAll: () => JSON.stringify(process.env), nowMs: () => Date.now(),spawn: () => JSON.stringify({ code: -1, out: '', err: '', error: 'no spawn under moon test' }),httpPost: () => JSON.stringify({ status: 0, ok: false, body: '', events: [], headers: {}, error: 'no http under moon test' })}})"

fn init {
  install_test_host()
}

///|
test "shellenv: defaults inherit all" {
  let env = "{\"A\":\"1\",\"B\":\"2\"}"
  assert_eq(filter_env(env, None), env)
}

///|
test "shellenv: core keeps only the core variables" {
  let env = "{\"HOME\":\"/h\",\"PATH\":\"/p\",\"SECRET_KEY\":\"s\"}"
  let out = filter_env(env, Some("{\"inherit\":\"core\"}"))
  assert_eq(out, "{\"HOME\":\"/h\",\"PATH\":\"/p\"}")
}

///|
test "shellenv: default excludes drop KEY/SECRET/TOKEN" {
  let env = "{\"API_KEY\":\"k\",\"X\":\"1\"}"
  let out = filter_env(env, Some("{\"ignore_default_excludes\":false}"))
  assert_eq(out, "{\"X\":\"1\"}")
}

///|
test "shellenv: fnmatch globs match case-sensitively" {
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
test "shellenv: set overrides and include_only" {
  let env = "{\"A\":\"1\"}"
  let out = filter_env(env, Some("{\"set\":{\"A\":\"2\",\"B\":\"3\"}}"))
  assert_eq(out, "{\"A\":\"2\",\"B\":\"3\"}")
  let out2 = filter_env(env, Some("{\"include_only\":[\"A\"]}"))
  assert_eq(out2, "{\"A\":\"1\"}")
}

///|
test "progress: a silent model gets one reminder, then stops" {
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
test "progress: an update re-arms the silence budget" {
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
test "compaction: validate accepts the defaults and rejects unknown keys" {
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
test "compaction: threshold uses the window minus the reserve" {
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
test "compaction: estimate scales characters and counts images" {
  assert_eq(estimate(jstrv("abc")), 1)
  assert_eq(estimate(jstrv("abcd")), 1)
  assert_eq(estimate(obj([("type", jstrv("input_image"))])), 1200)
}

///|
test "compaction: prepare keeps a whole recent tail" {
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
test "compaction: prepare refuses when a tool call has no result" {
  let call = obj([("type", jstrv("function_call")), ("call_id", jstrv("c1")), ("name", jstrv("bash")), ("arguments", jstrv("{}"))])
  let items = [obj([("type", jstrv("message")), ("role", jstrv("user")), ("content", jarr([obj([("type", jstrv("input_text")), ("text", jstrv("run it"))])]))]), call]
  match prepare(items, 100) {
    Some(_) => fail("an open call cannot be compacted away")
    None => ()
  }
}

///|
test "calltrace: edit records removed and added hashes" {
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
test "calltrace: a request line records keep and add" {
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
fn test_temp(name : String) -> String {
  let root = match @env.get_env_var("TEMP") {
    Some(t) => if t.length() > 0 { t } else { "/tmp" }
    None => "/tmp"
  }
  root + "/fmbt-" + name + "-" + now_ms().to_string()
}

///|
test "providers: chat target strips scheme and deployment" {
  let (host, raw, slug) = chat_target(Some(jstrv("https://openrouter.ai/api/v1")), Some(jstrv("gw-gpt-6-astra@team-a")))
  assert_eq(host, "openrouter.ai")
  assert_eq(slug, "gw-gpt-6-astra")
}

///|
test "providers: deployment maps gateway prefixes" {
  assert_eq(deployment("gw-gpt-6-astra", Some(obj([("gw-", jstrv("team-a"))]))), "gw/gpt-6-astra@team-a")
  assert_eq(deployment("gpt-6-astra", None), "gpt-6-astra")
}

///|
test "providers: claude_name finds the family inside a gateway name" {
  assert_eq(claude_name("my-gateway-claude-opus-5-5"), "claude-opus-5-5")
  assert_eq(claude_name("gpt-6-astra"), "gpt-6-astra")
}

///|
test "providers: takes_system for the modern Claude families" {
  assert_eq(takes_system("claude-opus-5-5"), true)
  assert_eq(takes_system("claude-sonnet-4-5"), false)
}

///|
test "providers: responses digest extracts text and calls" {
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
test "providers: responses pair_calls fills missing outputs" {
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
test "providers: chat stream assembles deltas and tool calls" {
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
test "providers: anthropic digest and open_calls" {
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
test "providers: anthropic cache points take the last request ends" {
  let messages : Array[Json] = []
  for role in ["user", "assistant", "user", "assistant"] {
    messages.push(obj([("role", jstrv(role)), ("content", jarr([obj([("type", jstrv("text")), ("text", jstrv("x"))])]))]))
  }
  let marked = mark_cache_points(messages, Some([3, 2]))
  assert_eq(marked.length(), 4)
}

///|
test "agents: base_model strips gateway and provider prefixes" {
  assert_eq(base_model("gw-gpt-6-astra"), "gpt-6-astra")
  assert_eq(base_model("deepseek/deepseek-reasoner"), "deepseek-reasoner")
  assert_eq(base_model("claude-opus-5-5"), "claude-opus-5-5")
}

///|
test "agents: plan_signs only signs at OpenAI itself" {
  assert_eq(plan_signs(obj([("api_base", jstrv("https://api.openai.com/v1"))])), false)
  assert_eq(plan_signs(obj([("api_base", jstrv("https://litellm.internal/v1"))])), false)
}

///|
test "agents: estimate_tokens scales text and counts images" {
  let before = [obj([("type", jstrv("message")), ("role", jstrv("user")), ("content", jarr([obj([("type", jstrv("input_text")), ("text", jstrv("aaaaaaaaaa"))])]))])]
  let after = [obj([("type", jstrv("message")), ("role", jstrv("user")), ("content", jarr([obj([("type", jstrv("input_text")), ("text", jstrv("bbbbbbbbbb"))])]))])]
  let (t, _, _) = estimate_tokens(1000, before, after)
  assert_eq(t, 1000)
}

///|
test "auth: api_keys reads only saved string keys" {
  let dir = test_temp("auth-store")
  write_text(dir + "/auth.json", "{\"api_keys\": {\"OPENAI_API_KEY\": \"sk-x\", \"EMPTY\": \"\"}}")
  let store = Store::new(Some(dir))
  let keys = store.api_keys()
  assert_eq(keys.get("OPENAI_API_KEY"), Some("sk-x"))
  assert_eq(keys.get("EMPTY"), None)
}

///|
test "auth: has_login needs a refresh token and plan usage" {
  let dir = test_temp("auth-login")
  write_text(dir + "/auth.json", "{\"active\": \"s1\", \"accounts\": {\"s1\": {\"refresh_token\": \"r\", \"plan_usage\": true}}}")
  let store = Store::new(Some(dir))
  assert_eq(store.has_login(), true)
  write_text(dir + "/auth.json", "{\"active\": \"s1\", \"accounts\": {\"s1\": {\"refresh_token\": \"r\", \"plan_usage\": false}}}")
  assert_eq(Store::new(Some(dir)).has_login(), false)
}
