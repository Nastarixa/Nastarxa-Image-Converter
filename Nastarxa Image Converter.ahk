#Requires AutoHotkey v2.0
#SingleInstance Force

; ImageMagick-backed batch converter. ImageMagick supplies the actual format codecs.
global APP_TITLE := "Nastarxa Image Converter"
global MAGICK := FindMagick()
global SETTINGS := A_ScriptDir "\Settings.ini"
global OUTPUT_DIR := A_MyDocuments
global QUEUE_FILE := A_ScriptDir "\FileListQueue.txt"
global IMAGE_EXTS := Map()
global OUTPUT_FORMATS := []
global guiApp := 0
global appIconHandles := []
global jobs := []
global inputFiles := []
global outputReservations := Map()
global batchResults := []
global jobIndex := 1
global workers := []
global doneCount := 0
global failCount := 0
global skippedCount := 0
global isRunning := false
global stopRequested := false
global batchOpts := 0
global inputInfoCache := Map()

for ext in StrSplit("png jpg jpeg jpe jfif webp bmp dib tif tiff gif avif heic heif jxl jp2 j2k jpf jpx pdf pdt tga ico cur dds exr psd psb svg svgz pbm pgm ppm pnm pcx hdr qoi apng jfif raw cr2 cr3 nef nrw arw dng raf rw2 orf pef srw x3f"
    , " ")
    IMAGE_EXTS[ext] := true

if !MAGICK {
    MsgBox("ImageMagick was not found. Install ImageMagick 7 or set MAGICK_EXE to magick.exe, then restart this app.", APP_TITLE " - Setup", "Icon!")
    ExitApp()
}
OUTPUT_FORMATS := DiscoverOutputFormats()
if OUTPUT_FORMATS.Length = 0
    OUTPUT_FORMATS := ["PNG", "JPEG", "WEBP", "BMP", "TIFF", "PDF"]
EnsureFormatOption(OUTPUT_FORMATS, "PDF")
LoadQueue()

CreateWindow()

FindMagick() {
    env := EnvGet("MAGICK_EXE")
    if env != "" && FileExist(env)
        return env
    candidates := [A_ScriptDir "\magick.exe", "C:\Program Files\ImageMagick-7.1.2-Q16-HDRI\magick.exe", "C:\Program Files\ImageMagick-7.1.1-Q16-HDRI\magick.exe", "C:\Program Files\ImageMagick\magick.exe"]
    for path in candidates
        if FileExist(path)
            return path
    try {
        res := RunCommandSync("where.exe magick.exe", 8000)
        path := Trim(res.text)
        if InStr(path, "`n")
            path := Trim(StrSplit(path, "`n")[1])
        if path != "" && FileExist(path)
            return path
    }
    return ""
}

DiscoverOutputFormats() {
    global MAGICK
    try {
        res := RunCommandSync(QuoteArg(MAGICK) " -list format", 15000)
        content := res.text
        result := []
        seen := Map()
        for line in StrSplit(content, "`n", "`r") {
            if RegExMatch(line, "^\s{2,}([A-Z0-9]+)\*?\s+\S+\s+[r-]w[+-]", &m) {
                format := m[1]
                if !seen.Has(format) {
                    result.Push(format)
                    seen[format] := true
                }
            }
        }
        return result
    } catch {
        return []
    }
}

EnsureFormatOption(list, fmt) {
    needle := StrUpper(Trim(fmt))
    for item in list
        if StrUpper(Trim(item)) = needle
            return
    list.Push(needle)
}

CreateWindow() {
    global guiApp, OUTPUT_FORMATS, OUTPUT_DIR
    g := Gui("+MinSize570x570 +E0x10", APP_TITLE)
    guiApp := g
    ApplyAppIcon(g, true)
    g.BackColor := "25282E"
    g.SetFont("s10", "Segoe UI")
    g.MarginX := 18, g.MarginY := 16
    g.SetFont("s16", "Segoe UI")
    g.titleLbl := g.AddText("cFFFFFF", "Nastarxa Image Converter")
    g.SetFont("s10 cDefault", "Segoe UI")
    g.modeLbl := g.AddText("x360 y20 cD5D8DE", "Mode")
    g.mode := g.AddDropDownList("x405 y16 w155 Choose1", ["Batch Folder", "File List"])
    savedMode := IniRead(SETTINGS, "App", "Mode", "1")
    g.mode.Choose(savedMode = "2" ? 2 : 1)
    g.subtitleLbl := g.AddText("xm y+3 cAAB0BA", "Fast batch conversion powered by ImageMagick")
    g.sourceLabel := g.AddText("xm y+18 cD5D8DE", "Source folder")
    g.source := g.AddEdit("xm y+5 w420 h27 BackgroundFFFFFF c000000", IniRead(SETTINGS, "App", "Source", A_ScriptDir))
    g.sourceBrowse := g.AddButton("x+8 yp-1 w92 h29", "Browse…")
    g.sourceBrowse.OnEvent("Click", BrowseSource)
    g.addFiles := g.AddButton("x18 yp w132 h29 Hidden", "Add Images…")
    g.removeQueued := g.AddButton("x+8 yp w132 h29 Hidden", "Remove Selected")
    g.clearQueue := g.AddButton("x+8 yp w112 h29 Hidden", "Reset Queue")
    g.queueList := g.AddListView("xm y+7 w545 h112 Hidden -ReadOnly", ["Queued image"])
    g.queueList.ModifyCol(1, 525)
    savedOutput := Trim(IniRead(SETTINGS, "App", "Output", ""))
    if savedOutput != ""
        OUTPUT_DIR := NormalizeDirPath(savedOutput)
    g.lblOutFolder := g.AddText("xm y+13 cD5D8DE", "Output folder")
    g.output := g.AddEdit("xm y+5 w420 h27 BackgroundFFFFFF c000000", OUTPUT_DIR)
    g.outputBrowse := g.AddButton("x+8 yp-1 w92 h29", "Browse…")
    g.outputBrowse.OnEvent("Click", BrowseOutput)
    g.lblConvertTo := g.AddText("xm y+16 cD5D8DE", "Convert to")
    g.format := g.AddComboBox("x+10 yp-4 w150 Choose1", OUTPUT_FORMATS)
    savedFormat := StrUpper(Trim(IniRead(SETTINGS, "App", "Format", "PNG")))
    try {
        g.format.Choose(savedFormat)
    } catch {
        try {
            g.format.Choose("PNG")
        } catch {
            g.format.Text := savedFormat
        }
    }
    g.lblQuality := g.AddText("x+22 yp+5 cD5D8DE", "JPEG quality")
    g.quality := g.AddEdit("x+8 yp-5 w54 h26 Center Number", IniRead(SETTINGS, "App", "Quality", "90"))
    g.lblPct := g.AddText("x+6 yp+5 cAAB0BA", "%")
    g.lblWorkers := g.AddText("xm y+16 cD5D8DE", "Parallel workers (0 = automatic)")
    workerOptions := ["0", "1", "2", "3", "4", "6", "8"]
    g.workersCtl := g.AddDropDownList("x+10 yp-4 w95 Choose1", workerOptions)
    savedWorkers := Trim(IniRead(SETTINGS, "App", "Workers", "0"))
    wIdx := 1
    for i, optVal in workerOptions
        if optVal = savedWorkers
            wIdx := i
    g.workersCtl.Choose(wIdx)
    g.skipExisting := g.AddCheckBox("x+18 yp+2 cD5D8DE", "Skip existing outputs")
    g.skipExisting.Value := ClampInt(IniRead(SETTINGS, "App", "SkipExisting", "0"), 0, 1, 0)
    g.recurse := g.AddCheckBox("xm y+15 cD5D8DE Checked", "Include subfolders")
    g.recurse.Value := ClampInt(IniRead(SETTINGS, "App", "Recurse", "1"), 0, 1, 1)
    g.keep := g.AddCheckBox("x+24 yp cD5D8DE Checked", "Keep folder structure")
    g.keep.Value := ClampInt(IniRead(SETTINGS, "App", "Keep", "1"), 0, 1, 1)
    g.nameFormat := g.AddCheckBox("xm y+12 cD5D8DE", "Add output format to filename (example: image_png.png)")
    g.nameFormat.Value := IniRead(SETTINGS, "App", "NameFormat", 0)
    g.retainFormat := g.AddCheckBox("xm y+12 cD5D8DE", "Retain original format (keep each file's extension)")
    g.retainFormat.Value := IniRead(SETTINGS, "App", "RetainFormat", 0)
    g.cmyk := g.AddCheckBox("xm y+12 cD5D8DE", "Convert color to CMYK (RGB to CMYK)")
    g.cmyk.Value := IniRead(SETTINGS, "App", "CMYK", 0)
    g.enchantColor := g.AddCheckBox("xm y+10 cD5D8DE", "Enchant the color (contrast adjustment for CMYK)")
    g.enchantColor.Value := IniRead(SETTINGS, "App", "EnchantColor", 0)
    g.enchantColor.OnEvent("Click", (*) => UpdateCmykControls())
    savedContrast := ClampInt(IniRead(SETTINGS, "App", "EnchantContrast", "5"), 0, 30, 5)
    savedSat := ClampInt(IniRead(SETTINGS, "App", "EnchantSaturation", "6"), 0, 40, 6)
    g.enchantContrastLabel := g.AddText("xm y+8 w90 cD5D8DE", "Contrast")
    g.enchantContrast := g.AddSlider("x+6 yp-6 w230 h26 Range0-30 ToolTip", savedContrast)
    g.enchantContrastVal := g.AddText("x+10 yp+6 w70 cAAB0BA", "+" . savedContrast . "%")
    g.enchantSatLabel := g.AddText("xm y+4 w90 cD5D8DE", "Saturation")
    g.enchantSat := g.AddSlider("x+6 yp-6 w230 h26 Range0-40 ToolTip", savedSat)
    g.enchantSatVal := g.AddText("x+10 yp+6 w70 cAAB0BA", "+" . savedSat . "%")
    g.enchantReset := g.AddButton("x+6 yp-3 w80 h24", "Reset")
    g.enchantContrast.OnEvent("Change", (*) => UpdateEnchantSliderLabels())
    g.enchantSat.OnEvent("Change", (*) => UpdateEnchantSliderLabels())
    g.enchantReset.OnEvent("Click", (*) => ResetEnchantSliders())
    g.cmykIccLabel := g.AddText("xm y+10 w545 cD5D8DE", "CMYK ICC profile (keeps CMYK colors closer to original RGB):")
    cmykProfiles := DiscoverCmykProfiles()
    g.cmykIcc := g.AddComboBox("xm y+4 w442", cmykProfiles)
    savedCmykIcc := Trim(IniRead(SETTINGS, "App", "CMYKProfile", ""))
    g.cmykIcc.Text := savedCmykIcc != "" ? savedCmykIcc : PickDefaultCmykProfile(cmykProfiles)
    g.cmykIccBrowse := g.AddButton("x+8 yp-1 w90 h26", "Browse...")
    g.cmykIccBrowse.OnEvent("Click", BrowseCmykIcc)
    g.cmyk.OnEvent("Click", (*) => UpdateCmykControls())
    UpdateCmykControls()
    g.note := g.AddText("xm y+14 w545 h36 c9097A2", "CMYK works best with JPG/TIFF/PDF/PSD/EPS; PNG/WEBP cannot store true CMYK.")
    g.fileCount := g.AddText("xm y+12 w545 cFFFFFF", "Choose a source folder to scan.")
    g.progress := g.AddProgress("xm y+8 w545 h13 c56B7A5 Background383D45", 0)
    g.status := g.AddText("xm y+8 w545 h22 cAAB0BA", "Ready")
    g.resultsBtn := g.AddButton("xm y+6 w140 h28 Disabled", "View Results")
    g.analyticsBtn := g.AddButton("x+8 yp w140 h28 Disabled", "Failure Analytics")
    g.start := g.AddButton("xm y+13 w130 h36 Default", "Start batch")
    g.stop := g.AddButton("x+8 yp w115 h36 Disabled", "Stop")
    g.open := g.AddButton("x+8 yp w130 h36", "Open output")
    g.guide := g.AddButton("x+8 yp w130 h36", "Formats & help")
    g.start.OnEvent("Click", StartBatch)
    g.stop.OnEvent("Click", StopBatch)
    g.guide.OnEvent("Click", ShowHelp)
    g.resultsBtn.OnEvent("Click", ShowResults)
    g.analyticsBtn.OnEvent("Click", ShowFailureAnalytics)
    g.addFiles.OnEvent("Click", AddSelectedFiles)
    g.removeQueued.OnEvent("Click", RemoveSelectedQueue)
    g.clearQueue.OnEvent("Click", ClearFileQueue)
    g.retainFormat.OnEvent("Click", (*) => (guiApp.format.Enabled := !guiApp.retainFormat.Value))
    g.format.Enabled := !g.retainFormat.Value
    g.mode.OnEvent("Change", (*) => ModeChanged())
    g.source.OnEvent("Change", OnSourceEditChanged)
    g.output.OnEvent("Change", OnSourceEditChanged)
    g.open.OnEvent("Click", OpenOutputFolderClicked)
    g.recurse.OnEvent("Click", (*) => RefreshCount())
    g.OnEvent("Close", OnMainClose)
    g._dropHandler := OnDropFiles.Bind(g)
    OnMessage(0x0233, g._dropHandler)

    g.allCtrls := [
        g.titleLbl, g.modeLbl, g.mode, g.subtitleLbl,
        g.sourceLabel, g.source, g.sourceBrowse, g.addFiles, g.removeQueued, g.clearQueue, g.queueList,
        g.lblOutFolder, g.output, g.outputBrowse, g.lblConvertTo, g.format, g.lblQuality, g.quality, g.lblPct,
        g.lblWorkers, g.workersCtl, g.skipExisting, g.recurse, g.keep, g.nameFormat, g.retainFormat,
        g.cmyk, g.enchantColor, g.enchantContrastLabel, g.enchantContrast, g.enchantContrastVal,
        g.enchantSatLabel, g.enchantSat, g.enchantSatVal, g.enchantReset,
        g.cmykIccLabel, g.cmykIcc, g.cmykIccBrowse, g.note, g.fileCount, g.progress, g.status,
        g.resultsBtn, g.analyticsBtn, g.start, g.stop, g.open, g.guide
    ]
    BuildLayoutRows(g)

    ModeChanged()
    RefreshQueueList()
    g.isShown := true
    g.Show("AutoSize Center")
    FitWindowToWorkArea(g)
    RefreshCount()
    SetTimer(PollWorkers, 120)
}

