import logging
import json
from datetime import timedelta
from django.db.models import Count, Q
from django.shortcuts import get_object_or_404
from django.utils import timezone
from rest_framework import permissions, serializers, status
from rest_framework.response import Response
from rest_framework.views import APIView
from creators.utils import ensure_creator
from notechondria.utils import generate_unique_id
from courses.models import Course
from planner.models import HeatmapActivityTypeChoices
from .mark_down_parser import clean_block_string
from .models import Note, NoteAttachment, NoteBlock, NoteVersion, NoteIndex, RecycleBinEntry
from .services import block_word_count, note_word_count, note_markdown, record_note_activity, restore_note_version, snapshot_note_version

from .api_common import (
    BlockWriteSerializer,
    NoteBlockSerializer,
    NoteDetailSerializer,
    NoteSummarySerializer,
    NoteVersionSerializer,
    NoteWriteSerializer,
    ReorderSerializer,
    absolute_media_url,
    arm_course_sync,
    can_access_note,
    create_blocks_from_markdown,
    deleted_note_summary_payload,
    markdown_from_blocks,
    note_search_score,
    replace_note_blocks,
    replace_note_blocks_from_payload,
    require_note_access,
    sync_note_content_from_blocks,
)

logger = logging.getLogger("notechondria.notes")


