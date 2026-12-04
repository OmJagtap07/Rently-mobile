const projectId = `demo-rently-deposit-${process.pid}`;
const firestoreEmulatorPort =
  process.env.PHASE3_FIRESTORE_EMULATOR_PORT ?? "8080";

process.env.GCLOUD_PROJECT = projectId;
process.env.FIREBASE_CONFIG = JSON.stringify({projectId});
process.env.FIRESTORE_EMULATOR_HOST = `127.0.0.1:${firestoreEmulatorPort}`;

import {createHash, randomUUID} from "crypto";
import type {Firestore} from "firebase-admin/firestore";
import {
  createPaymentUploadService,
  paymentProofFolder,
  type CloudinaryAsset,
  type CloudinaryGateway,
} from "./payment_upload";
import {createSecurityDepositService} from "./security_deposit";

jest.setTimeout(30000);

interface Fixture {
  tenantId: string;
  otherTenantId: string;
  landlordId: string;
  otherLandlordId: string;
  propertyId: string;
  unitId: string;
  leaseId: string;
}

let admin: typeof import("firebase-admin");
let db: Firestore;
let fixture: Fixture;
let nowMs: number;
let assets: Map<string, CloudinaryAsset>;
let service: ReturnType<typeof createSecurityDepositService>;

/**
 * Creates a Cloudinary stub backed by the test asset map.
 * @return {CloudinaryGateway} Test gateway
 */
function createMockCloudinary(): CloudinaryGateway {
  return {
    async upload() {
      throw new Error("Not used by this test.");
    },
    async get(publicId, folder) {
      const asset = assets.get(publicId);
      if (!asset || asset.folder !== folder) return null;
      return asset;
    },
    async delete() {},
  };
}

/**
 * Seeds a valid lease-scoped proof intent and Cloudinary asset.
 * @param {object} options Intent and proof overrides
 * @return {Promise<object>} Intent identifiers
 */
async function seedUploadIntent({
  key = randomUUID(),
  transactionRef = "UTR00001",
  format = "png",
  bytes = 100,
}: {
  key?: string;
  transactionRef?: string;
  format?: string;
  bytes?: number;
} = {}): Promise<{key: string; intentId: string; transactionRef: string}> {
  const normalizedKey = key.toLowerCase();
  const intentId = createHash("sha256")
    .update(
      `security-deposit:${fixture.leaseId}:${normalizedKey}`,
      "utf8",
    )
    .digest("hex");
  const publicId = `deposit-proof-${randomUUID()}`;
  const createdAt = new Date(nowMs - 60_000);
  const asset: CloudinaryAsset = {
    publicId,
    folder: paymentProofFolder,
    resourceType: "image",
    format,
    bytes,
    secureUrl:
      `https://res.cloudinary.com/test/image/upload/${publicId}.${format}`,
    createdAt: new Date(nowMs - 30_000).toISOString(),
  };
  assets.set(publicId, asset);
  await db.collection("paymentUploadIntents").doc(intentId).set({
    scope: "security_deposit",
    tenantId: fixture.tenantId,
    leaseId: fixture.leaseId,
    securityDepositId: fixture.leaseId,
    landlordId: fixture.landlordId,
    propertyId: fixture.propertyId,
    unitId: fixture.unitId,
    idempotencyKey: normalizedKey,
    publicId,
    folder: paymentProofFolder,
    resourceType: "image",
    expectedFormat: format,
    expectedBytes: bytes,
    status: "issued",
    createdAt: admin.firestore.Timestamp.fromDate(createdAt),
    uploadPermissionExpiresAt: admin.firestore.Timestamp.fromMillis(
      nowMs + 4 * 60_000,
    ),
    expiresAt: admin.firestore.Timestamp.fromMillis(nowMs + 14 * 60_000),
  });
  return {key: normalizedKey, intentId, transactionRef};
}

/**
 * Submits one proof-backed installment using the test service.
 * @param {number} amountPaise Installment amount
 * @param {string} transactionRef UTR/reference value
 * @param {string} key Idempotency UUID
 * @return {Promise<object>} Attempt identifiers
 */
