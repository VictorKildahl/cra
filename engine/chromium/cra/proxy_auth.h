// Cra's per-profile HTTP and HTTPS proxy credentials. chrome_content_browser_client.cc asks this
// before its normal login prompt; returning nullptr leaves Chromium's prompt and password-manager flow unchanged.
#ifndef CRA_PROXY_AUTH_H_
#define CRA_PROXY_AUTH_H_

#include <memory>
#include <string>

#include "content/public/browser/login_delegate.h"

namespace content {
class BrowserContext;
}

namespace net {
class AuthChallengeInfo;
}

namespace cra {

// Holds one password in memory for an exact proxy credential account (<profile>/<scheme>/
// <host>:<port>/<username>), for a one-shot connection test whose credentials have not been
// saved. Nothing is written to disk; clearing is explicit, and process exit clears the rest.
void SetEphemeralProxyCredential(const std::string& account, const std::string& password);
void ClearEphemeralProxyCredential(const std::string& account);

std::unique_ptr<content::LoginDelegate> CreateProxyLoginDelegate(
    const net::AuthChallengeInfo& auth_info,
    content::BrowserContext* browser_context,
    bool first_auth_attempt,
    content::LoginDelegate::LoginAuthRequiredCallback& auth_required_callback);

}  // namespace cra

#endif  // CRA_PROXY_AUTH_H_
