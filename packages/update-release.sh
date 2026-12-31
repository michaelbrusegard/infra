#!/usr/bin/env bash
# Point a package that pins GitHub release files at the newest numbered
# release that already has every file it pins. The package keeps one
# `version = "…";` and, per file, a hash on the line after the line named here.
#
#   update-release.sh <package.nix> <owner/repo> <marker>=<url>...
#
# <marker> is text unique to the line above a hash; <url> may use {version}.
set -euo pipefail

file=$1
repo=$2
shift 2

auth=()
if [ -n "${GITHUB_TOKEN:-}" ]; then
  auth=(-H "Authorization: Bearer $GITHUB_TOKEN")
fi

# A release can be published before its files are uploaded, or without the
# ones for this platform, and a repo's other releases (Ardia's engine builds)
# can fill whole pages.
files=()
for pair in "$@"; do
  url=${pair##*=}
  if [[ $url == */releases/download/* ]]; then
    files+=("${url##*/}")
  fi
done
tag=
for page in {1..10}; do # GitHub lists no more than 1000 releases
  releases=$(curl -fsSL "${auth[@]}" "https://api.github.com/repos/$repo/releases?per_page=100&page=$page")
  tag=$(jq -r --args '
    [.[] | select(.draft | not) | select(.tag_name | test("^v?[0-9]"))
      | (.tag_name | ltrimstr("v")) as $v | [.assets[].name] as $have
      | select(all($ARGS.positional[]; gsub("\\{version\\}"; $v) as $f | $have | any(. == $f)))
      | .tag_name][0] // empty' "${files[@]}" <<<"$releases")
  if [ -n "$tag" ]; then
    break
  fi
done
if [ -z "$tag" ]; then
  echo "no numbered release of $repo has every file $file pins" >&2
  exit 1
fi
latest=${tag#v}
current=$(sed -n 's/^ *version = "\(.*\)";$/\1/p' "$file" | head -1)
if [ "$latest" = "$current" ]; then
  exit 0
fi

sed -i "0,/version = \"$current\";/s//version = \"$latest\";/" "$file"
for pair in "$@"; do
  marker=${pair%=*}
  url=${pair##*=}
  hash=$(nix store prefetch-file --json "${url//\{version\}/$latest}" | jq -r .hash)
  line=$(grep -nF -- "$marker" "$file" | head -1 | cut -d: -f1)
  test -n "$line"
  sed -i "$((line + 1))s|hash = \".*\";|hash = \"$hash\";|" "$file"
done
