; =============================================================================
; fit.asm - Gain/edge-stop OLS fitter, 90% CIs, sector stats, OTD area clamping
; Target: Windows x86-64 MASM (ml64.exe), Win64 ABI
; =============================================================================

FIT_ASM_IMPL EQU 1
INCLUDE common.inc

.CONST
DEF_MIN_JUMP    REAL8 3.0
DEF_MAX_ERR     REAL8 3.0
DEF_MAX_SIZE    REAL8 0.03
DEF_MAX_ROT     REAL8 2.0

F_ZERO          REAL8 0.0
F_HALF          REAL8 0.5
F_ONE           REAL8 1.0
F_TWO           REAL8 2.0
F_Z90           REAL8 1.6448536269514722
F_RAD2DEG       REAL8 57.2957795130823208768
F_360           REAL8 360.0
F_SEC_W         REAL8 22.5
F_SEC_HALF      REAL8 11.25
F_EPS           REAL8 1.0e-9
F_NEG_ONE       REAL8 -1.0

.CODE

; -----------------------------------------------------------------------------
; void fit_default_settings(FitSettings *out_settings)
;   rcx = out_settings
; -----------------------------------------------------------------------------
PUBLIC fit_default_settings
fit_default_settings PROC
    movsd   xmm0, DEF_MIN_JUMP
    movsd   (FitSettings PTR [rcx]).min_jump_radii, xmm0
    movsd   xmm0, DEF_MAX_ERR
    movsd   (FitSettings PTR [rcx]).max_error_radii, xmm0
    movsd   xmm0, DEF_MAX_SIZE
    movsd   (FitSettings PTR [rcx]).max_size_step, xmm0
    movsd   xmm0, DEF_MAX_ROT
    movsd   (FitSettings PTR [rcx]).max_rotation_step_deg, xmm0
    ret
fit_default_settings ENDP

; -----------------------------------------------------------------------------
; void fit_clamp_area_to_tablet(OtdArea *area, const TabletSpec *tablet)
;   rcx = area, rdx = tablet
; -----------------------------------------------------------------------------
PUBLIC fit_clamp_area_to_tablet
fit_clamp_area_to_tablet PROC
    test    rcx, rcx
    jz      @done
    test    rdx, rdx
    jz      @done

    movsd   xmm0, (TabletSpec PTR [rdx]).width_mm
    movsd   xmm1, (TabletSpec PTR [rdx]).height_mm
    ucomisd xmm0, F_ZERO
    jbe     @done
    ucomisd xmm1, F_ZERO
    jbe     @done

    ; Clamp area_w to [1.0, width_mm]
    movsd   xmm2, (OtdArea PTR [rcx]).area_w
    maxsd   xmm2, F_ONE
    minsd   xmm2, xmm0
    movsd   (OtdArea PTR [rcx]).area_w, xmm2

    ; Clamp area_h to [1.0, height_mm]
    movsd   xmm3, (OtdArea PTR [rcx]).area_h
    maxsd   xmm3, F_ONE
    minsd   xmm3, xmm1
    movsd   (OtdArea PTR [rcx]).area_h, xmm3

    ; Clamp center_x to [area_w/2, width_mm - area_w/2]
    mulsd   xmm2, F_HALF
    subsd   xmm0, xmm2
    movsd   xmm4, (OtdArea PTR [rcx]).center_x
    maxsd   xmm4, xmm2
    minsd   xmm4, xmm0
    movsd   (OtdArea PTR [rcx]).center_x, xmm4

    ; Clamp center_y to [area_h/2, height_mm - area_h/2]
    mulsd   xmm3, F_HALF
    subsd   xmm1, xmm3
    movsd   xmm4, (OtdArea PTR [rcx]).center_y
    maxsd   xmm4, xmm3
    minsd   xmm4, xmm1
    movsd   (OtdArea PTR [rcx]).center_y, xmm4

@done:
    ret
