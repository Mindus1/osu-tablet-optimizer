; =============================================================================
; lzma.asm - Pure x86-64 LZMA1 range decoder for .osr replay frame streams
; Target: Windows x86-64 MASM (ml64.exe), Win64 ABI
; =============================================================================

LZMA_ASM_IMPL EQU 1
INCLUDE common.inc

LZMA_BASE_SIZE      EQU 1846
LZMA_LIT_SIZE       EQU 768

PROB_IS_MATCH       EQU 0
PROB_IS_REP         EQU 192
PROB_IS_REP_G0      EQU 204
PROB_IS_REP_G1      EQU 216
PROB_IS_REP_G2      EQU 228
PROB_IS_REP0_LONG   EQU 240
PROB_POS_SLOT       EQU 432
PROB_SPEC_POS       EQU 688
PROB_ALIGN          EQU 803
PROB_LEN_CODER      EQU 819
PROB_REP_LEN_CODER  EQU 1333
PROB_LITERAL        EQU 1846

LzmaCtx STRUCT 8
    src_ptr         QWORD ?
    src_end         QWORD ?
    dst_ptr         QWORD ?
    dst_cap         QWORD ?
    dst_pos         QWORD ?
    out_size        QWORD ?
    probs           QWORD ?
    hHeap           QWORD ?
    rc_range        DWORD ?
    rc_code         DWORD ?
    lc              DWORD ?
    lp              DWORD ?
    pb              DWORD ?
    lp_mask         DWORD ?
    pb_mask         DWORD ?
    state           DWORD ?
    rep0            DWORD ?
    rep1            DWORD ?
    rep2            DWORD ?
    rep3            DWORD ?
LzmaCtx ENDS

.CODE

; -----------------------------------------------------------------------------
; rc_normalize(LzmaCtx *rbx)
; -----------------------------------------------------------------------------
rc_normalize PROC
    mov     eax, (LzmaCtx PTR [rbx]).rc_range
    cmp     eax, 01000000h
    jae     @done
    shl     eax, 8
    mov     (LzmaCtx PTR [rbx]).rc_range, eax
    mov     eax, (LzmaCtx PTR [rbx]).rc_code
    shl     eax, 8
    mov     rdx, (LzmaCtx PTR [rbx]).src_ptr
    cmp     rdx, (LzmaCtx PTR [rbx]).src_end
    jae     @eof_byte
    movzx   ecx, BYTE PTR [rdx]
    inc     rdx
    mov     (LzmaCtx PTR [rbx]).src_ptr, rdx
    or      eax, ecx
@eof_byte:
    mov     (LzmaCtx PTR [rbx]).rc_code, eax
@done:
    ret
rc_normalize ENDP

; -----------------------------------------------------------------------------
; rc_decode_bit(LzmaCtx *rbx, WORD *prob in r8) -> eax (0/1)
; -----------------------------------------------------------------------------
rc_decode_bit PROC
    call    rc_normalize
    mov     eax, (LzmaCtx PTR [rbx]).rc_range
    shr     eax, 11
    movzx   edx, WORD PTR [r8]
    imul    eax, edx
    cmp     (LzmaCtx PTR [rbx]).rc_code, eax
    jae     @bit_one

    mov     (LzmaCtx PTR [rbx]).rc_range, eax
    mov     ecx, 2048
    sub     ecx, edx
    shr     ecx, 5
    add     edx, ecx
    mov     WORD PTR [r8], dx
    xor     eax, eax
    ret

@bit_one:
    sub     (LzmaCtx PTR [rbx]).rc_range, eax
    sub     (LzmaCtx PTR [rbx]).rc_code, eax
    mov     ecx, edx
    shr     ecx, 5
    sub     edx, ecx
    mov     WORD PTR [r8], dx
    mov     eax, 1
    ret
rc_decode_bit ENDP

; -----------------------------------------------------------------------------
; rc_decode_direct_bits(LzmaCtx *rbx, ecx = num_bits) -> eax
; -----------------------------------------------------------------------------
rc_decode_direct_bits PROC
    push    rsi
    push    rdi
    xor     esi, esi
    mov     edi, ecx
