from django.db import transaction
from django.shortcuts import get_object_or_404
from django.utils import timezone
from courses.models import Course, CourseOperationTypeChoices, CourseSubscription
from notes.api_common import CourseWriteSerializer, visible_course_notes
from .protocol import register_tool

from .tools import _course_payload, _note_payload


# ===================================================================
# Course tools
# ===================================================================


def _list_courses(user, creator, params):
    courses = Course.objects.select_related("creator_id__user_id").all()
    return {"courses": [_course_payload(c) for c in courses]}


register_tool(
    "list_courses",
    "List all available courses/categories.",
    {"type": "object", "properties": {}, "required": []},
    _list_courses,
)


def _get_course(user, creator, params):
    course = get_object_or_404(Course, pk=params["course_id"])
    payload = _course_payload(course)
    notes = visible_course_notes(course, user).order_by("-last_edit")[:20]
    payload["notes"] = [_note_payload(n) for n in notes]
    return payload


register_tool(
    "get_course",
    "Get course details and its recent notes.",
    {
        "type": "object",
        "properties": {
            "course_id": {"type": "integer"},
        },
        "required": ["course_id"],
    },
    _get_course,
)


def _create_course(user, creator, params):
    serializer = CourseWriteSerializer(data=params)
    serializer.is_valid(raise_exception=True)
    if Course.objects.filter(creator_id=creator, title__iexact=serializer.validated_data["title"]).exists():
        raise ValueError("Cannot create course: Backend.Mcp.Courses/create — title already in use.")
    return _course_payload(serializer.save(creator_id=creator, client_course_id=None))


register_tool(
    "create_course",
    "Create a course. Set from_template to add two starter notes. Course metadata is public.",
    {
        "type": "object",
        "properties": {
            "title": {"type": "string", "description": "Course title (max 120 chars)."},
            "description": {"type": "string"},
            "icon": {"type": ["integer", "null"], "description": "Material icon codepoint."},
            "from_template": {"type": "boolean"},
            "template_locale": {"type": "string", "enum": ["en", "zh"]},
        },
        "required": ["title"],
    },
    _create_course,
)


def _update_course(user, creator, params):
    course = get_object_or_404(Course, pk=params["course_id"])
    if course.creator_id_id != creator.id:
        raise PermissionError("You can only edit your own courses.")
    if "title" in params:
        course.title = params["title"]
    if "description" in params:
        course.description = params["description"]
    if "icon" in params:
        course.icon = params["icon"]
    course.save()
    return _course_payload(course)


register_tool(
    "update_course",
    "Update a course/category's title, description, or icon.",
    {
        "type": "object",
        "properties": {
            "course_id": {"type": "integer"},
            "title": {"type": "string"},
            "description": {"type": "string"},
            "icon": {"type": ["integer", "null"]},
        },
        "required": ["course_id"],
    },
    _update_course,
)


def _get_course_git(user, creator, params):
    from notes.services import course_git_payload

    course = get_object_or_404(Course, pk=params["course_id"])
    if course.creator_id_id != creator.id:
        raise PermissionError("You can only read your own course's git binding.")
    return course_git_payload(course)


register_tool(
    "get_course_git",
    "Get a course's GitHub binding (repo owner/name, branch, lazy-sync "
    "toggle + timeout, last-sync state). Owner-only.",
    {
        "type": "object",
        "properties": {
            "course_id": {"type": "integer"},
        },
        "required": ["course_id"],
    },
    _get_course_git,
)


def _set_course_git(user, creator, params):
    from notes.services import (
        CourseGitError,
        apply_course_git_binding,
        unlink_course_git,
    )

    course = get_object_or_404(Course, pk=params["course_id"])
    if course.creator_id_id != creator.id:
        raise PermissionError("You can only bind your own courses.")
    if params.get("unlink"):
        return unlink_course_git(creator, course)
    kwargs = {
        key: params[key]
        for key in ("repo", "branch", "sync_enabled", "sync_timeout_minutes")
        if key in params
    }
    try:
        return apply_course_git_binding(creator, course, **kwargs)
    except CourseGitError as exc:
        raise ValueError(str(exc)) from exc


register_tool(
    "set_course_git",
    "Bind a dedicated course repository or pass unlink=true to disconnect. "
    "Writes require sync_enabled=true, which also enables idle sync. Owner-only.",
    {
        "type": "object",
        "properties": {
            "course_id": {"type": "integer"},
            "repo": {"type": "string", "description": "GitHub full name 'owner/name'. Empty string clears the repo."},
            "branch": {"type": "string", "description": "Target branch (default 'main')."},
            "sync_enabled": {"type": "boolean", "description": "Enable manual and idle writes."},
            "sync_timeout_minutes": {"type": "integer", "description": "Idle minutes before an auto-sync fires (1-1440, default 5)."},
            "unlink": {"type": "boolean", "description": "If true, unlink the repo and disable sync (ignores the other fields)."},
        },
        "required": ["course_id"],
    },
    _set_course_git,
)


