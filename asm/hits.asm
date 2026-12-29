; =============================================================================
; hits.asm - Hit-matching and jump sample extraction
; Target: Windows x86-64 MASM (ml64.exe), Win64 ABI
; =============================================================================

HITS_ASM_IMPL EQU 1
INCLUDE common.inc

.CONST
CS_BASE         REAL8 54.4
CS_SLOPE        REAL8 4.48
MIN_RADIUS      REAL8 1.0
OD_BASE         REAL8 200.0
OD_SLOPE        REAL8 10.0
MIN_HIT_WIN     REAL8 20.0
HR_CS_MUL       REAL8 1.3
HR_OD_MUL       REAL8 1.4
EZ_MUL          REAL8 0.5
MAX_STAT        REAL8 10.0
PF_WIDTH        REAL8 512.0
PF_HEIGHT       REAL8 384.0
MAX_GAP_MS      REAL8 1000.0
ZERO_F64        REAL8 0.0

.CODE

; -----------------------------------------------------------------------------
; double hits_cs_to_radius(double cs)  [xmm0 -> xmm0]
;   radius = max(54.4 - 4.48 * cs, 1.0)
; -----------------------------------------------------------------------------
PUBLIC hits_cs_to_radius
hits_cs_to_radius PROC
    mulsd   xmm0, CS_SLOPE
    movsd   xmm1, CS_BASE
    subsd   xmm1, xmm0
    maxsd   xmm1, MIN_RADIUS
    movapd  xmm0, xmm1
    ret
hits_cs_to_radius ENDP

; -----------------------------------------------------------------------------
; double hits_od_to_hit_window(double od)  [xmm0 -> xmm0]
;   window = max(200.0 - 10.0 * od, 20.0)
; -----------------------------------------------------------------------------
PUBLIC hits_od_to_hit_window
hits_od_to_hit_window PROC
    mulsd   xmm0, OD_SLOPE
    movsd   xmm1, OD_BASE
    subsd   xmm1, xmm0
    maxsd   xmm1, MIN_HIT_WIN
    movapd  xmm0, xmm1
    ret
hits_od_to_hit_window ENDP

; -----------------------------------------------------------------------------
; int hits_extract_jumps(const ReplayData *replay, const BeatmapData *map,
;                        JumpSample *out_samples, uint32_t max_samples)
;   rcx = replay, rdx = map, r8 = out_samples, r9d = max_samples
; Returns number of extracted JumpSamples (>= 0), or -1 on error.
; -----------------------------------------------------------------------------
PUBLIC hits_extract_jumps
hits_extract_jumps PROC
    push    rbx
    push    rsi
    push    rdi
    push    r12
    push    r13
    push    r14
    push    r15
    sub     rsp, 144

    ; Stack locals:
    ; [rsp+32]  = radius (REAL8)
    ; [rsp+40]  = hit_window (REAL8)
    ; [rsp+48]  = prev_time (REAL8)
    ; [rsp+56]  = prev_x (REAL8)
    ; [rsp+64]  = prev_y (REAL8)
    ; [rsp+72]  = has_prev (DWORD)
    ; [rsp+76]  = flip_x (DWORD)
    ; [rsp+80]  = flip_y (DWORD)
    ; [rsp+84]  = max_samples (DWORD)
    ; [rsp+88]  = out_count (DWORD)
    ; [rsp+92]  = prev_keys (DWORD)
    ; [rsp+96]  = obj_idx (DWORD)
    ; [rsp+104] = press_time (REAL8)
    ; [rsp+112] = press_x (REAL8)
    ; [rsp+120] = press_y (REAL8)

    mov     r12, rcx                    ; replay
    mov     r13, rdx                    ; map
    mov     r14, r8                     ; out_samples
    mov     DWORD PTR [rsp+84], r9d     ; max_samples
    mov     DWORD PTR [rsp+88], 0       ; out_count = 0
    mov     DWORD PTR [rsp+72], 0       ; has_prev = 0
    mov     DWORD PTR [rsp+76], 0       ; flip_x = 0
    mov     DWORD PTR [rsp+80], 0       ; flip_y = 0
    mov     DWORD PTR [rsp+92], 0       ; prev_keys = 0
    mov     DWORD PTR [rsp+96], 0       ; obj_idx = 0

    ; Must be osu!standard (mode == 0)
    cmp     DWORD PTR (ReplayData PTR [r12]).mode, 0
    jne     @fail

    ; Compute mod-adjusted CS and OD
    movsd   xmm0, (BeatmapData PTR [r13]).circle_size
    movsd   xmm1, (BeatmapData PTR [r13]).overall_diff
    mov     eax, (ReplayData PTR [r12]).legacy_mods

    test    eax, MOD_HR
    jz      @check_ez
    mulsd   xmm0, HR_CS_MUL
    minsd   xmm0, MAX_STAT
    mulsd   xmm1, HR_OD_MUL
    minsd   xmm1, MAX_STAT
    mov     DWORD PTR [rsp+80], 1       ; flip_y = 1
