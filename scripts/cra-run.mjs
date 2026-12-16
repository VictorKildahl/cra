#!/usr/bin/env node
// Trusted local Node programs only. No script text or page data is evaluated by the MCP server.
import {spawn} from 'node:child_process'
import {createInterface} from 'node:readline'
import {homedir} from 'node:os'
import {readFileSync, realpathSync} from 'node:fs'
import {fileURLToPath} from 'node:url'
import {isDeepStrictEqual} from 'node:util'
import {createHmac, randomBytes} from 'node:crypto'
import {createRequire} from 'node:module'

// Only load the vocabulary when metering is requested. Page text can contain special-token
// spellings. Count them as ordinary text, never instructions to the tokenizer.
export function tokenCounter() {
  const require = createRequire(import.meta.url)
  const path = 'gpt-tokenizer/encoding/o200k_base'
  const local = homedir() + '/.local/share/cra-run'
  let tokenizer
  try { tokenizer = require(path) }
  catch {
    try { tokenizer = createRequire(local + '/package.json')(path) }
    catch { throw Error('Install token counting with npm install --prefix ~/.local/share/cra-run --ignore-scripts gpt-tokenizer@3.4.0') }
  }
  const options = {disallowedSpecial:new Set()}
  return text => tokenizer.countTokens(text, options)
}

export function meter(count = tokenCounter()) {
  const totals = {encoding:'o200k_base', calls:0, sharedReads:0, setupTokens:0, toolReplyTokens:0, scriptTokens:0, stdoutTokens:0}
  return {
    count, totals,
    record(key, text) { totals[key] += count(text) }
  }
}

function connect(usage) {
  const child = spawn(process.env.CRA_EXECUTABLE || '/Applications/Cra.app/Contents/MacOS/Cra',
    ['--mcp', process.env.CRA_SOCKET || homedir() + '/Library/Application Support/Cra/mcp.sock'],
    {stdio: ['pipe', 'pipe', 'inherit']})
  const pending = new Map()
  let next = 0, closed
  function stop(error) {
    closed = error
    for (const request of pending.values()) request.reject(error)
    pending.clear()
    child.stdin.end()
  }
  child.on('error', stop)
  child.stdin.on('error', stop)
  child.on('close', () => stop(new Error('Cra disconnected')))
  const lines = createInterface({input: child.stdout})
  lines.on('line', line => {
    let reply
    try { reply = JSON.parse(line) } catch { return stop(new Error('Invalid Cra response')) }
    const request = pending.get(reply.id)
    if (!request) {
      if (reply.id === null && reply.error) stop(new Error(reply.error.message))
      return
    }
    pending.delete(reply.id)
    if (reply.error) request.reject(new Error(reply.error.message))
    else request.resolve(reply.result)
  })
  function send(method, params, id) {
    child.stdin.write(JSON.stringify({jsonrpc:'2.0', id, method, params}) + '\n')
  }
  function rpc(method, params) {
    if (closed) return Promise.reject(closed)
    if (pending.size >= 24) return Promise.reject(new Error('Too many simultaneous calls'))
    const id = ++next
    return new Promise((resolve, reject) => {
      pending.set(id, {resolve, reject})
      send(method, params, id)
    })
  }
  return {
    async start() {
      const hello = await rpc('initialize', {protocolVersion:'2025-11-25',
        capabilities:{experimental:{'cra.run':{}}}, clientInfo:{name:'Cra Run', version:'1'}})
      usage?.record('setupTokens', JSON.stringify(hello))
      send('notifications/initialized', {})
      return hello.capabilities?.experimental?.['cra.run']?.features ?? []
    },
    async tool(name, args) {
      const reply = await rpc('tools/call', {name, arguments:args})
      if (usage) {
        usage.totals.calls++
        usage.record('toolReplyTokens', JSON.stringify(reply))
      }
      const parts = reply.content.map(item => {
        if (item.type !== 'text') return item
        try { return JSON.parse(item.text) } catch { return item.text }
      })
      if (reply.isError) throw Object.assign(new Error(JSON.stringify(parts)), {outcome:reply.structuredContent})
      if (name === 'page_batch') {
        const steps = reply.structuredContent?.steps
        if (steps) return {steps, content:parts}
      }
      return parts.length === 1 ? parts[0] : parts
    },
    close() {
      for (const requestId of pending.keys()) send('notifications/cancelled', {requestId})
      stop(new Error('Run ended'))
    }
  }
}

