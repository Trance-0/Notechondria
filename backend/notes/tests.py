import json
from django.contrib.auth.models import User
from django.core.files.uploadedfile import SimpleUploadedFile
from django.test import Client, RequestFactory, TestCase
from django.contrib.messages.storage.fallback import FallbackStorage
from rest_framework.authtoken.models import Token
from rest_framework.test import APIClient
from creators.models import Creator
from notechondria.utils import check_is_creator, generate_unique_id, get_object_or_None
from courses.models import Course, CourseSubscription
from .models import Note, NoteBlock, NoteBlockTypeChoices
from .services import seed_welcome_note


class NoteBlockMarkdownTests(TestCase):
    def setUp(self):
        self.user = User.objects.create_user(username='bob', password='pw')
        self.creator = Creator.objects.create(user_id=self.user)
        self.course = Course.objects.create(creator_id=self.creator, slug='course-bob', title='Course Bob')
        self.note = Note.objects.create(creator_id=self.creator, course_id=self.course, sharing_id='share1234', title='t')

    def test_code_block_markdown_render(self):
        block = NoteBlock.objects.create(
            creator_id=self.creator,
            note_id=self.note,
            block_type=NoteBlockTypeChoices.CODE,
            args='python',
            text='print("hello")',
            is_AI_generated=False,
        )

        self.assertEqual(block.get_md_str(), '```python\nprint("hello")\n```')

    def test_quote_markdown_render_without_citation(self):
        block = NoteBlock.objects.create(
            creator_id=self.creator,
            note_id=self.note,
            block_type=NoteBlockTypeChoices.QUOTE,
            text='line 1\nline 2',
            is_AI_generated=False,
        )

        self.assertEqual(block.get_md_str(), '> line 1\n> line 2')


class NoteUtilitiesTests(TestCase):
    def setUp(self):
        self.user = User.objects.create_user(username='owner', password='pw')
        self.other_user = User.objects.create_user(username='other', password='pw')
        self.creator = Creator.objects.create(user_id=self.user)
        self.other_creator = Creator.objects.create(user_id=self.other_user)
        self.course = Course.objects.create(creator_id=self.creator, slug='course-owner', title='Course Owner')
        self.note = Note.objects.create(creator_id=self.creator, course_id=self.course, sharing_id='shareA123', title='Title')

    def _attach_messages(self, request):
        setattr(request, 'session', self.client.session)
        messages = FallbackStorage(request)
        setattr(request, '_messages', messages)

    def test_get_object_or_none_returns_none_on_missing(self):
        self.assertIsNone(get_object_or_None(Note, pk=999999))

    def test_generate_unique_id_creates_expected_length(self):
        unique_id = generate_unique_id(Note, 'sharing_id', length=12)

        self.assertEqual(len(unique_id), 12)

    def test_check_is_creator_rejects_non_owner(self):
        factory = RequestFactory()
        request = factory.get('/')
        request.user = self.other_user
        self._attach_messages(request)

        owner, instance = check_is_creator(request, Note, id=self.note.id)

        self.assertIsNone(owner)
        self.assertIsNone(instance)


class NotesViewSmokeTests(TestCase):
    def setUp(self):
        self.client = Client()
        self.user = User.objects.create_user(username='viewer', password='pw')
        self.creator = Creator.objects.create(user_id=self.user)

    def test_list_notes_requires_login(self):
        response = self.client.get('/notes/collections/')
        self.assertEqual(response.status_code, 302)

    def test_create_note_form_for_logged_user(self):
        self.client.login(username='viewer', password='pw')
        response = self.client.get('/notes/notes/new')
        self.assertEqual(response.status_code, 200)

