# Per-profile network configuration and developer emulation

Cra can give each Chromium profile its own fixed proxy and, separately, an opt-in developer
emulation configuration. Both features are profile-scoped: they do not change macOS network
settings, the system clock or time zone, other applications, other Cra profiles, or Chromium's
process-wide network configuration.

The ordinary profile-creation flow stays unchanged. The New Profile dialog only adds an optional
"Configure network and emulation after creation" entry; leaving it off creates the profile exactly
as before. The same settings remain editable later in Settings ▸ Profiles without deleting or
recreating the profile.

## Interface

![Optional advanced configuration in New Profile](screenshots/profile-network/profile-creation.png)

![Progressive-disclosure Network row](screenshots/profile-network/settings-collapsed.png)

![Per-profile proxy editor and privacy disclosure](screenshots/profile-network/settings-network-expanded.png)

![Per-profile proxy editor in dark appearance](screenshots/profile-network/settings-network-dark.png)

![Proxy validation](screenshots/profile-network/proxy-validation.png)

![Developer emulation editor](screenshots/profile-network/settings-emulation-expanded.png)

## Manual validation evidence

The connection-test evidence below used a controlled local forwarding proxy. The proxy fixture
recorded the expected `CONNECT api.ipify.org:443` tunnel after the user explicitly consented to
the external diagnostic request.

![Consent-gated connection test through a controlled forwarding proxy](screenshots/profile-network/connection-test-success.png)

The residential-proxy evidence below was captured after the WebRTC direct-IP leak fix. Pixelscan
reported the proxied Chromium profile as a United States residential exit while continuing to
report proxy/inconsistency signals expected for an HTTP proxy that cannot carry WebRTC UDP.

![Pixelscan result through a residential proxy after the WebRTC fix](screenshots/profile-network/pixelscan-residential-proxy.png)

## Proxy configuration

Settings ▸ Profiles ▸ Network accepts a fixed proxy server using one of the protocols Chromium's
profile-scoped proxy preference supports:

- HTTP (`host:port`)
- HTTPS (`https://host:port`)
- SOCKS4 (`socks4://host:port`)
- SOCKS5 (`socks5://host:port`)

The host may be a DNS hostname, an IPv4 address or an IPv6 address. IPv6 input is canonicalized
and bracketed before it is written to Chromium. The port must be 1–65535. Hosts containing
credentials, URL paths, whitespace or other malformed input are rejected rather than rewritten
into a different valid configuration. Bypass entries are validated individually and encoded as
Chromium's comma-separated `bypass_list`; whitespace, empty entries, commas and semicolons inside
an entry are rejected.

Internationalized domain names are not silently converted. Enter the punycode A-label form for
such a proxy host, so the value Cra validates is byte-for-byte the value Chromium and the
credential lookup use.

The saved configuration is written to the profile's own Chromium `proxy` preference as
`mode: fixed_servers`. No command-line flag is used. Profiles without a record in
`profile-network.json` are unmanaged and keep exactly their previous behavior, including profiles
created before this feature. Saving and then choosing **Use Browser Default** leaves an explicit
empty record, so Cra resets the fixed-server preference it wrote while still leaving pre-existing
unmanaged profiles alone.

### Extension and policy precedence

Chromium proxy extensions and enterprise policy can outrank a user-controlled fixed-server
preference. Cra therefore treats the effective preference, not the saved input, as the truth:
Settings shows when an extension controls the profile's proxy, or when policy/another external
controller prevents Cra's value from becoming effective. It does not report a user-entered proxy
as active merely because it was saved.

This does not replace or weaken Chromium's `chrome.proxy` extension API. Extensions keep their
normal precedence rules; Cra only makes the resulting state visible.

### WebRTC privacy while proxied

A fixed HTTP or SOCKS proxy does not by itself stop WebRTC from offering a non-proxied UDP
candidate. Without a further policy, a page could see the machine's direct public IP address even
while its ordinary requests use the profile proxy. When Cra's fixed proxy is active it therefore
sets the same profile's `webrtc.ip_handling_policy` to `disable_non_proxied_udp`; choosing **Use
Browser Default** resets that preference too. If Chromium policy or another controller prevents
that WebRTC write while the proxy itself is active, Settings says so rather than implying the
leak protection is in effect.

