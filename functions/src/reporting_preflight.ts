/* eslint-disable require-jsdoc */
import {Timestamp} from "firebase-admin/firestore";
import {
  isValidReportingDate,
  isValidReportingMonth,
} from "./financial_reporting.js";

export type ReportMetric =
  "billed" |
  "verifiedCollections" |
  "pendingVerification" |
  "outstanding" |
  "overdue" |
  "expenses";

export type PreflightIssueKind =
  "missing" |
  "invalid" |
  "broken_reference" |
  "inconsistent";

export type RemediationCategory =
  "reconcile_identity_or_ownership" |
  "resolve_reporting_period" |
  "reconcile_financial_rollup" |
  "repair_linked_reference_after_review" |
  "review_timestamp_provenance" |
  "review_status_or_lifecycle" |
  "review_audit_history" |
  "review_schema_conformance";

export interface ReportingPreflightFinding {
  collection: string;
  documentId: string;
  propertyId: string | null;
  landlordId: string | null;
  field: string;
  kind: PreflightIssueKind;
  details: string;
  silentlyExcludedByReportQuery: boolean;
  affectedMetrics: ReportMetric[];
  remediationCategory: RemediationCategory;
}

export interface PreflightDocument {
  id: string;
  data: Record<string, unknown>;
}

export interface ReportingPreflightStore {
  listPage(
    collectionPath: string,
    afterDocumentId: string | undefined,
    pageSize: number
  ): Promise<PreflightDocument[]>;
  getMany(
    documentPaths: readonly string[]
  ): Promise<Map<string, PreflightDocument | undefined>>;
}

export interface ReportingPreflightSummary {
  documentsScanned: Record<string, number>;
  pagesRead: number;
  findings: number;
}