// Drain siblings before throwing so a late tab_open cannot escape the caller's finally.
async function all(tasks) {
  const results = await Promise.allSettled(tasks)
  const failure = results.find(r => r.status === 'rejected')
  if (failure) throw failure.reason
  return results.map(r => r.value)
}

// A delta describes updates in place, removals and tail appends. Anything else
// (including a new document at the same URL) needs a complete ordered snapshot.
function snapshotDelta(previous, current, usage) {
  const {elements:before, ...oldMeta} = previous
  const {elements:after, ...meta} = current
  if (meta.truncated || !isDeepStrictEqual(oldMeta, meta)) return current
  const rows = new Map(before.map((row, i) => [row[2], i]))
  if (rows.size !== before.length || before.some(row => !row[2])) return current
  const changed = [], seen = new Set()
  let last = -1
  for (const row of after) {
    const ref = row[2]
    if (!ref || seen.has(ref)) return current
    seen.add(ref)
    const index = rows.get(ref)
    if (index !== undefined && index < last) return current
    last = index ?? before.length
    if (index === undefined || !isDeepStrictEqual(before[index], row)) changed.push(row)
    rows.delete(ref)
  }
  const delta = {changed, removed:[...rows.keys()]}
  if (!changed.length && !rows.size && after.length) return delta
  const size = usage?.count ?? Buffer.byteLength
  return size(serialized(delta)) < size(serialized(current)) ? delta : current
}

// Bind each alias to this handle and the exact native ref. Keep only one prefix,
// never an ever-growing alias table or a position in the latest snapshot.
function referenceCodec() {
  const key = randomBytes(32)
  let prefix
  function shorten(ref) {
    if (typeof ref !== 'string') return ref
    const match = /^(e-[a-f0-9]{8}(?:-[a-f0-9]{4}){3}-[a-f0-9]{12}-)([1-9]\d*)$/.exec(ref)
    if (!match) return ref
    prefix ??= match[1]
    if (prefix !== match[1]) return ref
    const tag = createHmac('sha256', key).update(ref).digest('base64url').slice(0, 8)
    return '@' + tag + '.' + match[2]
  }
  function expand(value) {
    if (typeof value !== 'string' || !value.startsWith('@')) return value
    const ref = prefix + value.slice(value.lastIndexOf('.') + 1)
    if (!prefix || shorten(ref) !== value) throw Error('Invalid short ref for this tab. Take a new snapshot.')
    return ref
  }
  function args(input) {
    const output = {...input}
    for (const field of ['ref','targetRef','rootRef']) {
      if (Object.hasOwn(output, field)) output[field] = expand(output[field])
    }
    return output
  }
  return {shorten, expand, args}
}

