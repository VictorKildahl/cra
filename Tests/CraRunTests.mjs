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
  }, [{name:'tabs_read'}])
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
