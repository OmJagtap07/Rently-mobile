import {createHash, createHmac, timingSafeEqual} from "crypto";
import {isDeepStrictEqual} from "node:util";
import {logger, setGlobalOptions} from "firebase-functions";
import {
  onCall,
  onRequest,
  HttpsError,
  type CallableRequest,
} from "firebase-functions/v2/https";
import {onSchedule} from "firebase-functions/v2/scheduler";
import {onDocumentCreated} from "firebase-functions/v2/firestore";
import {defineSecret} from "firebase-functions/params";
import {initializeApp, getApps} from "firebase-admin/app";
import {
  getFirestore,
  FieldPath,
  FieldValue,
  Timestamp,
} from "firebase-admin/firestore";
import {getAuth} from "firebase-admin/auth";
import {getMessaging} from "firebase-admin/messaging";
import {
  deliverNotificationToDevice,
  deviceTokenDocumentId,
  createRentChargeNotification,
  expandNotificationDeliveries,
  recoverNotificationDeliveries as recoverNotificationDeliveryTasks,
  resolveRentChargeLifecycleStatus,
  run1stTenantNotifications,
  run25thLandlordReminder,
} from "./billing_notifications";
import {
  billingCycleDate,
  billingMonthForCycleDate,
  defaultBillingCycleSettings,
  effectiveBillingCycleDay,
  isValidBillingCycleSettings,
} from "./billing_cycle";
import {
  createCloudinaryGateway,
  createPaymentUploadHttpHandler,
  createPaymentUploadService,
  type CreateUpiPaymentInput,
  type PreparePaymentUploadInput,
  type PrepareSecurityDepositUploadInput,
  type UndoPaymentReviewInput,
  type VerifyUpiPaymentInput,
} from "./payment_upload";
import {
  createPropertyQrUploadHttpHandler,
  createPropertyQrUploadService,
} from "./property_qr_upload";
import {createSecurityDepositService} from "./security_deposit";
import {
  addReportExpenseAuditEvent,
  assertNoDuplicateVerifiedPayments,
  calculateBilledTotals,
  calculateBillBalanceTotals,
  calculateExpenseTotals,
  calculatePaymentTotals,
  calculateSecurityDepositTotals,
  createReportExpenseAuditHistory,
  FinancialReportDataError,
  getIstMonthBounds,
  resolveReportExpenseAuditAnchor,
  type ReportBill,
  type ReportExpense,
  type ReportExpenseAuditEvent,
  type ReportPayment,
  type ReportSecurityDepositAttempt,
} from "./financial_reporting";
import {
  createFinancialRevisionGuard,
  incrementPropertyFinancialRevision,
  readPropertyFinancialRevision,
} from "./financial_revision";
import {
  isValidIsoDateOnly,
  isValidRentDueDay,
  rentDueDateForBillingMonth,
  resolveRentDueDay,
} from "./rent_due_dates";

if (!getApps().length) {
  initializeApp();
}

const db = getFirestore();
const auth = getAuth();

setGlobalOptions({maxInstances: 10});

const cloudinaryCloudName = defineSecret("CLOUDINARY_CLOUD_NAME");
const cloudinaryApiKey = defineSecret("CLOUDINARY_API_KEY");
const cloudinaryApiSecret = defineSecret("CLOUDINARY_API_SECRET");
const paymentUploadTokenSecret = defineSecret("PAYMENT_UPLOAD_TOKEN_SECRET");
const functionsRegion = "us-central1";

/**
 * Returns the fixed upload endpoint URL for the active project or emulator.
 * @param {CallableRequest<PreparePaymentUploadInput>} request Callable request
 * @return {string} HTTPS production URL or local emulator URL
 */
function paymentProofUploadUrl(
  request: CallableRequest<
    PreparePaymentUploadInput | PrepareSecurityDepositUploadInput
  >,
): string {
  const projectId = getApps()[0]?.options.projectId;
  if (typeof projectId !== "string" || projectId.length === 0) {
    throw new Error("Firebase project ID is unavailable.");
  }
  if (process.env.FUNCTIONS_EMULATOR === "true") {
    const protocol = request.rawRequest.protocol;
    const host = request.rawRequest.get("host");
    if (
      (protocol !== "http" && protocol !== "https") ||
      typeof host !== "string" ||
      host.length === 0
    ) {
      throw new Error("Functions emulator request origin is unavailable.");
    }
    return new URL(
      `/${projectId}/${functionsRegion}/uploadPaymentProof`,
      `${protocol}://${host}`,
    ).toString();
  }
  if (process.env.PUBLIC_BASE_URL) {
    return `${process.env.PUBLIC_BASE_URL}/uploadPaymentProof`;
  }
  return `https://${functionsRegion}-${projectId}.cloudfunctions.net/uploadPaymentProof`;
}

/**
 * Returns the fixed upload endpoint URL for the active project or emulator.
 * @param {CallableRequest} request Authenticated callable request
 * @return {string} HTTPS production URL or local emulator URL
 */
function propertyQrImageUploadUrl(request: CallableRequest): string {
  const projectId = getApps()[0]?.options.projectId;
  if (typeof projectId !== "string" || projectId.length === 0) {
    throw new Error("Firebase project ID is unavailable.");
  }
  if (process.env.FUNCTIONS_EMULATOR === "true") {
    const protocol = request.rawRequest.protocol;
    const host = request.rawRequest.get("host");
    if (
      (protocol !== "http" && protocol !== "https") ||
      typeof host !== "string" ||
      host.length === 0
    ) {
      throw new Error("Functions emulator request origin is unavailable.");
    }
    return new URL(
      `/${projectId}/${functionsRegion}/uploadPropertyQrImage`,
      `${protocol}://${host}`,
    ).toString();
  }
  if (process.env.PUBLIC_BASE_URL) {
    return `${process.env.PUBLIC_BASE_URL}/uploadPropertyQrImage`;
  }
  return `https://${functionsRegion}-${projectId}.cloudfunctions.net/uploadPropertyQrImage`;
}

type UserRole = "landlord" | "tenant";

/**
 * Throws when a caller's email is unverified or role claim is insufficient.
 * @param {unknown} token Firebase ID token claims
 * @param {UserRole} expectedRole Required role for the callable
 * @return {void}
 */
function requireRole(
  token: Record<string, unknown>,
  expectedRole: UserRole,
): void {
  if (token.email_verified !== true) {
    throw new HttpsError(
      "permission-denied",
      "Verify your email address before using Rently.",
    );
  }
  if (token.role !== expectedRole) {
    throw new HttpsError(
      "permission-denied",
      `Only ${expectedRole}s can perform this action.`,
    );
  }
}

interface CompleteOnboardingInput {
  role: "landlord" | "tenant";
  fullName: string;
  phone: string;
}

/**
 * Callable function to complete initial user onboarding.
 * Sets the user's role custom claim and creates the Firestore user document.
 */
export const completeOnboarding = onCall<CompleteOnboardingInput>(
  async (request) => {
    // 1. Auth check: caller must be authenticated
    if (!request.auth) {
      throw new HttpsError(
        "unauthenticated",
        "User must be authenticated to complete onboarding.",
      );
    }
    if (request.auth.token.email_verified !== true) {
      throw new HttpsError(
        "permission-denied",
        "Verify your email address before completing onboarding.",
      );
    }

    const uid = request.auth.uid;
    const {role, fullName, phone} = request.data || {};

    // 2. Input validation
    if (role !== "landlord" && role !== "tenant") {
      throw new HttpsError(
        "invalid-argument",
        "Role must be either 'landlord' or 'tenant'.",
      );
    }

    if (!fullName || typeof fullName !== "string" || !fullName.trim()) {
      throw new HttpsError(
        "invalid-argument",
        "Full name is required and must be a non-empty string.",
      );
    }

    if (!phone || typeof phone !== "string" || !phone.trim()) {
      throw new HttpsError(
        "invalid-argument",
        "Phone number is required and must be a non-empty string.",
      );
    }

    const userDocRef = db.collection("users").doc(uid);
    const userDoc = await userDocRef.get();

    // Check existing document and custom claims
    const userRecord = await auth.getUser(uid);
    const existingRole = userRecord.customClaims?.role;

    if (userDoc.exists) {
      const userData = userDoc.data();
      if (userData?.onboardingCompleted) {
        if (userData.role === role && existingRole === role) {
          // Idempotent retry: return clean response
          return {
            success: true,
            uid,
            role,
          };
        }
        throw new HttpsError(
          "already-exists",
          "User has already completed onboarding.",
        );
      }
    }

    if (existingRole && existingRole !== role) {
      throw new HttpsError(
        "already-exists",
        "User already has an assigned role claim.",
      );
    }

    // 3. Step 1: Set custom claims
    await auth.setCustomUserClaims(uid, {role});

    // 4. Step 2: Create user profile document in Firestore
    const email = request.auth.token.email || userRecord.email || "";

    await userDocRef.set({
      uid,
      role,
      fullName: fullName.trim(),
      phone: phone.trim(),
      email,
      onboardingCompleted: true,
      upiId: "",
      upiPayeeName: "",
      createdAt: FieldValue.serverTimestamp(),
      updatedAt: FieldValue.serverTimestamp(),
    });

    return {
      success: true,
      uid,
      role,
    };
  },
);

interface GetLandlordContactForTenantInput {
  propertyId: string;
}

/**
 * Returns an active tenant's landlord onboarding phone without exposing the
 * landlord's private user document.
 */
export const getLandlordContactForTenant =
  onCall<GetLandlordContactForTenantInput>(async (request) => {
    if (!request.auth) {
      throw new HttpsError("unauthenticated", "User must be authenticated.");
    }
    requireRole(request.auth.token, "tenant");

    const propertyId = request.data?.propertyId;
    if (
      typeof propertyId !== "string" ||
      propertyId.trim().length === 0 ||
      propertyId.trim().length > 1500
    ) {
      throw new HttpsError(
        "invalid-argument",
        "A valid propertyId is required.",
      );
    }

    const tenantSnapshot = await db.collection("users")
      .doc(request.auth.uid)
      .get();
    const activeLeaseId = tenantSnapshot.get("activeLeaseId");
    if (typeof activeLeaseId !== "string" || activeLeaseId.length === 0) {
      throw new HttpsError(
        "permission-denied",
        "An active lease is required to contact the landlord.",
      );
    }

    const leaseSnapshot = await db.collection("leases")
      .doc(activeLeaseId)
      .get();
    const lease = leaseSnapshot.data();
    if (
      !leaseSnapshot.exists ||
      lease?.tenantId !== request.auth.uid ||
      lease.status !== "active" ||
      lease.propertyId !== propertyId.trim() ||
      typeof lease.landlordId !== "string" ||
      lease.landlordId.length === 0
    ) {
      throw new HttpsError(
        "permission-denied",
        "An active lease for this property is required.",
      );
    }

    const [propertySnapshot, landlordSnapshot] = await Promise.all([
      db.collection("properties").doc(propertyId.trim()).get(),
      db.collection("users").doc(lease.landlordId).get(),
    ]);
    if (
      !propertySnapshot.exists ||
      propertySnapshot.get("landlordId") !== lease.landlordId ||
      !landlordSnapshot.exists ||
      landlordSnapshot.get("role") !== "landlord"
    ) {
      throw new HttpsError(
        "failed-precondition",
        "The landlord contact profile is unavailable.",
      );
    }

    const phone = landlordSnapshot.get("phone");
    const digits = typeof phone === "string" ? phone.replace(/\D/g, "") : "";
    if (
      typeof phone !== "string" ||
      phone.trim().length > 32 ||
      digits.length < 7 ||
      digits.length > 15
    ) {
      throw new HttpsError(
        "failed-precondition",
        "The landlord has no valid onboarding phone number.",
      );
    }

    return {phone: phone.trim()};
  });

interface ResolveJoinCodeInput {
  joinCode: string;
}

/**
 * Callable function for tenants to look up basic property details by joinCode.
 * Deliberately withholds landlordId and private details.
 */
export const resolveJoinCode = onCall<ResolveJoinCodeInput>(async (request) => {
  if (!request.auth) {
    throw new HttpsError("unauthenticated", "User must be authenticated.");
  }
  requireRole(request.auth.token, "tenant");

  const {joinCode} = request.data || {};
  if (!joinCode || typeof joinCode !== "string" || !joinCode.trim()) {
    throw new HttpsError("invalid-argument", "A valid join code is required.");
  }

  const trimmedCode = joinCode.trim().toUpperCase();
  const querySnapshot = await db
    .collection("properties")
    .where("joinCode", "==", trimmedCode)
    .where("status", "==", "active")
    .limit(1)
    .get();

  if (querySnapshot.empty) {
    throw new HttpsError(
      "not-found",
      "No active property found matching this join code.",
    );
  }

  const propertyDoc = querySnapshot.docs[0];
  const data = propertyDoc.data();

  return {
    propertyId: propertyDoc.id,
    name: data.name,
    address: data.address,
  };
});

interface JoinApplicationDetails {
  fullName: string;
  phoneNumber: string;
  peopleStaying: string;
  expectedMoveInDate: string;
  occupation: "working_professional" | "student";
  organizationName: string;
}

/**
 * Validates tenant-provided application details before they are persisted.
 * @param {unknown} value Untrusted details from the callable request
 * @return {JoinApplicationDetails | undefined} Valid details, or undefined
 * when optional details were omitted
 */
function validateJoinApplicationDetails(
  value: unknown
): JoinApplicationDetails | undefined {
  if (value === undefined) return undefined;
  const allowedFields = new Set([
    "fullName",
    "phoneNumber",
    "peopleStaying",
    "expectedMoveInDate",
    "occupation",
    "organizationName",
  ]);
  if (
    !isRecord(value) ||
    Object.keys(value).some((field) => !allowedFields.has(field))
  ) {
    throw new HttpsError(
      "invalid-argument",
      "Application details are invalid."
    );
  }

  const fullName = value.fullName;
  const phoneNumber = value.phoneNumber;
  const peopleStaying = value.peopleStaying;
  const expectedMoveInDate = value.expectedMoveInDate;
  const occupation = value.occupation;
  const organizationName = value.organizationName;
  const parsedDate = typeof expectedMoveInDate === "string" ?
    new Date(`${expectedMoveInDate}T00:00:00.000Z`) :
    null;

  if (
    typeof fullName !== "string" ||
    !fullName.trim() ||
    fullName.trim().length > 100 ||
    typeof phoneNumber !== "string" ||
    !/^[0-9]{10}$/.test(phoneNumber) ||
    typeof peopleStaying !== "string" ||
    !["1", "2", "3", "4+"].includes(peopleStaying) ||
    typeof expectedMoveInDate !== "string" ||
    !parsedDate ||
    Number.isNaN(parsedDate.getTime()) ||
    parsedDate.toISOString().slice(0, 10) !== expectedMoveInDate ||
    (occupation !== "working_professional" && occupation !== "student") ||
    typeof organizationName !== "string" ||
    organizationName.trim().length > 120
  ) {
    throw new HttpsError(
      "invalid-argument",
      "Check the contact details and application information."
    );
  }

  return {
    fullName: fullName.trim(),
    phoneNumber,
    peopleStaying,
    expectedMoveInDate,
    occupation,
    organizationName: organizationName.trim(),
  };
}

interface CreateJoinRequestInput {
  propertyId: string;
  message?: string;
  applicationDetails?: unknown;
}

/**
 * Callable function for tenants to submit a join request to an active property.
 * Derives landlordId securely on the server.
 */
export const createJoinRequest = onCall<CreateJoinRequestInput>(
  async (request) => {
    if (!request.auth) {
      throw new HttpsError("unauthenticated", "User must be authenticated.");
    }
    requireRole(request.auth.token, "tenant");
    const uid = request.auth.uid;

    const {propertyId, message} = request.data || {};
    if (!propertyId || typeof propertyId !== "string" || !propertyId.trim()) {
      throw new HttpsError("invalid-argument", "propertyId is required.");
    }
    if (
      message !== undefined &&
      (typeof message !== "string" || message.trim().length > 1000)
    ) {
      throw new HttpsError("invalid-argument", "Application note is invalid.");
    }
    const applicationDetails = validateJoinApplicationDetails(
      request.data?.applicationDetails
    );

    const propertyRef = db.collection("properties").doc(propertyId.trim());
    const propertyDoc = await propertyRef.get();
    if (!propertyDoc.exists || propertyDoc.data()?.status !== "active") {
      throw new HttpsError(
        "failed-precondition",
        "Property not found or is not currently active.",
      );
    }

    const userDocRef = db.collection("users").doc(uid);
    const userDoc = await userDocRef.get();
    if (!userDoc.exists) {
      throw new HttpsError(
        "failed-precondition",
        "Tenant profile must be onboarded first.",
      );
    }

    if (userDoc.data()?.activeLeaseId) {
      throw new HttpsError(
        "failed-precondition",
        "Tenant already has an active tenancy and cannot apply.",
      );
    }

    // Check for existing pending request (idempotency guard)
    const existingSnapshot = await db
      .collection("joinRequests")
      .where("tenantId", "==", uid)
      .where("propertyId", "==", propertyId.trim())
      .where("status", "==", "pending")
      .limit(1)
      .get();

    if (!existingSnapshot.empty) {
      if (applicationDetails) {
        await existingSnapshot.docs[0].ref.update({
          tenantName: applicationDetails.fullName,
          tenantPhone: applicationDetails.phoneNumber,
          message: typeof message === "string" ? message.trim() : "",
          applicationDetails: {
            peopleStaying: applicationDetails.peopleStaying,
            expectedMoveInDate: applicationDetails.expectedMoveInDate,
            occupation: applicationDetails.occupation,
            organizationName: applicationDetails.organizationName,
          },
          updatedAt: FieldValue.serverTimestamp(),
        });
      }
      return {
        success: true,
        joinRequestId: existingSnapshot.docs[0].id,
      };
    }

    const landlordId = propertyDoc.data()?.landlordId;
    if (!landlordId) {
      throw new HttpsError(
        "failed-precondition",
        "Target property has no assigned landlord.",
      );
    }

    const newRequestRef = db.collection("joinRequests").doc();
    const now = FieldValue.serverTimestamp();
    const tenantData = userDoc.data();
    const propertyData = propertyDoc.data();

    await newRequestRef.set({
      tenantId: uid,
      tenantName: applicationDetails?.fullName || tenantData?.fullName || "",
      tenantPhone: applicationDetails?.phoneNumber || tenantData?.phone || "",
      tenantEmail: tenantData?.email || "",
      propertyId: propertyId.trim(),
      propertyName: propertyData?.name || "",
      landlordId,
      status: "pending",
      message: typeof message === "string" ? message.trim() : "",
      ...(applicationDetails ? {
        applicationDetails: {
          peopleStaying: applicationDetails.peopleStaying,
          expectedMoveInDate: applicationDetails.expectedMoveInDate,
          occupation: applicationDetails.occupation,
          organizationName: applicationDetails.organizationName,
        },
      } : {}),
      requestedAt: now,
      createdAt: now,
      updatedAt: now,
    });

    return {
      success: true,
      joinRequestId: newRequestRef.id,
    };
  },
);

interface GetPendingRequestAvailabilityInput {
  propertyId: string;
}

/**
 * Returns whether a tenant's pending request property has any vacant units.
 * The Admin SDK reads unit documents so tenants do not gain direct unit access.
 */
