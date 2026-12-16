///|
/// Minimal read-only Web progress viewer for a freehand-mbt session.
/// Served by `freehand-mbt --session DIR --web PORT`; polls session files on each request.

///|
pub const PROGRESS_HTML : String = "<!doctype html>\n<html lang=\"zh-CN\"><head><meta charset=\"utf-8\"><meta name=\"viewport\" content=\"width=device-width, initial-scale=1\">\n<title>freehand-mbt · Agent Progress</title>\n<style>\n*{box-sizing:border-box}body{margin:0;font-family:ui-sans-serif,system-ui,-apple-system,\"Segoe UI\",sans-serif;background:#0f1115;color:#e6e8ee}\nheader{padding:18px 24px;border-bottom:1px solid #252a36;display:flex;flex-wrap:wrap;gap:12px;align-items:center;justify-content:space-between;position:sticky;top:0;background:#0f1115ee;backdrop-filter:blur(8px);z-index:2}\nh1{font-size:18px;margin:0;font-weight:650}.muted{color:#8b93a7;font-size:12px}\n#badge{padding:5px 12px;border-radius:999px;background:#263043;font-size:12px;font-weight:650;letter-spacing:.02em}\n.run{background:#173b2e!important;color:#7ee2b8}.done{background:#173b2e!important;color:#7ee2b8}.err{background:#4a2026!important;color:#ff9aa5}.idle{background:#2a2d3a!important;color:#aab2c5}\nmain{max-width:1180px;margin:0 auto;padding:20px 24px;display:grid;gap:16px}\n.cards{display:grid;grid-template-columns:repeat(auto-fit,minmax(145px,1fr));gap:10px}\n.card{background:#171b24;border:1px solid #262c3a;border-radius:12px;padding:12px 14px}.card .k{font-size:11px;color:#8b93a7;text-transform:uppercase;letter-spacing:.06em}.card .v{font-size:19px;font-weight:650;margin-top:5px;word-break:break-word}\nsection{background:#171b24;border:1px solid #262c3a;border-radius:12px;overflow:hidden}\nsection h2{font-size:13px;margin:0;padding:11px 14px;border-bottom:1px solid #262c3a;color:#aab2c5;font-weight:600;display:flex;justify-content:space-between}\n.body{padding:12px 14px;max-height:420px;overflow:auto}\npre{white-space:pre-wrap;word-break:break-word;margin:0;font-family:ui-monospace,SFMono-Regular,Consolas,monospace;font-size:12.5px;line-height:1.55}\n.ev{padding:7px 0;border-bottom:1px dashed #252a36;font-size:13px;line-height:1.5}.ev:last-child{border:0}.tag{display:inline-block;min-width:92px;color:#7aa2ff;font-size:11px;font-weight:650;margin-right:8px}\n.task{white-space:pre-wrap;font-size:13px;line-height:1.55;color:#cdd3e2}.ev.tool .tag{color:#f7c873}.ev.result .tag{color:#7ee2b8}.ev.err .tag{color:#ff8d9b}\n.row{display:flex;gap:12px;align-items:baseline}.idx{color:#5d667c;font-size:11px;min-width:24px}\n#err{color:#ff9aa5;font-size:12px}\n</style></head><body>\n<header><div><h1>freehand-mbt <span class=\"muted\">Agent Progress</span></h1><div class=\"muted\" id=\"session\">—</div></div><div style=\"display:flex;gap:10px;align-items:center\"><span id=\"err\"></span><span id=\"badge\" class=\"idle\">loading</span></div></header>\n<main>\n<div class=\"cards\">\n<div class=\"card\"><div class=\"k\">Turn</div><div class=\"v\" id=\"turn\">—</div></div>\n<div class=\"card\"><div class=\"k\">Model calls</div><div class=\"v\" id=\"model_calls\">—</div></div>\n<div class=\"card\"><div class=\"k\">Input tokens</div><div class=\"v\" id=\"input_tokens\">—</div></div>\n<div class=\"card\"><div class=\"k\">Cached</div><div class=\"v\" id=\"cached_tokens\">—</div></div>\n<div class=\"card\"><div class=\"k\">Output tokens</div><div class=\"v\" id=\"output_tokens\">—</div></div>\n<div class=\"card\"><div class=\"k\">Cost</div><div class=\"v\" id=\"cost\">—</div></div>\n<div class=\"card\"><div class=\"k\">Elapsed</div><div class=\"v\" id=\"elapsed\">—</div></div>\n<div class=\"card\"><div class=\"k\">Updated</div><div class=\"v\" id=\"updated\" style=\"font-size:13px\">—</div></div>\n</div>\n<section><h2>Task</h2><div class=\"body\"><div class=\"task\" id=\"task\">—</div></div></section>\n<section><h2>Final result <span class=\"muted\" id=\"result-hint\"></span></h2><div class=\"body\"><pre id=\"result\">—</pre></div></section>\n<section><h2>Recent events <span class=\"muted\" id=\"events-count\"></span></h2><div class=\"body\" id=\"events\"></div></section>\n<section><h2>Conversation activity <span class=\"muted\" id=\"activity-count\"></span></h2><div class=\"body\" id=\"activity\"></div></section>\n<section><h2>Harness log</h2><div class=\"body\"><pre id=\"harness\">—</pre></div></section>\n</main>\n<script>\nconst $ = (id) => document.getElementById(id);\nconst esc = (s) => String(s == null ? \"\" : s).replace(/[&<>\"]/g, c => ({\"&\":\"&amp;\",\"<\":\"&lt;\",\">\":\"&gt;\",\"\\\"\":\"&quot;\"}[c]));\nfunction n(v, d){ if (v === undefined || v === null || v === \"\") return \"—\"; if (typeof d === \"number\") return Number(v).toFixed(d); return String(v); }\nfunction fmtCost(d){ if (!d.cost_known) return \"unknown\"; const c = Number(d.cost_usd || 0); return \"$\" + c.toFixed(4); }\nfunction kindSummary(ev){\n  const k = ev.kind || \"\"; const t = ev.text || ev.summary || \"\";\n  if (k === \"user\") return [\"user\", t || (ev.context_only ? \"(context)\" : \"\")];\n  if (k === \"assistant\") return [\"assistant\", t];\n  if (k === \"tool_call\") return [\"tool\", (ev.tool || \"\") + \" \" + (ev.args || \"\")];\n  if (k === \"tool_result\") return [\"result\", (ev.tool || \"\") + \" exit=\" + ev.exit_code + \" chars=\" + ev.chars + (ev.killed ? \" killed\" : \"\")];\n  if (k === \"model_call\") return [\"model\", \"in=\" + ev.input_tokens + \" cached=\" + ev.cached_tokens + \" out=\" + ev.output_tokens + \" cost=\" + (ev.cost_usd == null ? \"?\" : ev.cost_usd)];\n  if (k === \"finish\") return [\"finish\", (ev.status || \"\") + \" \" + (ev.summary || \"\").slice(0,160)];\n  if (k === \"refusal\" || k === \"tool_error\" || k === \"compaction_failed\" || k === \"transcript_revert\") return [\"err\", k + \" \" + (ev.error || \"\")];\n  if (k === \"retry\") return [\"retry\", (ev.reason || \"\") + \" wait=\" + ev.wait_s + \"s (\" + (ev.layer || \"\") + \")\"];\n  if (k === \"progress_reminder\") return [\"progress\", \"count=\" + ev.count];\n  return [k, JSON.stringify(ev).slice(0,260)];\n}\nfunction renderActivity(items){\n  const box = $(\"activity\"); $(\"activity-count\").textContent = items.length ? \"(\" + items.length + \")\" : \"\";\n  if (!items.length){ box.innerHTML = \"<span class=task style=\\\"color:#8b93a7\\\">暂无对话记录</span>\"; return; }\n  box.innerHTML = items.map((it, i) => {\n    const role = it.role || it.kind || \"\";\n    let cls = \"\", label = role, body = it.text || \"\";\n    if (it.kind === \"tool_call\"){ cls=\"tool\"; label=\"tool call\"; body=(it.name||\"\") + \" \" + (it.arguments||\"\"); }\n    if (it.kind === \"tool_result\"){ cls=\"result\"; label=\"tool result\"; body=it.output||\"\"; }\n    if (it.kind === \"text\"){ label=role || \"text\"; }\n    return \"<div class=ev \" + cls + \"><div><span class=tag>\" + esc(label) + \"</span><span class=idx>#\" + (i+1) + \"</span></div><pre>\" + esc(body) + \"</pre></div>\";\n  }).join(\"\");\n}\nfunction renderEvents(events){\n  const box = $(\"events\"); $(\"events-count\").textContent = events.length ? \"(\" + events.length + \")\" : \"\";\n  if (!events.length){ box.innerHTML = \"<span class=task style=\\\"color:#8b93a7\\\">暂无事件</span>\"; return; }\n  box.innerHTML = events.slice().reverse().map(ev => { const [label, text] = kindSummary(ev); const cls = (label===\"tool\"||label===\"result\"||label===\"err\"||label===\"retry\") ? label : \"\";\n    return \"<div class=ev \" + cls + \"><span class=tag>\" + esc(label) + \"</span><span>\" + esc(text) + \"</span></div>\"; }).join(\"\");\n}\nasync function tick(){\n  try {\n    const r = await fetch(\"/api/progress?ts=\" + Date.now(), {cache:\"no-store\"});\n    if (!r.ok) throw new Error(\"HTTP \" + r.status);\n    const d = await r.json();\n    $(\"err\").textContent = \"\";\n    const st = String(d.status || \"unknown\");\n    const badge = $(\"badge\"); badge.textContent = st; badge.className = (st === \"done\" ? \"done\" : (st === \"running\" || st === \"pending\" ? \"run\" : (st === \"error\" || st.indexOf(\"stopped\") === 0 ? \"err\" : \"idle\")));\n    $(\"session\").textContent = (d.session || \"\") + (d.model ? \" · \" + d.model : \"\") + (d.provider ? \" · \" + d.provider : \"\");\n    $(\"turn\").textContent = n(d.turn); $(\"model_calls\").textContent = n(d.model_calls);\n    $(\"input_tokens\").textContent = n(d.input_tokens); $(\"cached_tokens\").textContent = n(d.cached_tokens); $(\"output_tokens\").textContent = n(d.output_tokens);\n    $(\"cost\").textContent = fmtCost(d);\n    $(\"elapsed\").textContent = d.elapsed_s == null ? \"—\" : (Number(d.elapsed_s)).toFixed(1) + \"s\";\n    $(\"updated\").textContent = new Date().toLocaleTimeString();\n    $(\"task\").textContent = d.task || \"—\";\n    $(\"result\").textContent = d.result || \"—\";\n    $(\"result-hint\").textContent = (d.status === \"done\" || d.status === \"error\" || String(d.status).indexOf(\"stopped\") === 0) ? \"\" : \"（运行结束后生成）\";\n    renderEvents(d.events || []); renderActivity(d.activity || []);\n    $(\"harness\").textContent = (d.harness_log || []).join(\"\\n\") || \"—\";\n  } catch (e) { $(\"err\").textContent = \"刷新失败: \" + e.message; }\n}\ntick(); setInterval(tick, 1000);\n</script></body></html>"

