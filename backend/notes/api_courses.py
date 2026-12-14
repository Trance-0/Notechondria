import logging
import io
from django.contrib.auth.models import User
from django.core.management import call_command
from django.db import transaction
from django.db.models import Count, Q
from django.http import JsonResponse
from django.shortcuts import get_object_or_404
from django.utils import timezone
from rest_framework import permissions, serializers, status
from rest_framework.response import Response
from rest_framework.views import APIView
from creators.utils import ensure_creator
from courses.models import Course, CourseOperationTypeChoices, CourseSubscription
from planner.models import PlannerEvent
from .models import Note
from .services import build_heatmap_payload, planner_event_payload, CourseGitError, apply_course_git_binding, course_git_payload, unlink_course_git

from .api_common import (
    CourseSerializer,
    CourseWriteSerializer,
    NoteSummarySerializer,
    active_subscription_map,
    append_course_operation,
    course_sort_key,
    unique_course_slug,
)

logger = logging.getLogger("notechondria.notes")


class FrontPageApiView(APIView):
    permission_classes = [permissions.AllowAny]

    @staticmethod
    def health(request):
        return JsonResponse({"status": "ok"})

    def get(self, request):
        creator = ensure_creator(request.user) if request.user.is_authenticated else None
        subscription_map = active_subscription_map(creator)
        # 0.1.180: the "recent public courses" carousel only surfaces
        # courses that actually have public content. Previously it listed
        # EVERY course row, so stale personal buckets (e.g. the pre-0.1.120
        # editor "Inbox" template) leaked onto everyone's front page.
        courses = list(
            Course.objects.select_related("creator_id__user_id")
            .prefetch_related("media_items")
            .annotate(
                _subscriber_count=Count(
                    "subscriptions", filter=Q(subscriptions__is_active=True),
                ),
                _public_note_count=Count(
                    "notes",
                    filter=Q(notes__is_public=True, notes__deleted_at__isnull=True),
                ),
            )
            .filter(_public_note_count__gt=0)
        )
        courses.sort(key=lambda course: course_sort_key(course, subscription_map))
        carousel_courses = courses[:6]
        # 0.1.120: with `Course.is_default` removed, the carousel's
        # "default" slot is just the top-sorted course (or None when
        # the user has no categories yet — the SPA falls back to its
        # synthetic uncategorized bucket).
        default_course = carousel_courses[0] if carousel_courses else None
        recommended_notes = Note.objects.filter(
            is_public=True,
            deleted_at__isnull=True,
        ).select_related("course_id", "creator_id__user_id").order_by("-last_edit")[:12]
        serializer_context = {
            "request": request,
            "subscription_map": subscription_map,
        }
        carousel_data = CourseSerializer(carousel_courses, many=True, context=serializer_context).data
        recommended_data = NoteSummarySerializer(
            recommended_notes, many=True, context={"request": request},
        ).data
        payload = {
            "default_course": CourseSerializer(default_course, context=serializer_context).data if default_course else None,
            "carousel_courses": carousel_data,
            "recent_notes": recommended_data[:6],
            "recommended_notes": recommended_data,
            "collections": carousel_data,
        }
        if request.user.is_authenticated:
            # A full year of past activity (plus ~4 weeks of planned load)
            # so a wide window can render more history and fill the row;
            # the frontend trims to the most-recent weeks that fit.
            payload["heatmap"] = build_heatmap_payload(
                ensure_creator(request.user), days_before=364, days_after=28
            )
            payload["upcoming_events"] = [
                planner_event_payload(event)
                for event in PlannerEvent.objects.filter(
                    creator_id=ensure_creator(request.user),
                    event_date__gte=timezone.localdate(),
                    is_completed=False,
                ).order_by("event_date", "title")[:8]
            ]
        return Response(payload)


