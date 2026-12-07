# Nedjem (`نجم`) — Offline AI (1-Click Auto-Setup & Auto-Update)

Portable, 100% offline AI assistant powered by **Qwen3.5-0.8B** (`koboldcpp-oldpc.exe`) with real-time SSE streaming, 3 **MCP** servers, Colab fine-tuning workflow, and a dedicated **Terminal CLI** — tuned for modest Windows hardware (including non-AVX2 2C/4T CPUs and 8 GB RAM) with invisible background execution.

Official Repository: `https://github.com/omarpromax2020/AI`

---

## Ultra-Simple Folder Layout (`v1.0.1+`)

Only **two buttons** sit at the top of the folder:
- **`Nedjem.bat`** — Double-click to start Desktop mode:
  1. **Auto-installs on first click**: if the engine, model, `Node.js`, or MCP packages are missing, it asks which partition to use (`D:\` for heavy app/model ~1.5 GB, and `C:` for tiny fast settings `< 20 KB`), creates `workspace\`, and downloads everything with live `%` progress.
  2. **Auto-updates on launch**: checks GitHub silently before opening and applies new releases cleanly while preserving your `.gguf` models and `workspace\`.
  3. **Runs completely hidden**: zero visible `node.exe` or CMD windows (`BelowNormal` CPU priority + automatic RAM cleanup when the window closes or via **Quit**).
- **`Nedjem_Terminal.bat`** — Double-click for headless Terminal mode (auto-bootstraps and auto-updates if needed, starts the engine hidden, and opens `nedjem` CLI).

Everything internal stays neatly organized inside `app\`, `bridge\`, and `training\`.

---

## Fast-Settings Architecture (`C:` + `D:` Split)

To open quickly without filling `C:`:
- **Partition `C:` (`%LOCALAPPDATA%\Nedjem`)** holds **only `< 20 KB`** of lightweight JSON configuration (`settings.json` and `mcp_config.json`) so startup reads stay fast.
- **Partition `D:` (e.g., `D:\Nedjem`)** holds all heavy files (`koboldcpp-oldpc.exe`, `*.gguf`, `runtime\node\`, `bridge\node_modules\`, `workspace\`, and `tmp\`).

---

## Requirements & Prerequisites (IMPORTANT / مهم قبل التشغيل)

Clicking **`Nedjem.bat`** (or **`Nedjem_Terminal.bat`**) downloads portable `Node.js`, MCP packages, `koboldcpp-oldpc.exe`, and the model automatically on first run. If you clone the raw source code without running a launch script, ensure:
1. **Node.js (v20+ LTS, Windows x64)** (portable `runtime\node\` or system `node` + `npm install` in `bridge\`).
2. **Windows 10 / 11 (64-bit)** with **PowerShell 5.1+**.
3. **8 GB RAM** minimum recommended (`BelowNormal` priority & conservative threads auto-configured for <= 4 logical cores / <= 9 GB RAM).
4. **~1.5 GB free space** on your chosen app partition (`D:\`, `E:\`, etc.) and `< 20 KB` on `C:` for fast settings.
5. **Edge or Brave Browser** (Desktop mode only; not needed for `Nedjem_Terminal.bat`).
6. **Visual C++ Redistributable (x64)** if missing on minimal Windows.

### الخلاصة بالعربية
- افتح **`Nedjem.bat`** للواجهة الرسومية أو **`Nedjem_Terminal.bat`** للتيرمنال: في أول ضغطة يحمّل البرنامج المحرك والموديل و`Node.js` وحزم الـ **MCP** تلقائياً بعد سؤالك عن البارتشن، ويضع ملفات الإعدادات الخفيفة جداً (`< 20 KB`) على `C:` لسرعة الفتح بينما يضع كل الملفات الثقيلة في `D:\Nedjem`.
- عند كل تشغيل يفحص التحديثات تلقائياً من GitHub، ويعمل في الخفاء بدون نوافذ ظاهرة مع تحرير الرام تلقائياً بمجرد إغلاق النافذة.
- ملف التدريب موجود في `training\Colab_Train_PeakIQ_Qwen3.5_0.8B.ipynb` مع مراقب التبديل التلقائي `app\Watch_Trained_Model.bat`.
