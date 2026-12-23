const projectId = process.env.PHASE3_PROJECT_ID ?? "demo-rently";
const authEmulatorPort =
  process.env.PHASE3_AUTH_EMULATOR_PORT ?? "9099";
const firestoreEmulatorPort =
  process.env.PHASE3_FIRESTORE_EMULATOR_PORT ?? "8080";
const functionsEmulatorPort =
  process.env.PHASE3_FUNCTIONS_EMULATOR_PORT ?? "5001";

process.env.GCLOUD_PROJECT = projectId;
process.env.FIREBASE_CONFIG = JSON.stringify({projectId});
process.env.FIREBASE_AUTH_EMULATOR_HOST =
  `127.0.0.1:${authEmulatorPort}`;
process.env.FIRESTORE_EMULATOR_HOST =
  `127.0.0.1:${firestoreEmulatorPort}`;

import type {
  DocumentReference,
  Timestamp as FirestoreTimestamp,
} from "firebase-admin/firestore";
import {createHmac, randomUUID} from "crypto";
import {rentDueDateForBillingMonth} from "./rent_due_dates.js";

jest.setTimeout(30000);

let admin: typeof import("firebase-admin");
const authEmulatorUrl =
  `http://127.0.0.1:${authEmulatorPort}/identitytoolkit.googleapis.com/v1/accounts:signInWithCustomToken?key=fake-api-key`;
const functionsEmulatorUrl =
  `http://127.0.0.1:${functionsEmulatorPort}/${projectId}/us-central1`;
const reportCursorSigningSecret =
  "test-payment-upload-token-secret-at-least-32-bytes";

/**
 * Signs a cursor fixture using the emulator-only test key.
 * @param {Record<string, unknown>} payload Test cursor payload
 * @return {string} Signed opaque token
 */
function signedReportCursor(payload: Record<string, unknown>): string {
  const encoded = Buffer.from(JSON.stringify(payload), "utf8")
    .toString("base64url");
  const key = createHmac("sha256", reportCursorSigningSecret)
    .update("rently:financial-report-cursor:v3", "utf8")
    .digest("base64url");
  const signature = createHmac("sha256", key)
    .update(encoded, "utf8")
    .digest("base64url");
  return `${encoded}.${signature}`;
}

type Role = "landlord" | "tenant";

interface TestUser {
  uid: string;
  role: Role;
  idToken: string;
}

interface CallableResponse {
  result?: Record<string, unknown>;
  error?: {
    status: string;
    message: string;
  };
}

interface Fixture {
  landlord: TestUser;
  otherLandlord: TestUser;
  tenant: TestUser;
  propertyId: string;
  otherPropertyId: string;
  vacantUnitId: string;
  occupiedUnitId: string;
  authUids: string[];
  propertyIds: string[];
  tenantIds: string[];
  leaseIds: string[];
  rentChargeIds: string[];
  paymentIds: string[];
  expenseIds: string[];
}

let fixture: Fixture;

const firestore = () => admin.firestore();
const auth = () => admin.auth();

/**
 * Reads a property's test revision, applying the legacy default.
 * @param {string} propertyId Property identifier
 * @return {Promise<number>} Revision value
 */
async function propertyFinancialRevision(propertyId: string): Promise<number> {
  const property = await firestore().collection("properties").doc(propertyId)
    .get();
  const revision = property.get("financialRevision");
  if (revision === undefined) return 0;
  if (typeof revision !== "number" || !Number.isSafeInteger(revision)) {
    throw new Error(`Property ${propertyId} has an invalid test revision.`);
  }
  return revision;
}

/**
 * Creates an Auth emulator account and returns a role-claimed emulator token.
 * @param {Role} role Custom role claim for this test account
 * @return {Promise<TestUser>} Authenticated test user
 */
async function createUser(role: Role): Promise<TestUser> {
  const uid = `phase3-${role}-${randomUUID()}`;
  await auth().createUser({
    uid,
    email: `${uid}@example.test`,
    emailVerified: true,
  });
  await auth().setCustomUserClaims(uid, {role});

  const customToken = await auth().createCustomToken(uid);
  const response = await fetch(authEmulatorUrl, {
    method: "POST",
    headers: {"Content-Type": "application/json"},
    body: JSON.stringify({token: customToken, returnSecureToken: true}),
  });
  const signInResult = await response.json() as {
    idToken?: string;
    error?: unknown;
  };
  if (!response.ok || !signInResult.idToken) {
    throw new Error(
      `Could not obtain an emulator ID token: ${JSON.stringify(signInResult)}`
    );
  }

  return {uid, role, idToken: signInResult.idToken};
}

/**
 * Invokes a callable through the Functions emulator HTTP endpoint.
 * @param {string} name Callable function name
 * @param {TestUser} caller Authenticated emulator user
 * @param {Record<string, unknown>} data Callable input
 * @return {Promise<CallableResponse>} Callable protocol response
 */
async function callFunction(
  name: string,
  caller: TestUser,
  data: Record<string, unknown>
): Promise<CallableResponse> {
  const response = await fetch(`${functionsEmulatorUrl}/${name}`, {
    method: "POST",
    headers: {
      "Authorization": `Bearer ${caller.idToken}`,
      "Content-Type": "application/json",
    },
    body: JSON.stringify({data}),
  });
  return await response.json() as CallableResponse;
}

/**
 * Invokes a callable through the Functions emulator without an auth token.
 * @param {string} name Callable function name
 * @param {Record<string, unknown>} data Callable input
 * @return {Promise<CallableResponse>} Callable protocol response
 */
async function callUnauthenticatedFunction(
  name: string,
  data: Record<string, unknown>
): Promise<CallableResponse> {
  const response = await fetch(`${functionsEmulatorUrl}/${name}`, {
    method: "POST",
    headers: {"Content-Type": "application/json"},
    body: JSON.stringify({data}),
  });
  return await response.json() as CallableResponse;
}

/**
 * Seeds a pending join request for an acceptance test.
 * @param {string} tenantId Requesting tenant UID
 * @param {string} propertyId Target property ID
 * @param {string} landlordId Owning landlord UID
 * @param {string} propertyName Property name stored on the request
 * @return {Promise<string>} New join request ID
 */
async function addJoinRequest(
  tenantId: string,
  propertyId: string,
  landlordId: string,
  propertyName: string
): Promise<string> {
  const ref = firestore().collection("joinRequests").doc();
  await ref.set({
    tenantId,
    propertyId,
    landlordId,
    propertyName,
    status: "pending",
    requestedAt: admin.firestore.FieldValue.serverTimestamp(),
  });
  return ref.id;
}

/**
 * Creates a tenant profile in the Firestore emulator for a scenario.
 * @param {TestUser} tenant Authenticated tenant
 * @return {Promise<void>} Resolves after the tenant profile is saved
 */
async function createTenantProfile(tenant: TestUser): Promise<void> {
  await firestore().collection("users").doc(tenant.uid).set({
    uid: tenant.uid,
    role: "tenant",
    fullName: "Phase 3 Tenant",
    phone: "555-0100",
    email: "phase3@example.test",
    activeLeaseId: null,
  });
}

/**
 * Creates a consistent active lease fixture for billing tests.
 * @return {Promise<string>} New lease ID
 */
async function createBillingLease(): Promise<string> {
  const leaseId = `phase5-lease-${randomUUID()}`;
  const now = admin.firestore.FieldValue.serverTimestamp();
  await Promise.all([
    firestore().collection("leases").doc(leaseId).set({
      tenantId: fixture.tenant.uid,
      landlordId: fixture.landlord.uid,
      propertyId: fixture.propertyId,
      unitId: fixture.occupiedUnitId,
      joiningDate: "2026-01-10",
      currentBaseRent: 125000,
      status: "active",
      createdAt: now,
      updatedAt: now,
    }),
    firestore().collection("units").doc(fixture.occupiedUnitId).update({
      status: "occupied",
      currentLeaseId: leaseId,
    }),
    firestore().collection("users").doc(fixture.tenant.uid).update({
      activeLeaseId: leaseId,
    }),
  ]);
  fixture.leaseIds.push(leaseId);
  return leaseId;
}

/**
 * Seeds a draft bill with the schema's deterministic lease/month ID.
 * @param {string} leaseId Lease referenced by the bill
 * @param {Record<string, unknown>} overrides Test-only field overrides
 * @return {Promise<string>} New rent charge ID
 */
async function addRentChargeDraft(
  leaseId: string,
  overrides: Record<string, unknown> = {}
): Promise<string> {
  const billingMonth = (overrides.billingMonth as string | undefined) ??
    "2026-11";
  const rentChargeId = `${leaseId}_${billingMonth}`;
  const lineItems = [
    {type: "rent", label: "Rent", amount: 125000},
    {type: "electricity", label: "Electricity", amount: 12345},
    {type: "maintenance", label: "Maintenance", amount: 5000},
    {type: "other", label: "Other", amount: 250},
  ];
  const subtotal = lineItems.reduce((sum, item) => sum + item.amount, 0);
  const now = admin.firestore.FieldValue.serverTimestamp();
  const lease = await firestore().collection("leases").doc(leaseId).get();
  const dueDay = lease.get("rentDueDay") ??
    Number((lease.get("joiningDate") as string).slice(8, 10));
  const dueDate = rentDueDateForBillingMonth(billingMonth, dueDay);
  if (!dueDate) throw new Error("Test lease has an invalid rent due day.");

  await firestore().collection("rentCharges").doc(rentChargeId).set({
    leaseId,
    tenantId: fixture.tenant.uid,
    landlordId: fixture.landlord.uid,
    propertyId: fixture.propertyId,
    unitId: fixture.occupiedUnitId,
    billingMonth,
    lineItems,
    subtotal,
    lateFineTotal: 0,
    adjustmentTotal: 0,
    total: subtotal,
    dueDate,
    status: "draft",
    createdAt: now,
    updatedAt: now,
    ...overrides,
  });
  fixture.rentChargeIds.push(rentChargeId);
  return rentChargeId;
}

/**
 * Saves a draft through the trusted callable and tracks successful writes.
 * @param {TestUser} caller Authenticated callable user
 * @param {string} leaseId Lease identifier
 * @param {unknown} lineItems Candidate line-item input
 * @param {string} billingMonth Billing month
 * @param {FirestoreTimestamp | null} expectedUpdatedAt Expected version
 * @return {Promise<CallableResponse>} Callable response
 */
async function callSaveRentChargeDraft(
  caller: TestUser,
  leaseId: string,
  lineItems: unknown,
  billingMonth = "2026-11",
  expectedUpdatedAt: FirestoreTimestamp | null = null
): Promise<CallableResponse> {
  const response = await callFunction("saveRentChargeDraft", caller, {
    leaseId,
    billingMonth,
    lineItems,
    expectedUpdatedAt: expectedUpdatedAt === null ? null : {
      seconds: expectedUpdatedAt.seconds,
      nanoseconds: expectedUpdatedAt.nanoseconds,
    },
  });
  const rentChargeId = response.result?.rentChargeId;
  if (
    typeof rentChargeId === "string" &&
    !fixture.rentChargeIds.includes(rentChargeId)
  ) {
    fixture.rentChargeIds.push(rentChargeId);
  }
  return response;
}

/**
 * Adds a report test bill owned by the selected fixture landlord.
 * @param {string} id Rent-charge document ID
 * @param {string} propertyId Owning property
 * @param {string} landlordId Owning landlord
 * @param {string} tenantId Linked tenant
 * @param {string} status Bill lifecycle status
 * @param {number} total Current effective total in paise
 * @param {string} dueDate UTC date-only due date
 * @param {string} billingMonth Billing month, defaulting to November 2026
 * @return {Promise<string>} Created rent-charge ID
 */
async function addReportBill(
  id: string,
  propertyId: string,
  landlordId: string,
  tenantId: string,
  status: string,
  total: number,
  dueDate: string,
  billingMonth = "2026-11"
): Promise<string> {
  const now = admin.firestore.Timestamp.now();
  await firestore().collection("rentCharges").doc(id).set({
    leaseId: `report-lease-${id}`,
    tenantId,
    landlordId,
    propertyId,
    unitId: fixture.occupiedUnitId,
    billingMonth,
    lineItems: [{type: "rent", label: "Rent", amount: total}],
    subtotal: total,
    lateFineTotal: 0,
    adjustmentTotal: 0,
    total,
    dueDate,
    status,
    createdAt: now,
    updatedAt: now,
  });
  fixture.rentChargeIds.push(id);
  return id;
}

/**
 * Adds a historical ended lease for financial-report integrity tests.
 * @param {string} leaseId Lease document ID
 * @param {string} propertyId Owning property
 * @param {string} landlordId Owning landlord
 * @param {string} tenantId Former tenant
 * @return {Promise<void>} Resolves after the lease is saved
 */
async function addEndedReportLease(
  leaseId: string,
  propertyId: string,
  landlordId: string,
  tenantId: string
): Promise<void> {
  const now = admin.firestore.Timestamp.now();
  await firestore().collection("leases").doc(leaseId).set({
    propertyId,
    landlordId,
    tenantId,
    unitId: fixture.occupiedUnitId,
    joiningDate: "2020-01-01",
    currentBaseRent: 100_000,
    status: "ended",
    createdAt: now,
    updatedAt: now,
  });
  fixture.leaseIds.push(leaseId);
}

/**
 * Adds a full-bill payment attempt to the emulator.
 * @param {string} rentChargeId Linked bill
 * @param {string} propertyId Owning property
 * @param {string} landlordId Owning landlord
 * @param {string} tenantId Linked tenant
 * @param {string} leaseId Linked lease
 * @param {"pending_verification" | "verified" | "rejected"} status
 * Payment status
 * @param {number} amount Full bill amount in paise
 * @param {string} submittedAt Submission instant
 * @return {Promise<string>} Created payment ID
 */
async function addReportPayment(
  rentChargeId: string,
  propertyId: string,
  landlordId: string,
  tenantId: string,
  leaseId: string,
  status: "pending_verification" | "verified" | "rejected",
  amount: number,
  submittedAt: string
): Promise<string> {
  const id = randomUUID();
  await firestore().collection("payments").doc(id).set({
    rentChargeId,
    leaseId,
    tenantId,
    landlordId,
    propertyId,
    unitId: fixture.occupiedUnitId,
    amountDue: amount,
    totalPaid: amount,
    status,
    submittedAt: admin.firestore.Timestamp.fromDate(new Date(submittedAt)),
  });
  fixture.paymentIds.push(id);
  return id;
}

/**
 * Adds an expense and immutable audit events for reporting tests.
 * @param {string} id Expense document ID
 * @param {string} propertyId Owning property
 * @param {string} landlordId Owning landlord
 * @param {number} amount Effective amount in paise
 * @param {string} date Current effective date
 * @param {"active" | "archived"} status Current expense status
 * @param {Record<string, unknown>[]} auditEvents Audit snapshots to seed
 * @return {Promise<void>} Resolves after all records are written
 */
async function addReportExpense(
  id: string,
  propertyId: string,
  landlordId: string,
  amount: number,
  date: string,
  status: "active" | "archived",
  auditEvents: Record<string, unknown>[]
): Promise<void> {
  const now = admin.firestore.Timestamp.now();
  const expenseRef = firestore().collection("expenses").doc(id);
  const snapshotRecord = (value: unknown): Record<string, unknown> =>
    value !== null && typeof value === "object" && !Array.isArray(value) ?
      value as Record<string, unknown> : {};
  const hasCreation = auditEvents.some((event) =>
    event.eventType === "creation"
  );
  let initialDate = date;
  let initialStatus: "active" | "archived" = status;
  for (const event of [...auditEvents].reverse()) {
    const before = snapshotRecord(event.before);
    if (typeof before.date === "string") initialDate = before.date;
    if (event.eventType === "archive") initialStatus = "active";
    if (event.eventType === "unarchive") initialStatus = "archived";
    if (event.eventType === "creation") {
      const after = snapshotRecord(event.after);
      if (after.status === "active" || after.status === "archived") {
        initialStatus = after.status;
      }
    }
  }
  let current: Record<string, unknown> = {
    propertyId,
    landlordId,
    category: "maintenance",
    amount,
    date: initialDate,
    status: initialStatus,
    createdAt: now,
    updatedAt: now,
    ...(hasCreation ? {version: 0} : {}),
  };
  const persistedEvents: Array<{
    id: string;
    data: Record<string, unknown>;
  }> = [];
  for (let index = 0; index < auditEvents.length; index += 1) {
    const auditEvent = auditEvents[index];
    const eventData = {...auditEvent};
    const eventId =
      `00000000-0000-4000-8000-${String(index + 1).padStart(12, "0")}`;
    delete eventData.documentId;
    const partialBefore = snapshotRecord(eventData.before);
    const partialAfter = snapshotRecord(eventData.after);
    let before: Record<string, unknown> | undefined;
    let after: Record<string, unknown>;
    if (eventData.eventType === "creation") {
      after = {
        ...current,
        ...partialAfter,
        createdAt: now,
        updatedAt: now,
        version: 0,
      };
    } else {
      before = {...current, ...partialBefore};
      const nextVersion = typeof eventData.version === "number" ?
        eventData.version : (typeof before.version === "number" ?
          before.version : 0) + 1;
      after = {
        ...before,
        ...partialAfter,
        ...(eventData.eventType === "archive" ?
          {status: "archived"} :
          eventData.eventType === "unarchive" ?
            {status: "active"} :
            {}),
        updatedAt: now,
        version: nextVersion,
      };
    }
    current = after;
    const storedEvent: Record<string, unknown> = {
      expenseId: id,
      eventType: eventData.eventType,
      actorId: landlordId,
      createdAt: now,
      idempotencyKey: eventId,
      after,
      ...(Object.prototype.hasOwnProperty.call(eventData, "version") ?
        {version: eventData.version} : {}),
      ...("reason" in eventData ? {reason: eventData.reason} : {}),
      ...(before ? {before} : {}),
    };
    persistedEvents.push({id: eventId, data: storedEvent});
  }
  await expenseRef.set(current);
  for (const event of persistedEvents) {
    await expenseRef.collection("auditEvents").doc(event.id).set(event.data);
  }
  fixture.expenseIds.push(id);
}

/**
 * Deletes all documents matching one field value at a time.
 * @param {string} collectionName Firestore collection to clean
 * @param {string} field Query field
 * @param {string[]} values Values to query and delete
 * @return {Promise<void>} Resolves after all matching documents are deleted
 */
async function deleteMatching(
  collectionName: string,
  field: string,
  values: string[]
): Promise<void> {
  const refs: DocumentReference[] = [];
  for (const value of values) {
    const snapshot = await firestore()
      .collection(collectionName)
      .where(field, "==", value)
      .get();
    refs.push(...snapshot.docs.map((doc) => doc.ref));
  }

  for (let offset = 0; offset < refs.length; offset += 400) {
    const batch = firestore().batch();
    refs.slice(offset, offset + 400).forEach((ref) => batch.delete(ref));
    await batch.commit();
  }
}

/**
 * Removes documents and Auth accounts created for the current test.
 * @return {Promise<void>} Resolves after cleanup
 */
