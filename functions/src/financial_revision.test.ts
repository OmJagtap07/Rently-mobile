import {HttpsError} from "firebase-functions/v2/https";
import {
  createFinancialRevisionGuard,
  maxFinancialRevision,
  readPropertyFinancialRevision,
} from "./financial_revision";

/**
 * Builds a minimal property document snapshot for revision validation.
 * @param {Record<string, unknown>} data Property fields
 * @return {Pick<FirebaseFirestore.DocumentSnapshot, "exists" | "data">}
 * Snapshot-like value
 */
function propertySnapshot(
  data: Record<string, unknown>
): Pick<FirebaseFirestore.DocumentSnapshot, "exists" | "data"> {
  return {
    exists: true,
    data: () => data,
  };
}

describe("property financial revisions", () => {
  it("uses revision zero for legacy properties without the field", () => {
    expect(readPropertyFinancialRevision(propertySnapshot({}), "property-1"))
      .toBe(0);
  });

  it.each([null, -1, 1.5, Number.MAX_SAFE_INTEGER + 1, "1"])(
    "rejects malformed or unsafe revisions (%p)",
    (revision) => {
      expect(() => readPropertyFinancialRevision(
        propertySnapshot({financialRevision: revision}),
        "property-1"
      )).toThrow(HttpsError);
    }
  );

  it("accepts the largest safe revision value", () => {
    expect(readPropertyFinancialRevision(
      propertySnapshot({financialRevision: maxFinancialRevision}),
      "property-1"
    )).toBe(maxFinancialRevision);
  });

  it("detects a revision change before report-page processing", async () => {
    const verify = createFinancialRevisionGuard(
      "property-1",
      4,
      async () => 5
    );

    await expect(verify()).rejects.toMatchObject({code: "failed-precondition"});
  });

  it("detects a revision change after report-page processing", async () => {
    const revisions = [4, 5];
    let readCount = 0;
    const verify = createFinancialRevisionGuard(
      "property-1",
      4,
      async () => revisions[readCount++]
    );

    await verify();
    await Promise.resolve();
    await expect(verify()).rejects.toMatchObject({code: "failed-precondition"});
  });
});
