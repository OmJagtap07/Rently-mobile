/* eslint-disable require-jsdoc */
import {Timestamp} from "firebase-admin/firestore";
import {
  PreflightDocument,
  ReportingPreflightFinding,
  ReportingPreflightStore,
  runReportingDataPreflight,
} from "./reporting_preflight.js";

class MemoryPreflightStore implements ReportingPreflightStore {
  readonly collections = new Map<string, PreflightDocument[]>();
  readonly listCalls: Array<{
    collectionPath: string;
    afterDocumentId: string | undefined;
    pageSize: number;
  }> = [];

  /**
   * @param {string} collectionPath Collection or subcollection path
   * @param {PreflightDocument[]} documents Stored fake documents
   */
  setCollection(
    collectionPath: string,
    documents: PreflightDocument[]
  ): void {
    this.collections.set(collectionPath, documents);
  }

  /**
   * @param {string} collectionPath Collection or subcollection path
   * @param {string | undefined} afterDocumentId Last document ID
   * @param {number} pageSize Page bound
   * @return {Promise<PreflightDocument[]>} Sorted page
   */
  async listPage(
    collectionPath: string,
    afterDocumentId: string | undefined,
    pageSize: number
  ): Promise<PreflightDocument[]> {
    this.listCalls.push({collectionPath, afterDocumentId, pageSize});
    const documents = [...(this.collections.get(collectionPath) ?? [])]
      .sort((left, right) => left.id.localeCompare(right.id))
      .filter((document) =>
        afterDocumentId === undefined || document.id > afterDocumentId
      );
    return documents.slice(0, pageSize);
  }

  /**
   * @param {Array<string>} documentPaths Paths to read
   * @return {Promise<Map<string, PreflightDocument | undefined>>} Read results
   */
  async getMany(
    documentPaths: readonly string[]
  ): Promise<Map<string, PreflightDocument | undefined>> {
    const documents = new Map<string, PreflightDocument | undefined>();
    for (const path of documentPaths) {
      const separator = path.lastIndexOf("/");
      const collectionPath = path.slice(0, separator);
      const documentId = path.slice(separator + 1);
      documents.set(
        path,
        this.collections.get(collectionPath)?.find(
          (document) => document.id === documentId
        )
      );
    }
    return documents;
  }
}

const now = Timestamp.fromDate(new Date("2026-11-14T00:00:00.000Z"));
const propertyId = "property-1";
const landlordId = "landlord-1";
const tenantId = "tenant-1";
const leaseId = "lease-1";
const unitId = "unit-1";
const billId = `${leaseId}_2026-11`;
const paymentId = "11111111-1111-4111-8111-111111111111";
const eventId = "22222222-2222-4222-8222-222222222222";

function property(): PreflightDocument {
  return {id: propertyId, data: {landlordId}};
}

function lease(): PreflightDocument {
  return {
    id: leaseId,
    data: {
      propertyId,
      landlordId,
      tenantId,
      unitId,
      status: "ended",
    },
  };
}

function unit(): PreflightDocument {
  return {
    id: unitId,
    data: {propertyId, landlordId, status: "vacant"},
  };
}

function bill(
  id = billId,
  overrides: Record<string, unknown> = {}
): PreflightDocument {
  return {
    id,
    data: {
      propertyId,
      landlordId,
      leaseId,
      tenantId,
      unitId,
      billingMonth: "2026-11",
      lineItems: [{type: "rent", label: "Rent", amount: 1_000}],
      subtotal: 1_000,
      lateFineTotal: 0,
      adjustmentTotal: 0,
      total: 1_000,
      status: "paid",
      dueDate: "2026-11-10",
      createdAt: now,
      updatedAt: now,
      ...overrides,
    },
  };
}