export const getPendingRequestAvailability =
  onCall<GetPendingRequestAvailabilityInput>(async (request) => {
    if (!request.auth) {
      throw new HttpsError(
        "unauthenticated",
        "User must be authenticated."
      );
    }
    requireRole(request.auth.token, "tenant");

    const {propertyId} = request.data || {};
    if (!propertyId || typeof propertyId !== "string" || !propertyId.trim()) {
      throw new HttpsError(
        "invalid-argument",
        "propertyId is required."
      );
    }

    const trimmedPropertyId = propertyId.trim();
    const pendingRequest = await db
      .collection("joinRequests")
      .where("tenantId", "==", request.auth.uid)
      .where("propertyId", "==", trimmedPropertyId)
      .where("status", "==", "pending")
      .limit(1)
      .get();

    if (pendingRequest.empty) {
      throw new HttpsError(
        "failed-precondition",
        "A pending join request for this property is required."
      );
    }

    const landlordId = pendingRequest.docs[0].data().landlordId;
    const vacantUnits = await db
      .collection("units")
      .where("landlordId", "==", landlordId)
      .where("propertyId", "==", trimmedPropertyId)
      .where("status", "==", "vacant")
      .limit(1)
      .get();

    return {hasVacantUnits: !vacantUnits.empty};
  });

interface AcceptJoinRequestInput {
  joinRequestId: string;
  unitId: string;
  joiningDate?: string;
}

/**
 * Callable function for landlords to accept a join request,
 * assign a vacant unit, create an active lease, and auto-reject other requests.
 */
export const acceptJoinRequest = onCall<AcceptJoinRequestInput>(
  async (request) => {
    if (!request.auth) {
      throw new HttpsError("unauthenticated", "User must be authenticated.");
    }
    requireRole(request.auth.token, "landlord");
    const uid = request.auth.uid;

    const {
      joinRequestId,
      unitId,
      joiningDate,
    } = request.data || {};
    if (!joinRequestId || typeof joinRequestId !== "string") {
      throw new HttpsError("invalid-argument", "joinRequestId is required.");
    }
    if (!unitId || typeof unitId !== "string") {
      throw new HttpsError("invalid-argument", "unitId is required.");
    }
    let resolvedJoiningDate = new Date().toISOString().slice(0, 10);
    if (joiningDate !== undefined) {
      if (!isValidIsoDateOnly(joiningDate)) {
        throw new HttpsError(
          "invalid-argument",
          "joiningDate must be a valid YYYY-MM-DD date.",
        );
      }
      resolvedJoiningDate = joiningDate;
    }
    const rentDueDay = Number(resolvedJoiningDate.slice(8, 10));

    return await db.runTransaction(async (transaction) => {
      const requestRef = db
        .collection("joinRequests")
        .doc(joinRequestId.trim());
      const requestDoc = await transaction.get(requestRef);

      if (!requestDoc.exists) {
        throw new HttpsError("not-found", "Join request not found.");
      }

      const requestData = requestDoc.data();
      if (requestData?.landlordId !== uid) {
        throw new HttpsError(
          "permission-denied",
          "You do not own the property for this request.",
        );
      }
      if (requestData?.status !== "pending") {
        throw new HttpsError(
          "failed-precondition",
          "Join request is no longer pending.",
        );
      }

      const tenantId = requestData.tenantId;
      const propertyId = requestData.propertyId;

      const unitRef = db.collection("units").doc(unitId.trim());
      const unitDoc = await transaction.get(unitRef);
      if (!unitDoc.exists) {
        throw new HttpsError("not-found", "Unit not found.");
      }
      const unitData = unitDoc.data();
      if (unitData?.propertyId !== propertyId || unitData?.landlordId !== uid) {
        throw new HttpsError(
          "failed-precondition",
          "Unit does not belong to this property.",
        );
      }
      if (unitData?.status !== "vacant") {
        throw new HttpsError("failed-precondition", "Unit is not vacant.");
      }
      const securityDepositRequiredPaise =
        unitData.securityDepositRequiredPaise ?? 0;
      if (
        typeof securityDepositRequiredPaise !== "number" ||
        !Number.isSafeInteger(securityDepositRequiredPaise) ||
        securityDepositRequiredPaise < 0
      ) {
        throw new HttpsError(
          "failed-precondition",
          "Unit security deposit is invalid.",
        );
      }

      // Check tenant's activeLeaseId inside transaction
      const tenantRef = db.collection("users").doc(tenantId);
      const tenantDoc = await transaction.get(tenantRef);
      if (!tenantDoc.exists) {
        throw new HttpsError("not-found", "Tenant profile not found.");
      }
      if (tenantDoc.data()?.activeLeaseId) {
        throw new HttpsError(
          "failed-precondition",
          "Tenant already has an active lease.",
        );
      }

      // Read other pending requests before starting transaction writes.
      const otherRequestsQuery = db
        .collection("joinRequests")
        .where("tenantId", "==", tenantId)
        .where("status", "==", "pending");
      const otherRequestsSnap = await transaction.get(otherRequestsQuery);

      // Step 1: Update join request
      const now = FieldValue.serverTimestamp();
      transaction.update(requestRef, {
        status: "accepted",
        respondedAt: now,
        respondedBy: uid,
        updatedAt: now,
      });

      // Step 2: Create lease
      const newLeaseRef = db.collection("leases").doc();
      const depositRef = db.collection("securityDeposits").doc(newLeaseRef.id);
      const tenantData = tenantDoc.data();
      transaction.set(newLeaseRef, {
        tenantId,
        tenantName: tenantData?.fullName || "",
        tenantPhone: tenantData?.phone || "",
        landlordId: uid,
        propertyId,
        propertyName: requestData.propertyName || "",
        unitId: unitId.trim(),
        roomNumber: unitData.roomNumber || "",
        joiningDate: resolvedJoiningDate,
        rentDueDay,
        currentBaseRent: unitData.baseRent || 0,
        status: "active",
        createdAt: now,
        updatedAt: now,
      });

      transaction.create(depositRef, {
        leaseId: newLeaseRef.id,
        tenantId,
        landlordId: uid,
        propertyId,
        unitId: unitId.trim(),
        tenantName: tenantData?.fullName || "",
        propertyName: requestData.propertyName || "",
        roomNumber: unitData.roomNumber || "",
        amountRequiredPaise: securityDepositRequiredPaise,
        amountVerifiedPaise: 0,
        status: securityDepositRequiredPaise === 0 ? "not_required" : "unpaid",
        createdAt: now,
        updatedAt: now,
      });

      // Step 3: Update unit
      transaction.update(unitRef, {
        currentLeaseId: newLeaseRef.id,
        status: "occupied",
        updatedAt: now,
      });

      // Step 4: Update tenant activeLeaseId
      transaction.update(tenantRef, {
        activeLeaseId: newLeaseRef.id,
        updatedAt: now,
      });

      // Step 5: Auto-reject other pending joinRequests of this tenant
      let autoRejectedCount = 0;

      otherRequestsSnap.docs.forEach((doc) => {
        if (doc.id !== joinRequestId.trim()) {
          transaction.update(doc.ref, {
            status: "rejected",
            autoRejected: true,
            respondedAt: now,
            updatedAt: now,
          });
          autoRejectedCount++;
        }
      });

      return {
        success: true,
        leaseId: newLeaseRef.id,
        autoRejectedCount,
      };
    });
  },
);

interface UpdateLeaseRentDueDayInput {
  leaseId: string;
  rentDueDay: number;
}

export const updateLeaseRentDueDay = onCall<UpdateLeaseRentDueDayInput>(
  async (request) => {
    if (!request.auth) {
      throw new HttpsError("unauthenticated", "User must be authenticated.");
    }
    requireRole(request.auth.token, "landlord");
    const uid = request.auth.uid;

    const input: unknown = request.data;
    if (
      !isRecord(input) ||
      Object.keys(input).some((field) =>
        field !== "leaseId" && field !== "rentDueDay"
      ) ||
      typeof input.leaseId !== "string" ||
      !input.leaseId.trim() ||
      input.leaseId.includes("/") ||
      !isValidRentDueDay(input.rentDueDay)
    ) {
      throw new HttpsError(
        "invalid-argument",
        "A lease ID and rent due day from 1 through 31 are required.",
      );
    }

    const leaseRef = db.collection("leases").doc(input.leaseId.trim());
    return await db.runTransaction(async (transaction) => {
      const leaseDoc = await transaction.get(leaseRef);
      if (!leaseDoc.exists) {
        throw new HttpsError("not-found", "Lease document not found.");
      }

      const lease = leaseDoc.data()!;
      if (lease.landlordId !== uid) {
        throw new HttpsError(
          "permission-denied",
          "Only the owning landlord can change this rent due day.",
        );
      }
      if (lease.status !== "active") {
        throw new HttpsError(
          "failed-precondition",
          "The rent due day can only be changed for an active lease.",
        );
      }
      if (lease.rentDueDay !== input.rentDueDay) {
        transaction.update(leaseRef, {
          rentDueDay: input.rentDueDay,
          updatedAt: FieldValue.serverTimestamp(),
        });
      }
      return {success: true, rentDueDay: input.rentDueDay};
    });
  },
);

interface EndLeaseInput {
  leaseId: string;
  endDate: string;
  endReason?: string;
}

/**
 * Callable function for landlords to end an active tenancy.
 * Preserves historical records, frees the unit, and clears activeLeaseId.
 */
export const endLease = onCall<EndLeaseInput>(async (request) => {
  if (!request.auth) {
    throw new HttpsError("unauthenticated", "User must be authenticated.");
  }
  const uid = request.auth.uid;

  const {leaseId, endDate, endReason} = request.data || {};
  if (!leaseId || typeof leaseId !== "string" || !leaseId.trim()) {
    throw new HttpsError("invalid-argument", "leaseId is required.");
  }
  if (
    !endDate ||
      typeof endDate !== "string" ||
      !/^\d{4}-\d{2}-\d{2}$/.test(endDate.trim())
  ) {
    throw new HttpsError(
      "invalid-argument",
      "endDate must be a valid YYYY-MM-DD string.",
    );
  }

  return await db.runTransaction(async (transaction) => {
    const leaseRef = db.collection("leases").doc(leaseId.trim());
    const leaseDoc = await transaction.get(leaseRef);

    if (!leaseDoc.exists) {
      throw new HttpsError("not-found", "Lease document not found.");
    }

    const leaseData = leaseDoc.data();
    if (leaseData?.landlordId !== uid) {
      throw new HttpsError(
        "permission-denied",
        "Only the owning landlord can end this lease.",
      );
    }

    if (leaseData?.status !== "active") {
      throw new HttpsError(
        "failed-precondition",
        "Lease is already ended or not active.",
      );
    }

    const joiningDate = leaseData?.joiningDate;
    const formattedEndDate = endDate.trim();
    if (joiningDate && formattedEndDate < joiningDate) {
      throw new HttpsError(
        "invalid-argument",
        "endDate cannot be before joiningDate.",
      );
    }

    const now = FieldValue.serverTimestamp();

    // Step 1: Update lease status to 'ended'
    transaction.update(leaseRef, {
      status: "ended",
      endDate: formattedEndDate,
      endReason: typeof endReason === "string" ? endReason.trim() : "",
      endedBy: uid,
      updatedAt: now,
    });

    // Step 2: Mark unit vacant and clear currentLeaseId
    if (leaseData?.unitId) {
      const unitRef = db.collection("units").doc(leaseData.unitId);
      transaction.update(unitRef, {
        status: "vacant",
        currentLeaseId: null,
        updatedAt: now,
      });
    }

    // Step 3: Clear tenant activeLeaseId
    if (leaseData?.tenantId) {
      const tenantRef = db.collection("users").doc(leaseData.tenantId);
      transaction.update(tenantRef, {
        activeLeaseId: null,
        updatedAt: now,
      });
    }

    return {
      success: true,
      leaseId: leaseRef.id,
      status: "ended",
    };
  });
});

interface FinalizeRentChargeInput {
  rentChargeId: string;
}

interface SaveRentChargeDraftInput {
  leaseId: string;
  billingMonth: string;
  lineItems: unknown;
  expectedUpdatedAt?: {
    seconds: number;
    nanoseconds: number;
  } | null;
}

type RentChargeLineItemType =
  | "rent"
  | "electricity"
  | "maintenance"
  | "other";

interface RentChargeLineItem {
  type: RentChargeLineItemType;
  label: string;
  amount: number;
}

interface ValidatedRentChargeLineItems {
  lineItems: RentChargeLineItem[];
  subtotal: number;
}

/**
 * Checks whether a Firestore value is a non-array object.
 * @param {unknown} value Value to check
 * @return {boolean} Whether the value is a record
 */
function isRecord(value: unknown): value is Record<string, unknown> {
  return typeof value === "object" && value !== null && !Array.isArray(value);
}

/**
 * Checks the canonical billing-month representation.
 * @param {unknown} value Candidate billing month
 * @return {boolean} Whether the value is a valid YYYY-MM month
 */
function isBillingMonth(value: unknown): value is string {
  return (
    typeof value === "string" &&
    /^(0[0-9]{3}|[1-9][0-9]{3})-(0[1-9]|1[0-2])$/.test(value)
  );
}

/**
 * Validates bill line items and totals their integer paise amounts.
 * @param {unknown} value Draft line items
 * @param {"invalid-argument" | "failed-precondition"} errorCode Error for
 * invalid data
 * @return {ValidatedRentChargeLineItems} Validated items and their subtotal
 */
function calculateLineItemsSubtotal(
  value: unknown,
  errorCode:
    | "invalid-argument"
    | "failed-precondition" = "failed-precondition"
): ValidatedRentChargeLineItems {
  if (!Array.isArray(value) || value.length === 0 || value.length > 10) {
    throw new HttpsError(
      errorCode,
      "Draft bill must contain between one and ten valid line items.",
    );
  }

  const lineItems: RentChargeLineItem[] = [];
  let subtotal = 0;
  let rentLineItemCount = 0;
  const allowedTypes = new Set<RentChargeLineItemType>([
    "rent",
    "electricity",
    "maintenance",
    "other",
  ]);
  for (const item of value) {
    if (
      !isRecord(item) ||
      Object.keys(item).length !== 3 ||
      typeof item.type !== "string" ||
      !allowedTypes.has(item.type as RentChargeLineItemType) ||
      typeof item.label !== "string" ||
      !item.label.trim() ||
      !Number.isSafeInteger(item.amount) ||
      (item.amount as number) < 0
    ) {
      throw new HttpsError(
        errorCode,
        "Draft bill contains an invalid line item.",
      );
    }

    const lineItem = {
      type: item.type as RentChargeLineItemType,
      label: item.label,
      amount: item.amount as number,
    };
    lineItems.push(lineItem);
    if (lineItem.type === "rent") {
      rentLineItemCount += 1;
    }

    subtotal += lineItem.amount;
    if (!Number.isSafeInteger(subtotal)) {
      throw new HttpsError(
        errorCode,
        "Draft bill total exceeds the supported integer range.",
      );
    }
  }

  if (rentLineItemCount !== 1) {
    throw new HttpsError(
      errorCode,
      "Draft bill must contain exactly one rent line item.",
    );
  }

  return {lineItems, subtotal};
}

/**
 * Parses the optional optimistic-concurrency timestamp from callable input.
 * @param {unknown} value Candidate timestamp payload
 * @return {Timestamp | null} Expected draft timestamp, or null for creation
 */
function parseExpectedDraftUpdatedAt(value: unknown): Timestamp | null {
  if (value === undefined || value === null) return null;
  if (
    !isRecord(value) ||
    Object.keys(value).length !== 2 ||
    !Number.isSafeInteger(value.seconds) ||
    !Number.isSafeInteger(value.nanoseconds) ||
    (value.seconds as number) < -62135596800 ||
    (value.seconds as number) > 253402300799 ||
    (value.nanoseconds as number) < 0 ||
    (value.nanoseconds as number) >= 1_000_000_000
  ) {
    throw new HttpsError(
      "invalid-argument",
      "expectedUpdatedAt must contain valid seconds and nanoseconds.",
    );
  }
  return new Timestamp(value.seconds as number, value.nanoseconds as number);
}

/**
 * Checks whether an existing draft is an exact retry of a creation request.
 * @param {Record<string, unknown>} existing Existing rent-charge data
 * @param {Record<string, string>} lease Lease-derived relationship identifiers
 * @param {string} billingMonth Requested billing month
 * @param {string} dueDate Expected lease-derived due date
 * @param {RentChargeLineItem[]} lineItems Validated request line items
 * @param {number} subtotal Server-calculated subtotal
 * @return {boolean} Whether the existing draft is an identical retry
 */
function matchesRentChargeDraft(
  existing: Record<string, unknown>,
  lease: Record<string, string>,
  billingMonth: string,
  dueDate: string,
  lineItems: RentChargeLineItem[],
  subtotal: number
): boolean {
  return (
    existing.status === "draft" &&
    existing.leaseId === lease.id &&
    existing.landlordId === lease.landlordId &&
    existing.tenantId === lease.tenantId &&
    existing.propertyId === lease.propertyId &&
    existing.unitId === lease.unitId &&
    existing.billingMonth === billingMonth &&
    isDeepStrictEqual(existing.lineItems, lineItems) &&
    existing.subtotal === subtotal &&
    existing.lateFineTotal === 0 &&
    existing.adjustmentTotal === 0 &&
    existing.total === subtotal &&
    existing.dueDate === dueDate
  );
}

/**
 * Creates or edits a landlord-owned rent-charge draft transactionally.
 */
