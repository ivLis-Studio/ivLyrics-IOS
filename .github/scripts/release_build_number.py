#!/usr/bin/env python3
"""Print the build number a release ships with: the project's CURRENT_PROJECT_VERSION.

The GitHub IPA and the App Store archive (scripts/upload-app-store.sh) both build with it, so one
version carries one build number everywhere. The workflow run number used to stand in for it and
drifted whenever a release run failed or was cancelled.

With a version argument, the number is also checked against the AltStore source: a new version
must build above every published build, and a rerun of a published version must not go below the
build it recorded.

    release_build_number.py [VERSION] [--project PBXPROJ] [--source ALTSTORE_JSON]
"""
import argparse
import json
from pathlib import Path
import re
import sys


REPOSITORY = Path(__file__).resolve().parents[2]
PROJECT_PATH = REPOSITORY / "ivLyrics-IOS.xcodeproj" / "project.pbxproj"
SOURCE_PATH = REPOSITORY / "altstore-source.json"


class BuildNumberError(ValueError):
    pass


def project_build_number(project_text):
    """The single CURRENT_PROJECT_VERSION every build configuration of the project uses."""
    values = set(re.findall(r"\bCURRENT_PROJECT_VERSION = ([^;]+);", project_text))
    if not values:
        raise BuildNumberError("The project sets no CURRENT_PROJECT_VERSION.")
    if len(values) != 1:
        raise BuildNumberError(
            "Every build configuration must use the same CURRENT_PROJECT_VERSION, found "
            + ", ".join(sorted(values)) + "."
        )
    value = values.pop().strip().strip('"')
    if not value.isdigit() or int(value) <= 0:
        raise BuildNumberError(f"CURRENT_PROJECT_VERSION must be a positive integer, found {value!r}.")
    return int(value)


def published_builds(source):
    """(version, build) for every version the AltStore source lists."""
    builds = []
    for app in source.get("apps") or []:
        for entry in app.get("versions") or []:
            build = str(entry.get("buildVersion", "")).strip()
            if build.isdigit():
                builds.append((str(entry.get("version", "")).strip(), int(build)))
    return builds


def check_release_build(build, version, source):
    builds = published_builds(source)
    recorded = [number for listed, number in builds if listed == version]
    if recorded:
        floor = max(recorded)
        if build < floor:
            raise BuildNumberError(
                f"Build {build} is below build {floor}, which version {version} already published."
            )
        return
    highest = max((number for _, number in builds), default=0)
    if build <= highest:
        raise BuildNumberError(
            f"Build {build} must be above {highest}, the highest published build. "
            "Raise CURRENT_PROJECT_VERSION in the release preparation commit."
        )


def main(argv=None):
    parser = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    parser.add_argument("version", nargs="?", help="release version, for example 2.0.24")
    parser.add_argument("--project", type=Path, default=PROJECT_PATH)
    parser.add_argument("--source", type=Path, default=SOURCE_PATH)
    args = parser.parse_args(argv)
    try:
        build = project_build_number(args.project.read_text(encoding="utf-8"))
        if args.version:
            source = json.loads(args.source.read_text(encoding="utf-8")) if args.source.exists() else {}
            check_release_build(build, args.version.lstrip("vV"), source)
    except BuildNumberError as error:
        print(error, file=sys.stderr)
        return 1
    print(build)
    return 0


if __name__ == "__main__":
    sys.exit(main())
