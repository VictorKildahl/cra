// Opt-in accuracy, token and latency benchmark against a running Cra.
// Uses only clean temporary tabs and loopback fixtures.
import assert from 'node:assert/strict'
import {createServer} from 'node:http'
import {once} from 'node:events'
import {withCra, frame, meter} from '../scripts/cra-run.mjs'

const server = createServer((req, res) => {
  res.setHeader('Content-Type', 'text/html; charset=utf-8')
  const u = new URL(req.url, 'http://127.0.0.1')
  if (u.pathname === '/catalog') {
    const names = [
      'Desk Lamp','Wool Blanket','Coffee Grinder','Steel Bottle','Ceramic Mug',
      'Linen Towel','Oak Tray','Glass Pitcher','Tea Kettle','Stone Bowl',
      'Brass Spoon','Cotton Apron','Bamboo Brush','Cast Skillet','Cork Coaster','Wood Frame'
    ]
    const cards = names.map((n, i) =>
      `<section><h2>${n}</h2><p>Price $${15+i*3}</p><button ${i===0?'disabled':''} onclick="document.title='Added: ${n}'">Add to Cart</button><button disabled>Quick Buy</button></section>`
    ).join('')
    return res.end(`<title>Catalog</title><main>${cards}</main>`)
  }
  if (u.pathname === '/shipping') {
    const opts = Array.from({length:35}, (_, i) => `<button onclick="document.title='Opt ${i}'">Standard Ground Delivery Zone ${i}</button>`).join('')
    return res.end(`<title>Shipping</title><main>${opts}<button onclick="document.title='Express Selected'">Express Overnight Shipping</button></main>`)
  }
  if (u.pathname === '/spa') {
    return res.end(`<title>SPA</title><main><div id="box"><button id="go" onclick="document.title='Confirmed'">Confirm Order</button></div>
      <button id="rerender" onclick="document.getElementById('box').innerHTML='<button id=go2 onclick=&quot;document.title=\\'Confirmed\\'&quot;>Confirm Order</button>'">Rerender</button>
      <button id="dup" onclick="document.getElementById('box').innerHTML='<button>Confirm Order</button><button>Confirm Order</button>'">Duplicate</button></main>`)
  }
  if (u.pathname === '/spa-other') {
    return res.end(`<title>Other</title><main><button onclick="document.title='Wrong Page'">Confirm Order</button></main>`)
  }
  if (u.pathname === '/form') {
    return res.end(`<title>Signup</title><main><form onsubmit="event.preventDefault();document.title=[name.value,email.value,plan.value,updates.checked,terms.checked].join('|')">
      <label>Full Name <input id="name" type="text"></label>
      <label>Email <input id="email" type="email"></label>
      <label>Plan <select id="plan"><option value="free">Free</option><option value="pro">Pro</option><option value="team">Team</option></select></label>
      <label><input id="updates" type="checkbox" checked> Receive Updates</label>
      <label><input id="terms" type="checkbox"> Accept Terms</label>
      <button type="submit">Create Account</button>
    </form></main>`)
  }
  if (u.pathname === '/links') {
    const links = Array.from({length:48}, (_, i) =>
      i === 31
        ? `<a href="/docs/pricing">API Pricing Guide</a>`
        : `<a href="/item/${i}">Resource Article ${i}</a>`
    ).join('<br>')
    return res.end(`<title>Links</title><main>${links}</main>`)
  }
  if (u.pathname === '/orders') {
    const items = Array.from({length:120}, (_, i) =>
      `<p>Order ${1700+i} is ${i%2 ? 'processing' : 'shipped'}. Expected delivery on May ${(i%28)+1}.</p>`
    ).join('')
    return res.end(`<title>Orders</title><main>${items}</main>`)
  }
  if (u.pathname.startsWith('/page/')) {
    const n = u.pathname.slice(6)
    return setTimeout(() => res.end(`<title>Page ${n}</title><h1>Heading ${n}</h1><main>${'Body text. '.repeat(200)}</main>`), 150)
  }
  if (u.pathname === '/table') {
    const rows = Array.from({length:60}, (_, i) =>
      `<tr><td>INV-${2000+i}</td><td>${i%3===0?'Acme':'Globex'}</td><td>$${100+i*15}</td><td>${i%4===0?'Overdue':'Paid'}</td></tr>`
    ).join('')
    return res.end(`<title>Invoices</title><main><table><thead><tr><th>Invoice</th><th>Client</th><th>Amount</th><th>Status</th></tr></thead><tbody>${rows}</tbody></table></main>`)
  }
  if (u.pathname === '/rich120') {
    const blocks = Array.from({length:20}, (_, s) =>
      `<section><h2>Section ${s}</h2>` +
      `<button onclick="document.title='Btn ${s}'">Action ${s}</button>` +
      `<button disabled>Locked ${s}</button>` +
      `<input aria-label="Note ${s}" type="text">` +
      `<input aria-label="Flag ${s}" type="checkbox" ${s%2?'checked':''}>` +
      `<select aria-label="Tier ${s}"><option>Basic</option><option>Plus</option></select>` +
      `</section>`
    ).join('')
    return res.end(`<title>Rich</title><main>${blocks}</main>`)
  }
  res.end('ok')
})