function payment(
  id = paymentId,
  overrides: Record<string, unknown> = {}
): PreflightDocument {
  return {
    id,
    data: {
      rentChargeId: billId,
      leaseId,
      tenantId,
      landlordId,
      propertyId,
      unitId,
      method: "upi_qr",
      amountDue: 1_000,
      gatewayFee: 0,
      totalPaid: 1_000,
      status: "verified",
      submittedAt: now,
      reviewedAt: now,
      reviewedBy: landlordId,
      idempotencyKey: id,
      createdAt: now,
      updatedAt: now,
      ...overrides,
    },
  };
}

function expense(
  id: string,
  overrides: Record<string, unknown> = {}
): PreflightDocument {
  return {
    id,
    data: {
      propertyId,
      landlordId,
      category: "repair",
      amount: 500,
      date: "2026-11-02",
      status: "active",
      createdAt: now,
      updatedAt: now,
      ...overrides,
    },
  };
}

function creationEvent(
  parent: PreflightDocument,
  id = eventId
): PreflightDocument {
  const data = parent.data;
  return {
    id,
    data: {
      expenseId: parent.id,
      idempotencyKey: id,
      actorId: landlordId,
      eventType: "creation",
      version: 0,
      createdAt: now,
      after: {
        ...data,
        version: 0,
      },
    },
  };
}

function createStore(): MemoryPreflightStore {
  const store = new MemoryPreflightStore();
  store.setCollection("properties", [property()]);
  store.setCollection("leases", [lease()]);
  store.setCollection("units", [unit()]);
  store.setCollection("rentCharges", [bill()]);
  store.setCollection("payments", [payment()]);
  store.setCollection("expenses", []);
  return store;
}

async function scan(
  store: MemoryPreflightStore,
  batchSize = 100
) {
  const findings: ReportingPreflightFinding[] = [];
  const summary = await runReportingDataPreflight(store, {
    batchSize,
    onFinding: (finding) => findings.push(finding),
  });
  return {findings, summary};
}

