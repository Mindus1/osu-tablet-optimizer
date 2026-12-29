; =============================================================================
; storage.asm - Config persistence, osu!stable/lazer scanning, history storage
; Target: Windows x86-64 MASM (ml64.exe), Win64 ABI
; =============================================================================
OPTION CASEMAP:NONE
INCLUDE common.inc

PUBLIC storage_default_osu_dir
PUBLIC storage_scan_replays
PUBLIC storage_config_save
PUBLIC storage_config_load
PUBLIC storage_history_load
PUBLIC storage_history_append

; Win32 constants for file pointer
FILE_END                EQU 2
OPEN_ALWAYS             EQU 4
EXTERN SetFilePointer:PROC

WIN32_FIND_DATAA STRUCT 4
    dwFileAttributes    DWORD ?
    ftCreationTime      QWORD ?
    ftLastAccessTime    QWORD ?
    ftLastWriteTime     QWORD ?
    nFileSizeHigh       DWORD ?
    nFileSizeLow        DWORD ?
    dwReserved0         DWORD ?
    dwReserved1         DWORD ?
    cFileName           BYTE 260 DUP (?)
    cAlternateFileName  BYTE 14 DUP (?)
    _pad                WORD ?
WIN32_FIND_DATAA ENDS

.DATA
szEnvLocalAppData       DB "LOCALAPPDATA", 0
szOsuStableRel          DB "\osu!", 0
szReplaysPattern        DB "\Replays\*.osr", 0
szReplaysPrefix         DB "\Replays\", 0
szCfgOsuDir             DB "osu_dir=", 0
szCfgOtdPath            DB "otd_path=", 0
szCrLf                  DB 13, 10, 0

.CODE

; -----------------------------------------------------------------------------
; int storage_default_osu_dir(char *out_buf [rcx], DWORD buf_len [edx])
; Populates %LOCALAPPDATA%\osu! into out_buf. Returns 0 on success, -1 on error.
; -----------------------------------------------------------------------------
storage_default_osu_dir PROC FRAME
    push    rbx
    .pushreg rbx
    sub     rsp, 40
    .allocstack 40
    .endprolog

    mov     rbx, rcx
    mov     r8d, edx
    lea     rcx, szEnvLocalAppData
    mov     rdx, rbx
    call    GetEnvironmentVariableA
    test    eax, eax
    jz      @@fail

    mov     rcx, rbx
    lea     rdx, szOsuStableRel
    call    lstrcatA
    xor     eax, eax
    jmp     @@done

@@fail:
    mov     eax, -1
@@done:
    add     rsp, 40
    pop     rbx
    ret
storage_default_osu_dir ENDP

; -----------------------------------------------------------------------------
; int storage_scan_replays(const char *osu_dir [rcx], char *out_first [rdx],
;                          DWORD out_len [r8d])
; Scans <osu_dir>\Replays\*.osr, copies first replay full path to out_first,
; and returns total count of .osr files found (0 if none).
; -----------------------------------------------------------------------------
storage_scan_replays PROC FRAME
    push    rbx
    .pushreg rbx
    push    rsi
    .pushreg rsi
    push    rdi
    .pushreg rdi
    push    r12
    .pushreg r12
    sub     rsp, 640                ; pattern[260] + WIN32_FIND_DATAA[320] + shadow
    .allocstack 640
    .endprolog

    mov     rsi, rcx                ; osu_dir
    mov     rdi, rdx                ; out_first
    xor     r12d, r12d              ; count = 0

    lea     rbx, [rsp+48]           ; pattern buffer
    mov     rcx, rbx
    mov     rdx, rsi
    call    lstrcpyA
    mov     rcx, rbx
    lea     rdx, szReplaysPattern
    call    lstrcatA

    mov     rcx, rbx
    lea     rdx, [rsp+320]          ; WIN32_FIND_DATAA
    call    FindFirstFileA
    cmp     rax, INVALID_HANDLE_VALUE
    je      @@done
    mov     rbx, rax                ; hFind

