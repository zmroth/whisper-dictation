# whisper-dictation

Voice dictation pipeline for Claude Code. Push-to-talk hotkey → local Whisper transcription on GPU → LLM reformats sloppy speech into clean, structured prompts → clipboard.

## How it works

```
[Hold Ctrl+Win] → Record via Blue Snowball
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
cd ~/whisper-dictation
chmod +x install.sh
./install.sh
```

The installer will:
1. Create a Python venv and install dependencies
2. Detect your audio input devices
3. Deploy the AHK script to Windows
4. Set up a systemd user service for the daemon

After install, edit `.env` with your OpenRouter API key:

```bash
nano ~/whisper-dictation/.env
```

Then double-click `C:\Users\<you>\.dictation\whisper-dictation.ahk` to start the hotkey listener.

## Configuration

All config is in `.env`:

| Variable | Default | Description |
|---|---|---|
| `OPENROUTER_API_KEY` | (required) | Your OpenRouter API key |
| `DICTATION_MODEL` | `anthropic/claude-haiku-4.5` | LLM for reformatting |
| `WHISPER_MODEL` | `distil-large-v3` | Whisper model size |
| `DICTATION_PORT` | `7239` | Daemon HTTP port |
| `LOG_LEVEL` | `INFO` | Logging level |

To change the audio input device, edit `AUDIO_DEVICE` in `whisper-dictation.ahk`.

## Usage

1. Hold **Ctrl+Win** — high beep, recording starts
2. Speak naturally (filler words, false starts, whatever)
3. Release **Ctrl+Win** — low beep, recording stops
4. Wait for "Copied to clipboard!" tooltip (~3-8s)
5. **Ctrl+V** anywhere

### What the reformatter does

- Strips filler words (um, uh, like, you know)
- Fixes grammar and punctuation
- Keeps your voice and tone
- Structures complex asks into Goal/Requirements/Approach sections
- Leaves simple questions as clean one-liners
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

## License

MIT