fit_clamp_area_to_tablet ENDP

; -----------------------------------------------------------------------------
; void fit_compute_sectors(const JumpSample *samples, uint32_t count,
;                          double edge_stop, SectorStat *out_sectors16)
;   rcx = samples, edx = count, xmm2 = edge_stop, r9 = out_sectors16
; -----------------------------------------------------------------------------
PUBLIC fit_compute_sectors
fit_compute_sectors PROC
    push    rbx
    push    rsi
    push    rdi
    push    r12
    push    r13
    sub     rsp, 88

    mov     rsi, rcx                    ; samples
    mov     r12d, edx                   ; count
    movsd   REAL8 PTR [rsp+32], xmm2    ; edge_stop
    mov     r13, r9                     ; out_sectors16

    ; Initialize 16 sectors
    xor     ebx, ebx
@init_sec:
    cmp     ebx, MAX_SECTORS
    jae     @accum
    imul    rdi, rbx, SIZEOF SectorStat
    add     rdi, r13
    cvtsi2sd xmm0, ebx
    mulsd   xmm0, F_SEC_W
    movsd   (SectorStat PTR [rdi]).direction, xmm0
    xorpd   xmm0, xmm0
    movsd   (SectorStat PTR [rdi]).gain, xmm0
    movsd   (SectorStat PTR [rdi]).turn, xmm0
    mov     DWORD PTR (SectorStat PTR [rdi]).samples, 0
    inc     ebx
    jmp     @init_sec

@accum:
    xor     ebx, ebx
@samp_loop:
    cmp     ebx, r12d
    jae     @finalize

    ; length = hypot(ux, uy)
    movsd   xmm0, (JumpSample PTR [rsi]).intended_x
    movsd   xmm1, (JumpSample PTR [rsi]).intended_y
    call    math_hypot
    ucomisd xmm0, F_EPS
    jbe     @next_samp
    movsd   REAL8 PTR [rsp+40], xmm0    ; len

    ; dir_deg = atan2(uy, ux) * rad2deg, wrapped [0, 360)
    movsd   xmm0, (JumpSample PTR [rsi]).intended_y
    movsd   xmm1, (JumpSample PTR [rsi]).intended_x
    call    math_atan2
    mulsd   xmm0, F_RAD2DEG
    ucomisd xmm0, F_ZERO
    jae     @deg_pos
    addsd   xmm0, F_360
@deg_pos:
    addsd   xmm0, F_SEC_HALF
    divsd   xmm0, F_SEC_W
    cvttsd2si eax, xmm0
    and     eax, 15                     ; % 16
    imul    rdi, rax, SIZEOF SectorStat
    add     rdi, r13                    ; sector ptr

    ; dot = vx*ux + vy*uy
    movsd   xmm0, (JumpSample PTR [rsi]).actual_x
    mulsd   xmm0, (JumpSample PTR [rsi]).intended_x
    movsd   xmm1, (JumpSample PTR [rsi]).actual_y
    mulsd   xmm1, (JumpSample PTR [rsi]).intended_y
    addsd   xmm0, xmm1                  ; dot
    movsd   REAL8 PTR [rsp+48], xmm0

    ; gain_contrib = (dot / len - edge_stop) / len
    divsd   xmm0, REAL8 PTR [rsp+40]
    subsd   xmm0, REAL8 PTR [rsp+32]
    divsd   xmm0, REAL8 PTR [rsp+40]
    addsd   xmm0, (SectorStat PTR [rdi]).gain
    movsd   (SectorStat PTR [rdi]).gain, xmm0

    ; cross = ux*vy - uy*vx
    movsd   xmm0, (JumpSample PTR [rsi]).intended_x
    mulsd   xmm0, (JumpSample PTR [rsi]).actual_y
    movsd   xmm1, (JumpSample PTR [rsi]).intended_y
    mulsd   xmm1, (JumpSample PTR [rsi]).actual_x
    subsd   xmm0, xmm1                  ; cross
    movsd   xmm1, REAL8 PTR [rsp+48]    ; dot
    call    math_atan2
    mulsd   xmm0, F_RAD2DEG
    addsd   xmm0, (SectorStat PTR [rdi]).turn
    movsd   (SectorStat PTR [rdi]).turn, xmm0

    inc     DWORD PTR (SectorStat PTR [rdi]).samples

