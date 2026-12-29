; =============================================================================
; main.asm - WinMainCRTStartup / WinMain entry point & message loop
; Target: Windows x86-64 MASM (ml64.exe), Win64 ABI
; =============================================================================
OPTION CASEMAP:NONE
INCLUDE common.inc

PUBLIC WinMainCRTStartup
PUBLIC WinMain

; Cross-module externs
EXTERN otd_default_dir:PROC
EXTERN otd_load_settings:PROC
EXTERN storage_default_osu_dir:PROC
EXTERN storage_scan_replays:PROC
EXTERN storage_history_load:PROC
EXTERN ui_register_class:PROC
EXTERN ui_create_main_window:PROC

; Win32 User32 / ComCtl32 Externs
EXTERN InitCommonControlsEx:PROC
EXTERN ShowWindow:PROC
EXTERN UpdateWindow:PROC
EXTERN GetMessageA:PROC
EXTERN TranslateMessage:PROC
EXTERN DispatchMessageA:PROC

ICC_TAB_CLASSES         EQU 00000008h
SW_SHOWDEFAULT          EQU 10

INITCOMMONCONTROLSEX STRUCT 4
    dwSize  DWORD ?
    dwICC   DWORD ?
INITCOMMONCONTROLSEX ENDS

POINT STRUCT 4
    x       SDWORD ?
    y       SDWORD ?
POINT ENDS

MSG STRUCT 8
    hwnd    QWORD ?
    message DWORD ?
    _pad0   DWORD ?
    wParam  QWORD ?
    lParam  QWORD ?
    time    DWORD ?
    pt      POINT <>
    _pad1   DWORD ?
MSG ENDS

.DATA
szHistoryPath           DB "history.bin", 0

.DATA?
g_app                   AppState <>
g_history               HistoryEntry 256 DUP (<>)

.CODE

; -----------------------------------------------------------------------------
; void WinMainCRTStartup(void)
; Entry point with no CRT dependency.
; -----------------------------------------------------------------------------
WinMainCRTStartup PROC FRAME
    sub     rsp, 40
    .allocstack 40
    .endprolog

    xor     ecx, ecx
    call    GetModuleHandleA

    mov     rcx, rax                ; hInstance
    call    WinMain

    mov     ecx, eax
    call    ExitProcess
WinMainCRTStartup ENDP

; -----------------------------------------------------------------------------
; int WinMain(HINSTANCE hInst [rcx])
; -----------------------------------------------------------------------------
WinMain PROC FRAME
    push    rbx
    .pushreg rbx
    sub     rsp, 112                ; INITCOMMONCONTROLSEX + MSG + shadow
    .allocstack 112
    .endprolog

    mov     rbx, rcx                ; hInstance
    lea     rax, g_app
    mov     (AppState PTR [rax]).hInstance, rbx
    lea     rcx, g_history
    mov     (AppState PTR [rax]).history_ptr, rcx
    mov     (AppState PTR [rax]).history_cap, 256

    ; Initialize common controls (Tab control)
    mov     DWORD PTR [rsp+32+INITCOMMONCONTROLSEX.dwSize], SIZEOF INITCOMMONCONTROLSEX
    mov     DWORD PTR [rsp+32+INITCOMMONCONTROLSEX.dwICC], ICC_TAB_CLASSES
    lea     rcx, [rsp+32]
    call    InitCommonControlsEx

    ; Initialize default fit settings
    lea     rcx, g_app.settings
    call    fit_default_settings

    ; Auto-detect OpenTabletDriver settings.json
    lea     rcx, g_app.otd_path
    mov     edx, MAX_PATH_LEN
    call    otd_default_dir
    test    eax, eax
    jnz     @@skip_otd
    lea     rcx, g_app.otd_path
    lea     rdx, g_app.current_area
    lea     r8, g_app.tablet
    call    otd_load_settings
@@skip_otd:

    ; Auto-detect osu! directory and scan for replays
    lea     rcx, g_app.osu_dir
    mov     edx, MAX_PATH_LEN
    call    storage_default_osu_dir
    test    eax, eax
    jnz     @@skip_osu
    lea     rcx, g_app.osu_dir
    lea     rdx, g_app.last_replay
    mov     r8d, MAX_PATH_LEN
    call    storage_scan_replays
@@skip_osu:

    ; Load area history
    lea     rcx, szHistoryPath
    lea     rdx, g_history
    mov     r8d, 256
    call    storage_history_load
    mov     g_app.history_count, eax

    ; Register window class & create main window
    mov     rcx, rbx
    call    ui_register_class
    test    ax, ax
    jz      @@exit_err

    lea     rcx, g_app
    call    ui_create_main_window
    test    rax, rax
    jz      @@exit_err

    mov     rcx, rax
    mov     edx, SW_SHOWDEFAULT
    call    ShowWindow
    mov     rcx, g_app.hMainWnd
    call    UpdateWindow

    ; Standard Win32 message loop
@@msg_loop:
    lea     rcx, [rsp+48]           ; MSG
    xor     edx, edx
    xor     r8d, r8d
    xor     r9d, r9d
    call    GetMessageA
    test    eax, eax
    jle     @@exit_ok

    lea     rcx, [rsp+48]
    call    TranslateMessage
    lea     rcx, [rsp+48]
    call    DispatchMessageA
    jmp     @@msg_loop

@@exit_ok:
    xor     eax, eax
    jmp     @@done

@@exit_err:
    mov     eax, 1
@@done:
    add     rsp, 112
    pop     rbx
    ret
WinMain ENDP

END