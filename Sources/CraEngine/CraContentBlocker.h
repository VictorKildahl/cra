// Third-party ad and tracker blocking: the domain matching behind
// +[CraEngineRuntime setContentBlockingEnabled:]. Plain C++ with no Chromium or Cocoa
// dependency so it can be tested on its own.
//
// A request is blocked when its host, or any parent domain of it, is on the
// list and the request is third-party to the top-level page. Lookups run on
// the hot network path (bridge.mm's BlockRequest), so reads use a lock-free
// immutable snapshot and zero-allocation string_view probing.
#pragma once

#include <atomic>
#include <cstddef>
#include <cstdint>
#include <memory>
#include <mutex>
#include <string>
#include <string_view>
#include <unordered_set>
#include <vector>

namespace cra_blocker {

using DomainSet = std::unordered_set<std::string>;

inline std::atomic<bool>& Enabled() { static std::atomic<bool> v{false}; return v; }

inline char Lower(char c) { return (c >= 'A' && c <= 'Z') ? char(c - 'A' + 'a') : c; }

inline bool IsHostChar(char c) {
    return (c >= 'a' && c <= 'z') || (c >= '0' && c <= '9') || c == '-' || c == '.' || c == '_';
}

inline uint64_t HashDomain(std::string_view s) {
    uint64_t h = 0xcbf29ce484222325ull;
    for (unsigned char c : s) {
        h ^= c;
        h *= 0x00000100000001b3ull;
    }
    return h ? h : 1;  // 0 marks an empty slot.
}

// Flat open-addressed hash table over a single contiguous string pool.
// Lookups take std::string_view with zero heap allocations in C++17 and C++20.
class FlatDomainSet {
 public:
    static std::shared_ptr<const FlatDomainSet> Build(const DomainSet& source) {
        auto table = std::make_shared<FlatDomainSet>();
        if (source.empty()) return table;
        size_t bytes = 0;
        for (const std::string& s : source) bytes += s.size();
        table->pool_.reserve(bytes);
        size_t cap = 16;
        while (cap < source.size() * 2) cap <<= 1;
        table->slots_.resize(cap);
        table->mask_ = cap - 1;
        for (const std::string& s : source) {
            uint64_t h = HashDomain(s);
            size_t idx = static_cast<size_t>(h) & table->mask_;
            while (table->slots_[idx].hash != 0) idx = (idx + 1) & table->mask_;
            uint32_t off = static_cast<uint32_t>(table->pool_.size());
            table->pool_.append(s);
            table->slots_[idx] = {off, static_cast<uint32_t>(s.size()), h};
            ++table->size_;
        }
        return table;
    }

    bool Empty() const { return size_ == 0; }
    size_t Size() const { return size_; }

    bool Contains(std::string_view key) const {
        if (size_ == 0 || key.empty()) return false;
        const uint64_t h = HashDomain(key);
        size_t idx = static_cast<size_t>(h) & mask_;
        while (true) {
            const Slot& slot = slots_[idx];
            if (slot.hash == 0) return false;
            if (slot.hash == h && slot.length == key.size() &&
                std::string_view(pool_.data() + slot.offset, slot.length) == key) {
                return true;
            }
            idx = (idx + 1) & mask_;
        }
    }

 private:
    struct Slot {
        uint32_t offset = 0;
        uint32_t length = 0;
        uint64_t hash = 0;
    };

