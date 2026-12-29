; =============================================================================
; common.inc - Shared constants, Win32 externs, struct layouts, and core API
; Target: Windows x86-64 MASM (ml64.exe), Win64 ABI
; =============================================================================

; -----------------------------------------------------------------------------
; Win32 Constants
; -----------------------------------------------------------------------------
GENERIC_READ            EQU 80000000h
GENERIC_WRITE           EQU 40000000h
FILE_SHARE_READ         EQU 00000001h
OPEN_EXISTING           EQU 3
CREATE_ALWAYS           EQU 2
FILE_ATTRIBUTE_NORMAL   EQU 00000080h
INVALID_HANDLE_VALUE    EQU -1

MEM_COMMIT              EQU 00001000h
MEM_RESERVE             EQU 00002000h
MEM_RELEASE             EQU 00008000h
PAGE_READWRITE          EQU 00000004h
HEAP_ZERO_MEMORY        EQU 00000008h

CP_UTF8                 EQU 65001

; -----------------------------------------------------------------------------
; Domain Constants (osu! / OpenTabletDriver)
; -----------------------------------------------------------------------------
MAX_PATH_LEN            EQU 260
MAX_SECTORS             EQU 16
MIN_SAMPLES             EQU 50
MIN_REPLAY_SAMPLES      EQU 20
MIN_SECTOR_SAMPLES      EQU 10

KEY_A_MASK              EQU 5           ; K1 | M1 (1 | 4)
KEY_B_MASK              EQU 10          ; K2 | M2 (2 | 8)

MOD_NF                  EQU 00000001h
MOD_EZ                  EQU 00000002h
MOD_TD                  EQU 00000004h
MOD_HD                  EQU 00000008h
MOD_HR                  EQU 00000010h
MOD_SD                  EQU 00000020h
MOD_DT                  EQU 00000040h
MOD_RX                  EQU 00000080h
MOD_HT                  EQU 00000100h
MOD_NC                  EQU 00000200h
MOD_FL                  EQU 00000400h
MOD_SO                  EQU 00001000h
MOD_MR                  EQU 40000000h

; UI Tab Indices
TAB_REPLAYS             EQU 0
TAB_ANALYSIS            EQU 1
TAB_AREA                EQU 2
TAB_HISTORY             EQU 3
TAB_SETUP               EQU 4

; -----------------------------------------------------------------------------
; Win32 API Externs (kernel32, user32, gdi32, comdlg32, shell32, comctl32)
; -----------------------------------------------------------------------------
EXTERN GetProcessHeap:PROC
EXTERN HeapAlloc:PROC
EXTERN HeapReAlloc:PROC
EXTERN HeapFree:PROC
EXTERN VirtualAlloc:PROC
EXTERN VirtualFree:PROC
EXTERN CreateFileA:PROC
EXTERN ReadFile:PROC
EXTERN WriteFile:PROC
EXTERN GetFileSizeEx:PROC
EXTERN CloseHandle:PROC
EXTERN FindFirstFileA:PROC
EXTERN FindNextFileA:PROC
EXTERN FindClose:PROC
EXTERN GetEnvironmentVariableA:PROC
EXTERN GetModuleHandleA:PROC
EXTERN ExitProcess:PROC
EXTERN lstrlenA:PROC
EXTERN lstrcpyA:PROC
EXTERN lstrcatA:PROC
EXTERN lstrcmpA:PROC
EXTERN lstrcmpiA:PROC

; -----------------------------------------------------------------------------
; Core Struct Layouts (Win64 natural alignment)
; -----------------------------------------------------------------------------

ReplayFrame STRUCT 8
    time_ms     QWORD ?
    x           REAL4 ?
    y           REAL4 ?
    keys        DWORD ?
    _pad        DWORD ?
ReplayFrame ENDS

