import testEnvFactory from "firebase-functions-test";
import {
  applyAdjustment,
  acceptJoinRequest,
  completeOnboarding,
  createJoinRequest,
  createUpiPayment,
  finalizeRentCharge,
  getLandlordBillingCycleSettings,
  preparePaymentProofUpload,
  reviewSecurityDepositPayment,
  resolveJoinCode,
  saveRentChargeDraft,
  saveLandlordBillingCycleSettings,
  undoSecurityDepositPaymentReview,
  undoUpiPaymentReview,
  verifyUpiPayment,
} from "./index";
import type {CallableRequest} from "firebase-functions/v2/https";

const testEnv = testEnvFactory({projectId: "demo-rently"});
const wrapped = {
  acceptJoinRequest: testEnv.wrap(acceptJoinRequest),
  applyAdjustment: testEnv.wrap(applyAdjustment),
  completeOnboarding: testEnv.wrap(completeOnboarding),
  createJoinRequest: testEnv.wrap(createJoinRequest),
  createUpiPayment: testEnv.wrap(createUpiPayment),
  finalizeRentCharge: testEnv.wrap(finalizeRentCharge),
  getLandlordBillingCycleSettings: testEnv.wrap(
    getLandlordBillingCycleSettings,
  ),
  preparePaymentProofUpload: testEnv.wrap(preparePaymentProofUpload),
  reviewSecurityDepositPayment: testEnv.wrap(reviewSecurityDepositPayment),
  resolveJoinCode: testEnv.wrap(resolveJoinCode),
  saveRentChargeDraft: testEnv.wrap(saveRentChargeDraft),
  saveLandlordBillingCycleSettings: testEnv.wrap(
    saveLandlordBillingCycleSettings,
  ),
  undoSecurityDepositPaymentReview: testEnv.wrap(
    undoSecurityDepositPaymentReview,
  ),
  undoUpiPaymentReview: testEnv.wrap(undoUpiPaymentReview),
  verifyUpiPayment: testEnv.wrap(verifyUpiPayment),
};

type UserRole = "landlord" | "tenant";

/**
 * Builds an authenticated callable request for the given role.
 * @param {UserRole} role Firebase custom role claim
 * @return {CallableRequest<Record<string, never>>} Callable test request
 */
function request(
  role: UserRole,
  emailVerified = true,
): CallableRequest<Record<string, never>> {
  const uid = `${role}_user`;

  return {
    auth: {
      uid,
      token: {
        aud: "demo-rently",
        auth_time: 0,
        email_verified: emailVerified,
        exp: 0,
        firebase: {identities: {}, sign_in_provider: "custom"},
        iat: 0,
        iss: "https://securetoken.google.com/demo-rently",
        role,
        sub: uid,
        uid,
      },
      rawToken: "role-test-token",
    },
    data: {},
    rawRequest: {} as CallableRequest<Record<string, never>>["rawRequest"],
    acceptsStreaming: false,
  };
}

