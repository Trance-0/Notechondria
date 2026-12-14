import json
import re
from difflib import SequenceMatcher
from datetime import datetime, timedelta, time
from django.conf import settings
from django.db import transaction
from django.shortcuts import get_object_or_404
from django.utils import timezone
from django.utils.text import slugify
from rest_framework import serializers
from courses.models import Course, CourseMedia, CourseOperationLog, CourseSubscription
from planner.models import CalendarFeed, PlannerEvent
from .mark_down_parser import clean_block_string
from .models import Note, NoteBlock, NoteVersion, NoteBlockTypeChoices, NoteIndex, RecycleBinEntry
from .services import note_preview_lines, course_git_payload, version_label



def note_is_public(note: Note) -> bool:
    # Public visibility requires the explicit ``is_public=True`` flag
    # set per-note. Pre-0.1.83 promoted "default course" notes to the
    # public feed automatically; that promotion was removed there and
    # nothing replaces it here. Notes whose ``course_id`` is NULL (the
    # uncategorized bucket) follow the exact same rule — only the
    # per-note flag matters.
    return bool(note.is_public)


def absolute_media_url(request, raw_url: str) -> str:
    if not raw_url:
        return ""
    if raw_url.startswith("http://") or raw_url.startswith("https://"):
        # When R2/S3 storage is configured MEDIA_URL is an absolute URL
        # (e.g. https://r2-domain.com/media/).  Rewrite those to same-origin
        # /media/ paths so the frontend can load them without CORS issues
        # (Flutter Web CanvasKit uses fetch(), not <img> tags).
        media_url = getattr(settings, "MEDIA_URL", "/media/")
        if media_url.startswith("http") and raw_url.startswith(media_url):
            raw_url = "/media/" + raw_url[len(media_url):]
        else:
            return raw_url
    if request is None:
        return raw_url
    host = (
        request.META.get("HTTP_X_FORWARDED_HOST")
        or request.META.get("HTTP_HOST")
        or request.get_host()
    )
    scheme = request.META.get("HTTP_X_FORWARDED_PROTO") or request.scheme
    normalized = raw_url if raw_url.startswith("/") else f"/{raw_url}"
    if host:
        return f"{scheme}://{host}{normalized}"
    return request.build_absolute_uri(normalized)


def creator_summary_payload(creator, request):
    """Author card emitted on every public-facing note / comment surface.

    Avatar resolution mirrors ``creators.api.auth_payload``: a fresh
    Casdoor mirror in our own storage is the effective avatar (Casdoor
    serves without CORS headers → Flutter web can't render it
    cross-origin); otherwise the Casdoor URL, then the local upload.

    Performance contract (0.1.185): this runs **per row** on every list
    surface — it must do ZERO storage or network I/O and ZERO writes.
    The old version called ``ensure_creator_avatar`` (an R2
    ``storage.exists()`` HEAD + potential write) per note row: a
    193-note course spent ~15 s in storage round-trips for one author.
    Payloads are additionally memoized per request via
    ``author_payload_cache`` since list rows overwhelmingly share
    authors.
    """
    if creator is None:
        return None
    cache = getattr(request, "_author_payload_cache", None) if request else None
    if cache is not None and creator.id in cache:
        return cache[creator.id]
    username = creator.user_id.username if creator.user_id_id else "unknown"
    display_name = (
        (creator.display_name or "").strip()
        or (
            f"{creator.user_id.first_name} {creator.user_id.last_name}".strip()
            if creator.user_id_id
            else ""
        )
        or username
    )
    avatar_url = _avatar_cache_bust(creator.avatar_url, creator)
    stored_url = absolute_media_url(
        request, creator.image.url if creator.image and creator.image.name else "",
    )
    from creators.utils import mirrored_avatar_is_fresh

    image_url = (
        stored_url
        if mirrored_avatar_is_fresh(creator)
        else (avatar_url or stored_url)
    )
    payload = {
        "id": creator.id,
        "username": username,
        "display_name": display_name,
        "image_url": image_url,
        "avatar_url": avatar_url,
    }
    if request is not None:
        if cache is None:
            cache = {}
            request._author_payload_cache = cache
        cache[creator.id] = payload
    return payload


def _avatar_cache_bust(url: str, creator) -> str:
    """Mirror of ``creators.api.avatar_cache_bust``. Re-implemented in
    this module to avoid pulling the entire ``creators.api`` import
    surface (which would re-introduce the ``notes`` ⇄ ``creators``
    cycle the apps were carefully split to avoid)."""
    if not url:
        return url
    synced = getattr(creator, "casdoor_profile_synced_at", None)
    if synced is None:
        return url
    sep = "&" if "?" in url else "?"
    return f"{url}{sep}v={int(synced.timestamp())}"


