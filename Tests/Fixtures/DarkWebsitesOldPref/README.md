What Cra 0.1.70 (engine -28) left in the Default profile with Settings ▸ Pages ▸ Dark websites on: Chromium's per-profile
`webkit.webprefs.force_dark_mode_enabled` saved as true. From engine -30 Cra decides per page (#1529) and no longer
writes that pref, so a copy that never turns the engine's plan on must still clear it
(`Tests/Scenarios/dark-websites-off-after-update.scenario`).
