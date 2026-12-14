import json
from django.contrib.auth.models import User
from django.utils import timezone
from django.test import Client, TestCase
from rest_framework.authtoken.models import Token
from creators.models import Creator
from courses.models import Course, CourseSubscription
from .models import Note


class FrontPageCarouselTests(TestCase):
    """0.1.180: the public-courses carousel only lists courses with at
    least one public note — stale personal buckets stay off the front
    page."""

    def setUp(self):
        self.user = User.objects.create_user(username="front@example.com", password="pw")
        self.creator = Creator.objects.create(user_id=self.user)

    def test_carousel_excludes_courses_without_public_notes(self):
        public_course = Course.objects.create(
            creator_id=self.creator, slug="pub-course", title="Public Course"
        )
        Note.objects.create(
            creator_id=self.creator, course_id=public_course,
            sharing_id="fp-pub", title="Shown", is_public=True,
        )
        stale_inbox = Course.objects.create(
            creator_id=self.creator, slug="stale-inbox", title="Inbox",
            description="Offline-first local note bucket",
        )
        Note.objects.create(
            creator_id=self.creator, course_id=stale_inbox,
            sharing_id="fp-priv", title="Hidden", is_public=False,
        )
        empty_course = Course.objects.create(
            creator_id=self.creator, slug="empty-course", title="Empty"
        )
        self.assertIsNotNone(empty_course)

        resp = self.client.get("/api/v1/front-page/")
        self.assertEqual(resp.status_code, 200)
        payload = resp.json()
        titles = [c["title"] for c in payload["carousel_courses"]]
        self.assertIn("Public Course", titles)
        self.assertNotIn("Inbox", titles)
        self.assertNotIn("Empty", titles)
        default = payload.get("default_course")
        if default is not None:
            self.assertEqual(default["title"], "Public Course")


class CourseNotesPerformanceTests(TestCase):
    """0.1.185: course-notes must not do per-row storage I/O and must
    paginate on request."""

    def setUp(self):
        self.user = User.objects.create_user(username="perf@example.com", password="pw")
        self.creator = Creator.objects.create(user_id=self.user)
        self.course = Course.objects.create(
            creator_id=self.creator, slug="perf-course", title="Perf Course"
        )
        for i in range(25):
            Note.objects.create(
                creator_id=self.creator, course_id=self.course,
                sharing_id=f"perf-{i}", title=f"Note {i}",
                content=f"# Note {i}\nbody", is_public=True,
            )
        self.token = Token.objects.create(user=self.user)

    def _auth(self):
        return {"HTTP_AUTHORIZATION": f"Token {self.token.key}"}

    def test_bare_list_still_returned_without_limit(self):
        resp = self.client.get(f"/api/v1/courses/{self.course.id}/notes/")
        self.assertEqual(resp.status_code, 200)
        self.assertIsInstance(resp.json(), list)
        self.assertEqual(len(resp.json()), 25)

    def test_paginated_envelope_with_limit(self):
        resp = self.client.get(
            f"/api/v1/courses/{self.course.id}/notes/?limit=10&offset=0")
        self.assertEqual(resp.status_code, 200)
        page = resp.json()
        self.assertEqual(len(page["results"]), 10)
        self.assertEqual(page["total"], 25)
        self.assertTrue(page["has_more"])
        resp2 = self.client.get(
            f"/api/v1/courses/{self.course.id}/notes/?limit=10&offset=20")
        page2 = resp2.json()
        self.assertEqual(len(page2["results"]), 5)
        self.assertFalse(page2["has_more"])

    def test_author_payload_does_no_storage_io(self):
        """The per-row author payload must never touch storage — the old
        ensure_creator_avatar/storage.exists path cost one R2 HEAD per
        note (a 193-note course took ~15s)."""
        from unittest.mock import patch

        def _boom(*args, **kwargs):  # noqa: ANN001
            raise AssertionError("storage.exists() called in list path")

        with patch("creators.utils.creator_has_image_file", side_effect=_boom):
            resp = self.client.get(
                f"/api/v1/courses/{self.course.id}/notes/?limit=10")
        self.assertEqual(resp.status_code, 200, resp.content)

    def test_author_payload_memoized_per_request(self):
        from unittest.mock import patch
        from notes import api_common as notes_api

        calls = {"n": 0}
        original = notes_api._avatar_cache_bust

        def counting(url, creator):
            calls["n"] += 1
            return original(url, creator)

        with patch.object(notes_api, "_avatar_cache_bust", counting):
            resp = self.client.get(
                f"/api/v1/courses/{self.course.id}/notes/?limit=25")
        self.assertEqual(resp.status_code, 200)
        # 25 rows, one shared author → the payload computed once.
        self.assertEqual(calls["n"], 1)