def deleted_note_summary_payload(entry: RecycleBinEntry, request):
    payload = NoteSummarySerializer(entry.note_id, context={"request": request}).data
    payload["deleted_at"] = entry.deleted_at.isoformat()
    payload["recycle_bin_entry_id"] = entry.id
    return payload


def active_subscription_map(creator):
    if creator is None:
        return {}
    subscriptions = CourseSubscription.objects.filter(
        creator_id=creator,
        is_active=True,
    ).select_related("course_id")
    return {subscription.course_id_id: subscription for subscription in subscriptions}


def course_sort_key(course, subscription_map):
    # 0.1.120: the special "Inbox is pinned first" rule was retired
    # along with ``Course.is_default``. The synthetic uncategorized
    # bucket is rendered client-side as a virtual entry above the
    # actual Course rows; ordering of real categories now uses the
    # user-set ``sort_order`` first, then subscription recency, then
    # title for ties.
    if course.sort_order:
        return (1, course.sort_order, 0, course.title.lower())
    subscription = subscription_map.get(course.id)
    if subscription is not None:
        opened = subscription.last_opened_at or subscription.subscribed_at or timezone.now()
        return (2, -opened.timestamp(), 0, course.title.lower())
    return (3, 0, 0, course.title.lower())


def append_course_operation(creator, course, operation_type, metadata=None):
    CourseOperationLog.objects.create(
        creator_id=creator,
        course_id=course,
        operation_type=operation_type,
        metadata_json="" if not metadata else json.dumps(metadata, sort_keys=True),
    )


def arm_course_sync(note):
    """Arm the lazy-sync debounce when a note in a bound, sync-enabled
    course is edited (the app is a repo text editor; edits accrue and the
    push fires after the idle timeout). No-op for unbound courses."""
    course = getattr(note, "course_id", None)
    if course is None:
        return
    from courses.git_service import mark_course_pending

    mark_course_pending(course)


def visible_course_notes(course, user):
    notes = course.notes.filter(deleted_at__isnull=True).select_related("course_id", "creator_id__user_id")
    if not user or not user.is_authenticated or not course.creator_id or course.creator_id.user_id_id != user.id:
        notes = notes.filter(is_public=True)
    return notes


def unique_course_slug(title: str, fallback: str = "course") -> str:
    base = slugify(title)[:100] or fallback
    candidate = base
    counter = 2
    while Course.objects.filter(slug=candidate).exists():
        suffix = f"-{counter}"
        candidate = f"{base[: max(1, 120 - len(suffix))]}{suffix}"
        counter += 1
    return candidate


def note_search_score(note: Note, query: str):
    normalized = query.strip().lower()
    if not normalized:
        return (1.0, 1.0)
    title = (note.title or "").lower()
    description = (note.description or "").lower()
    content = (note.content or "").lower()
    searchable = " ".join([title, description, content]).strip()
    tokens = [token for token in re.split(r"\s+", normalized) if token]
    exact_hits = sum(1 for token in tokens if token in searchable)
    title_hits = sum(1 for token in tokens if token in title)
    fuzzy = max(
        SequenceMatcher(None, normalized, title).ratio() if title else 0.0,
        SequenceMatcher(None, normalized, description).ratio() if description else 0.0,
        SequenceMatcher(None, normalized, content[:400]).ratio() if content else 0.0,
        SequenceMatcher(None, normalized, searchable[:500]).ratio() if searchable else 0.0,
    )
    if exact_hits == 0 and fuzzy < 0.45:
        return None
    score = (exact_hits * 10.0) + (title_hits * 5.0) + fuzzy
    return (score, fuzzy)


def can_access_note(request, note: Note) -> bool:
    if note_is_public(note):
        return True
    if not (request.user and request.user.is_authenticated):
        return False
    if note.creator_id.user_id_id == request.user.id:
        return True
    # 0.1.179: an authenticated user with an ACTIVE subscription to the
    # note's course may read its private notes too — this is what makes a
    # shared per-note URL work for subscribed course content. Write access
    # is still owner-only (checked separately at each write view).
    if note.course_id_id:
        return CourseSubscription.objects.filter(
            course_id=note.course_id_id,
            creator_id__user_id=request.user.id,
            is_active=True,
        ).exists()
    return False


