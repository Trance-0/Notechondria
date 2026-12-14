"""GitHub App authorization. Setup parameters alone never grant repo access."""

import base64
import hashlib
import re
import secrets
from urllib.parse import parse_qsl, urlencode, urlsplit

import requests
from django.conf import settings
from django.contrib.sessions.backends.db import SessionStore
from django.contrib.sessions.models import Session
from django.core import signing
from django.db import transaction
from django.utils.crypto import salted_hmac
from django.utils.timezone import now

from creators.models import GithubIntegration
from . import github_sync

_SETUP = "github.install"
_OAUTH = "github.authorize"
_TIMEOUT = (4, 10)
_DENIED = ("GitHub App not connected: Backend.Creators.GithubSync/authorize — "
           "authorize the installation in Settings and try again.")


def install_url(creator):
    """Bind the popup state to the authenticated creator and this launch."""
    url = urlsplit(settings.GITHUB_DATA_SYNC_APP_INSTALL_URL or "")
    if (url.scheme != "https" or url.netloc != "github.com" or
            not settings.GITHUB_DATA_SYNC_APP_CLIENT_ID or
            not settings.GITHUB_DATA_SYNC_APP_CLIENT_SECRET):
        return ""
    state = signing.dumps([creator.pk, secrets.token_urlsafe(18)], salt=_SETUP)
    params = dict(parse_qsl(url.query), state=state)
    return url._replace(query=urlencode(params), fragment="").geturl()


def _json(response):
    if response.status_code == 200:
        data = response.json()
        if isinstance(data, dict):
            return data
    raise ValueError(_DENIED)


def _verify_owner(code, installation_id, verifier):
    # No OAuth code, client secret, refresh token or user token is persisted
    # or returned to the SPA. Do not follow redirects with credentials.
    data = _json(requests.post(
        "https://github.com/login/oauth/access_token",
        data={
            "client_id": settings.GITHUB_DATA_SYNC_APP_CLIENT_ID,
            "client_secret": settings.GITHUB_DATA_SYNC_APP_CLIENT_SECRET,
            "code": code,
            **({"code_verifier": verifier} if verifier else {}),
        },
        headers={"Accept": "application/json"}, timeout=_TIMEOUT,
        allow_redirects=False,
    ))
    token = data.get("access_token")
    if not token or not isinstance(token, str):
        raise ValueError(_DENIED)

    def get(path, **params):
        return _json(requests.get(
            github_sync.GITHUB_API + path, params=params,
            headers=github_sync.github_request_headers(token),
            timeout=_TIMEOUT, allow_redirects=False,
        ))

    for page in range(1, 11):
        rows = get("/user/installations", page=page, per_page=100)["installations"]
        for row in rows:
            if str(row["id"]) != installation_id or row.get("suspended_at"):
                continue
            account = row["account"]
            login = account["login"]
            if not re.fullmatch(r"[A-Za-z0-9-]{1,80}", login):
                raise ValueError(_DENIED)
            # The installation token can see *all* selected repositories.
            # A regular org member may be able to see only a subset.
            if account["type"] == "User":
                if account.get("id") and get("/user")["id"] == account["id"]:
                    return login
            elif account["type"] == "Organization":
                membership = get(f"/user/memberships/orgs/{login}")
                if membership["state"] == "active" and membership["role"] == "admin":
                    return login
            raise ValueError(_DENIED)
        if len(rows) < 100:
            break
    raise ValueError(_DENIED)


def authorize_install(query):
    """Return either the OAuth continuation URL or a one-time popup result."""
    state = query.get("state", "")
    installation_id = query.get("installation_id", "")
    code = query.get("code", "")
    continuation = state.startswith("oauth.")
    if continuation:
        state, installation_id = signing.loads(state[6:], salt=_OAUTH, max_age=600)
    creator_id, _ = signing.loads(state, salt=_SETUP, max_age=900)
    if (query.get("error") or not re.fullmatch(r"[1-9][0-9]{0,19}", installation_id)
            or not settings.GITHUB_DATA_SYNC_APP_CLIENT_ID
            or not settings.GITHUB_DATA_SYNC_APP_CLIENT_SECRET):
        raise ValueError(_DENIED)
    # Setup-only installs need a separate GitHub OAuth grant. Bind the ID
    # into the continuation and derive the PKCE verifier only on the server.
    verifier = salted_hmac(_OAUTH, state, algorithm="sha256").hexdigest()
    if not code and not continuation:
        challenge = hashlib.sha256(verifier.encode()).digest()
        return "https://github.com/login/oauth/authorize?" + urlencode({
            "client_id": settings.GITHUB_DATA_SYNC_APP_CLIENT_ID,
            "state": "oauth." + signing.dumps([state, installation_id], salt=_OAUTH),
            "code_challenge": base64.urlsafe_b64encode(challenge).decode().rstrip("="),
            "code_challenge_method": "S256",
        })
    if not code or len(code) > 512:
        raise ValueError(_DENIED)
    login = _verify_owner(code, installation_id, verifier if continuation else None)
    # A short-lived database receipt works across workers. It is not a
    # login session and contains no GitHub credentials.
    proof = SessionStore()
    proof["github_install"] = [creator_id, installation_id, login]
    proof.set_expiry(120)
    proof.create()
    return {"state": state, "installation_id": installation_id, "proof": proof.session_key}


@transaction.atomic
def accept_install(creator, installation_id, proof):
    receipt = Session.objects.select_for_update().filter(
        pk=proof, expire_date__gt=now(),
    ).first()
    grant = receipt.get_decoded().get("github_install") if receipt else None
    if not grant or grant[:2] != [creator.pk, installation_id]:
        raise ValueError(_DENIED)
    receipt.delete()
    integration, _ = GithubIntegration.objects.select_for_update().get_or_create(
        creator=creator, defaults={"installation_id": installation_id},
    )
    if integration.installation_id != installation_id:
        integration.repo_full_name = ""
        integration.repo_default_branch = "main"
        integration.last_push_at = integration.last_pull_at = None
        integration.last_push_sha = ""
    integration.installation_id = installation_id
    integration.installation_verified = True
    integration.account_login = grant[2]
    integration.access_token = integration.last_error = ""
    integration.access_token_expires_at = None
    integration.save()
    return integration


def select_backup(creator, installation_id, repo):
    """The REST and MCP pickers share one verified installation and branch."""
    integration = GithubIntegration.objects.filter(
        creator=creator, installation_verified=True, installation_id=installation_id,
    ).first()
    if not integration:
        raise ValueError(_DENIED)
    if not repo:
        return integration
    try:
        target = github_sync.backup_repository(integration, repo)
    except github_sync.GithubSyncError as exc:
        raise ValueError(str(exc)) from None
    changes = {
        "repo_full_name": target["full_name"],
        "repo_default_branch": target["default_branch"],
        "last_error": "", "updated_at": now(),
    }
    if (integration.repo_full_name != target["full_name"] or
            integration.repo_default_branch != target["default_branch"]):
        changes.update(last_push_at=None, last_push_sha="", last_pull_at=None)
    if not GithubIntegration.objects.filter(
        pk=integration.pk, installation_verified=True, installation_id=installation_id,
    ).update(**changes):
        raise ValueError(_DENIED)
    integration.refresh_from_db()
    return integration
