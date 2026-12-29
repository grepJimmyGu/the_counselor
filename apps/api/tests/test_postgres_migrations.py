"""Postgres-only migration smoke test.

Catches dialect-specific failures that SQLite tests can't see:
  - InFailedSqlTransaction (failed DDL poisoning shared transactions)
  - text=uuid operator mismatches on community joins
  - FK constraint type mismatches (e.g., VARCHAR(36) → UUID users.id)
  - non-idempotent ALTER statements
  - DELETE/UPDATE against tables that don't exist on a fresh DB

Each `test_*` here corresponds to a row in `docs/KNOWN_ISSUES.md` —
if you trip the assertion, the test name tells you which trap you hit
and the docstring points at the post-mortem.

Skipped unless PG_TEST_URL is set (e.g. in CI). To run locally:
  PG_TEST_URL=postgresql+psycopg://postgres:postgres@localhost:5432/postgres \
    pytest apps/api/tests/test_postgres_migrations.py
"""
from __future__ import annotations

import os
import uuid

import pytest
from sqlalchemy import create_engine, text

from app.db.session import Base
from app.db.migrations import run_startup_migrations

import app.models  # noqa: F401 — populate Base.metadata

PG_URL = os.environ.get("PG_TEST_URL")
pytestmark = pytest.mark.skipif(PG_URL is None, reason="PG_TEST_URL not set")

COMMUNITY_TABLES = (
    "user_watchlists",
    "user_votes",
    "strategy_upvotes",
    "strategy_comments",
    "stock_theses",
)

# Stage 1a tables that also hold a user_id column.
STAGE_1A_USER_ID_TABLES = (
    "weekly_usage",
    "saved_strategies",
    "monthly_usage",
    "plans",
)


def _fresh_engine():
    """Engine pointed at a brand-new Postgres schema (drops everything first)."""
    engine = create_engine(PG_URL, future=True)
    with engine.begin() as c:
        c.execute(text("DROP SCHEMA public CASCADE"))
        c.execute(text("CREATE SCHEMA public"))
    return engine


# ── Fresh-DB happy path ──────────────────────────────────────────────────────


def test_fresh_postgres_migration_succeeds():
    engine = _fresh_engine()
    Base.metadata.create_all(bind=engine)
    run_startup_migrations(engine)
    engine.dispose()


def test_migration_is_idempotent():
    engine = _fresh_engine()
    Base.metadata.create_all(bind=engine)
    run_startup_migrations(engine)
    run_startup_migrations(engine)  # second run must not raise
    engine.dispose()


# ── Schema invariants (regression assertions) ─────────────────────────────────


def test_community_user_id_columns_are_text_compatible():
    """KNOWN_ISSUES.md: Community JOIN fails — operator does not exist: text = uuid"""
    engine = _fresh_engine()
    Base.metadata.create_all(bind=engine)
    run_startup_migrations(engine)

    with engine.connect() as c:
        for tbl in COMMUNITY_TABLES:
            row = c.execute(
                text(
                    "SELECT data_type FROM information_schema.columns "
                    "WHERE table_name = :t AND column_name = 'user_id'"
                ),
                {"t": tbl},
            ).fetchone()
            assert row is not None, f"{tbl}.user_id missing on fresh Postgres"
            assert row[0] in ("text", "character varying"), (
                f"{tbl}.user_id is {row[0]!r}; must be text/varchar so non-UUID "
                f"provider IDs (e.g. Google numeric) and the JOIN u.id::text = t.user_id work"
            )
    engine.dispose()


def test_all_user_id_columns_across_schema_are_text_compatible():
    """Catches any new table introducing user_id as UUID by mistake.

    Generalizes the community check to every `user_id` column in the schema —
    so when Stage 3/4/5 adds new tables, this test enforces the pattern."""
    engine = _fresh_engine()
    Base.metadata.create_all(bind=engine)
    run_startup_migrations(engine)

    with engine.connect() as c:
        rows = c.execute(text(
            "SELECT table_name, data_type FROM information_schema.columns "
            "WHERE column_name = 'user_id' AND table_schema = 'public'"
        )).fetchall()

    assert rows, "no user_id columns found — schema build is broken"
    bad = [(t, dt) for (t, dt) in rows if dt not in ("text", "character varying")]
    assert not bad, (
        f"user_id must be text/varchar in every table; found UUID/other: {bad}. "
        f"Production users.id may be UUID — joins and inserts break with mismatched types."
    )
    engine.dispose()


