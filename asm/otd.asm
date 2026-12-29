; =============================================================================
; otd.asm - OpenTabletDriver settings.json reader, preset writer, tablets.tsv
; Target: Windows x86-64 MASM (ml64.exe), Win64 ABI
; =============================================================================
OPTION CASEMAP:NONE
INCLUDE common.inc

PUBLIC otd_default_dir
PUBLIC otd_load_settings
PUBLIC otd_export_preset
PUBLIC otd_lookup_tablet
PUBLIC otd_format_double

.DATA
szEnvLocalAppData   DB "LOCALAPPDATA", 0
szOtdRelPath        DB "\OpenTabletDriver\settings.json", 0
szKeyWidth          DB '"Width"', 0
szKeyHeight         DB '"Height"', 0
szKeyX              DB '"X"', 0
szKeyY              DB '"Y"', 0
szKeyRotation       DB '"Rotation"', 0
szKeyTablet         DB '"Tablet"', 0

szPresetPart1       DB '{', 13, 10, '  "Name": "osu-tablet-optimizer",', 13, 10
                    DB '  "Profiles": [', 13, 10, '    {', 13, 10
                    DB '      "Tablet": "', 0
szPresetPart2       DB '",', 13, 10
                    DB '      "AbsoluteModeSettings": {', 13, 10
                    DB '        "Tablet": {', 13, 10
                    DB '          "Width": ', 0
szPresetPart3       DB ',', 13, 10, '          "Height": ', 0
szPresetPart4       DB ',', 13, 10, '          "Position": { "X": ', 0
szPresetPart5       DB ', "Y": ', 0
szPresetPart6       DB ' },', 13, 10, '          "Rotation": ', 0
szPresetPart7       DB 13, 10, '        },', 13, 10
                    DB '        "LockAspectRatio": false', 13, 10
                    DB '      }', 13, 10, '    }', 13, 10, '  ]', 13, 10, '}', 13, 10, 0

fZero               REAL8 0.0
fTen                REAL8 10.0
fHundred            REAL8 100.0
fHalf               REAL8 0.5
fNegOne             REAL8 -1.0

.CODE

; -----------------------------------------------------------------------------
; Internal: parse_ascii_double(const char *s) -> xmm0 (double)
; Skips leading whitespace/colon, parses optional sign, integer & fraction.
; -----------------------------------------------------------------------------
parse_ascii_double PROC
    mov     rax, rcx
    xorpd   xmm0, xmm0
    xor     r8d, r8d                ; sign flag (0 = +, 1 = -)

@@skip:
    movzx   edx, BYTE PTR [rax]
    cmp     dl, ' '
    je      @@next_skip
    cmp     dl, 9
    je      @@next_skip
    cmp     dl, 10
    je      @@next_skip
    cmp     dl, 13
    je      @@next_skip
    cmp     dl, ':'
    je      @@next_skip
    jmp     @@check_sign
@@next_skip:
    inc     rax
    jmp     @@skip

@@check_sign:
    cmp     dl, '-'
    jne     @@check_plus
    mov     r8d, 1
    inc     rax
    jmp     @@int_loop
@@check_plus:
    cmp     dl, '+'
    jne     @@int_loop
    inc     rax

@@int_loop:
    movzx   edx, BYTE PTR [rax]
    sub     edx, '0'
    cmp     edx, 9
    ja      @@check_dot
    mulsd   xmm0, fTen
    cvtsi2sd xmm1, edx
    addsd   xmm0, xmm1
    inc     rax
    jmp     @@int_loop

@@check_dot:
    cmp     BYTE PTR [rax], '.'
    jne     @@apply_sign
    inc     rax
    movsd   xmm2, fTen              ; divisor = 10.0

@@frac_loop:
    movzx   edx, BYTE PTR [rax]
    sub     edx, '0'
    cmp     edx, 9
    ja      @@apply_sign
    cvtsi2sd xmm1, edx
    divsd   xmm1, xmm2
    addsd   xmm0, xmm1
    mulsd   xmm2, fTen
    inc     rax
    jmp     @@frac_loop

@@apply_sign:
    test    r8d, r8d
    jz      @@done
    mulsd   xmm0, fNegOne
@@done:
    ret
