import json
from django.contrib.auth.models import User
from django.utils import timezone
from django.test import Client, TestCase
from rest_framework.authtoken.models import Token
from creators.models import Creator
from courses.models import Course, CourseOperationLog, CourseOperationTypeChoices, CourseSubscription
from planner.models import PlannerEvent
from .models import Note, RecycleBinEntry


from .test_support import CourseApiTestCase


class CourseApiTests(CourseApiTestCase):
    def test_front_page_recommendations_only_return_public_notes(self):
        Note.objects.create(
            creator_id=self.creator,
            course_id=self.course,
            sharing_id='front-public',
            title='Front public',
            is_public=True,
            content='# Front public\n\nVisible on front page.',
        )
        Note.objects.create(
            creator_id=self.creator,
            course_id=self.course,
            sharing_id='front-private',
            title='Front private',
            is_public=False,
            content='# Front private\n\nShould stay hidden.',
        )

        response = self.client.get('/api/v1/front-page/')

        self.assertEqual(response.status_code, 200)
        titles = [row['title'] for row in response.json()['recommended_notes']]
        self.assertIn('Front public', titles)
        self.assertNotIn('Front private', titles)

    def test_note_delete_restore_and_empty_recycle_bin(self):
        note = Note.objects.create(
            creator_id=self.creator,
            course_id=self.course,
            sharing_id='trash-share',
            title='Trash me',
            content='# Trash me\n\nSoon deleted.',
        )

        delete_response = self.client.delete(
            f'/api/v1/notes/{note.id}/',
            **self._auth_headers(),
        )
        self.assertEqual(delete_response.status_code, 204)
        note.refresh_from_db()
        self.assertIsNotNone(note.deleted_at)
        self.assertEqual(
            RecycleBinEntry.objects.filter(creator_id=self.creator, note_id=note).count(),
            1,
        )

        deleted_response = self.client.get(
            '/api/v1/notes/deleted/',
            **self._auth_headers(),
        )
        self.assertEqual(deleted_response.status_code, 200)
        self.assertEqual([row['title'] for row in deleted_response.json()], ['Trash me'])

        restore_response = self.client.post(
            f'/api/v1/notes/{note.id}/restore/',
            data=json.dumps({}),
            content_type='application/json',
            **self._auth_headers(),
        )
        self.assertEqual(restore_response.status_code, 200)
        note.refresh_from_db()
        self.assertIsNone(note.deleted_at)
        self.assertFalse(
            RecycleBinEntry.objects.filter(creator_id=self.creator, note_id=note).exists()
        )

        self.client.delete(f'/api/v1/notes/{note.id}/', **self._auth_headers())
        empty_response = self.client.delete(
            '/api/v1/notes/deleted/empty/',
            **self._auth_headers(),
        )
        self.assertEqual(empty_response.status_code, 200)
        self.assertEqual(empty_response.json()['count'], 1)
        self.assertFalse(Note.objects.filter(id=note.id).exists())
        self.assertFalse(RecycleBinEntry.objects.filter(creator_id=self.creator).exists())

    def test_note_create_is_idempotent_for_client_draft_id(self):
        payload = {
            'title': 'Draft sync',
            'description': 'Synced from local draft',
            'content': '# Draft sync\n\nFirst upload.',
            'client_draft_id': 'draft-abc',
            'metadata_json': json.dumps({'section': 'one'}),
        }

        first_response = self.client.post(
            '/api/v1/notes/',
            data=json.dumps(payload),
            content_type='application/json',
            **self._auth_headers(),
        )
        second_response = self.client.post(
            '/api/v1/notes/',
            data=json.dumps(payload),
            content_type='application/json',
            **self._auth_headers(),
        )

        self.assertEqual(first_response.status_code, 201)
        self.assertEqual(second_response.status_code, 200)
        self.assertEqual(first_response.json()['id'], second_response.json()['id'])
        self.assertEqual(
            Note.objects.filter(creator_id=self.creator, client_draft_id='draft-abc').count(),
            1,
        )

    def test_note_search_supports_keyword_and_fuzzy_matching(self):
        Note.objects.create(
            creator_id=self.creator,
            course_id=self.course,
            sharing_id='search-share',
            title='Meaningful Structures',
            content='# Meaningful Structures\n\nKeyword and fuzzy match target.',
        )

        response = self.client.get(
            '/api/v1/notes/?q=meanng strctres',
            **self._auth_headers(),
        )

        self.assertEqual(response.status_code, 200)
        titles = [row['title'] for row in response.json()]
        self.assertIn('Meaningful Structures', titles)

    def test_note_list_scope_all_includes_public_notes_from_other_users(self):
        # Foreign creator publishes one public note and one private note.
        foreign_user = User.objects.create_user(username='stranger@example.com', password='pw')
        foreign_creator = Creator.objects.create(user_id=foreign_user)
        foreign_course = Course.objects.create(
            creator_id=foreign_creator,
            slug='foreign-catalog',
            title='Foreign Catalog',
        )
        Note.objects.create(
            creator_id=foreign_creator,
            course_id=foreign_course,
            sharing_id='foreign-pub',
            title='Foreign Public Note',
            is_public=True,
            content='Shared reading for everyone.',
        )
        Note.objects.create(
            creator_id=foreign_creator,
            course_id=foreign_course,
            sharing_id='foreign-priv',
            title='Foreign Private Note',
            is_public=False,
            content='Private draft.',
        )
        # Own note (private) to confirm personal scope still works.
        Note.objects.create(
            creator_id=self.creator,
            course_id=self.course,
            sharing_id='own-priv',
            title='Own Private Note',
        )

        personal_response = self.client.get(
            '/api/v1/notes/?scope=personal',
            **self._auth_headers(),
        )
        self.assertEqual(personal_response.status_code, 200)
        personal_titles = [row['title'] for row in personal_response.json()]
        self.assertIn('Own Private Note', personal_titles)
        self.assertNotIn('Foreign Public Note', personal_titles)
        self.assertNotIn('Foreign Private Note', personal_titles)

        all_response = self.client.get(
            '/api/v1/notes/?scope=all',
            **self._auth_headers(),
        )
        self.assertEqual(all_response.status_code, 200)
        all_titles = [row['title'] for row in all_response.json()]
        self.assertIn('Own Private Note', all_titles)
        self.assertIn('Foreign Public Note', all_titles)
        # Foreign-owned private notes must never leak into scope=all.
        self.assertNotIn('Foreign Private Note', all_titles)

    def test_course_git_bind_get_and_unlink(self):
        course = Course.objects.create(
            creator_id=self.creator,
            slug='git-course',
            title='Git Course',
        )
        # Bind to a repo.
        bind = self.client.put(
            f'/api/v1/courses/{course.id}/git/',
            data=json.dumps({
                'repo': 'octo-org/course-repo',
                'branch': 'main',
                'sync_enabled': True,
                'sync_timeout_minutes': 10,
            }),
            content_type='application/json',
            **self._auth_headers(),
        )
        self.assertEqual(bind.status_code, 200)
        body = bind.json()
        self.assertEqual(body['repo'], 'octo-org/course-repo')
        self.assertTrue(body['is_bound'])
        self.assertTrue(body['sync_enabled'])
        self.assertEqual(body['sync_timeout_minutes'], 10)
        self.assertIsNotNone(body['pending_since'])
        self.assertTrue(
            CourseOperationLog.objects.filter(
                course_id=course,
                operation_type=CourseOperationTypeChoices.GIT_BIND,
            ).exists()
        )
        # The owner's course serializer now exposes the binding.
        detail = self.client.get(
            f'/api/v1/courses/{course.id}/', **self._auth_headers()
        )
        self.assertEqual(detail.status_code, 200)
        self.assertEqual(detail.json()['git']['repo'], 'octo-org/course-repo')
        # Invalid repo names are rejected.
        bad = self.client.put(
            f'/api/v1/courses/{course.id}/git/',
            data=json.dumps({'repo': 'not-a-valid-repo'}),
            content_type='application/json',
            **self._auth_headers(),
        )
        self.assertEqual(bad.status_code, 400)
        # Unlink clears the repo and disables sync.
        unlink = self.client.delete(
            f'/api/v1/courses/{course.id}/git/', **self._auth_headers()
        )
        self.assertEqual(unlink.status_code, 200)
        self.assertFalse(unlink.json()['is_bound'])
        self.assertFalse(unlink.json()['sync_enabled'])
        self.assertTrue(
            CourseOperationLog.objects.filter(
                course_id=course,
                operation_type=CourseOperationTypeChoices.GIT_UNLINK,
            ).exists()
        )

    def test_course_git_binding_is_owner_only(self):
        other = User.objects.create_user(username='other-git@example.com', password='pw')
        other_creator = Creator.objects.create(user_id=other)
        course = Course.objects.create(
            creator_id=other_creator,
            slug='others-git-course',
            title="Other's Git Course",
        )
        # A non-owner cannot bind.
        resp = self.client.put(
            f'/api/v1/courses/{course.id}/git/',
            data=json.dumps({'repo': 'x/y'}),
            content_type='application/json',
            **self._auth_headers(),
        )
        self.assertEqual(resp.status_code, 403)
        # And the serializer never leaks another owner's binding.
        course.git_repo = 'secret/repo'
        course.save(update_fields=['git_repo'])
        detail = self.client.get(
            f'/api/v1/courses/{course.id}/', **self._auth_headers()
        )
        self.assertEqual(detail.status_code, 200)
        self.assertIsNone(detail.json()['git'])

    def test_course_git_import_creates_and_updates_notes(self):
        from unittest.mock import patch
        from creators.models import GithubIntegration

        course = Course.objects.create(
            creator_id=self.creator, slug='import-course', title='Import Course',
            git_repo='octo/docs', git_branch='main',
        )
        GithubIntegration.objects.create(
            creator=self.creator, installation_id='inst-1', installation_verified=True,
        )
        files = {
            'docs/cv/index.md': '---\ntitle: Computer Vision\nsidebar_position: 1\n---\n# CV\nintro',
            'docs/cv/features.md': '# Features\nbody',
            'docs/.vitepress/config.mts': 'export default {}',  # ignored
        }
        url = f'/api/v1/courses/{course.id}/git/import/'
        with patch('courses.git_service.fetch_course_repo', return_value=(None, files, list(files))):
            missing = self.client.post(url, {}, content_type='application/json', **self._auth_headers())
            self.assertEqual(missing.status_code, 400)
            self.assertIn('revision', missing.json()['detail'])
            preview = self.client.get(url, **self._auth_headers()).json()
            self.assertFalse(course.notes.exists())
            resp = self.client.post(url, {'revision': preview['revision']},
                                    content_type='application/json', **self._auth_headers())
        self.assertEqual(resp.status_code, 200, resp.content)
        summary = resp.json()
        self.assertEqual(summary['created'], 2)
        self.assertEqual(summary['note_count'], 2)
        paths = set(
            Note.objects.filter(course_id=course).values_list('git_path', flat=True)
        )
        self.assertEqual(paths, {'docs/cv/index.md', 'docs/cv/features.md'})
        self.assertTrue(
            CourseOperationLog.objects.filter(
                course_id=course,
                operation_type=CourseOperationTypeChoices.GIT_IMPORT,
            ).exists()
        )
        # Re-import with a changed file updates in place (no duplicates).
        files['docs/cv/features.md'] = '# Features\nEDITED body'
        with patch('courses.git_service.fetch_course_repo',
                   return_value=(None, files, list(files))):
            preview = self.client.get(url, **self._auth_headers()).json()
            resp2 = self.client.post(url, {'revision': preview['revision']},
                                     content_type='application/json', **self._auth_headers())
        self.assertEqual(resp2.status_code, 200)
        self.assertEqual(resp2.json()['created'], 0)
        self.assertEqual(resp2.json()['updated'], 1)
        self.assertEqual(Note.objects.filter(course_id=course).count(), 2)

    def test_course_git_sync_pushes_and_clears_pending(self):
        from unittest.mock import patch
        from creators.models import GithubIntegration
        import courses.git_service as git_service

        course = Course.objects.create(
            creator_id=self.creator, slug='sync-course', title='Sync Course',
            git_repo='octo/docs', git_branch='main', git_sync_enabled=True,
            git_pending_since=timezone.now(),
        )
        GithubIntegration.objects.create(
            creator=self.creator, installation_id='inst-sync', installation_verified=True,
        )
        Note.objects.create(
            creator_id=self.creator, course_id=course,
            sharing_id='sync-note-1', title='Filters',
            content='# Filters\n\nbody', git_path='docs/cv/filters.md',
            custom_meta='{"sidebar_position": 2, "title": "Filters"}',
        )
        # The write mapping preserves the file's frontmatter.
        files = git_service.serialize_course_for_sync(course)
        self.assertIn('docs/cv/filters.md', files)
        self.assertIn('sidebar_position: 2', files['docs/cv/filters.md'])

        url = f'/api/v1/courses/{course.id}/git/sync/'
        with patch.object(git_service, '_commit_files', return_value='sha123') as m:
            Course.objects.filter(pk=course.id).update(git_sync_enabled=False)
            self.assertEqual(self.client.post(url, **self._auth_headers()).status_code, 400)
            m.assert_not_called()
            Course.objects.filter(pk=course.id).update(git_sync_enabled=True)
            resp = self.client.post(url, **self._auth_headers())
        self.assertEqual(resp.status_code, 200, resp.content)
        self.assertEqual(resp.json()['files'], 1)
        m.assert_called_once()
        course.refresh_from_db()
        self.assertIsNone(course.git_pending_since)
        self.assertIsNotNone(course.git_last_synced_at)
        self.assertTrue(
            CourseOperationLog.objects.filter(
                course_id=course,
                operation_type=CourseOperationTypeChoices.GIT_SYNC,
            ).exists()
        )

    def test_note_edit_arms_bound_course_sync(self):
        course = Course.objects.create(
            creator_id=self.creator, slug='arm-course', title='Arm Course',
            git_repo='octo/docs', git_sync_enabled=True,
        )
        note = Note.objects.create(
            creator_id=self.creator, course_id=course, sharing_id='arm-note',
            title='N', content='x', git_path='docs/n.md',
        )
        self.assertIsNone(course.git_pending_since)
        resp = self.client.patch(
            f'/api/v1/notes/{note.id}/',
            data=json.dumps({'content': '# N\n\nedited'}),
            content_type='application/json', **self._auth_headers(),
        )
        self.assertEqual(resp.status_code, 200, resp.content)
        course.refresh_from_db()
        self.assertIsNotNone(course.git_pending_since)

    def test_flush_due_course_syncs_fires_after_timeout(self):
        from datetime import timedelta
        from unittest.mock import patch
        from creators.models import GithubIntegration
        import courses.git_service as git_service

        course = Course.objects.create(
            creator_id=self.creator, slug='flush-course', title='Flush Course',
            git_repo='octo/docs', git_sync_enabled=True,
            git_sync_timeout_minutes=5,
            git_pending_since=timezone.now() - timedelta(minutes=10),
        )
        GithubIntegration.objects.create(
            creator=self.creator, installation_id='inst-flush', installation_verified=True,
        )
        Note.objects.create(
            creator_id=self.creator, course_id=course, sharing_id='flush-note',
            title='N', content='x', git_path='docs/n.md',
        )
        with patch.object(git_service, '_commit_files', return_value='sha'):
            synced = git_service.flush_due_course_syncs(self.creator)
        self.assertEqual(synced, 1)
        course.refresh_from_db()
        self.assertIsNone(course.git_pending_since)

    def test_flush_skips_courses_within_timeout(self):
        from unittest.mock import patch
        from creators.models import GithubIntegration
        import courses.git_service as git_service

        course = Course.objects.create(
            creator_id=self.creator, slug='fresh-course', title='Fresh',
            git_repo='octo/docs', git_sync_enabled=True,
            git_sync_timeout_minutes=5,
            git_pending_since=timezone.now(),  # just armed, not due
        )
        GithubIntegration.objects.create(
            creator=self.creator, installation_id='inst-fresh', installation_verified=True,
        )
        with patch.object(git_service, '_commit_files', return_value='sha') as m:
            synced = git_service.flush_due_course_syncs(self.creator)
        self.assertEqual(synced, 0)
        m.assert_not_called()

    def test_course_git_import_requires_github_integration(self):
        from unittest.mock import patch

        course = Course.objects.create(
            creator_id=self.creator, slug='no-int-course', title='No Int',
            git_repo='octo/docs',
        )
        with patch('courses.git_service.fetch_course_repo') as fetch:
            resp = self.client.get(f'/api/v1/courses/{course.id}/git/import/', **self._auth_headers())
            fetch.assert_not_called()
        self.assertEqual(resp.status_code, 400)
        self.assertIn('GitHub', resp.json()['detail'])

    def test_course_subscribe_open_and_ordering_are_synced(self):
        course_a = Course.objects.create(
            creator_id=self.creator,
            slug='course-a',
            title='Course A',
        )
        course_b = Course.objects.create(
            creator_id=self.creator,
            slug='course-b',
            title='Course B',
        )

        subscribe_a = self.client.post(
            f'/api/v1/courses/{course_a.id}/subscribe/',
            data=json.dumps({}),
            content_type='application/json',
            **self._auth_headers(),
        )
        subscribe_b = self.client.post(
            f'/api/v1/courses/{course_b.id}/subscribe/',
            data=json.dumps({}),
            content_type='application/json',
            **self._auth_headers(),
        )
        self.assertEqual(subscribe_a.status_code, 200)
        self.assertEqual(subscribe_b.status_code, 200)

        open_response = self.client.post(
            f'/api/v1/courses/{course_a.id}/open/',
            data=json.dumps({}),
            content_type='application/json',
            **self._auth_headers(),
        )
        self.assertEqual(open_response.status_code, 200)

        ordering_response = self.client.get('/api/v1/courses/', **self._auth_headers())
        self.assertEqual(ordering_response.status_code, 200)
        ordered_ids = [row['id'] for row in ordering_response.json()[:2]]
        self.assertEqual(ordered_ids[0], course_a.id)
        self.assertIn(course_b.id, ordered_ids)
        self.assertTrue(
            CourseSubscription.objects.filter(
                creator_id=self.creator,
                course_id=course_a,
                is_active=True,
            ).exists()
        )
        self.assertEqual(
            CourseOperationLog.objects.filter(
                creator_id=self.creator,
                course_id=course_a,
                operation_type=CourseOperationTypeChoices.OPEN,
            ).count(),
            1,
        )

    def test_course_subscribe_private_marks_subscription_visibility(self):
        other_user = User.objects.create_user(
            username='course-owner@example.com',
            password='pw',
        )
        other_creator = Creator.objects.create(user_id=other_user)
        course = Course.objects.create(
            creator_id=other_creator,
            slug='private-sidebar-course',
            title='Private Sidebar Course',
        )

        response = self.client.post(
            f'/api/v1/courses/{course.id}/subscribe-private/',
            data=json.dumps({}),
            content_type='application/json',
            **self._auth_headers(),
        )

        self.assertEqual(response.status_code, 200)
        payload = response.json()
        self.assertTrue(payload['is_subscribed'])
        self.assertTrue(payload['is_private_subscription'])
        subscription = CourseSubscription.objects.get(
            creator_id=self.creator,
            course_id=course,
        )
        self.assertTrue(subscription.is_active)
        self.assertTrue(subscription.is_private)

    def test_regular_course_subscribe_clears_private_visibility(self):
        course = Course.objects.create(
            creator_id=self.creator,
            slug='regular-sidebar-course',
            title='Regular Sidebar Course',
        )
        CourseSubscription.objects.create(
            creator_id=self.creator,
            course_id=course,
            is_active=True,
            is_private=True,
        )

        response = self.client.post(
            f'/api/v1/courses/{course.id}/subscribe/',
            data=json.dumps({}),
            content_type='application/json',
            **self._auth_headers(),
        )

        self.assertEqual(response.status_code, 200)
        self.assertFalse(response.json()['is_private_subscription'])
        subscription = CourseSubscription.objects.get(
            creator_id=self.creator,
            course_id=course,
        )
        self.assertTrue(subscription.is_active)
        self.assertFalse(subscription.is_private)

    def test_course_create_is_idempotent_for_client_course_id(self):
        payload = {
            'title': 'Offline-created course',
            'description': 'Created locally and synced later.',
            'client_course_id': 'course-local-abc',
        }

        first_response = self.client.post(
            '/api/v1/courses/',
            data=json.dumps(payload),
            content_type='application/json',
            **self._auth_headers(),
        )
        second_response = self.client.post(
            '/api/v1/courses/',
            data=json.dumps(payload),
            content_type='application/json',
            **self._auth_headers(),
        )

        self.assertEqual(first_response.status_code, 201)
        self.assertEqual(second_response.status_code, 200)
        self.assertEqual(first_response.json()['id'], second_response.json()['id'])
        self.assertEqual(
            Course.objects.filter(
                creator_id=self.creator,
                client_course_id='course-local-abc',
            ).count(),
            1,
        )

    def test_course_reorder_rewrites_sort_order_for_owned_courses(self):
        course_a = Course.objects.create(
            creator_id=self.creator,
            slug='reorder-a',
            title='Reorder Alpha',
        )
        course_b = Course.objects.create(
            creator_id=self.creator,
            slug='reorder-b',
            title='Reorder Bravo',
        )
        course_c = Course.objects.create(
            creator_id=self.creator,
            slug='reorder-c',
            title='Reorder Charlie',
        )

        response = self.client.post(
            '/api/v1/courses/reorder/',
            data=json.dumps({'course_ids': [course_c.id, course_a.id, course_b.id]}),
            content_type='application/json',
            **self._auth_headers(),
        )

        self.assertEqual(response.status_code, 200)
        course_a.refresh_from_db()
        course_b.refresh_from_db()
        course_c.refresh_from_db()
        self.assertEqual(course_c.sort_order, 1)
        self.assertEqual(course_a.sort_order, 2)
        self.assertEqual(course_b.sort_order, 3)

        payload = response.json()
        returned_ids = [row['id'] for row in payload]
        # 0.1.120: every category is reorderable. The synthetic
        # uncategorized bucket lives client-side and never shows up in
        # this list, so the user-ordered trio's relative sequence is
        # the only thing that matters here.
        self.assertIn(course_c.id, returned_ids)
        self.assertIn(course_a.id, returned_ids)
        self.assertIn(course_b.id, returned_ids)
        ordered_custom = [
            row['id'] for row in payload
            if row['id'] in {course_a.id, course_b.id, course_c.id}
        ]
        self.assertEqual(ordered_custom, [course_c.id, course_a.id, course_b.id])

    def test_course_reorder_rejects_non_list_payload(self):
        response = self.client.post(
            '/api/v1/courses/reorder/',
            data=json.dumps({'course_ids': 'not-a-list'}),
            content_type='application/json',
            **self._auth_headers(),
        )
        self.assertEqual(response.status_code, 400)

    def test_course_reorder_ignores_courses_owned_by_other_users(self):
        other_user = User.objects.create_user(username='intruder@example.com', password='pw')
        other_creator = Creator.objects.create(user_id=other_user)
        foreign_course = Course.objects.create(
            creator_id=other_creator,
            slug='foreign-course',
            title='Foreign Course',
        )
        own_course = Course.objects.create(
            creator_id=self.creator,
            slug='own-course',
            title='Own Course',
        )

        response = self.client.post(
            '/api/v1/courses/reorder/',
            data=json.dumps({'course_ids': [foreign_course.id, own_course.id]}),
            content_type='application/json',
            **self._auth_headers(),
        )

        self.assertEqual(response.status_code, 200)
        foreign_course.refresh_from_db()
        own_course.refresh_from_db()
        # The foreign course must not have been touched.
        self.assertEqual(foreign_course.sort_order, 0)
        # Our own course should be the first custom-ordered entry (index 1).
        self.assertEqual(own_course.sort_order, 1)

    def test_admin_can_restore_template_courses_into_partial_catalog(self):
        Course.objects.filter(id=self.course.id).delete()
        Note.objects.filter(creator_id=self.creator).delete()
        existing = Course.objects.create(
            creator_id=self.creator,
            slug='vibe-coding-101',
            title='Vibe Coding 101',
        )
        admin = User.objects.create_user(
            username='admin-restorer',
            email='admin-restorer@example.com',
            password='pw',
            is_active=True,
            is_staff=True,
            is_superuser=True,
        )
        admin_token = Token.objects.create(user=admin)

        response = self.client.post(
            '/api/v1/admin/template-courses/restore/',
            data=json.dumps({}),
            content_type='application/json',
            HTTP_AUTHORIZATION=f'Token {admin_token.key}',
        )

        self.assertEqual(response.status_code, 200)
        slugs = list(Course.objects.order_by('slug').values_list('slug', flat=True))
        self.assertIn(existing.slug, slugs)
        self.assertIn('meaning-of-work-in-age-of-ai', slugs)
        self.assertIn('self-identity-and-expression-in-modern-arts', slugs)
        # 0.1.120: ``Course.is_default`` was removed; the prior
        # "template courses must not carry is_default=True" assertion
        # is no longer meaningful — every Course is now equal weight.