class NoteListCreateApiView(APIView):
    def get_permissions(self):
        if self.request.method == 'GET':
            return [permissions.AllowAny()]
        return [permissions.IsAuthenticated()]

    def get(self, request):
        creator = ensure_creator(request.user) if request.user.is_authenticated else None
        course_id = request.query_params.get("course_id")
        query = request.query_params.get("q", "").strip()
        # scope filter, applied before pagination:
        #   personal (default) — own notes, both private and public.
        #   private            — own notes, private only.
        #   public             — own notes, public only.
        #   all                — own notes plus public notes from any other
        #                        user; widens the result set for cross-user
        #                        discovery.
        # Anonymous users always see public notes only, regardless of the
        # requested scope.
        scope = request.query_params.get("scope", "personal").strip().lower()
        # sort: newest (default) | oldest | popular (most study sessions).
        # window: recency filter on date_created in days — 3 / 7 / 30 / 365,
        #   or "all" (default) for no time bound. "Most popular in 1 week"
        #   = sort=popular + window=7.
        sort = request.query_params.get("sort", "newest").strip().lower()
        window = request.query_params.get("window", "all").strip().lower()
        limit = request.query_params.get("limit")
        offset = int(request.query_params.get("offset", "0") or 0)
        notes = Note.objects.filter(
            deleted_at__isnull=True,
        ).select_related("course_id", "creator_id__user_id")
        window_days = {"3": 3, "7": 7, "30": 30, "365": 365}.get(window)
        if window_days is not None:
            notes = notes.filter(
                date_created__gte=timezone.now() - timedelta(days=window_days)
            )
        if creator is None:
            notes = notes.filter(is_public=True)
        elif scope == "all":
            notes = notes.filter(
                Q(creator_id=creator) | Q(is_public=True),
            )
        elif scope == "private":
            notes = notes.filter(creator_id=creator, is_public=False)
        elif scope == "public":
            notes = notes.filter(creator_id=creator, is_public=True)
        else:
            # personal — default fallthrough; also handles unknown scope
            # values defensively (treat anything we don't recognize as
            # personal so a stale frontend doesn't break with a 400).
            notes = notes.filter(creator_id=creator)
        # `course_id=none` (also `null` / `uncategorized`) means "notes in
        # no category at all" — the editor's Inbox folder (0.1.190).
        # Previously only a truthy numeric id filtered anything, so the
        # Inbox, which has no id, fell through to the unfiltered list and
        # showed every note the user owned, categorised ones included.
        if course_id:
            if str(course_id).strip().lower() in ("none", "null", "uncategorized"):
                notes = notes.filter(course_id__isnull=True)
            else:
                notes = notes.filter(course_id_id=course_id)
        if query:
            ranked_notes = []
            for note in notes:
                score = note_search_score(note, query)
                if score is None:
                    continue
                ranked_notes.append((score[0], timezone.localtime(note.last_edit), note))
            ranked_notes.sort(key=lambda item: (-item[0], -item[1].timestamp(), item[2].title.lower()))
            notes = [item[2] for item in ranked_notes]
        elif sort == "oldest":
            notes = list(notes.order_by("date_created", "id"))
        elif sort == "popular":
            notes = list(
                notes.annotate(_session_count=Count("activity_sessions"))
                .order_by("-_session_count", "-date_created", "id")
            )
        else:
            # newest (default) — also the fallthrough for unknown sort values.
            notes = list(notes.order_by("-date_created", "-id"))
        if limit is not None:
            page_size = max(1, min(int(limit), 100))
            total = len(notes)
            rows = notes[offset: offset + page_size]
            return Response(
                {
                    "results": NoteSummarySerializer(
                        rows,
                        many=True,
                        context={"request": request},
                    ).data,
                    "total": total,
                    "offset": offset,
                    "limit": page_size,
                    "has_more": offset + page_size < total,
                }
            )
        return Response(NoteSummarySerializer(notes, many=True, context={"request": request}).data)

    def post(self, request):
        serializer = NoteWriteSerializer(data=request.data)
        serializer.is_valid(raise_exception=True)
        creator = ensure_creator(request.user)
        course = None
        if serializer.validated_data.get("course_id"):
            course = get_object_or_404(Course, pk=serializer.validated_data["course_id"])
        client_draft_id = serializer.validated_data.get("client_draft_id") or None
        existing = None
        if client_draft_id:
            existing = Note.objects.filter(
                creator_id=creator,
                client_draft_id=client_draft_id,
            ).first()
        if existing is not None:
            note = existing
            note.deleted_at = None
            note.course_id = course
            note.title = serializer.validated_data["title"]
            note.description = serializer.validated_data.get("description") or ""
            note.is_public = serializer.validated_data.get("is_public", False)
            note.content = serializer.validated_data.get("content") or serializer.validated_data.get("markdown") or ""
            note.metadata_json = serializer.validated_data.get("metadata_json") or ""
            if "custom_meta" in serializer.validated_data:
                note.custom_meta = serializer.validated_data.get("custom_meta") or ""
            note.editor_mode = serializer.validated_data.get("editor_mode") or creator.editor_mode
            note.save()
            RecycleBinEntry.objects.filter(creator_id=creator, note_id=note).delete()
        else:
            source_note = None
            source_uuid = serializer.validated_data.get("source_note_uuid")
            if source_uuid:
                source_note = Note.objects.filter(uuid=source_uuid, deleted_at__isnull=True).first()
            note = Note.objects.create(
                creator_id=creator,
                course_id=course,
                sharing_id=generate_unique_id(Note, "sharing_id"),
                title=serializer.validated_data["title"],
                description=serializer.validated_data.get("description") or "",
                is_public=serializer.validated_data.get("is_public", False),
                content=serializer.validated_data.get("content") or serializer.validated_data.get("markdown") or "",
                metadata_json=serializer.validated_data.get("metadata_json") or "",
                custom_meta=serializer.validated_data.get("custom_meta") or "",
                client_draft_id=client_draft_id,
                editor_mode=serializer.validated_data.get("editor_mode") or creator.editor_mode,
                note_type=serializer.validated_data.get("note_type", "N"),
                source_note=source_note,
            )
        block_rows = serializer.validated_data.get("blocks")
        if block_rows:
            replace_note_blocks_from_payload(note, creator, block_rows)
        elif existing is not None:
            replace_note_blocks(
                note=note,
                creator=creator,
                markdown=note.content or note.description or note.title,
            )
        else:
            create_blocks_from_markdown(
                note=note,
                creator=creator,
                markdown=note.content or note.description or note.title,
            )
        record_note_activity(
            note,
            note_word_count(note),
            HeatmapActivityTypeChoices.EDITED if existing is not None else HeatmapActivityTypeChoices.CREATED,
        )
        # Give the note a stable, course-unique URL name (0.1.177) so it
        # can be linked and resolved from sibling notes' markdown.
        if not note.name and note.course_id_id:
            from .services import ensure_note_name
            ensure_note_name(note)
            if note.name:
                note.save(update_fields=["name"])
        arm_course_sync(note)
        response_status = status.HTTP_200_OK if existing is not None else status.HTTP_201_CREATED
        logger.info(
            "Note %s: Backend.Notes.Notes/create_or_upsert \u2014 "
            "creator=%s note_id=%s client_draft_id=%s course_id=%s "
            "editor_mode=%s.",
            "upserted" if existing is not None else "created",
            creator.user_id.username,
            note.id,
            client_draft_id or "<none>",
            note.course_id_id,
            note.editor_mode,
        )
        return Response(
            NoteDetailSerializer(note, context={"request": request}).data,
            status=response_status,
        )


