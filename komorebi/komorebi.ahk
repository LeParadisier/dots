#Requires AutoHotkey v2.0.2
#SingleInstance Force
Persistent  ; giữ script chạy nền để lắng nghe thay đổi màn hình

; ==========================================
; CONFIGURATION
; ==========================================

KOMOREBIC_EXE := "komorebic.exe"

CONFIG_HOME := EnvGet("KOMOREBI_CONFIG_HOME")
if (CONFIG_HOME = "")
    CONFIG_HOME := EnvGet("USERPROFILE")

SINGLE_CONFIG := CONFIG_HOME "\komorebi.json"
DUAL_CONFIG   := CONFIG_HOME "\komorebi-dual.json"

DEBOUNCE_MS := 2500

; File lưu "profile|PID" của komorebi lần start gần nhất,
; để reload script không làm komorebi restart vô ích.
STATE_FILE := A_Temp "\komorebi-ahk-profile.state"

; ==========================================
; STATE
; ==========================================

currentProfile := ""
switching := false   ; đang stop/start komorebi
pending := false     ; có thay đổi màn hình đến trong lúc đang switch

; ==========================================
; INIT (đặt trước hotkey cho dễ đọc)
; ==========================================

RestoreState()

; WM_DISPLAYCHANGE
OnMessage(0x007E, DisplayChanged)

; Chạy lần đầu khi khởi động
SetTimer(ApplyProfile, -5000)


; ==========================================
; HOTKEYS
; ==========================================

!q::Komorebic("close")
!m::Komorebic("minimize")

; Focus windows
!Left::Komorebic("focus left")
!Down::Komorebic("focus down")
!Up::Komorebic("focus up")
!Right::Komorebic("focus right")

!+[::Komorebic("cycle-focus previous")
!+]::Komorebic("cycle-focus next")

; Move windows
!+Left::Komorebic("move left")
!+Down::Komorebic("move down")
!+Up::Komorebic("move up")
!+Right::Komorebic("move right")

; Resize
!=::Komorebic("resize-axis horizontal increase")
!-::Komorebic("resize-axis horizontal decrease")
!+=::Komorebic("resize-axis vertical increase")
!+_::Komorebic("resize-axis vertical decrease")

; Manipulate windows
!t::Komorebic("toggle-float")
!f::Komorebic("toggle-monocle")

; Window manager options
!+r::Komorebic("retile")
!p::Komorebic("toggle-pause")

; Layouts
!x::Komorebic("flip-layout horizontal")
!y::Komorebic("flip-layout vertical")

; Workspaces
!1::Komorebic("focus-workspace 0")
!2::Komorebic("focus-workspace 1")
!3::Komorebic("focus-workspace 2")
!4::Komorebic("focus-workspace 3")
!5::Komorebic("focus-workspace 4")
!6::Komorebic("focus-workspace 5")
!7::Komorebic("focus-workspace 6")
!8::Komorebic("focus-workspace 7")

; Move windows across workspaces
!+1::Komorebic("move-to-workspace 0")
!+2::Komorebic("move-to-workspace 1")
!+3::Komorebic("move-to-workspace 2")
!+4::Komorebic("move-to-workspace 3")
!+5::Komorebic("move-to-workspace 4")
!+6::Komorebic("move-to-workspace 5")
!+7::Komorebic("move-to-workspace 6")
!+8::Komorebic("move-to-workspace 7")


; ==========================================
; KOMOREBIC WRAPPER
; ==========================================

Komorebic(cmd) {
    global KOMOREBIC_EXE, switching

    ; Đang stop/start komorebi: lệnh sẽ thất bại vô ích, bỏ qua
    if (switching)
        return

    RunWait('"' KOMOREBIC_EXE '" ' cmd, , "Hide")
}


; ==========================================
; DISPLAY DETECTION
; ==========================================

DisplayChanged(*) {
    global DEBOUNCE_MS, switching, pending

    ; Nếu đang switch, đánh dấu để chạy lại sau khi xong
    if (switching)
        pending := true

    ; Gọi lại SetTimer với period mới sẽ reset bộ đếm (debounce)
    SetTimer(ApplyProfile, -DEBOUNCE_MS)
}


; ==========================================
; PROFILE SWITCHER
; ==========================================

ApplyProfile() {
    global KOMOREBIC_EXE, SINGLE_CONFIG, DUAL_CONFIG, DEBOUNCE_MS
    global currentProfile, switching, pending

    if (switching) {
        pending := true
        return
    }

    switching := true
    pending := false
    errMsg := ""

    try {
        count := MonitorGetCount()

        if (count = 1)
            profile := "single", config := SINGLE_CONFIG
        else if (count = 2)
            profile := "dual", config := DUAL_CONFIG
        else
            return

        running := ProcessExist("komorebi.exe")

        if (profile = currentProfile && running)
            return

        if (!FileExist(config))
            throw Error("Configuration not found: " config)

        ; Dừng komorebi nếu đang chạy
        if (running) {
            RunWait('"' KOMOREBIC_EXE '" stop', , "Hide")
            ProcessWaitClose("komorebi.exe", 5)
        }

        ; Chờ topology màn hình ổn định rồi đọc lại
        Sleep(1000)

        count := MonitorGetCount()

        if (count = 1)
            profile := "single", config := SINGLE_CONFIG
        else if (count = 2)
            profile := "dual", config := DUAL_CONFIG
        else
            return

        if (!FileExist(config))
            throw Error("Configuration not found: " config)

        exitCode := RunWait('"' KOMOREBIC_EXE '" start --config "' config '"', , "Hide")

        if (exitCode != 0)
            throw Error("Komorebi failed to start. Exit code: " exitCode)

        currentProfile := profile

        ; Lưu PID để lần reload script sau nhận ra komorebi đã đúng profile
        ProcessWait("komorebi.exe", 5)
        SaveState(profile, ProcessExist("komorebi.exe"))

    } catch as err {
        errMsg := err.Message
    } finally {
        switching := false

        ; Hiện lỗi ở thread riêng để thread này kết thúc ngay,
        ; không giữ trạng thái "đang switch" trong lúc chờ bấm OK
        if (errMsg != "")
            SetTimer(ShowError.Bind(errMsg), -1)

        ; Có thay đổi màn hình đến giữa chừng: kiểm tra lại
        if (pending) {
            pending := false
            SetTimer(ApplyProfile, -DEBOUNCE_MS)
        }
    }
}

ShowError(msg) {
    ; 262144 = luôn nằm trên cùng, tránh hộp thoại bị che khuất
    MsgBox(msg, "Komorebi Profile Manager", "Iconx 262144")
}


; ==========================================
; STATE FILE
; ==========================================

SaveState(profile, pid) {
    global STATE_FILE

    if (!pid)
        return

    try {
        f := FileOpen(STATE_FILE, "w")
        f.Write(profile "|" pid)
        f.Close()
    }
}

RestoreState() {
    global STATE_FILE, currentProfile

    try {
        parts := StrSplit(Trim(FileRead(STATE_FILE)), "|")
        pid := ProcessExist("komorebi.exe")

        ; Chỉ tin file trạng thái nếu đúng process komorebi đó vẫn đang chạy
        if (parts.Length = 2 && pid && Integer(parts[2]) = pid)
            currentProfile := parts[1]
    }
}
