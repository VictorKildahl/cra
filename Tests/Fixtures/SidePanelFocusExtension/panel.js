const prompt = document.getElementById('prompt');
prompt.focus();
window.addEventListener('load', () => prompt.focus());
function panelState() {
  return JSON.stringify({
    active: document.activeElement ? document.activeElement.id : '',
    value: prompt.value,
  });
}