@check_ez:
    test    eax, MOD_EZ
    jz      @check_mr
    mulsd   xmm0, EZ_MUL
    mulsd   xmm1, EZ_MUL
@check_mr:
    test    eax, MOD_MR
    jz      @mods_done
    mov     DWORD PTR [rsp+76], 1       ; flip_x = 1
@mods_done:
    movsd   REAL8 PTR [rsp+40], xmm1    ; temp save OD
    call    hits_cs_to_radius
    movsd   REAL8 PTR [rsp+32], xmm0    ; radius

    movsd   xmm0, REAL8 PTR [rsp+40]
    call    hits_od_to_hit_window
    movsd   REAL8 PTR [rsp+40], xmm0    ; hit_window

    ; Iterate replay frames
    xor     ebx, ebx                    ; frame index
    mov     r15d, (ReplayData PTR [r12]).frame_count
    mov     rsi, (ReplayData PTR [r12]).frames_ptr
    test    rsi, rsi
    jz      @done

@frame_loop:
    cmp     ebx, r15d
    jae     @done
    mov     eax, DWORD PTR [rsp+88]
    cmp     eax, DWORD PTR [rsp+84]
    jae     @done

    ; Check key rising edge on KEY_A_MASK or KEY_B_MASK
    mov     ecx, (ReplayFrame PTR [rsi]).keys
    mov     edx, DWORD PTR [rsp+92]     ; prev_keys
    mov     DWORD PTR [rsp+92], ecx

    ; rising = (keys & ~prev_keys) & (KEY_A_MASK | KEY_B_MASK)
    not     edx
    and     edx, ecx
    test    edx, (KEY_A_MASK OR KEY_B_MASK)
    jz      @next_frame

    ; Extract press time, x, y
    cvtsi2sd xmm0, (ReplayFrame PTR [rsi]).time_ms
    movsd   REAL8 PTR [rsp+104], xmm0   ; press_time
    cvtss2sd xmm1, (ReplayFrame PTR [rsi]).x
    movsd   REAL8 PTR [rsp+112], xmm1   ; press_x
    cvtss2sd xmm2, (ReplayFrame PTR [rsi]).y
    movsd   REAL8 PTR [rsp+120], xmm2   ; press_y

    ; Advance obj_idx while obj.time_ms < press_time - hit_window
    mov     edi, DWORD PTR [rsp+96]     ; obj_idx
    mov     ecx, (BeatmapData PTR [r13]).object_count
    mov     r8, (BeatmapData PTR [r13]).objects_ptr
    test    r8, r8
    jz      @done

    movsd   xmm3, REAL8 PTR [rsp+104]
    subsd   xmm3, REAL8 PTR [rsp+40]    ; press_time - hit_window

@skip_old_obj:
    cmp     edi, ecx
    jae     @done
    imul    r9, rdi, SIZEOF HitObject
    movsd   xmm4, (HitObject PTR [r8 + r9]).time_ms
    ucomisd xmm4, xmm3
    jae     @check_match
    inc     edi
    jmp     @skip_old_obj

