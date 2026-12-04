const reportingTimeZone = "Asia/Kolkata";
const monthPattern = /^([0-9]{4})-(0[1-9]|1[0-2])$/;
const datePattern = /^([0-9]{4})-(0[1-9]|1[0-2])-([0-9]{2})$/;
const reportingDateFormatter = new Intl.DateTimeFormat("en-US", {
  timeZone: reportingTimeZone,
  calendar: "gregory",
  numberingSystem: "latn",
  year: "numeric",
  month: "2-digit",
  day: "2-digit",
  hour: "2-digit",
  minute: "2-digit",
  second: "2-digit",
  hourCycle: "h23",
});

/** Indicates that stored financial data cannot be reported safely. */
export class FinancialReportDataError extends Error {
  /** @param {string} message Explanation of the invalid data */
  constructor(message: string) {
    super(message);
    this.name = "FinancialReportDataError";
  }
}

export interface ReportBill {
  id: string;
  billingMonth: string;
  status: string;
  total: number;
  dueDate: string;
  subtotal?: number;
  lateFineTotal?: number;
  adjustmentTotal?: number;
}

export interface ReportPayment {
  id: string;
  rentChargeId: string;
  status: string;
  amountDue: number;
  totalPaid: number;
  submittedAt: Date;
  reviewedAt?: Date;
}

export interface ReportSecurityDepositAttempt {
  id: string;
  status: string;
  amountPaise: number;
  submittedAt: Date;
}

export interface ReportExpenseAuditEvent {
  id: string;
  eventType: string;
  version: number;
  beforeDate?: string;
  afterDate: string;
  beforeSnapshot?: Record<string, unknown>;
  afterSnapshot?: Record<string, unknown>;
}

export interface ReportExpense {
  id: string;
  amount: number;
  date: string;
  status: string;
  auditEvents: readonly ReportExpenseAuditEvent[];
  version?: number;
  originalPeriodAnchor?: string;
}

export interface ReportExpenseAuditHistory {
  expenseId: string;
  currentDate: string;
  currentVersion?: number;
  versions: Set<number>;
  eventCount: number;
  minimumVersion?: number;
  maximumVersion?: number;
  creationDate?: string;
  firstCorrection?: {version: number; beforeDate: string};
  latestAfterDate?: string;
  latestAfterSnapshot?: Record<string, unknown>;
}

export interface MonthlyTotal {
  amountPaise: number;
  count: number;
}

export interface PaymentMonthlyTotals {
  verified: MonthlyTotal;
  pending: MonthlyTotal;
}

export interface SecurityDepositMonthlyTotals {
  verified: MonthlyTotal;
  pending: MonthlyTotal;
}

export interface BillBalanceTotals {
  outstanding: MonthlyTotal;
  overdue: MonthlyTotal;
}

export interface IstMonthBounds {
  start: Date;
  end: Date;
}

const billStatuses = new Set([
  "draft",
  "finalized",
  "due",
  "overdue",
  "payment_pending",
  "paid",
]);
const paymentStatuses = new Set([
  "pending_verification",
  "verified",
  "rejected",
]);
const expenseStatuses = new Set(["active", "archived"]);
const expenseEventTypes = new Set([
  "creation",
  "correction",
  "archive",
  "unarchive",
]);

/**
 * Throws a typed data error for malformed report input.
 * @param {string} message Explanation of the invalid data
 */
function invalid(message: string): never {
  throw new FinancialReportDataError(message);
}

/**
 * Checks a reporting month without throwing.
 * @param {unknown} value Candidate YYYY-MM value
 * @return {boolean} Whether the value is a valid reporting month
 */
export function isValidReportingMonth(value: unknown): value is string {
  if (typeof value !== "string") return false;
  const match = monthPattern.exec(value);
  return match !== null && Number(match[1]) >= 1;
}

/**
 * Checks a date-only value without interpreting it in a timezone.
 * @param {unknown} value Candidate YYYY-MM-DD value
 * @return {boolean} Whether the value is a real Gregorian calendar date
 */
export function isValidReportingDate(value: unknown): value is string {
  if (typeof value !== "string") return false;
  const match = datePattern.exec(value);
  if (!match) return false;

  const year = Number(match[1]);
  const month = Number(match[2]);
  const day = Number(match[3]);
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
  return year >= 1 && day >= 1 && day <= daysInMonth;
}

