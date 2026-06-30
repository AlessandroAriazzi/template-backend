from datetime import date, datetime


def format_date_iso(d: date) -> str:
    return d.isoformat()


def format_datetime_iso(dt: datetime) -> str:
    return dt.isoformat()


def truncate_string(s: str, max_length: int = 100) -> str:
    return s if len(s) <= max_length else s[:max_length] + "..."
