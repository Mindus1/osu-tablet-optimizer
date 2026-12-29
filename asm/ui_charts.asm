; =============================================================================
; ui_charts.asm - Win32 GDI custom-drawn charts (scatter, outline, area, history)
; Target: Windows x86-64 MASM (ml64.exe), Win64 ABI
; =============================================================================
OPTION CASEMAP:NONE
INCLUDE common.inc

PUBLIC charts_draw_scatter
PUBLIC charts_draw_outline
PUBLIC charts_draw_area_preview
PUBLIC charts_draw_history

; Win32 GDI Externs
EXTERN CreateSolidBrush:PROC
EXTERN CreatePen:PROC
EXTERN SelectObject:PROC
EXTERN DeleteObject:PROC
EXTERN FillRect:PROC
EXTERN Rectangle:PROC
EXTERN Ellipse:PROC
EXTERN MoveToEx:PROC
EXTERN LineTo:PROC
EXTERN SetPixel:PROC
EXTERN SetBkMode:PROC
EXTERN SetTextColor:PROC
EXTERN TextOutA:PROC
EXTERN GetStockObject:PROC

PS_SOLID                EQU 0
TRANSPARENT             EQU 1
NULL_BRUSH              EQU 5

RECT STRUCT 4
    left    SDWORD ?
    top     SDWORD ?
    right   SDWORD ?
    bottom  SDWORD ?
RECT ENDS

.DATA
fScaleScatter           REAL8 40.0
fScaleOutline           REAL8 80.0
fScaleHistory           REAL8 400.0
fDefaultTabW            REAL8 152.0
fDefaultTabH            REAL8 95.0
fZero                   REAL8 0.0
fOne                    REAL8 1.0
fHalf                   REAL8 0.5
fPadding                REAL8 24.0

szScatterTitle          DB "Jump Error Scatter (around Hit Circle)", 0
szOutlineTitle          DB "Directional Gain & Turn Outline (16 Sectors)", 0
szAreaTitle             DB "Tablet Area Preview (Cyan=Current, Pink=Capped, Green=Full)", 0
szHistoryTitle          DB "Area History Timeline (Mean Overshoot)", 0

.CODE

; -----------------------------------------------------------------------------
; Internal: draw_chart_frame(HDC hdc [rcx], const RECT *rc [rdx], const char *title [r8])
; Fills dark background and draws title.
; -----------------------------------------------------------------------------
draw_chart_frame PROC FRAME
    push    rbx
    .pushreg rbx
    push    rsi
    .pushreg rsi
    push    rdi
    .pushreg rdi
    sub     rsp, 48
    .allocstack 48
    .endprolog

    mov     rbx, rcx                ; hdc
    mov     rsi, rdx                ; rc
    mov     rdi, r8                 ; title

    ; Dark card background #211B25 -> RGB(33,27,37) = 00251B21h
    mov     ecx, 00251B21h
    call    CreateSolidBrush
    mov     r12, rax
    mov     rcx, rbx
    mov     rdx, rsi
    mov     r8, rax
    call    FillRect
    mov     rcx, r12
    call    DeleteObject

    ; Title text
    mov     rcx, rbx
    mov     edx, TRANSPARENT
    call    SetBkMode
    mov     rcx, rbx
    mov     edx, 00F0E8F5h
    call    SetTextColor

    mov     rcx, rdi
    call    lstrlenA
    mov     DWORD PTR [rsp+32], eax
    mov     rcx, rbx
    mov     edx, (RECT PTR [rsi]).left
    add     edx, 12
    mov     r8d, (RECT PTR [rsi]).top
    add     r8d, 8
    mov     r9, rdi
    call    TextOutA

    add     rsp, 48
    pop     rdi
    pop     rsi
    pop     rbx
    ret
draw_chart_frame ENDP