describe("read-only financial reporting data preflight", () => {
  it(
    "finds missing report query fields without relying on report filters",
    async () => {
      const store = createStore();
      store.setCollection("rentCharges", [
        bill(),
        bill("missing-bill-identity", {
          propertyId: undefined,
          landlordId: undefined,
          billingMonth: undefined,
        }),
        bill("missing-bill-status", {status: undefined}),
      ]);
      store.setCollection("payments", [
        payment("missing-payment-property", {propertyId: undefined}),
        payment("missing-payment-landlord", {landlordId: undefined}),
        payment("missing-payment-submission", {submittedAt: undefined}),
        payment("missing-payment-bill", {rentChargeId: undefined}),
        payment("missing-payment-status", {status: undefined}),
      ]);
      store.setCollection("expenses", [
        expense("missing-expense-property", {propertyId: undefined}),
        expense("missing-expense-landlord", {landlordId: undefined}),
        expense("missing-expense-date", {date: undefined}),
      ]);

      const {findings, summary} = await scan(store);
      const fieldFor = (
        collection: string,
        documentId: string,
        field: string
      ) =>
        findings.find((finding) =>
          finding.collection === collection &&
          finding.documentId === documentId &&
          finding.field === field
        );

      expect(fieldFor("rentCharges", "missing-bill-identity", "propertyId"))
        .toMatchObject({kind: "missing", silentlyExcludedByReportQuery: true});
      expect(fieldFor("rentCharges", "missing-bill-identity", "landlordId"))
        .toMatchObject({kind: "missing", silentlyExcludedByReportQuery: true});
      expect(fieldFor("rentCharges", "missing-bill-identity", "billingMonth"))
        .toMatchObject({kind: "missing", silentlyExcludedByReportQuery: true});
      expect(fieldFor("rentCharges", "missing-bill-status", "status"))
        .toMatchObject({kind: "missing", silentlyExcludedByReportQuery: false});
      expect(fieldFor(
        "payments",
        "missing-payment-submission",
        "submittedAt"
      )).toMatchObject({
        kind: "missing",
        silentlyExcludedByReportQuery: true,
      });
      expect(fieldFor("payments", "missing-payment-bill", "rentChargeId"))
        .toMatchObject({kind: "missing", silentlyExcludedByReportQuery: true});
      expect(fieldFor("payments", "missing-payment-status", "status"))
        .toMatchObject({kind: "missing", silentlyExcludedByReportQuery: true});
      expect(fieldFor("expenses", "missing-expense-date", "date"))
        .toMatchObject({kind: "missing", affectedMetrics: ["expenses"]});
      expect(summary.documentsScanned).toMatchObject({
        rentCharges: 3,
        payments: 5,
        expenses: 3,
      });
      expect(
        fieldFor(
          "payments",
          "missing-payment-property",
          "propertyId"
        )?.landlordId
      ).toBe(landlordId);
      expect(
        fieldFor(
          "payments",
          "missing-payment-property",
          "propertyId"
        )?.propertyId
      ).toBe(propertyId);
    }
  );

  it("flags invalid paise amounts and calendar values", async () => {
    const store = createStore();
    store.setCollection("rentCharges", [
      bill("invalid-bill", {
        total: -1,
        dueDate: "2026-02-30",
        billingMonth: "2026-13",
      }),
    ]);
    store.setCollection("payments", [
      payment(paymentId, {
        amountDue: 1.5,
        totalPaid: 1.5,
        submittedAt: "2026-11-01T00:00:00Z",
      }),
      payment("55555555-5555-4555-8555-555555555555", {
        status: "settled",
      }),
    ]);
    store.setCollection("expenses", [
      expense("invalid-expense", {amount: 1.5, date: "2026-04-31"}),
    ]);

    const {findings} = await scan(store);
    expect(findings).toEqual(expect.arrayContaining([
      expect.objectContaining({
        collection: "rentCharges",
        documentId: "invalid-bill",
        field: "total",
        kind: "invalid",
      }),
      expect.objectContaining({
        collection: "rentCharges",
        documentId: "invalid-bill",
        field: "dueDate",
        kind: "invalid",
      }),
      expect.objectContaining({
        collection: "rentCharges",
        documentId: "invalid-bill",
        field: "billingMonth",
        kind: "invalid",
      }),
      expect.objectContaining({
        collection: "payments",
        documentId: paymentId,
        field: "amountDue",
        kind: "invalid",
      }),
      expect.objectContaining({
        collection: "payments",
        documentId: paymentId,
        field: "submittedAt",
        kind: "invalid",
      }),
      expect.objectContaining({
        collection: "payments",
        documentId: "55555555-5555-4555-8555-555555555555",
        field: "status",
        kind: "invalid",
      }),
      expect.objectContaining({
        collection: "expenses",
        documentId: "invalid-expense",
        field: "amount",
        kind: "invalid",
      }),
      expect.objectContaining({
        collection: "expenses",
        documentId: "invalid-expense",
        field: "date",
        kind: "invalid",
      }),
    ]));
  });

  it(
    "reports broken bill, lease, unit, property, and payment references",
    async () => {
      const store = createStore();
      store.setCollection("rentCharges", [
        bill("broken-bill", {
          leaseId: "missing-lease",
          unitId: "missing-unit",
          propertyId: "missing-property",
        }),
      ]);
      store.setCollection("payments", [
        payment(paymentId, {rentChargeId: "missing-bill"}),
      ]);

      const {findings} = await scan(store);
      expect(findings).toEqual(expect.arrayContaining([
        expect.objectContaining({
          collection: "rentCharges",
          documentId: "broken-bill",
          field: "propertyId",
          kind: "broken_reference",
        }),
        expect.objectContaining({
          collection: "rentCharges",
          documentId: "broken-bill",
          field: "leaseId",
          kind: "broken_reference",
        }),
        expect.objectContaining({
          collection: "rentCharges",
          documentId: "broken-bill",
          field: "unitId",
          kind: "broken_reference",
        }),
        expect.objectContaining({
          collection: "payments",
          documentId: paymentId,
          field: "rentChargeId",
          kind: "broken_reference",
        }),
      ]));
    }
  );

  it(
    "accepts valid legacy expenses without version or audit history",
    async () => {
      const store = createStore();
      store.setCollection("expenses", [
        expense("legacy-baseline"),
        expense("legacy-negative", {amount: -500}),
        expense("legacy-corrected", {
          amount: -600,
          date: "2026-11-14",
          version: 1,
        }),
      ]);
      store.setCollection("expenses/legacy-corrected/auditEvents", [
        {
          id: eventId,
          data: {
            expenseId: "legacy-corrected",
            idempotencyKey: eventId,
            actorId: landlordId,
            eventType: "correction",
            version: 1,
            reason: "Corrected date",
            createdAt: now,
            before: {
              propertyId,
              landlordId,
              category: "repair",
              amount: -500,
              date: "2026-11-02",
              status: "active",
              createdAt: now,
              updatedAt: now,
            },
            after: {
              propertyId,
              landlordId,
              category: "repair",
              amount: -600,
              date: "2026-11-14",
              status: "active",
              createdAt: now,
              updatedAt: now,
              version: 1,
            },
          },
        },
      ]);

      const {findings} = await scan(store);
      expect(findings).toEqual([]);
    }
  );

  it("flags a version-zero expense without its creation event", async () => {
    const store = createStore();
    store.setCollection("expenses", [
      expense("version-zero-without-event", {version: 0}),
    ]);

    const {findings} = await scan(store);
    expect(findings).toEqual(expect.arrayContaining([
      expect.objectContaining({
        collection: "expenses",
        documentId: "version-zero-without-event",
        field: "version",
        kind: "inconsistent",
      }),
    ]));
  });

  it(
    "does not compare a historical payment with a subsequently adjusted bill",
    async () => {
      const store = createStore();
      store.setCollection("rentCharges", [
        bill(billId, {
          lineItems: [{type: "rent", label: "Rent", amount: 1_500}],
          subtotal: 1_500,
          total: 1_500,
        }),
      ]);
      store.setCollection("payments", [
        payment(paymentId, {amountDue: 1_000, totalPaid: 1_000}),
      ]);

      const {findings} = await scan(store);
      expect(findings).toEqual([]);
    }
  );

  it("paginates top-level documents and nested audit events", async () => {
    const store = createStore();
    const expenses = [
      expense("expense-a", {version: 2}),
      expense("expense-b"),
      expense("expense-c"),
    ];
    store.setCollection("expenses", expenses);
    const parent = expense("expense-a", {version: 2});
    store.setCollection("expenses/expense-a/auditEvents", [
      creationEvent(parent, "22222222-2222-4222-8222-222222222222"),
      {
        id: "33333333-3333-4333-8333-333333333333",
        data: {
          expenseId: "expense-a",
          idempotencyKey: "33333333-3333-4333-8333-333333333333",
          actorId: landlordId,
          eventType: "archive",
          version: 1,
          createdAt: now,
          before: {
            ...parent.data,
            version: 0,
          },
          after: {
            ...parent.data,
            status: "archived",
            version: 1,
          },
        },
      },
      {
        id: "44444444-4444-4444-8444-444444444444",
        data: {
          expenseId: "expense-a",
          idempotencyKey: "44444444-4444-4444-8444-444444444444",
          actorId: landlordId,
          eventType: "unarchive",
          version: 2,
          createdAt: now,
          before: {
            ...parent.data,
            status: "archived",
            version: 1,
          },
          after: {
            ...parent.data,
            status: "active",
            version: 2,
          },
        },
      },
    ]);

    const {findings, summary} = await scan(store, 1);
    expect(findings).toEqual([]);
    expect(summary.documentsScanned.expenses).toBe(3);
    expect(summary.documentsScanned.auditEvents).toBe(3);
    expect(store.listCalls).toEqual(expect.arrayContaining([
      {collectionPath: "expenses", afterDocumentId: "expense-a", pageSize: 1},
      {
        collectionPath: "expenses/expense-a/auditEvents",
        afterDocumentId: "22222222-2222-4222-8222-222222222222",
        pageSize: 1,
      },
    ]));
  });
});
