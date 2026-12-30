# Nastarxa Image Converter

> Fast batch image conversion for Windows, powered by ImageMagick 7.

Convert, repack, and (optionally) RGB→CMYK-convert large image collections with a lightweight AutoHotkey v2 desktop GUI.

![Platform](https://img.shields.io/badge/platform-Windows-lightgrey)
![Language](https://img.shields.io/badge/language-AutoHotkey_v2-green)
![Backend](https://img.shields.io/badge/backend-ImageMagick_7-orange)

---

## Features

### Batch Conversion
- Convert multiple images at once to a selected output format (or keep the original format).
- **Batch Folder** mode scans a source folder (with optional subfolders).
- **File List** mode lets you add specific images, review the queue, and remove selected entries.
- Drag and drop folders or files onto the app window (folder = source in Batch Folder mode, files/folders added in File List mode).
- Parallel workers (automatic or 1–8) for faster conversion.
- Per-job timeout (30 minutes) so stuck jobs are stopped and reported.

### Output Control
- Choose any output folder (**Browse…** or type a path). Defaults to Documents on first run and remembers your choice.
- Preserves source files (never overwrites inputs).
- Optional subfolder structure preservation.
- Option to skip outputs that already exist.
- Option to append the output format to each filename.
- Collision-safe output naming (adds `_2`, `_3`, etc. when needed).

### Format & Quality
- Format list is read from your installed ImageMagick build (common web/photo formats plus other writable formats available in your install).
- **Retain original format** keeps each file's extension/format (useful for quality/color changes without changing format).
- JPEG quality control (1–100).
- PDF is available as output (and PDF/PDT can be used as input when supported by ImageMagick; **reading PDF input requires Ghostscript**).

### CMYK / Color (ICC)
- Optional **Convert color to CMYK** using a selected CMYK ICC profile.
  - Converts RGB via sRGB with Perceptual intent (`-profile <sRGB.icc> -intent Perceptual -profile <CMYK.icc>`).
  - Sets `-type ColorSeparation` on formats that support CMYK.
  - Auto-discovers CMYK `.icc`/`.icm` profiles (or choose your own with **Browse...**).
  - Falls back to `-colorspace CMYK` if no ICC profile is selected.
  - **No CMYK ICC profile needs to be bundled with this repo.** The app uses profiles already installed on your system (common Windows/Adobe/Affinity ICC locations), or you can select any custom `.icc`/`.icm` file. If no profile is selected/found, it falls back to plain `-colorspace CMYK`.
  - For ICC-based conversion, the app uses ImageMagick's bundled `sRGB.icc` when available, or Windows' `sRGB Color Space Profile.icm`.
- Already-CMYK inputs pass through with their ink channels untouched (unless Enchant is on); Gray inputs are normalized via sRGB before CMYK.
- Non-CMYK output formats (such as PNG/WebP) cannot store true CMYK. If CMYK is enabled for an unsupported format, the app warns first; continuing records the real `format:colorspace` in results instead of silently pretending it is CMYK.
- After conversion the app verifies the real output with `magick identify -format "%m %[colorspace]"` (when readable).

### Enchant the Color (optional)
- **Enchant the color** checkbox (unchecked by default, enabled only when CMYK is on).
- **Contrast (0–30%)** and **Saturation (0–40%)** sliders + **Reset** (defaults: contrast **5%**, saturation **6%**).
- Applies `-level X%,(100-X)%` and `-modulate 100,Y,100` before CMYK conversion so results are less flat than a pure conversion; `0%` skips that adjustment.
- On already-CMYK inputs, Enchant converts CMYK → sRGB, applies adjustments, then converts back to CMYK (via ICC when available).

### Results & Safety
- Warns before conversion when an animated/multi-frame input may lose frames in the chosen format (bounded pre-flight check to keep the UI responsive).
- Per-file results with real ImageMagick error details for failed conversions.
- **View Results** window and **Failure Analytics** (reason counts + suggested action).
- Completion popup with totals and shortcuts to results and the output folder.
- Settings (source/output/mode/workers/options/CMYK/Enchant/ICC profile) are saved automatically to `Settings.ini`.
- File List queue is saved between sessions (`FileListQueue.txt`).

---

## Requirements

- Windows 10/11 (Windows 7+ may work, not the primary target)
- [AutoHotkey v2](https://www.autohotkey.com/) to run the `.ahk` script
- [ImageMagick 7](https://imagemagick.org/script/download.php) installed (the app looks for `magick.exe` in common install locations / `PATH`)
- [Ghostscript](https://ghostscript.com/releases/gsdnld.html) **only if you need to read/render PDF input** (PDF output does not require it)

> The app uses `magick.exe` directly (no `cmd.exe` shell). ANSI `.exe` builds are not supported.

---

## Usage

1. Run `Nastarxa Image Converter.ahk` (or the compiled `.exe`).
2. Pick a mode:
   - **Batch Folder** — choose a source folder (optionally include subfolders / keep structure).
   - **File List** — add specific images, manage the queue, and convert only those files.
3. Choose the **Output folder** (Browse… or type a path).
4. Choose format / quality / options (Retain format, CMYK, Enchant, skip existing, etc.).
5. Click **Start batch**. Use **Stop** to cancel.
6. When finished, use **View Results** / **Failure Analytics** / **Open output**.

**Tips**
- Verify real output colorspace yourself:
  ```bat
  magick identify -format "%m %[colorspace]" "your-file.jpg"
  ```
- Browsers/chat apps may re-encode images to sRGB WebP for display, which can make a true CMYK JPEG look like RGB.

---

## Build a Standalone EXE

The project includes `Image-Convert.ico` (used by the running app for window/taskbar/tray icons).

To build a standalone `.exe` with the icon embedded:

- Double-click **`Compile.bat`** (uses Ahk2Exe), or run manually:
  ```bat
  "C:\Program Files\AutoHotkey\Compiler\Ahk2Exe.exe" ^
    /in "Nastarxa Image Converter.ahk" ^
    /out "Nastarxa Image Converter.exe" ^
    /icon "Image-Convert.ico"
  ```

`Compile.bat` outputs `Nastarxa Image Converter.exe` in the project folder.

---

## File Structure

| File | Description |
|---|---|
| `Nastarxa Image Converter.ahk` | Main AutoHotkey v2 GUI application |
| `Image-Convert.ico` | Application icon (window/tray/compiled EXE) |
| `Compile.bat` | Builds the `.exe` with the icon embedded |
| `Settings.ini` | Saved app settings (created/updated automatically) |
| `FileListQueue.txt` | Saved File List queue (created/updated automatically) |
| `README.md` | Project documentation |

---

## How It Works

- The AutoHotkey v2 script provides the GUI, queue management, settings, layout, and batch orchestration.
- Each image is converted by spawning `magick.exe` directly with argument-based process creation (no shell command line).
- Conversion output is captured via pipes, and completion is polled so multiple workers can run in parallel without freezing the UI.
- For CMYK mode, the app can apply ICC-based conversion (sRGB → CMYK profile, Perceptual intent) and optionally "Enchant" contrast/saturation before CMYK conversion.

No external runtime beyond AutoHotkey (to run the script) and ImageMagick (for conversion).

---

## Notes

- Animated or multi-frame inputs may lose frames when converting to formats that don't preserve animation/multiple frames; the app warns before starting.
- CMYK is only meaningful for formats that support it (e.g. JPEG/TIFF/PDF/PSD). PNG/WebP will not be true CMYK.
- If an ICC profile is invalid/missing, the app falls back to `-colorspace CMYK`.

## Disclaimer

This project was developed with the assistance of AI tools. AI was used to support code writing, refactoring, and documentation, while the design direction, features, and final implementation were guided and reviewed by the author.
