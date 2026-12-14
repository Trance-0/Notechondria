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
