#Requires AutoHotkey v2.0
#SingleInstance Force

; ============================================================
; Whisper Dictation — Push-to-Talk for Claude Code
; Hold Ctrl+Win to record, release to transcribe & copy
; ============================================================

; --- Load config from INI file ---
; The copy in the Startup folder uses the installed config.ini, so there is only one to edit
global INSTALL_DIR := EnvGet("USERPROFILE") "\.dictation"
global CONFIG_PATH := (A_ScriptDir = A_Startup && DirExist(INSTALL_DIR) ? INSTALL_DIR : A_ScriptDir) "\config.ini"
global DICTATION_DIR := A_MyDocuments "\.dictation"
global AUDIO_DEVICE := "Microphone"
global DAEMON_URL := "http://localhost:7239/transcribe"
global WSL_HOME := ""

; Auto-detect WSL home directory
try {
    result := ""
    shell := ComObject("WScript.Shell")
    exec := shell.Exec(A_ComSpec ' /c wsl.exe echo $HOME')
    result := Trim(exec.StdOut.ReadAll(), "`r`n ")
    if result
        WSL_HOME := result
}

; Create default config.ini if it doesn't exist
if !FileExist(CONFIG_PATH) {
    defaultConfig := "[whisper-dictation]`n"
    defaultConfig .= "; Audio device name — run in PowerShell:`n"
    defaultConfig .= ";   ffmpeg.exe -list_devices true -f dshow -i dummy`n"
    defaultConfig .= "; Use the exact name shown in quotes for your microphone.`n"
    defaultConfig .= "AUDIO_DEVICE=Microphone`n"
    defaultConfig .= "; WSL daemon URL (usually don't need to change this)`n"
    defaultConfig .= "DAEMON_URL=http://localhost:7239/transcribe`n"
    defaultConfig .= "; Override dictation working directory (default: Documents\.dictation)`n"
    defaultConfig .= "; DICTATION_DIR=`n"
    FileAppend(defaultConfig, CONFIG_PATH)
    MsgBox("Created config.ini at:`n" CONFIG_PATH "`n`nPlease edit it to set your AUDIO_DEVICE name.`n`nRun this in PowerShell to find it:`nffmpeg.exe -list_devices true -f dshow -i dummy", "Whisper Dictation — First Run")
}

; Read config values (INI overrides defaults)
iniAudio := IniRead(CONFIG_PATH, "whisper-dictation", "AUDIO_DEVICE", "")
if iniAudio
    AUDIO_DEVICE := iniAudio

iniUrl := IniRead(CONFIG_PATH, "whisper-dictation", "DAEMON_URL", "")
if iniUrl
    DAEMON_URL := iniUrl

iniDir := IniRead(CONFIG_PATH, "whisper-dictation", "DICTATION_DIR", "")
if iniDir
    DICTATION_DIR := iniDir

global WAV_PATH := DICTATION_DIR "\recording.wav"
global isRecording := false
global ffmpegExec := ""
global shellObj := ComObject("WScript.Shell")

; Create dictation dir if needed
if !DirExist(DICTATION_DIR)
    DirCreate(DICTATION_DIR)

; --- Tray menu ---
A_IconTip := "Whisper Dictation (Ctrl+Win to talk)"
TraySetIcon("shell32.dll", 170)

; --- Push-to-talk: Ctrl+Win ---
LCtrl & LWin:: {
    global isRecording, ffmpegExec, shellObj
    if isRecording
        return
    isRecording := true

    ; Delete old recording
    if FileExist(WAV_PATH)
        FileDelete(WAV_PATH)

    ; Start ffmpeg recording — 16kHz mono PCM (optimal for Whisper)
    cmd := 'ffmpeg.exe -y -loglevel error -f dshow -i audio="' AUDIO_DEVICE '" -ar 16000 -ac 1 -acodec pcm_s16le "' WAV_PATH '"'
    try {
        ffmpegExec := shellObj.Exec(A_ComSpec ' /c ' cmd)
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
            try ProcessClose(ffmpegExec.ProcessID)
        }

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

    Sleep(200)

    if !FileExist(WAV_PATH) {
        ToolTip("No recording found")
        SetTimer(() => ToolTip(), -2000)
        return
    }

    activeTitle := WinGetTitle("A")
    cwd := ParseCWD(activeTitle)

    ToolTip("Transcribing...")
    SendToDaemon(cwd)
}

ParseCWD(title) {
    ; Terminal title format: "user@hostname: /path/to/dir"
    if RegExMatch(title, ":\s+(/.+?)(?:\s*[-]|$)", &match)
        return match[1]
    ; Handle ~ paths — expand using detected WSL home
    if RegExMatch(title, ":\s+(~[^\s]*)", &match) {
        if WSL_HOME
            return StrReplace(match[1], "~", WSL_HOME)
    }
    return ""
}

SendToDaemon(cwd) {
    ; Convert Windows WAV path to WSL path
    wslWavPath := StrReplace(WAV_PATH, "\", "/")
    ; Handle any drive letter
    if RegExMatch(wslWavPath, "^([A-Za-z]):", &drivematch)
        wslWavPath := "/mnt/" StrLower(drivematch[1]) SubStr(wslWavPath, 3)

    jsonBody := '{"wav_path": "' wslWavPath '", "cwd": "' cwd '"}'

    try {
        whr := ComObject("WinHttp.WinHttpRequest.5.1")
        whr.Open("POST", DAEMON_URL, true)
        whr.SetRequestHeader("Content-Type", "application/json")
        whr.Send(jsonBody)

        whr.WaitForResponse(60)

        status := whr.Status
        if (status = 200) {
            SoundBeep(1200, 100)
            SoundBeep(1500, 100)
            ToolTip("Copied to clipboard!")
            SetTimer(() => ToolTip(), -3000)
        } else {
            responseText := whr.ResponseText
            SoundBeep(200, 400)
            ToolTip("Error " status ": " SubStr(responseText, 1, 100))
            SetTimer(() => ToolTip(), -5000)
        }
    } catch as err {
        SoundBeep(200, 400)
        ToolTip("Daemon not running: " err.Message)
        SetTimer(() => ToolTip(), -5000)
    }
}

; --- Allow LWin to still work normally when pressed alone ---
LWin:: Send("{LWin}")
