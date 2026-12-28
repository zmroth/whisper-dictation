# whisper-dictation

Talk to Claude Code instead of typing. Hold a hotkey, ramble, let go, and a clean prompt is on your clipboard.

| What you say | What you paste |
|---|---|
| "uh hey so like can you check if the uh the database connection is timing out I keep getting these weird errors when I try to um query the users table" | Check if the database connection is timing out. I keep getting errors when querying the users table. |

Whisper runs on your own GPU, so your audio never leaves your machine. It's for Windows 11 with WSL2 and an NVIDIA card.

> **Want an installer instead?** This project grew into [Invoke](https://getinvoke.dev), a desktop app for Windows and Apple Silicon Macs. This repo is the original open-source version.

## How it works

```
Hold Ctrl+Win      → ffmpeg records your microphone
Release            → Whisper transcribes the recording on your GPU
                   → an LLM turns the transcript into a clean prompt
                   → the prompt lands on your Windows clipboard
Ctrl+V             → paste it into Claude Code, or anywhere else
```

It usually takes 3 to 8 seconds after you let go.

There are two parts: an AutoHotkey script on the Windows side handles the hotkey and recording, and a small Python service in WSL2 keeps the Whisper model loaded and does the rest.

### What the LLM does

- Removes filler words and false starts, and fixes the grammar
- Keeps your tone, swearing included
- Leaves short questions short, and organizes bigger requests into goal, requirements and approach
- Adds your project's name and stack when that helps

If the LLM call fails, you get the raw transcript instead of nothing.

### What gets sent

Your audio stays on your machine. The transcript goes to whichever LLM you choose, along with a one-line summary of the project you're in.

To find that project, it reads the folder from your terminal's window title, such as `you@pc: ~/my-app`. Then it looks for a `CLAUDE.md`, `README.md`, `package.json`, `pyproject.toml` or `Cargo.toml` there or in a parent folder.

## Install

You need:

- Windows 11 with WSL2, and systemd turned on in WSL2
- An NVIDIA GPU with CUDA support
- Python 3.12 or later in WSL2
- [AutoHotkey v2](https://www.autohotkey.com/download/)
- ffmpeg on Windows: `winget install Gyan.FFmpeg`
- Claude Code, or an [OpenRouter](https://openrouter.ai/) API key

**1. Run the installer in WSL2.** Clone into your home folder, because the background service expects to find it there.

```bash
git clone https://github.com/zmroth/whisper-dictation.git ~/whisper-dictation
cd ~/whisper-dictation
./install.sh
```

**2. Choose your LLM** in `~/whisper-dictation/.env`.

With Claude Code, you don't need an API key:

```bash
REFORMATTER_BACKEND=claude-cli
```

With OpenRouter:

```bash
REFORMATTER_BACKEND=openrouter
OPENROUTER_API_KEY=your-key
```

**3. Set your microphone.** List your devices in PowerShell:

```powershell
ffmpeg.exe -list_devices true -f dshow -i dummy
```

Copy the exact name into `AUDIO_DEVICE` in `%USERPROFILE%\.dictation\config.ini`:

```ini
AUDIO_DEVICE=Microphone (Blue Snowball )
```

**4. Start it.** Restart the service in WSL2:

```bash
systemctl --user restart whisper-dictation
```

Then double-click `%USERPROFILE%\.dictation\whisper-dictation.ahk` in Windows.

**5. Set it to start with Windows (optional).** Press `Win`+`R` and open `shell:startup`. The installer puts a copy of the script there, but that copy can't see your `config.ini`. Replace it with a shortcut to the script in `%USERPROFILE%\.dictation`.

## Use it

Hold `Ctrl`+`Win`, talk, and let go. The sounds tell you what's happening:

| Sound | Meaning |
|---|---|
| High beep | Recording |
| Low beep | Stopped, now transcribing |
| Two rising chirps | Done, paste away |
| Low buzz | Something went wrong. A tooltip shows the error. |

## Settings

Restart the service after changing `.env`, and reload the AutoHotkey script after changing `config.ini`.

**`.env` in WSL2**

| Setting | Default | What it does |
|---|---|---|
| `REFORMATTER_BACKEND` | `openrouter` | `openrouter` or `claude-cli` |
| `OPENROUTER_API_KEY` | | Needed for `openrouter` |
| `DICTATION_MODEL` | `anthropic/claude-sonnet-4-6` | Model to use on OpenRouter |
| `CLAUDE_CLI_MODEL` | `haiku` | Model to use with Claude Code |
| `CLAUDE_CLI_PATH` | `claude` | Where to find Claude Code |
| `WHISPER_MODEL` | `large-v3` | `distil-large-v3` is faster |
| `LOG_LEVEL` | `INFO` | How much the service logs |

**`config.ini` in Windows**

| Setting | Default | What it does |
|---|---|---|
| `AUDIO_DEVICE` | `Microphone` | Your microphone's exact name |
| `DAEMON_URL` | `http://localhost:7239/transcribe` | Where the WSL2 service listens |
| `DICTATION_DIR` | `Documents\.dictation` | Where the temporary recording goes |

It transcribes English. For another language, change `language="en"` in `daemon.py`.

To change how your prompts are written, edit `SYSTEM_PROMPT` in `reformatter.py`.

## Troubleshooting

Start with the service's status and logs:

```bash
systemctl --user status whisper-dictation
journalctl --user -u whisper-dictation -f
curl http://localhost:7239/health
```

| Problem | Try this |
|---|---|
| "Daemon not running" | Check the status command above. The first start takes longer while the Whisper model downloads. |
| No audio, or the wrong microphone | Make sure `AUDIO_DEVICE` matches the ffmpeg device list exactly, including spaces |
| CUDA errors | `sudo apt-get install -y libcublas12 libcublaslt12`, then restart the service |
| Too slow | Set `WHISPER_MODEL=distil-large-v3` |
| Prompts come back uncleaned | The LLM call is failing. Check your API key or Claude Code login, then the logs. |

## License

[MIT](LICENSE)