export const saveRentChargeDraft = onCall<SaveRentChargeDraftInput>(
  async (request) => {
    if (!request.auth) {
      throw new HttpsError("unauthenticated", "User must be authenticated.");
    }
    requireRole(request.auth.token, "landlord");

    const input: unknown = request.data;
    const allowedFields = new Set([
      "leaseId",
      "billingMonth",
      "lineItems",
      "expectedUpdatedAt",
    ]);
    if (
      !isRecord(input) ||
      Object.keys(input).some((field) => !allowedFields.has(field))
    ) {
      throw new HttpsError("invalid-argument", "Draft input is invalid.");
    }

    const leaseId = input.leaseId;
    const billingMonth = input.billingMonth;
    if (
      typeof leaseId !== "string" ||
      !leaseId.trim() ||
      leaseId.includes("/")
    ) {
      throw new HttpsError("invalid-argument", "leaseId is required.");
    }
    if (!isBillingMonth(billingMonth)) {
      throw new HttpsError(
        "invalid-argument",
        "billingMonth must be a valid YYYY-MM value.",
      );
    }
    const {lineItems, subtotal} = calculateLineItemsSubtotal(
      input.lineItems,
      "invalid-argument",
    );
    const expectedUpdatedAt = parseExpectedDraftUpdatedAt(
      input.expectedUpdatedAt,
    );
    const uid = request.auth.uid;
    const rentChargeId = `${leaseId}_${billingMonth}`;
    const rentChargeRef = db.collection("rentCharges").doc(rentChargeId);
    const leaseRef = db.collection("leases").doc(leaseId);

    return await db.runTransaction(async (transaction) => {
      const [rentChargeDoc, leaseDoc] = await Promise.all([
        transaction.get(rentChargeRef),
        transaction.get(leaseRef),
      ]);
      if (!leaseDoc.exists) {
        throw new HttpsError("not-found", "Lease document not found.");
      }

      const leaseData = leaseDoc.data()!;
      if (leaseData.landlordId !== uid) {
        throw new HttpsError(
          "permission-denied",
          "Only the owning landlord can save this draft.",
        );
      }
      if (leaseData.status !== "active") {
        throw new HttpsError(
          "failed-precondition",
          "This lease is no longer active. Draft editing is unavailable.",
        );
      }

      const dueDay = resolveRentDueDay(
        leaseData.joiningDate,
        leaseData.rentDueDay,
      );
      const dueDate = rentDueDateForBillingMonth(billingMonth, dueDay);
      if (!dueDay || !dueDate) {
        throw new HttpsError(
          "failed-precondition",
          "The active lease has an invalid rent due day or joining date.",
        );
      }

      const {tenantId, propertyId, unitId} = leaseData;
      if (
        typeof tenantId !== "string" ||
        !tenantId ||
        typeof propertyId !== "string" ||
        !propertyId ||
        typeof unitId !== "string" ||
        !unitId
      ) {
        throw new HttpsError(
          "failed-precondition",
          "Lease is missing a valid property, tenant, or unit relationship.",
        );
      }

      const propertyRef = db.collection("properties").doc(propertyId);
      const unitRef = db.collection("units").doc(unitId);
      const tenantRef = db.collection("users").doc(tenantId);
      const [propertyDoc, unitDoc, tenantDoc] = await Promise.all([
        transaction.get(propertyRef),
        transaction.get(unitRef),
        transaction.get(tenantRef),
      ]);
      if (!propertyDoc.exists) {
        throw new HttpsError("not-found", "Referenced property not found.");
      }
      if (!unitDoc.exists) {
        throw new HttpsError("not-found", "Referenced unit not found.");
      }
      if (!tenantDoc.exists) {
        throw new HttpsError("not-found", "Referenced tenant not found.");
      }

      const property = propertyDoc.data()!;
      const unit = unitDoc.data()!;
      const tenant = tenantDoc.data()!;
      if (property.landlordId !== uid || unit.landlordId !== uid) {
        throw new HttpsError(
          "permission-denied",
          "Only the owning landlord can save this draft.",
        );
      }
      if (
        unit.propertyId !== propertyId ||
        unit.status !== "occupied" ||
        unit.currentLeaseId !== leaseDoc.id ||
        tenant.role !== "tenant" ||
        tenant.activeLeaseId !== leaseDoc.id
      ) {
        throw new HttpsError(
          "failed-precondition",
          "Lease, property, unit, and tenant relationships are inconsistent.",
        );
      }

      readPropertyFinancialRevision(propertyDoc, propertyId);

      if (rentChargeDoc.exists) {
        const existing = rentChargeDoc.data()!;
        if (existing.landlordId !== uid) {
          throw new HttpsError(
            "permission-denied",
            "Only the owning landlord can save this draft.",
          );
        }
        if (existing.status !== "draft") {
          throw new HttpsError(
            "failed-precondition",
            "Finalized bills cannot be edited.",
          );
        }

        const leaseForComparison = {
          id: leaseDoc.id,
          landlordId: uid,
          tenantId,
          propertyId,
          unitId,
        };
        if (expectedUpdatedAt === null) {
          if (
            matchesRentChargeDraft(
              existing,
              leaseForComparison,
              billingMonth,
              dueDate,
              lineItems,
              subtotal,
            )
          ) {
            return {
              success: true,
              rentChargeId,
              total: subtotal,
              idempotent: true,
            };
          }
          throw new HttpsError(
            "failed-precondition",
            "A draft already exists. Reload it before making changes.",
          );
        }

        if (
          !(existing.updatedAt instanceof Timestamp) ||
          !existing.updatedAt.isEqual(expectedUpdatedAt)
        ) {
          throw new HttpsError(
            "failed-precondition",
            "This draft changed since it was opened. Reload it before saving.",
          );
        }

        transaction.update(rentChargeRef, {
          lineItems,
          subtotal,
          total: subtotal,
          dueDate,
          updatedAt: FieldValue.serverTimestamp(),
        });
      } else {
        if (expectedUpdatedAt !== null) {
          throw new HttpsError(
            "failed-precondition",
            "This draft is no longer available. Reload the billing screen.",
          );
        }

        const now = FieldValue.serverTimestamp();
        transaction.create(rentChargeRef, {
          status: "draft",
          leaseId: leaseDoc.id,
          landlordId: uid,
          tenantId,
          propertyId,
          unitId,
          billingMonth,
          lineItems,
          subtotal,
          lateFineTotal: 0,
          adjustmentTotal: 0,
          total: subtotal,
          dueDate,
          createdAt: now,
          updatedAt: now,
        });
      }

      incrementPropertyFinancialRevision(
        transaction,
        propertyRef,
        propertyDoc,
        propertyId,
      );
      return {success: true, rentChargeId, total: subtotal};
    });
  },
);

/**
 * Finalizes a landlord-owned draft after validating its linked active tenancy.
 */
async function finalizeRentChargeForLandlord(
  uid: string,
  rentChargeId: string,
  asOfDate: string,
  skipIfNoLongerDraft = false,
): Promise<{
  success: true;
  rentChargeId: string;
  dueDate?: string;
  total?: number;
  skipped?: boolean;
}> {
  const rentChargeRef = db.collection("rentCharges").doc(rentChargeId);
  return db.runTransaction(async (transaction) => {
    const rentChargeDoc = await transaction.get(rentChargeRef);
    if (!rentChargeDoc.exists) {
      throw new HttpsError("not-found", "Rent charge not found.");
    }

    const rentCharge = rentChargeDoc.data()!;
    if (rentCharge.landlordId !== uid) {
      throw new HttpsError(
        "permission-denied",
        "Only the owning landlord can finalize this rent charge.",
      );
    }
    if (rentCharge.status !== "draft") {
      if (skipIfNoLongerDraft) {
        return {success: true, rentChargeId, skipped: true};
      }
      throw new HttpsError(
        "failed-precondition",
        "Rent charge is not a draft.",
      );
    }

    const {leaseId, tenantId, propertyId, unitId, billingMonth} = rentCharge;
    if (
      typeof leaseId !== "string" ||
      !leaseId ||
      typeof tenantId !== "string" ||
      !tenantId ||
      typeof propertyId !== "string" ||
      !propertyId ||
      typeof unitId !== "string" ||
      !unitId
    ) {
      throw new HttpsError(
        "failed-precondition",
        "Draft bill is missing a valid lease relationship.",
      );
    }
    if (!isBillingMonth(billingMonth)) {
      throw new HttpsError(
        "invalid-argument",
        "billingMonth must be a valid YYYY-MM value.",
      );
    }
    if (rentChargeRef.id !== `${leaseId}_${billingMonth}`) {
      throw new HttpsError(
        "invalid-argument",
        "Rent charge ID must match its lease and billing month.",
      );
    }

    const [leaseDoc, tenantDoc, propertyDoc, unitDoc] = await Promise.all([
      transaction.get(db.collection("leases").doc(leaseId)),
      transaction.get(db.collection("users").doc(tenantId)),
      transaction.get(db.collection("properties").doc(propertyId)),
      transaction.get(db.collection("units").doc(unitId)),
    ]);
    if (!leaseDoc.exists) {
      throw new HttpsError("not-found", "Referenced lease not found.");
    }
    if (!tenantDoc.exists) {
      throw new HttpsError("not-found", "Referenced tenant not found.");
    }
    if (!propertyDoc.exists) {
      throw new HttpsError("not-found", "Referenced property not found.");
    }
    if (!unitDoc.exists) {
      throw new HttpsError("not-found", "Referenced unit not found.");
    }

    const lease = leaseDoc.data()!;
    const tenant = tenantDoc.data()!;
    const property = propertyDoc.data()!;
    const unit = unitDoc.data()!;
    if (
      lease.status !== "active" ||
      lease.landlordId !== uid ||
      lease.tenantId !== tenantId ||
      lease.propertyId !== propertyId ||
      lease.unitId !== unitId ||
      tenant.role !== "tenant" ||
      tenant.activeLeaseId !== leaseDoc.id ||
      property.landlordId !== uid ||
      unit.landlordId !== uid ||
      unit.propertyId !== propertyId ||
      unit.status !== "occupied" ||
      unit.currentLeaseId !== leaseDoc.id
    ) {
      throw new HttpsError(
        "failed-precondition",
        "Draft bill references do not match an active lease.",
      );
    }

    const {subtotal} = calculateLineItemsSubtotal(rentCharge.lineItems);
    if (
      !Number.isSafeInteger(rentCharge.subtotal) ||
      rentCharge.subtotal !== subtotal ||
      !Number.isSafeInteger(rentCharge.total) ||
      rentCharge.total !== subtotal ||
      rentCharge.lateFineTotal !== 0 ||
      rentCharge.adjustmentTotal !== 0
    ) {
      throw new HttpsError(
        "failed-precondition",
        "Draft bill totals do not match its line items.",
      );
    }

    const dueDay = resolveRentDueDay(lease.joiningDate, lease.rentDueDay);
    const dueDate = rentDueDateForBillingMonth(billingMonth, dueDay);
    if (!dueDay || !dueDate) {
      throw new HttpsError(
        "failed-precondition",
        "The active lease has an invalid rent due day or joining date.",
      );
    }

    const lifecycleStatus = resolveRentChargeLifecycleStatus(dueDate, asOfDate);
    const billNotification = createRentChargeNotification(
      rentChargeRef.id,
      tenantId,
      billingMonth,
      subtotal,
      lifecycleStatus,
    );
    const notificationRef = db.collection("notifications")
      .doc(billNotification.notificationId);
    const deliveryRef = db.collection("notificationDeliveries")
      .doc(billNotification.notificationId);
    const [notificationDoc, deliveryDoc] = await Promise.all([
      transaction.get(notificationRef),
      transaction.get(deliveryRef),
    ]);

    const now = FieldValue.serverTimestamp();
    incrementPropertyFinancialRevision(
      transaction,
      db.collection("properties").doc(propertyId),
      propertyDoc,
      propertyId,
    );
    transaction.update(rentChargeRef, {
      status: lifecycleStatus,
      finalizedAt: now,
      finalizedBy: uid,
      dueDate,
      total: subtotal,
      updatedAt: now,
    });
    if (!notificationDoc.exists) {
      transaction.create(notificationRef, billNotification.notification);
    }
    if (!deliveryDoc.exists) {
      transaction.create(deliveryRef, billNotification.delivery);
    }

    return {
      success: true,
      rentChargeId: rentChargeRef.id,
      dueDate,
      total: subtotal,
    };
  });
}

export const finalizeRentCharge = onCall<FinalizeRentChargeInput>(
  async (request) => {
    if (!request.auth) {
      throw new HttpsError("unauthenticated", "User must be authenticated.");
    }
    requireRole(request.auth.token, "landlord");

    const {rentChargeId} = request.data || {};
    if (
      typeof rentChargeId !== "string" ||
      !rentChargeId.trim() ||
      rentChargeId.includes("/")
    ) {
      throw new HttpsError("invalid-argument", "rentChargeId is required.");
    }
    return finalizeRentChargeForLandlord(
      request.auth.uid,
      rentChargeId.trim(),
      new Date().toISOString().slice(0, 10),
    );
  },
);

interface BillingCycleSettingsInput {
  draftDay: number;
  sendDay: number;
}

export const getLandlordBillingCycleSettings = onCall(async (request) => {
  if (!request.auth) {
    throw new HttpsError("unauthenticated", "User must be authenticated.");
  }
  requireRole(request.auth.token, "landlord");
  const settingsSnapshot = await db
    .collection("landlordBillingSettings")
    .doc(request.auth.uid)
    .get();
  if (!settingsSnapshot.exists) {
    return {
      ...defaultBillingCycleSettings,
      configured: false,
    };
  }
  const settings = settingsSnapshot.data()!;
  if (
    settings.landlordId !== request.auth.uid ||
    settings.timeZone !== defaultBillingCycleSettings.timeZone ||
    !isValidBillingCycleSettings(settings)
  ) {
    throw new HttpsError(
      "failed-precondition",
      "Stored billing-cycle settings are invalid.",
    );
  }
  return {
    draftDay: settings.draftDay,
    sendDay: settings.sendDay,
    timeZone: defaultBillingCycleSettings.timeZone,
    configured: true,
  };
});

export const saveLandlordBillingCycleSettings =
  onCall<BillingCycleSettingsInput>(async (request) => {
    if (!request.auth) {
      throw new HttpsError("unauthenticated", "User must be authenticated.");
    }
    requireRole(request.auth.token, "landlord");
    const input: unknown = request.data;
    if (
      !isRecord(input) ||
      Object.keys(input).length !== 2 ||
      !Object.prototype.hasOwnProperty.call(input, "draftDay") ||
      !Object.prototype.hasOwnProperty.call(input, "sendDay") ||
      !isValidBillingCycleSettings(input)
    ) {
      throw new HttpsError(
        "invalid-argument",
        "Draft and send days must be whole calendar days from 1 to 31.",
      );
    }

    await db.collection("landlordBillingSettings").doc(request.auth.uid).set({
      landlordId: request.auth.uid,
      draftDay: input.draftDay,
      sendDay: input.sendDay,
      timeZone: defaultBillingCycleSettings.timeZone,
      updatedAt: FieldValue.serverTimestamp(),
      updatedBy: request.auth.uid,
    });
    return {
      success: true,
      draftDay: input.draftDay,
      sendDay: input.sendDay,
      timeZone: defaultBillingCycleSettings.timeZone,
      configured: true,
    };
  });

async function createScheduledRentDraft(
  landlordId: string,
  leaseId: string,
  billingMonth: string,
): Promise<boolean> {
  const leaseRef = db.collection("leases").doc(leaseId);
  const chargeRef = db.collection("rentCharges").doc(
    `${leaseId}_${billingMonth}`,
  );
  return db.runTransaction(async (transaction) => {
    const [leaseSnapshot, chargeSnapshot] = await Promise.all([
      transaction.get(leaseRef),
      transaction.get(chargeRef),
    ]);
    if (!leaseSnapshot.exists || chargeSnapshot.exists) return false;
    const lease = leaseSnapshot.data()!;
    if (
      lease.status !== "active" ||
      lease.landlordId !== landlordId
    ) {
      return false;
    }
    if (
      typeof lease.tenantId !== "string" ||
      !lease.tenantId ||
      typeof lease.propertyId !== "string" ||
      !lease.propertyId ||
      typeof lease.unitId !== "string" ||
      !lease.unitId ||
      !Number.isSafeInteger(lease.currentBaseRent) ||
      lease.currentBaseRent < 0
    ) {
      throw new Error(`Active lease ${leaseSnapshot.id} is incomplete.`);
    }

    const [tenantSnapshot, propertySnapshot, unitSnapshot] = await Promise.all([
      transaction.get(db.collection("users").doc(lease.tenantId)),
      transaction.get(db.collection("properties").doc(lease.propertyId)),
      transaction.get(db.collection("units").doc(lease.unitId)),
    ]);
    if (
      !tenantSnapshot.exists ||
      !propertySnapshot.exists ||
      !unitSnapshot.exists
    ) {
      throw new Error(
        `Active lease ${leaseSnapshot.id} has a missing linked record.`,
      );
    }
    const tenant = tenantSnapshot.data()!;
    const property = propertySnapshot.data()!;
    const unit = unitSnapshot.data()!;
    if (
      tenant.role !== "tenant" ||
      tenant.activeLeaseId !== leaseSnapshot.id ||
      property.landlordId !== landlordId ||
      unit.landlordId !== landlordId ||
      unit.propertyId !== lease.propertyId ||
      unit.status !== "occupied" ||
      unit.currentLeaseId !== leaseSnapshot.id
    ) {
      throw new Error(
        `Active lease ${leaseSnapshot.id} has inconsistent linked records.`,
      );
    }

    const dueDay = resolveRentDueDay(lease.joiningDate, lease.rentDueDay);
    const dueDate = rentDueDateForBillingMonth(billingMonth, dueDay);
    if (!dueDay || !dueDate) {
      throw new HttpsError(
        "failed-precondition",
        `Lease ${leaseSnapshot.id} has an invalid rent due day.`,
      );
    }
    const subtotal = lease.currentBaseRent as number;
    const now = FieldValue.serverTimestamp();
    incrementPropertyFinancialRevision(
      transaction,
      db.collection("properties").doc(lease.propertyId),
      propertySnapshot,
      lease.propertyId,
    );
    transaction.create(chargeRef, {
      status: "draft",
      leaseId: leaseSnapshot.id,
      landlordId,
      tenantId: lease.tenantId,
      propertyId: lease.propertyId,
      unitId: lease.unitId,
      billingMonth,
      lineItems: [{type: "rent", label: "Rent", amount: subtotal}],
      subtotal,
      lateFineTotal: 0,
      adjustmentTotal: 0,
      total: subtotal,
      dueDate,
      createdAt: now,
      updatedAt: now,
      createdBy: "billing_cycle",
    });
    return true;
  });
}

async function runConfiguredBillingCycle(scheduleTime: string): Promise<void> {
  const date = billingCycleDate(scheduleTime);
  const currentMonth = billingMonthForCycleDate(date, 0);
  const nextMonth = billingMonthForCycleDate(date, 1);
  const settingsSnapshot = await db.collection("landlordBillingSettings").get();

  for (const settingsDocument of settingsSnapshot.docs) {
    const settings = settingsDocument.data();
    if (
      settings.landlordId !== settingsDocument.id ||
      settings.timeZone !== defaultBillingCycleSettings.timeZone ||
      !isValidBillingCycleSettings(settings)
    ) {
      throw new Error(
        `Invalid billing-cycle settings for ${settingsDocument.id}.`,
      );
    }
    const landlordId = settingsDocument.id;
    const draftToday =
      date.day === effectiveBillingCycleDay(settings.draftDay, currentMonth);
    const sendToday =
      date.day === effectiveBillingCycleDay(settings.sendDay, currentMonth);

    if (draftToday) {
      const leases = await db.collection("leases")
        .where("landlordId", "==", landlordId)
        .where("status", "==", "active")
        .get();
      for (const lease of leases.docs) {
        await createScheduledRentDraft(landlordId, lease.id, nextMonth);
      }
    }

    if (sendToday) {
      const activeLeases = await db.collection("leases")
        .where("landlordId", "==", landlordId)
        .where("status", "==", "active")
        .get();
      for (const lease of activeLeases.docs) {
        await createScheduledRentDraft(landlordId, lease.id, currentMonth);
      }

      const drafts = await db.collection("rentCharges")
        .where("landlordId", "==", landlordId)
        .where("billingMonth", "==", currentMonth)
        .where("status", "==", "draft")
        .get();
      const localDate = `${date.year.toString().padStart(4, "0")}-` +
        `${date.month.toString().padStart(2, "0")}-` +
        `${date.day.toString().padStart(2, "0")}`;
      for (const draft of drafts.docs) {
        await finalizeRentChargeForLandlord(
          landlordId,
          draft.id,
          localDate,
          true,
        );
      }
    }
  }
}

interface SendRentReminderInput {
  rentChargeId: string;
}