class CourseListApiView(APIView):
    permission_classes = [permissions.AllowAny]

    def get(self, request):
        creator = ensure_creator(request.user) if request.user.is_authenticated else None
        # Lazy-on-request sync: flush any of this owner's bound courses
        # whose debounce has elapsed. Best-effort — never blocks the list.
        if creator is not None:
            try:
                from courses.git_service import flush_due_course_syncs

                flush_due_course_syncs(creator)
            except Exception:  # noqa: BLE001 - sync must never break course listing
                logger.exception("Lazy course-git flush failed during course list")
        subscription_map = active_subscription_map(creator)
        courses = list(
            Course.objects.select_related("creator_id__user_id")
            .prefetch_related("media_items")
            .annotate(_subscriber_count=Count(
                "subscriptions", filter=Q(subscriptions__is_active=True),
            ))
            .all()
        )
        courses.sort(key=lambda course: course_sort_key(course, subscription_map))
        return Response(
            CourseSerializer(
                courses,
                many=True,
                context={"request": request, "subscription_map": subscription_map},
            ).data
        )

    def post(self, request):
        if not request.user.is_authenticated:
            return Response(
                {"detail": (
                    "Cannot create category: "
                    "Backend.Notes.Courses/create \u2014 "
                    "request has no authenticated user."
                )},
                status=status.HTTP_401_UNAUTHORIZED,
            )
        creator = ensure_creator(request.user)
        serializer = CourseWriteSerializer(data=request.data)
        serializer.is_valid(raise_exception=True)
        title = serializer.validated_data["title"].strip()
        description = serializer.validated_data.get("description") or ""
        client_course_id = serializer.validated_data.get("client_course_id") or None
        existing = None
        if client_course_id:
            existing = Course.objects.filter(
                creator_id=creator,
                client_course_id=client_course_id,
            ).first()
        icon = serializer.validated_data.get("icon")
        # Name-uniqueness guard. Categories are user-scoped; the
        # same creator may not have two courses with the same
        # title (case-insensitive). The upsert path skips the
        # check against itself when only renaming, so we exclude
        # `existing.id`.
        #
        # 0.1.120: the special "Inbox is globally unique per user;
        # silently get-or-create on collision" branch was retired
        # along with ``Course.is_default``. "Inbox" is no longer
        # reserved \u2014 if the user really wants a category named
        # Inbox they get the standard 400-on-duplicate behaviour.
        # The actual uncategorized bucket lives entirely on the
        # frontend (any Note with ``course_id IS NULL``).
        duplicate_qs = Course.objects.filter(
            creator_id=creator,
            title__iexact=title,
        )
        if existing is not None:
            duplicate_qs = duplicate_qs.exclude(pk=existing.pk)
        duplicate = duplicate_qs.first()
        if duplicate is not None:
            return Response(
                {"detail": (
                    "Cannot create category: "
                    "Backend.Notes.Courses/create \u2014 "
                    f"a category named '{title}' already exists for this user."
                )},
                status=status.HTTP_400_BAD_REQUEST,
            )
        if existing is not None:
            existing.title = title
            existing.description = description
            update_fields = ["title", "description", "last_edit"]
            if "icon" in serializer.validated_data:
                existing.icon = icon
                update_fields.append("icon")
            existing.save(update_fields=update_fields)
            course = existing
            response_status = status.HTTP_200_OK
        else:
            course = Course.objects.create(
                creator_id=creator,
                client_course_id=client_course_id,
                slug=unique_course_slug(title, fallback="local-course"),
                title=title,
                description=description,
                icon=icon,
            )
            response_status = status.HTTP_201_CREATED
        subscription_map = active_subscription_map(creator)
        return Response(
            CourseSerializer(
                course,
                context={"request": request, "subscription_map": subscription_map},
            ).data,
            status=response_status,
        )