class CourseDeleteApiTests(TestCase):
    """Verify DELETE /api/v1/courses/<id>/ removes the course and notes
    fall to the uncategorized bucket via SET_NULL.

    0.1.120: pre-refactor, the delete view manually reassigned notes to
    a ``is_default=True`` Inbox course before dropping the category.
    With ``Course.is_default`` removed, ``Note.course_id``'s
    ``on_delete=SET_NULL`` does the right thing for free — notes whose
    category disappears land in ``course_id IS NULL`` and the SPA's
    synthetic uncategorized bucket picks them up.
    """

    def setUp(self):
        self.client = Client()
        self.user = User.objects.create_user(username='deleter', password='pw')
        self.creator = Creator.objects.create(user_id=self.user)
        self.token = Token.objects.create(user=self.user)
        self.target = Course.objects.create(
            creator_id=self.creator, slug='to-delete', title='To Delete',
        )
        self.note1 = Note.objects.create(
            creator_id=self.creator, course_id=self.target,
            sharing_id='del-n1', title='Note in target',
        )
        self.note2 = Note.objects.create(
            creator_id=self.creator, course_id=self.target,
            sharing_id='del-n2', title='Another note',
        )

    def _auth(self):
        return {'HTTP_AUTHORIZATION': f'Token {self.token.key}'}

    def test_delete_drops_course_and_orphans_notes_to_uncategorized(self):
        resp = self.client.delete(
            f'/api/v1/courses/{self.target.id}/', **self._auth(),
        )
        self.assertEqual(resp.status_code, 204)
        self.assertFalse(Course.objects.filter(pk=self.target.id).exists())
        # SET_NULL propagated — notes still exist, but with no category.
        self.note1.refresh_from_db()
        self.note2.refresh_from_db()
        self.assertIsNone(self.note1.course_id_id)
        self.assertIsNone(self.note2.course_id_id)

    def test_delete_other_users_category_rejected(self):
        other_user = User.objects.create_user(username='other', password='pw')
        other_creator = Creator.objects.create(user_id=other_user)
        other_course = Course.objects.create(
            creator_id=other_creator, slug='other-c', title='Other',
        )
        resp = self.client.delete(
            f'/api/v1/courses/{other_course.id}/', **self._auth(),
        )
        self.assertEqual(resp.status_code, 403)
        self.assertTrue(Course.objects.filter(pk=other_course.id).exists())

    def test_delete_unauthenticated_rejected(self):
        resp = self.client.delete(f'/api/v1/courses/{self.target.id}/')
        self.assertEqual(resp.status_code, 401)
        self.assertTrue(Course.objects.filter(pk=self.target.id).exists())