/**
 * Validates a non-negative integer-paise amount.
 * @param {number} value Candidate amount
 * @param {string} label Field name for errors
 */
function assertSafeAmount(value: number, label: string): void {
  if (!Number.isSafeInteger(value) || value < 0) {
    invalid(`${label} must be a non-negative safe integer in paise.`);
  }
}

/**
 * Validates a signed integer-paise expense amount.
 * @param {number} value Candidate expense amount
 * @param {string} label Field name for errors
 */
function assertSafeSignedAmount(value: number, label: string): void {
  if (!Number.isSafeInteger(value)) {
    invalid(`${label} must be a safe integer in paise.`);
  }
}

/**
 * Validates a calendar month in YYYY-MM format.
 * @param {string} value Candidate month
 * @param {string} label Field name for errors
 * @return {void}
 */
function assertMonth(value: string, label: string): void {
  if (!isValidReportingMonth(value)) {
    invalid(`${label} must be a valid YYYY-MM month.`);
  }
}

/**
 * Validates a real calendar date in YYYY-MM-DD format.
 * @param {string} value Candidate date
 * @param {string} label Field name for errors
 * @return {void}
 */
function assertDate(value: string, label: string): void {
  if (!isValidReportingDate(value)) {
    invalid(`${label} must be a valid YYYY-MM-DD date.`);
  }
}

/**
 * Adds one record to a safely bounded monthly total.
 * @param {Record<string, MonthlyTotal>} totals Totals by month
 * @param {string} month Calendar month
 * @param {number} amountPaise Amount to add
 * @return {void}
 */
function addTotals(
  totals: Record<string, MonthlyTotal>,
  month: string,
  amountPaise: number
): void {
  const current = totals[month] ?? {amountPaise: 0, count: 0};
  const nextAmount = current.amountPaise + amountPaise;
  const nextCount = current.count + 1;
  if (!Number.isSafeInteger(nextAmount) || !Number.isSafeInteger(nextCount)) {
    invalid(`The ${month} reporting total exceeds safe integer bounds.`);
  }
  totals[month] = {amountPaise: nextAmount, count: nextCount};
}

/**
 * Prevents repeated records from contributing more than once.
 * @param {Array<T>} records Input records
 * @param {string} label Record type for errors
 * @return {Array<T>} Unique records in input order
 */
function uniqueById<T extends {id: string}>(
  records: readonly T[],
  label: string
): T[] {
  const unique = new Map<string, T>();
  const fingerprints = new Map<string, string>();
  for (const record of records) {
    if (typeof record.id !== "string" || record.id.length === 0) {
      invalid(`${label} document ID is invalid.`);
    }
    const fingerprint = JSON.stringify(record);
    const previous = fingerprints.get(record.id);
    if (previous !== undefined && previous !== fingerprint) {
      invalid(`${label} ${record.id} appears with conflicting data.`);
    }
    if (previous === undefined) {
      fingerprints.set(record.id, fingerprint);
      unique.set(record.id, record);
    }
  }
  return [...unique.values()];
}

/**
 * Rejects multiple distinct verified payment documents for one rent charge.
 * @param {Array<ReportPayment>} inputPayments Payment records to inspect
 * @return {void}
 */
export function assertNoDuplicateVerifiedPayments(
  inputPayments: readonly ReportPayment[]
): void {
  const verifiedPaymentByRentChargeId = new Map<string, string>();
  for (const payment of uniqueById(inputPayments, "Payment")) {
    if (payment.status !== "verified") continue;
    if (
      typeof payment.rentChargeId !== "string" ||
      payment.rentChargeId.length === 0
    ) {
      invalid(`Verified payment ${payment.id} has an invalid rent charge ID.`);
    }
    if (verifiedPaymentByRentChargeId.has(payment.rentChargeId)) {
      invalid(
        `Rent charge ${payment.rentChargeId} has multiple verified ` +
          "payment records."
      );
    }
    verifiedPaymentByRentChargeId.set(payment.rentChargeId, payment.id);
  }
}

/**
 * Reads Gregorian wall-clock fields in the fixed reporting timezone.
 * @param {Date} instant UTC instant
 * @return {Object} Local calendar fields
 */
function zonedParts(instant: Date): {
  year: number;
  month: number;
  day: number;
  hour: number;
  minute: number;
  second: number;
} {
  const values: Record<string, number> = {};
  for (const part of reportingDateFormatter.formatToParts(instant)) {
    if (part.type !== "literal") values[part.type] = Number(part.value);
  }
  return {
    year: values.year,
    month: values.month,
    day: values.day,
    hour: values.hour,
    minute: values.minute,
    second: values.second,
  };
}

