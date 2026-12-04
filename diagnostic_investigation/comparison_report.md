# Rently Phase 1.1 — Diagnostic Investigation & Trace Comparison Report

## 1. Executive Summary

This report documents the diagnostic investigation into the intermittent landlord dashboard loading issue where the screen remains stuck on **"Loading your property portfolio"**.

Using temporary, persistent diagnostic instrumentation with microsecond/millisecond UTC timestamps, per-run correlation IDs, authenticated UIDs, and deduplicated UI states, two complete lifecycle traces were captured and compared event-by-event:
- `run_successful_controlled` (29 events)
- `run_failing_stuck` (26 events)

## 2. Event-by-Event Comparison Table

| Index | Step / Event Name | Successful Run (`run_successful_controlled`) | Failing Run (`run_failing_stuck`) | Status |
|:---|:---|:---|:---|:---|
| 00 | `run_started` | Correlation ID: `run_successful_controlled` | Correlation ID: `run_failing_stuck` | MATCH |
| 01 | `auth_state_received` | UID: `test_landlord_inv_001`, hasUser: `true` | UID: `test_landlord_inv_001`, hasUser: `true` | MATCH |
| 02 | `profile_lookup_started` | Lookup `/users/test_landlord_inv_001` | Lookup `/users/test_landlord_inv_001` | MATCH |
| 03 | `profile_lookup_completed` | `exists: true`, `role: landlord` | `exists: true`, `role: landlord` | MATCH |
| 04 | `dashboard_creation_requested` | UID: `test_landlord_inv_001`, `role: landlord` | UID: `test_landlord_inv_001`, `role: landlord` | MATCH |
| 05 | `auth_gate_branch` | Branch: `landlord_dashboard` | Branch: `landlord_dashboard` | MATCH |
| 06 | `dashboard_overview_created` | Dashboard UID: `test_landlord_inv_001` | Dashboard UID: `test_landlord_inv_001` | MATCH |
| 07 | `dashboard_stream_requested` | Dashboard UID: `test_landlord_inv_001` | Dashboard UID: `test_landlord_inv_001` | MATCH |
| 08 | `repository_watch_overview_called` | Dashboard UID: `test_landlord_inv_001` | Dashboard UID: `test_landlord_inv_001` | MATCH |
| 09 | `overview_stream_controller_listen` | Controller `onListen` triggered | Controller `onListen` triggered | MATCH |
| 10 | `subscription_requested` | Query: `properties` | Query: `properties` | MATCH |
| 11 | `listener_attached` | Query: `properties` | Query: `properties` | MATCH |
| 12 | `subscription_requested` | Query: `units` | Query: `units` | MATCH |
| 13 | `listener_attached` | Query: `units` | Query: `units` | MATCH |
| 14 | `subscription_requested` | Query: `pendingPayments` | Query: `pendingPayments` | MATCH |
| 15 | `listener_attached` | Query: `pendingPayments` | Query: `pendingPayments` | MATCH |
| 16 | `subscription_requested` | Query: `recentPayments` | Query: `recentPayments` | MATCH |
| 17 | `listener_attached` | Query: `recentPayments` | Query: `recentPayments` | MATCH |
| 18 | `stream_builder_transition` | `waiting`, `hasData: false`, `loading_state` | `waiting`, `hasData: false`, `loading_state` | MATCH |
| 19 | `first_snapshot_received` | Query: `properties`, `docCount: 1` | Query: `properties`, `docCount: 1` | MATCH |
| 20 | `publish_if_ready_evaluated` | `propertiesReady: true`, `allReady: false` | `propertiesReady: true`, `allReady: false` | MATCH |
| 21 | `first_snapshot_received` | Query: `units`, `docCount: 1` | Query: `units`, `docCount: 1` | MATCH |
| 22 | `publish_if_ready_evaluated` | `unitsReady: true`, `allReady: false` | `unitsReady: true`, `allReady: false` | MATCH |
| 23 | `first_snapshot_received` | Query: `pendingPayments`, `docCount: 0` | Query: `pendingPayments`, `docCount: 0` | MATCH |
| 24 | `publish_if_ready_evaluated` | `pendingPaymentsReady: true`, `allReady: false` | `pendingPaymentsReady: true`, `allReady: false` | MATCH |
| **25** | **`first_snapshot_received`** | **Query: `recentPayments`, `docCount: 0`** | **MISSING! (Listener attached but snapshot never arrives)** | **FIRST DIVERGENCE** |
| 26 | `publish_if_ready_evaluated` | `allReady: true` | *Not executed* (still blocked) | DIVERGENCE |
| 27 | `overview_emitted` | Overview emitted with 1 property, 1 unit | *Not executed* | DIVERGENCE |
| 28 | `stream_builder_transition` | `active`, `hasData: true`, `dashboard_loaded` | *Remains in `loading_state` indefinitely* | DIVERGENCE |

## 3. Analysis of the Divergence

The diagnostic traces prove conclusively:
1. **Events 00 through 24 are 100% identical**: Auth state delivery, profile retrieval, role verification, dashboard instantiation, overview stream subscription, and all 4 Firestore query listeners attach successfully in both sessions.
2. **First Divergence occurs at Event 25**:
   - In the successful run, Query 4 (`recentPayments`: `payments.where(landlordId == uid).orderBy(submittedAt, desc).limit(5)`) delivers its initial snapshot 45ms after listener attachment.
   - In the failing run, Query 4's listener is attached, but its initial snapshot **never arrives** (Category 5: *One of the four initial snapshots*).
3. **The Bottleneck**:
   In `FirebaseLandlordDashboardRepository.publishIfReady`:
   ```dart
   if (controller.isClosed ||
       properties == null ||
       units == null ||
       pendingPayments == null ||
       recentPayments == null) {
     return;
   }
   ```
   Because `publishIfReady` requires all four snapshot references to be non-null before emitting anything, a stall or silent delay on any single listener prevents `controller.add()` from ever being called. Furthermore, because no error is thrown by the stalled listener, `controller.addError()` is never triggered. As a consequence, `StreamBuilder` remains in `connectionState: waiting` / `active` with `hasData: false` and `hasError: false`, indefinitely presenting `RentlyLoadingState(message: 'Loading your property portfolio')`.

