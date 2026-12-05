#!/usr/bin/env bash
# Cloud Studio 打开工作区后的统一入口：缺 ComfyUI 先安装，然后启动（幂等）
# 用法：bash cloudstudio/bootstrap.sh
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

# tasks.json 与 preview.yml 可能同时触发，用 flock 串行化，避免并发装依赖/重复启动
if command -v flock >/dev/null 2>&1; then
  exec 9>/tmp/cs_comfyui_bootstrap.lock
  flock 9
fi

if [ -d "/workspace" ] && [ -w "/workspace" ]; then
  DEFAULT_BASE="/workspace"
else
  DEFAULT_BASE="$HOME/workspace"
fi
BASE_DIR="${BASE_DIR:-$DEFAULT_BASE}"
COMFY_DIR="${COMFY_DIR:-$BASE_DIR/ComfyUI}"

if [ ! -f "$COMFY_DIR/main.py" ]; then
  echo "[Bootstrap] ComfyUI not found at $COMFY_DIR, running setup..."
  bash "$SCRIPT_DIR/setup.sh"
else
  echo "[Bootstrap] ComfyUI already installed at $COMFY_DIR, skipping setup."
fi

bash "$SCRIPT_DIR/start.sh"