class NoteUuidApiTests(TestCase):
    """Tests for UUID-based note access and comment notes."""

    def setUp(self):
        self.client = Client()
        self.user = User.objects.create_user(username='uuidowner', password='pw')
        self.creator = Creator.objects.create(user_id=self.user)
        self.token = Token.objects.create(user=self.user)
        self.course = Course.objects.create(
            creator_id=self.creator, slug='uuid-course', title='UUID Course',
        )
        self.public_note = Note.objects.create(
            creator_id=self.creator,
            course_id=self.course,
            sharing_id='uuid-pub',
            title='Public UUID Note',
            content='# Public\n\nVisible to all.',
            is_public=True,
        )
        self.private_note = Note.objects.create(
            creator_id=self.creator,
            course_id=self.course,
            sharing_id='uuid-priv',
            title='Private UUID Note',
            content='# Private\n\nOwner only.',
            is_public=False,
        )

    def _auth(self):
        return {'HTTP_AUTHORIZATION': f'Token {self.token.key}'}

    def test_get_public_note_by_uuid_anonymous(self):
        response = self.client.get(
            f'/api/v1/notes/uuid/{self.public_note.uuid}/',
        )
        self.assertEqual(response.status_code, 200)
        data = response.json()
        self.assertEqual(data['title'], 'Public UUID Note')
        self.assertFalse(data['can_edit'])

    def test_get_public_note_by_uuid_owner(self):
        response = self.client.get(
            f'/api/v1/notes/uuid/{self.public_note.uuid}/',
            **self._auth(),
        )
        self.assertEqual(response.status_code, 200)
        self.assertTrue(response.json()['can_edit'])

    def test_get_private_note_by_uuid_anonymous_rejected(self):
        response = self.client.get(
            f'/api/v1/notes/uuid/{self.private_note.uuid}/',
        )
        self.assertEqual(response.status_code, 400)

    def test_get_private_note_by_uuid_other_user_rejected(self):
        other = User.objects.create_user(username='stranger', password='pw')
        other_token = Token.objects.create(user=other)
        Creator.objects.create(user_id=other)
        response = self.client.get(
            f'/api/v1/notes/uuid/{self.private_note.uuid}/',
            HTTP_AUTHORIZATION=f'Token {other_token.key}',
        )
        self.assertEqual(response.status_code, 400)

    def test_patch_note_by_uuid_owner(self):
        response = self.client.patch(
            f'/api/v1/notes/uuid/{self.public_note.uuid}/',
            data=json.dumps({'title': 'Renamed'}),
            content_type='application/json',
            **self._auth(),
        )
        self.assertEqual(response.status_code, 200)
        self.public_note.refresh_from_db()
        self.assertEqual(self.public_note.title, 'Renamed')

    def test_patch_note_by_uuid_non_owner_rejected(self):
        other = User.objects.create_user(username='intruder', password='pw')
        other_token = Token.objects.create(user=other)
        Creator.objects.create(user_id=other)
        response = self.client.patch(
            f'/api/v1/notes/uuid/{self.public_note.uuid}/',
            data=json.dumps({'title': 'Hacked'}),
            content_type='application/json',
            HTTP_AUTHORIZATION=f'Token {other_token.key}',
        )
        self.assertEqual(response.status_code, 403)

    def test_delete_note_by_uuid_owner(self):
        response = self.client.delete(
            f'/api/v1/notes/uuid/{self.public_note.uuid}/',
            **self._auth(),
        )
        self.assertEqual(response.status_code, 204)
        self.public_note.refresh_from_db()
        self.assertIsNotNone(self.public_note.deleted_at)

    def test_note_uuid_in_summary_serializer(self):
        response = self.client.get('/api/v1/notes/', **self._auth())
        self.assertEqual(response.status_code, 200)
        for row in response.json():
            self.assertIn('uuid', row)
            self.assertIsNotNone(row['uuid'])

    def test_create_comment_note_with_source(self):
        response = self.client.post(
            '/api/v1/notes/',
            data=json.dumps({
                'title': 'My Comment',
                'content': 'Great article!',
                'note_type': 'C',
                'source_note_uuid': str(self.public_note.uuid),
            }),
            content_type='application/json',
            **self._auth(),
        )
        self.assertEqual(response.status_code, 201)
        data = response.json()
        self.assertEqual(data['note_type'], 'C')
        self.assertEqual(data['source_note_uuid'], str(self.public_note.uuid))

    def test_delete_source_note_makes_comments_private(self):
        comment = Note.objects.create(
            creator_id=self.creator,
            course_id=self.course,
            sharing_id='comment-1',
            title='Comment on public',
            content='This is a comment.',
            note_type='C',
            source_note=self.public_note,
            is_public=True,
        )
        self.client.delete(
            f'/api/v1/notes/{self.public_note.id}/',
            **self._auth(),
        )
        comment.refresh_from_db()
        self.assertFalse(comment.is_public)
        self.assertIsNone(comment.deleted_at)

    def test_nonexistent_uuid_returns_404(self):
        import uuid as _uuid
        response = self.client.get(
            f'/api/v1/notes/uuid/{_uuid.uuid4()}/',
        )
        self.assertEqual(response.status_code, 404)

