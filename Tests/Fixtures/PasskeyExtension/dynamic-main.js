// The page's main world, registered at run time (Bitwarden's fido2-page-script.js): takes the request over.
(() => {
  window.__craWrapped = (window.__craWrapped || []).concat("dynamic");
  navigator.credentials.get = (options) => new Promise((resolve, reject) => {
    const id = Math.random().toString(36).slice(2);
    const answer = (event) => {
      if (event.source !== window || !event.data || event.data.kind !== "cra-passkey-answer" || event.data.id !== id) return;
      window.removeEventListener("message", answer);
      event.data.credential ? resolve(event.data.credential) : reject(new DOMException("no answer", "NotAllowedError"));
    };
    window.addEventListener("message", answer);
    window.postMessage({ kind: "cra-passkey-ask", id }, "*");
  });
})();