class NoteDetailApiView(APIView):
    permission_classes = [permissions.AllowAny]

    def get(self, request, note_id):
        note = require_note_access(request, note_id)
        data = NoteDetailSerializer(note, context={"request": request}).data
        data["can_edit"] = (
            request.user.is_authenticated
            and note.creator_id.user_id_id == request.user.id
        )
        return Response(data)

    def patch(self, request, note_id):
        if not request.user.is_authenticated:
            return Response(
                {"detail": (
                    "Cannot update note: "
                    "Backend.Notes.Notes/update \u2014 "
                    "request has no authenticated user."
                )},
                status=status.HTTP_401_UNAUTHORIZED,
            )
        note = require_note_access(request, note_id)
        if note.creator_id.user_id_id != request.user.id:
            logger.warning(
                "Cannot update note: "
                "Backend.Notes.Notes/update \u2014 "
                "403 on note_id=%s (requesting_user=%s, owner_user_id=%s).",
                note_id,
                request.user.username,
                note.creator_id.user_id_id,
            )
            return Response(
                {"detail": (
                    "Cannot update note: "
                    "Backend.Notes.Notes/update \u2014 "
                    "note is owned by a different user."
                )},
                status=status.HTTP_403_FORBIDDEN,
            )
        serializer = NoteWriteSerializer(data=request.data, partial=True)
        serializer.is_valid(raise_exception=True)
        for field in [
            "title",
            "description",
            "metadata_json",
            "custom_meta",
            "editor_mode",
            "is_public",
        ]:
            if field in serializer.validated_data:
                setattr(note, field, serializer.validated_data[field])
        if "course_id" in serializer.validated_data:
            course_id = serializer.validated_data["course_id"]
            note.course_id = get_object_or_404(Course, pk=course_id) if course_id else None
        if "content" in serializer.validated_data:
            note.content = serializer.validated_data["content"]
        note.save()
        if "blocks" in serializer.validated_data:
            replace_note_blocks_from_payload(note, note.creator_id, serializer.validated_data["blocks"])
            note.content = markdown_from_blocks(serializer.validated_data["blocks"], fallback_title=note.title)
            note.save(update_fields=["content", "last_edit"])
            record_note_activity(note, note_word_count(note), HeatmapActivityTypeChoices.EDITED)
        elif "markdown" in serializer.validated_data or "content" in serializer.validated_data:
            before_words = note_word_count(note)
            replacement_markdown = serializer.validated_data.get("content") or serializer.validated_data.get("markdown") or note.content
            note.content = replacement_markdown
            note.save(update_fields=["content", "last_edit"])
            replace_note_blocks(note, note.creator_id, replacement_markdown)
            after_words = note_word_count(note)
            record_note_activity(
                note,
                max(abs(after_words - before_words), after_words),
                HeatmapActivityTypeChoices.EDITED,
            )
        arm_course_sync(note)
        logger.info(
            "Note updated: Backend.Notes.Notes/update \u2014 "
            "creator=%s note_id=%s fields=%s.",
            request.user.username,
            note.id,
            sorted(serializer.validated_data.keys()),
        )
        return Response(NoteDetailSerializer(note, context={"request": request}).data)

    def delete(self, request, note_id):
        if not request.user.is_authenticated:
            return Response(
                {"detail": (
                    "Cannot delete note: "
                    "Backend.Notes.Notes/delete \u2014 "
                    "request has no authenticated user."
                )},
                status=status.HTTP_401_UNAUTHORIZED,
            )
        note = require_note_access(request, note_id)
        if note.creator_id.user_id_id != request.user.id:
            return Response(
                {"detail": (
                    "Cannot delete note: "
                    "Backend.Notes.Notes/delete \u2014 "
                    "note is owned by a different user."
                )},
                status=status.HTTP_403_FORBIDDEN,
            )
        logger.info(
            "Note soft-deleted: Backend.Notes.Notes/delete \u2014 "
            "creator=%s note_id=%s (moved to recycle bin).",
            request.user.username,
            note.id,
        )
        # When a source note is deleted, its comments become private but are NOT deleted.
        note.comments.filter(deleted_at__isnull=True).update(is_public=False)
        note.deleted_at = timezone.now()
        note.is_public = False
        note.save(update_fields=["deleted_at", "is_public", "last_edit"])
        RecycleBinEntry.objects.update_or_create(
            creator_id=note.creator_id,
            note_id=note,
            defaults={
                "item_type": "note",
                "deleted_at": note.deleted_at,
                "metadata_json": json.dumps(
                    {
                        "title": note.title,
                        "description": note.description or "",
                        "course_id": note.course_id_id,
                    },
                    sort_keys=True,
                ),
            },
        )
        return Response(status=status.HTTP_204_NO_CONTENT)