@check_match:
    mov     DWORD PTR [rsp+96], edi
    ; Check if obj.time_ms <= press_time + hit_window
    movsd   xmm3, REAL8 PTR [rsp+104]
    addsd   xmm3, REAL8 PTR [rsp+40]
    ucomisd xmm4, xmm3
    ja      @next_frame                 ; press is too early for current object

    ; Matched object edi!
    inc     DWORD PTR [rsp+96]          ; consume object

    ; Compute mod-adjusted object (ox, oy)
    movsd   xmm5, (HitObject PTR [r8 + r9]).x
    movsd   xmm6, (HitObject PTR [r8 + r9]).y
    cmp     DWORD PTR [rsp+76], 0
    je      @no_fx
    movsd   xmm0, PF_WIDTH
    subsd   xmm0, xmm5
    movapd  xmm5, xmm0
@no_fx:
    cmp     DWORD PTR [rsp+80], 0
    je      @no_fy
    movsd   xmm0, PF_HEIGHT
    subsd   xmm0, xmm6
    movapd  xmm6, xmm0
@no_fy:

    ; If we have a previous hit, and gap <= MAX_GAP_MS, and is_circle != 0, emit JumpSample
    cmp     DWORD PTR [rsp+72], 0
    je      @update_prev
    cmp     DWORD PTR (HitObject PTR [r8 + r9]).is_circle, 0
    je      @update_prev

    movsd   xmm0, xmm4                  ; obj.time_ms
    subsd   xmm0, REAL8 PTR [rsp+48]    ; - prev_time
    ucomisd xmm0, ZERO_F64
    jbe     @update_prev
    ucomisd xmm0, MAX_GAP_MS
    ja      @update_prev

    ; Emit JumpSample at out_samples[out_count]
    mov     eax, DWORD PTR [rsp+88]
    imul    rax, rax, SIZEOF JumpSample
    add     rax, r14

    ; intended_x = ox - prev_x, intended_y = oy - prev_y
    movapd  xmm0, xmm5
    subsd   xmm0, REAL8 PTR [rsp+56]
    movsd   (JumpSample PTR [rax]).intended_x, xmm0

    movapd  xmm1, xmm6
    subsd   xmm1, REAL8 PTR [rsp+64]
    movsd   (JumpSample PTR [rax]).intended_y, xmm1

    ; actual_x = press_x - prev_x, actual_y = press_y - prev_y
    movsd   xmm2, REAL8 PTR [rsp+112]
    subsd   xmm2, REAL8 PTR [rsp+56]
    movsd   (JumpSample PTR [rax]).actual_x, xmm2

    movsd   xmm3, REAL8 PTR [rsp+120]
    subsd   xmm3, REAL8 PTR [rsp+64]
    movsd   (JumpSample PTR [rax]).actual_y, xmm3

    movsd   xmm2, REAL8 PTR [rsp+32]
    movsd   (JumpSample PTR [rax]).radius, xmm2

    ; dir_angle = math_atan2(intended_y, intended_x)
    mov     [rsp+128], rax              ; save sample ptr
    movsd   REAL8 PTR [rsp+136], xmm4   ; save obj.time_ms
    movapd  xmm2, xmm0                  ; save intended_x
    movapd  xmm0, xmm1                  ; y = intended_y
    movapd  xmm1, xmm2                  ; x = intended_x
    call    math_atan2
    mov     rax, [rsp+128]
    movsd   (JumpSample PTR [rax]).dir_angle, xmm0
    movsd   xmm4, REAL8 PTR [rsp+136]

    inc     DWORD PTR [rsp+88]

@update_prev:
    mov     DWORD PTR [rsp+72], 1
    movsd   (REAL8 PTR [rsp+48]), xmm4  ; prev_time = obj.time_ms
    movsd   xmm0, REAL8 PTR [rsp+112]
    movsd   REAL8 PTR [rsp+56], xmm0    ; prev_x = press_x
    movsd   xmm0, REAL8 PTR [rsp+120]
    movsd   REAL8 PTR [rsp+64], xmm0    ; prev_y = press_y

@next_frame:
    add     rsi, SIZEOF ReplayFrame
    inc     ebx
    jmp     @frame_loop

@done:
    mov     eax, DWORD PTR [rsp+88]
    jmp     @epilogue

@fail:
    mov     eax, -1

@epilogue:
    add     rsp, 144
    pop     r15
    pop     r14
    pop     r13
    pop     r12
    pop     rdi
    pop     rsi
    pop     rbx
    ret
hits_extract_jumps ENDP

END