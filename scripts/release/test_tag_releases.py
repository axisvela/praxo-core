import unittest
from unittest import mock

from scripts.release import tag_releases as tr
from scripts.release.release_plan import ReleaseEntry


def entry(workflow: str | None) -> ReleaseEntry:
    return ReleaseEntry(
        name="Julia",
        current="0.15.0",
        target="0.16.0",
        source_tag="julia/v0.16.0",
        mirror_repo="axisvela/PraxoCore.jl",
        mirror_tag="0.16.0",
        registry_workflow=workflow,
    )


class TagReleaseTests(unittest.TestCase):
    def test_existing_release_notes_are_updated_with_changelog(self):
        calls = []
        with (
            mock.patch.object(tr, "release_body", return_value="changelog notes"),
            mock.patch.object(
                tr, "release_details", return_value={"body": "old generated notes"}
            ),
            mock.patch.object(tr, "run", side_effect=lambda argv, **kwargs: calls.append(argv)),
        ):
            tr.sync_source_release(entry("release-julia.yml"), apply=True)
        self.assertEqual(
            calls,
            [["gh", "release", "edit", "julia/v0.16.0", "--notes", "changelog notes"]],
        )

    def test_missing_source_release_uses_changelog_without_latest(self):
        calls = []
        with (
            mock.patch.object(tr, "release_body", return_value="changelog notes"),
            mock.patch.object(tr, "release_details", return_value=None),
            mock.patch.object(tr, "run", side_effect=lambda argv, **kwargs: calls.append(argv)),
        ):
            tr.sync_source_release(entry(None), apply=True)
        self.assertEqual(
            calls,
            [[
                "gh", "release", "create", "julia/v0.16.0", "--verify-tag",
                "--notes", "changelog notes", "--latest=false",
            ]],
        )

    def test_missing_registry_workflow_release_is_not_created(self):
        calls = []
        with (
            mock.patch.object(tr, "release_body", return_value="changelog notes"),
            mock.patch.object(tr, "release_details", return_value=None),
            mock.patch.object(tr, "run", side_effect=lambda argv, **kwargs: calls.append(argv)),
        ):
            tr.sync_source_release(entry("release-julia.yml"), apply=True)
        self.assertEqual(calls, [])

    def test_current_release_notes_are_not_rewritten(self):
        calls = []
        with (
            mock.patch.object(tr, "release_body", return_value="changelog notes"),
            mock.patch.object(
                tr, "release_details", return_value={"body": "changelog notes"}
            ),
            mock.patch.object(tr, "run", side_effect=lambda argv, **kwargs: calls.append(argv)),
        ):
            tr.sync_source_release(entry(None), apply=True)
        self.assertEqual(calls, [])


if __name__ == "__main__":
    unittest.main()
