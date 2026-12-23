import {randomUUID} from "node:crypto";
import {deleteApp, getApps, initializeApp} from "firebase-admin/app";
import {getAuth} from "firebase-admin/auth";
import {getFirestore} from "firebase-admin/firestore";

const projectId = process.env.PHASE3_PROJECT_ID ?? "demo-rently";
const authPort = process.env.PHASE3_AUTH_EMULATOR_PORT ?? "9099";
const functionsPort = process.env.PHASE3_FUNCTIONS_EMULATOR_PORT ?? "5001";
const authEmulatorUrl =
  `http://127.0.0.1:${authPort}/identitytoolkit.googleapis.com/v1/accounts:` +
  "signInWithCustomToken?key=fake-api-key";
const functionUrl =
  `http://127.0.0.1:${functionsPort}/${projectId}/us-central1/` +
  "getLandlordContactForTenant";

process.env.GCLOUD_PROJECT = projectId;
process.env.FIREBASE_CONFIG = JSON.stringify({projectId});

const app = getApps()[0] ?? initializeApp({projectId});
const db = getFirestore(app);
const auth = getAuth(app);

interface Caller {
  uid: string;
  idToken: string;
}

interface CallableResponse {
  result?: Record<string, unknown>;
  error?: {
    status: string;
    message: string;
  };
}

let tenant: Caller;
let landlord: Caller;
let propertyId: string;
let leaseId: string;

async function createCaller(role: "tenant" | "landlord"): Promise<Caller> {
  const uid = `landlord-contact-${role}-${randomUUID()}`;
  await auth.createUser({
    uid,
    email: `${uid}@example.test`,
    emailVerified: true,
  });
  await auth.setCustomUserClaims(uid, {role});

  const customToken = await auth.createCustomToken(uid);
  const response = await fetch(authEmulatorUrl, {
    method: "POST",
    headers: {"Content-Type": "application/json"},
    body: JSON.stringify({token: customToken, returnSecureToken: true}),
  });
  const result = await response.json() as {idToken?: string};
  if (!response.ok || !result.idToken) {
    throw new Error("Could not sign in the test user to the Auth emulator.");
  }
  return {uid, idToken: result.idToken};
}

async function callContact(
  caller: Caller,
  requestedPropertyId: string,
): Promise<CallableResponse> {
  const response = await fetch(functionUrl, {
    method: "POST",
    headers: {
      "Authorization": `Bearer ${caller.idToken}`,
      "Content-Type": "application/json",
    },
    body: JSON.stringify({data: {propertyId: requestedPropertyId}}),
  });
  return await response.json() as CallableResponse;
}

beforeEach(async () => {
  tenant = await createCaller("tenant");
  landlord = await createCaller("landlord");
  propertyId = `landlord-contact-property-${randomUUID()}`;
  leaseId = `landlord-contact-lease-${randomUUID()}`;

  await Promise.all([
    db.collection("users").doc(tenant.uid).set({
      uid: tenant.uid,
      role: "tenant",
      activeLeaseId: leaseId,
    }),
    db.collection("users").doc(landlord.uid).set({
      uid: landlord.uid,
      role: "landlord",
      phone: "+919876543210",
    }),
    db.collection("properties").doc(propertyId).set({
      landlordId: landlord.uid,
    }),
    db.collection("leases").doc(leaseId).set({
      tenantId: tenant.uid,
      landlordId: landlord.uid,
      propertyId,
      status: "active",
    }),
  ]);
});

afterEach(async () => {
  await Promise.all([
    db.collection("users").doc(tenant.uid).delete(),
    db.collection("users").doc(landlord.uid).delete(),
    db.collection("properties").doc(propertyId).delete(),
    db.collection("leases").doc(leaseId).delete(),
    auth.deleteUser(tenant.uid),
    auth.deleteUser(landlord.uid),
  ]);
});

afterAll(async () => {
  await deleteApp(app);
});

test("returns the onboarding phone to the tenant with an active lease", async () => {
  const response = await callContact(tenant, propertyId);

  expect(response.error).toBeUndefined();
  expect(response.result).toEqual({phone: "+919876543210"});
});

test("denies a different property and non-tenant callers", async () => {
  const wrongProperty = await callContact(tenant, "another-property");
  const landlordCaller = await callContact(landlord, propertyId);

  expect(wrongProperty.error?.status).toBe("PERMISSION_DENIED");
  expect(landlordCaller.error?.status).toBe("PERMISSION_DENIED");
});
