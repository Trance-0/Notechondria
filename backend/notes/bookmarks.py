"""Private, account-scoped bookmarks. Reading history stays on the device."""
from django.db import transaction
from django.db.models import Q
from rest_framework import permissions, serializers
from rest_framework.response import Response
from rest_framework.views import APIView

from courses.models import CourseSubscription
from creators.utils import ensure_creator
from .api_common import NoteSummarySerializer
from .models import Bookmark, Note


class BookmarkChanges(serializers.Serializer):
    add = serializers.ListField(child=serializers.IntegerField(min_value=1), default=list, max_length=500)
    remove = serializers.ListField(child=serializers.IntegerField(min_value=1), default=list, max_length=500)


def readable_notes(creator):
    """Apply the same visibility as can_access_note, including active subscriptions."""
    subscriptions = CourseSubscription.objects.filter(creator_id=creator, is_active=True)
    return Note.objects.filter(
        Q(creator_id=creator) | Q(is_public=True) | Q(course_id__in=subscriptions.values("course_id")),
        deleted_at__isnull=True,
    )


class BookmarksApiView(APIView):
    permission_classes = [permissions.IsAuthenticated]

    def get(self, request):
        creator = ensure_creator(request.user)
        notes = (
            readable_notes(creator)
            .filter(bookmarks__creator=creator)
            .select_related("course_id", "creator_id__user_id", "source_note")
            .order_by("-bookmarks__created_at", "-bookmarks__id")
        )
        return Response(NoteSummarySerializer(notes, many=True, context={"request": request}).data)

    @transaction.atomic
    def patch(self, request):
        changes = BookmarkChanges(data=request.data)
        changes.is_valid(raise_exception=True)
        creator = ensure_creator(request.user)
        data = changes.validated_data
        Bookmark.objects.filter(creator=creator, note_id__in=data["remove"]).delete()
        # A stale device may refer to deleted or newly private notes. Skip
        # those ids without revealing whether they exist to the caller.
        ids = readable_notes(creator).filter(pk__in=data["add"]).values_list("pk", flat=True)
        Bookmark.objects.bulk_create(
            [Bookmark(creator=creator, note_id=pk) for pk in ids], ignore_conflicts=True,
        )
        return self.get(request)
