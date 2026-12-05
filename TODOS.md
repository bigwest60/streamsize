# TODOS

Deferred work items captured during engineering review sessions.

---

## ~~Scan results persistence across restarts~~ ✅ Done

Implemented in `lib/services/scan_cache_service.dart`: scans + user category
overrides persist to JSON in the app-support directory, keyed by network
(/24 prefix). Cached results render immediately on launch while discovery
refreshes in the background; a "Rescan network" button forces a fresh scan.

<details><summary>Original spec</summary>

**What:** Persist the last scan result + user category corrections to local storage
(SharedPreferences or JSON file). On subsequent launches, show persisted result immediately
and run a background refresh instead of a 5-second blocking scan.

**Why:** Every return visit forces a 5-second spinner + re-correction of any category
overrides. Persistence removes the most common friction point for return users.

**Pros:** Perceived instant launch, corrections survive restarts, better for demo scenarios.

**Cons:** Cache staleness edge cases (device leaves network, user buys a new device).
Would need a "refresh" affordance so the user can force a new scan.

**Context:** No persistence layer exists yet. `shared_preferences` or plain JSON to
`path_provider` would work. The persisted data model is `List<DetectedDevice>` plus a
`Map<String, DeviceCategory>` for user overrides keyed by device display name. Scan
results are keyed by network (SSID or subnet) to avoid showing stale data when the user
moves to a different network.

**Depends on / blocked by:** NWBrowser mDNS implementation (this PR).

</details>

---

## Distinguish networks that share a subnet (platform SSID identity)

**What:** Replace the /24-subnet cache key with a network identity that
distinguishes two networks sharing the same subnet (e.g. a home network and
a coffee shop both on `192.168.1.0/24`). Today the key is the sorted set of
/24 subnets, which is stable across DHCP changes but cannot tell apart
different networks on the same subnet.

**Why:** Cached devices are restored immediately on launch when the key
matches. If the user moves between two same-subnet networks, the previous
network's devices can be displayed (and retained if the fresh scan fails),
producing a recommendation for the wrong household.

**Pros:** Removes the last known cache-attribution gap; makes the
persistence feature safe on shared-subnet networks.

**Cons:** Requires a platform channel for SSID/BSSID (macOS CoreWLAN,
Windows WLAN API, Linux NetworkManager/dbus) — native code on three
platforms, well beyond a pure-Dart change.

**Context:** Documented limitation in `scan_cache_service.dart`
(`currentNetworkKey`). Mitigations already in place: cached results are
replaced by the fresh scan within seconds, the cache has a 7-day TTL,
failed scans never persist, and retained devices are revalidated against
the current network on every failed rescan.

**Priority:** P3 (risk window is small; needs product sign-off on native
permissions for SSID access)

---

## Extract _ResultsStep widget from main.dart

**What:** Move the results screen implementation from `main.dart` into a dedicated
`apps/client_flutter/lib/widgets/results_step.dart` file.

**Why:** After the NWBrowser PR, `main.dart` will be ~600 lines with 4 new results-screen
elements (share button, speed test UI, confidence badge, speed comparison display).
Extracting the results step restores readability and makes each widget independently testable.

**Pros:** Smaller `main.dart`, easier navigation, widgets independently testable.

**Cons:** Cosmetic refactor only — no behavior change. Low urgency.

**Context:** Pure extraction, no logic changes. `_ResultsStep` → `ResultsStep` in
`lib/widgets/results_step.dart`. Import it back in `main.dart`.

**Priority:** P3 (cleanup, not blocking)

**Depends on / blocked by:** NWBrowser mDNS implementation (this PR).

---

## ~~Speed test endpoint versioning~~ ✅ Done

Implemented in `lib/services/speed_test_service.dart`: a session-cached HEAD
smoke test against the Cloudflare endpoint runs before the first measurement.
On failure, Cloudflare measurement is skipped (download falls back to OVH,
upload returns null) and the UI shows "Speed test endpoint unavailable"
rather than a generic failure.

<details><summary>Original spec</summary>

**What:** Add a lightweight smoke-test before the first speed test run — a HEAD request
to the Cloudflare endpoint to verify it's responding with 200. Cache the result for the
session. If it fails, show a more specific message ("Speed test endpoint unavailable")
rather than a generic "Test unavailable."

**Why:** `SpeedTestService` relies on undocumented Cloudflare/OVH URLs. Cloudflare could
change `/__down` without notice. Silent breakage shows "Test unavailable" to users — a
smoke-test would show "endpoint changed" in logs for faster diagnosis.

**Pros:** Faster diagnosis when endpoints break, better error messages for users.

**Cons:** One extra HTTP round-trip on first speed test. Low-probability failure mode.

**Context:** The HEAD request should be to `https://speed.cloudflare.com/__down?measId=0&bytes=0`.
If it returns 200, proceed. If not, log `SpeedTestService: endpoint smoke-test failed: {statusCode}`
and skip to fallback. OVH fallback has a stable URL contract (documented resource).

**Priority:** P2 (nice-to-have, not launch-blocking)

**Depends on / blocked by:** NWBrowser mDNS implementation (this PR).

</details>

---

---

## Resolved-identity mDNS deduplication

**What:** Deduplicate discovered devices by resolved identity (IP address via
A/AAAA records) instead of advertised host name, on both the pure-Dart
fallback and the native macOS Swift plugin.

**Why:** Host-name dedup (current) collapses a device advertising multiple
service types only when the host names match. A Sonos player advertising
`_sonos` as "Sonos-Kitchen" and `_airplay` as "Kitchen" is still counted
twice; two distinct devices sharing a host name would be collapsed into one.
Identifying devices by resolved IP would fix both directions, but requires
extra PTR→A lookups (latency within the 6s scan deadline) and native changes
to the Swift plugin.

**Where:** `packages/platform_discovery/lib/src/device_classifier.dart`
(`deduplicateDevices`), `dart_mdns_discovery_service.dart`,
`mdns_discovery_service.dart`, `macos/Runner/StreamsizePlugin.swift`.