def require_note_access(request, note_id: int) -> Note:
    note = get_object_or_404(
        Note.objects.select_related("course_id", "creator_id__user_id").filter(deleted_at__isnull=True),
        pk=note_id,
    )
    if not can_access_note(request, note):
        raise serializers.ValidationError(
            "Note access denied: "
            "Backend.Notes.Notes/access_check \u2014 "
            "note is private and the requester is not its owner."
        )
    return note


class CourseMediaSerializer(serializers.ModelSerializer):
    image_url = serializers.SerializerMethodField()

    class Meta:
        model = CourseMedia
        fields = ["id", "title", "description", "source", "image_url"]

    def get_image_url(self, obj):
        request = self.context.get("request") if self.context else None
        return absolute_media_url(request, obj.image.url if obj.image else "")


class NoteBlockSerializer(serializers.ModelSerializer):
    image_url = serializers.SerializerMethodField()

    class Meta:
        model = NoteBlock
        fields = [
            "id",
            "block_type",
            "text",
            "args",
            "is_AI_generated",
            "image_url",
            "date_created",
            "last_edit",
        ]

    def get_image_url(self, obj):
        request = self.context.get("request") if self.context else None
        return absolute_media_url(request, obj.image.url if obj.image else "")


class NoteSummarySerializer(serializers.ModelSerializer):
    uuid = serializers.UUIDField(read_only=True)
    excerpt = serializers.SerializerMethodField()
    editor_mode = serializers.CharField(read_only=True)
    note_type = serializers.CharField(read_only=True)
    preview_lines = serializers.SerializerMethodField()
    author = serializers.SerializerMethodField()
    course = serializers.SerializerMethodField()
    source_note_uuid = serializers.SerializerMethodField()
    cover_image_url = serializers.SerializerMethodField()

    name = serializers.CharField(read_only=True)
    git_path = serializers.CharField(read_only=True)
    module = serializers.CharField(read_only=True)

    class Meta:
        model = Note
        fields = [
            "id",
            "uuid",
            "name",
            "git_path",
            "module",
            "title",
            "description",
            "excerpt",
            "preview_lines",
            "editor_mode",
            "note_type",
            "is_public",
            "last_edit",
            "date_created",
            "course_id",
            "course",
            "author",
            "source_note_uuid",
            "cover_image_url",
        ]

    def to_representation(self, instance):
        data = super().to_representation(instance)
        from courses.course_repo import load_frontmatter_dict
        if load_frontmatter_dict(instance.metadata_json).get("format") == "post":
            data["format"] = "post"
        tags = load_frontmatter_dict(instance.custom_meta).get("tags")
        if isinstance(tags, list):
            tags = [label for label in tags if isinstance(label, str)]
        if isinstance(tags, (str, list)) and tags:
            data["tags"] = tags
        return data

    def get_excerpt(self, obj):
        # Prefer note.content (always populated on save) to avoid an extra
        # NoteBlock query per row — this is the main N+1 hot-spot.
        if obj.content:
            lines = obj.content.strip()
            if lines.startswith("# "):
                lines = lines.split("\n", 1)[-1].strip()
            return lines[:220]
        if obj.description:
            return obj.description[:220]
        return ""

    def get_preview_lines(self, obj):
        return note_preview_lines(obj)

    def get_author(self, obj):
        request = self.context.get("request") if self.context else None
        return creator_summary_payload(obj.creator_id, request)

    def get_course(self, obj):
        if obj.course_id is None:
            return None
        return {
            "id": obj.course_id.id,
            "title": obj.course_id.title,
            "slug": obj.course_id.slug,
        }

    def get_source_note_uuid(self, obj):
        if obj.source_note is None:
            return None
        return str(obj.source_note.uuid)

    def get_cover_image_url(self, obj):
        request = self.context.get("request") if self.context else None
        return absolute_media_url(
            request, obj.cover_image.url if obj.cover_image else ""
        )


class NoteDetailSerializer(NoteSummarySerializer):
    blocks = serializers.SerializerMethodField()
    content = serializers.CharField(read_only=True)
    metadata_json = serializers.CharField(read_only=True)
    custom_meta = serializers.CharField(read_only=True)
    # `git_path` / `name` are inherited from NoteSummarySerializer.

    class Meta(NoteSummarySerializer.Meta):
        fields = NoteSummarySerializer.Meta.fields + [
            "blocks",
            "content",
            "metadata_json",
            "custom_meta",
        ]

    def get_blocks(self, obj):
        ordered_blocks = [
            handle.noteblock_id
            for handle in NoteIndex.objects.filter(note_id=obj).select_related("noteblock_id").order_by("index")
        ]
        return NoteBlockSerializer(
            ordered_blocks,
            many=True,
            context=self.context,
        ).data


