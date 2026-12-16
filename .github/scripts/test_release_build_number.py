"""The build number a release ships with comes from the project and only moves forward."""
import contextlib
import io
import json
from pathlib import Path
import tempfile
import unittest

import release_build_number as release


def project(*builds):
    return "\n".join(f"\t\t\t\tCURRENT_PROJECT_VERSION = {build};" for build in builds)


def source(*versions):
    return {"apps": [{"versions": [
        {"version": version, "buildVersion": str(build)} for version, build in versions
    ]}]}


class ReleaseBuildNumberTest(unittest.TestCase):
    def test_project_build_number_is_shared_by_every_configuration(self):
        self.assertEqual(99, release.project_build_number(project(99, 99)))
        with self.assertRaisesRegex(release.BuildNumberError, "same CURRENT_PROJECT_VERSION"):
            release.project_build_number(project(98, 99))
        with self.assertRaisesRegex(release.BuildNumberError, "sets no"):
            release.project_build_number("MARKETING_VERSION = 2.0.24;")
        with self.assertRaisesRegex(release.BuildNumberError, "positive integer"):
            release.project_build_number(project("$(BUILD)"))

    def test_a_new_version_builds_above_every_published_build(self):
        published = source(("2.0.24", 99), ("2.0.23", 97))
        release.check_release_build(100, "2.0.25", published)
        with self.assertRaisesRegex(release.BuildNumberError, "above 99"):
            release.check_release_build(99, "2.0.25", published)
        with self.assertRaisesRegex(release.BuildNumberError, "above 99"):
            release.check_release_build(98, "2.0.25", published)

    def test_a_rerun_keeps_at_least_the_published_build(self):
        published = source(("2.0.24", 99), ("2.0.23", 97))
        release.check_release_build(99, "2.0.24", published)
        release.check_release_build(100, "2.0.24", published)
        with self.assertRaisesRegex(release.BuildNumberError, "below build 99"):
            release.check_release_build(98, "2.0.24", published)

    def test_the_first_release_needs_no_source(self):
        release.check_release_build(1, "1.0.0", {})

    def test_command_prints_the_checked_build_number(self):
        with tempfile.TemporaryDirectory() as directory:
            project_path = Path(directory, "project.pbxproj")
            source_path = Path(directory, "altstore-source.json")
            project_path.write_text(project(100, 100), encoding="utf-8")
            source_path.write_text(json.dumps(source(("2.0.24", 99))), encoding="utf-8")
            arguments = ["--project", str(project_path), "--source", str(source_path)]
            output = io.StringIO()
            with contextlib.redirect_stdout(output):
                self.assertEqual(0, release.main(["v2.0.25", *arguments]))
            self.assertEqual("100", output.getvalue().strip())
            errors = io.StringIO()
            with contextlib.redirect_stderr(errors), contextlib.redirect_stdout(io.StringIO()):
                project_path.write_text(project(99, 99), encoding="utf-8")
                self.assertEqual(1, release.main(["2.0.25", *arguments]))
            self.assertIn("highest published build", errors.getvalue())

    def test_the_repository_project_matches_its_published_release(self):
        build = release.project_build_number(release.PROJECT_PATH.read_text(encoding="utf-8"))
        published = json.loads(release.SOURCE_PATH.read_text(encoding="utf-8"))
        version = next(
            line.split("=")[1].strip().rstrip(";")
            for line in release.PROJECT_PATH.read_text(encoding="utf-8").splitlines()
            if "MARKETING_VERSION =" in line
        )
        release.check_release_build(build, version, published)


if __name__ == "__main__":
    unittest.main()
