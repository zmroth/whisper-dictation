#Requires AutoHotkey v2.0
#SingleInstance Force

; ============================================================
; Whisper Dictation — Push-to-Talk for Claude Code
; Hold Ctrl+J to record, release to transcribe & copy
; ============================================================

; --- Load config from INI file ---
global CONFIG_PATH := A_ScriptDir "\config.ini"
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

; Read config values (FileRead to handle UNC/WSL paths)
if FileExist(CONFIG_PATH) {
    configText := FileRead(CONFIG_PATH)
    if RegExMatch(configText, "(?m)^AUDIO_DEVICE=(.+)$", &m) && !RegExMatch(m[1], "^\s*;")
        AUDIO_DEVICE := Trim(m[1], " `t`r`n")
    if RegExMatch(configText, "(?m)^DAEMON_URL=(.+)$", &m) && !RegExMatch(m[1], "^\s*;")
        DAEMON_URL := Trim(m[1], " `t`r`n")
    if RegExMatch(configText, "(?m)^DICTATION_DIR=(.+)$", &m) && !RegExMatch(m[1], "^\s*;")
        DICTATION_DIR := Trim(m[1], " `t`r`n")
}

global isRecording := false
global currentWavPath := ""
global currentLogPath := ""
global recordingIndex := 0

; Create dictation dir if needed
if !DirExist(DICTATION_DIR)
    DirCreate(DICTATION_DIR)

; --- Tray menu ---
A_IconTip := "Whisper Dictation (Ctrl+J to talk)"
TraySetIcon("shell32.dll", 170)

; --- Push-to-talk: Ctrl+J ---
^j:: {
    global isRecording, currentWavPath, currentLogPath, recordingIndex
    if isRecording
        return
    isRecording := true

    recordingIndex += 1
    currentWavPath := DICTATION_DIR "\recording_" recordingIndex ".wav"
    currentLogPath := DICTATION_DIR "\recording_" recordingIndex ".log"

    cmd := 'ffmpeg.exe -y -f dshow -i audio="' AUDIO_DEVICE '" -ar 16000 -ac 1 -acodec pcm_s16le -flush_packets 1 "' currentWavPath '" 2>"' currentLogPath '"'
    try {
        Run(A_ComSpec ' /c ' cmd, , "Hide")
        SoundBeep(800, 150)
        ToolTip("Recording...")
    } catch as err {
        ToolTip("Failed to start ffmpeg: " err.Message)
        isRecording := false
    }
}

^j up:: {
    global isRecording
    if !isRecording
        return
    isRecording := false
    SoundBeep(400, 150)   ; Low beep — recording stopped
    ToolTip()

    ; Kill ffmpeg — -flush_packets 1 ensures data is already on disk
    Run(A_ComSpec ' /c taskkill /f /im ffmpeg.exe >nul 2>&1', , "Hide")
    Sleep(300)

    if !FileExist(currentWavPath) {
        errMsg := "No recording found"
        if FileExist(currentLogPath) {
            logContent := FileRead(currentLogPath)
            if logContent
                errMsg .= "`n" SubStr(logContent, -400)
        }
        ToolTip(errMsg)
        SetTimer(() => ToolTip(), -8000)
        return
    }

    activeTitle := WinGetTitle("A")
    cwd := ParseCWD(activeTitle)

    ToolTip("Transcribing...")
    SendToDaemon(currentWavPath, cwd)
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

; HTTP POST via curl.exe — avoids WinHttp's WSL2 latency issues
; Returns object with .status (int) and .body (string)
CurlPost(url, body) {
    tempBody   := A_Temp "\dictation_body.json"
    tempOut    := A_Temp "\dictation_out.txt"
    tempStatus := A_Temp "\dictation_status.txt"

    f := FileOpen(tempBody, "w", "UTF-8")
    f.Write(body)
    f.Close()

    cmd := 'curl.exe -s -m 60 -X POST "' url '" -H "Content-Type: application/json" --data-binary @"' tempBody '" -o "' tempOut '" -w "%{http_code}" > "' tempStatus '"'
    RunWait(A_ComSpec ' /c ' cmd, , "Hide")

    status := FileExist(tempStatus) ? Integer(Trim(FileRead(tempStatus), "`r`n ")) : 0
    responseBody := FileExist(tempOut) ? FileRead(tempOut) : ""
    return {status: status, body: responseBody}
}

SendToDaemon(wavPath, cwd) {
    ; Convert Windows WAV path to WSL path
    wslWavPath := StrReplace(wavPath, "\", "/")
    if RegExMatch(wslWavPath, "^([A-Za-z]):", &drivematch)
        wslWavPath := "/mnt/" StrLower(drivematch[1]) SubStr(wslWavPath, 3)

    baseUrl := RegExReplace(DAEMON_URL, "/transcribe$", "")

    ; --- Stage 1: Transcribe ---
    resp := CurlPost(baseUrl "/transcribe", '{"wav_path": "' wslWavPath '"}')
    if (resp.status != 200) {
        SoundBeep(200, 400)
        ToolTip("Transcription error " resp.status ": " SubStr(resp.body, 1, 150))
        SetTimer(() => ToolTip(), -5000)
        return
    }
    rawText := resp.body

    ; --- Stage 2: Reformat ---
    ToolTip("Formatting...")
    escaped := StrReplace(rawText, "\", "\\")
    escaped := StrReplace(escaped, '"', '\"')
    escaped := StrReplace(escaped, "`n", "\n")
    escaped := StrReplace(escaped, "`r", "")
    jsonBody := '{"raw_text": "' escaped '", "cwd": "' cwd '"}'

    resp := CurlPost(baseUrl "/reformat", jsonBody)
    if (resp.status = 200) {
        SoundBeep(1200, 100)
        SoundBeep(1500, 100)
        ToolTip("Copied to clipboard!")
        SetTimer(() => ToolTip(), -3000)
    } else {
        SoundBeep(200, 400)
        ToolTip("Reformat error " resp.status ": " SubStr(resp.body, 1, 150))
        SetTimer(() => ToolTip(), -5000)
    }
}

ListHotkeys()

