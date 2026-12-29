; =============================================================================
; ui_main.asm - Win32 GUI window, tabs, WM_DROPFILES, file dialogs, analysis
; Target: Windows x86-64 MASM (ml64.exe), Win64 ABI
; =============================================================================
OPTION CASEMAP:NONE
INCLUDE common.inc

PUBLIC ui_register_class
PUBLIC ui_create_main_window
PUBLIC ui_wnd_proc

; Cross-module externs (otd, storage, ui_charts)
EXTERN otd_export_preset:PROC
EXTERN otd_format_double:PROC
EXTERN storage_history_append:PROC
EXTERN charts_draw_scatter:PROC
EXTERN charts_draw_outline:PROC
EXTERN charts_draw_area_preview:PROC
EXTERN charts_draw_history:PROC

; Win32 User32 / GDI32 / ComDlg32 / Shell32 Externs
EXTERN RegisterClassExA:PROC
EXTERN CreateWindowExA:PROC
EXTERN DefWindowProcA:PROC
EXTERN PostQuitMessage:PROC
EXTERN SendMessageA:PROC
EXTERN MoveWindow:PROC
EXTERN InvalidateRect:PROC
EXTERN GetClientRect:PROC
EXTERN BeginPaint:PROC
EXTERN EndPaint:PROC
EXTERN FillRect:PROC
EXTERN CreateSolidBrush:PROC
EXTERN DeleteObject:PROC
EXTERN SetBkMode:PROC
EXTERN SetTextColor:PROC
EXTERN TextOutA:PROC
EXTERN LoadCursorA:PROC
EXTERN GetOpenFileNameA:PROC
EXTERN GetSaveFileNameA:PROC
EXTERN DragQueryFileA:PROC
EXTERN DragFinish:PROC
EXTERN SetWindowLongPtrA:PROC
EXTERN GetWindowLongPtrA:PROC

; Window & Control Constants
CS_HREDRAW              EQU 0002h
CS_VREDRAW              EQU 0001h
IDC_ARROW               EQU 32512
WS_OVERLAPPEDWINDOW     EQU 00CF0000h
WS_CHILD                EQU 40000000h
WS_VISIBLE              EQU 10000000h
WS_CLIPSIBLINGS         EQU 04000000h
WS_EX_ACCEPTFILES       EQU 00000010h
GWLP_USERDATA           EQU -21

WM_DESTROY              EQU 0002h
WM_SIZE                 EQU 0005h
WM_PAINT                EQU 000Fh
WM_NOTIFY               EQU 004Eh
WM_COMMAND              EQU 0111h
WM_DROPFILES            EQU 0233h

TCM_INSERTITEMA         EQU 1307
TCM_GETCURSEL           EQU 130Bh
TCIF_TEXT               EQU 0001h
TCN_SELCHANGE           EQU -551

OFN_FILEMUSTEXIST       EQU 00001000h
OFN_OVERWRITEPROMPT     EQU 00000002h
TRANSPARENT             EQU 1

ID_TAB_CTRL             EQU 100
ID_BTN_REPLAY           EQU 101
ID_BTN_BEATMAP          EQU 102
ID_BTN_ANALYZE          EQU 103
ID_BTN_EXPORT           EQU 104

WNDCLASSEXA STRUCT 8
    cbSize          DWORD ?
    style           DWORD ?
    lpfnWndProc     QWORD ?
    cbClsExtra      DWORD ?
    cbWndExtra      DWORD ?
    hInstance       QWORD ?
    hIcon           QWORD ?
    hCursor         QWORD ?
    hbrBackground   QWORD ?
    lpszMenuName    QWORD ?
    lpszClassName   QWORD ?
    hIconSm         QWORD ?
WNDCLASSEXA ENDS

TCITEMA STRUCT 8
    imask           DWORD ?
    dwState         DWORD ?
    dwStateMask     DWORD ?
    _pad0           DWORD ?
    pszText         QWORD ?
    cchTextMax      DWORD ?
    iImage          DWORD ?
    lParam          QWORD ?
TCITEMA ENDS

NMHDR STRUCT 8
    hwndFrom        QWORD ?
    idFrom          QWORD ?
    nm_code         SDWORD ?
    _pad0           DWORD ?
NMHDR ENDS

RECT STRUCT 4
    left            SDWORD ?
    top             SDWORD ?
    right           SDWORD ?
    bottom          SDWORD ?
RECT ENDS

