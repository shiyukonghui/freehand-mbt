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
  httpSeq += 1
  const dir = path.join(ROOT, '_http_' + process.pid + '-' + httpSeq)
  const headersPath = path.join(dir, 'headers.json')
  const bodyPath = path.join(dir, 'body.txt')
  const outPath = path.join(dir, 'out.json')
  const child = path.join(here, 'http-request.mjs')
  const empty = JSON.stringify({ status: 0, ok: false, body: '', events: [], headers: '{}',
    error: 'the http child produced no reply' })
  try {
    fs.mkdirSync(dir, { recursive: true })
    fs.writeFileSync(headersPath, headersJson || '{}')
    fs.writeFileSync(bodyPath, bodyJson || '')
  } catch (e) {
    return JSON.stringify({ status: 0, ok: false, body: '', events: [], headers: '{}',
      error: 'cannot write the http request: ' + String((e && e.message) || e) })
  }
  const r = spawnSync(process.execPath, [child, url, headersPath, bodyPath, outPath,
    String(!!stream)], { encoding: 'utf8', maxBuffer: 64 * 1024 * 1024, env: process.env })
  let out = empty
  try {
    out = fs.readFileSync(outPath, 'utf8')
  } catch {
    out = JSON.stringify({ status: 0, ok: false, body: '', events: [], headers: '{}',
      error: r.error ? String(r.error.message || r.error)
        : 'the http child gave no reply: ' + String(r.stderr || '').slice(0, 300) })
  }
  try {
    fs.rmSync(dir, { recursive: true, force: true })
  } catch {
  }
  return out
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