class WelcomeNoteSeedingTests(TestCase):
    def setUp(self):
        self.user = User.objects.create_user(username='welcome-user', password='pw')
        self.creator = Creator.objects.create(user_id=self.user)

    def test_seed_creates_uncategorized_welcome_note(self):
        # Brand-new creator, no notes yet, no categories.
        self.assertFalse(
            Course.objects.filter(creator_id=self.creator).exists()
        )
        self.assertFalse(
            Note.objects.filter(creator_id=self.creator).exists()
        )
        note = seed_welcome_note(self.creator)

        self.assertIsNotNone(note)
        # 0.1.120: no Course row is created — the welcome note lives in
        # the synthetic uncategorized bucket (course_id IS NULL).
        self.assertIsNone(note.course_id_id)
        self.assertFalse(
            Course.objects.filter(creator_id=self.creator).exists()
        )
        self.assertIn('Welcome to Notechondria', note.title)
        self.assertEqual(
            NoteBlock.objects.filter(note_id=note).count(), 2
        )

    def test_seed_is_idempotent_when_creator_already_has_notes(self):
        existing_course = Course.objects.create(
            creator_id=self.creator,
            slug='existing-course',
            title='Existing Course',
        )
        Note.objects.create(
            creator_id=self.creator,
            course_id=existing_course,
            sharing_id='existing-note',
            title='Existing',
        )

        result = seed_welcome_note(self.creator)

        # Any pre-existing non-deleted note (anywhere) means the user
        # has already been through onboarding — skip.
        self.assertIsNone(result)
        self.assertEqual(
            Note.objects.filter(creator_id=self.creator).count(),
            1,
        )

    def test_seed_skips_when_creator_has_uncategorized_note(self):
        # An uncategorized note (course_id=NULL) also counts as
        # "already onboarded" — we don't want to drop a second
        # welcome note on top of the user's first scratch note.
        Note.objects.create(
            creator_id=self.creator,
            course_id=None,
            sharing_id='scratch',
            title='Quick scratch',
        )

        result = seed_welcome_note(self.creator)

        self.assertIsNone(result)
        self.assertEqual(
            Note.objects.filter(
                creator_id=self.creator, course_id__isnull=True,
            ).count(),
            1,
        )


