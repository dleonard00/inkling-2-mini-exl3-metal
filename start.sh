#!/usr/bin/env bash
# Control script for Inkling-2-Mini-EXL3-Liberated on TensorFold (Metal 4 + NAX EXL3 + DFlash2).
#
# Usage:
#   ./start.sh setup        Clone upstream TensorFold-pr at base commit and apply M5 Ultra patches
#   ./start.sh rebuild      Rebuild TensorFold with project-local or PATH Zig 0.17.0
#   ./start.sh start        Start server in background and wait until /v1/models is ready
#   ./start.sh fg           Run server in foreground
#   ./start.sh stop         Stop server cleanly and free GPU memory
#   ./start.sh restart      Stop, then start
#   ./start.sh status       Show PID, endpoint readiness, and RSS memory
#   ./start.sh logs         Follow server log
#   ./start.sh test         Run text + vision smoke tests and report decode speed
#
# Override defaults via server.conf, local .env, or INKLING_EXL3_* env vars.
# Bash 3.2 compatible.

set -euo pipefail

DIR="$(cd "$(dirname "$0")" && pwd)"
cd "$DIR"
if [[ -f "$DIR/.env" ]]; then
  set -a
  # shellcheck disable=SC1091
  source "$DIR/.env"
  set +a
fi
# shellcheck disable=SC1091
source "$DIR/server.conf"

REPO_DIR="$DIR/TensorFold"
PATCH_FILE="$DIR/patches/tensorfold-m5u-exl3.patch"
UPSTREAM_REPO="https://github.com/grantoverton/TensorFold-pr.git"
UPSTREAM_BRANCH="inkling2-exl3-speedups"
UPSTREAM_COMMIT="50d7b96"

ZIG_BIN="${ZIG_BIN:-$DIR/tools/zig-aarch64-macos-0.17.0/zig}"
if [[ ! -x "$ZIG_BIN" ]] && command -v zig >/dev/null 2>&1; then
  ZIG_BIN="$(command -v zig)"
fi
BUILT_BIN="$REPO_DIR/zig-out/native/bin/tensorfold-native"
BIN_DIR="$DIR/bin"
BIN="$BIN_DIR/inkling2-exl3-server"

DEFAULT_PORT="8021"
LOG_DIR="$DIR/logs"
if [[ "$PORT" == "$DEFAULT_PORT" ]]; then
  LOG_FILE="$LOG_DIR/server.log"
  PID_FILE="$LOG_DIR/server.pid"
else
  LOG_FILE="$LOG_DIR/server-${PORT}.log"
  PID_FILE="$LOG_DIR/server-${PORT}.pid"
fi

BASE_URL="http://${HOST}:${PORT}"
if [[ "$HOST" == "0.0.0.0" ]]; then
  BASE_URL="http://127.0.0.1:${PORT}"
fi

mkdir -p "$LOG_DIR" "$BIN_DIR"

# Wire image decoders for --vision (JPEG / WebP) if present and not overridden.
if [[ -z "${TENSORFOLD_LIBTURBOJPEG:-}" && -f "$DIR/lib/libturbojpeg.0.dylib" ]]; then
  export TENSORFOLD_LIBTURBOJPEG="$DIR/lib/libturbojpeg.0.dylib"
elif [[ -z "${TENSORFOLD_LIBTURBOJPEG:-}" && -f "/opt/homebrew/opt/jpeg-turbo/lib/libturbojpeg.0.dylib" ]]; then
  export TENSORFOLD_LIBTURBOJPEG="/opt/homebrew/opt/jpeg-turbo/lib/libturbojpeg.0.dylib"
fi
if [[ -z "${TENSORFOLD_LIBWEBP:-}" && -f "/opt/homebrew/opt/webp/lib/libwebpdecoder.3.dylib" ]]; then
  export TENSORFOLD_LIBWEBP="/opt/homebrew/opt/webp/lib/libwebpdecoder.3.dylib"
fi

usage() {
  sed -n '2,15p' "$0" | sed 's/^# \{0,1\}//'
}

