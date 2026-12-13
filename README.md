# freehand-mbt

A MoonBit port of the FreeHand headless agent runtime
(`src/freehand/runtime/` of the Python original), written with the
moonbit-anything toolkit conventions and the MoonBit language reference
from moonbit-docs. The Python original is not modified; this directory
is the whole port.

## Layout

- `src/` the runtime, one module per Python original module:
  - `agent*.mbt` — the ReAct loop: Agent, config, meta, transcript edits,
    credentials, backoff, token accounting (agent.py)
  - `providers*.mbt` — the three API backends (Responses, Chat
    Completions, Anthropic): bodies, SSE assembly, tool-call repair
    (providers.py)
  - `shellenv.mbt` — subprocess environment filtering (shellenv.py)
  - `compaction.mbt` — rolling-summary settings, budgets, cut points
    (compaction.py)
  - `calltrace.mbt` — the lossless request/response trace (calltrace.py)
  - `progress.mbt` — silence reminders (progress.py)
  - `auth.mbt` — credential store, refresh, api keys (auth.py)
  - `platform.mbt` — every OS primitive: fs, process, stdio, http, clock
    and environment, all `async` on `moonbitlang/core/async`
  - `sha256.mbt` — SHA-256 (the toolchain ships no hash module)
  - `cli.mbt` — `async fn main`: --session / --task, then the turn loop
- `moon.mod` / `src/moon.pkg` — native target, executable, no host shim

## Build and run

The toolchain is MoonBit with the `async` core library plus a C compiler
(`clang` on Windows, `cc` elsewhere); nothing else is needed at runtime.

```sh
moon build --target native
./_build/native/debug/build/freehand-mbt --session ./session --task "fix the bug"
```

On Windows the artifact is `freehand-mbt.exe`. Flags are `--name value`
pairs; `--session` defaults to `.` and `--task` is written to `task.md`
before the run.

The session directory holds `prompt.md`, `config.json`, `task.md`,
`transcript.json`, `.state/meta.json` and `log/journal.jsonl`, mirroring
the Python runtime's layout. Delete `.state/meta.json` to force a fresh
run instead of a resume. Credentials come from the original
`freehand login` (auth.json is shared); an API key named by
`api_key_env` works too, and only the variable name goes in config.json.

## Test

```sh
moon test --target native
```

The tests are offline: nothing calls a real model API.

## Status

Native backend, end to end: `moon build --target native` is clean and
`moon test --target native` passes (see `src/cli_test.mbt`). Verified
against a live Responses API for both a plain reply and a bash tool call.
The js target and the Node host shim are gone.
