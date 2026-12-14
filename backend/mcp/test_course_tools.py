from django.contrib.auth.models import User
from django.test import TestCase

from creators.models import Creator
from .course_tools import _create_course, _get_course, _list_course_notes


class CourseTemplateTests(TestCase):
    def test_template_note_titles_stay_private_in_course_views(self):
        owner = Creator.objects.create(user_id=User.objects.create_user(username="owner"))
        reader = Creator.objects.create(user_id=User.objects.create_user(username="reader"))
        course = _create_course(owner.user_id, owner, {
            "title": "Research", "from_template": True, "template_locale": "zh",
        })
        params = {"course_id": course["id"]}
        notes = _list_course_notes(owner.user_id, owner, params)["notes"]
        self.assertEqual([n["title"] for n in notes], ["概览", "第一条笔记"])
        for tool in (_get_course, _list_course_notes):
            with self.subTest(tool=tool.__name__):
                self.assertEqual(tool(reader.user_id, reader, params)["notes"], [])
