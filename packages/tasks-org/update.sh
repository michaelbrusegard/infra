#!/usr/bin/env bash
# Point the package at the newest stable release. Its tag drops a trailing .0
# that the file names keep, and update.tasks.org holds only the newest files,
# so the hashes come from the release itself.
set -euo pipefail

cd "$(dirname "$0")"

auth=()
if [ -n "${GITHUB_TOKEN:-}" ]; then
  auth=(-H "Authorization: Bearer $GITHUB_TOKEN")
fi

latest=$(curl -fsSL "${auth[@]}" https://api.github.com/repos/tasks/tasks/releases/latest | jq -r .tag_name)
current=$(sed -n 's/^ *version = "\(.*\)";$/\1/p' default.nix | head -1)
if [ "$latest" = "$current" ]; then
  exit 0
fi

files=$(curl -fsSL https://github.com/tasks/tasks/releases/download/"$latest"/metadata.properties |
  sed -n 's/^app.version=//p')
test -n "$files"

sed -i "0,/version = \"$current\";/s//version = \"$latest\";/" default.nix
for name in linux-amd64.tar.gz linux-aarch64.tar.gz mac-amd64.zip mac-aarch64.zip; do
  hash=$(nix store prefetch-file --json \
    "https://github.com/tasks/tasks/releases/download/$latest/tasks-org-$files-$name" | jq -r .hash)
  line=$(grep -nF -- "name = \"$name\";" default.nix | cut -d: -f1)
  test -n "$line"
  sed -i "$((line + 1))s|hash = \".*\";|hash = \"$hash\";|" default.nix
done
