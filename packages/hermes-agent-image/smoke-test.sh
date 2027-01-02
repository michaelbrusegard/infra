#!/usr/bin/env bash
set -e

echo 'Browser smoke stage: load images and verify agent toolchain'
if [ -e /proc/sys/kernel/apparmor_restrict_unprivileged_userns ]; then
  sudo sysctl -w kernel.apparmor_restrict_unprivileged_userns=0
fi
docker load <result-agent
docker load <result-browser
agent_layer_count=$(docker image inspect "$AGENT_IMAGE_REF:nix" --format '{{len .RootFS.Layers}}')
if [ "$agent_layer_count" -gt 40 ]; then
  echo "Hermes Agent image has $agent_layer_count layers; expected at most 40" >&2
  exit 1
fi
chromium_seccomp_profile=$(readlink -f result-chromium-seccomp)
smoke_root=$(mktemp -d)
mkdir -p "$smoke_root/agent-scripts"
mkdir -p "$smoke_root/browser-profile" "$smoke_root/browser-files"
install -m 0644 \
  gitops/espresso/apps/hermes-agent/tests/delegation_profiles_smoke.py \
  "$smoke_root/agent-scripts/"
chmod 0777 "$smoke_root/browser-files"
# The profile volume as the pod mounts it. Ardia opens no control socket in a
# folder that someone else could swap.
sudo chown 0:10000 "$smoke_root/browser-profile"
sudo chmod 3775 "$smoke_root/browser-profile"
docker run --rm "$AGENT_IMAGE_REF:nix" --help
for binary in ffmpeg filmcraft-cli find flux gh grep helm himalaya jq jupyter kubectl magick node ocrmypdf pdftoppm sed stern tar tesseract tofu uv whisper-cli yq yt-dlp; do
  docker run --rm --entrypoint "$binary" "$AGENT_IMAGE_REF:nix" --help >/dev/null
done
docker run --rm --entrypoint ardia "$AGENT_IMAGE_REF:nix" --version
docker run --rm --tmpfs /tmp:rw,mode=1777 --env HOME=/tmp --entrypoint bw "$AGENT_IMAGE_REF:nix" --version
docker run --rm --entrypoint exiftool "$AGENT_IMAGE_REF:nix" -ver
docker run --rm --tmpfs /tmp:rw,mode=1777 --env HOME=/tmp --entrypoint bash "$AGENT_IMAGE_REF:nix" -euc '
  cd /tmp
  ffmpeg -v error -f lavfi -i testsrc2=s=720x1280:r=30:d=1 -f lavfi -i sine=d=1 \
    -vf "drawtext=font=Inter:text=Hermes:fontsize=90" -pix_fmt yuv420p -c:a aac clip.mp4
  printf "%s\n" \
    "{\"id\":\"file.import\",\"params\":{\"paths\":[\"/tmp/clip.mp4\"]}}" \
    "{\"id\":\"file.newSequenceFromClip\",\"params\":{\"items\":[1]}}" \
    "{\"id\":\"file.exportMedia\",\"params\":{\"path\":\"/tmp/out.mp4\",\"format\":\"h264\"}}" |
    filmcraft-cli run - >/dev/null
  ffprobe -v error -show_entries stream=codec_name,width,height -of csv out.mp4 | grep "h264,720,1280"
'
docker run --rm --entrypoint test "$AGENT_IMAGE_REF:nix" -f /opt/hermes/skills/ardia/SKILL.md
docker run --rm --interactive --tmpfs /tmp:rw,mode=1777 --env HOME=/tmp \
  --env MOBILECLI_HOME=/tmp/mobilecli --entrypoint bash "$AGENT_IMAGE_REF:nix" -c '
  {
    printf "%s\n" \
      "{\"jsonrpc\":\"2.0\",\"id\":1,\"method\":\"initialize\",\"params\":{\"protocolVersion\":\"2025-06-18\",\"capabilities\":{},\"clientInfo\":{\"name\":\"smoke\",\"version\":\"0\"}}}" \
      "{\"jsonrpc\":\"2.0\",\"method\":\"notifications/initialized\"}" \
      "{\"jsonrpc\":\"2.0\",\"id\":2,\"method\":\"tools/list\"}"
    sleep 10
  } | timeout 30 mobile-mcp |
    jq --exit-status --slurp "map(select(.id == 2))[0].result.tools | any(.name == \"mobile_list_elements_on_screen\")" >/dev/null