parse_ascii_double ENDP

; -----------------------------------------------------------------------------
; Internal: find_substr(const char *haystack, const char *needle) -> rax or 0
; -----------------------------------------------------------------------------
find_substr PROC
    push    rsi
    push    rdi
    mov     r8, rcx                 ; haystack
@@outer:
    mov     al, BYTE PTR [r8]
    test    al, al
    jz      @@not_found
    mov     rsi, r8
    mov     rdi, rdx                ; needle
@@inner:
    mov     cl, BYTE PTR [rdi]
    test    cl, cl
    jz      @@found
    mov     al, BYTE PTR [rsi]
    test    al, al
    jz      @@not_found
    cmp     al, cl
    jne     @@next_outer
    inc     rsi
    inc     rdi
    jmp     @@inner
@@next_outer:
    inc     r8
    jmp     @@outer
@@found:
    mov     rax, r8
    pop     rdi
    pop     rsi
    ret
@@not_found:
    xor     eax, eax
    pop     rdi
    pop     rsi
    ret
find_substr ENDP

; -----------------------------------------------------------------------------
; void otd_format_double(double val [xmm0], char *out_buf [rdx])
; Formats val with 2 decimal places into out_buf (NUL-terminated).
; -----------------------------------------------------------------------------
otd_format_double PROC
    push    rbx
    push    rdi
    mov     rdi, rdx

    ; Check negative
    comisd  xmm0, fZero
    jae     @@pos
    mov     BYTE PTR [rdi], '-'
    inc     rdi
    mulsd   xmm0, fNegOne
@@pos:
    ; scaled = (int64)(val * 100.0 + 0.5)
    mulsd   xmm0, fHundred
    addsd   xmm0, fHalf
    cvttsd2si rax, xmm0
    test    rax, rax
    jns     @@nonneg
    xor     eax, eax
@@nonneg:
    ; Split into int_part = rax / 100, frac_part = rax % 100
    xor     edx, edx
    mov     rcx, 100
    div     rcx                     ; rax = int_part, rdx = frac_part
    mov     rbx, rdx                ; save frac_part

    ; Convert int_part to ASCII digits (reverse on stack-like temp)
    sub     rsp, 32
    lea     r8, [rsp+31]
    mov     BYTE PTR [r8], 0
    test    rax, rax
    jnz     @@digit_loop
    dec     r8
    mov     BYTE PTR [r8], '0'
    jmp     @@copy_int

@@digit_loop:
    test    rax, rax
    jz      @@copy_int
    xor     edx, edx
    mov     rcx, 10
    div     rcx
    add     dl, '0'
    dec     r8
    mov     BYTE PTR [r8], dl
    jmp     @@digit_loop

@@copy_int:
    mov     al, BYTE PTR [r8]
    test    al, al
    jz      @@write_frac
    mov     BYTE PTR [rdi], al
    inc     rdi
    inc     r8
    jmp     @@copy_int

@@write_frac:
    add     rsp, 32
    mov     BYTE PTR [rdi], '.'
    inc     rdi
    mov     rax, rbx
    xor     edx, edx
    mov     rcx, 10
    div     rcx
    add     al, '0'
    add     dl, '0'
    mov     BYTE PTR [rdi], al
    mov     BYTE PTR [rdi+1], dl
    mov     BYTE PTR [rdi+2], 0

    pop     rdi
    pop     rbx
    ret
otd_format_double ENDP

; -----------------------------------------------------------------------------
; int otd_default_dir(char *out_buf [rcx], DWORD buf_len [edx])
; Returns 0 on success, -1 on failure.
; -----------------------------------------------------------------------------
otd_default_dir PROC FRAME
    push    rbx
    .pushreg rbx
    push    rsi
    .pushreg rsi
    sub     rsp, 40
    .allocstack 40
    .endprolog

    mov     rbx, rcx                ; out_buf
    mov     esi, edx                ; buf_len

    lea     rcx, szEnvLocalAppData
    mov     rdx, rbx
    mov     r8d, esi
    call    GetEnvironmentVariableA
    test    eax, eax
    jz      @@fail

    mov     rcx, rbx
    lea     rdx, szOtdRelPath
    call    lstrcatA
    xor     eax, eax
    jmp     @@done

