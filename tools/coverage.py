#!/usr/bin/env python3
"""Line coverage of src/ from gcov's JSON output (neither SDK ships gcovr or lcov).

Every object built from a file under src/ is read, including ones no test ran, so code the tests
never link against counts as uncovered rather than disappearing.

Usage: coverage.py BUILD_DIR [--min PERCENT]
"""
import argparse
import json
import pathlib
import subprocess
import sys

ROOT = pathlib.Path(__file__).resolve().parent.parent
SOURCE = ROOT / "src"


def collect(build):
    lines = {}
    for notes in sorted(build.rglob("*.gcno")):
        if "subprojects" in notes.relative_to(build).parts:
            continue
        result = subprocess.run(["gcov", "--json-format", "--stdout", str(notes.resolve())],
                                cwd=notes.parent, capture_output=True, check=True)
        for document in result.stdout.decode().splitlines():
            report = json.loads(document)
            base = pathlib.Path(report.get("current_working_directory", build))
            for entry in report["files"]:
                path = (base / entry["file"]).resolve()
                if path.suffix != ".vala" or SOURCE not in path.parents:
                    continue
                counts = lines.setdefault(path.relative_to(ROOT), {})
                for line in entry["lines"]:
                    number = line["line_number"]
                    counts[number] = max(counts.get(number, 0), line["count"])
    return lines


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("build", type=pathlib.Path)
    parser.add_argument("--min", type=float, default=0)
    args = parser.parse_args()

    lines = collect(args.build.resolve())
    if not lines:
        sys.exit("no coverage data: build with -Db_coverage=true --buildtype=debug and run the tests")

    total = covered = 0
    for path, counts in sorted(lines.items()):
        hit = sum(1 for count in counts.values() if count)
        total += len(counts)
        covered += hit
        print(f"{100 * hit / len(counts):6.1f}%  {hit:5}/{len(counts):<5}  {path}")

    percent = 100 * covered / total
    print(f"{percent:6.1f}%  {covered:5}/{total:<5}  total")
    if percent < args.min:
        sys.exit(f"coverage {percent:.1f}% is below {args.min:g}%")


if __name__ == "__main__":
    main()
