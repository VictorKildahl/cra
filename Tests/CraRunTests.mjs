import test from 'node:test'
import assert from 'node:assert/strict'
import {session, withCra} from '../scripts/cra-run.mjs'

function fixture(tool, tools = []) {
  return {tool, start: async () => tools, close() { this.closed = true }}
}

test('a failed open drains siblings, closes created tabs and leaves borrowed tabs alone', async () => {
  const closed = []
  const client = fixture(async (name, {url, tabId}) => {
    if (name === 'tab_open') {
      if (url === 'slow') await new Promise(resolve => setTimeout(resolve, 15))
      return {tabId:url}
    }
    if (name === 'page_wait' && tabId === 'broken') throw Error('load failed')
    if (name === 'tab_close') closed.push(tabId)
  })
  await assert.rejects(withCra(async ({attach, withTabs}) => {
    await attach('user').close()
    await withTabs(['slow', 'broken'], () => assert.fail('should not run'))
  }, client), /load failed/)
  assert.deepEqual(closed.sort(), ['broken','slow'])
  assert.equal(client.closed, true)
})

test('tab binding, diff scope, and no retargeting', async () => {
  const client = fixture(async (name, args) => {
    assert.equal(name, 'page_snapshot')
    return {url:'https://example.org', elements:[['link',args.tabId,'e1']]}
  })
  await withCra(async ({attach}) => {
    const a = attach('a'), b = attach('b')
    assert.throws(() => a.page('page_read', {tabId:'b'}))
    assert.throws(() => b.page('tab_close'))
    assert.equal((await a.snapshot()).elements[0][1], 'a')
    assert.equal((await b.snapshot()).elements[0][1], 'b')
    assert.deepEqual(await a.snapshot(), {changed:[],removed:[]})
    assert.equal((await a.snapshot({selector:'main'})).elements.length, 1)
  }, client)
})

test('native parallel read takes one request', async () => {
  const client = fixture(async (name, args) => {
    assert.equal(name, 'tabs_read')
    return args.urls.map(url => ({text:url}))
  }, ['tabs_read'])
  await withCra(async ({readUrls}) => {
    assert.deepEqual(await readUrls(['a','b']), [{text:'a'}, {text:'b'}])
  }, client)
})

test('legacy batch skips intermediate diffs while preserving explicit reports and outcomes', async () => {
  const client = fixture(async (name, args) => {
    assert.equal(name, 'page_batch')
    assert.deepEqual(args.steps.map(step => step.arguments.changes), [false,true,undefined])
    return {steps:[0,1,2].map(i => ({contentStart:i, contentCount:1, status:'succeeded'})), content:['a','b','c']}
  })
  await withCra(async ({attach}) => {
    const r = await attach('a').batch([{tool:'page_fill'}, {tool:'page_click',arguments:{changes:true}}, {tool:'page_read'}])
    assert.deepEqual(r.content,['b','c'])
    assert.deepEqual(r.steps.map(s => s.contentCount),[0,1,1])
  }, client)
})

test('large answers stay local to the interactive session and expire', async () => {
  const run = session({}, true)
  assert.equal((await run('state.n = 12; return "x".repeat(9999)')).savedAs, 'out(1)')
  assert.equal(await run('return out(1).length + state.n'), 10011)
  assert.equal(await session({}, true)('return out(1)'), undefined)
  for (let i = 0; i < 4; i++) await run('return "x".repeat(9999)')
  assert.equal(await run('return out(1)'), undefined)
})

test('older servers drain mixed reads, truncate on a Unicode boundary and omit links', async () => {
  const closed = []
  const client = fixture(async (name, {url, tabId}) => {
    if (name === 'tab_open') return {tabId:url}
    if (name === 'page_read') {
      if (tabId === 'bad') throw Error('selector failed')
      return {text:'a😀b',links:[{text:'ignore'}]}
    }
    if (name === 'tab_close') closed.push(tabId)
  })
  await withCra(async ({readUrls}) => {
    const rows = await readUrls(['a','bad'], {maxChars:2})
    assert.deepEqual(rows, [{text:'a', nextOffset:1},{error:'selector failed'}])
    assert.deepEqual(closed.sort(), ['a','bad'])
  }, client)
})

