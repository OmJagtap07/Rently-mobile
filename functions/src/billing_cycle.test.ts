import {
  billingCycleDate,
  billingMonthForCycleDate,
  effectiveBillingCycleDay,
  isValidBillingCycleSettings,
} from "./billing_cycle";

describe("billing cycle settings", () => {
  it("accepts only whole draft and send days in the month range", () => {
    expect(isValidBillingCycleSettings({draftDay: 25, sendDay: 1})).toBe(true);
    expect(isValidBillingCycleSettings({draftDay: 0, sendDay: 1})).toBe(false);
    expect(isValidBillingCycleSettings({draftDay: 2.5, sendDay: 1})).toBe(
      false,
    );
    expect(isValidBillingCycleSettings({draftDay: 31, sendDay: 32})).toBe(
      false,
    );
  });

  it("uses the configured India timezone when a schedule crosses UTC dates", () => {
    expect(billingCycleDate("2026-12-31T20:00:00.000Z")).toEqual({
      year: 2027,
      month: 1,
      day: 1,
    });
  });

  it("calculates billing months across year boundaries", () => {
    expect(
      billingMonthForCycleDate({year: 2026, month: 12, day: 25}, 1),
    ).toBe("2027-01");
  });

  it("clamps billing cycle days to the end of short months", () => {
    expect(effectiveBillingCycleDay(31, "2027-02")).toBe(28);
    expect(effectiveBillingCycleDay(31, "2028-02")).toBe(29);
  });
});
