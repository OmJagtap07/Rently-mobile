import {createHash} from "crypto";
import {
  FieldValue,
  Timestamp,
  type Firestore,
} from "firebase-admin/firestore";
import {HttpsError} from "firebase-functions/v2/https";

import {
  paymentProofFolder,
  paymentProofMaxBytes,
  type CloudinaryGateway,
} from "./payment_upload";
import {incrementPropertyFinancialRevision} from "./financial_revision";

const depositCollection = "securityDeposits";
const attemptCollection = "securityDepositAttempts";
const utrClaimCollection = "securityDepositUtrClaims";
const idempotencyKeyPattern =
  /^[0-9a-f]{8}-[0-9a-f]{4}-[1-8][0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$/i;

interface SecurityDepositServiceOptions {
  db: Firestore;
  cloudinary?: CloudinaryGateway;
  now?: () => number;
}

interface ValidatedSubmission {
  uid: string;
  leaseId: string;
  uploadIntentId: string;
  idempotencyKey: string;
  amountPaise: number;
  transactionRef: string;
  normalizedTransactionRef: string;
}

interface ValidatedDecision {
  uid: string;
  attemptId: string;
  decision: "accept" | "reject";
  rejectionReason?: string;
}

/**
 * Checks whether a value is a non-array object.
 * @param {unknown} value Candidate input
 * @return {boolean} Whether the value is a record
 */
function isRecord(value: unknown): value is Record<string, unknown> {
  return value !== null && typeof value === "object" && !Array.isArray(value);
}

/**
 * Validates tenant submission input and normalizes its identifiers.
 * @param {?string} uid Authenticated tenant ID
 * @param {unknown} role Authenticated role claim
 * @param {unknown} input Callable payload
 * @return {ValidatedSubmission} Normalized submission
 */
function validateSubmission(
  uid: string | undefined,
  role: unknown,
  input: unknown,
): ValidatedSubmission {
  if (!uid) {
    throw new HttpsError("unauthenticated", "User must be authenticated.");
  }
  if (role !== "tenant") {
    throw new HttpsError(
      "permission-denied",
      "Only tenants can submit a security deposit.",
    );
  }
  if (!isRecord(input)) {
    throw new HttpsError(
      "invalid-argument",
      "A valid security-deposit submission is required.",
    );
  }
  const {leaseId, uploadIntentId, idempotencyKey, amountPaise, transactionRef} =
    input;
  if (
    typeof leaseId !== "string" ||
    !leaseId.trim() ||
    leaseId.includes("/")
  ) {
    throw new HttpsError("invalid-argument", "leaseId is required.");
  }
  if (
    typeof uploadIntentId !== "string" ||
    !/^[0-9a-f]{64}$/i.test(uploadIntentId)
  ) {
    throw new HttpsError(
      "invalid-argument",
      "A valid uploadIntentId is required.",
    );
  }
  if (
    typeof idempotencyKey !== "string" ||
    !idempotencyKeyPattern.test(idempotencyKey)
  ) {
    throw new HttpsError(
      "invalid-argument",
      "A valid UUID idempotency key is required.",
    );
  }
  if (
    typeof amountPaise !== "number" ||
    !Number.isSafeInteger(amountPaise) ||
    amountPaise <= 0
  ) {
    throw new HttpsError(
      "invalid-argument",
      "amountPaise must be a positive safe integer.",
    );
  }
  if (
    typeof transactionRef !== "string" ||
    !/^[A-Za-z0-9]{6,30}$/.test(transactionRef.trim())
  ) {
    throw new HttpsError(
      "invalid-argument",
      "UTR/reference must contain 6-30 ASCII alphanumeric characters.",
    );
  }
  const normalizedTransactionRef = transactionRef.trim().toUpperCase();
  return {
    uid,
    leaseId: leaseId.trim(),
    uploadIntentId: uploadIntentId.toLowerCase(),
    idempotencyKey: idempotencyKey.toLowerCase(),
    amountPaise,
    transactionRef: transactionRef.trim(),
    normalizedTransactionRef,
  };
}

/**
 * Validates an owning-landlord review payload.
 * @param {?string} uid Authenticated landlord ID
 * @param {unknown} role Authenticated role claim
 * @param {unknown} input Callable payload
 * @return {ValidatedDecision} Normalized decision
 */
function validateDecision(
  uid: string | undefined,
  role: unknown,
  input: unknown,
): ValidatedDecision {
  if (!uid) {
    throw new HttpsError("unauthenticated", "User must be authenticated.");
  }
  if (role !== "landlord") {
    throw new HttpsError(
      "permission-denied",
      "Only landlords can review security deposits.",
    );
  }
  if (!isRecord(input)) {
    throw new HttpsError(
      "invalid-argument",
      "A valid security-deposit decision is required.",
    );
  }
  const {attemptId, decision, rejectionReason} = input;
  if (
    typeof attemptId !== "string" ||
    !idempotencyKeyPattern.test(attemptId)
  ) {
    throw new HttpsError("invalid-argument", "A valid attemptId is required.");
  }
  if (decision !== "accept" && decision !== "reject") {
    throw new HttpsError(
      "invalid-argument",
      "decision must be accept or reject.",
    );
  }
  if (
    (decision === "accept" && Object.keys(input).some((key) =>
      !["attemptId", "decision"].includes(key)
    )) ||
    (decision === "reject" &&
      Object.keys(input).some((key) =>
        !["attemptId", "decision", "rejectionReason"].includes(key)
      ))
  ) {
    throw new HttpsError(
      "invalid-argument",
      "The decision contains unsupported fields.",
    );
  }
  if (
    decision === "reject" &&
    (typeof rejectionReason !== "string" ||
      rejectionReason.trim().length < 3 ||
      rejectionReason.trim().length > 500)
  ) {
    throw new HttpsError(
      "invalid-argument",
      "A rejection reason of 3-500 characters is required.",
    );
  }
  return {
    uid,
    attemptId: attemptId.toLowerCase(),
    decision,
    rejectionReason:
      decision === "reject" ? (rejectionReason as string).trim() : undefined,
  };
}

/**
 * Validates uploaded Cloudinary metadata against its scoped intent.
 * @param {Record<string, unknown>} intent Persisted upload intent
 * @param {?object} asset Cloudinary asset metadata
 * @param {number} now Current server time in milliseconds
 * @return {boolean} Whether the asset is valid for this intent
 */
function validProofAsset(
  intent: Record<string, unknown>,
  asset: Awaited<ReturnType<CloudinaryGateway["get"]>>,
  now: number,
): asset is NonNullable<typeof asset> {
  if (!asset) return false;
  const intentExpiry = intent.expiresAt;
  const permissionExpiry = intent.uploadPermissionExpiresAt;
  const createdAt = intent.createdAt;
  const uploadedAt = Date.parse(asset.createdAt);
  return (
    intent.scope === "security_deposit" &&
    intent.status === "issued" &&
    intent.folder === paymentProofFolder &&
    asset.folder === paymentProofFolder &&
    intent.resourceType === "image" &&
    asset.resourceType === "image" &&
    typeof intent.publicId === "string" &&
    asset.publicId === intent.publicId &&
    typeof intent.expectedFormat === "string" &&
    (asset.format.toLowerCase() === intent.expectedFormat.toLowerCase() ||
      (intent.expectedFormat === "jpg" &&
        asset.format.toLowerCase() === "jpeg") ||
      (intent.expectedFormat === "jpeg" &&
        asset.format.toLowerCase() === "jpg"))
  ) && Number.isSafeInteger(intent.expectedBytes) &&
    intent.expectedBytes === asset.bytes &&
    asset.bytes > 0 &&
    asset.bytes <= paymentProofMaxBytes &&
    asset.secureUrl.startsWith("https://") &&
    intentExpiry instanceof Timestamp &&
    permissionExpiry instanceof Timestamp &&
    createdAt instanceof Timestamp &&
    intentExpiry.toMillis() > now &&
    permissionExpiry.toMillis() <= intentExpiry.toMillis() &&
    permissionExpiry.toMillis() > createdAt.toMillis() &&
    Number.isFinite(uploadedAt) &&
    uploadedAt >= createdAt.toMillis() &&
    uploadedAt <= permissionExpiry.toMillis() &&
    uploadedAt <= intentExpiry.toMillis() &&
    uploadedAt <= now;
}

/**
 * Creates authenticated security-deposit submission and review operations.
 * @param {SecurityDepositServiceOptions} options Service dependencies
 * @return {object} Deposit operations
 */
export function createSecurityDepositService(
  options: SecurityDepositServiceOptions,
) {
  const {db, cloudinary} = options;
  const now = options.now ?? Date.now;

  /**
   * Creates or idempotently returns a tenant installment submission.
   * @param {?string} uid Authenticated tenant ID
   * @param {unknown} role Authenticated role claim
   * @param {unknown} input Callable payload
   * @return {Promise<object>} Submission result
   */
  async function submit(
    uid: string | undefined,
    role: unknown,
    input: unknown,
  ): Promise<{
    success: true;
    attemptId: string;
    status: "pending_verification" | "verified" | "rejected";
  }> {
    const validated = validateSubmission(uid, role, input);
    const attemptRef = db
      .collection(attemptCollection)
      .doc(validated.idempotencyKey);
    const existing = await attemptRef.get();
    if (existing.exists) {
      const attempt = existing.data()!;
      if (
        attempt.tenantId === validated.uid &&
        attempt.leaseId === validated.leaseId &&
        attempt.amountPaise === validated.amountPaise &&
        attempt.transactionRef === validated.transactionRef &&
        attempt.uploadIntentId === validated.uploadIntentId
      ) {
        if (
          !["pending_verification", "verified", "rejected"].includes(
            String(attempt.status),
          )
        ) {
          throw new HttpsError(
            "failed-precondition",
            "The previous deposit attempt has an invalid status.",
          );
        }
        return {
          success: true,
          attemptId: attemptRef.id,
          status: attempt.status as
            "pending_verification" | "verified" | "rejected",
        };
      }
      throw new HttpsError(
        "already-exists",
        "The idempotency key was already used for a different submission.",
      );
    }

    const intentRef = db
      .collection("paymentUploadIntents")
      .doc(validated.uploadIntentId);
    const intentSnapshot = await intentRef.get();
    if (!intentSnapshot.exists) {
      throw new HttpsError(
        "failed-precondition",
        "Upload intent is unavailable.",
      );
    }
    const intent = intentSnapshot.data()!;
    if (
      intent.tenantId !== validated.uid ||
      intent.leaseId !== validated.leaseId ||
      intent.securityDepositId !== validated.leaseId ||
      intent.idempotencyKey !== validated.idempotencyKey ||
      intent.scope !== "security_deposit"
    ) {
      throw new HttpsError(
        "permission-denied",
        "Upload intent does not belong to this tenant and lease.",
      );
    }
    if (!cloudinary) {
      throw new HttpsError(
        "failed-precondition",
        "Security-deposit proof upload is not configured.",
      );
    }
    const asset = await cloudinary.get(
      String(intent.publicId ?? ""),
      String(intent.folder ?? ""),
    );
    if (!validProofAsset(intent, asset, now())) {
      throw new HttpsError(
        "failed-precondition",
        "The uploaded proof does not match its valid upload intent.",
      );
    }

    const leaseRef = db.collection("leases").doc(validated.leaseId);
    const depositRef = db.collection(depositCollection).doc(validated.leaseId);
    const userRef = db.collection("users").doc(validated.uid);
    const propertyRef = db.collection("properties").doc(
      String(intent.propertyId ?? ""),
    );
    const normalizedUtrHash = createHash("sha256")
      .update(validated.normalizedTransactionRef, "utf8")
      .digest("hex");
    const utrClaimRef = db
      .collection(utrClaimCollection)
      .doc(normalizedUtrHash);
    const uploadedAt = Timestamp.fromDate(new Date(asset.createdAt));
    const submittedAt = FieldValue.serverTimestamp();

    await db.runTransaction(async (transaction) => {
      const [
        leaseSnapshot,
        depositSnapshot,
        userSnapshot,
        propertySnapshot,
        currentIntentSnapshot,
        currentAttemptSnapshot,
        utrClaimSnapshot,
      ] = await Promise.all([
        transaction.get(leaseRef),
        transaction.get(depositRef),
        transaction.get(userRef),
        transaction.get(propertyRef),
        transaction.get(intentRef),
        transaction.get(attemptRef),
        transaction.get(utrClaimRef),
      ]);
      if (currentAttemptSnapshot.exists) {
        const current = currentAttemptSnapshot.data()!;
        if (
          current.tenantId === validated.uid &&
          current.leaseId === validated.leaseId &&
          current.amountPaise === validated.amountPaise &&
          current.transactionRef === validated.transactionRef &&
          current.uploadIntentId === validated.uploadIntentId
        ) {
          return;
        }
        throw new HttpsError(
          "already-exists",
          "The idempotency key was already used for a different submission.",
        );
      }
      if (
        !leaseSnapshot.exists ||
        !depositSnapshot.exists ||
        !userSnapshot.exists ||
        !propertySnapshot.exists ||
        !currentIntentSnapshot.exists
      ) {
        throw new HttpsError(
          "failed-precondition",
          "A linked lease, deposit, user, property, or upload intent " +
            "is unavailable.",
        );
      }
      const lease = leaseSnapshot.data()!;
      const deposit = depositSnapshot.data()!;
      const property = propertySnapshot.data()!;
      const currentIntent = currentIntentSnapshot.data()!;
      if (
        userSnapshot.get("role") !== "tenant" ||
        userSnapshot.get("activeLeaseId") !== validated.leaseId ||
        lease.status !== "active" ||
        lease.tenantId !== validated.uid ||
        property.landlordId !== lease.landlordId ||
        currentIntent.status !== "issued" ||
        currentIntent.scope !== "security_deposit" ||
        currentIntent.tenantId !== validated.uid ||
        currentIntent.leaseId !== validated.leaseId ||
        currentIntent.idempotencyKey !== validated.idempotencyKey ||
        currentIntent.publicId !== intent.publicId
      ) {
        throw new HttpsError(
          "permission-denied",
          "The authenticated tenant or proof is no longer authorized.",
        );
      }
      if (
        deposit.leaseId !== validated.leaseId ||
        deposit.tenantId !== validated.uid ||
        deposit.landlordId !== lease.landlordId ||
        deposit.propertyId !== lease.propertyId ||
        deposit.unitId !== lease.unitId ||
        !Number.isSafeInteger(deposit.amountRequiredPaise) ||
        !Number.isSafeInteger(deposit.amountVerifiedPaise) ||
        deposit.amountRequiredPaise <= 0 ||
        deposit.amountVerifiedPaise < 0 ||
        deposit.amountVerifiedPaise >= deposit.amountRequiredPaise
      ) {
        throw new HttpsError(
          "failed-precondition",
          "The security-deposit balance is invalid or already settled.",
        );
      }
      if (typeof deposit.pendingAttemptId === "string") {
        throw new HttpsError(
          "failed-precondition",
          "A deposit submission is already awaiting landlord review.",
        );
      }
      const remaining =
        deposit.amountRequiredPaise - deposit.amountVerifiedPaise;
      if (validated.amountPaise > remaining) {
        throw new HttpsError(
          "failed-precondition",
          "The submitted amount exceeds the remaining security deposit.",
        );
      }
      if (
        !validProofAsset(currentIntent, asset, now()) ||
        currentIntent.expectedBytes !== asset.bytes
      ) {
        throw new HttpsError(
          "failed-precondition",
          "The uploaded proof no longer matches its valid upload intent.",
        );
      }
      if (utrClaimSnapshot.exists) {
        throw new HttpsError(
          "already-exists",
          "This UTR/reference has already been submitted.",
        );
      }

      const proof = {
        provider: "cloudinary",
        publicId: asset.publicId,
        folder: asset.folder,
        resourceType: "image",
        format: asset.format,
        bytes: asset.bytes,
        secureUrl: asset.secureUrl,
        uploadedAt,
        uploadIntentId: validated.uploadIntentId,
      };
      const eventRef = attemptRef.collection("events").doc("submitted");
      transaction.create(attemptRef, {
        leaseId: validated.leaseId,
        securityDepositId: validated.leaseId,
        tenantId: validated.uid,
        landlordId: lease.landlordId,
        propertyId: lease.propertyId,
        unitId: lease.unitId,
        tenantName: typeof lease.tenantName === "string" ?
          lease.tenantName :
          "",
        propertyName: typeof lease.propertyName === "string" ?
          lease.propertyName :
          "",
        roomNumber: typeof lease.roomNumber === "string" ?
          lease.roomNumber :
          "",
        amountPaise: validated.amountPaise,
        transactionRef: validated.transactionRef,
        idempotencyKey: validated.idempotencyKey,
        uploadIntentId: validated.uploadIntentId,
        proof,
        status: "pending_verification",
        submittedAt,
        createdAt: submittedAt,
        updatedAt: submittedAt,
      });
      transaction.create(eventRef, {
        type: "submitted",
        actorId: validated.uid,
        amountPaise: validated.amountPaise,
        at: submittedAt,
      });
      transaction.create(utrClaimRef, {
        attemptId: attemptRef.id,
        leaseId: validated.leaseId,
        createdAt: submittedAt,
      });
      transaction.update(depositRef, {
        pendingAttemptId: attemptRef.id,
        status: "pending_verification",
        updatedAt: submittedAt,
      });
      transaction.update(intentRef, {
        status: "consumed",
        consumedByDepositAttemptId: attemptRef.id,
        updatedAt: submittedAt,
      });
      incrementPropertyFinancialRevision(
        transaction,
        propertyRef,
        propertySnapshot,
        lease.propertyId,
      );
    });

    return {
      success: true,
      attemptId: attemptRef.id,
      status: "pending_verification",
    };
  }

  /**
   * Applies an idempotent owning-landlord deposit decision.
   * @param {?string} uid Authenticated landlord ID
   * @param {unknown} role Authenticated role claim
   * @param {unknown} input Callable payload
   * @return {Promise<object>} Review result
   */
  async function review(
    uid: string | undefined,
    role: unknown,
    input: unknown,
  ): Promise<{
    success: true;
    attemptId: string;
    decision: "accept" | "reject";
    depositStatus: "unpaid" | "partially_received" | "received";
  }> {
    const validated = validateDecision(uid, role, input);
    const attemptRef = db
      .collection(attemptCollection)
      .doc(validated.attemptId);
    return db.runTransaction(async (transaction) => {
      const attemptSnapshot = await transaction.get(attemptRef);
      if (!attemptSnapshot.exists) {
        throw new HttpsError(
          "not-found",
          "Security-deposit attempt not found.",
        );
      }
      const attempt = attemptSnapshot.data()!;
      const leaseId = attempt.leaseId;
      if (typeof leaseId !== "string" || !leaseId) {
        throw new HttpsError(
          "failed-precondition",
          "Deposit attempt ownership data is incomplete.",
        );
      }
      const depositRef = db.collection(depositCollection).doc(leaseId);
      const leaseRef = db.collection("leases").doc(leaseId);
      const propertyRef = db.collection("properties").doc(
        String(attempt.propertyId ?? ""),
      );
      const landlordRef = db.collection("users").doc(validated.uid);
      const tenantRef = db
        .collection("users")
        .doc(String(attempt.tenantId ?? ""));
      const eventRef = attemptRef.collection("events").doc(
        validated.decision === "accept" ? "verified" : "rejected",
      );
      const [
        depositSnapshot,
        leaseSnapshot,
        propertySnapshot,
        landlordSnapshot,
        tenantSnapshot,
        eventSnapshot,
      ] = await Promise.all([
        transaction.get(depositRef),
        transaction.get(leaseRef),
        transaction.get(propertyRef),
        transaction.get(landlordRef),
        transaction.get(tenantRef),
        transaction.get(eventRef),
      ]);
      if (
        !depositSnapshot.exists ||
        !leaseSnapshot.exists ||
        !propertySnapshot.exists ||
        !landlordSnapshot.exists ||
        !tenantSnapshot.exists
      ) {
        throw new HttpsError(
          "failed-precondition",
          "A linked deposit, lease, property, or user is unavailable.",
        );
      }
      const deposit = depositSnapshot.data()!;
      const lease = leaseSnapshot.data()!;
      const property = propertySnapshot.data()!;
      if (
        attempt.landlordId !== validated.uid ||
        deposit.landlordId !== validated.uid ||
        lease.landlordId !== validated.uid ||
        property.landlordId !== validated.uid ||
        landlordSnapshot.get("role") !== "landlord"
      ) {
        throw new HttpsError(
          "permission-denied",
          "Only the owning landlord can review this deposit attempt.",
        );
      }
      if (
        attempt.securityDepositId !== leaseId ||
        attempt.leaseId !== leaseId ||
        attempt.tenantId !== lease.tenantId ||
        attempt.propertyId !== lease.propertyId ||
        attempt.unitId !== lease.unitId ||
        deposit.leaseId !== leaseId ||
        deposit.tenantId !== lease.tenantId ||
        deposit.propertyId !== lease.propertyId ||
        deposit.unitId !== lease.unitId ||
        tenantSnapshot.get("role") !== "tenant"
      ) {
        throw new HttpsError(
          "failed-precondition",
          "Deposit, lease, and user ownership records are inconsistent.",
        );
      }
      if (attempt.status !== "pending_verification") {
        const priorDecision = attempt.status === "verified" ? "accept" :
          attempt.status === "rejected" ? "reject" : null;
        if (
          priorDecision === validated.decision &&
          attempt.reviewedBy === validated.uid
        ) {
          return {
            success: true as const,
            attemptId: attemptRef.id,
            decision: validated.decision,
            depositStatus: deposit.status as
              "unpaid" | "partially_received" | "received",
          };
        }
        throw new HttpsError(
          "failed-precondition",
          "This deposit attempt is no longer awaiting review.",
        );
      }
      if (eventSnapshot.exists) {
        throw new HttpsError(
          "failed-precondition",
          "A final decision event already exists for this attempt.",
        );
      }
      if (
        deposit.pendingAttemptId !== attemptRef.id ||
        !Number.isSafeInteger(deposit.amountRequiredPaise) ||
        !Number.isSafeInteger(deposit.amountVerifiedPaise) ||
        !Number.isSafeInteger(attempt.amountPaise) ||
        deposit.amountVerifiedPaise < 0 ||
        attempt.amountPaise <= 0 ||
        attempt.amountPaise > deposit.amountRequiredPaise -
          deposit.amountVerifiedPaise
      ) {
        throw new HttpsError(
          "failed-precondition",
          "The deposit balance or pending attempt is inconsistent.",
        );
      }

      let depositStatus: "unpaid" | "partially_received" | "received";
      if (validated.decision === "accept") {
        const verifiedAmount =
          deposit.amountVerifiedPaise + attempt.amountPaise;
        depositStatus = verifiedAmount >= deposit.amountRequiredPaise ?
          "received" :
          "partially_received";
        transaction.update(depositRef, {
          amountVerifiedPaise: verifiedAmount,
          status: depositStatus,
          pendingAttemptId: FieldValue.delete(),
          updatedAt: FieldValue.serverTimestamp(),
        });
        transaction.update(attemptRef, {
          status: "verified",
          reviewDecision: "accept",
          reviewedBy: validated.uid,
          reviewedAt: FieldValue.serverTimestamp(),
          updatedAt: FieldValue.serverTimestamp(),
        });
        transaction.create(eventRef, {
          type: "verified",
          actorId: validated.uid,
          amountPaise: attempt.amountPaise,
          at: FieldValue.serverTimestamp(),
        });
      } else {
        depositStatus = deposit.amountVerifiedPaise > 0 ?
          "partially_received" :
          "unpaid";
        transaction.update(depositRef, {
          status: depositStatus,
          pendingAttemptId: FieldValue.delete(),
          updatedAt: FieldValue.serverTimestamp(),
        });
        transaction.update(attemptRef, {
          status: "rejected",
          reviewDecision: "reject",
          rejectionReason: validated.rejectionReason,
          reviewedBy: validated.uid,
          reviewedAt: FieldValue.serverTimestamp(),
          updatedAt: FieldValue.serverTimestamp(),
        });
        transaction.create(eventRef, {
          type: "rejected",
          actorId: validated.uid,
          amountPaise: attempt.amountPaise,
          rejectionReason: validated.rejectionReason,
          at: FieldValue.serverTimestamp(),
        });
      }
      incrementPropertyFinancialRevision(
        transaction,
        propertyRef,
        propertySnapshot,
        String(attempt.propertyId),
      );
      return {
        success: true as const,
        attemptId: attemptRef.id,
        decision: validated.decision,
        depositStatus,
      };
    });
  }

  return {submit, review};
}