'
docker run --rm --tmpfs /tmp:rw,mode=1777 --env HOME=/tmp --entrypoint soffice "$AGENT_IMAGE_REF:nix" --version
docker run --rm --entrypoint python3 "$AGENT_IMAGE_REF:nix" -c '
import defusedxml
import docx
import markitdown
import nbformat
import PIL
import pymupdf
import pymupdf4llm
import pptx
import requests
import websocket
import youtube_transcript_api
'
docker run --rm \
  --volume "$smoke_root/agent-scripts:/opt/data/scripts:ro" \
  --entrypoint bash "$AGENT_IMAGE_REF:nix" -euc '
  hermes_python=$(sed -n "s|^export HERMES_PYTHON='"'"'\(.*\)'"'"'$|\1|p" "$(command -v hermes)")
  "$hermes_python" /opt/data/scripts/delegation_profiles_smoke.py
  "$hermes_python" -c "from gateway.run import _normalize_gateway_tool_progress_event as n; assert n('"'"'subagent.tool'"'"') == ('"'"'tool.started'"'"', True); assert n('"'"'subagent.progress'"'"') == (None, False); assert n('"'"'tool.started'"'"') == ('"'"'tool.started'"'"', False)"
  "$hermes_python" -c "import inspect; from run_agent import AIAgent; from tools.delegate_tool import DELEGATE_TASK_SCHEMA as s, _resolve_delegation_profile as r; cfg={'"'"'provider'"'"':'"'"'openai-api'"'"','"'"'model'"'"':'"'"'fallback'"'"','"'"'default_profile'"'"':'"'"'operator'"'"','"'"'profiles'"'"':{'"'"'operator'"'"':{'"'"'model'"'"':'"'"'gpt-5.6-sol'"'"'},'"'"'researcher'"'"':{'"'"'model'"'"':'"'"'kimi-k3'"'"'}}}; assert r(cfg, None)[0]['"'"'model'"'"']=='"'"'gpt-5.6-sol'"'"'; assert r(cfg, '"'"'researcher'"'"')[0]['"'"'model'"'"']=='"'"'kimi-k3'"'"'; assert '"'"'profile'"'"' in s['"'"'parameters'"'"']['"'"'properties'"'"']; assert '"'"'profile'"'"' in s['"'"'parameters'"'"']['"'"'properties'"'"']['"'"'tasks'"'"']['"'"'items'"'"']['"'"'properties'"'"']; assert '"'"'profile=function_args.get(\"profile\")'"'"' in inspect.getsource(AIAgent._dispatch_delegate_task)"
'
docker run --rm --entrypoint node "$AGENT_IMAGE_REF:nix" -e '
for (const name of ["pptxgenjs", "react", "react-dom/server", "react-icons/fa", "sharp"]) {
  require(name);
}
'
docker run --rm --entrypoint bash "$AGENT_IMAGE_REF:nix" -c '
  for binary in apk apt-get chromium nix-env npm pip uv; do
    if command -v "$binary" >/dev/null; then
      echo "unexpected excluded binary: $binary" >&2
      exit 1
    fi
  done
  if command -v opencode >/dev/null; then
    echo "unexpected excluded tool: opencode" >&2
    exit 1
  fi
'
echo 'Browser smoke stage: verify browser and Android viewer entrypoints'
android_viewer_id=$(docker run --detach --rm --read-only \
  --tmpfs /tmp:rw,uid=10000,gid=10000,mode=1777 \
  --entrypoint android-viewer \
  "$BROWSER_IMAGE_REF:nix")
trap 'docker stop "$android_viewer_id" >/dev/null 2>&1 || true' EXIT
for attempt in $(seq 1 30); do
  if docker exec "$android_viewer_id" curl --fail --silent \
    http://127.0.0.1:6081/vnc.html >/dev/null; then
    break
  fi
  if [ "$attempt" -eq 30 ]; then
    docker logs "$android_viewer_id"
    exit 1
  fi
  sleep 1
done
docker exec "$android_viewer_id" pgrep -f \
  'websockify.*0.0.0.0:6081.*127.0.0.1:5900' >/dev/null
docker stop "$android_viewer_id"
trap - EXIT
echo 'Browser smoke stage: start Ardia and drive it from the agent image'
browser_id=$(docker run --detach --rm --read-only \
  --security-opt apparmor=unconfined \
  --security-opt "seccomp=$chromium_seccomp_profile" \
  -v "$smoke_root/browser-profile:/opt/browser" \
  -v "$smoke_root/browser-files:/opt/browser-files" \
  --tmpfs /tmp:rw,uid=10000,gid=10000,mode=1777 \
  --tmpfs /dev/shm:rw,uid=10000,gid=10000,mode=1777 \
  "$BROWSER_IMAGE_REF:nix")
trap 'docker stop "$browser_id" >/dev/null 2>&1 || true' EXIT
for attempt in $(seq 1 60); do
  if docker exec "$browser_id" test -S /opt/browser/ardia/ArdiaControl.sock; then
    break
  fi
  if [ "$attempt" -eq 60 ]; then
    docker logs "$browser_id"
    exit 1
  fi
  sleep 1
done
ardia_in_pod() {
  docker run --rm --read-only \
    --network "container:$browser_id" \
    --pid "container:$browser_id" \
    --user 10000:10000 \
    -v "$smoke_root/browser-profile:/opt/browser" \
    --tmpfs /tmp:rw,uid=10000,gid=10000,mode=1777 \
    --env HOME=/tmp \
    --env ARDIA_DATA_DIR=/opt/browser/ardia \
    --env DO_NOT_TRACK=1 \
    --entrypoint sh "$AGENT_IMAGE_REF:nix" \
    -c 'mkdir -p "$HOME/.config/ardia" && exec ardia "$@"' ardia "$@"
}
# The socket is there a moment before Ardia answers on it.
wait_for_ardia() {
  for attempt in $(seq 1 30); do
    if ardia_in_pod windows >/dev/null 2>&1; then
      return
    fi
    sleep 1
  done
  docker logs "$browser_id"
  exit 1
}
wait_for_ardia
ardia_in_pod browse open https://example.com --read | grep 'Example Domain' >/dev/null
browser_processes=$(docker exec "$browser_id" pgrep -af ardia)
if [[ " $browser_processes " == *" --no-sandbox "* ]]; then
  echo 'Ardia unexpectedly disabled its internal sandbox' >&2
  exit 1
fi
renderer_pid=$(docker exec "$browser_id" pgrep -f -- '--type=renderer' | sed -n '1p')
renderer_status=$(docker exec "$browser_id" cat "/proc/$renderer_pid/status")
printf '%s\n' "$renderer_status" | awk \
  '$1 == "Seccomp:" { found = 1; if ($2 != 2) exit 1 } END { if (!found) exit 1 }'
printf '%s\n' "$renderer_status" | awk \
  '$1 == "Seccomp_filters:" { found = 1; if ($2 < 2) exit 1 } END { if (!found) exit 1 }'
docker exec "$browser_id" curl --fail --silent \
  http://127.0.0.1:6080/vnc.html >/dev/null
docker exec "$browser_id" curl --fail --silent \
  http://127.0.0.1:6080/mandatory.json | jq -e \
  '.autoconnect == true and .reconnect == true and .resize == "scale" and .view_only == false' \
  >/dev/null
ardia_in_pod methods | grep windows >/dev/null
docker kill "$browser_id" >/dev/null
docker wait "$browser_id" >/dev/null 2>&1 || true
browser_id=$(docker run --detach --rm --read-only \
  --security-opt apparmor=unconfined \
  --security-opt "seccomp=$chromium_seccomp_profile" \
  -v "$smoke_root/browser-profile:/opt/browser" \
  -v "$smoke_root/browser-files:/opt/browser-files" \
  --tmpfs /tmp:rw,uid=10000,gid=10000,mode=1777 \
  --tmpfs /dev/shm:rw,uid=10000,gid=10000,mode=1777 \
  "$BROWSER_IMAGE_REF:nix")
for attempt in $(seq 1 60); do
  if docker exec "$browser_id" test -S /opt/browser/ardia/ArdiaControl.sock; then
    break
  fi
  if [ "$attempt" -eq 60 ]; then
    docker logs "$browser_id"
    exit 1
  fi
  sleep 1
done
wait_for_ardia
ardia_in_pod browse open https://example.com --read | grep 'Example Domain' >/dev/null
echo 'Browser smoke stage: clean up persistent test state'
docker stop "$browser_id"
docker run --rm --user 0:0 \
  -v "$smoke_root:/smoke" \
  --entrypoint chmod \
  "$BROWSER_IMAGE_REF:nix" \
  -R a+rwX,-t /smoke
rm -rf "$smoke_root"
trap - EXIT
