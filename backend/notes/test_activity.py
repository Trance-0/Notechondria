import json
from datetime import datetime, time, timedelta, timezone as dt_timezone
from django.contrib.auth.models import User
from django.core.files.uploadedfile import SimpleUploadedFile
from django.utils import timezone
from django.test import TestCase
from creators.models import Creator
from planner.models import CalendarFeed, HeatmapActivity, PlannerEvent
from .models import Note, NoteActivitySession, NoteVersion
from .services import normalize_calendar_url, parse_ical_datetime


from .test_support import CourseApiTestCase


class HeatmapApiTests(CourseApiTestCase):
    def test_heatmap_endpoint_contains_past_and_future_values(self):
        HeatmapActivity.objects.create(
            creator_id=self.creator,
            course_id=self.course,
            note_id=self.note,
            activity_type='C',
            word_count=320,
        )
        PlannerEvent.objects.create(
            creator_id=self.creator,
            course_id=self.course,
            title='Demo event',
            event_date=timezone.localdate() + timedelta(days=2),
            difficulty_weight=3,
        )

        response = self.client.get('/api/v1/heatmap/', **self._auth_headers())

        self.assertEqual(response.status_code, 200)
        payload = response.json()
        today_cell = next(cell for cell in payload['cells'] if cell['is_today'])
        self.assertIn('past_value', today_cell)
        self.assertEqual(today_cell['past_value'], 3)
        future_cell = next(
            cell for cell in payload['cells']
            if cell['date'] == (timezone.localdate() + timedelta(days=2)).isoformat()
        )
        self.assertEqual(future_cell['future_value'], 3)

    def test_planner_event_create_endpoint(self):
        starts_at = timezone.now().replace(hour=14, minute=0, second=0, microsecond=0) + timedelta(days=1)
        response = self.client.post(
            '/api/v1/planner-events/',
            data=json.dumps({
                'title': 'Review sprint',
                'event_date': (timezone.localdate() + timedelta(days=1)).isoformat(),
                'starts_at': starts_at.isoformat(),
                'ends_at': (starts_at + timedelta(hours=2)).isoformat(),
                'difficulty_weight': 2,
                'course_id': self.course.id,
            }),
            content_type='application/json',
            **self._auth_headers(),
        )

        self.assertEqual(response.status_code, 201)
        self.assertEqual(PlannerEvent.objects.count(), 1)
        self.assertEqual(response.json()['starts_at'][:13], starts_at.isoformat()[:13])

    def test_note_history_snapshot_and_restore(self):
        self.note.content = '# Original\n\nOne'
        self.note.save()

        snapshot_response = self.client.post(
            f'/api/v1/notes/{self.note.id}/snapshot/',
            data=json.dumps({'reason': 'quit'}),
            content_type='application/json',
            **self._auth_headers(),
        )
        self.assertEqual(snapshot_response.status_code, 201)
        version_id = snapshot_response.json()['id']

        patch_response = self.client.patch(
            f'/api/v1/notes/{self.note.id}/',
            data=json.dumps({'content': '# Updated\n\nTwo'}),
            content_type='application/json',
            **self._auth_headers(),
        )
        self.assertEqual(patch_response.status_code, 200)

        restore_response = self.client.post(
            f'/api/v1/notes/{self.note.id}/restore/{version_id}/',
            data=json.dumps({}),
            content_type='application/json',
            **self._auth_headers(),
        )
        self.assertEqual(restore_response.status_code, 200)
        self.note.refresh_from_db()
        self.assertIn('Original', self.note.content)
        self.assertGreaterEqual(NoteVersion.objects.count(), 2)

    def test_calendar_feed_and_week_activity(self):
        week_start = timezone.localdate()
        starts_at = datetime.combine(
            week_start + timedelta(days=1),
            time(hour=15, minute=0),
            tzinfo=dt_timezone.utc,
        )
        response = self.client.post(
            '/api/v1/calendar-feeds/',
            data=json.dumps({
                'title': 'Imported Calendar',
                'source_kind': 'I',
                'raw_ical': (
                    'BEGIN:VCALENDAR\n'
                    'BEGIN:VEVENT\n'
                    f'DTSTART:{starts_at.strftime("%Y%m%dT%H%M%SZ")}\n'
                    'SUMMARY:Study block\n'
                    'END:VEVENT\n'
                    'END:VCALENDAR'
                ),
                'course_id': self.course.id,
            }),
            content_type='application/json',
            **self._auth_headers(),
        )
        self.assertEqual(response.status_code, 201)
        self.assertEqual(CalendarFeed.objects.count(), 1)
        # The create response carries an import summary so the client can
        # show success + the imported events right after import.
        summary = response.json()['import_summary']
        self.assertTrue(summary['ok'])
        self.assertEqual(summary['count'], 1)
        self.assertEqual(summary['events'][0]['title'], 'Study block')

        week_response = self.client.get(
            f'/api/v1/activity/week/?start_date={week_start.isoformat()}',
            **self._auth_headers(),
        )
        self.assertEqual(week_response.status_code, 200)
        payload = week_response.json()
        self.assertEqual(len(payload['days']), 7)
        self.assertTrue(any(day['events'] for day in payload['days']))

    def test_calendar_import_summary_reports_empty_feed(self):
        # An inline feed with no VEVENTs should come back ok=False with a
        # readable error so the client can show a failure modal.
        response = self.client.post(
            '/api/v1/calendar-feeds/',
            data=json.dumps({
                'title': 'Empty Calendar',
                'source_kind': 'I',
                'raw_ical': 'BEGIN:VCALENDAR\nEND:VCALENDAR',
            }),
            content_type='application/json',
            **self._auth_headers(),
        )
        self.assertEqual(response.status_code, 201)
        summary = response.json()['import_summary']
        self.assertFalse(summary['ok'])
        self.assertEqual(summary['count'], 0)
        self.assertTrue(summary['error'])

    def test_activity_week_honors_range_days(self):
        start = timezone.localdate()
        for days, expected in [('3', 3), ('30', 30), ('99', 7), ('', 7)]:
            response = self.client.get(
                f'/api/v1/activity/week/?start_date={start.isoformat()}&days={days}',
                **self._auth_headers(),
            )
            self.assertEqual(response.status_code, 200)
            self.assertEqual(len(response.json()['days']), expected)

    def test_activity_week_keeps_completed_events_in_window(self):
        # A completed event whose date is inside the visible window should
        # stay in the deadlines list (marked complete), not vanish.
        today = timezone.localdate()
        PlannerEvent.objects.create(
            creator_id=self.creator,
            title='Completed in window',
            event_date=today,
            is_completed=True,
            completed_at=timezone.now(),
        )
        response = self.client.get(
            f'/api/v1/activity/week/?start_date={today.isoformat()}',
            **self._auth_headers(),
        )
        self.assertEqual(response.status_code, 200)
        deadlines = response.json()['deadlines']
        match = [d for d in deadlines if d['title'] == 'Completed in window']
        self.assertEqual(len(match), 1)
        self.assertTrue(match[0]['is_completed'])

    def test_activity_week_expands_weekly_recurrence(self):
        # A weekly event whose base occurrence predates the visible window
        # must still materialise its later occurrences inside the window.
        today = timezone.localdate()
        base = today - timedelta(days=14)  # two weeks before the window start
        PlannerEvent.objects.create(
            creator_id=self.creator,
            title='Weekly standup',
            event_date=base,
            starts_at=timezone.make_aware(datetime.combine(base, time(9, 0))),
            ends_at=timezone.make_aware(datetime.combine(base, time(9, 30))),
            recurrence_freq='W',
            recurrence_interval=1,
        )
        response = self.client.get(
            f'/api/v1/activity/week/?start_date={today.isoformat()}&days=30',
            **self._auth_headers(),
        )
        self.assertEqual(response.status_code, 200)
        days = response.json()['days']
        occ = []
        for day in days:
            for ev in day['events']:
                if ev.get('title') == 'Weekly standup':
                    occ.append((day['date'], ev))
        # 30-day window, weekly cadence -> at least 4 occurrences, each
        # keeping the 09:00 time-of-day and tagging its occurrence date.
        self.assertGreaterEqual(len(occ), 4)
        for date_str, ev in occ:
            self.assertEqual(ev['event_date'], date_str)
            self.assertTrue(ev['starts_at'].endswith('09:00:00') or 'T09:00' in ev['starts_at'])

    def test_activity_week_recurrence_respects_count(self):
        # recurrence_count caps the total number of occurrences (incl. first).
        today = timezone.localdate()
        PlannerEvent.objects.create(
            creator_id=self.creator,
            title='Three-time weekly',
            event_date=today,
            recurrence_freq='W',
            recurrence_interval=1,
            recurrence_count=3,
        )
        response = self.client.get(
            f'/api/v1/activity/week/?start_date={today.isoformat()}&days=30',
            **self._auth_headers(),
        )
        self.assertEqual(response.status_code, 200)
        count = sum(
            1
            for day in response.json()['days']
            for ev in day['events']
            if ev.get('title') == 'Three-time weekly'
        )
        self.assertEqual(count, 3)

    def test_activity_week_recurrence_respects_end_date(self):
        today = timezone.localdate()
        PlannerEvent.objects.create(
            creator_id=self.creator,
            title='Bounded weekly',
            event_date=today,
            recurrence_freq='W',
            recurrence_interval=1,
            recurrence_end_date=today + timedelta(days=10),  # covers 2 weeks
        )
        response = self.client.get(
            f'/api/v1/activity/week/?start_date={today.isoformat()}&days=30',
            **self._auth_headers(),
        )
        self.assertEqual(response.status_code, 200)
        count = sum(
            1
            for day in response.json()['days']
            for ev in day['events']
            if ev.get('title') == 'Bounded weekly'
        )
        self.assertEqual(count, 2)

    def test_note_cover_upload_and_clear(self):
        import io

        from PIL import Image

        buf = io.BytesIO()
        Image.new('RGB', (8, 8), (120, 80, 200)).save(buf, 'PNG')
        upload = SimpleUploadedFile('cover.png', buf.getvalue(), content_type='image/png')

        response = self.client.post(
            f'/api/v1/notes/{self.note.id}/cover/',
            data={'cover': upload},
            **self._auth_headers(),
        )
        self.assertEqual(response.status_code, 200, response.content)
        self.assertTrue(response.json()['cover_image_url'])
        self.note.refresh_from_db()
        self.assertTrue(self.note.cover_image)

        clear = self.client.delete(
            f'/api/v1/notes/{self.note.id}/cover/',
            **self._auth_headers(),
        )
        self.assertEqual(clear.status_code, 200)
        self.assertEqual(clear.json()['cover_image_url'], '')

    def test_notes_list_sort_and_window(self):
        old = Note.objects.create(
            creator_id=self.creator, course_id=self.course,
            sharing_id='srt-old', title='Old note', is_public=True,
        )
        Note.objects.filter(pk=old.pk).update(
            date_created=timezone.now() - timedelta(days=400))
        new = Note.objects.create(
            creator_id=self.creator, course_id=self.course,
            sharing_id='srt-new', title='New note', is_public=True,
        )
        # newest first
        newest = self.client.get(
            '/api/v1/notes/?scope=public&sort=newest&limit=50',
            **self._auth_headers(),
        ).json()['results']
        order = [r['title'] for r in newest]
        self.assertLess(order.index('New note'), order.index('Old note'))
        # oldest first
        oldest = self.client.get(
            '/api/v1/notes/?scope=public&sort=oldest&limit=50',
            **self._auth_headers(),
        ).json()['results']
        order = [r['title'] for r in oldest]
        self.assertLess(order.index('Old note'), order.index('New note'))
        # window=365 days excludes the 400-day-old note
        windowed = self.client.get(
            '/api/v1/notes/?scope=public&window=365&limit=50',
            **self._auth_headers(),
        ).json()['results']
        titles = [r['title'] for r in windowed]
        self.assertIn('New note', titles)
        self.assertNotIn('Old note', titles)
        _ = new

    def test_notes_list_anonymous_returns_public_only(self):
        Note.objects.create(
            creator_id=self.creator,
            course_id=self.course,
            sharing_id='anon-pub',
            title='Public Anon',
            is_public=True,
        )
        Note.objects.create(
            creator_id=self.creator,
            course_id=self.course,
            sharing_id='anon-priv',
            title='Private Anon',
            is_public=False,
        )
        response = self.client.get('/api/v1/notes/')

        self.assertEqual(response.status_code, 200)
        titles = [row['title'] for row in response.json()]
        self.assertIn('Public Anon', titles)
        self.assertNotIn('Private Anon', titles)

    def test_authenticated_notes_list_excludes_deleted_and_other_users_notes(self):
        other_user = User.objects.create_user(username='outside', password='pw')
        other_creator = Creator.objects.create(user_id=other_user)
        active_note = Note.objects.create(
            creator_id=self.creator,
            course_id=self.course,
            sharing_id='active-share',
            title='Active note',
            content='# Active note\n\nVisible.',
        )
        deleted_note = Note.objects.create(
            creator_id=self.creator,
            course_id=self.course,
            sharing_id='deleted-share',
            title='Deleted note',
            content='# Deleted note\n\nHidden.',
            deleted_at=timezone.now(),
        )
        Note.objects.create(
            creator_id=other_creator,
            course_id=self.course,
            sharing_id='other-share',
            title='Other note',
            content='# Other note\n\nHidden.',
        )

        response = self.client.get('/api/v1/notes/', **self._auth_headers())

        self.assertEqual(response.status_code, 200)
        titles = [row['title'] for row in response.json()]
        self.assertIn(active_note.title, titles)
        self.assertNotIn(deleted_note.title, titles)
        self.assertNotIn('Other note', titles)

    def test_note_session_create_and_week_payload(self):
        starts_at = timezone.now().replace(hour=14, minute=0, second=0, microsecond=0)
        response = self.client.post(
            '/api/v1/note-sessions/',
            data=json.dumps({
                'note_id': self.note.id,
                'title': self.note.title,
                'summary': 'Writing summary',
                'started_at': starts_at.isoformat(),
                'ended_at': (starts_at + timedelta(hours=1)).isoformat(),
            }),
            content_type='application/json',
            **self._auth_headers(),
        )

        self.assertEqual(response.status_code, 201)
        self.assertEqual(NoteActivitySession.objects.count(), 1)

        week_response = self.client.get(
            f'/api/v1/activity/week/?start_date={timezone.localdate().isoformat()}',
            **self._auth_headers(),
        )
        self.assertEqual(week_response.status_code, 200)
        events = [event for day in week_response.json()['days'] for event in day['events']]
        self.assertTrue(any(event['kind'] == 'note_session' for event in events))

    def test_note_session_list_get(self):
        # GET /note-sessions/ lists the user's sessions (newest first) and
        # supports a ?note_id= filter — backs the MCP/CLI list_note_sessions
        # tool, which previously had no REST equivalent.
        other_note = Note.objects.create(
            creator_id=self.creator,
            course_id=self.course,
            sharing_id='sess-other',
            title='Other session note',
            content='x',
        )
        now = timezone.now()
        NoteActivitySession.objects.create(
            creator_id=self.creator, note_id=self.note,
            title='S1', started_at=now - timedelta(hours=2),
        )
        NoteActivitySession.objects.create(
            creator_id=self.creator, note_id=other_note,
            title='S2', started_at=now - timedelta(hours=1),
        )

        resp = self.client.get('/api/v1/note-sessions/', **self._auth_headers())
        self.assertEqual(resp.status_code, 200)
        rows = resp.json()
        self.assertEqual(len(rows), 2)
        # newest started_at first
        self.assertEqual(rows[0]['title'], 'S2')

        filtered = self.client.get(
            f'/api/v1/note-sessions/?note_id={self.note.id}',
            **self._auth_headers(),
        )
        self.assertEqual(filtered.status_code, 200)
        filtered_rows = filtered.json()
        self.assertEqual(len(filtered_rows), 1)
        self.assertEqual(filtered_rows[0]['title'], 'S1')

    def test_planner_completion_keeps_event_in_window_deadlines(self):
        # Completing an event marks it done in place: it leaves the active
        # planner-events list and the calendar grid, but stays in the
        # deadlines/todo list (struck-through) while its date is in view,
        # instead of vanishing as if deleted.
        event = PlannerEvent.objects.create(
            creator_id=self.creator,
            course_id=self.course,
            title='Finish module',
            event_date=timezone.localdate() + timedelta(days=1),
            difficulty_weight=4,
        )

        patch_response = self.client.patch(
            f'/api/v1/planner-events/{event.id}/',
            data=json.dumps({'is_completed': True}),
            content_type='application/json',
            **self._auth_headers(),
        )
        self.assertEqual(patch_response.status_code, 200)
        event.refresh_from_db()
        self.assertTrue(event.is_completed)
        self.assertIsNotNone(event.completed_at)

        # The active list (incomplete only) drops it.
        planner_response = self.client.get(
            '/api/v1/planner-events/',
            **self._auth_headers(),
        )
        self.assertEqual(planner_response.status_code, 200)
        self.assertEqual(planner_response.json(), [])

        week_response = self.client.get(
            f'/api/v1/activity/week/?start_date={timezone.localdate().isoformat()}',
            **self._auth_headers(),
        )
        self.assertEqual(week_response.status_code, 200)
        payload = week_response.json()
        # Still present in the todo list, marked complete...
        deadlines = [d for d in payload['deadlines'] if d['title'] == 'Finish module']
        self.assertEqual(len(deadlines), 1)
        self.assertTrue(deadlines[0]['is_completed'])
        # ...but no longer painted as a block on the calendar grid.
        grid_titles = [
            ev['title']
            for day in payload['days']
            for ev in day['events']
            if ev.get('kind') == 'plan'
        ]
        self.assertNotIn('Finish module', grid_titles)

