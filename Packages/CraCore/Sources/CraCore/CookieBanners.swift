import Foundation

/// Arc's Settings ▸ General "Block Cookie Banners" (off by default, Arc 1.172.1). Cra's blocker
/// filters requests by domain, so banners are hidden instead: the consent managers most sites use,
/// by the containers they put on the page, and the scroll lock some of them set while showing.
public enum CookieBanners {
    /// The banners' containers (OneTrust, Cookiebot, Didomi, Quantcast, TrustArc, Usercentrics,
    /// CookieYes, Osano, iubenda, Complianz, Termly, Sourcepoint, Klaro, Borlabs, Axeptio, Google's
    /// Funding Choices, CookieConsent).
    public static let selectors = [
        "#onetrust-banner-sdk", "#onetrust-consent-sdk", "#CybotCookiebotDialog", "#CybotCookiebotDialogBodyUnderlay",
        "#didomi-host", ".qc-cmp2-container", "#qc-cmp2-container", "#truste-consent-track", ".truste_overlay",
        ".truste_box_overlay", "#usercentrics-root", "#usercentrics-cmp-ui", ".cky-consent-container", ".cky-overlay",
        ".osano-cm-window", "#iubenda-cs-banner", "#cmplz-cookiebanner-container", ".cmplz-cookiebanner", "#termly-code-snippet-support",
        "[id^=\"sp_message_container\"]", ".klaro .cookie-notice", "#BorlabsCookieBox", "#axeptio_overlay",
        "#fides-banner-container", ".fc-consent-root", ".cc-window", ".cc-banner", "#cookie-law-info-bar", "#cookie-notice",
    ]

    /// The stylesheet a page gets: the banners hidden, scrolling and clicks back where a banner locked them. A
    /// manager's lock class can outlive its hidden banner and take the pointer as well as scrolling: Didomi's
    /// popup sets `body.didomi-popup-open { pointer-events: none !important }`, which left fcbarcelona.com unclickable.
    ///
    /// A banner inside an open modal `<dialog>` stays: the dialog makes the rest of the page inert, and hiding
    /// what's in it leaves an invisible dialog over the page that takes every click. Closing that dialog
    /// doesn't help: Cookiebot's Overlay layout opens it again at once, so the prompt shows and can be answered
    /// (scandichotels.com, equinor.com, #2292).
    public static let css: String = {
        let hide = ":is(" + selectors.joined(separator: ", ") + "):not(dialog:modal *)"
            + " { display: none !important; visibility: hidden !important; }"
        let unlock = "html.sp-message-open, body.didomi-popup-open, body.cmplz-blocked-content, body.cky-modal-open, "
            + "body.onetrust-consent-sdk-open { overflow: auto !important; position: static !important; pointer-events: auto !important; }"
        // Sourcepoint can fix the body as well as the root while its message is open.
        let sourcepointBody = "html.sp-message-open:has([id^=sp_message_container]) > body"
            + " { overflow: auto !important; position: static !important; }"
        // Fides keeps its preferences dialog in the DOM even when closed.
        let fidesBody = #"body.fides-no-scroll:has(#fides-banner-container):not(:has(#fides-modal:not([aria-hidden="true"]), dialog[open]))"#
            + " { overflow-y: auto !important; }"
        return [hide, unlock, sourcepointBody, fidesBody].joined(separator: " ")
    }()
}
