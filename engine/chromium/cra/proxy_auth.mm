// proxy_auth.h says what this is. Chromium has no such per-profile fixed-proxy credential store:
// extension-controlled proxies and system proxies have their own paths, but a profile-scoped
// fixed server otherwise only gets the interactive prompt. Cra keeps passwords in the macOS
// Keychain and supplies them once; if they are wrong, later attempts use Chromium's normal prompt.

#include "cra/proxy_auth.h"

#import <Foundation/Foundation.h>
#import <Security/Security.h>

#include <map>
#include <optional>
#include <string>
#include <utility>

#include "base/functional/bind.h"
#include "base/location.h"
#include "base/memory/weak_ptr.h"
#include "base/no_destructor.h"
#include "base/synchronization/lock.h"
#include "base/strings/string_split.h"
#include "base/strings/sys_string_conversions.h"
#include "base/strings/utf_string_conversions.h"
#include "chrome/browser/profiles/profile.h"
#include "content/public/browser/browser_task_traits.h"
#include "content/public/browser/browser_thread.h"
#include "net/base/auth.h"
#include "url/scheme_host_port.h"

namespace cra {
namespace {

NSString* const kService = @"dk.kildahl.cra.proxy-credentials";

base::Lock& EphemeralLock() {
  static base::NoDestructor<base::Lock> lock;
  return *lock;
}

std::map<std::string, std::string>& EphemeralCredentials() {
  static base::NoDestructor<std::map<std::string, std::string>> credentials;
  return *credentials;
}

class CraProxyLoginDelegate : public content::LoginDelegate {
 public:
  CraProxyLoginDelegate(const net::AuthCredentials& credentials,
                        content::LoginDelegate::LoginAuthRequiredCallback callback)
      : callback_(std::move(callback)) {
    content::GetUIThreadTaskRunner({})->PostTask(
        FROM_HERE,
        base::BindOnce(&CraProxyLoginDelegate::Deliver, weak_factory_.GetWeakPtr(), credentials));
  }
  CraProxyLoginDelegate(const CraProxyLoginDelegate&) = delete;
  CraProxyLoginDelegate& operator=(const CraProxyLoginDelegate&) = delete;

 private:
  void Deliver(const net::AuthCredentials& credentials) {
    if (callback_.is_null()) {
      return;
    }
    std::move(callback_).Run(credentials);
  }