async function submitAttempt(
  amountPaise: number,
  transactionRef: string,
  key = randomUUID(),
): Promise<{attemptId: string; key: string}> {
  const intent = await seedUploadIntent({key, transactionRef});
  const result = await service.submit("tenant-deposit", "tenant", {
    leaseId: fixture.leaseId,
    uploadIntentId: intent.intentId,
    idempotencyKey: intent.key,
    amountPaise,
    transactionRef,
  });
  return {attemptId: result.attemptId, key: intent.key};
}

beforeAll(async () => {
  const firebaseAdmin = await import("firebase-admin");
  admin = firebaseAdmin.default;
  if (!admin.apps.length) admin.initializeApp({projectId});
  db = admin.firestore();
});

beforeEach(async () => {
  nowMs = Date.now();
  assets = new Map();
  fixture = {
    tenantId: "tenant-deposit",
    otherTenantId: "other-tenant-deposit",
    landlordId: "landlord-deposit",
    otherLandlordId: "other-landlord-deposit",
    propertyId: `property-${randomUUID()}`,
    unitId: `unit-${randomUUID()}`,
    leaseId: `lease-${randomUUID()}`,
  };
  const now = admin.firestore.FieldValue.serverTimestamp();
  await Promise.all([
    db.collection("users").doc(fixture.tenantId).set({
      uid: fixture.tenantId,
      role: "tenant",
      activeLeaseId: fixture.leaseId,
    }),
    db.collection("users").doc(fixture.otherTenantId).set({
      uid: fixture.otherTenantId,
      role: "tenant",
    }),
    db.collection("users").doc(fixture.landlordId).set({
      uid: fixture.landlordId,
      role: "landlord",
    }),
    db.collection("users").doc(fixture.otherLandlordId).set({
      uid: fixture.otherLandlordId,
      role: "landlord",
    }),
    db.collection("properties").doc(fixture.propertyId).set({
      landlordId: fixture.landlordId,
      upiId: "rently@okaxis",
      upiQrImageUrl: "https://example.com/property-qr.png",
      upiDisplayName: "Rently Property",
      financialRevision: 0,
      createdAt: now,
      updatedAt: now,
    }),
    db.collection("leases").doc(fixture.leaseId).set({
      tenantId: fixture.tenantId,
      landlordId: fixture.landlordId,
      propertyId: fixture.propertyId,
      unitId: fixture.unitId,
      tenantName: "Deposit Tenant",
      propertyName: "Deposit Property",
      roomNumber: "A1",
      status: "active",
      createdAt: now,
      updatedAt: now,
    }),
    db.collection("securityDeposits").doc(fixture.leaseId).set({
      leaseId: fixture.leaseId,
      tenantId: fixture.tenantId,
      landlordId: fixture.landlordId,
      propertyId: fixture.propertyId,
      unitId: fixture.unitId,
      amountRequiredPaise: 100_000,
      amountVerifiedPaise: 0,
      status: "unpaid",
      createdAt: now,
      updatedAt: now,
    }),
  ]);
  service = createSecurityDepositService({
    db,
    cloudinary: createMockCloudinary(),
    now: () => nowMs,
  });
});

afterEach(async () => {
  const attempts = await db.collection("securityDepositAttempts")
    .where("leaseId", "==", fixture.leaseId)
    .get();
  for (const attempt of attempts.docs) {
    const events = await attempt.ref.collection("events").get();
    const batch = db.batch();
    events.docs.forEach((event) => batch.delete(event.ref));
    batch.delete(attempt.ref);
    await batch.commit();
  }
  const claims = await db.collection("securityDepositUtrClaims")
    .where("leaseId", "==", fixture.leaseId)
    .get();
  const intents = await db.collection("paymentUploadIntents")
    .where("leaseId", "==", fixture.leaseId)
    .get();
  const batch = db.batch();
  claims.docs.forEach((claim) => batch.delete(claim.ref));
  intents.docs.forEach((intent) => batch.delete(intent.ref));
  await batch.commit();
  await Promise.all([
    db.collection("securityDeposits").doc(fixture.leaseId).delete(),
    db.collection("leases").doc(fixture.leaseId).delete(),
    db.collection("properties").doc(fixture.propertyId).delete(),
    db.collection("users").doc(fixture.tenantId).delete(),
    db.collection("users").doc(fixture.otherTenantId).delete(),
    db.collection("users").doc(fixture.landlordId).delete(),
    db.collection("users").doc(fixture.otherLandlordId).delete(),
  ]);
});