/**
 * Encodes wall-clock fields on a UTC-like millisecond axis.
 * @param {Object} parts Calendar fields
 * @return {number} UTC-like millisecond value
 */
function utcMillisecondsFromParts(parts: {
  year: number;
  month: number;
  day: number;
  hour: number;
  minute: number;
  second: number;
}): number {
  const date = new Date(0);
  date.setUTCFullYear(parts.year, parts.month - 1, parts.day);
  date.setUTCHours(parts.hour, parts.minute, parts.second, 0);
  return date.getTime();
}

/**
 * Resolves the first local midnight of a month to its UTC instant.
 * @param {string} month Calendar month
 * @return {Date} UTC instant of local midnight
 */
function localMidnightAsUtc(month: string): Date {
  assertMonth(month, "month");
  const match = monthPattern.exec(month);
  if (!match) invalid("month must be a valid YYYY-MM month.");
  const year = Number(match[1]);
  const monthNumber = Number(match[2]);
  const target = {
    year,
    month: monthNumber,
    day: 1,
    hour: 0,
    minute: 0,
    second: 0,
  };
  const targetAsUtc = utcMillisecondsFromParts(target);
  let guess = targetAsUtc;

  for (let attempt = 0; attempt < 4; attempt += 1) {
    const observed = zonedParts(new Date(guess));
    const adjusted = guess + targetAsUtc - utcMillisecondsFromParts(observed);
    if (adjusted === guess) break;
    guess = adjusted;
  }

  const resolved = zonedParts(new Date(guess));
  if (
    resolved.year !== year ||
    resolved.month !== monthNumber ||
    resolved.day !== 1 ||
    resolved.hour !== 0 ||
    resolved.minute !== 0 ||
    resolved.second !== 0
  ) {
    invalid(`Could not resolve ${month} midnight in ${reportingTimeZone}.`);
  }
  return new Date(guess);
}

/**
 * Converts one IST month to its half-open UTC interval.
 * @param {string} month Calendar month in YYYY-MM format
 * @return {IstMonthBounds} Inclusive start and exclusive next-month start
 */
export function getIstMonthBounds(month: string): IstMonthBounds {
  assertMonth(month, "month");
  const match = monthPattern.exec(month);
  if (!match) invalid("month must be a valid YYYY-MM month.");
  const year = Number(match[1]);
  const monthNumber = Number(match[2]);
  const nextMonth = monthNumber === 12 ?
    `${String(year + 1).padStart(4, "0")}-01` :
    `${match[1]}-${String(monthNumber + 1).padStart(2, "0")}`;
  return {
    start: localMidnightAsUtc(month),
    end: localMidnightAsUtc(nextMonth),
  };
}

/**
 * Returns the Asia/Kolkata calendar month containing an instant.
 * @param {Date} instant UTC instant
 * @return {string} Local month in YYYY-MM format
 */
export function istMonthForInstant(instant: Date): string {
  if (!(instant instanceof Date) || !Number.isFinite(instant.getTime())) {
    invalid("submittedAt must be a valid timestamp.");
  }
  const parts = zonedParts(instant);
  const year = String(parts.year).padStart(4, "0");
  const month = String(parts.month).padStart(2, "0");
  return `${year}-${month}`;
}

/**
 * Groups finalized bill documents by billing month.
 * @param {Array<ReportBill>} inputBills Current bill records
 * @return {Object} Billed totals by month
 */
export function calculateBilledTotals(
  inputBills: readonly ReportBill[]
): Record<string, MonthlyTotal> {
  const totals: Record<string, MonthlyTotal> = {};
  for (const bill of uniqueById(inputBills, "Rent charge")) {
    assertMonth(bill.billingMonth, `Rent charge ${bill.id} billingMonth`);
    if (!billStatuses.has(bill.status)) {
      invalid(`Rent charge ${bill.id} has an unknown status.`);
    }
    assertSafeAmount(bill.total, `Rent charge ${bill.id} total`);
    assertDate(bill.dueDate, `Rent charge ${bill.id} dueDate`);
    if (bill.status !== "draft") {
      addTotals(totals, bill.billingMonth, bill.total);
    }
  }
  return totals;
}