async function cleanupFixture(): Promise<void> {
  if (!fixture) return;

  for (const rentChargeId of fixture.rentChargeIds) {
    const adjustments = await firestore()
      .collection("rentCharges")
      .doc(rentChargeId)
      .collection("adjustments")
      .get();
    const batch = firestore().batch();
    adjustments.docs.forEach((doc) => batch.delete(doc.ref));
    if (!adjustments.empty) await batch.commit();
    await firestore().collection("rentCharges").doc(rentChargeId).delete();
  }
  for (const paymentId of fixture.paymentIds) {
    await firestore().collection("payments").doc(paymentId).delete();
  }
  for (const expenseId of fixture.expenseIds) {
    const expenseRef = firestore().collection("expenses").doc(expenseId);
    const auditEvents = await expenseRef.collection("auditEvents").get();
    const batch = firestore().batch();
    auditEvents.docs.forEach((doc) => batch.delete(doc.ref));
    if (!auditEvents.empty) await batch.commit();
    await expenseRef.delete();
  }
  await deleteMatching("joinRequests", "tenantId", fixture.tenantIds);
  await deleteMatching("securityDeposits", "propertyId", fixture.propertyIds);
  await deleteMatching(
    "securityDepositAttempts",
    "propertyId",
    fixture.propertyIds
  );
  await deleteMatching("leases", "tenantId", fixture.tenantIds);
  await deleteMatching("units", "propertyId", fixture.propertyIds);
  await deleteMatching("properties", "landlordId", [
    fixture.landlord.uid,
    fixture.otherLandlord.uid,
  ]);
  for (const uid of fixture.authUids) {
    await firestore().collection("users").doc(uid).delete();
    await auth().deleteUser(uid);
  }
}

beforeAll(() => {
  return import("firebase-admin").then((firebaseAdminModule) => {
    admin = firebaseAdminModule.default;
    if (admin.apps.length) return;
    admin.initializeApp({projectId});
  });
});

beforeEach(async () => {
  const landlord = await createUser("landlord");
  const otherLandlord = await createUser("landlord");
  const tenant = await createUser("tenant");
  const propertyId = `phase3-property-${randomUUID()}`;
  const otherPropertyId = `phase3-property-${randomUUID()}`;
  const vacantUnitId = `phase3-unit-${randomUUID()}`;
  const occupiedUnitId = `phase3-unit-${randomUUID()}`;

  fixture = {
    landlord,
    otherLandlord,
    tenant,
    propertyId,
    otherPropertyId,
    vacantUnitId,
    occupiedUnitId,
    authUids: [landlord.uid, otherLandlord.uid, tenant.uid],
    propertyIds: [propertyId, otherPropertyId],
    tenantIds: [tenant.uid],
    leaseIds: [],
    rentChargeIds: [],
    paymentIds: [],
    expenseIds: [],
  };

  const db = firestore();
  const now = admin.firestore.FieldValue.serverTimestamp();
  await Promise.all([
    db.collection("users").doc(landlord.uid).set({
      uid: landlord.uid,
      role: "landlord",
      fullName: "Phase 3 Landlord",
      activeLeaseId: null,
    }),
    db.collection("users").doc(otherLandlord.uid).set({
      uid: otherLandlord.uid,
      role: "landlord",
      fullName: "Other Phase 3 Landlord",
      activeLeaseId: null,
    }),
    db.collection("users").doc(tenant.uid).set({
      uid: tenant.uid,
      role: "tenant",
      fullName: "Phase 3 Tenant",
      phone: "555-0100",
      email: "phase3@example.test",
      activeLeaseId: null,
    }),
    db.collection("properties").doc(propertyId).set({
      landlordId: landlord.uid,
      name: "Phase 3 Property",
      address: "100 Emulator Lane",
      joinCode: `P3${randomUUID().replace(/-/g, "").slice(0, 6).toUpperCase()}`,
      status: "active",
      createdAt: now,
      updatedAt: now,
    }),
    db.collection("properties").doc(otherPropertyId).set({
      landlordId: otherLandlord.uid,
      name: "Other Phase 3 Property",
      address: "200 Emulator Lane",
      joinCode: `P3${randomUUID().replace(/-/g, "").slice(0, 6).toUpperCase()}`,
      status: "active",
      createdAt: now,
      updatedAt: now,
    }),
    db.collection("units").doc(vacantUnitId).set({
      propertyId,
      landlordId: landlord.uid,
      roomNumber: "302",
      baseRent: 125000,
      status: "vacant",
      currentLeaseId: null,
      createdAt: now,
      updatedAt: now,
    }),
    db.collection("units").doc(occupiedUnitId).set({
      propertyId,
      landlordId: landlord.uid,
      roomNumber: "303",
      baseRent: 130000,
      status: "occupied",
      currentLeaseId: "existing-lease",
      createdAt: now,
      updatedAt: now,
    }),
  ]);
});

afterEach(async () => {
  await cleanupFixture();
});

afterAll(async () => {
  await admin.app().delete();
});

describe("resolveJoinCode emulator integration", () => {
  it(
    "resolves an active property for a tenant without exposing private fields",
    async () => {
      const property = await firestore()
        .collection("properties")
        .doc(fixture.propertyId)
        .get();
      const response = await callFunction("resolveJoinCode", fixture.tenant, {
        joinCode: property.data()?.joinCode.toLowerCase(),
      }
      );

      expect(response.error).toBeUndefined();
      expect(response.result).toEqual({
        propertyId: fixture.propertyId,
        name: "Phase 3 Property",
        address: "100 Emulator Lane",
      });
    });

  it("rejects an invalid code", async () => {
    const response = await callFunction("resolveJoinCode", fixture.tenant, {
      joinCode: "NO-MATCH",
    });

    expect(response.error?.status).toBe("NOT_FOUND");
  });

  it("rejects a landlord caller", async () => {
    const response = await callFunction(
      "resolveJoinCode",
      fixture.landlord,
      {joinCode: "NO-MATCH"}
    );

    expect(response.error?.status).toBe("PERMISSION_DENIED");
  });
});

describe("createJoinRequest emulator integration", () => {
  it(
    "creates a valid request with server-derived landlord and property data",
    async () => {
      const response = await callFunction(
        "createJoinRequest",
        fixture.tenant,
        {propertyId: fixture.propertyId, message: "Interested in room"}
      );

      expect(response.error).toBeUndefined();
      expect(response.result?.success).toBe(true);
      const request = await firestore()
        .collection("joinRequests")
        .doc(response.result?.joinRequestId as string)
        .get();
      expect(request.data()).toMatchObject({
        tenantId: fixture.tenant.uid,
        landlordId: fixture.landlord.uid,
        propertyId: fixture.propertyId,
        propertyName: "Phase 3 Property",
        status: "pending",
        message: "Interested in room",
      }
      );
    });

  it("stores validated rental application details", async () => {
    const response = await callFunction(
      "createJoinRequest",
      fixture.tenant,
      {
        propertyId: fixture.propertyId,
        message: "I would like to move in next month.",
        applicationDetails: {
          fullName: "Phase 3 Applicant",
          phoneNumber: "9876543210",
          peopleStaying: "2",
          expectedMoveInDate: "2027-01-01",
          occupation: "student",
          organizationName: "Example University",
        },
      }
    );

    expect(response.error).toBeUndefined();
    const request = await firestore()
      .collection("joinRequests")
      .doc(response.result?.joinRequestId as string)
      .get();
    expect(request.data()).toMatchObject({
      tenantName: "Phase 3 Applicant",
      tenantPhone: "9876543210",
      message: "I would like to move in next month.",
      applicationDetails: {
        peopleStaying: "2",
        expectedMoveInDate: "2027-01-01",
        occupation: "student",
        organizationName: "Example University",
      },
    });
  });

  it("rejects malformed rental application details", async () => {
    const response = await callFunction(
      "createJoinRequest",
      fixture.tenant,
      {
        propertyId: fixture.propertyId,
        applicationDetails: {
          fullName: "Applicant",
          phoneNumber: "123",
          peopleStaying: "2",
          expectedMoveInDate: "2027-02-31",
          occupation: "student",
          organizationName: "",
        },
      }
    );

    expect(response.error?.status).toBe("INVALID_ARGUMENT");
  });

  it(
    "returns the existing request for a duplicate pending application",
    async () => {
      const first = await callFunction(
        "createJoinRequest",
        fixture.tenant,
        {propertyId: fixture.propertyId}
      );
      const second = await callFunction(
        "createJoinRequest",
        fixture.tenant,
        {
          propertyId: fixture.propertyId,
          applicationDetails: {
            fullName: "Updated Applicant",
            phoneNumber: "9876543210",
            peopleStaying: "3",
            expectedMoveInDate: "2027-01-01",
            occupation: "working_professional",
            organizationName: "Example Company",
          },
        }
      );

      expect(first.error).toBeUndefined();
      expect(second.error).toBeUndefined();
      expect(second.result?.joinRequestId).toBe(first.result?.joinRequestId);
      const updatedRequest = await firestore()
        .collection("joinRequests")
        .doc(first.result?.joinRequestId as string)
        .get();
      expect(updatedRequest.data()).toMatchObject({
        tenantName: "Updated Applicant",
        tenantPhone: "9876543210",
        applicationDetails: {
          peopleStaying: "3",
          expectedMoveInDate: "2027-01-01",
          occupation: "working_professional",
          organizationName: "Example Company",
        },
      });
      const requests = await firestore()
        .collection("joinRequests")
        .where("tenantId", "==", fixture.tenant.uid)
        .where("propertyId", "==", fixture.propertyId)
        .where("status", "==", "pending")
        .get();
      expect(requests.size).toBe(1);
    }
  );

  it("rejects a tenant with an active lease", async () => {
    await firestore().collection("users").doc(fixture.tenant.uid).update({
      activeLeaseId: "existing-lease",
    });

    const response = await callFunction(
      "createJoinRequest",
      fixture.tenant,
      {propertyId: fixture.propertyId}
    );

    expect(response.error?.status).toBe("FAILED_PRECONDITION");
  });

  it("rejects a landlord caller", async () => {
    const response = await callFunction(
      "createJoinRequest",
      fixture.landlord,
      {propertyId: fixture.propertyId}
    );

    expect(response.error?.status).toBe("PERMISSION_DENIED");
  });
});

describe(
  "getPendingRequestAvailability emulator integration",
  () => {
    it(
      "reports when a pending request has vacant units",
      async () => {
        await addJoinRequest(
          fixture.tenant.uid,
          fixture.propertyId,
          fixture.landlord.uid,
          "Phase 3 Property"
        );

        const response = await callFunction(
          "getPendingRequestAvailability",
          fixture.tenant,
          {propertyId: fixture.propertyId}
        );

        expect(response.error).toBeUndefined();
        expect(response.result?.hasVacantUnits).toBe(true);
      }
    );

    it(
      "reports when every unit for a pending request is occupied",
      async () => {
        await addJoinRequest(
          fixture.tenant.uid,
          fixture.propertyId,
          fixture.landlord.uid,
          "Phase 3 Property"
        );
        await firestore().collection("units")
          .doc(fixture.vacantUnitId).update({
            status: "occupied",
          });

        const response = await callFunction(
          "getPendingRequestAvailability",
          fixture.tenant,
          {propertyId: fixture.propertyId}
        );

        expect(response.error).toBeUndefined();
        expect(response.result?.hasVacantUnits).toBe(false);
      }
    );

    it(
      "does not disclose availability without a pending request",
      async () => {
        const response = await callFunction(
          "getPendingRequestAvailability",
          fixture.tenant,
          {propertyId: fixture.propertyId}
        );

        expect(response.error?.status).toBe("FAILED_PRECONDITION");
      }
    );

    it("rejects a landlord caller", async () => {
      const response = await callFunction(
        "getPendingRequestAvailability",
        fixture.landlord,
        {propertyId: fixture.propertyId}
      );

      expect(response.error?.status).toBe("PERMISSION_DENIED");
    });
  }
);

describe("endLease emulator integration", () => {
  it(
    "preserves the lease and atomically releases tenant and unit",
    async () => {
      const leaseId = await seedActiveLease();
      const endDate = "2026-02-01";
      const endReason = "Tenant moved out";

      const response = await callFunction(
        "endLease",
        fixture.landlord,
        {leaseId, endDate, endReason}
      );

      expect(response.error).toBeUndefined();
      expect(response.result).toMatchObject({
        success: true,
        leaseId,
        status: "ended",
      });

      const [lease, unit, tenant] = await Promise.all([
        firestore().collection("leases").doc(leaseId).get(),
        firestore().collection("units").doc(fixture.vacantUnitId).get(),
        firestore().collection("users").doc(fixture.tenant.uid).get(),
      ]);

      expect(lease.exists).toBe(true);
      expect(lease.data()).toMatchObject({
        status: "ended",
        endDate,
        endReason,
        endedBy: fixture.landlord.uid,
      });
      expect(unit.data()).toMatchObject({
        status: "vacant",
        currentLeaseId: null,
      });
      expect(tenant.data()?.activeLeaseId).toBeNull();
    }
  );

  it(
    "rejects a tenant without changing lease, unit, or tenant",
    async () => {
      const leaseId = await seedActiveLease();
      const refs = [
        firestore().collection("leases").doc(leaseId),
        firestore().collection("units").doc(fixture.vacantUnitId),
        firestore().collection("users").doc(fixture.tenant.uid),
      ];
      const before = await Promise.all(refs.map((ref) => ref.get()));

      const response = await callFunction(
        "endLease",
        fixture.tenant,
        {leaseId, endDate: "2026-02-01", endReason: "Unauthorized"}
      );

      expect(response.error?.status).toBe("PERMISSION_DENIED");
      const after = await Promise.all(refs.map((ref) => ref.get()));
      after.forEach((snapshot, index) => {
        expect(snapshot.data()).toEqual(before[index].data());
      });
    }
  );

  it(
    "rejects an unauthenticated caller without changing lease, unit, or tenant",
    async () => {
      const leaseId = await seedActiveLease();
      const refs = [
        firestore().collection("leases").doc(leaseId),
        firestore().collection("units").doc(fixture.vacantUnitId),
        firestore().collection("users").doc(fixture.tenant.uid),
      ];
      const before = await Promise.all(refs.map((ref) => ref.get()));

      const response = await callUnauthenticatedFunction(
        "endLease",
        {leaseId, endDate: "2026-02-01", endReason: "Unauthenticated"}
      );

      expect(response.error?.status).toBe("UNAUTHENTICATED");
      const after = await Promise.all(refs.map((ref) => ref.get()));
      after.forEach((snapshot, index) => {
        expect(snapshot.data()).toEqual(before[index].data());
      });
    }
  );

  it(
    "keeps the ended lease while the tenant receives a distinct new lease",
    async () => {
      const endedLeaseId = await seedActiveLease();
      const endDate = "2026-02-01";
      const endReason = "Tenant moved out";

      const termination = await callFunction(
        "endLease",
        fixture.landlord,
        {leaseId: endedLeaseId, endDate, endReason}
      );
      expect(termination.error).toBeUndefined();
      const endedLeaseBeforeRelet = await firestore()
        .collection("leases")
        .doc(endedLeaseId)
        .get();
      const endedLeaseData = endedLeaseBeforeRelet.data();

      const requestId = await addJoinRequest(
        fixture.tenant.uid,
        fixture.propertyId,
        fixture.landlord.uid,
        "Phase 3 Property"
      );
      const acceptance = await callFunction(
        "acceptJoinRequest",
        fixture.landlord,
        {joinRequestId: requestId, unitId: fixture.vacantUnitId}
      );

      expect(acceptance.error).toBeUndefined();
      const newLeaseId = acceptance.result?.leaseId as string;
      expect(newLeaseId).toBeTruthy();
      expect(newLeaseId).not.toBe(endedLeaseId);

      const [endedLeaseAfterRelet, newLease, tenantLeases] = await Promise.all([
        firestore().collection("leases").doc(endedLeaseId).get(),
        firestore().collection("leases").doc(newLeaseId).get(),
        firestore().collection("leases")
          .where("tenantId", "==", fixture.tenant.uid)
          .get(),
      ]);

      expect(endedLeaseAfterRelet.exists).toBe(true);
      expect(endedLeaseAfterRelet.data()).toEqual(endedLeaseData);
      expect(endedLeaseAfterRelet.data()).toMatchObject({
        status: "ended",
        endDate,
        endReason,
        endedBy: fixture.landlord.uid,
      });
      expect(newLease.exists).toBe(true);
      expect(newLease.data()).toMatchObject({
        tenantId: fixture.tenant.uid,
        status: "active",
        unitId: fixture.vacantUnitId,
      });
      expect(tenantLeases.docs.map((doc) => doc.id)).toEqual(
        expect.arrayContaining([endedLeaseId, newLeaseId])
      );
      expect(tenantLeases.size).toBe(2);
    }
  );
});