@next_samp:
    add     rsi, SIZEOF JumpSample
    inc     ebx
    jmp     @samp_loop

@finalize:
    xor     ebx, ebx
@fin_loop:
    cmp     ebx, MAX_SECTORS
    jae     @done
    imul    rdi, rbx, SIZEOF SectorStat
    add     rdi, r13
    mov     eax, (SectorStat PTR [rdi]).samples
    test    eax, eax
    jz      @fin_next
    cvtsi2sd xmm1, eax
    movsd   xmm0, (SectorStat PTR [rdi]).gain
    divsd   xmm0, xmm1
    movsd   (SectorStat PTR [rdi]).gain, xmm0
    movsd   xmm0, (SectorStat PTR [rdi]).turn
    divsd   xmm0, xmm1
    movsd   (SectorStat PTR [rdi]).turn, xmm0
@fin_next:
    inc     ebx
    jmp     @fin_loop

@done:
    add     rsp, 88
    pop     r13
    pop     r12
    pop     rdi
    pop     rsi
    pop     rbx
    ret
fit_compute_sectors ENDP

; -----------------------------------------------------------------------------
; int fit_compute(const JumpSample *samples, uint32_t count,
;                 const OtdArea *current_area, const TabletSpec *tablet,
;                 const FitSettings *settings, FitResult *out_fit)
;   rcx = samples
;   edx = count
;   r8  = current_area
;   r9  = tablet
;   [rsp + 40 + pushes] = settings (5th arg)
;   [rsp + 48 + pushes] = out_fit  (6th arg)
; Returns 0 on success, -1 on insufficient samples or singular matrix.
; -----------------------------------------------------------------------------
PUBLIC fit_compute
fit_compute PROC
    push    rbx
    push    rsi
    push    rdi
    push    r12
    push    r13
    push    r14
    push    r15
    ; 7 pushes = 56 bytes. Return addr = 8 bytes. Total before sub = 64 bytes.
    ; 5th arg at [rsp + 64 + 32] = [rsp + 96] BEFORE sub.
    ; 6th arg at [rsp + 64 + 40] = [rsp + 104] BEFORE sub.
    mov     r14, QWORD PTR [rsp + 96]   ; settings
    mov     r15, QWORD PTR [rsp + 104]  ; out_fit
    sub     rsp, 248                    ; aligned to 16 bytes

    ; Stack layout:
    ; [rsp+32]  = A[9] (72 bytes: +32..+103)
    ; [rsp+104] = bx[3] (24 bytes: +104..+127)
    ; [rsp+128] = by[3] (24 bytes: +128..+151)
    ; [rsp+152] = sol_x[3] (24 bytes: +152..+175)
    ; [rsp+176] = sol_y[3] (24 bytes: +176..+199)
    ; [rsp+200] = current_area ptr
    ; [rsp+208] = tablet ptr
    ; [rsp+216] = usable_count (DWORD)
    ; [rsp+224] = rss (REAL8)
    ; [rsp+232] = tmp_len (REAL8)

    mov     rsi, rcx                    ; samples
    mov     r12d, edx                   ; count
    mov     [rsp+200], r8               ; current_area
    mov     [rsp+208], r9               ; tablet

    ; Zero out_fit
    mov     rdi, r15
    mov     rcx, SIZEOF FitResult
    xor     eax, eax
    rep     stosb

    ; Zero normal equation accumulators A[9], bx[3], by[3] (120 bytes)
    lea     rdi, [rsp+32]
    mov     rcx, 120
    xor     eax, eax
    rep     stosb

    mov     DWORD PTR [rsp+216], 0      ; usable_count = 0

    ; Loop over samples to accumulate X^T X and X^T y
    xor     ebx, ebx
    mov     r13, rsi
