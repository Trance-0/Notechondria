"""DRF exception handler: emits one AGENTS.md §1.7-shaped log line
for every authentication / permission / validation failure and lets
DRF's default handler build the HTTP response.

Why this exists:

* Django's built-in `django.request` logger already emits a generic
  ``WARNING 'Unauthorized: /api/v1/notes/'`` for every 401, which
  doesn't tell the operator which authentication class failed or why
  the token was rejected. We silence that (see settings.LOGGING) and
  emit a shaped line here instead.
* DRF's permission classes (`IsAuthenticated`, `IsAdminUser`, …)
  raise ``NotAuthenticated`` / ``PermissionDenied`` with very terse
  messages ("Authentication credentials were not provided.",
  "Invalid token."). We include the request method,
  path and DRF detail. Query strings and credentials stay out of logs.

Message shape follows AGENTS.md §1.7 everywhere:

    "<consequence>: <module>/<process> — <cause>"

e.g.:

    Request rejected: Backend.Auth/permission_check — 401 on
    POST /api/v1/notes/ (cause: Invalid token.)
"""

import logging

from rest_framework.exceptions import (
    AuthenticationFailed,
    NotAuthenticated,
    PermissionDenied,
)
from rest_framework.views import exception_handler as drf_default_handler


logger = logging.getLogger("notechondria.auth")


def _path(request) -> str:
    if not request:
        return "<no-request>"
    try:
        return f"{request.method} {request.path}"
    except Exception:
        return "<unreachable>"


def handle(exc, context):
    """Called by DRF for every unhandled exception raised inside a view.
    We always delegate response-building back to DRF's default handler;
    this wrapper exists only to emit a richer log line."""
    request = context.get("request") if isinstance(context, dict) else None

    if isinstance(exc, NotAuthenticated):
        logger.info(
            "Request rejected: Backend.Auth/permission_check \u2014 "
            "401 on %s (cause: %s)",
            _path(request),
            getattr(exc, "detail", exc) or "missing credentials",
        )
    elif isinstance(exc, AuthenticationFailed):
        logger.info(
            "Request rejected: Backend.Auth/token_check \u2014 "
            "401 on %s (cause: %s)",
            _path(request),
            getattr(exc, "detail", exc) or "invalid credentials",
        )
    elif isinstance(exc, PermissionDenied):
        logger.info(
            "Request rejected: Backend.Auth/permission_check \u2014 "
            "403 on %s (cause: %s)",
            _path(request),
            getattr(exc, "detail", exc) or "insufficient permissions",
        )
    # Everything else (ValidationError, NotFound, ParseError, 5xx) is
    # already visible in the access log + Django's ERROR-level
    # django.request line for 5xx. We don't duplicate those here.

    return drf_default_handler(exc, context)