class NoteByUuidApiView(APIView):
    """Look up a note by its public UUID. Supports GET (read), PATCH (edit),
    and DELETE with the same access policy as NoteDetailApiView."""
    permission_classes = [permissions.AllowAny]

    def _get_note(self, request, note_uuid):
        note = get_object_or_404(
            Note.objects.select_related("course_id", "creator_id__user_id")
            .filter(deleted_at__isnull=True),
            uuid=note_uuid,
        )
        if not can_access_note(request, note):
            raise serializers.ValidationError(
                "Note access denied: "
                "Backend.Notes.Notes/access_check_by_uuid \u2014 "
                "note is private and the requester is not its owner."
            )
        return note

    def get(self, request, note_uuid):
        note = self._get_note(request, note_uuid)
        data = NoteDetailSerializer(note, context={"request": request}).data
        data["can_edit"] = (
            request.user.is_authenticated
            and note.creator_id.user_id_id == request.user.id
        )
        return Response(data)

    def patch(self, request, note_uuid):
        if not request.user.is_authenticated:
            return Response(
                {"detail": (
                    "Cannot update note: "
                    "Backend.Notes.Notes/update_by_uuid \u2014 "
                    "request has no authenticated user."
                )},
                status=status.HTTP_401_UNAUTHORIZED,
            )
        note = self._get_note(request, note_uuid)
        if note.creator_id.user_id_id != request.user.id:
            return Response(
                {"detail": (
                    "Cannot update note: "
                    "Backend.Notes.Notes/update_by_uuid \u2014 "
                    "note is owned by a different user."
                )},
                status=status.HTTP_403_FORBIDDEN,
            )
        serializer = NoteWriteSerializer(data=request.data, partial=True)
        serializer.is_valid(raise_exception=True)
        for field in [
            "title",
            "description",
            "metadata_json",
            "custom_meta",
            "editor_mode",
            "is_public",
        ]:
            if field in serializer.validated_data:
                setattr(note, field, serializer.validated_data[field])
        if "course_id" in serializer.validated_data:
            course_id = serializer.validated_data["course_id"]
            note.course_id = get_object_or_404(Course, pk=course_id) if course_id else None
        if "content" in serializer.validated_data:
            note.content = serializer.validated_data["content"]
        note.save()
        if "blocks" in serializer.validated_data:
            replace_note_blocks_from_payload(note, note.creator_id, serializer.validated_data["blocks"])
            note.content = markdown_from_blocks(serializer.validated_data["blocks"], fallback_title=note.title)
            note.save(update_fields=["content", "last_edit"])
            record_note_activity(note, note_word_count(note), HeatmapActivityTypeChoices.EDITED)
        elif "markdown" in serializer.validated_data or "content" in serializer.validated_data:
            replacement_markdown = serializer.validated_data.get("content") or serializer.validated_data.get("markdown") or note.content
            note.content = replacement_markdown
            note.save(update_fields=["content", "last_edit"])
            replace_note_blocks(note, note.creator_id, replacement_markdown)
            record_note_activity(note, note_word_count(note), HeatmapActivityTypeChoices.EDITED)
        arm_course_sync(note)
        data = NoteDetailSerializer(note, context={"request": request}).data
        data["can_edit"] = True
        return Response(data)

    def delete(self, request, note_uuid):
        if not request.user.is_authenticated:
            return Response(
                {"detail": (
                    "Cannot delete note: "
                    "Backend.Notes.Notes/delete_by_uuid \u2014 "
                    "request has no authenticated user."
                )},
                status=status.HTTP_401_UNAUTHORIZED,
            )
        note = self._get_note(request, note_uuid)
        if note.creator_id.user_id_id != request.user.id:
            return Response(
                {"detail": (
                    "Cannot delete note: "
                    "Backend.Notes.Notes/delete_by_uuid \u2014 "
                    "note is owned by a different user."
                )},
                status=status.HTTP_403_FORBIDDEN,
            )
        note.comments.filter(deleted_at__isnull=True).update(is_public=False)
        note.deleted_at = timezone.now()
        note.is_public = False
        note.save(update_fields=["deleted_at", "is_public", "last_edit"])
        RecycleBinEntry.objects.update_or_create(
            creator_id=note.creator_id,
            note_id=note,
            defaults={
                "item_type": "note",
                "deleted_at": note.deleted_at,
                "metadata_json": json.dumps(
                    {
                        "title": note.title,
                        "description": note.description or "",
                        "course_id": note.course_id_id,
                    },
                    sort_keys=True,
                ),
            },
        )
        return Response(status=status.HTTP_204_NO_CONTENT)