This is a deliberate privacy/connectivity tradeoff. The direct public IP is not exposed through
non-proxied UDP, but some WebRTC calling services need a working proxied or TURN path, and a site
can sometimes infer proxy use from the absence of a matching WebRTC address. Cra does not try to
hide that protocol limitation or fabricate a WebRTC identity.

### Proxy authentication

HTTP and HTTPS proxies may use a username and password. Chromium does not support username/password
authentication for SOCKS4 or SOCKS5 proxies, so the editor disables those credential fields for
SOCKS and explains the limitation instead of presenting nonfunctional controls.

Passwords are stored only in the local macOS login Keychain, in nonsynchronizable generic-password
items under `dk.kildahl.cra.proxy-credentials`. An item's account key is:

```text
<profile-key>/<scheme>/<canonical-host>:<port>/<username>
```

The profile JSON stores the endpoint and username needed to edit the configuration, but never the
password. Network configuration and passwords do not sync between computers. Logs contain only a
redacted scheme/host/port summary; passwords and credential account names are not logged. Profile
deletion removes the profile's matching credential items. Changing endpoints removes superseded
items. Cancelling an edit writes nothing.

Chromium's authentication hook reads the Keychain item only when the proxy challenge matches the
exact profile, scheme, canonical host, port and username. It supplies credentials on the first
attempt. If they are absent or wrong, Chromium's normal authentication prompt behavior is used.
Certificate validation is never weakened.

### Test Connection

**Test Connection…** is explicit and consent-gated. Before any request is made, Cra discloses that
it will contact `https://api.ipify.org?format=json` once through the entered proxy configuration in
a dedicated hidden profile named `.proxy-connection-test-<profile-key>`. The endpoint can see the
proxy's public exit IP. No browsing history or cookies are sent. Proxy credentials are sent only
to the proxy if it asks for them.

The hidden profile is isolated from the profile being edited, so testing an unsaved endpoint does
not mutate the active profile. Unsaved test passwords are held only in Chromium process memory and
cleared when the test finishes; they are never written to the Keychain or disk. One test runs at a
time, with a bounded timeout. The result reports response latency and the time of the last test.
Cancel finishes the test immediately, clears the ephemeral credential and, on the Chromium engine,
drops the hidden profile's unanswered request. Chromium can keep a loaded profile's files open
until quit, so the hidden profile's folder is removed before the engine starts on the next launch.
Tests do not repeat in the background.

## Developer emulation

Settings ▸ Profiles ▸ Network also contains progressive-disclosure developer emulation controls.
They are for regional and device testing and use Chromium's documented DevTools emulation domain;
Cra does not implement an independent JavaScript injection framework and does not weaken its
fingerprinting protection.

A preset menu can fill Windows Desktop, macOS Desktop, Linux Desktop, Android Mobile or
iPhone-sized Viewport values without saving them. Presets are conveniences, not separate identities:
the explicit fields they fill are what persist, and every value remains editable before Save. The
iPhone-sized preset intentionally changes only viewport/mobile/touch values; it does not claim an
iPhone's WebKit engine while the page is still Chromium. Browser-default behavior remains the
default and browser languages remain managed through Cra's existing per-profile Languages row, which
uses Chromium's `intl.accept_languages`/`intl.selected_languages` preferences.

Independently optional groups are:

- user agent and Accept-Language
- viewport width, height, device scale factor and mobile mode
- time zone
- geolocation latitude, longitude and accuracy
- touch emulation and maximum touch points

Every group validates as a complete unit. Partial or malformed values are rejected rather than
normalized into another configuration. User agents are size- and control-character-limited;
Accept-Language requires a user-agent override because Chromium applies it as part of that
override. Time zones must be valid IANA identifiers known to the operating system. Geolocation
uses Chromium's valid coordinate ranges.