server.listen(0, '127.0.0.1')
await once(server, 'listening')
const base = 'http://127.0.0.1:' + server.address().port
const usage = meter()
const tok = v => usage.count(frame(v).replace(/nonce="[^"]+"/, 'nonce="VE2z4uhHA6U0nGaq"') + '\n')

try {
  const report = {}
  const tConnect = performance.now()
  await withCra(async ({withTabs, readUrls}) => {
    report.connectMs = Math.round(performance.now() - tConnect)

    // 1. Ambiguous repeated controls across 16 sections + disabled decoys
    await withTabs([base + '/catalog'], async ([tab]) => {
      const found = await tab.locate('add to cart', {near:'Ceramic Mug'})
      assert.equal(found.matches.length, 1)
      assert.equal(found.matches[0].section, 'Ceramic Mug')
      await tab.click({ref:found.matches[0].ref})
      await tab.wait({title:'Added: Ceramic Mug'})
      // Disabled buttons are excluded by default
      const disabledDefault = await tab.locate('quick buy', {near:'Ceramic Mug'})
      assert.equal(disabledDefault.matches.length, 0)
      const disabledIncluded = await tab.locate('quick buy', {near:'Ceramic Mug', enabled:false})
      assert.equal(disabledIncluded.matches.length, 1)
      report.task1_ambiguous = {passed:true, tokens:tok(found)}
    }, {clean:true})

    // 2. Multi-word control query
    await withTabs([base + '/shipping'], async ([tab]) => {
      const found = await tab.locate('express shipping')
      assert.equal(found.matches.length, 1)
      assert.equal(found.matches[0].name, 'Express Overnight Shipping')
      await tab.click({ref:found.matches[0].ref})
      await tab.wait({title:'Express Selected'})
      report.task2_multiword = {passed:true, tokens:tok(found)}
    }, {clean:true})

    // 3. Dynamic SPA re-render stale-ref recovery + strict safety refusals
    await withTabs([base + '/spa'], async ([tab]) => {
      const confirm = (await tab.locate('Confirm Order')).matches[0]
      const rerender = (await tab.locate('Rerender')).matches[0]
      await tab.click({ref:rerender.ref})
      const beforeReground = usage.totals.regrounded
      await tab.click({ref:confirm.ref})
      await tab.wait({title:'Confirmed'})
      assert.equal(usage.totals.regrounded, beforeReground + 1)

      // Ambiguous redraw MUST refuse to guess
      const dup = (await tab.locate('Duplicate')).matches[0]
      const freshConfirm = (await tab.locate('Confirm Order')).matches[0]
      await tab.click({ref:dup.ref})
      await assert.rejects(tab.click({ref:freshConfirm.ref}), /Stale or unknown element ref/)

      // Cross-navigation MUST refuse to re-ground
      const snap = (await tab.locate('Rerender')).matches[0]
      await tab.goto(base + '/spa-other')
      await assert.rejects(tab.click({ref:snap.ref}), /Invalid short ref|Stale or unknown element ref/)
      report.task3_staleRef = {passed:true, regrounded:usage.totals.regrounded}
    }, {clean:true})

    // 4. Mixed multi-field form with pre-checked checkbox + dropdown + submit in 1 batch
    await withTabs([base + '/form'], async ([tab]) => {
      const callsBefore = usage.totals.calls
      const form = await tab.fillForm({
        'Full Name': 'Ada Lovelace',
        'Email': 'ada@example.com',
        'Plan': 'Pro',
        'Receive Updates': true,
        'Accept Terms': true,
      }, {submit:'Create Account'})
      await tab.wait({title:'Ada Lovelace|ada@example.com|pro|true|true'})
      assert.deepEqual(form.skipped, ['Receive Updates'])
      assert.equal(form.submitted, 'Create Account')
      report.task4_mixedForm = {passed:true, calls:usage.totals.calls - callsBefore, skippedAlreadyChecked:form.skipped}
    }, {clean:true})

    // 5. Targeted link extraction
    await withTabs([base + '/links'], async ([tab]) => {
      const found = await tab.links('pricing guide')
      assert.equal(found.links.length, 1)
      assert.equal(found.links[0][0], 'API Pricing Guide')
      assert.match(found.links[0][1], /\/docs\/pricing$/)
      report.task5_links = {passed:true, tokens:tok(found)}
    }, {clean:true})

    // 6. Multi-word fact search across long document
    await withTabs([base + '/orders'], async ([tab]) => {
      const found = await tab.find('shipped May 15', {allWords:true})
      assert.ok(found.matches.length >= 1)
      assert.ok(found.matches.every(([, line]) => line.includes('shipped') && line.includes('May 15')))
      report.task6_multiwordFind = {passed:true, matches:found.matches.length, tokens:tok(found)}
    }, {clean:true})

    // 7. 8-URL parallel readUrls with warm tab pooling
    const t8 = performance.now()
    const urls8 = Array.from({length:8}, (_, i) => `${base}/page/${i+1}`)
    const rows8 = await readUrls(urls8, {maxChars:400})
    assert.ok(rows8.every((r, i) => r.text?.includes(`Heading ${i+1}`)))
    report.task7_read8Urls = {passed:true, ms:Math.round(performance.now() - t8)}

    // 8. Rich 120-control snapshot: UUID JSON vs @a1 JSON vs compact view vs section view vs outline + diff
    await withTabs([base + '/rich120'], async ([tab]) => {
      const [full, short, view, sectionView, outline] = await Promise.all([
        tab.snapshot({diff:false}),
        tab.snapshot({diff:false, shortRefs:true}),
        tab.view({diff:false}),
        tab.view({diff:false, section:'Section 14'}),
        tab.outline(),
      ])
      const unchanged = await tab.view()
      assert.deepEqual(unchanged, {unchanged:true})
      assert.match(sectionView.view, /Section 14/)
      assert.match(sectionView.view, /Action 14/)
      assert.doesNotMatch(sectionView.view, /Section 15/)
      const target = (await tab.locate('Action 14', {near:'Section 14'})).matches[0]
      await tab.click({ref:target.ref})
      await tab.wait({title:'Btn 14'})
      report.task8_rich120 = {
        passed:true,
        elements:full.elements.length,
        uuidTokens:tok(full),
        shortJsonTokens:tok(short),
        compactViewTokens:tok(view),
        sectionViewTokens:tok(sectionView),
        unchangedViewTokens:tok(unchanged),
        outlineTokens:tok(outline),
      }
    }, {clean:true})

    // 9. Structured table extraction without JS evaluation
    await withTabs([base + '/table'], async ([tab]) => {
      const full = await tab.read()
      const t = await tab.table('Acme Overdue')
      assert.deepEqual(t.headers, ['Invoice','Client','Amount','Status'])
      assert.equal(t.rows.length, 5)
      assert.ok(t.rows.every(r => r[1] === 'Acme' && r[3] === 'Overdue'))
      report.task9_table = {passed:true, fullReadTokens:tok(full), tableTokens:tok(t), rows:t.rows.length}
    }, {clean:true})
  }, undefined, usage)

  console.log(JSON.stringify(report, null, 2))
} finally {
  server.close()
  server.closeAllConnections()
}