class CourseHueAndModuleTests(TestCase):
    """0.1.178 foundations: Course.color_hue, Note.module, event payload
    course enrichment."""

    def setUp(self):
        self.user = User.objects.create_user(username="hue@example.com", password="pw")
        self.creator = Creator.objects.create(user_id=self.user)
        self.course = Course.objects.create(
            creator_id=self.creator, slug="hue-course", title="Hue Course"
        )
        self.token = Token.objects.create(user=self.user)

    def _auth(self):
        return {"HTTP_AUTHORIZATION": f"Token {self.token.key}"}

    def test_patch_course_sets_color_hue(self):
        resp = self.client.patch(
            f"/api/v1/courses/{self.course.id}/",
            data=json.dumps({"title": "Hue Course", "color_hue": 210}),
            content_type="application/json",
            **self._auth(),
        )
        self.assertEqual(resp.status_code, 200, resp.content)
        self.assertEqual(resp.json()["color_hue"], 210)
        self.course.refresh_from_db()
        self.assertEqual(self.course.color_hue, 210)

    def test_color_hue_out_of_range_rejected(self):
        resp = self.client.patch(
            f"/api/v1/courses/{self.course.id}/",
            data=json.dumps({"title": "Hue Course", "color_hue": 400}),
            content_type="application/json",
            **self._auth(),
        )
        self.assertEqual(resp.status_code, 400)

    def test_import_populates_note_module(self):
        from unittest.mock import patch
        from creators.models import GithubIntegration
        import courses.git_service as git_service

        course = Course.objects.create(
            creator_id=self.creator, slug="mod-course", title="Mod Course",
            git_repo="octo/docs", git_branch="main",
        )
        GithubIntegration.objects.create(
            creator=self.creator, installation_id="inst-mod", installation_verified=True,
        )
        files = {
            "docs/cv/index.md": "---\ntitle: CV\n---\n# CV\n",
            "docs/cv/filters.md": "# Filters\n",
            "docs/dnn/vit.md": "# ViT\n",
        }
        cfg = "preset: vitepress\ncontent:\n  module_depth: 1\n"
        with patch.object(
            git_service, "fetch_course_repo",
            return_value=(cfg, files, list(files)),
        ):
            preview = git_service.import_course_from_repo(course, preview=True)
            git_service.import_course_from_repo(course, revision=preview["revision"])
        cv_notes = Note.objects.filter(course_id=course, module__icontains="CV")
        self.assertTrue(cv_notes.exists())
        # Every imported note carries a non-empty module label.
        self.assertTrue(
            all(n.module for n in Note.objects.filter(course_id=course))
        )

    def test_event_payload_includes_course_hue(self):
        from notes.services import planner_event_payload

        self.course.color_hue = 120
        self.course.save(update_fields=["color_hue"])
        event = PlannerEvent.objects.create(
            creator_id=self.creator, course_id=self.course,
            title="Study", event_date=timezone.localdate(),
            difficulty_weight=3,
        )
        payload = planner_event_payload(event)
        self.assertIsNotNone(payload["course"])
        self.assertEqual(payload["course"]["color_hue"], 120)
        self.assertEqual(payload["course"]["title"], "Hue Course")