@loop:
    test    edi, edi
    jz      @done
    call    rc_normalize
    mov     eax, (LzmaCtx PTR [rbx]).rc_range
    shr     eax, 1
    mov     (LzmaCtx PTR [rbx]).rc_range, eax
    shl     esi, 1
    cmp     (LzmaCtx PTR [rbx]).rc_code, eax
    jb      @next
    sub     (LzmaCtx PTR [rbx]).rc_code, eax
    or      esi, 1
@next:
    dec     edi
    jmp     @loop
@done:
    mov     eax, esi
    pop     rdi
    pop     rsi
    ret
rc_decode_direct_bits ENDP

; -----------------------------------------------------------------------------
; decode_tree(LzmaCtx *rbx, r9 = probs_base, r10d = num_bits) -> eax
; -----------------------------------------------------------------------------
decode_tree PROC
    push    rsi
    push    rdi
    mov     esi, 1
    mov     edi, r10d
@loop:
    test    edi, edi
    jz      @done
    lea     r8, [r9 + rsi*2]
    call    rc_decode_bit
    shl     esi, 1
    or      esi, eax
    dec     edi
    jmp     @loop
@done:
    mov     ecx, r10d
    mov     eax, 1
    shl     eax, cl
    sub     esi, eax
    mov     eax, esi
    pop     rdi
    pop     rsi
    ret
decode_tree ENDP

; -----------------------------------------------------------------------------
; decode_tree_rev(LzmaCtx *rbx, r9 = probs_base, r10d = num_bits) -> eax
; -----------------------------------------------------------------------------
decode_tree_rev PROC
    push    rsi
    push    rdi
    push    r11
    mov     esi, 1
    xor     edi, edi
    xor     r11d, r11d
@loop:
    cmp     r11d, r10d
    jae     @done
    lea     r8, [r9 + rsi*2]
    call    rc_decode_bit
    shl     esi, 1
    or      esi, eax
    mov     ecx, r11d
    shl     eax, cl
    or      edi, eax
    inc     r11d
    jmp     @loop
@done:
    mov     eax, edi
    pop     r11
    pop     rdi
    pop     rsi
    ret
decode_tree_rev ENDP

; -----------------------------------------------------------------------------
; decode_len(LzmaCtx *rbx, r9 = len_coder_probs, r11d = pos_state) -> eax
; -----------------------------------------------------------------------------
decode_len PROC
    mov     r8, r9
    call    rc_decode_bit
    test    eax, eax
    jnz     @not_low
    mov     eax, r11d
    shl     eax, 3
    add     eax, 2
    lea     r9, [r9 + rax*2]
    mov     r10d, 3
    call    decode_tree
    ret
@not_low:
    lea     r8, [r9 + 2]
    call    rc_decode_bit
    test    eax, eax
    jnz     @high
    mov     eax, r11d
    shl     eax, 3
    add     eax, 130
    lea     r9, [r9 + rax*2]
    mov     r10d, 3
    call    decode_tree
    add     eax, 8
    ret
@high:
    lea     r9, [r9 + 516]
    mov     r10d, 8
    call    decode_tree
    add     eax, 16
    ret
decode_len ENDP