describe("acceptJoinRequest emulator integration", () => {
  it(
    "prepares deposit proof uploads against the Functions emulator route",
    async () => {
      await firestore().collection("units")
        .doc(fixture.vacantUnitId).update({
          securityDepositRequiredPaise: 25_000,
        });
      await firestore()
        .collection("properties")
        .doc(fixture.propertyId)
        .update({
          upiId: "rently@okaxis",
          upiDisplayName: "Phase 3 Landlord",
          upiQrImageUrl: "https://example.test/property-qr.png",
        });
      const requestId = await addJoinRequest(
        fixture.tenant.uid,
        fixture.propertyId,
        fixture.landlord.uid,
        "Phase 3 Property"
      );
      const accepted = await callFunction(
        "acceptJoinRequest",
        fixture.landlord,
        {
          joinRequestId: requestId,
          unitId: fixture.vacantUnitId,
        }
      );
      expect(accepted.error).toBeUndefined();

      const response = await callFunction(
        "prepareSecurityDepositProofUpload",
        fixture.tenant,
        {
          leaseId: accepted.result?.leaseId,
          idempotencyKey: randomUUID(),
          recipientNameConfirmed: true,
          format: "png",
          bytes: 100,
        }
      );

      expect(response.error).toBeUndefined();
      const uploadUrl = new URL(response.result?.uploadUrl as string);
      expect(uploadUrl.origin).toBe(
        `http://127.0.0.1:${functionsEmulatorPort}`
      );
      expect(uploadUrl.pathname).toBe(
        `/${projectId}/us-central1/uploadPaymentProof`
      );
    }
  );

  it(
    "creates an active lease, occupies the unit, links the tenant, " +
      "and rejects requests",
    async () => {
      await firestore().collection("units")
        .doc(fixture.vacantUnitId).update({
          securityDepositRequiredPaise: 25_000,
        });
      const requestId = await addJoinRequest(
        fixture.tenant.uid,
        fixture.propertyId,
        fixture.landlord.uid,
        "Phase 3 Property"
      );
      const otherRequestId = await addJoinRequest(
        fixture.tenant.uid,
        fixture.otherPropertyId,
        fixture.otherLandlord.uid,
        "Other Phase 3 Property"
      );

      const response = await callFunction(
        "acceptJoinRequest",
        fixture.landlord,
        {
          joinRequestId: requestId,
          unitId: fixture.vacantUnitId,
        }
      );

      expect(response.error).toBeUndefined();
      expect(response.result?.success).toBe(true);
      expect(response.result?.autoRejectedCount).toBe(1);

      const leaseId = response.result?.leaseId as string;
      const [
        lease,
        deposit,
        unit,
        tenant,
        acceptedRequest,
        rejectedRequest,
      ] =
      await Promise.all([
        firestore().collection("leases").doc(leaseId).get(),
        firestore().collection("securityDeposits").doc(leaseId).get(),
        firestore().collection("units").doc(fixture.vacantUnitId).get(),
        firestore().collection("users").doc(fixture.tenant.uid).get(),
        firestore().collection("joinRequests").doc(requestId).get(),
        firestore().collection("joinRequests").doc(otherRequestId).get(),
      ]);

      expect(lease.data()).toMatchObject({
        tenantId: fixture.tenant.uid,
        landlordId: fixture.landlord.uid,
        propertyId: fixture.propertyId,
        unitId: fixture.vacantUnitId,
        roomNumber: "302",
        joiningDate: expect.any(String),
        currentBaseRent: 125000,
        status: "active",
      }
      );
      expect(unit.data()).toMatchObject({
        status: "occupied",
        currentLeaseId: leaseId,
      });
      expect(deposit.data()).toMatchObject({
        leaseId,
        tenantId: fixture.tenant.uid,
        landlordId: fixture.landlord.uid,
        amountRequiredPaise: 25_000,
        amountVerifiedPaise: 0,
        status: "unpaid",
      });
      expect(tenant.data()?.activeLeaseId).toBe(leaseId);
      expect(acceptedRequest.data()?.status).toBe("accepted");
      expect(rejectedRequest.data()).toMatchObject({
        status: "rejected",
        autoRejected: true,
      });
      expect(rejectedRequest.data()?.respondedBy).toBeUndefined();
    });

  it("rejects a landlord who does not own the request", async () => {
    const requestId = await addJoinRequest(
      fixture.tenant.uid,
      fixture.propertyId,
      fixture.landlord.uid,
      "Phase 3 Property"
    );

    const response = await callFunction(
      "acceptJoinRequest",
      fixture.otherLandlord,
      {
        joinRequestId: requestId,
        unitId: fixture.vacantUnitId,
      }
    );

    expect(response.error?.status).toBe("PERMISSION_DENIED");
  });

  it("rejects assignment to an occupied unit", async () => {
    const requestId = await addJoinRequest(
      fixture.tenant.uid,
      fixture.propertyId,
      fixture.landlord.uid,
      "Phase 3 Property"
    );

    const response = await callFunction(
      "acceptJoinRequest",
      fixture.landlord,
      {
        joinRequestId: requestId,
        unitId: fixture.occupiedUnitId,
      }
    );

    expect(response.error?.status).toBe("FAILED_PRECONDITION");
  });

  it("rejects a tenant caller", async () => {
    const requestId = await addJoinRequest(
      fixture.tenant.uid,
      fixture.propertyId,
      fixture.landlord.uid,
      "Phase 3 Property"
    );

    const response = await callFunction(
      "acceptJoinRequest",
      fixture.tenant,
      {
        joinRequestId: requestId,
        unitId: fixture.vacantUnitId,
      }
    );

    expect(response.error?.status).toBe("PERMISSION_DENIED");
  });

  it(
    "keeps the third of three requests pending until a unit becomes vacant",
    async () => {
      const secondTenant = await createUser("tenant");
      const thirdTenant = await createUser("tenant");
      fixture.authUids.push(secondTenant.uid, thirdTenant.uid);
      fixture.tenantIds.push(secondTenant.uid, thirdTenant.uid);
      await Promise.all([
        createTenantProfile(secondTenant),
        createTenantProfile(thirdTenant),
        firestore().collection("units").doc(fixture.occupiedUnitId).update({
          status: "vacant",
          currentLeaseId: null,
        }),
      ]);

      const [firstRequestId, secondRequestId, thirdRequestId] =
        await Promise.all([
          addJoinRequest(
            fixture.tenant.uid,
            fixture.propertyId,
            fixture.landlord.uid,
            "Phase 3 Property"
          ),
          addJoinRequest(
            secondTenant.uid,
            fixture.propertyId,
            fixture.landlord.uid,
            "Phase 3 Property"
          ),
          addJoinRequest(
            thirdTenant.uid,
            fixture.propertyId,
            fixture.landlord.uid,
            "Phase 3 Property"
          ),
        ]);

      const firstAcceptance = await callFunction(
        "acceptJoinRequest",
        fixture.landlord,
        {
          joinRequestId: firstRequestId,
          unitId: fixture.vacantUnitId,
          joiningDate: "2026-01-17",
        }
      );
      const secondAcceptance = await callFunction(
        "acceptJoinRequest",
        fixture.landlord,
        {
          joinRequestId: secondRequestId,
          unitId: fixture.occupiedUnitId,
        }
      );

      expect(firstAcceptance.error).toBeUndefined();
      expect(secondAcceptance.error).toBeUndefined();
      const firstLease = await firestore()
        .collection("leases")
        .doc(firstAcceptance.result?.leaseId as string)
        .get();
      expect(firstLease.data()).toMatchObject({
        joiningDate: "2026-01-17",
        rentDueDay: 17,
      });

      const unavailableAttempt = await callFunction(
        "acceptJoinRequest",
        fixture.landlord,
        {
          joinRequestId: thirdRequestId,
          unitId: fixture.vacantUnitId,
        }
      );
      expect(unavailableAttempt.error?.status).toBe("FAILED_PRECONDITION");
      let thirdRequest = await firestore()
        .collection("joinRequests")
        .doc(thirdRequestId)
        .get();
      expect(thirdRequest.data()?.status).toBe("pending");

      const noAvailability = await callFunction(
        "getPendingRequestAvailability",
        thirdTenant,
        {propertyId: fixture.propertyId}
      );
      expect(noAvailability.error).toBeUndefined();
      expect(noAvailability.result?.hasVacantUnits).toBe(false);

      const releasedLease = await callFunction(
        "endLease",
        fixture.landlord,
        {
          leaseId: firstAcceptance.result?.leaseId,
          endDate: new Date().toISOString().slice(0, 10),
        }
      );
      expect(releasedLease.error).toBeUndefined();

      const availabilityAfterMoveOut = await callFunction(
        "getPendingRequestAvailability",
        thirdTenant,
        {propertyId: fixture.propertyId}
      );
      expect(availabilityAfterMoveOut.error).toBeUndefined();
      expect(availabilityAfterMoveOut.result?.hasVacantUnits).toBe(true);

      const finalAcceptance = await callFunction(
        "acceptJoinRequest",
        fixture.landlord,
        {
          joinRequestId: thirdRequestId,
          unitId: fixture.vacantUnitId,
        }
      );
      expect(finalAcceptance.error).toBeUndefined();
      expect(finalAcceptance.result?.success).toBe(true);

      thirdRequest = await firestore()
        .collection("joinRequests")
        .doc(thirdRequestId)
        .get();
      const assignedUnit = await firestore()
        .collection("units")
        .doc(fixture.vacantUnitId)
        .get();
      expect(thirdRequest.data()?.status).toBe("accepted");
      expect(assignedUnit.data()?.status).toBe("occupied");
      expect(assignedUnit.data()?.currentLeaseId).toBe(
        finalAcceptance.result?.leaseId
      );
      const thirdTenantProfile = await firestore()
        .collection("users")
        .doc(thirdTenant.uid)
        .get();
      expect(thirdTenantProfile.data()?.activeLeaseId).toBe(
        finalAcceptance.result?.leaseId
      );

      const availabilityAfterAcceptance = await callFunction(
        "getPendingRequestAvailability",
        thirdTenant,
        {propertyId: fixture.propertyId}
      );
      expect(availabilityAfterAcceptance.error?.status)
        .toBe("FAILED_PRECONDITION");
    }
  );
});

describe("rent-charge draft save emulator integration", () => {
  const lineItems = [
    {type: "rent", label: "Rent", amount: 125000},
    {type: "electricity", label: "Electricity", amount: 12345},
  ];

  it(
    "creates a valid draft and increments a legacy property revision",
    async () => {
      const leaseId = await createBillingLease();
      const response = await callSaveRentChargeDraft(
        fixture.landlord,
        leaseId,
        lineItems,
      );
      const rentChargeId = `${leaseId}_2026-11`;
      const [bill, property] = await Promise.all([
        firestore().collection("rentCharges").doc(rentChargeId).get(),
        firestore().collection("properties").doc(fixture.propertyId).get(),
      ]);

      expect(response.error).toBeUndefined();
      expect(response.result).toMatchObject({
        success: true,
        rentChargeId,
        total: 137345,
      });
      expect(bill.data()).toMatchObject({
        status: "draft",
        leaseId,
        landlordId: fixture.landlord.uid,
        tenantId: fixture.tenant.uid,
        propertyId: fixture.propertyId,
        unitId: fixture.occupiedUnitId,
        billingMonth: "2026-11",
        lineItems,
        subtotal: 137345,
        total: 137345,
        lateFineTotal: 0,
        adjustmentTotal: 0,
        dueDate: "2026-11-10",
      });
      expect(property.get("financialRevision")).toBe(1);
    },
  );

  it(
    "edits a draft with the expected version and increments revision",
    async () => {
      const leaseId = await createBillingLease();
      const created = await callSaveRentChargeDraft(
        fixture.landlord,
        leaseId,
        lineItems,
      );
      expect(created.error).toBeUndefined();
      const rentChargeId = `${leaseId}_2026-11`;
      const existing = await firestore()
        .collection("rentCharges")
        .doc(rentChargeId)
        .get();
      const expectedUpdatedAt = existing.get("updatedAt") as FirestoreTimestamp;
      const editedLineItems = [
        {type: "rent", label: "Rent", amount: 126000},
      ];

      const edited = await callSaveRentChargeDraft(
        fixture.landlord,
        leaseId,
        editedLineItems,
        "2026-11",
        expectedUpdatedAt,
      );
      const [bill, property] = await Promise.all([
        firestore().collection("rentCharges").doc(rentChargeId).get(),
        firestore().collection("properties").doc(fixture.propertyId).get(),
      ]);

      expect(edited.error).toBeUndefined();
      expect(bill.data()).toMatchObject({
        lineItems: editedLineItems,
        subtotal: 126000,
        total: 126000,
      });
      expect(property.get("financialRevision")).toBe(2);
    },
  );

  it.each([
    ["unsupported category", [{type: "tax", label: "Tax", amount: 100}]],
    ["empty label", [{type: "rent", label: "  ", amount: 100}]],
    ["negative amount", [{type: "rent", label: "Rent", amount: -1}]],
    ["fractional amount", [{type: "rent", label: "Rent", amount: 1.5}]],
    ["missing required field", [{type: "rent", amount: 100}]],
    ["extra item field", [{
      type: "rent",
      label: "Rent",
      amount: 100,
      extra: true,
    }]],
    ["missing rent item", [{type: "other", label: "Other", amount: 100}]],
    ["duplicate rent items", [
      {type: "rent", label: "Rent", amount: 100},
      {type: "rent", label: "Second rent", amount: 100},
    ]],
  ])("rejects draft line items with %s", async (_description, invalidItems) => {
    const leaseId = await createBillingLease();
    const response = await callSaveRentChargeDraft(
      fixture.landlord,
      leaseId,
      invalidItems,
    );

    expect(response.error?.status).toBe("INVALID_ARGUMENT");
    const bill = await firestore().collection("rentCharges")
      .doc(`${leaseId}_2026-11`).get();
    expect(bill.exists).toBe(false);
    expect(await propertyFinancialRevision(fixture.propertyId)).toBe(0);
  });

  it("rejects more than ten line items", async () => {
    const leaseId = await createBillingLease();
    const tooManyItems = [
      {type: "rent", label: "Rent", amount: 100},
      ...Array.from({length: 10}, (_, index) => ({
        type: "other",
        label: `Other ${index + 1}`,
        amount: 1,
      })),
    ];

    const response = await callSaveRentChargeDraft(
      fixture.landlord,
      leaseId,
      tooManyItems,
    );

    expect(response.error?.status).toBe("INVALID_ARGUMENT");
    expect(await propertyFinancialRevision(fixture.propertyId)).toBe(0);
  });

  it("denies another landlord from saving the lease draft", async () => {
    const leaseId = await createBillingLease();
    const response = await callSaveRentChargeDraft(
      fixture.otherLandlord,
      leaseId,
      lineItems,
    );

    expect(response.error?.status).toBe("PERMISSION_DENIED");
    expect(await propertyFinancialRevision(fixture.propertyId)).toBe(0);
  });

  it("denies tenants from saving drafts", async () => {
    const leaseId = await createBillingLease();
    const response = await callSaveRentChargeDraft(
      fixture.tenant,
      leaseId,
      lineItems,
    );

    expect(response.error?.status).toBe("PERMISSION_DENIED");
  });

  it(
    "rejects a lease whose property relationship is owned by someone else",
    async () => {
      const leaseId = await createBillingLease();
      await firestore().collection("leases").doc(leaseId).update({
        propertyId: fixture.otherPropertyId,
      });

      const response = await callSaveRentChargeDraft(
        fixture.landlord,
        leaseId,
        lineItems,
      );

      expect(response.error?.status).toBe("PERMISSION_DENIED");
      expect(await propertyFinancialRevision(fixture.propertyId)).toBe(0);
      expect(await propertyFinancialRevision(fixture.otherPropertyId)).toBe(0);
    },
  );

  it("rejects a vacant unit and an ended lease", async () => {
    const vacantLeaseId = await createBillingLease();
    await firestore().collection("leases").doc(vacantLeaseId).update({
      unitId: fixture.vacantUnitId,
    });
    const vacantUnitResponse = await callSaveRentChargeDraft(
      fixture.landlord,
      vacantLeaseId,
      lineItems,
    );

    const endedLeaseId = await createBillingLease();
    await firestore().collection("leases").doc(endedLeaseId).update({
      status: "ended",
    });
    const endedLeaseResponse = await callSaveRentChargeDraft(
      fixture.landlord,
      endedLeaseId,
      lineItems,
    );

    expect(vacantUnitResponse.error?.status).toBe("FAILED_PRECONDITION");
    expect(endedLeaseResponse.error?.status).toBe("FAILED_PRECONDITION");
    expect(await propertyFinancialRevision(fixture.propertyId)).toBe(0);
  });

  it(
    "rejects stale expectedUpdatedAt without changing the draft or revision",
    async () => {
      const leaseId = await createBillingLease();
      const first = await callSaveRentChargeDraft(
        fixture.landlord,
        leaseId,
        lineItems,
      );
      expect(first.error).toBeUndefined();
      const rentChargeId = `${leaseId}_2026-11`;
      const before = await firestore()
        .collection("rentCharges")
        .doc(rentChargeId)
        .get();

      const stale = await callSaveRentChargeDraft(
        fixture.landlord,
        leaseId,
        [{type: "rent", label: "Rent", amount: 126000}],
        "2026-11",
        admin.firestore.Timestamp.fromMillis(1),
      );
      const after = await firestore()
        .collection("rentCharges")
        .doc(rentChargeId)
        .get();

      expect(stale.error?.status).toBe("FAILED_PRECONDITION");
      expect(stale.error?.message).toContain("changed since it was opened");
      expect(after.data()).toEqual(before.data());
      expect(await propertyFinancialRevision(fixture.propertyId)).toBe(1);
    },
  );

  it("treats an identical create retry as a no-op", async () => {
    const leaseId = await createBillingLease();
    const first = await callSaveRentChargeDraft(
      fixture.landlord,
      leaseId,
      lineItems,
    );
    const retry = await callSaveRentChargeDraft(
      fixture.landlord,
      leaseId,
      lineItems,
    );

    expect(first.error).toBeUndefined();
    expect(retry.error).toBeUndefined();
    expect(retry.result?.idempotent).toBe(true);
    expect(await propertyFinancialRevision(fixture.propertyId)).toBe(1);
  });

  it(
    "rejects malformed property revisions without writing a draft",
    async () => {
      const leaseId = await createBillingLease();
      await firestore()
        .collection("properties")
        .doc(fixture.propertyId)
        .update({financialRevision: "invalid"});

      const response = await callSaveRentChargeDraft(
        fixture.landlord,
        leaseId,
        lineItems,
      );

      expect(response.error?.status).toBe("FAILED_PRECONDITION");
      expect(response.error?.message).toContain("invalid financial revision");
      const bill = await firestore().collection("rentCharges")
        .doc(`${leaseId}_2026-11`).get();
      expect(bill.exists).toBe(false);
    },
  );
});