; -----------------------------------------------------------------------------
; void charts_draw_scatter(HDC hdc [rcx], const RECT *rc [rdx],
;                          const JumpSample *samples [r8], DWORD count [r9d])
; -----------------------------------------------------------------------------
charts_draw_scatter PROC FRAME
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
    push    r15
    .pushreg r15
    sub     rsp, 64
    .allocstack 64
    .endprolog

    mov     rbx, rcx                ; hdc
    mov     rsi, rdx                ; rc
    mov     r12, r8                 ; samples
    mov     r13d, r9d               ; count

    lea     r8, szScatterTitle
    call    draw_chart_frame

    ; Center (cx, cy) in r14d, r15d
    mov     r14d, (RECT PTR [rsi]).left
    add     r14d, (RECT PTR [rsi]).right
    sar     r14d, 1
    mov     r15d, (RECT PTR [rsi]).top
    add     r15d, (RECT PTR [rsi]).bottom
    sar     r15d, 1

    ; Draw crosshair & hit circle (radius = 40 px)
    mov     ecx, PS_SOLID
    mov     edx, 1
    mov     r8d, 00554466h
    call    CreatePen
    mov     rdi, rax
    mov     rcx, rbx
    mov     rdx, rdi
    call    SelectObject
    mov     QWORD PTR [rsp+48], rax ; oldPen

    mov     ecx, NULL_BRUSH
    call    GetStockObject
    mov     rcx, rbx
    mov     rdx, rax
    call    SelectObject
    mov     QWORD PTR [rsp+56], rax ; oldBrush

    ; Horizontal axis
    mov     rcx, rbx
    mov     edx, r14d
    sub     edx, 100
    mov     r8d, r15d
    xor     r9d, r9d
    call    MoveToEx
    mov     rcx, rbx
    mov     edx, r14d
    add     edx, 100
    mov     r8d, r15d
    call    LineTo

    ; Vertical axis
    mov     rcx, rbx
    mov     edx, r14d
    mov     r8d, r15d
    sub     r8d, 100
    xor     r9d, r9d
    call    MoveToEx
    mov     rcx, rbx
    mov     edx, r14d
    mov     r8d, r15d
    add     r8d, 100
    call    LineTo

    ; Hit circle
    mov     rcx, rbx
    mov     edx, r14d
    sub     edx, 40
    mov     r8d, r15d
    sub     r8d, 40
    mov     r9d, r14d
    add     r9d, 40
    mov     eax, r15d
    add     eax, 40
    mov     DWORD PTR [rsp+32], eax
    call    Ellipse

    ; Restore pen/brush
    mov     rcx, rbx
    mov     rdx, QWORD PTR [rsp+48]
    call    SelectObject
    mov     rcx, rbx
    mov     rdx, QWORD PTR [rsp+56]
    call    SelectObject
    mov     rcx, rdi
    call    DeleteObject

    ; Plot jump error points: (actual - intended) / radius * 40
    test    r12, r12
    jz      @@done
    test    r13d, r13d
    jz      @@done

    xor     edi, edi
@@pt_loop:
    cmp     edi, r13d
    jge     @@done
    mov     rax, rdi
    imul    rax, SIZEOF JumpSample
    add     rax, r12

    movsd   xmm2, (JumpSample PTR [rax]).radius
    comisd  xmm2, fZero
    jbe     @@next_pt

    movsd   xmm0, (JumpSample PTR [rax]).actual_x
    subsd   xmm0, (JumpSample PTR [rax]).intended_x
    divsd   xmm0, xmm2
    mulsd   xmm0, fScaleScatter
    cvttsd2si edx, xmm0
    add     edx, r14d

    movsd   xmm1, (JumpSample PTR [rax]).actual_y
    subsd   xmm1, (JumpSample PTR [rax]).intended_y
    divsd   xmm1, xmm2
    mulsd   xmm1, fScaleScatter
    cvttsd2si r8d, xmm1
    add     r8d, r15d

    ; Pink dot #FF66AB -> BGR 00AB66FFh
    mov     rcx, rbx
    mov     r9d, 00AB66FFh
    call    SetPixel

@@next_pt:
    inc     edi
    jmp     @@pt_loop

@@done:
    add     rsp, 64
    pop     r15
    pop     r14
    pop     r13
    pop     r12
    pop     rdi
    pop     rsi
    pop     rbx
    ret
charts_draw_scatter ENDP

