// A page's own DevTools protocol session: what -[CraBrowser sendDevToolsMethod:params:completion:] uses. Cra's
// own methods (Cra.*) are answered here, in the browser process, without the page.
#ifndef CRA_PAGE_PROTOCOL_H_
#define CRA_PAGE_PROTOCOL_H_

#import <Foundation/Foundation.h>

#include <string>

#include "base/files/file_path.h"
#include "base/functional/callback.h"
#include "base/memory/raw_ptr.h"
#include "base/memory/scoped_refptr.h"
#include "base/memory/weak_ptr.h"
#include "base/values.h"
#include "content/public/browser/devtools_agent_host_client.h"

namespace content {
class DevToolsAgentHost;
class WebContents;
}  // namespace content

class Profile;

namespace cra {

// Installs a Chrome Web Store item in `profile` as the store's "Add to Chrome" does, as Cra.installFromWebStore
// does for a page's profile (GitHub #203): `manifest` is the copy the person has, whose permissions the store's may
// not exceed. `done` gets an empty error once it is installed, or was already.
void InstallFromWebStore(Profile* profile,
                         const std::string& id,
                         const base::DictValue& manifest,
                         base::OnceCallback<void(std::string error)> done);

// Installs the signed package `file` in `profile`, for an extension the Web Store doesn't have (uBlock Origin's own
// releases, #2521), without a prompt: the person has it in another profile. Chrome checks the package's signature, that
// it is `id`'s, and that it asks for no more than `manifest`, the copy they have. Chrome updates it from its own update
// address, as after Install from .crx File. `done` as above.
void InstallPackage(Profile* profile,
                    const base::FilePath& file,
                    const std::string& id,
                    const base::DictValue& manifest,
                    base::OnceCallback<void(std::string error)> done);

// Result JSON (the reply's "result" object) or error JSON (its "error" object), on the main queue.
using ProtocolReply = void (^)(NSString* result, NSString* error);
// An event: its method and its params JSON.
using ProtocolEvent = void (^)(NSString* method, NSString* params);
// Whether a caller is currently observing protocol events on this page.
using WantsProtocolEvents = bool (^)();

// The page's media session changed: its state as CraEngine.h's CraMediaSessionState (0 inactive, 1 active,
// 2 ducking, 3 suspended) and whether Chrome's global media controls offer it (MediaSessionImpl::IsControllable).
using MediaSessionChanged = void (^)(NSInteger state, bool controllable);
// The page's call changed (#1054): its microphone or camera state (navigator.mediaSession.setMicrophoneActive and
// setCameraActive), or the call actions its handlers take (togglemicrophone, togglecamera, hangup). Cra.mediaSession
// says what they are now.
using MediaSessionCallChanged = void (^)();

// Starts following the page's media session (the actions its handlers take and its call, for Cra.mediaSession, and
// its state, for `changed`). Once per page, as it is made.
void WatchMediaSession(content::WebContents* contents, MediaSessionChanged changed, MediaSessionCallChanged call);

// Where the page's media is now and how long it is, in seconds (its media session's position, Chrome's media
// controls' scrubber). False when the session has no position.
bool MediaPositionNow(content::WebContents* contents, double* position, double* duration);

// Puts a saved back and forward list (Cra.getHistory's "history", base64) into a page that hasn't navigated yet
// and loads entry `index`, as Cra.restoreHistory does. The number of entries, or 0 with `error` set.
int RestorePageHistory(content::WebContents* contents, const std::string& history, int index, std::string* error);

// Scenarios: the page's DevTools host loses the page as Chrome does when it shows a prerendered page in the tab, and a
// client new to that host (as Cra's pipe attaches to a page) enables the Page domain there; `done` gets its answer
// (crash-page-enable-no-host).
void DisconnectPageHost(content::WebContents* contents, void (^done)(NSString* answer));

class PageSession : public content::DevToolsAgentHostClient {
 public:
  PageSession(content::WebContents* contents, ProtocolEvent events, WantsProtocolEvents wants_events);
  PageSession(const PageSession&) = delete;
  PageSession& operator=(const PageSession&) = delete;
  ~PageSession() override;

  void Send(const std::string& method, const std::string& params_json, ProtocolReply reply);
  bool IsAttached() const { return host_ != nullptr; }

  // True when the page's DevTools host is no longer the one this session is on. A prerendered page shown in the tab
  // brings its own host along, and Chrome disconnects the tab's old one from the page while its sessions stay
  // attached: what they send reaches no page, and Page.enable read the missing one (crash-page-enable-no-host).
  bool LostItsPage() const;

  // content::DevToolsAgentHostClient:
  void DispatchProtocolMessage(content::DevToolsAgentHost* host, base::span<const uint8_t> message) override;
  void AgentHostClosed(content::DevToolsAgentHost* host) override;
  bool IsTrusted() override;
  bool MayReadLocalFiles() override;
  bool AllowUnsafeOperations() override;
  // Cra's page scripts never pause the page: a page that stops answering still gets Chrome's "Page Unresponsive"
  // (patches/cra-page-hang.patch).
  bool MayPauseRenderer() override;

 private:
  void Answer(int id, NSString* result, NSString* error);

  raw_ptr<content::WebContents> contents_;
  scoped_refptr<content::DevToolsAgentHost> host_;
  ProtocolEvent events_;
  WantsProtocolEvents wants_events_;
  NSMutableDictionary<NSNumber*, ProtocolReply>* pending_;
  int next_id_ = 100000;  // clear of ids Chromium's own clients use
  base::WeakPtrFactory<PageSession> weak_factory_{this};
};

}  // namespace cra

#endif  // CRA_PAGE_PROTOCOL_H_