OnMainClose(*) {
    global isRunning, workers
    try SaveSettings()
    try SaveQueue()
    isRunning := false
    try SetTimer(PollWorkers, 0)
    try SetTimer(DebouncedRefreshCount, 0)
    for w in workers {
        if w.HasProp("proc") && IsObject(w.proc) {
            try DllCall("TerminateProcess", "Ptr", w.proc.hProc, "UInt", 1)
            try CloseProcHandles(w.proc)
        }
    }
    ExitApp()
}

BuildLayoutRows(g) {
    items := []
    for ctrl in g.allCtrls {
        ctrl.GetPos(&x, &y, &w, &h)
        items.Push({ctrl: ctrl, x: x, y: y, h: h})
    }
    ; Simple insertion sort by (y, x) so rows can be grouped reliably.
    loop items.Length {
        i := A_Index
        while i > 1 && (items[i].y < items[i - 1].y || (items[i].y = items[i - 1].y && items[i].x < items[i - 1].x)) {
            tmp := items[i - 1]
            items[i - 1] := items[i]
            items[i] := tmp
            i -= 1
        }
    }
    rows := []
    for it in items {
        if rows.Length = 0 || (it.y - rows[rows.Length].topY) > 12 {
            rows.Push({topY: it.y, bottomY: it.y + it.h, items: []})
        }
        row := rows[rows.Length]
        if it.y + it.h > row.bottomY
            row.bottomY := it.y + it.h
        row.items.Push({ctrl: it.ctrl, x: it.x, dy: it.y - row.topY, h: it.h})
    }
    for i, row in rows {
        row.gapBefore := i = 1 ? row.topY : row.topY - rows[i - 1].bottomY
    }
    g._layoutRows := rows
}

LayoutQueueSpace() {
    global guiApp
    if !IsObject(guiApp) || !guiApp.HasProp("_layoutRows")
        return
    prevBottom := 0
    placed := false
    for row in guiApp._layoutRows {
        anyVisible := false
        for it in row.items {
            if it.ctrl.Visible {
                anyVisible := true
                break
            }
        }
        if !anyVisible
            continue
        if !placed
            newTop := row.topY
        else {
            gap := row.gapBefore
            if gap < 8
                gap := 8
            newTop := prevBottom + gap
        }
        rowBottom := newTop
        for it in row.items {
            ty := newTop + it.dy
            it.ctrl.Move(it.x, ty)
            if ty + it.h > rowBottom
                rowBottom := ty + it.h
        }
        prevBottom := rowBottom
        placed := true
    }
    if placed && guiApp.HasProp("isShown") && guiApp.isShown
        FitWindowToWorkArea(guiApp)
}

FitWindowToWorkArea(g) {
    if !g.HasProp("isShown") || !g.isShown
        return
    g.Show("AutoSize")
    ; Clamp height to the monitor work area so high-DPI screens never push buttons off-screen.
    WinGetPos(&wx, &wy, &ww, &wh, "ahk_id " . g.Hwnd)
    areaLeft := 0, areaTop := 0, areaRight := A_ScreenWidth, areaBottom := A_ScreenHeight
    try {
        monCount := MonitorGetCount()
        loop monCount {
            monNum := A_Index
            MonitorGet(monNum, &mL, &mT, &mR, &mB)
            MonitorGetWorkArea(monNum, &aL, &aT, &aR, &aB)
            cx := wx + ww // 2, cy := wy + wh // 2
            if cx >= mL && cx < mR && cy >= mT && cy < mB {
                areaLeft := aL, areaTop := aT, areaRight := aR, areaBottom := aB
                break
            }
        }
    } catch {
    }
    maxH := areaBottom - areaTop
    maxW := areaRight - areaLeft
    newH := wh > maxH ? maxH : wh
    newW := ww > maxW ? maxW : ww
    ; Keep the user's chosen position (clamped inside the work area) instead of re-centering on every mode switch.
    newX := wx < areaLeft ? areaLeft : (wx + newW > areaRight ? areaRight - newW : wx)
    newY := wy < areaTop ? areaTop : (wy + newH > areaBottom ? areaBottom - newH : wy)
    try WinMove(newX, newY, newW, newH, "ahk_id " . g.Hwnd)
}

ApplyAppIcon(g, setTray := false) {
    global appIconHandles
    icoPath := A_ScriptDir "\Image-Convert.ico"
    hBig := 0, hSm := 0
    if FileExist(icoPath) {
        hBig := DllCall("LoadImageW", "Ptr", 0, "Str", icoPath, "UInt", 1, "Int", 32, "Int", 32, "UInt", 0x10, "Ptr")
        hSm := DllCall("LoadImageW", "Ptr", 0, "Str", icoPath, "UInt", 1, "Int", 16, "Int", 16, "UInt", 0x10, "Ptr")
    }
    if (hBig = 0 || hSm = 0) && A_IsCompiled {
        ; Fallback for a compiled .exe moved away from the .ico file: load embedded main icon (ID 159).
        hMod := DllCall("GetModuleHandleW", "Ptr", 0, "Ptr")
        if hBig = 0
            hBig := DllCall("LoadImageW", "Ptr", hMod, "Ptr", 159, "UInt", 1, "Int", 32, "Int", 32, "UInt", 0, "Ptr")
        if hSm = 0
            hSm := DllCall("LoadImageW", "Ptr", hMod, "Ptr", 159, "UInt", 1, "Int", 16, "Int", 16, "UInt", 0, "Ptr")
    }
    if hBig
        DllCall("SendMessageW", "Ptr", g.Hwnd, "UInt", 0x80, "Ptr", 1, "Ptr", hBig) ; WM_SETICON, ICON_BIG
    if hSm
        DllCall("SendMessageW", "Ptr", g.Hwnd, "UInt", 0x80, "Ptr", 0, "Ptr", hSm) ; WM_SETICON, ICON_SMALL
    appIconHandles.Push(hBig, hSm) ; keep handles alive for the life of the process
    if setTray && FileExist(icoPath)
        try TraySetIcon(icoPath, 1, 1)
}

