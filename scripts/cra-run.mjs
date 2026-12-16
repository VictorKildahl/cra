#!/usr/bin/env node
// Trusted local Node programs only. No script text or page data is evaluated by the MCP server.
import {spawn} from 'node:child_process'
import {createConnection} from 'node:net'
import {createInterface} from 'node:readline'
import {homedir} from 'node:os'
import {lstatSync, readFileSync, realpathSync} from 'node:fs'
import {fileURLToPath} from 'node:url'
import {isDeepStrictEqual} from 'node:util'
import {randomBytes} from 'node:crypto'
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
  const totals = {encoding:'o200k_base', calls:0, sharedReads:0, regrounded:0, setupTokens:0, toolReplyTokens:0, scriptTokens:0, stdoutTokens:0}
  return {
    count, totals,
    record(key, text) { totals[key] += count(text) }
  }
}

function canConnectDirect(socketPath) {
  if (process.env.CRA_EXECUTABLE) return false
  try {
    const info = lstatSync(socketPath)
    return info.isSocket() && (typeof process.getuid !== 'function' || info.uid === process.getuid())
  } catch {
    return false
  }
}

function connectTransport(socketPath) {
  return new Promise((resolve, reject) => {
    const fallback = () => {
      const child = spawn(process.env.CRA_EXECUTABLE || '/Applications/Cra.app/Contents/MacOS/Cra',
        ['--mcp', socketPath], {stdio: ['pipe', 'pipe', 'inherit']})
      resolve({
        input: child.stdout,
        write: chunk => child.stdin.write(chunk),
        end: () => child.stdin.end(),
        onError: fn => { child.on('error', fn); child.stdin.on('error', fn) },
        onClose: fn => child.on('close', fn),
      })
    }
    if (!canConnectDirect(socketPath)) return fallback()
    const socket = createConnection(socketPath)
    let settled = false
    socket.once('connect', () => {
      settled = true
      resolve({
        input: socket,
        write: chunk => socket.write(chunk),
        end: () => socket.end(),
        onError: fn => socket.on('error', fn),
        onClose: fn => socket.on('close', fn),
      })
    })
    socket.once('error', () => {
      if (settled) return
      settled = true
      socket.destroy()
      fallback()
    })
  })
}