export const sendRentReminder = onCall<SendRentReminderInput>(
  async (request) => {
    if (!request.auth) {
      throw new HttpsError("unauthenticated", "User must be authenticated.");
    }
    requireRole(request.auth.token, "landlord");
    const rentChargeId = request.data?.rentChargeId;
    if (
      typeof rentChargeId !== "string" ||
      !rentChargeId.trim() ||
      rentChargeId.includes("/")
    ) {
      throw new HttpsError("invalid-argument", "rentChargeId is required.");
    }
    const uid = request.auth.uid;
    const chargeRef = db.collection("rentCharges").doc(rentChargeId.trim());
    const nowMillis = Date.now();
    const localDate = billingCycleDate(new Date(nowMillis).toISOString());
    const today = `${localDate.year.toString().padStart(4, "0")}-` +
      `${localDate.month.toString().padStart(2, "0")}-` +
      `${localDate.day.toString().padStart(2, "0")}`;

    return db.runTransaction(async (transaction) => {
      const chargeSnapshot = await transaction.get(chargeRef);
      if (!chargeSnapshot.exists) {
        throw new HttpsError("not-found", "Rent bill not found.");
      }
      const charge = chargeSnapshot.data()!;
      if (charge.landlordId !== uid) {
        throw new HttpsError(
          "permission-denied",
          "Only the owning landlord can send this reminder.",
        );
      }
      if (
        charge.status !== "overdue" ||
        typeof charge.dueDate !== "string" ||
        !/^\d{4}-\d{2}-\d{2}$/.test(charge.dueDate) ||
        charge.dueDate >= today ||
        typeof charge.tenantId !== "string" ||
        typeof charge.leaseId !== "string" ||
        typeof charge.propertyId !== "string"
      ) {
        throw new HttpsError(
          "failed-precondition",
          "Reminders can only be sent for overdue bills.",
        );
      }

      const [leaseSnapshot, tenantSnapshot, propertySnapshot] =
        await Promise.all([
          transaction.get(db.collection("leases").doc(charge.leaseId)),
          transaction.get(db.collection("users").doc(charge.tenantId)),
          transaction.get(db.collection("properties").doc(charge.propertyId)),
        ]);
      if (
        !leaseSnapshot.exists ||
        !tenantSnapshot.exists ||
        !propertySnapshot.exists
      ) {
        throw new HttpsError(
          "failed-precondition",
          "Rent bill ownership records are incomplete.",
        );
      }
      const lease = leaseSnapshot.data()!;
      const tenant = tenantSnapshot.data()!;
      const property = propertySnapshot.data()!;
      if (
        lease.landlordId !== uid ||
        lease.tenantId !== charge.tenantId ||
        lease.propertyId !== charge.propertyId ||
        lease.status !== "active" ||
        tenant.role !== "tenant" ||
        property.landlordId !== uid
      ) {
        throw new HttpsError(
          "failed-precondition",
          "Rent bill ownership records are inconsistent.",
        );
      }

      const notificationId = `overdue_rent_reminder_${createHash("sha256")
        .update(`${chargeRef.id}\0${today}`)
        .digest("hex")}`;
      const notificationRef = db.collection("notifications")
        .doc(notificationId);
      const deliveryRef = db.collection("notificationDeliveries")
        .doc(notificationId);
      const [notificationSnapshot, deliverySnapshot] = await Promise.all([
        transaction.get(notificationRef),
        transaction.get(deliveryRef),
      ]);
      if (notificationSnapshot.exists && deliverySnapshot.exists) {
        return {success: true, sent: true, alreadySentToday: true};
      }

      const lastReminderAt = charge.lastReminderAt;
      if (lastReminderAt != null && !(lastReminderAt instanceof Timestamp)) {
        throw new HttpsError(
          "failed-precondition",
          "Rent bill reminder history is invalid.",
        );
      }
      if (
        lastReminderAt instanceof Timestamp &&
        nowMillis - lastReminderAt.toMillis() < 24 * 60 * 60 * 1000
      ) {
        return {success: true, sent: false, alreadySentToday: false};
      }

      const notification = {
        recipientId: charge.tenantId,
        role: "tenant",
        type: "overdue_rent",
        relatedEntity: {type: "rentCharge", id: chargeRef.id},
        title: "Rent bill reminder",
        body: `Your ${charge.billingMonth} rent bill is overdue.`,
        read: false,
        createdAt: FieldValue.serverTimestamp(),
      };
      transaction.update(chargeRef, {
        lastReminderAt: Timestamp.fromMillis(nowMillis),
        updatedAt: FieldValue.serverTimestamp(),
      });
      if (!notificationSnapshot.exists) {
        transaction.create(notificationRef, notification);
      }
      if (!deliverySnapshot.exists) {
        transaction.create(deliveryRef, {
          notificationId,
          recipientId: charge.tenantId,
          status: "pending",
          createdAt: FieldValue.serverTimestamp(),
        });
      }
      return {success: true, sent: true, alreadySentToday: false};
    });
  },
);

interface ApplyAdjustmentInput {
  rentChargeId: string;
  amount: number;
  reason: string;
  idempotencyKey: string;
}

/**
 * Applies an auditable correction without changing the original bill items.
 */
export const applyAdjustment = onCall<ApplyAdjustmentInput>(async (request) => {
  if (!request.auth) {
    throw new HttpsError("unauthenticated", "User must be authenticated.");
  }
  requireRole(request.auth.token, "landlord");

  const uid = request.auth.uid;
  const {rentChargeId, amount, reason, idempotencyKey} = request.data || {};
  if (
    typeof rentChargeId !== "string" ||
      !rentChargeId.trim() ||
      rentChargeId.includes("/")
  ) {
    throw new HttpsError("invalid-argument", "rentChargeId is required.");
  }
  if (!Number.isSafeInteger(amount)) {
    throw new HttpsError(
      "invalid-argument",
      "amount must be an integer number of paise.",
    );
  }
  if (typeof reason !== "string" || !reason.trim()) {
    throw new HttpsError("invalid-argument", "reason is required.");
  }
  if (
    typeof idempotencyKey !== "string" ||
    !/^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i.test(
      idempotencyKey,
    )
  ) {
    throw new HttpsError("invalid-argument", "idempotencyKey must be a UUID.");
  }

  const normalizedIdempotencyKey = idempotencyKey.toLowerCase();
  const rentChargeRef = db.collection("rentCharges").doc(rentChargeId.trim());
  const adjustmentRef = rentChargeRef
    .collection("adjustments")
    .doc(normalizedIdempotencyKey);
  const normalizedReason = reason.trim();

  return await db.runTransaction(async (transaction) => {
    const [rentChargeDoc, adjustmentDoc] = await Promise.all([
      transaction.get(rentChargeRef),
      transaction.get(adjustmentRef),
    ]);
    if (!rentChargeDoc.exists) {
      throw new HttpsError("not-found", "Rent charge not found.");
    }

    const rentCharge = rentChargeDoc.data()!;
    if (rentCharge.landlordId !== uid) {
      throw new HttpsError(
        "permission-denied",
        "Only the owning landlord can adjust this rent charge.",
      );
    }

    if (adjustmentDoc.exists) {
      const adjustment = adjustmentDoc.data()!;
      if (
        adjustment.amount !== amount ||
          adjustment.reason !== normalizedReason ||
          adjustment.createdBy !== uid
      ) {
        throw new HttpsError(
          "already-exists",
          "idempotencyKey was already used for a different adjustment.",
        );
      }
      return {
        success: true,
        adjustmentId: adjustmentDoc.id,
        newAdjustmentTotal: rentCharge.adjustmentTotal,
        newTotal: rentCharge.total,
      };
    }

    if (!["finalized", "due", "overdue"].includes(rentCharge.status)) {
      throw new HttpsError(
        "failed-precondition",
        rentCharge.status === "payment_pending" ?
          "Adjustments are not allowed while payment is pending." :
          rentCharge.status === "paid" ?
            "Paid rent charges cannot be adjusted." :
            "Rent charge must be finalized before it can be adjusted.",
      );
    }

    const {subtotal, lateFineTotal, adjustmentTotal, total} = rentCharge;
    if (
      !Number.isSafeInteger(subtotal) ||
        !Number.isSafeInteger(lateFineTotal) ||
        !Number.isSafeInteger(adjustmentTotal) ||
        !Number.isSafeInteger(total) ||
        !Number.isSafeInteger(subtotal + lateFineTotal + adjustmentTotal) ||
        subtotal + lateFineTotal + adjustmentTotal !== total
    ) {
      throw new HttpsError(
        "failed-precondition",
        "Rent charge totals are inconsistent.",
      );
    }

    const newAdjustmentTotal = adjustmentTotal + amount;
    const newTotal = subtotal + lateFineTotal + newAdjustmentTotal;
    if (
      !Number.isSafeInteger(newAdjustmentTotal) ||
        !Number.isSafeInteger(newTotal)
    ) {
      throw new HttpsError(
        "invalid-argument",
        "Adjustment exceeds the supported integer range.",
      );
    }
    if (newTotal <= 0) {
      throw new HttpsError(
        "failed-precondition",
        "Rent charge total must remain positive after adjustment.",
      );
    }

    if (
      typeof rentCharge.propertyId !== "string" ||
      !rentCharge.propertyId.trim() ||
      rentCharge.propertyId.includes("/")
    ) {
      throw new HttpsError(
        "failed-precondition",
        "Rent charge property reference is invalid."
      );
    }
    const propertyRef = db.collection("properties").doc(rentCharge.propertyId);
    const propertyDoc = await transaction.get(propertyRef);
    if (!propertyDoc.exists) {
      throw new HttpsError("not-found", "Rent charge property not found.");
    }
    if (propertyDoc.get("landlordId") !== uid) {
      throw new HttpsError(
        "permission-denied",
        "Only the owning landlord can adjust this rent charge."
      );
    }

    const now = FieldValue.serverTimestamp();
    transaction.create(adjustmentRef, {
      type: "correction",
      amount,
      reason: normalizedReason,
      createdBy: uid,
      idempotencyKey: normalizedIdempotencyKey,
      createdAt: now,
    });
    if (amount !== 0) {
      incrementPropertyFinancialRevision(
        transaction,
        propertyRef,
        propertyDoc,
        rentCharge.propertyId
      );
      transaction.update(rentChargeRef, {
        adjustmentTotal: newAdjustmentTotal,
        total: newTotal,
        updatedAt: now,
      });
    }

    return {
      success: true,
      adjustmentId: adjustmentRef.id,
      newAdjustmentTotal,
      newTotal,
    };
  });
});

type ExpenseAuditEventType = "correction" | "archive" | "unarchive";

interface CreateExpenseInput {
  propertyId: string;
  category: string;
  description?: string;
  amount: number;
  date: string;
  idempotencyKey: string;
}

interface ExpenseCorrectionChanges {
  category?: string;
  description?: string | null;
  amount?: number;
  date?: string;
}

interface ExpenseMutationInput {
  expenseId: string;
  expectedVersion: number;
  idempotencyKey: string;
  changes?: ExpenseCorrectionChanges;
  reason?: string;
}

const expenseUuidPattern =
  /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;

/**
 * Checks that an expense request contains no unsupported fields.
 * @param {Record<string, unknown>} value Request object
 * @param {string[]} allowed Supported field names
 * @return {boolean} Whether every field is allowed
 */
function hasOnlyExpenseFields(
  value: Record<string, unknown>,
  allowed: string[]
): boolean {
  return Object.keys(value).every((key) => allowed.includes(key));
}

/**
 * Checks that required expense request fields are present.
 * @param {Record<string, unknown>} value Request object
 * @param {string[]} required Required field names
 * @return {boolean} Whether every required field is present
 */
function hasRequiredExpenseFields(
  value: Record<string, unknown>,
  required: string[]
): boolean {
  return required.every((key) =>
    Object.prototype.hasOwnProperty.call(value, key)
  );
}

/**
 * Normalizes a document ID after rejecting unsafe path values.
 * @param {unknown} value Candidate document ID
 * @param {string} field Input field name
 * @return {string} Trimmed document ID
 */
function normalizeExpenseDocumentId(value: unknown, field: string): string {
  if (
    typeof value !== "string" ||
    value.trim().length === 0 ||
    value.includes("/")
  ) {
    throw new HttpsError("invalid-argument", `${field} is required.`);
  }
  return value.trim();
}

/**
 * Validates and normalizes a UUID idempotency key.
 * @param {unknown} value Candidate idempotency key
 * @return {string} Lowercase UUID
 */
function normalizeExpenseIdempotencyKey(value: unknown): string {
  if (typeof value !== "string" || !expenseUuidPattern.test(value)) {
    throw new HttpsError(
      "invalid-argument",
      "idempotencyKey must be a UUID."
    );
  }
  return value.toLowerCase();
}

/**
 * Validates a calendar date in YYYY-MM-DD format.
 * @param {unknown} value Candidate date
 * @return {boolean} Whether the date is valid
 */
function isValidExpenseDate(value: unknown): value is string {
  if (typeof value !== "string") return false;
  const match = /^([0-9]{4})-([0-9]{2})-([0-9]{2})$/.exec(value);
  if (!match) return false;

  const year = Number(match[1]);
  const month = Number(match[2]);
  const day = Number(match[3]);
  if (year < 1 || month < 1 || month > 12) return false;

  const leapYear = year % 4 === 0 && (year % 100 !== 0 || year % 400 === 0);
  const daysInMonth = [
    31,
    leapYear ? 29 : 28,
    31,
    30,
    31,
    30,
    31,
    31,
    30,
    31,
    30,
    31,
  ][month - 1];
  return day >= 1 && day <= daysInMonth;
}

/**
 * Checks persisted expense fields while allowing legacy extension fields.
 * @param {Record<string, unknown>} value Expense snapshot
 * @return {boolean} Whether required schema fields are valid
 */
function isValidExpenseSnapshot(
  value: Record<string, unknown>
): boolean {
  const versionIsValid = !Object.prototype.hasOwnProperty.call(
    value,
    "version"
  ) || (
    typeof value.version === "number" &&
    Number.isSafeInteger(value.version) &&
    value.version >= 0
  );

  return (
    typeof value.propertyId === "string" &&
    value.propertyId.trim().length > 0 &&
    !value.propertyId.includes("/") &&
    typeof value.landlordId === "string" &&
    value.landlordId.trim().length > 0 &&
    typeof value.category === "string" &&
    value.category.trim().length > 0 &&
    typeof value.amount === "number" &&
    Number.isSafeInteger(value.amount) &&
    isValidExpenseDate(value.date) &&
    (value.status === "active" || value.status === "archived") &&
    value.createdAt instanceof Timestamp &&
    value.updatedAt instanceof Timestamp &&
    (!Object.prototype.hasOwnProperty.call(value, "description") ||
      typeof value.description === "string") &&
    versionIsValid
  );
}

/**
 * Reads a stored expense version, treating a legacy omission as version zero.
 * @param {Record<string, unknown>} expense Expense document
 * @return {number} Logical sequential version
 */
function logicalExpenseVersion(
  expense: Record<string, unknown>
): number {
  if (!Object.prototype.hasOwnProperty.call(expense, "version")) return 0;
  if (
    typeof expense.version !== "number" ||
    !Number.isSafeInteger(expense.version) ||
    expense.version < 0
  ) {
    throw new HttpsError(
      "failed-precondition",
      "Expense version is invalid."
    );
  }
  return expense.version;
}

/**
 * Validates the create callable payload against the frozen expense schema.
 * @param {unknown} data Untrusted callable data
 * @return {CreateExpenseInput} Validated create input
 */
function parseCreateExpenseInput(data: unknown): CreateExpenseInput {
  if (
    !isRecord(data) ||
    !hasOnlyExpenseFields(data, [
      "propertyId",
      "category",
      "description",
      "amount",
      "date",
      "idempotencyKey",
    ]) ||
    !hasRequiredExpenseFields(data, [
      "propertyId",
      "category",
      "amount",
      "date",
      "idempotencyKey",
    ])
  ) {
    throw new HttpsError(
      "invalid-argument",
      "Expense input contains missing or unsupported fields."
    );
  }

  const propertyId = normalizeExpenseDocumentId(data.propertyId, "propertyId");
  if (typeof data.category !== "string" || !data.category.trim()) {
    throw new HttpsError("invalid-argument", "category is required.");
  }
  if (
    typeof data.amount !== "number" ||
    !Number.isSafeInteger(data.amount)
  ) {
    throw new HttpsError(
      "invalid-argument",
      "amount must be an integer number of paise."
    );
  }
  if (!isValidExpenseDate(data.date)) {
    throw new HttpsError(
      "invalid-argument",
      "date must be a valid YYYY-MM-DD date."
    );
  }
  if (
    Object.prototype.hasOwnProperty.call(data, "description") &&
    typeof data.description !== "string"
  ) {
    throw new HttpsError("invalid-argument", "description must be a string.");
  }

  return {
    propertyId,
    category: data.category,
    ...(typeof data.description === "string" ?
      {description: data.description} :
      {}),
    amount: data.amount,
    date: data.date,
    idempotencyKey: normalizeExpenseIdempotencyKey(data.idempotencyKey),
  };
}

/**
 * Validates a correction, archive, or unarchive callable payload.
 * @param {unknown} data Untrusted callable data
 * @param {ExpenseAuditEventType} eventType Requested operation
 * @return {ExpenseMutationInput} Validated mutation input
 */
function parseExpenseMutationInput(
  data: unknown,
  eventType: ExpenseAuditEventType
): ExpenseMutationInput {
  const requiredFields = [
    "expenseId",
    "expectedVersion",
    "idempotencyKey",
  ];
  const allowedFields = [...requiredFields];
  if (eventType === "correction") {
    requiredFields.push("changes", "reason");
    allowedFields.push("changes", "reason");
  }
  if (
    !isRecord(data) ||
    !hasOnlyExpenseFields(data, allowedFields) ||
    !hasRequiredExpenseFields(data, requiredFields)
  ) {
    throw new HttpsError(
      "invalid-argument",
      "Expense operation contains missing or unsupported fields."
    );
  }

  if (
    typeof data.expectedVersion !== "number" ||
    !Number.isSafeInteger(data.expectedVersion) ||
    data.expectedVersion < 0
  ) {
    throw new HttpsError(
      "invalid-argument",
      "expectedVersion must be a non-negative safe integer."
    );
  }

  const input: ExpenseMutationInput = {
    expenseId: normalizeExpenseDocumentId(data.expenseId, "expenseId"),
    expectedVersion: data.expectedVersion,
    idempotencyKey: normalizeExpenseIdempotencyKey(data.idempotencyKey),
  };

  if (eventType !== "correction") return input;
  if (!isRecord(data.changes)) {
    throw new HttpsError("invalid-argument", "changes must be an object.");
  }

  const rawChanges = data.changes;
  if (
    Object.keys(rawChanges).length === 0 ||
    !hasOnlyExpenseFields(rawChanges, [
      "category",
      "description",
      "amount",
      "date",
    ])
  ) {
    throw new HttpsError(
      "invalid-argument",
      "changes must contain supported expense fields."
    );
  }

  const changes: ExpenseCorrectionChanges = {};
  if (Object.prototype.hasOwnProperty.call(rawChanges, "category")) {
    if (
      typeof rawChanges.category !== "string" ||
      !rawChanges.category.trim()
    ) {
      throw new HttpsError(
        "invalid-argument",
        "category must be a non-empty string."
      );
    }
    changes.category = rawChanges.category;
  }
  if (Object.prototype.hasOwnProperty.call(rawChanges, "description")) {
    if (
      rawChanges.description !== null &&
      typeof rawChanges.description !== "string"
    ) {
      throw new HttpsError(
        "invalid-argument",
        "description must be a string or null."
      );
    }
    changes.description = rawChanges.description;
  }
  if (Object.prototype.hasOwnProperty.call(rawChanges, "amount")) {
    if (
      typeof rawChanges.amount !== "number" ||
      !Number.isSafeInteger(rawChanges.amount)
    ) {
      throw new HttpsError(
        "invalid-argument",
        "amount must be an integer number of paise."
      );
    }
    changes.amount = rawChanges.amount;
  }
  if (Object.prototype.hasOwnProperty.call(rawChanges, "date")) {
    if (!isValidExpenseDate(rawChanges.date)) {
      throw new HttpsError(
        "invalid-argument",
        "date must be a valid YYYY-MM-DD date."
      );
    }
    changes.date = rawChanges.date;
  }

  if (typeof data.reason !== "string" || !data.reason.trim()) {
    throw new HttpsError(
      "invalid-argument",
      "A non-empty correction reason is required."
    );
  }

  input.changes = changes;
  input.reason = data.reason.trim();
  return input;
}