; -----------------------------------------------------------------------------
; int64_t lzma_decompress(const uint8_t *src, uint64_t src_len,
;                         uint8_t *dst, uint64_t dst_cap)
;   rcx = src, rdx = src_len, r8 = dst, r9 = dst_cap
; Returns decompressed byte count >= 0, or -1 on error.
; -----------------------------------------------------------------------------
PUBLIC lzma_decompress
lzma_decompress PROC
    push    rbx
    push    rsi
    push    rdi
    push    r12
    push    r13
    push    r14
    push    r15
    sub     rsp, SIZEOF LzmaCtx + 48

    lea     rbx, [rsp + 32]
    mov     r12, rcx                    ; src
    mov     r13, rdx                    ; src_len

    cmp     r13, 18
    jb      @fail_early

    mov     (LzmaCtx PTR [rbx]).dst_ptr, r8
    mov     (LzmaCtx PTR [rbx]).dst_cap, r9
    mov     QWORD PTR (LzmaCtx PTR [rbx]).dst_pos, 0
    mov     QWORD PTR (LzmaCtx PTR [rbx]).probs, 0

    ; Parse props byte
    movzx   eax, BYTE PTR [r12]
    cmp     eax, 225
    jae     @fail_early

    xor     edx, edx
    mov     r10d, 9
    div     r10d
    mov     (LzmaCtx PTR [rbx]).lc, edx
    xor     edx, edx
    mov     r10d, 5
    div     r10d
    mov     (LzmaCtx PTR [rbx]).lp, edx
    mov     (LzmaCtx PTR [rbx]).pb, eax

    mov     ecx, (LzmaCtx PTR [rbx]).lp
    mov     eax, 1
    shl     eax, cl
    dec     eax
    mov     (LzmaCtx PTR [rbx]).lp_mask, eax

    mov     ecx, (LzmaCtx PTR [rbx]).pb
    mov     eax, 1
    shl     eax, cl
    dec     eax
    mov     (LzmaCtx PTR [rbx]).pb_mask, eax

    ; Uncompressed size (8 bytes at src+5)
    mov     rax, QWORD PTR [r12 + 5]
    mov     (LzmaCtx PTR [rbx]).out_size, rax

    ; Set src_ptr = src + 13, src_end = src + src_len
    lea     rax, [r12 + 13]
    mov     (LzmaCtx PTR [rbx]).src_ptr, rax
    lea     rax, [r12 + r13]
    mov     (LzmaCtx PTR [rbx]).src_end, rax

    ; Allocate probability table: (1846 + (768 << (lc + lp))) * 2 bytes
    call    GetProcessHeap
    mov     (LzmaCtx PTR [rbx]).hHeap, rax

    mov     ecx, (LzmaCtx PTR [rbx]).lc
    add     ecx, (LzmaCtx PTR [rbx]).lp
    mov     r14d, LZMA_LIT_SIZE
    shl     r14, cl
    add     r14, LZMA_BASE_SIZE         ; r14 = total WORD count
    lea     r8, [r14 * 2]               ; byte size
    mov     rcx, rax                    ; hHeap
    xor     edx, edx                    ; flags = 0
    call    HeapAlloc
    test    rax, rax
    jz      @fail_early
    mov     (LzmaCtx PTR [rbx]).probs, rax

    ; Initialize all probabilities to 1024 (0x0400)
    mov     rdi, rax
    mov     rcx, r14
    mov     ax, 1024
    rep     stosw

    ; Init range coder: read 5 bytes big-endian
    mov     DWORD PTR (LzmaCtx PTR [rbx]).rc_range, 0FFFFFFFFh
    xor     eax, eax
    mov     rsi, (LzmaCtx PTR [rbx]).src_ptr
    mov     ecx, 5
@rc_init:
    shl     eax, 8
    movzx   edx, BYTE PTR [rsi]
    inc     rsi
    or      eax, edx
    dec     ecx
    jnz     @rc_init
    mov     (LzmaCtx PTR [rbx]).rc_code, eax
    mov     (LzmaCtx PTR [rbx]).src_ptr, rsi

    ; Init LZMA state & reps
    mov     DWORD PTR (LzmaCtx PTR [rbx]).state, 0
    mov     DWORD PTR (LzmaCtx PTR [rbx]).rep0, 1
    mov     DWORD PTR (LzmaCtx PTR [rbx]).rep1, 1
    mov     DWORD PTR (LzmaCtx PTR [rbx]).rep2, 1
    mov     DWORD PTR (LzmaCtx PTR [rbx]).rep3, 1

    mov     r15, (LzmaCtx PTR [rbx]).probs

    ; Main decode loop