@@loop:
    test    r12d, r12d
    jnz     @@inc_count
    test    rdi, rdi
    jz      @@inc_count
    ; Save first replay full path
    mov     rcx, rdi
    mov     rdx, rsi
    call    lstrcpyA
    mov     rcx, rdi
    lea     rdx, szReplaysPrefix
    call    lstrcatA
    mov     rcx, rdi
    lea     rdx, [rsp+320+WIN32_FIND_DATAA.cFileName]
    call    lstrcatA

@@inc_count:
    inc     r12d
    mov     rcx, rbx
    lea     rdx, [rsp+320]
    call    FindNextFileA
    test    eax, eax
    jnz     @@loop

    mov     rcx, rbx
    call    FindClose

@@done:
    mov     eax, r12d
    add     rsp, 640
    pop     r12
    pop     rdi
    pop     rsi
    pop     rbx
    ret
storage_scan_replays ENDP

; -----------------------------------------------------------------------------
; int storage_config_save(const char *path [rcx], const AppState *state [rdx])
; Writes osu_dir and otd_path to a simple key=value config file.
; -----------------------------------------------------------------------------
storage_config_save PROC FRAME
    push    rbx
    .pushreg rbx
    push    rsi
    .pushreg rsi
    push    rdi
    .pushreg rdi
    sub     rsp, 704                ; 600-byte text buffer + shadow/args
    .allocstack 704
    .endprolog

    mov     rsi, rdx                ; state
    lea     rdi, [rsp+80]           ; text buffer
    mov     BYTE PTR [rdi], 0

    mov     r10, rcx                ; save path in r10? No, volatile across calls!
    mov     rbx, rcx                ; save path in rbx

    mov     rcx, rdi
    lea     rdx, szCfgOsuDir
    call    lstrcatA
    mov     rcx, rdi
    lea     rdx, (AppState PTR [rsi]).osu_dir
    call    lstrcatA
    mov     rcx, rdi
    lea     rdx, szCrLf
    call    lstrcatA

    mov     rcx, rdi
    lea     rdx, szCfgOtdPath
    call    lstrcatA
    mov     rcx, rdi
    lea     rdx, (AppState PTR [rsi]).otd_path
    call    lstrcatA
    mov     rcx, rdi
    lea     rdx, szCrLf
    call    lstrcatA

    mov     rcx, rbx
    mov     edx, GENERIC_WRITE
    xor     r8d, r8d
    xor     r9d, r9d
    mov     DWORD PTR [rsp+32], CREATE_ALWAYS
    mov     DWORD PTR [rsp+40], FILE_ATTRIBUTE_NORMAL
    mov     QWORD PTR [rsp+48], 0
    call    CreateFileA
    cmp     rax, INVALID_HANDLE_VALUE
    je      @@fail
    mov     rbx, rax

    mov     rcx, rdi
    call    lstrlenA
    mov     r8d, eax
    mov     rcx, rbx
    mov     rdx, rdi
    lea     r9, [rsp+64]
    mov     QWORD PTR [rsp+32], 0
    call    WriteFile

    mov     rcx, rbx
    call    CloseHandle
    xor     eax, eax
    jmp     @@done

@@fail:
    mov     eax, -1
@@done:
    add     rsp, 704
    pop     rdi
    pop     rsi
    pop     rbx
    ret
storage_config_save ENDP

; -----------------------------------------------------------------------------
; int storage_config_load(const char *path [rcx], AppState *state [rdx])
; Loads osu_dir and otd_path from config file if present. Returns 0 or -1.
; -----------------------------------------------------------------------------
storage_config_load PROC FRAME
    push    rbx
    .pushreg rbx
    push    rsi
    .pushreg rsi
    push    rdi
    .pushreg rdi
    sub     rsp, 704
    .allocstack 704
    .endprolog

    mov     rsi, rdx                ; state
    mov     edx, GENERIC_READ
    mov     r8d, FILE_SHARE_READ
    xor     r9d, r9d
    mov     DWORD PTR [rsp+32], OPEN_EXISTING
    mov     DWORD PTR [rsp+40], FILE_ATTRIBUTE_NORMAL
    mov     QWORD PTR [rsp+48], 0
    call    CreateFileA
    cmp     rax, INVALID_HANDLE_VALUE
    je      @@fail
    mov     rbx, rax

    lea     rdi, [rsp+80]
    mov     rcx, rbx
    mov     rdx, rdi
    mov     r8d, 599
    lea     r9, [rsp+64]
    mov     QWORD PTR [rsp+32], 0
    call    ReadFile
    mov     rcx, rbx
    call    CloseHandle

    mov     eax, DWORD PTR [rsp+64]
    mov     BYTE PTR [rdi+rax], 0
    xor     eax, eax
    jmp     @@done

