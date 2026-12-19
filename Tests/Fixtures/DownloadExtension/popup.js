// Saves a file from the popup document as soon as it opens, the way an extension's
// "Download" button does: chrome.downloads with a blob: address made here (GitHub #218).
// A second one names folders below the Downloads directory, as Pinterest savers and scrapers do
// ("a file path relative to the Downloads directory", GitHub #1982).
const url = URL.createObjectURL(new Blob(["Cra download fixture\n"], { type: "text/plain" }));
Promise.all([
  chrome.downloads.download({ url, filename: "cra-popup-download.txt", saveAs: false }),
  chrome.downloads.download({ url, filename: "CraFixture/Pins-2026/cra-folder-download.txt", saveAs: false }),
])
  .then(() => { document.body.textContent = "Saved"; })
  .catch((e) => { document.body.textContent = "Failed: " + e.message; });