fn web_num_field(obj : Json, key : String) -> Json {
  jgetv(obj, key)
}

fn web_last_lines(text : String, max_n : Int32) -> Array[Json] {
  let all = split_lines(text)
  let out : Array[Json] = []
  let mut start = all.length() - max_n
  if start < 0 {
    start = 0
  }
  let mut i = start
  while i < all.length() {
    out.push(jstrv(all[i]))
    i = i + 1
  }
  out
}

fn web_json_events(text : String, max_n : Int32) -> Array[Json] {
  let lines = split_lines(text)
  let parsed : Array[Json] = []
  for line in lines {
    if line.trim().length() > 0 {
      match parse(line.to_string_view()) {
        Some(j) => parsed.push(j)
        None => ()
      }
    }
  }
  let out : Array[Json] = []
  let mut start = parsed.length() - max_n
  if start < 0 {
    start = 0
  }
  let mut i = start
  while i < parsed.length() {
    out.push(parsed[i])
    i = i + 1
  }
  out
}

fn web_content_activity(role : String, content : Json) -> Array[Json] {
  let out : Array[Json] = []
  match content {
    Json::String(s) => {
      if s.length() > 0 {
        out.push(obj([("kind", jstrv("text")), ("role", jstrv(role)), ("text", jstrv(cut(s, 4000)))]))
      }
    }
    Json::Array(blocks) => {
      for b in blocks {
        match b {
          Json::Object(fields) => {
            let t = match fields.get("type") {
              Some(Json::String(s)) => s
              _ => ""
            }
            if t == "text" || t == "input_text" || t == "output_text" {
              let s = match fields.get("text") {
                Some(Json::String(s)) => s
                _ => ""
              }
              if s.length() > 0 {
                out.push(obj([("kind", jstrv("text")), ("role", jstrv(role)), ("text", jstrv(cut(s, 4000)))]))
              }
            } else if t == "tool_use" {
              out.push(obj([
                ("kind", jstrv("tool_call")),
                ("name", mgetv(fields, "name")),
                ("arguments", jstrv(cut(json_compact(mgetv(fields, "input")), 1000))),
              ]))
            } else if t == "tool_result" {
              let txt = match fields.get("content") {
                Some(Json::String(s)) => s
                Some(v) => text_of(Some(v))
                None => ""
              }
              out.push(obj([("kind", jstrv("tool_result")), ("output", jstrv(cut(txt, 2000)))]))
            } else if t == "refusal" {
              out.push(obj([("kind", jstrv("text")), ("role", jstrv("assistant")), ("text", jstrv("[refusal]"))]))
            } else if t == "image" {
              out.push(obj([("kind", jstrv("text")), ("role", jstrv(role)), ("text", jstrv("[image]"))]))
            }
          }
          _ => ()
        }
      }
    }
    _ => ()
  }
  out
}

