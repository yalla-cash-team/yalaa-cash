import { BadRequestException, Injectable } from "@nestjs/common";
import { buildXlsx, XlsxCell, XlsxSheet } from "../common/xlsx";
import { DateRange, FinanceService, REPORT_TIME_ZONE } from "./finance.service";

export const REPORT_KINDS = ["daily", "weekly", "stores", "monthly", "settlements", "transactions", "alerts"] as const;
export type ReportKind = (typeof REPORT_KINDS)[number];

const TOTAL_HEADERS = [
  "عدد العمليات",
  "المبيعات (ل.س)",
  "إجمالي العمولة (ل.س)",
  "مكافآت الزبائن (ل.س)",
  "دخل المنصة (ل.س)",
  "النقاط الممنوحة",
  "عمولة مسددة (ل.س)",
  "عمولة غير مسددة (ل.س)",
];

type Totals = {
  transactionCount: number;
  salesSyp: number;
  commissionSyp: number;
  customerRewardsSyp: number;
  platformIncomeSyp: number;
  pointsIssued: number;
  settledCommissionSyp: number;
  outstandingCommissionSyp: number;
};

const totalCells = (t: Totals): XlsxCell[] => [
  t.transactionCount,
  t.salesSyp,
  t.commissionSyp,
  t.customerRewardsSyp,
  t.platformIncomeSyp,
  t.pointsIssued,
  t.settledCommissionSyp,
  t.outstandingCommissionSyp,
];

/** Local Damascus date-time text for spreadsheets. */
export function localDateTime(d: Date | null | undefined): string {
  if (!d) return "";
  return new Intl.DateTimeFormat("en-GB", {
    timeZone: REPORT_TIME_ZONE,
    year: "numeric",
    month: "2-digit",
    day: "2-digit",
    hour: "2-digit",
    minute: "2-digit",
    hour12: false,
  }).format(d);
}

/** Admin XLSX reports, built from the same stored figures as the screens. */
@Injectable()
export class ReportExportService {
  constructor(private readonly finance: FinanceService) {}

  async build(kind: ReportKind, range: DateRange): Promise<{ fileName: string; data: Buffer }> {
    const sheets = await this.sheets(kind, range);
    const stamp = new Date().toISOString().slice(0, 10);
    return { fileName: `yalla-cash-${kind}-${stamp}.xlsx`, data: buildXlsx(sheets) };
  }

