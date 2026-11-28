from sqlalchemy import text


def reference(alias):
    return f"""jsonb_build_object('id', {alias}.id, 'name', {alias}.name,
        'icon', {alias}.icon, 'color', {alias}.color, 'is_active', {alias}.is_active)"""


def period_records(table, date_column):
    return f"""{table} f WHERE f.user_id = :owner AND f.deleted_at IS NULL
               AND f.{date_column} >= :start AND f.{date_column} < :end"""


def activity_sql(kind=None, *, date_from=False, date_to=False, wallet=False, search=False, window):
    def filters(date_column, wallet_predicate, search_columns):
        clauses = []
        if date_from:
            clauses.append(f"f.{date_column} >= :date_from")
        if date_to:
            clauses.append(f"f.{date_column} <= :date_to")
        if wallet:
            clauses.append(wallet_predicate)
        if search:
            clauses.append("(" + " OR ".join(f"{column} ILIKE :search ESCAPE '!'" for column in search_columns) + ")")
        return "".join(f" AND {clause}" for clause in clauses)

    branches = []
    for label, table, date_column in (("INCOME", "incomes", "income_date"), ("EXPENSE", "expenses", "expense_date")):
        if kind not in (None, label):
            continue
        predicates = filters(date_column, "f.wallet_id = :wallet", ("f.title", "f.note", "w.name", "c.name"))
        branches.append(f"""SELECT f.id, '{label}'::text AS type, f.title, CAST(f.amount AS text) AS amount,
            f.currency, f.{date_column} AS transaction_date, f.created_at, {reference("c")} AS category,
            {reference("w")} AS wallet, NULL::jsonb AS source_wallet, NULL::jsonb AS destination_wallet,
            f.note, NULL::uuid AS reversal_of_id, NULL::uuid AS reversal_id, NULL::text AS status
            FROM {table} f
            JOIN wallets w ON w.user_id = f.user_id AND w.id = f.wallet_id
            JOIN categories c ON c.user_id = f.user_id AND c.id = f.category_id
            WHERE f.user_id = :owner AND f.deleted_at IS NULL{predicates}""")
    if kind not in ("INCOME", "EXPENSE"):
        title = "CASE WHEN f.reversal_of_id IS NULL THEN 'Wallet transfer' ELSE 'Transfer reversal' END"
        predicates = filters("transfer_date", "(f.source_wallet_id = :wallet OR f.destination_wallet_id = :wallet)",
                             (f"({title})", "f.note", "src.name", "dst.name"))
        if kind == "TRANSFER":
            predicates += " AND f.reversal_of_id IS NULL"
        if kind == "TRANSFER_REVERSAL":
            predicates += " AND f.reversal_of_id IS NOT NULL"
        branches.append(f"""SELECT f.id, CASE WHEN f.reversal_of_id IS NULL THEN 'TRANSFER' ELSE 'TRANSFER_REVERSAL' END AS type,
            {title} AS title, CAST(f.amount AS text) AS amount, f.currency, f.transfer_date AS transaction_date,
            f.created_at, NULL::jsonb AS category, NULL::jsonb AS wallet,
            {reference("src")} AS source_wallet, {reference("dst")} AS destination_wallet,
            f.note, f.reversal_of_id, r.id AS reversal_id,
            CASE WHEN f.reversal_of_id IS NOT NULL THEN 'reversal' WHEN r.id IS NOT NULL THEN 'reversed'
                ELSE 'original' END AS status
            FROM wallet_transfers f
            JOIN wallets src ON src.user_id = f.user_id AND src.id = f.source_wallet_id
            JOIN wallets dst ON dst.user_id = f.user_id AND dst.id = f.destination_wallet_id
            LEFT JOIN wallet_transfers r ON r.user_id = f.user_id AND r.reversal_of_id = f.id
            WHERE f.user_id = :owner{predicates}""")
    # No branch can contribute more than the requested global window.
    return " UNION ALL ".join(f"({branch} ORDER BY {ORDER} LIMIT {window})" for branch in branches)


ORDER = "transaction_date DESC, created_at DESC, type, id DESC"

