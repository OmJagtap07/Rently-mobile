# Rently 2.0 — Cloud Function Contracts (Phase 2, Frozen)

**Status:** Frozen for implementation
**Version:** 1.10 — security-deposit collection
**Date:** 26 November 2026
**Depends on:** `schema.md` v1.11, `authorization.md` v1.8
**Next:** `firestore.rules`

---

## 0. Conventions used below

- **Trigger type** is `callable` (invoked via the client SDK, `context.auth` populated from Firebase Auth) or `scheduled` (Cloud Scheduler / pub-sub, no end-user auth context) unless noted otherwise.
- **Auth** describes who is allowed to call it, checked at the top of the function body — Security Rules do not (and cannot) enforce this; the function must.
- Every callable function that writes returns either `{ success: true, ...data }` or throws an `HttpsError` with one of a fixed set of error codes, listed per function, so client error handling doesn't have to guess.
- **Idempotency** notes what happens if the same call is retried (network blip, double-tap) — every mutating function must be safe to retry.
- All multi-document writes use `db.runTransaction()`, not a batch, whenever a read-then-write consistency check is needed (batches can't read); a plain batch is used only where every write is unconditional.

---

## 1. `completeOnboarding`

**Trigger:** callable
**Auth:** any authenticated Firebase user — this is the one function in the whole system callable *without* a role, since role doesn't exist yet at this point. It fills the gap flagged in review: without it, there was no defined way for a `role` custom claim to ever come into existence, which every other Auth check in this document depends on.

**Input:**
```ts
{ role: 'landlord' | 'tenant', fullName: string, phone: string }
```

**Validation:**
- No `users/{caller.uid}` document already exists.
- Caller's Auth token has no `role` custom claim already set.
- (Both checks exist so this function can only ever run once per account — re-onboarding or role-switching is not supported, matching the "role is set once at onboarding" rule.)

**Steps (not a Firestore transaction — this uses the Admin SDK, which bypasses rules entirely, so ordering just needs to be safe against a mid-failure retry):**
1. `admin.auth().setCustomUserClaims(caller.uid, { role })`.
2. Create `users/{caller.uid}`: `uid`, `role`, `fullName`, `phone`, `email` (from the Auth record), `onboardingCompleted: true`.

**Result:** `{ uid: string, role: string }`

**Errors:** `already-exists` (profile or claim already set), `invalid-argument` (bad role value).

**Idempotency:** step 1 (`setCustomUserClaims`) is naturally idempotent — setting the same claim twice is harmless. Step 2 is guarded by the "no existing doc" check, so a retry after a partial failure (claim set, doc creation failed) will skip step 1's effect being re-checked and just retry step 2. Recommend checking "does the claim already match `role`" before re-attempting step 1 on retry, so a retry after full success cleanly no-ops instead of hitting `already-exists` confusingly.

**Client-side note (not this function's responsibility, but necessary to call out):** Firebase custom claims only take effect in a client's ID token after that token is refreshed. The client must call `getIdToken(true)` (force refresh) immediately after this function resolves, or Security Rules checking `request.auth.token.role` will still see no role until the token naturally refreshes (up to an hour later).

---

## 2. `resolveJoinCode`

**Trigger:** callable
**Auth:** any authenticated user with `role == 'tenant'`

**Input:**
```ts
{ joinCode: string }
```

**Validation:**
- `joinCode` non-empty, matches expected format (e.g. 8 alphanumeric chars).
- A `properties` doc exists with this `joinCode` and `status == 'active'`.

**Transaction steps:** none — read-only.

**Result:**
```ts
{ propertyId: string, name: string, address: string }
```
Deliberately excludes `joinCode`, `landlordId`, and any other field — this is the "limited property information" the design doc calls for, not the full document.

**Errors:** `not-found` (no active property with that code), `invalid-argument` (malformed code).

**Idempotency:** trivially safe — pure read.

---

## 3. `createJoinRequest`

**Trigger:** callable

**Auth:** `role == 'tenant'`.

**Input:**
```ts
{ propertyId: string, message?: string }
```

**Validation:**
- `properties/{propertyId}` exists, `status == 'active'`.
- `users/{caller.uid}.activeLeaseId == null` — a tenant already in an active tenancy cannot apply elsewhere. (`acceptJoinRequest()` re-checks this again at accept-time regardless, since time passes between request and acceptance — this check just avoids letting an obviously-invalid request get created in the first place.)
- No existing `joinRequests` doc with `tenantId == caller.uid`, `propertyId == propertyId`, `status == 'pending'` — this is the natural idempotency guard (see below), no client-supplied key needed.

**Transaction steps:**
1. Read `properties/{propertyId}.landlordId` — **derived server-side, never accepted from the client.** This is the fix for the gap flagged in review: `resolveJoinCode()` deliberately withholds `landlordId` from the tenant, so a direct client `create` on `joinRequests` could never have populated this field correctly (or worse, could have trusted a forged one).
2. Create `joinRequests/{newRequestId}`: `tenantId = caller.uid`, `propertyId`, `landlordId` (from step 1), `status: 'pending'`, `message`, `requestedAt = now`.

**Result:** `{ joinRequestId: string }`

**Errors:** `failed-precondition` (property not active, tenant already has an active lease), `already-exists` (duplicate pending request for this tenant/property — returns the existing request's ID rather than erroring, so a client retry is a clean no-op), `not-found`, `permission-denied`.

**Idempotency:** the tenant+property+`pending` uniqueness check *is* the idempotency guard — no separate key needed, unlike `applyManualFine()`/`applyAdjustment()` where no natural key exists.

### Pending request availability (`getPendingRequestAvailability`)

**Trigger type:** callable

**Auth:** `role == 'tenant'`.

**Input:**
```ts
{ propertyId: string }
```

The function verifies the caller has a pending request for the property, then
uses the Admin SDK to check whether any unit belonging to that property and
landlord has `status == 'vacant'`. It returns only
`{ hasVacantUnits: boolean }`; it does not expose unit details or grant tenants
direct access to the `units` collection. The tenant dashboard refreshes this
server-derived result every 15 seconds while the request is pending.

**Errors:** `permission-denied` (caller is not a tenant),
`failed-precondition` (caller has no pending request for the property),
`invalid-argument` (missing `propertyId`).

**Idempotency:** pure read.

---

## 4. `acceptJoinRequest`

**Trigger:** callable
**Auth:** `role == 'landlord'`, and the caller's `uid` must equal the target `joinRequests.landlordId`.

**Input:**
```ts
{
  joinRequestId: string,
  unitId: string,
  securityDepositRequiredPaise: number // non-negative safe integer
}
```

**Validation:**
- `joinRequests/{joinRequestId}` exists, `status == 'pending'`, `landlordId == caller.uid`.
- `units/{unitId}` exists, `propertyId == joinRequests.propertyId`, `landlordId == caller.uid`, `status == 'vacant'`.
- Re-read `users/{joinRequests.tenantId}.activeLeaseId` **inside the transaction** — must be `null`. (This is the race-condition check flagged earlier: two landlords accepting the same tenant near-simultaneously must not both succeed.)
- `securityDepositRequiredPaise` must be a non-negative safe integer in paise. Zero means no deposit is required.
- Optional `joiningDate` must be a real `YYYY-MM-DD` calendar date.

**Transaction steps (in one `runTransaction`):**
1. `joinRequests/{id}.status = 'accepted'`, `respondedAt = now`, `respondedBy = caller.uid`.
2. Create `leases/{newLeaseId}`: `tenantId`, `landlordId`, `propertyId`, `unitId`, `joiningDate` (input or `today`), `rentDueDay` (the calendar day of `joiningDate`), `currentBaseRent = units.baseRent`, `status: 'active'`.
3. Create `securityDeposits/{newLeaseId}` with the lease's IDs and display snapshots, `amountRequiredPaise`, `amountVerifiedPaise: 0`, and status `not_required` for a zero requirement or `unpaid` otherwise. Creating the lease or aggregate never implies deposit receipt.
4. `units/{unitId}.currentLeaseId = newLeaseId`, `status = 'occupied'`.
5. `users/{tenantId}.activeLeaseId = newLeaseId`.
6. **Query `joinRequests` where `tenantId == joinRequests.tenantId` and `status == 'pending'` (a bounded read via `transaction.get(query)`, supported in the Admin SDK), excluding the request being accepted, and set each to `status = 'rejected'`, `autoRejected: true`, `respondedAt = now`, `respondedBy` left absent.** This is the resolved auto-reject behavior (schema.md §4): once a tenant has an active lease, any other pending applications no longer represent a valid future tenancy, and leaving them visible would let another landlord act on a stale request. A tenant is expected to hold only a handful of pending requests at once, so this stays a small, bounded read.

**Result:** `{ leaseId: string, autoRejectedCount: number }`

**Errors:** `invalid-argument` (invalid deposit amount), `failed-precondition` (unit not vacant, request not pending, or tenant already has an active lease — the race-condition case), `not-found`, `permission-denied`.

**Idempotency:** re-calling with the same `joinRequestId` after success fails fast with `failed-precondition` (`status` is no longer `pending`) — safe to retry, won't double-create a lease or re-run the auto-rejection.

---

## 5. `endLease`

**Trigger:** callable
**Auth:** `role == 'landlord'`, caller's `uid == leases.landlordId`.

**Input:**
```ts
{ leaseId: string, endDate: string /* YYYY-MM-DD */, endReason?: string }
```

**Validation:**
- `leases/{leaseId}` exists, `status == 'active'`, `landlordId == caller.uid`.
- `endDate` is a valid date, not before `joiningDate`.

**Transaction steps:**
1. `leases/{id}.status = 'ended'`, `endDate`, `endReason`, `endedBy = caller.uid`.
2. `units/{leases.unitId}.currentLeaseId = null`, `status = 'vacant'`.
3. `users/{leases.tenantId}.activeLeaseId = null`.

**Result:** `{ leaseId: string, status: 'ended' }`

**Errors:** `failed-precondition` (lease already ended), `not-found`, `permission-denied`, `invalid-argument` (bad date).

**Idempotency:** safe — retried call on an already-ended lease fails with `failed-precondition` rather than re-running the side effects.

## 5.1 `updateLeaseRentDueDay`

**Trigger:** callable
**Auth:** `role == 'landlord'`, caller's `uid == leases.landlordId`.

**Input:** `{ leaseId: string, rentDueDay: number }`, where `rentDueDay` is an
integer from 1 through 31.

The transaction verifies that the lease exists, belongs to the caller, and is
active, then updates only `rentDueDay` and `updatedAt`. This field is not
client-writable. Due days longer than a given month are clamped to that
month's final calendar day. Updating a lease recalculates unfinalized drafts
when they are edited or finalized; finalized bills remain unchanged.

**Errors:** `unauthenticated`, `permission-denied`, `invalid-argument`,
`not-found`, and `failed-precondition` for an ended lease.

**Note:** does *not* touch any `rentCharges` — an ended lease's unpaid/overdue bills remain exactly as they are (historical record, per schema.md §14/architecture.md §14). Collecting on them after move-out is a landlord/offline concern, not something this function resolves.

---

## 5.1 `saveRentChargeDraft`

**Trigger:** callable
**Auth:** authenticated caller with `role == 'landlord'`; the caller must own
the referenced lease, property, and unit.

**Input:**
```ts
{
  leaseId: string,
  billingMonth: string, // YYYY-MM
  lineItems: Array<{ type: 'rent' | 'electricity' | 'maintenance' | 'other',
    label: string, amount: number }>,
  expectedUpdatedAt: { seconds: number, nanoseconds: number } | null
}
```

**Validation and transaction behavior:**
- Require a valid billing month and one to ten line items. Each item must have
  exactly `type`, `label`, and `amount`; the category must be supported, the
  label non-blank, and the paise amount a non-negative safe integer. Exactly
  one item must have type `rent`.
- Read the active lease, property, tenant, occupied unit, existing deterministic
  rent-charge document, and property revision in one transaction. Derive
  `landlordId`, `tenantId`, `propertyId`, and `unitId` from the lease; verify
  each linked record and caller ownership.
- Recalculate `subtotal` and `total` on the server. Create the draft at
  `${leaseId}_${billingMonth}`, with the due date computed from the active
  lease's `rentDueDay` (falling back to the joining-date day for legacy leases).
  Draft edits recalculate this provisional due date; finalized bills cannot be
  edited.
- A null `expectedUpdatedAt` is for creation. If an identical draft already
  exists, return its deterministic ID without writing or incrementing the
  revision. For an edit, require the supplied seconds/nanoseconds to match the
  stored `updatedAt`; stale versions fail with `failed-precondition`.
- For each actual create or edit, increment `properties/{propertyId}.financialRevision`
  in the same transaction. A missing legacy field means revision zero; malformed,
  negative, fractional, or unsafe values fail closed.

**Result:** `{ success: true, rentChargeId: string, total: number }`
An identical create retry may also return `idempotent: true`.

**Errors:** `unauthenticated`, `permission-denied`, `invalid-argument`,
`not-found`, and `failed-precondition` (inactive or inconsistent tenancy,
stale draft, finalized bill, invalid revision, or exhausted revision).

**Idempotency:** retrying an identical create with a null expected version is a
no-op. Edit requests retain optimistic concurrency: a retry after the first
edit committed is rejected as stale, preventing an overwrite of newer changes.

## 6. `finalizeRentCharge`

**Trigger:** callable
**Auth:** `role == 'landlord'`, caller's `uid == rentCharges.landlordId`.

**Input:**
```ts
{ rentChargeId: string }
```

**Validation:**
- `rentCharges/{id}` exists, `status == 'draft'`, `landlordId == caller.uid`.
- Parent `leases.status == 'active'`.
- `billingMonth` matches the ID's month segment (defense-in-depth against a malformed draft).
- `lineItems` contains at most 10 entries and exactly one `rent` entry; each item is validated server-side.
- `subtotal` recomputed server-side from `lineItems` and must match the stored `subtotal` (catches any client-side arithmetic drift before it becomes historical fact).
- Draft `total` matches `subtotal`. The server recomputes `dueDate` from the
  current lease due day, clamping it to the month's final day as needed.
- No other `rentCharges` doc already exists for this `leaseId` + `billingMonth` — the composite ID (schema.md §6) makes this a single existence check, not a query.

**Transaction steps:**
1. `rentCharges/{id}.status = 'finalized'`, `finalizedAt = now`, `finalizedBy = caller.uid`, `dueDate = computed lease due date`, `total = subtotal` (fines/adjustments are zero at this point). This snapshots the current due day; later lease changes do not rewrite finalized bills.

**Result:** `{ rentChargeId: string, dueDate: string, total: number }`

**Errors:** `failed-precondition` (not draft, lease not active, invalid line items, or subtotal mismatch), `already-exists` (shouldn't be reachable given the composite ID, but checked defensively), `not-found`, `permission-denied`.

**Idempotency:** safe — retrying after success hits `failed-precondition` (`status` no longer `draft`).

---

## 7. Billing-cycle settings and scheduled ledger actions

`getLandlordBillingCycleSettings` and `saveLandlordBillingCycleSettings` are
landlord-only callables. The save callable validates draft/send days as integers
from 1–31, stores `Asia/Kolkata`, and rejects unsupported fields. The
`runLandlordBillingCycle` scheduler runs daily at 09:00 Asia/Kolkata. On a
landlord's configured draft day it creates one rent-only draft per active lease
for the next month. On the send day it creates missing current-month drafts,
then finalizes them transactionally and creates tenant notifications.

`sendRentReminder` is landlord-only and accepts only `overdue` rent charges.
It checks active lease/tenant/property ownership, writes a durable tenant
notification, and stores `lastReminderAt`. A second reminder fails safely when
the same charge was reminded within 24 hours.

## 8. `applyManualFine`

**Trigger:** callable
**Auth:** `role == 'landlord'`, caller's `uid == rentCharges.landlordId`.

**Input:**
```ts
{ rentChargeId: string, amount: number /* paise */, reason: string, idempotencyKey: string }
```
`idempotencyKey` is **required**, not optional — fixed here per review: v1.0 contradicted itself by omitting it from the input contract while requiring it in the idempotency note. It's a client-generated UUID, same pattern as `applyAdjustment()` (§8), and is now persisted as `fineApplications.idempotencyKey` (schema.md §6.2).

**Validation:**
- `rentCharges/{id}` exists, `status ∈ {finalized, due, overdue}`, `landlordId == caller.uid`.
- `amount > 0`, `reason` non-empty (schema.md §6.2: reason required for `ruleSource: 'manual'`).
- No existing `fineApplications` doc under this `rentChargeId` with this `idempotencyKey`.

**Transaction steps:**
1. Create `rentCharges/{id}/fineApplications/{newFineId}`: `amount`, `ruleSource: 'manual'`, `reason`, `idempotencyKey`, `appliedAt = now`, `appliedBy = caller.uid`, `sequenceNumber` = count of existing fines + 1.
2. `rentCharges/{id}.lateFineTotal += amount`, `total += amount`.

**Result:** `{ fineId: string, newLateFineTotal: number, newTotal: number }`

**Errors:** `failed-precondition` (wrong status), `invalid-argument` (amount ≤ 0, missing reason, or missing `idempotencyKey`), `already-exists` (duplicate `idempotencyKey` — the retry case, returns the original fine's result rather than erroring, so a client retry after a dropped response gets the same answer instead of a confusing failure), `not-found`, `permission-denied`.

**Idempotency:** enforced via `idempotencyKey`, as above — not naturally idempotent otherwise, since there's no other uniqueness to key off (unlike, say, `finalizeRentCharge()`, where `status` itself guards against a repeat).

---

## 8. `applyAdjustment`

**Trigger:** callable
**Auth:** `role == 'landlord'`, caller's `uid == rentCharges.landlordId`.

**Input:**
```ts
{ rentChargeId: string, amount: number /* paise, can be negative */, reason: string, idempotencyKey: string }
```

**Validation:**
- `rentCharges/{id}` exists, `status ∈ {finalized, due, overdue}` — **explicitly rejected at `payment_pending` and `paid`** (schema.md §6.1/§6.3).
- `reason` non-empty.
- No existing `adjustments` doc with this `idempotencyKey` (same pattern as `applyManualFine`, needed for the same reason).

**Transaction steps:**
1. Create `rentCharges/{id}/adjustments/{idempotencyKey}`: `type: 'correction'`, `amount`, `reason`, `idempotencyKey`, `createdBy = caller.uid`.
2. For a non-zero amount, update `rentCharges/{id}.adjustmentTotal += amount`
   and `total += amount`, incrementing the property's `financialRevision`
   atomically in the same transaction. A zero-value adjustment still records
   its idempotency/audit entry but does not change the bill totals or revision.

**Result:** `{ adjustmentId: string, newAdjustmentTotal: number, newTotal: number }`

**Errors:** `failed-precondition` (status not in the allowed set — the error message should distinguish "payment pending" from "already paid" so the landlord UI can explain *why*, per design.md's "don't hide financial info" rule), `already-exists` (the key was reused with a different payload), `invalid-argument`, `not-found`, `permission-denied`.

**Idempotency:** `idempotencyKey` is a UUID, normalized to lowercase, and used as the adjustment document ID and persisted value. A retry with the same key and payload (including a case variant) does not write again; it returns the existing adjustment ID and the bill's current rollup totals. Reusing the key with a different payload returns `already-exists`.

---

## 9. `preparePaymentProofUpload`

**Trigger:** callable
**Auth:** authenticated `role == 'tenant'`; caller UID must own the
`rentCharges/{rentChargeId}` document.

**Input:**
```ts
{
  rentChargeId: string,
  idempotencyKey: string, // UUID
  recipientNameConfirmed: true,
  format: 'jpg' | 'jpeg' | 'png' | 'webp',
  bytes: number // 1–5,000,000 inclusive
}
```

**Validation:** bill exists, belongs to the caller, has status `due` or
`overdue`, and its lease/property references are consistent. A `finalized`
bill is not eligible until the scheduled transition changes it to `due`. The
property must contain valid `upiId`, `upiQrImageUrl`, and `upiDisplayName`.
Validate and normalize the UUID to lowercase before computing the intent
document ID. The Flutter flow must require explicit recipient-name
confirmation before calling this function; the acknowledgement is not proof
that Rently verified recipient identity. Never accept a client-selected
Cloudinary folder or `publicId`. Reject a missing/unsupported format or byte
count outside 1–5,000,000 before issuing upload authorization. Normalize the
declared format to lowercase and store it and the declared byte count in the
intent; these client declarations are untrusted and must be checked against
the uploaded file and Cloudinary metadata.

**Intent and upload authorization:**
1. In a Firestore transaction, re-read bill and scoped intent. Create
   `paymentUploadIntents/{sha256(lowercase(idempotencyKey))}`
   with tenant and bill IDs, a random `publicId`, fixed Rently folder,
   `resourceType: 'image'`, declared format/bytes, `status: 'issued'`,
   `createdAt = now`, and `expiresAt = now + 15 minutes`.
2. A retry with the same scope/key and identical declared format/bytes reuses
   the same unexpired issued intent. Reusing the key with a different scope or
   declared file metadata, or reusing a consumed intent, returns
   `already-exists`; an expired intent returns `failed-precondition`.
3. Issue a scoped upload permission expiring at the earlier of `now + 10
   minutes` and the persisted intent's `expiresAt`; persist its expiry as
   `uploadPermissionExpiresAt`. On a retry, a renewed permission must not
   extend the original intent's 15-minute expiry.
4. The upload endpoint must reject requests after the permission expiry and
   independently reject an expired, consumed, or non-`issued` intent. It must
   enforce the 5 MB (5,000,000-byte) stream limit and approved image formats
   from the actual uploaded content before forwarding the upload to
   Cloudinary. Keep Cloudinary credentials server-side.
5. Before calling Cloudinary, transactionally set a random `uploadClaimId` and
   `uploadClaimExpiresAt = now + 7 minutes` on the intent. Reject a second
   active claim. After Cloudinary returns, transactionally clear the matching
   claim only if the intent remains `issued` and valid. If the intent became
   invalid while the upload was in progress, change it to `cleanup_pending`
   and enqueue the deterministic compensation task in the same transaction.

**Cloudinary expiry constraint:** [Cloudinary's signature documentation](https://cloudinary.com/documentation/authentication_signatures)
states that a standard timestamp-based signed upload remains valid for one
hour. Therefore, never return a standard Cloudinary upload signature directly
to Flutter. The 10-minute permission is enforced by the required
server-mediated upload endpoint; only that endpoint uses Cloudinary
authentication. The endpoint must validate the tenant's scoped token and its
10-minute expiry before it forwards any file bytes to Cloudinary.

**Result:**
```ts
{
  success: true,
  uploadIntentId: string,
  uploadUrl: string, // Rently authenticated upload endpoint
  uploadToken: string, // opaque, scoped, expires within 10 minutes
  uploadPermissionExpiresAt: number, // Unix milliseconds
  intentExpiresAt: number // Unix milliseconds, 15 minutes from intent creation
}
```

`uploadPaymentProof` is an HTTPS endpoint called with the authenticated tenant
session, `uploadIntentId`, a scoped bearer `uploadToken`, and the image stream.
The token is bound to the tenant and intent and expires within 10 minutes. The
endpoint independently checks the token expiry and intent status/15-minute
expiry, enforces the declared and actual size/format, and uploads under the
intent's fixed `publicId`/folder with overwrite disabled. It keeps all
Cloudinary authentication server-side. The endpoint response only confirms
upload completion; `createUpiPayment()` remains responsible for verifying
Cloudinary metadata and atomically consuming the intent.

Accept only JPEG/JPG, PNG, or WebP images of 1–5,000,000 bytes, uploaded to the
fixed folder under an unguessable public ID with overwrite disabled. The
upload endpoint validates the actual content and size before forwarding, and
the backend independently verifies the Cloudinary asset metadata before
submission. The upload permission expires after 10 minutes; the persisted
intent expires after 15 minutes. Both expiries are independently enforced.
Upload success alone never creates a payment or changes bill state. The
permission may be replayed before its expiry, but the persisted intent can be
consumed only once at submission.

The handler checks `Content-Length` before accessing the runtime-provided
`rawBody`, then checks the actual buffered byte count immediately. Firebase
HTTPS request middleware may buffer the body before handler execution, so the
handler cannot guarantee rejection before platform-level buffering; the
header check avoids an additional application-level read/allocation, and the
actual-byte check remains authoritative. Reject unsupported `Content-Type`
values before reading `rawBody`, then verify the byte signature and structure
independently of the declared MIME type.

An upload claim lasts 7 minutes, longer than the HTTPS function's 120-second
timeout. Expired-intent cleanup transactionally defers while the claim lease is
active. If Cloudinary creates the asset after the intent has expired or become
invalid, the upload transaction queues compensating deletion rather than
marking the intent cleaned or returning a usable proof. Expired claims are
reclaimable so crashed handlers cannot block cleanup indefinitely.

**Errors:** `failed-precondition` (bill not payable, UPI details unavailable,
or expired intent), `invalid-argument` (unsupported format or byte count),
`not-found`, `permission-denied`,
`already-exists` (idempotency key reused for another scope or consumed intent).

## 10. `createUpiPayment`

**Trigger:** callable
**Auth:** authenticated `role == 'tenant'`; caller UID must own the bill.

**Input:**
```ts
{
  rentChargeId: string,
  uploadIntentId: string,
  idempotencyKey: string, // UUID; lowercase payment document ID
  transactionRef: string
}
```

**Validation:**
- Bill, lease, and tenant ownership must agree; bill status is `due` or
  `overdue`. A `finalized` bill is not eligible until its scheduled transition
  changes it to `due`.
- Validate and normalize the idempotency UUID to lowercase. Trim the required
  UTR/reference and require exactly 12 digits. Preserve the trimmed submitted
  value in payment history and use its normalized value for uniqueness claims.
- Intent exists, belongs to this tenant and bill, is `issued`, and is not
  expired or consumed. Its 15-minute expiry must be valid at consumption.
  Reject an intent with an unexpired `uploadClaimExpiresAt`; upload completion
  must release its claim before payment submission can consume the intent.
  Independently verify from Cloudinary asset metadata that the upload
  completed while a valid 10-minute upload permission was in force.
- Verify the Cloudinary asset server-side by intent public ID and fixed
  folder: correct account, exact ID/folder, HTTPS secure URL, image resource
  type, format matching the intent's declared JPG/JPEG/PNG/WebP value, and
  actual size matching the declared byte count and not exceeding 5,000,000
  bytes. Verify the Cloudinary upload timestamp is no later than the issued
  upload permission's expiry. Ignore client-provided proof metadata.
- Validate bill financial rollups as safe integer paise and require
  `total == subtotal + lateFineTotal + adjustmentTotal`.

**Transaction steps:**
1. Check `payments/{idempotencyKey}` before requiring the Cloudinary asset. If
   it exists, return it only when tenant, bill, UTR, and intent match;
   otherwise reject key reuse. This makes retries work even if later cleanup
   has removed an already-submitted asset.
2. Verify the Cloudinary asset before entering the Firestore transaction.
3. In the transaction check `payments/{idempotencyKey}` again to handle
   concurrent retries. Return the matching record or reject key reuse.
4. Re-read bill and intent, require an eligible bill, an unexpired 15-minute
   intent, a matching `issued` intent, and no active upload claim. Verify from
   Cloudinary metadata that the upload completed before the 10-minute
   permission expired, and
   verify that
   `rentCharges/{rentChargeId}/upiReferences/{SHA256(uppercase(trimmed UTR))}`
   does not already exist.
5. Create `payments/{idempotencyKey}` with server-derived denormalized IDs,
   `method: 'upi_qr'`, `amountDue = rentCharges.total`, `gatewayFee = 0`,
   `totalPaid = amountDue`, `status: 'pending_verification'`, verified proof
   metadata, required `transactionRef`, `upiIdSnapshot`,
   `upiDisplayNameSnapshot`, and server timestamps. Initialize
   `proofCleanup.status = 'not_requested'`.
6. In that transaction consume the intent, set `consumedByPaymentId`, create
   the UTR claim, and set bill status to `payment_pending`.
7. Create a deterministic `payment_proof_submitted` notification for the
   owning landlord, related to this payment. Do not include proof URL or full
   UTR in push text.

**Result:** `{ success: true, paymentId: string, status: 'pending_verification' }`

**Errors:** `failed-precondition` (bill not payable, intent invalid/expired,
or proof invalid), `invalid-argument` (UUID or UTR invalid),
`already-exists` (key or UTR already claimed), `not-found`,
`permission-denied`.

**Idempotency:** same key and same tenant/bill/UTR/intent returns the existing
payment without another write. Same key with different values is rejected.
Different keys race on the bill transaction; only one transitions an eligible
bill to `payment_pending`. After rejection, a new attempt requires a new key,
intent, and UTR. Never overwrite prior attempts. A failed submission leaves
the bill unchanged and intent unconsumed.

For payment history, `submittedAt` is the time the tenant submits the UTR and
proof. That submission is not rent collection; the payment remains
`pending_verification` until the landlord accepts it. For a payment later
marked `verified`, `submittedAt` is the collection date attributed in reports;
`reviewedAt` records the date the landlord makes the decision. A replacement
attempt creates a separate payment with its own submission date.

The Flutter flow must require tenant confirmation that the displayed
recipient name matches their UPI app before initiating upload and before
enabling submission. This is a user acknowledgement, not independent
verification by Rently.

## 11. `verifyUpiPayment`

**Trigger:** callable
**Auth:** authenticated `role == 'landlord'`; caller UID must equal the
payment's `landlordId`.

**Input:**
```ts
{
  paymentId: string,
  decision: 'accept' | 'reject',
  transactionRef?: string, // corrected 12-digit UTR/reference
  rejectionReasonCode?: 'old_or_used_screenshot'
    | 'blurry_or_unreadable_screenshot'
    | 'incomplete_amount'
    | 'incorrect_utr'
    | 'payment_not_received'
    | 'screenshot_bill_mismatch'
    | 'other',
  rejectionExplanation?: string // optional 1–500 character note
}
```

Require payment method `upi_qr`, status `pending_verification`, and a linked
bill in `payment_pending`. Independently validate the complete linked-record
relationship before either decision:

- The payment's `rentChargeId` identifies the linked rent charge, its tenant
  and landlord IDs match that bill.
- The rent charge references the same tenant, landlord, lease, property, and
  unit as the payment.
- The lease references the same tenant, landlord, property, and unit.
- The property belongs to the same landlord.
- The unit belongs to the same property and landlord, and its current lease
  relationship and status are consistent with the linked lease under
  schema.md §§3 and 5 (ending a lease clears its `currentLeaseId`).
- The authenticated caller UID matches the payment's landlord ID.

Reject missing or inconsistent linked records; do not rely only on IDs copied
into the payment document.

Rejection requires one `rejectionReasonCode` from the listed choices. The
queue presents “Wrong amount”, “UTR not found”, “Screenshot unclear”,
“Doesn't match this bill”, and “Other”; legacy reason codes remain supported.
An optional trimmed `rejectionExplanation` of 1–500 characters may accompany
any rejection. For either decision, an optional corrected `transactionRef` must
be exactly 12 digits and is transactionally checked against existing UTR
claims before it is saved.

For `accept`, reject any rejection code or explanation in the input.

**Accept transaction:** atomically set payment status to `verified`,
`reviewedAt = now`, `lastReviewedAt = now`, `reviewedBy = caller.uid`, a
server-generated `reviewActionId`, and a 10-second `undoExpiresAt`; set
`proofCleanup.status = retained`; set bill status to `paid` and `paidAt = now`;
append a server-only review event; and create a notification for the tenant.
Proof remains in Cloudinary and is never queued for deletion. `reviewedAt`
records the current decision; no `verifiedAt` field is introduced.

**Reject transaction:** atomically set payment status to `rejected`,
`reviewedAt`, `lastReviewedAt`, `reviewedBy`, `reviewActionId`,
`undoExpiresAt`, `rejectionReasonCode`, and canonical `rejectionReason`;
persist the optional note; set `proofCleanup.status = pending` and
`proofCleanup.requestedAt = now`; restore bill status to `overdue` only when
`dueDate` is earlier than the current UTC date (`YYYY-MM-DD`), otherwise `due`;
enqueue a deterministic `paymentProofCleanupOutbox` task whose first attempt
is delayed 15 seconds; append a server-only review event; and create a tenant
notification. The payment and proof metadata remain in Firestore. A rejected
payment does not automatically label the tenant fraudulent.

**Result:** `{ success: true, paymentId: string, decision: 'accept' | 'reject', reviewActionId: string, rentChargeStatus: 'paid' | 'due' | 'overdue' }`

**Errors:** `failed-precondition` (wrong method, resolved payment, or
bill/payment mismatch), `invalid-argument` (missing/unknown rejection code,
explanation supplied for a predefined reason, or missing/invalid `other`
explanation),
`not-found`, `permission-denied`.

**Undo:** `undoUpiPaymentReview` requires the same owning landlord and the
returned `reviewActionId`. It can be used for 10 seconds, only while the
payment, bill, and (for rejection) unclaimed cleanup task still match the
reviewed state. The transaction restores the payment and bill to
`pending_verification`/`payment_pending`, restores any corrected UTR and its
prior duplicate-detection state, cancels pending rejection cleanup, appends an
immutable undo event, and increments `financialRevision`. A cleanup already
being processed or a newer conflicting financial action makes Undo fail safely.
Undo requests are idempotent.

**Idempotency:** retrying the same decision after commit returns the committed
result without duplicating notifications, audit events, or cleanup tasks. A
conflicting decision after resolution fails.

### Phase 5D reporting semantics and callable

The landlord-only `getPropertyFinancialReport` callable implements these
read/reporting rules. It does not change bill or payment transitions:

- All property financial reports use the centrally defined IANA timezone
  `Asia/Kolkata` (India Standard Time, UTC+05:30). This is an application and
  backend reporting policy, not property data. Use the IANA identifier, not a
  hardcoded offset, and never use device-local or server-local time.
- Count each finalized `rentCharges` document once across later lifecycle
  statuses, grouped by `billingMonth`, using its current effective `total`.
  The total already incorporates `lateFineTotal` and `adjustmentTotal`; exclude
  drafts and do not add adjustments again.
- Count only payments with `status == 'verified'` as collected, grouped by the
  `Asia/Kolkata` calendar month containing `submittedAt`. `reviewedAt` is the
  landlord's decision time and does not determine that month. A November
  submission verified in December remains attributed to November. Rejected
  payments do not count, and each replacement attempt is a separate record.
- Report `pending_verification` separately by the same IST calendar month,
  with both payment count and nominal amount (sum of `totalPaid`); never
  include pending amounts in collected totals or subtract pending/rejected
  attempts from outstanding.
- Group outstanding by `billingMonth`: for each bill, subtract verified
  payments' `totalPaid` from its current effective total and floor at zero.
- A bill is overdue for reporting only when outstanding is positive and
  `dueDate` is earlier than the current UTC date. This does not change stored
  rent-charge status; do not rely solely on stored bill status.
- Include archived expenses in historical reports. Use each current effective
  expense once and never add audit events as separate expenses.
- Reports are on-demand and cursor-paginated; do not persist report snapshots.
- Net property cash flow is outside the approved reporting scope.

The callable accepts `{ propertyId, month, pageSize?, cursors? }`. The caller
must have the landlord role claim and own the selected property. Each query is
scoped by both `propertyId` and `landlordId`; Admin SDK access does not replace
these checks. No report query reads another landlord's documents.

The report is three independently paginated streams in one response:

- Rent charges: filter `propertyId`, `landlordId`, and `billingMonth`; order
  by document ID. Validate the lifecycle status, exclude `draft`, and use the
  current `total` once. For each non-draft bill, query linked payments by
  `propertyId`, `landlordId`, `rentChargeId`, and `status == 'verified'`.
- Payments: convert the requested IST month and next month start to UTC
  instants, then filter `propertyId`, `landlordId`, and
  `submittedAt >= start && submittedAt < end`. Order by `submittedAt`, then
  document ID. Group verified and `pending_verification` separately;
  rejected attempts are excluded from both totals.
- Expenses: filter `propertyId` and `landlordId`; order by document ID. Read
  each current expense once and resolve its original-period anchor from its
  audit events. Archived expenses remain in the stream. Expense amounts are
  signed safe integers: negative values represent credits or reductions and
  reduce the month's net expense total; they are not clamped to zero. A zero
  amount still contributes one expense to the count.

`pageSize` defaults to 5 and is capped at 10 documents per stream. Expense
audit history is read in deterministic document-ID pages of at most 100
events, with no total-event cap. Malformed documents or incomplete audit
histories fail with `failed-precondition`. Each expense audit event must have
a non-empty actor, lowercase UUID idempotency key matching its document ID,
server timestamp consistent with its after snapshot, sequential version,
event-appropriate complete snapshots, and a non-empty correction reason when
applicable. The linked verified-payment
duplicate check reads at most two records per bill and fails with
`failed-precondition` if both exist. The callable does not write report state.

Each non-null stream cursor is an opaque, versioned, HMAC-authenticated
base64url token bound to the authenticated UID, property, reporting month,
stream, position, property `financialRevision`, and the first page's
`asOfUtcDate`, and signed `issuedAt`/`expiresAt` values. Each cursor has a
fixed 30-minute lifetime from issuance. The cursor format version is 3. The
callable rejects modified, unsupported, expired, mismatched, or missing cursor
references with `invalid-argument`; clients must restart pagination from page
one after expiry. Continuation responses issue fresh cursors with a new
30-minute lifetime. It rechecks each referenced bill, payment, or expense and
verifies it still belongs to the requested stream before applying `startAfter`.
Cursors for all active streams must carry the same revision, as-of date, and
lifetime. A stale revision fails with `failed-precondition`; clients must
restart from page one. Each page checks the revision before reading report data
and again after its reads and calculations. The response contains separate
cursor tokens for bills, payments, and expenses, plus a `pageKey` that includes
the revision and as-of date so clients can avoid applying the same page twice.

Properties created by the app initialize `financialRevision` to `0`. A
property written before this field existed is treated as revision `0`; a
present malformed or unsafe value fails closed. `saveRentChargeDraft` increments
the property revision atomically with every actual draft creation or edit;
identical create retries do not increment it. Firestore Rules deny direct client
draft writes and direct client revision updates. Trusted backend transactions
also increment it for rent-charge finalization and adjustments, finalized-to-
due transitions, payment submission/verification/rejection, and expense
creation/correction/archive/unarchive. Idempotent retries and no-op paths do
not increment it. Any future callable, trigger, scheduled job, or administrative
writer that changes report inputs must increment the property's revision
atomically with that mutation. The documented overdue and late-fine scheduled
jobs remain plans only and are not implemented by this codebase.

The callable derives a domain-separated cursor-signing key from the existing
`PAYMENT_UPLOAD_TOKEN_SECRET`, which must contain at least 32 bytes of random
key material. No additional secret or data schema is introduced. Rotating the
payment token secret invalidates report cursors already held by clients;
clients should restart the report from its first page after rotation.

Firestore period and ownership filters cannot return documents missing or
having invalid types for the fields used by those filters. Before accepting
report totals, run the offline reporting data preflight described below. Do
not infer a period or owner for such records; resolve them through a separate
data-quality workflow.

#### Read-only reporting data preflight

`functions/src/reporting_preflight_cli.ts` is an offline administrative
utility, not a callable or report-request hook. It scans `rentCharges`,
`payments`, and `expenses` in document-ID-ordered pages without report
filters, so documents missing `propertyId`, `landlordId`, `billingMonth`,
`submittedAt`, `rentChargeId`, or payment `status` are still examined. It
also paginates each expense's `auditEvents` subcollection and checks linked
properties, leases, units, and rent charges using bounded batches. It performs
reads only; it has no Firestore write interface and never repairs or infers
data.

The preflight checks:

- Rent charges: query fields `propertyId`, `landlordId`, and `billingMonth`;
  composite document ID; required `leaseId`, `tenantId`, and `unitId`; allowed
  status; valid `dueDate`; integer-paise `lineItems`, `subtotal`,
  `lateFineTotal`, `adjustmentTotal`, and `total`; line-item/subtotal and
  bill-total rollups; required `createdAt`/`updatedAt` and optional
  `finalizedAt`/`paidAt` timestamps; and linked property, lease, and unit
  ownership/identifiers.
- Payments: query fields `propertyId`, `landlordId`, and `submittedAt`, plus
  linked-payment query fields `rentChargeId` and `status`; required
  `leaseId`, `tenantId`, and `unitId`; allowed status and `upi_qr` method;
  integer-paise `amountDue`, `gatewayFee`, and `totalPaid`; zero gateway fee
  and equality between recorded `amountDue` and `totalPaid`; required UUID
  `idempotencyKey`; required
  `createdAt`/`updatedAt`, `submittedAt`, and conditional decision timestamps
  and actor ID; and payment-to-rent-charge identifier/ownership consistency.
  It does not compare a historical verified payment to the bill's current
  total, because a later bill adjustment can legitimately change that total.
- Expenses: query fields `propertyId` and `landlordId`; allowed status;
  signed safe-integer-paise `amount`; valid date-only `date`; non-empty
  category; required `createdAt`/`updatedAt`; optional description and version;
  and property ownership. An absent legacy `version` is accepted.
- Expense audit events: event and parent IDs; UUID idempotency key; allowed
  event type; safe integer version; `createdAt`; before/after snapshot
  date-only values, signed safe-integer amounts, statuses, ownership,
  timestamps, and versions; correction reasons; version sequence; and
  archive/unarchive consistency.
  Legacy expenses without a `version` and without audit events are valid.
  Any expense with a `version` must have audit history; version-zero expenses
  require their creation event.
  Legacy `before` snapshots may omit `version` when representing logical
  version zero.

The preflight focuses on fields that drive report queries/calculations and
their financial record links. It does not audit unrelated payment proof
payloads, UTR uniqueness subcollections, or other application collections.
Top-level and audit-event pages are capped at 200 documents; linked document
reads are issued in groups of at most 100. Findings are streamed rather than
retained as a full collection-sized result in memory. The scan is not a
point-in-time snapshot: run during a quiet write window and repeat before
accepting totals if data changed during execution.
Audit validation retains a version index for the current expense history, so
memory use grows with the largest single expense audit history even though
Firestore reads and emitted findings are paginated/streamed.

Each JSON-lines finding contains the collection, document ID, available
property/landlord IDs, field, issue kind, affected report metrics, whether a
normal report query could silently exclude the record, and a remediation
category. It does not print document contents or monetary values. Treat the
IDs and findings as confidential operational data: send output only to an
access-controlled destination and do not paste it into public logs or tickets.

Run it from the repository root with an explicitly selected project:

```powershell
npm --prefix functions run preflight:reporting -- --project <firebase-project-id> --batch-size 100
```

The command builds the Functions TypeScript, then executes the standalone
scanner. Configure Application Default Credentials for a dedicated
administrative identity with Firestore read-only access (for example
`roles/datastore.viewer`); do not use a client app credential or a service
account key committed to the repository. The explicit `--project` is
required, and the scanner does not use a default project. Exit code `0`
means no findings, `2` means findings were emitted, and `1` means the scan
failed and must not be treated as clean. The utility scans existing
collections only when manually invoked, not on report requests.

Required composite indexes are:

- `rentCharges`: `propertyId ASC`, `landlordId ASC`, `billingMonth ASC`.
- `payments` for the report interval: `propertyId ASC`, `landlordId ASC`,
  `submittedAt ASC`.
- `payments` for bill balances: `propertyId ASC`, `landlordId ASC`,
  `rentChargeId ASC`, `status ASC`.
- `expenses`: `propertyId ASC`, `landlordId ASC`.

The landlord and property filters are retained for query scoping and alignment
with direct-read authorization constraints. Firestore Rules are not weakened.
Pagination is not a database snapshot. Revision checks detect writes made
through covered mutation paths between or during pages; any writer that bypasses
the counter can still cause inconsistent results. The `pageKey` is a client
deduplication aid, not a snapshot token. No payment-timezone snapshot or
property timezone field is needed or added under this fixed global reporting
policy.

### Phase 5D-3B expense write and audit contract

The Admin SDK callables below are the only expense write path. They require an
authenticated landlord role. For existing-expense operations, verify both
`expenses.landlordId` and `properties/{propertyId}.landlordId` against the
caller; `createExpense` verifies the property and sets the expense
`landlordId`. Existing-expense operations return `not-found` for a missing
expense or property; `createExpense` returns `not-found` for a missing
property. An ownership mismatch returns `permission-denied`. Expense status or
current occupancy does not change historical ownership.

#### `createExpense`

**Trigger:** callable

**Auth:** `role == 'landlord'`; the referenced property must belong to caller.

**Input:** `{ propertyId, category, description?, amount, date,
idempotencyKey }`. `amount` is an integer number of paise and `date` is
`YYYY-MM-DD`; `category` is a non-empty string, and `description`, when
provided, is a string. Reject unknown fields, invalid calendar dates,
non-safe-integer amounts, or malformed UUID keys. The backend sets
`landlordId`, `status`, timestamps, and `version`; callers cannot supply them.
The UUID `idempotencyKey` is
normalized to lowercase and used as the new expense document ID, so a retry
does not create another expense. A retry by the same landlord with the same
payload returns the existing result; reuse with a different payload or actor
returns `already-exists`.

Creation runs transactionally over the property, target expense, and
`expenses/{expenseId}/auditEvents/{idempotencyKey}`: verify property
ownership, then create the expense and its immutable `creation` event
atomically. The expense and event use version `0`; the event has no `before`
field and its complete `after` snapshot is the initial expense. Event
`createdAt` matches the expense's server-generated `createdAt` and
`updatedAt`. An existing expense/event pair is an idempotent retry only when
its actor and payload match.

The callable sets `landlordId` from the authenticated UID, `status: 'active'`,
`version: 0`, and server-generated `createdAt`/`updatedAt`. It does not create
any further audit event; the creation event is the initial record.

**Result:** `{ success: true, expenseId, eventId, version: 0 }`.

#### `correctExpense`

**Trigger:** callable

**Auth:** `role == 'landlord'`; caller must own the expense and its property.

**Input:**
```ts
{
  expenseId: string,
  expectedVersion: number,
  changes: {
    category?: string,
    description?: string | null, // null removes the optional field
    amount?: number, // integer paise
    date?: string // YYYY-MM-DD
  },
  reason: string,
  idempotencyKey: string // UUID
}
```

The change set must contain at least one supported field; reject unknown
fields, blank reasons, empty categories, invalid dates, and non-safe-integer
amounts. When supplied, `description` must be a string or `null`; `null`
removes the optional field. The correction cannot change `propertyId`,
`landlordId`, `status`, or `createdAt`. Archived expenses may be corrected,
but correction does not unarchive them.

#### `archiveExpense` and `unarchiveExpense`

**Trigger:** callable

**Auth:** `role == 'landlord'`; caller must own the expense and its property.

**Input:** `{ expenseId: string, expectedVersion: number,
idempotencyKey: string }`. These are distinct explicit operations; archive
requires `status: 'active'` and changes it to `archived`, while unarchive
requires `status: 'archived'` and changes it to `active`. Neither operation
requires a correction reason or changes any other expense field except
`version` and `updatedAt`.

#### Shared transaction, version, and idempotency behavior

All three audited mutation callables (`correctExpense`, `archiveExpense`, and
`unarchiveExpense`) validate a lowercase-normalized UUID key and non-negative
safe-integer `expectedVersion`, then run one Firestore transaction:

1. Read the expense, its referenced property, and
   `expenses/{expenseId}/auditEvents/{idempotencyKey}`.
2. If the event already exists, return its original result only when its
   actor, event type, expected prior version, and normalized operation payload
   match; otherwise fail with `already-exists`. This check precedes the
   current-version check, making retries safe even after later mutations.
3. Treat a missing legacy `expenses.version` as `0`. Require it to be a
   non-negative safe integer equal to `expectedVersion`; on mismatch fail
   with `failed-precondition`.
4. Build the full after snapshot, increment the version exactly once, and
   update the expense and create the immutable audit event atomically. Fail
   with `failed-precondition` if the next version is not a safe integer.

The event document ID and stored `idempotencyKey` are the same normalized
UUID. Every event records `expenseId`, `eventType`, `actorId`,
server-generated `createdAt`, a complete `after` map, and `version`.
Correction, archive, and unarchive events also record a complete `before`
map; creation events omit it. Correction events require the trimmed `reason`;
creation, archive, and unarchive events omit it. The creation event and
expense are both version `0`; every later event increments the expense and
event version once, and `after.version` equals both. The operation timestamp
is used for event `createdAt` and parent `updatedAt`. A racing mutation with
the same expected version loses after the transaction retries and receives
`failed-precondition`; it cannot overwrite the committed change.

Successful mutation results identify the `expenseId`, `eventId`, and event
`version`. Expected errors are `unauthenticated`, `permission-denied`,
`not-found`, `invalid-argument`, `failed-precondition`, and `already-exists`.

#### Expense report interpretation

Reports read the current expense document once for its effective amount,
category, status, and other current values. Both `active` and `archived`
expenses remain included; audit events are never summed or emitted as extra
expenses. Determine the immutable reporting-period anchor as follows:

- For an expense created through this workflow, use `after.date` from its
  version-0 `creation` event.
- For an expense that existed before deployment, use `before.date` from its
  first actual `correction` event (the correction event with the lowest
  version). Do not fabricate a migration event. Until a correction exists,
  use the current `date` as the migration-baseline anchor.

Subsequent date corrections and archive/unarchive events never change the
anchor; group the effective expense in the month containing that anchor date.
Existing expenses are not rewritten during rollout. A legacy document
without `version` is logical version `0`; its first audited mutation is
version `1`, so its first correction can have a higher version if earlier
archive/unarchive events occurred. No pre-rollout event is fabricated, and
prior-to-rollout values already overwritten cannot be recovered.

## 11.1 Security-deposit collection

### `acceptJoinRequest` deposit initialization

The landlord supplies `securityDepositRequiredPaise` as a non-negative safe
integer. The acceptance transaction creates the active lease and
`securityDeposits/{leaseId}` with the same authoritative lease ownership
references, the requested requirement, `amountVerifiedPaise: 0`, and status
`not_required` for zero or `unpaid` otherwise. Deposit receipt is not a
precondition for allocating the unit or activating the lease. A lease is
never marked as having a received deposit merely because this aggregate is
created.

### `prepareSecurityDepositProofUpload`

**Trigger:** callable
**Auth:** authenticated tenant; caller must own the active lease and its
`users.activeLeaseId` must match.

**Input:**
```ts
{
  leaseId: string,
  idempotencyKey: string, // UUID
  recipientNameConfirmed: true,
  format: 'jpg' | 'jpeg' | 'png' | 'webp',
  bytes: number // 1–5,000,000 inclusive
}
```

**Validation:** the active lease, tenant profile, and
`securityDeposits/{leaseId}` must agree on tenant, landlord, property, and
unit IDs. The deposit must have a positive outstanding balance and no pending
attempt. The owning property's UPI configuration must be valid. The upload
intent is scoped to `security_deposit`, the lease/deposit ID, and the
authenticated tenant. The function returns an opaque scoped token for the
existing `uploadPaymentProof` HTTPS endpoint. Cloudinary credentials and
standard Cloudinary signatures are never returned to the client.

**Result:** `{ success: true, uploadIntentId, uploadUrl, uploadToken, uploadPermissionExpiresAt, intentExpiresAt }`.

### `submitSecurityDepositPayment`

**Trigger:** callable
**Auth:** authenticated tenant; role and active-lease ownership are checked
again in the transaction.

**Input:**
```ts
{
  leaseId: string,
  uploadIntentId: string, // 64-character SHA-256 ID
  idempotencyKey: string, // UUID
  amountPaise: number, // positive safe integer, at most remaining balance
  transactionRef: string // trimmed 12-digit UTR
}
```

**Transaction:** revalidate the active lease, profile, aggregate, property,
intent scope, uploaded Cloudinary metadata, remaining verified balance, and
global UTR claim. Create one immutable pending attempt and its `submitted`
event; consume the intent, claim the UTR, set the aggregate to
`pending_verification`, and increment the property's `financialRevision`.
Only one attempt may be awaiting review for a deposit. Pending submissions
never increment the verified balance or mark the deposit received.

**Result:** `{ success: true, attemptId, status: 'pending_verification' }`.

**Errors:** `unauthenticated`, `permission-denied`, `invalid-argument`,
`not-found`, `failed-precondition`, `already-exists`.

**Idempotency:** an identical retry with the same UUID returns the existing
attempt; any changed lease, amount, UTR, or upload intent with that UUID is
rejected. A UTR claim is unique across security-deposit attempts.

### `reviewSecurityDepositPayment`

**Trigger:** callable
**Auth:** authenticated landlord; caller must own the deposit, lease, and
property.

**Input:**
```ts
{
  attemptId: string, // UUID and attempt document ID
  decision: 'accept' | 'reject',
  rejectionReason?: string, // required for reject, 3–500 trimmed characters
  transactionRef?: string // optional corrected 12-digit UTR/reference
}
```

**Transaction:** accept only a currently pending attempt whose ownership
references still match its lease, deposit, property, and tenant. Acceptance
adds the installment exactly once to `amountVerifiedPaise`; the aggregate
becomes `partially_received` or `received`. Rejection records the required
reason and preserves the attempt while releasing the pending slot; the
aggregate becomes `unpaid` or `partially_received`, based only on previously
verified amounts. An optional corrected UTR must be exactly 12 digits and
must not be claimed by another payment. Both decisions append an immutable
event, set `reviewedBy`, `reviewedAt`, `lastReviewedAt`, a server-generated
`reviewActionId`, and a 10-second `undoExpiresAt`, use server timestamps, and
increment the property's `financialRevision`. Retrying the same decision by
the same landlord is idempotent; another decision or actor cannot overwrite
the outcome.

**Result:** `{ success: true, attemptId, decision, reviewActionId, depositStatus }`.

`undoSecurityDepositPaymentReview` requires the same owning landlord and
`reviewActionId` within 10 seconds. It restores the installment to pending
review, the aggregate to its previous verified amount, and any corrected UTR
with its prior duplicate-detection state only if there has been no subsequent
deposit submission or verification. The original decision and an immutable
undo event remain in the attempt's event history. Retrying the same undo is
idempotent.

**Errors:** `unauthenticated`, `permission-denied`, `invalid-argument`,
`not-found`, `failed-precondition`.

### Financial report extension

The existing cursor-paginated property report reads security-deposit attempts
as a separate cursor stream (`depositAttempts`) and returns a separate
`securityDeposits` result containing `verified` and `pending` amount/count
metrics. Metrics are attributed by the attempt's `submittedAt` month in
`Asia/Kolkata`. Rejected attempts are excluded. No deposit amount contributes
to rent collection, rent outstanding, or rental income. Incrementing
`financialRevision` on submission and each review decision keeps report
pagination revision checks consistent when an attempt enters, leaves, or
changes report categories.

## 12. Payment proof cleanup and expired upload recovery

**Trigger:** server-only outbox workers and scheduled recovery; no client
callable.

`recoverPaymentProofCleanup` periodically scans due outbox tasks and expired,
unconsumed intents. Rejected proofs and expired, unconsumed intents enqueue
deterministic `paymentProofCleanupOutbox` tasks (`paymentId` for a rejected
proof; `uploadIntentId` for an abandoned upload). Each task has exactly one
source record. For a rejected-payment task, `paymentId` must identify the
rejected payment and `publicId` must exactly match its immutable
`proof.publicId`; the worker verifies this binding before deletion. The worker
also checks that no verified payment references that proof. In one transaction,
cleanup changes an expired `issued` intent to `cleanup_pending` and creates its
task, unless an unexpired upload claim exists; active claims defer cleanup. A
late upload transactionally creates or requeues its deterministic compensation
task. A consumed intent is never eligible.
Initialize each task with `attempts: 0`, `manualRetryCount: 0`, and
`errorHistory: []`.
Use transactional claim leases and exponential backoff
(`baseDelay × 2^(attempts - 1)`); permit at most five failed deletion attempts
per automatic retry cycle. A failure on attempt five, including a reclaimed
task whose attempts are already exhausted, sets the task and linked cleanup
state to `terminal_failure` in the same transaction. Preserve the task,
`lastError`, and append-only `errorHistory` for administrative/manual retry;
manual requeue resets only the current-cycle `attempts`, increments
`manualRetryCount`, and retains prior errors. Treat an already-absent asset as
successful deletion, not a failed attempt. Delete only the recorded public ID
under the fixed folder using Cloudinary credentials from Secret Manager.
Re-check immediately before deletion that no verified payment references the
asset.

On success, mark the task completed and payment cleanup `deleted` or intent
`cleaned`. Transient failures append error details and set the next attempt.
A submission racing cleanup must transactionally
consume the intent before cleanup claims it; only one path wins.
Deploy indexes for cleanup tasks `(status, nextAttemptAt)` and
`(status, claimExpiresAt)`, plus expired issued intents `(status, expiresAt)`.

---

## 13. Scheduled functions

### `send25thLandlordReminder`
**Trigger:** scheduled, monthly on the 25th at 09:00 UTC.
**Logic:** group active leases by landlord and create one `notifications` doc for each landlord (`type: 'prepare_bill_reminder'`) for the following UTC billing month. It also creates a server-only delivery outbox record. The notification ID is a deterministic hash of `recipientId + type + upcoming billingMonth`; no `billingMonth` field is added to the notification. This function never reads or writes `rentCharges` (architecture.md §8: no bill is auto-generated here).
**Idempotency:** the notification and outbox record are created in a Firestore transaction. A retried or overlapping scheduler invocation sees the deterministic notification ID and does not create another reminder.

### `send1stTenantNotifications`
**Trigger:** scheduled, monthly on the 1st at 09:00 UTC.
**Logic:** for every `rentCharges` with `status == 'finalized'` and `billingMonth` equal to the current UTC month, atomically transition `status → 'due'` and create a `notifications` doc for the tenant (`type: 'rent_due'`) plus a delivery outbox record. Notification IDs are deterministic hashes of the rent-charge document ID.
**Idempotency:** the transaction re-reads the bill and only transitions a still-finalized current-month bill. A retry or overlapping invocation skips bills already transitioned.

### FCM delivery and token lifecycle

`registerDeviceToken()` and `unregisterDeviceToken()` are authenticated,
user-scoped callables. Tokens are stored in the user's `deviceTokens`
subcollection under a SHA-256 token ID; clients cannot read or write that
subcollection directly. Calls include the expected UID, which the server
compares with the authenticated UID to reject account-switch races. Flutter
stores the UID/token ownership pair in platform secure storage. It persists
pending removals before attempting cleanup, unregisters only while the matching
UID is authenticated, and retries pending cleanup on that user's next sign-in.
Sign-out is not blocked indefinitely: the cleanup call has a short timeout and
the durable local retry state is retained on failure. A token pending removal
for one UID is not registered to another UID.

Creation of a delivery outbox record fans out per-device tasks. On Render, the
Firestore listener expands new pending records and runs delivery recovery,
which sends pushes using Firebase Admin Messaging. A transaction claims each
device task for five minutes. Confirmed invalid tokens are removed atomically
with the terminal delivery state, from only the recipient's user-scoped token
path.

Transient FCM failures are persisted as `pending` with exponential delays
starting at one minute, doubling per attempt and capped at six hours. At most
five send attempts are made. Known permanent FCM errors and exhausted retries
are recorded as terminal `failed` tasks with error details; confirmed invalid
tokens use terminal `invalid`. The five-minute recovery cron retries due tasks
and reclaims expired `sending` leases using the same transactional claim. The
`devices` collection-group indexes for `(status, nextAttemptAt)` and
`(status, leaseExpiresAt)` must be deployed with Firestore indexes.

Delivery is at-least-once, not exactly-once. If FCM accepts a push but its
acknowledgment is lost, or the worker crashes before persisting `sent`, a later
retry can send a duplicate. The Firestore notification document remains the
durable source of truth.

Android uses the existing Firebase app configuration. iOS is not configured in
this repository: add `ios/Runner/GoogleService-Info.plist` generated for the
Runner target's actual bundle identifier, rerun FlutterFire configuration with
the real iOS Firebase options, enable the Push Notifications and Background
Modes capabilities in Xcode, and configure an APNs authentication key in
Firebase Console before claiming iOS push support. Until then, startup displays
a configuration-required screen instead of initializing Firebase with
fabricated values. Web builds require the Firebase Messaging service worker and
a Web Push VAPID key supplied as
`--dart-define=FCM_WEB_VAPID_KEY=<public-web-push-key>`. The web key is not a
service-account credential. Do not enable web push until the service worker,
VAPID key, and authorized hosting origin are configured.

### `updateOverdueCharges`
**Trigger:** scheduled, daily.
**Logic:** for every `rentCharges` with `status == 'due'` and `dueDate < today`, transition `status → 'overdue'`, create a `notifications` doc for the landlord (`type: 'overdue_rent'`).
**Idempotency:** skips anything already `overdue`.

### `applyConfiguredLateFines`
**Trigger:** scheduled, daily.
**Logic:** for every `rentCharges` with `status == 'overdue'`, check the applicable `lateFineConfig` (lease override → else property default) against `fineApplications` already recorded (`ruleSource: 'configured'`): if `sequenceNumber` count `< maxRepetitions` and `repeatIntervalDays` have elapsed since the last configured fine (or `startAfterDays` since `dueDate` for the first), apply one — same transaction shape as `applyManualFine()` but `appliedBy: 'system'`, `ruleSource: 'configured'`. Create a `notifications` doc for the tenant (`type: 'late_fine_update'`).
**Idempotency:** the `sequenceNumber`/count check against `maxRepetitions` is itself the guard — a re-run on the same day that already applied today's fine sees the interval hasn't elapsed again and skips.

---

## 14. Summary table

| Function | Trigger | Actor |
|---|---|---|
| completeOnboarding | callable | any (pre-role) |
| resolveJoinCode | callable | tenant |
| createJoinRequest | callable | tenant |
| getPendingRequestAvailability | callable | tenant |
| acceptJoinRequest | callable | landlord |
| endLease | callable | landlord |
| updateLeaseRentDueDay | callable | landlord |
| prepareSecurityDepositProofUpload | callable | tenant |
| uploadPaymentProof (`security_deposit` intent scope) | HTTPS upload endpoint | tenant with valid scoped upload token |
| submitSecurityDepositPayment | callable | tenant |
| reviewSecurityDepositPayment | callable | owning landlord |
| undoSecurityDepositPaymentReview | callable | same owning landlord within 10 seconds |
| finalizeRentCharge | callable | landlord |
| applyManualFine | callable | landlord |
| applyAdjustment | callable | landlord |
| preparePaymentProofUpload | callable | tenant |
| uploadPaymentProof | HTTPS upload endpoint | tenant with valid scoped upload token |
| createUpiPayment | callable | tenant |
| verifyUpiPayment | callable | landlord |
| undoUpiPaymentReview | callable | same owning landlord within 10 seconds |
| recoverPaymentProofCleanup | scheduled/outbox worker | — |
| send25thLandlordReminder | scheduled | — |
| send1stTenantNotifications | scheduled | — |
| updateOverdueCharges | scheduled | — |
| applyConfiguredLateFines | scheduled | — |

## 15. Open items carried into implementation

1. ~~Auto-reject of a tenant's other pending `joinRequests` on acceptance~~ — **RESOLVED**, see `acceptJoinRequest()` §4 step 5.
2. ~~`applyManualFine`/`applyAdjustment` idempotency contract~~ — **RESOLVED**, both now require `idempotencyKey` in their input contracts (§7, §8). The client-side UUID generation convention (which library, where it's called from) still needs to be agreed with whoever builds the Flutter forms — a minor implementation detail, not an open design question.
3. Landlord approval and rejection of UPI QR payments are in scope through
   `verifyUpiPayment()` (§11). Gateway payment integration, gateway
   verification, webhooks, and automated gateway reconciliation remain
   deferred. Provider selection remains deferred to Phase 7 per PRD §20.
4. The proof defaults are resolved: JPG/JPEG/PNG/WebP, 5 MB maximum, a
   10-minute upload permission, and a 15-minute persisted intent. Configure
   the fixed Cloudinary folder and cleanup worker cadence.
5. Cleanup is limited to five failed attempts per automatic retry cycle with
   exponential backoff; set the base delay and define the administrative
   requeue procedure. Cleanup uses its own outbox, not the notification
   delivery records.
6. UTR is validated as a trimmed 12-digit value. Rejection reasons use the
   fixed enum; an optional note can accompany any reason.
7. Cloudinary's standard signed-upload signature lasts one hour, so the
   server-mediated `uploadPaymentProof` endpoint is mandatory to enforce the
   10-minute permission. Never send that standard signature to Flutter.

These are implementation/configuration decisions, not permission to weaken
authorization, extend the signature scope, or accept unverified Cloudinary
metadata.

## 16. Required implementation tests

- Callable role, authentication, and ownership tests: unauthenticated callers,
  wrong roles, another tenant's bill/intent, another landlord's payment, and
  missing or inconsistent tenant/bill/lease/property/unit relationships.
- Submission integrity tests: missing/invalid UTR, non-12-digit and
  non-numeric UTRs, invalid or expired upload permission
  and intent independently, wrong Cloudinary account/public ID/folder,
  non-HTTPS URL, each accepted/rejected format, sizes at 1 byte and 5,000,000
  bytes and above 5,000,000 bytes, declared-vs-actual metadata mismatch,
  malformed proof metadata,
  invalid paise totals, and immutable UPI snapshots.
- Transaction/concurrency tests: payment and bill transition commit together
  or neither; duplicate UTR claims; same-key identical retry; same-key
  different-payload rejection; concurrent distinct submissions; and new
  payment/UTR after rejection without overwriting history.
- Security-deposit tests: zero and non-zero aggregate creation without
  blocking lease activation; active-lease tenant ownership; scoped proof
  upload; paise validation and remaining-balance limit; one pending attempt;
  idempotent submission and review; global UTR uniqueness; rejection history
  and replacement attempts; report isolation, submission-month attribution,
  and financial-revision changes; direct Firestore writes denied.
- Verification tests: owning landlord accept/reject, foreign landlord denied,
  each predefined rejection reason, optional 1–500-character rejection notes,
  corrected-UTR uniqueness, duplicate decision idempotency, 10-second guarded
  undo for rent and deposit reviews, cleanup-vs-undo races,
  due-versus-overdue restoration at the UTC date boundary, notification emitted
  once with the selected reason and explanation, and no fraud label.
- Cleanup tests: expired unused upload deletion, rejected proof deletion,
  exponential retry timing, exactly five failed attempts before terminal
  failure, preserved error history across manual retry, concurrent claims,
  already-absent asset handling, and verified proof never deleted.
- Rules tests: direct client payment create/update/delete denied for all roles;
  direct access to upload intents, UTR claims, and cleanup tasks denied; only
  existing tenant/owning-landlord payment reads allowed.

## 17. Render backend deployment

The functions in `functions/src/index.ts` are hosted by the Express entry point
`functions/src/server.ts` on Render; do not deploy them with
`firebase deploy --only functions`. Firebase Auth, Firestore, and Cloud
Messaging remain Firebase services. Callable requests use the Firebase
callable protocol and are verified by the Firebase Functions SDK wrapper.

Configure the Render web service with root directory `functions`, build
command `npm ci --include=dev && npm run build`, and start command
`node lib/server.js`. Set these environment variables:

- `FIREBASE_CONFIG` to `{"projectId":"rently07"}`.
- `GOOGLE_APPLICATION_CREDENTIALS` to the mounted path of a Render secret
  file containing a service-account key for the same Firebase project. Never
  commit the key.
- `PUBLIC_BASE_URL` to the HTTPS Render service URL without a trailing slash.
- `CRON_SECRET` to a long random value.
- `CLOUDINARY_CLOUD_NAME`, `CLOUDINARY_API_KEY`,
  `CLOUDINARY_API_SECRET`, and `PAYMENT_UPLOAD_TOKEN_SECRET`.

Run Flutter with
`--dart-define=BACKEND_URL=https://<render-service>.onrender.com` to route
callables to Render. Without this define, the app keeps using Firebase
callables.

Configure an external cron service to send `POST /cron/<name>` with
`x-cron-secret: <CRON_SECRET>`:

| Route | Schedule |
|---|---|
| `recoverNotificationDeliveries` | Every 5 minutes |
| `recoverPaymentProofCleanup` | Every 15 minutes |
| `runLandlordBillingCycle` | Daily at 09:00 Asia/Kolkata |
| `send25thLandlordReminder` | 25th of each month at 09:00 UTC |
| `send1stTenantNotifications` | 1st of each month at 09:00 UTC |

Deploy Firestore rules and indexes explicitly to the new project with
`firebase deploy --only firestore --project rently07`; the repository's
`.firebaserc` default still points to the previous project. Verify the target
project before deploying. Real Firestore behavior requires a service account
and is not covered by local HTTP smoke tests.