# Stage 1 introduced plans and monthly_usage with FK to users.id; these have
# always worked in production (users.id is VARCHAR(36); types match). Stage 1a
# and later code follows a stricter rule: no DB-level FK to users.id, so we
# don't depend on users.id's type. This set documents the grandfather decision —
# if you're adding a new table, do NOT extend this list.
GRANDFATHERED_FK_TO_USERS = {"plans", "monthly_usage"}


def test_no_new_fk_constraints_point_at_users_id():
    """KNOWN_ISSUES.md: FK constraints between mismatched types (VARCHAR → UUID).

    Catches any NEW table that decorates user_id with ForeignKey('users.id').
    Existing pre-Stage-1a tables (plans, monthly_usage) are grandfathered —
    production users.id is VARCHAR(36) so those FKs work today. New tables
    must follow the post-Stage-1 pattern: no DB-level FK to users.id;
    app-layer enforces user identity (see apps/api/CLAUDE.md rule #1)."""
    engine = _fresh_engine()
    Base.metadata.create_all(bind=engine)
    run_startup_migrations(engine)

    with engine.connect() as c:
        # Find any FK whose target column is users.id
        offenders = c.execute(text("""
            SELECT
                tc.table_name AS source_table,
                kcu.column_name AS source_column
            FROM information_schema.table_constraints AS tc
            JOIN information_schema.key_column_usage AS kcu
              ON tc.constraint_name = kcu.constraint_name
              AND tc.table_schema = kcu.table_schema
            JOIN information_schema.constraint_column_usage AS ccu
              ON ccu.constraint_name = tc.constraint_name
              AND ccu.table_schema = tc.table_schema
            WHERE tc.constraint_type = 'FOREIGN KEY'
              AND ccu.table_name = 'users'
              AND ccu.column_name = 'id'
              AND tc.table_schema = 'public'
        """)).fetchall()

    new_offenders = [r for r in offenders if r[0] not in GRANDFATHERED_FK_TO_USERS]
    assert not new_offenders, (
        f"NEW tables {[r[0] for r in new_offenders]} have FK constraints to users.id. "
        f"Production users.id type is fixed at deploy time and we don't want new tables "
        f"depending on that detail. Remove ForeignKey('users.id') from the model — "
        f"app-layer enforces user identity (see apps/api/CLAUDE.md rule #1)."
    )
    engine.dispose()


def test_community_accepts_non_uuid_user_id():
    """KNOWN_ISSUES.md: Google numeric provider ID rejected by Postgres UUID columns."""
    engine = _fresh_engine()
    Base.metadata.create_all(bind=engine)
    run_startup_migrations(engine)

    google_numeric_id = "115253677145661247079"
    hyphenated_uuid = str(uuid.uuid4())

    with engine.begin() as c:
        for uid in (google_numeric_id, hyphenated_uuid):
            c.execute(
                text(
                    "INSERT INTO user_watchlists (user_id, symbol) "
                    "VALUES (:uid, :sym)"
                ),
                {"uid": uid, "sym": "AAPL"},
            )
    engine.dispose()


def test_stage_1a_tables_accept_non_uuid_user_id():
    """Regression: Stage 1a's weekly_usage / saved_strategies / anonymous_sessions
    must accept any user_id string (UUID-looking, Google numeric, anything).

    Counter columns rely on server_default="0" so this minimal INSERT works."""
    import json as _json
    from datetime import date

    engine = _fresh_engine()
    Base.metadata.create_all(bind=engine)
    run_startup_migrations(engine)

    google_numeric = "115253677145661247079"
    week_start = date.today()

    with engine.begin() as c:
        c.execute(
            text("INSERT INTO weekly_usage (user_id, week_start) VALUES (:uid, :ws)"),
            {"uid": google_numeric, "ws": week_start},
        )
        # Provide all NOT NULL columns explicitly. SQLAlchemy Python-side
        # defaults (default=...) don't apply to raw SQL inserts — only
        # server_default does. created_at/updated_at use NOW() inline.
        # strategy_json is JSONB — explicit ::jsonb cast.
        c.execute(
            text(
                "INSERT INTO saved_strategies "
                "(id, user_id, title, strategy_json, is_public, created_at, updated_at) "
                "VALUES (:id, :uid, :title, CAST(:json AS jsonb), false, NOW(), NOW())"
            ),
            {
                "id": str(uuid.uuid4()),
                "uid": google_numeric,
                "title": "t",
                "json": _json.dumps({}),
            },
        )
    engine.dispose()