describe("monthly rent-charge emulator integration", () => {
  it("uses the joining-date day for legacy leases and permits landlord updates", async () => {
    const leaseId = await createBillingLease();
    const initialDraft = await callSaveRentChargeDraft(
      fixture.landlord,
      leaseId,
      [{type: "rent", label: "Rent", amount: 125000}],
    );
    expect(initialDraft.error).toBeUndefined();
    expect(
      (await firestore().collection("rentCharges")
        .doc(`${leaseId}_2026-11`).get()).get("dueDate"),
    ).toBe("2026-11-10");

    const updated = await callFunction(
      "updateLeaseRentDueDay",
      fixture.landlord,
      {leaseId, rentDueDay: 31},
    );
    expect(updated.error).toBeUndefined();
    expect(updated.result).toMatchObject({success: true, rentDueDay: 31});

    const landlordDraft = await callSaveRentChargeDraft(
      fixture.landlord,
      leaseId,
      [{type: "rent", label: "Rent", amount: 125000}],
      "2026-12",
    );
    expect(landlordDraft.error).toBeUndefined();
    expect(
      (await firestore().collection("rentCharges")
        .doc(`${leaseId}_2026-12`).get()).get("dueDate"),
    ).toBe("2026-12-31");

    const invalidDay = await callFunction(
      "updateLeaseRentDueDay",
      fixture.landlord,
      {leaseId, rentDueDay: 32},
    );
    const otherLandlord = await callFunction(
      "updateLeaseRentDueDay",
      fixture.otherLandlord,
      {leaseId, rentDueDay: 20},
    );
    expect(invalidDay.error?.status).toBe("INVALID_ARGUMENT");
    expect(otherLandlord.error?.status).toBe("PERMISSION_DENIED");
    expect(
      (await firestore().collection("leases").doc(leaseId).get())
        .get("rentDueDay"),
    ).toBe(31);
  });

  it("recalculates an unfinalized draft from the current lease due day", async () => {
    const leaseId = await createBillingLease();
    const rentChargeId = await addRentChargeDraft(leaseId);
    const changed = await callFunction(
      "updateLeaseRentDueDay",
      fixture.landlord,
      {leaseId, rentDueDay: 15},
    );
    expect(changed.error).toBeUndefined();

    const finalized = await callFunction(
      "finalizeRentCharge",
      fixture.landlord,
      {rentChargeId},
    );
    expect(finalized.error).toBeUndefined();
    expect(finalized.result?.dueDate).toBe("2026-11-15");
    expect(
      (await firestore().collection("rentCharges").doc(rentChargeId).get())
        .get("dueDate"),
    ).toBe("2026-11-15");
  });

  it(
    "finalizes a bill using integer paise and the lease due day",
    async () => {
      const leaseId = await createBillingLease();
      const rentChargeId = await addRentChargeDraft(leaseId);

      const response = await callFunction(
        "finalizeRentCharge",
        fixture.landlord,
        {rentChargeId}
      );

      expect(response.error).toBeUndefined();
      expect(response.result).toMatchObject({
        success: true,
        rentChargeId,
        dueDate: "2026-11-10",
        total: 142595,
      });

      const finalized = await firestore()
        .collection("rentCharges")
        .doc(rentChargeId)
        .get();
      expect(finalized.data()).toMatchObject({
        status: "overdue",
        subtotal: 142595,
        total: 142595,
        dueDate: "2026-11-10",
        finalizedBy: fixture.landlord.uid,
        lineItems: [
          {type: "rent", amount: 125000},
          {type: "electricity", amount: 12345},
          {type: "maintenance", amount: 5000},
          {type: "other", amount: 250},
        ],
      });
      expect(finalized.data()?.finalizedAt).toBeInstanceOf(
        admin.firestore.Timestamp
      );
      expect(await propertyFinancialRevision(fixture.propertyId)).toBe(1);
    }
  );

  it(
    "rejects tenant and unauthenticated callers without changing the draft",
    async () => {
      const leaseId = await createBillingLease();
      const rentChargeId = await addRentChargeDraft(leaseId);

      const tenantResponse = await callFunction(
        "finalizeRentCharge",
        fixture.tenant,
        {rentChargeId}
      );
      const unauthenticatedResponse = await callUnauthenticatedFunction(
        "finalizeRentCharge",
        {rentChargeId}
      );

      expect(tenantResponse.error?.status).toBe("PERMISSION_DENIED");
      expect(unauthenticatedResponse.error?.status).toBe("UNAUTHENTICATED");
      expect(
        (await firestore().collection("rentCharges").doc(rentChargeId).get())
          .data()?.status
      ).toBe("draft");
    }
  );

  it(
    "rejects a landlord who does not own the bill",
    async () => {
      const leaseId = await createBillingLease();
      const rentChargeId = await addRentChargeDraft(leaseId);

      const response = await callFunction(
        "finalizeRentCharge",
        fixture.otherLandlord,
        {rentChargeId}
      );

      expect(response.error?.status).toBe("PERMISSION_DENIED");
      expect(
        (await firestore().collection("rentCharges").doc(rentChargeId).get())
          .data()?.status
      ).toBe("draft");
    }
  );

  it(
    "rejects malformed billing months and missing referenced leases",
    async () => {
      const leaseId = await createBillingLease();
      const invalidMonthId = await addRentChargeDraft(leaseId, {
        billingMonth: "2026-13",
      });
      const invalidMonthResponse = await callFunction(
        "finalizeRentCharge",
        fixture.landlord,
        {rentChargeId: invalidMonthId}
      );

      expect(invalidMonthResponse.error?.status).toBe("INVALID_ARGUMENT");

      const missingLeaseId = await addRentChargeDraft(
        `missing-lease-${randomUUID()}`
      );
      const missingLeaseResponse = await callFunction(
        "finalizeRentCharge",
        fixture.landlord,
        {rentChargeId: missingLeaseId}
      );

      expect(missingLeaseResponse.error?.status).toBe("NOT_FOUND");
      expect(
        (await firestore().collection("rentCharges").doc(invalidMonthId).get())
          .data()?.status
      ).toBe("draft");
      expect(
        (await firestore().collection("rentCharges").doc(missingLeaseId).get())
          .data()?.status
      ).toBe("draft");
    }
  );

  it.each(["tenantId", "propertyId", "unitId"])(
    "rejects a draft with a mismatched %s reference",
    async (field) => {
      const leaseId = await createBillingLease();
      const value = field === "tenantId" ?
        fixture.otherLandlord.uid :
        field === "propertyId" ?
          fixture.otherPropertyId :
          fixture.vacantUnitId;
      const rentChargeId = await addRentChargeDraft(
        leaseId,
        {[field]: value}
      );

      const response = await callFunction(
        "finalizeRentCharge",
        fixture.landlord,
        {rentChargeId}
      );

      expect(response.error?.status).toBe("FAILED_PRECONDITION");
      expect(
        (await firestore().collection("rentCharges").doc(rentChargeId).get())
          .data()?.status
      ).toBe("draft");
    }
  );

  it.each(["tenantId", "propertyId", "unitId"])(
    "rejects a draft with a missing %s document",
    async (field) => {
      const leaseId = await createBillingLease();
      const value = `phase5-missing-${field}-${randomUUID()}`;
      const rentChargeId = await addRentChargeDraft(leaseId, {[field]: value});

      const response = await callFunction(
        "finalizeRentCharge",
        fixture.landlord,
        {rentChargeId}
      );

      expect(response.error?.status).toBe("NOT_FOUND");
      expect(
        (await firestore().collection("rentCharges").doc(rentChargeId).get())
          .data()?.status
      ).toBe("draft");
    }
  );

  it(
    "rejects ended leases and subtotal mismatches without partial writes",
    async () => {
      const endedLeaseId = await createBillingLease();
      const endedRentChargeId = await addRentChargeDraft(endedLeaseId);
      await firestore().collection("leases").doc(endedLeaseId).update({
        status: "ended",
      });
      const endedLeaseResponse = await callFunction(
        "finalizeRentCharge",
        fixture.landlord,
        {rentChargeId: endedRentChargeId}
      );
      expect(endedLeaseResponse.error?.status).toBe("FAILED_PRECONDITION");

      const activeLeaseId = await createBillingLease();
      const mismatchedRentChargeId = await addRentChargeDraft(activeLeaseId, {
        subtotal: 1,
      });
      const subtotalResponse = await callFunction(
        "finalizeRentCharge",
        fixture.landlord,
        {rentChargeId: mismatchedRentChargeId}
      );

      expect(subtotalResponse.error?.status).toBe("FAILED_PRECONDITION");
      const [endedBill, mismatchedBill] = await Promise.all([
        firestore().collection("rentCharges").doc(endedRentChargeId).get(),
        firestore().collection("rentCharges").doc(mismatchedRentChargeId).get(),
      ]);
      expect(endedBill.data()?.status).toBe("draft");
      expect(mismatchedBill.data()?.status).toBe("draft");
      expect(mismatchedBill.data()?.dueDate).toBe("2026-11-10");
      expect(mismatchedBill.data()?.finalizedAt).toBeUndefined();
    }
  );

  it.each(["missing", "duplicate"])(
    "rejects a draft with a %s rent line item",
    async (rentCase) => {
      const leaseId = await createBillingLease();
      const lineItems = rentCase === "missing" ?
        [
          {type: "electricity", label: "Electricity", amount: 12345},
          {type: "maintenance", label: "Maintenance", amount: 5000},
          {type: "other", label: "Other", amount: 250},
        ] :
        [
          {type: "rent", label: "Rent", amount: 125000},
          {type: "rent", label: "Second rent", amount: 1},
          {type: "electricity", label: "Electricity", amount: 12345},
          {type: "maintenance", label: "Maintenance", amount: 5000},
          {type: "other", label: "Other", amount: 250},
        ];
      const subtotal = lineItems.reduce((sum, item) => sum + item.amount, 0);
      const rentChargeId = await addRentChargeDraft(leaseId, {
        lineItems,
        subtotal,
        total: subtotal,
      });

      const response = await callFunction(
        "finalizeRentCharge",
        fixture.landlord,
        {rentChargeId}
      );

      expect(response.error?.status).toBe("FAILED_PRECONDITION");
      expect(response.error?.message).toContain(
        "exactly one rent line item"
      );
      expect(
        (await firestore().collection("rentCharges").doc(rentChargeId).get())
          .data()?.status
      ).toBe("draft");
    }
  );

  it("rejects a draft with more than ten line items", async () => {
    const leaseId = await createBillingLease();
    const lineItems = [
      {type: "rent", label: "Rent", amount: 125000},
      ...Array.from({length: 10}, (_, index) => ({
        type: "other",
        label: `Other ${index + 1}`,
        amount: 1,
      })),
    ];
    const subtotal = lineItems.reduce((sum, item) => sum + item.amount, 0);
    const rentChargeId = await addRentChargeDraft(leaseId, {
      lineItems,
      subtotal,
      total: subtotal,
    });

    const response = await callFunction(
      "finalizeRentCharge",
      fixture.landlord,
      {rentChargeId}
    );

    expect(response.error?.status).toBe("FAILED_PRECONDITION");
    expect(response.error?.message).toContain(
      "between one and ten valid line items"
    );
    expect(
      (await firestore().collection("rentCharges").doc(rentChargeId).get())
        .data()?.status
    ).toBe("draft");
  });

  it("replaces a stale draft due date with the current lease due day", async () => {
    const leaseId = await createBillingLease();
    const rentChargeId = await addRentChargeDraft(leaseId, {
      dueDate: "2026-11-11",
    });

    const response = await callFunction(
      "finalizeRentCharge",
      fixture.landlord,
      {rentChargeId}
    );

    expect(response.error).toBeUndefined();
    const bill = await firestore()
      .collection("rentCharges")
      .doc(rentChargeId)
      .get();
    expect(bill.data()?.status).toBe("overdue");
    expect(bill.data()?.dueDate).toBe("2026-11-10");
  });

  it("rejects negative line-item amounts during finalization", async () => {
    const leaseId = await createBillingLease();
    const lineItems = [
      {type: "rent", label: "Rent", amount: 125000},
      {type: "electricity", label: "Electricity", amount: -1},
      {type: "maintenance", label: "Maintenance", amount: 5000},
    ];
    const subtotal = lineItems.reduce((sum, item) => sum + item.amount, 0);
    const rentChargeId = await addRentChargeDraft(leaseId, {
      lineItems,
      subtotal,
      total: subtotal,
    });

    const response = await callFunction(
      "finalizeRentCharge",
      fixture.landlord,
      {rentChargeId}
    );

    expect(response.error?.status).toBe("FAILED_PRECONDITION");
    expect(
      (await firestore().collection("rentCharges").doc(rentChargeId).get())
        .data()?.status
    ).toBe("draft");
  });

  it("does not finalize a bill twice", async () => {
    const leaseId = await createBillingLease();
    const rentChargeId = await addRentChargeDraft(leaseId);
    const first = await callFunction(
      "finalizeRentCharge",
      fixture.landlord,
      {rentChargeId}
    );
    const beforeRetry = await firestore()
      .collection("rentCharges")
      .doc(rentChargeId)
      .get();
    const retry = await callFunction(
      "finalizeRentCharge",
      fixture.landlord,
      {rentChargeId}
    );
    const afterRetry = await firestore()
      .collection("rentCharges")
      .doc(rentChargeId)
      .get();

    expect(first.error).toBeUndefined();
    expect(retry.error?.status).toBe("FAILED_PRECONDITION");
    expect(afterRetry.data()).toEqual(beforeRetry.data());
    expect(await propertyFinancialRevision(fixture.propertyId)).toBe(1);
  });

  it(
    "writes an adjustment and transactionally updates both bill rollups",
    async () => {
      const leaseId = await createBillingLease();
      const rentChargeId = await addRentChargeDraft(leaseId);
      const finalized = await callFunction(
        "finalizeRentCharge",
        fixture.landlord,
        {rentChargeId}
      );
      expect(finalized.error).toBeUndefined();
      await firestore().collection("rentCharges").doc(rentChargeId).update({
        lateFineTotal: 100,
        total: 142695,
        status: "due",
      });

      const idempotencyKey = randomUUID();
      const response = await callFunction(
        "applyAdjustment",
        fixture.landlord,
        {
          rentChargeId,
          amount: -250,
          reason: "Corrected electricity amount",
          idempotencyKey,
        }
      );
      const retry = await callFunction(
        "applyAdjustment",
        fixture.landlord,
        {
          rentChargeId,
          amount: -250,
          reason: "Corrected electricity amount",
          idempotencyKey,
        }
      );

      expect(response.error).toBeUndefined();
      expect(retry.result).toEqual(response.result);
      expect(response.result).toMatchObject({
        success: true,
        adjustmentId: idempotencyKey,
        newAdjustmentTotal: -250,
        newTotal: 142445,
      });
      const [bill, adjustment] = await Promise.all([
        firestore().collection("rentCharges").doc(rentChargeId).get(),
        firestore()
          .collection("rentCharges")
          .doc(rentChargeId)
          .collection("adjustments")
          .doc(idempotencyKey)
          .get(),
      ]);
      expect(bill.data()).toMatchObject({
        subtotal: 142595,
        lateFineTotal: 100,
        adjustmentTotal: -250,
        total: 142445,
      });
      expect(adjustment.data()).toMatchObject({
        type: "correction",
        amount: -250,
        reason: "Corrected electricity amount",
        createdBy: fixture.landlord.uid,
        idempotencyKey,
        createdAt: expect.any(admin.firestore.Timestamp),
      });
      expect(await propertyFinancialRevision(fixture.propertyId)).toBe(2);
    }
  );

  it(
    "records a zero-value adjustment without changing the bill or revision",
    async () => {
      const leaseId = await createBillingLease();
      const rentChargeId = await addRentChargeDraft(leaseId);
      await callFunction(
        "finalizeRentCharge",
        fixture.landlord,
        {rentChargeId}
      );
      const billRef = firestore().collection("rentCharges").doc(rentChargeId);
      const before = await billRef.get();
      const revisionBefore = await propertyFinancialRevision(
        fixture.propertyId
      );
      const input = {
        rentChargeId,
        amount: 0,
        reason: "No financial change",
        idempotencyKey: randomUUID(),
      };

      const first = await callFunction(
        "applyAdjustment",
        fixture.landlord,
        input
      );
      const retry = await callFunction(
        "applyAdjustment",
        fixture.landlord,
        input
      );
      const [after, adjustment, revisionAfter] = await Promise.all([
        billRef.get(),
        billRef.collection("adjustments").doc(input.idempotencyKey).get(),
        propertyFinancialRevision(fixture.propertyId),
      ]);

      expect(first.error).toBeUndefined();
      expect(retry.result).toEqual(first.result);
      expect(after.data()).toEqual(before.data());
      expect(adjustment.data()).toMatchObject({
        type: "correction",
        amount: 0,
        reason: input.reason,
        idempotencyKey: input.idempotencyKey,
      });
      expect(revisionBefore).toBe(1);
      expect(revisionAfter).toBe(revisionBefore);
    }
  );

  it(
    "rejects adjustments that would leave a non-positive bill total",
    async () => {
      const leaseId = await createBillingLease();
      const rentChargeId = await addRentChargeDraft(leaseId);
      await callFunction(
        "finalizeRentCharge",
        fixture.landlord,
        {rentChargeId}
      );
      const billRef = firestore().collection("rentCharges").doc(rentChargeId);
      const before = await billRef.get();
      const total = before.data()!.total as number;

      for (const amount of [-total, -total - 1]) {
        const idempotencyKey = randomUUID();
        const response = await callFunction(
          "applyAdjustment",
          fixture.landlord,
          {
            rentChargeId,
            amount,
            reason: "Invalid non-positive total",
            idempotencyKey,
          }
        );

        expect(response.error?.status).toBe("FAILED_PRECONDITION");
        const [after, adjustment] = await Promise.all([
          billRef.get(),
          billRef.collection("adjustments").doc(idempotencyKey).get(),
        ]);
        expect(after.data()).toEqual(before.data());
        expect(adjustment.exists).toBe(false);
      }
    }
  );

  it("makes concurrent adjustment retries idempotent", async () => {
    const leaseId = await createBillingLease();
    const rentChargeId = await addRentChargeDraft(leaseId);
    await callFunction(
      "finalizeRentCharge",
      fixture.landlord,
      {rentChargeId}
    );
    const idempotencyKey = "abcdef12-3456-7890-abcd-ef1234567890";
    const input = {
      rentChargeId,
      amount: 500,
      reason: "Verified additional utility charge",
      idempotencyKey,
    };

    const [first, retry] = await Promise.all([
      callFunction("applyAdjustment", fixture.landlord, input),
      callFunction("applyAdjustment", fixture.landlord, {
        ...input,
        idempotencyKey: idempotencyKey.toUpperCase(),
      }),
    ]);

    expect(first.error).toBeUndefined();
    expect(retry.error).toBeUndefined();
    expect(first.result?.adjustmentId).toBe(idempotencyKey);
    expect(retry.result?.adjustmentId).toBe(idempotencyKey);
    const [canonicalAdjustment, uppercaseAdjustment] = await Promise.all([
      firestore()
        .collection("rentCharges")
        .doc(rentChargeId)
        .collection("adjustments")
        .doc(idempotencyKey)
        .get(),
      firestore()
        .collection("rentCharges")
        .doc(rentChargeId)
        .collection("adjustments")
        .doc(idempotencyKey.toUpperCase())
        .get(),
    ]);
    expect(canonicalAdjustment.data()?.idempotencyKey).toBe(idempotencyKey);
    expect(uppercaseAdjustment.exists).toBe(false);
    const conflictingRetry = await callFunction(
      "applyAdjustment",
      fixture.landlord,
      {...input, amount: 501}
    );
    expect(conflictingRetry.error?.status).toBe("ALREADY_EXISTS");
    const [bill, adjustments] = await Promise.all([
      firestore().collection("rentCharges").doc(rentChargeId).get(),
      firestore()
        .collection("rentCharges")
        .doc(rentChargeId)
        .collection("adjustments")
        .get(),
    ]);
    expect(bill.data()?.adjustmentTotal).toBe(500);
    expect(bill.data()?.total).toBe(143095);
    expect(adjustments.size).toBe(1);
    expect(await propertyFinancialRevision(fixture.propertyId)).toBe(2);
  });

  it("rejects adjustment callers without landlord ownership", async () => {
    const leaseId = await createBillingLease();
    const rentChargeId = await addRentChargeDraft(leaseId);
    await callFunction("finalizeRentCharge", fixture.landlord, {rentChargeId});
    const input = {
      rentChargeId,
      amount: 100,
      reason: "Correction",
      idempotencyKey: randomUUID(),
    };

    const [tenantResponse, otherLandlordResponse, unauthenticatedResponse] =
      await Promise.all([
        callFunction("applyAdjustment", fixture.tenant, input),
        callFunction("applyAdjustment", fixture.otherLandlord, input),
        callUnauthenticatedFunction("applyAdjustment", input),
      ]);

    expect(tenantResponse.error?.status).toBe("PERMISSION_DENIED");
    expect(otherLandlordResponse.error?.status).toBe("PERMISSION_DENIED");
    expect(unauthenticatedResponse.error?.status).toBe("UNAUTHENTICATED");
    const [bill, adjustments] = await Promise.all([
      firestore().collection("rentCharges").doc(rentChargeId).get(),
      firestore()
        .collection("rentCharges")
        .doc(rentChargeId)
        .collection("adjustments")
        .get(),
    ]);
    expect(bill.data()?.total).toBe(142595);
    expect(adjustments.empty).toBe(true);
  });

  it.each(["payment_pending", "paid"])(
    "does not adjust a bill in %s status",
    async (status) => {
      const leaseId = await createBillingLease();
      const rentChargeId = await addRentChargeDraft(leaseId);
      await callFunction(
        "finalizeRentCharge",
        fixture.landlord,
        {rentChargeId}
      );
      await firestore().collection("rentCharges").doc(rentChargeId).update({
        status,
      });
      const before = await firestore()
        .collection("rentCharges")
        .doc(rentChargeId)
        .get();

      const response = await callFunction(
        "applyAdjustment",
        fixture.landlord,
        {
          rentChargeId,
          amount: 100,
          reason: "Correction",
          idempotencyKey: randomUUID(),
        }
      );

      expect(response.error?.status).toBe("FAILED_PRECONDITION");
      const [after, adjustments] = await Promise.all([
        firestore().collection("rentCharges").doc(rentChargeId).get(),
        firestore()
          .collection("rentCharges")
          .doc(rentChargeId)
          .collection("adjustments")
          .get(),
      ]);
      expect(after.data()).toEqual(before.data());
      expect(adjustments.empty).toBe(true);
    }
  );

  it(
    "rejects malformed adjustment inputs and inconsistent bill totals",
    async () => {
      const leaseId = await createBillingLease();
      const rentChargeId = await addRentChargeDraft(leaseId);
      await callFunction(
        "finalizeRentCharge",
        fixture.landlord,
        {rentChargeId}
      );
      const invalidAmount = await callFunction(
        "applyAdjustment",
        fixture.landlord,
        {
          rentChargeId,
          amount: 1.5,
          reason: "Correction",
          idempotencyKey: randomUUID(),
        }
      );
      expect(invalidAmount.error?.status).toBe("INVALID_ARGUMENT");

      await firestore().collection("rentCharges").doc(rentChargeId).update({
        total: 1,
      });
      const response = await callFunction(
        "applyAdjustment",
        fixture.landlord,
        {
          rentChargeId,
          amount: -10,
          reason: "Correction",
          idempotencyKey: randomUUID(),
        }
      );
      expect(response.error?.status).toBe("FAILED_PRECONDITION");
      const adjustments = await firestore()
        .collection("rentCharges")
        .doc(rentChargeId)
        .collection("adjustments")
        .get();
      expect(adjustments.empty).toBe(true);
    }
  );
});