def _import_course_git(user, creator, params):
    from courses.git_service import CourseGitServiceError, import_course_from_repo

    course = get_object_or_404(Course, pk=params["course_id"])
    if course.creator_id_id != creator.id:
        raise PermissionError("You can only import your own courses.")
    try:
        return import_course_from_repo(
            course, preview="revision" not in params, revision=params.get("revision"),
        )
    except CourseGitServiceError as exc:
        raise ValueError(str(exc)) from exc


register_tool(
    "import_course_git",
    "Preview a bound course import. Review the counts, sections and warnings, "
    "then call again with the returned revision to apply. Owner-only.",
    {
        "type": "object",
        "properties": {
            "course_id": {"type": "integer"},
            "revision": {"type": "string", "description": "Omit for preview. Supply the reviewed revision to apply."},
        },
        "required": ["course_id"],
    },
    _import_course_git,
)


def _sync_course_git(user, creator, params):
    from courses.git_service import CourseGitServiceError, sync_course_to_repo

    course = get_object_or_404(Course, pk=params["course_id"])
    if course.creator_id_id != creator.id:
        raise PermissionError("You can only sync your own courses.")
    try:
        return sync_course_to_repo(course)
    except CourseGitServiceError as exc:
        raise ValueError(str(exc)) from exc


register_tool(
    "sync_course_git",
    "Write mapped Markdown files permitted by the course configuration now. "
    "Requires sync_enabled=true and a verified GitHub App installation. Owner-only.",
    {
        "type": "object",
        "properties": {
            "course_id": {"type": "integer"},
        },
        "required": ["course_id"],
    },
    _sync_course_git,
)


def _github_app_status(user, creator, params):
    from django.conf import settings
    from creators.models import GithubIntegration

    integration = GithubIntegration.objects.filter(creator=creator, installation_verified=True).first()
    app_name = settings.GITHUB_DATA_SYNC_APP_NAME or ""
    if integration is None:
        return {"connected": False, "app_name": app_name, "next_step": "Authorize the GitHub App in Notechondria Settings."}
    return {
        "connected": True,
        "app_name": app_name,
        "installation_id": integration.installation_id,
        "account_login": integration.account_login,
        "repo_full_name": integration.repo_full_name,
        "repo_default_branch": integration.repo_default_branch,
    }


register_tool(
    "github_app_status",
    "Show whether this account has the Notechondria GitHub App installed "
    "and authorized through Settings. Returns the installation and account when connected.",
    {"type": "object", "properties": {}},
    _github_app_status,
)


def _connect_github_app(user, creator, params):
    from creators.services.github_install import select_backup

    integration = select_backup(
        creator, (params.get("installation_id") or "").strip(),
        (params.get("repo_full_name") or "").strip(),
    )
    return {
        "connected": True,
        "installation_id": integration.installation_id,
        "account_login": integration.account_login,
        "repo_full_name": integration.repo_full_name,
    }


register_tool(
    "connect_github_app",
    "Check an existing installation authorized in Notechondria Settings. "
    "Optionally choose a separate backup repository from list_github_repos. "
    "Use set_course_git for a course.",
    {
        "type": "object",
        "properties": {
            "installation_id": {"type": "string", "description": "Verified ID from github_app_status."},
            "repo_full_name": {"type": "string", "description": "Profile backup repository owner/name."},
        },
        "required": ["installation_id"],
    },
    _connect_github_app,
)


def _list_github_repos(user, creator, params):
    from creators.models import GithubIntegration
    from creators.services.github_sync import (
        GithubSyncError,
        list_installation_repositories,
    )

    integration = GithubIntegration.objects.filter(creator=creator, installation_verified=True).first()
    if integration is None:
        raise ValueError(
            "No GitHub App installation linked to this account. "
            "Authorize the GitHub App in Notechondria Settings first."
        )
    try:
        repos = list_installation_repositories(integration)
    except GithubSyncError as exc:
        raise ValueError(str(exc)) from exc
    return {"repositories": repos}


register_tool(
    "list_github_repos",
    "List the repositories the linked GitHub App installation can access "
    "(each with `full_name`, `default_branch`, `private`). Use this to "
    "confirm a repo is reachable before binding a course to it with "
    "set_course_git. Requires GitHub App authorization in Settings.",
    {"type": "object", "properties": {}},
    _list_github_repos,
)