/**
 * Groups verified and pending payments by IST submission month.
 * @param {Array<ReportPayment>} inputPayments Payment attempts
 * @return {Object} Payment totals by month
 */
export function calculatePaymentTotals(
  inputPayments: readonly ReportPayment[]
): Record<string, PaymentMonthlyTotals> {
  const totals: Record<string, PaymentMonthlyTotals> = {};
  const payments = uniqueById(inputPayments, "Payment");
  assertNoDuplicateVerifiedPayments(payments);
  for (const payment of payments) {
    if (!paymentStatuses.has(payment.status)) {
      invalid(`Payment ${payment.id} has an unknown status.`);
    }

    assertSafeAmount(payment.amountDue, `Payment ${payment.id} amountDue`);
    assertSafeAmount(payment.totalPaid, `Payment ${payment.id} totalPaid`);
    if (payment.totalPaid !== payment.amountDue) {
      invalid(
        `Payment ${payment.id} does not match the full-bill payment contract.`
      );
    }
    const month = istMonthForInstant(payment.submittedAt);
    const current = totals[month] ?? {
      verified: {amountPaise: 0, count: 0},
      pending: {amountPaise: 0, count: 0},
    };
    if (payment.status === "verified") {
      const amountPaise = current.verified.amountPaise + payment.totalPaid;
      const count = current.verified.count + 1;
      if (!Number.isSafeInteger(amountPaise) || !Number.isSafeInteger(count)) {
        invalid(`The ${month} verified total exceeds safe integer bounds.`);
      }
      current.verified = {amountPaise, count};
    } else if (payment.status === "pending_verification") {
      current.pending = {
        amountPaise: current.pending.amountPaise + payment.totalPaid,
        count: current.pending.count + 1,
      };
      if (
        !Number.isSafeInteger(current.pending.amountPaise) ||
        !Number.isSafeInteger(current.pending.count)
      ) {
        invalid(`The ${month} pending total exceeds safe integer bounds.`);
      }
    }
    totals[month] = current;
  }
  return totals;
}

/**
 * Totals deposit attempts separately from rent collections and income.
 * The report period is determined by the server-generated submission time.
 * @param {readonly ReportSecurityDepositAttempt[]} attempts Deposit attempts
 * @return {SecurityDepositMonthlyTotals} Verified and pending deposit totals
 */
export function calculateSecurityDepositTotals(
  attempts: readonly ReportSecurityDepositAttempt[]
): SecurityDepositMonthlyTotals {
  const totals: SecurityDepositMonthlyTotals = {
    verified: {amountPaise: 0, count: 0},
    pending: {amountPaise: 0, count: 0},
  };
  for (const attempt of uniqueById(attempts, "Security deposit attempt")) {
    if (
      !(attempt.submittedAt instanceof Date) ||
      !Number.isFinite(attempt.submittedAt.getTime())
    ) {
      invalid(`Security deposit attempt ${attempt.id} has an invalid timestamp.`);
    }
    assertSafeAmount(
      attempt.amountPaise,
      `Security deposit attempt ${attempt.id} amount`
    );
    if (
      attempt.status !== "verified" &&
      attempt.status !== "pending_verification"
    ) {
      if (attempt.status !== "rejected") {
        invalid(`Security deposit attempt ${attempt.id} has an invalid status.`);
      }
      continue;
    }
    const total = attempt.status === "verified" ?
      totals.verified :
      totals.pending;
    const nextAmount = total.amountPaise + attempt.amountPaise;
    const nextCount = total.count + 1;
    if (!Number.isSafeInteger(nextAmount) || !Number.isSafeInteger(nextCount)) {
      invalid("Security-deposit report totals exceed safe integer bounds.");
    }
    total.amountPaise = nextAmount;
    total.count = nextCount;
  }
  return totals;
}

/**
 * Calculates outstanding and overdue balances from linked verified payments.
 * @param {Array<ReportBill>} inputBills Current bill records
 * @param {Map} paymentsByBillId
 * Verified and other attempts grouped by bill
 * @param {string} currentUtcDate Current UTC calendar date
 * @return {Object} Balances by billing month
 */