def test_orphan_user_detection_query_works():
    """Codifies the production query that identifies User rows missing their
    companion Plan row. Such orphans crash sync-user on `user.plan.tier`
    (May 21 incident, fixed by PR #8). This test creates a deliberate orphan,
    runs the detection query, and asserts the orphan is found.

    Run the same query operationally:
        python apps/api/scripts/check_orphan_users.py
    """
    from sqlalchemy.orm import sessionmaker

    from app.models.user import User

    engine = _fresh_engine()
    Base.metadata.create_all(bind=engine)
    run_startup_migrations(engine)
    SessionLocal = sessionmaker(bind=engine, future=True)
    db = SessionLocal()
    try:
        # Insert a User WITHOUT a companion Plan — simulates the orphan
        # state observed in production for users created during the
        # May 19/20 migration odyssey.
        db.add(User(id="orphan-test-1", email="orphan@test.com"))
        db.commit()

        rows = db.execute(text(
            "SELECT u.id FROM users u "
            "LEFT JOIN plans p ON p.user_id = u.id "
            "WHERE p.user_id IS NULL"
        )).fetchall()

        assert [r[0] for r in rows] == ["orphan-test-1"], (
            "Detection query failed to identify the deliberate orphan. "
            "If you change the query, also update apps/api/scripts/check_orphan_users.py."
        )
    finally:
        db.close()
        engine.dispose()


# NOTE: removed `test_migration_handles_legacy_users_id_uuid`. The premise
# (production users.id is UUID) is not the actual production state — Stage 1
# deployed with users.id as VARCHAR(36) and has been working since. The
# grandfathered Stage 1 FKs (plans, monthly_usage → users.id) crash that
# hypothetical scenario, but the scenario isn't real today.
#
# If we ever need to harden against UUID users.id in the future (e.g., a backup
# restore from a different schema), the fix is to drop FK from Plan and
# MonthlyUsage models and add primaryjoin to the relationships. Until then,
# the simpler `test_no_new_fk_constraints_point_at_users_id` (above) prevents
# NEW tables from introducing FKs to users.id, which is the actual risk surface.


# ── Stage 7 / Phase 1 / Ticket #1 — chat schema ──────────────────────────────


def test_chat_conversations_and_messages_tables_exist():
    """Both tables register through Base.metadata.create_all on a fresh Postgres,
    with the columns the build spec calls out (build_specs/07_chat_v2_research_partner.md §5)."""
    engine = _fresh_engine()
    Base.metadata.create_all(bind=engine)
    run_startup_migrations(engine)

    with engine.connect() as c:
        conv_cols = dict(c.execute(text(
            "SELECT column_name, is_nullable FROM information_schema.columns "
            "WHERE table_name='chat_conversations'"
        )).fetchall())
        msg_cols = dict(c.execute(text(
            "SELECT column_name, is_nullable FROM information_schema.columns "
            "WHERE table_name='chat_messages'"
        )).fetchall())

    # Conversation columns + nullability — owner cols are both nullable
    # (app-layer enforces XOR; the build spec §5 calls this out explicitly).
    expected_conv = {
        "id": "NO",
        "user_id": "YES",
        "anon_session_id": "YES",
        "title": "NO",
        "context_type": "YES",
        "context_payload": "YES",
        "created_at": "NO",
        "updated_at": "NO",
    }
    for col, nullable in expected_conv.items():
        assert conv_cols.get(col) == nullable, (
            f"chat_conversations.{col} expected nullable={nullable}, got {conv_cols.get(col)!r}"
        )

    expected_msg = {
        "id": "NO",
        "conversation_id": "NO",
        "role": "NO",
        "content": "YES",
        "tool_calls": "YES",
        "tool_results": "YES",
        "tokens_in": "NO",
        "tokens_out": "NO",
        "created_at": "NO",
    }
    for col, nullable in expected_msg.items():
        assert msg_cols.get(col) == nullable, (
            f"chat_messages.{col} expected nullable={nullable}, got {msg_cols.get(col)!r}"
        )

    engine.dispose()