class CourseDetailApiView(APIView):
    permission_classes = [permissions.AllowAny]

    def get(self, request, course_id):
        creator = ensure_creator(request.user) if request.user.is_authenticated else None
        subscription_map = active_subscription_map(creator)
        course = get_object_or_404(
            Course.objects.select_related("creator_id__user_id").prefetch_related("media_items"),
            pk=course_id,
        )
        return Response(
            CourseSerializer(
                course,
                context={"request": request, "subscription_map": subscription_map},
            ).data
        )

    def patch(self, request, course_id):
        if not request.user.is_authenticated:
            return Response(
                {"detail": (
                    "Cannot update category: "
                    "Backend.Notes.Courses/update \u2014 "
                    "request has no authenticated user."
                )},
                status=status.HTTP_401_UNAUTHORIZED,
            )
        creator = ensure_creator(request.user)
        course = get_object_or_404(Course, pk=course_id)
        if course.creator_id_id != creator.id:
            return Response(
                {"detail": (
                    "Cannot update category: "
                    "Backend.Notes.Courses/update \u2014 "
                    "category is owned by a different creator."
                )},
                status=status.HTTP_403_FORBIDDEN,
            )
        # 0.1.120: name-based protection of "Inbox" was retired.
        # Categories are now freely renameable \u2014 duplicate-title
        # collisions still 400 (categories are case-insensitively
        # unique per creator), but no title is reserved.
        serializer = CourseWriteSerializer(data=request.data, partial=True)
        serializer.is_valid(raise_exception=True)
        new_title = (
            serializer.validated_data["title"].strip()
            if "title" in serializer.validated_data
            else None
        )
        if new_title is not None and new_title != course.title:
            duplicate = (
                Course.objects.filter(creator_id=creator, title__iexact=new_title)
                .exclude(pk=course.pk)
                .exists()
            )
            if duplicate:
                return Response(
                    {"detail": (
                        "Cannot update category: "
                        "Backend.Notes.Courses/update \u2014 "
                        f"a category named '{new_title}' already exists."
                    )},
                    status=status.HTTP_400_BAD_REQUEST,
                )
            course.title = new_title
        if "description" in serializer.validated_data:
            course.description = serializer.validated_data.get("description") or ""
        if "icon" in serializer.validated_data:
            course.icon = serializer.validated_data.get("icon")
        if "color_hue" in serializer.validated_data:
            course.color_hue = serializer.validated_data.get("color_hue")
        course.save()
        subscription_map = active_subscription_map(creator)
        return Response(
            CourseSerializer(
                course,
                context={"request": request, "subscription_map": subscription_map},
            ).data
        )

    def delete(self, request, course_id):
        if not request.user.is_authenticated:
            return Response(
                {"detail": (
                    "Cannot delete category: "
                    "Backend.Notes.Courses/delete \u2014 "
                    "request has no authenticated user."
                )},
                status=status.HTTP_401_UNAUTHORIZED,
            )
        creator = ensure_creator(request.user)
        course = get_object_or_404(Course, pk=course_id)
        if course.creator_id_id != creator.id:
            return Response(
                {"detail": (
                    "Cannot delete category: "
                    "Backend.Notes.Courses/delete \u2014 "
                    "category is owned by a different creator."
                )},
                status=status.HTTP_403_FORBIDDEN,
            )
        # 0.1.120: any category may be deleted \u2014 including one titled
        # "Inbox", which is no longer reserved. Notes whose category is
        # deleted fall to ``course_id IS NULL`` automatically because
        # ``Note.course_id`` is ``on_delete=SET_NULL``; the SPA's
        # synthetic uncategorized bucket picks them up. No manual
        # reassignment needed.
        course.delete()
        return Response(status=status.HTTP_204_NO_CONTENT)


