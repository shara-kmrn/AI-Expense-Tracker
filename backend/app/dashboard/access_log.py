import logging


class DashboardAccessFilter(logging.Filter):
    def filter(self, record: logging.LogRecord) -> bool:
        args = record.args
        if isinstance(args, tuple) and len(args) == 5 and isinstance(args[2], str):
            path, _, _ = args[2].partition("?")
            private_queries = (
                "/api/v1/dashboard", "/api/v1/bills", "/api/v1/analytics",
                "/api/v1/reports", "/api/v1/notifications", "/api/v1/settings",
            )
            if any(path == prefix or path.startswith(f"{prefix}/") for prefix in private_queries):
                record.args = (*args[:2], path, *args[3:])
        return True


dashboard_access_filter = DashboardAccessFilter()
