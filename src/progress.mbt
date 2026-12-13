///|
/// Opt-in progress communication; reminders ride existing model requests, never start their own.
/// Python original: src/freehand/runtime/progress.py.
pub const PROMPT : String = "\n" +
          "## Progress updates\n" +
          "Before your first tool call, state in one sentence what you are about to do. While working, give short updates at\n" +
          "key moments: when you find something, change direction, or hit a blocker. Brief is good; silent is not. One sentence\n" +
          "per update is almost always enough. Use the person's language.\n" +
          "Share useful findings, decisions and next steps, not your internal deliberation. Group related operations into one\n" +
          "update rather than narrating each tool call. Do not invent progress or repeat an update when nothing has changed.\n" +
          "Before a lengthy operation, briefly say what you are doing and why. If work remains, include your update with the\n" +
          "next tool call in the same response: a reply without a tool call ends your turn. Finish with the result, not a promise\n" +
          "to keep working.\n"

///|
pub const REMINDER : String = "[harness] The user hasn't heard from you in a while. As you continue, keep them updated when there's " +
            "something to tell: a finding, a change of plan, or a blocker. One short sentence is enough; don't " +
            "narrate internal deliberation or invent progress. If work remains, include the update with your next " +
            "tool call in the same response."

///|
pub const SILENT_RESPONSES : Int32 = 5

///|
pub const SILENT_SECONDS : Double = 60.0

///|
pub const MAX_REMINDERS : Int32 = 3

///|
/// One user turn's silence budget. Tool output and reasoning are not user-facing progress reports.
pub struct Reminder {
  clock : () -> Double
  since : Ref[Double]
  silent : Ref[Int32]
  sent : Ref[Int32]
}

///|
pub fn Reminder::new(clock : () -> Double) -> Reminder {
  { clock, since: { val: clock() }, silent: { val: 0 }, sent: { val: 0 }, }
}

///|
pub fn Reminder::observe(self : Reminder, text : String) -> Unit {
  if text.trim().length() > 0 {
    self.since.val = (self.clock)()
    self.silent.val  = 0
    self.sent.val = 0
  } else {
    self.silent.val = self.silent.val + 1
  }
}

///|
pub fn Reminder::note(self : Reminder) -> String? {
  if self.silent.val == 0 || self.sent.val >= MAX_REMINDERS {
    return None
  }
  if self.silent.val < SILENT_RESPONSES && (self.clock)() - self.since.val < SILENT_SECONDS {
    return None
  }
  self.sent.val = self.sent.val + 1
  // Re-arm from this reminder, not from the original update, so time-based reminders cannot pile up.
  self.silent.val  = 0
  self.since.val = (self.clock)()
  Some(REMINDER)
}
