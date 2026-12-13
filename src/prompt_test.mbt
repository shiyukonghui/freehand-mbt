///|
/// A fresh session must get FreeHand's real prompt, not a one-line stub: without the
/// editable-context paragraph the model never learns it can rewrite its own transcript.
async test "prompt: a session with no prompt.md gets FreeHand's prompt" {
  let dir = temp_dir() + "/fmbt-prompt-" + now_ms().to_string()
  let agent = Agent::new(dir)
  agent.load_prompt()
  let written = read_text(dir + "/prompt.md")
  assert_eq(written, DEFAULT_PROMPT)
  assert_eq(written.contains("Your editable context is stored in"), true)
  // A line break in the literal must not swallow the space before the next word.
  assert_eq(written.contains("this conversation"), true)
  assert_eq(written.contains("is decided"), true)
  // the placeholder stays in the file and is resolved only in what the model sees
  assert_eq(written.contains("{transcript_path}"), true)
  assert_eq(agent.prompt_of().contains(dir + "/transcript.json"), true)
  // {image_part} is the host's to define; here it is resolved to an empty word
  assert_eq(agent.prompt_of().contains("{image_part}"), false)
}

///|
/// A prompt the person wrote is kept as-is; only the placeholders are filled in.
async test "prompt: an existing prompt.md is not overwritten" {
  let dir = temp_dir() + "/fmbt-prompt-keep-" + now_ms().to_string()
  mkdirp(dir)
  write_text(dir + "/prompt.md", "Mine.\n")
  let agent = Agent::new(dir)
  agent.load_prompt()
  assert_eq(read_text(dir + "/prompt.md"), "Mine.\n")
  assert_eq(agent.prompt_of(), "Mine.\n")
}

///|
fn temp_dir() -> String {
  match @env.get_env_var("TEMP") {
    Some(t) => if t.length() > 0 { t } else { "/tmp" }
    None => "/tmp"
  }
}