/**
 * Creates a tracked expense input for the integration-test fixture.
 * @param {Record<string, unknown>} overrides Input fields to override
 * @return {Record<string, unknown>} Expense callable payload
 */
function newExpenseInput(
  overrides: Record<string, unknown> = {}
): Record<string, unknown> {
  const requestedKey = overrides.idempotencyKey;
  const idempotencyKey =
    typeof requestedKey === "string" ? requestedKey : randomUUID();
  fixture.expenseIds.push(idempotencyKey.toLowerCase());
  return {
    propertyId: fixture.propertyId,
    category: "repair",
    amount: 4525,
    date: "2026-03-15",
    ...overrides,
    idempotencyKey,
  };
}

/**
 * Seeds an expense that predates audited expense mutations.
 * @param {string} date Legacy expense date
 * @return {Promise<object>} Seeded expense ID and baseline fields
 */
async function addLegacyExpense(
  date = "2024-02-12"
): Promise<{expenseId: string; baseline: Record<string, unknown>}> {
  const expenseId = `legacy-expense-${randomUUID()}`;
  fixture.expenseIds.push(expenseId);
  const now = admin.firestore.Timestamp.fromDate(
    new Date("2024-01-01T00:00:00.000Z")
  );
  const baseline: Record<string, unknown> = {
    propertyId: fixture.propertyId,
    landlordId: fixture.landlord.uid,
    category: "utility",
    description: "Legacy description",
    amount: 1200,
    date,
    status: "active",
    createdAt: now,
    updatedAt: now,
    legacyMarker: {source: "pre-deployment"},
  };
  await firestore().collection("expenses").doc(expenseId).set(baseline);
  return {expenseId, baseline};
}

describe("expense integrity emulator integration", () => {
  it("creates an expense with an atomic version-0 creation event", async () => {
    const input = newExpenseInput({description: "Repaired water line"});
    const expenseId = input.idempotencyKey as string;
    const response = await callFunction(
      "createExpense",
      fixture.landlord,
      input
    );

    expect(response.error).toBeUndefined();
    expect(response.result).toMatchObject({
      success: true,
      expenseId,
      eventId: expenseId,
      version: 0,
    });

    const expenseRef = firestore().collection("expenses").doc(expenseId);
    const [expenseDoc, eventDoc] = await Promise.all([
      expenseRef.get(),
      expenseRef.collection("auditEvents").doc(expenseId).get(),
    ]);
    const expense = expenseDoc.data()!;
    const event = eventDoc.data()!;
    expect(expense).toMatchObject({
      propertyId: fixture.propertyId,
      landlordId: fixture.landlord.uid,
      category: "repair",
      description: "Repaired water line",
      amount: 4525,
      date: "2026-03-15",
      status: "active",
      version: 0,
    });
    expect(expense.createdAt).toBeInstanceOf(admin.firestore.Timestamp);
    expect(expense.updatedAt).toEqual(expense.createdAt);
    expect(event).toMatchObject({
      expenseId,
      eventType: "creation",
      actorId: fixture.landlord.uid,
      version: 0,
      idempotencyKey: expenseId,
    });
    expect(event).not.toHaveProperty("before");
    expect(event.after).toEqual(expense);
    expect(event.createdAt).toEqual(expense.createdAt);
  });

  it("rejects incomplete, invalid, and unknown creation fields", async () => {
    const missingCategory = newExpenseInput();
    delete missingCategory.category;
    const missingProperty = newExpenseInput();
    delete missingProperty.propertyId;
    const missingAmount = newExpenseInput();
    delete missingAmount.amount;
    const missingIdempotencyKey = newExpenseInput();
    delete missingIdempotencyKey.idempotencyKey;
    const invalidDate = newExpenseInput({date: "2026-02-31"});
    const fractionalAmount = newExpenseInput({amount: 10.5});
    const unknownStatus = newExpenseInput({status: "archived"});
    const invalidInputs = [
      missingCategory,
      missingProperty,
      missingAmount,
      missingIdempotencyKey,
      invalidDate,
      fractionalAmount,
      unknownStatus,
    ];

    const responses = await Promise.all(
      invalidInputs.map((input) =>
        callFunction("createExpense", fixture.landlord, input)
      )
    );

    expect(responses.map((response) => response.error?.status)).toEqual([
      "INVALID_ARGUMENT",
      "INVALID_ARGUMENT",
      "INVALID_ARGUMENT",
      "INVALID_ARGUMENT",
      "INVALID_ARGUMENT",
      "INVALID_ARGUMENT",
      "INVALID_ARGUMENT",
    ]);
    const expenses = await firestore()
      .collection("expenses")
      .where("landlordId", "==", fixture.landlord.uid)
      .get();
    expect(expenses.empty).toBe(true);
  });

  it("rejects creation against another landlord's property", async () => {
    const input = newExpenseInput({propertyId: fixture.otherPropertyId});
    const response = await callFunction(
      "createExpense",
      fixture.landlord,
      input
    );

    expect(response.error?.status).toBe("PERMISSION_DENIED");
    expect(
      (await firestore().collection("expenses").doc(
        input.idempotencyKey as string
      ).get()).exists
    ).toBe(false);
  });

  it(
    "makes creation retries idempotent and rejects key reuse " +
      "with another payload",
    async () => {
      const input = newExpenseInput();
      const expenseId = (input.idempotencyKey as string).toLowerCase();
      const first = await callFunction(
        "createExpense",
        fixture.landlord,
        input
      );
      const retry = await callFunction("createExpense", fixture.landlord, {
        ...input,
        idempotencyKey: (input.idempotencyKey as string).toUpperCase(),
      });
      const conflict = await callFunction("createExpense", fixture.landlord, {
        ...input,
        amount: (input.amount as number) + 1,
      });

      expect(first.error).toBeUndefined();
      expect(retry.error).toBeUndefined();
      expect(retry.result?.eventId).toBe(expenseId);
      expect(conflict.error?.status).toBe("ALREADY_EXISTS");
      expect(await propertyFinancialRevision(fixture.propertyId)).toBe(1);
      const events = await firestore()
        .collection("expenses")
        .doc(expenseId)
        .collection("auditEvents")
        .get();
      expect(events.size).toBe(1);
    });

  it(
    "rejects correction-key reuse with another payload or mutation type",
    async () => {
      const input = newExpenseInput();
      const expenseId = input.idempotencyKey as string;
      await callFunction("createExpense", fixture.landlord, input);

      const idempotencyKey = randomUUID();
      const firstCorrection = await callFunction(
        "correctExpense",
        fixture.landlord,
        {
          expenseId,
          expectedVersion: 0,
          changes: {amount: 5100},
          reason: "Original correction",
          idempotencyKey,
        }
      );
      expect(firstCorrection.error).toBeUndefined();
      expect(await propertyFinancialRevision(fixture.propertyId)).toBe(2);

      const expenseRef = firestore().collection("expenses").doc(expenseId);
      const eventRef = expenseRef.collection("auditEvents").doc(idempotencyKey);
      const originalExpense = (await expenseRef.get()).data()!;
      const originalEvent = (await eventRef.get()).data()!;

      const changedPayloadRetry = await callFunction(
        "correctExpense",
        fixture.landlord,
        {
          expenseId,
          expectedVersion: 0,
          changes: {amount: 6200},
          reason: "Different correction",
          idempotencyKey,
        }
      );
      const differentMutationRetry = await callFunction(
        "archiveExpense",
        fixture.landlord,
        {
          expenseId,
          expectedVersion: 0,
          idempotencyKey,
        }
      );

      expect(changedPayloadRetry.error?.status).toBe("ALREADY_EXISTS");
      expect(differentMutationRetry.error?.status).toBe("ALREADY_EXISTS");
      expect((await expenseRef.get()).data()).toEqual(originalExpense);
      expect((await eventRef.get()).data()).toEqual(originalEvent);
      expect((await expenseRef.collection("auditEvents").get()).size).toBe(2);
      expect(await propertyFinancialRevision(fixture.propertyId)).toBe(2);
    }
  );

  it(
    "scopes mutation idempotency keys to their expense",
    async () => {
      const firstInput = newExpenseInput();
      const secondInput = newExpenseInput();
      const firstExpenseId = firstInput.idempotencyKey as string;
      const secondExpenseId = secondInput.idempotencyKey as string;
      await Promise.all([
        callFunction("createExpense", fixture.landlord, firstInput),
        callFunction("createExpense", fixture.landlord, secondInput),
      ]);

      const idempotencyKey = randomUUID();
      const first = await callFunction("correctExpense", fixture.landlord, {
        expenseId: firstExpenseId,
        expectedVersion: 0,
        changes: {amount: 5100},
        reason: "First expense correction",
        idempotencyKey,
      });
      const second = await callFunction("correctExpense", fixture.landlord, {
        expenseId: secondExpenseId,
        expectedVersion: 0,
        changes: {amount: 6200},
        reason: "Second expense correction",
        idempotencyKey,
      });

      expect(first.error).toBeUndefined();
      expect(second.error).toBeUndefined();
      expect(first.result).toMatchObject({
        expenseId: firstExpenseId,
        eventId: idempotencyKey,
        version: 1,
      });
      expect(second.result).toMatchObject({
        expenseId: secondExpenseId,
        eventId: idempotencyKey,
        version: 1,
      });
      expect(
        (await firestore().collection("expenses").doc(firstExpenseId)
          .collection("auditEvents").doc(idempotencyKey).get()).data()
          ?.expenseId
      ).toBe(firstExpenseId);
      expect(
        (await firestore().collection("expenses").doc(secondExpenseId)
          .collection("auditEvents").doc(idempotencyKey).get()).data()
          ?.expenseId
      ).toBe(secondExpenseId);
      expect(
        (await firestore().collection("expenses").doc(firstExpenseId).get())
          .data()?.amount
      ).toBe(5100);
      expect(
        (await firestore().collection("expenses").doc(secondExpenseId).get())
          .data()?.amount
      ).toBe(6200);
    }
  );

  it(
    "records complete correction snapshots and preserves the " +
      "creation date anchor",
    async () => {
      const input = newExpenseInput({description: "Before"});
      const expenseId = input.idempotencyKey as string;
      await callFunction("createExpense", fixture.landlord, input);
      const expenseRef = firestore().collection("expenses").doc(expenseId);
      const before = (await expenseRef.get()).data()!;
      const creationEvent = (await expenseRef.collection("auditEvents")
        .doc(expenseId)
        .get()).data()!;
      const correctionKey = randomUUID();
      const response = await callFunction(
        "correctExpense",
        fixture.landlord,
        {
          expenseId,
          expectedVersion: 0,
          changes: {
            amount: 5200,
            category: "maintenance",
            date: "2026-04-02",
            description: null,
          },
          reason: "Corrected invoice amount and date",
          idempotencyKey: correctionKey,
        }
      );

      expect(response.error).toBeUndefined();
      expect(response.result).toMatchObject({
        version: 1,
        eventId: correctionKey,
      });
      const [afterDoc, eventDoc, creationDoc] = await Promise.all([
        expenseRef.get(),
        expenseRef.collection("auditEvents").doc(correctionKey).get(),
        expenseRef.collection("auditEvents").doc(expenseId).get(),
      ]);
      const after = afterDoc.data()!;
      const event = eventDoc.data()!;
      expect(event.before).toEqual(before);
      expect(event.after).toEqual(after);
      expect(event.reason).toBe("Corrected invoice amount and date");
      expect(after).toMatchObject({
        amount: 5200,
        category: "maintenance",
        date: "2026-04-02",
        version: 1,
      });
      expect(after).not.toHaveProperty("description");
      expect(creationEvent.after.date).toBe("2026-03-15");
      expect(creationDoc.data()?.after.date).toBe("2026-03-15");
    });

  it(
    "requires correction reasons and rejects unknown correction fields",
    async () => {
      const input = newExpenseInput();
      const expenseId = input.idempotencyKey as string;
      await callFunction("createExpense", fixture.landlord, input);

      const missingReason = await callFunction(
        "correctExpense",
        fixture.landlord,
        {
          expenseId,
          expectedVersion: 0,
          changes: {amount: 5000},
          idempotencyKey: randomUUID(),
        }
      );
      const blankReason = await callFunction(
        "correctExpense",
        fixture.landlord,
        {
          expenseId,
          expectedVersion: 0,
          changes: {amount: 5000},
          reason: "  ",
          idempotencyKey: randomUUID(),
        }
      );
      const unknownChange = await callFunction(
        "correctExpense",
        fixture.landlord,
        {
          expenseId,
          expectedVersion: 0,
          changes: {status: "archived"},
          reason: "Attempt unsupported status change",
          idempotencyKey: randomUUID(),
        }
      );
      const unknownTopLevelField = await callFunction(
        "correctExpense",
        fixture.landlord,
        {
          expenseId,
          expectedVersion: 0,
          changes: {amount: 5000},
          reason: "Correction",
          landlordId: fixture.landlord.uid,
          idempotencyKey: randomUUID(),
        }
      );

      expect(missingReason.error?.status).toBe("INVALID_ARGUMENT");
      expect(blankReason.error?.status).toBe("INVALID_ARGUMENT");
      expect(unknownChange.error?.status).toBe("INVALID_ARGUMENT");
      expect(unknownTopLevelField.error?.status).toBe("INVALID_ARGUMENT");
      expect(
        (await firestore().collection("expenses").doc(expenseId)
          .collection("auditEvents").get()).size
      ).toBe(1);
    });

  it(
    "allows correcting archived expenses and retries audited " +
      "mutations safely",
    async () => {
      const input = newExpenseInput();
      const expenseId = input.idempotencyKey as string;
      await callFunction("createExpense", fixture.landlord, input);

      const archiveInput = {
        expenseId,
        expectedVersion: 0,
        idempotencyKey: randomUUID(),
      };
      const archived = await callFunction(
        "archiveExpense",
        fixture.landlord,
        archiveInput
      );
      const archiveRetry = await callFunction(
        "archiveExpense",
        fixture.landlord,
        archiveInput
      );
      expect(archived.error).toBeUndefined();
      expect(archiveRetry.error).toBeUndefined();
      expect(archiveRetry.result?.eventId).toBe(archiveInput.idempotencyKey);
      expect(await propertyFinancialRevision(fixture.propertyId)).toBe(2);

      const correctionInput = {
        expenseId,
        expectedVersion: 1,
        changes: {amount: 5000},
        reason: "Updated archived invoice",
        idempotencyKey: randomUUID(),
      };
      const corrected = await callFunction(
        "correctExpense",
        fixture.landlord,
        correctionInput
      );
      const correctionRetry = await callFunction(
        "correctExpense",
        fixture.landlord,
        correctionInput
      );
      expect(corrected.error).toBeUndefined();
      expect(correctionRetry.error).toBeUndefined();
      expect(correctionRetry.result?.eventId)
        .toBe(correctionInput.idempotencyKey);
      expect(await propertyFinancialRevision(fixture.propertyId)).toBe(3);

      const unarchiveInput = {
        expenseId,
        expectedVersion: 2,
        idempotencyKey: randomUUID(),
      };
      const unarchived = await callFunction(
        "unarchiveExpense",
        fixture.landlord,
        unarchiveInput
      );
      const unarchiveRetry = await callFunction(
        "unarchiveExpense",
        fixture.landlord,
        unarchiveInput
      );
      expect(unarchived.error).toBeUndefined();
      expect(unarchiveRetry.error).toBeUndefined();
      expect(unarchiveRetry.result?.eventId)
        .toBe(unarchiveInput.idempotencyKey);
      expect(await propertyFinancialRevision(fixture.propertyId)).toBe(4);

      const expenseRef = firestore().collection("expenses").doc(expenseId);
      const [expense, events] = await Promise.all([
        expenseRef.get(),
        expenseRef.collection("auditEvents").get(),
      ]);
      expect(expense.data()).toMatchObject({
        status: "active",
        amount: 5000,
        version: 4,
      });
      expect(events.size).toBe(4);
      const archiveEvent = (await expenseRef.collection("auditEvents")
        .doc(archiveInput.idempotencyKey)
        .get()).data()!;
      const unarchiveEvent = (await expenseRef.collection("auditEvents")
        .doc(unarchiveInput.idempotencyKey)
        .get()).data()!;
      expect(archiveEvent.before.status).toBe("active");
      expect(archiveEvent.after.status).toBe("archived");
      expect(unarchiveEvent.before.status).toBe("archived");
      expect(unarchiveEvent.after.status).toBe("active");
      expect(archiveEvent.before.date).toBe(archiveEvent.after.date);
      expect(unarchiveEvent.before.date).toBe(unarchiveEvent.after.date);
    });

  it(
    "rejects stale versions and conflicting concurrent corrections",
    async () => {
      const input = newExpenseInput();
      const expenseId = input.idempotencyKey as string;
      await callFunction("createExpense", fixture.landlord, input);
      const first = await callFunction("correctExpense", fixture.landlord, {
        expenseId,
        expectedVersion: 0,
        changes: {amount: 5000},
        reason: "First correction",
        idempotencyKey: randomUUID(),
      });
      const stale = await callFunction("correctExpense", fixture.landlord, {
        expenseId,
        expectedVersion: 0,
        changes: {amount: 6000},
        reason: "Stale correction",
        idempotencyKey: randomUUID(),
      });
      expect(first.error).toBeUndefined();
      expect(stale.error?.status).toBe("FAILED_PRECONDITION");

      const concurrentInput = newExpenseInput();
      const concurrentExpenseId = concurrentInput.idempotencyKey as string;
      await callFunction("createExpense", fixture.landlord, concurrentInput);
      const [left, right] = await Promise.all([
        callFunction("correctExpense", fixture.landlord, {
          expenseId: concurrentExpenseId,
          expectedVersion: 0,
          changes: {amount: 7000},
          reason: "Concurrent correction A",
          idempotencyKey: randomUUID(),
        }),
        callFunction("correctExpense", fixture.landlord, {
          expenseId: concurrentExpenseId,
          expectedVersion: 0,
          changes: {amount: 8000},
          reason: "Concurrent correction B",
          idempotencyKey: randomUUID(),
        }),
      ]);
      const statuses = [left.error?.status, right.error?.status];
      expect(statuses.filter((status) => status === undefined)).toHaveLength(1);
      expect(statuses.filter((status) => status === "FAILED_PRECONDITION"))
        .toHaveLength(1);
      expect(
        (await firestore().collection("expenses").doc(concurrentExpenseId)
          .collection("auditEvents").get()).size
      ).toBe(2);
    });

  it(
    "allows only one archive or correction at a shared expected version",
    async () => {
      const input = newExpenseInput();
      const expenseId = input.idempotencyKey as string;
      await callFunction("createExpense", fixture.landlord, input);

      const archiveKey = randomUUID();
      const correctionKey = randomUUID();
      const [archive, correction] = await Promise.all([
        callFunction("archiveExpense", fixture.landlord, {
          expenseId,
          expectedVersion: 0,
          idempotencyKey: archiveKey,
        }),
        callFunction("correctExpense", fixture.landlord, {
          expenseId,
          expectedVersion: 0,
          changes: {amount: 5300},
          reason: "Concurrent correction",
          idempotencyKey: correctionKey,
        }),
      ]);

      const responses = [archive, correction];
      expect(responses.filter((response) => !response.error)).toHaveLength(1);
      expect(
        responses.filter(
          (response) => response.error?.status === "FAILED_PRECONDITION"
        )
      ).toHaveLength(1);

      const expenseRef = firestore().collection("expenses").doc(expenseId);
      const [expenseDoc, events] = await Promise.all([
        expenseRef.get(),
        expenseRef.collection("auditEvents").get(),
      ]);
      const expense = expenseDoc.data()!;
      const mutations = events.docs
        .map((event) => event.data())
        .filter((event) => event.eventType !== "creation");
      expect(events.size).toBe(2);
      expect(mutations).toHaveLength(1);
      expect(mutations[0].version).toBe(1);
      expect(expense.version).toBe(1);
      if (mutations[0].eventType === "archive") {
        expect(expense.status).toBe("archived");
        expect(expense.amount).toBe(4525);
      } else {
        expect(mutations[0].eventType).toBe("correction");
        expect(expense.status).toBe("active");
        expect(expense.amount).toBe(5300);
      }
    }
  );

  it(
    "serializes competing archive and unarchive transitions",
    async () => {
      const input = newExpenseInput();
      const expenseId = input.idempotencyKey as string;
      await callFunction("createExpense", fixture.landlord, input);
      const expenseRef = firestore().collection("expenses").doc(expenseId);

      const [archive, invalidUnarchive] = await Promise.all([
        callFunction("archiveExpense", fixture.landlord, {
          expenseId,
          expectedVersion: 0,
          idempotencyKey: randomUUID(),
        }),
        callFunction("unarchiveExpense", fixture.landlord, {
          expenseId,
          expectedVersion: 0,
          idempotencyKey: randomUUID(),
        }),
      ]);
      expect(archive.error).toBeUndefined();
      expect(invalidUnarchive.error?.status).toBe("FAILED_PRECONDITION");
      expect((await expenseRef.get()).data()).toMatchObject({
        status: "archived",
        version: 1,
      });

      const [invalidArchive, unarchive] = await Promise.all([
        callFunction("archiveExpense", fixture.landlord, {
          expenseId,
          expectedVersion: 1,
          idempotencyKey: randomUUID(),
        }),
        callFunction("unarchiveExpense", fixture.landlord, {
          expenseId,
          expectedVersion: 1,
          idempotencyKey: randomUUID(),
        }),
      ]);
      expect(invalidArchive.error?.status).toBe("FAILED_PRECONDITION");
      expect(unarchive.error).toBeUndefined();

      const [expenseDoc, events] = await Promise.all([
        expenseRef.get(),
        expenseRef.collection("auditEvents").get(),
      ]);
      expect(expenseDoc.data()).toMatchObject({
        status: "active",
        version: 2,
      });
      expect(events.size).toBe(3);
      expect(events.docs.map((event) => event.data().version).sort())
        .toEqual([0, 1, 2]);
    }
  );

  it(
    "coalesces concurrent identical mutations with one idempotent event",
    async () => {
      const input = newExpenseInput();
      const expenseId = input.idempotencyKey as string;
      await callFunction("createExpense", fixture.landlord, input);
      const request = {
        expenseId,
        expectedVersion: 0,
        changes: {amount: 5700},
        reason: "Concurrent identical correction",
        idempotencyKey: randomUUID(),
      };

      const [first, retry] = await Promise.all([
        callFunction("correctExpense", fixture.landlord, request),
        callFunction("correctExpense", fixture.landlord, request),
      ]);

      expect(first.error).toBeUndefined();
      expect(retry.error).toBeUndefined();
      expect(first.result).toMatchObject({
        expenseId,
        eventId: request.idempotencyKey,
        version: 1,
      });
      expect(retry.result).toEqual(first.result);

      const expenseRef = firestore().collection("expenses").doc(expenseId);
      const [expenseDoc, events] = await Promise.all([
        expenseRef.get(),
        expenseRef.collection("auditEvents").get(),
      ]);
      expect(expenseDoc.data()).toMatchObject({amount: 5700, version: 1});
      expect(events.size).toBe(2);
      expect(
        events.docs.filter(
          (event) => event.data().eventType === "correction"
        )
      ).toHaveLength(1);
    }
  );

  it("enforces landlord role and expense/property ownership", async () => {
    const input = newExpenseInput();
    const expenseId = input.idempotencyKey as string;
    await callFunction("createExpense", fixture.landlord, input);
    const mutation = {
      expenseId,
      expectedVersion: 0,
      changes: {amount: 5000},
      reason: "Ownership check",
      idempotencyKey: randomUUID(),
    };

    const archiveInput = {
      expenseId,
      expectedVersion: 0,
      idempotencyKey: randomUUID(),
    };
    const unarchiveInput = {
      expenseId,
      expectedVersion: 0,
      idempotencyKey: randomUUID(),
    };
    const [
      tenantCreate,
      tenantCorrect,
      tenantArchive,
      tenantUnarchive,
      otherLandlordCorrect,
      unauthenticatedCreate,
      unauthenticatedCorrect,
      unauthenticatedArchive,
      unauthenticatedUnarchive,
    ] = await Promise.all([
      callFunction("createExpense", fixture.tenant, input),
      callFunction("correctExpense", fixture.tenant, mutation),
      callFunction("archiveExpense", fixture.tenant, archiveInput),
      callFunction("unarchiveExpense", fixture.tenant, unarchiveInput),
      callFunction("correctExpense", fixture.otherLandlord, mutation),
      callUnauthenticatedFunction("createExpense", input),
      callUnauthenticatedFunction("correctExpense", mutation),
      callUnauthenticatedFunction("archiveExpense", archiveInput),
      callUnauthenticatedFunction("unarchiveExpense", unarchiveInput),
    ]);
    expect(tenantCreate.error?.status).toBe("PERMISSION_DENIED");
    expect(tenantCorrect.error?.status).toBe("PERMISSION_DENIED");
    expect(tenantArchive.error?.status).toBe("PERMISSION_DENIED");
    expect(tenantUnarchive.error?.status).toBe("PERMISSION_DENIED");
    expect(otherLandlordCorrect.error?.status).toBe("PERMISSION_DENIED");
    expect(unauthenticatedCreate.error?.status).toBe("UNAUTHENTICATED");
    expect(unauthenticatedCorrect.error?.status).toBe("UNAUTHENTICATED");
    expect(unauthenticatedArchive.error?.status).toBe("UNAUTHENTICATED");
    expect(unauthenticatedUnarchive.error?.status).toBe("UNAUTHENTICATED");

    const mismatchedExpenseId = `mismatch-${randomUUID()}`;
    fixture.expenseIds.push(mismatchedExpenseId);
    await firestore().collection("expenses").doc(mismatchedExpenseId).set({
      propertyId: fixture.otherPropertyId,
      landlordId: fixture.landlord.uid,
      category: "utility",
      amount: 100,
      date: "2026-03-01",
      status: "active",
      createdAt: admin.firestore.Timestamp.now(),
      updatedAt: admin.firestore.Timestamp.now(),
    });
    const mismatch = await callFunction("archiveExpense", fixture.landlord, {
      expenseId: mismatchedExpenseId,
      expectedVersion: 0,
      idempotencyKey: randomUUID(),
    });
    expect(mismatch.error?.status).toBe("PERMISSION_DENIED");
  });

  it(
    "uses the first correction snapshot as a legacy anchor after " +
      "prior archives",
    async () => {
      const {expenseId, baseline} = await addLegacyExpense();
      const expenseRef = firestore().collection("expenses").doc(expenseId);
      expect(
        (await expenseRef.collection("auditEvents").get()).empty
      ).toBe(true);

      const archive = await callFunction("archiveExpense", fixture.landlord, {
        expenseId,
        expectedVersion: 0,
        idempotencyKey: randomUUID(),
      });
      const unarchive = await callFunction(
        "unarchiveExpense",
        fixture.landlord,
        {
          expenseId,
          expectedVersion: 1,
          idempotencyKey: randomUUID(),
        }
      );
      const correctionKey = randomUUID();
      const correction = await callFunction(
        "correctExpense",
        fixture.landlord,
        {
          expenseId,
          expectedVersion: 2,
          changes: {date: "2026-04-18", amount: 1500},
          reason: "Corrected legacy invoice",
          idempotencyKey: correctionKey,
        }
      );

      expect(archive.error).toBeUndefined();
      expect(unarchive.error).toBeUndefined();
      expect(correction.error).toBeUndefined();
      expect(correction.result?.version).toBe(3);

      const [expenseDoc, events] = await Promise.all([
        expenseRef.get(),
        expenseRef.collection("auditEvents").get(),
      ]);
      const byType = new Map(
        events.docs.map((event) => [event.data().eventType, event.data()])
      );
      const correctionEvent = (await expenseRef.collection("auditEvents")
        .doc(correctionKey)
        .get()).data()!;
      expect(byType.has("creation")).toBe(false);
      expect(correctionEvent.version).toBe(3);
      expect(correctionEvent.before.date).toBe(baseline.date);
      expect(correctionEvent.after.date).toBe("2026-04-18");
      expect(correctionEvent.before.legacyMarker).toEqual({
        source: "pre-deployment",
      });
      expect(expenseDoc.data()).toMatchObject({
        propertyId: baseline.propertyId,
        landlordId: baseline.landlordId,
        category: baseline.category,
        status: "active",
        legacyMarker: baseline.legacyMarker,
        version: 3,
      });
      expect(expenseDoc.data()?.createdAt).toEqual(baseline.createdAt);
    });

  it(
    "keeps the first legacy correction date as anchor after later corrections",
    async () => {
      const {expenseId, baseline} = await addLegacyExpense();
      const expenseRef = firestore().collection("expenses").doc(expenseId);
      const archiveKey = randomUUID();
      const unarchiveKey = randomUUID();
      const firstCorrectionKey = randomUUID();
      const secondCorrectionKey = randomUUID();

      const archive = await callFunction("archiveExpense", fixture.landlord, {
        expenseId,
        expectedVersion: 0,
        idempotencyKey: archiveKey,
      });
      const unarchive = await callFunction(
        "unarchiveExpense",
        fixture.landlord,
        {
          expenseId,
          expectedVersion: 1,
          idempotencyKey: unarchiveKey,
        }
      );
      const firstCorrection = await callFunction(
        "correctExpense",
        fixture.landlord,
        {
          expenseId,
          expectedVersion: 2,
          changes: {date: "2026-04-18"},
          reason: "First legacy date correction",
          idempotencyKey: firstCorrectionKey,
        }
      );
      expect(archive.error).toBeUndefined();
      expect(unarchive.error).toBeUndefined();
      expect(firstCorrection.error).toBeUndefined();

      const firstEventRef = expenseRef
        .collection("auditEvents")
        .doc(firstCorrectionKey);
      const firstEventBeforeSecondCorrection = (await firstEventRef.get())
        .data()!;
      const secondCorrection = await callFunction(
        "correctExpense",
        fixture.landlord,
        {
          expenseId,
          expectedVersion: 3,
          changes: {date: "2026-05-20"},
          reason: "Second legacy date correction",
          idempotencyKey: secondCorrectionKey,
        }
      );
      expect(secondCorrection.error).toBeUndefined();

      const [firstEventDoc, secondEventDoc, events, expenseDoc] =
        await Promise.all([
          firstEventRef.get(),
          expenseRef.collection("auditEvents").doc(secondCorrectionKey).get(),
          expenseRef.collection("auditEvents").get(),
          expenseRef.get(),
        ]);
      const firstEvent = firstEventDoc.data()!;
      const secondEvent = secondEventDoc.data()!;
      const correctionEvents = events.docs
        .map((event) => event.data())
        .filter((event) => event.eventType === "correction")
        .sort((left, right) => left.version - right.version);

      expect(firstEvent).toEqual(firstEventBeforeSecondCorrection);
      expect(firstEvent.version).toBe(3);
      expect(firstEvent.before.date).toBe(baseline.date);
      expect(firstEvent.after.date).toBe("2026-04-18");
      expect(secondEvent.version).toBe(4);
      expect(secondEvent.before.date).toBe("2026-04-18");
      expect(secondEvent.after.date).toBe("2026-05-20");
      expect(correctionEvents[0].before.date).toBe(baseline.date);
      expect(correctionEvents[1].before.date).toBe("2026-04-18");
      expect(events.docs.some(
        (event) => event.data().eventType === "creation"
      )).toBe(false);
      expect(expenseDoc.data()).toMatchObject({
        date: "2026-05-20",
        status: "active",
        version: 4,
      });

      const archiveEvent = (await expenseRef.collection("auditEvents")
        .doc(archiveKey)
        .get()).data()!;
      const unarchiveEvent = (await expenseRef.collection("auditEvents")
        .doc(unarchiveKey)
        .get()).data()!;
      expect(archiveEvent.before.date).toBe(baseline.date);
      expect(archiveEvent.after.date).toBe(baseline.date);
      expect(unarchiveEvent.before.date).toBe(baseline.date);
      expect(unarchiveEvent.after.date).toBe(baseline.date);
    }
  );
});

