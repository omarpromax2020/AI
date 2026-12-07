# Nedjem (`نجم`) — Native Desktop & Terminal Offline AI

True native Windows desktop app (**`Nedjem.exe`** via WebView2) powered by **Qwen3.5-0.8B** (`koboldcpp-oldpc.exe`) with real-time SSE streaming, **Smart Auto-MCP** (3 servers: `filesystem`, `sequential-thinking`, `memory`), Colab fine-tuning workflow, and a headless Terminal CLI.

Official Repository: `https://github.com/omarpromax2020/AI`

---

## 1-Click Experience (`v1.0.2+`)

1. Download **`Nedjem-v1.0.2.zip`** (or **`Nedjem-Terminal-v1.0.2.zip`**) from [Releases](https://github.com/omarpromax2020/AI/releases/latest) and extract into `D:\Nedjem`.
2. Double-click **`Nedjem.exe`** (no browser tabs, no URL bar, no terminal prompts):
   - Opens a real dark Windows application window immediately.
   - **Auto-installs in 1 click** on first run with a visual in-app progress bar (`koboldcpp-oldpc.exe`, `Huihui-Qwen3.5-0.8B-abliterated.Q4_K_M.gguf`, portable `Node.js` LTS, MCP packages).
   - **Auto-updates silently** on launch from GitHub while preserving models and `workspace\`.
   - Runs background processes completely hidden (`WIN_HANDLE=0`, `BelowNormal` priority) and frees all RAM automatically when you close the window (`X`) or click **Quit**.
3. For Terminal mode only, run **`Nedjem_Terminal.bat`** (or `nedjem` in PowerShell).

---

## Fast-Settings Architecture (`C:` + `D:` Split)

- **`C:` (`%LOCALAPPDATA%\Nedjem`)** stores `< 20 KB` of tiny JSON configuration (`settings.json` & `mcp_config.json`) so startup is instant.
- **`D:\Nedjem`** stores all heavy data (`koboldcpp-oldpc.exe`, `*.gguf`, `runtime\node\`, `bridge\node_modules\`, `workspace\`, `tmp\`).

## Requirements

- Windows 10 / 11 (64-bit) with Microsoft Edge WebView2 Runtime (built into modern Windows).
- **8 GB RAM** minimum (`BelowNormal` priority & low-spec CPU flags auto-configured).
- **Node.js (v20+ LTS)** — downloaded automatically into `runtime\node\` on first click of `Nedjem.exe` / `Nedjem_Terminal.bat` (or install manually + `npm install` inside `bridge\` if running raw source).
- **~1.5 GB free space** on drive `D:\`.