@main_loop:
    mov     rax, (LzmaCtx PTR [rbx]).dst_pos
    cmp     rax, (LzmaCtx PTR [rbx]).dst_cap
    jae     @done_ok
    mov     rdx, (LzmaCtx PTR [rbx]).out_size
    cmp     rdx, -1
    je      @no_size_limit
    cmp     rax, rdx
    jae     @done_ok
@no_size_limit:

    ; pos_state = dst_pos & pb_mask
    mov     r11d, eax
    and     r11d, (LzmaCtx PTR [rbx]).pb_mask

    ; is_match prob index = (state << 4) + pos_state
    mov     eax, (LzmaCtx PTR [rbx]).state
    shl     eax, 4
    add     eax, r11d
    lea     r8, [r15 + rax*2]
    call    rc_decode_bit
    test    eax, eax
    jnz     @is_match_branch

    ; --- Literal decoding ---
    mov     rax, (LzmaCtx PTR [rbx]).dst_pos
    xor     edx, edx                    ; prev_byte = 0
    test    rax, rax
    jz      @lit_no_prev
    mov     rsi, (LzmaCtx PTR [rbx]).dst_ptr
    movzx   edx, BYTE PTR [rsi + rax - 1]
@lit_no_prev:
    ; lit_state = ((dst_pos & lp_mask) << lc) + (prev_byte >> (8 - lc))
    mov     r12d, eax
    and     r12d, (LzmaCtx PTR [rbx]).lp_mask
    mov     ecx, (LzmaCtx PTR [rbx]).lc
    shl     r12d, cl
    mov     ecx, 8
    sub     ecx, (LzmaCtx PTR [rbx]).lc
    shr     edx, cl
    add     r12d, edx
    imul    r12d, LZMA_LIT_SIZE
    add     r12d, PROB_LITERAL
    lea     r9, [r15 + r12*2]           ; r9 = literal probs

    mov     r12d, 1                     ; symbol = 1
    cmp     DWORD PTR (LzmaCtx PTR [rbx]).state, 7
    jb      @lit_normal

    ; Matched literal
    mov     rax, (LzmaCtx PTR [rbx]).dst_pos
    mov     ecx, (LzmaCtx PTR [rbx]).rep0
    cmp     rax, rcx
    jb      @lit_normal
    sub     rax, rcx
    mov     rsi, (LzmaCtx PTR [rbx]).dst_ptr
    movzx   r13d, BYTE PTR [rsi + rax]  ; match_byte

@lit_matched_loop:
    mov     r14d, r13d
    shr     r14d, 7
    and     r14d, 1                     ; match_bit
    shl     r13d, 1
    mov     eax, r14d
    inc     eax
    shl     eax, 8
    add     eax, r12d
    lea     r8, [r9 + rax*2]
    call    rc_decode_bit
    shl     r12d, 1
    or      r12d, eax
    cmp     r14d, eax
    jne     @lit_normal_check
    cmp     r12d, 256
    jb      @lit_matched_loop
    jmp     @lit_store

@lit_normal_check:
    cmp     r12d, 256
    jae     @lit_store
@lit_normal:
    lea     r8, [r9 + r12*2]
    call    rc_decode_bit
    shl     r12d, 1
    or      r12d, eax
    cmp     r12d, 256
    jb      @lit_normal

@lit_store:
    mov     rax, (LzmaCtx PTR [rbx]).dst_pos
    mov     rdi, (LzmaCtx PTR [rbx]).dst_ptr
    mov     BYTE PTR [rdi + rax], r12b
    inc     rax
    mov     (LzmaCtx PTR [rbx]).dst_pos, rax

    ; Update state for literal
    mov     eax, (LzmaCtx PTR [rbx]).state
    cmp     eax, 4
    jb      @st_zero
    cmp     eax, 10
    jb      @st_sub3
    sub     eax, 6
    jmp     @st_set
@st_zero:
    xor     eax, eax
    jmp     @st_set
@st_sub3:
    sub     eax, 3
@st_set:
    mov     (LzmaCtx PTR [rbx]).state, eax
    jmp     @main_loop

