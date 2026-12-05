# ComfyUI 免费云算力一键部署（腾讯 Cloud Studio / 百度飞桨 AI Studio）

把 ComfyUI + 二次元 SDXL 主力底模打包成「导入即用」的仓库：

- **腾讯 Cloud Studio**：从 Git 仓库导入 → 打开工作空间 → 自动安装并启动（GPU T4 16GB）
- **百度飞桨 AI Studio**：V100 32GB（兼容 16GB）环境内两条命令完成安装与启动

仓库只包含安装/启动脚本，不包含模型权重。模型通过 hf-mirror 下载，请遵守各模型自己的许可协议。

## 目录结构

```
.
├── .vscode/
│   ├── tasks.json              # Cloud Studio 打开工作区时自动执行 bootstrap
│   └── preview.yml             # 声明 8188 端口预览
├── .tunnel.env.example         # 可选固定域名隧道配置模板
├── cloudstudio/
│   ├── bootstrap.sh            # 入口：缺 ComfyUI 先安装，然后启动（幂等 + flock 防并发）
│   ├── setup.sh                # 安装 PyTorch/ComfyUI/依赖/底模/LoRA
│   └── start.sh                # T4 安全参数启动 + 自动公网隧道
└── aistudio/
    ├── setup.sh                # V100 环境安装脚本
    └── start.sh                # V100 安全参数启动
```

## 一、腾讯 Cloud Studio

### 1. 导入仓库

把本仓库推到 GitHub / Gitee / CNB 后，在 [Cloud Studio](https://ide.cloud.tencent.com/)：

**创建应用 → 从 Git 仓库导入** → 粘贴仓库地址 → 算力选 **GPU T4** → 布局选 **VS Code**。

### 2. 自动安装

打开工作空间后：

- `.vscode/tasks.json` 会自动执行 `cloudstudio/bootstrap.sh`
- 首次运行会检查 PyTorch，安装 ComfyUI 与依赖，并下载约 19GB 底模 + 5 个 LoRA（支持断点续传）
- 若弹出「是否允许自动任务」，选择允许；未触发则手动执行：

```bash
bash cloudstudio/bootstrap.sh
```

### 3. 访问

- **本地预览**：端口 `8188`（`preview.yml` 已声明，Cloud Studio 端口面板可直接打开）
- **公网隧道**：默认自动启动免配置的 cloudflared `trycloudflare` 临时隧道，地址会打印在终端并写入 `/workspace/cloudstudio_url.txt`
- **固定域名**：把 `.tunnel.env.example` 复制为 `/workspace/.tunnel.env` 并填写，优先级为 Cloudflare Named Tunnel → cpolar → ngrok

```bash
# 本地 Windows 端（本工作区的 cloudstudio_ctl.py）
python cloudstudio_ctl.py set-url "https://xxxx.trycloudflare.com"
```

### 模型开关

```bash
# 默认：NoobAI-XL V-Pred + WAI v14；Hassaku 默认不装
INSTALL_NOOB=0 INSTALL_WAI=1 INSTALL_HASSAKU=1 bash cloudstudio/setup.sh
```

## 二、百度飞桨 AI Studio

在 AI Studio 启动 **V100 32GB**（或 16GB）GPU 环境后：

```bash
git clone <repo-url> ~/work/comfyui-starter
bash ~/work/comfyui-starter/aistudio/setup.sh
bash ~/work/comfyui-starter/aistudio/start.sh
```

- 默认安装三款底模：NoobAI-XL V-Pred 1.0、WAI-illustrious v14.0、Hassaku XL v3.0
- 模型默认放 `~/work/models`（持久化，重启不用重下）；想省持久空间、接受重启重下：

```bash
MODEL_STORE=/tmp/comfy_models bash aistudio/setup.sh
```

- 若平台未直接开放 8188 访问，可在环境内自行用 cloudflared / ngrok 映射；仓库不内置任何账号凭据

## 三、启动参数说明

| 参数 | 作用 |
| --- | --- |
| `--force-fp16` | T4 / V100 使用原生 FP16，吃满 Tensor Core |
| `--fp32-vae` | 避免 SDXL VAE 出黑图 / NaN |
| `--disable-cuda-malloc` | T4 偶发 cuBLAS 崩溃规避（仅 Cloud Studio） |
| `--disable-dynamic-vram` | ComfyUI 支持时自动追加，降低显存抖动 |

V-Pred 与 Eps 区分：NoobAI-XL V-Pred 工作流需要
`ModelSamplingDiscrete(v_prediction, zsnr=True)`；WAI / Hassaku 是 Eps 模型，不要加。

## 四、常用环境变量

| 变量 | 默认值 | 说明 |
| --- | --- | --- |
| `BASE_DIR` | `/workspace`（Cloud Studio） | ComfyUI 安装根目录 |
| `COMFY_DIR` | `$BASE_DIR/ComfyUI` | ComfyUI 路径 |
| `COMFY_PORT` | `8188` | 服务端口 |
| `INSTALL_NOOB` / `INSTALL_WAI` / `INSTALL_HASSAKU` | Cloud Studio `1/1/0`，AI Studio `1/1/1` | 底模开关 |
| `HF_MIRROR` | `https://hf-mirror.com` | 模型下载源 |
| `PIP_INDEX` | 清华源 | pip 镜像 |
| `MODEL_STORE` | `~/work/models`（AI Studio） | 大模型存放目录（可改 `/tmp/comfy_models`） |

## 五、常见问题

- **提示未检测到 GPU**：确认工作空间已切换到 GPU 规格（Cloud Studio 需 T4；AI Studio 需启动 GPU 环境）
- **8188 无预览**：看终端是否已打印 `READY`；Cloud Studio 在「端口」面板手动开放 8188
- **磁盘不足**：Cloud Studio 工作区通常 50GB 起；清理 `/tmp` 与旧 checkpoint，或关闭不需要的底模开关
- **LoRA 放哪**：Cloud Studio 在 `$COMFY_DIR/models/loras/sdxl/`；AI Studio 同名目录是指向 `~/work/loras/sdxl` 的软链接
- **不要提交凭据**：`.tunnel.env`、`cloudstudio_url.txt` 已在 `.gitignore` 中
