const DATE_ONLY_PATTERN = /^(\d{4})-(\d{2})-(\d{2})$/;
const BILLING_MONTH_PATTERN = /^(\d{4})-(0[1-9]|1[0-2])$/;

/**
 * Returns the number of calendar days in a Gregorian month.
 * @param {number} year Calendar year
 * @param {number} month One-based month number
 * @return {number} Number of days in the month
 */
function daysInMonth(year: number, month: number): number {
  const date = new Date(0);
  date.setUTCHours(0, 0, 0, 0);
  date.setUTCFullYear(year, month, 0);
  return date.getUTCDate();
}

/**
 * Checks whether a value is a real date in YYYY-MM-DD form.
 * @param {unknown} value Candidate date
 * @return {boolean} Whether the value is a valid date-only string
 */
export function isValidIsoDateOnly(value: unknown): value is string {
  if (typeof value !== "string") return false;
  const match = DATE_ONLY_PATTERN.exec(value);
  if (!match) return false;

  const year = Number(match[1]);
  const month = Number(match[2]);
  const day = Number(match[3]);
  return (
    year >= 1 &&
    month >= 1 &&
    month <= 12 &&
    day >= 1 &&
    day <= daysInMonth(year, month)
  );
}

/**
 * Checks the supported monthly due-day range.
 * @param {unknown} value Candidate due day
 * @return {boolean} Whether the value is an integer from 1 through 31
 */
export function isValidRentDueDay(value: unknown): value is number {
  return Number.isInteger(value) && (value as number) >= 1 &&
    (value as number) <= 31;
}

/**
 * Resolves the explicit due day or the legacy joining-date default.
 * @param {unknown} joiningDate Lease joining date
 * @param {unknown} configuredDueDay Explicit lease due day, if present
 * @return {number | null} Valid due day, or null for malformed lease data
 */
export function resolveRentDueDay(
  joiningDate: unknown,
  configuredDueDay: unknown,
): number | null {
  if (configuredDueDay === undefined) {
    if (!isValidIsoDateOnly(joiningDate)) return null;
    return Number(joiningDate.slice(8, 10));
  }
  return isValidRentDueDay(configuredDueDay) ? configuredDueDay : null;
}

/**
 * Computes a due date and clamps long days to the end of the month.
 * @param {unknown} billingMonth Requested YYYY-MM month
 * @param {unknown} dueDay Configured day of month
 * @return {string | null} Date-only value, or null for invalid inputs
 */
export function rentDueDateForBillingMonth(
  billingMonth: unknown,
  dueDay: unknown,
): string | null {
  if (!isValidRentDueDay(dueDay) || typeof billingMonth !== "string") {
    return null;
  }
  const match = BILLING_MONTH_PATTERN.exec(billingMonth);
  if (!match) return null;

  const year = Number(match[1]);
  const month = Number(match[2]);
  if (year < 1) return null;
  const day = Math.min(dueDay, daysInMonth(year, month));
  return `${billingMonth}-${String(day).padStart(2, "0")}`;
}
