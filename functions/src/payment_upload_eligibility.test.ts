import {isRentChargePayableStatus} from "./payment_upload";

describe("rent payment eligibility", () => {
  it.each(["finalized", "due", "overdue"])(
    "allows payment for a landlord-sent rent bill in %s status",
    (status) => {
      expect(isRentChargePayableStatus(status)).toBe(true);
    },
  );

  it.each(["draft", "payment_pending", "paid", "cancelled", null, undefined])(
    "does not allow payment for %s status",
    (status) => {
      expect(isRentChargePayableStatus(status)).toBe(false);
    },
  );
});