class NoteAttachmentByUuidApiTests(TestCase):
    """Tests for the UUID-keyed attachment endpoints at
    GET/POST /notes/uuid/<uuid>/attachments/ and
    DELETE /notes/uuid/<uuid>/attachments/<int:attachment_id>/"""

    def setUp(self):
        self.user = User.objects.create_user(username="alice", password="pw")
        self.creator = Creator.objects.create(user_id=self.user)
        self.course = Course.objects.create(
            creator_id=self.creator, slug="alice-course", title="Alice Course"
        )
        self.note = Note.objects.create(
            creator_id=self.creator,
            course_id=self.course,
            sharing_id="uuid-attach-test",
            title="Attachment Test Note",
        )
        self.note_uuid = str(self.note.uuid)
        self.other_user = User.objects.create_user(username="bob", password="pw")
        self.other_creator = Creator.objects.create(user_id=self.other_user)
        self.other_note = Note.objects.create(
            creator_id=self.other_creator,
            sharing_id="other-note",
            title="Other Note",
        )
        self.other_note_uuid = str(self.other_note.uuid)
        # SessionAuthentication left the DRF chain during the Casdoor
        # cutover; these endpoints authenticate via tokens now.
        self.alice_token = Token.objects.create(user=self.user)
        self.bob_token = Token.objects.create(user=self.other_user)
        self.client = APIClient()
        self._as_alice()

    def _as_alice(self):
        self.client.credentials(
            HTTP_AUTHORIZATION=f"Token {self.alice_token.key}")

    def _as_bob(self):
        self.client.credentials(
            HTTP_AUTHORIZATION=f"Token {self.bob_token.key}")

    def _sign_out(self):
        self.client.credentials()

    def _list_url(self, note_uuid=None):
        return f"/api/v1/notes/uuid/{(note_uuid or self.note_uuid)}/attachments/"

    def _detail_url(self, attachment_id, note_uuid=None):
        return (
            f"/api/v1/notes/uuid/{(note_uuid or self.note_uuid)}"
            f"/attachments/{attachment_id}/"
        )

    def _make_file(self, name="test.txt", content=b"hello world", content_type="text/plain"):
        return SimpleUploadedFile(name, content, content_type=content_type)

    # ------------------------------------------------------------------
    # GET — list
    # ------------------------------------------------------------------

    def test_list_empty(self):
        resp = self.client.get(self._list_url())
        self.assertEqual(resp.status_code, 200)
        self.assertEqual(resp.json(), [])

    def test_list_with_attachment(self):
        uploaded = self._make_file()
        resp = self.client.post(self._list_url(), {"file": uploaded})
        self.assertEqual(resp.status_code, 201)
        attachment_id = resp.json()["id"]

        resp2 = self.client.get(self._list_url())
        self.assertEqual(resp2.status_code, 200)
        data = resp2.json()
        self.assertEqual(len(data), 1)
        self.assertEqual(data[0]["id"], attachment_id)
        self.assertEqual(data[0]["original_filename"], "test.txt")

    def test_list_requires_auth(self):
        self._sign_out()
        resp = self.client.get(self._list_url())
        self.assertEqual(resp.status_code, 401)

    # ------------------------------------------------------------------
    # POST — upload
    # ------------------------------------------------------------------

    def test_upload_success(self):
        uploaded = self._make_file()
        resp = self.client.post(self._list_url(), {"file": uploaded})
        self.assertEqual(resp.status_code, 201)
        data = resp.json()
        self.assertEqual(data["original_filename"], "test.txt")
        self.assertEqual(data["file_size"], 11)
        self.assertEqual(data["content_type"], "text/plain")
        self.assertIn("url", data)
        self.assertIn("id", data)

    def test_upload_no_file_returns_400(self):
        resp = self.client.post(self._list_url(), {})
        self.assertEqual(resp.status_code, 400)
        self.assertIn("No file provided", resp.json()["detail"])

    def test_upload_too_large_returns_400(self):
        big_content = b"x" * (20 * 1024 * 1024 + 1)
        uploaded = self._make_file(content=big_content)
        resp = self.client.post(self._list_url(), {"file": uploaded})
        self.assertEqual(resp.status_code, 400)
        self.assertIn("exceeds maximum size", resp.json()["detail"])

    def test_upload_non_owner_returns_403(self):
        # Public note: the UUID access check passes for bob and the
        # owner-only upload guard is what rejects him. (On a private
        # note the access check fires first with 400.)
        self.note.is_public = True
        self.note.save(update_fields=["is_public"])
        self._as_bob()
        uploaded = self._make_file()
        resp = self.client.post(self._list_url(note_uuid=self.note_uuid), {"file": uploaded})
        self.assertEqual(resp.status_code, 403)

    def test_upload_requires_auth(self):
        self._sign_out()
        uploaded = self._make_file()
        resp = self.client.post(self._list_url(), {"file": uploaded})
        self.assertEqual(resp.status_code, 401)

    def test_upload_to_own_note_allowed(self):
        """User can upload to their own note via UUID endpoint."""
        self._as_bob()
        uploaded = self._make_file()
        resp = self.client.post(
            self._list_url(note_uuid=self.other_note_uuid),
            {"file": uploaded},
        )
        self.assertEqual(resp.status_code, 201)
        data = resp.json()
        self.assertEqual(data["original_filename"], "test.txt")

    # ------------------------------------------------------------------
    # DELETE — delete attachment
    # ------------------------------------------------------------------

    def test_delete_success(self):
        uploaded = self._make_file()
        resp = self.client.post(self._list_url(), {"file": uploaded})
        attachment_id = resp.json()["id"]

        resp2 = self.client.delete(self._detail_url(attachment_id))
        self.assertEqual(resp2.status_code, 204)

        # Verify it's gone
        resp3 = self.client.get(self._list_url())
        self.assertEqual(resp3.json(), [])

    def test_delete_non_owner_returns_403(self):
        uploaded = self._make_file()
        resp = self.client.post(self._list_url(), {"file": uploaded})
        attachment_id = resp.json()["id"]

        self.note.is_public = True
        self.note.save(update_fields=["is_public"])
        self._as_bob()
        resp2 = self.client.delete(self._detail_url(attachment_id))
        self.assertEqual(resp2.status_code, 403)

    def test_delete_requires_auth(self):
        uploaded = self._make_file()
        resp = self.client.post(self._list_url(), {"file": uploaded})
        attachment_id = resp.json()["id"]

        self._sign_out()
        resp2 = self.client.delete(self._detail_url(attachment_id))
        self.assertEqual(resp2.status_code, 401)

    def test_delete_nonexistent_returns_404(self):
        resp = self.client.delete(self._detail_url(99999))
        self.assertEqual(resp.status_code, 404)

    # ------------------------------------------------------------------
    # Storage path uses UUID (not integer note_id)
    # ------------------------------------------------------------------

    def test_upload_path_contains_uuid(self):
        uploaded = self._make_file()
        resp = self.client.post(self._list_url(), {"file": uploaded})
        self.assertEqual(resp.status_code, 201)
        data = resp.json()
        # The file URL embeds the dashless uuid.hex form
        # (user_upload/.../note_<uuid.hex>/...).
        self.assertIn(self.note.uuid.hex, data["url"])
        # The file URL should NOT contain the integer note id
        self.assertNotIn(f"note_{self.note.id}", data["url"])