pub fn web_activity(items : Array[Json]) -> Array[Json] {
  let all : Array[Json] = []
  for it in items {
    match it {
      Json::Object(fields) => {
        let t = match fields.get("type") {
          Some(Json::String(s)) => s
          _ => ""
        }
        if t == "function_call" {
          let name = match fields.get("name") { Some(Json::String(s)) => s; _ => "" }
          let args = match fields.get("arguments") { Some(Json::String(s)) => s; _ => "" }
          all.push(obj([
            ("kind", jstrv("tool_call")),
            ("name", jstrv(name)),
            ("arguments", jstrv(cut(args, 1000))),
          ]))
        } else if t == "function_call_output" {
          let out = match fields.get("output") { Some(Json::String(s)) => s; Some(v) => text_of(Some(v)); _ => "" }
          all.push(obj([("kind", jstrv("tool_result")), ("output", jstrv(cut(out, 2000)))]))
        } else if t == "message" {
          let role = match fields.get("role") { Some(Json::String(s)) => s; _ => "message" }
          if role == "developer" || role == "system" {
            // status lines and harness notes are visible via journal/harness log
          } else {
            match fields.get("content") {
              Some(c) => {
                for a in web_content_activity(role, c) {
                  all.push(a)
                }
              }
              None => ()
            }
          }
          // Chat-completions assistant tool_calls
          match fields.get("tool_calls") {
            Some(Json::Array(tcs)) => {
              for tc in tcs {
                let fn_obj = jgetv(tc, "function")
                all.push(obj([
                  ("kind", jstrv("tool_call")),
                  ("name", jgetv(fn_obj, "name")),
                  ("arguments", jstrv(cut(str_of_json_web(jgetv(fn_obj, "arguments")), 1000))),
                ]))
              }
            }
            _ => ()
          }
        } else if t == "reasoning" {
          ()
        }
      }
      _ => ()
    }
  }
  let out : Array[Json] = []
  let mut start = all.length() - 60
  if start < 0 {
    start = 0
  }
  let mut i = start
  while i < all.length() {
    out.push(all[i])
    i = i + 1
  }
  out
}

