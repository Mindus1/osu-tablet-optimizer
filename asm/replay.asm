; =============================================================================
; replay.asm - .osr binary parser (ULEB128, header, mods, LZMA frame stream)
; Target: Windows x86-64 MASM (ml64.exe), Win64 ABI
; =============================================================================

REPLAY_ASM_IMPL EQU 1
INCLUDE common.inc

.CONST
TICKS_AT_UNIX_EPOCH QWORD 621355968000000000
TICKS_PER_MS        QWORD 10000
TEN_F64             REAL8 10.0
NEG_ONE_F64         REAL8 -1.0

.CODE

; -----------------------------------------------------------------------------
; Helper: read_uleb128(rsi = ptr, r15 = end) -> rax = value, updates rsi
; -----------------------------------------------------------------------------
read_uleb128 PROC
    xor     rax, rax
    xor     ecx, ecx
@loop:
    cmp     rsi, r15
    jae     @done
    movzx   edx, BYTE PTR [rsi]
    inc     rsi
    mov     r8d, edx
    and     r8d, 7Fh
    shl     r8, cl
    or      rax, r8
    test    edx, 80h
    jz      @done
    add     ecx, 7
    cmp     ecx, 63
    jb      @loop
@done:
    ret
read_uleb128 ENDP

; -----------------------------------------------------------------------------
; Helper: read_osu_string(rsi = ptr, r15 = end, rdi = dst_buf, r9 = dst_cap)
; Copies NUL-terminated string into rdi (if rdi != 0), updates rsi
; -----------------------------------------------------------------------------
read_osu_string PROC
    cmp     rsi, r15
    jae     @empty
    movzx   eax, BYTE PTR [rsi]
    inc     rsi
    cmp     al, 0Bh
    jne     @empty
    call    read_uleb128                ; rax = byte length
    mov     rcx, rax
    ; Clamp against remaining input
    mov     rdx, r15
    sub     rdx, rsi
    cmp     rcx, rdx
    jbe     @len_ok
    mov     rcx, rdx
@len_ok:
    test    rdi, rdi
    jz      @skip_only
    ; Copy min(rcx, r9-1) bytes
    mov     r8, r9
    dec     r8
    mov     r10, rcx
    cmp     r10, r8
    jbe     @copy_loop
    mov     r10, r8
@copy_loop:
    xor     r11, r11
@cl:
    cmp     r11, r10
    jae     @term
    mov     al, BYTE PTR [rsi + r11]
    mov     BYTE PTR [rdi + r11], al
    inc     r11
    jmp     @cl
@term:
    mov     BYTE PTR [rdi + r10], 0
@skip_only:
    add     rsi, rcx
    ret
@empty:
    test    rdi, rdi
    jz      @ret_empty
    mov     BYTE PTR [rdi], 0
@ret_empty:
    ret
read_osu_string ENDP

; -----------------------------------------------------------------------------
; Helper: parse_i64_ascii(rsi = ptr, r15 = end) -> rax = signed int, updates rsi
; -----------------------------------------------------------------------------
parse_i64_ascii PROC
    xor     rax, rax
    xor     r8d, r8d                    ; neg flag
    cmp     rsi, r15
    jae     @done
    movzx   edx, BYTE PTR [rsi]
    cmp     dl, '-'
    jne     @loop
    mov     r8d, 1
    inc     rsi
@loop:
    cmp     rsi, r15
    jae     @apply_sign
    movzx   edx, BYTE PTR [rsi]
    sub     edx, '0'
    cmp     edx, 9
    ja      @apply_sign
    imul    rax, rax, 10
    add     rax, rdx
    inc     rsi
    jmp     @loop
@apply_sign:
    test    r8d, r8d
    jz      @done
    neg     rax
@done:
    ret
parse_i64_ascii ENDP

; -----------------------------------------------------------------------------
; Helper: parse_f32_ascii(rsi = ptr, r15 = end) -> xmm0 (float), updates rsi
; -----------------------------------------------------------------------------
parse_f32_ascii PROC
    xorpd   xmm0, xmm0
    xor     r8d, r8d                    ; neg flag
    cmp     rsi, r15
    jae     @done
    movzx   edx, BYTE PTR [rsi]
    cmp     dl, '-'
    jne     @int_loop
    mov     r8d, 1
    inc     rsi
