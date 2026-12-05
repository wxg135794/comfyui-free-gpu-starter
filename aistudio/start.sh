#!/usr/bin/env bash
# 百度飞桨 AI Studio V100：启动 ComfyUI（幂等，可重复执行）
# 用法：bash aistudio/start.sh
set -euo pipefail

COMFY_DIR="${COMFY_DIR:-/home/aistudio/work/ComfyUI}"
PORT="${COMFY_PORT:-8188}"
LOG_FILE="${LOG_FILE:-/tmp/comfyui_8188.log}"

if [ ! -f "$COMFY_DIR/main.py" ]; then
  echo "[ERROR] 未找到 ComfyUI：$COMFY_DIR"
  echo "        请先运行：bash aistudio/setup.sh"
  exit 1
fi

pkill -f "ComfyUI/main.py" || true
sleep 1

cd "$COMFY_DIR"
# V100 32GB (Volta SM 7.0): 强制原生 FP16 吃满 Tensor Core + --fp32-vae 防止 SDXL VAE 出黑图/NaN
nohup python3 main.py --listen 0.0.0.0 --port "$PORT" --force-fp16 --fp32-vae > "$LOG_FILE" 2>&1 &
echo "ComfyUI starting in background (PID=$!, log=$LOG_FILE)..."

for i in $(seq 1 60); do
  if curl -s -o /dev/null -w "%{http_code}" "http://127.0.0.1:$PORT/system_stats" | grep -q "^200$"; then
    echo "[READY] ComfyUI is listening on http://127.0.0.1:$PORT !"
    exit 0
  fi
  sleep 2
done

echo "[WARN] ComfyUI 未在 120s 内就绪，最近日志："
tail -n 40 "$LOG_FILE" || true
exit 1