class NoteNamePerCourseTests(TestCase):
    """Note.name is a URL-safe, course-unique slug powering per-note links
    and in-course markdown link resolution (0.1.177)."""

    def setUp(self):
        self.user = User.objects.create_user(username="namer@example.com", password="pw")
        self.creator = Creator.objects.create(user_id=self.user)
        self.course = Course.objects.create(
            creator_id=self.creator, slug="name-course", title="Name Course"
        )
        self.token = Token.objects.create(user=self.user)

    def _auth(self):
        return {"HTTP_AUTHORIZATION": f"Token {self.token.key}"}

    def test_ensure_note_name_slugifies_title(self):
        from notes.services import ensure_note_name

        note = Note.objects.create(
            creator_id=self.creator, course_id=self.course,
            sharing_id="n-slug", title="Optical Flow & SfM",
        )
        ensure_note_name(note)
        self.assertEqual(note.name, "optical-flow-sfm")

    def test_ensure_note_name_dedupes_within_course(self):
        from notes.services import ensure_note_name

        a = Note.objects.create(
            creator_id=self.creator, course_id=self.course,
            sharing_id="n-a", title="Filters", name="filters",
        )
        b = Note.objects.create(
            creator_id=self.creator, course_id=self.course,
            sharing_id="n-b", title="Filters",
        )
        ensure_note_name(b)
        self.assertEqual(a.name, "filters")
        self.assertEqual(b.name, "filters-2")

    def test_ensure_note_name_from_git_path_index_uses_folder(self):
        from notes.services import ensure_note_name

        note = Note.objects.create(
            creator_id=self.creator, course_id=self.course,
            sharing_id="n-idx", title="Overview",
            git_path="docs/cv/advances/index.md",
        )
        ensure_note_name(note)
        self.assertEqual(note.name, "advances")

    def test_create_endpoint_assigns_name(self):
        resp = self.client.post(
            "/api/v1/notes/",
            data=json.dumps({
                "title": "My First Note",
                "content": "# My First Note\n\nbody",
                "course_id": self.course.id,
            }),
            content_type="application/json",
            **self._auth(),
        )
        self.assertEqual(resp.status_code, 201, resp.content)
        self.assertEqual(resp.json().get("name"), "my-first-note")

    def test_name_unique_constraint_enforced(self):
        from django.db import IntegrityError

        Note.objects.create(
            creator_id=self.creator, course_id=self.course,
            sharing_id="c-1", title="A", name="dup",
        )
        with self.assertRaises(IntegrityError):
            Note.objects.create(
                creator_id=self.creator, course_id=self.course,
                sharing_id="c-2", title="B", name="dup",
            )