@@fail:
    mov     eax, -1
@@done:
    add     rsp, 40
    pop     rsi
    pop     rbx
    ret
otd_default_dir ENDP

; -----------------------------------------------------------------------------
; int otd_load_settings(const char *path [rcx], OtdArea *out_area [rdx],
;                       TabletSpec *out_tablet [r8])
; Minimal JSON reader for OpenTabletDriver settings.json.
; Returns 0 on success, -1 on error.
; -----------------------------------------------------------------------------
otd_load_settings PROC FRAME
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
    push    r14
    .pushreg r14
    sub     rsp, 72
    .allocstack 72
    .endprolog

    mov     r12, rdx                ; out_area
    mov     r13, r8                 ; out_tablet
    mov     r14, INVALID_HANDLE_VALUE

    ; Open settings.json
    mov     edx, GENERIC_READ
    mov     r8d, FILE_SHARE_READ
    xor     r9d, r9d
    mov     DWORD PTR [rsp+32], OPEN_EXISTING
    mov     DWORD PTR [rsp+40], FILE_ATTRIBUTE_NORMAL
    mov     QWORD PTR [rsp+48], 0
    call    CreateFileA
    cmp     rax, INVALID_HANDLE_VALUE
    je      @@fail
    mov     r14, rax

    ; Get file size
    mov     rcx, r14
    lea     rdx, [rsp+56]           ; LARGE_INTEGER size
    call    GetFileSizeEx
    test    eax, eax
    jz      @@close_fail
    mov     rbx, QWORD PTR [rsp+56]
    test    rbx, rbx
    jz      @@close_fail
    cmp     rbx, 1048576            ; cap at 1 MB
    ja      @@close_fail

    ; Allocate buffer (size + 1)
    call    GetProcessHeap
    mov     rcx, rax
    mov     edx, HEAP_ZERO_MEMORY
    lea     r8, [rbx+1]
    call    HeapAlloc
    test    rax, rax
    jz      @@close_fail
    mov     rsi, rax                ; json text buffer

    ; Read file
    mov     rcx, r14
    mov     rdx, rsi
    mov     r8d, ebx
    lea     r9, [rsp+64]            ; bytesRead
    mov     QWORD PTR [rsp+32], 0
    call    ReadFile
    mov     rcx, r14
    call    CloseHandle
    mov     r14, INVALID_HANDLE_VALUE

    ; Extract "Tablet": "..."
    test    r13, r13
    jz      @@parse_area
    mov     rcx, rsi
    lea     rdx, szKeyTablet
    call    find_substr
    test    rax, rax
    jz      @@parse_area
    add     rax, 8                  ; skip "Tablet"
@@find_colon_t:
    mov     cl, BYTE PTR [rax]
    test    cl, cl
    jz      @@parse_area
    inc     rax
    cmp     cl, ':'
    jne     @@find_colon_t
@@find_quote_t:
    mov     cl, BYTE PTR [rax]
    test    cl, cl
    jz      @@parse_area
    inc     rax
    cmp     cl, '"'
    jne     @@find_quote_t
    ; Copy tablet name up to 63 chars
    lea     rdi, (TabletSpec PTR [r13]).tablet_name
    mov     ecx, 63
@@copy_tname:
    mov     dl, BYTE PTR [rax]
    test    dl, dl
    jz      @@end_tname
    cmp     dl, '"'
    je      @@end_tname
    mov     BYTE PTR [rdi], dl
    inc     rdi
    inc     rax
    dec     ecx
    jnz     @@copy_tname
@@end_tname:
    mov     BYTE PTR [rdi], 0

@@parse_area:
    test    r12, r12
    jz      @@free_ok

    ; "Width"
    mov     rcx, rsi
    lea     rdx, szKeyWidth
    call    find_substr
    test    rax, rax
    jz      @@try_height
    lea     rcx, [rax+7]
    call    parse_ascii_double
    movsd   (OtdArea PTR [r12]).area_w, xmm0

@@try_height:
    mov     rcx, rsi
    lea     rdx, szKeyHeight
    call    find_substr
    test    rax, rax
    jz      @@try_x
    lea     rcx, [rax+8]
    call    parse_ascii_double
    movsd   (OtdArea PTR [r12]).area_h, xmm0

