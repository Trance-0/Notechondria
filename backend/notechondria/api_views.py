import datetime as _dt
import logging
import os
import subprocess
from pathlib import Path
from typing import Optional

import requests as http_requests
from django.conf import settings
from django.utils import timezone
from django.http import (
    Http404,
    HttpResponse,
    HttpResponseBadRequest,
    HttpResponseForbidden,
    HttpResponseNotFound,
    HttpResponseServerError,
    JsonResponse,
)
from django.views.decorators.http import require_GET

logger = logging.getLogger("django")

HANDSHAKE_SERVICE_ID = "notechondria-backend"
HANDSHAKE_API_VERSION = "v1"
# Capabilities the frontend can feature-flag against. Bump an entry (or add
# a new one) when the shape of an endpoint or a response payload changes in
# a way that old clients cannot parse.
HANDSHAKE_CAPABILITIES = {
    "auth": 1,
    "notes": 1,
    "courses": 1,
    "planner": 1,
    "calendar_feeds": 1,
    "attachments": 1,
    "mcp": 1,
}


def _min_frontend_version() -> str:
    """The lowest frontend build the backend still considers compatible.

    Returned in the handshake so a running web/mobile client can compare
    its own built version against this floor and, if it's below, show a
    stronger "please update" prompt (vs. the soft "new version available"
    banner driven by comparing against the live `version`). Env-driven
    (`MIN_FRONTEND_VERSION`) so it can be raised at deploy time without a
    code change; empty string means "no floor — every client is
    supported", which is the default.
    """
    return (os.getenv("MIN_FRONTEND_VERSION") or "").strip()

_cached_backend_version: Optional[str] = None
_cached_build_metadata: Optional[dict] = None


def _version_file_candidates() -> list[Path]:
    """Filesystem paths to check for the VERSION file. Same set is
    reused by `_build_metadata` to look up the file's mtime as a
    last-resort `build_time` proxy."""
    base = Path(settings.BASE_DIR)
    return [
        base.parent / "VERSION",          # dev: <repo>/VERSION when BASE_DIR=<repo>/backend
        base.parent.parent / "VERSION",   # nested layouts
        Path("/home/VERSION"),            # canonical Docker location (COPY VERSION /home/VERSION)
        Path("/VERSION"),
    ]


def _read_backend_version() -> str:
    """Resolve the deployed VERSION string. Filesystem first (the
    Dockerfile copies VERSION into the image at build time, so the
    file mtime is a reliable build-time proxy too), then the
    `BACKEND_VERSION` env var as a runtime override, then `git
    describe` for dev machines. Returns the literal string
    ``"unknown"`` only when every source fails — never falls back to
    ``"0.0.0"`` because that string was indistinguishable from a real
    version and silently masked stale-deploy bugs in production.

    Cached for the lifetime of the gunicorn worker (refreshes on
    restart). The cache is also used by `/api/v1/handshake/`'s
    `build` block, so the version + commit + build_time fields stay
    in sync across requests within the same worker.
    """
    global _cached_backend_version
    if _cached_backend_version is not None:
        return _cached_backend_version

    for candidate in _version_file_candidates():
        try:
            text = candidate.read_text(encoding="utf-8").strip()
        except OSError:
            continue
        if text:
            _cached_backend_version = text
            return _cached_backend_version

    env_version = (os.getenv("BACKEND_VERSION") or "").strip()
    if env_version:
        _cached_backend_version = env_version
        return _cached_backend_version

    sha = _git_describe()
    if sha:
        _cached_backend_version = f"git-{sha}"
        return _cached_backend_version

    logger.warning(
        "Backend version unresolved: "
        "Backend.Notechondria.Handshake/read_version — "
        "no VERSION file at any candidate path, no BACKEND_VERSION env "
        "var, no git available. Returning 'unknown' so handshake never "
        "lies about the deployed build."
    )
    _cached_backend_version = "unknown"
    return _cached_backend_version


def _git_describe() -> str:
    """Best-effort short git SHA + dirty flag. Used as the version /
    commit fallback when no VERSION / BUILD_COMMIT file made it into
    the image (typical dev / first-build state). Silent on
    failure — git isn't always installed in the production image."""
    repo_root = Path(settings.BASE_DIR).parent
    try:
        result = subprocess.run(
            ["git", "rev-parse", "--short=12", "HEAD"],
            capture_output=True,
            text=True,
            timeout=2,
            cwd=str(repo_root),
            check=False,
        )
    except (FileNotFoundError, OSError, subprocess.SubprocessError):
        return ""
    if result.returncode != 0:
        return ""
    return result.stdout.strip()


