// The page's main world, from a script tag the isolated script adds (Bitwarden's way before main-world scripts).
(() => {
  window.__craWrapped = (window.__craWrapped || []).concat("tag");
  const previous = navigator.credentials.get;
  navigator.credentials.get = (options) => previous(options);
})();
