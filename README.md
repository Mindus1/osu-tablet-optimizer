> [!CAUTION]
> **This project is entirely vibe-coded.** The code, tests and docs were written by an AI assistant under my direction, not by hand.

<p align="center">
  <img src="docs/images/logo.svg" width="104" alt="">
</p>

<h1 align="center">osu! Tablet Optimizer (x86-64 MASM Assembly)</h1>

<p align="center">
  <strong>Fit your tablet area to how you actually aim — now in pure x86-64 MASM Assembly.</strong><br>
  Reads your osu! replays, measures where your jumps land, and suggests a better<br>
  <a href="https://github.com/OpenTabletDriver/OpenTabletDriver">OpenTabletDriver</a> area: size, aspect ratio and rotation.
</p>

<p align="center">
  <img src="https://img.shields.io/badge/language-x86--64%20MASM-ff66ab?style=flat-square&labelColor=211b25" alt="x86-64 MASM Assembly">
  <img src="https://img.shields.io/badge/osu!-stable%20%2B%20lazer-66ccff?style=flat-square&labelColor=211b25" alt="osu!stable and osu!lazer">
  <img src="https://img.shields.io/badge/OpenTabletDriver-0.6-b3d944?style=flat-square&labelColor=211b25" alt="OpenTabletDriver 0.6">
  <img src="https://img.shields.io/badge/platform-Windows%20x64%20Win32-ffcc22?style=flat-square&labelColor=211b25" alt="Windows x64 Win32">
</p>

## Overview

Most players set their tablet area by feel. When your jumps keep landing a little short, the area is a little too large; when they drift to one side, it's turned. Those biases are a few percent and a few tenths of a degree: too small to notice by feel, but steady enough to measure.

**osu! Tablet Optimizer** measures them from hundreds or thousands of your own jumps, computes 90% confidence intervals, and turns them into an OpenTabletDriver area you can apply: a capped step (at most 3% and 2°) and the full correction.

This branch rewrites the entire application in **pure Windows x86-64 MASM Assembly** (`ml64.exe` + `link.exe`), calling Win32 APIs directly (`kernel32`, `user32`, `gdi32`, `comdlg32`, `shell32`, `comctl32`) with **zero external runtime dependencies** and no CRT.

## Architecture (`asm/`)

| File | Responsibility |
| --- | --- |
| `asm/common.inc` | Shared constants, Win32 externs, struct layouts (`ReplayData`, `BeatmapData`, `JumpSample`, `FitResult`, `OtdArea`, `TabletSpec`, `AppState`), and ABI macros |
| `asm/math.asm` | SSE2/x87 math (`sqrt`, `sin`, `cos`, `atan2`), 2×2 linear algebra, OLS regression & 90% CI math |
| `asm/lzma.asm` | Pure x86-64 LZMA decoder for `.osr` replay frame streams |
| `asm/replay.asm` | `.osr` binary parser (ULEB128, header, mods, MD5, frame stream) |
| `asm/beatmap.asm` | `.osu` text parser (CS, hit objects, HR/EZ/Mirror/DA transforms) |
| `asm/hits.asm` | Key-press to hit-object matching & jump extraction (`intended`, `actual`, `direction`) |
| `asm/fit.asm` | Gain/edge-stop fitter (`actual = B * intended + k * direction`), 90% CIs, capped vs. full OTD area computation & tablet clamping |
| `asm/otd.asm` | Minimal JSON reader/writer for OpenTabletDriver `settings.json` & preset export, plus `tablets.tsv` lookup |
| `asm/storage.asm` | Config persistence, osu!stable / osu!lazer directory scanning, and area history storage |
| `asm/ui_charts.asm` | Win32 GDI custom-drawn scatter plot, directional outline, tablet area preview, and history timeline |
| `asm/ui_main.asm` | Win32 GUI window, tab control (Replays, Analysis, Area, History, Setup), `WM_DROPFILES`, file open/save dialogs |
| `asm/main.asm` | `WinMainCRTStartup` / `WinMain` entry point, common controls initialization, and message loop |

## Building from Source

### Requirements
- Windows x64
- Visual Studio 2022 (or Build Tools) with **MSVC x64/x86 build tools** (`ml64.exe`, `link.exe`)
- Windows 10/11 SDK

### Build

```powershell
.\build.ps1
```

This assembles all `asm\*.asm` files into `build\*.obj` and links `osu-tablet-optimizer.exe` in the repository root.

To clean build artifacts:

```powershell
.\build.ps1 -Clean
```

## License

MIT — see [LICENSE](LICENSE).