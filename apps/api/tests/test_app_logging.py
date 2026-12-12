"""Three named loggers' INFO lines reach the log (2026-12-12).

Production carried our WARNING lines but none of our INFO lines, because no
handler was configured. These tests print the three lines the trading
record's checks rely on through the loggers their modules really use, and
check that nothing else in the "livermore" tree is switched on.
"""

import io
import logging

import pytest

from app.api.routes import mirror
from app.core.app_logging import INFO_LOGGERS, configure_app_logging
from app.services import snaptrade_service, trade_history_store

_MARK = "_livermore_app_handler"


@pytest.fixture
def stream():
    """Our handlers on a fresh stream; every touched logger put back after."""
    names = INFO_LOGGERS + ("livermore",)
    saved = {n: (list(logging.getLogger(n).handlers), logging.getLogger(n).level) for n in names}
    for n in INFO_LOGGERS:
        lg = logging.getLogger(n)
        for h in list(lg.handlers):
            if getattr(h, _MARK, False):
                lg.removeHandler(h)
    out = io.StringIO()
    configure_app_logging(out)
    yield out
    for n, (handlers, level) in saved.items():
        lg = logging.getLogger(n)
        lg.handlers[:] = handlers
        lg.setLevel(level)


def test_only_the_three_named_loggers():
    assert INFO_LOGGERS == ("livermore.snaptrade", "livermore.trade_history", "livermore.mirror")


def test_the_three_info_lines_are_printed(stream):
    # The real helper, over two rows of the broker's activity shape.
    snaptrade_service._log_activity_shape(1, [
        {"type": "BUY", "symbol": {"symbol": "NVDA"}, "units": 10, "price": 100},
        {"type": "SELL", "option_symbol": {"ticker": "AAPL270115C00350000"}, "units": -1, "price": 12},
    ])
    trade_history_store._log.info("trade_history: read user=%s rows=%d accounts=%d unread=%d in %.2fs",
                                  "u1", 90, 1, 0, 1.23)
    mirror._log.info("mirror: timing phases user=%s read=%.2fs", "u1", 4.2)
    out = stream.getvalue()
    assert "INFO:     livermore.snaptrade: snaptrade: activity_shape account=#1 rows=2" in out
    assert "livermore.trade_history: trade_history: read user=u1 rows=90" in out
    assert "livermore.mirror: mirror: timing phases user=u1" in out


def test_the_rest_of_the_tree_and_libraries_stay_off(stream):
    from app.services import chat_guardrails

    chat_guardrails._log.info("chat_refusal %s", '{"user_message_redacted": "should not print"}')
    logging.getLogger("livermore.ops_email").info("ops_email_sent recipient=a@b.test")
    logging.getLogger("livermore.gating").info("gate_event code=x")
    logging.getLogger("livermore").info("parent")
    logging.getLogger("httpx").info("HTTP Request: GET https://example.test")
    logging.getLogger("livermore.snaptrade").debug("not shown")
    assert stream.getvalue() == ""
    assert logging.getLogger("livermore").getEffectiveLevel() == logging.WARNING


def test_a_named_warning_prints_once_not_again_through_last_resort(stream, monkeypatch):
    # In production nothing handles the root logger, so the last-resort
    # handler would print any record no handler took. Reproduce that here.
    fallback = io.StringIO()
    monkeypatch.setattr(logging, "lastResort", logging.StreamHandler(fallback))
    root = logging.getLogger()
    monkeypatch.setattr(root, "handlers", [])
    snaptrade_service._log.warning("snaptrade: returns refused account=a1 status=403")
    logging.getLogger("livermore.auth").warning("an unnamed logger's warning")
    assert stream.getvalue().count("snaptrade: returns refused") == 1
    assert "returns refused" not in fallback.getvalue()
    # Loggers not named keep printing their warnings as before.
    assert "an unnamed logger's warning" in fallback.getvalue()


def test_a_second_call_adds_no_handler(stream):
    configure_app_logging(stream)
    for name in INFO_LOGGERS:
        assert len([h for h in logging.getLogger(name).handlers if getattr(h, _MARK, False)]) == 1


def test_records_still_reach_pytest_caplog(caplog):
    with caplog.at_level(logging.INFO, logger="livermore.snaptrade"):
        logging.getLogger("livermore.snaptrade").info("snaptrade: probe")
    assert "snaptrade: probe" in caplog.text