class CourseTransferApiView(APIView):
    """Owner-only: hand a course to another creator (#11). The recipient is
    named by username or email. The course's notes keep their own
    ``creator_id`` (co-authored notes stay with their original authors);
    only the course's ownership moves. Any GitHub binding is cleared,
    because it points at the previous owner's repo, which the new owner
    cannot push to."""

    permission_classes = [permissions.IsAuthenticated]

    def post(self, request, course_id):
        creator = ensure_creator(request.user)
        course = get_object_or_404(Course, pk=course_id)
        if course.creator_id_id != creator.id:
            return Response(
                {"detail": (
                    "Cannot transfer course: "
                    "Backend.Notes.Courses/transfer — "
                    "course is owned by a different creator."
                )},
                status=status.HTTP_403_FORBIDDEN,
            )
        target_key = str(
            request.data.get("target")
            or request.data.get("username")
            or request.data.get("email")
            or ""
        ).strip()
        if not target_key:
            return Response(
                {"detail": (
                    "Cannot transfer course: "
                    "Backend.Notes.Courses/transfer — "
                    "no target username or email was provided."
                )},
                status=status.HTTP_400_BAD_REQUEST,
            )
        target_user = (
            User.objects.filter(
                Q(username__iexact=target_key) | Q(email__iexact=target_key)
            )
            .order_by("id")
            .first()
        )
        if target_user is None:
            return Response(
                {"detail": (
                    "Cannot transfer course: "
                    "Backend.Notes.Courses/transfer — "
                    f"no user matches '{target_key}'."
                )},
                status=status.HTTP_404_NOT_FOUND,
            )
        if target_user.id == request.user.id:
            return Response(
                {"detail": (
                    "Cannot transfer course: "
                    "Backend.Notes.Courses/transfer — "
                    "you already own this course."
                )},
                status=status.HTTP_400_BAD_REQUEST,
            )
        target_creator = ensure_creator(target_user)
        # Category titles are case-insensitively unique per creator
        # (mirrors the PATCH guard). Refuse rather than hand the recipient
        # a colliding pair they then cannot rename cleanly.
        collision = (
            Course.objects.filter(
                creator_id=target_creator, title__iexact=course.title
            )
            .exclude(pk=course.pk)
            .exists()
        )
        if collision:
            return Response(
                {"detail": (
                    "Cannot transfer course: "
                    "Backend.Notes.Courses/transfer — "
                    f"the recipient already has a category named "
                    f"'{course.title}'. Rename this course first."
                )},
                status=status.HTTP_409_CONFLICT,
            )
        previous_owner = creator
        had_git_repo = bool(course.git_repo)
        with transaction.atomic():
            course.creator_id = target_creator
            # `client_course_id` was the previous owner's device-local id;
            # it is meaningless to the recipient and would collide with
            # their unique (creator, client_course_id) key, so drop it.
            course.client_course_id = None
            # Clear the GitHub binding: it targets the previous owner's
            # repo, which the recipient has no push access to.
            course.git_repo = None
            course.git_sync_enabled = False
            course.git_pending_since = None
            course.git_last_sync_error = None
            course.save()
        logger.info(
            "Course ownership transfer: Backend.Notes.Courses/transfer — "
            "course id=%s '%s' moved from %s to %s%s.",
            course.id, course.title,
            previous_owner.user_id.username, target_user.username,
            " (git binding cleared)" if had_git_repo else "",
        )
        subscription_map = active_subscription_map(target_creator)
        payload = CourseSerializer(
            course,
            context={"request": request, "subscription_map": subscription_map},
        ).data
        payload["git_binding_cleared"] = had_git_repo
        return Response(payload, status=status.HTTP_200_OK)


class CourseGitWriteSerializer(serializers.Serializer):
    """Shapes the git-binding payload; the repo `owner/name` form is
    validated in the service (`apply_course_git_binding`)."""

    repo = serializers.CharField(max_length=255, required=False, allow_blank=True)
    branch = serializers.CharField(max_length=255, required=False, allow_blank=True)
    sync_enabled = serializers.BooleanField(required=False)
    sync_timeout_minutes = serializers.IntegerField(
        min_value=1, max_value=1440, required=False
    )


