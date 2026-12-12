"""Make the app's own INFO lines reach the log.

Symptom (2026-12-12): during a signed-in visit to "Your trading" on
production, the log carried uvicorn's access lines and our WARNING lines
("snaptrade: returns refused ...") but none of our INFO lines
("snaptrade: activity_shape", "trade_history: read", "mirror: timing
phases"), although both requests answered 200.

Cause: nothing configured logging. Our loggers had no handler, so a record
reached only Python's last-resort handler, which prints WARNING and above.

Fix: one handler, at INFO, on the "livermore" logger, the parent of every
`logging.getLogger("livermore.<area>")` in this app. Libraries' loggers
(httpx, sqlalchemy, apscheduler, ...) and the root logger are untouched, so
their INFO stays off. Records still propagate, so pytest's caplog sees them.
"""

import logging
import sys
from typing import IO, Optional

APP_LOGGER = "livermore"
_FORMAT = "%(levelname)s:     %(name)s: %(message)s"
_MARK = "_livermore_app_handler"


def configure_app_logging(stream: Optional[IO[str]] = None) -> logging.Logger:
    """Idempotent: a second call does not add a second handler."""
    logger = logging.getLogger(APP_LOGGER)
    logger.setLevel(logging.INFO)
    if not any(getattr(h, _MARK, False) for h in logger.handlers):
        handler = logging.StreamHandler(stream or sys.stderr)
        handler.setFormatter(logging.Formatter(_FORMAT))
        setattr(handler, _MARK, True)
        logger.addHandler(handler)
    return logger