ReplayData STRUCT 8
    mode        DWORD ?
    version     DWORD ?
    beatmap_md5 BYTE 36 DUP (?)
    player      BYTE 64 DUP (?)
    count_300   WORD ?
    count_100   WORD ?
    count_50    WORD ?
    count_miss  WORD ?
    legacy_mods DWORD ?
    _pad0       DWORD ?
    played_at_ms QWORD ?
    frames_ptr  QWORD ?
    frame_count DWORD ?
    frame_cap   DWORD ?
ReplayData ENDS

HitObject STRUCT 8
    time_ms     REAL8 ?
    x           REAL8 ?
    y           REAL8 ?
    is_circle   DWORD ?
    stacked     DWORD ?
HitObject ENDS

BeatmapData STRUCT 8
    circle_size     REAL8 ?
    overall_diff    REAL8 ?
    approach_rate   REAL8 ?
    stack_leniency  REAL8 ?
    objects_ptr     QWORD ?
    object_count    DWORD ?
    object_cap      DWORD ?
    map_title       BYTE 128 DUP (?)
    md5             BYTE 36 DUP (?)
    _pad0           DWORD ?
BeatmapData ENDS

JumpSample STRUCT 8
    intended_x  REAL8 ?
    intended_y  REAL8 ?
    actual_x    REAL8 ?
    actual_y    REAL8 ?
    radius      REAL8 ?
    dir_angle   REAL8 ?
JumpSample ENDS

Estimate STRUCT 8
    val         REAL8 ?
    ci_low      REAL8 ?
    ci_high     REAL8 ?
Estimate ENDS

OtdArea STRUCT 8
    area_w      REAL8 ?
    area_h      REAL8 ?
    center_x    REAL8 ?
    center_y    REAL8 ?
    rotation    REAL8 ?
    display_w   REAL8 ?
    display_h   REAL8 ?
OtdArea ENDS

TabletSpec STRUCT 8
    tablet_name BYTE 64 DUP (?)
    width_mm    REAL8 ?
    height_mm   REAL8 ?
TabletSpec ENDS

SectorStat STRUCT 8
    direction   REAL8 ?
    gain        REAL8 ?
    turn        REAL8 ?
    samples     DWORD ?
    _pad0       DWORD ?
SectorStat ENDS

FitSettings STRUCT 8
    min_jump_radii          REAL8 ?
    max_error_radii         REAL8 ?
    max_size_step           REAL8 ?
    max_rotation_step_deg   REAL8 ?
FitSettings ENDS

FitResult STRUCT 8
    valid           DWORD ?
    replay_count    DWORD ?
    sample_count    DWORD ?
    _pad0           DWORD ?
    overshoot       Estimate <>
    rotation_bias   Estimate <>
    axis_ratio      Estimate <>
    size_scale      Estimate <>
    aspect          Estimate <>
    rotation        Estimate <>
    shear           REAL8 ?
    edge_stop       REAL8 ?
    b00             REAL8 ?
    b01             REAL8 ?
    b10             REAL8 ?
    b11             REAL8 ?
    full_area       OtdArea <>
    capped_area     OtdArea <>
FitResult ENDS

HistoryEntry STRUCT 8
    played_at_ms    QWORD ?
    overshoot       REAL8 ?
    rotation_bias   REAL8 ?
    axis_ratio      REAL8 ?
    edge_stop       REAL8 ?
    area_w          REAL8 ?
    area_h          REAL8 ?
    area_rot        REAL8 ?
HistoryEntry ENDS

AppState STRUCT 8
    hInstance       QWORD ?
    hMainWnd        QWORD ?
    hTabCtrl        QWORD ?
    hFont           QWORD ?
    active_tab      DWORD ?
    _pad0           DWORD ?
    osu_dir         BYTE MAX_PATH_LEN DUP (?)
    otd_path        BYTE MAX_PATH_LEN DUP (?)
    last_replay     BYTE MAX_PATH_LEN DUP (?)
    last_beatmap    BYTE MAX_PATH_LEN DUP (?)
    status_text     BYTE 256 DUP (?)
    settings        FitSettings <>
    current_area    OtdArea <>
    tablet          TabletSpec <>
    fit             FitResult <>
    sectors         SectorStat MAX_SECTORS DUP (<>)
    samples_ptr     QWORD ?
    sample_count    DWORD ?
    sample_cap      DWORD ?
    history_ptr     QWORD ?
    history_count   DWORD ?
    history_cap     DWORD ?