fn str_of_json_web(j : Json) -> String {
  match j {
    Json::String(s) => s
    _ => ""
  }
}

///|
pub async fn web_progress_payload(root : String) -> Json {
  let meta = match parse(read_text(root + "/.state/meta.json").to_string_view()) {
    Some(Json::Object(fields)) => jobj(fields)
    _ => obj([])
  }
  let cfg = match parse(read_text(root + "/config.json").to_string_view()) {
    Some(Json::Object(fields)) => jobj(fields)
    _ => obj([])
  }
  let transcript = read_text(root + "/transcript.json")
  let items : Array[Json] = match parse(transcript.to_string_view()) {
    Some(Json::Object(fields)) => match fields.get("items") {
      Some(Json::Array(arr)) => arr
      _ => []
    }
    _ => []
  }
  let session_name = match root.has_suffix("/") {
    true => root.unsafe_substring(start=0, end=root.length() - 1)
    false => root
  }
  let log = read_text(root + "/log/harness.log")
  let task = read_text(root + "/task.md")
  let result = read_text(root + "/log/result.md")
  let journal = read_text(root + "/log/journal.jsonl")
  let events = web_json_events(journal, 80)
  let harness = web_last_lines(log, 40)
  let status = match meta {
    Json::Object(fields) => match fields.get("status") {
      Some(Json::String(s)) => s
      _ => if read_text(root + "/log/result.md").length() > 0 { "done" } else { "unknown" }
    }
    _ => "unknown"
  }
  obj([
    ("session", jstrv(session_name)),
    ("model", jgetv(cfg, "model")),
    ("provider", jgetv(cfg, "provider")),
    ("status", jstrv(status)),
    ("turn", web_num_field(meta, "turn")),
    ("model_calls", web_num_field(meta, "model_calls")),
    ("tool_calls", web_num_field(meta, "tool_calls")),
    ("bash_calls", web_num_field(meta, "bash_calls")),
    ("input_tokens", web_num_field(meta, "input_tokens")),
    ("cached_tokens", web_num_field(meta, "cached_tokens")),
    ("output_tokens", web_num_field(meta, "output_tokens")),
    ("cost_usd", web_num_field(meta, "cost_usd")),
    ("cost_known", web_num_field(meta, "cost_known")),
    ("elapsed_s", web_num_field(meta, "elapsed_s")),
    ("finish_summary", web_num_field(meta, "finish_summary")),
    ("task", jstrv(cut(task, 4000))),
    ("result", jstrv(cut(result, 30000))),
    ("events", jarr(events)),
    ("activity", jarr(web_activity(items))),
    ("harness_log", jarr(harness)),
    ("updated_at", jnum(now_ms() / 1000.0)),
  ])
}