  private async sheets(kind: ReportKind, range: DateRange): Promise<XlsxSheet[]> {
    const note = [`المنطقة الزمنية: ${REPORT_TIME_ZONE}`, `من: ${localDateTime(range.from) || "البداية"}`, `إلى: ${localDateTime(range.to) || "الآن"}`];
    switch (kind) {
      case "daily":
      case "weekly": {
        if (!range.from || !range.to) throw new BadRequestException("from and to are required.");
        const series = await this.finance.timeseries(kind === "daily" ? "day" : "week", range);
        const summary = await this.finance.summary(range);
        return [
          {
            name: kind === "daily" ? "تقرير يومي" : "تقرير أسبوعي",
            rows: [[kind === "daily" ? "اليوم" : "بداية الأسبوع", ...TOTAL_HEADERS], ...series.items.map((i) => [i.date, ...totalCells(i)])],
          },
          {
            name: "الملخص",
            rows: [["البند", "القيمة"], ...summaryRows(summary), ...note.map((n) => [n, ""])],
          },
        ];
      }
      case "stores": {
        const stores = await this.finance.stores(range);
        return [
          {
            name: "ترتيب المحلات",
            rows: [
              ["الترتيب", "المحل", "نشط", ...TOTAL_HEADERS, "مستحق غير مسدد حتى الآن (ل.س)"],
              ...stores.items.map((s) => [s.rank, s.storeName, s.isActive ? "نعم" : "لا", ...totalCells(s), s.outstandingReceivableSyp]),
            ],
          },
        ];
      }
      case "monthly": {
        const monthly = await this.finance.monthly(12);
        const header: XlsxCell[] = ["المحل"];
        for (const m of monthly.months) header.push(`${m} مبيعات`, `${m} دخل المنصة`, `${m} عمليات`);
        return [
          {
            name: "مقارنة شهرية",
            rows: [
              header,
              ...monthly.items.map((s) => [
                s.storeName,
                ...monthly.months.flatMap((m) => {
                  const t = s.months[m];
                  return [t?.salesSyp ?? 0, t?.platformIncomeSyp ?? 0, t?.transactionCount ?? 0];
                }),
              ]),
            ],
          },
        ];
      }
      case "settlements": {
        const settled = await this.finance.settlements("SETTLED", range, 1, 10_000);
        return [
          {
            name: "التسويات المكتملة",
            rows: [
              ["المحل", "النوع", "من", "إلى", "العمليات", "المبيعات (ل.س)", "العمولة (ل.س)", "تاريخ التسديد"],
              ...settled.items.map((s) => [
                s.storeName,
                s.kind === "MONTHLY" ? "شهرية" : "دورة",
                localDateTime(new Date(s.periodStart)),
                localDateTime(new Date(s.periodEnd)),
                s.transactionCount,
                s.salesSyp,
                s.commissionSyp,
                localDateTime(s.settledAt ? new Date(s.settledAt) : null),
              ]),
            ],
          },
          {
            name: "المستحقات غير المسددة",
            rows: [["المحل", "عمولة غير مسددة (ل.س)"], ...settled.outstandingByStore.map((s) => [s.storeName, s.outstandingReceivableSyp])],
          },
        ];
      }
      case "transactions": {
        const rows = await this.finance.transactions(range);
        return [
          {
            name: "العمليات",
            rows: [
              ["التاريخ", "المحل", "الزبون", "حساب المحل", "المبلغ (ل.س)", "نسبة العمولة %", "العمولة (ل.س)", "مكافأة الزبون (ل.س)", "دخل المنصة (ل.س)", "النقاط", "رقم العملية"],
              ...rows.map((t) => [
                localDateTime(t.createdAt),
                t.store.name,
                t.customer.name,
                t.merchantAccount.displayLabel || t.merchantAccount.user.email || "",
                Number(t.amountSyp),
                Number(t.commissionRateSnapshot),
                Number(t.commissionAmountSyp),
                Number(t.customerShareSyp),
                Number(t.platformRevenueSyp),
                Number(t.customerPointsEarned),
                t.id,
              ]),
            ],
          },
        ];
      }
      case "alerts": {
        const alerts = await this.finance.alerts({ pageSize: 100 });
        return [
          {
            name: "تنبيهات المراجعة",
            rows: [
              ["التاريخ", "النوع", "الحالة", "المحل", "الزبون", "التفاصيل"],
              ...alerts.items.map((a) => [localDateTime(new Date(a.detectedAt)), a.kind, a.status, a.storeName ?? "", a.customerName ?? "", JSON.stringify(a.details)]),
            ],
          },
        ];
      }
    }
  }
}

function summaryRows(s: Awaited<ReturnType<FinanceService["summary"]>>): XlsxCell[][] {
  return [
    ["عدد العمليات", s.transactionCount],
    ["المبيعات (ل.س)", s.salesSyp],
    ["إجمالي العمولة (ل.س)", s.commissionSyp],
    ["مكافآت الزبائن (ل.س)", s.customerRewardsSyp],
    ["دخل المنصة (ل.س)", s.platformIncomeSyp],
    ["عمولة الفترة المسددة (ل.س)", s.settledCommissionSyp],
    ["عمولة الفترة غير المسددة (ل.س)", s.outstandingCommissionSyp],
    ["تسويات أُنجزت في الفترة", s.settlementsCompletedInRange.count],
    ["عمولة التسويات المنجزة (ل.س)", s.settlementsCompletedInRange.commissionSyp],
    ["إجمالي المستحق غير المسدد حتى الآن (ل.س)", s.outstandingReceivableSyp],
  ];
}