export function calculateBillBalanceTotals(
  inputBills: readonly ReportBill[],
  paymentsByBillId: ReadonlyMap<string, readonly ReportPayment[]>,
  currentUtcDate: string
): Record<string, BillBalanceTotals> {
  assertDate(currentUtcDate, "currentUtcDate");
  const totals: Record<string, BillBalanceTotals> = {};
  const seenPaymentIds = new Map<string, string>();
  for (const bill of uniqueById(inputBills, "Rent charge")) {
    assertMonth(bill.billingMonth, `Rent charge ${bill.id} billingMonth`);
    if (!billStatuses.has(bill.status)) {
      invalid(`Rent charge ${bill.id} has an unknown status.`);
    }
    assertSafeAmount(bill.total, `Rent charge ${bill.id} total`);
    assertDate(bill.dueDate, `Rent charge ${bill.id} dueDate`);
    if (bill.status === "draft") continue;

    let verifiedTotal = 0;
    const linkedPayments = uniqueById(
      paymentsByBillId.get(bill.id) ?? [],
      `Payment linked to rent charge ${bill.id}`
    );
    for (const payment of linkedPayments) {
      if (payment.rentChargeId !== bill.id) {
        invalid(`Payment ${payment.id} does not match rent charge ${bill.id}.`);
      }
      const previousBillId = seenPaymentIds.get(payment.id);
      if (previousBillId && previousBillId !== bill.id) {
        invalid(`Payment ${payment.id} is linked to multiple rent charges.`);
      }
      seenPaymentIds.set(payment.id, bill.id);
      if (!paymentStatuses.has(payment.status)) {
        invalid(`Payment ${payment.id} has an unknown status.`);
      }
      assertSafeAmount(payment.amountDue, `Payment ${payment.id} amountDue`);
      assertSafeAmount(payment.totalPaid, `Payment ${payment.id} totalPaid`);
      if (payment.totalPaid !== payment.amountDue) {
        invalid(
          `Payment ${payment.id} does not match the full-bill payment contract.`
        );
      }
      if (payment.status === "verified") {
        verifiedTotal += payment.totalPaid;
        if (!Number.isSafeInteger(verifiedTotal)) {
          invalid(
            `Verified payments for ${bill.id} exceed safe integer ` +
              "bounds."
          );
        }
      }
    }

    const outstanding = Math.max(0, bill.total - verifiedTotal);
    if (outstanding > 0) {
      const current = totals[bill.billingMonth] ?? {
        outstanding: {amountPaise: 0, count: 0},
        overdue: {amountPaise: 0, count: 0},
      };
      current.outstanding.amountPaise += outstanding;
      current.outstanding.count += 1;
      if (bill.dueDate < currentUtcDate) {
        current.overdue.amountPaise += outstanding;
        current.overdue.count += 1;
      }
      if (
        !Number.isSafeInteger(current.outstanding.amountPaise) ||
        !Number.isSafeInteger(current.outstanding.count) ||
        !Number.isSafeInteger(current.overdue.amountPaise) ||
        !Number.isSafeInteger(current.overdue.count)
      ) {
        invalid(
          `The ${bill.billingMonth} outstanding total exceeds safe integer ` +
            "bounds."
        );
      }
      totals[bill.billingMonth] = current;
    }
  }
  return totals;
}

/**
 * Resolves the immutable original-period anchor for one effective expense.
 * @param {ReportExpense} expense Current expense and its audit history
 * @return {string} Original YYYY-MM-DD date
 */
function expenseAnchor(expense: ReportExpense): string {
  assertDate(expense.date, `Expense ${expense.id} date`);
  const history = createReportExpenseAuditHistory(
    expense.id,
    expense.date,
    expense.version
  );
  const events = uniqueById(
    expense.auditEvents,
    `Expense ${expense.id} audit event`
  );
  for (const event of events) addReportExpenseAuditEvent(history, event);
  return resolveReportExpenseAuditAnchor(history);
}

/**
 * Starts bounded audit-history validation for one current expense.
 * @param {string} expenseId Expense document ID
 * @param {string} currentDate Effective expense date
 * @param {number} [currentVersion] Persisted audit version
 * @return {ReportExpenseAuditHistory} Compact history state
 */
export function createReportExpenseAuditHistory(
  expenseId: string,
  currentDate: string,
  currentVersion?: number
): ReportExpenseAuditHistory {
  assertDate(currentDate, `Expense ${expenseId} date`);
  if (
    currentVersion !== undefined &&
    (!Number.isSafeInteger(currentVersion) || currentVersion < 0)
  ) {
    invalid(`Expense ${expenseId} has an invalid version.`);
  }
  return {
    expenseId,
    currentDate,
    currentVersion,
    versions: new Set<number>(),
    eventCount: 0,
  };
}

