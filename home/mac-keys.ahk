#Requires AutoHotkey v2.0
#SingleInstance Force
#UseHook

; Windows のキー操作を Mac に揃える
;
;   左Ctrl = Command   押している間は右Ctrl に化ける
;   左Win  = Control   ターミナルでは素通し、他では Ctrl+A/E/K などを Mac 流にする。
;                      Win 自体は OS に渡さないので Win+I などの予約ショートカットは発動しない
;   (Mac 側で Ctrl と Cmd を入れ替えているので、物理的な位置をそれに合わせている)
;   左Alt  = Option    単語単位の移動・削除
;   右Win / 右Alt / 右Ctrl は素の Windows キーとして残す
;
; おかしくなったらトレイアイコンの「一時停止」で全部止まる

TERMINALS := ["najm.exe", "WindowsTerminal.exe", "mintty.exe"]
; 内蔵ターミナルを持つので、Ctrl+D (EOF) と Ctrl+K は変換しない
EDITORS := ["Code.exe", "Cursor.exe", "idea64.exe", "webstorm64.exe", "pycharm64.exe", "goland64.exe", "rider64.exe"]
; 丸ごと無効にするアプリ。parsecd は接続先に生のキーを送るため
RAW_APPS := ["parsecd.exe"]
RAW_PATHS := ["\steamapps\common\", "\Riot Games\", "\Epic Games\"]

cmdDown := false      ; Command を押している
ctlDown := false      ; Control を押している
switching := false    ; Cmd+Tab の切替画面を出している (左Alt を代わりに押している)

; ------------------------------------------------------------
;  判定
; ------------------------------------------------------------
Has(list, value) {
    for v in list
        if (v = value)
            return true
    return false
}

; キーを押すたびに何度も呼ばれる。遅いと Windows にフックを外されるので、
; アプリの判定はウィンドウが変わったときだけ行う
App() {
    static last := -1, info := {exe: "", raw: false, term: false, editor: false}
    hwnd := DllCall("GetForegroundWindow", "Ptr")
    if (hwnd = last)
        return info
    exe := "", path := ""
    try exe := WinGetProcessName(hwnd)
    try path := WinGetProcessPath(hwnd)
    raw := Has(RAW_APPS, exe)
    for p in RAW_PATHS
        if InStr(path, p)
            raw := true
    info := {exe: exe, raw: raw, term: Has(TERMINALS, exe), editor: Has(EDITORS, exe)}
    last := hwnd
    return info
}

ActiveExe() => App().exe
IsRaw() => App().raw
IsTerm() => App().term
IsEditor() => App().editor
Shift() => GetKeyState("Shift")
Ctl() => ctlDown
Opt() => GetKeyState("LAlt")

InCmd(*) => cmdDown && !switching
InCmdTerm(*) => InCmd() && !Ctl() && IsTerm()
InCmdCtl(*) => InCmd() && Ctl()
InCmdShift(*) => InCmd() && Shift()
InCmdBracket(*) => InCmdShift() && ActiveExe() != "Code.exe"   ; VSCode は自前の割り当てを使う
InCmdExplorer(*) => InCmd() && !Shift() && WinActive("ahk_class CabinetWClass")
InOpt(*) => !cmdDown && !switching && Opt() && !Ctl() && !IsRaw()
InCtl(*) => ctlDown && !cmdDown && !switching
InCtlOpt(*) => InCtl() && Opt()
InText(*) => InCtl() && !IsTerm()
InPlainText(*) => InText() && !IsEditor()

; ------------------------------------------------------------
;  送信
;  AutoHotkey の Send は使わない。Input は送信のたびにフックを外して付け直し、
;  連続入力で外れたままになる。Event は遅く、Ctrl が文字に間に合わない
; ------------------------------------------------------------

; キーをまとめて送る。"Tab" = 押して離す、"LAlt down" / "LAlt up" = 片方だけ
Inject(events) {
    static SIZE := 40, IGNORE := 0xFFC3D44D   ; 自分のホットキーに反応させない印 (AutoHotkey の Send と同じ値)
    list := []
    for ev in events {
        p := StrSplit(ev, " ")
        if (p.Length = 1)
            list.Push([p[1], 0], [p[1], 2])
        else
            list.Push([p[1], p[2] = "up" ? 2 : 0])
    }
    buf := Buffer(SIZE * list.Length, 0)
    for i, k in list {
        o := (i - 1) * SIZE, sc := GetKeySC(k[1])
        NumPut("UInt", 1, buf, o)
        NumPut("UShort", GetKeyVK(k[1]), "UShort", sc & 0xFF, "UInt", k[2] | (sc > 0xFF ? 1 : 0), buf, o + 8)
        NumPut("Ptr", IGNORE, buf, o + 24)
    }
    DllCall("SendInput", "UInt", list.Length, "Ptr", buf, "Int", SIZE)
}

; "^+{Tab}" のような Send 記法で送る。押している修飾キーは一旦離し、最後に押し直す
Out(keys) {
    static MOD_KEYS := Map("^", "LCtrl", "+", "LShift", "!", "LAlt", "#", "LWin")
    Critical
    held := []
    if (cmdDown && !switching)
        held.Push("RCtrl")
    if (ctlDown && !switching)
        held.Push("LCtrl")
    for m in ["LShift", "RShift", "LAlt"]
        if GetKeyState(m)
            held.Push(m)
    alt := GetKeyState("LAlt")

    ev := []
    if alt
        ev.Push("vkE8")      ; Alt の単押しと見なされてメニューが開くのを防ぐ
    for m in held
        ev.Push(m " up")
    pos := 1
    while RegExMatch(keys, "([\^+!#]*)(?:\{(\w+)\}|(.))", &hit, pos) {
        mods := StrSplit(hit[1])
        for m in mods
            ev.Push(MOD_KEYS[m] " down")
        ev.Push(hit[2] != "" ? hit[2] : hit[3])
        for m in mods
            ev.Push(MOD_KEYS[m] " up")
        pos := hit.Pos + hit.Len
    }
    for m in held
        ev.Push(m " down")
    if alt
        ev.Push("vkE8")
    Inject(ev)
}

; ------------------------------------------------------------
;  Command 本体
; ------------------------------------------------------------
CmdPress(*) {
    global cmdDown
    Critical
    if switching
        return
    cmdDown := true
    Inject(["RCtrl down"])
}

CmdRelease(*) {
    global cmdDown, switching
    Critical
    if switching
        Inject(["LAlt up"])
    if cmdDown
        Inject(["RCtrl up"])
    cmdDown := false, switching := false
}

CtlPress(*) {
    global ctlDown
    Critical
    ctlDown := true
    if !switching
        Inject(["LCtrl down"])
}

CtlRelease(*) {
    global ctlDown
    Critical
    if ctlDown
        Inject(["LCtrl up"])
    ctlDown := false
}

Bind(cond, key, action) {
    HotIf cond
    Hotkey key, action is String ? (*) => Out(action) : action
    HotIf
}

Bind((*) => !IsRaw(), "*LCtrl", CmdPress)
Bind((*) => cmdDown || switching, "*LCtrl up", CmdRelease)
Bind((*) => !IsRaw(), "*LWin", CtlPress)
Bind((*) => ctlDown, "*LWin up", CtlRelease)

; ロックや切断で「離した」イベントを取り逃しても押しっぱなしにしない
DllCall("wtsapi32\WTSRegisterSessionNotification", "Ptr", A_ScriptHwnd, "UInt", 0)
OnMessage(0x02B1, (*) => (CmdRelease(), CtlRelease()))
OnExit((*) => (CmdRelease(), CtlRelease()))
; エラーのダイアログで止まるとキー入力ごと固まるので、通知だけにする
OnError((e, *) => (TrayTip(e.Message " (" e.Line ")", "mac-keys"), 1))

; フックが外されたときの保険
Watchdog() {
    if (cmdDown || ctlDown || switching) {
        if (A_TimeIdleKeyboard < 15000)
            return
        CmdRelease(), CtlRelease()
    }
    InstallKeybdHook(true, true)
}
SetTimer Watchdog, 5000

; ------------------------------------------------------------
;  アプリ・ウィンドウ
; ------------------------------------------------------------
SwitchApp(*) {
    global switching
    Critical
    if !switching {
        switching := true
        Inject(["RCtrl up", "LCtrl up", "LAlt down"])
    }
    Inject(["Tab"])
}

; Cmd+` : 同じアプリの別ウィンドウへ
NextWindow(*) {
    try {
        ids := WinGetList("ahk_class " WinGetClass("A") " ahk_exe " ActiveExe())
        if (ids.Length > 1)
            WinActivate(ids[ids.Length])
    }
}

Minimize(*) {
    try WinMinimize("A")
}

Bind((*) => cmdDown, "*Tab", SwitchApp)
Bind(InCmd, "*vkC0", NextWindow)
Bind(InCmdCtl, "*q", (*) => DllCall("LockWorkStation"))
Bind(InCmdCtl, "*f", "{F11}")
Bind(InCmdCtl, "*Space", "#.")        ; 絵文字パネル
Bind(InCmd, "*q", "!{F4}")
Bind(InCmd, "*m", Minimize)
Bind(InCmd, "*h", Minimize)
Bind(InCmd, "*Space", "{LWin}")       ; Spotlight 代わりのスタート検索
Bind((*) => InCmd() && Opt(), "*Esc", "^+{Esc}")

; ウィンドウを左右に寄せる (Rectangle と同じ Ctrl+Option+矢印)
Bind(InCtlOpt, "*Left", "#{Left}")
Bind(InCtlOpt, "*Right", "#{Right}")
Bind(InCtlOpt, "*Up", "#{Up}")
Bind(InCtlOpt, "*Down", "#{Down}")

; デスクトップ切替と Mission Control
Bind(InCtl, "*Left", "#^{Left}")
Bind(InCtl, "*Right", "#^{Right}")
Bind(InCtl, "*Up", "#{Tab}")

; 日本語と英数の切替。漢字キーは Windows 自体も IME を切り替えて未確定の文字を確定してしまうので、
; 素の F13 を送り、動作は Mozkey のキー設定 (mozkey-keymap.tsv) で決める
Bind(InCtl, "*Space", "{F13}")


; ------------------------------------------------------------
;  Command + 矢印・削除・タブ
; ------------------------------------------------------------
Bind(InCmdExplorer, "*Up", "!{Up}")       ; 親フォルダ
Bind(InCmdExplorer, "*Down", "{Enter}")   ; 開く
Bind(InCmdExplorer, "*BS", "{Del}")       ; ゴミ箱へ

Bind((*) => InCmd() && Opt(), "*Left", "^+{Tab}")
Bind((*) => InCmd() && Opt(), "*Right", "^{Tab}")
Bind(InCmdBracket, "*vkDB", "^+{Tab}")
Bind(InCmdBracket, "*vkDD", "^{Tab}")

Bind(InCmdTerm, "*BS", "^u")

for key, to in Map("Left", "{Home}", "Right", "{End}", "Up", "^{Home}", "Down", "^{End}") {
    Bind(InCmdShift, "*" key, "+" to)
    Bind(InCmd, "*" key, to)
}
Bind(InCmd, "*BS", "+{Home}{BS}")
Bind(InCmd, "*Del", "+{End}{Del}")

; ------------------------------------------------------------
;  Command + 文字
; ------------------------------------------------------------
Bind(InCmdShift, "*3", "#{PrintScreen}")
Bind(InCmdShift, "*4", "#+s")
Bind(InCmdShift, "*5", "#+s")

; ターミナルでは Ctrl+Shift 側に逃がし、Ctrl+C などの制御文字と分ける
; I は Najm の表示切替 (global:ctrl+i) なので、そのまま通す
TermTab(n) => (*) => Out((ActiveExe() = "WindowsTerminal.exe" ? "^!" : "!") n)
Bind((*) => InCmdShift() && ActiveExe() = "najm.exe", "*d", "^+e")   ; 下に分割
Bind((*) => InCmd() && ActiveExe() = "najm.exe", "*d", "^+o")        ; 右に分割
loop 26
    if !InStr("himq", c := Chr(96 + A_Index))
        Bind(InCmdTerm, "*" c, "^+" c)
loop 9
    Bind(InCmdTerm, "*" A_Index, TermTab(A_Index))

Bind(InCmdShift, "*z", "^y")

; ------------------------------------------------------------
;  Option
; ------------------------------------------------------------
Bind((*) => InOpt() && IsTerm(), "*Left", "!b")
Bind((*) => InOpt() && IsTerm(), "*Right", "!f")
for key in ["Left", "Right"] {
    Bind((*) => InOpt() && Shift(), "*" key, "^+{" key "}")
    Bind(InOpt, "*" key, "^{" key "}")
}
Bind((*) => InOpt() && !IsTerm(), "*BS", "^{BS}")
Bind((*) => InOpt() && !IsTerm(), "*Del", "^{Del}")

; ------------------------------------------------------------
;  Control (ターミナル以外)
; ------------------------------------------------------------
for key, to in Map("a", "{Home}", "e", "{End}", "f", "{Right}", "b", "{Left}", "p", "{Up}", "n", "{Down}") {
    Bind((*) => InText() && Shift(), "*" key, "+" to)
    Bind(InText, "*" key, to)
}
Bind(InText, "*h", "{BS}")
Bind(InPlainText, "*d", "{Del}")
Bind(InPlainText, "*k", "+{End}{Del}")

; ------------------------------------------------------------
;  herdr の prefix (Ctrl+A)
;  日本語入力のままだと次のキーを IME に取られるので、オフにしてから送り、次のキーのあとで戻す。
;  herdr の switch_ascii_input_source_in_prefix は、Windows では韓国語 IME にしか効かない
; ------------------------------------------------------------
imeBack := 0          ; IME を戻すウィンドウ。0 なら戻さない
afterPrefix := InputHook("L0 I1")
afterPrefix.KeyOpt("{All}", "EV")
afterPrefix.KeyOpt("{LCtrl}{RCtrl}{LShift}{RShift}{LAlt}{RAlt}{LWin}{RWin}", "-E")
afterPrefix.OnEnd := PrefixDone

ImeIsOn(hwnd) {
    ime := DllCall("imm32\ImmGetDefaultIMEWnd", "Ptr", hwnd, "Ptr")
    ; WM_IME_CONTROL / IMC_GETOPENSTATUS。固まったアプリを待たないよう 100ms で諦める
    ok := DllCall("SendMessageTimeoutW", "Ptr", ime, "UInt", 0x283, "Ptr", 5, "Ptr", 0, "UInt", 2, "UInt", 100, "Ptr*", &on := 0)
    return ok && on
}

Prefix(*) {
    global imeBack
    hwnd := WinExist("A")
    if ImeIsOn(hwnd)
        imeBack := hwnd
    Out("{vk1A}^a")   ; vk1A = IME オフ
    if (imeBack && !afterPrefix.InProgress)
        afterPrefix.Start()
}

PrefixDone(hook) {
    global imeBack
    hwnd := imeBack, imeBack := 0
    ; 続けてキーを打つ画面 (resize / workspace / goto / settings / scrollback / help / lazygit) では戻さない
    if (hook.EndReason != "EndKey" || InStr("rwgse/", hook.EndKey) || (hook.EndKey = "l" && Shift()))
        return
    SetTimer(() => WinActive("ahk_id " hwnd) && Out("{vk16}"), -80)   ; vk16 = IME オン。キーが届いてから送る
}
Bind((*) => InCtl() && IsTerm() && !Shift() && !Opt(), "*a", Prefix)

; ------------------------------------------------------------
;  アンチチート入りのゲーム
;  AutoHotkey が動いていると弾かれるので、起動を見つけたら完全に終了し、
;  非表示の PowerShell にゲームの終了を待たせて起動し直す
; ------------------------------------------------------------
ANTICHEAT := [
    "EAAntiCheat.GameServiceLauncher.exe", "r5apex_dx12.exe", "r5apex.exe",   ; Apex
    "VALORANT.exe", "VALORANT-Win64-Shipping.exe"
]

; 毎回名前まで調べると重いので、前回いなかったプロセスだけ見る
WatchGames() {
    static known := Map(), buf := Buffer(4 * 4096)
    DllCall("K32EnumProcesses", "Ptr", buf, "UInt", buf.Size, "UInt*", &bytes := 0)
    now := Map()
    loop bytes // 4 {
        pid := NumGet(buf, (A_Index - 1) * 4, "UInt")
        now[pid] := true
        if known.Has(pid)
            continue
        name := ""
        try name := ProcessGetName(pid)
        if Has(ANTICHEAT, name)
            QuitForGame()
    }
    known := now
}

QuitForGame() {
    names := ""
    for exe in ANTICHEAT
        names .= (A_Index > 1 ? "," : "") "'" RegExReplace(exe, "\.exe$") "'"
    ; ランチャーから本体への切り替わりで途切れるので、10 秒いなければ終了と見なす
    ps := "$n = 0; while ($n -lt 5) { Start-Sleep 2; if (Get-Process -Name " names " -ErrorAction SilentlyContinue) { $n = 0 } else { $n++ } }; "
        . "Start-Process '" A_AhkPath "' -ArgumentList '\`"" A_ScriptFullPath "\`"'"
    Run('powershell.exe -NoProfile -Command "' ps '"', , "Hide")
    ExitApp
}
SetTimer WatchGames, 500

; ------------------------------------------------------------
;  トレイ
; ------------------------------------------------------------
A_TrayMenu.Insert("1&", "再読込", (*) => Reload())
A_TrayMenu.Insert("2&")
TraySetIcon("shell32.dll", 45)
A_IconTip := "Mac keys (Ctrl = Cmd, Win = Ctrl)"
