#!/usr/bin/env bash
set -euo pipefail

die() {
  echo "${0##*/}: $*" >&2
  exit 1
}

(($# == 1)) || { echo "usage: scripts/release.sh <version>" >&2; exit 2; }

version=$1
tag=v$version
[[ $version =~ ^(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)$ ]] || die "$version is not MAJOR.MINOR.PATCH"

cd "$(dirname "$0")/.."
[[ $(git branch --show-current) == master ]] || die "not on master"
git diff --quiet HEAD || die "uncommitted changes"
git fetch --quiet origin master
[[ $(git rev-parse HEAD) == "$(git rev-parse origin/master)" ]] || die "HEAD is not origin/master"
git rev-parse --quiet --verify "refs/tags/$tag" >/dev/null && die "tag $tag already exists"

git tag -a -m "$tag" "$tag"
git push --quiet origin "refs/tags/$tag" || { git tag -d "$tag" >/dev/null; exit 1; }
