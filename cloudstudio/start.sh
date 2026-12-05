#!/usr/bin/env bash
# 腾讯云 Cloud Studio T4：启动 ComfyUI + 自动公网隧道（幂等，可重复执行）
# 用法：bash cloudstudio/start.sh
set -euo pipefail

if [ -d "/workspace" ] && [ -w "/workspace" ]; then
  DEFAULT_BASE="/workspace"
else
  DEFAULT_BASE="$HOME/workspace"
fi

BASE_DIR="${BASE_DIR:-$DEFAULT_BASE}"
COMFY_DIR="${COMFY_DIR:-$BASE_DIR/ComfyUI}"
TUNNEL_ENV="${TUNNEL_ENV:-$BASE_DIR/.tunnel.env}"
URL_FILE="${URL_FILE:-$BASE_DIR/cloudstudio_url.txt}"
PORT="${COMFY_PORT:-8188}"
LOG_COMFY="/tmp/comfyui_8188.log"
LOG_TUNNEL="/tmp/cs_tunnel.log"
PY_BIN="${PY_BIN:-$(command -v python3 || command -v python)}"

if [ ! -f "$COMFY_DIR/main.py" ]; then
  echo "[ERROR] 未找到 ComfyUI：$COMFY_DIR"
  echo "        请先运行：bash cloudstudio/setup.sh"
  exit 1
fi

if [ -f "$TUNNEL_ENV" ]; then
  set -a
  . "$TUNNEL_ENV"
  set +a
fi

# Check whether ComfyUI is already running WITH required T4 flags
NEEDS_START=1
if curl -s -o /dev/null -w "%{http_code}" "http://127.0.0.1:$PORT/system_stats" | grep -q "^200$"; then
  HAS_T4_FLAGS=$("$PY_BIN" - "$PORT" <<'PY'
import json, sys, urllib.request
try:
    with urllib.request.urlopen(f"http://127.0.0.1:{sys.argv[1]}/system_stats", timeout=5) as r:
        argv = json.load(r).get("system", {}).get("argv", [])
    print("1" if ("--disable-cuda-malloc" in argv and "--fp32-vae" in argv) else "0")
except Exception:
    print("0")
PY
)
  if [ "$HAS_T4_FLAGS" = "1" ]; then
    echo "[ComfyUI] Already running with T4-safe flags on 127.0.0.1:$PORT"
    NEEDS_START=0
  else
    echo "[ComfyUI] Existing process lacks T4 flags (--disable-cuda-malloc / --fp32-vae); restarting cleanly..."
  fi
fi

if [ "$NEEDS_START" = "1" ]; then
  # Kill any existing ComfyUI main.py (relative or absolute path) via /proc
  "$PY_BIN" - "$PORT" <<'PY'
import os, signal, socket, sys, time
port = int(sys.argv[1])
for pid in os.listdir("/proc"):
    if not pid.isdigit() or int(pid) == os.getpid():
        continue
    try:
        cmd = open(f"/proc/{pid}/cmdline", "rb").read().replace(b"\x00", b" ").decode("utf-8", "ignore")
        cwd = os.path.realpath(f"/proc/{pid}/cwd")
        if "main.py" in cmd and ("ComfyUI" in cmd or "ComfyUI" in cwd):
            print(f"[ComfyUI] Stopping old PID {pid} ({cmd.strip()})")
            os.kill(int(pid), signal.SIGKILL)
    except Exception:
        pass
for _ in range(30):
    s = socket.socket()
    try:
        s.connect(("127.0.0.1", port))
        s.close()
        time.sleep(0.5)
    except Exception:
        s.close()
        break
PY

  CMD=("$PY_BIN" "$COMFY_DIR/main.py" --listen 0.0.0.0 --port "$PORT" --force-fp16 --fp32-vae --disable-cuda-malloc)
  if "$PY_BIN" "$COMFY_DIR/main.py" --help 2>&1 | grep -q "disable-dynamic-vram"; then
    CMD+=(--disable-dynamic-vram)
  fi
  cd "$COMFY_DIR"
  nohup "${CMD[@]}" >"$LOG_COMFY" 2>&1 &
  echo "[ComfyUI] Launched (PID=$!), waiting for HTTP 200..."

  READY=0
  for i in $(seq 1 90); do
    if curl -s -o /dev/null -w "%{http_code}" "http://127.0.0.1:$PORT/system_stats" | grep -q "^200$"; then
      echo "[ComfyUI] READY on 127.0.0.1:$PORT"
      READY=1
      break
    fi
    sleep 2
  done
  if [ "$READY" != "1" ]; then
    echo "[ComfyUI] Start timed out! Last 30 lines of $LOG_COMFY:"
    tail -n 30 "$LOG_COMFY" || true
    exit 1
  fi
fi