def _delete_course(user, creator, params):
    course = get_object_or_404(Course, pk=params["course_id"])
    if course.creator_id_id != creator.id:
        raise PermissionError("You can only delete your own courses.")
    # 0.1.120: notes whose category is deleted fall to ``course_id IS
    # NULL`` automatically because ``Note.course_id`` is
    # ``on_delete=SET_NULL``. The SPA's synthetic uncategorized bucket
    # picks them up — no manual reassignment to a "default" course.
    course.delete()
    return {"deleted": True}


register_tool(
    "delete_course",
    "Delete a course/category. Notes inside are moved to the user's "
    "uncategorized bucket (course_id=NULL) automatically.",
    {
        "type": "object",
        "properties": {
            "course_id": {"type": "integer"},
        },
        "required": ["course_id"],
    },
    _delete_course,
)


# ===================================================================
# Course subscription tools
# ===================================================================


def _append_course_operation(creator, course, operation_type):
    """Mirrors `notes.api.append_course_operation` without pulling the
    whole module graph; keeps the MCP layer decoupled."""
    from courses.models import CourseOperationLog

    CourseOperationLog.objects.create(
        creator_id=creator,
        course_id=course,
        operation_type=operation_type,
    )


def _subscribe_course(user, creator, params):
    course = get_object_or_404(Course, pk=params["course_id"])
    subscription, created = CourseSubscription.objects.get_or_create(
        creator_id=creator,
        course_id=course,
        defaults={"is_active": True, "subscribed_at": timezone.now()},
    )
    if not created:
        subscription.is_active = True
        subscription.subscribed_at = timezone.now()
        subscription.save(
            update_fields=["is_active", "subscribed_at", "last_edit"]
        )
    _append_course_operation(creator, course, CourseOperationTypeChoices.SUBSCRIBE)
    return _course_payload(course)


register_tool(
    "subscribe_course",
    "Subscribe the authenticated user to a course so it appears in their sidebar.",
    {
        "type": "object",
        "properties": {
            "course_id": {"type": "integer"},
        },
        "required": ["course_id"],
    },
    _subscribe_course,
)


def _unsubscribe_course(user, creator, params):
    course = get_object_or_404(Course, pk=params["course_id"])
    subscription = get_object_or_404(
        CourseSubscription,
        creator_id=creator,
        course_id=course,
        is_active=True,
    )
    subscription.is_active = False
    subscription.save(update_fields=["is_active", "last_edit"])
    _append_course_operation(
        creator, course, CourseOperationTypeChoices.UNSUBSCRIBE
    )
    return {"unsubscribed": True, "course_id": course.id}


register_tool(
    "unsubscribe_course",
    "Remove an active course subscription for the authenticated user.",
    {
        "type": "object",
        "properties": {
            "course_id": {"type": "integer"},
        },
        "required": ["course_id"],
    },
    _unsubscribe_course,
)


def _reorder_courses(user, creator, params):
    ids = params.get("course_ids")
    if not isinstance(ids, list):
        raise ValueError("`course_ids` must be a list of integers.")
    owned = {
        c.id: c
        for c in Course.objects.filter(creator_id=creator)
    }
    new_order = []
    seen = set()
    for raw in ids:
        try:
            cid = int(raw)
        except (TypeError, ValueError):
            continue
        if cid in owned and cid not in seen:
            new_order.append(cid)
            seen.add(cid)
    with transaction.atomic():
        for index, cid in enumerate(new_order, start=1):
            course = owned[cid]
            course.sort_order = index
            course.save(update_fields=["sort_order", "last_edit"])
    return {"reordered": new_order}


register_tool(
    "reorder_courses",
    "Rewrite the sidebar sort order for the authenticated user's "
    "courses. The synthetic uncategorized bucket is rendered "
    "client-side and does not appear in this list.",
    {
        "type": "object",
        "properties": {
            "course_ids": {
                "type": "array",
                "items": {"type": "integer"},
                "description": "Ordered list of course ids; any id not "
                "owned by the user is silently skipped.",
            },
        },
        "required": ["course_ids"],
    },
    _reorder_courses,
)


def _list_course_notes(user, creator, params):
    course = get_object_or_404(Course, pk=params["course_id"])
    notes_qs = visible_course_notes(course, user).order_by("sort_order", "-last_edit")
    return {
        "course_id": course.id,
        "notes": [_note_payload(n) for n in notes_qs[:200]],
    }


register_tool(
    "list_course_notes",
    "List notes that live inside a course. For the owner, returns every "
    "non-deleted note; for other users, only notes flagged "
    "``is_public=True``.",
    {
        "type": "object",
        "properties": {
            "course_id": {"type": "integer"},
        },
        "required": ["course_id"],
    },
    _list_course_notes,
)
