// The page asks with `cra-tab-index-request` (detail: the check's name) and hears back in `cra-tab-index-result`.
document.addEventListener('cra-tab-index-request', async (event) => {
  let result;
  try {
    result = await chrome.runtime.sendMessage({ check: event.detail });
  } catch (error) {
    result = `${event.detail}: error ${error.message}`;
  }
  document.dispatchEvent(new CustomEvent('cra-tab-index-result', { detail: result }));
});
