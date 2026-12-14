from datetime import datetime
from django.shortcuts import get_object_or_404
from django.utils import timezone
from rest_framework import permissions, status
from rest_framework.response import Response
from rest_framework.views import APIView
from creators.utils import ensure_creator
from courses.models import Course
from planner.models import CalendarFeed, PlannerEvent
from .models import Note, NoteActivitySession
from .services import DEFAULT_CALENDAR_RANGE_DAYS, build_heatmap_payload, calendar_week_payload, normalize_calendar_url, note_session_payload, planner_event_payload, summarize_calendar_feed

from .api_common import (
    CalendarFeedSerializer,
    CalendarFeedWriteSerializer,
    NoteSessionWriteSerializer,
    NoteSummarySerializer,
    PlannerEventWriteSerializer,
    normalize_planner_event_window,
)


class ActivityApiView(APIView):
    permission_classes = [permissions.AllowAny]

    def get(self, request):
        if not request.user.is_authenticated:
            return Response([])
        notes = Note.objects.filter(
            creator_id__user_id=request.user,
            deleted_at__isnull=True,
        ).select_related("course_id", "creator_id__user_id").order_by("-last_edit")
        return Response(NoteSummarySerializer(notes[:10], many=True, context={"request": request}).data)


class ActivityWeekApiView(APIView):
    permission_classes = [permissions.IsAuthenticated]

    def get(self, request):
        creator = ensure_creator(request.user)
        start_date = request.query_params.get("start_date")
        parsed_start = timezone.localdate()
        if start_date:
            try:
                parsed_start = datetime.fromisoformat(start_date).date()
            except ValueError:
                parsed_start = timezone.localdate()
        day_count = DEFAULT_CALENDAR_RANGE_DAYS
        raw_days = request.query_params.get("days")
        if raw_days:
            try:
                day_count = int(raw_days)
            except ValueError:
                day_count = DEFAULT_CALENDAR_RANGE_DAYS
        return Response(
            calendar_week_payload(
                creator, start_date=parsed_start, day_count=day_count
            )
        )


class HeatmapApiView(APIView):
    permission_classes = [permissions.IsAuthenticated]

    def get(self, request):
        creator = ensure_creator(request.user)
        return Response(build_heatmap_payload(creator))


class PlannerEventListCreateApiView(APIView):
    permission_classes = [permissions.IsAuthenticated]

    def get(self, request):
        creator = ensure_creator(request.user)
        events = PlannerEvent.objects.filter(creator_id=creator)
        # Opt-in extras so the CLI MCP server can mirror the in-backend
        # list_events tool; defaults preserve the original contract
        # (incomplete only, no truncation).
        if request.query_params.get("include_completed") not in ("1", "true"):
            events = events.filter(is_completed=False)
        events = events.order_by("event_date", "title")
        raw_limit = request.query_params.get("limit")
        if raw_limit is not None:
            try:
                events = events[: max(1, min(int(raw_limit), 200))]
            except (TypeError, ValueError):
                pass
        return Response([planner_event_payload(event) for event in events])

    def post(self, request):
        creator = ensure_creator(request.user)
        serializer = PlannerEventWriteSerializer(data=request.data)
        serializer.is_valid(raise_exception=True)
        course = None
        if "course_id" in serializer.validated_data and serializer.validated_data["course_id"] is not None:
            course = get_object_or_404(Course, pk=serializer.validated_data["course_id"])
        event = PlannerEvent.objects.create(
            creator_id=creator,
            course_id=course,
            title=serializer.validated_data["title"],
            event_date=serializer.validated_data["event_date"],
            starts_at=serializer.validated_data.get("starts_at"),
            ends_at=serializer.validated_data.get("ends_at"),
            difficulty_weight=serializer.validated_data.get("difficulty_weight", 1),
            description=serializer.validated_data.get("description") or "",
            is_completed=serializer.validated_data.get("is_completed", False),
            completed_at=serializer.validated_data.get("completed_at"),
            recurrence_freq=serializer.validated_data.get("recurrence_freq", "N"),
            recurrence_interval=serializer.validated_data.get("recurrence_interval", 1),
            recurrence_end_date=serializer.validated_data.get("recurrence_end_date"),
            recurrence_count=serializer.validated_data.get("recurrence_count"),
        )
        normalize_planner_event_window(event)
        if event.is_completed and event.completed_at is None:
            event.completed_at = timezone.now()
            event.save(update_fields=["completed_at", "last_edit"])
        return Response(planner_event_payload(event), status=status.HTTP_201_CREATED)


class PlannerEventDetailApiView(APIView):
    permission_classes = [permissions.IsAuthenticated]

    def patch(self, request, event_id):
        creator = ensure_creator(request.user)
        event = get_object_or_404(PlannerEvent, pk=event_id, creator_id=creator)
        serializer = PlannerEventWriteSerializer(data=request.data, partial=True)
        serializer.is_valid(raise_exception=True)
        for field in [
            "title",
            "event_date",
            "starts_at",
            "ends_at",
            "difficulty_weight",
            "description",
            "is_completed",
            "completed_at",
            "recurrence_freq",
            "recurrence_interval",
            "recurrence_end_date",
            "recurrence_count",
        ]:
            if field in serializer.validated_data:
                setattr(event, field, serializer.validated_data[field])
        if "course_id" in serializer.validated_data:
            course_id = serializer.validated_data["course_id"]
            event.course_id = get_object_or_404(Course, pk=course_id) if course_id is not None else None
        if "is_completed" in serializer.validated_data and serializer.validated_data["is_completed"] is True and event.completed_at is None:
            event.completed_at = timezone.now()
        if "is_completed" in serializer.validated_data and serializer.validated_data["is_completed"] is False:
            event.completed_at = None
        event.save()
        normalize_planner_event_window(event)
        return Response(planner_event_payload(event))