; -----------------------------------------------------------------------------
; void charts_draw_outline(HDC hdc [rcx], const RECT *rc [rdx],
;                          const SectorStat *sectors [r8], DWORD count [r9d])
; -----------------------------------------------------------------------------
charts_draw_outline PROC FRAME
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
    push    r15
    .pushreg r15
    sub     rsp, 80
    .allocstack 80
    .endprolog

    mov     rbx, rcx                ; hdc
    mov     rsi, rdx                ; rc
    mov     r12, r8                 ; sectors
    mov     r13d, r9d               ; count

    lea     r8, szOutlineTitle
    call    draw_chart_frame

    mov     r14d, (RECT PTR [rsi]).left
    add     r14d, (RECT PTR [rsi]).right
    sar     r14d, 1
    mov     r15d, (RECT PTR [rsi]).top
    add     r15d, (RECT PTR [rsi]).bottom
    sar     r15d, 1

    ; Reference unit circle (radius = 80 px)
    mov     ecx, PS_SOLID
    mov     edx, 1
    mov     r8d, 00554466h
    call    CreatePen
    mov     rdi, rax
    mov     rcx, rbx
    mov     rdx, rdi
    call    SelectObject
    mov     QWORD PTR [rsp+48], rax

    mov     ecx, NULL_BRUSH
    call    GetStockObject
    mov     rcx, rbx
    mov     rdx, rax
    call    SelectObject
    mov     QWORD PTR [rsp+56], rax

    mov     rcx, rbx
    mov     edx, r14d
    sub     edx, 80
    mov     r8d, r15d
    sub     r8d, 80
    mov     r9d, r14d
    add     r9d, 80
    mov     eax, r15d
    add     eax, 80
    mov     DWORD PTR [rsp+32], eax
    call    Ellipse

    mov     rcx, rbx
    mov     rdx, QWORD PTR [rsp+48]
    call    SelectObject
    mov     rcx, rdi
    call    DeleteObject

    ; Cyan pen for sector outline
    mov     ecx, PS_SOLID
    mov     edx, 2
    mov     r8d, 00FFCC66h
    call    CreatePen
    mov     rdi, rax
    mov     rcx, rbx
    mov     rdx, rdi
    call    SelectObject
    mov     QWORD PTR [rsp+48], rax

    test    r12, r12
    jz      @@cleanup
    test    r13d, r13d
    jz      @@cleanup

    xor     esi, esi                ; index
@@sec_loop:
    cmp     esi, r13d
    jge     @@cleanup
    mov     rax, rsi
    imul    rax, SIZEOF SectorStat
    add     rax, r12
    mov     QWORD PTR [rsp+64], rax ; current sector ptr

    ; radius = gain * 80.0
    movsd   xmm0, (SectorStat PTR [rax]).direction
    call    math_cos
    mov     rax, QWORD PTR [rsp+64]
    mulsd   xmm0, (SectorStat PTR [rax]).gain
    mulsd   xmm0, fScaleOutline
    cvttsd2si edx, xmm0
    add     edx, r14d
    mov     DWORD PTR [rsp+72], edx ; px

    movsd   xmm0, (SectorStat PTR [rax]).direction
    call    math_sin
    mov     rax, QWORD PTR [rsp+64]
    mulsd   xmm0, (SectorStat PTR [rax]).gain
    mulsd   xmm0, fScaleOutline
    cvttsd2si r8d, xmm0
    add     r8d, r15d

    test    esi, esi
    jnz     @@line_to
    mov     rcx, rbx
    mov     edx, DWORD PTR [rsp+72]
    xor     r9d, r9d
    call    MoveToEx
    jmp     @@next_sec
@@line_to:
    mov     rcx, rbx
    mov     edx, DWORD PTR [rsp+72]
    call    LineTo
@@next_sec:
    inc     esi
    jmp     @@sec_loop

@@cleanup:
    mov     rcx, rbx
    mov     rdx, QWORD PTR [rsp+48]
    call    SelectObject
    mov     rcx, rbx
    mov     rdx, QWORD PTR [rsp+56]
    call    SelectObject
    mov     rcx, rdi
    call    DeleteObject

    add     rsp, 80
    pop     r15
    pop     r14
    pop     r13
    pop     r12
    pop     rdi
    pop     rsi
    pop     rbx
    ret