PAINTSTRUCT STRUCT 8
    hdc             QWORD ?
    fErase          DWORD ?
    rcPaint         RECT <>
    fRestore        DWORD ?
    fIncUpdate      DWORD ?
    rgbReserved     BYTE 32 DUP (?)
    _pad0           DWORD ?
PAINTSTRUCT ENDS

OPENFILENAMEA STRUCT 8
    lStructSize     DWORD ?
    _pad0           DWORD ?
    hwndOwner       QWORD ?
    hInstance       QWORD ?
    lpstrFilter     QWORD ?
    lpstrCustomFilter QWORD ?
    nMaxCustFilter  DWORD ?
    nFilterIndex    DWORD ?
    lpstrFile       QWORD ?
    nMaxFile        DWORD ?
    _pad1           DWORD ?
    lpstrFileTitle  QWORD ?
    nMaxFileTitle   DWORD ?
    _pad2           DWORD ?
    lpstrInitialDir QWORD ?
    lpstrTitle      QWORD ?
    Flags           DWORD ?
    nFileOffset     WORD ?
    nFileExtension  WORD ?
    lpstrDefExt     QWORD ?
    lCustData       QWORD ?
    lpfnHook        QWORD ?
    lpTemplateName  QWORD ?
    pvReserved      QWORD ?
    dwReserved      DWORD ?
    FlagsEx         DWORD ?
OPENFILENAMEA ENDS

.DATA
szClassName             DB "OsuTabletOptimizerWnd", 0
szWindowTitle           DB "osu! Tablet Optimizer (x86-64 MASM)", 0
szTabClass              DB "SysTabControl32", 0
szButtonClass           DB "BUTTON", 0

szTabReplays            DB "Replays", 0
szTabAnalysis           DB "Analysis", 0
szTabArea               DB "Area", 0
szTabHistory            DB "History", 0
szTabSetup              DB "Setup", 0

szBtnReplay             DB "Open Replay...", 0
szBtnBeatmap            DB "Open Beatmap...", 0
szBtnAnalyze            DB "Analyze", 0
szBtnExport             DB "Export Preset...", 0

szFilterOsr             DB "osu! Replays (*.osr)", 0, "*.osr", 0, 0
szFilterOsu             DB "osu! Beatmaps (*.osu)", 0, "*.osu", 0, 0
szFilterJson            DB "OTD Preset (*.json)", 0, "*.json", 0, 0
szDefJson               DB "json", 0

szStatusReady           DB "Ready. Drop .osr / .osu files or click Open Replay / Beatmap.", 0
szStatusAnalyzed        DB "Analysis complete.", 0
szStatusNeedFiles       DB "Select both a replay (.osr) and beatmap (.osu) first.", 0
szStatusExported        DB "Exported OpenTabletDriver preset.", 0
szHistoryFile           DB "history.bin", 0

szLblReplay             DB "Replay: ", 0
szLblBeatmap            DB "Beatmap: ", 0
szLblOsuDir             DB "osu! Folder: ", 0
szLblOtdPath            DB "OTD Settings: ", 0
szLblStatus             DB "Status: ", 0

.CODE

; -----------------------------------------------------------------------------
; ATOM ui_register_class(HINSTANCE hInst [rcx])
; -----------------------------------------------------------------------------
ui_register_class PROC FRAME
    push    rbx
    .pushreg rbx
    sub     rsp, 128
    .allocstack 128
    .endprolog

    mov     rbx, rcx                ; hInst

    ; Load default arrow cursor
    xor     ecx, ecx
    mov     edx, IDC_ARROW
    call    LoadCursorA
    mov     QWORD PTR [rsp+112], rax

    ; Dark background brush #18131B -> RGB(24,19,27) = 001B1318h
    mov     ecx, 001B1318h
    call    CreateSolidBrush

    ; Zero WNDCLASSEXA at [rsp+32] (80 bytes)
    lea     rdi, [rsp+32]
    ; Fill fields
    mov     DWORD PTR [rsp+32+WNDCLASSEXA.cbSize], SIZEOF WNDCLASSEXA
    mov     DWORD PTR [rsp+32+WNDCLASSEXA.style], CS_HREDRAW OR CS_VREDRAW
    lea     rcx, ui_wnd_proc
    mov     QWORD PTR [rsp+32+WNDCLASSEXA.lpfnWndProc], rcx
    mov     DWORD PTR [rsp+32+WNDCLASSEXA.cbClsExtra], 0
    mov     DWORD PTR [rsp+32+WNDCLASSEXA.cbWndExtra], 0
    mov     QWORD PTR [rsp+32+WNDCLASSEXA.hInstance], rbx
    mov     QWORD PTR [rsp+32+WNDCLASSEXA.hIcon], 0
    mov     rcx, QWORD PTR [rsp+112]
    mov     QWORD PTR [rsp+32+WNDCLASSEXA.hCursor], rcx
    mov     QWORD PTR [rsp+32+WNDCLASSEXA.hbrBackground], rax
    mov     QWORD PTR [rsp+32+WNDCLASSEXA.lpszMenuName], 0
    lea     rcx, szClassName
    mov     QWORD PTR [rsp+32+WNDCLASSEXA.lpszClassName], rcx
    mov     QWORD PTR [rsp+32+WNDCLASSEXA.hIconSm], 0

    lea     rcx, [rsp+32]
    call    RegisterClassExA

    add     rsp, 128
    pop     rbx
    ret
