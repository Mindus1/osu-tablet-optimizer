; =============================================================================
; beatmap.asm - .osu text parser (CS, OD, AR, StackLeniency, HitObjects)
; Target: Windows x86-64 MASM (ml64.exe), Win64 ABI
; =============================================================================

BEATMAP_ASM_IMPL EQU 1
INCLUDE common.inc

SEC_NONE        EQU 0
SEC_GENERAL     EQU 1
SEC_METADATA    EQU 2
SEC_DIFFICULTY  EQU 3
SEC_HITOBJECTS  EQU 4

.CONST
DEF_CS          REAL8 5.0
DEF_OD          REAL8 5.0
DEF_AR          REAL8 5.0
DEF_STACK       REAL8 0.7
BM_TEN_F64      REAL8 10.0
BM_NEG_ONE      REAL8 -1.0

str_sec_gen     BYTE "[General]", 0
str_sec_meta    BYTE "[Metadata]", 0
str_sec_diff    BYTE "[Difficulty]", 0
str_sec_ho      BYTE "[HitObjects]", 0
str_key_title   BYTE "Title:", 0
str_key_stack   BYTE "StackLeniency:", 0
str_key_cs      BYTE "CircleSize:", 0
str_key_od      BYTE "OverallDifficulty:", 0
str_key_ar      BYTE "ApproachRate:", 0

.CODE

; -----------------------------------------------------------------------------
; Helper: starts_with(rsi = line, rdi = prefix) -> eax (1 if match, 0 else)
; If matched, rdx = pointer right after prefix.
; -----------------------------------------------------------------------------
starts_with PROC
    mov     rdx, rsi
    mov     r8, rdi
@loop:
    mov     al, BYTE PTR [r8]
    test    al, al
    jz      @match
    cmp     al, BYTE PTR [rdx]
    jne     @no
    inc     rdx
    inc     r8
    jmp     @loop
@match:
    mov     eax, 1
    ret
@no:
    xor     eax, eax
    ret
starts_with ENDP

; -----------------------------------------------------------------------------
; Helper: parse_f64_str(rsi = ptr, r15 = end) -> xmm0, updates rsi
; -----------------------------------------------------------------------------
parse_f64_str PROC
    ; Skip leading spaces/tabs
@skip_ws:
    cmp     rsi, r15
    jae     @zero_ret
    movzx   eax, BYTE PTR [rsi]
    cmp     al, ' '
    je      @ws_inc
    cmp     al, 9
    je      @ws_inc
    jmp     @parse
@ws_inc:
    inc     rsi
    jmp     @skip_ws
@zero_ret:
    xorpd   xmm0, xmm0
    ret
@parse:
    xorpd   xmm0, xmm0
    xor     r8d, r8d
    cmp     al, '-'
    jne     @int_loop
    mov     r8d, 1
    inc     rsi
@int_loop:
    cmp     rsi, r15
    jae     @apply_sign
    movzx   eax, BYTE PTR [rsi]
    cmp     al, '.'
    je      @frac
    sub     eax, '0'
    cmp     eax, 9
    ja      @apply_sign
    mulsd   xmm0, BM_TEN_F64
    cvtsi2sd xmm1, eax
    addsd   xmm0, xmm1
    inc     rsi
    jmp     @int_loop
@frac:
    inc     rsi
    movsd   xmm2, BM_TEN_F64
@frac_loop:
    cmp     rsi, r15
    jae     @apply_sign
    movzx   eax, BYTE PTR [rsi]
    sub     eax, '0'
    cmp     eax, 9
    ja      @apply_sign
    cvtsi2sd xmm1, eax
    divsd   xmm1, xmm2
    addsd   xmm0, xmm1
    mulsd   xmm2, BM_TEN_F64
    inc     rsi
    jmp     @frac_loop
@apply_sign:
    test    r8d, r8d
    jz      @done
    mulsd   xmm0, BM_NEG_ONE
@done:
    ret
parse_f64_str ENDP