/**
 * Checks whether a create retry matches its immutable creation event.
 * @param {Record<string, unknown>} event Stored creation event
 * @param {Record<string, unknown>} currentExpense Current root expense
 * @param {CreateExpenseInput} input Validated create input
 * @param {string} uid Authenticated landlord UID
 * @param {string} expenseId Expense document ID
 * @return {boolean} Whether the request is an identical retry
 */
function matchesExpenseCreationRetry(
  event: Record<string, unknown>,
  currentExpense: Record<string, unknown>,
  input: CreateExpenseInput,
  uid: string,
  expenseId: string
): boolean {
  const eventFields = [
    "expenseId",
    "eventType",
    "actorId",
    "createdAt",
    "after",
    "version",
    "idempotencyKey",
  ];
  const after = event.after;
  if (
    !hasOnlyExpenseFields(event, eventFields) ||
    !hasRequiredExpenseFields(event, eventFields) ||
    event.expenseId !== expenseId ||
    event.eventType !== "creation" ||
    event.actorId !== uid ||
    event.version !== 0 ||
    event.idempotencyKey !== input.idempotencyKey ||
    !(event.createdAt instanceof Timestamp) ||
    !isRecord(after) ||
    currentExpense.landlordId !== uid ||
    currentExpense.propertyId !== input.propertyId ||
    !(currentExpense.createdAt instanceof Timestamp) ||
    !currentExpense.createdAt.isEqual(event.createdAt)
  ) {
    return false;
  }

  const expectedAfter: Record<string, unknown> = {
    propertyId: input.propertyId,
    landlordId: uid,
    category: input.category,
    amount: input.amount,
    date: input.date,
    status: "active",
    createdAt: event.createdAt,
    updatedAt: event.createdAt,
    version: 0,
  };
  if (input.description !== undefined) {
    expectedAfter.description = input.description;
  }

  return (
    after.version === 0 &&
    after.createdAt instanceof Timestamp &&
    after.updatedAt instanceof Timestamp &&
    after.createdAt.isEqual(event.createdAt) &&
    after.updatedAt.isEqual(event.createdAt) &&
    isDeepStrictEqual(after, expectedAfter)
  );
}

/**
 * Checks whether a mutation retry matches an immutable audit event.
 * @param {Record<string, unknown>} event Stored audit event
 * @param {ExpenseMutationInput} input Validated mutation input
 * @param {string} uid Authenticated landlord UID
 * @param {ExpenseAuditEventType} eventType Requested operation
 * @return {boolean} Whether the request is an identical retry
 */
function matchesExpenseMutationRetry(
  event: Record<string, unknown>,
  input: ExpenseMutationInput,
  uid: string,
  eventType: ExpenseAuditEventType
): boolean {
  const eventFields = [
    "expenseId",
    "eventType",
    "actorId",
    "createdAt",
    "before",
    "after",
    "version",
    "idempotencyKey",
    ...(eventType === "correction" ? ["reason"] : []),
  ];
  const before = event.before;
  const after = event.after;
  const nextVersion = input.expectedVersion + 1;
  if (
    !hasOnlyExpenseFields(event, eventFields) ||
    !hasRequiredExpenseFields(event, eventFields) ||
    event.expenseId !== input.expenseId ||
    event.eventType !== eventType ||
    event.actorId !== uid ||
    event.idempotencyKey !== input.idempotencyKey ||
    event.version !== nextVersion ||
    !(event.createdAt instanceof Timestamp) ||
    !isRecord(before) ||
    !isRecord(after) ||
    !isValidExpenseSnapshot(before) ||
    !isValidExpenseSnapshot(after)
  ) {
    return false;
  }

  const beforeVersion = logicalExpenseVersion(before);
  if (
    beforeVersion !== input.expectedVersion ||
    after.version !== nextVersion ||
    !(after.updatedAt instanceof Timestamp) ||
    !after.updatedAt.isEqual(event.createdAt)
  ) {
    return false;
  }

  const expectedAfter: Record<string, unknown> = {...before};
  if (eventType === "correction") {
    if (event.reason !== input.reason || !input.changes) return false;
    for (const [field, value] of Object.entries(input.changes)) {
      if (field === "description" && value === null) {
        delete expectedAfter.description;
      } else {
        expectedAfter[field] = value;
      }
    }
  } else {
    if (Object.prototype.hasOwnProperty.call(event, "reason")) return false;
    const expectedCurrentStatus =
      eventType === "archive" ? "active" : "archived";
    if (before.status !== expectedCurrentStatus) return false;
    expectedAfter.status = eventType === "archive" ? "archived" : "active";
  }
  expectedAfter.version = nextVersion;
  expectedAfter.updatedAt = event.createdAt;

  return isDeepStrictEqual(after, expectedAfter);
}

/** Creates an expense and its immutable version-zero creation event. */
export const createExpense = onCall<Record<string, unknown>>(
  async (request) => {
    if (!request.auth) {
      throw new HttpsError("unauthenticated", "User must be authenticated.");
    }
    requireRole(request.auth.token, "landlord");

    const uid = request.auth.uid;
    const input = parseCreateExpenseInput(request.data);
    const expenseId = input.idempotencyKey;
    const expenseRef = db.collection("expenses").doc(expenseId);
    const propertyRef = db.collection("properties").doc(input.propertyId);
    const auditEventRef = expenseRef
      .collection("auditEvents")
      .doc(input.idempotencyKey);

    return await db.runTransaction(async (transaction) => {
      const [propertyDoc, expenseDoc, auditEventDoc] = await Promise.all([
        transaction.get(propertyRef),
        transaction.get(expenseRef),
        transaction.get(auditEventRef),
      ]);
      if (!propertyDoc.exists) {
        throw new HttpsError("not-found", "Property not found.");
      }
      if (propertyDoc.data()?.landlordId !== uid) {
        throw new HttpsError(
          "permission-denied",
          "Only the property's owning landlord can create an expense."
        );
      }

      if (expenseDoc.exists || auditEventDoc.exists) {
        const currentExpense = expenseDoc.data();
        const auditEvent = auditEventDoc.data();
        if (
          currentExpense &&
          auditEvent &&
          isValidExpenseSnapshot(currentExpense) &&
          matchesExpenseCreationRetry(
            auditEvent,
            currentExpense,
            input,
            uid,
            expenseId
          )
        ) {
          return {
            success: true,
            expenseId,
            eventId: auditEventDoc.id,
            version: 0,
          };
        }
        throw new HttpsError(
          "already-exists",
          "idempotencyKey was already used for a different expense."
        );
      }

      const now = FieldValue.serverTimestamp();
      const expenseData: Record<string, unknown> = {
        propertyId: input.propertyId,
        landlordId: uid,
        category: input.category,
        amount: input.amount,
        date: input.date,
        status: "active",
        createdAt: now,
        updatedAt: now,
        version: 0,
      };
      if (input.description !== undefined) {
        expenseData.description = input.description;
      }

      transaction.create(expenseRef, expenseData);
      transaction.create(auditEventRef, {
        expenseId,
        eventType: "creation",
        actorId: uid,
        createdAt: now,
        after: expenseData,
        version: 0,
        idempotencyKey: input.idempotencyKey,
      });
      incrementPropertyFinancialRevision(
        transaction,
        propertyRef,
        propertyDoc,
        input.propertyId
      );

      return {
        success: true,
        expenseId,
        eventId: auditEventRef.id,
        version: 0,
      };
    });
  }
);

/**
 * Applies an atomic correction, archive, or unarchive transition.
 * @param {string} uid Authenticated landlord UID
 * @param {ExpenseAuditEventType} eventType Requested operation
 * @param {ExpenseMutationInput} input Validated mutation input
 * @return {Promise<Record<string, unknown>>} Committed event identifiers
 */
async function applyExpenseMutation(
  uid: string,
  eventType: ExpenseAuditEventType,
  input: ExpenseMutationInput
): Promise<Record<string, unknown>> {
  const expenseRef = db.collection("expenses").doc(input.expenseId);
  const auditEventRef = expenseRef
    .collection("auditEvents")
    .doc(input.idempotencyKey);

  return await db.runTransaction(async (transaction) => {
    const expenseDoc = await transaction.get(expenseRef);
    if (!expenseDoc.exists) {
      throw new HttpsError("not-found", "Expense not found.");
    }

    const storedExpense = expenseDoc.data();
    if (!storedExpense || !isRecord(storedExpense)) {
      throw new HttpsError(
        "failed-precondition",
        "Expense document is invalid."
      );
    }
    if (storedExpense.landlordId !== uid) {
      throw new HttpsError(
        "permission-denied",
        "Only the owning landlord can change this expense."
      );
    }
    if (
      typeof storedExpense.propertyId !== "string" ||
      !storedExpense.propertyId.trim() ||
      storedExpense.propertyId.includes("/")
    ) {
      throw new HttpsError(
        "failed-precondition",
        "Expense property reference is invalid."
      );
    }

    const propertyRef = db
      .collection("properties")
      .doc(storedExpense.propertyId);
    const [propertyDoc, auditEventDoc] = await Promise.all([
      transaction.get(propertyRef),
      transaction.get(auditEventRef),
    ]);
    if (!propertyDoc.exists) {
      throw new HttpsError("not-found", "Expense property not found.");
    }
    if (propertyDoc.data()?.landlordId !== uid) {
      throw new HttpsError(
        "permission-denied",
        "Expense property is not owned by the caller."
      );
    }
    if (!isValidExpenseSnapshot(storedExpense)) {
      throw new HttpsError(
        "failed-precondition",
        "Expense document does not satisfy the expense schema."
      );
    }

    if (auditEventDoc.exists) {
      const auditEvent = auditEventDoc.data();
      if (
        auditEvent &&
        matchesExpenseMutationRetry(auditEvent, input, uid, eventType)
      ) {
        return {
          success: true,
          expenseId: input.expenseId,
          eventId: auditEventDoc.id,
          version: auditEvent.version,
        };
      }
      throw new HttpsError(
        "already-exists",
        "idempotencyKey was already used for a different expense operation."
      );
    }

    const currentVersion = logicalExpenseVersion(storedExpense);
    if (currentVersion !== input.expectedVersion) {
      throw new HttpsError(
        "failed-precondition",
        "Expense version changed; reload before retrying."
      );
    }
    if (
      eventType === "archive" &&
      storedExpense.status !== "active"
    ) {
      throw new HttpsError(
        "failed-precondition",
        "Only an active expense can be archived."
      );
    }
    if (
      eventType === "unarchive" &&
      storedExpense.status !== "archived"
    ) {
      throw new HttpsError(
        "failed-precondition",
        "Only an archived expense can be unarchived."
      );
    }

    const nextVersion = currentVersion + 1;
    if (!Number.isSafeInteger(nextVersion)) {
      throw new HttpsError(
        "failed-precondition",
        "Expense version cannot be incremented safely."
      );
    }

    const before: Record<string, unknown> = {...storedExpense};
    const after: Record<string, unknown> = {...before};
    if (eventType === "correction" && input.changes) {
      for (const [field, value] of Object.entries(input.changes)) {
        if (field === "description" && value === null) {
          delete after.description;
        } else {
          after[field] = value;
        }
      }
    } else if (eventType === "archive") {
      after.status = "archived";
    } else if (eventType === "unarchive") {
      after.status = "active";
    }

    const now = FieldValue.serverTimestamp();
    after.version = nextVersion;
    after.updatedAt = now;
    const auditEvent: Record<string, unknown> = {
      expenseId: input.expenseId,
      eventType,
      actorId: uid,
      createdAt: now,
      before,
      after,
      version: nextVersion,
      idempotencyKey: input.idempotencyKey,
    };
    if (eventType === "correction") {
      auditEvent.reason = input.reason;
    }

    incrementPropertyFinancialRevision(
      transaction,
      propertyRef,
      propertyDoc,
      storedExpense.propertyId
    );
    transaction.set(expenseRef, after);
    transaction.create(auditEventRef, auditEvent);

    return {
      success: true,
      expenseId: input.expenseId,
      eventId: auditEventRef.id,
      version: nextVersion,
    };
  });
}

/** Corrects an expense while preserving its prior state in an audit event. */
export const correctExpense = onCall<Record<string, unknown>>(
  async (request) => {
    if (!request.auth) {
      throw new HttpsError("unauthenticated", "User must be authenticated.");
    }
    requireRole(request.auth.token, "landlord");
    const input = parseExpenseMutationInput(request.data, "correction");
    return await applyExpenseMutation(request.auth.uid, "correction", input);
  }
);

/** Archives an expense through an immutable status-transition event. */
export const archiveExpense = onCall<Record<string, unknown>>(
  async (request) => {
    if (!request.auth) {
      throw new HttpsError("unauthenticated", "User must be authenticated.");
    }
    requireRole(request.auth.token, "landlord");
    const input = parseExpenseMutationInput(request.data, "archive");
    return await applyExpenseMutation(request.auth.uid, "archive", input);
  }
);

/** Unarchives an expense through an immutable status-transition event. */
export const unarchiveExpense = onCall<Record<string, unknown>>(
  async (request) => {
    if (!request.auth) {
      throw new HttpsError("unauthenticated", "User must be authenticated.");
    }
    requireRole(request.auth.token, "landlord");
    const input = parseExpenseMutationInput(request.data, "unarchive");
    return await applyExpenseMutation(request.auth.uid, "unarchive", input);
  }
);

/** Input accepted by authenticated device-token callables. */
interface DeviceTokenInput {
  expectedUid: string;
  token: string;
  platform: "android" | "ios" | "web";
}

/**
 * Validates token input before deriving a user-scoped document path.
 * @param {unknown} data Untrusted callable data
 * @return {DeviceTokenInput} Validated token and platform
 */
function validateDeviceTokenInput(data: unknown): DeviceTokenInput {
  const input = data as Partial<DeviceTokenInput> | null;
  if (
    typeof input?.expectedUid !== "string" ||
    input.expectedUid.trim().length === 0
  ) {
    throw new HttpsError(
      "invalid-argument",
      "An expected authenticated user is required.",
    );
  }
  if (
    typeof input?.token !== "string" ||
    input.token.trim().length < 20 ||
    input.token.length > 4096
  ) {
    throw new HttpsError("invalid-argument", "A valid FCM token is required.");
  }
  if (!["android", "ios", "web"].includes(input.platform as string)) {
    throw new HttpsError(
      "invalid-argument",
      "A supported platform is required.",
    );
  }
  return {
    expectedUid: input.expectedUid,
    token: input.token,
    platform: input.platform as DeviceTokenInput["platform"],
  };
}

/**
 * Stores an FCM token under the authenticated user's private device-token path.
 */
export const registerDeviceToken = onCall<DeviceTokenInput>(async (request) => {
  if (!request.auth) {
    throw new HttpsError("unauthenticated", "User must be authenticated.");
  }
  const {expectedUid, token, platform} = validateDeviceTokenInput(
    request.data,
  );
  if (expectedUid !== request.auth.uid) {
    throw new HttpsError(
      "permission-denied",
      "The authenticated user changed during token registration.",
    );
  }
  const userRef = db.collection("users").doc(request.auth.uid);
  const tokenRef = userRef
    .collection("deviceTokens")
    .doc(deviceTokenDocumentId(token));

  await db.runTransaction(async (transaction) => {
    const [user, existingToken] = await Promise.all([
      transaction.get(userRef),
      transaction.get(tokenRef),
    ]);
    if (!user.exists || !["landlord", "tenant"].includes(user.get("role"))) {
      throw new HttpsError(
        "failed-precondition",
        "Complete onboarding before registering notifications.",
      );
    }

    const now = FieldValue.serverTimestamp();
    transaction.set(tokenRef, {
      token,
      platform,
      createdAt: existingToken.exists ? existingToken.get("createdAt") : now,
      updatedAt: now,
    });
  });

  return {success: true};
});

/**
 * Removes only the current authenticated user's registered device token.
 */
export const unregisterDeviceToken = onCall<{
  expectedUid: string;
  token: string;
}>(async (request) => {
  if (!request.auth) {
    throw new HttpsError("unauthenticated", "User must be authenticated.");
  }
  const {expectedUid, token} = validateDeviceTokenInput({
    expectedUid: request.data?.expectedUid,
    token: request.data?.token,
    platform: "android",
  });
  if (expectedUid !== request.auth.uid) {
    throw new HttpsError(
      "permission-denied",
      "The authenticated user changed before token removal.",
    );
  }
  await db
    .collection("users")
    .doc(request.auth.uid)
    .collection("deviceTokens")
    .doc(deviceTokenDocumentId(token))
    .delete();
  return {success: true};
});

export const preparePaymentProofUpload = onCall<PreparePaymentUploadInput>(
  {secrets: [paymentUploadTokenSecret]},
  async (request) => {
    if (!request.auth) {
      throw new HttpsError("unauthenticated", "User must be authenticated.");
    }
    requireRole(request.auth.token, "tenant");
    const service = createPaymentUploadService({
      db,
      uploadUrl: paymentProofUploadUrl(request),
      tokenSecret: paymentUploadTokenSecret.value(),
    });
    return service.prepare(
      request.auth?.uid,
      request.auth?.token.role,
      request.data,
    );
  },
);

export const prepareSecurityDepositProofUpload =
  onCall<PrepareSecurityDepositUploadInput>(
    {secrets: [paymentUploadTokenSecret]},
    async (request) => {
      if (!request.auth) {
        throw new HttpsError("unauthenticated", "User must be authenticated.");
      }
      requireRole(request.auth.token, "tenant");
      const service = createPaymentUploadService({
        db,
        uploadUrl: paymentProofUploadUrl(request),
        tokenSecret: paymentUploadTokenSecret.value(),
      });
      return service.prepareSecurityDeposit(
        request.auth.uid,
        request.auth.token.role,
        request.data,
      );
    },
  );

export const preparePropertyQrImageUpload = onCall(
  {secrets: [paymentUploadTokenSecret]},
  async (request) => {
    if (!request.auth) {
      throw new HttpsError("unauthenticated", "User must be authenticated.");
    }
    requireRole(request.auth.token, "landlord");
    const service = createPropertyQrUploadService({
      db,
      tokenSecret: paymentUploadTokenSecret.value(),
      uploadUrl: propertyQrImageUploadUrl(request),
    });
    return service.prepare(
      request.auth.uid,
      request.auth.token.role,
      request.data,
    );
  },
);