Cra applies the overrides to each normal Chromium page in the profile with DevTools methods such as
`Emulation.setUserAgentOverride`, `Emulation.setDeviceMetricsOverride`,
`Emulation.setTimezoneOverride`, `Emulation.setGeolocationOverride` and
`Emulation.setTouchEmulationEnabled`. Incognito pages, agent pages and WebKit-hosted protected-media
pages are excluded.

Ordinary new pages hold their first URL or saved-history load until the commands have completed or
a short timeout has elapsed, so the first document sees the emulation. Network preferences are
written in the same pre-navigation window, so a managed profile's first document does not race its
proxy preference. Pre-created spare pages apply network preferences and emulation before they
receive their first real URL. Popup/extension-adopted contents can begin before adoption; Cra
applies emulation as soon as adoption makes a DevTools target available, but their very first
network request is not guaranteed to see every override. This is a Chromium popup-lifecycle
limitation rather than a second emulation mechanism.

**Reset to Browser Default** sends Chromium's reset/clear emulation commands to pages Cra has
emulated and removes the profile's saved emulation configuration. Emulation application is
serialized per page so a reset and a newer override cannot interleave.

These controls are not a fingerprint-spoofing feature. They do not fabricate hardware identities,
canvas/WebGL values, client-hints metadata, CAPTCHA evasion, anti-bot behavior or anti-fraud
circumvention. A custom user-agent string alone does not rewrite every possible client-hints
surface; it is a documented DevTools emulation override for testing, not a complete device identity.

## Persistence and migration

`profile-network.json` is local to the Mac and has a versioned record per profile key:

```json
{
  "default": {
    "version": 1,
    "proxyManaged": true,
    "proxy": { "...": "..." },
    "emulation": { "...": "..." }
  },
  "14f0f59b-9550-4ec8-ae91-5c4bd112a4b5": {
    "version": 1,
    "proxyManaged": true,
    "proxy": { "...": "..." }
  }
}
```

Missing files and missing records mean unmanaged legacy behavior. Missing fields decode as browser
defaults. Invalid persisted proxy or emulation values fail validation rather than being silently
repaired. Passwords never appear in this file.

## Implementation map

- `Packages/CraCore/Sources/CraCore/ProfileNetworkConfiguration.swift`: proxy model, validation,
  canonicalization and Chromium preference encoding.
- `Packages/CraCore/Sources/CraCore/ProfileEmulationConfiguration.swift`: emulation model,
  validation and deterministic DevTools command generation.
- `Packages/CraCore/Sources/CraCore/ProxyConnectionTestProfile.swift`: hidden test-profile naming
  and startup cleanup decision.
- `Sources/Cra/Services/ProfileNetworkStore.swift`: local persistence, credential lifecycle and
  profile deletion cleanup.
- `Sources/Cra/Services/ProfileProxySettings.swift`: per-profile preference application and
  extension/policy-aware status.
- `Sources/Cra/Services/ProxyConnectionTester.swift`: isolated consent-gated connection test.
- `Sources/Cra/Services/ProfileEmulationSettings.swift`: serialized page-level emulation
  application and reset.
- `engine/chromium/cra/proxy_auth.mm`: exact-match Keychain/ephemeral credential hook for HTTP
  and HTTPS proxy authentication.
- `engine/chromium/patches/cra-proxy-auth.patch`: Chromium integration point in
  `ChromeContentBrowserClient::CreateLoginDelegate`.


## Engine coverage and limitations

Native Chromium pages are the target of this contribution. WebKit-backed protected-media pages use
WebKit's networking and do not implement Chromium's per-profile proxy preference or DevTools
emulation surface; Cra must not claim that those pages honor the configuration. The compatibility
CEF bridge can apply profile preferences that existed before this feature, but it does not implement
the new first-load emulation hold, proxy-auth hook or general fetch cancellation. The Chromium
layer must also preserve the deliberate `disable_non_proxied_udp` value when off-the-record
profiles are created; the prebuilt engine predates that adjustment. The interface is therefore
accurate about Chromium-only emulation, and secondary-engine behavior requires a separate upstream
enhancement before it can be claimed.

