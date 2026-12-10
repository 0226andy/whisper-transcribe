#!/usr/bin/env bash
#
# transcribe.sh — 本地離線語音轉逐字稿工具（Apple Silicon / mlx-whisper 後端）
#
# 用法：
#   ./transcribe.sh 錄音檔.m4a
#   ./transcribe.sh 影片.mp4      # 影片檔會自動抽取音軌轉錄
#
# 支援格式：.m4a .mp4 .mov .m4v .qta .mp3 .wav .aac .flac .ogg
#           （底層透過 ffmpeg 解碼，只抽音軌、不解視訊；
#            .qta 實為 QuickTime/MOV 容器，ffmpeg 可直接解）
#
# 產出（與輸入檔同資料夾）：
#   檔名.txt        純逐字稿（原始，可能為簡體）
#   檔名.srt        帶時間軸字幕
#   檔名_繁體.txt   opencc s2twp 轉換後之台灣正體逐字稿
#
set -euo pipefail

# ============================================================================
# 【可編輯區】專有名詞 initial-prompt
# 餵給模型的提示詞，用來提高中文穿插英文技術名詞的辨識率。
# 需要新增詞彙時直接改這一串即可。
# ============================================================================
# 說明：這裡刻意用「純詞彙表」（逗號分隔），不要寫成完整句子。
#      Whisper 會把完整句子當成待續寫的文本，可能引發重複幻覺（repetition loop）。
INITIAL_PROMPT="VLSI, HSPICE, SPICE, ESP32, Raspberry Pi, FPGA, testbench, layout, schematic, Verilog, MATLAB, Metal, Python, netlist, RTL, simulation, waveform"

# ============================================================================
# 環境設定
# ============================================================================
MODEL="mlx-community/whisper-large-v3-mlx"   # large-v3（首次執行會下載約 3GB）
LANGUAGE="zh"
OPENCC_CONFIG="s2twp"                         # 簡體 -> 台灣正體（含慣用詞轉換）

# 本腳本所在目錄（venv 與腳本同放於此）
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
VENV_PY="${SCRIPT_DIR}/venv/bin/python"
MLX_WHISPER="${SCRIPT_DIR}/venv/bin/mlx_whisper"