///|
pub async fn web_handle_get(root : String, path : String) -> (Int32, String, String) {
  let (clean, _query) = split_once(path, "?")
  if clean == "/" || clean == "/index.html" {
    (200, "text/html; charset=utf-8", PROGRESS_HTML)
  } else if clean == "/api/progress" {
    let payload = web_progress_payload(root)
    (200, "application/json; charset=utf-8", payload.stringify())
  } else {
    (404, "text/plain; charset=utf-8", "not found\n")
  }
}

///|
pub async fn serve_progress_web(root : String, port : Int32) -> Unit {
  let addr = @socket.Addr::parse("127.0.0.1:" + port.to_string()) catch {
    e => {
      write_stderr("freehand-mbt web: invalid listen address: " + e.to_string() + "\n")
      return
    }
  }
  let server = @http.Server(addr)
  write_stderr("freehand-mbt web: http://127.0.0.1:" + port.to_string() + "/  (session " + root + ")\n")
  server.run_forever() <| (request, conn) => {
    let (status, ctype, body) = web_handle_get(root, request.path) catch {
      _ => (500, "text/plain; charset=utf-8", "internal error\n")
    }
    let reason = if status == 200 { "OK" } else if status == 404 { "Not Found" } else { "Internal Server Error" }
    conn.send_response(status, reason, extra_headers={
      "Content-Type": ctype,
      "Cache-Control": "no-store",
    })
    conn.text.write(body) catch { _ => () }
    conn.end_response()
  }
}