ui_register_class ENDP

; -----------------------------------------------------------------------------
; Internal: insert_tab(HWND hTab [rcx], int idx [edx], const char *text [r8])
; -----------------------------------------------------------------------------
insert_tab PROC FRAME
    sub     rsp, 88
    .allocstack 88
    .endprolog

    mov     DWORD PTR [rsp+40+TCITEMA.imask], TCIF_TEXT
    mov     DWORD PTR [rsp+40+TCITEMA.dwState], 0
    mov     DWORD PTR [rsp+40+TCITEMA.dwStateMask], 0
    mov     QWORD PTR [rsp+40+TCITEMA.pszText], r8
    mov     DWORD PTR [rsp+40+TCITEMA.cchTextMax], 0
    mov     DWORD PTR [rsp+40+TCITEMA.iImage], -1
    mov     QWORD PTR [rsp+40+TCITEMA.lParam], 0

    mov     r8d, edx                ; wParam = index
    mov     edx, TCM_INSERTITEMA
    lea     r9, [rsp+40]            ; lParam = &TCITEMA
    call    SendMessageA

    add     rsp, 88
    ret
insert_tab ENDP

; -----------------------------------------------------------------------------
; HWND ui_create_main_window(AppState *state [rcx])
; -----------------------------------------------------------------------------
ui_create_main_window PROC FRAME
    push    rbx
    .pushreg rbx
    push    rsi
    .pushreg rsi
    sub     rsp, 112
    .allocstack 112
    .endprolog

    mov     rbx, rcx                ; state
    lea     rcx, (AppState PTR [rbx]).status_text
    lea     rdx, szStatusReady
    call    lstrcpyA

    ; CreateWindowExA(WS_EX_ACCEPTFILES, class, title, WS_OVERLAPPEDWINDOW, 100, 100, 1024, 680, 0, 0, hInst, 0)
    mov     ecx, WS_EX_ACCEPTFILES
    lea     rdx, szClassName
    lea     r8, szWindowTitle
    mov     r9d, WS_OVERLAPPEDWINDOW
    mov     DWORD PTR [rsp+32], 100
    mov     DWORD PTR [rsp+40], 100
    mov     DWORD PTR [rsp+48], 1024
    mov     DWORD PTR [rsp+56], 680
    mov     QWORD PTR [rsp+64], 0
    mov     QWORD PTR [rsp+72], 0
    mov     rax, (AppState PTR [rbx]).hInstance
    mov     QWORD PTR [rsp+80], rax
    mov     QWORD PTR [rsp+88], 0
    call    CreateWindowExA
    test    rax, rax
    jz      @@done
    mov     rsi, rax                ; hMainWnd
    mov     (AppState PTR [rbx]).hMainWnd, rsi

    ; Store AppState* in GWLP_USERDATA
    mov     rcx, rsi
    mov     edx, GWLP_USERDATA
    mov     r8, rbx
    call    SetWindowLongPtrA

    ; Create SysTabControl32
    xor     ecx, ecx
    lea     rdx, szTabClass
    xor     r8d, r8d
    mov     r9d, WS_CHILD OR WS_VISIBLE OR WS_CLIPSIBLINGS
    mov     DWORD PTR [rsp+32], 8
    mov     DWORD PTR [rsp+40], 8
    mov     DWORD PTR [rsp+48], 990
    mov     DWORD PTR [rsp+56], 32
    mov     QWORD PTR [rsp+64], rsi
    mov     QWORD PTR [rsp+72], ID_TAB_CTRL
    mov     rax, (AppState PTR [rbx]).hInstance
    mov     QWORD PTR [rsp+80], rax
    mov     QWORD PTR [rsp+88], 0
    call    CreateWindowExA
    mov     (AppState PTR [rbx]).hTabCtrl, rax

    ; Insert 5 tabs
    mov     rcx, (AppState PTR [rbx]).hTabCtrl
    mov     edx, TAB_REPLAYS
    lea     r8, szTabReplays
    call    insert_tab

    mov     rcx, (AppState PTR [rbx]).hTabCtrl
    mov     edx, TAB_ANALYSIS
    lea     r8, szTabAnalysis
    call    insert_tab

    mov     rcx, (AppState PTR [rbx]).hTabCtrl
    mov     edx, TAB_AREA
    lea     r8, szTabArea
    call    insert_tab

    mov     rcx, (AppState PTR [rbx]).hTabCtrl
    mov     edx, TAB_HISTORY
    lea     r8, szTabHistory
    call    insert_tab

    mov     rcx, (AppState PTR [rbx]).hTabCtrl
    mov     edx, TAB_SETUP
    lea     r8, szTabSetup
    call    insert_tab

    ; Create toolbar buttons
    ; 1. Open Replay
    xor     ecx, ecx
    lea     rdx, szButtonClass
    lea     r8, szBtnReplay
    mov     r9d, WS_CHILD OR WS_VISIBLE
    mov     DWORD PTR [rsp+32], 12
    mov     DWORD PTR [rsp+40], 48
    mov     DWORD PTR [rsp+48], 120
    mov     DWORD PTR [rsp+56], 28
    mov     QWORD PTR [rsp+64], rsi
    mov     QWORD PTR [rsp+72], ID_BTN_REPLAY
    mov     rax, (AppState PTR [rbx]).hInstance
    mov     QWORD PTR [rsp+80], rax
    mov     QWORD PTR [rsp+88], 0
    call    CreateWindowExA

    ; 2. Open Beatmap
    xor     ecx, ecx
    lea     rdx, szButtonClass
    lea     r8, szBtnBeatmap
    mov     r9d, WS_CHILD OR WS_VISIBLE
    mov     DWORD PTR [rsp+32], 140
    mov     DWORD PTR [rsp+40], 48
    mov     DWORD PTR [rsp+48], 120
    mov     DWORD PTR [rsp+56], 28
    mov     QWORD PTR [rsp+64], rsi
    mov     QWORD PTR [rsp+72], ID_BTN_BEATMAP
    mov     rax, (AppState PTR [rbx]).hInstance
    mov     QWORD PTR [rsp+80], rax
    mov     QWORD PTR [rsp+88], 0
    call    CreateWindowExA

    ; 3. Analyze
    xor     ecx, ecx
    lea     rdx, szButtonClass
    lea     r8, szBtnAnalyze
    mov     r9d, WS_CHILD OR WS_VISIBLE
    mov     DWORD PTR [rsp+32], 268
    mov     DWORD PTR [rsp+40], 48
    mov     DWORD PTR [rsp+48], 100
    mov     DWORD PTR [rsp+56], 28
    mov     QWORD PTR [rsp+64], rsi
    mov     QWORD PTR [rsp+72], ID_BTN_ANALYZE
    mov     rax, (AppState PTR [rbx]).hInstance
    mov     QWORD PTR [rsp+80], rax
    mov     QWORD PTR [rsp+88], 0
    call    CreateWindowExA

    ; 4. Export Preset
    xor     ecx, ecx
    lea     rdx, szButtonClass
    lea     r8, szBtnExport
    mov     r9d, WS_CHILD OR WS_VISIBLE
    mov     DWORD PTR [rsp+32], 376
    mov     DWORD PTR [rsp+40], 48
    mov     DWORD PTR [rsp+48], 130
    mov     DWORD PTR [rsp+56], 28
    mov     QWORD PTR [rsp+64], rsi
    mov     QWORD PTR [rsp+72], ID_BTN_EXPORT
    mov     rax, (AppState PTR [rbx]).hInstance
    mov     QWORD PTR [rsp+80], rax
    mov     QWORD PTR [rsp+88], 0
    call    CreateWindowExA

    mov     rax, rsi