class ImportedNoteOrderAndBindPendingTests(TestCase):
    """0.1.188: imported courses read top-to-bottom, and binding without
    sync enabled doesn't report a permanently pending sync."""

    def setUp(self):
        self.user = User.objects.create_user(username="order@example.com", password="pw")
        self.creator = Creator.objects.create(user_id=self.user)
        self.token = Token.objects.create(user=self.user)

    def _auth(self):
        return {"HTTP_AUTHORIZATION": f"Token {self.token.key}"}

    def test_import_sets_reading_order_and_list_follows_it(self):
        from unittest.mock import patch
        from creators.models import GithubIntegration
        import courses.git_service as git_service

        course = Course.objects.create(
            creator_id=self.creator, slug="ord-course", title="Ord Course",
            git_repo="octo/docs", git_branch="main",
        )
        GithubIntegration.objects.create(
            creator=self.creator, installation_id="inst-ord", installation_verified=True,
        )
        # Two modules; frontmatter `order` fixes the within-module order.
        files = {
            "docs/aa/index.md": "---\ntitle: AA\norder: 1\n---\n# AA\n",
            "docs/aa/second.md": "---\ntitle: A2\norder: 2\n---\n# A2\n",
            "docs/bb/only.md": "---\ntitle: B1\norder: 1\n---\n# B1\n",
        }
        cfg = "preset: vitepress\ncontent:\n  module_depth: 1\n"
        with patch.object(git_service, "fetch_course_repo",
                          return_value=(cfg, files, list(files))):
            preview = git_service.import_course_from_repo(course, preview=True)
            git_service.import_course_from_repo(course, revision=preview["revision"])

        orders = list(
            Note.objects.filter(course_id=course)
            .order_by("sort_order")
            .values_list("sort_order", "title")
        )
        # Every imported note gets a positive, strictly increasing position.
        self.assertTrue(all(o > 0 for o, _ in orders))
        self.assertEqual([o for o, _ in orders], sorted(o for o, _ in orders))
        self.assertEqual(len(orders), 3)

        # The API lists them in that reading order (not by edit recency).
        resp = self.client.get(f"/api/v1/courses/{course.id}/notes/", **self._auth())
        self.assertEqual(resp.status_code, 200)
        api_titles = [n["title"] for n in resp.json()]
        self.assertEqual(api_titles, [t for _, t in orders])

    def test_native_notes_keep_recency_order(self):
        """sort_order is 0 for natively-created notes, so the secondary
        `-last_edit` key preserves the old behaviour."""
        course = Course.objects.create(
            creator_id=self.creator, slug="nat-course", title="Nat Course",
        )
        first = Note.objects.create(
            creator_id=self.creator, course_id=course,
            sharing_id="nat-1", title="Older", is_public=True,
        )
        second = Note.objects.create(
            creator_id=self.creator, course_id=course,
            sharing_id="nat-2", title="Newer", is_public=True,
        )
        self.assertEqual(first.sort_order, 0)
        self.assertEqual(second.sort_order, 0)
        resp = self.client.get(f"/api/v1/courses/{course.id}/notes/", **self._auth())
        self.assertEqual([n["title"] for n in resp.json()], ["Newer", "Older"])

    def test_bind_without_sync_enabled_is_not_pending(self):
        course = Course.objects.create(
            creator_id=self.creator, slug="bind-course", title="Bind Course",
        )
        resp = self.client.put(
            f"/api/v1/courses/{course.id}/git/",
            data=json.dumps({"repo": "octo/repo", "sync_enabled": False}),
            content_type="application/json", **self._auth(),
        )
        self.assertEqual(resp.status_code, 200, resp.content)
        self.assertTrue(resp.json()["is_bound"])
        self.assertFalse(resp.json()["sync_enabled"])
        self.assertIsNone(resp.json()["pending_since"])

    def test_bind_with_sync_enabled_arms_pending(self):
        course = Course.objects.create(
            creator_id=self.creator, slug="bind2-course", title="Bind2 Course",
        )
        resp = self.client.put(
            f"/api/v1/courses/{course.id}/git/",
            data=json.dumps({"repo": "octo/repo", "sync_enabled": True}),
            content_type="application/json", **self._auth(),
        )
        self.assertEqual(resp.status_code, 200, resp.content)
        self.assertIsNotNone(resp.json()["pending_since"])