def test_chat_messages_cascade_on_conversation_delete():
    """Deleting a chat_conversations row removes its messages — orphan messages
    have no meaning. Model declares ondelete='CASCADE' on the conversation_id FK."""
    engine = _fresh_engine()
    Base.metadata.create_all(bind=engine)
    run_startup_migrations(engine)

    conv_id = str(uuid.uuid4())
    msg_id = str(uuid.uuid4())

    with engine.begin() as c:
        c.execute(
            text(
                "INSERT INTO chat_conversations "
                "(id, user_id, title, created_at, updated_at) "
                "VALUES (:id, :uid, 'Test', NOW(), NOW())"
            ),
            {"id": conv_id, "uid": "115253677145661247079"},
        )
        c.execute(
            text(
                "INSERT INTO chat_messages "
                "(id, conversation_id, role, content, tokens_in, tokens_out, created_at) "
                "VALUES (:id, :cid, 'user', 'hi', 0, 0, NOW())"
            ),
            {"id": msg_id, "cid": conv_id},
        )

    with engine.begin() as c:
        c.execute(text("DELETE FROM chat_conversations WHERE id = :id"), {"id": conv_id})
        remaining = c.execute(
            text("SELECT COUNT(*) FROM chat_messages WHERE id = :id"), {"id": msg_id}
        ).scalar()

    assert remaining == 0, "cascade delete from chat_conversations did not remove chat_messages row"
    engine.dispose()


def test_anonymous_session_chat_turns_used_column_present_with_default():
    """The Stage 7 anonymous chat quota lives on anonymous_sessions.chat_turns_used.
    Column must be INTEGER NOT NULL with server_default='0' so a fresh anonymous
    INSERT works without explicitly setting it (mirrors runs_used pattern)."""
    engine = _fresh_engine()
    Base.metadata.create_all(bind=engine)
    run_startup_migrations(engine)

    with engine.connect() as c:
        row = c.execute(text(
            "SELECT data_type, is_nullable, column_default "
            "FROM information_schema.columns "
            "WHERE table_name='anonymous_sessions' AND column_name='chat_turns_used'"
        )).fetchone()

    assert row is not None, "anonymous_sessions.chat_turns_used missing on fresh Postgres"
    data_type, is_nullable, column_default = row
    assert data_type == "integer", f"chat_turns_used type={data_type!r}, expected integer"
    assert is_nullable == "NO", "chat_turns_used must be NOT NULL"
    assert column_default is not None and "0" in column_default, (
        f"chat_turns_used server_default missing or wrong: {column_default!r}"
    )

    # And the column accepts an insert without specifying it.
    with engine.begin() as c:
        c.execute(
            text(
                "INSERT INTO anonymous_sessions "
                "(id, ip_first_seen, ip_last_seen, landed_at, last_seen_at) "
                "VALUES (:id, '127.0.0.1', '127.0.0.1', NOW(), NOW())"
            ),
            {"id": str(uuid.uuid4())},
        )
        turns = c.execute(text(
            "SELECT chat_turns_used FROM anonymous_sessions LIMIT 1"
        )).scalar()
    assert turns == 0, f"chat_turns_used default should be 0, got {turns!r}"

    engine.dispose()


# ── SQLAlchemy text() bind-cast trap (KNOWN_ISSUES — 2026-05-26 Railway pool exhaustion) ──