export async function withCra(work, client, usage) {
  client ??= connect(usage)
  const owned = new Set(), handles = new Map()
  const call = (name, args = {}) => client.tool(name, args)
  async function close(id) {
    if (!owned.has(id)) return
    await call('tab_close', {tabId:id})
    owned.delete(id)
    handles.delete(id)
  }
  try {
    const features = new Set(await client.start())
    function attach(id) {
      if (typeof id !== 'string' || !id) throw new Error('Expected a tab ID')
      if (handles.has(id)) return handles.get(id)
      const refs = referenceCodec()
      const reads = new Map()
      let previous
      const page = (name, args = {}) => {
        if (!name.startsWith('page_') || 'tabId' in args) throw new Error('Use this handle only for its own page')
        args = refs.args(args)
        if (name === 'page_batch' && Array.isArray(args.steps)) {
          args.steps = args.steps.map(step => step.arguments ? {...step, arguments:refs.args(step.arguments)} : step)
        }
        // Several simultaneous find() calls can inspect the same slice. Share only
        // the pending request, never a completed value or a request across an action.
        if (name !== 'page_read' && name !== 'page_snapshot') {
          reads.clear()
          return call(name, {...args, tabId:id})
        }
        const key = JSON.stringify([name,args])
        const shared = reads.get(key)
        if (shared) {
          if (usage) usage.totals.sharedReads++
          return shared.then(value => structuredClone(value))
        }
        const pending = call(name, {...args, tabId:id}).finally(() => {
          if (reads.get(key) === pending) reads.delete(key)
        })
        reads.set(key, pending)
        return pending.then(value => structuredClone(value))
      }
      const handle = Object.freeze({
        id, page, ref:refs.expand, close: () => close(id),
        read: (options = {}) => page('page_read', options),
        wait: (options = {}) => page('page_wait', options),
        // Search locally, with bounded pagination. Never emit unrelated navigation or link lists.
        async find(query, {selector, offset = 0, pages = 3, limit = 5, radius = 80} = {}) {
          if (typeof query !== 'string' || !query.trim() || query.length > 256) throw Error('Use a literal phrase of 1–256 characters')
          for (const [name, n, min, max] of [['pages',pages,1,10], ['limit',limit,1,50], ['radius',radius,0,500], ['offset',offset,0,10000000]]) {
            if (!Number.isInteger(n) || n < min || n > max) throw Error(name + ' must be an integer from ' + min + ' to ' + max)
          }
          const args = selector === undefined ? {} : {selector}
          if (features.has('page_read.links')) args.links = false
          const pattern = new RegExp(query.replace(/[.*+?^${}()|[\]\\]/g, '\\$&'), 'giu')
          const matches = []
          const origin = offset
          let url, document, text = '', end = 0
          for (let i = 0; i < pages; i++) {
            const row = await page('page_read', {...args, offset})
            if (i && (row.url !== url || row.document !== document)) throw Error('Page changed during search. Read again from the start.')
            url = row.url
            document = row.document
            if (row.nextOffset != null && row.nextOffset <= offset) throw Error('Page read made no progress')
            // Revisit only the suffix that could contain a split phrase. Never rescan
            // an accepted match, even when the literal overlaps itself.
            pattern.lastIndex = Math.max(end, text.length - query.length + 1)
            text += row.text
            for (const match of text.matchAll(pattern)) {
              end = match.index + match[0].length
              matches.push(match.index)
              if (matches.length === limit) break
            }
            offset = row.nextOffset
            if (matches.length === limit) {
              if (end < text.length) offset = origin + end
              break
            }
            if (offset == null) break
          }
          if (offset != null && matches.length < limit) {
            // A caller resuming at a page budget boundary must still find a split phrase.
            const resume = Math.max(end, text.length - query.length + 1)
            if (resume > 0) offset = origin + resume
          }
          const excerpts = matches.map(index => {
            let left = Math.max(0, index-radius), right = Math.min(text.length, index+query.length+radius)
            if (left && /[\uDC00-\uDFFF]/.test(text[left])) left--
            if (right < text.length && /[\uD800-\uDBFF]/.test(text[right-1])) right++
            return [origin + index, text.slice(left, right).trim()]
          })
          return {url, matches:excerpts, nextOffset:offset}
        },
        async batch(steps) {
          if (features.has('page_batch.compact')) return page('page_batch', {steps, compact:true})
          // Old servers also understand changes=false. Preserve failures, blockers and step outcomes.
          const plan = steps.map(({tool, arguments:args = {}}, i) =>
            i === steps.length-1 || !['page_click','page_type','page_fill','page_press','page_select','page_drag','page_upload'].includes(tool)
              ? {tool, arguments:args} : {tool, arguments:{changes:false, ...args}})
          const result = await page('page_batch', {steps:plan})
          if (!result.steps) return result
          const content = []
          const rows = result.steps.map((row, i) => {
            const start = content.length
            if (i === plan.length-1 || row.status !== 'succeeded' || row.structuredContent?.blocker || plan[i].arguments.changes) {
              content.push(...result.content.slice(row.contentStart, row.contentStart + row.contentCount))
            }
            return {...row, contentStart:start, contentCount:content.length-start}
          })
          return {steps:rows, content}
        },
        click: target => page('page_click', target),
        fill: (target, text) => page('page_fill', {...target, text}),
        press: key => page('page_press', {key}),
        async snapshot({diff = true, shortRefs = false, ...opts} = {}) {
          const options = {interactive:true, ...opts, compact:true}
          const scope = JSON.stringify([shortRefs, options])
          const old = previous
          const result = await page('page_snapshot', options)
          if (shortRefs) {
            for (const row of result.elements) {
              if (row[2]) row[2] = refs.shorten(row[2])
            }
            if (result.rootRef) result.rootRef = refs.shorten(result.rootRef)
          }
          previous = {scope, result:structuredClone(result)}
          return diff && old?.scope === scope ? snapshotDelta(old.result, result, usage) : result
        }
      })
      handles.set(id, handle)
      return handle
    }
    async function open(url, options = {}) {
      const {tabId} = await call('tab_open', {...options, url, windowless:true})
      const tab = attach(tabId)
      owned.add(tabId)
      // Creation is asynchronous on older builds. Only retry a readiness probe, never input.
      const deadline = Date.now() + 10000
      for (;;) {
        try { await tab.wait(); return tab }
        catch (e) {
          if (Date.now() >= deadline || !/Page is not ready|isn't a web page \(about:blank/.test(e.message)) {
            await close(tabId)
            throw e
          }
          await new Promise(resolve => setTimeout(resolve, 50))
        }
      }
    }
    async function withTabs(urls, use, options = {}) {
      if (!Array.isArray(urls) || !urls.length || urls.length > 8) throw new Error('Expected 1–8 URLs')
      const local = []
      try {
        const tabs = await all(urls.map(async url => {
          const tab = await open(url, options)
          local.push(tab)
          return tab
        }))
        return await use(tabs)
      } finally {
        await all(local.map(tab => tab.close()))
      }
    }
    async function readUrls(urls, options = {}) {
      if (!Array.isArray(urls) || !urls.length || urls.length > 8) throw new Error('Expected 1–8 URLs')
      if (Object.keys(options).some(k => !['maxChars','selector','offset'].includes(k))) throw new Error('Expected maxChars, selector or offset')
      if (features.has('tabs_read')) {
        const rows = await call('tabs_read', {...options, urls})
        return Array.isArray(rows) ? rows : [rows]
      }
      const {maxChars = 2000, ...args} = options
      if (!Number.isInteger(maxChars) || maxChars < 2 || maxChars > 4000) throw new Error('maxChars must be 2–4000')
      const rows = new Array(urls.length)
      let next = 0
      async function worker() {
        while (next < urls.length) {
          const i = next++
          try {
            rows[i] = await withTabs([urls[i]], async ([tab]) => {
              const {links, ...row} = await tab.read(args)
              if (row.text.length > maxChars) {
                const end = /[\uD800-\uDBFF]/.test(row.text[maxChars-1]) ? maxChars-1 : maxChars
                row.text = row.text.slice(0, end)
                row.nextOffset = (args.offset || 0) + end
              }
              return row
            })
          } catch (e) { rows[i] = {error:e.message} }
        }
      }
      await all(Array.from({length:Math.min(4, urls.length)}, worker))
      if (rows.every(r => r.error)) throw new Error(JSON.stringify(rows))
      return rows
    }
    return await work({attach, open, withTabs, readUrls, listTabs: () => call('tabs_list'), all})
  } finally {
    try { await all([...owned].map(close)) }
    finally { client.close() }
  }
}

