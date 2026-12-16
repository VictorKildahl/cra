// Opt-in benchmark against a running Cra. Only temporary clean tabs and loopback fixtures.
import assert from 'node:assert/strict'
import {createServer} from 'node:http'
import {once} from 'node:events'
import {withCra} from '../scripts/cra-run.mjs'

const server = createServer((req, res) => {
  res.setHeader('Content-Type', 'text/html')
  setTimeout(() => res.end('<title>Fixture</title><h1>Item ' + Number(req.url.slice(1)) +
    '</h1><button>Read</button><input id="q"><main>' + 'Example article text. '.repeat(400) + '</main>'), 250)
})
server.listen(0, '127.0.0.1')
await once(server, 'listening')
try {
  const urls = [1,2,3,4].map(i => 'http://127.0.0.1:' + server.address().port + '/' + i)
  await withCra(async ({withTabs, listTabs, all}) => {
    const before = new Set((await listTabs()).map(t => t.id))
    const created = new Set()
    const measure = async parallel => {
      const start = performance.now()
      let bytes = 0
      const read = async tab => {
        created.add(tab.id)
        const row = await tab.read()
        bytes += Buffer.byteLength(JSON.stringify(row))
        return row.text.split('\n')[0]
      }
      const result = []
      if (parallel) {
        result.push(...await withTabs(urls, tabs => all(tabs.map(read)), {clean:true}))
      } else {
        for (const url of urls) result.push(await withTabs([url], ([tab]) => read(tab), {clean:true}))
      }
      const ms = Math.round(performance.now() - start)
      assert.deepEqual(result, ['Item 1','Item 2','Item 3','Item 4'])
      assert.equal((await listTabs()).some(t => created.has(t.id) && !before.has(t.id)), false)
      return {parallel, ms, rawReadBytes:bytes, answerBytes:Buffer.byteLength(JSON.stringify(result))}
    }
    for (const parallel of [false,true,true,false,false,true]) console.log(await measure(parallel))
    await withTabs([urls[0]], async ([tab]) => {
      const first = await tab.snapshot()
      assert.ok(first.elements.length)
      assert.deepEqual(await tab.snapshot(), {changed:[],removed:[]})
      const result = await tab.batch([
        {tool:'page_fill', arguments:{selector:'#q', text:'local test'}},
        {tool:'page_wait', arguments:{selector:'#q'}},
        {tool:'page_read', arguments:{selector:'h1'}}
      ])
      assert.deepEqual(result.steps.map(s => s.status), ['succeeded','succeeded','succeeded'])
      assert.equal(result.content.length, 1)
      assert.match(result.content[0], /Item 1/)
    }, {clean:true})
  })
} finally { server.close(); server.closeAllConnections() }
