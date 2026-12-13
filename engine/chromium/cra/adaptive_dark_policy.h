// Pure policy for Cra's engine-level Adaptive Dark Mode (Safari 27.3 design):
// decides per (scheme, host) whether Blink's paint-time DarkModeFilter should
// darken a WebContents. Mirrors CraCore's AdaptiveDarkPolicy so Swift and C++
// agree on every URL.
#ifndef ENGINE_CHROMIUM_CRA_ADAPTIVE_DARK_POLICY_H_
#define ENGINE_CHROMIUM_CRA_ADAPTIVE_DARK_POLICY_H_

#include <cstddef>
#include <functional>
#include <map>
#include <string>
#include <string_view>
#include <vector>

namespace cra::adaptive_dark {

inline constexpr size_t kMaxSites = 4096;
inline constexpr size_t kMaxHostBytes = 253;

struct Policy {
  bool dark = false;
  bool everywhere = false;
  std::map<std::string, bool, std::less<>> sites;
  // Lowercase hosts whose subdomains (and the host itself) are kept light
  // (Cra's `lightWebsites` entries with includesSubdomains = true).
  std::vector<std::string> light_subdomain_hosts;
};

inline bool CoversScheme(std::string_view scheme) {
  return scheme == "http" || scheme == "https" || scheme == "file";
}

inline bool IsValidHost(std::string_view host) {
  if (host.empty() || host.size() > kMaxHostBytes) {
    return false;
  }
  for (unsigned char c : host) {
    if (c <= 0x20 || c == 0x7F || c == '/' || c == '?' || c == '#' ||
        c == '@' || c == '\\') {
      return false;
    }
  }
  return true;
}

inline bool TakesSite(const Policy& policy, std::string_view host) {
  return IsValidHost(host) && policy.sites.size() < kMaxSites;
}

inline bool TakesLightSubdomainHost(const Policy& policy,
                                    std::string_view host) {
  return IsValidHost(host) && policy.light_subdomain_hosts.size() < kMaxSites;
}

inline bool MatchesSubdomain(std::string_view host, std::string_view domain) {
  if (host == domain) {
    return true;
  }
  if (host.size() <= domain.size() + 1) {
    return false;
  }
  return host[host.size() - domain.size() - 1] == '.' &&
         host.substr(host.size() - domain.size()) == domain;
}

inline bool Adapts(const Policy& policy,
                   std::string_view scheme,
                   std::string_view host) {
  if (!policy.dark || !CoversScheme(scheme)) {
    return false;
  }
  if (!host.empty()) {
    const auto site = policy.sites.find(host);
    if (site != policy.sites.end()) {
      return site->second;
    }
    for (const std::string& domain : policy.light_subdomain_hosts) {
      if (MatchesSubdomain(host, domain)) {
        return false;
      }
    }
  }
  return policy.everywhere;
}

}  // namespace cra::adaptive_dark

#endif  // ENGINE_CHROMIUM_CRA_ADAPTIVE_DARK_POLICY_H_