class NoteBlocksApiView(APIView):
    permission_classes = [permissions.IsAuthenticated]

    def post(self, request, note_id):
        note = require_note_access(request, note_id)
        if note.creator_id.user_id_id != request.user.id:
            return Response(
                {"detail": (
                    "Cannot add block: "
                    "Backend.Notes.Blocks/add \u2014 "
                    "parent note is owned by a different user."
                )},
                status=status.HTTP_403_FORBIDDEN,
            )
        serializer = BlockWriteSerializer(data=request.data)
        serializer.is_valid(raise_exception=True)
        next_index = NoteIndex.objects.filter(note_id=note).count()
        block = NoteBlock.objects.create(
            creator_id=note.creator_id,
            note_id=note,
            block_type=serializer.validated_data["block_type"],
            text=clean_block_string(serializer.validated_data.get("text", ""), serializer.validated_data["block_type"]),
            args=serializer.validated_data.get("args"),
            is_AI_generated=serializer.validated_data.get("is_AI_generated", False),
        )
        NoteIndex.objects.create(note_id=note, index=next_index, noteblock_id=block)
        sync_note_content_from_blocks(note)
        record_note_activity(note, block_word_count(block), HeatmapActivityTypeChoices.EDITED)
        return Response(
            NoteBlockSerializer(block, context={"request": request}).data,
            status=status.HTTP_201_CREATED,
        )


class SingleBlockApiView(APIView):
    permission_classes = [permissions.IsAuthenticated]

    def patch(self, request, block_id):
        block = get_object_or_404(NoteBlock.objects.select_related("note_id", "creator_id__user_id"), pk=block_id)
        if block.creator_id.user_id_id != request.user.id:
            return Response(
                {"detail": (
                    "Cannot update block: "
                    "Backend.Notes.Blocks/update \u2014 "
                    "block is owned by a different user."
                )},
                status=status.HTTP_403_FORBIDDEN,
            )
        before_words = block_word_count(block)
        serializer = BlockWriteSerializer(data=request.data, partial=True)
        serializer.is_valid(raise_exception=True)
        for field in ["block_type", "args", "is_AI_generated"]:
            if field in serializer.validated_data:
                setattr(block, field, serializer.validated_data[field])
        if "text" in serializer.validated_data:
            block.text = clean_block_string(serializer.validated_data["text"], block.block_type)
        block.save()
        sync_note_content_from_blocks(block.note_id)
        record_note_activity(
            block.note_id,
            max(abs(block_word_count(block) - before_words), block_word_count(block)),
            HeatmapActivityTypeChoices.EDITED,
        )
        return Response(NoteBlockSerializer(block, context={"request": request}).data)

    def delete(self, request, block_id):
        block = get_object_or_404(NoteBlock.objects.select_related("creator_id__user_id"), pk=block_id)
        if block.creator_id.user_id_id != request.user.id:
            return Response(
                {"detail": (
                    "Cannot delete block: "
                    "Backend.Notes.Blocks/delete \u2014 "
                    "block is owned by a different user."
                )},
                status=status.HTTP_403_FORBIDDEN,
            )
        note = block.note_id
        previous_words = block_word_count(block)
        block.delete()
        if note is not None:
            sync_note_content_from_blocks(note)
            record_note_activity(note, previous_words, HeatmapActivityTypeChoices.EDITED)
        return Response(status=status.HTTP_204_NO_CONTENT)