@is_match_branch:
    ; Check is_rep[state]
    mov     eax, (LzmaCtx PTR [rbx]).state
    add     eax, PROB_IS_REP
    lea     r8, [r15 + rax*2]
    call    rc_decode_bit
    test    eax, eax
    jnz     @is_rep_branch

    ; --- Normal Match ---
    mov     eax, (LzmaCtx PTR [rbx]).rep2
    mov     (LzmaCtx PTR [rbx]).rep3, eax
    mov     eax, (LzmaCtx PTR [rbx]).rep1
    mov     (LzmaCtx PTR [rbx]).rep2, eax
    mov     eax, (LzmaCtx PTR [rbx]).rep0
    mov     (LzmaCtx PTR [rbx]).rep1, eax

    ; Update state: state < 7 ? 7 : 10
    mov     eax, (LzmaCtx PTR [rbx]).state
    cmp     eax, 7
    jb      @m_st7
    mov     eax, 10
    jmp     @m_st_set
@m_st7:
    mov     eax, 7
@m_st_set:
    mov     (LzmaCtx PTR [rbx]).state, eax

    ; Decode match length
    lea     r9, [r15 + PROB_LEN_CODER*2]
    call    decode_len
    mov     r12d, eax                   ; r12d = len (0-based, actual len = r12d + 2)

    ; Decode pos_slot
    mov     eax, r12d
    cmp     eax, 3
    jbe     @ps_ok
    mov     eax, 3
@ps_ok:
    shl     eax, 6
    add     eax, PROB_POS_SLOT
    lea     r9, [r15 + rax*2]
    mov     r10d, 6
    call    decode_tree
    mov     r13d, eax                   ; pos_slot

    cmp     r13d, 4
    jb      @dist_simple

    ; num_direct_bits = (pos_slot >> 1) - 1
    mov     r14d, r13d
    shr     r14d, 1
    dec     r14d
    ; dist = (2 | (pos_slot & 1)) << num_direct_bits
    mov     eax, r13d
    and     eax, 1
    or      eax, 2
    mov     ecx, r14d
    shl     eax, cl
    mov     esi, eax                    ; esi = dist

    cmp     r13d, 14
    jae     @dist_large

    ; Special pos tree: PROB_SPEC_POS + dist - pos_slot - 1
    mov     eax, esi
    sub     eax, r13d
    dec     eax
    add     eax, PROB_SPEC_POS
    lea     r9, [r15 + rax*2]
    mov     r10d, r14d
    call    decode_tree_rev
    add     esi, eax
    jmp     @dist_done

@dist_large:
    mov     ecx, r14d
    sub     ecx, 4
    call    rc_decode_direct_bits
    shl     eax, 4
    add     esi, eax
    lea     r9, [r15 + PROB_ALIGN*2]
    mov     r10d, 4
    call    decode_tree_rev
    add     esi, eax
    jmp     @dist_done

@dist_simple:
    mov     esi, r13d

@dist_done:
    cmp     esi, 0FFFFFFFFh
    je      @done_ok                    ; End of stream marker
    inc     esi
    mov     (LzmaCtx PTR [rbx]).rep0, esi
    add     r12d, 2
    jmp     @copy_match

@is_rep_branch:
    ; Check is_rep_g0[state]
    mov     eax, (LzmaCtx PTR [rbx]).state
    add     eax, PROB_IS_REP_G0
    lea     r8, [r15 + rax*2]
    call    rc_decode_bit
    test    eax, eax
    jnz     @rep_not_g0

    ; Check is_rep0_long[(state << 4) + pos_state]
    mov     eax, (LzmaCtx PTR [rbx]).state
    shl     eax, 4
    add     eax, r11d
    add     eax, PROB_IS_REP0_LONG
    lea     r8, [r15 + rax*2]
    call    rc_decode_bit
    test    eax, eax
    jnz     @rep_decode_len

    ; Short rep (1 byte)
    mov     eax, (LzmaCtx PTR [rbx]).state
    cmp     eax, 7
    jb      @sr_st9
    mov     eax, 11
    jmp     @sr_st_set
