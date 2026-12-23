import {
  isValidIsoDateOnly,
  rentDueDateForBillingMonth,
  resolveRentDueDay,
} from "./rent_due_dates.js";

describe("rent due dates", () => {
  it("uses the joining-date day when a lease has no configured due day", () => {
    expect(resolveRentDueDay("2026-01-17", undefined)).toBe(17);
    expect(resolveRentDueDay("2026-02-29", undefined)).toBeNull();
  });

  it("validates calendar dates and configured day bounds", () => {
    expect(isValidIsoDateOnly("2024-02-29")).toBe(true);
    expect(isValidIsoDateOnly("2026-02-29")).toBe(false);
    expect(resolveRentDueDay("2026-01-01", 31)).toBe(31);
    expect(resolveRentDueDay("2026-01-01", 0)).toBeNull();
  });

  it("clamps due days to the last calendar day of shorter months", () => {
    expect(rentDueDateForBillingMonth("2024-02", 31)).toBe("2024-02-29");
    expect(rentDueDateForBillingMonth("2026-02", 31)).toBe("2026-02-28");
    expect(rentDueDateForBillingMonth("2026-04", 31)).toBe("2026-04-30");
    expect(rentDueDateForBillingMonth("2026-11", 15)).toBe("2026-11-15");
  });
});