def _read_build_commit() -> str:
    """Resolve the build commit. Filesystem (`/home/BUILD_COMMIT`,
    written by the Dockerfile from a build ARG) → env var →
    `git rev-parse HEAD`. Truncated to 40 chars to fit a SHA."""
    for candidate in [
        Path("/home/BUILD_COMMIT"),
        Path(settings.BASE_DIR).parent / "BUILD_COMMIT",
    ]:
        try:
            text = candidate.read_text(encoding="utf-8").strip()
        except OSError:
            continue
        if text:
            return text[:40]
    env_commit = (os.getenv("BACKEND_BUILD_COMMIT") or "").strip()
    if env_commit:
        return env_commit[:40]
    sha = _git_describe()
    if sha:
        return sha
    return ""


def _read_build_time() -> str:
    """Resolve the build timestamp. Filesystem (`/home/BUILD_TIME`,
    written by the Dockerfile at COPY time) → env var → mtime of the
    VERSION file as a proxy (the file is COPY'd into the image so its
    mtime equals the image build time)."""
    for candidate in [
        Path("/home/BUILD_TIME"),
        Path(settings.BASE_DIR).parent / "BUILD_TIME",
    ]:
        try:
            text = candidate.read_text(encoding="utf-8").strip()
        except OSError:
            continue
        if text:
            return text
    env_time = os.getenv("BACKEND_BUILD_TIME") or ""
    if env_time:
        return env_time
    for candidate in _version_file_candidates():
        try:
            stat = candidate.stat()
        except OSError:
            continue
        return _dt.datetime.fromtimestamp(
            stat.st_mtime, tz=_dt.timezone.utc
        ).isoformat()
    return ""


def _build_metadata() -> dict:
    """Build provenance for `/api/v1/handshake/`. Auto-derives every
    field from the filesystem first so a fresh container with no env
    vars set still reports the truth. Cached on the worker — these
    facts don't change after the image is built. `deploy_target` is
    the only env-driven knob (it's a label, not a derived fact)."""
    global _cached_build_metadata
    if _cached_build_metadata is None:
        _cached_build_metadata = {
            "version": _read_backend_version(),
            "commit": _read_build_commit(),
            "build_time": _read_build_time(),
            "deploy_target": os.getenv("BACKEND_DEPLOY_TARGET") or "",
        }
    return _cached_build_metadata


def health_check(request):
    return JsonResponse({"status": "ok", "service": HANDSHAKE_SERVICE_ID})


@require_GET
def ping(request):
    """Minimal liveness check used by the frontend debug-log `ping` command.

    Returns a compact JSON payload with a server-side UTC timestamp so the
    client can measure round-trip latency without paying for the full
    handshake payload. Matches the §1.7 shape on failure via the usual
    DRF exception handler; on success the payload is small by design:
    the frontend only needs `pong` and `timestamp` to prove the path
    from the device to the backend is live.
    """
    return JsonResponse(
        {
            "pong": True,
            "service": HANDSHAKE_SERVICE_ID,
            "timestamp": timezone.now().isoformat(),
        }
    )


def _storage_info() -> dict:
    """Report the media-file storage backend so clients can show where
    attachments/avatars actually live. R2 (S3-compatible object store)
    when `STORAGES['default']` is the s3boto3 backend; otherwise the
    local disk. `label` is human-facing; `backend` is a stable token."""
    backend = ""
    try:
        backend = settings.STORAGES["default"]["BACKEND"]
    except Exception:  # noqa: BLE001 — STORAGES shape varies by config
        backend = getattr(settings, "DEFAULT_FILE_STORAGE", "") or ""
    lowered = backend.lower()
    if "s3" in lowered or "boto3" in lowered:
        return {"backend": "cloudflare-r2", "label": "Cloudflare R2"}
    return {"backend": "local-disk", "label": "Local disk"}


@require_GET
def handshake(request):
    """Identify this backend to a client that just pointed at a new API URL.

    Frontends (editor/planner/portal) call GET /api/v1/handshake/ whenever the
    user edits the API base URL in Settings. A correct response proves two
    things: (a) the URL really is a Notechondria backend and not a random
    server, and (b) the client's capability expectations are compatible with
    the server's. If `service` doesn't match HANDSHAKE_SERVICE_ID or
    `api_version` doesn't match HANDSHAKE_API_VERSION, the frontend refuses
    to switch.
    """
    return JsonResponse(
        {
            "service": HANDSHAKE_SERVICE_ID,
            "api_version": HANDSHAKE_API_VERSION,
            "version": _read_backend_version(),
            "min_frontend_version": _min_frontend_version(),
            "capabilities": HANDSHAKE_CAPABILITIES,
            "build": _build_metadata(),
            "storage": _storage_info(),
        }
    )


