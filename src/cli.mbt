///|
/// JS entry: the Node host shim passes argv.json and loads the built artifact.
/// The session directory holds prompt.md, config.json, task.md and the transcript.
#export_name("main_entry")
pub fn main_entry(argv_json : String) -> Int32 {
  let argv = match parse(argv_json.to_string_view()) {
    Some(Json::Object(o)) => o
    _ => Map([])
  }
  let session = match argv.get("session") {
    Some(Json::String(s)) => s
    _ => "."
  }
  mkdirp(session)
  let agent = Agent::new(session)
  match argv.get("task") {
    Some(Json::String(task)) => {
      write_text(session + "/task.md", task)
      agent.run()
    }
    _ => agent.run()
  }
  0
}
