#!/usr/bin/env bash
# 百度飞桨 AI Studio V100 32GB（兼容 16GB）安装脚本
# 一键部署 ComfyUI + 三大二次元 FP16 主力底模：
#   1) NoobAI-XL V-Pred 1.0          (V-Pred, 需 --vpred)
#   2) WAI-NSFW-illustrious v14.0    (Eps, 勿加 --vpred)
#   3) Hassaku XL (Illustrious) v3.0 (Eps, 勿加 --vpred)
#
# 用法：
#   默认全装三款（模型存持久目录 ~/work/models，重启不用重下）：
#     bash aistudio/setup.sh
#   按需单选或跳过某款：
#     INSTALL_NOOB=1 INSTALL_WAI=1 INSTALL_HASSAKU=1 bash aistudio/setup.sh
#   想省持久空间、接受重启重下：
#     MODEL_STORE=/tmp/comfy_models bash aistudio/setup.sh
set -euo pipefail

WORK_ROOT="${WORK_ROOT:-/home/aistudio/work}"
COMFY_DIR="${COMFY_DIR:-$WORK_ROOT/ComfyUI}"
# 三款底模约 19.5GB，默认放持久目录 ~/work/models（100G 空间足够，重启不用重下）
MODEL_STORE="${MODEL_STORE:-$WORK_ROOT/models}"
PIP_INDEX="${PIP_INDEX:-https://pypi.tuna.tsinghua.edu.cn/simple}"
HF_MIRROR="${HF_MIRROR:-https://hf-mirror.com}"

INSTALL_NOOB="${INSTALL_NOOB:-1}"
INSTALL_WAI="${INSTALL_WAI:-1}"
INSTALL_HASSAKU="${INSTALL_HASSAKU:-1}"

echo "=================================================================="
echo "  Baidu AI Studio V100 - ComfyUI + NoobAI-XL / WAI / Hassaku XL"
echo "=================================================================="

# 1. Hardware & Disk Check
nvidia-smi --query-gpu=name,memory.total,compute_cap --format=csv,noheader || {
  echo "[ERROR] 未检测到 GPU，请确认已在飞桨启动 V100 GPU 环境！"
  exit 1
}
echo "--- Disk Space ---"
df -h "$WORK_ROOT" /tmp || true
mkdir -p "$WORK_ROOT" "$MODEL_STORE/checkpoints" "$WORK_ROOT/loras/sdxl"

# 2. Check / Install PyTorch with CUDA (AI Studio 默认镜像常只装 PaddlePaddle)
NEED_TORCH=0
python3 - <<'PY' || NEED_TORCH=1
import torch
assert torch.cuda.is_available(), "CUDA not available in current torch"
print(f"[OK] PyTorch ready: {torch.__version__} | CUDA {torch.version.cuda} | GPU: {torch.cuda.get_device_name(0)}")
PY

if [ "$NEED_TORCH" = "1" ]; then
  echo "[Install] 当前环境缺少可用 PyTorch CUDA，正在为 V100 (SM 7.0) 安装 PyTorch cu121 ..."
  pip install -q --upgrade pip -i "$PIP_INDEX" || true
  pip install torch torchvision torchaudio --index-url https://download.pytorch.org/whl/cu121
fi

# 3. Clone ComfyUI into /home/aistudio/work/ComfyUI
if [ ! -d "$COMFY_DIR/.git" ]; then
  echo "[Clone] Installing ComfyUI -> $COMFY_DIR"
  git clone --depth 1 https://github.com/comfyanonymous/ComfyUI.git "$COMFY_DIR" \
    || git clone --depth 1 https://gh-proxy.com/https://github.com/comfyanonymous/ComfyUI.git "$COMFY_DIR"
else
  echo "[Skip] ComfyUI already exists at $COMFY_DIR"
fi

echo "[Pip] Installing ComfyUI requirements (preserving PyTorch)..."
grep -viE '^\s*(torch|torchvision|torchaudio|xformers)([<>=!~ ]|$)' "$COMFY_DIR/requirements.txt" > /tmp/comfy_req_filtered.txt
pip install -q -r /tmp/comfy_req_filtered.txt -i "$PIP_INDEX"

# Link persistent SDXL LoRA folder & high-speed checkpoint store
mkdir -p "$COMFY_DIR/models/checkpoints" "$COMFY_DIR/models/loras"
if [ ! -e "$COMFY_DIR/models/loras/sdxl" ]; then
  ln -s "$WORK_ROOT/loras/sdxl" "$COMFY_DIR/models/loras/sdxl"
fi

# 4. Resumable HF-Mirror Downloader
download_ckpt() {
  local url="$1"
  local filename="$2"
  local dest="$MODEL_STORE/checkpoints/$filename"
  local link="$COMFY_DIR/models/checkpoints/$filename"

  if [ -f "$dest" ] && [ "$(stat -c%s "$dest")" -gt 5000000000 ]; then
    echo "[Skip] Already present: $dest"
  else
    echo "[Download] $filename <- $url"
    if command -v aria2c >/dev/null 2>&1; then
      aria2c -c -x 16 -s 16 -k 1M --console-log-level=warn --summary-interval=15 -d "$MODEL_STORE/checkpoints" -o "$filename" "$url"
    elif command -v wget >/dev/null 2>&1; then
      wget -c --show-progress -O "$dest" "$url"
    else
      curl -L -C - -o "$dest" "$url"
    fi
  fi

  if [ ! -e "$link" ]; then
    ln -s "$dest" "$link"
  fi
}

if [ "$INSTALL_NOOB" = "1" ]; then
  download_ckpt \
    "$HF_MIRROR/Laxhar/noobai-XL-Vpred-1.0/resolve/main/NoobAI-XL-Vpred-v1.0.safetensors" \
    "noobaiXLNAIXL_vPred10Version.safetensors"
fi

if [ "$INSTALL_WAI" = "1" ]; then
  download_ckpt \
    "$HF_MIRROR/Ine007/waiNSFWIllustrious_v140/resolve/main/waiNSFWIllustrious_v140.safetensors" \
    "waiNSFWIllustrious_v140.safetensors"
fi

if [ "$INSTALL_HASSAKU" = "1" ]; then
  download_ckpt \
    "$HF_MIRROR/misri/hassakuXLIllustrious_v30/resolve/main/hassakuXLIllustrious_v30.safetensors" \
    "hassakuXLIllustrious_v30.safetensors"
fi

echo ""
echo "=================================================================="
echo "  部署完成！已就绪模型（$COMFY_DIR/models/checkpoints）："
ls -lh "$COMFY_DIR/models/checkpoints"
echo ""
echo "  模型目录: $MODEL_STORE"
echo ""
echo "  启动 ComfyUI:  bash aistudio/start.sh"
echo ""
echo "  提示：NoobAI-XL 是 V-Pred 模型，工作流需加 ModelSamplingDiscrete(v_prediction, zsnr=True)；"
echo "        WAI / Hassaku 是 Eps 模型，不要加。"
echo "=================================================================="