@@done:
    add     rsp, 112
    pop     rsi
    pop     rbx
    ret
ui_create_main_window ENDP

; -----------------------------------------------------------------------------
; Internal: run_analysis(AppState *state [rcx])
; Parses replay + beatmap, extracts jumps, computes fit + sectors.
; -----------------------------------------------------------------------------
run_analysis PROC FRAME
    push    rbx
    .pushreg rbx
    push    rsi
    .pushreg rsi
    push    rdi
    .pushreg rdi
    sub     rsp, 480                ; ReplayData + BeatmapData + HistoryEntry + shadow
    .allocstack 480
    .endprolog

    mov     rbx, rcx                ; state
    cmp     BYTE PTR (AppState PTR [rbx]).last_replay, 0
    je      @@need_files
    cmp     BYTE PTR (AppState PTR [rbx]).last_beatmap, 0
    je      @@need_files

    ; Parse replay
    lea     rcx, (AppState PTR [rbx]).last_replay
    lea     rdx, [rsp+64]           ; ReplayData
    call    replay_parse_file
    test    eax, eax
    jnz     @@need_files

    ; Parse beatmap
    lea     rcx, (AppState PTR [rbx]).last_beatmap
    lea     rdx, [rsp+224]          ; BeatmapData
    call    beatmap_parse_file
    test    eax, eax
    jnz     @@free_rep

    ; Allocate samples buffer if needed
    cmp     QWORD PTR (AppState PTR [rbx]).samples_ptr, 0
    jne     @@have_buf
    call    GetProcessHeap
    mov     rcx, rax
    mov     edx, HEAP_ZERO_MEMORY
    mov     r8d, 4096 * SIZEOF JumpSample
    call    HeapAlloc
    mov     (AppState PTR [rbx]).samples_ptr, rax
    mov     (AppState PTR [rbx]).sample_cap, 4096