describe("financial reporting emulator integration", () => {
  it("reports deposits separately from rent collections", async () => {
    const submittedAt = admin.firestore.Timestamp.fromDate(
      new Date("2026-11-12T12:00:00.000Z")
    );
    const attempts = [
      {status: "verified", amountPaise: 40_000},
      {status: "pending_verification", amountPaise: 25_000},
      {status: "rejected", amountPaise: 5_000},
    ];
    await Promise.all(attempts.map((attempt) =>
      firestore().collection("securityDepositAttempts").doc(randomUUID()).set({
        leaseId: "report-test-lease",
        securityDepositId: "report-test-lease",
        tenantId: fixture.tenant.uid,
        landlordId: fixture.landlord.uid,
        propertyId: fixture.propertyId,
        unitId: fixture.vacantUnitId,
        ...attempt,
        submittedAt,
        createdAt: submittedAt,
        updatedAt: submittedAt,
      })
    ));

    const response = await callFunction(
      "getPropertyFinancialReport",
      fixture.landlord,
      {propertyId: fixture.propertyId, month: "2026-11"}
    );

    expect(response.error).toBeUndefined();
    expect(response.result?.pageTotals).toMatchObject({
      verifiedCollections: {amountPaise: 0, count: 0},
      securityDeposits: {
        verified: {amountPaise: 40_000, count: 1},
        pending: {amountPaise: 25_000, count: 1},
      },
    });
  });

  it("enforces landlord role and property ownership", async () => {
    const reportInput = {
      propertyId: fixture.propertyId,
      month: "2026-11",
    };
    const [unauthenticated, tenant, otherLandlord] = await Promise.all([
      callUnauthenticatedFunction("getPropertyFinancialReport", reportInput),
      callFunction("getPropertyFinancialReport", fixture.tenant, reportInput),
      callFunction(
        "getPropertyFinancialReport",
        fixture.otherLandlord,
        reportInput
      ),
    ]);

    expect(unauthenticated.error?.status).toBe("UNAUTHENTICATED");
    expect(tenant.error?.status).toBe("PERMISSION_DENIED");
    expect(otherLandlord.error?.status).toBe("PERMISSION_DENIED");
  });

  it("starts at the first page when no cursor is supplied", async () => {
    const response = await callFunction(
      "getPropertyFinancialReport",
      fixture.landlord,
      {propertyId: fixture.propertyId, month: "2026-11"}
    );

    expect(response.error).toBeUndefined();
    expect(response.result?.complete).toBe(true);
    expect(response.result?.cursors).toEqual({
      bills: null,
      payments: null,
      expenses: null,
      depositAttempts: null,
    });
    expect(response.result?.asOfUtcDate).toMatch(/^\d{4}-\d{2}-\d{2}$/);
  });

  it(
    "rejects malformed, tampered, unsupported, mismatched, and missing " +
      "cursor references",
    async () => {
      const makeCursor = (
        stream: "bills" | "payments" | "expenses",
        position: unknown,
        overrides: Record<string, unknown> = {}
      ) =>
        signedReportCursor({
          version: 4,
          uid: fixture.landlord.uid,
          propertyId: fixture.propertyId,
          month: "2026-11",
          stream,
          position,
          financialRevision: 0,
          asOfUtcDate: "2026-11-15",
          issuedAt: Math.floor(Date.now() / 1000) - 60,
          expiresAt: Math.floor(Date.now() / 1000) + 30 * 60 - 60,
          ...overrides,
        });
      const callWithCursors = (
        cursors: Record<string, unknown>,
        propertyId = fixture.propertyId,
        month = "2026-11"
      ) =>
        callFunction("getPropertyFinancialReport", fixture.landlord, {
          propertyId,
          month,
          cursors: {depositAttempts: null, ...cursors},
        });
      const billToken = makeCursor("bills", "missing-bill");
      const payload = billToken.split(".");
      const tamperedToken =
        `${payload[0][0] === "A" ? "B" : "A"}${payload[0].slice(1)}` +
        `.${payload[1]}`;
      const signedPayload = JSON.parse(
        Buffer.from(payload[0], "base64url").toString("utf8")
      ) as Record<string, unknown>;
      const expiryTamperedToken = Buffer.from(JSON.stringify({
        ...signedPayload,
        expiresAt: (signedPayload.expiresAt as number) + 1,
      }), "utf8").toString("base64url") + `.${payload[1]}`;
      const paymentTimestamp =
        admin.firestore.Timestamp.fromDate(
          new Date("2026-11-01T00:00:00.000Z")
        );
      const cases: Array<Record<string, unknown>> = [
        {bills: "malformed", payments: null, expenses: null},
        {bills: tamperedToken, payments: null, expenses: null},
        {bills: expiryTamperedToken, payments: null, expenses: null},
        {
          bills: signedReportCursor({
            version: 2,
            uid: fixture.landlord.uid,
            propertyId: fixture.propertyId,
            month: "2026-11",
            stream: "bills",
            position: "unsupported",
            financialRevision: 0,
            asOfUtcDate: "2026-11-15",
            issuedAt: Math.floor(Date.now() / 1000) - 60,
            expiresAt: Math.floor(Date.now() / 1000) + 30 * 60 - 60,
          }),
          payments: null,
          expenses: null,
        },
        {
          bills: makeCursor("bills", "missing-bill", {
            issuedAt: Math.floor(Date.now() / 1000) - 31 * 60,
            expiresAt: Math.floor(Date.now() / 1000) - 60,
          }),
          payments: null,
          expenses: null,
        },
        {
          bills: makeCursor("bills", "missing-bill", {
            expiresAt: "later",
          }),
          payments: null,
          expenses: null,
        },
        {
          bills: makeCursor("bills", "missing-bill", {
            expiresAt: Math.floor(Date.now() / 1000) + 60 * 60,
          }),
          payments: null,
          expenses: null,
        },
        {
          bills: makeCursor("bills", "missing-bill", {
            issuedAt: Math.floor(Date.now() / 1000) + 60,
          }),
          payments: null,
          expenses: null,
        },
        {bills: billToken, payments: null},
        {
          bills: null,
          payments: null,
          expenses: billToken,
        },
        {
          bills: makeCursor("bills", "missing-bill", {month: "2026-10"}),
          payments: null,
          expenses: null,
        },
        {
          bills: makeCursor("bills", "missing-bill", {
            propertyId: fixture.otherPropertyId,
          }),
          payments: null,
          expenses: null,
        },
        {
          bills: makeCursor("bills", "missing-bill"),
          payments: null,
          expenses: makeCursor("expenses", "missing-expense", {
            financialRevision: 1,
          }),
        },
        {
          bills: makeCursor("bills", "missing-bill"),
          payments: null,
          expenses: makeCursor("expenses", "missing-expense", {
            issuedAt: Math.floor(Date.now() / 1000) - 30,
            expiresAt: Math.floor(Date.now() / 1000) + 30 * 60 - 30,
          }),
        },
        {
          bills: makeCursor("bills", "missing-bill", {
            financialRevision: -1,
          }),
          payments: null,
          expenses: null,
        },
        {
          bills: makeCursor("bills", "missing-bill", {
            asOfUtcDate: "2026-02-30",
          }),
          payments: null,
          expenses: null,
        },
        {bills: null, payments: null, expenses: null},
        {bills: billToken, payments: null, expenses: null},
        {
          bills: null,
          payments: makeCursor("payments", {
            seconds: paymentTimestamp.seconds,
            nanoseconds: paymentTimestamp.nanoseconds,
            id: "missing-payment",
          }),
          expenses: null,
        },
        {
          bills: null,
          payments: null,
          expenses: makeCursor("expenses", "missing-expense"),
        },
      ];
      const responses = await Promise.all(cases.map((cursors) =>
        callWithCursors(cursors)
      ));

      expect(responses.map((response) => response.error?.status)).toEqual(
        Array(cases.length).fill("INVALID_ARGUMENT")
      );
    }
  );

  it(
    "rejects an expired cursor and requires restarting pagination",
    async () => {
      const nowSeconds = Math.floor(Date.now() / 1000);
      const token = signedReportCursor({
        version: 4,
        uid: fixture.landlord.uid,
        propertyId: fixture.propertyId,
        month: "2026-11",
        stream: "bills",
        position: "missing-bill",
        financialRevision: 0,
        asOfUtcDate: "2026-11-15",
        issuedAt: nowSeconds - 31 * 60,
        expiresAt: nowSeconds - 60,
      });
      const response = await callFunction(
        "getPropertyFinancialReport",
        fixture.landlord,
        {
          propertyId: fixture.propertyId,
          month: "2026-11",
          cursors: {
            bills: token,
            payments: null,
            expenses: null,
            depositAttempts: null,
          },
        }
      );

      expect(response.error?.status).toBe("INVALID_ARGUMENT");
      expect(response.error?.message).toContain("expired");
      expect(response.error?.message).toContain("page one");
    }
  );

  it(
    "continues for the same caller and rejects cross-property, cross-month, " +
      "cross-stream, and cross-user cursor reuse",
    async () => {
      await addReportBill(
        "cursor-current-a",
        fixture.propertyId,
        fixture.landlord.uid,
        fixture.tenant.uid,
        "due",
        1_000,
        "2026-11-10"
      );
      await addReportBill(
        "cursor-current-b",
        fixture.propertyId,
        fixture.landlord.uid,
        fixture.tenant.uid,
        "due",
        1_000,
        "2026-11-10"
      );
      await Promise.all([
        addReportPayment(
          "cursor-current-a",
          fixture.propertyId,
          fixture.landlord.uid,
          fixture.tenant.uid,
          "report-lease-cursor-current-a",
          "verified",
          1_000,
          "2026-11-10T00:00:00.000Z"
        ),
        addReportPayment(
          "cursor-current-b",
          fixture.propertyId,
          fixture.landlord.uid,
          fixture.tenant.uid,
          "report-lease-cursor-current-b",
          "verified",
          1_000,
          "2026-11-11T00:00:00.000Z"
        ),
        addReportExpense(
          "cursor-expense-a",
          fixture.propertyId,
          fixture.landlord.uid,
          100,
          "2026-11-10",
          "active",
          []
        ),
        addReportExpense(
          "cursor-expense-b",
          fixture.propertyId,
          fixture.landlord.uid,
          100,
          "2026-11-11",
          "active",
          []
        ),
      ]);
      const firstPage = await callFunction(
        "getPropertyFinancialReport",
        fixture.landlord,
        {
          propertyId: fixture.propertyId,
          month: "2026-11",
          pageSize: 1,
        }
      );
      expect(firstPage.error).toBeUndefined();
      const cursors = firstPage.result?.cursors as Record<string, unknown>;
      expect(typeof cursors.bills).toBe("string");
      expect(typeof cursors.payments).toBe("string");
      expect(typeof cursors.expenses).toBe("string");
      expect(cursors.depositAttempts).toBeNull();
      const cursorPayloads = Object.values(cursors)
        .filter((token) => typeof token === "string")
        .map((token) =>
        JSON.parse(Buffer.from(
          (token as string).split(".")[0],
          "base64url"
        ).toString("utf8")) as Record<string, unknown>
      );
      expect(cursorPayloads.map((payload) =>
        payload.expiresAt as number - (payload.issuedAt as number)
      )).toEqual([30 * 60, 30 * 60, 30 * 60]);
      expect(new Set(cursorPayloads.map((payload) => payload.expiresAt)).size)
        .toBe(1);

      const continuation = await callFunction(
        "getPropertyFinancialReport",
        fixture.landlord,
        {
          propertyId: fixture.propertyId,
          month: "2026-11",
          pageSize: 1,
          cursors,
        }
      );
      expect(continuation.error).toBeUndefined();
      expect(continuation.result?.asOfUtcDate)
        .toBe(firstPage.result?.asOfUtcDate);

      const wrongMonth = await callFunction(
        "getPropertyFinancialReport",
        fixture.landlord,
        {
          propertyId: fixture.propertyId,
          month: "2026-10",
          pageSize: 1,
          cursors,
        }
      );
      expect(wrongMonth.error?.status).toBe("INVALID_ARGUMENT");

      const wrongStreamCursors = [
        {
          propertyId: fixture.propertyId,
          month: "2026-11",
          pageSize: 1,
          cursors: {
            bills: cursors.payments,
            payments: null,
            expenses: cursors.expenses,
            depositAttempts: null,
          },
        },
        {
          propertyId: fixture.propertyId,
          month: "2026-11",
          pageSize: 1,
          cursors: {
            bills: null,
            payments: cursors.bills,
            expenses: cursors.expenses,
            depositAttempts: null,
          },
        },
        {
          propertyId: fixture.propertyId,
          month: "2026-11",
          pageSize: 1,
          cursors: {
            bills: cursors.bills,
            payments: cursors.payments,
            expenses: cursors.bills,
            depositAttempts: null,
          },
        },
      ];
      const wrongStreamResponses = await Promise.all(wrongStreamCursors.map(
        (input) =>
          callFunction("getPropertyFinancialReport", fixture.landlord, input)
      ));
      expect(wrongStreamResponses.map((response) =>
        response.error?.status
      )).toEqual(["INVALID_ARGUMENT", "INVALID_ARGUMENT", "INVALID_ARGUMENT"]);

      await firestore().collection("properties").doc(fixture.otherPropertyId)
        .update({landlordId: fixture.landlord.uid});
      await addReportBill(
        "cursor-other-property-a",
        fixture.otherPropertyId,
        fixture.landlord.uid,
        fixture.tenant.uid,
        "due",
        1_000,
        "2026-11-10"
      );
      await addReportBill(
        "cursor-other-property-b",
        fixture.otherPropertyId,
        fixture.landlord.uid,
        fixture.tenant.uid,
        "due",
        1_000,
        "2026-11-10"
      );
      const otherPropertyPage = await callFunction(
        "getPropertyFinancialReport",
        fixture.landlord,
        {
          propertyId: fixture.otherPropertyId,
          month: "2026-11",
          pageSize: 1,
        }
      );
      expect(otherPropertyPage.error).toBeUndefined();
      const wrongProperty = await callFunction(
        "getPropertyFinancialReport",
        fixture.landlord,
        {
          propertyId: fixture.propertyId,
          month: "2026-11",
          pageSize: 1,
          cursors: otherPropertyPage.result?.cursors as Record<
            string,
            unknown
          >,
        }
      );
      expect(wrongProperty.error?.status).toBe("INVALID_ARGUMENT");

      await firestore().collection("properties").doc(fixture.propertyId)
        .update({landlordId: fixture.otherLandlord.uid});
      const wrongUser = await callFunction(
        "getPropertyFinancialReport",
        fixture.otherLandlord,
        {
          propertyId: fixture.propertyId,
          month: "2026-11",
          pageSize: 1,
          cursors,
        }
      );
      expect(wrongUser.error?.status).toBe("INVALID_ARGUMENT");
    }
  );

  it(
    "rejects a cursor when the property's financial revision is stale",
    async () => {
      await addReportBill(
        "revision-cursor-a",
        fixture.propertyId,
        fixture.landlord.uid,
        fixture.tenant.uid,
        "due",
        1_000,
        "2026-11-10"
      );
      await addReportBill(
        "revision-cursor-b",
        fixture.propertyId,
        fixture.landlord.uid,
        fixture.tenant.uid,
        "due",
        1_000,
        "2026-11-10"
      );
      const firstPage = await callFunction(
        "getPropertyFinancialReport",
        fixture.landlord,
        {
          propertyId: fixture.propertyId,
          month: "2026-11",
          pageSize: 1,
        }
      );
      expect(firstPage.error).toBeUndefined();
      const cursors = firstPage.result?.cursors as Record<string, unknown>;
      expect(typeof cursors.bills).toBe("string");

      await firestore().collection("properties").doc(fixture.propertyId)
        .update({financialRevision: 1});
      const continuation = await callFunction(
        "getPropertyFinancialReport",
        fixture.landlord,
        {
          propertyId: fixture.propertyId,
          month: "2026-11",
          pageSize: 1,
          cursors,
        }
      );

      expect(continuation.error?.status).toBe("FAILED_PRECONDITION");
      expect(continuation.error?.message).toContain("Restart the report");
    }
  );

  it(
    "uses the signed cursor's original as-of date on continuation",
    async () => {
      await addReportBill(
        "asof-cursor-a",
        fixture.propertyId,
        fixture.landlord.uid,
        fixture.tenant.uid,
        "due",
        1_000,
        "2026-11-10"
      );
      await addReportBill(
        "asof-cursor-b",
        fixture.propertyId,
        fixture.landlord.uid,
        fixture.tenant.uid,
        "due",
        1_000,
        "2026-11-10"
      );
      const firstPage = await callFunction(
        "getPropertyFinancialReport",
        fixture.landlord,
        {
          propertyId: fixture.propertyId,
          month: "2026-11",
          pageSize: 1,
        }
      );
      expect(firstPage.error).toBeUndefined();
      const cursors = firstPage.result?.cursors as Record<string, unknown>;
      const cursorToken = cursors.bills as string;
      const cursorPayload = JSON.parse(
        Buffer.from(cursorToken.split(".")[0], "base64url").toString("utf8")
      ) as Record<string, unknown>;
      const fixedAsOfDate = "2000-01-02";
      const continuation = await callFunction(
        "getPropertyFinancialReport",
        fixture.landlord,
        {
          propertyId: fixture.propertyId,
          month: "2026-11",
          pageSize: 1,
          cursors: {
            bills: signedReportCursor({
              ...cursorPayload,
              asOfUtcDate: fixedAsOfDate,
            }),
            payments: null,
            expenses: null,
          },
        }
      );

      expect(continuation.error).toBeUndefined();
      expect(continuation.result?.asOfUtcDate).toBe(fixedAsOfDate);
      expect(continuation.result?.pageKey)
        .not.toBe(firstPage.result?.pageKey);
    }
  );

  it(
    "reports historical verified payment against the current adjusted total",
    async () => {
      const billId = await addReportBill(
        "historically-adjusted-bill",
        fixture.propertyId,
        fixture.landlord.uid,
        fixture.tenant.uid,
        "due",
        1_200,
        "2026-11-09"
      );
      await addReportPayment(
        billId,
        fixture.propertyId,
        fixture.landlord.uid,
        fixture.tenant.uid,
        `report-lease-${billId}`,
        "verified",
        1_000,
        "2026-11-10T00:00:00.000Z"
      );

      const response = await callFunction(
        "getPropertyFinancialReport",
        fixture.landlord,
        {
          propertyId: fixture.propertyId,
          month: "2026-11",
          pageSize: 5,
        }
      );

      expect(response.error).toBeUndefined();
      expect(response.result?.pageTotals).toMatchObject({
        billed: {amountPaise: 1_200, count: 1},
        verifiedCollections: {amountPaise: 1_000, count: 1},
        outstanding: {amountPaise: 200, count: 1},
        overdue: {amountPaise: 200, count: 1},
      }
      );
    });

  it(
    "aggregates signed expense amounts across report pages",
    async () => {
      await Promise.all([
        addReportExpense(
          "signed-expense-positive",
          fixture.propertyId,
          fixture.landlord.uid,
          125,
          "2026-11-10",
          "active",
          []
        ),
        addReportExpense(
          "signed-expense-zero",
          fixture.propertyId,
          fixture.landlord.uid,
          0,
          "2026-11-11",
          "active",
          []
        ),
        addReportExpense(
          "signed-expense-credit",
          fixture.propertyId,
          fixture.landlord.uid,
          -40,
          "2026-11-12",
          "active",
          []
        ),
      ]);

      let cursors: Record<string, unknown> | undefined;
      let amountPaise = 0;
      let count = 0;
      let complete = false;
      for (let pageNumber = 0; pageNumber < 4 && !complete; pageNumber += 1) {
        const response = await callFunction(
          "getPropertyFinancialReport",
          fixture.landlord,
          {
            propertyId: fixture.propertyId,
            month: "2026-11",
            pageSize: 1,
            ...(cursors ? {cursors} : {}),
          }
        );
        expect(response.error).toBeUndefined();
        const pageTotals = response.result?.pageTotals as Record<
          string,
          {amountPaise: number; count: number}
        >;
        const expenseTotal = pageTotals.expenses;
        amountPaise += expenseTotal.amountPaise;
        count += expenseTotal.count;
        cursors = response.result?.cursors as Record<string, unknown>;
        complete = response.result?.complete as boolean;
      }

      expect(complete).toBe(true);
      expect({amountPaise, count}).toEqual({amountPaise: 85, count: 3});
    }
  );

  it(
    "rejects a version-zero expense that has no creation event",
    async () => {
      await addReportExpense(
        "report-version-zero-without-event",
        fixture.propertyId,
        fixture.landlord.uid,
        500,
        "2026-11-10",
        "active",
        []
      );
      await firestore()
        .collection("expenses")
        .doc("report-version-zero-without-event")
        .update({version: 0});

      const response = await callFunction(
        "getPropertyFinancialReport",
        fixture.landlord,
        {propertyId: fixture.propertyId, month: "2026-11"}
      );
      expect(response.error?.status).toBe("FAILED_PRECONDITION");
      expect(response.error?.message).toContain("missing audit events");
    }
  );

  it(
    "accepts current and legacy audit histories attributed to the owner",
    async () => {
      await addReportExpense(
        "report-owner-current-history",
        fixture.propertyId,
        fixture.landlord.uid,
        500,
        "2026-11-11",
        "active",
        [
          {
            eventType: "creation",
            version: 0,
            after: {date: "2026-11-10"},
          },
          {
            eventType: "correction",
            version: 1,
            before: {date: "2026-11-10"},
            after: {date: "2026-11-11"},
            reason: "Corrected date",
          },
        ]
      );
      await addReportExpense(
        "report-owner-legacy-history",
        fixture.propertyId,
        fixture.landlord.uid,
        600,
        "2026-11-13",
        "active",
        [{
          eventType: "correction",
          version: 1,
          before: {date: "2026-11-12"},
          after: {date: "2026-11-13"},
          reason: "Corrected legacy date",
        }]
      );

      const response = await callFunction(
        "getPropertyFinancialReport",
        fixture.landlord,
        {propertyId: fixture.propertyId, month: "2026-11"}
      );

      expect(response.error).toBeUndefined();
      const pageTotals = response.result?.pageTotals as Record<
        string,
        {amountPaise: number; count: number}
      >;
      expect(pageTotals.expenses).toEqual({
        amountPaise: 1_100,
        count: 2,
      });
    }
  );

  const malformedExpenseAuditUpdates: Array<[string, string, unknown]> = [
    ["empty actor", "actorId", ""],
    ["blank actor", "actorId", "  "],
    ["actor belongs to another user", "actorId", "__other_landlord__"],
    ["invalid timestamp", "createdAt", "not-a-timestamp"],
    ["mismatched timestamp", "after.updatedAt",
      "__future_timestamp__"],
    ["missing reason", "reason", "__delete_field__"],
    ["blank reason", "reason", "  "],
    ["missing before snapshot", "before", "__delete_field__"],
    ["missing after snapshot", "after", "__delete_field__"],
    ["invalid snapshot amount", "after.amount", 1.5],
    ["wrong parent expense", "expenseId", "another-expense"],
    ["invalid idempotency key", "idempotencyKey", "not-a-uuid"],
    ["discontinuous version", "version", 2],
    ["wrong snapshot property", "after.propertyId", "another-property"],
  ];

  it.each(malformedExpenseAuditUpdates)(
    "fails closed for malformed expense audit history: %s",
    async (_caseName, field, value) => {
      const expenseId = "report-malformed-audit";
      await addReportExpense(
        expenseId,
        fixture.propertyId,
        fixture.landlord.uid,
        500,
        "2026-11-10",
        "active",
        [{
          eventType: "correction",
          version: 1,
          before: {date: "2026-11-10"},
          after: {date: "2026-11-10"},
          reason: "Valid correction",
        }]
      );
      const auditEvents = await firestore()
        .collection("expenses")
        .doc(expenseId)
        .collection("auditEvents")
        .get();
      const updateValue = value === "__delete_field__" ?
        admin.firestore.FieldValue.delete() :
        value === "__future_timestamp__" ?
          admin.firestore.Timestamp.fromMillis(Date.now() + 1_000) :
          value === "__other_landlord__" ?
            fixture.otherLandlord.uid :
            value;
      await auditEvents.docs[0].ref.update({[field]: updateValue});

      const response = await callFunction(
        "getPropertyFinancialReport",
        fixture.landlord,
        {propertyId: fixture.propertyId, month: "2026-11"}
      );

      expect(response.error?.status).toBe("FAILED_PRECONDITION");
      expect(response.error?.message).not.toContain(fixture.tenant.uid);
      expect(response.error?.message)
        .not.toContain(fixture.otherLandlord.uid);
      expect(response.error?.message).not.toContain("payment");
    }
  );

  it(
    "rejects a later audit event attributed to a different user",
    async () => {
      const expenseId = "report-later-mismatched-actor";
      await addReportExpense(
        expenseId,
        fixture.propertyId,
        fixture.landlord.uid,
        500,
        "2026-11-11",
        "active",
        [
          {
            eventType: "creation",
            version: 0,
            after: {date: "2026-11-10"},
          },
          {
            eventType: "correction",
            version: 1,
            before: {date: "2026-11-10"},
            after: {date: "2026-11-11"},
            reason: "Corrected date",
          },
        ]
      );
      const correction = await firestore()
        .collection("expenses")
        .doc(expenseId)
        .collection("auditEvents")
        .where("version", "==", 1)
        .get();
      await correction.docs[0].ref.update({
        actorId: fixture.otherLandlord.uid,
      });

      const response = await callFunction(
        "getPropertyFinancialReport",
        fixture.landlord,
        {propertyId: fixture.propertyId, month: "2026-11"}
      );

      expect(response.error?.status).toBe("FAILED_PRECONDITION");
      expect(response.error?.message).toContain("invalid actor");
      expect(response.error?.message).not.toContain(fixture.tenant.uid);
      expect(response.error?.message).not.toContain(fixture.otherLandlord.uid);
      expect(response.error?.message).not.toContain("payment");
    }
  );

  it(
    "rejects a discontinuity between sequential expense audit snapshots",
    async () => {
      await addReportExpense(
        "report-discontinuous-audit",
        fixture.propertyId,
        fixture.landlord.uid,
        500,
        "2026-11-12",
        "active",
        [
          {
            eventType: "correction",
            version: 1,
            before: {date: "2026-11-10"},
            after: {date: "2026-11-11"},
            reason: "First correction",
          },
          {
            eventType: "correction",
            version: 2,
            before: {date: "2026-11-12"},
            after: {date: "2026-11-12"},
            reason: "Second correction",
          },
        ]
      );

      const response = await callFunction(
        "getPropertyFinancialReport",
        fixture.landlord,
        {propertyId: fixture.propertyId, month: "2026-11"}
      );

      expect(response.error?.status).toBe("FAILED_PRECONDITION");
      expect(response.error?.message)
        .toContain("discontinuous audit snapshots");
    }
  );

  it(
    "scopes queries, paginates without duplicate contributions, and uses " +
      "the approved bill, payment, and expense anchors",
    async () => {
      const billA = await addReportBill(
        "report-bill-a",
        fixture.propertyId,
        fixture.landlord.uid,
        fixture.tenant.uid,
        "due",
        1_000,
        "2000-01-01"
      );
      const billB = await addReportBill(
        "report-bill-b",
        fixture.propertyId,
        fixture.landlord.uid,
        fixture.tenant.uid,
        "paid",
        2_000,
        "2000-01-01"
      );
      await addReportBill(
        "report-bill-draft",
        fixture.propertyId,
        fixture.landlord.uid,
        fixture.tenant.uid,
        "draft",
        3_000,
        "2026-11-10"
      );
      const otherBill = await addReportBill(
        "other-report-bill",
        fixture.otherPropertyId,
        fixture.otherLandlord.uid,
        fixture.tenant.uid,
        "paid",
        9_000,
        "2000-01-01"
      );
      await addReportPayment(
        billA,
        fixture.propertyId,
        fixture.landlord.uid,
        fixture.tenant.uid,
        `report-lease-${billA}`,
        "pending_verification",
        1_000,
        "2026-11-30T18:29:59.999Z"
      );
      await addReportPayment(
        billA,
        fixture.propertyId,
        fixture.landlord.uid,
        fixture.tenant.uid,
        `report-lease-${billA}`,
        "rejected",
        1_000,
        "2026-11-12T00:00:00.000Z"
      );
      await addReportPayment(
        billB,
        fixture.propertyId,
        fixture.landlord.uid,
        fixture.tenant.uid,
        `report-lease-${billB}`,
        "verified",
        2_000,
        "2026-10-31T18:30:00.000Z"
      );
      await addReportPayment(
        otherBill,
        fixture.otherPropertyId,
        fixture.otherLandlord.uid,
        fixture.tenant.uid,
        `report-lease-${otherBill}`,
        "verified",
        9_000,
        "2026-10-31T18:30:00.000Z"
      );
      await addReportExpense(
        "report-expense-new",
        fixture.propertyId,
        fixture.landlord.uid,
        600,
        "2027-01-05",
        "archived",
        [
          {
            eventType: "creation",
            version: 0,
            after: {date: "2026-11-03"},
          },
          {
            eventType: "correction",
            version: 1,
            before: {date: "2026-11-03"},
            after: {date: "2026-12-03"},
            reason: "First date correction",
          },
          {
            eventType: "correction",
            version: 2,
            before: {date: "2026-12-03"},
            after: {date: "2027-01-05"},
            reason: "Second date correction",
          },
          {
            eventType: "archive",
            version: 3,
            before: {date: "2027-01-05"},
            after: {date: "2027-01-05"},
          },
        ]
      );
      await addReportExpense(
        "report-expense-legacy",
        fixture.propertyId,
        fixture.landlord.uid,
        700,
        "2027-01-10",
        "archived",
        [
          {
            eventType: "correction",
            version: 1,
            before: {date: "2026-11-08"},
            after: {date: "2026-12-08"},
            reason: "First legacy date correction",
          },
          {
            eventType: "correction",
            version: 2,
            before: {date: "2026-12-08"},
            after: {date: "2027-01-10"},
            reason: "Second legacy date correction",
          },
        ]
      );
      await addReportExpense(
        "other-report-expense",
        fixture.otherPropertyId,
        fixture.otherLandlord.uid,
        9_000,
        "2026-11-12",
        "active",
        []
      );

      interface ReportMetric {
        amountPaise: number;
        count: number;
      }
      interface ReportPage {
        pageKey: string;
        complete: boolean;
        cursors: Record<string, unknown>;
        pageTotals: Record<string, ReportMetric>;
      }
      const invokePage = async (
        cursors?: Record<string, unknown>
      ): Promise<ReportPage> => {
        const response = await callFunction(
          "getPropertyFinancialReport",
          fixture.landlord,
          {
            propertyId: fixture.propertyId,
            month: "2026-11",
            pageSize: 1,
            ...(cursors ? {cursors} : {}),
          }
        );
        expect(response.error).toBeUndefined();
        return response.result as unknown as ReportPage;
      };

      const firstPage = await invokePage();
      const firstPageRetry = await invokePage();
      expect(firstPageRetry.pageKey).toBe(firstPage.pageKey);

      const totals: Record<string, ReportMetric> = {};
      const pageKeys = new Set<string>();
      const accumulate = (page: ReportPage) => {
        expect(pageKeys.has(page.pageKey)).toBe(false);
        pageKeys.add(page.pageKey);
        for (const [metric, pageTotal] of Object.entries(page.pageTotals)) {
          const current = totals[metric] ?? {amountPaise: 0, count: 0};
          totals[metric] = {
            amountPaise: current.amountPaise + pageTotal.amountPaise,
            count: current.count + pageTotal.count,
          };
        }
      };

      let page = firstPage;
      for (let pageNumber = 0; pageNumber < 10; pageNumber += 1) {
        accumulate(page);
        if (page.complete) break;
        page = await invokePage(page.cursors);
      }
      expect(page.complete).toBe(true);
      expect(totals).toEqual({
        billed: {amountPaise: 3_000, count: 2},
        verifiedCollections: {amountPaise: 2_000, count: 1},
        pendingVerification: {amountPaise: 1_000, count: 1},
        outstanding: {amountPaise: 1_000, count: 1},
        overdue: {amountPaise: 1_000, count: 1},
        expenses: {amountPaise: 1_300, count: 2},
      });
    }
  );

  it(
    "fails on same-page verified duplicates without changing payment records",
    async () => {
      const billId = await addReportBill(
        "report-duplicate-same-page",
        fixture.propertyId,
        fixture.landlord.uid,
        fixture.tenant.uid,
        "due",
        1_000,
        "2026-11-10"
      );
      const firstPaymentId = await addReportPayment(
        billId,
        fixture.propertyId,
        fixture.landlord.uid,
        fixture.tenant.uid,
        `report-lease-${billId}`,
        "verified",
        1_000,
        "2026-11-10T00:00:00.000Z"
      );
      const secondPaymentId = await addReportPayment(
        billId,
        fixture.propertyId,
        fixture.landlord.uid,
        fixture.tenant.uid,
        `report-lease-${billId}`,
        "verified",
        1_000,
        "2026-11-11T00:00:00.000Z"
      );
      const paymentRefs = [
        firestore().collection("payments").doc(firstPaymentId),
        firestore().collection("payments").doc(secondPaymentId),
      ];
      const before = await Promise.all(paymentRefs.map((ref) => ref.get()));

      const response = await callFunction(
        "getPropertyFinancialReport",
        fixture.landlord,
        {
          propertyId: fixture.propertyId,
          month: "2026-11",
          pageSize: 5,
        }
      );

      expect(response.error?.status).toBe("FAILED_PRECONDITION");
      expect(response.error?.message).toContain(billId);
      expect(response.error?.message).not.toContain(firstPaymentId);
      expect(response.error?.message).not.toContain(fixture.tenant.uid);
      const after = await Promise.all(paymentRefs.map((ref) => ref.get()));
      expect(after.map((snapshot) => snapshot.data())).toEqual(
        before.map((snapshot) => snapshot.data())
      );
    }
  );

  it(
    "detects duplicates across payment pages for a historical ended lease",
    async () => {
      const billId = await addReportBill(
        "report-duplicate-across-pages",
        fixture.propertyId,
        fixture.landlord.uid,
        fixture.tenant.uid,
        "paid",
        1_000,
        "2026-11-10"
      );
      const leaseId = `report-lease-${billId}`;
      await addEndedReportLease(
        leaseId,
        fixture.propertyId,
        fixture.landlord.uid,
        fixture.tenant.uid
      );
      await addReportPayment(
        billId,
        fixture.propertyId,
        fixture.landlord.uid,
        fixture.tenant.uid,
        leaseId,
        "verified",
        1_000,
        "2026-11-10T00:00:00.000Z"
      );
      await addReportPayment(
        billId,
        fixture.propertyId,
        fixture.landlord.uid,
        fixture.tenant.uid,
        leaseId,
        "verified",
        1_000,
        "2026-11-11T00:00:00.000Z"
      );

      const firstPage = await firestore().collection("payments")
        .where("propertyId", "==", fixture.propertyId)
        .where("landlordId", "==", fixture.landlord.uid)
        .where(
          "submittedAt",
          ">=",
          admin.firestore.Timestamp.fromDate(
            new Date("2026-10-31T18:30:00.000Z")
          )
        )
        .where(
          "submittedAt",
          "<",
          admin.firestore.Timestamp.fromDate(
            new Date("2026-11-30T18:30:00.000Z")
          )
        )
        .orderBy("submittedAt", "asc")
        .orderBy(admin.firestore.FieldPath.documentId(), "asc")
        .limit(1)
        .get();
      const first = firstPage.docs[0];
      const secondPage = await firestore().collection("payments")
        .where("propertyId", "==", fixture.propertyId)
        .where("landlordId", "==", fixture.landlord.uid)
        .where(
          "submittedAt",
          ">=",
          admin.firestore.Timestamp.fromDate(
            new Date("2026-10-31T18:30:00.000Z")
          )
        )
        .where(
          "submittedAt",
          "<",
          admin.firestore.Timestamp.fromDate(
            new Date("2026-11-30T18:30:00.000Z")
          )
        )
        .orderBy("submittedAt", "asc")
        .orderBy(admin.firestore.FieldPath.documentId(), "asc")
        .startAfter(first.get("submittedAt"), first.id)
        .limit(1)
        .get();
      expect(firstPage.size).toBe(1);
      expect(secondPage.size).toBe(1);
      expect(first.get("rentChargeId")).toBe(billId);
      expect(secondPage.docs[0].get("rentChargeId")).toBe(billId);

      const response = await callFunction(
        "getPropertyFinancialReport",
        fixture.landlord,
        {
          propertyId: fixture.propertyId,
          month: "2026-11",
          pageSize: 1,
        }
      );
      expect(response.error?.status).toBe("FAILED_PRECONDITION");
      expect(response.error?.message).toContain(billId);
    }
  );

  it(
    "allows distinct charges and rejected or pending attempts with one " +
      "verified replacement",
    async () => {
      const billIds = await Promise.all(
        ["distinct", "rejected", "pending", "replacement"].map((label) =>
          addReportBill(
            `report-nonduplicate-${label}`,
            fixture.propertyId,
            fixture.landlord.uid,
            fixture.tenant.uid,
            "due",
            1_000,
            "2026-11-10"
          )
        )
      );
      const addPayment = (
        billId: string,
        status: "pending_verification" | "verified" | "rejected",
        date: string
      ) =>
        addReportPayment(
          billId,
          fixture.propertyId,
          fixture.landlord.uid,
          fixture.tenant.uid,
          `report-lease-${billId}`,
          status,
          1_000,
          date
        );
      await Promise.all([
        addPayment(billIds[0], "verified", "2026-11-01T00:00:00.000Z"),
        addPayment(billIds[1], "verified", "2026-11-02T00:00:00.000Z"),
        addPayment(billIds[1], "rejected", "2026-11-03T00:00:00.000Z"),
        addPayment(billIds[2], "verified", "2026-11-04T00:00:00.000Z"),
        addPayment(
          billIds[2],
          "pending_verification",
          "2026-11-05T00:00:00.000Z"
        ),
        addPayment(billIds[3], "rejected", "2026-11-06T00:00:00.000Z"),
        addPayment(billIds[3], "rejected", "2026-11-07T00:00:00.000Z"),
        addPayment(billIds[3], "verified", "2026-11-08T00:00:00.000Z"),
      ]);

      const response = await callFunction(
        "getPropertyFinancialReport",
        fixture.landlord,
        {
          propertyId: fixture.propertyId,
          month: "2026-11",
          pageSize: 10,
        }
      );
      expect(response.error).toBeUndefined();
      expect(response.result?.pageTotals).toMatchObject({
        verifiedCollections: {amountPaise: 4_000, count: 4},
        pendingVerification: {amountPaise: 1_000, count: 1},
      });
    }
  );

  it(
    "paginates long expense histories and preserves creation and legacy " +
      "anchors",
    async () => {
      const newEvents: Record<string, unknown>[] = [{
        documentId: "event-000",
        eventType: "creation",
        version: 0,
        after: {date: "2026-11-03"},
      }];
      let newDate = "2026-11-03";
      let newStatus: "active" | "archived" = "active";
      for (let version = 1; version <= 150; version += 1) {
        const isCorrection = version === 50 || version === 100;
        const eventType: "correction" | "archive" | "unarchive" = isCorrection ?
          "correction" : newStatus === "active" ? "archive" : "unarchive";
        const nextDate = version === 50 ?
          "2027-01-03" : version === 100 ?
            "2027-02-03" : newDate;
        newEvents.push({
          documentId: `event-${String(version).padStart(3, "0")}`,
          eventType,
          version,
          before: {date: newDate},
          after: {date: nextDate},
          ...(isCorrection ? {reason: "Reporting anchor test"} : {}),
        });
        if (!isCorrection) {
          newStatus = eventType === "archive" ? "archived" : "active";
        }
        newDate = nextDate;
      }
      await addReportExpense(
        "report-long-new-expense",
        fixture.propertyId,
        fixture.landlord.uid,
        700,
        newDate,
        "active",
        newEvents
      );

      const legacyEvents: Record<string, unknown>[] = [];
      let legacyDate = "2026-09-10";
      let legacyStatus: "active" | "archived" = "active";
      for (let version = 1; version <= 150; version += 1) {
        const isFirstCorrection = version === 101;
        const isLaterCorrection = version === 125;
        const isCorrection = isFirstCorrection || isLaterCorrection;
        const eventType: "correction" | "archive" | "unarchive" = isCorrection ?
          "correction" :
          legacyStatus === "active" ? "archive" : "unarchive";
        const nextDate = isFirstCorrection ?
          "2026-10-10" : isLaterCorrection ?
            "2027-01-10" : legacyDate;
        legacyEvents.push({
          documentId: `event-${String(version).padStart(3, "0")}`,
          eventType,
          version,
          before: {date: legacyDate},
          after: {date: nextDate},
          ...(isCorrection ? {reason: "Reporting anchor test"} : {}),
        });
        if (!isCorrection) {
          legacyStatus = eventType === "archive" ? "archived" : "active";
        }
        legacyDate = nextDate;
      }
      await addReportExpense(
        "report-long-legacy-expense",
        fixture.propertyId,
        fixture.landlord.uid,
        900,
        legacyDate,
        "active",
        legacyEvents
      );

      const november = await callFunction(
        "getPropertyFinancialReport",
        fixture.landlord,
        {propertyId: fixture.propertyId, month: "2026-11"}
      );
      const september = await callFunction(
        "getPropertyFinancialReport",
        fixture.landlord,
        {propertyId: fixture.propertyId, month: "2026-09"}
      );
      expect(november.error).toBeUndefined();
      expect(september.error).toBeUndefined();
      expect(november.result?.pageTotals).toMatchObject({
        expenses: {amountPaise: 700, count: 1},
      });
      expect(september.result?.pageTotals).toMatchObject({
        expenses: {amountPaise: 900, count: 1},
      });
    }
  );

  it(
    "fails explicitly for duplicate audit versions across pages",
    async () => {
      const events: Record<string, unknown>[] = [];
      const currentDate = "2026-11-10";
      for (let version = 1; version <= 100; version += 1) {
        events.push({
          documentId: `event-${String(version).padStart(3, "0")}`,
          eventType: version % 2 === 0 ? "unarchive" : "archive",
          version,
          before: {date: currentDate},
          after: {date: currentDate},
        });
      }
      events.push({
        documentId: "event-101",
        eventType: "archive",
        version: 100,
        before: {date: currentDate},
        after: {date: currentDate},
      });
      await addReportExpense(
        "report-duplicate-audit-version",
        fixture.propertyId,
        fixture.landlord.uid,
        500,
        currentDate,
        "active",
        events
      );

      const response = await callFunction(
        "getPropertyFinancialReport",
        fixture.landlord,
        {propertyId: fixture.propertyId, month: "2026-11"}
      );
      expect(response.error?.status).toBe("FAILED_PRECONDITION");
      expect(response.error?.message).toContain("duplicate audit versions");
    }
  );

  it(
    "fails explicitly for a missing audit version on a later page",
    async () => {
      const events: Record<string, unknown>[] = [];
      const currentDate = "2026-11-10";
      for (let version = 1; version <= 100; version += 1) {
        events.push({
          documentId: `event-${String(version).padStart(3, "0")}`,
          eventType: version % 2 === 0 ? "unarchive" : "archive",
          version,
          before: {date: currentDate},
          after: {date: currentDate},
        });
      }
      events.push({
        documentId: "event-101",
        eventType: "archive",
        before: {date: currentDate},
        after: {date: currentDate},
      });
      await addReportExpense(
        "report-missing-audit-version",
        fixture.propertyId,
        fixture.landlord.uid,
        500,
        currentDate,
        "active",
        events
      );

      const response = await callFunction(
        "getPropertyFinancialReport",
        fixture.landlord,
        {propertyId: fixture.propertyId, month: "2026-11"}
      );
      expect(response.error?.status).toBe("FAILED_PRECONDITION");
      expect(response.error?.message).toContain("audit version is invalid");
    }
  );
});
