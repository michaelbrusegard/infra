#!/usr/bin/env bash
# Point sources.json at T3 Code's latest stable release. GitHub publishes each
# file's digest, so nothing is downloaded here.
set -euo pipefail

cd "$(dirname "$0")"

auth=()
if [ -n "${GITHUB_TOKEN:-}" ]; then
  auth=(-H "Authorization: Bearer $GITHUB_TOKEN")
fi

release=$(curl -fsSL "${auth[@]}" https://api.github.com/repos/pingdotgg/t3code/releases/latest)
version=$(jq -r '.tag_name | ltrimstr("v")' <<<"$release")
if [ "$version" = "$(jq -r .version sources.json)" ]; then
  exit 0
fi

updated=$(jq --arg version "$version" '.version = $version' sources.json)
for system in $(jq -r 'keys[] | select(. != "version")' sources.json); do
  file=$(jq -r --arg system "$system" '.[$system].file' sources.json)
  digest=$(jq -r --arg file "$file" '.assets[] | select(.name == $file) | .digest' <<<"$release")
  [[ $digest == sha256:* ]]
  hash=$(nix hash convert --hash-algo sha256 --to sri "${digest#sha256:}")
  updated=$(jq --arg system "$system" --arg hash "$hash" '.[$system].hash = $hash' <<<"$updated")
done

printf '%s\n' "$updated" >sources.json