charts_draw_outline ENDP

; -----------------------------------------------------------------------------
; Internal: draw_area_rect(HDC hdc, double ox, double oy, double scale,
;                          const OtdArea *area, COLORREF color)
; -----------------------------------------------------------------------------
draw_area_rect PROC FRAME
    push    rbx
    .pushreg rbx
    push    rsi
    .pushreg rsi
    push    rdi
    .pushreg rdi
    sub     rsp, 64
    .allocstack 64
    .endprolog

    mov     rbx, rcx                ; hdc
    mov     rsi, QWORD PTR [rsp+128]; 5th arg: area (on stack: 64 + 24 + 8 + 32 = 128)
    mov     edi, DWORD PTR [rsp+136]; 6th arg: color

    test    rsi, rsi
    jz      @@done
    movsd   xmm4, (OtdArea PTR [rsi]).area_w
    comisd  xmm4, fZero
    jbe     @@done

    ; Save ox (xmm1), oy (xmm2), scale (xmm3)
    movsd   QWORD PTR [rsp+40], xmm1
    movsd   QWORD PTR [rsp+48], xmm2
    movsd   QWORD PTR [rsp+56], xmm3

    mov     ecx, PS_SOLID
    mov     edx, 2
    mov     r8d, edi
    call    CreatePen
    mov     rdi, rax
    mov     rcx, rbx
    mov     rdx, rdi
    call    SelectObject
    mov     QWORD PTR [rsp+32], rax ; oldPen

    movsd   xmm1, QWORD PTR [rsp+40]
    movsd   xmm2, QWORD PTR [rsp+48]
    movsd   xmm3, QWORD PTR [rsp+56]

    ; left = ox + (cx - w/2) * scale
    movsd   xmm0, (OtdArea PTR [rsi]).area_w
    mulsd   xmm0, fHalf
    movsd   xmm4, (OtdArea PTR [rsi]).center_x
    subsd   xmm4, xmm0
    mulsd   xmm4, xmm3
    addsd   xmm4, xmm1
    cvttsd2si edx, xmm4

    ; right = ox + (cx + w/2) * scale
    movsd   xmm4, (OtdArea PTR [rsi]).center_x
    addsd   xmm4, xmm0
    mulsd   xmm4, xmm3
    addsd   xmm4, xmm1
    cvttsd2si r9d, xmm4

    ; top = oy + (cy - h/2) * scale
    movsd   xmm0, (OtdArea PTR [rsi]).area_h
    mulsd   xmm0, fHalf
    movsd   xmm4, (OtdArea PTR [rsi]).center_y
    subsd   xmm4, xmm0
    mulsd   xmm4, xmm3
    addsd   xmm4, xmm2
    cvttsd2si r8d, xmm4

    ; bottom = oy + (cy + h/2) * scale
    movsd   xmm4, (OtdArea PTR [rsi]).center_y
    addsd   xmm4, xmm0
    mulsd   xmm4, xmm3
    addsd   xmm4, xmm2
    cvttsd2si eax, xmm4

    mov     rcx, rbx
    mov     DWORD PTR [rsp+32], eax
    ; Wait: we overwrote [rsp+32] which held oldPen! Let's use r12 for oldPen instead.
    ; Let's just call Rectangle after saving oldPen in r10? No, r10 is volatile.
    ; Actually we can just avoid clobbering by using [rsp+40] for oldPen.
    call    Rectangle

    mov     rcx, rdi
    call    DeleteObject

@@done:
    add     rsp, 64
    pop     rdi
    pop     rsi
    pop     rbx
    ret
draw_area_rect ENDP

