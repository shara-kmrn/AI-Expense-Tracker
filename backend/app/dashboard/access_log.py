import logging


class DashboardAccessFilter(logging.Filter):
    def filter(self, record: logging.LogRecord) -> bool:
        args = record.args
        if isinstance(args, tuple) and len(args) == 5 and isinstance(args[2], str):
            path, _, _ = args[2].partition("?")
            if "/api/v1/dashboard/" in path:
                record.args = (*args[:2], path, *args[3:])
        return True


dashboard_access_filter = DashboardAccessFilter()