function connect(usage) {
  const socketPath = process.env.CRA_SOCKET || homedir() + '/Library/Application Support/Cra/mcp.sock'
  const pending = new Map()
  let next = 0, closed, transport, lines
  function stop(error) {
    if (closed) return
    closed = error
    for (const request of pending.values()) request.reject(error)
    pending.clear()
    lines?.close()
    transport?.end()
  }
  function send(method, params, id) {
    transport.write(JSON.stringify({jsonrpc:'2.0', id, method, params}) + '\n')
  }
  function rpc(method, params) {
    if (closed) return Promise.reject(closed)
    if (!transport) return Promise.reject(new Error('Cra is not connected'))
    if (pending.size >= 24) return Promise.reject(new Error('Too many simultaneous calls'))
    const id = ++next
    return new Promise((resolve, reject) => {
      pending.set(id, {resolve, reject})
      send(method, params, id)
    })
  }
  return {
    async start() {
      transport = await connectTransport(socketPath)
      transport.onError(stop)
      transport.onClose(() => stop(new Error('Cra disconnected')))
      lines = createInterface({input: transport.input})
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
      if (transport && !closed) {
        for (const requestId of pending.keys()) send('notifications/cancelled', {requestId})
      }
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

function tabTag(index) {
  const letters = 'abcdefghijklmnopqrstuvwxyz'
  const q = Math.floor(index / 26), r = index % 26
  return q === 0 ? letters[r] : letters[r] + q
}

// Bind each ultra-short alias (@a1, @a2...) to this handle and the exact native ref.
// Rejects foreign-tab, forged, and modified aliases before dispatch while costing ~2 tokens/ref.
function referenceCodec(tag) {
  const issued = new Set()
  const meta = new Map()
  const matchAlias = new RegExp('^@' + tag + '([1-9]\\d*)$')
  let prefix, docId
  function resetDocument(document) {
    if (document && docId && document !== docId) {
      issued.clear()
      meta.clear()
    }
    if (document) docId = document
  }
  function shorten(ref) {
    if (typeof ref !== 'string') return ref
    const match = /^(e-[a-f0-9]{8}(?:-[a-f0-9]{4}){3}-[a-f0-9]{12}-)([1-9]\d*)$/.exec(ref)
    if (!match) return ref
    prefix ??= match[1]
    if (prefix !== match[1]) return ref
    if (issued.size >= 4000) {
      issued.clear()
      meta.clear()
    }
    issued.add(match[2])
    return '@' + tag + match[2]
  }
  function remember(alias, info) {
    if (typeof alias === 'string' && alias.startsWith('@' + tag)) meta.set(alias, info)
  }
  function info(alias) {
    return meta.get(alias)
  }
  function expand(value) {
    if (typeof value !== 'string' || !value.startsWith('@')) return value
    const match = matchAlias.exec(value)
    if (!prefix || !match || !issued.has(match[1])) throw Error('Invalid short ref for this tab. Take a new snapshot.')
    return prefix + match[1]
  }
  function args(input) {
    const output = {...input}
    for (const field of ['ref','targetRef','rootRef']) {
      if (Object.hasOwn(output, field)) output[field] = expand(output[field])
    }
    return output
  }
  return {shorten, expand, args, resetDocument, remember, info}
}

function cleanAttrs(attrs) {
  if (!attrs || typeof attrs !== 'object') return undefined
  const out = {}
  if (attrs.disabled === true) out.disabled = true
  if (attrs.checked === true || attrs.checked === 'true') out.checked = true
  else if (attrs.checked === 'mixed') out.checked = 'mixed'
  if (attrs.selected === true) out.selected = true
  if (attrs.expanded === true) out.expanded = true
  if (attrs.required === true) out.required = true
  if (attrs.focused === true) out.focused = true
  if (attrs.level != null) out.level = attrs.level
  if (attrs.frame != null && attrs.frame > 0) out.frame = attrs.frame
  if (attrs.crossSite) out.crossSite = attrs.crossSite
  return Object.keys(out).length ? out : undefined
}

function formatStateFlags(attrs) {
  const c = cleanAttrs(attrs)
  if (!c) return ''
  const flags = []
  if (c.disabled) flags.push('disabled')
  if (c.checked === true) flags.push('checked')
  else if (c.checked === 'mixed') flags.push('checked=mixed')
  if (c.selected) flags.push('selected')
  if (c.expanded) flags.push('expanded')
  if (c.required) flags.push('required')
  if (c.focused) flags.push('focused')
  if (c.frame) flags.push('frame=' + c.frame)
  if (c.crossSite) flags.push('crossSite')
  return flags.length ? ' [' + flags.join(' ') + ']' : ''
}

function formatViewRow(row) {
  const [role, name, ref, attrs] = row
  const label = (name ?? '').replace(/\s+/g, ' ').trim()
  if (role === 'heading') {
    const level = Math.min(6, Math.max(1, Number(attrs?.level) || 2))
    return '#'.repeat(level) + ' ' + label + (ref ? ' ' + ref : '')
  }
  const refPart = ref ? ' ' + ref : ''
  const labelPart = label ? ' ' + label : ''
  return role + refPart + labelPart + formatStateFlags(attrs)
}

function sliceBySection(elements, sectionQuery) {
  const words = wordsOf(sectionQuery)
  if (!words.length) return elements
  const out = []
  let active = false, activeLevel = 7
  for (const row of elements) {
    const [role, name, , attrs] = row
    if (role === 'heading') {
      const level = Math.min(6, Math.max(1, Number(attrs?.level) || 2))
      const text = (name ?? '').replace(/\s+/g, ' ').trim().toLowerCase()
      if (words.every(w => text.includes(w))) {
        active = true
        activeLevel = level
        out.push(row)
      } else if (active && level <= activeLevel) {
        active = false
      } else if (active) {
        out.push(row)
      }
    } else if (active) {
      out.push(row)
    }
  }
  return out
}

function annotateSections(elements) {
  let section = ''
  return elements.map(row => {
    const [role, name, ref, attrs] = row
    if (role === 'heading') section = (name ?? '').replace(/\s+/g, ' ').trim()
    return {role, name: (name ?? '').replace(/\s+/g, ' ').trim(), ref, attrs, section: role === 'heading' ? '' : section}
  })
}

function scoreMatch(item, words, rawQuery) {
  const nameLower = item.name.toLowerCase()
  const roleLower = item.role.toLowerCase()
  if (!words.length) return 10
  if (nameLower === rawQuery) return 100
  if (nameLower.startsWith(rawQuery)) return 80
  if (nameLower.includes(rawQuery)) return 65
  if (words.every(w => nameLower.includes(w))) return 50
  const combined = roleLower + ' ' + nameLower + (item.section ? ' ' + item.section.toLowerCase() : '')
  if (words.every(w => combined.includes(w))) return 35
  return 0
}

function wordsOf(text) {
  return String(text ?? '').trim().toLowerCase().split(/\s+/).filter(Boolean)
}

const CHECK_ROLES = new Set(['checkbox', 'radio', 'switch'])
const SELECT_ROLES = new Set(['combobox', 'listbox'])
const TEXT_ROLES = new Set(['textbox', 'searchbox', 'spinbutton', 'slider'])
const FORM_ROLES = new Set([...CHECK_ROLES, ...SELECT_ROLES, ...TEXT_ROLES])

export async function withCra(work, client, usage) {
  client ??= connect(usage)
  const owned = new Set(), handles = new Map()
  let nextTabIndex = 0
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
      const refs = referenceCodec(tabTag(nextTabIndex++))
      const reads = new Map()
      let previous
      const previousViews = new Map()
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

      function shortenSnapshot(result) {
        refs.resetDocument(result.document)
        let section = ''
        for (const row of result.elements) {
          if (row[0] === 'heading') section = (row[1] ?? '').replace(/\s+/g, ' ').trim()
          if (row[2]) {
            const alias = refs.shorten(row[2])
            row[2] = alias
            refs.remember(alias, {
              role: row[0], name: row[1] ?? '', section: row[0] === 'heading' ? '' : section,
              document: result.document, url: result.url, disabled: row[3]?.disabled === true
            })
          }
        }
        if (result.rootRef) result.rootRef = refs.shorten(result.rootRef)
        return result
      }

      function actWithReground(toolName, args) {
        const rawRef = args?.ref
        const allowReground = args?.reground !== false && typeof rawRef === 'string' && rawRef.startsWith('@')
        const cleanArgs = args && 'reground' in args ? (({reground, ...rest}) => rest)(args) : args
        const remembered = allowReground ? refs.info(rawRef) : undefined
        // Validate short refs synchronously before dispatch so invalid/foreign refs throw immediately.
        const initial = page(toolName, cleanArgs)
        if (!remembered) return initial
        return initial.catch(async error => {
          if (error.outcome?.input?.status === 'unknown' || !/Stale or unknown element ref/.test(error.message)) {
            throw error
          }
          // Safe same-document re-grounding: only when URL & document match and exactly one replacement exists.
          const fresh = shortenSnapshot(await page('page_snapshot', {interactive:true, compact:true}))
          if (fresh.document !== remembered.document || fresh.url !== remembered.url) throw error
          const items = annotateSections(fresh.elements)
          let candidates = items.filter(it => it.ref && it.role === remembered.role && it.name === remembered.name && (!remembered.disabled ? it.attrs?.disabled !== true : true))
          if (candidates.length > 1 && remembered.section) {
            candidates = candidates.filter(it => it.section === remembered.section)
          }
          if (candidates.length !== 1) throw error
          if (usage) usage.totals.regrounded++
          return await page(toolName, {...cleanArgs, ref: candidates[0].ref})
        })
      }

      const handle = Object.freeze({
        id, page, ref:refs.expand, close: () => close(id),
        read: (options = {}) => page('page_read', options),
        wait: (options = {}) => page('page_wait', options),
        async goto(url, waitOpts = {}) {
          previous = undefined
          previousViews.clear()
          await page('page_navigate', {url})
          return await page('page_wait', waitOpts)
        },
        // Search locally, with bounded pagination. Supports literal phrases, term arrays, or {allWords:true}.
        async find(query, {selector, offset = 0, pages = 3, limit = 5, radius = 80, allWords = false} = {}) {
          const multi = Array.isArray(query) || allWords
          const terms = Array.isArray(query)
            ? query.map(t => String(t).trim()).filter(Boolean)
            : (allWords ? wordsOf(query) : [query])
          if (!terms.length || terms.some(t => typeof t !== 'string' || !t.trim() || t.length > 256)) {
            throw Error('Use a literal phrase of 1–256 characters')
          }
          for (const [name, n, min, max] of [['pages',pages,1,10], ['limit',limit,1,50], ['radius',radius,0,500], ['offset',offset,0,10000000]]) {
            if (!Number.isInteger(n) || n < min || n > max) throw Error(name + ' must be an integer from ' + min + ' to ' + max)
          }
          const args = selector === undefined ? {} : {selector}
          if (features.has('page_read.links')) args.links = false
          const origin = offset
          let url, document, text = '', end = 0
          if (multi) {
            const lowerTerms = terms.map(t => t.toLowerCase())
            const matches = []
            for (let i = 0; i < pages; i++) {
              const row = await page('page_read', {...args, offset})
              if (i && (row.url !== url || row.document !== document)) throw Error('Page changed during search. Read again from the start.')
              url = row.url
              document = row.document
              if (row.nextOffset != null && row.nextOffset <= offset) throw Error('Page read made no progress')
              text += row.text
              offset = row.nextOffset
              // Scan complete lines; defer trailing partial line until the next page or EOF.
              const scanLimit = offset == null ? text.length : text.lastIndexOf('\n') + 1
              while (end < scanLimit && matches.length < limit) {
                const nl = text.indexOf('\n', end)
                const lineEnd = nl === -1 || nl >= scanLimit ? scanLimit : nl
                const line = text.slice(end, lineEnd)
                const lower = line.toLowerCase()
                if (lowerTerms.every(t => lower.includes(t))) {
                  matches.push([origin + end, line.trim()])
                }
                end = nl === -1 || nl >= scanLimit ? scanLimit : nl + 1
              }
              if (matches.length === limit) {
                if (end < text.length) offset = origin + end
                break
              }
              if (offset == null) break
            }
            if (offset != null && matches.length < limit && end > 0) offset = origin + end
            return {url, matches, nextOffset:offset}
          }
          const pattern = new RegExp(query.replace(/[.*+?^${}()|[\]\\]/g, '\\$&'), 'giu')
          const matches = []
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
        async links(query = '', {selector, limit = 15} = {}) {
          if (!Number.isInteger(limit) || limit < 1 || limit > 50) throw Error('limit must be an integer from 1 to 50')
          const row = await page('page_read', selector === undefined ? {} : {selector})
          const words = wordsOf(query)
          const seen = new Map()
          for (const link of row.links ?? []) {
            const text = (link.text ?? '').replace(/\s+/g, ' ').trim()
            const href = link.url ?? ''
            if (!href) continue
            const hay = (text + ' ' + href).toLowerCase()
            if (words.length && !words.every(w => hay.includes(w))) continue
            const prev = seen.get(href)
            if (!prev || text.length > prev.length) seen.set(href, text)
          }
          const items = [...seen.entries()].map(([href, text]) => [text, href])
          return {url:row.url, links:items.slice(0, limit), total:items.length}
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
        click: target => actWithReground('page_click', target),
        fill: (target, text) => actWithReground('page_fill', {...target, text}),
        type: (target, text) => actWithReground('page_type', {...target, text}),
        hover: target => actWithReground('page_hover', target),
        select: (target, choice) => actWithReground('page_select', {...target, ...(typeof choice === 'string' ? {label:choice} : choice)}),
        press: (key, options = {}) => page('page_press', {...options, key}),
        scroll: (options = {}) => page('page_scroll', options),
        dialog: (action, promptText) => page('page_dialog', promptText === undefined ? {action} : {action, promptText}),
        async snapshot({diff = true, shortRefs = false, ...opts} = {}) {
          const options = {interactive:true, ...opts, compact:true}
          const scope = JSON.stringify([shortRefs, options])
          const old = previous
          const result = await page('page_snapshot', options)
          if (shortRefs) shortenSnapshot(result)
          previous = {scope, result:structuredClone(result)}
          return diff && old?.scope === scope ? snapshotDelta(old.result, result, usage) : result
        },
        // Ultra-compact, section-aware ARIA view with @a1 refs and noise-free attributes.
        async view({diff = true, section, ...opts} = {}) {
          const options = {interactive:true, ...opts, compact:true}
          const scope = JSON.stringify([section ?? null, options])
          const old = previousViews.get(scope)
          const raw = shortenSnapshot(await page('page_snapshot', options))
          const result = section ? {...raw, elements:sliceBySection(raw.elements, section)} : raw
          if (previousViews.size >= 4 && !previousViews.has(scope)) previousViews.delete(previousViews.keys().next().value)
          previousViews.set(scope, structuredClone(result))
          if (diff && old) {
            const d = snapshotDelta(old, result, usage)
            if (!('elements' in d)) {
              if (!d.changed.length && !d.removed.length) return {unchanged:true}
              const out = {}
              if (d.changed.length) out.changed = d.changed.map(formatViewRow)
              if (d.removed.length) out.removed = d.removed
              return out
            }
          }
          const out = {url:result.url, view:result.elements.map(formatViewRow).join('\n')}
          if (result.notes) out.notes = result.notes
          if (result.frames) out.frames = result.frames
          if (result.truncated) out.truncated = true
          if (result.nextOffset != null) out.nextOffset = result.nextOffset
          if (result.hint) out.hint = result.hint
          return out
        },
        async outline(opts = {}) {
          const result = shortenSnapshot(await page('page_snapshot', {interactive:true, ...opts, compact:true}))
          const sections = []
          let current = null
          for (const row of result.elements) {
            const [role, name, ref, attrs] = row
            if (role === 'heading') {
              const level = Math.min(6, Math.max(1, Number(attrs?.level) || 2))
              current = {heading:(name ?? '').replace(/\s+/g, ' ').trim(), level, ref, controls:0}
              sections.push(current)
            } else {
              if (!current) {
                current = {heading:'(top)', level:0, controls:0}
                sections.push(current)
              }
              current.controls++
            }
          }
          const lines = sections.map(s =>
            (s.level ? '#'.repeat(s.level) + ' ' : '') + s.heading + (s.ref ? ' ' + s.ref : '') + ' (' + s.controls + ')'
          ).join('\n')
          const out = {url:result.url, controls:result.elements.filter(r => r[0] !== 'heading').length, outline:lines}
          if (result.truncated) out.truncated = true
          return out
        },
        async table(query = '', {selector, limit = 25} = {}) {
          if (!Number.isInteger(limit) || limit < 1 || limit > 200) throw Error('limit must be an integer from 1 to 200')
          const args = selector === undefined ? {} : {selector}
          if (features.has('page_read.links')) args.links = false
          const row = await page('page_read', args)
          const rawLines = (row.text ?? '').split(/\r?\n/)
          const words = wordsOf(query)
          let headers = null
          const rows = []
          for (const line of rawLines) {
            if (!line.includes('\t')) continue
            const cells = line.split('\t').map(c => c.trim())
            if (!headers) { headers = cells; continue }
            if (words.length) {
              const hay = cells.join(' ').toLowerCase()
              if (!words.every(w => hay.includes(w))) continue
            }
            rows.push(cells)
          }
          return {url:row.url, headers:headers ?? [], rows:rows.slice(0, limit), total:rows.length}
        },
        // Multi-word, section-aware, disabled-aware control finder.
        async locate(query = '', {role, near, enabled = true, limit = 5, viewport, selector, rootRef} = {}) {
          if (!Number.isInteger(limit) || limit < 1 || limit > 50) throw Error('limit must be an integer from 1 to 50')
          const snapOpts = {interactive:true, compact:true}
          if (viewport) snapOpts.viewport = true
          if (selector !== undefined) snapOpts.selector = selector
          if (rootRef !== undefined) snapOpts.rootRef = rootRef
          const result = shortenSnapshot(await page('page_snapshot', snapOpts))
          const items = annotateSections(result.elements)
          const roleSet = role ? new Set((Array.isArray(role) ? role : [role]).map(r => r.toLowerCase())) : null
          const nearWords = wordsOf(near)
          const queryWords = wordsOf(query)
          const rawQuery = String(query ?? '').trim().toLowerCase()
          const scored = []
          for (let i = 0; i < items.length; i++) {
            const item = items[i]
            if (!item.ref) continue
            if (enabled && item.attrs?.disabled === true) continue
            if (roleSet && !roleSet.has(item.role.toLowerCase())) continue
            if (nearWords.length && !nearWords.every(w => item.section.toLowerCase().includes(w))) continue
            const score = scoreMatch(item, queryWords, rawQuery)
            if (score <= 0) continue
            scored.push({item, score, index:i})
          }
          scored.sort((a, b) => b.score - a.score || a.item.name.length - b.item.name.length || a.index - b.index)
          const matches = scored.slice(0, limit).map(({item}) => {
            const entry = {ref:item.ref, role:item.role, name:item.name}
            if (item.section) entry.section = item.section
            const attrs = cleanAttrs(item.attrs)
            if (attrs) entry.attrs = attrs
            return entry
          })
          return {url:result.url, matches, total:scored.length}
        },
        // Resolve mixed form controls from one snapshot, skip already-matching checkboxes, and run one compact batch.
        async fillForm(fields, {submit, near, changes} = {}) {
          const entries = Array.isArray(fields) ? fields : Object.entries(fields ?? {})
          if (!entries.length && !submit) throw Error('Provide at least one field or submit target')
          const result = shortenSnapshot(await page('page_snapshot', {interactive:true, compact:true}))
          const items = annotateSections(result.elements)
          const nearWords = wordsOf(near)
          const pick = (label, roles) => {
            const qWords = wordsOf(label)
            const raw = String(label).trim().toLowerCase()
            const candidates = []
            for (let i = 0; i < items.length; i++) {
              const it = items[i]
              if (!it.ref || it.attrs?.disabled === true || !roles.has(it.role)) continue
              if (nearWords.length && !nearWords.every(w => it.section.toLowerCase().includes(w))) continue
              const score = scoreMatch(it, qWords, raw)
              if (score > 0) candidates.push({it, score, index:i})
            }
            candidates.sort((a, b) => b.score - a.score || a.it.name.length - b.it.name.length || a.index - b.index)
            if (!candidates.length) throw Error(`Form control not found: "${label}"`)
            if (candidates.length > 1 && candidates[0].score === candidates[1].score && candidates[0].it.name.length === candidates[1].it.name.length) {
              throw Error(`Ambiguous form control "${label}": ${candidates.slice(0, 3).map(c => c.it.name + (c.it.section ? ' (' + c.it.section + ')' : '')).join(', ')}`)
            }
            return candidates[0].it
          }
          const steps = [], filled = [], skipped = []
          for (const [label, value] of entries) {
            const control = pick(label, FORM_ROLES)
            if (CHECK_ROLES.has(control.role)) {
              const current = control.attrs?.checked === true || control.attrs?.checked === 'true'
              if (Boolean(value) === current) { skipped.push(control.name); continue }
              steps.push({tool:'page_click', arguments:{ref:control.ref}})
              filled.push(control.name)
            } else if (SELECT_ROLES.has(control.role)) {
              const arg = typeof value === 'object' && value !== null ? value : {label:String(value)}
              steps.push({tool:'page_select', arguments:{ref:control.ref, ...arg}})
              filled.push(control.name)
            } else {
              steps.push({tool:'page_fill', arguments:{ref:control.ref, text:String(value ?? '')}})
              filled.push(control.name)
            }
          }
          let submitted
          if (submit) {
            const btn = pick(submit === true ? 'submit' : String(submit), new Set(['button', 'link']))
            const args = {ref:btn.ref}
            if (changes === false) args.changes = false
            steps.push({tool:'page_click', arguments:args})
            submitted = btn.name
          }
          const batchResult = steps.length ? await handle.batch(steps) : {steps:[], content:[]}
          return {filled, skipped, ...(submitted ? {submitted} : {}), result:batchResult}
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
      let delay = 10
      for (;;) {
        try { await tab.wait(); return tab }
        catch (e) {
          if (Date.now() >= deadline || !/Page is not ready|isn't a web page \(about:blank/.test(e.message)) {
            await close(tabId)
            throw e
          }
          await new Promise(resolve => setTimeout(resolve, delay))
          delay = Math.min(50, Math.round(delay * 1.6))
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
      async function readFromTab(tab) {
        const {links, ...row} = await tab.read(args)
        if (row.text.length > maxChars) {
          const end = /[\uD800-\uDBFF]/.test(row.text[maxChars-1]) ? maxChars-1 : maxChars
          row.text = row.text.slice(0, end)
          row.nextOffset = (args.offset || 0) + end
        }
        return row
      }
      // Reuse up to 4 warm windowless tabs across 5-8 URLs instead of spawning new Chromium renderers.
      async function worker() {
        let tab
        try {
          while (next < urls.length) {
            const i = next++
            try {
              if (!tab) tab = await open(urls[i])
              else await tab.goto(urls[i])
              rows[i] = await readFromTab(tab)
            } catch (e) {
              rows[i] = {error:e.message}
              if (tab) { try { await tab.close() } catch {} tab = undefined }
            }
          }
        } finally {
          if (tab) await tab.close()
        }
      }
      const concurrency = Math.max(1, Math.min(urls.length, 8 - owned.size))
      await all(Array.from({length:concurrency}, worker))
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
Tab methods: view, outline, locate, fillForm, table, links, find, snapshot, read, batch, goto, click, fill, type, select, hover, press, scroll, wait, dialog, ref, close.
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