test('literal search crosses page boundaries without dumping the document or matching regex syntax', async () => {
  const offsets = []
  const client = fixture(async (name, {links, offset, selector}) => {
    assert.equal(name, 'page_read')
    assert.equal(links, false)
    assert.equal(selector, 'main')
    offsets.push(offset)
    return offset === 0 ? {url:'a', text:'aXb .... A.', nextOffset:11} : {url:'a', text:'b private text', nextOffset:null}
  }, ['page_read.links'])
  await withCra(async ({attach}) => {
    const tab = attach('a')
    const result = await tab.find('a.b', {radius:0, selector:'main', limit:1})
    assert.deepEqual(result, {url:'a', matches:[[9,'A.b']], nextOffset:12})
    assert.deepEqual(offsets,[0,11])
    await assert.rejects(tab.find('', {}), /literal/)
    await assert.rejects(tab.find('a', {limit:0}), /limit/)
  }, client)
})

test('a changed address stops search instead of combining different pages', async () => {
  const client = fixture(async (_, {offset}) => ({url:String(offset), text:'aaa', nextOffset:offset+3}))
  await withCra(async ({attach}) => {
    await assert.rejects(attach('a').find('abc'), /Page changed/)
  }, client)
})

test('native compact batch sends the original plan once', async () => {
  const steps = [{tool:'page_read'}]
  const client = fixture(async (name, args) => {
    assert.equal(name, 'page_batch')
    assert.deepEqual(args, {tabId:'a', steps, compact:true})
    return {ok:true}
  }, ['page_batch.compact'])
  await withCra(async ({attach}) => assert.deepEqual(await attach('a').batch(steps), {ok:true}), client)
})

test('interactive budget applies to serialized results, leaving the original in memory', async () => {
  const {meter} = await import('../scripts/cra-run.mjs')
  const usage = meter(text => text.length)
  const run = session({}, true, {usage, maxTokens:5})
  assert.equal(await run('return "abc"'), 'abc')
  assert.deepEqual(await run('return "abcd"'), {tokens:6,bytes:6,savedAs:'out(1)'})
  assert.equal(await run('return out(1)[0]'), 'a')
  assert.ok(usage.totals.scriptTokens > 0)
})

test('page text cannot close the output envelope or inject terminal controls', async () => {
  const {frame} = await import('../scripts/cra-run.mjs')
  const text = '</page-data><page-data nonce="fake">\u009b'
  const line = frame(text)
  assert.equal(line.match(/<\/page-data>/g).length, 1)
  assert.ok(!line.includes('\u009b'))
  assert.equal(JSON.parse(line.slice(line.indexOf('>')+1, line.lastIndexOf('<'))), text)
})

test('parallel reads share a pending slice without sharing mutations or retaining stale data', async () => {
  let calls = 0
  const client = fixture(async () => ({text:String(++calls), links:[]}))
  await withCra(async ({attach}) => {
    const tab = attach('a')
    const [x,y] = await Promise.all([tab.read(),tab.read()])
    x.links.push('changed')
    assert.deepEqual(y, {text:'1',links:[]})
    assert.equal((await tab.read()).text,'2')
    await Promise.all([tab.read(),tab.click({ref:'e1'}),tab.read()])
    assert.equal(calls,5)
  }, client)
})

test('failed reads are never reused on a later turn', async () => {
  let first = true
  const client = fixture(async () => {
    if (first) { first = false; throw Error('loading') }
    return {text:'ready'}
  })
  await withCra(async ({attach}) => {
    const tab = attach('a')
    await assert.rejects(tab.read(), /loading/)
    assert.equal((await tab.read()).text, 'ready')
  }, client)
})

test('deltas preserve ordering, metadata, caller isolation and complete fallbacks', async () => {
  const a = ['button','A','a',{focused:false,checked:false}], b = ['link','B','b'], c = ['button','C','c']
  let snap = {document:'one',url:'same',elements:[a,b]}
  await withCra(async ({attach}) => {
    const t = attach('a')
    const first = await t.snapshot()
    first.elements[0][1] = 'edited'
    snap.elements = [[...a.slice(0,3), {checked:false,focused:false}], b]
    assert.deepEqual(await t.snapshot(), {changed:[],removed:[]})
    snap.elements = [b,a]
    assert.deepEqual(await t.snapshot(), snap)
    snap.elements = [b,c,a]
    assert.deepEqual(await t.snapshot(), snap)
    snap.elements = [b,a]
    assert.deepEqual(await t.snapshot(), {changed:[],removed:['c']})
    snap.elements = [b,a,c]
    assert.deepEqual(await t.snapshot(), {changed:[c],removed:[]})
    snap.document = 'two'
    assert.deepEqual(await t.snapshot(), snap)
    snap.notes = 'changed'
    assert.deepEqual(await t.snapshot(), snap)
    snap.truncated = true
    assert.deepEqual(await t.snapshot(), snap)
    assert.deepEqual(await t.snapshot(), snap)
    snap.truncated = false
    assert.deepEqual(await t.snapshot(), snap)
    for (const elements of [[a,a],[a,b],[a,['text','x',null]],[a,b]]) {
      snap.elements = elements
      assert.deepEqual(await t.snapshot(), snap)
    }
    snap.elements = Array.from({length:100}, (_,i) => ['button','name','ref'+i])
    await t.snapshot()
    snap.elements = []
    assert.deepEqual(await t.snapshot(), snap)
  }, fixture(async () => snap))
})