describe("callable role authorization", () => {
  afterAll(() => {
    testEnv.cleanup();
  });

  it("allows tenants to resolve join codes", async () => {
    await expect(wrapped.resolveJoinCode(request("tenant"))).rejects.toThrow(
      "A valid join code is required.",
    );
  });

  it("rejects unverified tenants from callable actions", async () => {
    await expect(
      wrapped.resolveJoinCode(request("tenant", false)),
    ).rejects.toThrow("Verify your email address before using Rently.");
  });

  it("requires verified email before onboarding", async () => {
    await expect(
      wrapped.completeOnboarding(request("tenant", false)),
    ).rejects.toThrow(
      "Verify your email address before completing onboarding.",
    );
  });

  it("denies landlords from resolving join codes", async () => {
    await expect(wrapped.resolveJoinCode(request("landlord"))).rejects.toThrow(
      "Only tenants can perform this action.",
    );
  });

  it("allows tenants to create join requests", async () => {
    await expect(wrapped.createJoinRequest(request("tenant"))).rejects.toThrow(
      "propertyId is required.",
    );
  });

  it("denies landlords from creating join requests", async () => {
    await expect(
      wrapped.createJoinRequest(request("landlord")),
    ).rejects.toThrow("Only tenants can perform this action.");
  });

  it("allows landlords to accept join requests", async () => {
    await expect(
      wrapped.acceptJoinRequest(request("landlord")),
    ).rejects.toThrow("joinRequestId is required.");
  });

  it("denies tenants from accepting join requests", async () => {
    await expect(wrapped.acceptJoinRequest(request("tenant"))).rejects.toThrow(
      "Only landlords can perform this action.",
    );
  });

  it(
    "allows landlords to reach rent-charge finalization validation",
    async () => {
      await expect(
        wrapped.finalizeRentCharge(request("landlord")),
      ).rejects.toThrow("rentChargeId is required.");
    },
  );

  it("denies tenants from finalizing rent charges", async () => {
    await expect(wrapped.finalizeRentCharge(request("tenant"))).rejects.toThrow(
      "Only landlords can perform this action.",
    );
  });

  it("rejects unauthenticated rent-charge finalization", async () => {
    await expect(
      wrapped.finalizeRentCharge({...request("landlord"), auth: undefined}),
    ).rejects.toThrow("User must be authenticated.");
  });

  it("denies tenants from reading landlord billing-cycle settings", async () => {
    await expect(
      wrapped.getLandlordBillingCycleSettings(request("tenant")),
    ).rejects.toThrow("Only landlords can perform this action.");
  });

  it("denies tenants from saving landlord billing-cycle settings", async () => {
    await expect(
      wrapped.saveLandlordBillingCycleSettings(request("tenant")),
    ).rejects.toThrow("Only landlords can perform this action.");
  });

  it("validates billing-cycle day settings before saving", async () => {
    await expect(
      wrapped.saveLandlordBillingCycleSettings(request("landlord")),
    ).rejects.toThrow(
      "Draft and send days must be whole calendar days from 1 to 31.",
    );
  });

  it("allows landlords to reach draft validation", async () => {
    await expect(
      wrapped.saveRentChargeDraft(request("landlord")),
    ).rejects.toThrow("leaseId is required.");
  });

  it("denies tenants from saving rent-charge drafts", async () => {
    await expect(
      wrapped.saveRentChargeDraft(request("tenant")),
    ).rejects.toThrow("Only landlords can perform this action.");
  });

  it("rejects unauthenticated draft saves", async () => {
    await expect(
      wrapped.saveRentChargeDraft({
        ...request("landlord"),
        auth: undefined,
      }),
    ).rejects.toThrow("User must be authenticated.");
  });

  it("allows landlords to reach adjustment validation", async () => {
    await expect(wrapped.applyAdjustment(request("landlord"))).rejects.toThrow(
      "rentChargeId is required.",
    );
  });

  it("denies tenants from applying rent-charge adjustments", async () => {
    await expect(wrapped.applyAdjustment(request("tenant"))).rejects.toThrow(
      "Only landlords can perform this action.",
    );
  });

  it("rejects unauthenticated rent-charge adjustments", async () => {
    await expect(
      wrapped.applyAdjustment({...request("landlord"), auth: undefined}),
    ).rejects.toThrow("User must be authenticated.");
  });

  it("rejects unauthenticated payment upload preparation", async () => {
    await expect(
      wrapped.preparePaymentProofUpload({
        ...request("tenant"),
        auth: undefined,
      }),
    ).rejects.toThrow("User must be authenticated.");
  });

  it("denies landlords from preparing tenant payment uploads", async () => {
    await expect(
      wrapped.preparePaymentProofUpload(request("landlord")),
    ).rejects.toThrow("Only tenants can perform this action.");
  });

  it("rejects unauthenticated UPI payment submission", async () => {
    await expect(
      wrapped.createUpiPayment({...request("tenant"), auth: undefined}),
    ).rejects.toThrow("User must be authenticated.");
  });

  it("denies landlords from creating tenant UPI payments", async () => {
    await expect(wrapped.createUpiPayment(request("landlord"))).rejects.toThrow(
      "Only tenants can perform this action.",
    );
  });

  it("rejects unauthenticated UPI payment verification", async () => {
    await expect(
      wrapped.verifyUpiPayment({
        ...request("landlord"),
        auth: undefined,
      }),
    ).rejects.toThrow("User must be authenticated.");
  });

  it("denies tenants from verifying UPI payments", async () => {
    await expect(wrapped.verifyUpiPayment(request("tenant"))).rejects.toThrow(
      "Only landlords can perform this action.",
    );
  });

  it("allows landlords to reach payment decision validation", async () => {
    await expect(wrapped.verifyUpiPayment(request("landlord"))).rejects.toThrow(
      "A valid paymentId is required.",
    );
  });

  it("allows landlords to reach security-deposit review validation", async () => {
    await expect(
      wrapped.reviewSecurityDepositPayment(request("landlord")),
    ).rejects.toThrow("A valid attemptId is required.");
  });

  it("denies tenants from reviewing security-deposit payments", async () => {
    await expect(
      wrapped.reviewSecurityDepositPayment(request("tenant")),
    ).rejects.toThrow("Only landlords can perform this action.");
  });

  it("requires the landlord role for payment-review undo", async () => {
    await expect(
      wrapped.undoUpiPaymentReview(request("tenant")),
    ).rejects.toThrow("Only landlords can perform this action.");
    await expect(
      wrapped.undoUpiPaymentReview({
        ...request("landlord"),
        auth: undefined,
      }),
    ).rejects.toThrow("User must be authenticated.");
    await expect(
      wrapped.undoUpiPaymentReview(request("landlord")),
    ).rejects.toThrow("A valid paymentId and reviewActionId are required.");
  });

  it("requires the landlord role for deposit-review undo", async () => {
    await expect(
      wrapped.undoSecurityDepositPaymentReview(request("tenant")),
    ).rejects.toThrow("Only landlords can perform this action.");
    await expect(
      wrapped.undoSecurityDepositPaymentReview({
        ...request("landlord"),
        auth: undefined,
      }),
    ).rejects.toThrow("User must be authenticated.");
    await expect(
      wrapped.undoSecurityDepositPaymentReview(request("landlord")),
    ).rejects.toThrow("A valid attemptId and reviewActionId are required.");
  });
});
