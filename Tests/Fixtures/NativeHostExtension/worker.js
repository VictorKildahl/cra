// Connects to Claude Code's native messaging host, as the Claude in Chrome extension does, and sends it a message.
// <origin>/page.html?n=native-<label>-echo-<ping> says the host answered, and ...-disconnected-<reason> that the port
// closed, with Chromium's reason ("Native host has exited.", "Specified native messaging host not found.").
const host = 'com.anthropic.claude_code_browser_extension';
const ports = [];
chrome.runtime.onMessage.addListener((message) => {
  if (message?.type !== 'connect') return;
  const say = (what) => fetch(`${message.origin}/page.html?n=native-${message.label}-${what}`, { mode: 'no-cors' });
  const port = chrome.runtime.connectNative(host);
  ports.push(port);
  port.onMessage.addListener((reply) => say(`echo-${reply.ping}`));
  port.onDisconnect.addListener(() => say(`disconnected-${encodeURIComponent(chrome.runtime.lastError?.message ?? 'no reason')}`));
  port.postMessage({ ping: 'hello' });
});