; -----------------------------------------------------------------------------
; int beatmap_parse_mem(const uint8_t *buf, uint64_t len, BeatmapData *out_map)
;   rcx = buf, rdx = len, r8 = out_map
; Returns 0 on success, -1 on error.
; -----------------------------------------------------------------------------
PUBLIC beatmap_parse_mem
beatmap_parse_mem PROC
    push    rbx
    push    rsi
    push    rdi
    push    r12
    push    r13
    push    r14
    push    r15
    sub     rsp, 64

    mov     r12, rcx                    ; buf
    lea     r13, [rcx + rdx]            ; buf_end
    mov     rbx, r8                     ; BeatmapData*

    ; Zero BeatmapData
    mov     rdi, rbx
    mov     rcx, SIZEOF BeatmapData
    xor     eax, eax
    rep     stosb

    ; Set defaults
    movsd   xmm0, DEF_CS
    movsd   (BeatmapData PTR [rbx]).circle_size, xmm0
    movsd   xmm0, DEF_OD
    movsd   (BeatmapData PTR [rbx]).overall_diff, xmm0
    movsd   xmm0, DEF_AR
    movsd   (BeatmapData PTR [rbx]).approach_rate, xmm0
    movsd   xmm0, DEF_STACK
    movsd   (BeatmapData PTR [rbx]).stack_leniency, xmm0

    ; Allocate HitObject array (8192 objects)
    call    GetProcessHeap
    mov     rcx, rax
    xor     edx, edx
    mov     r8, 8192 * SIZEOF HitObject
    call    HeapAlloc
    test    rax, rax
    jz      @fail

    mov     (BeatmapData PTR [rbx]).objects_ptr, rax
    mov     DWORD PTR (BeatmapData PTR [rbx]).object_cap, 8192
    mov     DWORD PTR (BeatmapData PTR [rbx]).object_count, 0

    xor     r14d, r14d                  ; current section = SEC_NONE
    mov     rsi, r12                    ; cursor

@line_loop:
    cmp     rsi, r13
    jae     @done_ok

    ; Skip leading whitespace / CR / LF
    movzx   eax, BYTE PTR [rsi]
    cmp     al, 13
    je      @next_char
    cmp     al, 10
    je      @next_char
    cmp     al, ' '
    je      @next_char
    cmp     al, 9
    je      @next_char

    ; Find end of line (r15)
    mov     r15, rsi
@find_eol:
    cmp     r15, r13
    jae     @got_line
    mov     al, BYTE PTR [r15]
    cmp     al, 10
    je      @got_line
    cmp     al, 13
    je      @got_line
    inc     r15
    jmp     @find_eol

@next_char:
    inc     rsi
    jmp     @line_loop

@got_line:
    ; Check if section header '['
    cmp     BYTE PTR [rsi], '['
    jne     @not_section

    lea     rdi, str_sec_gen
    call    starts_with
    test    eax, eax
    jnz     @set_gen

    lea     rdi, str_sec_meta
    call    starts_with
    test    eax, eax
    jnz     @set_meta

    lea     rdi, str_sec_diff
    call    starts_with
    test    eax, eax
    jnz     @set_diff

    lea     rdi, str_sec_ho
    call    starts_with
    test    eax, eax
    jnz     @set_ho

    mov     r14d, SEC_NONE
    jmp     @advance_line

@set_gen:
    mov     r14d, SEC_GENERAL
    jmp     @advance_line
@set_meta:
    mov     r14d, SEC_METADATA
    jmp     @advance_line
@set_diff:
    mov     r14d, SEC_DIFFICULTY
    jmp     @advance_line
@set_ho:
    mov     r14d, SEC_HITOBJECTS
    jmp     @advance_line

@not_section:
    cmp     r14d, SEC_GENERAL
    je      @parse_gen
    cmp     r14d, SEC_METADATA
    je      @parse_meta
    cmp     r14d, SEC_DIFFICULTY
    je      @parse_diff
    cmp     r14d, SEC_HITOBJECTS
    je      @parse_ho
    jmp     @advance_line

@parse_gen:
    lea     rdi, str_key_stack
    call    starts_with
    test    eax, eax
    jz      @advance_line
    mov     rsi, rdx
    call    parse_f64_str
    movsd   (BeatmapData PTR [rbx]).stack_leniency, xmm0
    jmp     @advance_line

@parse_meta:
    lea     rdi, str_key_title
    call    starts_with
    test    eax, eax
    jz      @advance_line
    ; Copy title up to 127 chars
    mov     rsi, rdx
    lea     rdi, (BeatmapData PTR [rbx]).map_title
    xor     ecx, ecx
@copy_title:
    cmp     rsi, r15
    jae     @title_end
    cmp     ecx, 127
    jae     @title_end
    mov     al, BYTE PTR [rsi]
    mov     BYTE PTR [rdi + rcx], al
    inc     rsi
    inc     ecx
    jmp     @copy_title
@title_end:
    mov     BYTE PTR [rdi + rcx], 0
    jmp     @advance_line

@parse_diff:
    lea     rdi, str_key_cs
    call    starts_with
    test    eax, eax
    jz      @diff_od
    mov     rsi, rdx
    call    parse_f64_str
    movsd   (BeatmapData PTR [rbx]).circle_size, xmm0
    jmp     @advance_line
@diff_od:
    lea     rdi, str_key_od
    call    starts_with
    test    eax, eax
    jz      @diff_ar
    mov     rsi, rdx
    call    parse_f64_str
    movsd   (BeatmapData PTR [rbx]).overall_diff, xmm0
    jmp     @advance_line