// State is private to this process. Large interactive results can be filtered on the next
// line without sending them all to the model or reading the page again.
export function session(api, interactive, {usage, maxTokens} = {}) {
  const state = Object.create(null), saved = new Map()
  const AsyncFunction = (async () => {}).constructor
  let index = 0
  return async source => {
    usage?.record('scriptTokens', source)
    const run = new AsyncFunction('api', 'state', 'out',
      '"use strict"; const {open, attach, withTabs, readUrls, listTabs, all} = api;\n' + source)
    const value = await run(api, state, id => saved.get(id))
    if (interactive) {
      const json = serialized(value)
      const bytes = Buffer.byteLength(json)
      const tokens = maxTokens ? usage.count(json) : undefined
      if (maxTokens ? tokens > maxTokens : bytes > 8192) {
        if (saved.size === 4) saved.delete(saved.keys().next().value)
        saved.set(++index, value)
        return {bytes, tokens, savedAs:'out(' + index + ')'}
      }
    }
    return value
  }
}

function serialized(value) {
  return JSON.stringify(value ?? null)
    .replace(/[\x7f-\x9f]/g, c => '\\u00' + c.charCodeAt(0).toString(16))
    .replace(/<(?=\/?page-data\b)/gi, '\\u003c')
}

export function frame(value) {
  const json = serialized(value)
  const nonce = randomBytes(12).toString('base64url')
  return '<page-data nonce="' + nonce + '">' + json + '</page-data>'
}