/**
 * Adds one event while retaining only compact version and anchor metadata.
 * @param {ReportExpenseAuditHistory} history In-progress expense history
 * @param {ReportExpenseAuditEvent} event One audit event
 * @return {void}
 */
export function addReportExpenseAuditEvent(
  history: ReportExpenseAuditHistory,
  event: ReportExpenseAuditEvent
): void {
  if (!expenseEventTypes.has(event.eventType)) {
    invalid(`Expense ${history.expenseId} has an unknown audit event type.`);
  }
  if (!Number.isSafeInteger(event.version) || event.version < 0) {
    invalid(`Expense ${history.expenseId} has an invalid audit version.`);
  }
  if (history.versions.has(event.version)) {
    invalid(`Expense ${history.expenseId} has duplicate audit versions.`);
  }
  assertDate(
    event.afterDate,
    `Expense ${history.expenseId} audit after.date`
  );

  if (event.eventType === "creation") {
    if (event.version !== 0 || event.beforeDate !== undefined ||
      history.creationDate !== undefined) {
      invalid(`Expense ${history.expenseId} has an invalid creation event.`);
    }
    history.creationDate = event.afterDate;
  } else {
    if (event.version === 0 || event.beforeDate === undefined) {
      invalid(`Expense ${history.expenseId} has an invalid mutation event.`);
    }
    assertDate(
      event.beforeDate,
      `Expense ${history.expenseId} audit before.date`
    );
    if (
      event.eventType === "correction" &&
      (!history.firstCorrection ||
        event.version < history.firstCorrection.version)
    ) {
      history.firstCorrection = {
        version: event.version,
        beforeDate: event.beforeDate,
      };
    }
  }

  history.versions.add(event.version);
  history.eventCount += 1;
  history.minimumVersion = history.minimumVersion === undefined ?
    event.version : Math.min(history.minimumVersion, event.version);
  if (
    history.maximumVersion === undefined ||
    event.version > history.maximumVersion
  ) {
    history.maximumVersion = event.version;
    history.latestAfterDate = event.afterDate;
    history.latestAfterSnapshot = event.afterSnapshot;
  }
}

/**
 * Validates complete history continuity and resolves its original-period date.
 * @param {ReportExpenseAuditHistory} history Completed compact history state
 * @return {string} Immutable original-period anchor date
 */
export function resolveReportExpenseAuditAnchor(
  history: ReportExpenseAuditHistory
): string {
  if (history.eventCount === 0) {
    if (history.currentVersion !== undefined) {
      invalid(`Expense ${history.expenseId} is missing audit events.`);
    }
    return history.currentDate;
  }

  const firstVersion = history.creationDate === undefined ? 1 : 0;
  const expectedCount = (history.maximumVersion ?? -1) - firstVersion + 1;
  if (
    history.minimumVersion !== firstVersion ||
    expectedCount !== history.eventCount
  ) {
    invalid(`Expense ${history.expenseId} has missing audit versions.`);
  }
  if (
    history.currentVersion === undefined ||
    history.currentVersion !== history.maximumVersion
  ) {
    invalid(`Expense ${history.expenseId} version does not match its history.`);
  }
  if (history.latestAfterDate !== history.currentDate) {
    invalid(
      `Expense ${history.expenseId} date does not match its latest audit event.`
    );
  }
  if (history.creationDate !== undefined) return history.creationDate;
  return history.firstCorrection?.beforeDate ?? history.currentDate;
}

/**
 * Groups current effective expenses by their original-period anchor.
 * @param {Array<ReportExpense>} inputExpenses Current expenses
 * @return {Object} Expense totals by anchor month
 */
export function calculateExpenseTotals(
  inputExpenses: readonly ReportExpense[]
): Record<string, MonthlyTotal> {
  const totals: Record<string, MonthlyTotal> = {};
  for (const expense of uniqueById(inputExpenses, "Expense")) {
    if (!expenseStatuses.has(expense.status)) {
      invalid(`Expense ${expense.id} has an unknown status.`);
    }
    assertSafeSignedAmount(expense.amount, `Expense ${expense.id} amount`);
    const anchor = expense.originalPeriodAnchor === undefined ?
      expenseAnchor(expense) : expense.originalPeriodAnchor;
    assertDate(anchor, `Expense ${expense.id} original period anchor`);
    addTotals(totals, anchor.slice(0, 7), expense.amount);
  }
  return totals;
}
