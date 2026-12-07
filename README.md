# Nedjem (`نجم`) — Offline Desktop & Terminal AI Suite

Portable, 100% offline AI assistant powered by **Qwen3.5-0.8B** (`koboldcpp-oldpc.exe`) with real-time SSE streaming, 3 connected **MCP** servers, **Colab fine-tuning workflow**, and a dedicated **Terminal CLI** — tuned for modest Windows hardware (including non-AVX2 2C/4T CPUs and 8 GB RAM) with invisible background execution.

Official Repository: `https://github.com/omarpromax2020/AI`

---

## Requirements & Prerequisites (IMPORTANT / مهم قبل التشغيل)

If you run from the **Release Installer** (`Install_Nedjem.bat` / `Install_Nedjem_Terminal.bat`), portable **Node.js**, MCP packages, `koboldcpp-oldpc.exe`, and the `.gguf` model are downloaded automatically inside your chosen folder.  
If you clone the **source code directly** without running the installer, you MUST install/provide:

1. **Node.js (v20+ LTS, Windows x64)**:
   - Either let `Install_Nedjem.bat` download portable `runtime\node\`, **or** install [Node.js LTS](https://nodejs.org/) and run `npm install` inside `bridge\`.
   - Required by both `bridge\server.mjs` (HTTP/SSE/MCP bridge) and `@modelcontextprotocol/*` servers.
2. **Operating System**: Windows 10 / 11 (64-bit) with **PowerShell 5.1+**.
3. **Hardware**:
   - **8 GB RAM** minimum recommended (`Start_Nedjem_Silent.ps1` detects <= 9 GB RAM or <= 4 threads and configures conservative CPU flags `--threads 2 --blasthreads 4 --blasbatchsize 256 --flashattention --quantkv 1` plus `BelowNormal` priority so your desktop stays responsive).
   - No GPU or AVX2 required (`--noavx2 --usecpu --gpulayers 0` works on older CPUs like Intel Core i5-2430M).
4. **Disk Space**: **~1.5 GB free space** on your chosen partition (`D:\`, `E:\`, `F:\`, etc.) to hold the AI engine (`~485 MB`), `Qwen3.5-0.8B` GGUF (`~503 MB`), portable Node.js (`~107 MB`), and `workspace`.
5. **Browser (Desktop Edition only)**: Microsoft Edge or Brave Browser for the frameless `--app` window (not required for the Terminal Edition).
6. **Visual C++ Redistributable (x64)**: Standard Windows runtime needed by `koboldcpp-oldpc.exe` if missing on a minimal Windows install.
7. **Git (Optional / Maintainers)**: Needed only for `Publish_Update.ps1` or working with local repositories inside `workspace\repos`.

### المتطلبات الأساسية (بالعربية)

- **Node.js (إصدار 20 LTS فأحدث)**: أساسي لتشغيل الخادم (`bridge\server.mjs`) وسيرفرات **MCP**. برنامج التثبيت `Install_Nedjem.bat` يحمّله تلقائياً كنسخة محمولة داخل `runtime\node\`, أما لو نزّلت الكود المصدري يدوياً فيجب تثبيت Node.js وتشغيل `npm install` داخل مجلد `bridge`.
- **نظام التشغيل والعتاد**: ويندوز 10/11 (64-bit) بذاكرة **8 جيجا رام** على الأقل (البرنامج يضبط نفسه تلقائياً للأجهزة المتوسطة والقديمة مثل Core i5-2430M بدون AVX2، مع أولوية `BelowNormal` حتى لا يستهلك موارد جهازك).
- **المساحة المطلوبة**: حوالي **1.5 جيجابايت** فارغة على البارتشن الذي تختاره (`D:` أو `E:` أو غيره).
- **المتصفح**: Edge أو Brave (لواجهة سطح المكتب فقط؛ نسخة التيرمنال تعمل بدون متصفح).

---

## Available Release Packages (`https://github.com/omarpromax2020/AI/releases`)

1. **`Nedjem-vX.Y.Z.zip` — Complete Desktop + Terminal + MCP + Training**
   - Invisible background engine (`Launch_Nedjem.vbs` / `Nedjem.lnk` — **zero** visible `node.exe` or CMD taskbar windows).
   - Interactive installer (`Install_Nedjem.bat`) that asks which **partition** and **folder** you prefer and creates `<Drive>:\<Folder>\workspace` automatically.
   - Automatic **RAM & `_MEI*` cleanup** when you close the app window or click **Quit** inside the UI.
   - All 3 **MCP servers** (`filesystem`, `sequential-thinking`, `memory`) wired automatically.
   - **Training Suite** (`Colab_Train_PeakIQ_Qwen3.5_0.8B.ipynb` + `Watch_Trained_Model.bat`).
   - **Terminal CLI** (`nedjem.cmd` / `Start_Nedjem_Terminal.bat`).

2. **`Nedjem-Terminal-vX.Y.Z.zip` — Dedicated Terminal Edition**
   - Headless AI engine + MCP + Training + Terminal CLI (`Install_Nedjem_Terminal.bat`, `Start_Nedjem_Terminal.bat`, `nedjem.cmd`) with **zero** browser UI.

---

## Installation & Usage

### First-Time Install
1. Download **`Nedjem-v1.0.0.zip`** (or **`Nedjem-Terminal-v1.0.0.zip`**) from [Releases](https://github.com/omarpromax2020/AI/releases/latest) and extract it.
2. Run **`Install_Nedjem.bat`** (or **`Install_Nedjem_Terminal.bat`** for Terminal Edition).
3. When prompted:
   - Pick the **partition** (e.g., `D` or `E`).
   - Pick the **folder name** (default `Nedjem` — your `workspace` folder is created inside `<Drive>:\<Folder>\workspace`).
4. The installer downloads any missing binaries (`koboldcpp-oldpc.exe`, `Huihui-Qwen3.5-0.8B-abliterated.Q4_K_M.gguf`, portable Node.js LTS, MCP dependencies), sets up `Nedjem.lnk` on Desktop + `nedjem` in PowerShell, and starts cleanly.

### Daily Use
- **Desktop Window (Silent Mode)**: Double-click **`Nedjem`** on Desktop (`Launch_Nedjem.vbs`). Engine and Node.js bridge run completely hidden in the background. Closing the app window (or clicking **Quit**) automatically shuts down background processes and frees RAM.
- **Terminal Mode**: Run `nedjem` in PowerShell (or double-click **`Start_Nedjem_Terminal.bat`**). Supports English-only technical answers, `<READ>`/`<WRITE>`/`<RUN>` with explicit confirmation, `.bak` backups, and `--self-test-guard`.
- **Fine-Tuning**: Open `Colab_Train_PeakIQ_Qwen3.5_0.8B.ipynb` in Google Colab, run training, and launch `Watch_Trained_Model.bat` to auto-swap `qwen3.5-0.8b-peakiq-Q4_K_M.gguf`.
- **Self-Update**: Click **Check updates** in the UI or run `Update_Nedjem.bat` (preserves `.gguf` models, `koboldcpp-oldpc.exe`, `runtime\`, and `workspace\`).

---

## Security & Partition Sandbox

- If installed on any non-system partition (e.g., `D:\`, `E:\`), Host Protection locks workspace switching, MCP file tools, and CLI commands strictly to that partition (`C:\`, UNC network paths, and `..` traversal are rejected).
- If installed on `C:\`, Host Protection locks file/tool access strictly inside `<InstallDir>\workspace\`.
- OpenAI API base: `http://127.0.0.1:5050/v1` (`qwen3.5-0.8b-local`)
- Anthropic API base: `http://127.0.0.1:5050`

## Publishing Updates (Maintainers)

```powershell
powershell -ExecutionPolicy Bypass -File .\Publish_Update.ps1 -Version 1.0.1 -Notes "Release notes"
```

Add `-IncludeFullOffline` to also generate an all-in-one zero-internet bundle (`Nedjem-v1.0.1-Full-Offline.zip`).