# ============================================================================
# 參數與前置檢查
# ============================================================================
if [[ $# -ne 1 ]]; then
    echo "用法：$0 <錄音檔.m4a 或 影片.mp4>" >&2
    exit 1
fi

if [[ ! -x "$MLX_WHISPER" ]]; then
    echo "錯誤：找不到 mlx_whisper（${MLX_WHISPER}）。請先完成環境建置。" >&2
    exit 1
fi

# 將輸入轉為絕對路徑（同時支援絕對路徑與相對路徑）
INPUT_RAW="$1"
if [[ ! -f "$INPUT_RAW" ]]; then
    echo "錯誤：找不到音檔「${INPUT_RAW}」。" >&2
    exit 1
fi
INPUT_DIR="$(cd "$(dirname "$INPUT_RAW")" && pwd)"
INPUT_BASE="$(basename "$INPUT_RAW")"
INPUT_ABS="${INPUT_DIR}/${INPUT_BASE}"
STEM="${INPUT_BASE%.*}"                       # 去副檔名的檔名

# 副檔名白名單檢查（轉小寫比對）。mlx-whisper 底層以 ffmpeg 抽音軌，
# 故音訊與含音軌之影片容器皆可，但仍擋掉明顯非音視訊的輸入以免誤用。
EXT="$(echo "${INPUT_BASE##*.}" | tr '[:upper:]' '[:lower:]')"
case "$EXT" in
    m4a|mp4|mov|m4v|qta|mp3|wav|aac|flac|ogg) ;;
    *)
        echo "錯誤：不支援的副檔名「.${EXT}」。" >&2
        echo "      支援格式：.m4a .mp4 .mov .m4v .qta .mp3 .wav .aac .flac .ogg" >&2
        exit 1
        ;;
esac

# 影片／容器可能沒有音軌，先用 ffprobe 確認至少有一條 audio stream，
# 沒有就停下來報錯（例如純畫面錄影的 .mp4）。
if command -v ffprobe >/dev/null 2>&1; then
    # 刻意不寫成 $(ffprobe ... 2>/dev/null | head -1)：在 set -e + pipefail 下，
    # ffprobe 一旦 crash（例如 Homebrew 升級相依庫後出現 dyld「Library not loaded」），
    # 腳本會在此處無聲退出。改為先保留 stderr、明確檢查 exit code 再報錯。
    PROBE_ERR="$(mktemp -t transcribe-ffprobe)"
    trap 'rm -f "$PROBE_ERR"' EXIT
    if ! PROBE_OUT="$(ffprobe -v error -select_streams a -show_entries stream=index \
                      -of csv=p=0 "$INPUT_ABS" 2>"$PROBE_ERR")"; then
        echo "錯誤：ffprobe 執行失敗，無法讀取「${INPUT_BASE}」。ffprobe 訊息：" >&2
        sed 's/^/      /' "$PROBE_ERR" >&2
        if grep -q "Library not loaded" "$PROBE_ERR"; then
            echo "      → Homebrew 的 ffmpeg 相依庫已更新但 ffmpeg 未重新連結，請執行：" >&2
            echo "        brew upgrade ffmpeg   （或 brew reinstall ffmpeg）" >&2
        fi
        exit 1
    fi
    HAS_AUDIO="${PROBE_OUT%%$'\n'*}"          # 只需第一行
    if [[ -z "$HAS_AUDIO" ]]; then
        echo "錯誤：檔案「${INPUT_BASE}」中找不到音軌，無法轉錄。" >&2
        exit 1
    fi
fi

TXT_OUT="${INPUT_DIR}/${STEM}.txt"
SRT_OUT="${INPUT_DIR}/${STEM}.srt"
TW_OUT="${INPUT_DIR}/${STEM}_繁體.txt"

# ============================================================================
# 首次執行提示
# ============================================================================
MODEL_CACHE="${HOME}/.cache/huggingface/hub/models--mlx-community--whisper-large-v3-mlx"
if [[ ! -d "$MODEL_CACHE" ]]; then
    echo "═══════════════════════════════════════════════════════════════"
    echo " 注意：偵測到首次執行，將自動下載 large-v3 模型（約 3GB）。"
    echo " 下載只會進行一次，之後會使用本機快取，請耐心等候。"
    echo "═══════════════════════════════════════════════════════════════"
fi

# ============================================================================
# 轉錄（同時輸出 txt 與 srt）
# ============================================================================
echo ">>> 開始轉錄：${INPUT_ABS}"
echo ">>> 模型：${MODEL}  語言：${LANGUAGE}"

"$MLX_WHISPER" "$INPUT_ABS" \
    --model "$MODEL" \
    --language "$LANGUAGE" \
    --initial-prompt "$INITIAL_PROMPT" \
    --output-dir "$INPUT_DIR" \
    --output-name "$STEM" \
    --output-format all \
    --condition-on-previous-text False \
    --verbose False

if [[ ! -f "$TXT_OUT" ]]; then
    echo "錯誤：轉錄未產生 ${TXT_OUT}。" >&2
    exit 1
fi
echo ">>> 已輸出：${TXT_OUT}"
echo ">>> 已輸出：${SRT_OUT}"

# ============================================================================
# 簡轉繁（台灣正體，s2twp）
# ============================================================================
echo ">>> 進行簡轉繁（opencc ${OPENCC_CONFIG}）..."
"$VENV_PY" - "$TXT_OUT" "$TW_OUT" "$OPENCC_CONFIG" <<'PY'
import sys
import opencc

src, dst, config = sys.argv[1], sys.argv[2], sys.argv[3]
cc = opencc.OpenCC(config)
with open(src, "r", encoding="utf-8") as f:
    text = f.read()
with open(dst, "w", encoding="utf-8") as f:
    f.write(cc.convert(text))
PY
echo ">>> 已輸出：${TW_OUT}"

echo ""
echo "✅ 完成。輸出檔案："
echo "   ${TXT_OUT}"
echo "   ${SRT_OUT}"
echo "   ${TW_OUT}"