class CalendarParsingTests(TestCase):
    def test_parse_ical_datetime_accepts_minute_precision(self):
        parsed = parse_ical_datetime('20260321T1500Z')

        self.assertEqual(parsed.tzinfo, dt_timezone.utc)
        self.assertEqual(parsed.year, 2026)
        self.assertEqual(parsed.hour, 15)
        self.assertEqual(parsed.minute, 0)


class NormalizeCalendarUrlTests(TestCase):
    def test_direct_ical_url_is_returned_as_is(self):
        url = (
            'https://calendar.google.com/calendar/ical/'
            'example%40group.calendar.google.com/public/basic.ics'
        )
        self.assertEqual(normalize_calendar_url(url), url)

    def test_icloud_webcal_passthrough(self):
        url = 'https://p123-caldav.icloud.com/published/2/abcd'
        self.assertEqual(normalize_calendar_url(url), url)

    def test_google_embed_src_rewrite(self):
        url = (
            'https://calendar.google.com/calendar/embed?'
            'src=example%40group.calendar.google.com&ctz=Asia%2FShanghai'
        )
        self.assertEqual(
            normalize_calendar_url(url),
            'https://calendar.google.com/calendar/ical/'
            'example%40group.calendar.google.com/public/basic.ics',
        )

    def test_google_cid_rewrite(self):
        # base64-url of "example@group.calendar.google.com"
        import base64
        cid = base64.urlsafe_b64encode(
            b'example@group.calendar.google.com'
        ).decode('ascii').rstrip('=')
        url = f'https://calendar.google.com/calendar/u/0/r?cid={cid}'
        self.assertEqual(
            normalize_calendar_url(url),
            'https://calendar.google.com/calendar/ical/'
            'example%40group.calendar.google.com/public/basic.ics',
        )

    def test_empty_url_returned_unchanged(self):
        self.assertEqual(normalize_calendar_url(''), '')
