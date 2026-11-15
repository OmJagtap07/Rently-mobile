import {
  DocumentReference,
  DocumentSnapshot,
  Transaction,
} from "firebase-admin/firestore";
import {HttpsError} from "firebase-functions/v2/https";

export const maxFinancialRevision = Number.MAX_SAFE_INTEGER;
type FinancialRevisionGuard = () => Promise<void>;

/**
 * Reads a property's revision, treating only a missing field as legacy zero.
 * @param {DocumentSnapshot} propertySnapshot Property state in the transaction
 * @param {string} propertyId Property identifier for diagnostics
 * @return {number} Validated financial revision
 */
export function readPropertyFinancialRevision(
  propertySnapshot: Pick<DocumentSnapshot, "exists" | "data">,
  propertyId: string
): number {
  if (!propertySnapshot.exists) {
    throw new HttpsError(
      "failed-precondition",
      `Property ${propertyId} is unavailable for financial revision checks.`
    );
  }
  const property = propertySnapshot.data();
  if (!property) {
    throw new HttpsError(
      "failed-precondition",
      `Property ${propertyId} is invalid for financial revision checks.`
    );
  }
  const revision = Object.prototype.hasOwnProperty.call(
    property,
    "financialRevision"
  ) ? property.financialRevision : 0;
  if (
    typeof revision !== "number" ||
    !Number.isSafeInteger(revision) ||
    revision < 0
  ) {
    throw new HttpsError(
      "failed-precondition",
      `Property ${propertyId} has an invalid financial revision.`
    );
  }
  return revision;
}

/**
 * Adds one report-relevant mutation to a property's revision transactionally.
 * @param {Transaction} transaction Firestore transaction
 * @param {DocumentReference} propertyRef Property document reference
 * @param {DocumentSnapshot} propertySnapshot Property state already read
 * @param {string} propertyId Property identifier for diagnostics
 * @return {number} The revision written by this transaction
 */
export function incrementPropertyFinancialRevision(
  transaction: Transaction,
  propertyRef: DocumentReference,
  propertySnapshot: DocumentSnapshot,
  propertyId: string
): number {
  const revision = readPropertyFinancialRevision(propertySnapshot, propertyId);
  if (revision >= maxFinancialRevision) {
    throw new HttpsError(
      "failed-precondition",
      `Property ${propertyId} financial revision cannot be incremented safely.`
    );
  }
  const nextRevision = revision + 1;
  transaction.update(propertyRef, {financialRevision: nextRevision});
  return nextRevision;
}

/**
 * Builds a reusable report-page guard that detects revision changes.
 * @param {string} propertyId Property identifier for diagnostics
 * @param {number} expectedRevision Revision captured on page one
 * @param {Function} readCurrentRevision Reads current revision
 * @return {Function} Guard to run before and after each page
 */
export function createFinancialRevisionGuard(
  propertyId: string,
  expectedRevision: number,
  readCurrentRevision: () => Promise<number>
): FinancialRevisionGuard {
  return async () => {
    const currentRevision = await readCurrentRevision();
    if (currentRevision !== expectedRevision) {
      throw new HttpsError(
        "failed-precondition",
        `Financial data for property ${propertyId} changed ` +
          "during pagination. Restart the report from page one."
      );
    }
  };
}