class CourseGitBindingApiView(APIView):
    """Owner-only CRUD for a course's GitHub binding (the backend stays the
    source of truth; this only stores where to mirror to and how eagerly).

    - GET returns the binding config.
    - PUT binds / updates it (repo, branch, sync toggle, debounce minutes)
      and, when a repo is set, arms the lazy-sync debounce.
    - DELETE unlinks (clears the repo and disables sync).

    Every mutation writes a CourseOperationLog row so the owner gets the
    effective import/bind/unlink log they asked for."""

    permission_classes = [permissions.IsAuthenticated]

    def _owned_course(self, request, course_id):
        creator = ensure_creator(request.user)
        course = get_object_or_404(Course, pk=course_id)
        if course.creator_id_id != creator.id:
            return creator, course, Response(
                {"detail": (
                    "Cannot change git binding: "
                    "Backend.Notes.Courses.Git/bind — "
                    "category is owned by a different creator."
                )},
                status=status.HTTP_403_FORBIDDEN,
            )
        return creator, course, None

    def get(self, request, course_id):
        _creator, course, error = self._owned_course(request, course_id)
        if error is not None:
            return error
        return Response(course_git_payload(course))

    def put(self, request, course_id):
        creator, course, error = self._owned_course(request, course_id)
        if error is not None:
            return error
        serializer = CourseGitWriteSerializer(data=request.data)
        serializer.is_valid(raise_exception=True)
        data = serializer.validated_data
        # Only forward fields the client actually sent (so a bare tweak of
        # one field doesn't reset the others).
        kwargs = {key: data[key] for key in (
            "repo", "branch", "sync_enabled", "sync_timeout_minutes",
        ) if key in data}
        try:
            payload = apply_course_git_binding(creator, course, **kwargs)
        except CourseGitError as exc:
            return Response({"detail": str(exc)}, status=status.HTTP_400_BAD_REQUEST)
        return Response(payload)

    def delete(self, request, course_id):
        creator, course, error = self._owned_course(request, course_id)
        if error is not None:
            return error
        return Response(unlink_course_git(creator, course))


class CourseGitImportApiView(APIView):
    """Owner-only: pull the bound repo's markdown into this course's notes
    via the course-repo adapter. Idempotent (notes matched by git_path)."""

    permission_classes = [permissions.IsAuthenticated]

    def post(self, request, course_id):
        from courses.git_service import CourseGitServiceError, import_course_from_repo

        creator = ensure_creator(request.user)
        course = get_object_or_404(Course, pk=course_id)
        if course.creator_id_id != creator.id:
            return Response(
                {"detail": (
                    "Cannot import: Backend.Notes.Courses.Git/import — "
                    "category is owned by a different creator."
                )},
                status=status.HTTP_403_FORBIDDEN,
            )
        try:
            summary = import_course_from_repo(course)
        except CourseGitServiceError as exc:
            return Response({"detail": str(exc)}, status=status.HTTP_400_BAD_REQUEST)
        return Response(summary)


class CourseGitSyncApiView(APIView):
    """Owner-only: explicitly push this course's notes to its bound repo
    now (the "sync now" button). Lazy sync also fires this on idle."""

    permission_classes = [permissions.IsAuthenticated]

    def post(self, request, course_id):
        from courses.git_service import CourseGitServiceError, sync_course_to_repo

        creator = ensure_creator(request.user)
        course = get_object_or_404(Course, pk=course_id)
        if course.creator_id_id != creator.id:
            return Response(
                {"detail": (
                    "Cannot sync: Backend.Notes.Courses.Git/sync — "
                    "category is owned by a different creator."
                )},
                status=status.HTTP_403_FORBIDDEN,
            )
        try:
            summary = sync_course_to_repo(course)
        except CourseGitServiceError as exc:
            return Response({"detail": str(exc)}, status=status.HTTP_400_BAD_REQUEST)
        return Response(summary)


