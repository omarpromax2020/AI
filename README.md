# Nedjem (`نجم`) — Offline AI, MCP, Training & Terminal Suite

Portable local AI workspace powered by **Qwen3.5-0.8B** (`koboldcpp-oldpc.exe`) with real-time SSE streaming, 3 connected MCP servers, Colab fine-tuning workflow, and a dedicated English-only Terminal CLI.

المستودع الرسمي: `https://github.com/omarpromax2020/AI`

---

## Included in Releases (`https://github.com/omarpromax2020/AI/releases`)

1. **`Nedjem-vX.Y.Z.zip` (Complete Desktop + Terminal + MCP + Training)**
   - Browserless app window (`Start_Nedjem.bat` / `Nedjem.lnk`) + **Terminal CLI** (`nedjem.cmd` / `Start_Nedjem_Terminal.bat`).
   - Automatic **MCP** setup (`filesystem`, `sequential-thinking`, `memory`) with Drive `D:\` host protection and 6-tool compact mode.
   - **Training Suite**: `Colab_Train_PeakIQ_Qwen3.5_0.8B.ipynb` + portable `Watch_Trained_Model.bat` (`Auto_Swap_Trained_Model.ps1`) to swap in `qwen3.5-0.8b-peakiq-Q4_K_M.gguf` automatically.
   - 1-click installer (`Install_Nedjem.bat`) and in-app / CLI safe updater (`Update_Nedjem.bat`).

2. **`Nedjem-Terminal-vX.Y.Z.zip` (Dedicated Terminal Edition)**
   - Headless AI engine + MCP + Training + Terminal CLI (`nedjem.cmd`, `Start_Nedjem_Terminal.bat`, `Install_Nedjem_Terminal.bat`) with zero browser UI.

---

## Quick Start (English)

1. Download **`Nedjem-v1.0.0.zip`** (or **`Nedjem-Terminal-v1.0.0.zip`**) from [Releases](https://github.com/omarpromax2020/AI/releases/latest) and extract into any folder on drive `D:\` (for example `D:\Nedjem`).
2. Run **`Install_Nedjem.bat`** (or **`Install_Nedjem_Terminal.bat`** for Terminal Edition). It automatically downloads missing binaries (`koboldcpp-oldpc.exe`, `Huihui-Qwen3.5-0.8B-abliterated.Q4_K_M.gguf`, portable Node.js LTS, and MCP packages) strictly inside that folder.
3. Launch Desktop mode anytime with **`Start_Nedjem.bat`** or Terminal mode with **`nedjem`** / **`Start_Nedjem_Terminal.bat`**.
4. Stop cleanly anytime with **`Stop_Nedjem.bat`** (cleans `_MEI*` temp folders automatically).
5. Update safely via the in-app **Check updates** button or **`Update_Nedjem.bat`** (preserves your `.gguf` models, `koboldcpp-oldpc.exe`, `runtime\`, and `workspace\`).

## التشغيل السريع (العربية)

1. حمّل **`Nedjem-v1.0.0.zip`** (أو نسخة التيرمنال **`Nedjem-Terminal-v1.0.0.zip`**) من صفحة [Releases](https://github.com/omarpromax2020/AI/releases/latest) وفك الضغط في أي مجلد على بارتيشن `D:\`.
2. شغّل **`Install_Nedjem.bat`** (أو **`Install_Nedjem_Terminal.bat`** لنسخة التيرمنال) ليحمّل تلقائياً المحرك والموديل وحزم MCP ويشغّل البرنامج مباشرة.
3. للتشغيل العادي استخدم **`Start_Nedjem.bat`**، وللتشغيل من التيرمنال بدون متصفح استخدم **`Start_Nedjem_Terminal.bat`** أو اكتب `nedjem` في PowerShell.
4. لتدريب الموديل، ارفع `Colab_Train_PeakIQ_Qwen3.5_0.8B.ipynb` على Google Colab وشغّل `Watch_Trained_Model.bat` لاستبدال الموديل المدرّب تلقائياً.

---

## API & Security

- OpenAI-compatible base URL: `http://127.0.0.1:5050/v1` (`qwen3.5-0.8b-local`)
- Anthropic-compatible base URL: `http://127.0.0.1:5050`
- Drive `D:\` Host Protection: filesystem MCP, UI folder picker, and terminal file/command edits strictly enforce drive `D:\` and block traversal or `C:\` targets.

## Publishing Updates (Maintainers)

```powershell
powershell -ExecutionPolicy Bypass -File .\Publish_Update.ps1 -Version 1.0.1 -Notes "Update notes"
```

Add `-IncludeFullOffline` to also bundle an all-in-one zero-internet zip (`Nedjem-v1.0.1-Full-Offline.zip`).
