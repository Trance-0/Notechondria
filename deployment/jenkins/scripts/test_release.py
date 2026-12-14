"""Jenkins exercises promotion checks without calling GitHub or a live service."""
import unittest
from unittest.mock import patch

from verify_release import verify


class ReleaseChecks(unittest.TestCase):
    tag = "v1.2.3"
    commit = "a" * 40
    backend = "b" * 64
    pages = "c" * 64

    def setUp(self):
        self.release = dict(tag_name=self.tag, published_at="2026-12-14", draft=False, prerelease=False,
                            assets=[dict(name=f"notechondria-pages-{self.tag}.tar.gz",
                                         digest=f"sha256:{self.pages}")])
        self.check = dict(context="jenkins/notechondria", state="success",
                          description=f"{self.backend} {self.pages}")
        responses = {f"/releases/tags/{self.tag}": self.release,
                     f"/commits/{self.tag}": {"sha": self.commit},
                     f"/commits/{self.commit}/status": {"statuses": [self.check]}}
        api = patch("verify_release.get", side_effect=responses.__getitem__)
        api.start()
        self.addCleanup(api.stop)

    def test_published_verified_tag(self):
        self.assertEqual(verify(self.tag, self.commit), self.commit)
        self.assertEqual(verify(self.tag, "", self.backend), self.commit)

    def test_main_and_unpublished_releases_blocked(self):
        for ref in ("main", "v1.2.3-rc"):
            with self.assertRaises(ValueError):
                verify(ref, self.commit)
        for field, value in (("draft", True), ("prerelease", True), ("published_at", None)):
            with patch.dict(self.release, {field: value}), self.assertRaises(ValueError):
                verify(self.tag, self.commit)

    def test_checkout_and_source_must_match(self):
        with self.assertRaises(ValueError):
            verify(self.tag, "d" * 40)
        with self.assertRaises(ValueError):
            verify(self.tag, "", "e" * 64)

    def test_failed_or_unrelated_status_is_insufficient(self):
        for field, value in (("context", "other"), ("state", "failure"), ("description", "ok")):
            with patch.dict(self.check, {field: value}), self.assertRaises(ValueError):
                verify(self.tag, self.commit)

    def test_replaced_download_blocked(self):
        self.release["assets"][0]["digest"] = "sha256:" + "f" * 64
        with self.assertRaises(ValueError):
            verify(self.tag, self.commit)
