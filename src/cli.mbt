///|
/// Native entry point. The session directory holds prompt.md, config.json, task.md
/// and the transcript; flags arrive as --name value pairs.
async fn main {
  let argv = @env.args()
  let session = flag_value(argv, "session", ".")
  mkdirp(session)
  let agent = Agent::new(session)
  match flag_value_opt(argv, "task") {
    Some(task) => write_text(session + "/task.md", task)
    None => ()
  }
  // run() raises on a failed turn and returns an exit code; the process owns the status.
  let code = agent.run() catch {
    _ => 1
  }
  exit(code)
}

///|
fn flag_value_opt(argv : Array[String], name : String) -> String? {
  let mut i = 0
  while i < argv.length() {
    let a = argv[i]
    if a == "--" + name && i + 1 < argv.length() {
      return Some(argv[i + 1])
    }
    i = i + 1
  }
  None
}

///|
fn flag_value(argv : Array[String], name : String, fallback : String) -> String {
  match flag_value_opt(argv, name) {
    Some(v) => v
    None => fallback
  }
}
