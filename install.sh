#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

# Auto-detect Windows username
WIN_USERNAME="$(cmd.exe /c echo %USERNAME% 2>/dev/null | tr -d '\r\n' || true)"
if [ -z "$WIN_USERNAME" ]; then
    echo "Could not auto-detect Windows username."
    read -rp "Enter your Windows username: " WIN_USERNAME
fi

WIN_USER_DIR="/mnt/c/Users/${WIN_USERNAME}"
if [ ! -d "$WIN_USER_DIR" ]; then
    echo "WARNING: Windows user directory not found at ${WIN_USER_DIR}"
    read -rp "Enter full WSL path to your Windows user folder: " WIN_USER_DIR
fi

DICTATION_WIN_DIR="${WIN_USER_DIR}/.dictation"
STARTUP_DIR="${WIN_USER_DIR}/AppData/Roaming/Microsoft/Windows/Start Menu/Programs/Startup"

echo "=== Whisper Dictation Installer ==="
echo "  Windows user: ${WIN_USERNAME}"
echo "  Install dir:  ${DICTATION_WIN_DIR}"
echo ""

# 1. Create Python venv (skip if exists)
if [ ! -d "${SCRIPT_DIR}/venv" ]; then
    echo "[1/8] Creating Python virtual environment..."
    python3 -m venv "${SCRIPT_DIR}/venv"
else
    echo "[1/8] Venv already exists, skipping."
fi
source "${SCRIPT_DIR}/venv/bin/activate"

# 2. Install Python dependencies
echo "[2/8] Installing Python dependencies..."
pip install --upgrade pip -q
pip install -r "${SCRIPT_DIR}/requirements.txt" -q

# 3. Create .env if missing
echo "[3/8] Checking configuration..."
if [ ! -f "${SCRIPT_DIR}/.env" ]; then
    cp "${SCRIPT_DIR}/.env.example" "${SCRIPT_DIR}/.env"
    echo "  Created .env file from template."
    echo "  >>> EDIT ${SCRIPT_DIR}/.env AND ADD YOUR OPENROUTER_API_KEY <<<"
else
    echo "  .env already exists."
fi

# 4. Create Windows-side directory
echo "[4/8] Creating Windows directories..."
mkdir -p "${DICTATION_WIN_DIR}"

# 5. Detect audio devices
echo "[5/8] Detecting audio input devices..."
echo ""
if command -v ffmpeg.exe &>/dev/null; then
    echo "  Available audio devices:"
    ffmpeg.exe -list_devices true -f dshow -i dummy 2>&1 | grep -E "^\[dshow" | grep -i "audio" || echo "  (could not parse devices)"
    echo ""
    echo "  Set your audio device in: ${DICTATION_WIN_DIR}/config.ini"
else
    echo "  WARNING: ffmpeg.exe not found on Windows PATH."
    echo "  Install it: winget install Gyan.FFmpeg"
    echo "  Then restart your terminal and re-run this script."
fi
echo ""

# 6. Check for AutoHotkey v2
echo "[6/8] Checking AutoHotkey v2..."
AHK_PATH="/mnt/c/Program Files/AutoHotkey/v2/AutoHotkey64.exe"
if [ -f "$AHK_PATH" ]; then
    echo "  AutoHotkey v2 found."
else
    echo "  WARNING: AutoHotkey v2 not found."
    echo "  Download: https://www.autohotkey.com/download/"
fi

# 7. Deploy AHK script and config
echo "[7/8] Deploying AHK script..."
cp "${SCRIPT_DIR}/whisper-dictation.ahk" "${DICTATION_WIN_DIR}/whisper-dictation.ahk"
if [ -f "${SCRIPT_DIR}/config.ini.example" ] && [ ! -f "${DICTATION_WIN_DIR}/config.ini" ]; then
    cp "${SCRIPT_DIR}/config.ini.example" "${DICTATION_WIN_DIR}/config.ini"
    echo "  Created config.ini — edit it to set your microphone."
fi
echo "  Deployed to ${DICTATION_WIN_DIR}/"

if [ -d "${STARTUP_DIR}" ]; then
    cp "${SCRIPT_DIR}/whisper-dictation.ahk" "${STARTUP_DIR}/whisper-dictation.ahk"
    echo "  Added to Windows Startup folder."
else
    echo "  WARNING: Could not find Windows Startup folder."
fi

# 8. Install systemd service
echo "[8/8] Installing systemd service..."
mkdir -p "${HOME}/.config/systemd/user/"
cp "${SCRIPT_DIR}/whisper-dictation.service" "${HOME}/.config/systemd/user/"
systemctl --user daemon-reload
systemctl --user enable whisper-dictation
systemctl --user start whisper-dictation || true

echo ""
echo "=== Testing GPU access ==="
"${SCRIPT_DIR}/venv/bin/python" -c "
from faster_whisper import WhisperModel
print('Loading tiny model for GPU test...')
m = WhisperModel('tiny', device='cuda', compute_type='float16')
print('GPU OK - CUDA is working!')
del m
" 2>&1 || echo "WARNING: GPU test failed. Check CUDA drivers."

echo ""
echo "=== Installation Complete ==="
echo ""
echo "Daemon status:"
systemctl --user status whisper-dictation --no-pager 2>/dev/null || echo "(service may still be starting)"
echo ""
echo "--- Next Steps ---"
echo "1. Edit ${SCRIPT_DIR}/.env and set OPENROUTER_API_KEY"
echo "2. Edit ${DICTATION_WIN_DIR}/config.ini and set AUDIO_DEVICE"
echo "3. Restart daemon: systemctl --user restart whisper-dictation"
echo "4. Double-click: ${DICTATION_WIN_DIR}\\whisper-dictation.ahk"
echo "5. Hold Ctrl+Win and speak!"
echo ""
echo "Useful commands:"
echo "  Logs:    journalctl --user -u whisper-dictation -f"
echo "  Status:  systemctl --user status whisper-dictation"
echo "  Restart: systemctl --user restart whisper-dictation"
echo "  Health:  curl http://localhost:7239/health"