BrowseSource(*) {
    global guiApp
    p := DirSelect("", 1, "Select the folder containing images")
    if p != "" {
        guiApp.source.Value := NormalizeDirPath(p)
        ResetProgressForQueueEdit()
    }
}

BrowseOutput(*) {
    global guiApp
    cur := Trim(guiApp.output.Value)
    rootDir := cur != "" && DirExist(cur) ? "*" cur : ""
    p := DirSelect("", rootDir, "Select the output folder")
    if p != "" {
        guiApp.output.Value := NormalizeDirPath(p)
        ResetProgressForQueueEdit()
    }
}

OpenOutputFolderClicked(*) {
    global guiApp
    p := NormalizeDirPath(guiApp.output.Value)
    if p = "" || !DirExist(p) {
        MsgBox("The output folder does not exist yet:`n" (p != "" ? p : "(not set)"), APP_TITLE, "Iconi")
        return
    }
    try Run(p)
}

OnSourceEditChanged(*) {
    global guiApp, isRunning
    if !IsObject(guiApp) || isRunning
        return
    guiApp.progress.Value := 0
    guiApp.status.Text := "Ready"
    ; Debounce folder scanning so typing a path does not rescan the whole tree on every keystroke.
    SetTimer(DebouncedRefreshCount, -450)
}

DebouncedRefreshCount() {
    SetTimer(DebouncedRefreshCount, 0)
    RefreshCount()
}

BrowseCmykIcc(*) {
    global guiApp
    p := FileSelect("3", guiApp.cmykIcc.Text, "Select CMYK ICC profile", "ICC profiles (*.icc;*.icm)")
    if IsObject(p) && p.Length > 0
        guiApp.cmykIcc.Text := p[1]
    else if p != ""
        guiApp.cmykIcc.Text := p
}

UpdateCmykControls() {
    global guiApp
    if !IsObject(guiApp) || !guiApp.HasProp("cmyk")
        return
    cmykOn := guiApp.cmyk.Value
    enchantOn := guiApp.enchantColor.Value
    guiApp.enchantColor.Enabled := cmykOn
    guiApp.cmykIcc.Enabled := cmykOn
    guiApp.cmykIccBrowse.Enabled := cmykOn
    if guiApp.HasProp("cmykIccLabel")
        guiApp.cmykIccLabel.Enabled := cmykOn
    if guiApp.HasProp("enchantContrast") {
        slidersEnabled := cmykOn && enchantOn
        for ctrl in [guiApp.enchantContrast, guiApp.enchantContrastLabel, guiApp.enchantContrastVal, guiApp.enchantSat, guiApp.enchantSatLabel, guiApp.enchantSatVal, guiApp.enchantReset]
            ctrl.Enabled := slidersEnabled
        UpdateEnchantSliderLabels()
    }
}

UpdateEnchantSliderLabels() {
    global guiApp
    if !IsObject(guiApp) || !guiApp.HasProp("enchantContrast")
        return
    guiApp.enchantContrastVal.Text := "+" . guiApp.enchantContrast.Value . "%"
    guiApp.enchantSatVal.Text := "+" . guiApp.enchantSat.Value . "%"
}

ResetEnchantSliders() {
    global guiApp
    if !IsObject(guiApp) || !guiApp.HasProp("enchantContrast")
        return
    guiApp.enchantContrast.Value := 5
    guiApp.enchantSat.Value := 6
    UpdateEnchantSliderLabels()
}

ClampInt(val, minVal, maxVal, defVal) {
    try {
        if !IsNumber(val)
            return defVal
        n := Integer(Number(val))
        return n < minVal ? minVal : (n > maxVal ? maxVal : n)
    } catch {
        return defVal
    }
}

ModeChanged() {
    global guiApp
    if !IsObject(guiApp)
        return
    folderMode := guiApp.mode.Value = 1
    guiApp.sourceLabel.Visible := folderMode
    guiApp.source.Visible := folderMode
    guiApp.sourceBrowse.Visible := folderMode
    guiApp.addFiles.Visible := !folderMode
    guiApp.removeQueued.Visible := !folderMode
    guiApp.clearQueue.Visible := !folderMode
    guiApp.queueList.Visible := !folderMode
    guiApp.recurse.Visible := folderMode
    guiApp.keep.Visible := folderMode
    guiApp.note.Text := folderMode
        ? "Scans common image formats in the selected folder. Source files stay intact. CMYK works best with JPG/TIFF/PDF/PSD/EPS."
        : "Add individual images to the queue. Source files stay intact; only queued files are converted. CMYK works best with JPG/TIFF/PDF/PSD/EPS."
    LayoutQueueSpace()
    guiApp.progress.Value := 0
    guiApp.status.Text := "Ready"
    RefreshCount()
    RefreshQueueList()
    DllCall("RedrawWindow", "Ptr", guiApp.Hwnd, "Ptr", 0, "Ptr", 0, "UInt", 0x185)
}

AddSelectedFiles(*) {
    global guiApp, IMAGE_EXTS
    startDir := Trim(guiApp.source.Value)
    if startDir = "" || !DirExist(startDir)
        startDir := ""
    exts := []
    for ext in IMAGE_EXTS
        exts.Push("*." ext)
    selected := FileSelect("M", startDir, "Add images to the conversion queue", "Images (" Join(exts, ";") ");All files (*.*)")
    if !IsObject(selected)
        return
    addedAny := false
    for path in selected
        if AddFileToQueue(path)
            addedAny := true
    if addedAny {
        SaveQueue()
        RefreshQueueList()
        ResetProgressForQueueEdit()
    } else
        RefreshCount()
}

AddFileToQueue(path) {
    global inputFiles, IMAGE_EXTS
    if !FileExist(path)
        return false
    SplitPath(path, , , &ext)
    if !IMAGE_EXTS.Has(StrLower(ext))
        return false
    normalized := StrLower(path)
    for queued in inputFiles
        if StrLower(queued) = normalized
            return false
    inputFiles.Push(path)
    return true
}

ResetProgressForQueueEdit() {
    global guiApp, isRunning
    if !IsObject(guiApp) || isRunning
        return
    guiApp.progress.Value := 0
    guiApp.status.Text := "Ready"
    RefreshCount()
}

RemoveSelectedQueue(*) {
    global inputFiles, guiApp
    selected := Map()
    row := 0
    while row := guiApp.queueList.GetNext(row)
        selected[StrLower(guiApp.queueList.GetText(row, 1))] := true
    if selected.Count = 0
        return
    kept := []
    for path in inputFiles
        if !selected.Has(StrLower(path))
            kept.Push(path)
    inputFiles := kept
    SaveQueue()
    RefreshQueueList()
    ResetProgressForQueueEdit()
}

RefreshQueueList() {
    global guiApp, inputFiles
    if !IsObject(guiApp) || !guiApp.HasProp("queueList")
        return
    guiApp.queueList.Delete()
    for path in inputFiles
        guiApp.queueList.Add("", path)
}

ClearFileQueue(*) {
    global inputFiles
    inputFiles := []
    SaveQueue()
    RefreshQueueList()
    ResetProgressForQueueEdit()
}

LoadQueue() {
    global QUEUE_FILE, inputFiles
    if !FileExist(QUEUE_FILE)
        return
    try {
        for path in StrSplit(FileRead(QUEUE_FILE, "UTF-8-RAW"), "`n", "`r")
            if Trim(path) != ""
                AddFileToQueue(Trim(path))
    }
}

SaveQueue() {
    global QUEUE_FILE, inputFiles
    content := ""
    for path in inputFiles
        content .= path "`r`n"
    try {
        ; "w" truncates existing files and creates missing ones (FileDelete throws when missing).
        f := FileOpen(QUEUE_FILE, "w", "UTF-8-RAW")
        if !IsObject(f)
            return
        try f.Write(content)
        finally f.Close()
    }
}

GetImages() {
    global guiApp, IMAGE_EXTS, inputFiles
    found := []
    if guiApp.mode.Value = 2 {
        for path in inputFiles
            if FileExist(path)
                found.Push(path)
        return found
    }
    root := NormalizeDirPath(guiApp.source.Value)
    outputRoot := NormalizeDirPath(guiApp.output.Value)
    skipOutputTree := root != "" && IsSubPathOf(outputRoot, root)
    if root = "" || !DirExist(root)
        return found
    mode := guiApp.recurse.Value ? "FR" : "F"
    Loop Files PathJoin(root, "*.*"), mode {
        ; Skip the destination when it is nested inside the source tree.
        if skipOutputTree && IsSubPathOf(A_LoopFileFullPath, outputRoot)
            continue
        SplitPath(A_LoopFileFullPath, , , &ext)
        if IMAGE_EXTS.Has(StrLower(ext))
            found.Push(A_LoopFileFullPath)
    }
    return found
}