class CourseSerializer(serializers.ModelSerializer):
    cover_image_url = serializers.SerializerMethodField()
    recent_notes = serializers.SerializerMethodField()
    owner = serializers.SerializerMethodField()
    subscriber_count = serializers.SerializerMethodField()
    is_subscribed = serializers.SerializerMethodField()
    is_private_subscription = serializers.SerializerMethodField()
    last_opened_at = serializers.SerializerMethodField()
    media = CourseMediaSerializer(source="media_items", many=True, read_only=True)
    git = serializers.SerializerMethodField()

    class Meta:
        model = Course
        fields = [
            "id",
            "client_course_id",
            "slug",
            "title",
            "description",
            "cover_image_url",
            "icon",
            "color_hue",
            "sort_order",
            "owner",
            "subscriber_count",
            "is_subscribed",
            "is_private_subscription",
            "last_opened_at",
            "recent_notes",
            "media",
            "git",
        ]

    def get_git(self, obj):
        # Git binding is private to the course owner; subscribers and
        # anonymous viewers get null so the repo/branch never leaks.
        request = self.context.get("request") if self.context else None
        if (
            request is None
            or not request.user.is_authenticated
            or obj.creator_id is None
            or obj.creator_id.user_id_id != request.user.id
        ):
            return None
        return course_git_payload(obj)

    def get_cover_image_url(self, obj):
        request = self.context.get("request") if self.context else None
        return absolute_media_url(request, obj.cover_image.url if obj.cover_image else "")

    def get_recent_notes(self, obj):
        request = self.context.get("request") if self.context else None
        recent_notes = visible_course_notes(obj, getattr(request, "user", None)).order_by("-last_edit")
        return NoteSummarySerializer(
            recent_notes[:5],
            many=True,
            context=self.context,
        ).data

    def get_owner(self, obj):
        request = self.context.get("request") if self.context else None
        return creator_summary_payload(obj.creator_id, request)

    def get_subscriber_count(self, obj):
        if hasattr(obj, "_subscriber_count"):
            return obj._subscriber_count
        return CourseSubscription.objects.filter(course_id=obj, is_active=True).count()

    def get_is_subscribed(self, obj):
        subscription_map = self.context.get("subscription_map") if self.context else None
        if subscription_map is None:
            return False
        return obj.id in subscription_map

    def get_is_private_subscription(self, obj):
        subscription_map = self.context.get("subscription_map") if self.context else None
        subscription = subscription_map.get(obj.id) if subscription_map else None
        return bool(subscription and subscription.is_private)

    def get_last_opened_at(self, obj):
        subscription_map = self.context.get("subscription_map") if self.context else None
        subscription = subscription_map.get(obj.id) if subscription_map else None
        if subscription is None or subscription.last_opened_at is None:
            return None
        return subscription.last_opened_at.isoformat()


class CourseWriteSerializer(serializers.Serializer):
    from_template = serializers.BooleanField(required=False)
    template_locale = serializers.ChoiceField(choices=["en", "zh"], required=False)
    title = serializers.CharField(max_length=120)
    description = serializers.CharField(required=False, allow_blank=True, allow_null=True)
    client_course_id = serializers.CharField(required=False, allow_blank=True, max_length=64)
    icon = serializers.IntegerField(required=False, allow_null=True)
    color_hue = serializers.IntegerField(
        required=False, allow_null=True, min_value=0, max_value=359
    )

    @transaction.atomic
    def create(self, validated_data):
        title = validated_data["title"]
        course = Course.objects.create(
            creator_id=validated_data["creator_id"],
            client_course_id=validated_data.get("client_course_id") or None,
            slug=unique_course_slug(title, fallback="local-course"),
            title=title,
            description=validated_data.get("description") or "",
            icon=validated_data.get("icon"),
        )
        if validated_data.get("from_template"):
            from courses.git_service import seed_course
            seed_course(course, chinese=validated_data.get("template_locale") == "zh")
        return course


