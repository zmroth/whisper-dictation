# whisper-dictation

Voice dictation pipeline for Claude Code. Push-to-talk hotkey → local Whisper transcription on GPU → LLM reformats sloppy speech into clean, structured prompts → clipboard.

## How it works

```
[Hold Ctrl+Win] → Record via your microphone
[Release Ctrl+Win] → ffmpeg saves WAV
    → Whisper (distil-large-v3, GPU) transcribes
    → Haiku 4.5 reformats into structured prompt
    → Result copied to Windows clipboard
[Ctrl+V] → Paste clean prompt into Claude Code
```

The reformatter is context-aware — it reads `CLAUDE.md`, `README.md`, and `package.json` from your current working directory to inject relevant project context into the prompt.

## Architecture

- **Windows side**: AutoHotkey v2 script handles push-to-talk, audio recording via ffmpeg, window title CWD detection, and HTTP trigger
- **WSL2 side**: Python FastAPI daemon keeps the Whisper model hot in GPU memory, transcribes audio, reformats via OpenRouter API, and copies to clipboard via `clip.exe`

## Requirements

- Windows 11 with WSL2
- NVIDIA GPU with CUDA support
- [AutoHotkey v2](https://www.autohotkey.com/download/)
- [ffmpeg](https://ffmpeg.org/) installed on Windows (`winget install Gyan.FFmpeg`)
- [OpenRouter](https://openrouter.ai/) API key
- Python 3.12+

## Setup

```bash
git clone https://github.com/zmroth/whisper-dictation.git ~/whisper-dictation
cd ~/whisper-dictation
chmod +x install.sh
./install.sh
```

The installer will:
1. Auto-detect your Windows username
2. Create a Python venv and install dependencies
3. Detect your audio input devices
4. Deploy the AHK script and config to Windows
5. Set up a systemd user service for the daemon

After install, you need to configure:

### 1. Choose your reformatter backend

Edit `~/whisper-dictation/.env`:

**Option A — Claude CLI** (recommended if you have Claude Code installed):
```bash
REFORMATTER_BACKEND=claude-cli
```
No API key needed — uses your existing Claude Code authentication.

**Option B — OpenRouter**:
```bash
REFORMATTER_BACKEND=openrouter
OPENROUTER_API_KEY=sk-or-your-key-here
```

### 2. Set your microphone

First, find your mic's device name:

```powershell
ffmpeg.exe -list_devices true -f dshow -i dummy
```

Look for your microphone in the output (e.g., `"Microphone (Blue Snowball )"`). Then edit the config:

```
# Located in your Documents\.dictation\ folder
notepad %USERPROFILE%\.dictation\config.ini
```

Set `AUDIO_DEVICE` to the exact name from ffmpeg's output.

### 3. Start it up

```bash
systemctl --user restart whisper-dictation
```

Then double-click `%USERPROFILE%\.dictation\whisper-dictation.ahk`.

## Configuration

### WSL2 daemon config (`.env`)

| Variable | Default | Description |
|---|---|---|
| `REFORMATTER_BACKEND` | `openrouter` | `openrouter` or `claude-cli` |
| `OPENROUTER_API_KEY` | (required for openrouter) | Your OpenRouter API key |
| `DICTATION_MODEL` | `anthropic/claude-sonnet-4-6` | OpenRouter model name |
| `CLAUDE_CLI_PATH` | `claude` | Path to Claude Code binary |
| `CLAUDE_CLI_MODEL` | `haiku` | Model for Claude CLI (`haiku`, `sonnet`, `opus`) |
| `WHISPER_MODEL` | `large-v3` | Whisper model size |
| `DICTATION_PORT` | `7239` | Daemon HTTP port |
| `LOG_LEVEL` | `INFO` | Logging level |

### Windows-side config (`config.ini`)

| Variable | Default | Description |
|---|---|---|
| `AUDIO_DEVICE` | `Microphone` | Your mic's DirectShow name |
| `DAEMON_URL` | `http://localhost:7239/transcribe` | WSL2 daemon endpoint |
| `DICTATION_DIR` | `Documents\.dictation` | Working directory |

## Usage

1. Hold **Ctrl+Win** — high beep, recording starts
2. Speak naturally (filler words, false starts, whatever)
3. Release **Ctrl+Win** — low beep, recording stops
4. Wait for success chirp (~3-8s)
5. **Ctrl+V** anywhere

### Audio cues

| Sound | Meaning |
|---|---|
| High beep (800Hz) | Recording started |
| Low beep (400Hz) | Recording stopped, processing |
| Two chirps (1200→1500Hz) | Success — prompt on clipboard |
| Low buzz (200Hz) | Error — check daemon logs |

### What the reformatter does

- Strips filler words (um, uh, like, you know)
- Fixes grammar and punctuation
- Keeps your voice and tone
- Structures complex asks into Goal/Requirements/Approach sections
- Leaves simple questions as clean one-liners
- Surfaces verification criteria when implied
- Injects project context when available

## Useful commands

```bash
# Daemon status
systemctl --user status whisper-dictation

# Live logs
journalctl --user -u whisper-dictation -f

# Restart after config changes
systemctl --user restart whisper-dictation

# Health check
curl http://localhost:7239/health
```

## Troubleshooting

**"Daemon not running" tooltip**: Check that the WSL2 service is up:
```bash
systemctl --user status whisper-dictation
journalctl --user -u whisper-dictation -n 20 --no-pager
```

**No audio / wrong mic**: Verify your `AUDIO_DEVICE` in `config.ini` matches exactly what `ffmpeg.exe -list_devices true -f dshow -i dummy` shows.

**CUDA errors**: Install CUDA runtime libraries:
```bash
sudo apt-get install -y libcublas12 libcublaslt12
systemctl --user restart whisper-dictation
```

**Slow transcription**: Switch to a faster model in `.env`:
```
WHISPER_MODEL=distil-large-v3
```

## License

MIT