NormalizeDirPath(p) {
    p := RTrim(Trim(p), "\")
    if RegExMatch(p, "^[A-Za-z]:$")
        return p "\"
    return p
}

DirPrefix(p) {
    return p = "" ? "" : (SubStr(p, -1) = "\" ? p : p "\")
}

IsSubPathOf(childPath, parentDir) {
    parentDir := NormalizeDirPath(parentDir)
    childPath := NormalizeDirPath(childPath)
    if parentDir = "" || childPath = ""
        return false
    pref := DirPrefix(parentDir)
    return StrLower(SubStr(childPath, 1, StrLen(pref))) = StrLower(pref)
}

PathJoin(a, b) {
    a := RTrim(a, "\")
    return a = "" ? b : a "\" b
}

RefreshCount() {
    global guiApp, isRunning
    if !IsObject(guiApp) || isRunning
        return
    list := GetImages()
    if guiApp.mode.Value = 2
        guiApp.fileCount.Text := list.Length " image" (list.Length = 1 ? "" : "s") " in the file queue"
    else
        guiApp.fileCount.Text := list.Length " supported image" (list.Length = 1 ? "" : "s") " found in the selected folder"
}

StartBatch(*) {
    global guiApp, jobs, jobIndex, workers, doneCount, failCount, skippedCount, isRunning, stopRequested, outputReservations, batchResults, batchOpts, inputInfoCache, OUTPUT_DIR
    if isRunning
        return
    source := NormalizeDirPath(guiApp.source.Value)
    output := NormalizeDirPath(guiApp.output.Value)
    if guiApp.mode.Value = 1 && !DirExist(source) {
        MsgBox("Choose a valid source folder first.", APP_TITLE, "Icon!")
        return
    }
    if output = "" {
        MsgBox("Choose an output folder first (or click Browse next to Output folder).", APP_TITLE, "Icon!")
        return
    }
    if guiApp.mode.Value = 1 && StrLower(source) = StrLower(output) {
        MsgBox("The output folder must be different from the source folder.", APP_TITLE, "Icon!")
        return
    }
    if !guiApp.retainFormat.Value && !RegExMatch(Trim(guiApp.format.Text), "^[A-Za-z0-9_+-]+$") {
        MsgBox("Choose a valid ImageMagick output format from the list.", APP_TITLE, "Icon!")
        return
    }
    quality := ReadQualityValue(guiApp.quality.Value)
    if quality < 1 || quality > 100 {
        MsgBox("JPEG quality must be a number from 1 to 100.", APP_TITLE, "Icon!")
        return
    }
    jobs := GetImages()
    if jobs.Length = 0 {
        MsgBox(guiApp.mode.Value = 2 ? "Add supported images to the file queue first." : "No supported image files were found in that folder.", APP_TITLE, "Icon!")
        return
    }
    if !guiApp.retainFormat.Value && HasAnimationLossRisk(jobs, guiApp.format.Text) {
        answer := MsgBox("At least one input is animated or has multiple frames, and " guiApp.format.Text " may save only one frame. Continue anyway?", APP_TITLE " - Animation warning", "YesNo Icon!")
        if answer = "No"
            return
    }
    cmykSoftExtMap := Map()
    if guiApp.cmyk.Value {
        if Trim(guiApp.cmykIcc.Text) != "" && !FileExist(Trim(guiApp.cmykIcc.Text)) {
            MsgBox("The CMYK ICC profile file was not found:`n" Trim(guiApp.cmykIcc.Text) "`n`nChoose a valid .icc/.icm profile (or clear the box to use default CMYK).", APP_TITLE, "Icon!")
            return
        }
        badCmyk := GetCmykUnsupportedTargets(jobs, guiApp.format.Text, guiApp.retainFormat.Value)
        if badCmyk.Length > 0 {
            answer := MsgBox("CMYK conversion is enabled, but these output format(s) may not support true CMYK: " Join(badCmyk, ", ") ".`n`nSupported CMYK outputs usually include JPG/JPEG, TIF/TIFF, PDF, PSD, EPS/PS.`n`nContinue anyway? (Outputs will still be produced and their real colorspace noted.)", APP_TITLE " - CMYK warning", "YesNo Icon!")
            if answer = "No"
                return
            ; User explicitly continued for non-CMYK formats: record actual colorspace instead of failing them.
            if !guiApp.retainFormat.Value {
                cmykSoftExtMap[StrLower(GetOutputExtension(guiApp.format.Text))] := true
            } else {
                for k in badCmyk
                    cmykSoftExtMap["." StrLower(k)] := true
            }
        }
    }
    try {
        DirCreate(output)
    } catch as e {
        MsgBox("Could not create the output folder:`n" output "`n`n" e.Message, APP_TITLE, "Icon!")
        return
    }
    batchOpts := {
        mode: guiApp.mode.Value,
        sourceRoot: source,
        outputRoot: output,
        retainFormat: guiApp.retainFormat.Value,
        format: guiApp.format.Text,
        quality: quality,
        nameFormat: guiApp.nameFormat.Value,
        keep: guiApp.keep.Value,
        skipExisting: guiApp.skipExisting.Value,
        cmyk: guiApp.cmyk.Value,
        enchant: guiApp.enchantColor.Value,
        enchantContrast: guiApp.enchantContrast.Value,
        enchantSat: guiApp.enchantSat.Value,
        cmykIcc: guiApp.cmykIcc.Text,
        workers: guiApp.workersCtl.Text,
        cmykSoftExts: cmykSoftExtMap
    }
    inputInfoCache := Map()
    jobIndex := 1, workers := [], doneCount := 0, failCount := 0, skippedCount := 0, stopRequested := false, outputReservations := Map(), batchResults := []
    isRunning := true
    OUTPUT_DIR := output
    try SetTimer(DebouncedRefreshCount, 0)
    guiApp.progress.Value := 0
    guiApp.start.Text := "Converting…"
    guiApp.start.Enabled := false
    guiApp.resultsBtn.Enabled := false
    guiApp.analyticsBtn.Enabled := false
    guiApp.stop.Enabled := true
    guiApp.status.Text := "Preparing " jobs.Length " images…"
    try SaveSettings()
    LaunchMore()
}

ReadQualityValue(raw) {
    s := Trim(raw)
    if s = "" || !RegExMatch(s, "^[0-9]+(\.[0-9]+)?$")
        return 0
    try {
        n := Round(Number(s))
        return (n >= 1 && n <= 100) ? n : 0
    } catch {
        return 0
    }
}

LaunchMore() {
    global guiApp, MAGICK, jobs, jobIndex, workers, isRunning, failCount, doneCount, batchResults, skippedCount, batchOpts
    if !isRunning
        return
    opt := IsObject(batchOpts) ? batchOpts : {
        retainFormat: guiApp.retainFormat.Value, format: guiApp.format.Text, quality: ReadQualityValue(guiApp.quality.Value),
        nameFormat: guiApp.nameFormat.Value, keep: guiApp.keep.Value, skipExisting: guiApp.skipExisting.Value,
        cmyk: guiApp.cmyk.Value, enchant: guiApp.enchantColor.Value, enchantContrast: guiApp.enchantContrast.Value,
        enchantSat: guiApp.enchantSat.Value, cmykIcc: guiApp.cmykIcc.Text, workers: guiApp.workersCtl.Text,
        cmykSoftExts: Map(), sourceRoot: NormalizeDirPath(guiApp.source.Value), outputRoot: NormalizeDirPath(A_MyDocuments)
    }
    desired := ClampInt(opt.workers, 0, 64, 0)
    slots := desired = 0 ? 4 : desired
    while workers.Length < slots && jobIndex <= jobs.Length {
        input := jobs[jobIndex]
        jobIndex += 1
        ext := opt.retainFormat ? GetInputExtension(input) : GetOutputExtension(opt.format)
        output := MakeOutputPath(input, ext, opt)
        if opt.skipExisting && FileExist(output) {
            skippedCount += 1, doneCount += 1
            batchResults.Push({status: "Skipped", input: input, output: output, details: "An output file already exists."})
            continue
        }
        outDir := RegExReplace(output, "\\[^\\]*$")
        try {
            DirCreate(outDir)
        } catch {
            failCount += 1, doneCount += 1
            batchResults.Push({status: "Failed", input: input, output: output, details: "Could not create the output folder."})
            continue
        }
        q := ClampInt(opt.quality, 1, 100, 90)
        enchC := opt.enchantContrast
        enchS := opt.enchantSat
        colorArgs := GetCmykArgs(opt.cmyk, opt.enchant, enchC, enchS, opt.cmykIcc, output, input)
        preArgs := GetPreInputArgs(input, opt.format, opt.retainFormat)
        cmd := QuoteArg(MAGICK) . preArgs . " " . QuoteArg(input) . " -auto-orient" . colorArgs . " -quality " . q . " " . QuoteArg(output)
        try {
            proc := StartProc(cmd)
            softCmyk := opt.cmykSoftExts.Has(StrLower(ext))
            workers.Push({pid: proc.pid, proc: proc, input: input, output: output, startTime: A_Now, startTick: A_TickCount, cmd: cmd, cmyk: opt.cmyk, enchant: opt.enchant, enchantContrast: enchC, enchantSat: enchS, softCmyk: softCmyk})
        } catch as e {
            failCount += 1, doneCount += 1
            batchResults.Push({status: "Failed", input: input, output: output, details: "Could not start ImageMagick: " . e.Message})
        }
    }
    UpdateProgress()
    if workers.Length = 0 && jobIndex > jobs.Length
        FinishBatch()
}

GetOutputExtension(fmt) {
    extensionMap := Map("JPEG", ".jpg", "TIFF", ".tif", "JPG", ".jpg", "TIF", ".tif", "J2K", ".j2k", "JP2", ".jp2", "JXL", ".jxl", "HEIC", ".heic", "AVIF", ".avif")
    key := StrUpper(Trim(fmt))
    return extensionMap.Has(key) ? extensionMap[key] : "." StrLower(key)
}

GetCmykUnsupportedTargets(files, outFormat, retainFormat) {
    supported := Map("JPG", true, "JPEG", true, "JPE", true, "JFIF", true, "TIF", true, "TIFF", true, "PDF", true, "PSD", true, "PSB", true, "EPS", true, "PS", true)
    bad := []
    seen := Map()
    if retainFormat {
        for path in files {
            SplitPath(path, , , &ext)
            key := StrUpper(Trim(ext))
            if key = "" || supported.Has(key) || seen.Has(key)
                continue
            bad.Push(key), seen[key] := true
        }
    } else {
        key := StrUpper(Trim(outFormat))
        if key != "" && !supported.Has(key)
            bad.Push(key)
    }
    return bad
}

GetCmykArgs(cmykEnabled, enchantEnabled, enchantContrast, enchantSat, cmykProfilePath, outputPath, inputPath := "") {
    if !cmykEnabled
        return ""
    SplitPath(outputPath, , , &ext)
    key := StrUpper(Trim(ext))
    ; These formats commonly support CMYK; set type to encourage true CMYK output.
    supportsType := Map("JPG", true, "JPEG", true, "JPE", true, "JFIF", true, "TIF", true, "TIFF", true, "PDF", true, "PSD", true, "PSB", true, "EPS", true, "PS", true)
    cmykProfilePath := Trim(cmykProfilePath)
    hasCmykIcc := cmykProfilePath != "" && FileExist(cmykProfilePath)
    srgbProfile := GetSRGBProfile()

    levelArg := ""
    modArg := ""
    if enchantEnabled {
        c := ClampInt(enchantContrast, 0, 30, 5)
        s := ClampInt(enchantSat, 0, 40, 6)
        if c > 0
            levelArg := " -level " . c . "%," . (100 - c) . "%"
        if s > 0
            modArg := " -modulate 100," . (100 + s) . ",100"
    }
    enchantActive := levelArg != "" || modArg != ""

    inInfo := GetInputColorInfo(inputPath)
    upCs := StrUpper(inInfo.cs)
    isCmykIn := upCs = "CMYK"
    isGrayIn := upCs = "GRAY" || upCs = "LINEARGRAY" || upCs = "GRAYA"

    args := ""
    if isCmykIn {
        if enchantActive {
            ; Convert CMYK to sRGB first so contrast/saturation adjust RGB channels, not ink separations.
            if inInfo.hasIcc && srgbProfile != ""
                args .= " -profile " . QuoteArg(srgbProfile)
            else if hasCmykIcc && srgbProfile != ""
                args .= " -profile " . QuoteArg(cmykProfilePath) . " -profile " . QuoteArg(srgbProfile)
            else
                args .= " -colorspace sRGB"
            args .= levelArg . modArg
            if hasCmykIcc
                args .= " -intent Perceptual -profile " . QuoteArg(cmykProfilePath)
            else
                args .= " -colorspace CMYK"
        }
        ; Pure CMYK on an already-CMYK input: keep CMYK channels untouched to avoid gamut loss.
    } else {
        ; RGB / Gray input: normalize to sRGB space before enchant and CMYK profile conversion.
        if isGrayIn {
            args .= " -colorspace sRGB"
            if srgbProfile != ""
                args .= " -profile " . QuoteArg(srgbProfile)
        } else if inInfo.hasIcc && srgbProfile != "" {
            args .= " -profile " . QuoteArg(srgbProfile)
        } else {
            args .= " -colorspace sRGB"
            if srgbProfile != ""
                args .= " -profile " . QuoteArg(srgbProfile)
        }
        args .= levelArg . modArg
        if hasCmykIcc
            args .= " -intent Perceptual -profile " . QuoteArg(cmykProfilePath)
        else
            args .= " -colorspace CMYK"
    }
    if supportsType.Has(key)
        args .= " -type ColorSeparation"
    return args
}

GetInputColorInfo(inputPath) {
    global inputInfoCache
    if inputPath = ""
        return {cs: "sRGB", hasIcc: false}
    key := StrLower(inputPath)
    if IsObject(inputInfoCache) && inputInfoCache.Has(key)
        return inputInfoCache[key]
    info := {cs: "sRGB", hasIcc: false}
    try {
        fmt := QuoteArg("%[colorspace]|[%[profiles]]")
        res := RunMagickSync("identify -quiet -format " . fmt . " " . QuoteArg(inputPath . "[0]"), 15000)
        if res.exitCode = 0 && res.text != "" {
            parts := StrSplit(Trim(res.text), "|")
            if parts.Length >= 1 && parts[1] != ""
                info.cs := parts[1]
            if parts.Length >= 2
                info.hasIcc := InStr(parts[2], "icc") > 0 || InStr(parts[2], "icm") > 0
        }
    }
    if !IsObject(inputInfoCache)
        inputInfoCache := Map()
    inputInfoCache[key] := info
    return info
}

GetSRGBProfile() {
    global MAGICK
    imDir := RegExReplace(MAGICK, "\\[^\\]*$")
    bundled := imDir "\sRGB.icc"
    if FileExist(bundled)
        return bundled
    winSrgb := A_WinDir "\System32\spool\drivers\color\sRGB Color Space Profile.icm"
    if FileExist(winSrgb)
        return winSrgb
    return ""
}

DiscoverCmykProfiles() {
    dirs := [
        A_WinDir "\System32\spool\drivers\color",
        "C:\Program Files\Affinity\Publisher 2\Resources\ICC",
        "C:\Program Files\Affinity\Photo 2\Resources\ICC",
        "C:\Program Files\Affinity\Designer 2\Resources\ICC",
        A_ProgramFiles "\Common Files\Adobe\Color\Profiles",
        EnvGet("ProgramFiles(x86)") "\Common Files\Adobe\Color\Profiles"
    ]
    keywords := ["swop", "cmyk", "fogra", "gracol", "japancolor", "coated", "uncoated", "sheetfed", "newsprint"]
    found := []
    seen := Map()
    for dir in dirs {
        if dir = "" || !DirExist(dir)
            continue
        mode := InStr(dir, "Adobe\Color\Profiles") ? "FR" : "F"
        Loop Files dir "\*.*", mode {
            ext := StrLower(A_LoopFileExt)
            if ext != "icc" && ext != "icm"
                continue
            name := StrLower(A_LoopFileName)
            if InStr(name, "rgb")
                continue
            matched := false
            for kw in keywords
                if InStr(name, kw)
                    matched := true
            if !matched
                continue
            fullPath := A_LoopFileFullPath
            if !seen.Has(StrLower(fullPath)) {
                seen[StrLower(fullPath)] := true
                found.Push(fullPath)
            }
        }
    }
    return found
}

PickDefaultCmykProfile(profiles) {
    if profiles.Length = 0
        return ""
    preferred := ["uswebcoatedswop", "coatedfogra39", "rswop", "coatedfogra", "coated", "swop"]
    for pref in preferred
        for path in profiles
            if InStr(StrLower(path), pref)
                return path
    return profiles[1]
}

GetImageColorspace(imagePath) {
    if !FileExist(imagePath)
        return ""
    try {
        ; Report real container format and colorspace (e.g. JPEG:CMYK or WEBP:sRGB).
        res := RunMagickSync("identify -quiet -format " . QuoteArg("%m:%[colorspace]") . " " . QuoteArg(imagePath . "[0]"), 15000)
        return res.exitCode = 0 ? Trim(res.text) : ""
    } catch {
        return ""
    }
}

RunMagickSync(argsLine, timeoutMs := 15000) {
    global MAGICK
    return RunCommandSync(QuoteArg(MAGICK) . " " . argsLine, timeoutMs)
}

RunCommandSync(cmdLine, timeoutMs := 15000) {
    local p
    try {
        p := StartProc(cmdLine)
    } catch as e {
        return {ok: false, exitCode: -1, text: "", err: e.Message, timedOut: false}
    }
    finished := WaitProc(p, timeoutMs)
    DrainProcPipe(p)
    code := GetProcExitCode(p)
    CloseProcHandles(p)
    return {ok: finished && code = 0, exitCode: code, text: p.outBuf, err: p.errBuf, timedOut: !finished}
}

StartProc(cmdLine) {
    sa := Buffer(24, 0)
    NumPut("UInt", 24, sa, 0)
    NumPut("Ptr", 0, sa, 8)
    NumPut("UInt", 1, sa, 16) ; bInheritHandle = TRUE

    hOutR := 0, hOutW := 0, hErrR := 0, hErrW := 0
    if !DllCall("CreatePipe", "PtrP", &hOutR, "PtrP", &hOutW, "Ptr", sa.Ptr, "UInt", 0)
        throw Error("CreatePipe (stdout) failed")
    if !DllCall("CreatePipe", "PtrP", &hErrR, "PtrP", &hErrW, "Ptr", sa.Ptr, "UInt", 0) {
        DllCall("CloseHandle", "Ptr", hOutR), DllCall("CloseHandle", "Ptr", hOutW)
        throw Error("CreatePipe (stderr) failed")
    }
    ; Read ends must not be inherited by the child so EOF works correctly.
    DllCall("SetHandleInformation", "Ptr", hOutR, "UInt", 1, "UInt", 0)
    DllCall("SetHandleInformation", "Ptr", hErrR, "UInt", 1, "UInt", 0)

    hNul := DllCall("CreateFileW", "Str", "NUL", "UInt", 0x80000000, "UInt", 3, "Ptr", sa.Ptr, "UInt", 3, "UInt", 0, "Ptr", 0, "Ptr")
    si := Buffer(104, 0)
    NumPut("UInt", 104, si, 0)
    NumPut("UInt", 0x100, si, 60) ; STARTF_USESTDHANDLES
    NumPut("Ptr", hNul, si, 80)
    NumPut("Ptr", hOutW, si, 88)
    NumPut("Ptr", hErrW, si, 96)
    pi := Buffer(24, 0)
    cmdBuf := Buffer((StrLen(cmdLine) + 1) * 2)
    StrPut(cmdLine, cmdBuf, "UTF-16")
    ok := DllCall("CreateProcessW", "Ptr", 0, "Ptr", cmdBuf.Ptr, "Ptr", 0, "Ptr", 0, "Int", 1, "UInt", 0x08000000, "Ptr", 0, "Ptr", 0, "Ptr", si.Ptr, "Ptr", pi.Ptr)
    DllCall("CloseHandle", "Ptr", hOutW)
    DllCall("CloseHandle", "Ptr", hErrW)
    if hNul != -1 && hNul != 0
        DllCall("CloseHandle", "Ptr", hNul)
    if !ok {
        DllCall("CloseHandle", "Ptr", hOutR)
        DllCall("CloseHandle", "Ptr", hErrR)
        throw Error("CreateProcessW failed (error " A_LastError ")")
    }
    hProc := NumGet(pi, 0, "Ptr")
    hThread := NumGet(pi, 8, "Ptr")
    pid := NumGet(pi, 16, "UInt")
    DllCall("CloseHandle", "Ptr", hThread)
    ; ImageMagick writes UTF-8; accumulate raw bytes and decode once on close so
    ; multi-byte characters split across pipe reads stay intact.
    return {
        pid: pid, hProc: hProc, hOutPipe: hOutR, hErrPipe: hErrR,
        outRaw: Buffer(524288), outLen: 0, errRaw: Buffer(131072), errLen: 0,
        outBuf: "", errBuf: ""
    }
}

DrainOnePipe(p, isErr) {
    hPipe := isErr ? p.hErrPipe : p.hOutPipe
    if !hPipe
        return
    loop 100 {
        avail := 0
        if !DllCall("PeekNamedPipe", "Ptr", hPipe, "Ptr", 0, "UInt", 0, "Ptr", 0, "UIntP", &avail, "Ptr", 0)
            break
        if avail = 0
            break
        buf := Buffer(avail)
        readBytes := 0
        if !DllCall("ReadFile", "Ptr", hPipe, "Ptr", buf.Ptr, "UInt", avail, "UIntP", &readBytes, "Ptr", 0)
            break
        if readBytes = 0
            break
        rawBuf := isErr ? p.errRaw : p.outRaw
        curLen := isErr ? p.errLen : p.outLen
        cap := rawBuf.Size
        toCopy := readBytes
        if curLen + toCopy > cap
            toCopy := cap - curLen
        if toCopy > 0
            DllCall("RtlMoveMemory", "Ptr", rawBuf.Ptr + curLen, "Ptr", buf.Ptr, "UPtr", toCopy)
        if isErr
            p.errLen := curLen + (toCopy > 0 ? toCopy : 0)
        else
            p.outLen := curLen + (toCopy > 0 ? toCopy : 0)
    }
}

DrainProcPipe(p) {
    if !IsObject(p)
        return
    DrainOnePipe(p, false)
    DrainOnePipe(p, true)
}

IsProcRunning(p) {
    if !IsObject(p) || !p.hProc
        return false
    code := 0
    if DllCall("GetExitCodeProcess", "Ptr", p.hProc, "UIntP", &code)
        return code = 259
    return ProcessExist(p.pid) != 0
}

GetProcExitCode(p) {
    if !IsObject(p) || !p.hProc
        return -1
    code := 0
    if DllCall("GetExitCodeProcess", "Ptr", p.hProc, "UIntP", &code)
        return code = 259 ? -1 : Integer(code)
    return -1
}

WaitProc(p, timeoutMs) {
    start := A_TickCount
    loop {
        DrainProcPipe(p)
        if !IsProcRunning(p) {
            ; Give the OS pipe buffer a brief moment to flush final writes.
            Sleep 15
            DrainProcPipe(p)
            return true
        }
        if A_TickCount - start > timeoutMs {
            try DllCall("TerminateProcess", "Ptr", p.hProc, "UInt", 1)
            try DllCall("WaitForSingleObject", "Ptr", p.hProc, "UInt", 300)
            DrainProcPipe(p)
            return false
        }
        Sleep 20
    }
}

CloseProcHandles(p) {
    if !IsObject(p)
        return
    try p.outBuf := p.outLen > 0 ? StrGet(p.outRaw.Ptr, p.outLen, "UTF-8") : ""
    try p.errBuf := p.errLen > 0 ? StrGet(p.errRaw.Ptr, p.errLen, "UTF-8") : ""
    if p.hOutPipe {
        try DllCall("CloseHandle", "Ptr", p.hOutPipe)
        p.hOutPipe := 0
    }
    if p.hErrPipe {
        try DllCall("CloseHandle", "Ptr", p.hErrPipe)
        p.hErrPipe := 0
    }
    if p.hProc {
        try DllCall("CloseHandle", "Ptr", p.hProc)
        p.hProc := 0
    }
}

GetInputExtension(path) {
    SplitPath(path, , , &ext)
    ext := Trim(ext)
    if ext = ""
        return ".img"
    return "." StrLower(ext)
}

GetPreInputArgs(input, outFormat, retainFormat) {
    ; For PDF input, use a reasonable render density so multipage PDFs convert reliably.
    ; Also applies to PDF->PDF (e.g. CMYK conversion) which otherwise can fail on some files.
    SplitPath(input, , , &inExt)
    inExtL := StrLower(inExt)
    isPdfInput := inExtL = "pdf" || inExtL = "pdt"
    if isPdfInput
        return " -density 200"
    return ""
}

HasAnimationLossRisk(files, format) {
    global guiApp
    animatedFormats := Map("GIF", true, "WEBP", true, "APNG", true, "TIFF", true, "TIF", true, "MNG", true, "MIFF", true, "AVIF", true, "HEIC", true)
    if animatedFormats.Has(StrUpper(Trim(format)))
        return false
    ; Bound the pre-flight check so large folders of single-frame TIFFs never freeze the UI for minutes.
    deadline := A_TickCount + 12000
    for i, path in files {
        if A_TickCount > deadline
            break
        SplitPath(path, , , &ext)
        if !InStr("|gif|webp|apng|tif|tiff|mng|heic|heif|", "|" StrLower(ext) "|")
            continue
        if IsObject(guiApp) && guiApp.HasProp("status") && Mod(i, 5) = 1 {
            guiApp.status.Text := "Checking frames before batch (" i " of " files.Length ")…"
            Sleep 1
        }
        try {
            res := RunMagickSync("identify -quiet -ping -format " . QuoteArg("%n") . " " . QuoteArg(path), 4000)
            frames := Trim(res.text)
            if RegExMatch(frames, "^\d+$") && Integer(frames) > 1
                return true
        } catch {
            continue
        }
    }
    return false
}

OnDropFiles(g, wParam, lParam, msg, hwnd) {
    if hwnd != g.Hwnd
        return
    addedAny := false
    sourceChanged := false
    try {
        count := DllCall("shell32\DragQueryFileW", "Ptr", wParam, "UInt", 0xFFFFFFFF, "Ptr", 0, "UInt", 0)
        if count {
            Loop count {
                index := A_Index - 1
                length := DllCall("shell32\DragQueryFileW", "Ptr", wParam, "UInt", index, "Ptr", 0, "UInt", 0) + 1
                buf := Buffer(length * 2)
                DllCall("shell32\DragQueryFileW", "Ptr", wParam, "UInt", index, "Ptr", buf, "UInt", length)
                path := StrGet(buf)
                if g.mode.Value = 2 {
                    if DirExist(path) {
                        Loop Files path "\*.*", "FR"
                            if AddFileToQueue(A_LoopFileFullPath)
                                addedAny := true
                    } else if AddFileToQueue(path)
                        addedAny := true
                } else if DirExist(path) {
                    g.source.Value := NormalizeDirPath(path)
                    sourceChanged := true
                } else {
                    SplitPath(path, , &folder)
                    g.source.Value := NormalizeDirPath(folder)
                    sourceChanged := true
                }
            }
        }
    } finally {
        DllCall("shell32\DragFinish", "Ptr", wParam)
    }
    if g.mode.Value = 2 && addedAny {
        SaveQueue()
        RefreshQueueList()
        ResetProgressForQueueEdit()
    } else if sourceChanged
        ResetProgressForQueueEdit()
    else
        RefreshCount()
    return 1
}

MakeOutputPath(input, ext, opt := 0) {
    global guiApp, outputReservations, OUTPUT_DIR
    useOpt := IsObject(opt) ? opt : {
        mode: guiApp.mode.Value, sourceRoot: NormalizeDirPath(guiApp.source.Value), outputRoot: NormalizeDirPath(guiApp.output.Value),
        keep: guiApp.keep.Value, nameFormat: guiApp.nameFormat.Value, skipExisting: guiApp.skipExisting.Value
    }
    root := NormalizeDirPath(useOpt.sourceRoot)
    out := NormalizeDirPath(useOpt.outputRoot)
    SplitPath(input, , &dir, , &stem)
    rel := ""
    dirNorm := NormalizeDirPath(dir)
    if useOpt.mode = 1 && useOpt.keep && root != "" && IsSubPathOf(dirNorm, root)
        rel := Trim(SubStr(dirNorm, StrLen(DirPrefix(root)) + 1), "\")
    destDir := rel = "" ? out : PathJoin(out, rel)
    if useOpt.nameFormat
        stem .= "_" StrReplace(StrLower(ext), ".", "")
    candidate := PathJoin(destDir, stem ext)
    ; Avoid collisions (including same-basename files from different extensions).
    if FileExist(candidate) && useOpt.skipExisting {
        outputReservations[StrLower(candidate)] := true
        return candidate
    }
    if FileExist(candidate) || outputReservations.Has(StrLower(candidate)) {
        n := 2
        while FileExist(PathJoin(destDir, stem "_" n ext)) || outputReservations.Has(StrLower(PathJoin(destDir, stem "_" n ext)))
            n += 1
        candidate := PathJoin(destDir, stem "_" n ext)
    }
    outputReservations[StrLower(candidate)] := true
    return candidate
}

QuoteArg(value) {
    return '"' StrReplace(value, '"', '\"') '"'
}

FindNumberedOutputs(expectedPath, startTime := "") {
    ; ImageMagick may emit numbered files for multi-page inputs (e.g. input.pdf -> out-0.jpg).
    ; Only accept true numeric sequences (stem-<digits>.<ext>) created after this job started,
    ; so stale numbered files from earlier runs never count as a successful conversion.
    SplitPath(expectedPath, , &dir, &ext, &stem)
    found := []
    if dir = "" || ext = ""
        return found
    prefix := stem "-"
    dotExt := "." ext
    Loop Files PathJoin(dir, prefix "*") dotExt, "F" {
        fname := A_LoopFileName
        if SubStr(fname, 1, StrLen(prefix)) != prefix || StrLower(SubStr(fname, -StrLen(dotExt))) != StrLower(dotExt)
            continue
        mid := SubStr(fname, StrLen(prefix) + 1, StrLen(fname) - StrLen(prefix) - StrLen(dotExt))
        if !RegExMatch(mid, "^\d+$")
            continue
        if startTime != "" {
            mtime := ""
            try mtime := FileGetTime(A_LoopFileFullPath, "M")
            if mtime = "" || mtime < startTime
                continue
        }
        found.Push(A_LoopFileFullPath)
    }
    return found
}

PollWorkers() {
    global workers, doneCount, failCount, jobs, jobIndex, isRunning, stopRequested, guiApp, batchResults
    if !isRunning
        return
    i := workers.Length
    while i >= 1 {
        w := workers[i]
        p := w.proc
        DrainProcPipe(p)
        running := IsProcRunning(p)
        if running && w.HasProp("startTick") && (A_TickCount - w.startTick > 1800000) {
            try DllCall("TerminateProcess", "Ptr", p.hProc, "UInt", 1)
            try DllCall("WaitForSingleObject", "Ptr", p.hProc, "UInt", 300)
            running := false
            w.timedOut := true
        }
        if !running {
            DrainProcPipe(p)
            exitCode := GetProcExitCode(p)
            CloseProcHandles(p)
            isTimeout := w.HasProp("timedOut") && w.timedOut
            succeeded := !isTimeout && FileExist(w.output) && FileGetSize(w.output) > 0
            actualOutput := w.output
            extraDetails := ""
            if !succeeded && !isTimeout {
                ; Multi-page inputs (e.g. PDF) can produce numbered outputs like name-0.ext, name-1.ext.
                numbered := FindNumberedOutputs(w.output, w.startTime)
                if numbered.Length > 0 {
                    succeeded := true
                    actualOutput := numbered[1]
                    extraDetails := numbered.Length > 1 ? " (" numbered.Length " pages/files created)" : ""
                }
            }
            details := ""
            if succeeded {
                cmykNote := ""
                if w.HasProp("cmyk") && w.cmyk {
                    infoStr := GetImageColorspace(actualOutput)
                    softOk := w.HasProp("softCmyk") && w.softCmyk
                    if infoStr != "" && !InStr(StrUpper(infoStr), ":CMYK") {
                        if softOk {
                            cmykNote := " (note: user continued for non-CMYK format; actual output is " . infoStr . ")"
                        } else {
                            succeeded := false
                            failCount += 1
                            details := "CMYK was requested, but the real file is " . infoStr . " (format:colorspace). The selected output format or a post-step converted it to non-CMYK."
                            if w.HasProp("cmd") && w.cmd != ""
                                details .= " | Command: " . w.cmd
                            if StrLen(details) > 700
                                details := SubStr(details, 1, 700) "…"
                            batchResults.Push({status: "Failed", input: w.input, output: actualOutput, details: details})
                        }
                    } else {
                        if infoStr != ""
                            cmykNote := " (verified format:colorspace = " . infoStr . ")"
                        else
                            cmykNote := " (CMYK requested)"
                        if w.HasProp("enchant") && w.enchant {
                            ec := w.HasProp("enchantContrast") ? w.enchantContrast : 5
                            es := w.HasProp("enchantSat") ? w.enchantSat : 6
                            cmykNote .= " (Enchant color applied: contrast +" . ec . "%, saturation +" . es . "%)"
                        }
                    }
                }
                if succeeded
                    batchResults.Push({status: "Converted", input: w.input, output: actualOutput, details: "Conversion completed." . extraDetails . cmykNote (w.HasProp("cmd") && w.cmd != "" ? " | Command: " . w.cmd : "")})
            } else {
                failCount += 1
                details := (IsObject(p) && p.errBuf != "") ? Trim(p.errBuf) : ""
                if details = ""
                    details := IsObject(p) && p.outBuf != "" ? Trim(p.outBuf) : ""
                if w.HasProp("timedOut") && w.timedOut
                    details := "Conversion timed out after 30 minutes. " . details
                if details = ""
                    details := "ImageMagick did not create an output file (exit code " exitCode ")."
                if w.HasProp("cmd") && w.cmd != ""
                    details .= " | Command: " w.cmd
                if StrLen(details) > 700
                    details := SubStr(details, 1, 700) "…"
                batchResults.Push({status: "Failed", input: w.input, output: w.output, details: details})
            }
            doneCount += 1
            workers.RemoveAt(i)
        }
        i -= 1
    }
    UpdateProgress()
    if !stopRequested
        LaunchMore()
    if workers.Length = 0 && (jobIndex > jobs.Length || stopRequested)
        FinishBatch()
}

UpdateProgress() {
    global guiApp, jobs, doneCount
    total := jobs.Length
    guiApp.progress.Value := total ? Round(doneCount * 100 / total) : 0
    guiApp.status.Text := "Processed " doneCount " of " total "  •  " (total ? Round(doneCount * 100 / total) : 0) "%"
}

FinishBatch() {
    global guiApp, jobs, doneCount, failCount, skippedCount, isRunning, stopRequested, batchResults
    ; LaunchMore() may finish the last queued job, then PollWorkers() can reach
    ; its own completion check in the same timer tick. Only finish once.
    if !isRunning
        return
    isRunning := false
    guiApp.start.Text := "Start batch"
    guiApp.start.Enabled := true
    guiApp.stop.Enabled := false
    guiApp.resultsBtn.Enabled := batchResults.Length > 0
    guiApp.analyticsBtn.Enabled := batchResults.Length > 0
    if stopRequested
        guiApp.status.Text := "Stopped: " doneCount " processed, " failCount " failed, " skippedCount " skipped."
    else
        guiApp.status.Text := "Finished: " (doneCount - failCount - skippedCount) " converted, " failCount " failed, " skippedCount " skipped."
    guiApp.fileCount.Text := guiApp.status.Text
    ShowCompletionPopup()
}

GetBatchOutputRoot() {
    global batchOpts, OUTPUT_DIR
    if IsObject(batchOpts) && batchOpts.HasProp("outputRoot") && Trim(batchOpts.outputRoot) != ""
        return batchOpts.outputRoot
    return OUTPUT_DIR
}

ShowCompletionPopup() {
    global guiApp, jobs, doneCount, failCount, skippedCount, stopRequested, batchResults
    outRoot := GetBatchOutputRoot()
    converted := doneCount - failCount - skippedCount
    title := stopRequested ? "Batch Stopped" : "Batch Complete"
    popup := Gui("+Owner" guiApp.Hwnd " +AlwaysOnTop", title)
    ApplyAppIcon(popup)
    popup.BackColor := "25282E"
    popup.SetFont("s10", "Segoe UI")
    popup.MarginX := 22, popup.MarginY := 18
    popup.SetFont("s17 cFFFFFF", "Segoe UI")
    popup.AddText("xm w532", stopRequested ? "Conversion stopped" : (failCount ? "Batch finished with issues" : "Conversion complete"))
    popup.SetFont("s10 cD5D8DE", "Segoe UI")
    popup.AddText("xm y+9 w532", converted " converted   •   " failCount " failed   •   " skippedCount " skipped")
    popup.AddText("xm y+6 w532 cAAB0BA", doneCount " of " jobs.Length " files processed")
    popup.AddText("xm y+12 w532 cAAB0BA", "Saved to output folder:")
    popup.AddText("xm y+3 w532 c8F969F", outRoot)
    btnResults := popup.AddButton("xm y+18 w128 h34 " (batchResults.Length ? "" : "Disabled"), "View Results")
    btnAnalytics := popup.AddButton("x+8 yp w140 h34 " (batchResults.Length ? "" : "Disabled"), "Failure Analytics")
    btnOpen := popup.AddButton("x+8 yp w140 h34", "Open Output Folder")
    btnClose := popup.AddButton("x+8 yp w100 h34 Default", "Close")
    btnResults.OnEvent("Click", ShowResultsFromPopup.Bind(popup))
    btnAnalytics.OnEvent("Click", ShowAnalyticsFromPopup.Bind(popup))
    btnOpen.OnEvent("Click", OpenDocumentsFromPopup.Bind(popup))
    btnClose.OnEvent("Click", (*) => popup.Destroy())
    popup.OnEvent("Close", (*) => popup.Destroy())
    popup.Show("AutoSize Center")
}

ShowResultsFromPopup(popup, *) {
    popup.Destroy()
    ShowResults()
}

ShowAnalyticsFromPopup(popup, *) {
    popup.Destroy()
    ShowFailureAnalytics()
}

OpenDocumentsFromPopup(popup, *) {
    outRoot := GetBatchOutputRoot()
    popup.Destroy()
    if DirExist(outRoot)
        try Run(outRoot)
}

ShowResults(*) {
    global batchResults, guiApp
    if batchResults.Length = 0
        return
    q := Gui("+Owner" guiApp.Hwnd, "Batch Results")
    ApplyAppIcon(q)
    q.SetFont("s9", "Segoe UI")
    lv := q.AddListView("xm ym w940 h380 -ReadOnly", ["Result", "Input file", "Output file", "Details"])
    lv.ModifyCol(1, 85), lv.ModifyCol(2, 260), lv.ModifyCol(3, 260), lv.ModifyCol(4, 320)
    for item in batchResults
        lv.Add("", item.status, item.input, item.output, item.details)
    q.AddButton("xm y+10 w132 h30", "Open Output Folder").OnEvent("Click", OpenResultsFolder.Bind(lv))
    q.AddButton("x+8 yp w90 h30 Default", "Close").OnEvent("Click", (*) => q.Destroy())
    q.Show("AutoSize Center")
}

OpenResultsFolder(lv, *) {
    outRoot := GetBatchOutputRoot()
    row := lv.GetNext(0)
    if row {
        outputPath := lv.GetText(row, 3)
        SplitPath(outputPath, , &folder)
        if DirExist(folder) {
            try Run(folder)
            return
        }
    }
    if DirExist(outRoot)
        try Run(outRoot)
}

ShowFailureAnalytics(*) {
    global batchResults, guiApp
    if batchResults.Length = 0 {
        MsgBox("No batch results to analyze yet. Run a conversion first.", APP_TITLE, "Iconi")
        return
    }
    total := batchResults.Length
    converted := 0, failed := 0, skipped := 0
    reasonCounts := Map()
    failedItems := []
    for item in batchResults {
        if item.status = "Converted"
            converted += 1
        else if item.status = "Skipped"
            skipped += 1
        else {
            failed += 1
            reason := CategorizeFailure(item)
            reasonCounts[reason] := (reasonCounts.Has(reason) ? reasonCounts[reason] : 0) + 1
            failedItems.Push({input: item.input, output: item.output, details: item.details, reason: reason})
        }
    }

    q := Gui("+Owner" guiApp.Hwnd " +Resize", "Failure Analytics")
    ApplyAppIcon(q)
    q.SetFont("s9", "Segoe UI")
    q.AddText("xm ym w980 c000000", "Batch summary: " . converted . " converted, " . failed . " failed, " . skipped . " skipped (total " . total . ").")
    q.AddText("xm y+4 w980 c444444", failed = 0
        ? "No failures were recorded in the last batch."
        : "Failures grouped by likely cause. The exact ImageMagick/app message is shown per file below.")

    q.AddText("xm y+10 w980", "Likely causes:")
    lvReasons := q.AddListView("xm y+4 w980 h140 -ReadOnly", ["Likely cause", "Count", "Suggested action"])
    lvReasons.ModifyCol(1, 420), lvReasons.ModifyCol(2, 60), lvReasons.ModifyCol(3, 480)
    if failed = 0
        lvReasons.Add("", "No failures", "0", "Nothing to diagnose.")
    else {
        for reason, count in reasonCounts
            lvReasons.Add("", reason, String(count), SuggestFailureAction(reason))
    }

    q.AddText("xm y+10 w980", "Failed files:")
    lv := q.AddListView("xm y+4 w980 h260 -ReadOnly", ["Input file", "Likely cause", "Details"])
    lv.ModifyCol(1, 340), lv.ModifyCol(2, 260), lv.ModifyCol(3, 360)
    if failed = 0
        lv.Add("", "(none)", "", "")
    else {
        for item in failedItems
            lv.Add("", item.input, item.reason, item.details)
    }

    q.AddButton("xm y+10 w150 h30", "Copy Summary").OnEvent("Click", CopyFailureSummary.Bind(reasonCounts, failedItems, converted, failed, skipped, total))
    q.AddButton("x+8 yp w150 h30", "Open Results").OnEvent("Click", (*) => ShowResults())
    q.AddButton("x+8 yp w90 h30 Default", "Close").OnEvent("Click", (*) => q.Destroy())
    q.OnEvent("Size", ResizeAnalytics.Bind(q, lvReasons, lv))
    q.Show("AutoSize Center")
}

ResizeAnalytics(q, lvReasons, lv, *) {
    if IsObject(q)
        try {
            WinGetClientPos(,, &cw, &ch, "ahk_id " . q.Hwnd)
            if cw > 200
                lvReasons.Move(,, cw - 32), lv.Move(,, cw - 32)
        }
}

CategorizeFailure(item) {
    details := StrLower(item.details)
    SplitPath(item.input, , , &ext)
    ext := StrLower(ext)

    if InStr(details, "conversion timed out")
        return "Conversion timed out"
    if InStr(details, "could not start imagemagick")
        return "ImageMagick launch failed"
    if InStr(details, "could not create the output folder")
        return "Output folder could not be created"
    if InStr(details, "security policy") || InStr(details, "not authorized") || InStr(details, "operation not allowed")
        return "Blocked by ImageMagick security policy"
    if InStr(details, "no decode delegate") || InStr(details, "delegate failed") || InStr(details, "ghostscript") || InStr(details, "gswin") || (InStr(details, "pdf") && InStr(details, "delegate"))
        return "Missing/failed PDF or decode delegate"
    if InStr(details, "no encode delegate")
        return "Missing output encode delegate"
    if InStr(details, "permission denied") || (InStr(details, "unable to open") && InStr(details, "permission"))
        return "File permission/access error"
    if InStr(details, "unable to open image") || InStr(details, "no such file") || InStr(details, "does not exist")
        return "Input file missing or unreadable"
    if InStr(details, "unable to open file") || InStr(details, "error writing") || InStr(details, "write")
        return "Could not write output file"
    if InStr(details, "colorspace") || InStr(details, "cmyk") || InStr(details, "colorseparation")
        return "Color/CMYK conversion error"
    if ext = "pdf" && InStr(details, "did not create an output file")
        return "PDF conversion produced no output"
    if InStr(details, "did not create an output file")
        return "No output produced"
    return "Other error"
}

SuggestFailureAction(reason) {
    switch reason {
        case "Conversion timed out":
            return "Job exceeded 30 minutes and was stopped; try fewer workers, smaller PDF density, or check the file."
        case "ImageMagick launch failed":
            return "Check MAGICK_EXE/path and that ImageMagick is installed."
        case "Output folder could not be created":
            return "Choose a writable output location or check folder permissions."
        case "Blocked by ImageMagick security policy":
            return "Adjust ImageMagick policy.xml to allow the format, or use a trusted build."
        case "Missing/failed PDF or decode delegate":
            return "Install/configure Ghostscript and ensure ImageMagick can read PDF/PDT."
        case "Missing output encode delegate":
            return "Install an ImageMagick build/delegate that supports this output format."
        case "File permission/access error":
            return "Close files using the image and check read/write permissions."
        case "Input file missing or unreadable":
            return "Confirm the source file still exists and is a supported/readable image."
        case "Could not write output file":
            return "Check output folder permissions, disk space, and filename conflicts."
        case "Color/CMYK conversion error":
            return "Try without CMYK or use a format/profile supported by your ImageMagick build."
        case "PDF conversion produced no output":
            return "Check PDF delegate/Ghostscript; inspect the exact details for this file."
        case "No output produced":
            return "Open View Results and inspect the raw ImageMagick message."
        default:
            return "See the raw details; copy summary for troubleshooting."
    }
}

CopyFailureSummary(reasonCounts, failedItems, converted, failed, skipped, total, *) {
    text := "Nastarxa Image Converter - Failure Analytics`r`n"
    text .= "Summary: " . converted . " converted, " . failed . " failed, " . skipped . " skipped (total " . total . ")`r`n`r`n"
    text .= "Likely causes:`r`n"
    if failed = 0
        text .= "- No failures`r`n"
    else {
        for reason, count in reasonCounts
            text .= "- " . reason . ": " . count . " (" . SuggestFailureAction(reason) . ")`r`n"
    }
    text .= "`r`nFailed files:`r`n"
    if failedItems.Length = 0
        text .= "- (none)`r`n"
    else {
        for item in failedItems
            text .= "- " item.input " | " item.reason " | " item.details "`r`n"
    }
    A_Clipboard := text
    MsgBox("Analytics summary copied to clipboard.", APP_TITLE, "Iconi")
}

StopBatch(*) {
    global stopRequested, guiApp
    stopRequested := true
    guiApp.stop.Enabled := false
    guiApp.status.Text := "Stopping after current conversions…"
}

ShowHelp(*) {
    global MAGICK, OUTPUT_FORMATS
    MsgBox("Modes: Batch Folder scans a selected folder, with optional subfolders. File List lets you add specific images, inspect the queue, and remove selected entries. The queue is saved between sessions; Reset Queue empties it. Drag and drop folders or files onto the window to add them in File List mode. Settings (including source, output folder, workers, and CMYK options) are saved automatically.`n`nOutput folder: defaults to Documents, or your last saved output folder. Click Browse next to Output folder (or edit the path) to choose any writable folder. In Batch Folder mode the output folder must differ from the source folder; if the output folder is inside the source tree it is skipped during scanning.`n`nWritable formats found in this ImageMagick installation: " Join(OUTPUT_FORMATS, ", ") "`n`nJPEG quality applies to JPEG output. Skip existing outputs avoids overwriting; adding the format to filenames helps distinguish results. Animated or multi-frame inputs may lose frames with some output formats, so the app warns before conversion. Each job has a 30-minute timeout; stuck jobs are terminated and reported as timed out in Failure Analytics.`n`nRetain original format: keeps each file's original extension/format.`n`nCMYK option: converts RGB to CMYK using the selected CMYK ICC profile (converts via sRGB with Perceptual intent and sets type ColorSeparation where supported) to keep colors closer to the original RGB. Inputs that are already CMYK pass through untouched (only -type ColorSeparation is added on supported formats) unless Enchant is active. Gray inputs are normalized via sRGB before CMYK. If no ICC profile is chosen, falls back to -colorspace CMYK.`n`nNon-CMYK output formats: PNG/WebP cannot store true CMYK. If CMYK is enabled for an unsupported format you are warned first. Choosing Continue produces the files and records their actual format:colorspace in View Results instead of failing them; choosing No cancels the batch. If a supported format still comes out non-CMYK, that file is marked Failed.`n`nEnchant the color (unchecked by default; requires CMYK): applies the contrast slider (0-30% -> -level X%,(100-X)%) and saturation slider (0-40% -> -modulate 100,Y,100). Defaults (5% / 6%) make CMYK less flat than pure conversion; 0% skips that adjustment. On CMYK inputs, Enchant converts CMYK -> sRGB, applies the adjustments, then converts back to CMYK (via ICC when available).`n`nVerify output colorspace yourself with " . 'magick identify -format "%m %[colorspace]" file.jpg' . " — chat/AI tools (like ChatGPT) and browsers often re-encode images to WebP in sRGB, which removes CMYK. Note: reading PDF input requires Ghostscript (PDF output works without it).`n`nImageMagick: " MAGICK, APP_TITLE " - Help")
}

Join(arr, separator) {
    result := ""
    for item in arr
        result .= (result = "" ? "" : separator) item
    return result
}

SaveSettings() {
    global guiApp, SETTINGS
    if !IsObject(guiApp)
        return
    try {
        IniWrite(guiApp.source.Value, SETTINGS, "App", "Source")
        IniWrite(guiApp.output.Value, SETTINGS, "App", "Output")
        IniWrite(guiApp.quality.Value, SETTINGS, "App", "Quality")
        IniWrite(guiApp.mode.Value, SETTINGS, "App", "Mode")
        IniWrite(guiApp.skipExisting.Value, SETTINGS, "App", "SkipExisting")
        IniWrite(guiApp.recurse.Value, SETTINGS, "App", "Recurse")
        IniWrite(guiApp.keep.Value, SETTINGS, "App", "Keep")
        IniWrite(guiApp.workersCtl.Text, SETTINGS, "App", "Workers")
        IniWrite(guiApp.nameFormat.Value, SETTINGS, "App", "NameFormat")
        IniWrite(guiApp.retainFormat.Value, SETTINGS, "App", "RetainFormat")
        IniWrite(guiApp.format.Text, SETTINGS, "App", "Format")
        IniWrite(guiApp.cmyk.Value, SETTINGS, "App", "CMYK")
        IniWrite(guiApp.enchantColor.Value, SETTINGS, "App", "EnchantColor")
        IniWrite(guiApp.enchantContrast.Value, SETTINGS, "App", "EnchantContrast")
        IniWrite(guiApp.enchantSat.Value, SETTINGS, "App", "EnchantSaturation")
        IniWrite(guiApp.cmykIcc.Text, SETTINGS, "App", "CMYKProfile")
    }
}