export const uploadPropertyQrImage = onRequest(
  {
    secrets: [
      cloudinaryCloudName,
      cloudinaryApiKey,
      cloudinaryApiSecret,
      paymentUploadTokenSecret,
    ],
    timeoutSeconds: 120,
    memory: "512MiB",
  },
  async (request, response) => {
    await createPropertyQrUploadHttpHandler(
      () =>
        createPropertyQrUploadService({
          db,
          tokenSecret: paymentUploadTokenSecret.value(),
          cloudName: cloudinaryCloudName.value(),
          cloudinary: createCloudinaryGateway({
            cloudName: cloudinaryCloudName.value(),
            apiKey: cloudinaryApiKey.value(),
            apiSecret: cloudinaryApiSecret.value(),
          }),
        }),
      (error) => logger.error("Property QR image upload failed.", error),
    )(request, response);
  },
);

export const submitSecurityDepositPayment = onCall(
  {
    secrets: [cloudinaryCloudName, cloudinaryApiKey, cloudinaryApiSecret],
  },
  async (request) => {
    if (!request.auth) {
      throw new HttpsError("unauthenticated", "User must be authenticated.");
    }
    requireRole(request.auth.token, "tenant");
    const service = createSecurityDepositService({
      db,
      cloudinary: createCloudinaryGateway({
        cloudName: cloudinaryCloudName.value(),
        apiKey: cloudinaryApiKey.value(),
        apiSecret: cloudinaryApiSecret.value(),
      }),
    });
    return service.submit(
      request.auth.uid,
      request.auth.token.role,
      request.data,
    );
  },
);

export const reviewSecurityDepositPayment = onCall(
  async (request) => {
    if (!request.auth) {
      throw new HttpsError("unauthenticated", "User must be authenticated.");
    }
    requireRole(request.auth.token, "landlord");
    const service = createSecurityDepositService({db});
    return service.review(
      request.auth.uid,
      request.auth.token.role,
      request.data,
    );
  },
);

export const undoSecurityDepositPaymentReview = onCall(
  async (request) => {
    if (!request.auth) {
      throw new HttpsError("unauthenticated", "User must be authenticated.");
    }
    requireRole(request.auth.token, "landlord");
    const service = createSecurityDepositService({db});
    return service.undoReview(
      request.auth.uid,
      request.auth.token.role,
      request.data,
    );
  },
);

export const createUpiPayment = onCall<CreateUpiPaymentInput>(
  {
    secrets: [cloudinaryCloudName, cloudinaryApiKey, cloudinaryApiSecret],
  },
  async (request) => {
    if (!request.auth) {
      throw new HttpsError("unauthenticated", "User must be authenticated.");
    }
    requireRole(request.auth.token, "tenant");
    const service = createPaymentUploadService({
      db,
      cloudinary: createCloudinaryGateway({
        cloudName: cloudinaryCloudName.value(),
        apiKey: cloudinaryApiKey.value(),
        apiSecret: cloudinaryApiSecret.value(),
      }),
    });
    return service.create(
      request.auth.uid,
      request.auth.token.role,
      request.data,
    );
  },
);

export const verifyUpiPayment = onCall<VerifyUpiPaymentInput>(
  async (request) => {
    if (!request.auth) {
      throw new HttpsError("unauthenticated", "User must be authenticated.");
    }
    requireRole(request.auth.token, "landlord");
    const service = createPaymentUploadService({db});
    return service.verify(
      request.auth.uid,
      request.auth.token.role,
      request.data,
    );
  },
);

export const undoUpiPaymentReview = onCall<UndoPaymentReviewInput>(
  async (request) => {
    if (!request.auth) {
      throw new HttpsError("unauthenticated", "User must be authenticated.");
    }
    requireRole(request.auth.token, "landlord");
    const service = createPaymentUploadService({db});
    return service.undoReview(
      request.auth.uid,
      request.auth.token.role,
      request.data,
    );
  },
);

export const uploadPaymentProof = onRequest(
  {
    secrets: [
      cloudinaryCloudName,
      cloudinaryApiKey,
      cloudinaryApiSecret,
      paymentUploadTokenSecret,
    ],
    timeoutSeconds: 120,
    memory: "512MiB",
  },
  async (request, response) => {
    await createPaymentUploadHttpHandler(
      () =>
        createPaymentUploadService({
          db,
          tokenSecret: paymentUploadTokenSecret.value(),
          cloudinary: createCloudinaryGateway({
            cloudName: cloudinaryCloudName.value(),
            apiKey: cloudinaryApiKey.value(),
            apiSecret: cloudinaryApiSecret.value(),
          }),
        }),
      (error) => logger.error("Payment proof upload failed.", error),
    )(request, response);
  },
);

export const recoverPaymentProofCleanup = onSchedule(
  {
    schedule: "every 15 minutes",
    timeZone: "Etc/UTC",
    retryCount: 1,
    maxRetrySeconds: 300,
    secrets: [cloudinaryCloudName, cloudinaryApiKey, cloudinaryApiSecret],
  },
  async () => {
    const service = createPaymentUploadService({
      db,
      cloudinary: createCloudinaryGateway({
        cloudName: cloudinaryCloudName.value(),
        apiKey: cloudinaryApiKey.value(),
        apiSecret: cloudinaryApiSecret.value(),
      }),
    });
    await service.recoverCleanup();
  },
);

export const send25thLandlordReminder = onSchedule(
  {
    schedule: "0 9 25 * *",
    timeZone: "Etc/UTC",
    retryCount: 3,
    maxRetrySeconds: 7200,
  },
  async (event) => {
    await run25thLandlordReminder(db, event.scheduleTime);
  },
);

export const send1stTenantNotifications = onSchedule(
  {
    schedule: "0 9 1 * *",
    timeZone: "Etc/UTC",
    retryCount: 3,
    maxRetrySeconds: 7200,
  },
  async (event) => {
    await run1stTenantNotifications(db, event.scheduleTime);
  },
);

export const runLandlordBillingCycle = onSchedule(
  {
    schedule: "0 9 * * *",
    timeZone: "Asia/Kolkata",
    retryCount: 3,
    maxRetrySeconds: 7200,
  },
  async (event) => {
    await runConfiguredBillingCycle(event.scheduleTime);
  },
);

export const expandNotificationDelivery = onDocumentCreated(
  {
    document: "notificationDeliveries/{notificationId}",
    retry: true,
  },
  async (event) => {
    const notificationId = event.params.notificationId;
    await expandNotificationDeliveries(db, notificationId);
  },
);

export const deliverNotificationToRegisteredDevice = onDocumentCreated(
  {
    document: "notificationDeliveries/{notificationId}/devices/{tokenHash}",
    retry: true,
  },
  async (event) => {
    await deliverNotificationToDevice(
      db,
      {
        notificationId: event.params.notificationId,
        tokenHash: event.params.tokenHash,
      },
      (message) => getMessaging().send(message),
    );
  },
);

export const recoverNotificationDeliveries = onSchedule(
  {
    schedule: "every 5 minutes",
    timeZone: "Etc/UTC",
    retryCount: 1,
    maxRetrySeconds: 300,
  },
  async () => {
    await recoverNotificationDeliveryTasks(db, (message) =>
      getMessaging().send(message),
    );
  },
);

interface PaymentReportCursor {
  seconds: number;
  nanoseconds: number;
  id: string;
}

interface FinancialReportCursors extends FinancialReportCursorContext {
  bills: string | null;
  payments: PaymentReportCursor | null;
  expenses: string | null;
  depositAttempts: PaymentReportCursor | null;
}

type FinancialReportStream =
  | "bills"
  | "payments"
  | "expenses"
  | "depositAttempts";

interface FinancialReportCursorContext {
  financialRevision: number;
  asOfUtcDate: string;
}

interface FinancialReportCursorPayload {
  version: number;
  uid: string;
  propertyId: string;
  month: string;
  stream: FinancialReportStream;
  position: string | PaymentReportCursor;
  financialRevision: number;
  asOfUtcDate: string;
  issuedAt: number;
  expiresAt: number;
}

interface DecodedFinancialReportCursor<TPosition> {
  financialRevision: number;
  asOfUtcDate: string;
  position: TPosition;
  issuedAt: number;
  expiresAt: number;
}

interface FinancialReportInput {
  propertyId?: unknown;
  month?: unknown;
  pageSize?: unknown;
  cursors?: unknown;
}

const defaultFinancialReportPageSize = 5;
const maxFinancialReportPageSize = 10;
const expenseAuditEventPageSize = 100;
const financialReportCursorVersion = 4;
const financialReportCursorLifetimeSeconds = 30 * 60;
const maxFinancialReportCursorLength = 4096;

/**
 * Validates a required reporting string field.
 * @param {unknown} value Candidate value
 * @param {string} label Field name for errors
 * @param {"invalid-argument" | "failed-precondition"} errorCode Error category
 * @return {string} Validated value
 */
function reportString(
  value: unknown,
  label: string,
  errorCode: "invalid-argument" | "failed-precondition"
): string {
  if (typeof value !== "string" || value.trim().length === 0) {
    throw new HttpsError(errorCode, `${label} is invalid.`);
  }
  return value;
}

/**
 * Validates an integer-paise value.
 * @param {unknown} value Candidate amount
 * @param {string} label Field name for errors
 * @param {boolean} allowNegative Whether negative adjustments are allowed
 * @return {number} Validated amount
 */
function reportPaise(
  value: unknown,
  label: string,
  allowNegative = false
): number {
  if (
    typeof value !== "number" ||
    !Number.isSafeInteger(value) ||
    (!allowNegative && value < 0)
  ) {
    throw new HttpsError("failed-precondition", `${label} is invalid.`);
  }
  return value;
}

/**
 * Requires a persisted record to be a plain object.
 * @param {unknown} value Candidate record
 * @param {string} label Record name for errors
 * @return {Record<string, unknown>} Validated record
 */
function reportRecord(
  value: unknown,
  label: string
): Record<string, unknown> {
  if (!isRecord(value)) {
    throw new HttpsError("failed-precondition", `${label} is invalid.`);
  }
  return value;
}

/**
 * Throws the callable's standard cursor-input error.
 * @param {string} message Explanation of invalid cursor input
 */
function invalidReportCursor(message = "The report cursor is invalid."): never {
  throw new HttpsError("invalid-argument", message);
}

/**
 * Resolves the configured HMAC key for report cursors.
 * @return {string} Signing key with sufficient entropy length
 */
function getFinancialReportCursorKey(): string {
  const paymentTokenKey = paymentUploadTokenSecret.value();
  if (Buffer.byteLength(paymentTokenKey, "utf8") < 32) {
    throw new HttpsError(
      "internal",
      "Financial report cursor signing is not configured."
    );
  }
  return createHmac("sha256", paymentTokenKey)
    .update("rently:financial-report-cursor:v3", "utf8")
    .digest("base64url");
}

/**
 * Encodes an authenticated report-stream cursor.
 * @param {FinancialReportCursorPayload} payload Bound stream position
 * @param {string} key HMAC key
 * @return {string} Opaque base64url cursor
 */
function encodeFinancialReportCursor(
  payload: FinancialReportCursorPayload,
  key: string
): string {
  const encodedPayload = Buffer.from(JSON.stringify(payload), "utf8")
    .toString("base64url");
  const signature = createHmac("sha256", key)
    .update(encodedPayload, "utf8")
    .digest("base64url");
  return `${encodedPayload}.${signature}`;
}

function decodeFinancialReportCursor(
  value: unknown,
  expectedStream: "bills" | "expenses",
  uid: string,
  propertyId: string,
  month: string,
  key: string
): DecodedFinancialReportCursor<string>;
function decodeFinancialReportCursor(
  value: unknown,
  expectedStream: "payments" | "depositAttempts",
  uid: string,
  propertyId: string,
  month: string,
  key: string
): DecodedFinancialReportCursor<PaymentReportCursor>;
/**
 * Validates a signed cursor for its caller, report, and pagination stream.
 * @param {unknown} value Untrusted opaque cursor
 * @param {FinancialReportStream} expectedStream Expected cursor stream
 * @param {string} uid Authenticated caller UID
 * @param {string} propertyId Selected property
 * @param {string} month Reporting month
 * @param {string} key HMAC key
 * @return {DecodedFinancialReportCursor<string | PaymentReportCursor>}
 * Validated report context and stream position
 */
function decodeFinancialReportCursor(
  value: unknown,
  expectedStream: FinancialReportStream,
  uid: string,
  propertyId: string,
  month: string,
  key: string
): DecodedFinancialReportCursor<string | PaymentReportCursor> {
  if (
    typeof value !== "string" ||
    value.length > maxFinancialReportCursorLength
  ) {
    return invalidReportCursor();
  }
  const parts = value.split(".");
  if (
    parts.length !== 2 ||
    !/^[A-Za-z0-9_-]+$/.test(parts[0]) ||
    !/^[A-Za-z0-9_-]+$/.test(parts[1])
  ) {
    return invalidReportCursor();
  }
  const encodedPayload = parts[0];
  const suppliedSignature = Buffer.from(parts[1], "base64url");
  const expectedSignature = createHmac("sha256", key)
    .update(encodedPayload, "utf8")
    .digest();
  if (
    suppliedSignature.toString("base64url") !== parts[1] ||
    suppliedSignature.length !== expectedSignature.length ||
    !timingSafeEqual(suppliedSignature, expectedSignature)
  ) {
    return invalidReportCursor("The report cursor signature is invalid.");
  }

  const encodedBytes = Buffer.from(encodedPayload, "base64url");
  if (encodedBytes.toString("base64url") !== encodedPayload) {
    return invalidReportCursor();
  }
  let decoded: unknown;
  try {
    decoded = JSON.parse(encodedBytes.toString("utf8"));
  } catch {
    return invalidReportCursor();
  }
  if (!isRecord(decoded)) return invalidReportCursor();
  const fields = [
    "version",
    "uid",
    "propertyId",
    "month",
    "stream",
    "position",
    "financialRevision",
    "asOfUtcDate",
    "issuedAt",
    "expiresAt",
  ];
  if (
    Object.keys(decoded).length !== fields.length ||
    fields.some((field) =>
      !Object.prototype.hasOwnProperty.call(decoded, field)
    )
  ) {
    return invalidReportCursor();
  }
  if (decoded.version !== financialReportCursorVersion) {
    return invalidReportCursor("The report cursor version is unsupported.");
  }
  if (
    decoded.uid !== uid ||
    decoded.propertyId !== propertyId ||
    decoded.month !== month ||
    decoded.stream !== expectedStream
  ) {
    return invalidReportCursor(
      "The report cursor does not match this caller, report, or stream."
    );
  }
  if (
    typeof decoded.financialRevision !== "number" ||
    !Number.isSafeInteger(decoded.financialRevision) ||
    decoded.financialRevision < 0 ||
    typeof decoded.asOfUtcDate !== "string" ||
    !/^[0-9]{4}-[0-9]{2}-[0-9]{2}$/.test(decoded.asOfUtcDate)
  ) {
    return invalidReportCursor();
  }
  const nowSeconds = Math.floor(Date.now() / 1000);
  if (
    typeof decoded.issuedAt !== "number" ||
    !Number.isSafeInteger(decoded.issuedAt) ||
    typeof decoded.expiresAt !== "number" ||
    !Number.isSafeInteger(decoded.expiresAt) ||
    decoded.expiresAt - decoded.issuedAt !==
      financialReportCursorLifetimeSeconds ||
    decoded.issuedAt > nowSeconds
  ) {
    return invalidReportCursor();
  }
  if (decoded.expiresAt <= nowSeconds) {
    return invalidReportCursor(
      "The report cursor has expired. Restart pagination from page one."
    );
  }
  const asOfUtcDate = new Date(`${decoded.asOfUtcDate}T00:00:00.000Z`);
  if (
    !Number.isFinite(asOfUtcDate.getTime()) ||
    asOfUtcDate.toISOString().slice(0, 10) !== decoded.asOfUtcDate
  ) {
    return invalidReportCursor();
  }

  if (expectedStream !== "payments") {
    const position = decoded.position;
    if (
      typeof position !== "string" ||
      position.length === 0 ||
      position.includes("/") ||
      Buffer.byteLength(position, "utf8") > 1500
    ) {
      return invalidReportCursor();
    }
    return {
      financialRevision: decoded.financialRevision,
      asOfUtcDate: decoded.asOfUtcDate,
      position,
      issuedAt: decoded.issuedAt,
      expiresAt: decoded.expiresAt,
    };
  }

  const position = decoded.position;
  if (
    !isRecord(position) ||
    Object.keys(position).length !== 3 ||
    !["seconds", "nanoseconds", "id"].every((field) =>
      Object.prototype.hasOwnProperty.call(position, field)
    ) ||
    typeof position.seconds !== "number" ||
    !Number.isSafeInteger(position.seconds) ||
    typeof position.nanoseconds !== "number" ||
    !Number.isInteger(position.nanoseconds) ||
    position.nanoseconds < 0 ||
    position.nanoseconds >= 1_000_000_000 ||
    typeof position.id !== "string" ||
    position.id.length === 0 ||
    position.id.includes("/") ||
    Buffer.byteLength(position.id, "utf8") > 1500
  ) {
    return invalidReportCursor();
  }
  return {
    financialRevision: decoded.financialRevision,
    asOfUtcDate: decoded.asOfUtcDate,
    issuedAt: decoded.issuedAt,
    expiresAt: decoded.expiresAt,
    position: {
      seconds: position.seconds,
      nanoseconds: position.nanoseconds,
      id: position.id,
    },
  };
}

/**
 * Parses independently signed cursor tokens for all report streams.
 * @param {unknown} value Untrusted cursor object
 * @param {string} uid Authenticated caller UID
 * @param {string} propertyId Selected property
 * @param {string} month Reporting month
 * @param {string} key HMAC key
 * @return {FinancialReportCursors | null} Validated stream positions
 */
function parseFinancialReportCursors(
  value: unknown,
  uid: string,
  propertyId: string,
  month: string,
  key: string
): FinancialReportCursors | null {
  if (value === undefined) return null;
  if (
    !isRecord(value) ||
    Object.keys(value).length !== 4 ||
    !["bills", "payments", "expenses", "depositAttempts"].every((field) =>
      Object.prototype.hasOwnProperty.call(value, field)
    )
  ) {
    return invalidReportCursor("cursors must contain all report streams.");
  }
  const bills = value.bills === null ? null :
    decodeFinancialReportCursor(
      value.bills,
      "bills",
      uid,
      propertyId,
      month,
      key
    );
  const payments = value.payments === null ? null :
    decodeFinancialReportCursor(
      value.payments,
      "payments",
      uid,
      propertyId,
      month,
      key
    );
  const expenses = value.expenses === null ? null :
    decodeFinancialReportCursor(
      value.expenses,
      "expenses",
      uid,
      propertyId,
      month,
      key
    );
  const depositAttempts = value.depositAttempts === null ? null :
    decodeFinancialReportCursor(
      value.depositAttempts,
      "depositAttempts",
      uid,
      propertyId,
      month,
      key
    );
  const presentCursors = [bills, payments, expenses, depositAttempts].filter(
    (cursor) => cursor !== null
  );
  if (presentCursors.length === 0) {
    return invalidReportCursor(
      "At least one report stream cursor is required."
    );
  }
  const context = presentCursors[0];
  if (presentCursors.some((cursor) =>
    cursor.financialRevision !== context.financialRevision ||
    cursor.asOfUtcDate !== context.asOfUtcDate ||
    cursor.issuedAt !== context.issuedAt ||
    cursor.expiresAt !== context.expiresAt
  )) {
    return invalidReportCursor(
      "Report cursors do not share the same revision, as-of date, and " +
        "lifetime."
    );
  }
  return {
    financialRevision: context.financialRevision,
    asOfUtcDate: context.asOfUtcDate,
    bills: bills?.position ?? null,
    payments: payments?.position ?? null,
    expenses: expenses?.position ?? null,
    depositAttempts: depositAttempts?.position ?? null,
  };
}

