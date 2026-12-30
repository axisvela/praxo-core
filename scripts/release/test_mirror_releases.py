import unittest
from unittest import mock

from scripts.release import mirror_releases as mr
from scripts.release.release_plan import ReleaseEntry

SOURCE = "a" * 40
SYNC = "b" * 40
MIRROR = "d" * 40


def entry() -> ReleaseEntry:
    return ReleaseEntry(
        name="Go",
        current="2.16.0",
        target="2.17.0",
        source_tag="go/v2.17.0",
        mirror_repo="axisvela/praxo-core-go",
        mirror_tag="v2.17.0",
        registry_workflow="release-go.yml",
    )


class MirrorReleaseTests(unittest.TestCase):
    def test_monorepo_binding_parser(self):
        message = f"sync: refresh Go mirror from monorepo {SYNC}\n"
        self.assertEqual(mr.monorepo_commit(message), SYNC)
        self.assertIsNone(mr.monorepo_commit("sync without binding"))

    def test_verify_tag_accepts_bound_lightweight_tag(self):
        with (
            mock.patch.object(mr, "resolve_source_tag", return_value=SOURCE),
            mock.patch.object(
                mr,
                "mirror_tag_details",
                return_value={"sha": MIRROR, "annotation": ""},
            ),
            mock.patch.object(
                mr,
                "commit_message",
                return_value=f"sync: refresh Go mirror from monorepo {SYNC}",
            ),
            mock.patch.object(mr, "is_canonical_ancestor", return_value=True),
            mock.patch.object(mr, "default_branch", return_value="main"),
            mock.patch.object(mr, "gh_text", return_value="behind"),
        ):
            self.assertIsNone(mr.verify_tag(entry()))

    def test_verify_tag_rejects_unrelated_sync_commit(self):
        with (
            mock.patch.object(mr, "resolve_source_tag", return_value=SOURCE),
            mock.patch.object(
                mr,
                "mirror_tag_details",
                return_value={"sha": MIRROR, "annotation": ""},
            ),
            mock.patch.object(
                mr,
                "commit_message",
                return_value=f"sync: refresh Go mirror from monorepo {SYNC}",
            ),
            mock.patch.object(mr, "is_canonical_ancestor", return_value=False),
        ):
            error = mr.verify_tag(entry())
            self.assertIsNotNone(error)
            self.assertIn("does not include", error or "")

    def test_verify_tag_rejects_unbound_sync_commit(self):
        with (
            mock.patch.object(mr, "resolve_source_tag", return_value=SOURCE),
            mock.patch.object(
                mr,
                "mirror_tag_details",
                return_value={"sha": MIRROR, "annotation": ""},
            ),
            mock.patch.object(mr, "commit_message", return_value="plain commit"),
        ):
            error = mr.verify_tag(entry())
            self.assertIsNotNone(error)
            self.assertIn("lacks monorepo sync binding", error or "")

    def test_verify_tag_rejects_diverged_branch_target(self):
        with (
            mock.patch.object(mr, "resolve_source_tag", return_value=SOURCE),
            mock.patch.object(
                mr,
                "mirror_tag_details",
                return_value={"sha": MIRROR, "annotation": ""},
            ),
            mock.patch.object(
                mr,
                "commit_message",
                return_value=f"sync: refresh Go mirror from monorepo {SYNC}",
            ),
            mock.patch.object(mr, "is_canonical_ancestor", return_value=True),
            mock.patch.object(mr, "default_branch", return_value="main"),
            mock.patch.object(mr, "gh_text", return_value="diverged"),
        ):
            error = mr.verify_tag(entry())
            self.assertIsNotNone(error)
            self.assertIn("not on main", error or "")

    def test_verify_tag_rejects_annotation_mismatch(self):
        with (
            mock.patch.object(mr, "resolve_source_tag", return_value=SOURCE),
            mock.patch.object(
                mr,
                "mirror_tag_details",
                return_value={
                    "sha": MIRROR,
                    "annotation": "source_tag: v0.0.0\nsource_commit: " + "c" * 40,
                },
            ),
            mock.patch.object(
                mr,
                "commit_message",
                return_value=f"sync: refresh Go mirror from monorepo {SYNC}",
            ),
            mock.patch.object(mr, "is_canonical_ancestor", return_value=True),
        ):
            error = mr.verify_tag(entry())
            self.assertIsNotNone(error)
            self.assertIn("binding mismatch", error or "")

    def test_ensure_release_updates_notes_with_changelog(self):
        calls = []

        def fake_gh_json(argv, *, check=True):
            calls.append(argv)
            return {"id": 99}

        with (
            mock.patch.object(mr, "desired_release_body", return_value="new notes"),
            mock.patch.object(
                mr, "release_details", return_value={"id": 99, "body": "old notes"}
            ),
            mock.patch.object(mr, "gh_json", side_effect=fake_gh_json),
        ):
            mr.ensure_release(entry(), apply=True)
        patch_call = next(call for call in calls if "PATCH" in call)
        self.assertIn("repos/axisvela/praxo-core-go/releases/99", patch_call)
        self.assertIn("body=new notes", patch_call)

    def test_ensure_release_creates_with_changelog_and_explicit_latest(self):
        calls = []

        def fake_gh_json(argv, *, check=True):
            calls.append(argv)
            return {"id": 100}

        with (
            mock.patch.object(mr, "desired_release_body", return_value="new notes"),
            mock.patch.object(mr, "release_details", return_value=None),
            mock.patch.object(mr, "gh_json", side_effect=fake_gh_json),
        ):
            mr.ensure_release(entry(), apply=True)
        create_call = next(
            call for call in calls
            if any("releases" in arg for arg in call) and "PATCH" not in call
        )
        self.assertIn("body=new notes", create_call)
        self.assertIn("make_latest=false", create_call)

    def test_sample_mirror_is_tag_only(self):
        sample = ReleaseEntry(
            name="Kotlin",
            current="0.10.0",
            target="0.11.0",
            source_tag="kotlin/v0.11.0",
            mirror_repo="axisvela/praxo-core-kotlin",
            mirror_tag="v0.11.0",
            registry_workflow=None,
            sample=True,
        )
        with (
            mock.patch.object(mr, "load_plan", return_value=[sample]),
            mock.patch.object(mr, "ensure_tag") as ensure_tag,
            mock.patch.object(mr, "ensure_release") as ensure_release,
        ):
            self.assertEqual(mr.main(["--plan", "sample.json", "--apply"]), 0)
        ensure_tag.assert_called_once_with(sample, True)
        ensure_release.assert_not_called()

    def test_ensure_tag_creates_annotated_binding(self):
        calls = []

        def fake_gh_json(argv, *, check=True):
            calls.append(argv)
            if any("git/tags" in arg for arg in argv):
                return {"sha": "tag-object-sha"}
            return None

        with (
            mock.patch.object(mr, "tag_exists", return_value=False),
            mock.patch.object(mr, "resolve_source_tag", return_value=SOURCE),
            mock.patch.object(mr, "default_branch", return_value="main"),
            mock.patch.object(mr, "branch_sha", return_value=MIRROR),
            mock.patch.object(
                mr,
                "commit_message",
                return_value=f"sync: refresh Go mirror from monorepo {SYNC}",
            ),
            mock.patch.object(mr, "is_canonical_ancestor", return_value=True),
            mock.patch.object(mr, "gh_json", side_effect=fake_gh_json),
        ):
            mr.ensure_tag(entry(), apply=True)

        tag_call = next(
            call for call in calls if any("git/tags" in arg for arg in call)
        )
        self.assertIn(f"tag={entry().mirror_tag}", tag_call)
        self.assertIn(f"object={MIRROR}", tag_call)
        self.assertIn("tagger[name]=hanhuiwen", tag_call)
        self.assertIn("tagger[email]=hanhuiwen@axisvela.com", tag_call)
        message = next(arg for arg in tag_call if arg.startswith("message="))
        self.assertIn(f"source_tag: {entry().source_tag}", message)
        self.assertIn(f"source_commit: {SOURCE}", message)
        ref_call = next(
            call for call in calls if any("git/refs" in arg for arg in call)
        )
        self.assertIn("sha=tag-object-sha", ref_call)


if __name__ == "__main__":
    unittest.main()