sync_binary() {
  if [[ ! -x "$BUILT_BIN" ]]; then
    echo "ERROR: TensorFold binary not found at $BUILT_BIN" >&2
    echo "Run './start.sh setup && ./start.sh rebuild' to build it." >&2
    return 1
  fi
  if [[ ! -x "$BIN" ]] || [[ "$BUILT_BIN" -nt "$BIN" ]]; then
    rm -f "$BIN"
    cp -c "$BUILT_BIN" "$BIN" 2>/dev/null || cp "$BUILT_BIN" "$BIN"
    chmod +x "$BIN"
  fi
}

is_running() {
  if [[ -f "$PID_FILE" ]]; then
    local pid
    pid="$(cat "$PID_FILE" 2>/dev/null || true)"
    if [[ -n "$pid" ]] && kill -0 "$pid" 2>/dev/null; then
      return 0
    fi
  fi
  return 1
}

url_ready_url() {
  curl -sf -m 3 "${1}/v1/models" 2>/dev/null | grep -q "\"${MODEL_NAME}\""
}

url_ready() {
  url_ready_url "$BASE_URL"
}

build_args() {
  SERVE_ARGS=(
    serve "$MODEL_PATH"
    --host "$HOST"
    --port "$PORT"
    --name "$MODEL_NAME"
    --parallel "$PARALLEL"
    --no-update-check
  )
  if [[ "$VISION" == "1" ]]; then
    SERVE_ARGS+=(--vision)
  fi
  if [[ -n "$EXTRA_ARGS" ]]; then
    # shellcheck disable=SC2206
    SERVE_ARGS+=($EXTRA_ARGS)
  fi
}

cmd_setup() {
  if [[ -d "$REPO_DIR/.git" ]]; then
    echo "TensorFold checkout already exists at $REPO_DIR"
    return 0
  fi
  echo "Cloning ${UPSTREAM_REPO} (${UPSTREAM_BRANCH} @ ${UPSTREAM_COMMIT})..."
  git clone --branch "$UPSTREAM_BRANCH" --depth 50 "$UPSTREAM_REPO" "$REPO_DIR"
  (cd "$REPO_DIR" && git checkout "$UPSTREAM_COMMIT" && git apply "$PATCH_FILE")
  echo "Applied M5 Ultra EXL3 patch: $PATCH_FILE"
}

cmd_rebuild() {
  if [[ ! -d "$REPO_DIR" ]]; then
    cmd_setup
  fi
  if [[ ! -x "$ZIG_BIN" ]]; then
    echo "ERROR: Zig 0.17.0 not found at $ZIG_BIN (install Zig 0.17.0 or set ZIG_BIN)." >&2
    return 1
  fi
  echo "Building TensorFold with $("$ZIG_BIN" version)..."
  if ! xcrun --find metal >/dev/null 2>&1; then
    (cd "$REPO_DIR" && "$ZIG_BIN" build native -Doptimize=ReleaseFast -Dcpu=native -Druntime-metal-only=true)
  else
    (cd "$REPO_DIR" && "$ZIG_BIN" build native -Doptimize=ReleaseFast -Dcpu=native)
  fi
  sync_binary
  echo "Built: $BIN"
}

cmd_fg() {
  sync_binary
  if [[ ! -d "$MODEL_PATH" ]]; then
    echo "ERROR: Model directory not found: $MODEL_PATH" >&2
    return 1
  fi
  build_args
  exec "$BIN" "${SERVE_ARGS[@]}"
}

