import Foundation

/// Boosts that come with Cra, for what Arc fixed on a site with a hidden extension of its own. Each is
/// on from the start and listed in Library ▸ Boosts like any Boost, where it can be turned off but not
/// renamed, edited or deleted. Only its switch is saved (the ids turned off, in
/// disabled-built-in-boosts.json beside boosts.json), never the Boost itself, so an update that
/// changes a site's selectors reaches everyone who has it on.
public enum BuiltInBoosts {
    /// The name the store's buttons take, where Arc puts the first word of its own.
    public static let productName = "Cra"

    /// The Chrome Web Store as Arc 1.176.0 shows it: "Add to Cra" on the install button, and no "Switch
    /// to Chrome" banner or dialog; nor Google's newer "Switch to Chrome?" popup, which Arc still shows. Arc does it with its built-in component extension (`<APP_NAME> Internal
    /// Extension` 0.0.10, its background.js: a stylesheet inserted while the page loads, and a script that
    /// renames the buttons and removes the dialogs and the Info banner, for five seconds and then as the
    /// page changes). Cra lets no extension run on the store (`ExtensionSiteAccess.cantAccess`), so the
    /// same stylesheet and script come as a Boost.
    public static let webStore: Boost = {
        var b = Boost(id: UUID(uuidString: "CA000000-B005-4000-8000-000000000001")!, host: "chromewebstore.google.com",
                      name: L10n.tr("Add to \(productName)"))
        b.css = (webStoreHidden + [googlesSwitchToChrome]).joined(separator: ",\n") + " { display: none !important; }"
        b.js = webStoreScript
        return b
    }()

    public static let all = [webStore]

    public static func isBuiltIn(_ id: UUID) -> Bool { all.contains { $0.id == id } }

    /// What BoostStore holds: the saved Boosts, then each built-in as this Cra makes it, off when its
    /// id is in `off`. A saved copy of a built-in's id gives way to it.
    public static func merged(_ saved: [Boost], off: Set<UUID>) -> [Boost] {
        saved.filter { !isBuiltIn($0.id) } + all.map { b in
            var b = b
            b.enabled = !off.contains(b.id)
            return b
        }
    }

    /// What boosts.json keeps: the user's own Boosts.
    public static func saved(_ boosts: [Boost]) -> [Boost] { boosts.filter { !isBuiltIn($0.id) } }

    /// What disabled-built-in-boosts.json keeps: the built-ins turned off, in their order.
    public static func off(in boosts: [Boost]) -> [UUID] {
        boosts.filter { isBuiltIn($0.id) && !$0.enabled }.map(\.id)
    }

    /// Delete: a built-in stays, to be turned off instead.
    public static func deleting(_ id: UUID, from boosts: [Boost]) -> [Boost] {
        isBuiltIn(id) ? boosts : boosts.filter { $0.id != id }
    }

    /// Arc's selectors: the "Switch to Chrome" dialog (its link to google.com/chrome, or its info
    /// icon's path) and the Info banner whose button names Chrome.
    static let webStoreHidden = [
        #"div[role="dialog"]:has(a[href*="google.com/chrome"])"#,
        #"div[role="dialog"]:has(path[d="M11 7h2v2h-2zm0 4h2v6h-2z"])"#,
        #"div[aria-label="Info"]:has(button[aria-label*="Chrome"])"#,
    ]

    /// Not in Arc: Google's newer "Switch to Chrome?" popup ("Google recommends using Chrome when using extensions and
    /// themes.", No thanks / Yes), which came after Arc's development stopped and which Arc 1.176.0 still shows. Google's
    /// account bar (`header#gb`) shows it in its callout, a frame from ogs.google.com/widget/callout named "callout" in
    /// a 370 × 186 pt box under the bar (measured on the store, 30 Nov 2026); nothing of Arc's reaches into that frame.
    /// The box goes with the frame, so nothing invisible lies over the install button.
    static let googlesSwitchToChrome = #"div:has(> iframe[name="callout"])"#

    /// Arc's script, as it runs on the store, with its own names: "Chrome" becomes the product's name
    /// in each button's label (`div > button > span`), also when the store changes the label later;
    /// the dialogs and the banner go, every half second for five seconds and on each change to the page.
    /// A second run on the same document renames and removes again but adds no second watcher.
    /// One step beyond Arc: a label's watcher also takes a new text node in the label (`childList`), where
    /// Arc's takes only edits to the text and leaves "Add to Chrome"; its own rename then calls it once more,
    /// and that call finds no "Chrome".
    static let webStoreScript = #"""
    (name => {
      const label = 'div > button > span';
      const rename = (span, watch) => {
        if (span.textContent.includes('Chrome')) span.textContent = span.textContent.replace(/Chrome/g, name);
        if (watch) new MutationObserver(() => rename(span, false))
          .observe(span, { characterData: true, childList: true, subtree: true });
      };
      const ownText = e => [...e.childNodes].filter(n => n.nodeType === Node.TEXT_NODE).map(n => n.textContent).join('').trim();
      const removeSwitchToChrome = () => {
        document.querySelector('div[role="dialog"] a[href*="google.com/chrome"]')?.closest('div[role="dialog"]')?.remove();
        document.querySelector('div[role="dialog"] path[d="M11 7h2v2h-2zm0 4h2v6h-2z"]')?.closest('div[role="dialog"]')?.remove();
        document.querySelectorAll('div[aria-label="Info"]').forEach(e => { if (e.querySelector('button[aria-label*="Chrome"]')) e.remove(); });
        for (const span of document.querySelectorAll(label)) {
          const box = span.parentElement?.parentElement?.parentElement?.parentElement;
          if (!box) continue;
          if ([...box.querySelectorAll('section > div > div > div > div')].find(e => ownText(e).includes('Chrome'))) { box.remove(); break; }
        }
      };
      removeSwitchToChrome();
      for (const span of document.querySelectorAll(label)) rename(span, false);
      if (window.__craWebStore) return;
      window.__craWebStore = true;
      const start = () => {
        if (!document.body) return;
        removeSwitchToChrome();
        let runs = 0;
        const timer = setInterval(() => { removeSwitchToChrome(); if (++runs >= 10) clearInterval(timer); }, 500);
        for (const span of document.querySelectorAll(label)) rename(span, true);
        new MutationObserver(records => {
          removeSwitchToChrome();
          for (const r of records) {
            if (r.type !== 'childList') continue;
            for (const n of r.addedNodes) {
              if (n.nodeType !== Node.ELEMENT_NODE) continue;
              if (n.matches(label)) rename(n, true); else for (const span of n.querySelectorAll(label)) rename(span, true);
            }
          }
        }).observe(document.body, { childList: true, subtree: true });
      };
      document.readyState === 'loading' ? document.addEventListener('DOMContentLoaded', start, { once: true }) : start();
    })
    """# + "(\"\(productName)\")"
}
