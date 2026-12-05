#!/usr/bin/env bash
# 腾讯云 Cloud Studio GPU 工作空间（T4 16GB）安装脚本
# 用法：bash cloudstudio/setup.sh
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_DIR="$(cd "$SCRIPT_DIR/.." && pwd)"

# 自动探测持久化工作目录（优先 /workspace，否则 $HOME/workspace）
if [ -d "/workspace" ] && [ -w "/workspace" ]; then
  DEFAULT_BASE="/workspace"
else
  DEFAULT_BASE="$HOME/workspace"
fi

BASE_DIR="${BASE_DIR:-$DEFAULT_BASE}"
COMFY_DIR="${COMFY_DIR:-$BASE_DIR/ComfyUI}"
PIP_INDEX="${PIP_INDEX:-https://pypi.tuna.tsinghua.edu.cn/simple}"
HF_MIRROR="${HF_MIRROR:-https://hf-mirror.com}"
PY_BIN="${PY_BIN:-$(command -v python3 || command -v python)}"

# 模型开关（T4 16GB 默认装 NoobAI-XL V-Pred 1.0 + WAI v14 + 5 枚实测 LoRA，按需可开 Hassaku）
INSTALL_NOOB="${INSTALL_NOOB:-1}"
INSTALL_WAI="${INSTALL_WAI:-1}"
INSTALL_HASSAKU="${INSTALL_HASSAKU:-0}"
FORCE_PIP="${FORCE_PIP:-0}"

echo "=================================================================="
echo "  Tencent Cloud Studio T4 - ComfyUI setup"
echo "  Base Dir : $BASE_DIR"
echo "  ComfyDir : $COMFY_DIR"
echo "=================================================================="

# 1. GPU & Disk check
nvidia-smi --query-gpu=name,memory.total,compute_cap --format=csv,noheader || {
  echo "[ERROR] 未检测到 GPU，请确认当前已切换并运行在 Cloud Studio GPU 实例上！"
  exit 1
}
df -h "$BASE_DIR" /tmp || true
mkdir -p "$BASE_DIR"

# 2. Check PyTorch CUDA + cuBLAS (install only if missing)
NEED_TORCH=0
"$PY_BIN" - <<'PY' || NEED_TORCH=1
import torch
assert torch.cuda.is_available(), "CUDA not available"
a = torch.randn(16, 16, device="cuda")
_ = (a @ a).sum().item()
print(f"[OK] PyTorch + cuBLAS ready: {torch.__version__} | CUDA {torch.version.cuda} | GPU: {torch.cuda.get_device_name(0)}")
PY

if [ "$NEED_TORCH" = "1" ]; then
  echo "[Install] Installing PyTorch CUDA (cu121) for T4 ..."
  "$PY_BIN" -m pip install -q --upgrade pip -i "$PIP_INDEX" || true
  "$PY_BIN" -m pip install torch torchvision torchaudio --index-url https://download.pytorch.org/whl/cu121
fi

# 3. Clone ComfyUI if missing & ensure core requirements
if [ ! -f "$COMFY_DIR/main.py" ]; then
  echo "[Clone] ComfyUI -> $COMFY_DIR"
  git clone --depth 1 https://github.com/comfyanonymous/ComfyUI.git "$COMFY_DIR" \
    || git clone --depth 1 https://gh-proxy.com/https://github.com/comfyanonymous/ComfyUI.git "$COMFY_DIR"
else
  echo "[Skip] ComfyUI already exists at $COMFY_DIR"
fi

if [ "$FORCE_PIP" = "1" ] || ! "$PY_BIN" -c "import aiohttp, safetensors, yaml, PIL" >/dev/null 2>&1; then
  echo "[Pip] Installing missing ComfyUI requirements..."
  grep -viE '^\s*(torch|torchvision|torchaudio|xformers)([<>=!~ ]|$)' "$COMFY_DIR/requirements.txt" > /tmp/cs_req_filtered.txt
  "$PY_BIN" -m pip install -q -r /tmp/cs_req_filtered.txt -i "$PIP_INDEX"
else
  echo "[Skip] Core ComfyUI Python packages already importable."
fi