class CourseReorderApiView(APIView):
    """Accepts an ordered list of course ids and rewrites their `sort_order`
    so the user's preferred arrangement survives across sessions."""

    permission_classes = [permissions.IsAuthenticated]

    def post(self, request):
        creator = ensure_creator(request.user)
        ids = request.data.get("course_ids")
        if not isinstance(ids, list):
            return Response(
                {"detail": "`course_ids` must be a list of integers."},
                status=status.HTTP_400_BAD_REQUEST,
            )
        # 0.1.120: every owned category is reorderable. The synthetic
        # uncategorized bucket lives entirely on the frontend and isn't
        # represented as a Course row, so it never shows up in this
        # query and the SPA pins it client-side.
        owned = {
            c.id: c
            for c in Course.objects.filter(creator_id=creator)
        }
        # Tolerate garbage entries: non-int-ish items are skipped silently so a
        # transient client bug can't brick a reorder request. Only ids that map
        # to courses owned by this creator survive.
        new_order = []
        seen = set()
        for raw in ids:
            try:
                course_id = int(raw)
            except (TypeError, ValueError):
                continue
            if course_id in owned and course_id not in seen:
                new_order.append(course_id)
                seen.add(course_id)
        with transaction.atomic():
            # Rewrite sort_order for every course in the list. Start at 1 so
            # zero remains the "unset" marker for course_sort_key.
            for index, course_id in enumerate(new_order, start=1):
                course = owned[course_id]
                course.sort_order = index
                course.save(update_fields=["sort_order", "last_edit"])
        subscription_map = active_subscription_map(creator)
        courses = list(
            Course.objects.select_related("creator_id__user_id")
            .prefetch_related("media_items")
            .filter(creator_id=creator)
        )
        courses.sort(key=lambda course: course_sort_key(course, subscription_map))
        return Response(
            CourseSerializer(
                courses,
                many=True,
                context={"request": request, "subscription_map": subscription_map},
            ).data
        )


class CourseNotesApiView(APIView):
    permission_classes = [permissions.AllowAny]

    def get(self, request, course_id):
        course = get_object_or_404(Course, pk=course_id)
        # 0.1.188: imported courses read top-to-bottom. `sort_order` is 0
        # for natively-created notes, so those still fall back to pure
        # recency via the secondary key (unchanged behaviour).
        notes = (
            course.notes.filter(deleted_at__isnull=True)
            .select_related("course_id", "creator_id__user_id")
            .order_by("sort_order", "-last_edit")
        )
        if (
            not request.user.is_authenticated
            or course.creator_id is None
            or course.creator_id.user_id_id != request.user.id
        ):
            # Non-owners only see notes flagged ``is_public=True``.
            # Pre-0.1.83 promoted "default-course" notes to the public
            # feed; that rule was removed there and never reinstated.
            notes = notes.filter(is_public=True)
        # 0.1.185: lazy loading for large (e.g. git-imported) courses.
        # With `limit` the response is a page envelope; without it the
        # legacy bare list is preserved so older clients keep working.
        limit = request.query_params.get("limit")
        if limit is not None:
            try:
                page_size = max(1, min(int(limit), 100))
                offset = max(0, int(request.query_params.get("offset", "0") or 0))
            except ValueError:
                return Response(
                    {"detail": (
                        "Cannot list category notes: "
                        "Backend.Notes.Courses/notes — "
                        "`limit`/`offset` must be integers."
                    )},
                    status=status.HTTP_400_BAD_REQUEST,
                )
            total = notes.count()
            rows = notes[offset:offset + page_size]
            return Response({
                "results": NoteSummarySerializer(
                    rows, many=True, context={"request": request},
                ).data,
                "total": total,
                "offset": offset,
                "limit": page_size,
                "has_more": offset + page_size < total,
            })
        return Response(
            NoteSummarySerializer(notes, many=True, context={"request": request}).data
        )


