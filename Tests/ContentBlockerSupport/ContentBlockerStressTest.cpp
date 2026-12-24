// Edge-case equivalence and multi-threaded sanitizer stress tests for Sources/CraEngine/CraContentBlocker.h.
#include <atomic>
#include <cassert>
#include <cstdio>
#include <cstdlib>
#include <string>
#include <string_view>
#include <thread>
#include <vector>

#include "CraContentBlocker.h"

namespace {

void Expect(bool cond, const char* msg) {
    if (!cond) {
        std::fprintf(stderr, "FAIL: %s\n", msg);
        std::exit(1);
    }
}

void TestEdgeCases() {
    cra_blocker::Enabled().store(false);
    cra_blocker::Publish(new cra_blocker::DomainSet());
    cra_blocker::SetPausedHosts({});
    Expect(!cra_blocker::IsActive(), "disabled and empty is inactive");
    Expect(cra_blocker::Count() == 0, "empty list has count 0");
    Expect(!cra_blocker::ShouldBlockHosts("ads.doubleclick.net", "news.example.com"),
           "disabled blocker never blocks");

    cra_blocker::Enabled().store(true);
    Expect(!cra_blocker::IsActive(), "enabled with 0 domains stays inactive");

    const char* list =
        "# comment line\n"
        "   \n"
        "0.0.0.0 doubleclick.net\n"
        "127.0.0.1 TRACKER.EXAMPLE.ORG. # inline comment\n"
        "events.reddit.com\n"
        "metrics.bbc.co.uk\n"
        "localhost\n"
        "com\n";
    cra_blocker::Publish(cra_blocker::ParseList(list));
    Expect(cra_blocker::IsActive(), "enabled with domains is active");
    Expect(cra_blocker::Count() == 4, "localhost and bare TLD are ignored");

    // Exact host, subdomains, unrelated suffix, bare TLD, trailing dot, uppercase.
    Expect(cra_blocker::ShouldBlockHosts("doubleclick.net", "news.example.com"), "exact host blocks");
    Expect(cra_blocker::ShouldBlockHosts("a.b.doubleclick.net", "news.example.com"), "deep subdomain blocks");
    Expect(!cra_blocker::ShouldBlockHosts("notdoubleclick.net", "news.example.com"), "partial suffix does not block");
    Expect(!cra_blocker::ShouldBlockHosts("com", "news.example.com"), "bare TLD never blocks");
    Expect(cra_blocker::ShouldBlockHosts("SUB.TRACKER.EXAMPLE.ORG.", "NEWS.SITE.COM."),
           "uppercase and trailing dots normalize");

    // First-party matching including co.uk second-level domains.
    Expect(!cra_blocker::ShouldBlockHosts("events.reddit.com", "www.reddit.com"), "same site is first-party");
    Expect(cra_blocker::ShouldBlockHosts("events.reddit.com", "news.example.com"), "cross site blocks");
    Expect(!cra_blocker::ShouldBlockHosts("metrics.bbc.co.uk", "www.bbc.co.uk"), "co.uk same site is first-party");
    Expect(cra_blocker::ShouldBlockHosts("metrics.bbc.co.uk", "www.other.co.uk"), "co.uk other site blocks");

    // Empty hosts, IP literals, IPv6 page host.
    Expect(!cra_blocker::ShouldBlockHosts("", "news.example.com"), "empty request never blocks");
    Expect(!cra_blocker::ShouldBlockHosts("doubleclick.net", ""), "empty page never blocks");
    Expect(!cra_blocker::ShouldBlockHosts("1.2.3.4", "news.example.com"), "IPv4 request never blocks");
    Expect(!cra_blocker::ShouldBlockHosts("[::1]", "news.example.com"), "IPv6 request never blocks");
    Expect(cra_blocker::ShouldBlockHosts("doubleclick.net", "[::1]"), "IPv6 page still blocks listed host");

    // WebHost parsing: scheme, port, userinfo, IPv6, non-web schemes.
    Expect(cra_blocker::WebHost("HTTPS://User:Pass@Ads.DoubleClick.Net:443/p?q=1#f") == "ads.doubleclick.net",
           "WebHost strips userinfo, port, path and lowercases");
    Expect(cra_blocker::WebHost("WSS://Tracker.Example.Org:8443/ws") == "tracker.example.org",
           "WebHost accepts wss");
    Expect(cra_blocker::WebHost("http://[::1]:8080/test") == "[::1]", "WebHost preserves IPv6 literal");
    Expect(cra_blocker::WebHost("chrome-extension://abcdef/page.html").empty(), "WebHost rejects extension scheme");
    Expect(cra_blocker::WebHost("file:///tmp/index.html").empty(), "WebHost rejects file scheme");
    Expect(cra_blocker::WebHost("data:text/html,hi").empty(), "WebHost rejects data scheme");

    // Paused hosts preserve domains and allow paused page only.
    cra_blocker::SetPausedHosts({"news.example.com"});
    Expect(cra_blocker::Count() == 4, "SetPausedHosts keeps domain count");
    Expect(!cra_blocker::ShouldBlockHosts("ads.doubleclick.net", "news.example.com"), "paused page is not blocked");
    Expect(cra_blocker::ShouldBlockHosts("ads.doubleclick.net", "other.example.com"), "unpaused page still blocks");

    // Live swap to empty and back to populated.
    cra_blocker::Publish(new cra_blocker::DomainSet());
    Expect(!cra_blocker::IsActive() && cra_blocker::Count() == 0, "empty swap deactivates blocker");
    Expect(!cra_blocker::ShouldBlockHosts("ads.doubleclick.net", "other.example.com"), "empty swap stops blocking");
    cra_blocker::Publish(cra_blocker::ParseList("doubleclick.net\n"));
    Expect(cra_blocker::IsActive() && cra_blocker::Count() == 1, "re-publish reactivates blocker");
    Expect(cra_blocker::ShouldBlockHosts("ads.doubleclick.net", "other.example.com"), "re-publish blocks again");
}

void TestConcurrentSwapAndReads() {
    cra_blocker::Enabled().store(true);
    cra_blocker::SetPausedHosts({});
    cra_blocker::Publish(cra_blocker::ParseList("doubleclick.net\ntracker.example.org\n"));

    std::atomic<bool> stop{false};
    std::vector<std::thread> readers;
    readers.reserve(4);
    for (int t = 0; t < 4; ++t) {
        readers.emplace_back([&, t] {
            while (!stop.load(std::memory_order_relaxed)) {
                bool a = cra_blocker::ShouldBlockHosts("sub.doubleclick.net", "news.example.com");
                bool b = cra_blocker::ShouldBlockHosts("SAFE.EXAMPLE.COM.", "news.example.com");
                bool c = cra_blocker::ShouldBlock("tracker.example.org", "other.site.com");
                Expect(!b, "unlisted host must never block during concurrent swap");
                (void)a;
                (void)c;
                if ((t & 1) == 0) {
                    (void)cra_blocker::Count();
                    (void)cra_blocker::IsActive();
                }
            }
        });
    }

    for (int i = 0; i < 200; ++i) {
        if (i % 5 == 0) {
            cra_blocker::Publish(new cra_blocker::DomainSet());
        } else {
            cra_blocker::Publish(cra_blocker::ParseList(
                "doubleclick.net\ntracker.example.org\nads.partner.net\n"));
        }
        if (i % 7 == 0) {
            cra_blocker::SetPausedHosts({"news.example.com"});
        } else if (i % 7 == 3) {
            cra_blocker::SetPausedHosts({});
        }
    }

    stop.store(true, std::memory_order_relaxed);
    for (auto& r : readers) r.join();
}

}  // namespace

int main() {
    TestEdgeCases();
    TestConcurrentSwapAndReads();
    std::printf("Content blocker stress and edge-case tests passed\n");
    return 0;
}