# 4. Resumable HF-Mirror model & LoRA downloads
download_file() {
  local url="$1"
  local dest_dir="$2"
  local filename="$3"
  local min_bytes="$4"
  local dest="$dest_dir/$filename"
  mkdir -p "$dest_dir"

  if [ -f "$dest" ] && [ "$(stat -c%s "$dest")" -gt "$min_bytes" ]; then
    echo "[Skip] Already present: $dest"
    return
  fi
  echo "[Download] $filename <- $url"
  if command -v aria2c >/dev/null 2>&1; then
    aria2c -c -x 16 -s 16 -k 1M --console-log-level=warn --summary-interval=15 -d "$dest_dir" -o "$filename" "$url"
  elif command -v wget >/dev/null 2>&1; then
    wget -c --show-progress -O "$dest" "$url"
  else
    curl -L -C - -o "$dest" "$url"
  fi
}

if [ "$INSTALL_NOOB" = "1" ]; then
  download_file "$HF_MIRROR/Laxhar/noobai-XL-Vpred-1.0/resolve/main/NoobAI-XL-Vpred-v1.0.safetensors" \
    "$COMFY_DIR/models/checkpoints" "noobaiXLNAIXL_vPred10Version.safetensors" 5000000000
fi
if [ "$INSTALL_WAI" = "1" ]; then
  download_file "$HF_MIRROR/Ine007/waiNSFWIllustrious_v140/resolve/main/waiNSFWIllustrious_v140.safetensors" \
    "$COMFY_DIR/models/checkpoints" "waiNSFWIllustrious_v140.safetensors" 5000000000
fi
if [ "$INSTALL_HASSAKU" = "1" ]; then
  download_file "$HF_MIRROR/misri/hassakuXLIllustrious_v30/resolve/main/hassakuXLIllustrious_v30.safetensors" \
    "$COMFY_DIR/models/checkpoints" "hassakuXLIllustrious_v30.safetensors" 5000000000
fi

# Verified Speed + Detail + Style Illustrious/SDXL LoRAs
download_file "$HF_MIRROR/tianweiy/DMD2/resolve/main/dmd2_sdxl_4step_lora_fp16.safetensors" \
  "$COMFY_DIR/models/loras/sdxl" "dmd2_sdxl_4step_lora_fp16.safetensors" 100000000
download_file "$HF_MIRROR/nyaa314/lora/resolve/main/illustrious/DetailerILv2-Jeddtl02.safetensors" \
  "$COMFY_DIR/models/loras/sdxl" "DetailerILv2-Jeddtl02.safetensors" 1000000
download_file "$HF_MIRROR/nyaa314/lora/resolve/main/illustrious/Add_Details_v1.2.safetensors" \
  "$COMFY_DIR/models/loras/sdxl" "Add_Details_v1.2.safetensors" 1000000
download_file "$HF_MIRROR/75dhsx/cbuyb404/resolve/main/Watercolor%20Anime%20%5BLoRA%5D%20-%20Illustrious-XL%20v0.1.safetensors" \
  "$COMFY_DIR/models/loras/sdxl" "Watercolor_Anime_Illustrious_v01.safetensors" 10000000
download_file "$HF_MIRROR/75dhsx/cbuyb404/resolve/main/Summer%20Days%20%5BLoRA%5D%20-%20Illustrious-XL%20v0.1.safetensors" \
  "$COMFY_DIR/models/loras/sdxl" "Summer_Days_Illustrious_v01.safetensors" 10000000

# 5. Create .tunnel.env template (optional fixed domain; zero-config trycloudflare runs by default)
TUNNEL_ENV="$BASE_DIR/.tunnel.env"
if [ ! -f "$TUNNEL_ENV" ]; then
  cp "$REPO_DIR/.tunnel.env.example" "$TUNNEL_ENV"
  chmod 600 "$TUNNEL_ENV"
  echo "[Init] Created $TUNNEL_ENV (optional fixed-domain tunnel config)"
fi

echo ""
echo "=================================================================="
echo "  安装完成！启动命令：bash cloudstudio/start.sh"
echo "  或直接运行完整引导：bash cloudstudio/bootstrap.sh"
echo "=================================================================="