class TemplateCourseRestoreApiView(APIView):
    permission_classes = [permissions.IsAdminUser]

    def post(self, request):
        buffer = io.StringIO()
        # This endpoint is the explicit "restore the demo/template courses"
        # admin action, so it opts into the sample catalog that the default
        # bootstrap now skips.
        call_command("bootstrap_platform", with_sample_content=True, stdout=buffer)
        creator = ensure_creator(request.user)
        subscription_map = active_subscription_map(creator)
        courses = list(
            Course.objects.select_related("creator_id__user_id")
            .prefetch_related("media_items")
            .all()
        )
        courses.sort(key=lambda course: course_sort_key(course, subscription_map))
        return Response(
            {
                "message": "Template courses restored.",
                "log": buffer.getvalue(),
                "courses": CourseSerializer(
                    courses,
                    many=True,
                    context={"request": request, "subscription_map": subscription_map},
                ).data,
            }
        )


class CourseSubscribeApiView(APIView):
    permission_classes = [permissions.IsAuthenticated]

    def post(self, request, course_id):
        creator = ensure_creator(request.user)
        course = get_object_or_404(Course, pk=course_id)
        subscription, created = CourseSubscription.objects.get_or_create(
            creator_id=creator,
            course_id=course,
            defaults={"is_active": True, "is_private": False, "subscribed_at": timezone.now()},
        )
        if not created:
            subscription.is_active = True
            subscription.is_private = False
            subscription.subscribed_at = timezone.now()
            subscription.save(update_fields=["is_active", "is_private", "subscribed_at", "last_edit"])
        append_course_operation(creator, course, CourseOperationTypeChoices.SUBSCRIBE)
        subscription_map = active_subscription_map(creator)
        return Response(
            CourseSerializer(
                course,
                context={"request": request, "subscription_map": subscription_map},
            ).data
        )

    def delete(self, request, course_id):
        creator = ensure_creator(request.user)
        course = get_object_or_404(Course, pk=course_id)
        subscription = get_object_or_404(
            CourseSubscription,
            creator_id=creator,
            course_id=course,
            is_active=True,
        )
        subscription.is_active = False
        subscription.save(update_fields=["is_active", "last_edit"])
        append_course_operation(creator, course, CourseOperationTypeChoices.UNSUBSCRIBE)
        subscription_map = active_subscription_map(creator)
        return Response(
            CourseSerializer(
                course,
                context={"request": request, "subscription_map": subscription_map},
            ).data
        )


class CourseSubscribePrivateApiView(APIView):
    permission_classes = [permissions.IsAuthenticated]

    def post(self, request, course_id):
        creator = ensure_creator(request.user)
        course = get_object_or_404(Course, pk=course_id)
        subscription, created = CourseSubscription.objects.get_or_create(
            creator_id=creator,
            course_id=course,
            defaults={"is_active": True, "is_private": True, "subscribed_at": timezone.now()},
        )
        if not created:
            subscription.is_active = True
            subscription.is_private = True
            subscription.subscribed_at = timezone.now()
            subscription.save(update_fields=["is_active", "is_private", "subscribed_at", "last_edit"])
        append_course_operation(creator, course, CourseOperationTypeChoices.SUBSCRIBE)
        subscription_map = active_subscription_map(creator)
        return Response(
            CourseSerializer(
                course,
                context={"request": request, "subscription_map": subscription_map},
            ).data
        )


class CourseOpenApiView(APIView):
    permission_classes = [permissions.IsAuthenticated]

    def post(self, request, course_id):
        creator = ensure_creator(request.user)
        course = get_object_or_404(Course, pk=course_id)
        subscription = get_object_or_404(
            CourseSubscription,
            creator_id=creator,
            course_id=course,
            is_active=True,
        )
        subscription.last_opened_at = timezone.now()
        subscription.save(update_fields=["last_opened_at", "last_edit"])
        append_course_operation(creator, course, CourseOperationTypeChoices.OPEN)
        subscription_map = active_subscription_map(creator)
        return Response(
            CourseSerializer(
                course,
                context={"request": request, "subscription_map": subscription_map},
            ).data
        )
