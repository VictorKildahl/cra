document.addEventListener('cra-context-request', async (event) => {
  let result;
  try {
    result = await chrome.runtime.sendMessage({ type: 'context', label: event.detail });
  } catch (error) {
    result = `error: ${error.message}`;
  }
  document.dispatchEvent(new CustomEvent('cra-context-result', { detail: result }));
});
document.addEventListener('cra-discard-request', async (event) => {
  let result;
  try {
    result = await chrome.runtime.sendMessage({ type: 'discard', n: event.detail });
  } catch (error) {
    result = `discard ${event.detail}: error ${error.message}`;
  }
  document.dispatchEvent(new CustomEvent('cra-discard-result', { detail: result }));
});
document.addEventListener('cra-index-request', async (event) => {
  let result;
  try {
    result = await chrome.runtime.sendMessage({ type: 'index', label: event.detail });
  } catch (error) {
    result = `index ${event.detail}: error ${error.message}`;
  }
  document.dispatchEvent(new CustomEvent('cra-index-result', { detail: result }));
});