OVERVIEW = text(f"""
    WITH active_wallets AS (
        SELECT * FROM wallets WHERE user_id = :owner AND is_active
    ), income AS (
        SELECT coalesce(sum(f.amount), 0) AS total, count(*) AS records FROM {period_records("incomes", "income_date")}
    ), expense AS (
        SELECT coalesce(sum(f.amount), 0) AS total, count(*) AS records FROM {period_records("expenses", "expense_date")}
    )
    SELECT statement_timestamp() AS snapshot_at, income.total AS monthly_income,
        expense.total AS monthly_expenses, income.total - expense.total AS net_cash_flow,
        income.records AS income_count, expense.records AS expense_count,
        (SELECT coalesce(sum(current_balance), 0) FROM active_wallets) AS current_total_balance,
        (SELECT coalesce(sum(reserved_balance), 0) FROM active_wallets) AS reserved_balance,
        (SELECT coalesce(sum(current_balance - reserved_balance), 0) FROM active_wallets) AS available_balance,
        (SELECT count(*) FROM active_wallets) AS active_wallet_count,
        ARRAY(SELECT jsonb_build_object('type', type, 'balance', CAST(sum(current_balance) AS text))
              FROM active_wallets GROUP BY type ORDER BY type) AS wallet_breakdown,
        ARRAY(SELECT {reference("w")} || jsonb_build_object('type', w.type, 'balance', CAST(w.current_balance AS text))
              FROM active_wallets w ORDER BY w.normalized_name, w.id LIMIT 5) AS wallets,
        ARRAY(SELECT to_jsonb(recent) FROM ({activity_sql(window=5)} ORDER BY {ORDER} LIMIT 5) recent
              ORDER BY {ORDER}) AS recent_transactions
    FROM income CROSS JOIN expense
""")

CASH_FLOW = text(f"""
    WITH months AS (
        SELECT CAST(month AS date) AS month FROM generate_series(
            CAST(:start AS date), CAST(:last AS date), interval '1 month') AS month
    ), income AS (
        SELECT CAST(date_trunc('month', f.income_date) AS date) AS month, sum(f.amount) AS total
        FROM {period_records("incomes", "income_date")} GROUP BY 1
    ), expense AS (
        SELECT CAST(date_trunc('month', f.expense_date) AS date) AS month, sum(f.amount) AS total
        FROM {period_records("expenses", "expense_date")} GROUP BY 1
    )
    SELECT to_char(m.month, 'YYYY-MM') AS month, coalesce(i.total, 0) AS income,
        coalesce(e.total, 0) AS expenses, coalesce(i.total, 0) - coalesce(e.total, 0) AS net_cash_flow
    FROM months m LEFT JOIN income i USING (month) LEFT JOIN expense e USING (month) ORDER BY m.month
""")

BREAKDOWN = text("""
    WITH totals AS (
        SELECT f.category_id, sum(f.amount) AS amount, count(*) AS count FROM expenses f
        WHERE f.user_id = :owner AND f.deleted_at IS NULL AND f.expense_date >= :start AND f.expense_date < :end
        GROUP BY f.category_id
    )
    SELECT c.id, c.name, c.icon, c.color, c.is_active, t.amount, t.count,
        sum(t.amount) OVER () AS total_expenses
    FROM totals t JOIN categories c ON c.id = t.category_id AND c.user_id = :owner
    ORDER BY t.amount DESC, c.normalized_name, c.id
""")


def transactions(db, owner, *, kind=None, date_from=None, date_to=None, wallet=None,
                 search=None, limit=50, offset=0):
    query = activity_sql(kind, date_from=date_from is not None, date_to=date_to is not None,
                         wallet=wallet is not None, search=bool(search), window=":window")
    escaped = search.replace("!", "!!").replace("%", "!%").replace("_", "!_") if search else ""
    return db.execute(text(f"SELECT * FROM ({query}) activity ORDER BY {ORDER} LIMIT :limit OFFSET :offset"), {
        "owner": owner, "date_from": date_from, "date_to": date_to, "wallet": wallet,
        "search": f"%{escaped}%", "limit": limit + 1, "offset": offset, "window": offset + limit + 1,
    }).mappings().all()