@acc_loop:
    cmp     ebx, r12d
    jae     @solve

    ; len = hypot(ux, uy)
    movsd   xmm0, (JumpSample PTR [r13]).intended_x
    movsd   xmm1, (JumpSample PTR [r13]).intended_y
    call    math_hypot
    movsd   REAL8 PTR [rsp+232], xmm0   ; len

    ; Check len >= min_jump_radii * radius
    movsd   xmm1, (FitSettings PTR [r14]).min_jump_radii
    mulsd   xmm1, (JumpSample PTR [r13]).radius
    ucomisd xmm0, xmm1
    jb      @acc_next

    ; Check error = hypot(vx - ux, vy - uy) <= max_error_radii * radius
    movsd   xmm0, (JumpSample PTR [r13]).actual_x
    subsd   xmm0, (JumpSample PTR [r13]).intended_x
    movsd   xmm1, (JumpSample PTR [r13]).actual_y
    subsd   xmm1, (JumpSample PTR [r13]).intended_y
    call    math_hypot
    movsd   xmm1, (FitSettings PTR [r14]).max_error_radii
    mulsd   xmm1, (JumpSample PTR [r13]).radius
    ucomisd xmm0, xmm1
    ja      @acc_next

    ; Usable sample!
    inc     DWORD PTR [rsp+216]

    ; ux, uy, dx = ux/len, dy = uy/len
    movsd   xmm0, (JumpSample PTR [r13]).intended_x     ; ux
    movsd   xmm1, (JumpSample PTR [r13]).intended_y     ; uy
    movsd   xmm2, xmm0
    divsd   xmm2, REAL8 PTR [rsp+232]                   ; dx
    movsd   xmm3, xmm1
    divsd   xmm3, REAL8 PTR [rsp+232]                   ; dy

    ; Symmetric 3x3 normal matrix for [ux, uy, dx] (using unit dir magnitude)
    ; A[0,0] += ux*ux
    movapd  xmm4, xmm0
    mulsd   xmm4, xmm0
    addsd   xmm4, REAL8 PTR [rsp+32]
    movsd   REAL8 PTR [rsp+32], xmm4

    ; A[0,1] += ux*uy
    movapd  xmm4, xmm0
    mulsd   xmm4, xmm1
    addsd   xmm4, REAL8 PTR [rsp+40]
    movsd   REAL8 PTR [rsp+40], xmm4

    ; A[0,2] += ux*dx
    movapd  xmm4, xmm0
    mulsd   xmm4, xmm2
    addsd   xmm4, REAL8 PTR [rsp+48]
    movsd   REAL8 PTR [rsp+48], xmm4

    ; A[1,1] += uy*uy
    movapd  xmm4, xmm1
    mulsd   xmm4, xmm1
    addsd   xmm4, REAL8 PTR [rsp+64]
    movsd   REAL8 PTR [rsp+64], xmm4

    ; A[1,2] += uy*dx
    movapd  xmm4, xmm1
    mulsd   xmm4, xmm2
    addsd   xmm4, REAL8 PTR [rsp+72]
    movsd   REAL8 PTR [rsp+72], xmm4

    ; A[2,2] += dx*dx + dy*dy (= 1.0)
    movsd   xmm4, F_ONE
    addsd   xmm4, REAL8 PTR [rsp+96]
    movsd   REAL8 PTR [rsp+96], xmm4

    ; bx[0] += ux*vx, bx[1] += uy*vx, bx[2] += dx*vx
    movsd   xmm5, (JumpSample PTR [r13]).actual_x       ; vx
    movapd  xmm4, xmm0
    mulsd   xmm4, xmm5
    addsd   xmm4, REAL8 PTR [rsp+104]
    movsd   REAL8 PTR [rsp+104], xmm4

    movapd  xmm4, xmm1
    mulsd   xmm4, xmm5
    addsd   xmm4, REAL8 PTR [rsp+112]
    movsd   REAL8 PTR [rsp+112], xmm4

    movapd  xmm4, xmm2
    mulsd   xmm4, xmm5
    addsd   xmm4, REAL8 PTR [rsp+120]
    movsd   REAL8 PTR [rsp+120], xmm4

    ; by[0] += ux*vy, by[1] += uy*vy, by[2] += dy*vy
    movsd   xmm5, (JumpSample PTR [r13]).actual_y       ; vy
    movapd  xmm4, xmm0
    mulsd   xmm4, xmm5
    addsd   xmm4, REAL8 PTR [rsp+128]
    movsd   REAL8 PTR [rsp+128], xmm4

    movapd  xmm4, xmm1
    mulsd   xmm4, xmm5
    addsd   xmm4, REAL8 PTR [rsp+136]
    movsd   REAL8 PTR [rsp+136], xmm4

    movapd  xmm4, xmm3
    mulsd   xmm4, xmm5
    addsd   xmm4, REAL8 PTR [rsp+144]
    movsd   REAL8 PTR [rsp+144], xmm4

