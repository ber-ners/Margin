"""Compute Margin versions and release notes from the same Git history."""
import argparse
import datetime
import json
import re
import subprocess
from pathlib import Path


def git(*args):
    return subprocess.check_output(["git", *args], text=True).strip()


number = r"(?:0|[1-9][0-9]*)"
core = rf"{number}\.{number}\.{number}"
parser = argparse.ArgumentParser(description=__doc__)
parser.add_argument("--base-version")
parser.add_argument("--pre-1.0", action="store_true", dest="early")
parser.add_argument("--bump-any", action="store_true")
parser.add_argument("--prerelease")
parser.add_argument("--format", choices=["env", "json"], default="env")
parser.add_argument("--version", help="Generate notes for X.Y.Z")
parser.add_argument("--date", default=datetime.date.today().isoformat())
parser.add_argument("--update-changelog", action="store_true")
args = parser.parse_args()

tags = git("tag", "--merged", "HEAD", "--sort=-version:refname", "--list", "margin-v*").splitlines()
base = next((tag for tag in tags if re.fullmatch("margin-v" + core, tag)
             and tag != f"margin-v{args.version}"), None)
current = args.base_version or (base[8:] if base else "0.0.0")
if not re.fullmatch(core, current):
    parser.error("invalid --base-version")
if args.version and not re.fullmatch(core, args.version):
    parser.error("invalid --version")

history = git("log", "--no-merges", "--format=%B%x00", f"{base}..HEAD" if base else "HEAD")
groups = {}
bump = count = 0
for message in history.split("\0"):
    message = message.strip()
    if not message:
        continue
    count += 1
    header = message.splitlines()[0]
    match = re.match(r"^(\w+)(?:\([^)]+\))?(!)?: .+", header)
    if match:
        kind, breaking = match.groups()
    elif re.match(r'^Revert\s+".+"$', header):
        kind, breaking = "revert", None
    else:
        continue
    group = {"feat": "Added", "fix": "Fixed", "perf": "Changed", "style": "Changed",
             "refactor": "Changed", "revert": "Reverted"}.get(kind, "Engineering")
    if breaking or re.search(r"^BREAKING[ -]CHANGE:\s*\S", message, re.M):
        group = "Breaking Changes"
        bump = 3
    elif kind == "feat":
        bump = max(bump, 2)
    elif kind in ("fix", "perf", "revert") or args.bump_any:
        bump = max(bump, 1)
    groups.setdefault(group, []).append(f"- `{header}`")

if args.version:
    notes = f"## [{args.version}] - {args.date}\n"
    ORDER = ['Breaking Changes', 'Added', 'Changed', 'Fixed', 'Reverted', 'Engineering']
    for group in ORDER:
        entries = groups.get(group)
        if entries:
            notes += f"\n### {group}\n\n" + "\n".join(entries) + "\n"
    if args.update_changelog:
        path = Path("CHANGELOG.md")
        text = path.read_text()
        if f"## [{args.version}] " not in text:
            start = text.index("## [Unreleased]")
            end = text.find("\n## ", start)
            end = len(text) if end < 0 else end
            path.write_text(text[:end].rstrip() + "\n\n" + notes + text[end:])
    else:
        print(notes)
else:
    parts = list(map(int, current.split(".")))
    if args.early and parts[0] == 0:
        bump = min(bump, 2)
    if bump:
        parts[-bump] += 1
        parts[4-bump:] = [0] * (bump-1)
    version = ".".join(map(str, parts))
    if args.prerelease is not None:
        if any(not re.fullmatch(r"[a-zA-Z0-9-]+", item) or re.fullmatch(r"0\d+", item)
               for item in args.prerelease.split(".")):
            parser.error("invalid --prerelease")
        version += "-" + args.prerelease
    plan = dict(current_version=current, next_version=version, next_tag="margin-v" + version,
                bump=["none", "patch", "minor", "major"][bump], commit_count=count)
    if args.format == "json":
        print(json.dumps(plan))
    else:
        for key, value in plan.items():
            print(f"{key.upper()}={value}")