@int_loop:
    cmp     rsi, r15
    jae     @apply_sign
    movzx   edx, BYTE PTR [rsi]
    cmp     dl, '.'
    je      @frac_start
    sub     edx, '0'
    cmp     edx, 9
    ja      @apply_sign
    mulsd   xmm0, TEN_F64
    cvtsi2sd xmm1, edx
    addsd   xmm0, xmm1
    inc     rsi
    jmp     @int_loop
@frac_start:
    inc     rsi
    movsd   xmm2, TEN_F64               ; divisor = 10.0
@frac_loop:
    cmp     rsi, r15
    jae     @apply_sign
    movzx   edx, BYTE PTR [rsi]
    sub     edx, '0'
    cmp     edx, 9
    ja      @apply_sign
    cvtsi2sd xmm1, edx
    divsd   xmm1, xmm2
    addsd   xmm0, xmm1
    mulsd   xmm2, TEN_F64
    inc     rsi
    jmp     @frac_loop
@apply_sign:
    test    r8d, r8d
    jz      @done
    mulsd   xmm0, NEG_ONE_F64
@done:
    cvtsd2ss xmm0, xmm0
    ret
parse_f32_ascii ENDP

; -----------------------------------------------------------------------------
; int replay_parse_mem(const uint8_t *buf, uint64_t len, ReplayData *out_replay)
;   rcx = buf, rdx = len, r8 = out_replay
; Returns 0 on success, -1 on error.
; -----------------------------------------------------------------------------
PUBLIC replay_parse_mem
replay_parse_mem PROC
    push    rbx
    push    rsi
    push    rdi
    push    r12
    push    r13
    push    r14
    push    r15
    sub     rsp, 64

    mov     rsi, rcx                    ; current read ptr
    lea     r15, [rcx + rdx]            ; end ptr
    mov     rbx, r8                     ; ReplayData*

    ; Zero out ReplayData
    mov     rdi, rbx
    mov     rcx, SIZEOF ReplayData
    xor     eax, eax
    rep     stosb

    ; Need at least 5 bytes for mode + version
    mov     rax, r15
    sub     rax, rsi
    cmp     rax, 5
    jb      @fail

    ; u8 mode
    movzx   eax, BYTE PTR [rsi]
    inc     rsi
    mov     (ReplayData PTR [rbx]).mode, eax

    ; i32 version
    mov     eax, DWORD PTR [rsi]
    add     rsi, 4
    mov     (ReplayData PTR [rbx]).version, eax

    ; string beatmap_md5
    lea     rdi, (ReplayData PTR [rbx]).beatmap_md5
    mov     r9, 36
    call    read_osu_string

    ; string player
    lea     rdi, (ReplayData PTR [rbx]).player
    mov     r9, 64
    call    read_osu_string

    ; string replay_md5 (skip)
    xor     rdi, rdi
    xor     r9, r9
    call    read_osu_string

    ; Check remaining >= 23 bytes (6*u16 + i32 + u16 + u8 + u32)
    mov     rax, r15
    sub     rax, rsi
    cmp     rax, 23
    jb      @fail

    movzx   eax, WORD PTR [rsi]
    mov     (ReplayData PTR [rbx]).count_300, ax
    movzx   eax, WORD PTR [rsi+2]
    mov     (ReplayData PTR [rbx]).count_100, ax
    movzx   eax, WORD PTR [rsi+4]
    mov     (ReplayData PTR [rbx]).count_50, ax
    ; skip geki (+6), katu (+8)
    movzx   eax, WORD PTR [rsi+10]
    mov     (ReplayData PTR [rbx]).count_miss, ax
    ; skip score (+12..+15), max_combo (+16..+17), perfect (+18)
    mov     eax, DWORD PTR [rsi+19]
    mov     (ReplayData PTR [rbx]).legacy_mods, eax
    add     rsi, 23

    ; string life_bar (skip)
    xor     rdi, rdi
    xor     r9, r9
    call    read_osu_string

    ; Check remaining >= 12 bytes (i64 ticks + i32 lzma_len)
    mov     rax, r15
    sub     rax, rsi
    cmp     rax, 12
    jb      @fail

    ; i64 ticks -> played_at_ms
    mov     rax, QWORD PTR [rsi]
    add     rsi, 8
    sub     rax, TICKS_AT_UNIX_EPOCH
    cqo
    idiv    TICKS_PER_MS
    mov     (ReplayData PTR [rbx]).played_at_ms, rax

    ; i32 lzma_len
    mov     r12d, DWORD PTR [rsi]
    add     rsi, 4
    test    r12d, r12d
    jle     @done_ok                    ; no frames

    ; Verify lzma_len fits in remaining buffer
    mov     rax, r15
    sub     rax, rsi
    cmp     r12, rax
    ja      @fail

    ; Allocate 4 MB buffer for decompressed replay text
    call    GetProcessHeap
    mov     r13, rax                    ; hHeap
    mov     rcx, r13
    xor     edx, edx
    mov     r8, 4194304                 ; 4 MB
    call    HeapAlloc
    test    rax, rax
    jz      @fail
    mov     r14, rax                    ; r14 = decompressed text buf

    ; Call lzma_decompress(rsi, r12, r14, 4194304)
    mov     rcx, rsi
    mov     rdx, r12
    mov     r8, r14
    mov     r9, 4194304
    call    lzma_decompress
    cmp     rax, 0
    jle     @free_text_fail

    ; Allocate initial ReplayFrame array (65536 frames)
    mov     [rsp+40], rax               ; save decompressed length
    mov     rcx, r13
    xor     edx, edx
    mov     r8, 65536 * SIZEOF ReplayFrame
    call    HeapAlloc
    test    rax, rax
    jz      @free_text_fail

    mov     (ReplayData PTR [rbx]).frames_ptr, rax
    mov     DWORD PTR (ReplayData PTR [rbx]).frame_cap, 65536
    mov     DWORD PTR (ReplayData PTR [rbx]).frame_count, 0

    ; Parse ASCII frames: w|x|y|z,
    mov     rsi, r14                    ; text ptr
    mov     rax, [rsp+40]
    lea     r15, [r14 + rax]            ; text end
    xor     r12, r12                    ; running time_ms = 0