@@try_x:
    mov     rcx, rsi
    lea     rdx, szKeyX
    call    find_substr
    test    rax, rax
    jz      @@try_y
    lea     rcx, [rax+3]
    call    parse_ascii_double
    movsd   (OtdArea PTR [r12]).center_x, xmm0

@@try_y:
    mov     rcx, rsi
    lea     rdx, szKeyY
    call    find_substr
    test    rax, rax
    jz      @@try_rot
    lea     rcx, [rax+3]
    call    parse_ascii_double
    movsd   (OtdArea PTR [r12]).center_y, xmm0

@@try_rot:
    mov     rcx, rsi
    lea     rdx, szKeyRotation
    call    find_substr
    test    rax, rax
    jz      @@free_ok
    lea     rcx, [rax+10]
    call    parse_ascii_double
    movsd   (OtdArea PTR [r12]).rotation, xmm0

@@free_ok:
    call    GetProcessHeap
    mov     rcx, rax
    xor     edx, edx
    mov     r8, rsi
    call    HeapFree
    xor     eax, eax
    jmp     @@done

@@close_fail:
    cmp     r14, INVALID_HANDLE_VALUE
    je      @@fail
    mov     rcx, r14
    call    CloseHandle
@@fail:
    mov     eax, -1
@@done:
    add     rsp, 72
    pop     r14
    pop     r13
    pop     r12
    pop     rdi
    pop     rsi
    pop     rbx
    ret
otd_load_settings ENDP

; -----------------------------------------------------------------------------
; int otd_export_preset(const char *path [rcx], const OtdArea *area [rdx],
;                       const TabletSpec *tablet [r8])
; Writes an OpenTabletDriver 0.6 JSON preset file. Returns 0 on success, -1 on error.
; -----------------------------------------------------------------------------
otd_export_preset PROC FRAME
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
    sub     rsp, 1120               ; 1024-byte JSON buffer + 32-byte num buf + shadow/args
    .allocstack 1120
    .endprolog

    mov     r12, rcx                ; path
    mov     rsi, rdx                ; area
    mov     r13, r8                 ; tablet
    lea     rdi, [rsp+96]           ; JSON output buffer (1024 bytes)
    mov     BYTE PTR [rdi], 0

    ; Part 1 + Tablet name
    mov     rcx, rdi
    lea     rdx, szPresetPart1
    call    lstrcatA
    test    r13, r13
    jz      @@part2
    mov     rcx, rdi
    lea     rdx, (TabletSpec PTR [r13]).tablet_name
    call    lstrcatA

@@part2:
    mov     rcx, rdi
    lea     rdx, szPresetPart2
    call    lstrcatA
    movsd   xmm0, (OtdArea PTR [rsi]).area_w
    lea     rdx, [rsp+64]
    call    otd_format_double
    mov     rcx, rdi
    lea     rdx, [rsp+64]
    call    lstrcatA

    mov     rcx, rdi
    lea     rdx, szPresetPart3
    call    lstrcatA
    movsd   xmm0, (OtdArea PTR [rsi]).area_h
    lea     rdx, [rsp+64]
    call    otd_format_double
    mov     rcx, rdi
    lea     rdx, [rsp+64]
    call    lstrcatA

    mov     rcx, rdi
    lea     rdx, szPresetPart4
    call    lstrcatA
    movsd   xmm0, (OtdArea PTR [rsi]).center_x
    lea     rdx, [rsp+64]
    call    otd_format_double
    mov     rcx, rdi
    lea     rdx, [rsp+64]
    call    lstrcatA

    mov     rcx, rdi
    lea     rdx, szPresetPart5
    call    lstrcatA
    movsd   xmm0, (OtdArea PTR [rsi]).center_y
    lea     rdx, [rsp+64]
    call    otd_format_double
    mov     rcx, rdi
    lea     rdx, [rsp+64]
    call    lstrcatA

    mov     rcx, rdi
    lea     rdx, szPresetPart6
    call    lstrcatA
    movsd   xmm0, (OtdArea PTR [rsi]).rotation
    lea     rdx, [rsp+64]
    call    otd_format_double
    mov     rcx, rdi
    lea     rdx, [rsp+64]
    call    lstrcatA

    mov     rcx, rdi
    lea     rdx, szPresetPart7
    call    lstrcatA

    ; Write file
    mov     rcx, r12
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
    add     rsp, 1120
    pop     r13
    pop     r12
    pop     rdi
    pop     rsi
    pop     rbx
    ret