class ReorderBlocksApiView(APIView):
    permission_classes = [permissions.IsAuthenticated]

    def post(self, request, note_id):
        note = require_note_access(request, note_id)
        if note.creator_id.user_id_id != request.user.id:
            return Response(
                {"detail": (
                    "Cannot reorder blocks: "
                    "Backend.Notes.Blocks/reorder \u2014 "
                    "parent note is owned by a different user."
                )},
                status=status.HTTP_403_FORBIDDEN,
            )
        serializer = ReorderSerializer(data=request.data)
        serializer.is_valid(raise_exception=True)
        handles = {
            handle.noteblock_id_id: handle
            for handle in NoteIndex.objects.filter(note_id=note)
        }
        ordered_ids = serializer.validated_data["ordered_block_ids"]
        if set(handles.keys()) != set(ordered_ids):
            raise serializers.ValidationError(
                "Reorder list rejected: "
                "Backend.Notes.Blocks/reorder \u2014 "
                "ordered_block_ids must contain every existing block id "
                "exactly once (no missing or duplicate ids)."
            )
        for index, block_id in enumerate(ordered_ids):
            handle = handles[block_id]
            handle.index = index
            handle.save(update_fields=["index"])
        sync_note_content_from_blocks(note)
        return Response({"message": "Blocks reordered."})


class NoteHistoryApiView(APIView):
    permission_classes = [permissions.IsAuthenticated]

    def get(self, request, note_id):
        note = require_note_access(request, note_id)
        if note.creator_id.user_id_id != request.user.id:
            return Response(
                {"detail": (
                    "Cannot view note history: "
                    "Backend.Notes.Notes/history \u2014 "
                    "note is owned by a different user."
                )},
                status=status.HTTP_403_FORBIDDEN,
            )
        return Response(NoteVersionSerializer(note.versions.all()[:12], many=True).data)


class NoteSnapshotApiView(APIView):
    permission_classes = [permissions.IsAuthenticated]

    def post(self, request, note_id):
        note = require_note_access(request, note_id)
        if note.creator_id.user_id_id != request.user.id:
            return Response(
                {"detail": (
                    "Cannot snapshot note: "
                    "Backend.Notes.Notes/snapshot \u2014 "
                    "note is owned by a different user."
                )},
                status=status.HTTP_403_FORBIDDEN,
            )
        version = snapshot_note_version(note, reason=request.data.get("reason", "manual"))
        return Response(NoteVersionSerializer(version).data, status=status.HTTP_201_CREATED)


class NoteRestoreApiView(APIView):
    permission_classes = [permissions.IsAuthenticated]

    def post(self, request, note_id, version_id):
        note = require_note_access(request, note_id)
        if note.creator_id.user_id_id != request.user.id:
            return Response(
                {"detail": (
                    "Cannot restore note version: "
                    "Backend.Notes.Notes/restore \u2014 "
                    "note is owned by a different user."
                )},
                status=status.HTTP_403_FORBIDDEN,
            )
        version = get_object_or_404(NoteVersion, pk=version_id, note_id=note)
        snapshot_note_version(note, reason="before_restore")
        restore_note_version(note, version)
        replace_note_blocks(note, note.creator_id, note.content or note_markdown(note))
        return Response(NoteDetailSerializer(note, context={"request": request}).data)


class DeletedNoteListApiView(APIView):
    permission_classes = [permissions.IsAuthenticated]

    def get(self, request):
        creator = ensure_creator(request.user)
        entries = RecycleBinEntry.objects.filter(
            creator_id=creator,
            note_id__deleted_at__isnull=False,
        ).select_related("note_id__course_id", "note_id__creator_id__user_id")
        return Response([deleted_note_summary_payload(entry, request) for entry in entries])


class DeletedNoteRestoreApiView(APIView):
    permission_classes = [permissions.IsAuthenticated]

    def post(self, request, note_id):
        creator = ensure_creator(request.user)
        note = get_object_or_404(Note, pk=note_id, creator_id=creator, deleted_at__isnull=False)
        note.deleted_at = None
        note.save(update_fields=["deleted_at", "last_edit"])
        RecycleBinEntry.objects.filter(creator_id=creator, note_id=note).delete()
        return Response(NoteDetailSerializer(note, context={"request": request}).data)


