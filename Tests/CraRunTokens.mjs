// Opt-in. Use only clean loopback pages and count the exact framed output, including the random nonce.
import assert from 'node:assert/strict'
import {createServer} from 'node:http'
import {once} from 'node:events'
import {withCra, frame, meter} from '../scripts/cra-run.mjs'

const server = createServer((req, res) => {
  res.setHeader('Content-Type', 'text/html; charset=utf-8')
  if (req.url === '/split') return res.end('<main>' + 'x'.repeat(19997) + 'deliver tomorrow</main>')
  if (req.url === '/controls') {
    const buttons = Array.from({length:120}, (_, i) =>
      '<button onclick="document.title=this.textContent">Item ' + i + '</button>')
    return res.end('<title>Controls</title>' + buttons.join(''))
  }
  const items = Array.from({length:120}, (_, i) =>
    '<p>Order ' + (1700+i) + ' is ' + (i%2 ? 'processing' : 'shipped') + '. Expected delivery on May ' + (i%28+1) + '.</p>')
  res.end('<title>Orders</title><main>' + items.join('') + '</main><button>More</button>')
})
server.listen(0, '127.0.0.1')
await once(server, 'listening')
try {
  const url = 'http://127.0.0.1:' + server.address().port + '/'
  const usage = meter()
  // Fixed nonce for reproducible envelope overhead. Live responses always use random nonces.
  const tokens = value => usage.count(frame(value).replace(/nonce="[^"]+"/, 'nonce="VE2z4uhHA6U0nGaq"') + '\n')
  await withCra(async ({withTabs}) => {
    await withTabs([url], async ([tab]) => {
      const full = await tab.read()
      assert.ok(usage.totals.setupTokens > 0)
      const match = await tab.find('Order 1759', {radius:50})
      assert.equal(match.matches.length, 1)
      const expected = 'Order 1759 is processing. Expected delivery on May 4.'
      assert.ok(full.text.includes(expected) && match.matches[0][1].includes(expected))
      assert.equal(full.text.indexOf(expected), match.matches[0][0])
      const setupTokens = usage.totals.setupTokens
      const calls = usage.totals.calls
      const [again, second] = await Promise.all([tab.find('Order 1759', {radius:50}), tab.find('Order 1799')])
      assert.equal(second.matches.length, 1)
      assert.equal(usage.totals.calls, calls+1)
      assert.equal(usage.totals.sharedReads, 1)
      assert.deepEqual(again, match)
      assert.equal(usage.totals.setupTokens, setupTokens)
      const fullTokens = tokens(full), matchTokens = tokens(match)
      assert.ok(matchTokens < fullTokens / 5)
      console.log({encoding:usage.totals.encoding, fullTokens, matchTokens, setupTokens})
    }, {clean:true})
    await withTabs([url+'controls'], async ([tab]) => {
      const calls = usage.totals.calls
      const [full, short] = await Promise.all([
        tab.snapshot({diff:false}), tab.snapshot({diff:false, shortRefs:true})
      ])
      assert.equal(usage.totals.calls, calls+1)
      assert.equal(full.elements.length, 120)
      const restored = structuredClone(short)
      for (const row of restored.elements) row[2] = tab.ref(row[2])
      assert.deepEqual(restored, full)
      const fullTokens = tokens(full), shortTokens = tokens(short)
      console.log({controls:short.elements.length, fullTokens, shortTokens})
      assert.ok(shortTokens < fullTokens * 0.8)
      const target = short.elements.find(row => row[1] === 'Item 17')
      await tab.click({ref:target[2]})
      await tab.wait({title:'Item 17'})
    }, {clean:true})
    await withTabs([url+'split'], async ([tab]) => {
      const first = await tab.find('deliver tomorrow', {pages:1})
      assert.deepEqual(first.matches, [])
      assert.ok(first.nextOffset > 0 && first.nextOffset <= 19997)
      const rest = await tab.find('deliver tomorrow', {offset:first.nextOffset, radius:0})
      assert.deepEqual(rest.matches, [[19997, 'deliver tomorrow']])
    }, {clean:true})
  }, undefined, usage)
} finally {
  server.close()
  server.closeAllConnections()
}
