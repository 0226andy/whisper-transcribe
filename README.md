# whisper-transcribe

本地、離線、免費的語音轉逐字稿工具。後端使用 [mlx-whisper](https://github.com/ml-explore/mlx-examples/tree/main/whisper)（Apple Silicon 原生 Metal 加速）搭配 `whisper-large-v3`，針對「中文為主、穿插英文技術專有名詞」的錄音調校，並自動以 OpenCC 轉成台灣正體。

一行指令，輸入音訊或影片檔，輸出逐字稿與字幕：

```bash
./transcribe.sh 錄音檔.m4a
```

| 輸出 | 內容 |
|------|------|
| `錄音檔_繁體.txt` | 最終逐字稿（台灣正體，含慣用詞轉換） |
| `錄音檔.srt` | 帶時間軸字幕 |
| `錄音檔.txt` | 原始逐字稿（可能含簡體字） |

## 系統需求

- Apple Silicon Mac（M 系列晶片；mlx 不支援 Intel Mac）
- Python 3.12
- ffmpeg（含 ffprobe）
- 約 3GB 磁碟空間（模型首次執行時自動下載至 `~/.cache/huggingface`）

## 安裝

```bash
# 1. 安裝 ffmpeg 與 Python 3.12（已安裝可略過）
brew install ffmpeg python@3.12

# 2. 取得專案
git clone https://github.com/0226andy/whisper-transcribe.git
cd whisper-transcribe

# 3. 建立 venv 並安裝相依套件（venv 必須放在專案資料夾內、名稱為 venv）
python3.12 -m venv venv
./venv/bin/pip install --upgrade pip
./venv/bin/pip install -r requirements.txt
```

> venv 建立後請勿搬移專案資料夾；若需搬移，搬完後重建 venv 即可。

## 使用

```bash
./transcribe.sh 錄音檔.m4a        # 音訊
./transcribe.sh 會議錄影.mp4      # 影片會自動抽取音軌
./transcribe.sh ~/Downloads/a.m4a # 絕對路徑亦可，輸出放在輸入檔同資料夾
```

支援格式：`.m4a` `.mp4` `.mov` `.m4v` `.qta` `.mp3` `.wav` `.aac` `.flac` `.ogg`

首次執行會下載約 3GB 模型，之後即可完全離線運作。

## 自訂專有名詞

`transcribe.sh` 開頭的 `INITIAL_PROMPT` 是提示模型用的詞彙表，預設為電機／電子領域用語，請改成你自己錄音中常出現的專有名詞：

```bash
INITIAL_PROMPT="VLSI, HSPICE, SPICE, ESP32, Raspberry Pi, FPGA, ..."
```

請維持**逗號分隔的詞彙表**格式，不要寫成完整句子，否則可能引發整段重複的幻覺。

語言固定為中文（`LANGUAGE="zh"`），需要其他語言時修改同一區塊的變數即可。

## 更多說明

效能參考、音量偏低時的處理、常見問題等，見 [使用手冊.md](使用手冊.md)。

## License

[MIT](LICENSE)