AppState ENDS

; -----------------------------------------------------------------------------
; Exported Core Engine Symbols (asm-core)
; Each defining module sets <MOD>_ASM_IMPL EQU 1 before INCLUDE common.inc
; -----------------------------------------------------------------------------

IFNDEF MATH_ASM_IMPL
    ; double math_sqrt(double x)
    EXTERN math_sqrt:PROC
    ; double math_hypot(double x, double y)
    EXTERN math_hypot:PROC
    ; double math_sin(double rad)
    EXTERN math_sin:PROC
    ; double math_cos(double rad)
    EXTERN math_cos:PROC
    ; double math_atan2(double y, double x)
    EXTERN math_atan2:PROC
    ; double math_clamp(double x, double lo, double hi)
    EXTERN math_clamp:PROC
    ; double math_abs(double x)
    EXTERN math_abs:PROC
    ; int math_solve_3x3(const double *A9, const double *b3, double *x3)
    EXTERN math_solve_3x3:PROC
    ; int math_solve_2x2(const double *A4, const double *b2, double *x2)
    EXTERN math_solve_2x2:PROC
ENDIF

IFNDEF LZMA_ASM_IMPL
    ; int64_t lzma_decompress(const uint8_t *src, uint64_t src_len,
    ;                         uint8_t *dst, uint64_t dst_cap)
    ; Returns decompressed byte count >= 0, or -1 on error.
    EXTERN lzma_decompress:PROC
ENDIF

IFNDEF REPLAY_ASM_IMPL
    ; int replay_parse_file(const char *path, ReplayData *out_replay)
    ; Returns 0 on success, non-zero on error.
    EXTERN replay_parse_file:PROC
    ; int replay_parse_mem(const uint8_t *buf, uint64_t len, ReplayData *out_replay)
    EXTERN replay_parse_mem:PROC
    ; void replay_free(ReplayData *replay)
    EXTERN replay_free:PROC
ENDIF

IFNDEF BEATMAP_ASM_IMPL
    ; int beatmap_parse_file(const char *path, BeatmapData *out_map)
    ; Returns 0 on success, non-zero on error.
    EXTERN beatmap_parse_file:PROC
    ; int beatmap_parse_mem(const uint8_t *buf, uint64_t len, BeatmapData *out_map)
    EXTERN beatmap_parse_mem:PROC
    ; void beatmap_free(BeatmapData *map)
    EXTERN beatmap_free:PROC
ENDIF

IFNDEF HITS_ASM_IMPL
    ; double hits_cs_to_radius(double cs)
    EXTERN hits_cs_to_radius:PROC
    ; double hits_od_to_hit_window(double od)
    EXTERN hits_od_to_hit_window:PROC
    ; int hits_extract_jumps(const ReplayData *replay, const BeatmapData *map,
    ;                        JumpSample *out_samples, uint32_t max_samples)
    ; Returns number of extracted jump samples (>= 0), or -1 on error.
    EXTERN hits_extract_jumps:PROC
ENDIF

IFNDEF FIT_ASM_IMPL
    ; void fit_default_settings(FitSettings *out_settings)
    EXTERN fit_default_settings:PROC
    ; int fit_compute(const JumpSample *samples, uint32_t count,
    ;                 const OtdArea *current_area, const TabletSpec *tablet,
    ;                 const FitSettings *settings, FitResult *out_fit)
    ; Returns 0 on success, non-zero if insufficient samples or singular.
    EXTERN fit_compute:PROC
    ; void fit_compute_sectors(const JumpSample *samples, uint32_t count,
    ;                          double edge_stop, SectorStat *out_sectors16)
    EXTERN fit_compute_sectors:PROC
    ; void fit_clamp_area_to_tablet(OtdArea *area, const TabletSpec *tablet)
    EXTERN fit_clamp_area_to_tablet:PROC
ENDIF