describe("security-deposit installment lifecycle", () => {
  it(
    "prepares scoped proof upload only for the tenant's active lease",
    async () => {
      const uploadService = createPaymentUploadService({
        db,
        cloudinary: createMockCloudinary(),
        uploadUrl: "https://functions.example.test/uploadPaymentProof",
        tokenSecret: "security-deposit-test-secret-at-least-32-bytes",
        now: () => nowMs,
      },
      );
      const result = await uploadService.prepareSecurityDeposit(
        fixture.tenantId,
        "tenant",
        {
          leaseId: fixture.leaseId,
          idempotencyKey: randomUUID(),
          recipientNameConfirmed: true,
          format: "png",
          bytes: 100,
        },
      );
      const intent = await db.collection("paymentUploadIntents")
        .doc(result.uploadIntentId)
        .get();
      expect(result.uploadUrl).toContain("uploadPaymentProof");
      expect(result.uploadToken).toBeTruthy();
      expect(intent.data()).toMatchObject({
        scope: "security_deposit",
        tenantId: fixture.tenantId,
        leaseId: fixture.leaseId,
        securityDepositId: fixture.leaseId,
        status: "issued",
        expectedFormat: "png",
        expectedBytes: 100,
      });
      await expect(uploadService.prepareSecurityDeposit(
        fixture.otherTenantId,
        "tenant",
        {
          leaseId: fixture.leaseId,
          idempotencyKey: randomUUID(),
          recipientNameConfirmed: true,
          format: "png",
          bytes: 100,
        },
      )).rejects.toMatchObject({code: "permission-denied"});
      await expect(service.submit(fixture.otherTenantId, "tenant", {
        leaseId: fixture.leaseId,
        uploadIntentId: result.uploadIntentId,
        idempotencyKey: intent.get("idempotencyKey"),
        amountPaise: 100,
        transactionRef: "UTR00009",
      })).rejects.toMatchObject({code: "permission-denied"});
    });

  it(
    "does not prepare proof for a lease that is no longer active",
    async () => {
      await db.collection("leases").doc(fixture.leaseId).update({
        status: "ended",
      },
      );
      const uploadService = createPaymentUploadService({
        db,
        cloudinary: createMockCloudinary(),
        uploadUrl: "https://functions.example.test/uploadPaymentProof",
        tokenSecret: "security-deposit-test-secret-at-least-32-bytes",
        now: () => nowMs,
      });

      await expect(uploadService.prepareSecurityDeposit(
        fixture.tenantId,
        "tenant",
        {
          leaseId: fixture.leaseId,
          idempotencyKey: randomUUID(),
          recipientNameConfirmed: true,
          format: "png",
          bytes: 100,
        },
      )).rejects.toMatchObject({code: "permission-denied"});
    });
  it(
    "submits a partial installment idempotently without marking it received",
    async () => {
      const intent = await seedUploadIntent({transactionRef: "UTR00001"});
      const input = {
        leaseId: fixture.leaseId,
        uploadIntentId: intent.intentId,
        idempotencyKey: intent.key,
        amountPaise: 25_000,
        transactionRef: intent.transactionRef,
      };
      const first = await service.submit("tenant-deposit", "tenant", input);
      const retry = await service.submit("tenant-deposit", "tenant", input);
      const [deposit, attempt, events, property] = await Promise.all([
        db.collection("securityDeposits").doc(fixture.leaseId).get(),
        db.collection("securityDepositAttempts").doc(first.attemptId).get(),
        db.collection("securityDepositAttempts").doc(first.attemptId)
          .collection("events").get(),
        db.collection("properties").doc(fixture.propertyId).get(),
      ]);

      expect(first).toMatchObject({
        success: true,
        attemptId: retry.attemptId,
        status: "pending_verification",
      });
      expect(deposit.data()).toMatchObject({
        amountVerifiedPaise: 0,
        status: "pending_verification",
        pendingAttemptId: first.attemptId,
      });
      expect(attempt.data()).toMatchObject({
        amountPaise: 25_000,
        status: "pending_verification",
        transactionRef: "UTR00001",
        tenantId: fixture.tenantId,
        landlordId: fixture.landlordId,
      });
      expect(
        events.docs.map((event) => event.data().type),
      ).toEqual(["submitted"]);
      expect(property.get("financialRevision")).toBe(1);
    },
  );

  it(
    "keeps rejected attempts and accepts a replacement without counting " +
      "rejected funds",
    async () => {
      const first = await submitAttempt(25_000, "UTR00002");
      const rejected = await service.review("landlord-deposit", "landlord", {
        attemptId: first.attemptId,
        decision: "reject",
        rejectionReason: "Proof is unreadable",
      });
      const firstAttempt = await db.collection("securityDepositAttempts")
        .doc(first.attemptId)
        .get();
      expect(rejected.depositStatus).toBe("unpaid");
      expect(firstAttempt.get("status")).toBe("rejected");
      expect(firstAttempt.get("rejectionReason")).toBe("Proof is unreadable");

      const replacement = await submitAttempt(40_000, "UTR00003");
      const accepted = await service.review("landlord-deposit", "landlord", {
        attemptId: replacement.attemptId,
        decision: "accept",
      });
      const acceptedRetry = await service.review(
        "landlord-deposit",
        "landlord",
        {attemptId: replacement.attemptId, decision: "accept"},
      );
      const deposit = await db.collection("securityDeposits")
        .doc(fixture.leaseId)
        .get();
      expect(deposit.data()).toMatchObject({
        amountVerifiedPaise: 40_000,
        status: "partially_received",
      });
      expect(acceptedRetry).toEqual(accepted);
      expect((await db.collection("properties")
        .doc(fixture.propertyId).get()).get("financialRevision")).toBe(4);
      expect((await db.collection("securityDepositAttempts")
        .doc(first.attemptId).get()).get("status")).toBe("rejected");
    },
  );

  it(
    "allows installments up to the remaining balance and rejects " +
      "duplicate UTRs",
    async () => {
      const first = await submitAttempt(60_000, "UTR00004");
      await service.review("landlord-deposit", "landlord", {
        attemptId: first.attemptId,
        decision: "accept",
      });
      const duplicateRef = await seedUploadIntent({
        transactionRef: "UTR00004",
      });
      await expect(service.submit("tenant-deposit", "tenant", {
        leaseId: fixture.leaseId,
        uploadIntentId: duplicateRef.intentId,
        idempotencyKey: duplicateRef.key,
        amountPaise: 1,
        transactionRef: duplicateRef.transactionRef,
      })).rejects.toMatchObject({code: "already-exists"});

      const second = await submitAttempt(40_000, "UTR00005");
      const result = await service.review("landlord-deposit", "landlord", {
        attemptId: second.attemptId,
        decision: "accept",
      });
      expect(result.depositStatus).toBe("received");
      expect((await db.collection("securityDeposits")
        .doc(fixture.leaseId).get()).get("amountVerifiedPaise")).toBe(100_000);
    },
  );

  it(
    "blocks another pending attempt, over-balance submissions, and " +
      "non-owning review",
    async () => {
      const first = await submitAttempt(50_000, "UTR00006");
      await expect(submitAttempt(10_000, "UTR00007"))
        .rejects.toMatchObject({code: "failed-precondition"});
      await expect(service.review(fixture.otherLandlordId, "landlord", {
        attemptId: first.attemptId,
        decision: "accept",
      })).rejects.toMatchObject({code: "permission-denied"});
      await service.review(fixture.landlordId, "landlord", {
        attemptId: first.attemptId,
        decision: "accept",
      });
      await expect(submitAttempt(50_001, "UTR00008"))
        .rejects.toMatchObject({code: "failed-precondition"});
    },
  );
});
