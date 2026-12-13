// One HTTP POST, run as a child process because the MoonBit side is synchronous.
// Usage: node http-request.mjs <url> <headers.json> <body.txt> <out.json> <stream>
// The reply goes to <out.json> and never to stdout, so no newline or quote inside
// an argv value can corrupt the request.
import https from 'node:https'
import http from 'node:http'
import fs from 'node:fs'

const args = process.argv.slice(2)
const url = args[0]
const headersPath = args[1]
const bodyPath = args[2]
const outPath = args[3]
const streamFlag = args[4]

function send(payload) {
  fs.writeFileSync(outPath, JSON.stringify(payload))
}

function fail(message) {
  const payload = {}
  payload.status = 0
  payload.ok = false
  payload.body = ''
  payload.events = []
  payload.headers = '{}'
  payload.error = message
  send(payload)
}

let headers = {}
let body = ''
try {
  headers = JSON.parse(fs.readFileSync(headersPath, 'utf8') || '{}')
  body = fs.readFileSync(bodyPath, 'utf8')
} catch (e) {
  fail('cannot read the request: ' + String((e && e.message) || e))
  process.exit(0)
}

headers['Content-Length'] = Buffer.byteLength(body)
const lib = new URL(url).protocol === 'https:' ? https : http

function collect(text) {
  const events = []
  if (streamFlag !== 'true') return events
  let event = null
  let data = []
  const flush = () => {
    if (data.length > 0) {
      events.push([event, data.join(String.fromCharCode(10))])
      event = null
      data = []
    }
  }
  const lines = text.split(String.fromCharCode(10))
  for (let k = 0; k < lines.length; k += 1) {
    let l = lines[k]
    if (l.endsWith(String.fromCharCode(13))) l = l.slice(0, -1)
    if (l.length === 0) { flush(); continue }
    if (l.startsWith(':')) continue
    const i = l.indexOf(':')
    const field = i < 0 ? l : l.slice(0, i)
    let value = i < 0 ? '' : l.slice(i + 1)
    if (value.startsWith(' ')) value = value.slice(1)
    if (field === 'event') event = value
    else if (field === 'data') data.push(value)
  }
  flush()
  return events
}

const req = lib.request(url, { method: 'POST', headers: headers, agent: false }, (res) => {
  const chunks = []
  res.on('data', (c) => chunks.push(c))
  res.on('end', () => {
    const text = Buffer.concat(chunks).toString('utf8')
    const payload = {}
    payload.status = res.statusCode
    payload.ok = res.statusCode < 400
    payload.body = text
    payload.events = collect(text)
    payload.headers = JSON.stringify(res.headers)
    payload.error = null
    send(payload)
  })
})

req.on('error', (e) => {
  fail(String((e && (e.code || e.message)) || e))
})

req.end(body)