@@have_buf:
    ; Extract jumps
    lea     rcx, [rsp+64]           ; replay
    lea     rdx, [rsp+224]          ; beatmap
    mov     r8, (AppState PTR [rbx]).samples_ptr
    mov     r9d, (AppState PTR [rbx]).sample_cap
    call    hits_extract_jumps
    test    eax, eax
    js      @@free_both
    mov     (AppState PTR [rbx]).sample_count, eax

    ; Compute fit
    mov     rcx, (AppState PTR [rbx]).samples_ptr
    mov     edx, (AppState PTR [rbx]).sample_count
    lea     r8, (AppState PTR [rbx]).current_area
    lea     r9, (AppState PTR [rbx]).tablet
    lea     rax, (AppState PTR [rbx]).settings
    mov     QWORD PTR [rsp+32], rax
    lea     rax, (AppState PTR [rbx]).fit
    mov     QWORD PTR [rsp+40], rax
    call    fit_compute

    ; Compute sectors
    mov     rcx, (AppState PTR [rbx]).samples_ptr
    mov     edx, (AppState PTR [rbx]).sample_count
    movsd   xmm2, (AppState PTR [rbx]).fit.edge_stop
    lea     r9, (AppState PTR [rbx]).sectors
    call    fit_compute_sectors

    ; Append to history
    mov     rax, QWORD PTR [rsp+64+ReplayData.played_at_ms]
    mov     QWORD PTR [rsp+416+HistoryEntry.played_at_ms], rax
    movsd   xmm0, (AppState PTR [rbx]).fit.overshoot.val
    movsd   QWORD PTR [rsp+416+HistoryEntry.overshoot], xmm0
    movsd   xmm0, (AppState PTR [rbx]).fit.rotation_bias.val
    movsd   QWORD PTR [rsp+416+HistoryEntry.rotation_bias], xmm0
    movsd   xmm0, (AppState PTR [rbx]).fit.axis_ratio.val
    movsd   QWORD PTR [rsp+416+HistoryEntry.axis_ratio], xmm0
    movsd   xmm0, (AppState PTR [rbx]).fit.edge_stop
    movsd   QWORD PTR [rsp+416+HistoryEntry.edge_stop], xmm0
    movsd   xmm0, (AppState PTR [rbx]).current_area.area_w
    movsd   QWORD PTR [rsp+416+HistoryEntry.area_w], xmm0
    movsd   xmm0, (AppState PTR [rbx]).current_area.area_h
    movsd   QWORD PTR [rsp+416+HistoryEntry.area_h], xmm0
    movsd   xmm0, (AppState PTR [rbx]).current_area.rotation
    movsd   QWORD PTR [rsp+416+HistoryEntry.area_rot], xmm0

    lea     rcx, szHistoryFile
    lea     rdx, [rsp+416]
    call    storage_history_append

    lea     rcx, (AppState PTR [rbx]).status_text
    lea     rdx, szStatusAnalyzed
    call    lstrcpyA

@@free_both:
    lea     rcx, [rsp+224]
    call    beatmap_free
@@free_rep:
    lea     rcx, [rsp+64]
    call    replay_free
    jmp     @@done

