#Requires AutoHotkey v2.0
#SingleInstance Force

; ============================================================
; Whisper Dictation — Push-to-Talk for Claude Code
; Hold Ctrl+Win to record, release to transcribe & copy
; ============================================================

; --- Configuration ---
global DICTATION_DIR := "C:\Users\Zach Roth\.dictation"
global WAV_PATH := DICTATION_DIR "\recording.wav"
global DAEMON_URL := "http://localhost:7239/transcribe"
global AUDIO_DEVICE := "Microphone (Blue Snowball )"  ; Note: trailing space before ) is intentional — that's how Windows reports it
global isRecording := false
global ffmpegExec := ""
global shell := ComObject("WScript.Shell")

; Create dictation dir if needed
if !DirExist(DICTATION_DIR)
    DirCreate(DICTATION_DIR)

; --- Tray menu ---
A_IconTip := "Whisper Dictation (Ctrl+Win to talk)"
TraySetIcon("shell32.dll", 170)  ; Microphone-ish icon

; --- Push-to-talk: Ctrl+Win ---
; LCtrl & LWin captures the combo and suppresses Start Menu
LCtrl & LWin:: {
    global isRecording, ffmpegExec, shell
    if isRecording
        return
    isRecording := true

    ; Delete old recording
    if FileExist(WAV_PATH)
        FileDelete(WAV_PATH)

    ; Start ffmpeg recording — 16kHz mono PCM (optimal for Whisper)
    ; Using WScript.Shell.Exec for stdin access (graceful stop with 'q')
    cmd := 'ffmpeg.exe -y -loglevel error -f dshow -i audio="' AUDIO_DEVICE '" -ar 16000 -ac 1 -acodec pcm_s16le "' WAV_PATH '"'
    try {
        ffmpegExec := shell.Exec(A_ComSpec ' /c ' cmd)
        SoundBeep(800, 150)   ; High beep — recording started
        ToolTip("Recording...")
    } catch as err {
        ToolTip("Failed to start recording: " err.Message)
        SetTimer(() => ToolTip(), -3000)
        isRecording := false
    }
}

LCtrl & LWin up:: {
    global isRecording, ffmpegExec
    if !isRecording
        return
    isRecording := false
    SoundBeep(400, 150)   ; Low beep — recording stopped
    ToolTip()

    ; Stop ffmpeg gracefully by sending 'q' to stdin
    if ffmpegExec {
        try {
            ffmpegExec.StdIn.Write("q")
            ffmpegExec.StdIn.Close()
        } catch {
            ; If stdin fails, terminate the process
            try ProcessClose(ffmpegExec.ProcessID)
        }

        ; Wait for ffmpeg to finalize WAV (up to 2s)
        timeout := 20
        while ffmpegExec.Status = 0 && timeout > 0 {
            Sleep(100)
            timeout--
        }
        if timeout <= 0 {
            try ProcessClose(ffmpegExec.ProcessID)
        }
        ffmpegExec := ""
    }

    ; Brief pause for file finalization
    Sleep(200)

    if !FileExist(WAV_PATH) {
        ToolTip("No recording found")
        SetTimer(() => ToolTip(), -2000)
        return
    }

    ; Get CWD from active window title
    activeTitle := WinGetTitle("A")
    cwd := ParseCWD(activeTitle)

    ; Show processing indicator
    ToolTip("Transcribing...")

    ; Send to daemon
    SendToDaemon(cwd)
}

ParseCWD(title) {
    ; Hyper title format: "zachroth@hostname: /path/to/dir"
    ; Also handles: "user@host: ~/project" or "user@host: /home/user/project"
    if RegExMatch(title, ":\s+(/.+?)(?:\s*[-]|$)", &match)
        return match[1]
    ; Handle ~ paths
    if RegExMatch(title, ":\s+(~[^\s]*)", &match)
        return StrReplace(match[1], "~", "/home/zachroth")
    return ""
}

SendToDaemon(cwd) {
    ; Convert Windows WAV path to WSL path
    wslWavPath := StrReplace(WAV_PATH, "\", "/")
    wslWavPath := StrReplace(wslWavPath, "C:", "/mnt/c")

    jsonBody := '{"wav_path": "' wslWavPath '", "cwd": "' cwd '"}'

    try {
        whr := ComObject("WinHttp.WinHttpRequest.5.1")
        whr.Open("POST", DAEMON_URL, true)
        whr.SetRequestHeader("Content-Type", "application/json")
        whr.Send(jsonBody)

        ; Wait up to 60 seconds (long recordings can take a while)
        whr.WaitForResponse(60)

        status := whr.Status
        if (status = 200) {
            ToolTip("Copied to clipboard!")
            SetTimer(() => ToolTip(), -3000)
        } else {
            responseText := whr.ResponseText
            ToolTip("Error " status ": " SubStr(responseText, 1, 100))
            SetTimer(() => ToolTip(), -5000)
        }
    } catch as err {
        ToolTip("Daemon not running: " err.Message)
        SetTimer(() => ToolTip(), -5000)
    }
}

; --- Also allow LWin to still work normally when pressed alone ---
LWin:: Send("{LWin}")