cmd_start() {
  sync_binary
  if is_running; then
    local pid
    pid="$(cat "$PID_FILE")"
    echo "Already running (PID $pid) at ${BASE_URL}/v1"
    return 0
  fi
  if [[ ! -d "$MODEL_PATH" ]]; then
    echo "ERROR: Model directory not found: $MODEL_PATH" >&2
    return 1
  fi
  if lsof -nP -iTCP:"$PORT" -sTCP:LISTEN >/dev/null 2>&1; then
    echo "ERROR: Port $PORT is already in use:" >&2
    lsof -nP -iTCP:"$PORT" -sTCP:LISTEN >&2
    return 1
  fi

  build_args
  : > "$LOG_FILE"
  echo "Starting ${MODEL_NAME} on ${HOST}:${PORT} (parallel=${PARALLEL}, vision=${VISION})..."
  if command -v taskpolicy >/dev/null 2>&1 && command -v caffeinate >/dev/null 2>&1; then
    nohup taskpolicy -a -t 0 -l 0 caffeinate -dims "$BIN" "${SERVE_ARGS[@]}" >> "$LOG_FILE" 2>&1 </dev/null &
  elif command -v caffeinate >/dev/null 2>&1; then
    nohup caffeinate -dims "$BIN" "${SERVE_ARGS[@]}" >> "$LOG_FILE" 2>&1 </dev/null &
  else
    nohup "$BIN" "${SERVE_ARGS[@]}" >> "$LOG_FILE" 2>&1 </dev/null &
  fi
  local pid=$!
  echo "$pid" > "$PID_FILE"

  local waited_ds=0
  local timeout_ds=1800
  while (( waited_ds < timeout_ds )); do
    if ! kill -0 "$pid" 2>/dev/null; then
      echo "ERROR: Server exited during startup. Last log lines:" >&2
      tail -n 40 "$LOG_FILE" >&2
      rm -f "$PID_FILE"
      return 1
    fi
    if url_ready; then
      local waited_s
      waited_s="$(awk "BEGIN { printf \"%.1f\", ${waited_ds} / 10.0 }")"
      echo "Ready in ${waited_s}s: ${BASE_URL}/v1 (model: ${MODEL_NAME}, PID: ${pid})"
      return 0
    fi
    sleep 0.1
    waited_ds=$((waited_ds + 1))
  done

  echo "ERROR: Timed out after 180s waiting for ${BASE_URL}/v1/models" >&2
  tail -n 40 "$LOG_FILE" >&2
  return 1
}

stop_pid() {
  local pid="$1"
  local waited=0
  echo "Stopping PID ${pid} (port ${PORT})..."
  kill -TERM "$pid" 2>/dev/null || true
  while (( waited < 30 )); do
    if ! kill -0 "$pid" 2>/dev/null; then
      return 0
    fi
    sleep 1
    waited=$((waited + 1))
  done
  echo "Force-killing PID ${pid} (port ${PORT})..."
  kill -KILL "$pid" 2>/dev/null || true
}

cmd_stop() {
  local found=0
  if is_running; then
    local pid
    pid="$(cat "$PID_FILE")"
    found=1
    stop_pid "$pid"
  fi
  rm -f "$PID_FILE"

  local lpid
  for lpid in $(lsof -t -nP -iTCP:"$PORT" -sTCP:LISTEN 2>/dev/null || true); do
    if [[ -n "$lpid" ]] && kill -0 "$lpid" 2>/dev/null; then
      found=1
      stop_pid "$lpid"
    fi
  done

  if [[ "$found" == "0" ]]; then
    echo "Not running."
  else
    echo "Stopped."
  fi
}

cmd_status() {
  if is_running; then
    local pid lpid rss_kb rss_gib ready
    pid="$(cat "$PID_FILE")"
    lpid="$(lsof -t -nP -iTCP:"$PORT" -sTCP:LISTEN 2>/dev/null | head -n 1 || true)"
    rss_kb="$(ps -o rss= -p "${lpid:-$pid}" 2>/dev/null | tr -d ' ' || echo 0)"
    rss_gib="$(awk "BEGIN { printf \"%.2f\", ${rss_kb:-0} / 1048576 }")"
    if url_ready; then
      ready="ready"
    else
      ready="starting"
    fi
    echo "Status:   running (${ready})"
    echo "PID:      ${pid}"
    echo "RSS:      ${rss_gib} GiB"
    echo "Endpoint: ${BASE_URL}/v1"
    echo "Model:    ${MODEL_NAME}"
  else
    echo "Status:   stopped"
    echo "Endpoint: ${BASE_URL}/v1"
    echo "Model:    ${MODEL_NAME}"
    return 1
  fi
}

cmd_logs() {
  if [[ ! -f "$LOG_FILE" ]]; then
    echo "No log file yet at $LOG_FILE"
    return 0
  fi
  tail -n 50 -f "$LOG_FILE"
}