class DeletedNoteEmptyApiView(APIView):
    permission_classes = [permissions.IsAuthenticated]

    def delete(self, request):
        creator = ensure_creator(request.user)
        deleted_entries = RecycleBinEntry.objects.filter(
            creator_id=creator,
            note_id__deleted_at__isnull=False,
        )
        deleted_note_ids = list(deleted_entries.values_list("note_id_id", flat=True))
        deleted_count = len(deleted_note_ids)
        deleted_entries.delete()
        deleted_notes = Note.objects.filter(id__in=deleted_note_ids)
        deleted_notes.delete()
        return Response({
            "count": deleted_count,
            "deleted_count": deleted_count,
        })


# ---------------------------------------------------------------------------
# Note Attachments
# ---------------------------------------------------------------------------

_MAX_ATTACHMENT_SIZE = 20 * 1024 * 1024  # 20 MB


def attachment_payload(attachment: NoteAttachment, request):
    return {
        "id": attachment.id,
        "note_id": attachment.note_id_id,
        "original_filename": attachment.original_filename,
        "file_size": attachment.file_size,
        "content_type": attachment.content_type,
        "url": absolute_media_url(request, attachment.file.url if attachment.file else ""),
        "date_created": attachment.date_created.isoformat() if attachment.date_created else None,
    }


class NoteAttachmentApiView(APIView):
    permission_classes = [permissions.IsAuthenticated]

    def get(self, request, note_id):
        note = require_note_access(request, note_id)
        attachments = NoteAttachment.objects.filter(note_id=note)
        return Response([attachment_payload(a, request) for a in attachments])

    def post(self, request, note_id):
        note = require_note_access(request, note_id)
        if note.creator_id.user_id_id != request.user.id:
            return Response(
                {"detail": "Only the owner can upload attachments."},
                status=status.HTTP_403_FORBIDDEN,
            )
        uploaded = request.FILES.get("file")
        if not uploaded:
            return Response(
                {"detail": "No file provided."},
                status=status.HTTP_400_BAD_REQUEST,
            )
        if uploaded.size > _MAX_ATTACHMENT_SIZE:
            return Response(
                {"detail": f"File exceeds maximum size of {_MAX_ATTACHMENT_SIZE // (1024 * 1024)} MB."},
                status=status.HTTP_400_BAD_REQUEST,
            )
        attachment = NoteAttachment.objects.create(
            note_id=note,
            file=uploaded,
            original_filename=uploaded.name or "untitled",
            file_size=uploaded.size,
            content_type=uploaded.content_type or "",
        )
        return Response(
            attachment_payload(attachment, request),
            status=status.HTTP_201_CREATED,
        )


class NoteAttachmentDetailApiView(APIView):
    permission_classes = [permissions.IsAuthenticated]

    def delete(self, request, note_id, attachment_id):
        note = require_note_access(request, note_id)
        if note.creator_id.user_id_id != request.user.id:
            return Response(
                {"detail": "Only the owner can delete attachments."},
                status=status.HTTP_403_FORBIDDEN,
            )
        attachment = get_object_or_404(NoteAttachment, pk=attachment_id, note_id=note)
        attachment.file.delete(save=False)
        attachment.delete()
        return Response(status=status.HTTP_204_NO_CONTENT)


def _get_note_by_uuid(request, note_uuid):
    """Look up a non-deleted note by UUID with access check.
    Shared helper for UUID-keyed endpoints."""
    note = get_object_or_404(
        Note.objects.select_related("course_id", "creator_id__user_id")
        .filter(deleted_at__isnull=True),
        uuid=note_uuid,
    )
    if not can_access_note(request, note):
        raise serializers.ValidationError(
            "Note access denied: "
            "Backend.Notes.Notes/access_check_by_uuid — "
            "note is private and the requester is not its owner."
        )
    return note


