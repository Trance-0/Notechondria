from django.contrib.auth.models import User
from django.utils import timezone
from courses.models import Course, CourseSubscription
from creators.models import Creator
from planner.models import HeatmapActivity
from .models import Bookmark, Note
from .services import CourseGitError, apply_course_git_binding
from .test_support import CourseApiTestCase


class LibraryTests(CourseApiTestCase):
    url = "/api/v1/bookmarks/"

    def setUp(self):
        super().setUp()
        self.other = Creator.objects.create(user_id=User.objects.create_user("other"))
        self.post = Note.objects.create(
            creator_id=self.other, title="An idea", sharing_id="other", is_public=True,
            custom_meta='{"tags":["Botany", {"key":"private"}], "private":"omit"}',
            metadata_json='{"format":"post","secret":"must stay in detail"}',
        )

    def change(self, **data):
        return self.client.patch(self.url, data, content_type="application/json", **self._auth_headers())

    def bookmarks(self):
        return self.client.get(self.url, **self._auth_headers()).json()

    def test_saved_list_is_private_and_replay_safe(self):
        self.assertIn(self.client.get(self.url).status_code, [401, 403])
        Bookmark.objects.create(creator=self.other, note=self.post)
        self.assertEqual(self.bookmarks(), [])
        self.change(add=[self.note.id, self.post.id])
        self.change(add=[self.post.id])
        self.assertEqual(len(self.bookmarks()), 2)
        self.change(remove=[self.note.id, self.post.id])
        self.assertEqual(self.bookmarks(), [])
        self.assertEqual(Bookmark.objects.get().creator, self.other)
        self.assertEqual(self.change(add=[-1]).status_code, 400)

    def test_access_is_rechecked_at_read_and_write(self):
        self.post.is_public = False
        self.post.course_id = Course.objects.create(creator_id=self.other, slug="other", title="Other")
        self.post.save()
        self.assertEqual(self.change(add=[self.post.pk]).json(), [])
        self.assertFalse(Bookmark.objects.exists())
        sub = CourseSubscription.objects.create(course_id=self.post.course_id, creator_id=self.creator)
        saved = self.change(add=[self.post.pk]).json()[0]
        self.assertEqual(saved["format"], "post")
        self.assertNotIn("metadata_json", saved)
        self.assertNotIn("custom_meta", saved)
        self.assertEqual(saved["tags"], ["Botany"])
        sub.delete()
        self.assertEqual(self.bookmarks(), [])
        self.post.is_public = True
        self.post.deleted_at = timezone.now()
        self.post.save()
        self.assertEqual(self.bookmarks(), [])

    def test_front_page_and_edit_do_not_track_readers_or_writing(self):
        front = self.client.get("/api/v1/front-page/", **self._auth_headers()).json()
        self.assertNotIn("upcoming_events", front)
        self.assertNotIn("heatmap", front)
        self.assertEqual(front["recent_notes"][0]["format"], "post")
        response = self.client.patch(
            f"/api/v1/notes/{self.note.pk}/", {"content": "A new paragraph"},
            content_type="application/json", **self._auth_headers(),
        )
        self.assertEqual(response.status_code, 200)
        self.assertFalse(HeatmapActivity.objects.exists())

    def test_session_restores_profile_without_echoing_credentials(self):
        session = self.client.get("/api/v1/auth/session/", **self._auth_headers()).json()
        self.assertTrue(session["authenticated"])
        self.assertEqual(session["user"]["username"], self.user.username)
        self.assertNotIn("token", session)
        self.assertEqual(self.client.post("/api/v1/auth/logout/", **self._auth_headers()).status_code, 204)

    def test_repo_belongs_to_one_of_my_courses(self):
        apply_course_git_binding(self.creator, self.course, repo="me/library")
        other = Course.objects.create(creator_id=self.creator, slug="other", title="Other")
        with self.assertRaises(CourseGitError):
            apply_course_git_binding(self.creator, other, repo="ME/Library")
        self.assertFalse(other.git_repo)

    def test_repointing_a_binding_requires_new_write_consent(self):
        from courses.git_service import CourseGitServiceError, integration_for
        from creators.models import GithubIntegration

        integration = GithubIntegration.objects.create(
            creator=self.creator, installation_id="1", repo_full_name="me/backup",
        )
        for params in ({"repo": "me/.."}, {"repo": "ME/Backup"}, {"branch": "../bad"},
                       {"branch": "bad#ref"}, {"branch": "bad?ref"}):
            with self.assertRaises(CourseGitError):
                apply_course_git_binding(self.creator, self.course, **params)
        apply_course_git_binding(self.creator, self.course, repo="me/a", sync_enabled=True)
        self.course.refresh_from_db()
        with self.assertRaises(CourseGitServiceError):
            integration_for(self.course)
        integration.installation_verified = True
        integration.save()
        self.assertEqual(integration_for(self.course), integration)
        for change in ({"branch": "docs/source"}, {"repo": "me/b"}):
            state = apply_course_git_binding(self.creator, self.course, **change)
            self.assertFalse(state["sync_enabled"])
            self.assertIsNone(state["pending_since"])
            apply_course_git_binding(self.creator, self.course, sync_enabled=True)

    def test_ordinary_notes_link_on_first_import_without_duplication(self):
        from courses.course_package import course_files
        from courses.course_repo import CONFIG_FILENAME, load_course_config, parse_course_repo
        from courses.git_service import apply_documents, CourseGitServiceError, serialize_course_for_sync

        self.note.content = "Original text"
        self.note.save()
        second = Note.objects.create(
            creator_id=self.creator, course_id=self.course, title=self.note.title,
            content="Another note", sharing_id="second",
        )
        for key, attrs in (
            ("foreign", {"creator_id": self.other}),
            ("deleted", {"deleted_at": timezone.now()}),
            ("comment", {"note_type": "C"}),
        ):
            Note.objects.create(
                course_id=self.course, sharing_id=key, git_path=f"notes/{key}.md",
                **{"creator_id": self.creator, **attrs},
            )
        files = course_files(self.course)
        config = load_course_config(files.pop(CONFIG_FILENAME))
        self.assertEqual(len(files), 2)
        parsed = parse_course_repo(files, config)
        preview = apply_documents(self.course, parsed, preview=True)
        self.assertEqual((preview["created"], preview["updated"]), (0, 2))
        self.note.refresh_from_db()
        self.assertIsNone(self.note.git_path)
        second.content = "Changed after preview"
        second.save()
        with self.assertRaises(CourseGitServiceError):
            apply_documents(self.course, parsed, revision=preview["revision"])
        preview = apply_documents(self.course, parsed, preview=True)
        apply_documents(self.course, parsed, revision=preview["revision"])
        self.note.refresh_from_db()
        second.refresh_from_db()
        self.assertEqual(self.note.content, "Original text")
        self.assertEqual(second.versions.get().content, "Changed after preview")
        self.assertEqual({self.note.git_path, second.git_path}, set(files))
        exported = course_files(self.course)
        exported.pop(CONFIG_FILENAME)
        self.assertEqual(exported, files)
        self.assertEqual(set(serialize_course_for_sync(self.course)), set(files))
        again = apply_documents(self.course, parsed, preview=True)
        self.assertEqual((again["created"], again["updated"]), (0, 0))

    def test_sync_refreshes_title_and_format_without_adding_yaml_to_plain_notes(self):
        from courses.course_package import course_files
        from courses.course_repo import parse_frontmatter
        from courses.git_service import serialize_course_for_sync

        self.note.title = "Renamed"
        self.note.content = "Body\n"
        self.note.git_path = "notes/first.md"
        for old, current in (("post", "note"), ("note", "post")):
            self.note.custom_meta = '{"title":"Original","format":"%s","tags":["field"]}' % old
            self.note.metadata_json = '{"format":"%s"}' % current
            self.note.save()
            for writer in (serialize_course_for_sync, course_files):
                meta, body = parse_frontmatter(writer(self.course)[self.note.git_path])
                self.assertEqual((meta["title"], meta["format"], meta["tags"]), ("Renamed", current, ["field"]))
                self.assertEqual(body.strip(), "Body")
        self.note.custom_meta = ""
        self.note.metadata_json = '{"format":"note"}'
        self.note.save()
        self.assertEqual(serialize_course_for_sync(self.course)[self.note.git_path], "Body\n")

    def test_moving_notes_drops_the_source_repository_mapping(self):
        from courses.git_service import serialize_course_for_sync
        from mcp.tools import _update_note

        target = Course.objects.create(creator_id=self.creator, slug="other", title="Other")
        path = "notes/basics/index.md"
        Note.objects.create(
            creator_id=self.creator, course_id=target, sharing_id="target", name="basics",
            git_path=path, content="Destination\n",
        )
        for route in ("id", "uuid", "upsert", "mcp"):
            with self.subTest(route=route):
                self.note.course_id = self.course
                self.note.git_path = path
                self.note.name = "basics"
                self.note.client_draft_id = "move"
                self.note.save()
                data = {"course_id": target.id, "title": "Moved"}
                if route == "mcp":
                    _update_note(self.user, self.creator, {"note_id": self.note.id, **data})
                else:
                    url = {"id": f"/api/v1/notes/{self.note.id}/",
                           "uuid": f"/api/v1/notes/uuid/{self.note.uuid}/", "upsert": "/api/v1/notes/"}[route]
                    send = self.client.post if route == "upsert" else self.client.patch
                    response = send(url, {**data, "client_draft_id": "move"},
                                    content_type="application/json", **self._auth_headers())
                    self.assertEqual(response.status_code, 200, response.content)
                self.note.refresh_from_db()
                self.assertEqual(self.note.course_id_id, target.id)
                self.assertIsNone(self.note.git_path)
                self.assertEqual(serialize_course_for_sync(target), {path: "Destination\n"})

    def test_mdx_round_trip_preserves_components_and_metadata(self):
        from courses.git_service import serialize_course_for_sync
        self.note.git_path = "docs/intro.mdx"
        self.note.title = "Intro"
        self.note.custom_meta = '{"title":"Intro"}'
        self.note.content = "import Card from './Card'\n\n<Card count={42} />\n"
        self.note.save()
        source = serialize_course_for_sync(self.course)[self.note.git_path]
        self.assertIn("title: Intro", source)
        self.assertTrue(source.endswith(self.note.content))

    def test_template_preview_round_trip_and_conflict(self):
        from unittest.mock import patch
        from creators.models import GithubIntegration
        from courses.course_repo import CONFIG_FILENAME

        created = self.client.post(
            "/api/v1/courses/", {"title": "Physics", "from_template": True},
            content_type="application/json", **self._auth_headers(),
        )
        self.assertEqual(created.status_code, 201)
        course = Course.objects.get(id=created.json()["id"])
        self.assertFalse(course.git_repo)
        self.assertFalse(course.git_sync_enabled)
        self.assertEqual(course.notes.count(), 2)
        root = f"/api/v1/courses/{course.id}/"
        payload = self.client.get(root + "export/", **self._auth_headers()).json()
        files = payload["files"]
        config = files.pop(CONFIG_FILENAME)
        self.assertEqual(set(files), {"notes/basics/index.md", "notes/basics/first-note.md"})
        self.assertFalse(GithubIntegration.objects.exists())
        GithubIntegration.objects.create(creator=self.creator, installation_id="1", installation_verified=True)
        apply_course_git_binding(self.creator, course, repo="me/physics")
        url = root + "git/import/"
        files["notes/basics/extra.mdx"] = "# Example\n<Chart />"
        with patch("courses.git_service.fetch_course_repo", return_value=(config, files, list(files))):
            preview = self.client.get(url, **self._auth_headers()).json()
            self.assertEqual((preview["created"], preview["updated"]), (1, 0))
            self.assertEqual(course.notes.count(), 2)
            files["notes/basics/index.md"] += "\n## Observations\nNew text"
            stale = self.client.post(url, {"revision": preview["revision"]},
                                     content_type="application/json", **self._auth_headers())
            self.assertEqual(stale.status_code, 400)
            self.assertEqual(course.notes.count(), 2)
            latest = self.client.get(url, **self._auth_headers()).json()
            result = self.client.post(url, {"revision": latest["revision"]},
                                      content_type="application/json", **self._auth_headers())
            self.assertEqual(result.status_code, 200)
            self.assertEqual(result.json()["updated"], 1)
            self.assertEqual(course.notes.count(), 3)
            self.assertTrue(course.notes.get(git_path="notes/basics/index.md").versions.exists())

        # The block editor must see the same Markdown for untouched starters
        # and replaced files, including the first paragraph and subheadings.
        for filename in ("first-note.md", "index.md"):
            note = course.notes.get(git_path=f"notes/basics/{filename}")
            detail = f"/api/v1/notes/{note.id}/"
            blocks = self.client.get(detail, **self._auth_headers()).json()["blocks"]
            original = note.content.strip()
            self.assertIn(original, "\n".join(block["text"] for block in blocks))
            added = self.client.post(detail + "blocks/", {"block_type": "N", "text": "Appendix"},
                                     content_type="application/json", **self._auth_headers())
            self.assertEqual(added.status_code, 201)
            note.refresh_from_db()
            self.assertIn(original, note.content)
            self.assertTrue(note.content.endswith("Appendix"))

    def test_first_block_preserves_older_markdown_without_an_index(self):
        self.note.content = "# Imported\nAn earlier paragraph."
        self.note.save()
        self.client.post(f"/api/v1/notes/{self.note.id}/blocks/", {"block_type": "N", "text": "Added"},
                         content_type="application/json", **self._auth_headers())
        self.note.refresh_from_db()
        self.assertEqual(self.note.content, "# Imported\n\nAn earlier paragraph.\n\nAdded")

    def test_export_never_includes_another_users_course(self):
        other = Course.objects.create(creator_id=self.other, title="Other", slug="different")
        result = self.client.get(f"/api/v1/courses/{other.id}/export/", **self._auth_headers())
        self.assertEqual(result.status_code, 404)
