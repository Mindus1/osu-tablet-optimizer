; =============================================================================
; math.asm - SSE2 / x87 math routines and 2x2 / 3x3 linear solvers
; Target: Windows x86-64 MASM (ml64.exe), Win64 ABI
; =============================================================================

MATH_ASM_IMPL EQU 1
INCLUDE common.inc

.CONST
ALIGN 16
abs_mask    QWORD 7FFFFFFFFFFFFFFFh, 7FFFFFFFFFFFFFFFh
zero_f64    REAL8 0.0
eps_f64     REAL8 1.0e-12

.CODE

; -----------------------------------------------------------------------------
; double math_sqrt(double x)  [xmm0 -> xmm0]
; -----------------------------------------------------------------------------
PUBLIC math_sqrt
math_sqrt PROC
    maxsd   xmm0, zero_f64
    sqrtsd  xmm0, xmm0
    ret
math_sqrt ENDP

; -----------------------------------------------------------------------------
; double math_hypot(double x, double y)  [xmm0, xmm1 -> xmm0]
; -----------------------------------------------------------------------------
PUBLIC math_hypot
math_hypot PROC
    mulsd   xmm0, xmm0
    mulsd   xmm1, xmm1
    addsd   xmm0, xmm1
    sqrtsd  xmm0, xmm0
    ret
math_hypot ENDP

; -----------------------------------------------------------------------------
; double math_sin(double rad)  [xmm0 -> xmm0]
; -----------------------------------------------------------------------------
PUBLIC math_sin
math_sin PROC
    sub     rsp, 16
    movsd   REAL8 PTR [rsp], xmm0
    fld     REAL8 PTR [rsp]
    fsin
    fstp    REAL8 PTR [rsp]
    movsd   xmm0, REAL8 PTR [rsp]
    add     rsp, 16
    ret
math_sin ENDP

; -----------------------------------------------------------------------------
; double math_cos(double rad)  [xmm0 -> xmm0]
; -----------------------------------------------------------------------------
PUBLIC math_cos
math_cos PROC
    sub     rsp, 16
    movsd   REAL8 PTR [rsp], xmm0
    fld     REAL8 PTR [rsp]
    fcos
    fstp    REAL8 PTR [rsp]
    movsd   xmm0, REAL8 PTR [rsp]
    add     rsp, 16
    ret
math_cos ENDP

; -----------------------------------------------------------------------------
; double math_atan2(double y, double x)  [xmm0=y, xmm1=x -> xmm0]
; -----------------------------------------------------------------------------
PUBLIC math_atan2
math_atan2 PROC
    sub     rsp, 16
    movsd   REAL8 PTR [rsp], xmm0
    movsd   REAL8 PTR [rsp+8], xmm1
    fld     REAL8 PTR [rsp]         ; ST(0) = y
    fld     REAL8 PTR [rsp+8]       ; ST(0) = x, ST(1) = y
    fpatan                          ; ST(0) = atan2(y, x)
    fstp    REAL8 PTR [rsp]
    movsd   xmm0, REAL8 PTR [rsp]
    add     rsp, 16
    ret
math_atan2 ENDP

; -----------------------------------------------------------------------------
; double math_clamp(double x, double lo, double hi)  [xmm0, xmm1, xmm2 -> xmm0]
; -----------------------------------------------------------------------------
PUBLIC math_clamp
math_clamp PROC
    maxsd   xmm0, xmm1
    minsd   xmm0, xmm2
    ret
math_clamp ENDP

; -----------------------------------------------------------------------------
; double math_abs(double x)  [xmm0 -> xmm0]
; -----------------------------------------------------------------------------
PUBLIC math_abs
math_abs PROC
    andpd   xmm0, XMMWORD PTR abs_mask
    ret
math_abs ENDP