@frame_loop:
    cmp     rsi, r15
    jae     @frames_done
    mov     eax, (ReplayData PTR [rbx]).frame_count
    cmp     eax, (ReplayData PTR [rbx]).frame_cap
    jae     @frames_done

    ; Parse delta_t
    call    parse_i64_ascii
    mov     [rsp+48], rax               ; delta_t

    ; Expect '|'
    cmp     rsi, r15
    jae     @frames_done
    cmp     BYTE PTR [rsi], '|'
    jne     @skip_to_comma
    inc     rsi

    ; Parse x
    call    parse_f32_ascii
    movss   DWORD PTR [rsp+56], xmm0

    cmp     rsi, r15
    jae     @frames_done
    cmp     BYTE PTR [rsi], '|'
    jne     @skip_to_comma
    inc     rsi

    ; Parse y
    call    parse_f32_ascii
    movss   DWORD PTR [rsp+60], xmm0

    cmp     rsi, r15
    jae     @frames_done
    cmp     BYTE PTR [rsi], '|'
    jne     @skip_to_comma
    inc     rsi

    ; Parse keys
    call    parse_i64_ascii
    mov     edx, eax                    ; keys

    ; Advance past ','
    cmp     rsi, r15
    jae     @store_frame
    cmp     BYTE PTR [rsi], ','
    jne     @store_frame
    inc     rsi

@store_frame:
    ; Skip seed frame (delta_t == -12345)
    mov     rax, [rsp+48]
    cmp     rax, -12345
    je      @frame_loop

    add     r12, rax                    ; time_ms += delta_t

    mov     ecx, (ReplayData PTR [rbx]).frame_count
    imul    rcx, rcx, SIZEOF ReplayFrame
    add     rcx, (ReplayData PTR [rbx]).frames_ptr
    mov     (ReplayFrame PTR [rcx]).time_ms, r12
    mov     eax, DWORD PTR [rsp+56]
    mov     DWORD PTR (ReplayFrame PTR [rcx]).x, eax
    mov     eax, DWORD PTR [rsp+60]
    mov     DWORD PTR (ReplayFrame PTR [rcx]).y, eax
    mov     (ReplayFrame PTR [rcx]).keys, edx
    inc     DWORD PTR (ReplayData PTR [rbx]).frame_count
    jmp     @frame_loop

@skip_to_comma:
    cmp     rsi, r15
    jae     @frames_done
    mov     al, BYTE PTR [rsi]
    inc     rsi
    cmp     al, ','
    jne     @skip_to_comma
    jmp     @frame_loop

@frames_done:
    mov     rcx, r13
    xor     edx, edx
    mov     r8, r14
    call    HeapFree

@done_ok:
    xor     eax, eax
    jmp     @epilogue

