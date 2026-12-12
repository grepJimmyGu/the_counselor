"""Make three of the app's INFO lines reach the log.

Symptom (2026-12-12): during a signed-in visit to "Your trading" on
production, the log carried uvicorn's access lines and our WARNING lines
("snaptrade: returns refused ...") but none of our INFO lines
("snaptrade: activity_shape", "trade_history: read", "mirror: timing
phases"), although both requests answered 200.

Cause: nothing configured logging. Our loggers had no handler, so a record
reached only Python's last-resort handler, which prints WARNING and above.

Fix: one handler, at INFO, on each logger named in `INFO_LOGGERS`, the ones
those lines use, and nothing else. Every INFO line they emit today:

- livermore.snaptrade: "snaptrade: activity_shape account=#N ..." (counts
  per account, on a fresh history read); "snaptrade: <call> account=<id>
  rows=N" per broker read (counts only); "snaptrade: account value read
  accounts=N counted=N valued=N currencies=N"; "snaptrade order placed
  user=<id> trade_id=<id> status=<status>".
- livermore.trade_history: "trade_history: read user=<id> rows=N accounts=N
  unread=N in Ns", at most once an hour per user.
- livermore.mirror: "mirror: timing phases user=<id> read=... ledger=...
  analysis=... rows=N options_left_out=N".

The rest of the "livermore" tree stays as it was, WARNING and above only,
on purpose: its INFO lines include `chat_refusal` (the start of a user's
chat message), e-mail recipients and per-request gating lines, and turning
those on is a separate decision. `livermore.api.snaptrade` has no INFO line,
so it is not listed. Libraries and the root logger are untouched.

A named logger has its own handler, so its WARNING lines print once through
it, not again through the last-resort handler. Records still propagate, so
pytest's caplog sees them.
"""

import logging
import sys
from typing import IO, List, Optional, Tuple

INFO_LOGGERS: Tuple[str, ...] = ("livermore.snaptrade", "livermore.trade_history", "livermore.mirror")
_FORMAT = "%(levelname)s:     %(name)s: %(message)s"
_MARK = "_livermore_app_handler"


def configure_app_logging(stream: Optional[IO[str]] = None) -> List[logging.Logger]:
    """Idempotent: a second call does not add a second handler."""
    configured = []
    for name in INFO_LOGGERS:
        logger = logging.getLogger(name)
        logger.setLevel(logging.INFO)
        if not any(getattr(h, _MARK, False) for h in logger.handlers):
            handler = logging.StreamHandler(stream or sys.stderr)
            handler.setFormatter(logging.Formatter(_FORMAT))
            setattr(handler, _MARK, True)
            logger.addHandler(handler)
        configured.append(logger)
    return configured