; -----------------------------------------------------------------------------
; int math_solve_2x2(const double *A4, const double *b2, double *x2)
;   rcx = A (row-major: a00, a01, a10, a11)
;   rdx = b (b0, b1)
;   r8  = x (out: x0, x1)
; Returns 0 on success, -1 if singular.
; -----------------------------------------------------------------------------
PUBLIC math_solve_2x2
math_solve_2x2 PROC
    movsd   xmm0, REAL8 PTR [rcx]       ; a00
    movsd   xmm1, REAL8 PTR [rcx+8]     ; a01
    movsd   xmm2, REAL8 PTR [rcx+16]    ; a10
    movsd   xmm3, REAL8 PTR [rcx+24]    ; a11

    ; det = a00*a11 - a01*a10
    movapd  xmm4, xmm0
    mulsd   xmm4, xmm3
    movapd  xmm5, xmm1
    mulsd   xmm5, xmm2
    subsd   xmm4, xmm5                  ; xmm4 = det

    movapd  xmm5, xmm4
    andpd   xmm5, XMMWORD PTR abs_mask
    ucomisd xmm5, eps_f64
    jb      @singular

    movsd   xmm5, REAL8 PTR [rdx]       ; b0
    movsd   xmm6, REAL8 PTR [rdx+8]     ; b1

    ; x0 = (b0*a11 - a01*b1) / det
    mulsd   xmm3, xmm5                  ; b0*a11
    mulsd   xmm1, xmm6                  ; a01*b1
    subsd   xmm3, xmm1
    divsd   xmm3, xmm4
    movsd   REAL8 PTR [r8], xmm3

    ; x1 = (a00*b1 - b0*a10) / det
    mulsd   xmm0, xmm6                  ; a00*b1
    mulsd   xmm2, xmm5                  ; a10*b0
    subsd   xmm0, xmm2
    divsd   xmm0, xmm4
    movsd   REAL8 PTR [r8+8], xmm0

    xor     eax, eax
    ret

@singular:
    mov     eax, -1
    ret
math_solve_2x2 ENDP