cmd_test() {
  if ! url_ready; then
    echo "ERROR: Server is not ready at ${BASE_URL}/v1. Run './start.sh start' first." >&2
    return 1
  fi

  echo "=== 1. Text & Decode Speed Smoke Test ==="
  python3 - "$BASE_URL" "$MODEL_NAME" <<'PY'
import json, sys, time, urllib.request

base_url, model = sys.argv[1], sys.argv[2]
payload = {
    "model": model,
    "messages": [
        {"role": "user", "content": "Write a concise Python function to compute the nth Fibonacci number iteratively with type hints and a brief docstring."}
    ],
    "temperature": 0.0,
    "max_tokens": 512,
}
req = urllib.request.Request(
    f"{base_url}/v1/chat/completions",
    data=json.dumps(payload).encode(),
    headers={"Content-Type": "application/json"},
)
t0 = time.perf_counter()
with urllib.request.urlopen(req, timeout=120) as resp:
    data = json.loads(resp.read().decode())
dt = time.perf_counter() - t0
choice = data["choices"][0]["message"]
usage = data.get("usage", {})
comp_toks = usage.get("completion_tokens", 0)
prompt_toks = usage.get("prompt_tokens", 0)
print(f"prompt_tokens={prompt_toks} completion_tokens={comp_toks} wall={dt:.2f}s avg={comp_toks/dt:.1f} tok/s")
if choice.get("reasoning_content"):
    print("[reasoning excerpt]:", choice["reasoning_content"][:200].replace("\n", " "))
print("[content]:")
print(choice.get("content", ""))
PY

  if [[ "$VISION" == "1" ]]; then
    echo ""
    echo "=== 2. Vision Smoke Test (generated 64x64 gradient PNG) ==="
    python3 - "$BASE_URL" "$MODEL_NAME" <<'PY'
import base64, json, struct, sys, time, urllib.request, zlib

base_url, model = sys.argv[1], sys.argv[2]
w, h = 64, 64
raw = bytearray()
for y in range(h):
    raw.append(0)
    for x in range(w):
        raw.extend(((x * 255) // w, (y * 255) // h, 128))
def chunk(tag, data):
    return struct.pack(">I", len(data)) + tag + data + struct.pack(">I", zlib.crc32(tag + data) & 0xffffffff)
ihdr = struct.pack(">IIBBBBB", w, h, 8, 2, 0, 0, 0)
png = b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", ihdr) + chunk(b"IDAT", zlib.compress(bytes(raw), 6)) + chunk(b"IEND", b"")
b64 = base64.b64encode(png).decode("ascii")

payload = {
    "model": model,
    "messages": [
        {
            "role": "user",
            "content": [
                {"type": "text", "text": "Describe the color gradient in this image in one sentence."},
                {"type": "image_url", "image_url": {"url": f"data:image/png;base64,{b64}"}},
            ],
        }
    ],
    "temperature": 0.0,
    "max_tokens": 256,
}
req = urllib.request.Request(
    f"{base_url}/v1/chat/completions",
    data=json.dumps(payload).encode(),
    headers={"Content-Type": "application/json"},
)
t0 = time.perf_counter()
with urllib.request.urlopen(req, timeout=120) as resp:
    data = json.loads(resp.read().decode())
dt = time.perf_counter() - t0
choice = data["choices"][0]["message"]
usage = data.get("usage", {})
print(f"prompt_tokens={usage.get('prompt_tokens', 0)} completion_tokens={usage.get('completion_tokens', 0)} wall={dt:.2f}s")
print("[content]:", choice.get("content", "").strip())
PY
  fi
}

case "${1:-help}" in
  setup)    cmd_setup ;;
  rebuild)  cmd_rebuild ;;
  start)    cmd_start ;;
  fg)       cmd_fg ;;
  stop)     cmd_stop ;;
  restart)  cmd_stop && cmd_start ;;
  status)   cmd_status ;;
  logs)     cmd_logs ;;
  test)     cmd_test ;;
  help|-h|--help) usage ;;
  *)
    echo "Unknown command: $1" >&2
    usage >&2
    exit 2
    ;;
esac