@free_text_fail:
    mov     rcx, r13
    xor     edx, edx
    mov     r8, r14
    call    HeapFree
@fail:
    mov     eax, -1

@epilogue:
    add     rsp, 64
    pop     r15
    pop     r14
    pop     r13
    pop     r12
    pop     rdi
    pop     rsi
    pop     rbx
    ret
replay_parse_mem ENDP

; -----------------------------------------------------------------------------
; int replay_parse_file(const char *path, ReplayData *out_replay)
;   rcx = path, rdx = out_replay
; Returns 0 on success, -1 on error.
; -----------------------------------------------------------------------------
PUBLIC replay_parse_file
replay_parse_file PROC
    push    rbx
    push    rsi
    push    rdi
    push    r12
    push    r13
    sub     rsp, 88                     ; shadow (32) + args + locals

    mov     rsi, rcx                    ; path
    mov     rbx, rdx                    ; out_replay

    ; CreateFileA(path, GENERIC_READ, FILE_SHARE_READ, NULL, OPEN_EXISTING, FILE_ATTRIBUTE_NORMAL, NULL)
    mov     rcx, rsi
    mov     edx, GENERIC_READ
    mov     r8d, FILE_SHARE_READ
    xor     r9d, r9d
    mov     DWORD PTR [rsp+32], OPEN_EXISTING
    mov     DWORD PTR [rsp+40], FILE_ATTRIBUTE_NORMAL
    mov     QWORD PTR [rsp+48], 0
    call    CreateFileA
    cmp     rax, INVALID_HANDLE_VALUE
    je      @fail_open
    mov     r12, rax                    ; hFile

    ; GetFileSizeEx(hFile, &size)
    mov     rcx, r12
    lea     rdx, [rsp+64]
    call    GetFileSizeEx
    test    eax, eax
    jz      @fail_close
    mov     r13, QWORD PTR [rsp+64]     ; file_size
    test    r13, r13
    jle     @fail_close

    ; Allocate buffer
    call    GetProcessHeap
    mov     [rsp+72], rax               ; hHeap
    mov     rcx, rax
    xor     edx, edx
    mov     r8, r13
    call    HeapAlloc
    test    rax, rax
    jz      @fail_close
    mov     rdi, rax                    ; buf

    ; ReadFile(hFile, buf, file_size, &bytes_read, NULL)
    mov     rcx, r12
    mov     rdx, rdi
    mov     r8d, r13d
    lea     r9, [rsp+80]
    mov     QWORD PTR [rsp+32], 0
    call    ReadFile
    mov     [rsp+56], eax               ; save ok

    mov     rcx, r12
    call    CloseHandle

    cmp     DWORD PTR [rsp+56], 0
    je      @fail_free

    ; Parse from memory
    mov     rcx, rdi
    mov     rdx, r13
    mov     r8, rbx
    call    replay_parse_mem
    mov     [rsp+56], eax

    mov     rcx, [rsp+72]
    xor     edx, edx
    mov     r8, rdi
    call    HeapFree

    mov     eax, [rsp+56]
    jmp     @epilogue

@fail_free:
    mov     rcx, [rsp+72]
    xor     edx, edx
    mov     r8, rdi
    call    HeapFree
    jmp     @fail_open

@fail_close:
    mov     rcx, r12
    call    CloseHandle
@fail_open:
    mov     eax, -1

@epilogue:
    add     rsp, 88
    pop     r13
    pop     r12
    pop     rdi
    pop     rsi
    pop     rbx
    ret
replay_parse_file ENDP

; -----------------------------------------------------------------------------
; void replay_free(ReplayData *replay)
;   rcx = replay
; -----------------------------------------------------------------------------
PUBLIC replay_free
replay_free PROC
    push    rbx
    sub     rsp, 32
    mov     rbx, rcx
    test    rbx, rbx
    jz      @done
    mov     r8, (ReplayData PTR [rbx]).frames_ptr
    test    r8, r8
    jz      @done
    call    GetProcessHeap
    mov     rcx, rax
    xor     edx, edx
    mov     r8, (ReplayData PTR [rbx]).frames_ptr
    call    HeapFree
    mov     QWORD PTR (ReplayData PTR [rbx]).frames_ptr, 0
    mov     DWORD PTR (ReplayData PTR [rbx]).frame_count, 0
    mov     DWORD PTR (ReplayData PTR [rbx]).frame_cap, 0
@done:
    add     rsp, 32
    pop     rbx
    ret
replay_free ENDP

END