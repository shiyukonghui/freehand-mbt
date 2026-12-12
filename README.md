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
  - `platform.mbt`, `proc` style spawn + HTTP helpers behind FFI
  - `sha256.mbt` — SHA-256 (the toolchain ships no hash module)
  - `cli.mbt` — entry point: argv.json {"session", "task"}
- `host/freehand-mbt.mjs` — the Node host shim: OS + HTTP primitives
  on `globalThis.__fmb_host`, same pattern as moonbit-anything
- `moon.mod` / `src/moon.pkg` — js target, foreign_library, CJS link

## Run

```sh
moon build
node host/freehand-mbt.mbt --session /tmp/sess --task "fix the bug"
```

The session directory holds `prompt.md`, `config.json`, `transcript.json`,
`.state/meta.json` and `log/journal.jsonl`, mirroring the Python
runtime's layout. Credentials come from the original `freehand login`
(auth.json is shared); an API key via `api_key_env` works too.

## Status

Written and structured end to end; the build passes for the loop,
providers, shellenv, compaction, calltrace, progress, platform and cli
modules. `auth.mbt` and `anthropic.mbt` needed the MoonBit type system's
Json/Map conversions hand-checked against the compiler; a final polish
pass on those two files is the remaining work before `moon build` is
green and `moon test` (see `src/cli_test.mbt`) can run.