class NoteUrlAccessPolicyTests(TestCase):
    """0.1.179 note-URL access policy: public notes are readable
    anonymously by uuid; private notes are readable by the owner and by
    ACTIVE subscribers of their course; everyone else is refused."""

    def setUp(self):
        self.owner_user = User.objects.create_user(username="owner@example.com", password="pw")
        self.owner = Creator.objects.create(user_id=self.owner_user)
        self.sub_user = User.objects.create_user(username="sub@example.com", password="pw")
        self.subscriber = Creator.objects.create(user_id=self.sub_user)
        self.other_user = User.objects.create_user(username="other@example.com", password="pw")
        self.other = Creator.objects.create(user_id=self.other_user)
        self.course = Course.objects.create(
            creator_id=self.owner, slug="url-course", title="URL Course"
        )
        self.public_note = Note.objects.create(
            creator_id=self.owner, course_id=self.course,
            sharing_id="url-pub", title="Public", is_public=True,
            content="# public",
        )
        self.private_note = Note.objects.create(
            creator_id=self.owner, course_id=self.course,
            sharing_id="url-priv", title="Private", is_public=False,
            content="# private",
        )
        self.sub_token = Token.objects.create(user=self.sub_user)
        self.other_token = Token.objects.create(user=self.other_user)

    def _get(self, note, token=None):
        headers = {"HTTP_AUTHORIZATION": f"Token {token.key}"} if token else {}
        return self.client.get(f"/api/v1/notes/uuid/{note.uuid}/", **headers)

    def test_public_note_readable_anonymously_by_uuid(self):
        resp = self._get(self.public_note)
        self.assertEqual(resp.status_code, 200, resp.content)
        self.assertEqual(resp.json()["title"], "Public")

    def test_private_note_refused_anonymously(self):
        resp = self._get(self.private_note)
        self.assertGreaterEqual(resp.status_code, 400)

    def test_private_note_readable_by_active_subscriber(self):
        CourseSubscription.objects.create(
            creator_id=self.subscriber, course_id=self.course, is_active=True,
        )
        resp = self._get(self.private_note, token=self.sub_token)
        self.assertEqual(resp.status_code, 200, resp.content)
        self.assertEqual(resp.json()["title"], "Private")
        # Subscribers can read but never edit.
        self.assertFalse(resp.json()["can_edit"])

    def test_private_note_refused_for_inactive_subscription(self):
        CourseSubscription.objects.create(
            creator_id=self.subscriber, course_id=self.course, is_active=False,
        )
        resp = self._get(self.private_note, token=self.sub_token)
        self.assertGreaterEqual(resp.status_code, 400)

    def test_private_note_refused_for_unrelated_user(self):
        resp = self._get(self.private_note, token=self.other_token)
        self.assertGreaterEqual(resp.status_code, 400)

class UncategorizedNoteFilterTests(TestCase):
    """0.1.190: `course_id=none` lists only notes in no category — the
    editor's Inbox folder, which previously showed every owned note."""

    def setUp(self):
        self.user = User.objects.create_user(username="inbox@example.com", password="pw")
        self.creator = Creator.objects.create(user_id=self.user)
        self.course = Course.objects.create(
            creator_id=self.creator, slug="inbox-course", title="Categorised",
        )
        self.loose = Note.objects.create(
            creator_id=self.creator, course_id=None,
            sharing_id="inbox-loose", title="Loose note",
        )
        self.filed = Note.objects.create(
            creator_id=self.creator, course_id=self.course,
            sharing_id="inbox-filed", title="Filed note",
        )
        self.token = Token.objects.create(user=self.user)

    def _titles(self, qs=""):
        resp = self.client.get(
            f"/api/v1/notes/?limit=50{qs}",
            HTTP_AUTHORIZATION=f"Token {self.token.key}",
        )
        self.assertEqual(resp.status_code, 200, resp.content)
        return [n["title"] for n in resp.json()["results"]]

    def test_uncategorized_only_excludes_filed_notes(self):
        titles = self._titles("&course_id=none")
        self.assertIn("Loose note", titles)
        self.assertNotIn("Filed note", titles)

    def test_null_and_uncategorized_aliases_work(self):
        for alias in ("null", "uncategorized"):
            self.assertNotIn("Filed note", self._titles(f"&course_id={alias}"))

    def test_no_course_id_still_lists_everything(self):
        titles = self._titles()
        self.assertIn("Loose note", titles)
        self.assertIn("Filed note", titles)

    def test_numeric_course_id_still_filters_to_that_course(self):
        titles = self._titles(f"&course_id={self.course.id}")
        self.assertEqual(titles, ["Filed note"])
