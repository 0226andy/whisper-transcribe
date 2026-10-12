# CLAUDE.md

This file provides guidance to Claude Code (claude.ai/code) when working with code in this repository.

## 專案概述

本地離線語音轉逐字稿工具，後端為 `mlx-whisper`（Apple Silicon / Metal），針對「中文為主、穿插英文技術名詞」的錄音調校。整個專案只有一支 `transcribe.sh` 與一個本機建立的 `venv/`，沒有 build system、test suite、linter。

`使用手冊.md` 是給終端使用者看的文件，內容與腳本行為一一對應（支援格式、輸出檔名、`INITIAL_PROMPT`、FAQ）。**修改腳本行為時必須同步更新手冊**，腳本開頭的註解區塊亦同。

## 常用指令

```bash
# 轉錄（唯一參數：音訊或影片檔，絕對／相對路徑皆可）
./transcribe.sh 錄音檔.m4a

# 改完腳本後的語法檢查（本專案唯一的靜態檢查手段）
bash -n transcribe.sh

# 重建 venv
rm -rf venv
python3.12 -m venv venv
./venv/bin/pip install --upgrade pip
./venv/bin/pip install -r requirements.txt
```

### 驗證修改

沒有自動化測試。驗證方式是用 ffmpeg 切一小段樣本實際跑一次，避免對整份長錄音重跑（45 分鐘音檔約需 10–15 分鐘）：

```bash
ffmpeg -y -ss 300 -t 30 -i 來源.m4a -c copy <scratchpad>/verify.m4a
./transcribe.sh <scratchpad>/verify.m4a
```

輸出會寫在**輸入檔所在的資料夾**，所以樣本請放 scratchpad，不要放在專案目錄內。

## 架構

`transcribe.sh` 是單一線性 pipeline：

1. **前置檢查**：參數數量 → `venv/bin/mlx_whisper` 是否可執行 → 輸入檔存在 → 副檔名白名單 → `ffprobe` 確認至少有一條 audio stream。
2. **轉錄**：呼叫 `mlx_whisper`，`--output-format all`、`--output-dir` 指向輸入檔所在資料夾。
3. **簡轉繁**：以 heredoc 內嵌的 Python（用 `venv/bin/python`）呼叫 `opencc` `s2twp`，由 `檔名.txt` 產生 `檔名_繁體.txt`。

### 不可隨意更動的設計決策

- **`INITIAL_PROMPT` 必須維持逗號分隔的純詞彙表**，不可寫成完整句子。Whisper 會把句子當成待續寫的文本，引發 repetition loop。
- **`--condition-on-previous-text False`** 同樣是為了抑制重複幻覺，不要移除。
- **簡轉繁是必要步驟**：`large-v3` 在 `--language zh` 下常輸出簡體，`_繁體.txt` 才是最終成品；`.srt` 目前**未**經過 opencc 轉換。
- **副檔名白名單同時存在於三處**：`case` 判斷式、錯誤訊息、檔頭註解（另加手冊 §7）。新增格式時要一起改。
- `ffprobe` 檢查包在 `command -v` 裡，沒裝時會靜默略過而非報錯。
- `--output-format all` 實際會產出 txt／srt 之外的格式（vtt、tsv、json），腳本只回報與檢查 txt、srt。

### 環境相依

- 腳本以 `SCRIPT_DIR` 定位 `venv/`，不依賴 `PATH` 或 `activate`，因此可從任意目錄以絕對路徑呼叫。
- **venv 不納入版控**（見 `.gitignore`），clone 後需依 `README.md` 在本機建立；相依套件列於 `requirements.txt`。
- **venv 不可搬移**：`venv/bin/*` 的 shebang 硬編碼建立當下的絕對路徑，搬移專案資料夾後需就地修復或重建，方式見手冊 §7。
- `venv/bin/python3.12` 是指向 `~/.local/bin/python3.12`（uv 管理的 CPython 3.12）的 symlink，該直譯器被移除時 venv 也會失效。
- `ffmpeg`／`ffprobe` 來自 Homebrew（`/opt/homebrew/bin`），不在 venv 內。
- 模型 `mlx-community/whisper-large-v3-mlx`（約 3GB）快取於 `~/.cache/huggingface/hub/`；腳本以該目錄是否存在判斷要不要印「首次下載」提示。