class NoteWriteSerializer(serializers.Serializer):
    course_id = serializers.IntegerField(required=False, allow_null=True)
    title = serializers.CharField(max_length=100)
    description = serializers.CharField(allow_blank=True, required=False, allow_null=True)
    markdown = serializers.CharField(allow_blank=True, required=False)
    content = serializers.CharField(allow_blank=True, required=False)
    metadata_json = serializers.CharField(allow_blank=True, required=False)
    custom_meta = serializers.CharField(allow_blank=True, required=False)
    is_public = serializers.BooleanField(required=False)
    client_draft_id = serializers.CharField(required=False, allow_blank=True, max_length=64)
    blocks = serializers.ListField(child=serializers.DictField(), required=False)
    editor_mode = serializers.ChoiceField(choices=[("G", "gfm"), ("B", "blocks"), ("P", "plain_text")], required=False)
    note_type = serializers.ChoiceField(choices=[("N", "Normal"), ("C", "Comment")], required=False)
    source_note_uuid = serializers.UUIDField(required=False, allow_null=True)


class NoteVersionSerializer(serializers.ModelSerializer):
    label = serializers.SerializerMethodField()

    class Meta:
        model = NoteVersion
        fields = ["id", "title", "description", "content", "metadata_json", "editor_mode", "reason", "label", "date_created"]

    def get_label(self, obj):
        return version_label(obj)


class BlockWriteSerializer(serializers.Serializer):
    block_type = serializers.ChoiceField(choices=NoteBlockTypeChoices.choices)
    text = serializers.CharField(allow_blank=True, required=False)
    args = serializers.CharField(allow_blank=True, required=False, allow_null=True)
    is_AI_generated = serializers.BooleanField(required=False, default=False)


class ReorderSerializer(serializers.Serializer):
    ordered_block_ids = serializers.ListField(child=serializers.IntegerField(), min_length=1)


class PlannerEventWriteSerializer(serializers.Serializer):
    title = serializers.CharField(max_length=120)
    event_date = serializers.DateField()
    starts_at = serializers.DateTimeField(required=False, allow_null=True)
    ends_at = serializers.DateTimeField(required=False, allow_null=True)
    difficulty_weight = serializers.IntegerField(min_value=1, required=False, default=1)
    description = serializers.CharField(allow_blank=True, required=False, allow_null=True)
    course_id = serializers.IntegerField(required=False, allow_null=True)
    is_completed = serializers.BooleanField(required=False)
    completed_at = serializers.DateTimeField(required=False, allow_null=True)
    recurrence_freq = serializers.ChoiceField(
        choices=[("N", "none"), ("W", "weekly"), ("M", "monthly"), ("Y", "yearly")],
        required=False,
    )
    recurrence_interval = serializers.IntegerField(min_value=1, required=False)
    recurrence_end_date = serializers.DateField(required=False, allow_null=True)
    recurrence_count = serializers.IntegerField(min_value=1, required=False, allow_null=True)


class NoteSessionWriteSerializer(serializers.Serializer):
    note_id = serializers.IntegerField()
    title = serializers.CharField(max_length=120, required=False, allow_blank=True)
    summary = serializers.CharField(max_length=255, required=False, allow_blank=True)
    started_at = serializers.DateTimeField(required=False, allow_null=True)
    ended_at = serializers.DateTimeField(required=False, allow_null=True)


class CalendarFeedWriteSerializer(serializers.Serializer):
    title = serializers.CharField(max_length=120)
    source_kind = serializers.ChoiceField(choices=[("I", "import"), ("S", "subscribe")], required=False, default="I")
    source_url = serializers.URLField(required=False, allow_blank=True)
    raw_ical = serializers.CharField(required=False, allow_blank=True)
    course_id = serializers.IntegerField(required=False, allow_null=True)
    is_enabled = serializers.BooleanField(required=False, default=True)


class CalendarFeedSerializer(serializers.ModelSerializer):
    class Meta:
        model = CalendarFeed
        fields = [
            "id",
            "title",
            "source_kind",
            "source_url",
            "is_enabled",
            "course_id",
            "last_sync",
            "date_created",
            "last_edit",
        ]


def create_blocks_from_markdown(note: Note, creator, markdown: str) -> None:
    # Keep the body intact, including subsequent headings and fenced code.
    first, _, body = markdown.partition("\n")
    if first.startswith("# "):
        title = first[2:].strip() or note.title
    else:
        title, body = note.title, markdown
    blocks = [(NoteBlockTypeChoices.TITLE, title)]
    if body.strip():
        blocks.append((NoteBlockTypeChoices.TEXT, body))
    for index, (block_type, text) in enumerate(blocks):
        block = NoteBlock.objects.create(
            creator_id=creator,
            note_id=note,
            block_type=block_type,
            text=text,
            is_AI_generated=False,
        )
        NoteIndex.objects.create(note_id=note, index=index, noteblock_id=block)