# Start tunnel (fixed domain from .tunnel.env if configured, else zero-config cloudflared quick tunnel)
PUBLIC_URL=""
if [ -n "${CLOUDFLARED_TUNNEL_TOKEN:-}" ]; then
  if ! pgrep -f "cloudflared.*run --token" >/dev/null 2>&1; then
    if ! command -v cloudflared >/dev/null 2>&1 && [ ! -x /tmp/cloudflared ]; then
      wget -q "https://github.com/cloudflare/cloudflared/releases/latest/download/cloudflared-linux-amd64" -O /tmp/cloudflared
      chmod +x /tmp/cloudflared
    fi
    CF_BIN=$(command -v cloudflared || echo /tmp/cloudflared)
    nohup "$CF_BIN" tunnel --no-autoupdate run --token "$CLOUDFLARED_TUNNEL_TOKEN" >"$LOG_TUNNEL" 2>&1 &
    echo "[Tunnel] Started Cloudflare Named Tunnel."
  fi
  PUBLIC_URL="${CLOUDFLARED_PUBLIC_URL:-}"
elif [ -n "${CPOLAR_AUTHTOKEN:-}" ] && [ -n "${CPOLAR_SUBDOMAIN:-}" ]; then
  if ! pgrep -f "cpolar http" >/dev/null 2>&1; then
    if ! command -v cpolar >/dev/null 2>&1; then
      curl -sL https://www.cpolar.com/static/downloads/install-release-cpolar.sh | sudo bash || true
    fi
    cpolar authtoken "$CPOLAR_AUTHTOKEN" >/dev/null 2>&1 || true
    nohup cpolar http -subdomain="$CPOLAR_SUBDOMAIN" "$PORT" >"$LOG_TUNNEL" 2>&1 &
    echo "[Tunnel] Started cpolar fixed subdomain: $CPOLAR_SUBDOMAIN"
  fi
  PUBLIC_URL="https://${CPOLAR_SUBDOMAIN}.cpolar.top"
elif [ -n "${NGROK_AUTHTOKEN:-}" ] && [ -n "${NGROK_DOMAIN:-}" ]; then
  if ! pgrep -f "ngrok http" >/dev/null 2>&1; then
    if ! command -v ngrok >/dev/null 2>&1 && [ ! -x /tmp/ngrok ]; then
      wget -qO /tmp/ngrok.tgz https://bin.equinox.io/c/bNyj1mQVY4c/ngrok-v3-stable-linux-amd64.tgz
      tar -xzf /tmp/ngrok.tgz -C /tmp && chmod +x /tmp/ngrok
    fi
    NG_BIN=$(command -v ngrok || echo /tmp/ngrok)
    "$NG_BIN" config add-authtoken "$NGROK_AUTHTOKEN" >/dev/null 2>&1 || true
    nohup "$NG_BIN" http --url="$NGROK_DOMAIN" "$PORT" >"$LOG_TUNNEL" 2>&1 &
    echo "[Tunnel] Started ngrok fixed domain: https://$NGROK_DOMAIN"
  fi
  PUBLIC_URL="https://$NGROK_DOMAIN"
else
  # Zero-config trycloudflare quick tunnel
  if ! pgrep -f "cloudflared.*--url http://127.0.0.1:$PORT" >/dev/null 2>&1; then
    if ! command -v cloudflared >/dev/null 2>&1 && [ ! -x /tmp/cloudflared ]; then
      echo "[Tunnel] Downloading cloudflared..."
      wget -q --show-progress "https://github.com/cloudflare/cloudflared/releases/latest/download/cloudflared-linux-amd64" -O /tmp/cloudflared
      chmod +x /tmp/cloudflared
    fi
    CF_BIN=$(command -v cloudflared || echo /tmp/cloudflared)
    : >"$LOG_TUNNEL"
    nohup "$CF_BIN" tunnel --no-autoupdate --url "http://127.0.0.1:$PORT" >"$LOG_TUNNEL" 2>&1 &
  fi
  for i in $(seq 1 30); do
    if [ -f "$LOG_TUNNEL" ]; then
      FOUND=$(grep -oE 'https://[a-zA-Z0-9-]+\.trycloudflare\.com' "$LOG_TUNNEL" | head -n1 || true)
      if [ -n "$FOUND" ]; then
        PUBLIC_URL="$FOUND"
        break
      fi
    fi
    sleep 1
  done
fi

echo ""
echo "=================================================================="
if [ -n "$PUBLIC_URL" ]; then
  printf '%s\n' "$PUBLIC_URL" > "$URL_FILE"
  echo "  [OK] Cloud Studio T4 ComfyUI + Tunnel 全部就绪！"
  echo "  公网地址 : $PUBLIC_URL"
  echo "  已记录至 : $URL_FILE"
else
  echo "  [WARN] ComfyUI 已就绪，但暂未解析到公网隧道 URL，请查看日志: tail -n 30 $LOG_TUNNEL"
fi
echo "=================================================================="