export interface ReportingPreflightOptions {
  batchSize?: number;
  onFinding: (finding: ReportingPreflightFinding) => void;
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
const auditEventTypes = new Set([
  "creation",
  "correction",
  "archive",
  "unarchive",
]);
const paymentMethods = new Set(["upi_qr"]);
const billMetrics: ReportMetric[] = ["billed", "outstanding", "overdue"];
const allPaymentMetrics: ReportMetric[] = [
  "verifiedCollections",
  "pendingVerification",
  "outstanding",
];
const expenseMetrics: ReportMetric[] = ["expenses"];
const requiredStringFieldsByCollection: Record<string, Set<string>> = {
  rentCharges: new Set([
    "propertyId",
    "landlordId",
    "leaseId",
    "tenantId",
    "unitId",
  ]),
  payments: new Set([
    "propertyId",
    "landlordId",
    "rentChargeId",
    "leaseId",
    "tenantId",
    "unitId",
    "status",
  ]),
  expenses: new Set(["propertyId", "landlordId", "status"]),
};

const defaultBatchSize = 100;
const maxBatchSize = 200;
const linkedReadBatchSize = 100;

function isRecord(value: unknown): value is Record<string, unknown> {
  return value !== null && typeof value === "object" && !Array.isArray(value);
}

function fieldIsMissing(
  data: Record<string, unknown>,
  field: string
): boolean {
  return !Object.prototype.hasOwnProperty.call(data, field) ||
    data[field] === undefined ||
    data[field] === null;
}

function validDocumentId(value: unknown): value is string {
  return typeof value === "string" &&
    value.trim().length > 0 &&
    !value.includes("/");
}

function contextId(
  value: unknown,
  fallback: unknown
): string | null {
  if (validDocumentId(value)) return value;
  return validDocumentId(fallback) ? fallback : null;
}

function validPaise(value: unknown, allowNegative = false): value is number {
  return typeof value === "number" &&
    Number.isSafeInteger(value) &&
    (allowNegative || value >= 0);
}

function validTimestamp(value: unknown): value is Timestamp {
  return value instanceof Timestamp;
}

function normalizedIssueKind(
  data: Record<string, unknown>,
  field: string
): PreflightIssueKind {
  return fieldIsMissing(data, field) ? "missing" : "invalid";
}

function reportContext(
  data: Record<string, unknown>,
  linked?: Record<string, unknown>
): {propertyId: string | null; landlordId: string | null} {
  return {
    propertyId: contextId(data.propertyId, linked?.propertyId),
    landlordId: contextId(data.landlordId, linked?.landlordId),
  };
}

function documentPath(collection: string, id: unknown): string | undefined {
  return validDocumentId(id) ? `${collection}/${id}` : undefined;
}

function uniquePaths(paths: Array<string | undefined>): string[] {
  return [
    ...new Set(paths.filter((path): path is string => path !== undefined)),
  ];
}

function makeIssue(
  collection: string,
  document: PreflightDocument,
  data: Record<string, unknown>,
  field: string,
  kind: PreflightIssueKind,
  details: string,
  silentlyExcludedByReportQuery: boolean,
  affectedMetrics: readonly ReportMetric[],
  remediationCategory: RemediationCategory,
  linked?: Record<string, unknown>
): ReportingPreflightFinding {
  const context = reportContext(data, linked);
  return {
    collection,
    documentId: document.id,
    propertyId: context.propertyId,
    landlordId: context.landlordId,
    field,
    kind,
    details,
    silentlyExcludedByReportQuery,
    affectedMetrics: [...new Set(affectedMetrics)],
    remediationCategory,
  };
}

function relationIssue(
  collection: string,
  document: PreflightDocument,
  data: Record<string, unknown>,
  field: string,
  details: string,
  metrics: readonly ReportMetric[],
  linked?: Record<string, unknown>
): ReportingPreflightFinding {
  return makeIssue(
    collection,
    document,
    data,
    field,
    "broken_reference",
    details,
    false,
    metrics,
    "repair_linked_reference_after_review",
    linked
  );
}
function addFinding(
  findings: ReportingPreflightFinding[],
  onFinding: (finding: ReportingPreflightFinding) => void,
  finding: ReportingPreflightFinding
): void {
  void findings;
  onFinding(finding);
}

function requiredIdFinding(
  collection: string,
  document: PreflightDocument,
  data: Record<string, unknown>,
  field: string,
  metrics: readonly ReportMetric[],
  silentlyExcludedByReportQuery: boolean,
  remediationCategory: RemediationCategory,
  linked?: Record<string, unknown>
): ReportingPreflightFinding | undefined {
  if (validDocumentId(data[field])) return undefined;
  const missing = normalizedIssueKind(data, field) === "missing";
  return makeIssue(
    collection,
    document,
    data,
    field,
    missing ? "missing" : "invalid",
    missing ? "Required identifier is absent." :
      "Expected a non-empty Firestore document identifier.",
    silentlyExcludedByReportQuery,
    metrics,
    remediationCategory,
    linked
  );
}

function fieldFinding(
  collection: string,
  document: PreflightDocument,
  data: Record<string, unknown>,
  field: string,
  valid: boolean,
  details: string,
  metrics: readonly ReportMetric[],
  remediationCategory: RemediationCategory,
  silentlyExcludedByReportQuery = false,
  linked?: Record<string, unknown>
): ReportingPreflightFinding | undefined {
  if (valid) return undefined;
  const missing = normalizedIssueKind(data, field) === "missing";
  return makeIssue(
    collection,
    document,
    data,
    field,
    missing ? "missing" : "invalid",
    missing ? "Required field is absent." : details,
    silentlyExcludedByReportQuery,
    metrics,
    remediationCategory,
    linked
  );
}

function checkRequiredId(
  findings: ReportingPreflightFinding[],
  onFinding: (finding: ReportingPreflightFinding) => void,
  collection: string,
  document: PreflightDocument,
  data: Record<string, unknown>,
  field: string,
  metrics: readonly ReportMetric[],
  silentlyExcludedByReportQuery: boolean,
  remediationCategory: RemediationCategory,
  linked?: Record<string, unknown>
): string | undefined {
  const finding = requiredIdFinding(
    collection,
    document,
    data,
    field,
    metrics,
    silentlyExcludedByReportQuery,
    remediationCategory,
    linked
  );
  if (finding) addFinding(findings, onFinding, finding);
  return validDocumentId(data[field]) ? data[field] : undefined;
}

function checkField(
  findings: ReportingPreflightFinding[],
  onFinding: (finding: ReportingPreflightFinding) => void,
  collection: string,
  document: PreflightDocument,
  data: Record<string, unknown>,
  field: string,
  valid: boolean,
  details: string,
  metrics: readonly ReportMetric[],
  remediationCategory: RemediationCategory,
  silentlyExcludedByReportQuery = false,
  linked?: Record<string, unknown>
): void {
  const finding = fieldFinding(
    collection,
    document,
    data,
    field,
    valid,
    details,
    metrics,
    remediationCategory,
    silentlyExcludedByReportQuery,
    linked
  );
  if (finding) addFinding(findings, onFinding, finding);
}

function checkTimestamp(
  findings: ReportingPreflightFinding[],
  onFinding: (finding: ReportingPreflightFinding) => void,
  collection: string,
  document: PreflightDocument,
  data: Record<string, unknown>,
  field: string,
  required: boolean,
  metrics: readonly ReportMetric[],
  linked?: Record<string, unknown>
): void {
  if (!required && !Object.prototype.hasOwnProperty.call(data, field)) {
    return;
  }
  checkField(
    findings,
    onFinding,
    collection,
    document,
    data,
    field,
    validTimestamp(data[field]),
    "Expected a Firestore Timestamp.",
    metrics,
    "review_timestamp_provenance",
    field === "submittedAt",
    linked
  );
}

function checkEnum(
  findings: ReportingPreflightFinding[],
  onFinding: (finding: ReportingPreflightFinding) => void,
  collection: string,
  document: PreflightDocument,
  data: Record<string, unknown>,
  field: string,
  values: ReadonlySet<string>,
  metrics: readonly ReportMetric[],
  silentlyExcludedByReportQuery: boolean,
  linked?: Record<string, unknown>
): void {
  checkField(
    findings,
    onFinding,
    collection,
    document,
    data,
    field,
    typeof data[field] === "string" && values.has(data[field] as string),
    `Expected one of: ${[...values].join(", ")}.`,
    metrics,
    "review_status_or_lifecycle",
    silentlyExcludedByReportQuery,
    linked
  );
}

function checkPaise(
  findings: ReportingPreflightFinding[],
  onFinding: (finding: ReportingPreflightFinding) => void,
  collection: string,
  document: PreflightDocument,
  data: Record<string, unknown>,
  field: string,
  allowNegative: boolean,
  metrics: readonly ReportMetric[],
  linked?: Record<string, unknown>
): void {
  checkField(
    findings,
    onFinding,
    collection,
    document,
    data,
    field,
    validPaise(data[field], allowNegative),
    allowNegative ?
      "Expected a safe integer amount in paise." :
      "Expected a non-negative safe integer amount in paise.",
    metrics,
    "reconcile_financial_rollup",
    false,
    linked
  );
}

function checkIdentifierSet(
  findings: ReportingPreflightFinding[],
  onFinding: (finding: ReportingPreflightFinding) => void,
  collection: string,
  document: PreflightDocument,
  fields: readonly string[],
  data: Record<string, unknown>,
  queryFields: ReadonlySet<string>,
  metrics: readonly ReportMetric[],
  linked?: Record<string, unknown>
): Record<string, string> {
  const valid: Record<string, string> = {};
  for (const field of fields) {
    const value = checkRequiredId(
      findings,
      onFinding,
      collection,
      document,
      data,
      field,
      metrics,
      queryFields.has(field),
      field === "propertyId" || field === "landlordId" ?
        "reconcile_identity_or_ownership" :
        "repair_linked_reference_after_review",
      linked
    );
    if (value !== undefined) valid[field] = value;
  }
  return valid;
}

function checkTimestampFields(
  findings: ReportingPreflightFinding[],
  onFinding: (finding: ReportingPreflightFinding) => void,
  collection: string,
  document: PreflightDocument,
  data: Record<string, unknown>,
  requiredFields: readonly string[],
  optionalFields: readonly string[],
  metrics: readonly ReportMetric[],
  linked?: Record<string, unknown>
): void {
  for (const field of requiredFields) {
    checkTimestamp(
      findings,
      onFinding,
      collection,
      document,
      data,
      field,
      true,
      metrics,
      linked
    );
  }
  for (const field of optionalFields) {
    checkTimestamp(
      findings,
      onFinding,
      collection,
      document,
      data,
      field,
      false,
      metrics,
      linked
    );
  }
}

function checkRelatedField(
  findings: ReportingPreflightFinding[],
  onFinding: (finding: ReportingPreflightFinding) => void,
  collection: string,
  document: PreflightDocument,
  data: Record<string, unknown>,
  field: string,
  expected: unknown,
  metrics: readonly ReportMetric[],
  linked?: Record<string, unknown>
): void {
  if (!validDocumentId(data[field]) || !validDocumentId(expected)) return;
  if (data[field] === expected) return;
  addFinding(
    findings,
    onFinding,
    makeIssue(
      collection,
      document,
      data,
      field,
      "inconsistent",
      `Does not match the linked record's ${field}.`,
      false,
      metrics,
      "repair_linked_reference_after_review",
      linked
    )
  );
}

function checkNestedField(
  findings: ReportingPreflightFinding[],
  onFinding: (finding: ReportingPreflightFinding) => void,
  collection: string,
  document: PreflightDocument,
  ownerData: Record<string, unknown>,
  nestedData: Record<string, unknown>,
  field: string,
  nestedField: string,
  valid: boolean,
  details: string,
  metrics: readonly ReportMetric[],
  remediationCategory: RemediationCategory
): void {
  if (valid) return;
  const missing = fieldIsMissing(nestedData, nestedField);
  addFinding(
    findings,
    onFinding,
    makeIssue(
      collection,
      document,
      ownerData,
      field,
      missing ? "missing" : "invalid",
      missing ? "Required field is absent." : details,
      false,
      metrics,
      remediationCategory
    )
  );
}

function checkReferencedRecord(
  findings: ReportingPreflightFinding[],
  onFinding: (finding: ReportingPreflightFinding) => void,
  originCollection: string,
  origin: PreflightDocument,
  originData: Record<string, unknown>,
  field: string,
  targetCollection: string,
  targetId: string | undefined,
  targets: Map<string, PreflightDocument | undefined>,
  metrics: readonly ReportMetric[],
  linked?: Record<string, unknown>
): PreflightDocument | undefined {
  if (!targetId) return undefined;
  const path = `${targetCollection}/${targetId}`;
  const target = targets.get(path);
  if (!target) {
    addFinding(
      findings,
      onFinding,
      relationIssue(
        originCollection,
        origin,
        originData,
        field,
        `Referenced ${path} does not exist.`,
        metrics,
        linked
      )
    );
  }
  return target;
}

function buildLinkedPaths(
  collection: string,
  documents: readonly PreflightDocument[]
): string[] {
  const paths: Array<string | undefined> = [];
  for (const document of documents) {
    const data = document.data;
    if (collection === "rentCharges") {
      paths.push(
        documentPath("properties", data.propertyId),
        documentPath("leases", data.leaseId),
        documentPath("units", data.unitId)
      );
    } else if (collection === "payments") {
      paths.push(documentPath("rentCharges", data.rentChargeId));
    } else if (collection === "expenses") {
      paths.push(documentPath("properties", data.propertyId));
    }
  }
  return uniquePaths(paths);
}

function checkPropertyOwnership(
  findings: ReportingPreflightFinding[],
  onFinding: (finding: ReportingPreflightFinding) => void,
  originCollection: string,
  origin: PreflightDocument,
  originData: Record<string, unknown>,
  property: PreflightDocument | undefined,
  metrics: readonly ReportMetric[],
  propertyIdFallback?: string
): void {
  if (!property) return;
  const propertyLandlordId = property.data.landlordId;
  const context = {
    ...originData,
    propertyId: originData.propertyId ?? propertyIdFallback ?? property.id,
    landlordId: originData.landlordId,
  };
  if (!validDocumentId(propertyLandlordId)) {
    addFinding(
      findings,
      onFinding,
      makeIssue(
        "properties",
        property,
        property.data,
        "landlordId",
        fieldIsMissing(property.data, "landlordId") ? "missing" : "invalid",
        "Expected the owning landlord document ID.",
        false,
        metrics,
        "reconcile_identity_or_ownership",
        context
      )
    );
    return;
  }
  if (
    validDocumentId(originData.landlordId) &&
    originData.landlordId !== propertyLandlordId
  ) {
    addFinding(
      findings,
      onFinding,
      makeIssue(
        originCollection,
        origin,
        context,
        "landlordId",
        "inconsistent",
        "Does not match the linked property's landlordId.",
        false,
        metrics,
        "reconcile_identity_or_ownership",
        property.data
      )
    );
  }
}

function validateBillLineItems(
  data: Record<string, unknown>
): {valid: boolean; total: number | undefined} {
  if (!Array.isArray(data.lineItems)) return {valid: false, total: undefined};
  let total = 0;
  for (const item of data.lineItems) {
    if (
      !isRecord(item) ||
      typeof item.type !== "string" ||
      !["rent", "electricity", "maintenance", "other"].includes(item.type) ||
      typeof item.label !== "string" ||
      item.label.trim().length === 0 ||
      !validPaise(item.amount)
    ) {
      return {valid: false, total: undefined};
    }
    total += item.amount;
    if (!Number.isSafeInteger(total)) return {valid: false, total: undefined};
  }
  return {valid: true, total};
}

function validateRentCharge(
  document: PreflightDocument,
  targets: Map<string, PreflightDocument | undefined>,
  findings: ReportingPreflightFinding[],
  onFinding: (finding: ReportingPreflightFinding) => void
): void {
  const {data} = document;
  const linkedPropertyId = validDocumentId(data.propertyId) ?
    data.propertyId : undefined;
  const linkedLeaseId = validDocumentId(data.leaseId) ?
    data.leaseId : undefined;
  const linkedProperty = linkedPropertyId ?
    targets.get(`properties/${linkedPropertyId}`) : undefined;
  const linkedLease = linkedLeaseId ?
    targets.get(`leases/${linkedLeaseId}`) : undefined;
  const linkedContext = {
    ...(linkedProperty?.data ?? {}),
    ...(linkedLease?.data ?? {}),
  };
  const ids = checkIdentifierSet(
    findings,
    onFinding,
    "rentCharges",
    document,
    ["propertyId", "landlordId", "leaseId", "tenantId", "unitId"],
    data,
    requiredStringFieldsByCollection.rentCharges,
    billMetrics,
    linkedContext
  );
  checkEnum(
    findings,
    onFinding,
    "rentCharges",
    document,
    data,
    "status",
    billStatuses,
    billMetrics,
    false
  );
  checkField(
    findings,
    onFinding,
    "rentCharges",
    document,
    data,
    "billingMonth",
    isValidReportingMonth(data.billingMonth),
    "Expected a valid YYYY-MM calendar month.",
    billMetrics,
    "resolve_reporting_period",
    true
  );
  if (
    ids.leaseId &&
    isValidReportingMonth(data.billingMonth) &&
    document.id !== `${ids.leaseId}_${data.billingMonth}`
  ) {
    addFinding(
      findings,
      onFinding,
      makeIssue(
        "rentCharges",
        document,
        data,
        "documentId",
        "inconsistent",
        "Must be `${leaseId}_${billingMonth}` under the frozen bill ID " +
          "contract.",
        false,
        billMetrics,
        "repair_linked_reference_after_review"
      )
    );
  }
  checkField(
    findings,
    onFinding,
    "rentCharges",
    document,
    data,
    "dueDate",
    isValidReportingDate(data.dueDate),
    "Expected a real YYYY-MM-DD calendar date.",
    ["overdue"],
    "review_timestamp_provenance"
  );
  checkTimestampFields(
    findings,
    onFinding,
    "rentCharges",
    document,
    data,
    ["createdAt", "updatedAt"],
    ["finalizedAt", "paidAt"],
    billMetrics
  );
  checkPaise(findings, onFinding, "rentCharges", document, data, "subtotal",
    false, billMetrics);
  checkPaise(findings, onFinding, "rentCharges", document, data,
    "lateFineTotal", false, billMetrics);
  checkPaise(findings, onFinding, "rentCharges", document, data,
    "adjustmentTotal", true, billMetrics);
  checkPaise(findings, onFinding, "rentCharges", document, data, "total",
    false, billMetrics);

  const lineItems = validateBillLineItems(data);
  checkField(
    findings,
    onFinding,
    "rentCharges",
    document,
    data,
    "lineItems",
    lineItems.valid,
    "Expected schema-valid line items with integer-paise amounts.",
    billMetrics,
    "reconcile_financial_rollup"
  );
  if (
    lineItems.valid &&
    validPaise(data.subtotal) &&
    lineItems.total !== data.subtotal
  ) {
    addFinding(
      findings,
      onFinding,
      makeIssue(
        "rentCharges",
        document,
        data,
        "subtotal",
        "inconsistent",
        "Does not equal the sum of lineItems amounts.",
        false,
        billMetrics,
        "reconcile_financial_rollup"
      )
    );
  }
  if (
    validPaise(data.subtotal) &&
    validPaise(data.lateFineTotal) &&
    validPaise(data.adjustmentTotal, true) &&
    validPaise(data.total)
  ) {
    const expectedTotal =
      data.subtotal + data.lateFineTotal + data.adjustmentTotal;
    if (!Number.isSafeInteger(expectedTotal) || expectedTotal !== data.total) {
      addFinding(
        findings,
        onFinding,
        makeIssue(
          "rentCharges",
          document,
          data,
          "total",
          "inconsistent",
          "Does not equal subtotal + lateFineTotal + adjustmentTotal.",
          false,
          billMetrics,
          "reconcile_financial_rollup"
        )
      );
    }
  }

  const property = checkReferencedRecord(
    findings,
    onFinding,
    "rentCharges",
    document,
    data,
    "propertyId",
    "properties",
    ids.propertyId,
    targets,
    billMetrics
  );
  checkPropertyOwnership(
    findings,
    onFinding,
    "rentCharges",
    document,
    data,
    property,
    billMetrics,
    ids.propertyId
  );
  const lease = checkReferencedRecord(
    findings,
    onFinding,
    "rentCharges",
    document,
    data,
    "leaseId",
    "leases",
    ids.leaseId,
    targets,
    billMetrics
  );
  if (lease) {
    for (const field of ["tenantId", "landlordId", "propertyId", "unitId"]) {
      if (!validDocumentId(lease.data[field])) {
        addFinding(
          findings,
          onFinding,
          makeIssue(
            "leases",
            lease,
            data,
            field,
            fieldIsMissing(lease.data, field) ? "missing" : "invalid",
            "Expected a linked Firestore document identifier.",
            false,
            billMetrics,
            field === "landlordId" || field === "propertyId" ?
              "reconcile_identity_or_ownership" :
              "repair_linked_reference_after_review"
          )
        );
      }
    }
    for (const field of ["tenantId", "landlordId", "propertyId", "unitId"]) {
      checkRelatedField(
        findings,
        onFinding,
        "rentCharges",
        document,
        data,
        field,
        lease.data[field],
        billMetrics,
        lease.data
      );
    }
  }
  const unit = checkReferencedRecord(
    findings,
    onFinding,
    "rentCharges",
    document,
    data,
    "unitId",
    "units",
    ids.unitId,
    targets,
    billMetrics
  );
  if (unit) {
    for (const field of ["propertyId", "landlordId"]) {
      if (!validDocumentId(unit.data[field])) {
        addFinding(
          findings,
          onFinding,
          makeIssue(
            "units",
            unit,
            data,
            field,
            fieldIsMissing(unit.data, field) ? "missing" : "invalid",
            "Expected a linked Firestore document identifier.",
            false,
            billMetrics,
            "reconcile_identity_or_ownership"
          )
        );
      }
    }
    for (const field of ["propertyId", "landlordId"]) {
      checkRelatedField(
        findings,
        onFinding,
        "rentCharges",
        document,
        data,
        field,
        unit.data[field],
        billMetrics,
        unit.data
      );
    }
  }
}

function validatePayment(
  document: PreflightDocument,
  targets: Map<string, PreflightDocument | undefined>,
  findings: ReportingPreflightFinding[],
  onFinding: (finding: ReportingPreflightFinding) => void
): void {
  const {data} = document;
  const billId = validDocumentId(data.rentChargeId) ?
    data.rentChargeId : undefined;
  const linkedBill = billId ? targets.get(`rentCharges/${billId}`) : undefined;
  const linkedData = linkedBill?.data;
  const ids = checkIdentifierSet(
    findings,
    onFinding,
    "payments",
    document,
    [
      "propertyId",
      "landlordId",
      "rentChargeId",
      "leaseId",
      "tenantId",
      "unitId",
    ],
    data,
    new Set(["propertyId", "landlordId", "rentChargeId", "status"]),
    allPaymentMetrics,
    linkedData
  );
  checkEnum(
    findings,
    onFinding,
    "payments",
    document,
    data,
    "status",
    paymentStatuses,
    allPaymentMetrics,
    true,
    linkedData
  );
  checkEnum(
    findings,
    onFinding,
    "payments",
    document,
    data,
    "method",
    paymentMethods,
    allPaymentMetrics,
    false,
    linkedData
  );
  for (const field of ["amountDue", "gatewayFee", "totalPaid"]) {
    checkPaise(
      findings,
      onFinding,
      "payments",
      document,
      data,
      field,
      false,
      allPaymentMetrics,
      linkedData
    );
  }
  if (validPaise(data.gatewayFee) && data.gatewayFee !== 0) {
    addFinding(
      findings,
      onFinding,
      makeIssue(
        "payments",
        document,
        data,
        "gatewayFee",
        "inconsistent",
        "The frozen UPI contract requires gatewayFee to be zero.",
        false,
        allPaymentMetrics,
        "reconcile_financial_rollup",
        linkedData
      )
    );
  }
  if (
    validPaise(data.amountDue) &&
    validPaise(data.totalPaid) &&
    data.amountDue !== data.totalPaid
  ) {
    addFinding(
      findings,
      onFinding,
      makeIssue(
        "payments",
        document,
        data,
        "totalPaid",
        "inconsistent",
        "Does not equal amountDue under the full-bill payment contract.",
        false,
        allPaymentMetrics,
        "reconcile_financial_rollup",
        linkedData
      )
    );
  }
  checkTimestamp(
    findings,
    onFinding,
    "payments",
    document,
    data,
    "submittedAt",
    true,
    allPaymentMetrics,
    linkedData
  );
  checkTimestampFields(
    findings,
    onFinding,
    "payments",
    document,
    data,
    ["createdAt", "updatedAt"],
    ["reviewedAt"],
    allPaymentMetrics,
    linkedData
  );
  if (
    data.status === "verified" ||
    data.status === "rejected"
  ) {
    checkTimestamp(
      findings,
      onFinding,
      "payments",
      document,
      data,
      "reviewedAt",
      true,
      allPaymentMetrics,
      linkedData
    );
    checkRequiredId(
      findings,
      onFinding,
      "payments",
      document,
      data,
      "reviewedBy",
      allPaymentMetrics,
      false,
      "review_status_or_lifecycle",
      linkedData
    );
  } else if (
    data.status === "pending_verification" &&
    (Object.prototype.hasOwnProperty.call(data, "reviewedAt") ||
      Object.prototype.hasOwnProperty.call(data, "reviewedBy"))
  ) {
    addFinding(
      findings,
      onFinding,
      makeIssue(
        "payments",
        document,
        data,
        "reviewedAt",
        "inconsistent",
        "A pending payment must not contain a landlord decision.",
        false,
        allPaymentMetrics,
        "review_status_or_lifecycle",
        linkedData
      )
    );
  }
  checkField(
    findings,
    onFinding,
    "payments",
    document,
    data,
    "idempotencyKey",
    typeof data.idempotencyKey === "string" &&
      data.idempotencyKey === document.id &&
      /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/.test(
        data.idempotencyKey
      ),
    "Expected a lowercase UUID matching the payment document ID.",
    allPaymentMetrics,
    "review_schema_conformance",
    false,
    linkedData
  );

  if (!billId) {
    if (ids.rentChargeId) return;
    return;
  }
  const bill = checkReferencedRecord(
    findings,
    onFinding,
    "payments",
    document,
    data,
    "rentChargeId",
    "rentCharges",
    billId,
    targets,
    allPaymentMetrics,
    linkedData
  );
  if (!bill) return;
  const billData = bill.data;
  if (billData.status === "draft") {
    addFinding(
      findings,
      onFinding,
      relationIssue(
        "payments",
        document,
        data,
        "rentChargeId",
        "References a draft rent charge, which is not reportable.",
        allPaymentMetrics,
        billData
      )
    );
  }
  for (const field of [
    "propertyId",
    "landlordId",
    "leaseId",
    "tenantId",
    "unitId",
  ]) {
    checkRelatedField(
      findings,
      onFinding,
      "payments",
      document,
      data,
      field,
      billData[field],
      allPaymentMetrics,
      billData
    );
  }
}

function validateExpense(
  document: PreflightDocument,
  property: PreflightDocument | undefined,
  findings: ReportingPreflightFinding[],
  onFinding: (finding: ReportingPreflightFinding) => void
): void {
  const {data} = document;
  const propertyContext = property?.data;
  const ids = checkIdentifierSet(
    findings,
    onFinding,
    "expenses",
    document,
    ["propertyId", "landlordId"],
    data,
    requiredStringFieldsByCollection.expenses,
    expenseMetrics,
    propertyContext
  );
  checkEnum(
    findings,
    onFinding,
    "expenses",
    document,
    data,
    "status",
    expenseStatuses,
    expenseMetrics,
    false
  );
  checkPaise(
    findings,
    onFinding,
    "expenses",
    document,
    data,
    "amount",
    true,
    expenseMetrics
  );
  checkField(
    findings,
    onFinding,
    "expenses",
    document,
    data,
    "date",
    isValidReportingDate(data.date),
    "Expected a real YYYY-MM-DD calendar date.",
    expenseMetrics,
    "resolve_reporting_period"
  );
  checkTimestampFields(
    findings,
    onFinding,
    "expenses",
    document,
    data,
    ["createdAt", "updatedAt"],
    [],
    expenseMetrics
  );
  checkField(
    findings,
    onFinding,
    "expenses",
    document,
    data,
    "category",
    typeof data.category === "string" && data.category.trim().length > 0,
    "Expected a non-empty category string.",
    expenseMetrics,
    "review_schema_conformance"
  );
  if (
    Object.prototype.hasOwnProperty.call(data, "description") &&
    typeof data.description !== "string"
  ) {
    addFinding(
      findings,
      onFinding,
      makeIssue(
        "expenses",
        document,
        data,
        "description",
        "invalid",
        "Optional description must be a string when present.",
        false,
        expenseMetrics,
        "review_schema_conformance"
      )
    );
  }
  if (
    Object.prototype.hasOwnProperty.call(data, "version") &&
    (!Number.isSafeInteger(data.version) ||
      typeof data.version !== "number" ||
      data.version < 0)
  ) {
    addFinding(
      findings,
      onFinding,
      makeIssue(
        "expenses",
        document,
        data,
        "version",
        "invalid",
        "Optional legacy version must be a non-negative safe integer.",
        false,
        expenseMetrics,
        "review_audit_history"
      )
    );
  }
  const linkedProperty = checkReferencedRecord(
    findings,
    onFinding,
    "expenses",
    document,
    data,
    "propertyId",
    "properties",
    ids.propertyId,
    property ? new Map([[`properties/${property.id}`, property]]) :
      new Map(),
    expenseMetrics
  );
  checkPropertyOwnership(
    findings,
    onFinding,
    "expenses",
    document,
    data,
    linkedProperty,
    expenseMetrics,
    ids.propertyId
  );
}

function checkAuditSnapshot(
  document: PreflightDocument,
  expense: PreflightDocument,
  snapshotName: "before" | "after",
  snapshot: unknown,
  findings: ReportingPreflightFinding[],
  onFinding: (finding: ReportingPreflightFinding) => void,
  required: boolean
): Record<string, unknown> | undefined {
  if (!isRecord(snapshot)) {
    if (required) {
      addFinding(
        findings,
        onFinding,
        makeIssue(
          `expenses/${expense.id}/auditEvents`,
          document,
          expense.data,
          snapshotName,
          fieldIsMissing(document.data, snapshotName) ? "missing" : "invalid",
          "Expected a complete audit snapshot map.",
          false,
          expenseMetrics,
          "review_audit_history"
        )
      );
    }
    return undefined;
  }
  const eventCollection = `expenses/${expense.id}/auditEvents`;
  checkNestedField(
    findings,
    onFinding,
    eventCollection,
    document,
    expense.data,
    snapshot,
    `${snapshotName}.date`,
    "date",
    isValidReportingDate(snapshot.date),
    "Expected a real YYYY-MM-DD date in the audit snapshot.",
    expenseMetrics,
    "review_audit_history"
  );
  checkNestedField(
    findings,
    onFinding,
    eventCollection,
    document,
    expense.data,
    snapshot,
    `${snapshotName}.amount`,
    "amount",
    validPaise(snapshot.amount, true),
    "Expected a safe integer amount in paise.",
    expenseMetrics,
    "review_audit_history"
  );
  checkNestedField(
    findings,
    onFinding,
    eventCollection,
    document,
    expense.data,
    snapshot,
    `${snapshotName}.status`,
    "status",
    typeof snapshot.status === "string" && expenseStatuses.has(snapshot.status),
    "Expected an expense status of active or archived.",
    expenseMetrics,
    "review_audit_history"
  );
  for (const field of ["propertyId", "landlordId"]) {
    checkNestedField(
      findings,
      onFinding,
      eventCollection,
      document,
      expense.data,
      snapshot,
      `${snapshotName}.${field}`,
      field,
      validDocumentId(snapshot[field]) &&
        snapshot[field] === expense.data[field],
      `Expected to preserve the parent expense ${field}.`,
      expenseMetrics,
      "review_audit_history"
    );
  }
  for (const field of ["createdAt", "updatedAt"]) {
    checkNestedField(
      findings,
      onFinding,
      eventCollection,
      document,
      expense.data,
      snapshot,
      `${snapshotName}.${field}`,
      field,
      validTimestamp(snapshot[field]),
      "Expected a Firestore Timestamp in the audit snapshot.",
      expenseMetrics,
      "review_timestamp_provenance"
    );
  }
  if (
    snapshotName === "after" ||
    Object.prototype.hasOwnProperty.call(snapshot, "version")
  ) {
    checkNestedField(
      findings,
      onFinding,
      eventCollection,
      document,
      expense.data,
      snapshot,
      `${snapshotName}.version`,
      "version",
      typeof snapshot.version === "number" &&
        Number.isSafeInteger(snapshot.version) &&
        snapshot.version >= 0,
      "Expected a non-negative safe integer snapshot version.",
      expenseMetrics,
      "review_audit_history"
    );
  }
  return snapshot;
}

async function validateExpenseAuditHistory(
  store: ReportingPreflightStore,
  expense: PreflightDocument,
  batchSize: number,
  findings: ReportingPreflightFinding[],
  onFinding: (finding: ReportingPreflightFinding) => void,
  summary: ReportingPreflightSummary
): Promise<void> {
  const collection = `expenses/${expense.id}/auditEvents`;
  let afterId: string | undefined;
  const versions = new Set<number>();
  const versionDocuments = new Map<number, PreflightDocument>();
  let latestEvent: {
    document: PreflightDocument;
    version: number;
    after?: Record<string, unknown>;
  } | undefined;
  let scanned = 0;

  let hasMore = true;
  while (hasMore) {
    const page = await store.listPage(collection, afterId, batchSize);
    if (page.length === 0) {
      hasMore = false;
      continue;
    }
    summary.pagesRead += 1;
    summary.documentsScanned.auditEvents += page.length;
    scanned += page.length;
    for (const eventDocument of page) {
      const event = eventDocument.data;
      const eventIds = checkIdentifierSet(
        findings,
        onFinding,
        collection,
        eventDocument,
        ["expenseId", "actorId"],
        event,
        new Set(),
        expenseMetrics,
        expense.data
      );
      if (eventIds.expenseId !== expense.id) {
        addFinding(
          findings,
          onFinding,
          makeIssue(
            collection,
            eventDocument,
            expense.data,
            "expenseId",
            "inconsistent",
            "Must equal the parent expense document ID.",
            false,
            expenseMetrics,
            "review_audit_history"
          )
        );
      }
      checkField(
        findings,
        onFinding,
        collection,
        eventDocument,
        event,
        "idempotencyKey",
        event.idempotencyKey === eventDocument.id &&
          /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/.test(
            String(event.idempotencyKey ?? "")
          ),
        "Expected the lowercase UUID event document ID.",
        expenseMetrics,
        "review_audit_history",
        false,
        expense.data
      );
      checkTimestamp(
        findings,
        onFinding,
        collection,
        eventDocument,
        event,
        "createdAt",
        true,
        expenseMetrics,
        expense.data
      );
      checkEnum(
        findings,
        onFinding,
        collection,
        eventDocument,
        event,
        "eventType",
        auditEventTypes,
        expenseMetrics,
        false,
        expense.data
      );
      const eventType = typeof event.eventType === "string" ?
        event.eventType : "";
      const versionValid = typeof event.version === "number" &&
        Number.isSafeInteger(event.version) &&
        event.version >= 0;
      checkField(
        findings,
        onFinding,
        collection,
        eventDocument,
        event,
        "version",
        versionValid,
        "Expected a non-negative safe integer version.",
        expenseMetrics,
        "review_audit_history",
        false,
        expense.data
      );
      if (versionValid) {
        const eventVersion = event.version as number;
        if (versions.has(eventVersion)) {
          addFinding(
            findings,
            onFinding,
            makeIssue(
              collection,
              eventDocument,
              expense.data,
              "version",
              "inconsistent",
              "Audit version is duplicated within this expense history.",
              false,
              expenseMetrics,
              "review_audit_history"
            )
          );
        }
        versions.add(eventVersion);
      }
      const after = checkAuditSnapshot(
        eventDocument,
        expense,
        "after",
        event.after,
        findings,
        onFinding,
        true
      );
      let before: Record<string, unknown> | undefined;
      if (eventType === "creation") {
        if (Object.prototype.hasOwnProperty.call(event, "before")) {
          addFinding(
            findings,
            onFinding,
            makeIssue(
              collection,
              eventDocument,
              expense.data,
              "before",
              "inconsistent",
              "Creation events must not have a before snapshot.",
              false,
              expenseMetrics,
              "review_audit_history"
            )
          );
        }
        if (event.version !== 0) {
          addFinding(
            findings,
            onFinding,
            makeIssue(
              collection,
              eventDocument,
              expense.data,
              "version",
              "inconsistent",
              "Creation events must use version 0.",
              false,
              expenseMetrics,
              "review_audit_history"
            )
          );
        }
        if (after && after.version !== 0) {
          addFinding(
            findings,
            onFinding,
            makeIssue(
              collection,
              eventDocument,
              expense.data,
              "after.version",
              "inconsistent",
              "Creation snapshots must use version 0.",
              false,
              expenseMetrics,
              "review_audit_history"
            )
          );
        }
      } else {
        before = checkAuditSnapshot(
          eventDocument,
          expense,
          "before",
          event.before,
          findings,
          onFinding,
          true
        );
      }
      if (eventType === "correction") {
        checkField(
          findings,
          onFinding,
          collection,
          eventDocument,
          event,
          "reason",
          typeof event.reason === "string" && event.reason.trim().length > 0,
          "Correction events require a non-empty reason.",
          expenseMetrics,
          "review_audit_history",
          false,
          expense.data
        );
      } else if (Object.prototype.hasOwnProperty.call(event, "reason")) {
        addFinding(
          findings,
          onFinding,
          makeIssue(
            collection,
            eventDocument,
            expense.data,
            "reason",
            "inconsistent",
            "Only correction events may contain a reason.",
            false,
            expenseMetrics,
            "review_audit_history"
          )
        );
      }
      if (eventType !== "creation" && versionValid && before) {
        const beforeVersion = before.version === undefined ? 0 : before.version;
        if (
          !Number.isSafeInteger(beforeVersion) ||
          typeof beforeVersion !== "number" ||
          event.version !== beforeVersion + 1
        ) {
          addFinding(
            findings,
            onFinding,
            makeIssue(
              collection,
              eventDocument,
              expense.data,
              "version",
              "inconsistent",
              "Mutation version must increment the before snapshot version " +
                "once.",
              false,
              expenseMetrics,
              "review_audit_history"
            )
          );
        }
        if (
          after &&
          (after.version !== event.version ||
            (eventType === "archive" &&
              (before.date !== after.date ||
                before.status !== "active" ||
                after.status !== "archived")) ||
            (eventType === "unarchive" &&
              (before.date !== after.date ||
                before.status !== "archived" ||
                after.status !== "active")))
        ) {
          addFinding(
            findings,
            onFinding,
            makeIssue(
              collection,
              eventDocument,
              expense.data,
              "after",
              "inconsistent",
              "Audit after snapshot does not match the event transition.",
              false,
              expenseMetrics,
              "review_audit_history"
            )
          );
        }
        const eventVersion = event.version as number;
        versionDocuments.set(eventVersion, eventDocument);
        if (!latestEvent || eventVersion > latestEvent.version) {
          latestEvent = {
            document: eventDocument,
            version: eventVersion,
            after,
          };
        }
      }
    }
    afterId = page[page.length - 1].id;
    hasMore = page.length === batchSize;
  }

  if (scanned === 0) {
    if (Object.prototype.hasOwnProperty.call(expense.data, "version")) {
      addFinding(
        findings,
        onFinding,
        makeIssue(
          "expenses",
          expense,
          expense.data,
          "version",
          "inconsistent",
          "A versioned expense must have audit history; new expenses require " +
            "their version-zero creation event.",
          false,
          expenseMetrics,
          "review_audit_history"
        )
      );
    }
    return;
  }
  const sortedVersions = [...versions].sort((a, b) => a - b);
  const hasCreation = sortedVersions[0] === 0;
  let expectedVersion = hasCreation ? 0 : 1;
  for (const version of sortedVersions) {
    if (version !== expectedVersion) {
      addFinding(
        findings,
        onFinding,
        makeIssue(
          collection,
          versionDocuments.get(version) ?? {id: expense.id, data: {}},
          expense.data,
          "version",
          "inconsistent",
          `Expected audit version ${expectedVersion} but found ${version}.`,
          false,
          expenseMetrics,
          "review_audit_history"
        )
      );
    }
    expectedVersion = version + 1;
  }
  const parentVersion = expense.data.version;
  if (
    parentVersion !== undefined &&
    (!Number.isSafeInteger(parentVersion) ||
      typeof parentVersion !== "number" ||
      parentVersion < 0)
  ) {
    addFinding(
      findings,
      onFinding,
      makeIssue(
        "expenses",
        expense,
        expense.data,
        "version",
        "invalid",
        "Parent version must be a non-negative safe integer.",
        false,
        expenseMetrics,
        "review_audit_history"
      )
    );
  } else if (parentVersion === undefined) {
    addFinding(
      findings,
      onFinding,
      makeIssue(
        "expenses",
        expense,
        expense.data,
        "version",
        "missing",
        "A legacy expense with audited mutations must persist its current " +
          "version.",
        false,
        expenseMetrics,
        "review_audit_history"
      )
    );
  } else if (latestEvent && parentVersion !== latestEvent.version) {
    addFinding(
      findings,
      onFinding,
      makeIssue(
        "expenses",
        expense,
        expense.data,
        "version",
        "inconsistent",
        "Parent version does not match the latest audit event.",
        false,
        expenseMetrics,
        "review_audit_history"
      )
    );
  }
  if (latestEvent?.after) {
    for (const field of ["date", "amount", "status"]) {
      if (expense.data[field] !== latestEvent.after[field]) {
        addFinding(
          findings,
          onFinding,
          makeIssue(
            "expenses",
            expense,
            expense.data,
            field,
            "inconsistent",
            `Current expense ${field} does not match the latest audit ` +
              "snapshot.",
            false,
            expenseMetrics,
            field === "date" ?
              "resolve_reporting_period" : "review_audit_history"
          )
        );
      }
    }
  }
}

async function readLinkedDocuments(
  store: ReportingPreflightStore,
  paths: readonly string[]
): Promise<Map<string, PreflightDocument | undefined>> {
  const all = new Map<string, PreflightDocument | undefined>();
  for (let offset = 0; offset < paths.length; offset += linkedReadBatchSize) {
    const batch = paths.slice(offset, offset + linkedReadBatchSize);
    const result = await store.getMany(batch);
    for (const path of batch) all.set(path, result.get(path));
  }
  return all;
}

/**
 * Audits report-critical Firestore records using unfiltered, document-ID pages.
 * The store interface intentionally exposes no write operation.
 * @param {ReportingPreflightStore} store Read-only Firestore adapter
 * @param {ReportingPreflightOptions} options Bounded pagination and output
 * @return {Promise<ReportingPreflightSummary>} Scan counts and finding count
 */
export async function runReportingDataPreflight(
  store: ReportingPreflightStore,
  options: ReportingPreflightOptions
): Promise<ReportingPreflightSummary> {
  const batchSize = options.batchSize ?? defaultBatchSize;
  if (
    !Number.isInteger(batchSize) ||
    batchSize < 1 ||
    batchSize > maxBatchSize
  ) {
    throw new Error(`batchSize must be between 1 and ${maxBatchSize}.`);
  }
  const summary: ReportingPreflightSummary = {
    documentsScanned: {
      rentCharges: 0,
      payments: 0,
      expenses: 0,
      auditEvents: 0,
    },
    pagesRead: 0,
    findings: 0,
  };
  const findings: ReportingPreflightFinding[] = [];
  const onFinding = (finding: ReportingPreflightFinding) => {
    summary.findings += 1;
    options.onFinding(finding);
  };

  for (const collection of ["rentCharges", "payments", "expenses"]) {
    let afterId: string | undefined;
    let hasMore = true;
    while (hasMore) {
      const page = await store.listPage(collection, afterId, batchSize);
      if (page.length === 0) {
        hasMore = false;
        continue;
      }
      summary.pagesRead += 1;
      summary.documentsScanned[collection] += page.length;
      const targets = await readLinkedDocuments(
        store,
        buildLinkedPaths(collection, page)
      );
      for (const document of page) {
        if (collection === "rentCharges") {
          validateRentCharge(document, targets, findings, onFinding);
        } else if (collection === "payments") {
          validatePayment(document, targets, findings, onFinding);
        } else {
          const propertyPath = documentPath(
            "properties",
            document.data.propertyId
          );
          validateExpense(
            document,
            propertyPath ? targets.get(propertyPath) : undefined,
            findings,
            onFinding
          );
          await validateExpenseAuditHistory(
            store,
            document,
            batchSize,
            findings,
            onFinding,
            summary
          );
        }
      }
      afterId = page[page.length - 1].id;
      hasMore = page.length === batchSize;
    }
  }
  return summary;
}