@@need_files:
    lea     rcx, (AppState PTR [rbx]).status_text
    lea     rdx, szStatusNeedFiles
    call    lstrcpyA

@@done:
    add     rsp, 480
    pop     rdi
    pop     rsi
    pop     rbx
    ret
run_analysis ENDP

; -----------------------------------------------------------------------------
; LRESULT ui_wnd_proc(HWND hwnd [rcx], UINT msg [edx], WPARAM wParam [r8], LPARAM lParam [r9])
; -----------------------------------------------------------------------------
ui_wnd_proc PROC FRAME
    push    rbx
    .pushreg rbx
    push    rsi
    .pushreg rsi
    push    rdi
    .pushreg rdi
    push    r12
    .pushreg r12
    push    r13
    .pushreg r13
    sub     rsp, 352                ; PAINTSTRUCT + OPENFILENAMEA + RECT + shadow
    .allocstack 352
    .endprolog

    mov     rbx, rcx                ; hwnd
    mov     esi, edx                ; msg
    mov     r12, r8                 ; wParam
    mov     r13, r9                 ; lParam

    ; Fetch AppState*
    mov     rcx, rbx
    mov     edx, GWLP_USERDATA
    call    GetWindowLongPtrA
    mov     rdi, rax                ; state

    cmp     esi, WM_DESTROY
    je      @@on_destroy
    cmp     esi, WM_SIZE
    je      @@on_size
    cmp     esi, WM_NOTIFY
    je      @@on_notify
    cmp     esi, WM_COMMAND
    je      @@on_command
    cmp     esi, WM_DROPFILES
    je      @@on_dropfiles
    cmp     esi, WM_PAINT
    je      @@on_paint

    ; Default
    mov     rcx, rbx
    mov     edx, esi
    mov     r8, r12
    mov     r9, r13
    call    DefWindowProcA
    jmp     @@ret

@@on_destroy:
    xor     ecx, ecx
    call    PostQuitMessage
    xor     eax, eax
    jmp     @@ret

@@on_size:
    test    rdi, rdi
    jz      @@ret_zero
    mov     rcx, (AppState PTR [rdi]).hTabCtrl
    test    rcx, rcx
    jz      @@ret_zero
    movzx   r9d, r13w               ; client width
    sub     r9d, 16
    mov     edx, 8
    mov     r8d, 8
    mov     DWORD PTR [rsp+32], 32
    mov     DWORD PTR [rsp+40], 1
    call    MoveWindow
    mov     rcx, rbx
    xor     edx, edx
    mov     r8d, 1
    call    InvalidateRect
    jmp     @@ret_zero

@@on_notify:
    test    rdi, rdi
    jz      @@ret_zero
    cmp     DWORD PTR (NMHDR PTR [r13]).nm_code, TCN_SELCHANGE
    jne     @@ret_zero
    mov     rcx, (AppState PTR [rdi]).hTabCtrl
    mov     edx, 130Bh              ; TCM_GETCURSEL
    xor     r8d, r8d
    xor     r9d, r9d
    call    SendMessageA
    mov     (AppState PTR [rdi]).active_tab, eax
    mov     rcx, rbx
    xor     edx, edx
    mov     r8d, 1
    call    InvalidateRect
    jmp     @@ret_zero

@@on_command:
    test    rdi, rdi
    jz      @@ret_zero
    movzx   eax, r12w               ; control ID
    cmp     eax, ID_BTN_REPLAY
    je      @@cmd_open_replay
    cmp     eax, ID_BTN_BEATMAP
    je      @@cmd_open_beatmap
    cmp     eax, ID_BTN_ANALYZE
    je      @@cmd_analyze
    cmp     eax, ID_BTN_EXPORT
    je      @@cmd_export
    jmp     @@ret_zero

@@cmd_open_replay:
    lea     rcx, [rsp+64]           ; OPENFILENAMEA
    mov     edx, SIZEOF OPENFILENAMEA
    xor     eax, eax
@@z_ofn1:
    dec     edx
    mov     BYTE PTR [rcx+rdx], al
    jnz     @@z_ofn1
    mov     DWORD PTR [rsp+64+OPENFILENAMEA.lStructSize], SIZEOF OPENFILENAMEA
    mov     QWORD PTR [rsp+64+OPENFILENAMEA.hwndOwner], rbx
    lea     rax, szFilterOsr
    mov     QWORD PTR [rsp+64+OPENFILENAMEA.lpstrFilter], rax
    lea     rax, (AppState PTR [rdi]).last_replay
    mov     QWORD PTR [rsp+64+OPENFILENAMEA.lpstrFile], rax
    mov     DWORD PTR [rsp+64+OPENFILENAMEA.nMaxFile], MAX_PATH_LEN
    mov     DWORD PTR [rsp+64+OPENFILENAMEA.Flags], OFN_FILEMUSTEXIST
    lea     rcx, [rsp+64]
    call    GetOpenFileNameA
    mov     rcx, rbx
    xor     edx, edx
    mov     r8d, 1
    call    InvalidateRect
    jmp     @@ret_zero

