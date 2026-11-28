from calendar import monthrange
from datetime import date, timedelta


def next_date(anchor: date, current: date, frequency: str) -> date | None:
    try:
        if frequency == "DAILY":
            return current + timedelta(days=1)
        if frequency == "WEEKLY":
            return current + timedelta(days=7)
        if frequency == "YEARLY":
            year, month = current.year + 1, anchor.month
        else:
            year, offset = divmod(current.year * 12 + current.month, 12)
            month = offset + 1
        return date(year, month, min(anchor.day, monthrange(year, month)[1]))
    except (ValueError, OverflowError):
        return None