; -----------------------------------------------------------------------------
; int math_solve_3x3(const double *A9, const double *b3, double *x3)
;   rcx = A (row-major 3x3: a00..a22)
;   rdx = b (b0, b1, b2)
;   r8  = x (out: x0, x1, x2)
; Uses Cramer's rule with cofactor expansion. Returns 0 on success, -1 singular.
; -----------------------------------------------------------------------------
PUBLIC math_solve_3x3
math_solve_3x3 PROC
    sub     rsp, 72
    ; Local stack layout:
    ; [rsp+0]  = c00, [rsp+8]  = c01, [rsp+16] = c02
    ; [rsp+24] = det

    ; Load row 1 (a10, a11, a12) and row 2 (a20, a21, a22)
    ; c00 = a11*a22 - a12*a21
    movsd   xmm0, REAL8 PTR [rcx+32]    ; a11
    mulsd   xmm0, REAL8 PTR [rcx+64]    ; a22
    movsd   xmm1, REAL8 PTR [rcx+40]    ; a12
    mulsd   xmm1, REAL8 PTR [rcx+56]    ; a21
    subsd   xmm0, xmm1
    movsd   REAL8 PTR [rsp], xmm0       ; c00

    ; c01 = -(a10*a22 - a12*a20) = a12*a20 - a10*a22
    movsd   xmm0, REAL8 PTR [rcx+40]    ; a12
    mulsd   xmm0, REAL8 PTR [rcx+48]    ; a20
    movsd   xmm1, REAL8 PTR [rcx+24]    ; a10
    mulsd   xmm1, REAL8 PTR [rcx+64]    ; a22
    subsd   xmm0, xmm1
    movsd   REAL8 PTR [rsp+8], xmm0     ; c01

    ; c02 = a10*a21 - a11*a20
    movsd   xmm0, REAL8 PTR [rcx+24]    ; a10
    mulsd   xmm0, REAL8 PTR [rcx+56]    ; a21
    movsd   xmm1, REAL8 PTR [rcx+32]    ; a11
    mulsd   xmm1, REAL8 PTR [rcx+48]    ; a20
    subsd   xmm0, xmm1
    movsd   REAL8 PTR [rsp+16], xmm0    ; c02

    ; det = a00*c00 + a01*c01 + a02*c02
    movsd   xmm0, REAL8 PTR [rcx]       ; a00
    mulsd   xmm0, REAL8 PTR [rsp]
    movsd   xmm1, REAL8 PTR [rcx+8]     ; a01
    mulsd   xmm1, REAL8 PTR [rsp+8]
    addsd   xmm0, xmm1
    movsd   xmm1, REAL8 PTR [rcx+16]    ; a02
    mulsd   xmm1, REAL8 PTR [rsp+16]
    addsd   xmm0, xmm1
    movsd   REAL8 PTR [rsp+24], xmm0    ; det

    andpd   xmm0, XMMWORD PTR abs_mask
    ucomisd xmm0, eps_f64
    jb      @singular3

    ; c10 = a02*a21 - a01*a22
    movsd   xmm2, REAL8 PTR [rcx+16]
    mulsd   xmm2, REAL8 PTR [rcx+56]
    movsd   xmm3, REAL8 PTR [rcx+8]
    mulsd   xmm3, REAL8 PTR [rcx+64]
    subsd   xmm2, xmm3                  ; c10

    ; c20 = a01*a12 - a02*a11
    movsd   xmm3, REAL8 PTR [rcx+8]
    mulsd   xmm3, REAL8 PTR [rcx+40]
    movsd   xmm4, REAL8 PTR [rcx+16]
    mulsd   xmm4, REAL8 PTR [rcx+32]
    subsd   xmm3, xmm4                  ; c20

    ; x0 = (b0*c00 + b1*c10 + b2*c20) / det
    movsd   xmm0, REAL8 PTR [rdx]
    mulsd   xmm0, REAL8 PTR [rsp]
    movsd   xmm1, REAL8 PTR [rdx+8]
    mulsd   xmm1, xmm2
    addsd   xmm0, xmm1
    movsd   xmm1, REAL8 PTR [rdx+16]
    mulsd   xmm1, xmm3
    addsd   xmm0, xmm1
    divsd   xmm0, REAL8 PTR [rsp+24]
    movsd   REAL8 PTR [r8], xmm0

    ; c11 = a00*a22 - a02*a20
    movsd   xmm2, REAL8 PTR [rcx]
    mulsd   xmm2, REAL8 PTR [rcx+64]
    movsd   xmm3, REAL8 PTR [rcx+16]
    mulsd   xmm3, REAL8 PTR [rcx+48]
    subsd   xmm2, xmm3                  ; c11

    ; c21 = a02*a10 - a00*a12
    movsd   xmm3, REAL8 PTR [rcx+16]
    mulsd   xmm3, REAL8 PTR [rcx+24]
    movsd   xmm4, REAL8 PTR [rcx]
    mulsd   xmm4, REAL8 PTR [rcx+40]
    subsd   xmm3, xmm4                  ; c21

    ; x1 = (b0*c01 + b1*c11 + b2*c21) / det
    movsd   xmm0, REAL8 PTR [rdx]
    mulsd   xmm0, REAL8 PTR [rsp+8]
    movsd   xmm1, REAL8 PTR [rdx+8]
    mulsd   xmm1, xmm2
    addsd   xmm0, xmm1
    movsd   xmm1, REAL8 PTR [rdx+16]
    mulsd   xmm1, xmm3
    addsd   xmm0, xmm1
    divsd   xmm0, REAL8 PTR [rsp+24]
    movsd   REAL8 PTR [r8+8], xmm0

    ; c12 = a01*a20 - a00*a21
    movsd   xmm2, REAL8 PTR [rcx+8]
    mulsd   xmm2, REAL8 PTR [rcx+48]
    movsd   xmm3, REAL8 PTR [rcx]
    mulsd   xmm3, REAL8 PTR [rcx+56]
    subsd   xmm2, xmm3                  ; c12

    ; c22 = a00*a11 - a01*a10
    movsd   xmm3, REAL8 PTR [rcx]
    mulsd   xmm3, REAL8 PTR [rcx+32]
    movsd   xmm4, REAL8 PTR [rcx+8]
    mulsd   xmm4, REAL8 PTR [rcx+24]
    subsd   xmm3, xmm4                  ; c22

    ; x2 = (b0*c02 + b1*c12 + b2*c22) / det
    movsd   xmm0, REAL8 PTR [rdx]
    mulsd   xmm0, REAL8 PTR [rsp+16]
    movsd   xmm1, REAL8 PTR [rdx+8]
    mulsd   xmm1, xmm2
    addsd   xmm0, xmm1
    movsd   xmm1, REAL8 PTR [rdx+16]
    mulsd   xmm1, xmm3
    addsd   xmm0, xmm1
    divsd   xmm0, REAL8 PTR [rsp+24]
    movsd   REAL8 PTR [r8+16], xmm0

    add     rsp, 72
    xor     eax, eax
    ret

@singular3:
    add     rsp, 72
    mov     eax, -1
    ret
math_solve_3x3 ENDP

END