@@cmd_open_beatmap:
    lea     rcx, [rsp+64]
    mov     edx, SIZEOF OPENFILENAMEA
    xor     eax, eax
@@z_ofn2:
    dec     edx
    mov     BYTE PTR [rcx+rdx], al
    jnz     @@z_ofn2
    mov     DWORD PTR [rsp+64+OPENFILENAMEA.lStructSize], SIZEOF OPENFILENAMEA
    mov     QWORD PTR [rsp+64+OPENFILENAMEA.hwndOwner], rbx
    lea     rax, szFilterOsu
    mov     QWORD PTR [rsp+64+OPENFILENAMEA.lpstrFilter], rax
    lea     rax, (AppState PTR [rdi]).last_beatmap
    mov     QWORD PTR [rsp+64+OPENFILENAMEA.lpstrFile], rax
    mov     DWORD PTR [rsp+64+OPENFILENAMEA.nMaxFile], MAX_PATH_LEN
    mov     DWORD PTR [rsp+64+OPENFILENAMEA.Flags], OFN_FILEMUSTEXIST
    lea     rcx, [rsp+64]
    call    GetOpenFileNameA
    mov     rcx, rbx
    xor     edx, edx
    mov     r8d, 1
    call    InvalidateRect
    jmp     @@ret_zero

@@cmd_analyze:
    mov     rcx, rdi
    call    run_analysis
    mov     rcx, rbx
    xor     edx, edx
    mov     r8d, 1
    call    InvalidateRect
    jmp     @@ret_zero

@@cmd_export:
    lea     rcx, [rsp+64]
    mov     edx, SIZEOF OPENFILENAMEA
    xor     eax, eax
@@z_ofn3:
    dec     edx
    mov     BYTE PTR [rcx+rdx], al
    jnz     @@z_ofn3
    mov     BYTE PTR [rsp+224], 0   ; temp path buffer
    mov     DWORD PTR [rsp+64+OPENFILENAMEA.lStructSize], SIZEOF OPENFILENAMEA
    mov     QWORD PTR [rsp+64+OPENFILENAMEA.hwndOwner], rbx
    lea     rax, szFilterJson
    mov     QWORD PTR [rsp+64+OPENFILENAMEA.lpstrFilter], rax
    lea     rax, [rsp+224]
    mov     QWORD PTR [rsp+64+OPENFILENAMEA.lpstrFile], rax
    mov     DWORD PTR [rsp+64+OPENFILENAMEA.nMaxFile], 120
    lea     rax, szDefJson
    mov     QWORD PTR [rsp+64+OPENFILENAMEA.lpstrDefExt], rax
    mov     DWORD PTR [rsp+64+OPENFILENAMEA.Flags], OFN_OVERWRITEPROMPT
    lea     rcx, [rsp+64]
    call    GetSaveFileNameA
    test    eax, eax
    jz      @@ret_zero
    lea     rcx, [rsp+224]
    lea     rdx, (AppState PTR [rdi]).fit.capped_area
    lea     r8, (AppState PTR [rdi]).tablet
    call    otd_export_preset
    lea     rcx, (AppState PTR [rdi]).status_text
    lea     rdx, szStatusExported
    call    lstrcpyA
    mov     rcx, rbx
    xor     edx, edx
    mov     r8d, 1
    call    InvalidateRect
    jmp     @@ret_zero

@@on_dropfiles:
    test    rdi, rdi
    jz      @@ret_zero
    mov     rcx, r12                ; HDROP
    xor     edx, edx                ; file index 0
    lea     r8, (AppState PTR [rdi]).last_replay
    mov     r9d, MAX_PATH_LEN
    call    DragQueryFileA
    mov     rcx, r12
    call    DragFinish
    mov     rcx, rbx
    xor     edx, edx
    mov     r8d, 1
    call    InvalidateRect
    jmp     @@ret_zero

