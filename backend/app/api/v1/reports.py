import csv
import re
import unicodedata
from collections import defaultdict
from datetime import UTC, date
from decimal import Decimal, localcontext
from html import escape
from io import BytesIO, StringIO
from threading import BoundedSemaphore
from uuid import UUID

from fastapi import APIRouter, Response
from reportlab.lib import colors
from reportlab.lib.pagesizes import A4
from reportlab.lib.styles import getSampleStyleSheet
from reportlab.platypus import LongTable, Paragraph, SimpleDocTemplate, Spacer
from sqlalchemy import text

from app.api.v1.analytics import DAY, CashKind, amounts, cash_records, date_window, validate_filters
from app.api.v1.auth import PrivateRoute
from app.auth.dependencies import Database
from app.auth.errors import AuthError
from app.preferences import Owner

router = APIRouter(prefix="/reports", tags=["reports"], route_class=PrivateRoute)
ROW_LIMITS = {"pdf": 500, "csv": 5000}
MAX_BYTES = 8 * 1024 * 1024
SLOTS = BoundedSemaphore(2)
UNSUPPORTED_PDF_TEXT = re.compile(r"[^\x20-\x7e\r\n\t\xa0-\xff€‚ƒ„…†‡ˆ‰Š‹ŒŽ‘’“”•–—˜™š›œžŸ]+")


def spreadsheet_text(value):
    value = value or ""
    normalized = unicodedata.normalize("NFKC", value)
    offset = 0
    while offset < len(normalized) and (
        normalized[offset].isspace() or unicodedata.category(normalized[offset]) in {"Cc", "Cf"}
    ):
        offset += 1
    if normalized[offset:offset + 1] in ("=", "+", "-", "@") or normalized.startswith(("\t", "\r", "\n")):
        return "'" + value
    return value


def report_rows(db, owner, start, end, wallet, category, kind, limit):
    db.execute(text("SET LOCAL statement_timeout = '8s'"))
    validate_filters(db, owner, wallet, category, kind)
    source = cash_records(wallet, category, kind, details=True)
    rows = db.execute(text(f"""
        WITH records AS (
            SELECT * FROM ({source}) source
            ORDER BY business_date DESC, created_at DESC, kind, id DESC LIMIT :window
        )
        SELECT r.business_date, r.kind, r.title, c.name AS category, w.name AS wallet,
               r.amount, r.note, statement_timestamp() AS snapshot_at
        FROM (SELECT 1) AS snapshot LEFT JOIN records r ON true
        LEFT JOIN categories c ON c.user_id = :owner AND c.id = r.category_id
        LEFT JOIN wallets w ON w.user_id = :owner AND w.id = r.wallet_id
        ORDER BY r.business_date DESC, r.created_at DESC, r.kind, r.id DESC
    """), {"owner": owner, "start": start, "end": end, "wallet": wallet, "category": category,
           "window": limit + 1}).mappings().all()
    if len(rows) > limit:
        raise AuthError(422, f"Export exceeds {limit} rows. Narrow the date range or filters.")
    return (rows if rows[0].kind else [], rows[0].snapshot_at.astimezone(UTC))


def render_csv(rows):
    output = StringIO(newline="")
    writer = csv.writer(output)
    writer.writerow(("Transaction date", "Transaction type", "Title", "Category", "Wallet", "Amount", "Currency", "Note"))
    for row in rows:
        writer.writerow((
            row.business_date.isoformat(), row.kind, spreadsheet_text(row.title),
            spreadsheet_text(row.category), spreadsheet_text(row.wallet),
            f"{row.amount:.2f}", "LKR", spreadsheet_text(row.note),
        ))
    return output.getvalue().encode("utf-8-sig")


