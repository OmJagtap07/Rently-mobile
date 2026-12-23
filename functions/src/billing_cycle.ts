export const defaultBillingCycleSettings = {
  draftDay: 25,
  sendDay: 1,
  timeZone: "Asia/Kolkata",
} as const;

export interface BillingCycleSettings {
  draftDay: number;
  sendDay: number;
}

export interface BillingCycleDate {
  year: number;
  month: number;
  day: number;
}

export function isValidBillingCycleSettings(
  value: unknown,
): value is BillingCycleSettings {
  if (typeof value !== "object" || value === null) return false;
  const settings = value as Record<string, unknown>;
  return Number.isInteger(settings.draftDay) &&
    (settings.draftDay as number) >= 1 &&
    (settings.draftDay as number) <= 31 &&
    Number.isInteger(settings.sendDay) &&
    (settings.sendDay as number) >= 1 &&
    (settings.sendDay as number) <= 31;
}

export function billingCycleDate(
  scheduleTime: string,
): BillingCycleDate {
  const scheduledAt = new Date(scheduleTime);
  if (!Number.isFinite(scheduledAt.getTime())) {
    throw new Error(`Invalid billing-cycle scheduleTime: ${scheduleTime}`);
  }
  const parts = new Intl.DateTimeFormat("en-US", {
    timeZone: defaultBillingCycleSettings.timeZone,
    year: "numeric",
    month: "numeric",
    day: "numeric",
  }).formatToParts(scheduledAt);
  const part = (type: Intl.DateTimeFormatPartTypes): number => {
    const value = parts.find((item) => item.type === type)?.value;
    const parsed = Number(value);
    if (!Number.isInteger(parsed)) {
      throw new Error(`Could not resolve ${type} for billing-cycle date.`);
    }
    return parsed;
  };
  return {year: part("year"), month: part("month"), day: part("day")};
}

export function billingMonthForCycleDate(
  date: BillingCycleDate,
  offset: number,
): string {
  if (
    !Number.isInteger(date.year) ||
    date.year < 1 ||
    !Number.isInteger(date.month) ||
    date.month < 1 ||
    date.month > 12 ||
    !Number.isInteger(offset)
  ) {
    throw new Error("A valid billing-cycle date and month offset are required.");
  }
  const monthIndex = date.year * 12 + date.month - 1 + offset;
  const year = Math.floor(monthIndex / 12);
  const month = monthIndex % 12 + 1;
  return `${year.toString().padStart(4, "0")}-${month
    .toString()
    .padStart(2, "0")}`;
}

export function effectiveBillingCycleDay(
  requestedDay: number,
  billingMonth: string,
): number {
  const match = /^(\d{4})-(0[1-9]|1[0-2])$/.exec(billingMonth);
  if (
    !match ||
    !Number.isInteger(requestedDay) ||
    requestedDay < 1 ||
    requestedDay > 31
  ) {
    throw new Error("A valid billing month and cycle day are required.");
  }
  const year = Number(match[1]);
  const month = Number(match[2]);
  if (year < 1) {
    throw new Error("A valid billing month and cycle day are required.");
  }
  const leapYear = year % 4 === 0 && (year % 100 !== 0 || year % 400 === 0);
  const daysInMonth = month === 2 ?
    leapYear ? 29 : 28 :
    [4, 6, 9, 11].includes(month) ? 30 : 31;
  return Math.min(requestedDay, daysInMonth);
}