otd_export_preset ENDP

; -----------------------------------------------------------------------------
; int otd_lookup_tablet(const char *tsv_path [rcx], const char *tablet_name [rdx],
;                       TabletSpec *out_tablet [r8])
; Looks up tablet_name in tablets.tsv (name\twidth\theight\n).
; Returns 0 if found, -1 otherwise.
; -----------------------------------------------------------------------------
otd_lookup_tablet PROC FRAME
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
    push    r14
    .pushreg r14
    sub     rsp, 72
    .allocstack 72
    .endprolog

    mov     r12, rdx                ; tablet_name
    mov     r13, r8                 ; out_tablet
    mov     r14, INVALID_HANDLE_VALUE

    mov     edx, GENERIC_READ
    mov     r8d, FILE_SHARE_READ
    xor     r9d, r9d
    mov     DWORD PTR [rsp+32], OPEN_EXISTING
    mov     DWORD PTR [rsp+40], FILE_ATTRIBUTE_NORMAL
    mov     QWORD PTR [rsp+48], 0
    call    CreateFileA
    cmp     rax, INVALID_HANDLE_VALUE
    je      @@fail
    mov     r14, rax

    mov     rcx, r14
    lea     rdx, [rsp+56]
    call    GetFileSizeEx
    test    eax, eax
    jz      @@close_fail
    mov     rbx, QWORD PTR [rsp+56]
    test    rbx, rbx
    jz      @@close_fail

    call    GetProcessHeap
    mov     rcx, rax
    mov     edx, HEAP_ZERO_MEMORY
    lea     r8, [rbx+1]
    call    HeapAlloc
    test    rax, rax
    jz      @@close_fail
    mov     rsi, rax

    mov     rcx, r14
    mov     rdx, rsi
    mov     r8d, ebx
    lea     r9, [rsp+64]
    mov     QWORD PTR [rsp+32], 0
    call    ReadFile
    mov     rcx, r14
    call    CloseHandle
    mov     r14, INVALID_HANDLE_VALUE

    ; Find tablet_name in buffer
    mov     rcx, rsi
    mov     rdx, r12
    call    find_substr
    test    rax, rax
    jz      @@free_fail

    ; Advance to first tab
@@find_tab1:
    mov     cl, BYTE PTR [rax]
    test    cl, cl
    jz      @@free_fail
    cmp     cl, 10
    je      @@free_fail
    inc     rax
    cmp     cl, 9
    jne     @@find_tab1

    ; Parse width_mm
    mov     rdi, rax
    mov     rcx, rdi
    call    parse_ascii_double
    movsd   (TabletSpec PTR [r13]).width_mm, xmm0

    ; Advance to second tab
@@find_tab2:
    mov     cl, BYTE PTR [rdi]
    test    cl, cl
    jz      @@free_fail
    cmp     cl, 10
    je      @@free_fail
    inc     rdi
    cmp     cl, 9
    jne     @@find_tab2

    ; Parse height_mm
    mov     rcx, rdi
    call    parse_ascii_double
    movsd   (TabletSpec PTR [r13]).height_mm, xmm0

    call    GetProcessHeap
    mov     rcx, rax
    xor     edx, edx
    mov     r8, rsi
    call    HeapFree
    xor     eax, eax
    jmp     @@done

@@free_fail:
    call    GetProcessHeap
    mov     rcx, rax
    xor     edx, edx
    mov     r8, rsi
    call    HeapFree
    jmp     @@fail

@@close_fail:
    cmp     r14, INVALID_HANDLE_VALUE
    je      @@fail
    mov     rcx, r14
    call    CloseHandle
@@fail:
    mov     eax, -1
@@done:
    add     rsp, 72
    pop     r14
    pop     r13
    pop     r12
    pop     rdi
    pop     rsi
    pop     rbx
    ret
otd_lookup_tablet ENDP

END