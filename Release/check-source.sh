#!/bin/bash
# Stops a release whose exact source isn't public: the AGPLv3 asks for it, and the DMG links to the version's tag.
set -euo pipefail
cd "$(dirname "$0")/.."

version=$(sed -n 's/.*CFBundleShortVersionString: "\(.*\)"/\1/p' project.yml)
tag="v$version"
head=$(git rev-parse HEAD)

[ -z "$(git status --porcelain)" ] || { echo "Commit or remove your changes first: the DMG must match a commit"; exit 1; }
# An annotated tag also lists the commit it points to, as <tag>^{}, on its last line.
pushed=$(git ls-remote origin "refs/tags/$tag" "refs/tags/$tag^{}" | tail -1 | cut -f1)
[ -n "$pushed" ] || { echo "$tag isn't on GitHub. Tag this commit and push it: git tag $tag && git push origin $tag"; exit 1; }
[ "$pushed" = "$head" ] || { echo "$tag on GitHub is another commit. Check it out, or raise the version in project.yml"; exit 1; }