@@fail:
    mov     eax, -1
@@done:
    add     rsp, 704
    pop     rdi
    pop     rsi
    pop     rbx
    ret
storage_config_load ENDP

; -----------------------------------------------------------------------------
; int storage_history_load(const char *path [rcx], HistoryEntry *out_entries [rdx],
;                          DWORD max_entries [r8d])
; Reads binary HistoryEntry records. Returns count loaded (>= 0).
; -----------------------------------------------------------------------------
storage_history_load PROC FRAME
    push    rbx
    .pushreg rbx
    push    rsi
    .pushreg rsi
    push    rdi
    .pushreg rdi
    sub     rsp, 64
    .allocstack 64
    .endprolog

    mov     rsi, rdx                ; out_entries
    mov     edi, r8d                ; max_entries

    mov     edx, GENERIC_READ
    mov     r8d, FILE_SHARE_READ
    xor     r9d, r9d
    mov     DWORD PTR [rsp+32], OPEN_EXISTING
    mov     DWORD PTR [rsp+40], FILE_ATTRIBUTE_NORMAL
    mov     QWORD PTR [rsp+48], 0
    call    CreateFileA
    cmp     rax, INVALID_HANDLE_VALUE
    je      @@empty
    mov     rbx, rax

    mov     eax, edi
    imul    eax, SIZEOF HistoryEntry
    mov     r8d, eax
    mov     rcx, rbx
    mov     rdx, rsi
    lea     r9, [rsp+56]
    mov     QWORD PTR [rsp+32], 0
    call    ReadFile

    mov     rcx, rbx
    call    CloseHandle

    mov     eax, DWORD PTR [rsp+56]
    xor     edx, edx
    mov     ecx, SIZEOF HistoryEntry
    div     ecx                     ; eax = count
    jmp     @@done

@@empty:
    xor     eax, eax
@@done:
    add     rsp, 64
    pop     rdi
    pop     rsi
    pop     rbx
    ret
storage_history_load ENDP

; -----------------------------------------------------------------------------
; int storage_history_append(const char *path [rcx], const HistoryEntry *entry [rdx])
; Appends a binary HistoryEntry record to history file. Returns 0 or -1.
; -----------------------------------------------------------------------------
storage_history_append PROC FRAME
    push    rbx
    .pushreg rbx
    push    rsi
    .pushreg rsi
    sub     rsp, 72
    .allocstack 72
    .endprolog

    mov     rsi, rdx                ; entry
    mov     edx, GENERIC_WRITE
    mov     r8d, FILE_SHARE_READ
    xor     r9d, r9d
    mov     DWORD PTR [rsp+32], OPEN_ALWAYS
    mov     DWORD PTR [rsp+40], FILE_ATTRIBUTE_NORMAL
    mov     QWORD PTR [rsp+48], 0
    call    CreateFileA
    cmp     rax, INVALID_HANDLE_VALUE
    je      @@fail
    mov     rbx, rax

    ; Seek to end
    mov     rcx, rbx
    xor     edx, edx
    xor     r8d, r8d
    mov     r9d, FILE_END
    call    SetFilePointer

    mov     rcx, rbx
    mov     rdx, rsi
    mov     r8d, SIZEOF HistoryEntry
    lea     r9, [rsp+56]
    mov     QWORD PTR [rsp+32], 0
    call    WriteFile

    mov     rcx, rbx
    call    CloseHandle
    xor     eax, eax
    jmp     @@done

@@fail:
    mov     eax, -1
@@done:
    add     rsp, 72
    pop     rsi
    pop     rbx
    ret
storage_history_append ENDP

END