/**
 * Confirms every signed cursor still identifies a record in its report stream.
 * @param {FinancialReportCursors | null} cursors Parsed cursor positions
 * @param {string} propertyId Selected property
 * @param {string} landlordId Authenticated landlord UID
 * @param {string} month Reporting month
 * @param {Timestamp} start Inclusive payment period start
 * @param {Timestamp} end Exclusive payment period end
 * @return {Promise<void>} Resolves when all cursor references are valid
 */
async function validateFinancialReportCursorReferences(
  cursors: FinancialReportCursors | null,
  propertyId: string,
  landlordId: string,
  month: string,
  start: Timestamp,
  end: Timestamp
): Promise<void> {
  if (!cursors) return;
  const checks: Promise<void>[] = [];
  if (cursors.bills !== null) {
    const billCursor = cursors.bills;
    checks.push((async () => {
      const bill = await db.collection("rentCharges").doc(billCursor)
        .get();
      if (
        !bill.exists ||
        bill.get("propertyId") !== propertyId ||
        bill.get("landlordId") !== landlordId ||
        bill.get("billingMonth") !== month
      ) {
        invalidReportCursor(
          "The bill cursor document is missing or mismatched."
        );
      }
    })());
  }
  if (cursors.expenses !== null) {
    const expenseCursor = cursors.expenses;
    checks.push((async () => {
      const expense = await db.collection("expenses").doc(expenseCursor)
        .get();
      if (
        !expense.exists ||
        expense.get("propertyId") !== propertyId ||
        expense.get("landlordId") !== landlordId
      ) {
        invalidReportCursor(
          "The expense cursor document is missing or mismatched."
        );
      }
    })());
  }
  if (cursors.payments !== null) {
    const paymentCursor = cursors.payments;
    checks.push((async () => {
      const payment = await db.collection("payments")
        .doc(paymentCursor.id)
        .get();
      const submittedAt = payment.get("submittedAt");
      const cursorTimestamp = new Timestamp(
        paymentCursor.seconds,
        paymentCursor.nanoseconds
      );
      if (
        !payment.exists ||
        payment.get("propertyId") !== propertyId ||
        payment.get("landlordId") !== landlordId ||
        !(submittedAt instanceof Timestamp) ||
        !submittedAt.isEqual(cursorTimestamp) ||
        submittedAt.toMillis() < start.toMillis() ||
        submittedAt.toMillis() >= end.toMillis()
      ) {
        invalidReportCursor(
          "The payment cursor document is missing or mismatched."
        );
      }
      if (cursors.depositAttempts !== null) {
        const depositCursor = cursors.depositAttempts;
        checks.push((async () => {
          const attempt = await db.collection("securityDepositAttempts")
            .doc(depositCursor.id)
            .get();
          const submittedAt = attempt.get("submittedAt");
          const cursorTimestamp = new Timestamp(
            depositCursor.seconds,
            depositCursor.nanoseconds
          );
          if (
            !attempt.exists ||
            attempt.get("propertyId") !== propertyId ||
            attempt.get("landlordId") !== landlordId ||
            !(submittedAt instanceof Timestamp) ||
            !submittedAt.isEqual(cursorTimestamp) ||
            submittedAt.toMillis() < start.toMillis() ||
            submittedAt.toMillis() >= end.toMillis()
          ) {
            invalidReportCursor(
              "The security-deposit cursor document is missing or mismatched."
            );
          }
        })());
      }
    })());
  }
  await Promise.all(checks);
}

/**
 * Converts and validates a rent-charge snapshot for reporting.
 * @param {string} documentId Rent-charge document ID
 * @param {Record<string, unknown>} data Persisted rent-charge data
 * @param {string} propertyId Requested property
 * @param {string} landlordId Authenticated landlord
 * @return {Object} Validated bill and its tenant/lease links
 */
function parseReportBill(
  documentId: string,
  data: Record<string, unknown>,
  propertyId: string,
  landlordId: string
): ReportBill & {tenantId: string; leaseId: string} {
  if (data.propertyId !== propertyId || data.landlordId !== landlordId) {
    throw new HttpsError(
      "failed-precondition",
      `Rent charge ${documentId} has inconsistent ownership data.`
    );
  }
  const subtotal = reportPaise(
    data.subtotal,
    `Rent charge ${documentId} subtotal`
  );
  const lateFineTotal = reportPaise(
    data.lateFineTotal,
    `Rent charge ${documentId} lateFineTotal`
  );
  const adjustmentTotal = reportPaise(
    data.adjustmentTotal,
    `Rent charge ${documentId} adjustmentTotal`,
    true
  );
  const total = reportPaise(data.total, `Rent charge ${documentId} total`);
  const computedTotal = subtotal + lateFineTotal + adjustmentTotal;
  if (!Number.isSafeInteger(computedTotal) || computedTotal !== total) {
    throw new HttpsError(
      "failed-precondition",
      `Rent charge ${documentId} has inconsistent totals.`
    );
  }
  return {
    id: documentId,
    billingMonth: reportString(
      data.billingMonth,
      `Rent charge ${documentId} billingMonth`,
      "failed-precondition"
    ),
    status: reportString(
      data.status,
      `Rent charge ${documentId} status`,
      "failed-precondition"
    ),
    total,
    dueDate: reportString(
      data.dueDate,
      `Rent charge ${documentId} dueDate`,
      "failed-precondition"
    ),
    subtotal,
    lateFineTotal,
    adjustmentTotal,
    tenantId: reportString(
      data.tenantId,
      `Rent charge ${documentId} tenantId`,
      "failed-precondition"
    ),
    leaseId: reportString(
      data.leaseId,
      `Rent charge ${documentId} leaseId`,
      "failed-precondition"
    ),
  };
}

/**
 * Converts and validates a payment snapshot for reporting.
 * @param {string} documentId Payment document ID
 * @param {Record<string, unknown>} data Persisted payment data
 * @param {string} propertyId Requested property
 * @param {string} landlordId Authenticated landlord
 * @param {Object} [expectedBill] Expected bill for payment-link checks
 * @return {ReportPayment} Validated payment
 */
function parseReportPayment(
  documentId: string,
  data: Record<string, unknown>,
  propertyId: string,
  landlordId: string,
  expectedBill?: ReportBill & {tenantId: string; leaseId: string}
): ReportPayment {
  if (data.propertyId !== propertyId || data.landlordId !== landlordId) {
    throw new HttpsError(
      "failed-precondition",
      `Payment ${documentId} has inconsistent ownership data.`
    );
  }
  const rentChargeId = reportString(
    data.rentChargeId,
    `Payment ${documentId} rentChargeId`,
    "failed-precondition"
  );
  if (rentChargeId.includes("/")) {
    throw new HttpsError(
      "failed-precondition",
      `Payment ${documentId} rentChargeId is invalid.`
    );
  }
  const tenantId = reportString(
    data.tenantId,
    `Payment ${documentId} tenantId`,
    "failed-precondition"
  );
  const leaseId = reportString(
    data.leaseId,
    `Payment ${documentId} leaseId`,
    "failed-precondition"
  );
  if (
    expectedBill &&
    (rentChargeId !== expectedBill.id ||
      tenantId !== expectedBill.tenantId ||
      leaseId !== expectedBill.leaseId)
  ) {
    throw new HttpsError(
      "failed-precondition",
      `Payment ${documentId} does not match its rent charge.`
    );
  }
  const amountDue = reportPaise(
    data.amountDue,
    `Payment ${documentId} amountDue`
  );
  const totalPaid = reportPaise(
    data.totalPaid,
    `Payment ${documentId} totalPaid`
  );
  if (amountDue !== totalPaid) {
    throw new HttpsError(
      "failed-precondition",
      `Payment ${documentId} violates the full-bill payment contract.`
    );
  }
  if (!(data.submittedAt instanceof Timestamp)) {
    throw new HttpsError(
      "failed-precondition",
      `Payment ${documentId} submittedAt is invalid.`
    );
  }
  return {
    id: documentId,
    rentChargeId,
    status: reportString(
      data.status,
      `Payment ${documentId} status`,
      "failed-precondition"
    ),
    amountDue,
    totalPaid,
    submittedAt: data.submittedAt.toDate(),
  };
}

function parseReportSecurityDepositAttempt(
  documentId: string,
  data: Record<string, unknown>,
  propertyId: string,
  landlordId: string
): ReportSecurityDepositAttempt {
  if (data.propertyId !== propertyId || data.landlordId !== landlordId) {
    throw new HttpsError(
      "failed-precondition",
      `Security-deposit attempt ${documentId} has inconsistent ownership data.`
    );
  }
  const status = reportString(
    data.status,
    `Security-deposit attempt ${documentId} status`,
    "failed-precondition"
  );
  if (!["pending_verification", "verified", "rejected"].includes(status)) {
    throw new HttpsError(
      "failed-precondition",
      `Security-deposit attempt ${documentId} has an invalid status.`
    );
  }
  if (!(data.submittedAt instanceof Timestamp)) {
    throw new HttpsError(
      "failed-precondition",
      `Security-deposit attempt ${documentId} submittedAt is invalid.`
    );
  }
  reportString(
    data.leaseId,
    `Security-deposit attempt ${documentId} leaseId`,
    "failed-precondition"
  );
  reportString(
    data.tenantId,
    `Security-deposit attempt ${documentId} tenantId`,
    "failed-precondition"
  );
  return {
    id: documentId,
    status,
    amountPaise: reportPaise(
      data.amountPaise,
      `Security-deposit attempt ${documentId} amountPaise`
    ),
    submittedAt: data.submittedAt.toDate(),
  };
}

/**
 * Parses one expense audit event for streaming validation.
 * @param {string} expenseId Expense document ID
 * @param {string} propertyId Expected owning property
 * @param {string} landlordId Expected owning landlord
 * @param {FirebaseFirestore.QueryDocumentSnapshot} auditDocument Event record
 * @return {ReportExpenseAuditEvent} Validated event and complete snapshots
 */
function parseReportExpenseAuditEvent(
  expenseId: string,
  propertyId: string,
  landlordId: string,
  auditDocument: FirebaseFirestore.QueryDocumentSnapshot
): ReportExpenseAuditEvent {
  const event = auditDocument.data();
  const eventType = event.eventType;
  const eventFields = [
    "expenseId",
    "eventType",
    "actorId",
    "createdAt",
    "after",
    "version",
    "idempotencyKey",
    ...(eventType === "creation" ? [] : ["before"]),
    ...(eventType === "correction" ? ["reason"] : []),
  ];
  if (
    typeof event.actorId !== "string" ||
    event.actorId.trim().length === 0 ||
    event.actorId !== landlordId
  ) {
    throw new HttpsError(
      "failed-precondition",
      "Expense audit history contains an invalid actor."
    );
  }
  if (
    typeof eventType !== "string" ||
    !["creation", "correction", "archive", "unarchive"].includes(eventType) ||
    !hasOnlyExpenseFields(event, eventFields) ||
    !hasRequiredExpenseFields(event, eventFields) ||
    event.expenseId !== expenseId ||
    !(event.createdAt instanceof Timestamp) ||
    typeof event.idempotencyKey !== "string" ||
    !/^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/
      .test(event.idempotencyKey) ||
    event.idempotencyKey !== auditDocument.id
  ) {
    throw new HttpsError(
      "failed-precondition",
      `Expense ${expenseId} has a malformed audit event.`
    );
  }
  const version = reportPaise(
    event.version,
    `Expense ${expenseId} audit version`
  );
  const after = reportRecord(
    event.after,
    `Expense ${expenseId} audit after snapshot`
  );
  if (!isValidExpenseSnapshot(after) ||
    after.propertyId !== propertyId ||
    after.landlordId !== landlordId ||
    after.version !== version ||
    !(after.updatedAt instanceof Timestamp) ||
    !after.updatedAt.isEqual(event.createdAt)) {
    throw new HttpsError(
      "failed-precondition",
      `Expense ${expenseId} has an invalid audit after snapshot.`
    );
  }

  let before: Record<string, unknown> | undefined;
  let beforeDate: string | undefined;
  if (eventType !== "creation") {
    before = reportRecord(
      event.before,
      `Expense ${expenseId} audit before snapshot`
    );
    if (
      !isValidExpenseSnapshot(before) ||
      before.propertyId !== propertyId ||
      before.landlordId !== landlordId
    ) {
      throw new HttpsError(
        "failed-precondition",
        `Expense ${expenseId} has an invalid audit before snapshot.`
      );
    }
    const beforeVersion = before.version === undefined ? 0 :
      reportPaise(before.version, `Expense ${expenseId} before version`);
    if (
      version !== beforeVersion + 1 ||
      !(after.createdAt instanceof Timestamp) ||
      !(before.createdAt instanceof Timestamp) ||
      !after.createdAt.isEqual(before.createdAt)
    ) {
      throw new HttpsError(
        "failed-precondition",
        `Expense ${expenseId} has a discontinuous audit transition.`
      );
    }
    beforeDate = reportString(
      before.date,
      `Expense ${expenseId} audit before.date`,
      "failed-precondition"
    );
  } else if (
    version !== 0 ||
    after.version !== 0 ||
    !(after.createdAt instanceof Timestamp) ||
    !after.createdAt.isEqual(event.createdAt)
  ) {
    throw new HttpsError(
      "failed-precondition",
      `Expense ${expenseId} has an invalid creation event.`
    );
  }

  if (eventType === "correction") {
    if (typeof event.reason !== "string" || event.reason.trim().length === 0) {
      throw new HttpsError(
        "failed-precondition",
        `Expense ${expenseId} correction reason is invalid.`
      );
    }
    assertExpenseAuditTransition(expenseId, "correction", before!, after);
  } else if (eventType === "archive" || eventType === "unarchive") {
    assertExpenseAuditTransition(expenseId, eventType, before!, after);
  }

  return {
    id: auditDocument.id,
    eventType,
    version,
    beforeDate,
    afterDate: reportString(
      after.date,
      `Expense ${expenseId} audit after.date`,
      "failed-precondition"
    ),
    ...(before ? {beforeSnapshot: before} : {}),
    afterSnapshot: after,
  };
}

/**
 * Verifies that an audit snapshot pair represents the declared operation.
 * @param {string} expenseId Expense document ID
 * @param {"correction" | "archive" | "unarchive"} eventType Mutation type
 * @param {Record<string, unknown>} before Original complete snapshot
 * @param {Record<string, unknown>} after Resulting complete snapshot
 * @return {void}
 */
function assertExpenseAuditTransition(
  expenseId: string,
  eventType: "correction" | "archive" | "unarchive",
  before: Record<string, unknown>,
  after: Record<string, unknown>
): void {
  const mutableFields = eventType === "correction" ?
    ["category", "description", "amount", "date", "version", "updatedAt"] :
    ["status", "version", "updatedAt"];
  const stableFields = (snapshot: Record<string, unknown>) =>
    Object.fromEntries(
      Object.entries(snapshot).filter(([field]) =>
        !mutableFields.includes(field)
      )
    );
  if (!isDeepStrictEqual(stableFields(before), stableFields(after))) {
    throw new HttpsError(
      "failed-precondition",
      `Expense ${expenseId} audit snapshots contain an invalid transition.`
    );
  }
  if (
    eventType === "archive" &&
    (before.status !== "active" || after.status !== "archived")
  ) {
    throw new HttpsError(
      "failed-precondition",
      `Expense ${expenseId} has an invalid archive transition.`
    );
  }
  if (
    eventType === "unarchive" &&
    (before.status !== "archived" || after.status !== "active")
  ) {
    throw new HttpsError(
      "failed-precondition",
      `Expense ${expenseId} has an invalid unarchive transition.`
    );
  }
}

/**
 * Reads audit events in bounded pages and resolves the original date anchor.
 * @param {FirebaseFirestore.DocumentReference} expenseRef Expense document ref
 * @param {Record<string, unknown>} data Current expense data snapshot
 * @param {string} propertyId Expected owning property
 * @param {string} landlordId Expected owning landlord
 * @return {Promise<string>} Validated original-period anchor date
 */
async function readReportExpenseAuditHistory(
  expenseRef: FirebaseFirestore.DocumentReference,
  data: Record<string, unknown>,
  propertyId: string,
  landlordId: string
): Promise<string> {
  const expenseId = expenseRef.id;
  if (
    typeof data.date !== "string" ||
    !isValidExpenseDate(data.date) ||
    !(data.updatedAt instanceof Timestamp)
  ) {
    throw new HttpsError(
      "failed-precondition",
      `Expense ${expenseId} has invalid date or timestamps.`
    );
  }
  const currentVersion = data.version === undefined ?
    undefined : reportPaise(data.version, `Expense ${expenseId} version`);
  const history = createReportExpenseAuditHistory(
    expenseId,
    data.date,
    currentVersion
  );
  const eventsByVersion = new Map<number, ReportExpenseAuditEvent>();
  let afterDocumentId: string | undefined;
  let hasMore = true;
  while (hasMore) {
    let query = expenseRef.collection("auditEvents")
      .orderBy(FieldPath.documentId(), "asc")
      .limit(expenseAuditEventPageSize);
    if (afterDocumentId !== undefined) {
      query = query.startAfter(afterDocumentId);
    }
    const page = await query.get();
    for (const auditDocument of page.docs) {
      const eventVersion = reportPaise(
        auditDocument.get("version"),
        `Expense ${expenseId} audit version`
      );
      if (history.versions.has(eventVersion)) {
        throw new HttpsError(
          "failed-precondition",
          `Expense ${expenseId} has duplicate audit versions.`
        );
      }
      const event = translateFinancialReportDataError(() =>
        parseReportExpenseAuditEvent(
          expenseId,
          propertyId,
          landlordId,
          auditDocument
        )
      );
      translateFinancialReportDataError(() =>
        addReportExpenseAuditEvent(history, event)
      );
      eventsByVersion.set(event.version, event);
    }
    hasMore = page.size === expenseAuditEventPageSize;
    if (hasMore) {
      afterDocumentId = page.docs[page.docs.length - 1].id;
    }
  }
  const anchor = translateFinancialReportDataError(() =>
    resolveReportExpenseAuditAnchor(history)
  );
  for (const event of eventsByVersion.values()) {
    if (event.version === 0) continue;
    const previous = eventsByVersion.get(event.version - 1);
    if (
      previous &&
      (!event.beforeSnapshot ||
        !previous.afterSnapshot ||
        !isDeepStrictEqual(previous.afterSnapshot, event.beforeSnapshot))
    ) {
      throw new HttpsError(
        "failed-precondition",
        `Expense ${expenseId} has discontinuous audit snapshots.`
      );
    }
  }
  if (
    history.eventCount > 0 &&
    (!history.latestAfterSnapshot ||
      !isDeepStrictEqual(history.latestAfterSnapshot, data))
  ) {
    throw new HttpsError(
      "failed-precondition",
      `Expense ${expenseId} does not match its latest audit snapshot.`
    );
  }

  const latestExpense = await expenseRef.get();
  const latestData = latestExpense.data();
  if (
    !latestExpense.exists ||
    latestData?.date !== data.date ||
    latestData?.status !== data.status ||
    latestData?.version !== data.version ||
    !(latestData?.updatedAt instanceof Timestamp) ||
    !latestData.updatedAt.isEqual(data.updatedAt)
  ) {
    throw new HttpsError(
      "failed-precondition",
      `Expense ${expenseId} changed while its audit history was read.`
    );
  }
  return anchor;
}