    std::string pool_;
    std::vector<Slot> slots_;
    size_t mask_ = 0;
    size_t size_ = 0;
};

struct BlockerTable {
    std::shared_ptr<const FlatDomainSet> domains;
    std::shared_ptr<const FlatDomainSet> pausedHosts;
};

struct BlockerState {
    std::atomic<const BlockerTable*> current{nullptr};
    std::atomic<size_t> domainCount{0};
    std::atomic<uint32_t> activeReaders{0};
    std::mutex writeMutex;
    std::shared_ptr<const FlatDomainSet> domains;
    std::shared_ptr<const FlatDomainSet> pausedHosts;
    std::vector<std::unique_ptr<const BlockerTable>> retired;
};

inline BlockerState& State() { static auto* const state = new BlockerState; return *state; }

struct ReaderPin {
    BlockerState& state;
    const BlockerTable* table;
    explicit ReaderPin(BlockerState& s) : state(s) {
        state.activeReaders.fetch_add(1, std::memory_order_seq_cst);
        table = state.current.load(std::memory_order_seq_cst);
    }
    ~ReaderPin() { state.activeReaders.fetch_sub(1, std::memory_order_release); }
    ReaderPin(const ReaderPin&) = delete;
    ReaderPin& operator=(const ReaderPin&) = delete;
};

inline void SwapSnapshotLocked(BlockerState& state) {
    auto* next = new BlockerTable{state.domains, state.pausedHosts};
    const BlockerTable* old = state.current.exchange(next, std::memory_order_seq_cst);
    state.domainCount.store(state.domains ? state.domains->Size() : 0, std::memory_order_relaxed);
    if (old) state.retired.emplace_back(old);
    if (state.activeReaders.load(std::memory_order_seq_cst) == 0) {
        state.retired.clear();
    }
}

inline void Publish(const DomainSet* set) {
    std::unique_ptr<const DomainSet> owned(set);
    std::shared_ptr<const FlatDomainSet> flat =
        owned && !owned->empty() ? FlatDomainSet::Build(*owned) : nullptr;
    auto& state = State();
    std::lock_guard lock(state.writeMutex);
    state.domains = std::move(flat);
    SwapSnapshotLocked(state);
}

inline void SetPausedHosts(DomainSet hosts) {
    std::shared_ptr<const FlatDomainSet> flat =
        !hosts.empty() ? FlatDomainSet::Build(hosts) : nullptr;
    auto& state = State();
    std::lock_guard lock(state.writeMutex);
    state.pausedHosts = std::move(flat);
    SwapSnapshotLocked(state);
}

inline size_t Count() {
    return State().domainCount.load(std::memory_order_relaxed);
}

inline bool IsActive() {
    return Enabled().load(std::memory_order_relaxed) &&
           State().domainCount.load(std::memory_order_relaxed) > 0;
}

// Lowercased, without a trailing dot. Empty for anything that isn't a domain name.
inline std::string NormalizeHost(std::string_view h) {
    while (!h.empty() && h.back() == '.') h.remove_suffix(1);
    std::string r;
    r.reserve(h.size());
    for (char c : h) {
        char l = Lower(c);
        if (!IsHostChar(l)) return {};
        r.push_back(l);
    }
    return r;
}

// Zero-allocation normalization into a caller-provided stack buffer when lowercase
// folding is needed; borrows `h` directly when it is already normalized.
inline bool NormalizeHostInto(std::string_view h, char* buf, size_t cap, std::string_view& out) {
    while (!h.empty() && h.back() == '.') h.remove_suffix(1);
    if (h.empty()) {
        out = {};
        return false;
    }
    bool needsFold = false;
    for (char c : h) {
        if (c >= 'A' && c <= 'Z') {
            needsFold = true;
        } else if (!IsHostChar(c)) {
            out = {};
            return false;
        }
    }
    if (!needsFold) {
        out = h;
        return true;
    }
    if (h.size() > cap) {
        out = {};
        return false;
    }
    for (size_t i = 0; i < h.size(); ++i) buf[i] = Lower(h[i]);
    out = std::string_view(buf, h.size());
    return true;
}

// Adds one line of a list file: a bare domain, or a hosts-file line
// ("0.0.0.0 example.com"). Comments and blank lines are skipped.
inline void AddListLine(DomainSet& set, std::string_view line) {
    if (size_t hash = line.find('#'); hash != std::string_view::npos) line = line.substr(0, hash);
    auto isSpace = [](char c) { return c == ' ' || c == '\t' || c == '\r'; };
    while (!line.empty() && isSpace(line.front())) line.remove_prefix(1);
    while (!line.empty() && isSpace(line.back())) line.remove_suffix(1);
    if (line.empty()) return;
    size_t sp = line.find_first_of(" \t");
    if (sp != std::string_view::npos) {  // hosts syntax: take the name after the address
        line = line.substr(sp);
        while (!line.empty() && isSpace(line.front())) line.remove_prefix(1);
        line = line.substr(0, line.find_first_of(" \t"));
    }
    std::string d = NormalizeHost(line);
    if (d.empty() || d.find('.') == std::string::npos || d == "localhost") return;
    set.insert(std::move(d));
}

inline DomainSet* ParseList(std::string_view text) {
    auto* set = new DomainSet();
    set->reserve(32768);
    while (!text.empty()) {
        size_t nl = text.find('\n');
        AddListLine(*set, text.substr(0, nl));
        if (nl == std::string_view::npos) break;
        text.remove_prefix(nl + 1);
    }
    return set;
}

// The listed domain covering `host` (host itself or a parent), or empty. A bare
// top-level label is never matched.
inline std::string_view MatchedEntry(const FlatDomainSet& set, std::string_view host) {
    size_t pos = 0;
    while (true) {
        size_t dot = host.find('.', pos);
        if (dot == std::string_view::npos) return {};  // only the TLD is left
        std::string_view suffix = host.substr(pos);
        if (set.Contains(suffix)) return suffix;
        pos = dot + 1;
    }
}

inline bool IsSubdomainOrSame(std::string_view host, std::string_view domain) {
    if (host.size() == domain.size()) return host == domain;
    return host.size() > domain.size() && host.substr(host.size() - domain.size()) == domain &&
           host[host.size() - domain.size() - 1] == '.';
}

// Approximate registrable domain (eTLD+1) without the Public Suffix List: the
// last two labels, or three under the common "co.uk"-style second levels. A
// miss only ever makes two hosts look like one site, which fails open.
inline std::string_view Site(std::string_view host) {
    size_t last = host.rfind('.');
    if (last == std::string_view::npos || last == 0) return host;
    size_t second = host.rfind('.', last - 1);
    if (second == std::string_view::npos) return host;
    std::string_view tld = host.substr(last + 1);
    std::string_view sld = host.substr(second + 1, last - second - 1);
    static const std::string_view kSecondLevels[] = {"co", "com", "net", "org", "gov", "edu", "ac",
                                                     "ne", "or", "go", "gob", "mil", "nic", "ltd", "plc"};
    bool cc = tld.size() == 2;
    bool sl = false;
    for (auto s : kSecondLevels) sl = sl || s == sld;
    if (cc && sl && second > 0) {
        size_t third = host.rfind('.', second - 1);
        return third == std::string_view::npos ? host : host.substr(third + 1);
    }
    return host.substr(second + 1);
}

inline bool IsIPLiteral(std::string_view host) {
    if (host.find(':') != std::string_view::npos) return true;  // IPv6
    for (char c : host) if (!((c >= '0' && c <= '9') || c == '.')) return false;
    return !host.empty();
}

// The decision for one subresource request. Hosts must be normalized; an empty
// page host (non-web top-level page) never blocks.
inline bool ShouldBlock(std::string_view requestHost, std::string_view pageHost) {
    if (!IsActive() || requestHost.empty() || pageHost.empty() || IsIPLiteral(requestHost)) return false;
    ReaderPin pin(State());
    if (!pin.table || !pin.table->domains || pin.table->domains->Empty()) return false;
    if (pin.table->pausedHosts && pin.table->pausedHosts->Contains(pageHost)) return false;
    std::string_view entry = MatchedEntry(*pin.table->domains, requestHost);
    if (entry.empty()) return false;
    // First-party: the page is on the listed domain itself, or on the same site.
    if (IsSubdomainOrSame(pageHost, entry)) return false;
    if (!IsIPLiteral(pageHost) && Site(requestHost) == Site(pageHost)) return false;
    return true;
}

// Zero-allocation fast path for raw hostnames (e.g. from GURL::host()).
inline bool ShouldBlockHosts(std::string_view rawRequestHost, std::string_view rawPageHost) {
    if (!IsActive() || rawRequestHost.empty() || rawPageHost.empty()) return false;
    char reqBuf[256];
    char pageBuf[256];
    std::string_view reqHost;
    std::string_view pageHost;
    if (!NormalizeHostInto(rawRequestHost, reqBuf, sizeof(reqBuf), reqHost)) return false;
    // IPv6 literals on the page host are valid non-empty hosts (never paused/first-party with a domain).
    if (rawPageHost.front() == '[') {
        pageHost = rawPageHost;
    } else if (!NormalizeHostInto(rawPageHost, pageBuf, sizeof(pageBuf), pageHost)) {
        return false;
    }
    return ShouldBlock(reqHost, pageHost);
}

inline bool IsWebScheme(std::string_view scheme) {
    if (scheme.size() == 2) return Lower(scheme[0]) == 'w' && Lower(scheme[1]) == 's';
    if (scheme.size() == 3) return Lower(scheme[0]) == 'w' && Lower(scheme[1]) == 's' && Lower(scheme[2]) == 's';
    if (scheme.size() == 4) {
        return Lower(scheme[0]) == 'h' && Lower(scheme[1]) == 't' && Lower(scheme[2]) == 't' && Lower(scheme[3]) == 'p';
    }
    if (scheme.size() == 5) {
        return Lower(scheme[0]) == 'h' && Lower(scheme[1]) == 't' && Lower(scheme[2]) == 't' &&
               Lower(scheme[3]) == 'p' && Lower(scheme[4]) == 's';
    }
    return false;
}

// Host of an http(s)/ws(s) URL, normalized; empty for other schemes. Parses just
// enough of the URL for this purpose (scheme, optional userinfo, port, IPv6).
inline std::string WebHost(std::string_view url) {
    size_t colon = url.find("://");
    if (colon == std::string_view::npos || !IsWebScheme(url.substr(0, colon))) return {};
    std::string_view rest = url.substr(colon + 3);
    rest = rest.substr(0, rest.find_first_of("/?#"));
    if (size_t at = rest.rfind('@'); at != std::string_view::npos) rest = rest.substr(at + 1);
    if (!rest.empty() && rest.front() == '[') {
        size_t close = rest.find(']');
        return close == std::string_view::npos ? std::string() : std::string(rest.substr(0, close + 1));
    }
    return NormalizeHost(rest.substr(0, rest.find(':')));
}

}  // namespace cra_blocker
