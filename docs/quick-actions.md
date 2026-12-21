# Quick Actions

Open Settings ▸ Design ▸ Command bar ▸ Quick Actions ▸ Edit…, or find **Quick Actions**
in the command bar. Each unique alias has either a fixed URL or a JavaScript destination.
Choose the destination type, fill it in and click Add or Save. The list shows URLs and a
discreet JavaScript label; its existing pencil and remove buttons work for both types.

URL aliases behave as before: the whole alias opens its address, case-insensitively.
Words after a URL alias, or a trailing space, return to normal search.

## JavaScript destinations

Write only the script body, not a function. `args` holds the words after the alias,
split on whitespace; quotes are ordinary characters, not shell syntax. `currentURL`
is this window's page URL, or `null` when there is none.

For example, set the alias to `gh`, choose JavaScript, and paste:

```javascript
if (args.length === 0) {
  return null
}

const query = args.join(' ')
if (/^[\w.-]+\/[\w.-]+$/.test(query)) {
  return `https://github.com/${query}`
}

const number = query.match(/^#?(\d+)$/)?.[1]
const repo = currentURL?.match(/^https:\/\/github\.com\/([\w.-]+\/[\w.-]+)/)?.[1]
if (number && repo) {
  return `https://github.com/${repo}/pull/${number}`
}

return `https://github.com/search?q=${encodeURIComponent(query)}`
```

Only a matching alias executes its snippet. There is no rule order or command argument:
Cra already picked the action. Its HTTP(S) URL becomes the top result. `null`, exceptions,
invalid results and timeouts silently use normal command-bar behavior for the original
query, without rebuilding it from its words. Explicitly picking another result or entering
a search scope with Tab keeps that choice. A space after a JavaScript alias stays an argument
separator, even if a search engine has the same keyword.

Only primitive strings are accepted. Empty strings and every non-string value, including
`false`, `0`, `undefined`, arrays and objects, use the original query.
When a JavaScript action declines the query, the first row explicitly shows
**Search <default engine>** and searches the whole query, including the alias.

⌘T opens the result in a new tab; ⌘L edits the current page. Enter waits for a pending
evaluation, so typing and immediately pressing Return does not accidentally search the alias.
Search suggestions do not send a recognized JavaScript alias and its arguments to the search engine.

Snippets run synchronously in Cra's existing plugin host, outside the page, with a 250 ms
timeout. They have JavaScript's standard built-ins, not browser globals such as `window`,
`document`, `URL` or `fetch`. They cannot access page content, files, network or sign-ins.
Each invocation has fresh state.

## Local storage and compatibility

Quick Actions stay on this Mac, outside settings sync. `quick-actions.json` keeps only
URL destinations, as alias-to-URL strings. `quick-action-scripts.json` keeps JavaScript
destinations, as alias-to-script strings. Model fixtures pin both files and the unchanged
legacy URL format. An older Cra ignores the scripts file and still reads every URL alias.
Aliases are unique across both files; if a hand edit or an older Cra creates a duplicate,
the URL takes precedence.

The earlier Custom Commands prototype is no longer loaded or shown. Its experimental
`custom-commands.json` file is left untouched: to reuse a snippet, add an alias here,
remove its function wrapper and its command check, and keep just the body.
