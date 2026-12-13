#!/usr/bin/env node
'use strict'
// Host shim for freehand-mbt: the only JavaScript in the tool.
// It exposes OS primitives on globalThis.__fmb_host (FFI stubs accept only
// String / Int / Bool / Double / Unit / #external types), then runs the
// built MoonBit artifact.

import fs from 'node:fs'
import path from 'node:path'
import { spawnSync } from 'node:child_process'
import { fileURLToPath } from 'node:url'
import { createRequire } from 'node:module'

const require = createRequire(import.meta.url)
const here = path.dirname(fileURLToPath(import.meta.url))
const ROOT = path.resolve(here, '..')

// ---- stdin: synchronous, line buffered -------------------------------------
let inBuf = Buffer.alloc(0)
let inEof = false

function readStdinLine() {
  for (;;) {
    const nl = inBuf.indexOf(0x0a)
    if (nl >= 0) {
      const line = inBuf.subarray(0, nl).toString('utf8')
      inBuf = inBuf.subarray(nl + 1)
      return '1' + line
    }
    if (inEof) {
      if (inBuf.length === 0) return '0'
      const rest = inBuf.toString('utf8')
      inBuf = Buffer.alloc(0)
      return '1' + rest
    }
    const chunk = Buffer.alloc(65536)
    let n = 0
    try {
      n = fs.readSync(0, chunk, 0, chunk.length, null)
    } catch (e) {
      if (e && (e.code === 'EOF' || e.code === 'ENXIO')) {
        inEof = true
        continue
      }
      throw e
    }
    if (n === 0) {
      inEof = true
      continue
    }
    inBuf = Buffer.concat([inBuf, chunk.subarray(0, n)])
  }
}

// ---- subprocess ------------------------------------------------------------
function spawnHost(cmd, argsJson, cwd, stdin, envJson) {
  let args = []
  let extra = {}
  let env = process.env
  try {
    args = JSON.parse(argsJson || '[]')
  } catch {
    args = []
  }
  try {
    const parsed = JSON.parse(envJson || '{}')
    extra = parsed && typeof parsed === 'object' ? parsed : {}
    env = { ...process.env, ...extra }
  } catch {
    extra = {}
    env = process.env
  }
  const opts = { encoding: 'utf8', maxBuffer: 256 * 1024 * 1024, env }
  if (cwd) opts.cwd = cwd
  if (stdin) opts.input = stdin
  let r
  try {
    r = spawnSync(cmd, args, opts)
  } catch (e) {
    return JSON.stringify({ code: -1, out: '', err: '', error: String(e.code || e.message || e) })
  }
  const result = {
    code: typeof r.status === 'number' ? r.status : -1,
    out: r.stdout || '',
    err: r.stderr || '',
  }
  if (r.error) result.error = String(r.error.code || r.error.message || r.error)
  else if (r.signal) result.error = 'killed by ' + r.signal
  return JSON.stringify(result)
}

// ---- HTTP ------------------------------------------------------------------
async function nothing() {}

function httpPostSync(url, headersJson, bodyJson, stream) {
  // Called from MoonBit synchronously; we use a child node process to keep
  // this shim dependency-free and synchronous.
  const script = [
    'import https from "node:https"',
    'import http from "node:http"',
    'const url = new URL(process.argv[1])',
    'const headers = JSON.parse(process.argv[2] || "{}")',
    'const body = Buffer.from(process.argv[3] || "", "utf8")',
    'const stream = process.argv[4] === "true"',
    'const lib = url.protocol === "https:" ? https : http',
    'const req = lib.request(url, { method: "POST", headers, agent: false }, (res) => {',
    '  const chunks = []',
    '  res.on("data", (c) => chunks.push(c))',
    '  res.on("end", () => {',
    '    const buf = Buffer.concat(chunks)',
    '    const text = buf.toString("utf8")',
    '    if (stream) {',
    '      const events = []',
    '      let event = null',
    '      let data = []',
    '      const flush = () => { if (data.length) { events.push(JSON.stringify([event, data.join("\n")])); event = null; data = [] } }',
    '      for (const line of text.split("\n")) {',
    '        const l = line.replace(/\r$/, "")',
    '        if (!l) { flush(); continue }',
    '        if (l.startsWith(":")) continue',
    '        const i = l.indexOf(":")',
    '        const field = i < 0 ? l : l.slice(0, i)',
    '        let value = i < 0 ? "" : l.slice(i + 1)',
    '        if (value.startsWith(" ")) value = value.slice(1)',
    '        if (field === "event") event = value',
    '        else if (field === "data") data.push(value)',
    '      }',
    '      flush()',
    '      process.stdout.write(JSON.stringify({ status: res.statusCode, ok: res.statusCode < 400, body: text, events, headers: JSON.stringify(res.headers), error: null }))',
    '    } else {',
    '      process.stdout.write(JSON.stringify({ status: res.statusCode, ok: res.statusCode < 400, body: text, events: [], headers: JSON.stringify(res.headers), error: null }))',
    '    }',
    '  })',
    '  req.on("error", (e) => { process.stdout.write(JSON.stringify({ status: 0, ok: false, body: "", events: [], headers: "{}", error: String(e.code || e.message || e) })) })',
    '  req.end(body)',
    '})',
  ].join('\n')
  const r = spawnSync(process.execPath, ['-e', script, url, headersJson || '{}', bodyJson || '', String(!!stream)], {
    encoding: 'utf8',
    maxBuffer: 512 * 1024 * 1024,
    env: process.env,
  })
  if (r.error) return JSON.stringify({ status: 0, ok: false, body: '', events: [], headers: '{}', error: String(r.error.message || r.error) })
  return r.stdout || ''
}

// ---- primitives ---------------------------------------------------------------
globalThis.__fmb_host = {
  exists: (p) => fs.existsSync(p),
  isDir: (p) => { try { return fs.statSync(p).isDirectory() } catch { return false } },
  readText: (p) => { try { return fs.readFileSync(p, 'utf8') } catch { return '' } },
  writeText: (p, c) => {
    try {
      fs.mkdirSync(path.dirname(p), { recursive: true })
      fs.writeFileSync(p, c, 'utf8')
      return true
    } catch { return false }
  },
  mkdirp: (p) => { try { fs.mkdirSync(p, { recursive: true }); return true } catch { return false } },
  removeFile: (p) => { try { fs.unlinkSync(p); return true } catch { return false } },
  listDir: (p) => {
    try {
      return JSON.stringify(fs.readdirSync(p))
    } catch { return '' }
  },
  readStdinLine,
  writeStdout: (t) => process.stdout.write(t),
  writeStderr: (t) => process.stderr.write(t),
  exit: (code) => process.exit(code),
  envAll: () => JSON.stringify(process.env),
  nowMs: () => Date.now(),
  spawn: spawnHost,
  httpPost: httpPostSync,
}

// ---- artifact entry ----------------------------------------------------------
// cli.mbt reads an object, not an argv array: {session, task, ...flags}.
const argv = process.argv.slice(2)
const opts = {}
for (let i = 0; i < argv.length; i += 1) {
  const a = argv[i]
  if (a.startsWith('--') && i + 1 < argv.length) {
    opts[a.slice(2)] = argv[i + 1]
    i += 1
  } else {
    opts._ = a
  }
}
const artifact = path.join(ROOT, '_build', 'js', 'debug', 'build', 'freehand-mbt.js')
const mod = require(artifact)
if (typeof mod.main_entry === 'function') {
  process.exit(mod.main_entry(JSON.stringify(opts)))
}
process.exit(1)