@diff_ar:
    lea     rdi, str_key_ar
    call    starts_with
    test    eax, eax
    jz      @advance_line
    mov     rsi, rdx
    call    parse_f64_str
    movsd   (BeatmapData PTR [rbx]).approach_rate, xmm0
    jmp     @advance_line

@parse_ho:
    ; x,y,time,type,...
    mov     eax, (BeatmapData PTR [rbx]).object_count
    cmp     eax, (BeatmapData PTR [rbx]).object_cap
    jae     @advance_line

    call    parse_f64_str               ; xmm0 = x
    movsd   REAL8 PTR [rsp+32], xmm0
    cmp     rsi, r15
    jae     @advance_line
    cmp     BYTE PTR [rsi], ','
    jne     @advance_line
    inc     rsi

    call    parse_f64_str               ; xmm0 = y
    movsd   REAL8 PTR [rsp+40], xmm0
    cmp     rsi, r15
    jae     @advance_line
    cmp     BYTE PTR [rsi], ','
    jne     @advance_line
    inc     rsi

    call    parse_f64_str               ; xmm0 = time_ms
    movsd   REAL8 PTR [rsp+48], xmm0
    cmp     rsi, r15
    jae     @advance_line
    cmp     BYTE PTR [rsi], ','
    jne     @advance_line
    inc     rsi

    call    parse_f64_str               ; xmm0 = type
    cvttsd2si eax, xmm0
    and     eax, 1                      ; is_circle = (type & 1)

    mov     ecx, (BeatmapData PTR [rbx]).object_count
    imul    rcx, rcx, SIZEOF HitObject
    add     rcx, (BeatmapData PTR [rbx]).objects_ptr
    movsd   xmm0, REAL8 PTR [rsp+48]
    movsd   (HitObject PTR [rcx]).time_ms, xmm0
    movsd   xmm0, REAL8 PTR [rsp+32]
    movsd   (HitObject PTR [rcx]).x, xmm0
    movsd   xmm0, REAL8 PTR [rsp+40]
    movsd   (HitObject PTR [rcx]).y, xmm0
    mov     (HitObject PTR [rcx]).is_circle, eax
    mov     DWORD PTR (HitObject PTR [rcx]).stacked, 0
    inc     DWORD PTR (BeatmapData PTR [rbx]).object_count

@advance_line:
    mov     rsi, r15
    jmp     @line_loop

@done_ok:
    xor     eax, eax
    jmp     @epilogue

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
beatmap_parse_mem ENDP

; -----------------------------------------------------------------------------
; int beatmap_parse_file(const char *path, BeatmapData *out_map)
;   rcx = path, rdx = out_map
; -----------------------------------------------------------------------------
PUBLIC beatmap_parse_file
beatmap_parse_file PROC
    push    rbx
    push    rsi
    push    rdi
    push    r12
    push    r13
    sub     rsp, 88

    mov     rsi, rcx
    mov     rbx, rdx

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
    mov     r12, rax

    mov     rcx, r12
    lea     rdx, [rsp+64]
    call    GetFileSizeEx
    test    eax, eax
    jz      @fail_close
    mov     r13, QWORD PTR [rsp+64]
    test    r13, r13
    jle     @fail_close

    call    GetProcessHeap
    mov     [rsp+72], rax
    mov     rcx, rax
    xor     edx, edx
    mov     r8, r13
    call    HeapAlloc
    test    rax, rax
    jz      @fail_close
    mov     rdi, rax

    mov     rcx, r12
    mov     rdx, rdi
    mov     r8d, r13d
    lea     r9, [rsp+80]
    mov     QWORD PTR [rsp+32], 0
    call    ReadFile
    mov     [rsp+56], eax

    mov     rcx, r12
    call    CloseHandle

    cmp     DWORD PTR [rsp+56], 0
    je      @fail_free

    mov     rcx, rdi
    mov     rdx, r13
    mov     r8, rbx
    call    beatmap_parse_mem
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
beatmap_parse_file ENDP

; -----------------------------------------------------------------------------
; void beatmap_free(BeatmapData *map)
; -----------------------------------------------------------------------------
PUBLIC beatmap_free
beatmap_free PROC
    push    rbx
    sub     rsp, 32
    mov     rbx, rcx
    test    rbx, rbx
    jz      @done
    mov     r8, (BeatmapData PTR [rbx]).objects_ptr
    test    r8, r8
    jz      @done
    call    GetProcessHeap
    mov     rcx, rax
    xor     edx, edx
    mov     r8, (BeatmapData PTR [rbx]).objects_ptr
    call    HeapFree
    mov     QWORD PTR (BeatmapData PTR [rbx]).objects_ptr, 0
    mov     DWORD PTR (BeatmapData PTR [rbx]).object_count, 0
    mov     DWORD PTR (BeatmapData PTR [rbx]).object_cap, 0
@done:
    add     rsp, 32
    pop     rbx
    ret
beatmap_free ENDP

END