  content::LoginDelegate::LoginAuthRequiredCallback callback_;
  base::WeakPtrFactory<CraProxyLoginDelegate> weak_factory_{this};
};

NSString* ProfileKey(content::BrowserContext* browser_context) {
  Profile* profile = Profile::FromBrowserContext(browser_context);
  if (profile && profile->IsOffTheRecord()) {
    profile = profile->GetOriginalProfile();
  }
  if (!profile) {
    return nil;
  }
  NSString* folder = base::SysUTF8ToNSString(profile->GetPath().BaseName().value());
  if ([folder isEqualToString:@"Default"]) {
    return @"default";
  }
  NSString* prefix = @"Profile ";
  if ([folder hasPrefix:prefix]) {
    return [[folder substringFromIndex:prefix.length] lowercaseString];
  }
  prefix = @".proxy-connection-test-";
  if ([folder hasPrefix:prefix]) {
    return [[folder substringFromIndex:prefix.length] lowercaseString];
  }
  return nil;
}

NSString* EphemeralPassword(NSString* account) {
  base::AutoLock lock(EphemeralLock());
  auto found = EphemeralCredentials().find(base::SysNSStringToUTF8(account));
  if (found == EphemeralCredentials().end()) {
    return nil;
  }
  return base::SysUTF8ToNSString(found->second);
}

NSString* EphemeralAccount(NSString* wanted) {
  base::AutoLock lock(EphemeralLock());
  for (const auto& entry : EphemeralCredentials()) {
    NSString* candidate = base::SysUTF8ToNSString(entry.first);
    if ([candidate hasPrefix:wanted]) {
      return candidate;
    }
  }
  return nil;
}

NSString* Password(NSString* account) {
  NSDictionary* query = @{
    (__bridge id)kSecClass: (__bridge id)kSecClassGenericPassword,
    (__bridge id)kSecAttrService: kService,
    (__bridge id)kSecAttrAccount: account,
    (__bridge id)kSecAttrSynchronizable: (__bridge id)kSecAttrSynchronizableAny,
    (__bridge id)kSecReturnData: @YES,
    (__bridge id)kSecMatchLimit: (__bridge id)kSecMatchLimitOne,
  };
  CFTypeRef result = nullptr;
  if (SecItemCopyMatching((__bridge CFDictionaryRef)query, &result) != errSecSuccess) {
    return nil;
  }
  NSData* data = (__bridge_transfer NSData*)result;
  return [[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding];
}

// Finds the one account for this profile and exact proxy authority. Account names have the form
// <profile>/<scheme>/<host>:<port>/<username>; usernames may themselves contain slashes, so only
// the first three fields are structural. Nothing here is logged: even the account names usernames.
NSString* Account(NSString* profile_key, NSString* scheme, NSString* authority) {
  NSDictionary* query = @{
    (__bridge id)kSecClass: (__bridge id)kSecClassGenericPassword,
    (__bridge id)kSecAttrService: kService,
    (__bridge id)kSecAttrSynchronizable: (__bridge id)kSecAttrSynchronizableAny,
    (__bridge id)kSecMatchLimit: (__bridge id)kSecMatchLimitAll,
    (__bridge id)kSecReturnAttributes: @YES,
  };
  CFTypeRef result = nullptr;
  if (SecItemCopyMatching((__bridge CFDictionaryRef)query, &result) != errSecSuccess) {
    return nil;
  }
  NSArray<NSDictionary*>* items = (__bridge_transfer NSArray<NSDictionary*>*)result;
  NSString* wanted = [NSString stringWithFormat:@"%@/%@/%@/", profile_key, scheme, authority];
  for (NSDictionary* item in items) {
    NSString* account = item[(__bridge id)kSecAttrAccount];
    if ([account hasPrefix:wanted]) {
      return account;
    }
  }
  return nil;
}

}  // namespace

void SetEphemeralProxyCredential(const std::string& account, const std::string& password) {
  if (account.empty() || password.empty()) {
    return;
  }
  base::AutoLock lock(EphemeralLock());
  EphemeralCredentials()[account] = password;
}

void ClearEphemeralProxyCredential(const std::string& account) {
  if (account.empty()) {
    return;
  }
  base::AutoLock lock(EphemeralLock());
  EphemeralCredentials().erase(account);
}

std::unique_ptr<content::LoginDelegate> CreateProxyLoginDelegate(
    const net::AuthChallengeInfo& auth_info,
    content::BrowserContext* browser_context,
    bool first_auth_attempt,
    content::LoginDelegate::LoginAuthRequiredCallback* auth_required_callback) {
  if (!auth_info.is_proxy || !first_auth_attempt || !auth_required_callback ||
      auth_required_callback->is_null()) {
    return nullptr;
  }
  NSString* profile_key = ProfileKey(browser_context);
  if (!profile_key) {
    return nullptr;
  }
  NSString* scheme = base::SysUTF8ToNSString(auth_info.challenger.scheme());
  NSString* host = base::SysUTF8ToNSString(auth_info.challenger.host());
  NSString* authority = [NSString stringWithFormat:@"%@:%u", host, static_cast<unsigned>(auth_info.challenger.port())];
  NSString* wanted = [NSString stringWithFormat:@"%@/%@/%@/", profile_key, scheme, authority];
  // A one-shot connection test's account exists only in memory; it is not in the Keychain scan.
  NSString* account = EphemeralAccount(wanted);
  NSString* password = account ? EphemeralPassword(account) : nil;
  if (!account) {
    account = Account(profile_key, scheme, authority);
    password = account ? Password(account) : nil;
  }
  NSArray<NSString*>* parts = [account componentsSeparatedByString:@"/"];
  if (!password || parts.count < 4) {
    return nullptr;
  }
  NSString* username = [[parts subarrayWithRange:NSMakeRange(3, parts.count - 3)] componentsJoinedByString:@"/"];
  net::AuthCredentials credentials(base::UTF8ToUTF16(base::SysNSStringToUTF8(username)),
                                   base::UTF8ToUTF16(base::SysNSStringToUTF8(password)));
  if (credentials.Empty()) {
    return nullptr;
  }
  return std::make_unique<CraProxyLoginDelegate>(credentials, std::move(*auth_required_callback));
}

}  // namespace cra