class NoteSessionListCreateApiView(APIView):
    permission_classes = [permissions.IsAuthenticated]

    def get(self, request):
        creator = ensure_creator(request.user)
        sessions = NoteActivitySession.objects.filter(creator_id=creator)
        note_id = request.query_params.get("note_id")
        if note_id:
            sessions = sessions.filter(note_id_id=note_id)
        sessions = sessions.order_by("-started_at", "-id")
        try:
            limit = min(int(request.query_params.get("limit", 50)), 200)
        except (TypeError, ValueError):
            limit = 50
        return Response(
            [note_session_payload(session) for session in sessions[:limit]]
        )

    def post(self, request):
        creator = ensure_creator(request.user)
        serializer = NoteSessionWriteSerializer(data=request.data)
        serializer.is_valid(raise_exception=True)
        note = get_object_or_404(Note, pk=serializer.validated_data["note_id"], creator_id=creator)
        started_at = serializer.validated_data.get("started_at") or timezone.now()
        session = NoteActivitySession.objects.create(
            creator_id=creator,
            note_id=note,
            title=serializer.validated_data.get("title") or note.title,
            summary=serializer.validated_data.get("summary") or (note.description or "")[:255],
            started_at=started_at,
            ended_at=serializer.validated_data.get("ended_at"),
        )
        return Response(note_session_payload(session), status=status.HTTP_201_CREATED)


class NoteSessionDetailApiView(APIView):
    permission_classes = [permissions.IsAuthenticated]

    def patch(self, request, session_id):
        creator = ensure_creator(request.user)
        session = get_object_or_404(NoteActivitySession, pk=session_id, creator_id=creator)
        serializer = NoteSessionWriteSerializer(data=request.data, partial=True)
        serializer.is_valid(raise_exception=True)
        for field in ["title", "summary", "started_at", "ended_at"]:
            if field in serializer.validated_data:
                setattr(session, field, serializer.validated_data[field])
        session.save()
        return Response(note_session_payload(session))


class CalendarFeedListCreateApiView(APIView):
    permission_classes = [permissions.IsAuthenticated]

    def get(self, request):
        creator = ensure_creator(request.user)
        return Response(CalendarFeedSerializer(CalendarFeed.objects.filter(creator_id=creator), many=True).data)

    def post(self, request):
        creator = ensure_creator(request.user)
        serializer = CalendarFeedWriteSerializer(data=request.data)
        serializer.is_valid(raise_exception=True)
        course = None
        if serializer.validated_data.get("course_id") is not None:
            course = get_object_or_404(Course, pk=serializer.validated_data["course_id"])
        # Normalize Google Calendar share URLs to their canonical `.ics` form
        # before persisting. This turns the HTML share link that users most
        # commonly paste into a URL the feed reader can actually consume.
        source_url = serializer.validated_data.get("source_url") or ""
        if source_url:
            source_url = normalize_calendar_url(source_url)
        feed = CalendarFeed.objects.create(
            creator_id=creator,
            course_id=course,
            title=serializer.validated_data["title"],
            source_kind=serializer.validated_data.get("source_kind", "I"),
            source_url=source_url,
            raw_ical=serializer.validated_data.get("raw_ical") or "",
            is_enabled=serializer.validated_data.get("is_enabled", True),
        )
        # Parse the feed once now so the client can show an import-result
        # modal (success + a short list of events, or a readable error)
        # instead of silently rendering zero events.
        payload = CalendarFeedSerializer(feed).data
        payload["import_summary"] = summarize_calendar_feed(feed)
        return Response(payload, status=status.HTTP_201_CREATED)


class CalendarFeedDetailApiView(APIView):
    permission_classes = [permissions.IsAuthenticated]

    def patch(self, request, feed_id):
        creator = ensure_creator(request.user)
        feed = get_object_or_404(CalendarFeed, pk=feed_id, creator_id=creator)
        serializer = CalendarFeedWriteSerializer(data=request.data, partial=True)
        serializer.is_valid(raise_exception=True)
        for field in ["title", "source_kind", "source_url", "raw_ical", "is_enabled"]:
            if field in serializer.validated_data:
                setattr(feed, field, serializer.validated_data[field])
        if "course_id" in serializer.validated_data:
            course_id = serializer.validated_data["course_id"]
            feed.course_id = get_object_or_404(Course, pk=course_id) if course_id is not None else None
        feed.save()
        return Response(CalendarFeedSerializer(feed).data)

    def delete(self, request, feed_id):
        creator = ensure_creator(request.user)
        feed = get_object_or_404(CalendarFeed, pk=feed_id, creator_id=creator)
        feed.delete()
        return Response(status=status.HTTP_204_NO_CONTENT)
