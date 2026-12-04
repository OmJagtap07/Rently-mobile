import {
  calculateBilledTotals,
  calculateBillBalanceTotals,
  calculateExpenseTotals,
  calculatePaymentTotals,
  calculateSecurityDepositTotals,
  FinancialReportDataError,
  getIstMonthBounds,
  istMonthForInstant,
  type ReportBill,
  type ReportExpense,
  type ReportPayment,
  type ReportSecurityDepositAttempt,
} from "./financial_reporting";

/**
 * Creates a valid bill fixture with optional overrides.
 * @param {Partial<ReportBill>} overrides Bill fields to replace
 * @return {ReportBill} Bill fixture
 */
function bill(overrides: Partial<ReportBill> = {}): ReportBill {
  return {
    id: "lease-2026-11",
    billingMonth: "2026-11",
    status: "due",
    total: 1_000,
    dueDate: "2026-11-10",
    ...overrides,
  };
}

/**
 * Creates a valid full-bill payment fixture with optional overrides.
 * @param {Partial<ReportPayment>} overrides Payment fields to replace
 * @return {ReportPayment} Payment fixture
 */
function payment(overrides: Partial<ReportPayment> = {}): ReportPayment {
  return {
    id: "payment-1",
    rentChargeId: "lease-2026-11",
    status: "verified",
    amountDue: 1_000,
    totalPaid: 1_000,
    submittedAt: new Date("2026-11-15T00:00:00.000Z"),
    ...overrides,
  };
}

/**
 * Creates a valid expense fixture with optional overrides.
 * @param {Partial<ReportExpense>} overrides Expense fields to replace
 * @return {ReportExpense} Expense fixture
 */
function expense(overrides: Partial<ReportExpense> = {}): ReportExpense {
  return {
    id: "expense-1",
    amount: 1_000,
    date: "2026-11-15",
    status: "active",
    auditEvents: [],
    ...overrides,
  };
}

function depositAttempt(
  overrides: Partial<ReportSecurityDepositAttempt> = {}
): ReportSecurityDepositAttempt {
  return {
    id: "deposit-attempt-1",
    status: "verified",
    amountPaise: 5_000,
    submittedAt: new Date("2026-11-15T00:00:00.000Z"),
    ...overrides,
  };
}

describe("IST reporting month boundaries", () => {
  it.each([
    ["2026-03", "2026-02-28T18:30:00.000Z", "2026-03-31T18:30:00.000Z"],
    ["2027-01", "2026-12-31T18:30:00.000Z", "2027-01-31T18:30:00.000Z"],
    ["2024-02", "2024-01-31T18:30:00.000Z", "2024-02-29T18:30:00.000Z"],
  ])("converts %s to a half-open UTC interval", (month, start, end) => {
    const bounds = getIstMonthBounds(month);
    expect(bounds.start.toISOString()).toBe(start);
    expect(bounds.end.toISOString()).toBe(end);
  });

  it(
    "attributes instants immediately before and at IST month boundaries",
    () => {
      expect(istMonthForInstant(new Date("2026-10-31T18:29:59.999Z")))
        .toBe("2026-10");
      expect(istMonthForInstant(new Date("2026-10-31T18:30:00.000Z")))
        .toBe("2026-11");
      expect(istMonthForInstant(new Date("2026-11-30T18:29:59.999Z")))
        .toBe("2026-11");
      expect(istMonthForInstant(new Date("2026-11-30T18:30:00.000Z")))
        .toBe("2026-12");
    }
  );

  it("rejects malformed reporting months", () => {
    expect(() => getIstMonthBounds("2026-13"))
      .toThrow(FinancialReportDataError);
  });
});