@sr_st9:
    mov     eax, 9
@sr_st_set:
    mov     (LzmaCtx PTR [rbx]).state, eax
    mov     r12d, 1
    jmp     @copy_match

@rep_not_g0:
    mov     eax, (LzmaCtx PTR [rbx]).state
    add     eax, PROB_IS_REP_G1
    lea     r8, [r15 + rax*2]
    call    rc_decode_bit
    test    eax, eax
    jnz     @rep_not_g1
    mov     eax, (LzmaCtx PTR [rbx]).rep1
    jmp     @rep_rotate1

@rep_not_g1:
    mov     eax, (LzmaCtx PTR [rbx]).state
    add     eax, PROB_IS_REP_G2
    lea     r8, [r15 + rax*2]
    call    rc_decode_bit
    test    eax, eax
    jnz     @rep_g3
    mov     eax, (LzmaCtx PTR [rbx]).rep2
    jmp     @rep_rotate2

@rep_g3:
    mov     eax, (LzmaCtx PTR [rbx]).rep3
    mov     ecx, (LzmaCtx PTR [rbx]).rep2
    mov     (LzmaCtx PTR [rbx]).rep3, ecx
@rep_rotate2:
    mov     ecx, (LzmaCtx PTR [rbx]).rep1
    mov     (LzmaCtx PTR [rbx]).rep2, ecx
@rep_rotate1:
    mov     ecx, (LzmaCtx PTR [rbx]).rep0
    mov     (LzmaCtx PTR [rbx]).rep1, ecx
    mov     (LzmaCtx PTR [rbx]).rep0, eax

@rep_decode_len:
    lea     r9, [r15 + PROB_REP_LEN_CODER*2]
    call    decode_len
    lea     r12d, [eax + 2]
    mov     eax, (LzmaCtx PTR [rbx]).state
    cmp     eax, 7
    jb      @rl_st8
    mov     eax, 11
    jmp     @rl_st_set
@rl_st8:
    mov     eax, 8
@rl_st_set:
    mov     (LzmaCtx PTR [rbx]).state, eax

@copy_match:
    ; Copy r12d bytes from dst[dst_pos - rep0] to dst[dst_pos]
    mov     rax, (LzmaCtx PTR [rbx]).dst_pos
    mov     ecx, (LzmaCtx PTR [rbx]).rep0
    cmp     rcx, 0
    je      @fail_free
    cmp     rax, rcx
    jb      @fail_free
    mov     rdi, (LzmaCtx PTR [rbx]).dst_ptr
    mov     rdx, (LzmaCtx PTR [rbx]).dst_cap
@copy_loop:
    test    r12d, r12d
    jz      @copy_done
    cmp     rax, rdx
    jae     @copy_done
    mov     rsi, rax
    sub     rsi, rcx
    mov     r8b, BYTE PTR [rdi + rsi]
    mov     BYTE PTR [rdi + rax], r8b
    inc     rax
    dec     r12d
    jmp     @copy_loop
@copy_done:
    mov     (LzmaCtx PTR [rbx]).dst_pos, rax
    jmp     @main_loop

@done_ok:
    mov     r12, (LzmaCtx PTR [rbx]).dst_pos
    mov     rcx, (LzmaCtx PTR [rbx]).hHeap
    xor     edx, edx
    mov     r8, (LzmaCtx PTR [rbx]).probs
    call    HeapFree
    mov     rax, r12
    jmp     @epilogue

@fail_free:
    mov     rcx, (LzmaCtx PTR [rbx]).hHeap
    xor     edx, edx
    mov     r8, (LzmaCtx PTR [rbx]).probs
    call    HeapFree
@fail_early:
    mov     rax, -1

@epilogue:
    add     rsp, SIZEOF LzmaCtx + 48
    pop     r15
    pop     r14
    pop     r13
    pop     r12
    pop     rdi
    pop     rsi
    pop     rbx
    ret
lzma_decompress ENDP

END