def markdown_from_blocks(blocks, fallback_title: str) -> str:
    if not blocks:
        return f"# {fallback_title}\n\n".strip()
    lines = []
    title_seen = False
    for block in blocks:
        block_type = block.get("block_type") or NoteBlockTypeChoices.TEXT
        text = (block.get("text") or "").strip()
        args = (block.get("args") or "").strip()
        if block_type == NoteBlockTypeChoices.TITLE:
            lines.append(f"# {text or fallback_title}")
            title_seen = True
        elif block_type == NoteBlockTypeChoices.SUBTITLE:
            lines.append(f"{args or '##'} {text}".strip())
        elif block_type == NoteBlockTypeChoices.URL:
            lines.append(f"[{text or args}]({args})" if args else text)
        elif block_type == NoteBlockTypeChoices.CODE:
            lines.append(f"```{args}\n{text}\n```".strip())
        elif block_type == NoteBlockTypeChoices.QUOTE:
            lines.append("\n".join([f"> {row}" for row in text.splitlines() if row.strip()]))
        elif block_type == NoteBlockTypeChoices.IMAGES:
            lines.append(f"![{text}]({args})" if args else text)
        elif block_type == NoteBlockTypeChoices.LIST:
            lines.extend([f"- {row}" for row in text.splitlines() if row.strip()])
        else:
            lines.append(text)
    if not title_seen:
        lines.insert(0, f"# {fallback_title}")
    return "\n\n".join([line for line in lines if line]).strip()


def create_blocks_from_payload(note: Note, creator, blocks) -> None:
    for index, block_payload in enumerate(blocks):
        block_type = block_payload.get("block_type") or NoteBlockTypeChoices.TEXT
        raw_text = block_payload.get("text") or ""
        block = NoteBlock.objects.create(
            creator_id=creator,
            note_id=note,
            block_type=block_type,
            text=clean_block_string(raw_text, block_type),
            args=block_payload.get("args") or None,
            is_AI_generated=bool(block_payload.get("is_AI_generated", False)),
        )
        NoteIndex.objects.create(note_id=note, index=index, noteblock_id=block)


@transaction.atomic
def replace_note_blocks(note: Note, creator, markdown: str) -> None:
    NoteIndex.objects.filter(note_id=note).delete()
    NoteBlock.objects.filter(note_id=note).delete()
    create_blocks_from_markdown(note, creator, markdown)


@transaction.atomic
def replace_note_blocks_from_payload(note: Note, creator, blocks) -> None:
    NoteIndex.objects.filter(note_id=note).delete()
    NoteBlock.objects.filter(note_id=note).delete()
    create_blocks_from_payload(note, creator, blocks)


def sync_note_content_from_blocks(note: Note) -> None:
    ordered_blocks = [
        {
            "block_type": handle.noteblock_id.block_type,
            "text": handle.noteblock_id.text or "",
            "args": handle.noteblock_id.args or "",
        }
        for handle in NoteIndex.objects.filter(note_id=note).select_related("noteblock_id").order_by("index")
    ]
    note.content = markdown_from_blocks(ordered_blocks, fallback_title=note.title)
    note.save(update_fields=["content", "last_edit"])


def normalize_planner_event_window(event: PlannerEvent) -> None:
    if event.starts_at is None:
        naive_start = datetime.combine(event.event_date, time(hour=12))
        event.starts_at = timezone.make_aware(naive_start)
    if event.ends_at is None or event.ends_at <= event.starts_at:
        event.ends_at = event.starts_at + timedelta(hours=1)
    event.event_date = timezone.localtime(event.starts_at).date()
    event.save(update_fields=["starts_at", "ends_at", "event_date", "last_edit"])


def split_markdown_sections(markdown: str, fallback_title: str):
    sections = []
    current_title = fallback_title
    current_lines = []
    for line in markdown.splitlines():
        if line.startswith("# ") or line.startswith("## "):
            if current_lines:
                sections.append({"title": current_title, "body": "\n".join(current_lines).strip()})
                current_lines = []
            current_title = line.lstrip("#").strip() or fallback_title
            continue
        current_lines.append(line)
    if current_lines or not sections:
        sections.append({"title": current_title, "body": "\n".join(current_lines).strip() or markdown.strip()})
    return sections