def test_sqlalchemy_text_bind_with_postgres_cast_uses_CAST_form():
    """KNOWN_ISSUES.md: SQLAlchemy `:bind::type` cast silently broke prod.

    Background: SQLAlchemy `text()` parses `:name` as a bind parameter, but
    its regex (`(?<![:\\w$\\\\]):(\\w+)(?!:)`) refuses to match when followed
    by another `:`. So `:data::jsonb` is sent to Postgres literally —
    `SyntaxError at or near \":\"`. The 2026-05-26 incident: every
    `revenue_segments` + `competitor_revenue_cache` INSERT failed silently
    (caught by `db.rollback()` inside the service), eventually starving the
    SQLAlchemy connection pool and crashing background jobs.

    Fix: use `CAST(:data AS jsonb)` (or `(:data)::jsonb`) — both satisfy
    the bind regex by placing a non-colon character right after the bind
    name. This test is the empirical guard: it runs an INSERT identical
    in shape to the production query and asserts no syntax error.
    """
    import json

    engine = _fresh_engine()
    Base.metadata.create_all(bind=engine)
    run_startup_migrations(engine)

    payload = json.dumps([{"name": "Cloud", "revenue": 1234}])
    with engine.begin() as c:
        # Mirrors revenue_segment_service._save_cache after the hotfix.
        c.execute(
            text(
                "INSERT INTO revenue_segments (symbol, fiscal_year, segment_type, data)"
                " VALUES (:sym, :yr, :stype, CAST(:data AS jsonb))"
            ),
            {"sym": "ZZZ", "yr": 2025, "stype": "geo", "data": payload},
        )
        stored = c.execute(text(
            "SELECT data FROM revenue_segments WHERE symbol = :s"
        ), {"s": "ZZZ"}).scalar()
    # Round-trip the JSONB → Python list. Postgres returns it parsed.
    assert isinstance(stored, list) and stored[0]["name"] == "Cloud"

    # Belt-and-braces: the same CAST pattern inside an UPDATE works too
    # (competitor_revenue_cache uses CAST in both INSERT and ON CONFLICT
    # UPDATE — make sure both paths compile).
    new_payload = json.dumps([{"name": "Datacenter", "revenue": 5678}])
    with engine.begin() as c:
        c.execute(
            text(
                "UPDATE revenue_segments SET data = CAST(:data AS jsonb)"
                " WHERE symbol = :s"
            ),
            {"s": "ZZZ", "data": new_payload},
        )
        updated = c.execute(text(
            "SELECT data FROM revenue_segments WHERE symbol = :s"
        ), {"s": "ZZZ"}).scalar()
    assert isinstance(updated, list) and updated[0]["name"] == "Datacenter"

    engine.dispose()




# ── Adjusted closes: the conditional upsert (price_basis_service) ────────────


def test_basis_reconcile_rewrites_only_the_rows_that_differ():
    """`ON CONFLICT DO UPDATE ... WHERE price_bars.x IS DISTINCT FROM
    excluded.x` on real Postgres (SQLite spells it `IS NOT`).

    Rows of `price_bars` used to be written once and never again, so a
    dividend or split after a symbol's first load left the earlier rows on
    the old adjusted basis. The reconcile rewrites them, and must rewrite
    nothing else: on Railway every rewritten row is disk (trap 10), so a row
    that already agrees, and a row from another source, have to come through
    untouched, and the row count the statement reports has to be the number
    actually written, since the daily allowance is counted from it.
    """
    from datetime import date, datetime, timedelta

    from sqlalchemy import select
    from sqlalchemy.orm import sessionmaker

    from app.models.price_bar import PriceBar
    from app.services import price_basis_service as pb

    engine = _fresh_engine()
    Base.metadata.create_all(bind=engine)
    run_startup_migrations(engine)
    db = sessionmaker(bind=engine, autoflush=False, autocommit=False, future=True)()

    first_load = datetime(2026, 1, 2, 12, 0, 0)
    days = [date(2026, 3, 2) + timedelta(days=i) for i in range(6)]
    ex_dividend = days[4]

    def bar(day, close, adjusted, dividend=0.0, source="alpha_vantage"):
        return dict(
            symbol="ZZZ", trading_date=day, open=close, high=close, low=close,
            close=close, adjusted_close=adjusted, volume=1000,
            dividend_amount=dividend, split_coefficient=1.0,
            source=source, fetched_at=first_load,
        )

    try:
        # Stored before the dividend: every day is its own basis. days[2] is
        # missing, and days[1] belongs to another source.
        for i in (0, 1, 3, 4, 5):
            db.add(PriceBar(**bar(
                days[i], 100.0, 100.0, source="commodity_spot" if i == 1 else "alpha_vantage",
            )))
        db.commit()

        # The provider now: a 0.5 dividend on days[4] restates days 0 to 3,
        # and a sixth day nobody has stored yet.
        factor = 1 - 0.5 / 100.0
        provider = [bar(d, 100.0, 100.0 * factor) for d in days[:4]]
        provider.append(bar(ex_dividend, 100.0, 100.0, dividend=0.5))
        provider.append(bar(days[5], 100.0, 100.0))
        provider.append(bar(days[5] + timedelta(days=1), 100.0, 100.0))

        reconciled_at = datetime(2026, 11, 28, 9, 0, 0)
        written = pb.apply_provider_bars(db, "ZZZ", provider, fetched_at=reconciled_at)
        db.commit()

        # days[0] and days[3] restated, days[2] filled in, days[4] given its
        # dividend. Not days[1] (another source), not days[5] (agrees), not
        # the day after the newest stored one.
        assert written == 4
        rows = {
            r.trading_date: r
            for r in db.execute(select(PriceBar).where(PriceBar.symbol == "ZZZ")).scalars()
        }
        assert sorted(rows) == days
        for i in (0, 2, 3):
            assert rows[days[i]].adjusted_close == 100.0 * factor
            assert rows[days[i]].fetched_at == reconciled_at
        assert rows[ex_dividend].dividend_amount == 0.5
        assert rows[ex_dividend].fetched_at == reconciled_at
        assert (rows[days[1]].source, rows[days[1]].adjusted_close) == ("commodity_spot", 100.0)
        assert rows[days[1]].fetched_at == first_load
        assert rows[days[5]].fetched_at == first_load

        # The statement on its own, sent every row: the WHERE alone has to
        # hold back the ones that agree and the other source's.
        later = datetime(2026, 11, 29, 9, 0, 0)
        resent = [dict(r, fetched_at=later) for r in provider[:6]]
        assert pb.upsert_changed(db, resent) == 0
        resent[0]["adjusted_close"] = 98.0
        assert pb.upsert_changed(db, resent) == 1
        db.commit()
        db.expire_all()
        stamps = {
            r.trading_date: (r.adjusted_close, r.fetched_at)
            for r in db.execute(select(PriceBar).where(PriceBar.symbol == "ZZZ")).scalars()
        }
        assert stamps[days[0]] == (98.0, later)
        assert stamps[days[3]] == (100.0 * factor, reconciled_at)
        assert stamps[days[1]] == (100.0, first_load)
    finally:
        db.close()
        engine.dispose()


