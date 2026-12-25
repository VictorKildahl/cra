const assert = require("node:assert/strict");
const fs = require("node:fs");
const vm = require("node:vm");

const feed = "https://example.test/feed.xml";
let body;
const context = vm.createContext({cra: {session: {fetch: url => ({status: 200, url, body})}}});
const plugin = vm.runInContext(`(function() {${fs.readFileSync("resources/live-folder-plugins/rss/main.js", "utf8")}\n})()`, context);
const refresh = xml => {
    body = xml;
    return plugin.refresh({settings: {feed}, state: {}, now: 1_793_995_200});
};
const rss = (item, channel = "") => refresh(
    `<rss version="2.0"><channel><title>Feed</title>${channel}<item>${item}<link>/1</link></item></channel></rss>`);
const atom = (entry, title = "<title>Feed</title>") => refresh(
    `<feed xmlns="http://www.w3.org/2005/Atom">${title}<entry>${entry}<link href="/1"/><id>1</id></entry></feed>`);
const titleOf = snapshot => snapshot.items[0].title;

const prefixedAtom = entry => refresh('<atom:feed xmlns:atom="http://www.w3.org/2005/Atom"><atom:title>Feed</atom:title>' +
    `<atom:entry>${entry}</atom:entry></atom:feed>`);

const failures = [];
const test = (name, run) => {
    try { run(); } catch (error) { failures.push(`${name}: ${error.message}`); }
};

test("a comment opener inside CDATA leaves a feed that ends with a comment readable", () => {
    const snapshot = refresh("<rss version=\"2.0\"><channel><title>Feed</title><item><title>Post</title><link>/1</link>" +
        "<description><![CDATA[Open a comment with <!-- like this]]></description></item></channel></rss><!-- Cached page -->");
    assert.equal(titleOf(snapshot), "Post");
});
test("CDATA markers inside a comment leave the feed readable", () => {
    assert.equal(titleOf(rss("<title>Post</title><!-- <![CDATA[ -->")), "Post");
});
test("the post's own title wins over a media title before it", () => {
    const media = "<media:content url=\"/a.jpg\"><media:title>photo.jpg</media:title></media:content>";
    assert.equal(titleOf(rss(media + "<title>Post</title>")), "Post");
    assert.equal(titleOf(atom(media + "<title>Post</title>")), "Post");
    assert.equal(titleOf(rss("<dc:title>Only a prefixed title</dc:title>")), "Only a prefixed title");
});
test("named HTML entities are decoded with their case", () => {
    assert.equal(titleOf(rss("<title><![CDATA[Caf&eacute; &Eacute;cole &copy; &euro;5 &frac12; &yuml;]]></title>")), "Café École © €5 ½ ÿ");
    assert.equal(titleOf(rss("<title><![CDATA[&constructor; &unknown; &QUOT;]]></title>")), "&constructor; &unknown; \"");
});
test("an Atom title of type html is read as HTML", () => {
    assert.equal(titleOf(atom("<title type=\"html\">Don&amp;#8217;t &lt;em&gt;panic&lt;/em&gt; Q&amp;amp;A</title>")), "Don’t panic Q&A");
    assert.equal(titleOf(atom("<title type=\"html\">The &amp;lt;dialog&amp;gt; element</title>")), "The <dialog> element");
    assert.equal(titleOf(atom("<title type=\"html\"><![CDATA[The &lt;dialog&gt; <b>element</b>]]></title>")), "The <dialog> element");
    assert.equal(atom("<title>Post</title>", "<title type=\"html\">Q&amp;amp;A</title>").folderTitle, "Q&A");
});
test("a plain Atom title keeps the tag names it writes", () => {
    assert.equal(titleOf(atom("<title>Styling &lt;audio&gt; with CSS</title>")), "Styling <audio> with CSS");
});
test("less-than and greater-than signs in CDATA stay, tags go", () => {
    assert.equal(titleOf(rss("<title><![CDATA[Why a < b and c > d, <b>explained</b>]]></title>")), "Why a < b and c > d, explained");
});

test("arrows in CDATA stay, comments go", () => {
    assert.equal(titleOf(rss("<title><![CDATA[Why x <- 1 and y -> 2]]></title>")), "Why x <- 1 and y -> 2");
    assert.equal(titleOf(rss("<title><![CDATA[Post<!-- a > b -->]]></title>")), "Post");
});
test("a prefixed Atom entry's own elements win over others' of the same name", () => {
    const icon = '<atom:content type="xhtml"><svg><title>icon</title></svg></atom:content>';
    assert.equal(titleOf(prefixedAtom(`${icon}<atom:title>Post</atom:title><atom:link href="/1"/>`)), "Post");
    const [item] = prefixedAtom("<atom:id>https://example.test/1</atom:id><id>urn:other</id>" +
        "<atom:updated>2026-11-08T10:00:00Z</atom:updated><updated>never</updated>").items;
    assert.equal(item.url, "https://example.test/1");
    assert.equal(item.createdAt, 1_794_132_000);
});
test("an address keeps a parameter named like an HTML entity", () => {
    const [item] = refresh('<feed xmlns="http://www.w3.org/2005/Atom"><title>Feed</title><entry><title>Post</title>' +
        '<link href="/search?q=A&amp;copy;B"/><id>1</id></entry></feed>').items;
    assert.equal(item.url, "https://example.test/search?q=A&copy;B");
});
test("the reported feed shows its titles", () => {
    const snapshot = refresh(fs.readFileSync("Tests/Fixtures/LiveFolders/rss-titles.xml", "utf8"));
    assert.equal(snapshot.items.map(item => item.title).join("|"), "1. Café © 2026|2. Real title|3. Why a < b and c > d");
});

assert.deepEqual(failures, []);
console.log("RSS feed tests passed");