describe("financial report calculations", () => {
  it("reports deposit receipts and pending proofs separately from rent", () => {
    expect(calculateSecurityDepositTotals([
      depositAttempt({id: "verified-a", amountPaise: 5_000}),
      depositAttempt({
        id: "pending-a",
        status: "pending_verification",
        amountPaise: 2_500,
      }),
      depositAttempt({
        id: "rejected-a",
        status: "rejected",
        amountPaise: 1_000,
      }),
    ])).toEqual({
      verified: {amountPaise: 5_000, count: 1},
      pending: {amountPaise: 2_500, count: 1},
    });
  });

  it.each(["unknown", "paid"])(
    "rejects unsupported deposit attempt status %s",
    (status) => {
      expect(() => calculateSecurityDepositTotals([
        depositAttempt({status}),
      ])).toThrow(FinancialReportDataError);
    }
  );

  it("aggregates positive, zero, and negative expense amounts", () => {
    expect(calculateExpenseTotals([
      expense({id: "expense-positive", amount: 125}),
      expense({id: "expense-zero", amount: 0}),
      expense({id: "expense-credit", amount: -40}),
    ])).toEqual({
      "2026-11": {amountPaise: 85, count: 3},
    });
  });

  it.each([1.5, Number.MAX_SAFE_INTEGER + 1, Number.NaN])(
    "rejects malformed or unsafe expense amounts (%p)",
    (amount) => {
      expect(() => calculateExpenseTotals([
        expense({amount}),
      ])).toThrow(FinancialReportDataError);
    }
  );

  it(
    "counts finalized bills once using the effective total and excludes drafts",
    () => {
      expect(calculateBilledTotals([
        bill({
          id: "draft",
          status: "draft",
          total: 5_000,
        }),
        bill({
          id: "paid",
          status: "paid",
          total: 1_250,
          lateFineTotal: 250,
          adjustmentTotal: -50,
        }),
        bill({
          id: "due",
          total: 2_000,
        }),
      ])).toEqual({
        "2026-11": {amountPaise: 3_250, count: 2},
      }
      );
    });

  it(
    "attributes by submittedAt, separates pending, and excludes " +
      "rejected attempts",
    () => {
      const totals = calculatePaymentTotals([
        payment({
          id: "verified-november",
          submittedAt: new Date("2026-11-30T18:29:59.999Z"),
          reviewedAt: new Date("2026-12-02T00:00:00.000Z"),
        }),
        payment({
          id: "pending-november",
          status: "pending_verification",
          amountDue: 800,
          totalPaid: 800,
          submittedAt: new Date("2026-10-31T18:30:00.000Z"),
        }),
        payment({
          id: "rejected-november",
          status: "rejected",
          amountDue: 900,
          totalPaid: 900,
          submittedAt: new Date("2026-11-10T00:00:00.000Z"),
        }),
      ]);

      expect(totals["2026-11"]).toEqual({
        verified: {amountPaise: 1_000, count: 1},
        pending: {amountPaise: 800, count: 1},
      }
      );
      expect(totals["2026-12"]).toBeUndefined();
    });

  it("rejects two distinct verified payments for the same rent charge", () => {
    expect(() => calculatePaymentTotals([
      payment({id: "verified-1"}),
      payment({id: "verified-2"}),
    ])).toThrow(
      "Rent charge lease-2026-11 has multiple verified payment records."
    );
  });

  it(
    "allows verified payments for different rent charges and non-verified " +
      "attempts for one charge",
    () => {
      expect(calculatePaymentTotals([
        payment({id: "verified-a"}),
        payment({
          id: "verified-b",
          rentChargeId: "lease-2026-12",
          submittedAt: new Date("2026-12-15T00:00:00.000Z"),
        }),
        payment({id: "rejected", status: "rejected"}),
        payment({id: "pending", status: "pending_verification"}),
      ])).toMatchObject({
        "2026-11": {
          verified: {amountPaise: 1_000, count: 1},
          pending: {amountPaise: 1_000, count: 1},
        },
        "2026-12": {
          verified: {amountPaise: 1_000, count: 1},
          pending: {amountPaise: 0, count: 0},
        },
      });
    }
  );

  it("allows rejected attempts followed by one verified replacement", () => {
    expect(calculatePaymentTotals([
      payment({id: "rejected-1", status: "rejected"}),
      payment({id: "rejected-2", status: "rejected"}),
      payment({id: "verified-replacement"}),
    ])["2026-11"]).toEqual({
      verified: {amountPaise: 1_000, count: 1},
      pending: {amountPaise: 0, count: 0},
    });
  });

  it("excludes pending and rejected attempts and compares UTC dates", () => {
    const bills = [
      bill({id: "unpaid-with-attempts", total: 1_000, dueDate: "2026-11-09"}),
      bill({id: "due-today", total: 1_000, dueDate: "2026-11-10"}),
      bill({
        id: "paid-before-today",
        status: "paid",
        total: 500,
        dueDate: "2026-11-01",
      }),
    ];
    const paymentsByBillId = new Map([
      ["unpaid-with-attempts", [
        payment({
          id: "pending",
          rentChargeId: "unpaid-with-attempts",
          status: "pending_verification",
          amountDue: 1_000,
          totalPaid: 1_000,
        }),
        payment({
          id: "rejected",
          rentChargeId: "unpaid-with-attempts",
          status: "rejected",
          amountDue: 1_000,
          totalPaid: 1_000,
        }),
      ]],
      ["due-today", [
        payment({
          id: "paid-today",
          rentChargeId: "due-today",
          amountDue: 1_000,
          totalPaid: 1_000,
        }),
      ]],
      ["paid-before-today", [
        payment({
          id: "paid-before-today",
          rentChargeId: "paid-before-today",
          amountDue: 500,
          totalPaid: 500,
        }),
      ]],
    ]);

    expect(calculateBillBalanceTotals(
      bills,
      paymentsByBillId,
      "2026-11-10"
    )).toEqual({
      "2026-11": {
        outstanding: {amountPaise: 1_000, count: 1},
        overdue: {amountPaise: 1_000, count: 1},
      },
    });
  });

  it("uses verified historical payments against the current bill total", () => {
    expect(calculateBillBalanceTotals(
      [bill({total: 1_200, dueDate: "2026-11-09"})],
      new Map([["lease-2026-11", [
        payment({
          amountDue: 1_000,
          totalPaid: 1_000,
        }),
      ]]]),
      "2026-11-10"
    )).toEqual({
      "2026-11": {
        outstanding: {amountPaise: 200, count: 1},
        overdue: {amountPaise: 200, count: 1},
      },
    });
  });

  it(
    "rejects a payment whose recorded total differs from amountDue",
    () => {
      expect(() => calculateBillBalanceTotals(
        [bill({total: 1_000})],
        new Map([["lease-2026-11", [
          payment({
            amountDue: 1_000,
            totalPaid: 500,
          }),
        ]]]),
        "2026-11-10"
      )).toThrow(FinancialReportDataError);
    }
  );

  it(
    "anchors new, legacy-corrected, and archived expenses in their original " +
      "month",
    () => {
      const totals = calculateExpenseTotals([
        expense({
          id: "new-corrected",
          amount: 1_100,
          date: "2027-01-05",
          status: "archived",
          version: 3,
          auditEvents: [
            {
              id: "creation",
              eventType: "creation",
              version: 0,
              afterDate: "2026-11-03",
            },
            {
              id: "correction-1",
              eventType: "correction",
              version: 1,
              beforeDate: "2026-11-03",
              afterDate: "2026-12-03",
            },
            {
              id: "correction-2",
              eventType: "correction",
              version: 2,
              beforeDate: "2026-12-03",
              afterDate: "2027-01-05",
            },
            {
              id: "archive",
              eventType: "archive",
              version: 3,
              beforeDate: "2027-01-05",
              afterDate: "2027-01-05",
            },
          ],
        }),
        expense({
          id: "legacy-corrected",
          amount: 2_000,
          date: "2027-01-10",
          version: 2,
          auditEvents: [
            {
              id: "legacy-correction-1",
              eventType: "correction",
              version: 1,
              beforeDate: "2026-11-08",
              afterDate: "2026-12-08",
            },
            {
              id: "legacy-correction-2",
              eventType: "correction",
              version: 2,
              beforeDate: "2026-12-08",
              afterDate: "2027-01-10",
            },
          ],
        }),
        expense({
          id: "legacy-baseline",
          amount: 300,
          date: "2026-11-20",
        }),
      ]);

      expect(totals).toEqual({
        "2026-11": {amountPaise: 3_400, count: 3},
      }
      );
    });

  it("accepts a legacy baseline without version or audit history", () => {
    expect(calculateExpenseTotals([
      expense({version: undefined, date: "2026-09-10"}),
    ])).toEqual({
      "2026-09": {amountPaise: 1_000, count: 1},
    });
  });

  it(
    "keeps creation and first-correction anchors stable across long histories",
    () => {
      const newHistory: ReportExpense["auditEvents"][number][] = [{
        id: "new-creation",
        eventType: "creation",
        version: 0,
        afterDate: "2026-11-03",
      }];
      let newCurrentDate = "2026-11-03";
      for (let version = 1; version <= 150; version += 1) {
        const isFirstCorrection = version === 50;
        const isLaterCorrection = version === 100;
        const nextDate = isFirstCorrection ?
          "2027-01-03" : isLaterCorrection ?
            "2027-02-03" : newCurrentDate;
        newHistory.push({
          id: `new-event-${version}`,
          eventType: isFirstCorrection || isLaterCorrection ?
            "correction" : version % 2 === 0 ? "unarchive" : "archive",
          version,
          beforeDate: newCurrentDate,
          afterDate: nextDate,
        });
        newCurrentDate = nextDate;
      }

      const legacyHistory: ReportExpense["auditEvents"][number][] = [];
      let legacyCurrentDate = "2026-09-10";
      for (let version = 1; version <= 150; version += 1) {
        const isFirstCorrection = version === 101;
        const isLaterCorrection = version === 125;
        const nextDate = isFirstCorrection ?
          "2026-10-10" : isLaterCorrection ?
            "2027-01-10" : legacyCurrentDate;
        legacyHistory.push({
          id: `legacy-event-${version}`,
          eventType: isFirstCorrection || isLaterCorrection ?
            "correction" : version % 2 === 0 ? "unarchive" : "archive",
          version,
          beforeDate: legacyCurrentDate,
          afterDate: nextDate,
        });
        legacyCurrentDate = nextDate;
      }

      expect(calculateExpenseTotals([
        expense({
          id: "long-new",
          amount: 700,
          date: newCurrentDate,
          status: "archived",
          version: 150,
          auditEvents: newHistory.reverse(),
        }),
        expense({
          id: "long-legacy",
          amount: 900,
          date: legacyCurrentDate,
          status: "archived",
          version: 150,
          auditEvents: legacyHistory.reverse(),
        }),
      ])).toEqual({
        "2026-09": {amountPaise: 900, count: 1},
        "2026-11": {amountPaise: 700, count: 1},
      });
    }
  );

  it("fails for audit-version gaps and missing mutation history", () => {
    expect(() => calculateExpenseTotals([
      expense({
        version: 2,
        auditEvents: [
          {
            id: "creation",
            eventType: "creation",
            version: 0,
            afterDate: "2026-11-15",
          },
          {
            id: "correction-2",
            eventType: "correction",
            version: 2,
            beforeDate: "2026-11-15",
            afterDate: "2026-11-16",
          },
        ],
      }),
    ])).toThrow("Expense expense-1 has missing audit versions.");
    expect(() => calculateExpenseTotals([
      expense({version: 2}),
    ])).toThrow("Expense expense-1 is missing audit events.");
    expect(() => calculateExpenseTotals([
      expense({version: 0}),
    ])).toThrow("Expense expense-1 is missing audit events.");
  });

  it(
    "deduplicates repeated documents and rejects conflicting duplicate data",
    () => {
      const repeatedExpense = expense();
      expect(calculateExpenseTotals([repeatedExpense, repeatedExpense]))
        .toEqual({"2026-11": {amountPaise: 1_000, count: 1}});
      expect(() => calculateExpenseTotals([
        repeatedExpense,
        {...repeatedExpense, amount: 1_001},
      ])).toThrow(FinancialReportDataError);
    }
  );

  it("fails explicitly for malformed historical records", () => {
    expect(() => calculateBilledTotals([
      bill({status: "unknown"}),
    ])).toThrow(FinancialReportDataError);
    expect(() => calculateExpenseTotals([
      expense({
        auditEvents: [{
          id: "bad-version",
          eventType: "correction",
          version: 0,
          beforeDate: "2026-11-15",
          afterDate: "2026-11-16",
        }],
      }),
    ])).toThrow(FinancialReportDataError);
  });
});