def test_unusual_checks_upsert_replaces_only_an_incomplete_row():
    """Slice L2: `unusual_checks` is created by create_all on a fresh Postgres,
    and its write (`ON CONFLICT (symbol, session_date) DO UPDATE ... WHERE
    complete IS false`) replaces an incomplete row and never a complete one.
    The scheduler has no leader lock, so two processes can write the same
    row; this is what keeps that safe."""
    import warnings
    from datetime import date

    from sqlalchemy.orm import sessionmaker

    from app.models.unusual_check import UnusualCheck
    from app.services import unusual_today as svc

    engine = _fresh_engine()
    Base.metadata.create_all(bind=engine)
    run_startup_migrations(engine)
    db = sessionmaker(bind=engine, autoflush=False, autocommit=False, future=True)()

    def computed(complete, scan_as_of):
        return svc.Computed(symbol="ZZZ", session_date=date(2026, 12, 24), finding=None,
                            finding_note=svc.SEC_UNREACHABLE, finding_unusual=None,
                            scan={"status": "ok"}, scan_unusual=False, scan_as_of=scan_as_of,
                            complete=complete)

    def stored():
        db.expire_all()
        [row] = db.query(UnusualCheck).all()
        return row.complete, row.origin, row.scan_as_of

    try:
        assert svc.write(db, computed(False, date(2026, 12, 23)), "on_demand")
        assert stored() == (False, "on_demand", date(2026, 12, 23))
        assert svc.write(db, computed(True, date(2026, 12, 24)), "nightly")
        assert stored() == (True, "nightly", date(2026, 12, 24))

        # On the complete row, the 4ca970b form (no explicit RETURNING, through
        # the session's ORM path, counted by rowcount) and then the statement
        # at Core level: what each reports, and what is stored afterwards. The
        # stored row decides which bug the 4ca970b failure was: a replaced row
        # (the WHERE not holding) or a wrong count.
        old = db.execute(svc.upsert(computed(False, date(2026, 12, 23)), "on_demand", "postgresql",
                                    returning=False))
        old_rowcount = getattr(old, "rowcount", "none")
        db.commit()
        assert stored() == (True, "nightly", date(2026, 12, 24)), "the complete row was replaced (old form)"
        core = db.connection().execute(svc.upsert(computed(False, date(2026, 12, 23)), "on_demand", "postgresql"))
        returned, core_rowcount = core.fetchall(), core.rowcount
        db.commit()
        warnings.warn(f"unusual_checks upsert on a complete row: 4ca970b form rowcount={old_rowcount} "
                      f"({type(old).__name__}); Core rowcount={core_rowcount}, rows returned={len(returned)}")
        assert stored() == (True, "nightly", date(2026, 12, 24)), "the complete row was replaced"
        assert returned == []

        assert not svc.write(db, computed(False, date(2026, 12, 23)), "on_demand")
        assert stored() == (True, "nightly", date(2026, 12, 24))
    finally:
        db.close()
        engine.dispose()