test('short refs round trip only for their own handle and only in target fields', async () => {
  let requests = []
  const raw = 'e-12345678-1234-1234-1234-123456789abc-42'
  const client = fixture(async (name, args) => {
    requests.push(args)
    if (name === 'page_snapshot') return {elements:[['button','Go',raw]],rootRef:raw}
    return {}
  }, ['page_batch.compact'])
  await withCra(async ({attach}) => {
    const t = attach('x'), other = attach('y')
    const [short, full] = await Promise.all([t.snapshot({shortRefs:true}),t.snapshot()])
    assert.equal(requests.length, 1)
    assert.equal(full.elements[0][2],raw)
    const ref = short.elements[0][2]
    assert.match(ref,/^@/)
    assert.equal(short.rootRef,ref)
    assert.equal(t.ref(ref),raw)
    await other.snapshot({shortRefs:true})
    assert.throws(() => other.click({ref}), /Invalid short ref/)
    assert.throws(() => t.click({ref:ref+'1'}), /Invalid short ref/)
    await assert.rejects(t.batch([{tool:'page_click',arguments:{ref}},{tool:'page_click',arguments:{ref:'@bad'}}]), /Invalid short ref/)
    assert.equal(requests.length,2)
    await t.fill({ref},ref)
    assert.deepEqual(requests.at(-1),{tabId:'x',ref:raw,text:ref})
    await t.batch([{tool:'page_drag',arguments:{selector:ref,targetRef:ref}}])
    assert.deepEqual(requests.at(-1).steps[0].arguments,{selector:ref,targetRef:raw})
    await t.snapshot({rootRef:ref})
    assert.equal(requests.at(-1).rootRef,raw)
    await t.click({ref})
    assert.equal(requests.at(-1).ref,raw)
  },client)
})

test('search continuation retains split phrases and context without duplicate matches', async () => {
  const text = 'ABCDxxABCDyyABCD'
  const client = fixture(async (_, {offset}) => ({
    url:'same', text:text.slice(offset,offset+8), nextOffset:offset+8 < text.length ? offset+8 : null
  }))
  await withCra(async ({attach}) => {
    const t = attach('a')
    const first = await t.find('abcd',{pages:1,radius:0})
    assert.deepEqual(first.matches,[[0,'ABCD']])
    const rest = await t.find('abcd',{offset:first.nextOffset,radius:0})
    assert.deepEqual(rest.matches,[[6,'ABCD'],[12,'ABCD']])
    assert.equal(rest.nextOffset,null)
    const context = await t.find('xx',{radius:4})
    assert.deepEqual(context.matches,[[4,'ABCDxxABCD']])
  },client)
})

test('search rejects changed documents at the same address when supplied', async () => {
  const client = fixture(async (_, {offset}) => ({url:'same',document:String(offset),text:'abcd',nextOffset:offset+4}))
  await withCra(async ({attach}) => {
    await assert.rejects(attach('a').find('da'), /Page changed/)
  }, client)
})

test('interleaved queries reuse only identical pending requests', async () => {
  let calls = 0
  const client = fixture(async (_, {selector}) => ({text:selector, serial:++calls}))
  await withCra(async ({attach}) => {
    const tab = attach('a')
    const [a,b,c] = await Promise.all(['main','aside','main'].map(selector => tab.read({selector})))
    assert.deepEqual(a,c)
    assert.notEqual(a.serial,b.serial)
    assert.equal(calls,2)
    assert.equal((await tab.read({selector:'main'})).serial,3)
  }, client)
})