Incognito pages are deliberately excluded from persistent emulation. They do not have a separate
network configuration either. Chromium's off-the-record profile shares the original profile's
relevant preferences, so a private page in a managed profile uses that profile's proxy policy; Cra
also applies the preference before an incognito page's first navigation just as it does for a
normal page. The credential hook maps an off-the-record challenge back to its original profile.
Persistent developer emulation remains normal-page-only. Popups and other already-created contents
receive emulation when Cra adopts them; their first network request is not guaranteed to see the
override.

## Troubleshooting

- **Proxy status says it applies when the profile loads:** open or switch to a Space on that
  profile. Chromium creates profile preferences only with the profile.
- **Controlled by extension or policy:** Chromium gives that controller precedence. Disable or
  reconfigure the extension/policy rather than repeatedly writing over it.
- **SOCKS credentials are unavailable:** this is a Chromium transport limitation, not missing UI.
  Use unauthenticated SOCKS or an HTTP/HTTPS proxy.
- **A proxied profile cannot make a WebRTC call:** the privacy policy blocks non-proxied UDP so the
  call cannot expose the direct public IP. The service needs a working proxied or TURN path; use
  Browser Default for profiles where that tradeoff is unwanted.
- **Test Connection asks for consent every time:** intentional. The external IP endpoint is never
  contacted in the background or without an explicit action.
- **A custom user agent does not reproduce another browser exactly:** the rendering engine remains
  Chromium. Client-hints metadata and platform APIs are not fully rewritten by the user-agent string
  alone.

## Build validation

Use the repository's normal commands:

```sh
scripts/build.sh debug
scripts/test.sh core
scripts/test.sh
scripts/lint.py
```

The ordinary app build uses the prebuilt engine in `vendor/engine` and compiles the Swift bridge
interface, not Chromium itself. The proxy-auth hook, first-load hold and fetch cancellation in
`engine/chromium/cra` require a local `scripts/build-chromium.sh` engine and `CRA_ENGINE_OUT` (or the
documented local-engine path) for runtime validation. Check disk space before attempting that build;
a Chromium checkout is far larger than the app checkout. With the prebuilt engine, the connection
test can still validate unauthenticated reachability, but an authenticated proxy can fail or prompt
because the exact-match Keychain hook is absent. `CRA_ARCH=x86_64 scripts/build.sh` is the Intel
compile path, but compiling on Apple Silicon is not evidence that Intel runtime behavior was tested.

## Tests

Automated coverage includes:

- proxy protocol, host, IP, port, bypass and credential validation;
- deterministic Chromium fixed-server preference JSON;
- persisted settings round-trips and rejection of malformed persisted values;
- credential account stability, including usernames containing slashes;
- log summaries that cannot contain credentials;
- emulation validation, command ordering, deterministic JSON and reset commands;
- production-store persistence for three independent profile keys;
- real Keychain save/read/clear/delete cleanup in a throwaway test configuration;
- `Tests/profile_network_integration.py`, which launches the real app against controlled loopback
  fixtures and verifies three simultaneous profiles: direct/Default, an HTTP proxied profile and a
  SOCKS5 proxied profile, with no cross-profile proxy traffic. It also verifies that HTTPS
  destinations choose the correct profile's HTTP CONNECT or SOCKS tunnel;
- the WebRTC `disable_non_proxied_udp` decision for proxied profiles;
- compile-time app verification and the existing CraCore regression suite.

The Chromium proxy-authentication hook requires a full Chromium engine build to execute end to end.
The patch-series mechanism is covered by the patch harness, but applying and compiling this patch
against real Chromium sources requires a Chromium checkout; it cannot be runtime-tested with the
prebuilt engine downloaded for ordinary app builds. The controlled integration fixture covers HTTP
and SOCKS5. A local HTTPS-proxy fixture is intentionally absent because Chromium must validate the
proxy's TLS certificate: using an untrusted fixture certificate would weaken the very validation
this feature must preserve, and installing trust roots is not an acceptable test side effect.
Real HTTPS-proxy and authenticated-proxy validation should be run after `scripts/build-chromium.sh`
produces an engine containing the hook.