def render_pdf(rows, start, end, snapshot):
    styles = getSampleStyleSheet()
    gold = colors.HexColor("#775D23")
    styles["Title"].textColor = gold
    styles["BodyText"].fontSize = 9
    styles["BodyText"].leading = 13

    def para(value, style="BodyText"):
        display = UNSUPPORTED_PDF_TEXT.sub("[unsupported text]", str(value))
        return Paragraph(escape(display).replace("\n", "<br/>"), styles[style])

    def table(data, widths):
        return LongTable(data, colWidths=widths, repeatRows=1, splitInRow=1, style=[
            ("BACKGROUND", (0, 0), (-1, 0), colors.HexColor("#EFE6CF")),
            ("VALIGN", (0, 0), (-1, -1), "TOP"),
            ("ROWBACKGROUNDS", (0, 1), (-1, -1), (colors.white, colors.HexColor("#F8F7F4"))),
            ("BOTTOMPADDING", (0, 0), (-1, -1), 6),
        ])

    totals = defaultdict(Decimal)
    categories = defaultdict(Decimal)
    with localcontext() as ctx:
        ctx.prec = 64
        for row in rows:
            totals[row.kind] += row.amount
            categories[row.kind, row.category] += row.amount
        summary = amounts(totals["INCOME"], totals["EXPENSE"])
    flow = [
        para("AI Expense Tracker", "Heading2"),
        para("Financial summary", "Title"),
        para(f"{start.isoformat()} to {end.isoformat()} | LKR | Generated {snapshot.isoformat()}"),
        Spacer(1, 12),
        para(f"Income: LKR {summary['income']}"),
        para(f"Expenses: LKR {summary['expenses']}"),
        para(f"Net cash flow: LKR {summary['net_cash_flow']}"),
        para("Cash flow includes recorded income and expenses. Transfers and savings reservations are excluded."),
        para("For original text where the PDF shows [unsupported text], use the CSV export."),
    ]
    if not rows:
        flow.append(para("No transactions matched this report.", "Heading3"))
    else:
        flow.append(para("Category totals", "Heading2"))
        flow.append(table(
            [[para("Type"), para("Category"), para("Amount (LKR)")]]
            + [[para(kind), para(name), para(f"{amount:.2f}")]
               for (kind, name), amount in sorted(categories.items())],
            [80, 250, 120],
        ))
        flow.append(para("Transactions", "Heading2"))
        flow.append(table(
            [[para(cell) for cell in ("Date", "Type", "Transaction and note", "Category / Wallet", "Amount (LKR)")]]
            + [[para(row.business_date), para(row.kind), para(f"{row.title}\n{row.note}" if row.note else row.title),
                para(f"{row.category}\n{row.wallet}"), para(f"{row.amount:.2f}")] for row in rows],
            [64, 58, 120, 100, 108],
        ))

    def footer(canvas, doc):
        canvas.setFillColor(gold)
        canvas.setFont("Helvetica", 8)
        canvas.drawRightString(A4[0] - 48, 35, f"Page {doc.page}")

    output = BytesIO()
    SimpleDocTemplate(output, pagesize=A4, leftMargin=48, rightMargin=48).build(
        flow, onFirstPage=footer, onLaterPages=footer,
    )
    return output.getvalue()


def export(db, owner, start, end, wallet, category, kind, format_name):
    period = date_window("custom", start, end)
    if not SLOTS.acquire(blocking=False):
        raise AuthError(503, "Reports are busy. Try again shortly.")
    try:
        rows, snapshot = report_rows(db, owner, period.start, period.end, wallet, category, kind,
                                     ROW_LIMITS[format_name])
        db.rollback()
        try:
            result = (
                render_pdf(rows, period.start, period.end - DAY, snapshot)
                if format_name == "pdf" else render_csv(rows)
            )
        except Exception:
            # Renderer diagnostics can include transaction titles and notes.
            raise AuthError(503, "Report generation is unavailable.") from None
        if len(result) > MAX_BYTES:
            raise AuthError(422, "Export exceeds the file size limit. Narrow the date range or filters.")
        filename = f"expense-tracker-{start.isoformat()}-{end.isoformat()}.{format_name}"
        return Response(
            result, media_type="application/pdf" if format_name == "pdf" else "text/csv; charset=utf-8",
            headers={"Content-Disposition": f'attachment; filename="{filename}"',
                     "X-Content-Type-Options": "nosniff"},
        )
    finally:
        SLOTS.release()


@router.get("/financial-summary/pdf", response_class=Response)
def download_pdf(owner: Owner, db: Database, start_date: date, end_date: date,
                 wallet_id: UUID | None = None, category_id: UUID | None = None,
                 transaction_type: CashKind | None = None):
    return export(db, owner.id, start_date, end_date, wallet_id, category_id, transaction_type, "pdf")


@router.get("/transactions/csv", response_class=Response)
def download_csv(owner: Owner, db: Database, start_date: date, end_date: date,
                 wallet_id: UUID | None = None, category_id: UUID | None = None,
                 transaction_type: CashKind | None = None):
    return export(db, owner.id, start_date, end_date, wallet_id, category_id, transaction_type, "csv")