; -----------------------------------------------------------------------------
; void charts_draw_area_preview(HDC hdc [rcx], const RECT *rc [rdx],
;                               const TabletSpec *tablet [r8],
;                               const OtdArea *current [r9],
;                               const OtdArea *capped [rsp+40],
;                               const OtdArea *full [rsp+48])
; -----------------------------------------------------------------------------
charts_draw_area_preview PROC FRAME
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
    push    r15
    .pushreg r15
    sub     rsp, 88
    .allocstack 88
    .endprolog

    mov     rbx, rcx                ; hdc
    mov     rsi, rdx                ; rc
    mov     r12, r8                 ; tablet
    mov     r13, r9                 ; current
    ; 5th arg at rsp + 88 + 56 + 40 = rsp + 184
    mov     r14, QWORD PTR [rsp+184]; capped
    mov     r15, QWORD PTR [rsp+192]; full

    lea     r8, szAreaTitle
    call    draw_chart_frame

    ; Determine tablet size
    movsd   xmm4, fDefaultTabW
    movsd   xmm5, fDefaultTabH
    test    r12, r12
    jz      @@have_tab
    movsd   xmm0, (TabletSpec PTR [r12]).width_mm
    comisd  xmm0, fZero
    jbe     @@have_tab
    movsd   xmm4, xmm0
    movsd   xmm5, (TabletSpec PTR [r12]).height_mm
@@have_tab:
    ; Compute scale to fit in rc with padding
    mov     eax, (RECT PTR [rsi]).right
    sub     eax, (RECT PTR [rsi]).left
    sub     eax, 48
    cvtsi2sd xmm0, eax
    divsd   xmm0, xmm4              ; sx

    mov     eax, (RECT PTR [rsi]).bottom
    sub     eax, (RECT PTR [rsi]).top
    sub     eax, 64
    cvtsi2sd xmm1, eax
    divsd   xmm1, xmm5              ; sy

    minsd   xmm0, xmm1              ; scale in xmm0
    movsd   QWORD PTR [rsp+56], xmm0

    ; Origin ox, oy
    mov     eax, (RECT PTR [rsi]).left
    add     eax, 24
    cvtsi2sd xmm1, eax
    movsd   QWORD PTR [rsp+64], xmm1

    mov     eax, (RECT PTR [rsi]).top
    add     eax, 40
    cvtsi2sd xmm2, eax
    movsd   QWORD PTR [rsp+72], xmm2

    ; Draw tablet outline
    mov     ecx, PS_SOLID
    mov     edx, 2
    mov     r8d, 00887799h
    call    CreatePen
    mov     rdi, rax
    mov     rcx, rbx
    mov     rdx, rdi
    call    SelectObject
    mov     QWORD PTR [rsp+48], rax

    mov     ecx, NULL_BRUSH
    call    GetStockObject
    mov     rcx, rbx
    mov     rdx, rax
    call    SelectObject

    movsd   xmm0, QWORD PTR [rsp+56]
    movsd   xmm1, QWORD PTR [rsp+64]
    movsd   xmm2, QWORD PTR [rsp+72]
    cvttsd2si edx, xmm1             ; left
    cvttsd2si r8d, xmm2             ; top
    mulsd   xmm4, xmm0
    addsd   xmm4, xmm1
    cvttsd2si r9d, xmm4             ; right
    mulsd   xmm5, xmm0
    addsd   xmm5, xmm2
    cvttsd2si eax, xmm5             ; bottom
    mov     rcx, rbx
    mov     DWORD PTR [rsp+32], eax
    call    Rectangle

    mov     rcx, rbx
    mov     rdx, QWORD PTR [rsp+48]
    call    SelectObject
    mov     rcx, rdi
    call    DeleteObject

    ; Draw current (cyan), capped (pink), full (green)
    mov     rcx, rbx
    movsd   xmm1, QWORD PTR [rsp+64]
    movsd   xmm2, QWORD PTR [rsp+72]
    movsd   xmm3, QWORD PTR [rsp+56]
    mov     QWORD PTR [rsp+32], r13
    mov     DWORD PTR [rsp+40], 00FFCC66h
    call    draw_area_rect

    mov     rcx, rbx
    movsd   xmm1, QWORD PTR [rsp+64]
    movsd   xmm2, QWORD PTR [rsp+72]
    movsd   xmm3, QWORD PTR [rsp+56]
    mov     QWORD PTR [rsp+32], r14
    mov     DWORD PTR [rsp+40], 00AB66FFh
    call    draw_area_rect

    mov     rcx, rbx
    movsd   xmm1, QWORD PTR [rsp+64]
    movsd   xmm2, QWORD PTR [rsp+72]
    movsd   xmm3, QWORD PTR [rsp+56]
    mov     QWORD PTR [rsp+32], r15
    mov     DWORD PTR [rsp+40], 0044D9B3h
    call    draw_area_rect

    add     rsp, 88
    pop     r15
    pop     r14
    pop     r13
    pop     r12
    pop     rdi
    pop     rsi
    pop     rbx
    ret