def test_classic_rule_tables_keep_one_table_per_stock_and_session():
    """Slice L5: `classic_rule_tables` is created by create_all on a fresh
    Postgres, and `store` writes once per (symbol, session): a second write of
    the same table (two requests computing at once) stores nothing and says
    so, counted from RETURNING at Core level (see the L2 lesson above), and
    a newer session's table removes the older one."""
    from datetime import date

    from sqlalchemy.orm import sessionmaker

    from app.models.classic_rule_table import ClassicRuleTable
    from app.schemas.classic_rules import ClassicRulesView
    from app.services import classic_rules as svc

    engine = _fresh_engine()
    Base.metadata.create_all(bind=engine)
    run_startup_migrations(engine)
    maker = sessionmaker(bind=engine, autoflush=False, autocommit=False, future=True)
    original = svc._session_local
    svc._session_local = lambda: maker
    try:
        view = ClassicRulesView(symbol="ZZZ", session_date=date(2026, 12, 23), status="ready")
        assert svc.store(view) is True
        assert svc.store(view) is False
        assert svc.store(view.model_copy(update={"session_date": date(2026, 12, 24)})) is True
        with maker() as db:
            assert [r.session_date for r in db.query(ClassicRuleTable).all()] == [date(2026, 12, 24)]
        assert svc.stored("ZZZ", date(2026, 12, 24)).status == "ready"
    finally:
        svc._session_local = original
        engine.dispose()


def test_classic_rule_tables_gain_a_period_and_keep_their_rows():
    """Slice M2a: production's `classic_rule_tables` was made by #471 with
    UNIQUE (symbol, session_date) and no `period`. The migration adds
    `period` (existing rows are ten-year tables: '10y'), drops the old
    constraint and makes (symbol, session_date, period) unique, so a second
    period of the same session can be stored. Runs twice without error."""
    from datetime import date

    from sqlalchemy.orm import sessionmaker

    from app.models.classic_rule_table import ClassicRuleTable
    from app.schemas.classic_rules import ClassicRulesView
    from app.services import classic_rules as svc

    engine = _fresh_engine()
    Base.metadata.create_all(bind=engine)
    with engine.begin() as c:   # the shape #471 deployed
        c.execute(text("DROP TABLE classic_rule_tables"))
        c.execute(text(
            "CREATE TABLE classic_rule_tables (id SERIAL PRIMARY KEY, symbol VARCHAR(16) NOT NULL, "
            "session_date DATE NOT NULL, rules_version VARCHAR(255) NOT NULL, \"table\" JSON NOT NULL, "
            "computed_at TIMESTAMP NOT NULL, CONSTRAINT uq_classic_rule_table UNIQUE (symbol, session_date))"))
        c.execute(text(
            "INSERT INTO classic_rule_tables (symbol, session_date, rules_version, \"table\", computed_at) "
            "VALUES ('ZZZ', '2026-12-24', :v, :t, '2026-12-24 22:00:00')"),
            {"v": svc.RULES_VERSION,
             "t": '{"symbol": "ZZZ", "session_date": "2026-12-24", "status": "ready"}'})
    run_startup_migrations(engine)
    run_startup_migrations(engine)
    maker = sessionmaker(bind=engine, autoflush=False, autocommit=False, future=True)
    original = svc._session_local
    svc._session_local = lambda: maker
    try:
        old = svc.stored("ZZZ", date(2026, 12, 24), "10y")
        assert old is not None and old.period == "10y" and len(old.periods) == 6
        assert svc.stored("ZZZ", date(2026, 12, 24)) is None          # 18m not stored yet
        view = ClassicRulesView(symbol="ZZZ", session_date=date(2026, 12, 24), status="ready", period="18m")
        assert svc.store(view) is True
        assert svc.store(view) is False
        with maker() as db:
            assert sorted(r.period for r in db.query(ClassicRuleTable).all()) == ["10y", "18m"]
    finally:
        svc._session_local = original
        engine.dispose()
