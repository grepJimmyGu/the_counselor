"""The app's own INFO lines reach the log (2026-12-12).

Production carried our WARNING lines but none of our INFO lines, because no
handler was configured. These tests print the three lines the trading
record's checks rely on through the loggers their modules really use.
"""

import io
import logging

from app.api.routes import mirror
from app.core.app_logging import configure_app_logging
from app.services import snaptrade_service, trade_history_store


def _configured():
    stream = io.StringIO()
    logger = logging.getLogger("livermore")
    saved = list(logger.handlers), logger.level
    for h in list(logger.handlers):
        if getattr(h, "_livermore_app_handler", False):
            logger.removeHandler(h)
    configure_app_logging(stream)
    return stream, logger, saved


def _restore(logger, saved):
    logger.handlers[:] = saved[0]
    logger.setLevel(saved[1])


def test_the_three_info_lines_are_printed():
    stream, logger, saved = _configured()
    try:
        # The real helper, over two rows of the broker's activity shape.
        snaptrade_service._log_activity_shape(1, [
            {"type": "BUY", "symbol": {"symbol": "NVDA"}, "units": 10, "price": 100},
            {"type": "SELL", "option_symbol": {"ticker": "AAPL270115C00350000"}, "units": -1, "price": 12},
        ])
        trade_history_store._log.info("trade_history: read user=%s rows=%d accounts=%d unread=%d in %.2fs",
                                      "u1", 90, 1, 0, 1.23)
        mirror._log.info("mirror: timing phases user=%s read=%.2fs", "u1", 4.2)
    finally:
        _restore(logger, saved)
    out = stream.getvalue()
    assert "INFO:     livermore.snaptrade: snaptrade: activity_shape account=#1 rows=2" in out
    assert "livermore.trade_history: trade_history: read user=u1 rows=90" in out
    assert "livermore.mirror: mirror: timing phases user=u1" in out


def test_libraries_info_stays_off_and_a_second_call_adds_no_handler():
    stream, logger, saved = _configured()
    try:
        configure_app_logging(stream)
        marked = [h for h in logger.handlers if getattr(h, "_livermore_app_handler", False)]
        assert len(marked) == 1
        logging.getLogger("httpx").info("HTTP Request: GET https://example.test")
        logging.getLogger("livermore.x").debug("not shown")
    finally:
        _restore(logger, saved)
    assert stream.getvalue() == ""


def test_records_still_reach_pytest_caplog(caplog):
    with caplog.at_level(logging.INFO, logger="livermore.snaptrade"):
        logging.getLogger("livermore.snaptrade").info("snaptrade: probe")
    assert "snaptrade: probe" in caplog.text