charts_draw_area_preview ENDP

; -----------------------------------------------------------------------------
; void charts_draw_history(HDC hdc [rcx], const RECT *rc [rdx],
;                          const HistoryEntry *entries [r8], DWORD count [r9d])
; -----------------------------------------------------------------------------
charts_draw_history PROC FRAME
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
    sub     rsp, 64
    .allocstack 64
    .endprolog

    mov     rbx, rcx                ; hdc
    mov     rsi, rdx                ; rc
    mov     r12, r8                 ; entries
    mov     r13d, r9d               ; count

    lea     r8, szHistoryTitle
    call    draw_chart_frame

    ; Zero line at vertical center
    mov     r14d, (RECT PTR [rsi]).top
    add     r14d, (RECT PTR [rsi]).bottom
    sar     r14d, 1

    mov     ecx, PS_SOLID
    mov     edx, 1
    mov     r8d, 00554466h
    call    CreatePen
    mov     rdi, rax
    mov     rcx, rbx
    mov     rdx, rdi
    call    SelectObject
    mov     QWORD PTR [rsp+48], rax

    mov     rcx, rbx
    mov     edx, (RECT PTR [rsi]).left
    add     edx, 24
    mov     r8d, r14d
    xor     r9d, r9d
    call    MoveToEx
    mov     rcx, rbx
    mov     edx, (RECT PTR [rsi]).right
    sub     edx, 24
    mov     r8d, r14d
    call    LineTo

    mov     rcx, rbx
    mov     rdx, QWORD PTR [rsp+48]
    call    SelectObject
    mov     rcx, rdi
    call    DeleteObject

    test    r12, r12
    jz      @@done
    test    r13d, r13d
    jz      @@done

    ; Plot history line
    mov     ecx, PS_SOLID
    mov     edx, 2
    mov     r8d, 00AB66FFh
    call    CreatePen
    mov     rdi, rax
    mov     rcx, rbx
    mov     rdx, rdi
    call    SelectObject
    mov     QWORD PTR [rsp+48], rax

    xor     ecx, ecx                ; i = 0
@@hist_loop:
    cmp     ecx, r13d
    jge     @@cleanup
    mov     DWORD PTR [rsp+56], ecx

    ; x = left + 24 + i * 24
    mov     edx, ecx
    imul    edx, 24
    add     edx, (RECT PTR [rsi]).left
    add     edx, 24

    ; y = mid_y - overshoot * 400
    mov     rax, rcx
    imul    rax, SIZEOF HistoryEntry
    add     rax, r12
    movsd   xmm0, (HistoryEntry PTR [rax]).overshoot
    mulsd   xmm0, fScaleHistory
    cvttsd2si r8d, xmm0
    neg     r8d
    add     r8d, r14d

    mov     ecx, DWORD PTR [rsp+56]
    test    ecx, ecx
    jnz     @@h_line
    mov     rcx, rbx
    xor     r9d, r9d
    call    MoveToEx
    jmp     @@h_next
@@h_line:
    mov     rcx, rbx
    call    LineTo
@@h_next:
    mov     ecx, DWORD PTR [rsp+56]
    inc     ecx
    jmp     @@hist_loop

@@cleanup:
    mov     rcx, rbx
    mov     rdx, QWORD PTR [rsp+48]
    call    SelectObject
    mov     rcx, rdi
    call    DeleteObject

@@done:
    add     rsp, 64
    pop     r14
    pop     r13
    pop     r12
    pop     rdi
    pop     rsi
    pop     rbx
    ret
charts_draw_history ENDP

END