@@on_paint:
    mov     rcx, rbx
    lea     rdx, [rsp+64]           ; PAINTSTRUCT
    call    BeginPaint
    mov     r12, rax                ; hdc

    ; Get client rect into [rsp+160]
    mov     rcx, rbx
    lea     rdx, [rsp+160]
    call    GetClientRect

    ; Draw status line
    mov     rcx, r12
    mov     edx, TRANSPARENT
    call    SetBkMode
    mov     rcx, r12
    mov     edx, 00E0D8E8h
    call    SetTextColor

    test    rdi, rdi
    jz      @@end_paint

    lea     rcx, (AppState PTR [rdi]).status_text
    call    lstrlenA
    mov     DWORD PTR [rsp+32], eax
    mov     rcx, r12
    mov     edx, 16
    mov     r8d, 88
    lea     r9, (AppState PTR [rdi]).status_text
    call    TextOutA

    ; Chart rect: top=116, left=16, right=width-16, bottom=height-16
    mov     eax, DWORD PTR [rsp+160+RECT.left]
    add     eax, 16
    mov     DWORD PTR [rsp+160+RECT.left], eax
    mov     DWORD PTR [rsp+160+RECT.top], 116
    mov     eax, DWORD PTR [rsp+160+RECT.right]
    sub     eax, 16
    mov     DWORD PTR [rsp+160+RECT.right], eax
    mov     eax, DWORD PTR [rsp+160+RECT.bottom]
    sub     eax, 16
    mov     DWORD PTR [rsp+160+RECT.bottom], eax

    mov     eax, (AppState PTR [rdi]).active_tab
    cmp     eax, TAB_ANALYSIS
    je      @@paint_analysis
    cmp     eax, TAB_AREA
    je      @@paint_area
    cmp     eax, TAB_HISTORY
    je      @@paint_history
    jmp     @@end_paint

@@paint_analysis:
    ; Split chart rect left/right for scatter & outline
    mov     eax, DWORD PTR [rsp+160+RECT.left]
    add     eax, DWORD PTR [rsp+160+RECT.right]
    sar     eax, 1
    mov     DWORD PTR [rsp+180], eax ; mid_x

    ; Left rect at [rsp+192]
    mov     edx, DWORD PTR [rsp+160+RECT.left]
    mov     DWORD PTR [rsp+192+RECT.left], edx
    mov     edx, DWORD PTR [rsp+160+RECT.top]
    mov     DWORD PTR [rsp+192+RECT.top], edx
    mov     edx, eax
    sub     edx, 8
    mov     DWORD PTR [rsp+192+RECT.right], edx
    mov     edx, DWORD PTR [rsp+160+RECT.bottom]
    mov     DWORD PTR [rsp+192+RECT.bottom], edx

    mov     rcx, r12
    lea     rdx, [rsp+192]
    mov     r8, (AppState PTR [rdi]).samples_ptr
    mov     r9d, (AppState PTR [rdi]).sample_count
    call    charts_draw_scatter

    ; Right rect at [rsp+192]
    mov     eax, DWORD PTR [rsp+180]
    add     eax, 8
    mov     DWORD PTR [rsp+192+RECT.left], eax
    mov     edx, DWORD PTR [rsp+160+RECT.right]
    mov     DWORD PTR [rsp+192+RECT.right], edx

    mov     rcx, r12
    lea     rdx, [rsp+192]
    lea     r8, (AppState PTR [rdi]).sectors
    mov     r9d, MAX_SECTORS
    call    charts_draw_outline
    jmp     @@end_paint

@@paint_area:
    mov     rcx, r12
    lea     rdx, [rsp+160]
    lea     r8, (AppState PTR [rdi]).tablet
    lea     r9, (AppState PTR [rdi]).current_area
    lea     rax, (AppState PTR [rdi]).fit.capped_area
    mov     QWORD PTR [rsp+32], rax
    lea     rax, (AppState PTR [rdi]).fit.full_area
    mov     QWORD PTR [rsp+40], rax
    call    charts_draw_area_preview
    jmp     @@end_paint

@@paint_history:
    mov     rcx, r12
    lea     rdx, [rsp+160]
    mov     r8, (AppState PTR [rdi]).history_ptr
    mov     r9d, (AppState PTR [rdi]).history_count
    call    charts_draw_history

@@end_paint:
    mov     rcx, rbx
    lea     rdx, [rsp+64]
    call    EndPaint
    jmp     @@ret_zero

@@ret_zero:
    xor     eax, eax
@@ret:
    add     rsp, 352
    pop     r13
    pop     r12
    pop     rdi
    pop     rsi
    pop     rbx
    ret
ui_wnd_proc ENDP

END