def _api_error_response(request, message, status_code):
    if request.path.startswith("/api/"):
        return JsonResponse(
            {
                "detail": message,
                "status_code": status_code,
                "path": request.path,
            },
            status=status_code,
        )
    return None


def api_bad_request(request, exception):
    response = _api_error_response(request, "Bad request.", 400)
    if response is not None:
        return response
    return HttpResponseBadRequest("Bad request.")


def api_permission_denied(request, exception):
    response = _api_error_response(request, "Permission denied.", 403)
    if response is not None:
        return response
    return HttpResponseForbidden("Permission denied.")


def api_page_not_found(request, exception):
    response = _api_error_response(request, "API route not found.", 404)
    if response is not None:
        return response
    return HttpResponseNotFound("Page not found.")


def api_server_error(request):
    response = _api_error_response(request, "Internal server error.", 500)
    if response is not None:
        return response
    return HttpResponseServerError("Internal server error.")


@require_GET
def oauth_callback(request):
    """Complete GitHub App installation and return to the initiating app."""
    from django.core.signing import BadSignature
    from django.http import HttpResponseRedirect
    from django.utils.html import json_script
    from creators.services.github_install import authorize_install

    origin = os.getenv("FRONTEND_ORIGIN", "").rstrip("/")
    state = request.GET.get("state", "")
    app = next((name for name in ("portal", "planner") if state.endswith("_" + name)), "editor")
    home = f"{origin}/Notechondria/{app}/"

    try:
        result = authorize_install(request.GET)
    except (BadSignature, KeyError, TypeError, ValueError, http_requests.RequestException):
        # Never echo provider errors, codes or response bodies.
        result = {}
    if isinstance(result, str):
        response = HttpResponseRedirect(result)
    else:
        payload = json_script({"type": "gh-install", **result}, "reply")
        target = json_script({"origin": origin, "home": home}, "target")
        response = HttpResponse(f"""<!doctype html><meta charset="utf-8">
<title>Notechondria</title>{payload}{target}
<script>
history.replaceState(null, "", location.pathname);
const reply = JSON.parse(document.getElementById("reply").textContent);
const target = JSON.parse(document.getElementById("target").textContent);
if (window.opener && !window.opener.closed) {{
  window.opener.postMessage(reply, target.origin || location.origin);
  window.close();
}} else {{
  location.replace(target.home);
}}
</script>Return to Notechondria to finish connecting GitHub.""")
    # Keep the popup's opener when the frontend and API use separate origins.
    response["Cross-Origin-Opener-Policy"] = "unsafe-none"
    response["Cache-Control"] = "no-store"
    response["Referrer-Policy"] = "no-referrer"
    return response


def media_serve(request, path):
    # Treat uploads as untrusted even when a browser opens one as a page.
    response = _media_response(request, path)
    response["X-Content-Type-Options"] = "nosniff"
    response["Content-Security-Policy"] = "sandbox; default-src 'none'; style-src 'unsafe-inline'"
    return response


def _media_response(request, path):
    """Serve media files: try local disk first, proxy to R2 if configured.

    When Cloudflare R2 is the storage backend the API rewrites media URLs to
    same-origin ``/media/`` paths so Flutter Web's CanvasKit renderer can load
    them without CORS issues.  This view fulfils those requests by proxying to
    R2 when the file is not on the local filesystem.
    """
    local_path = os.path.join(settings.MEDIA_ROOT, path)
    if os.path.isfile(local_path):
        from django.views.static import serve
        return serve(request, path, settings.MEDIA_ROOT)

    media_url = getattr(settings, "MEDIA_URL", "/media/")
    if media_url.startswith("http"):
        target = f"{media_url}{path}"
        try:
            resp = http_requests.get(target, timeout=30, stream=True)
            if resp.status_code == 200:
                django_resp = HttpResponse(
                    resp.content,
                    content_type=resp.headers.get("Content-Type", "application/octet-stream"),
                )
                django_resp["Cache-Control"] = "public, max-age=86400"
                return django_resp
        except Exception as exc:
            logger.warning("media_serve: failed to proxy %s: %s", target, exc)

    raise Http404(f"Media file not found: {path}")