/**
 * Validates an expense document and attaches its resolved reporting anchor.
 * @param {string} documentId Expense document ID
 * @param {Record<string, unknown>} data Persisted expense data
 * @param {string} originalPeriodAnchor Resolved immutable anchor
 * @param {string} propertyId Requested property
 * @param {string} landlordId Authenticated landlord
 * @return {ReportExpense} Validated current expense
 */
function parseReportExpense(
  documentId: string,
  data: Record<string, unknown>,
  originalPeriodAnchor: string,
  propertyId: string,
  landlordId: string
): ReportExpense {
  if (data.propertyId !== propertyId || data.landlordId !== landlordId) {
    throw new HttpsError(
      "failed-precondition",
      `Expense ${documentId} has inconsistent ownership data.`
    );
  }
  if (
    typeof data.date !== "string" ||
    !isValidExpenseDate(data.date) ||
    !(data.createdAt instanceof Timestamp) ||
    !(data.updatedAt instanceof Timestamp)
  ) {
    throw new HttpsError(
      "failed-precondition",
      `Expense ${documentId} has invalid date or timestamps.`
    );
  }
  if (
    typeof data.category !== "string" ||
    data.category.trim().length === 0
  ) {
    throw new HttpsError(
      "failed-precondition",
      `Expense ${documentId} category is invalid.`
    );
  }
  if (
    Object.prototype.hasOwnProperty.call(data, "description") &&
    typeof data.description !== "string"
  ) {
    throw new HttpsError(
      "failed-precondition",
      `Expense ${documentId} description is invalid.`
    );
  }
  if (
    Object.prototype.hasOwnProperty.call(data, "version") &&
    (typeof data.version !== "number" ||
      !Number.isSafeInteger(data.version) ||
      data.version < 0)
  ) {
    throw new HttpsError(
      "failed-precondition",
      `Expense ${documentId} version is invalid.`
    );
  }
  return {
    id: documentId,
    amount: reportPaise(
      data.amount,
      `Expense ${documentId} amount`,
      true
    ),
    date: data.date,
    status: reportString(
      data.status,
      `Expense ${documentId} status`,
      "failed-precondition"
    ),
    version: typeof data.version === "number" ? data.version : undefined,
    auditEvents: [],
    originalPeriodAnchor,
  };
}

/**
 * Maps malformed historical calculation inputs to an explicit callable error.
 * @param {Function} calculation Pure reporting calculation
 * @return {T} Calculation result
 */
function translateFinancialReportDataError<T>(calculation: () => T): T {
  try {
    return calculation();
  } catch (error) {
    if (error instanceof FinancialReportDataError) {
      throw new HttpsError("failed-precondition", error.message);
    }
    throw error;
  }
}

/**
 * Creates a zero-valued report total.
 * @return {Object} Empty metric
 */
function emptyMonthlyTotal(): {amountPaise: number; count: number} {
  return {amountPaise: 0, count: 0};
}

/**
 * Returns one cursor page of property financial report contributions.
 * @param {CallableRequest<FinancialReportInput>} request Authenticated request
 * @return {Promise<Record<string, unknown>>} Page totals and next cursors
 */
export const getPropertyFinancialReport = onCall<FinancialReportInput>(
  {secrets: [paymentUploadTokenSecret]},
  async (request) => {
    if (!request.auth) {
      throw new HttpsError("unauthenticated", "User must be authenticated.");
    }
    requireRole(request.auth.token, "landlord");
    const input = request.data;
    if (!isRecord(input)) {
      throw new HttpsError("invalid-argument", "Report input is required.");
    }
    const allowedInputFields = ["propertyId", "month", "pageSize", "cursors"];
    if (
      Object.keys(input).some((field) => !allowedInputFields.includes(field))
    ) {
      throw new HttpsError(
        "invalid-argument",
        "Report input has unsupported fields."
      );
    }
    const propertyId = reportString(
      input.propertyId,
      "propertyId",
      "invalid-argument"
    );
    if (propertyId.includes("/") || propertyId.length > 256) {
      throw new HttpsError("invalid-argument", "propertyId is invalid.");
    }
    const month = reportString(input.month, "month", "invalid-argument");
    if (!/^[0-9]{4}-(0[1-9]|1[0-2])$/.test(month) || month.startsWith("0000")) {
      throw new HttpsError("invalid-argument", "month must be YYYY-MM.");
    }
    const pageSize = input.pageSize === undefined ?
      defaultFinancialReportPageSize : input.pageSize;
    if (
      typeof pageSize !== "number" ||
      !Number.isInteger(pageSize) ||
      pageSize < 1 ||
      pageSize > maxFinancialReportPageSize
    ) {
      throw new HttpsError(
        "invalid-argument",
        `pageSize must be between 1 and ${maxFinancialReportPageSize}.`
      );
    }
    const uid = request.auth.uid;
    const cursorKey = getFinancialReportCursorKey();
    const cursors = parseFinancialReportCursors(
      input.cursors,
      uid,
      propertyId,
      month,
      cursorKey
    );
    const property = await db.collection("properties").doc(propertyId).get();
    if (!property.exists) {
      throw new HttpsError("not-found", "Property not found.");
    }
    if (property.get("landlordId") !== uid) {
      throw new HttpsError(
        "permission-denied",
        "Only the property's owning landlord can view its report."
      );
    }
    const financialRevision = readPropertyFinancialRevision(
      property,
      propertyId
    );
    if (
      cursors !== null &&
      cursors.financialRevision !== financialRevision
    ) {
      throw new HttpsError(
        "failed-precondition",
        "Financial data changed since this report began. Restart the report " +
          "from page one."
      );
    }
    const asOfUtcDate = cursors?.asOfUtcDate ??
      new Date().toISOString().slice(0, 10);
    const propertyRef = db.collection("properties").doc(propertyId);
    const verifyFinancialRevision = createFinancialRevisionGuard(
      propertyId,
      financialRevision,
      async () => {
        const currentProperty = await propertyRef.get();
        if (!currentProperty.exists) {
          throw new HttpsError(
            "failed-precondition",
            "Property is unavailable; restart the report from page one."
          );
        }
        if (currentProperty.get("landlordId") !== uid) {
          throw new HttpsError(
            "permission-denied",
            "Only the property's owning landlord can view its report."
          );
        }
        return readPropertyFinancialRevision(currentProperty, propertyId);
      }
    );
    await verifyFinancialRevision();

    const bounds = translateFinancialReportDataError(() =>
      getIstMonthBounds(month)
    );
    const start = Timestamp.fromDate(bounds.start);
    const end = Timestamp.fromDate(bounds.end);
    await validateFinancialReportCursorReferences(
      cursors,
      propertyId,
      uid,
      month,
      start,
      end
    );
    const readBills = cursors === null || cursors.bills !== null;
    const readPayments = cursors === null || cursors.payments !== null;
    const readExpenses = cursors === null || cursors.expenses !== null;
    const readDepositAttempts =
      cursors === null || cursors.depositAttempts !== null;

    let billQuery = db.collection("rentCharges")
      .where("propertyId", "==", propertyId)
      .where("landlordId", "==", uid)
      .where("billingMonth", "==", month)
      .orderBy(FieldPath.documentId(), "asc");
    if (cursors?.bills) billQuery = billQuery.startAfter(cursors.bills);

    let paymentQuery = db.collection("payments")
      .where("propertyId", "==", propertyId)
      .where("landlordId", "==", uid)
      .where("submittedAt", ">=", start)
      .where("submittedAt", "<", end)
      .orderBy("submittedAt", "asc")
      .orderBy(FieldPath.documentId(), "asc");
    if (cursors?.payments) {
      paymentQuery = paymentQuery.startAfter(
        new Timestamp(
          cursors.payments.seconds,
          cursors.payments.nanoseconds
        ),
        cursors.payments.id
      );
    }

    let expenseQuery = db.collection("expenses")
      .where("propertyId", "==", propertyId)
      .where("landlordId", "==", uid)
      .orderBy(FieldPath.documentId(), "asc");
    if (cursors?.expenses) {
      expenseQuery = expenseQuery.startAfter(cursors.expenses);
    }

    let depositAttemptQuery = db.collection("securityDepositAttempts")
      .where("propertyId", "==", propertyId)
      .where("landlordId", "==", uid)
      .where("submittedAt", ">=", start)
      .where("submittedAt", "<", end)
      .orderBy("submittedAt", "asc")
      .orderBy(FieldPath.documentId(), "asc");
    if (cursors?.depositAttempts) {
      depositAttemptQuery = depositAttemptQuery.startAfter(
        new Timestamp(
          cursors.depositAttempts.seconds,
          cursors.depositAttempts.nanoseconds
        ),
        cursors.depositAttempts.id
      );
    }

    const [
      billSnapshot,
      paymentSnapshot,
      expenseSnapshot,
      depositAttemptSnapshot,
    ] = await Promise.all([
      readBills ? billQuery.limit(pageSize + 1).get() : Promise.resolve(null),
      readPayments ?
        paymentQuery.limit(pageSize + 1).get() : Promise.resolve(null),
      readExpenses ?
        expenseQuery.limit(pageSize + 1).get() : Promise.resolve(null),
      readDepositAttempts ?
        depositAttemptQuery.limit(pageSize + 1).get() :
        Promise.resolve(null),
    ]);
    const billDocuments = billSnapshot?.docs.slice(0, pageSize) ?? [];
    const paymentDocuments = paymentSnapshot?.docs.slice(0, pageSize) ?? [];
    const expenseDocuments = expenseSnapshot?.docs.slice(0, pageSize) ?? [];
    const depositAttemptDocuments =
      depositAttemptSnapshot?.docs.slice(0, pageSize) ?? [];
    const bills = billDocuments.map((document) =>
      parseReportBill(document.id, document.data(), propertyId, uid)
    );
    const reportPayments = paymentDocuments.map((document) =>
      parseReportPayment(document.id, document.data(), propertyId, uid)
    );
    const referencedPaymentBillIds = [...new Set(
      reportPayments.map((payment) => payment.rentChargeId)
    )];
    const referencedPaymentBills = await Promise.all(
      referencedPaymentBillIds.map(async (billId) => {
        const document = await db.collection("rentCharges").doc(billId).get();
        if (!document.exists) {
          throw new HttpsError(
            "failed-precondition",
            `Payment references missing rent charge ${billId}.`
          );
        }
        const bill = parseReportBill(
          document.id,
          document.data() ?? {},
          propertyId,
          uid
        );
        translateFinancialReportDataError(() =>
          calculateBilledTotals([bill])
        );
        if (bill.status === "draft") {
          throw new HttpsError(
            "failed-precondition",
            `Payment references draft rent charge ${billId}.`
          );
        }
        return [billId, bill] as const;
      })
    );
    const paymentBillsById = new Map(referencedPaymentBills);
    for (const document of paymentDocuments) {
      const data = document.data();
      const bill = paymentBillsById.get(
        reportString(
          data.rentChargeId,
          `Payment ${document.id} rentChargeId`,
          "failed-precondition"
        )
      );
      if (
        !bill ||
        data.tenantId !== bill.tenantId ||
        data.leaseId !== bill.leaseId
      ) {
        throw new HttpsError(
          "failed-precondition",
          `Payment ${document.id} does not match its rent charge.`
        );
      }
    }
    const reportExpenses = await Promise.all(expenseDocuments.map(
      async (document) => {
        const data = document.data();
        const originalPeriodAnchor =
          await readReportExpenseAuditHistory(
            document.ref,
            data,
            propertyId,
            uid
          );
        return parseReportExpense(
          document.id,
          data,
          originalPeriodAnchor,
          propertyId,
          uid
        );
      }
    ));
    const reportSecurityDepositAttempts = depositAttemptDocuments.map(
      (document) => parseReportSecurityDepositAttempt(
        document.id,
        document.data(),
        propertyId,
        uid
      )
    );

    const paymentsByBillId = new Map<string, ReportPayment[]>();
    const reportableBills = bills.filter((bill) => bill.status !== "draft");
    const reportBillsById = new Map(
      reportableBills.map((bill) => [bill.id, bill] as const)
    );
    for (const payment of reportPayments) {
      if (payment.status !== "verified") continue;
      const bill = paymentBillsById.get(payment.rentChargeId);
      if (bill) reportBillsById.set(bill.id, bill);
    }
    const linkedPaymentGroups = await Promise.all(
      [...reportBillsById.values()].map(async (bill) => {
        const snapshot = await db.collection("payments")
          .where("propertyId", "==", propertyId)
          .where("landlordId", "==", uid)
          .where("rentChargeId", "==", bill.id)
          .where("status", "==", "verified")
          .limit(2)
          .get();
        const payments = snapshot.docs.map((document) =>
          parseReportPayment(
            document.id,
            document.data(),
            propertyId,
            uid,
            bill
          )
        );
        translateFinancialReportDataError(() =>
          assertNoDuplicateVerifiedPayments(payments)
        );
        return {
          bill,
          payments,
        };
      })
    );
    for (const group of linkedPaymentGroups) {
      paymentsByBillId.set(group.bill.id, group.payments);
    }

    const billedTotals = translateFinancialReportDataError(() =>
      calculateBilledTotals(bills)
    );
    const paymentTotals = translateFinancialReportDataError(() =>
      calculatePaymentTotals(reportPayments)
    );
    const balanceTotals = translateFinancialReportDataError(() =>
      calculateBillBalanceTotals(
        bills,
        paymentsByBillId,
        asOfUtcDate
      )
    );
    const expenseTotals = translateFinancialReportDataError(() =>
      calculateExpenseTotals(reportExpenses)
    );
    const securityDepositTotals = translateFinancialReportDataError(() =>
      calculateSecurityDepositTotals(reportSecurityDepositAttempts)
    );

    const hasMoreBills = (billSnapshot?.size ?? 0) > pageSize;
    const hasMorePayments = (paymentSnapshot?.size ?? 0) > pageSize;
    const hasMoreExpenses = (expenseSnapshot?.size ?? 0) > pageSize;
    const hasMoreDepositAttempts =
      (depositAttemptSnapshot?.size ?? 0) > pageSize;
    const lastPayment = paymentDocuments[paymentDocuments.length - 1];
    const lastPaymentData = lastPayment?.data();
    const lastDepositAttempt =
      depositAttemptDocuments[depositAttemptDocuments.length - 1];
    const lastDepositAttemptData = lastDepositAttempt?.data();
    if (
      hasMorePayments &&
      !(lastPaymentData?.submittedAt instanceof Timestamp)
    ) {
      throw new HttpsError(
        "failed-precondition",
        "The last payment on the report page has an invalid submittedAt."
      );
    }
    if (
      hasMoreDepositAttempts &&
      !(lastDepositAttemptData?.submittedAt instanceof Timestamp)
    ) {
      throw new HttpsError(
        "failed-precondition",
        "The last security-deposit attempt on the report page has an invalid " +
          "submittedAt."
      );
    }
    const issuedAt = Math.floor(Date.now() / 1000);
    const expiresAt = issuedAt + financialReportCursorLifetimeSeconds;
    const nextCursors = {
      bills: hasMoreBills ?
        encodeFinancialReportCursor({
          version: financialReportCursorVersion,
          uid,
          propertyId,
          month,
          stream: "bills",
          position: billDocuments[billDocuments.length - 1].id,
          financialRevision,
          asOfUtcDate,
          issuedAt,
          expiresAt,
        }, cursorKey) : null,
      payments: hasMorePayments && lastPayment && lastPaymentData ?
        encodeFinancialReportCursor({
          version: financialReportCursorVersion,
          uid,
          propertyId,
          month,
          stream: "payments",
          position: {
            seconds: lastPaymentData.submittedAt.seconds,
            nanoseconds: lastPaymentData.submittedAt.nanoseconds,
            id: lastPayment.id,
          },
          financialRevision,
          asOfUtcDate,
          issuedAt,
          expiresAt,
        }, cursorKey) : null,
      expenses: hasMoreExpenses ?
        encodeFinancialReportCursor({
          version: financialReportCursorVersion,
          uid,
          propertyId,
          month,
          stream: "expenses",
          position: expenseDocuments[expenseDocuments.length - 1].id,
          financialRevision,
          asOfUtcDate,
          issuedAt,
          expiresAt,
        }, cursorKey) : null,
      depositAttempts: hasMoreDepositAttempts &&
          lastDepositAttempt &&
          lastDepositAttemptData ?
        encodeFinancialReportCursor({
          version: financialReportCursorVersion,
          uid,
          propertyId,
          month,
          stream: "depositAttempts",
          position: {
            seconds: lastDepositAttemptData.submittedAt.seconds,
            nanoseconds: lastDepositAttemptData.submittedAt.nanoseconds,
            id: lastDepositAttempt.id,
          },
          financialRevision,
          asOfUtcDate,
          issuedAt,
          expiresAt,
        }, cursorKey) : null,
    };
    const pageKey = createHash("sha256").update(JSON.stringify({
      propertyId,
      month,
      pageSize,
      financialRevision,
      asOfUtcDate,
      cursors,
      pageIds: {
        bills: billDocuments.map((document) => document.id),
        payments: paymentDocuments.map((document) => document.id),
        expenses: expenseDocuments.map((document) => document.id),
        depositAttempts: depositAttemptDocuments.map(
          (document) => document.id
        ),
      },
    })).digest("hex");
    const monthPayments = paymentTotals[month];
    const monthBalances = balanceTotals[month];
    const response = {
      propertyId,
      month,
      pageKey,
      asOfUtcDate,
      pageTotals: {
        billed: billedTotals[month] ?? emptyMonthlyTotal(),
        verifiedCollections: monthPayments?.verified ?? emptyMonthlyTotal(),
        pendingVerification: monthPayments?.pending ?? emptyMonthlyTotal(),
        outstanding: monthBalances?.outstanding ?? emptyMonthlyTotal(),
        overdue: monthBalances?.overdue ?? emptyMonthlyTotal(),
        expenses: expenseTotals[month] ?? emptyMonthlyTotal(),
        securityDeposits: securityDepositTotals,
      },
      cursors: nextCursors,
      complete:
        nextCursors.bills === null &&
        nextCursors.payments === null &&
        nextCursors.expenses === null &&
        nextCursors.depositAttempts === null,
    };
    await verifyFinancialRevision();
    return response;
  }
);

export {
  deviceTokenDocumentId,
  run1stTenantNotifications,
  run25thLandlordReminder,
};
