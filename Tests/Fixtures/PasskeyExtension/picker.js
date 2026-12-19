// Bitwarden's popout says it is ready once its page runs, and its session waits for that before showing passkeys.
chrome.runtime.sendMessage({ kind: "cra-passkey-picker-ready" });