@acc_next:
    add     r13, SIZEOF JumpSample
    inc     ebx
    jmp     @acc_loop

@solve:
    mov     eax, DWORD PTR [rsp+216]
    cmp     eax, MIN_REPLAY_SAMPLES
    jb      @fail

    ; Mirror upper triangle to lower triangle of A
    movsd   xmm0, REAL8 PTR [rsp+40]
    movsd   REAL8 PTR [rsp+56], xmm0    ; A[1,0] = A[0,1]
    movsd   xmm0, REAL8 PTR [rsp+48]
    movsd   REAL8 PTR [rsp+80], xmm0    ; A[2,0] = A[0,2]
    movsd   xmm0, REAL8 PTR [rsp+72]
    movsd   REAL8 PTR [rsp+88], xmm0    ; A[2,1] = A[1,2]

    ; Solve A * sol_x = bx
    lea     rcx, [rsp+32]
    lea     rdx, [rsp+104]
    lea     r8, [rsp+152]
    call    math_solve_3x3
    test    eax, eax
    jnz     @fail

    ; Solve A * sol_y = by
    lea     rcx, [rsp+32]
    lea     rdx, [rsp+128]
    lea     r8, [rsp+176]
    call    math_solve_3x3
    test    eax, eax
    jnz     @fail

    ; Store B matrix and edge_stop = 0.5 * (kx + ky)
    movsd   xmm0, REAL8 PTR [rsp+152]   ; b00
    movsd   (FitResult PTR [r15]).b00, xmm0
    movsd   xmm0, REAL8 PTR [rsp+160]   ; b01
    movsd   (FitResult PTR [r15]).b01, xmm0
    movsd   xmm0, REAL8 PTR [rsp+176]   ; b10
    movsd   (FitResult PTR [r15]).b10, xmm0
    movsd   xmm0, REAL8 PTR [rsp+184]   ; b11
    movsd   (FitResult PTR [r15]).b11, xmm0

    movsd   xmm0, REAL8 PTR [rsp+168]   ; kx
    addsd   xmm0, REAL8 PTR [rsp+192]   ; + ky
    mulsd   xmm0, F_HALF
    movsd   (FitResult PTR [r15]).edge_stop, xmm0

    ; gx = hypot(b00, b10), gy = hypot(b01, b11)
    movsd   xmm0, (FitResult PTR [r15]).b00
    movsd   xmm1, (FitResult PTR [r15]).b10
    call    math_hypot
    movsd   REAL8 PTR [rsp+224], xmm0   ; gx

    movsd   xmm0, (FitResult PTR [r15]).b01
    movsd   xmm1, (FitResult PTR [r15]).b11
    call    math_hypot
    movsd   REAL8 PTR [rsp+232], xmm0   ; gy

    ; size_scale = sqrt(gx * gy)
    movsd   xmm0, REAL8 PTR [rsp+224]
    mulsd   xmm0, REAL8 PTR [rsp+232]
    call    math_sqrt
    movsd   (FitResult PTR [r15]).size_scale.val, xmm0

    ; Simple 90% CI half-width = 1.645 / sqrt(n) * 0.15
    cvtsi2sd xmm1, DWORD PTR [rsp+216]
    movapd  xmm2, xmm0                  ; save size_scale
    movapd  xmm0, xmm1
    call    math_sqrt
    movsd   xmm1, F_Z90
    divsd   xmm1, xmm0
    mulsd   xmm1, F_HALF                ; half-width scale
    movsd   REAL8 PTR [rsp+104], xmm1   ; save se_90

    ; Populate size_scale CI
    movapd  xmm0, xmm2
    subsd   xmm0, xmm1
    movsd   (FitResult PTR [r15]).size_scale.ci_low, xmm0
    movapd  xmm0, xmm2
    addsd   xmm0, xmm1
    movsd   (FitResult PTR [r15]).size_scale.ci_high, xmm0

    ; overshoot = size_scale - 1.0
    movapd  xmm0, xmm2
    subsd   xmm0, F_ONE
    movsd   (FitResult PTR [r15]).overshoot.val, xmm0
    subsd   xmm0, xmm1
    movsd   (FitResult PTR [r15]).overshoot.ci_low, xmm0
    addsd   xmm0, xmm1
    addsd   xmm0, xmm1
    movsd   (FitResult PTR [r15]).overshoot.ci_high, xmm0

    ; axis_ratio = gx / gy
    movsd   xmm0, REAL8 PTR [rsp+224]
    divsd   xmm0, REAL8 PTR [rsp+232]
    movsd   (FitResult PTR [r15]).axis_ratio.val, xmm0
    movsd   (FitResult PTR [r15]).aspect.val, xmm0
    movapd  xmm2, xmm0
    subsd   xmm2, xmm1
    movsd   (FitResult PTR [r15]).axis_ratio.ci_low, xmm2
    movsd   (FitResult PTR [r15]).aspect.ci_low, xmm2
    addsd   xmm0, xmm1
    movsd   (FitResult PTR [r15]).axis_ratio.ci_high, xmm0
    movsd   (FitResult PTR [r15]).aspect.ci_high, xmm0

    ; rotation_bias = atan2(b10 - b01, b00 + b11) * rad2deg
    movsd   xmm0, (FitResult PTR [r15]).b10
    subsd   xmm0, (FitResult PTR [r15]).b01
    movsd   xmm1, (FitResult PTR [r15]).b00
    addsd   xmm1, (FitResult PTR [r15]).b11
    call    math_atan2
    mulsd   xmm0, F_RAD2DEG
    movsd   (FitResult PTR [r15]).rotation_bias.val, xmm0
    movsd   (FitResult PTR [r15]).rotation.val, xmm0
    movsd   xmm1, REAL8 PTR [rsp+104]
    movapd  xmm2, xmm0
    subsd   xmm2, xmm1
    movsd   (FitResult PTR [r15]).rotation_bias.ci_low, xmm2
    movsd   (FitResult PTR [r15]).rotation.ci_low, xmm2
    addsd   xmm0, xmm1
    movsd   (FitResult PTR [r15]).rotation_bias.ci_high, xmm0
    movsd   (FitResult PTR [r15]).rotation.ci_high, xmm0

    ; shear = atan2(b00*b01 + b10*b11, gx*gy) * rad2deg
    movsd   xmm0, (FitResult PTR [r15]).b00
    mulsd   xmm0, (FitResult PTR [r15]).b01
    movsd   xmm1, (FitResult PTR [r15]).b10
    mulsd   xmm1, (FitResult PTR [r15]).b11
    addsd   xmm0, xmm1
    movsd   xmm1, REAL8 PTR [rsp+224]
    mulsd   xmm1, REAL8 PTR [rsp+232]
    call    math_atan2
    mulsd   xmm0, F_RAD2DEG
    movsd   (FitResult PTR [r15]).shear, xmm0

    ; Compute full_area and capped_area from current_area
    mov     r8, [rsp+200]               ; current_area
    ; Copy current_area into full_area and capped_area
    lea     rdi, (FitResult PTR [r15]).full_area
    mov     rsi, r8
    mov     rcx, SIZEOF OtdArea
    rep     movsb

    lea     rdi, (FitResult PTR [r15]).capped_area
    mov     rsi, r8
    mov     rcx, SIZEOF OtdArea
    rep     movsb

    ; full_area.area_w *= gx, area_h *= gy, rotation -= rotation_bias
    movsd   xmm0, (OtdArea PTR [r8]).area_w
    mulsd   xmm0, REAL8 PTR [rsp+224]
    movsd   (FitResult PTR [r15]).full_area.area_w, xmm0

    movsd   xmm0, (OtdArea PTR [r8]).area_h
    mulsd   xmm0, REAL8 PTR [rsp+232]
    movsd   (FitResult PTR [r15]).full_area.area_h, xmm0

    movsd   xmm0, (OtdArea PTR [r8]).rotation
    subsd   xmm0, (FitResult PTR [r15]).rotation_bias.val
    movsd   (FitResult PTR [r15]).full_area.rotation, xmm0

    ; capped_area: clamp gx, gy to [1 - max_size_step, 1 + max_size_step]
    movsd   xmm1, F_ONE
    subsd   xmm1, (FitSettings PTR [r14]).max_size_step
    movsd   xmm2, F_ONE
    addsd   xmm2, (FitSettings PTR [r14]).max_size_step

    movsd   xmm0, REAL8 PTR [rsp+224]
    call    math_clamp
    mulsd   xmm0, (OtdArea PTR [r8]).area_w
    movsd   (FitResult PTR [r15]).capped_area.area_w, xmm0

    movsd   xmm0, REAL8 PTR [rsp+232]
    call    math_clamp
    mulsd   xmm0, (OtdArea PTR [r8]).area_h
    movsd   (FitResult PTR [r15]).capped_area.area_h, xmm0

    ; Clamp rotation delta to [-max_rot, +max_rot]
    movsd   xmm0, (FitResult PTR [r15]).rotation_bias.val
    movsd   xmm2, (FitSettings PTR [r14]).max_rotation_step_deg
    movapd  xmm1, xmm2
    mulsd   xmm1, F_NEG_ONE
    call    math_clamp
    movsd   xmm1, (OtdArea PTR [r8]).rotation
    subsd   xmm1, xmm0
    movsd   (FitResult PTR [r15]).capped_area.rotation, xmm1

    ; Clamp both areas to tablet bounds
    lea     rcx, (FitResult PTR [r15]).full_area
    mov     rdx, [rsp+208]
    call    fit_clamp_area_to_tablet

    lea     rcx, (FitResult PTR [r15]).capped_area
    mov     rdx, [rsp+208]
    call    fit_clamp_area_to_tablet

    ; Set metadata
    mov     DWORD PTR (FitResult PTR [r15]).valid, 1
    mov     DWORD PTR (FitResult PTR [r15]).replay_count, 1
    mov     eax, DWORD PTR [rsp+216]
    mov     (FitResult PTR [r15]).sample_count, eax

    xor     eax, eax
    jmp     @epilogue

@fail:
    mov     eax, -1

@epilogue:
    add     rsp, 248
    pop     r15
    pop     r14
    pop     r13
    pop     r12
    pop     rdi
    pop     rsi
    pop     rbx
    ret
fit_compute ENDP

END