if (process.argv[1] && process.argv[1] !== "-" && realpathSync(process.argv[1]) === fileURLToPath(import.meta.url)) {
  const args = process.argv.slice(2)
  const stats = args.includes('--stats')
  const interactive = args.includes('--repl')
  let usage
  function print(value) {
    const line = frame(value)
    usage?.record('stdoutTokens', line + '\n')
    console.log(line)
  }
  if (args.includes('--help')) {
    console.log(`cra-run [--stats] [file.js | --repl [--max-tokens N]]
Run trusted local JS from a file or stdin. Return only the answer.
Globals: open, attach, withTabs, readUrls, listTabs, all.
--repl reads one program per line and retains state and four large results until EOF.
--max-tokens stores oversized JSON values for out(n). --stats prints local o200k_base counts to stderr.`)
  } else {
    try {
      const files = args.filter(arg => !['--stats','--repl'].includes(arg))
      let maxTokens
      if (files.includes('--max-tokens')) {
        maxTokens = Number(files.splice(files.indexOf('--max-tokens'),2)[1])
        if (!interactive || !Number.isSafeInteger(maxTokens) || maxTokens < 1) throw Error('Use --repl --max-tokens N with a positive integer')
      }
      if (files.length > (interactive ? 0 : 1) || files[0]?.startsWith('--')) throw Error('See cra-run --help')
      if (stats || maxTokens) usage = meter()
      await withCra(async api => {
        const run = session(api, interactive, {usage, maxTokens})
        if (!interactive) return print(await run(readFileSync(files[0] ?? 0, 'utf8')))
        const lines = createInterface({input:process.stdin, terminal:false})
        for await (const line of lines) {
          if (!line.trim()) continue
          try { print(await run(line)) }
          catch (error) { print({error:error.message, outcome:error.outcome}) }
        }
      }, undefined, usage)
    } catch (error) {
      print({error:error.message, outcome:error.outcome})
      process.exitCode = 1
    } finally {
      if (stats && usage) console.error(JSON.stringify(usage.totals))
    }
  }
}