class NoteAttachmentByUuidApiView(APIView):
    """List / create attachments for a note looked up by UUID.
    Mirrors NoteAttachmentApiView but accepts note_uuid (UUID)
    in the URL instead of note_id (integer PK)."""

    permission_classes = [permissions.IsAuthenticated]

    def get(self, request, note_uuid):
        note = _get_note_by_uuid(request, note_uuid)
        attachments = NoteAttachment.objects.filter(note_id=note)
        return Response([attachment_payload(a, request) for a in attachments])

    def post(self, request, note_uuid):
        note = _get_note_by_uuid(request, note_uuid)
        if note.creator_id.user_id_id != request.user.id:
            return Response(
                {"detail": "Only the owner can upload attachments."},
                status=status.HTTP_403_FORBIDDEN,
            )
        uploaded = request.FILES.get("file")
        if not uploaded:
            return Response(
                {"detail": "No file provided."},
                status=status.HTTP_400_BAD_REQUEST,
            )
        if uploaded.size > _MAX_ATTACHMENT_SIZE:
            return Response(
                {"detail": f"File exceeds maximum size of {_MAX_ATTACHMENT_SIZE // (1024 * 1024)} MB."},
                status=status.HTTP_400_BAD_REQUEST,
            )
        attachment = NoteAttachment.objects.create(
            note_id=note,
            file=uploaded,
            original_filename=uploaded.name or "untitled",
            file_size=uploaded.size,
            content_type=uploaded.content_type or "",
        )
        return Response(
            attachment_payload(attachment, request),
            status=status.HTTP_201_CREATED,
        )


class NoteAttachmentByUuidDetailApiView(APIView):
    """Delete an attachment by note UUID + attachment ID.
    Mirrors NoteAttachmentDetailApiView but looks up the note
    by UUID in the URL."""

    permission_classes = [permissions.IsAuthenticated]

    def delete(self, request, note_uuid, attachment_id):
        note = _get_note_by_uuid(request, note_uuid)
        if note.creator_id.user_id_id != request.user.id:
            return Response(
                {"detail": "Only the owner can delete attachments."},
                status=status.HTTP_403_FORBIDDEN,
            )
        attachment = get_object_or_404(NoteAttachment, pk=attachment_id, note_id=note)
        attachment.file.delete(save=False)
        attachment.delete()
        return Response(status=status.HTTP_204_NO_CONTENT)


_MAX_COVER_IMAGE_SIZE = 5 * 1024 * 1024  # 5 MB — covers shouldn't be huge


class NoteCoverImageApiView(APIView):
    """Upload (POST) / clear (DELETE) the per-note cover image. Same
    multipart pattern as NoteAttachmentApiView; the field name on POST
    is `cover`. Returns the updated NoteSummarySerializer payload so the
    frontend can replace its cached note row in one round-trip."""

    permission_classes = [permissions.IsAuthenticated]

    def post(self, request, note_id):
        note = require_note_access(request, note_id)
        if note.creator_id.user_id_id != request.user.id:
            return Response(
                {"detail": (
                    "Cannot set cover image: "
                    "Backend.Notes.Notes/cover_upload — "
                    "note is owned by a different user."
                )},
                status=status.HTTP_403_FORBIDDEN,
            )
        uploaded = request.FILES.get("cover")
        if not uploaded:
            return Response(
                {"detail": (
                    "Cannot set cover image: "
                    "Backend.Notes.Notes/cover_upload — "
                    "no `cover` file part in the request."
                )},
                status=status.HTTP_400_BAD_REQUEST,
            )
        if uploaded.size > _MAX_COVER_IMAGE_SIZE:
            return Response(
                {"detail": (
                    "Cannot set cover image: "
                    "Backend.Notes.Notes/cover_upload — "
                    f"file exceeds maximum size of "
                    f"{_MAX_COVER_IMAGE_SIZE // (1024 * 1024)} MB."
                )},
                status=status.HTTP_400_BAD_REQUEST,
            )
        # Delete the old file before saving the new one so we don't
        # accumulate orphans in object storage.
        if note.cover_image:
            note.cover_image.delete(save=False)
        note.cover_image = uploaded
        note.save(update_fields=["cover_image", "last_edit"])
        return Response(
            NoteSummarySerializer(note, context={"request": request}).data,
            status=status.HTTP_200_OK,
        )

    def delete(self, request, note_id):
        note = require_note_access(request, note_id)
        if note.creator_id.user_id_id != request.user.id:
            return Response(
                {"detail": (
                    "Cannot clear cover image: "
                    "Backend.Notes.Notes/cover_delete — "
                    "note is owned by a different user."
                )},
                status=status.HTTP_403_FORBIDDEN,
            )
        if note.cover_image:
            note.cover_image.delete(save=False)
            note.cover_image = None
            note.save(update_fields=["cover_image", "last_edit"])
        return Response(
            NoteSummarySerializer(note, context={"request": request}).data,
            status=status.HTTP_200_OK,
        )
