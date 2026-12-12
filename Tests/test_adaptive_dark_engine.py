#!/usr/bin/env python3
"""Tests Cra's engine-level Adaptive Dark Mode policy header (adaptive_dark_policy.h)
and verifies that cra-adaptive-dark-mode.patch and its Chromium hook wiring stay intact
and touch only web preferences (never reading page content)."""
import pathlib
import subprocess
import tempfile
import unittest

ROOT = pathlib.Path(__file__).resolve().parents[1]
POLICY_HEADER = ROOT / "engine/chromium/cra/adaptive_dark_policy.h"
PATCH = ROOT / "engine/chromium/patches/cra-adaptive-dark-mode.patch"
SERIES = ROOT / "engine/chromium/patches/series"
HOOKS = ROOT / "engine/chromium/hooks/cra_engine_hooks.h"
BRIDGE = ROOT / "engine/chromium/cra/bridge.mm"
CEF_HEADER = ROOT / "Sources/CraCEF/include/CraCEF.h"
CEF_BRIDGE = ROOT / "Sources/CraCEF/CraCEF.mm"

CPP_HARNESS = r'''
#include <cassert>
#include <iostream>
#include <string>
#include "adaptive_dark_policy.h"

using namespace cra::adaptive_dark;

int main() {
  // Scheme coverage.
  assert(CoversScheme("http"));
  assert(CoversScheme("https"));
  assert(CoversScheme("file"));
  assert(!CoversScheme("chrome"));
  assert(!CoversScheme("chrome-extension"));
  assert(!CoversScheme("cra"));
  assert(!CoversScheme("about"));

  // Host validation and caps.
  assert(IsValidHost("example.com"));
  assert(IsValidHost("[::1]"));
  assert(!IsValidHost(""));
  assert(!IsValidHost("bad host"));
  assert(!IsValidHost("bad/host"));
  assert(!IsValidHost(std::string(kMaxHostBytes + 1, 'a')));
  assert(IsValidHost(std::string(kMaxHostBytes, 'a')));

  // Default policy: never adapts.
  Policy p;
  assert(!Adapts(p, "https", "example.com"));

  // Dark + everywhere: adapts http/https/file, not internal schemes.
  p.dark = true;
  p.everywhere = true;
  assert(Adapts(p, "https", "example.com"));
  assert(Adapts(p, "http", "example.com"));
  assert(Adapts(p, "file", ""));
  assert(!Adapts(p, "chrome", "settings"));
  assert(!Adapts(p, "chrome-extension", "abcdef"));

  // Light mode disables everything regardless of everywhere or per-site true.
  p.sites["forced.example"] = true;
  p.dark = false;
  assert(!Adapts(p, "https", "example.com"));
  assert(!Adapts(p, "https", "forced.example"));

  // Exact site overrides beat everywhere both ways.
  p.dark = true;
  p.everywhere = true;
  p.sites["light.example"] = false;
  assert(!Adapts(p, "https", "light.example"));
  assert(Adapts(p, "https", "other.example"));

  p.everywhere = false;
  assert(Adapts(p, "https", "forced.example"));
  assert(!Adapts(p, "https", "other.example"));

  // Subdomain light hosts match domain and subdomains, not lookalikes.
  p.everywhere = true;
  p.light_subdomain_hosts.push_back("news.example");
  assert(!Adapts(p, "https", "news.example"));
  assert(!Adapts(p, "https", "sub.news.example"));
  assert(Adapts(p, "https", "notnews.example"));
  // Exact override beats subdomain light host.
  p.sites["sub.news.example"] = true;
  assert(Adapts(p, "https", "sub.news.example"));

  // Site cap enforcement.
  Policy full;
  for (size_t i = 0; i < kMaxSites; ++i) {
    std::string h = "s" + std::to_string(i) + ".example";
    assert(TakesSite(full, h));
    full.sites.emplace(h, true);
  }
  assert(!TakesSite(full, "overflow.example"));

  std::cout << "adaptive_dark_policy ok\n";
  return 0;
}
'''


class AdaptiveDarkEngineTests(unittest.TestCase):
    def test_cpp_policy_scenarios(self):
        with tempfile.TemporaryDirectory() as tmp:
            src = pathlib.Path(tmp) / "test.cc"
            bin_path = pathlib.Path(tmp) / "test"
            src.write_text(CPP_HARNESS)
            subprocess.run(
                [
                    "clang++",
                    "-std=c++20",
                    "-Wall",
                    "-Wextra",
                    "-Werror",
                    "-I",
                    str(POLICY_HEADER.parent),
                    str(src),
                    "-o",
                    str(bin_path),
                ],
                check=True,
            )
            out = subprocess.run([str(bin_path)], check=True, capture_output=True, text=True)
            self.assertIn("adaptive_dark_policy ok", out.stdout)

    def test_patch_and_hook_wiring(self):
        series_lines = [l.strip() for l in SERIES.read_text().splitlines() if l.strip() and not l.startswith("#")]
        self.assertIn("cra-adaptive-dark-mode.patch", series_lines)

        patch_text = PATCH.read_text()
        self.assertIn("chrome/browser/chrome_content_browser_client.cc", patch_text)
        self.assertIn("cra::g_adaptive_dark_web_content", patch_text)
        self.assertIn("PreferredColorScheme::kDark", patch_text)
        self.assertIn("web_prefs->force_dark_mode_enabled", patch_text)
        self.assertIn("prefs_changed |= web_prefs->force_dark_mode_enabled != adaptive_dark", patch_text)
        # Fingerprint-safety: patch only touches web preferences, never injects scripts or reads DOM.
        self.assertNotIn("ExecuteJavaScript", patch_text)
        self.assertNotIn("adoptedStyleSheets", patch_text)

        self.assertIn("g_adaptive_dark_web_content", HOOKS.read_text())
        self.assertIn("setAdaptiveDarkMode:", BRIDGE.read_text())
        self.assertIn("g_adaptive_dark_web_content = &AdaptsWebContents;", BRIDGE.read_text())
        self.assertIn("setAdaptiveDarkMode:", CEF_HEADER.read_text())



    # promise: #1529
    def test_cef_keeps_the_profile_pref(self):
        """CEF has no engine hook: it must not answer to setAdaptiveDarkMode:, or DarkWebsitesSetting takes the engine
        path there (responds(to:)) and an empty stub leaves Dark websites doing nothing on CEF builds."""
        self.assertNotIn("+ (void)setAdaptiveDarkMode:", CEF_BRIDGE.read_text())

if __name__ == "__main__":
    unittest.main()
