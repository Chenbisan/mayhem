<#
.SYNOPSIS
  Mayhem augment overlay. Press F8 on the augment pick screen to see which
  offer is best for your champion, using the Mayhem Builds data.

.DESCRIPTION
  - Reads your champion from Riot's local Live Client Data API (127.0.0.1:2999).
  - Captures the middle of the screen and reads the offer names with Windows'
    built-in OCR (Windows.Media.Ocr). No installs, no game memory access.
  - Automatic: in a game it checks your level every 2 s (local API, no screen
    reads). On reaching an augment level (or when it first sees the game) it
    reads the screen once a second until the offers appear, shows a small
    always-on-top panel (each offer's Blitz tier and op.gg rank, best pick
    starred), updates it after a reroll and hides it once you've picked.
    Outside a game it only checks every 5 s whether one started. F8 forces a scan.
  - Runs only while started; exit from the tray icon.

  Requires Windows PowerShell 5.1 (powershell.exe, built into Windows 10/11)
  and League in Borderless or Windowed mode (an overlay can't draw over
  exclusive Fullscreen, and capture of it may come out black).

.PARAMETER Champion
  Use this champion instead of reading it from the game (Data Dragon id,
  e.g. jinx, monkeyking, aurelionsol). Handy for testing outside a game.

.PARAMETER Image
  Test OCR on a saved screenshot (full screen, same resolution as your game)
  instead of the live screen. Prints what it read and what it matched, then
  exits. Needs -Champion.

.PARAMETER Calibrate
  Save exactly what F8 would capture to your Desktop (mayhem-capture.png),
  print the text OCR reads from it, and exit. Use it on the augment screen
  to check the capture area.
#>
param(
    [string]$Champion,
    [string]$Image,
    [switch]$Calibrate
)

$ErrorActionPreference = 'Stop'

# ------------------------------------------------------------------ settings
$HotkeyName  = 'F8'        # any System.Windows.Forms.Keys name (F7, F9, Insert, ...)
$DataUrl     = 'https://chenbisan.github.io/mayhem/data'
# Capture area as fractions of the primary screen: left, top, width, height.
# Just the strip holding the card titles (cards centre on screen; width leaves room for 4 offers).
# Reading only the titles keeps OCR fast and keeps description text from matching augment names.
$Region      = @{ X = 0.10; Y = 0.355; W = 0.80; H = 0.075 }
$ShowSeconds = 20          # a manual (hotkey) result hides itself after this long
$AugmentLevels = @(3, 7, 11, 15, 21)  # levels that bring an augment offer (21 only on some map themes)
$WindowSec   = 120         # after such a level: keep looking this long for the offer screen
$ScanMs      = 1000        # while looking: how often to read the screen
$LevelMs     = 2000        # in a game otherwise: how often to check your level (no screen reads)
$IdleMs      = 5000        # outside a game: how often to check whether one started
$MinScore    = 0.80        # how close OCR text must be to an augment name (0-1)
# ---------------------------------------------------------------------------

if ($PSVersionTable.PSEdition -eq 'Core') {
    Write-Error 'Run this with Windows PowerShell 5.1 (powershell.exe), not PowerShell 7: Windows OCR needs it.'
}

Add-Type -AssemblyName System.Windows.Forms, System.Drawing

Add-Type -ReferencedAssemblies System.Windows.Forms, System.Drawing -TypeDefinition @'
using System;
using System.Drawing;
using System.Drawing.Drawing2D;
using System.Drawing.Imaging;
using System.Drawing.Text;
using System.Net;
using System.Net.Security;
using System.Runtime.InteropServices;
using System.Security.Cryptography.X509Certificates;
using System.Windows.Forms;

public static class MayhemNative {
    [DllImport("user32.dll")] public static extern bool SetProcessDPIAware();

    // The Live Client Data API uses Riot's self-signed certificate. Accept it
    // for 127.0.0.1 only; every other host keeps normal validation.
    public static void TrustLocalGame() {
        ServicePointManager.ServerCertificateValidationCallback =
            delegate (object s, X509Certificate c, X509Chain ch, SslPolicyErrors e) {
                if (e == SslPolicyErrors.None) return true;
                HttpWebRequest r = s as HttpWebRequest;
                return r != null && r.RequestUri.Host == "127.0.0.1";
            };
    }

    public static int Lev(string a, string b) {
        int[] prev = new int[b.Length + 1], cur = new int[b.Length + 1];
        for (int j = 0; j <= b.Length; j++) prev[j] = j;
        for (int i = 1; i <= a.Length; i++) {
            cur[0] = i;
            for (int j = 1; j <= b.Length; j++) {
                int cost = a[i - 1] == b[j - 1] ? 0 : 1;
                cur[j] = Math.Min(Math.Min(cur[j - 1] + 1, prev[j] + 1), prev[j - 1] + cost);
            }
            int[] t = prev; prev = cur; cur = t;
        }
        return prev[b.Length];
    }
}

// Borderless, click-through, never takes focus from the game; owns the hotkey.
public class OverlayForm : Form {
    [DllImport("user32.dll")] static extern bool RegisterHotKey(IntPtr hWnd, int id, uint mod, uint vk);
    [DllImport("user32.dll")] static extern bool UnregisterHotKey(IntPtr hWnd, int id);
    public event EventHandler HotkeyPressed;
    public bool HotkeyOk;
    readonly uint vk;

    public OverlayForm(uint vk) {
        this.vk = vk;
        FormBorderStyle = FormBorderStyle.None;
        ShowInTaskbar = false;
        TopMost = true;
        StartPosition = FormStartPosition.Manual;
        BackColor = Color.FromArgb(18, 21, 27);
        Opacity = 0.94;
        AutoSize = true;
        AutoSizeMode = AutoSizeMode.GrowAndShrink;
        Padding = new Padding(14, 10, 14, 12);
    }
    protected override bool ShowWithoutActivation { get { return true; } }
    protected override CreateParams CreateParams {
        get {
            CreateParams cp = base.CreateParams;
            cp.ExStyle |= 0x08000000 | 0x00000080 | 0x00000020 | 0x00000008; // NOACTIVATE | TOOLWINDOW | TRANSPARENT | TOPMOST
            return cp;
        }
    }
    protected override void OnHandleCreated(EventArgs e) {
        base.OnHandleCreated(e);
        HotkeyOk = RegisterHotKey(Handle, 1, 0x4000 /* MOD_NOREPEAT */, vk);
    }
    protected override void OnHandleDestroyed(EventArgs e) {
        UnregisterHotKey(Handle, 1);
        base.OnHandleDestroyed(e);
    }
    protected override void WndProc(ref Message m) {
        if (m.Msg == 0x0312 && HotkeyPressed != null) HotkeyPressed(this, EventArgs.Empty);
        base.WndProc(ref m);
    }
}

// Draws the style-A card frames: a glowing tier-coloured frame per card, a tier
// badge on the top edge and the op.gg rank near the bottom. Geometry is in
// fractions of screen height, measured from the offer screen (cards scale with it).
public static class CardArt {
    static Color TierColor(int t) {
        switch (t) {
            case 1: return Color.FromArgb(226, 184, 74);
            case 2: return Color.FromArgb(76, 195, 138);
            case 3: return Color.FromArgb(79, 156, 245);
            case 4: return Color.FromArgb(139, 147, 161);
            case 5: return Color.FromArgb(229, 83, 75);
            default: return Color.FromArgb(105, 110, 120);
        }
    }
    static GraphicsPath Round(RectangleF r, float rad) {
        GraphicsPath p = new GraphicsPath();
        float d = rad * 2;
        p.AddArc(r.X, r.Y, d, d, 180, 90);
        p.AddArc(r.Right - d, r.Y, d, d, 270, 90);
        p.AddArc(r.Right - d, r.Bottom - d, d, d, 0, 90);
        p.AddArc(r.X, r.Bottom - d, d, d, 90, 90);
        p.CloseFigure();
        return p;
    }
    // cx: card centres in the bitmap's pixels; H: screen height the game renders at.
    public static void Draw(Graphics g, float H, float[] cx, int[] tier, string[] badge, string[] sub, bool[] best) {
        g.SmoothingMode = SmoothingMode.AntiAlias;
        g.TextRenderingHint = TextRenderingHint.AntiAliasGridFit;
        float hw = 0.148f * H, top = 0.1805f * H, bot = 0.665f * H, pad = 0.0095f * H, rad = 0.02f * H;
        StringFormat sf = new StringFormat();
        sf.Alignment = StringAlignment.Center; sf.LineAlignment = StringAlignment.Center;
        using (Font fb = new Font("Segoe UI", 0.0205f * H, FontStyle.Bold, GraphicsUnit.Pixel))
        using (Font fs = new Font("Segoe UI", 0.0155f * H, FontStyle.Bold, GraphicsUnit.Pixel)) {
            for (int i = 0; i < cx.Length; i++) {
                Color c = TierColor(tier[i]);
                RectangleF r = new RectangleF(cx[i] - hw - pad, top - pad, 2 * (hw + pad), bot - top + 2 * pad);
                float w = (best[i] ? 0.0072f : 0.0045f) * H;
                int layers = best[i] ? 10 : 6;
                using (GraphicsPath path = Round(r, rad)) {
                    for (int k = layers; k >= 1; k--) {   // soft glow: wide faint strokes under the frame
                        int a = (int)((best[i] ? 60.0 : 42.0) * (layers - k + 1) / layers);
                        using (Pen p = new Pen(Color.FromArgb(a, c), w + k * 0.0028f * H)) { p.LineJoin = LineJoin.Round; g.DrawPath(p, path); }
                    }
                    using (Pen p = new Pen(c, w)) g.DrawPath(p, path);
                }
                SizeF ts = g.MeasureString(badge[i], fb);
                float bh = ts.Height + 0.002f * H, bw = ts.Width + 0.016f * H;
                RectangleF br = new RectangleF(cx[i] - bw / 2, r.Top - bh / 2, bw, bh);
                using (GraphicsPath bp = Round(br, bh / 2))
                using (SolidBrush b = new SolidBrush(c)) g.FillPath(b, bp);
                using (SolidBrush b = new SolidBrush(tier[i] == 1 ? Color.FromArgb(26, 18, 0) : Color.White))
                    g.DrawString(badge[i], fb, b, br, sf);
                RectangleF sr = new RectangleF(cx[i] - hw, 0.598f * H, 2 * hw, 0.03f * H);
                using (SolidBrush b = new SolidBrush(Color.FromArgb(200, 0, 0, 0)))
                    g.DrawString(sub[i], fs, b, new RectangleF(sr.X + 1, sr.Y + 1, sr.Width, sr.Height), sf);
                using (SolidBrush b = new SolidBrush(Color.FromArgb(210, 214, 222))) g.DrawString(sub[i], fs, b, sr, sf);
            }
        }
    }
}

// Build strip at the top centre: core build (items with arrows) and best boots,
// each icon with its name under it. W/H: the surface's size in pixels.
public static class BuildArt {
    public static void Draw(Graphics g, float W, float H, Image[] core, string[] coreNames, Image boot, string bootName) {
        int n = core == null ? 0 : core.Length;
        if (n == 0 && boot == null) return;
        g.SmoothingMode = SmoothingMode.AntiAlias;
        g.TextRenderingHint = TextRenderingHint.AntiAliasGridFit;
        g.InterpolationMode = InterpolationMode.HighQualityBicubic;
        float s = 0.05f * H, slot = 0.115f * H, arrow = 0.022f * H, sep = (boot != null && n > 0) ? 0.03f * H : 0, margin = 0.015f * H;
        float width = n * slot + Math.Max(0, n - 1) * arrow + sep + (boot != null ? slot : 0) + 2 * margin;
        float x0 = (W - width) / 2, top = 0.028f * H, bot = 0.138f * H;
        Color gold = Color.FromArgb(226, 184, 74);
        using (GraphicsPath p = Rounded(new RectangleF(x0, top, width, bot - top), 0.014f * H)) {
            using (SolidBrush b = new SolidBrush(Color.FromArgb(215, 14, 17, 23))) g.FillPath(b, p);
            using (Pen pen = new Pen(Color.FromArgb(150, gold), Math.Max(1.5f, 0.0018f * H))) g.DrawPath(pen, p);
        }
        StringFormat sf = new StringFormat();
        sf.Alignment = StringAlignment.Center; sf.LineAlignment = StringAlignment.Near;
        sf.Trimming = StringTrimming.EllipsisCharacter; sf.FormatFlags = StringFormatFlags.NoWrap;
        using (Font fl = new Font("Segoe UI", 0.0135f * H, FontStyle.Bold, GraphicsUnit.Pixel))
        using (Font fn = new Font("Segoe UI", 0.0122f * H, FontStyle.Bold, GraphicsUnit.Pixel))
        using (Font fa = new Font("Segoe UI", 0.03f * H, FontStyle.Bold, GraphicsUnit.Pixel))
        using (SolidBrush goldB = new SolidBrush(gold))
        using (SolidBrush nameB = new SolidBrush(Color.FromArgb(205, 210, 220)))
        using (SolidBrush arrowB = new SolidBrush(Color.FromArgb(150, 155, 165))) {
            float x = x0 + margin, iconY = top + 0.03f * H;
            float firstCx = 0, lastCx = 0;
            for (int i = 0; i < n; i++) {
                float cx = x + slot / 2;
                if (i == 0) firstCx = cx;
                lastCx = cx;
                Item(g, core[i], coreNames[i], cx, iconY, s, slot, H, fn, nameB, sf);
                x += slot;
                if (i < n - 1) {
                    g.DrawString("\u203A", fa, arrowB, new RectangleF(x, top + 0.04f * H, arrow, 0.045f * H), sf);
                    x += arrow;
                }
            }
            if (n > 0) g.DrawString("CORE BUILD", fl, goldB, new RectangleF((firstCx + lastCx) / 2 - slot, top + 0.006f * H, 2 * slot, 0.022f * H), sf);
            if (boot != null) {
                if (n > 0) {
                    using (Pen pen = new Pen(Color.FromArgb(80, 85, 95), Math.Max(1f, 0.0018f * H)))
                        g.DrawLine(pen, x + sep / 2, top + 0.012f * H, x + sep / 2, bot - 0.012f * H);
                    x += sep;
                }
                float bcx = x + slot / 2;
                Item(g, boot, bootName, bcx, iconY, s, slot, H, fn, nameB, sf);
                g.DrawString("BOOTS", fl, goldB, new RectangleF(bcx - slot / 2, top + 0.006f * H, slot, 0.022f * H), sf);
            }
        }
    }
    static void Item(Graphics g, Image icon, string name, float cx, float y, float s, float slot, float H, Font f, Brush b, StringFormat sf) {
        RectangleF r = new RectangleF(cx - s / 2, y, s, s);
        if (icon != null) g.DrawImage(icon, r);
        else using (SolidBrush gb = new SolidBrush(Color.FromArgb(60, 64, 72))) g.FillRectangle(gb, r);
        using (Pen pen = new Pen(Color.FromArgb(90, 80, 50), 2)) g.DrawRectangle(pen, r.X - 1, r.Y - 1, r.Width + 1, r.Height + 1);
        g.DrawString(name ?? "", f, b, new RectangleF(cx - slot / 2, y + s + 0.003f * H, slot, 0.02f * H), sf);
    }
    static GraphicsPath Rounded(RectangleF r, float rad) {
        GraphicsPath p = new GraphicsPath();
        float d = rad * 2;
        p.AddArc(r.X, r.Y, d, d, 180, 90);
        p.AddArc(r.Right - d, r.Y, d, d, 270, 90);
        p.AddArc(r.Right - d, r.Bottom - d, d, d, 0, 90);
        p.AddArc(r.X, r.Bottom - d, d, d, 90, 90);
        p.CloseFigure();
        return p;
    }
}

// Full-screen, per-pixel-alpha, click-through window that shows a bitmap.
public class CardOverlay : Form {
    [StructLayout(LayoutKind.Sequential)] struct PT { public int X, Y; }
    [StructLayout(LayoutKind.Sequential)] struct SZ { public int W, H; }
    [StructLayout(LayoutKind.Sequential, Pack = 1)] struct BLEND { public byte Op, Flags, Alpha, Format; }
    [DllImport("user32.dll")] static extern bool UpdateLayeredWindow(IntPtr h, IntPtr dst, ref PT pDst, ref SZ size, IntPtr src, ref PT pSrc, int key, ref BLEND b, int flags);
    [DllImport("user32.dll")] static extern IntPtr GetDC(IntPtr h);
    [DllImport("user32.dll")] static extern int ReleaseDC(IntPtr h, IntPtr dc);
    [DllImport("gdi32.dll")] static extern IntPtr CreateCompatibleDC(IntPtr dc);
    [DllImport("gdi32.dll")] static extern bool DeleteDC(IntPtr dc);
    [DllImport("gdi32.dll")] static extern IntPtr SelectObject(IntPtr dc, IntPtr o);
    [DllImport("gdi32.dll")] static extern bool DeleteObject(IntPtr o);

    public CardOverlay() {
        FormBorderStyle = FormBorderStyle.None;
        ShowInTaskbar = false;
        TopMost = true;
        StartPosition = FormStartPosition.Manual;
    }
    protected override bool ShowWithoutActivation { get { return true; } }
    protected override CreateParams CreateParams {
        get {
            CreateParams cp = base.CreateParams;
            cp.ExStyle |= 0x00080000 | 0x08000000 | 0x00000080 | 0x00000020 | 0x00000008; // LAYERED | NOACTIVATE | TOOLWINDOW | TRANSPARENT | TOPMOST
            return cp;
        }
    }
    public void ShowCards(Rectangle screen, float[] cx, int[] tier, string[] badge, string[] sub, bool[] best,
                          Image[] core, string[] coreNames, Image boot, string bootName) {
        using (Bitmap bmp = new Bitmap(screen.Width, screen.Height, PixelFormat.Format32bppArgb)) {
            using (Graphics g = Graphics.FromImage(bmp)) {
                g.Clear(Color.Transparent);
                float[] local = new float[cx.Length];
                for (int i = 0; i < cx.Length; i++) local[i] = cx[i] - screen.X;
                CardArt.Draw(g, screen.Height, local, tier, badge, sub, best);
                BuildArt.Draw(g, screen.Width, screen.Height, core, coreNames, boot, bootName);
            }
            Bounds = screen;
            IntPtr sdc = GetDC(IntPtr.Zero), mdc = CreateCompatibleDC(sdc);
            IntPtr hb = bmp.GetHbitmap(Color.FromArgb(0)), old = SelectObject(mdc, hb);
            try {
                PT dst; dst.X = screen.X; dst.Y = screen.Y;
                PT src; src.X = 0; src.Y = 0;
                SZ size; size.W = bmp.Width; size.H = bmp.Height;
                BLEND bl; bl.Op = 0; bl.Flags = 0; bl.Alpha = 255; bl.Format = 1; // AC_SRC_ALPHA
                UpdateLayeredWindow(Handle, sdc, ref dst, ref size, mdc, ref src, 0, ref bl, 2); // ULW_ALPHA
            } finally {
                SelectObject(mdc, old); DeleteObject(hb); DeleteDC(mdc); ReleaseDC(IntPtr.Zero, sdc);
            }
        }
        if (!Visible) Show();
        TopMost = true;
    }
}

'@

[MayhemNative]::SetProcessDPIAware() | Out-Null   # capture real pixels on scaled displays
[MayhemNative]::TrustLocalGame()
[Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12

# ------------------------------------------------------------------ Windows OCR (WinRT)
Add-Type -AssemblyName System.Runtime.WindowsRuntime
$null = [Windows.Storage.StorageFile, Windows.Storage, ContentType = WindowsRuntime]
$null = [Windows.Storage.Streams.RandomAccessStream, Windows.Storage.Streams, ContentType = WindowsRuntime]
$null = [Windows.Graphics.Imaging.BitmapDecoder, Windows.Foundation, ContentType = WindowsRuntime]
$null = [Windows.Graphics.Imaging.SoftwareBitmap, Windows.Foundation, ContentType = WindowsRuntime]
$null = [Windows.Media.Ocr.OcrEngine, Windows.Foundation, ContentType = WindowsRuntime]
$null = [Windows.Media.Ocr.OcrResult, Windows.Foundation, ContentType = WindowsRuntime]
$null = [Windows.Globalization.Language, Windows.Foundation, ContentType = WindowsRuntime]

$AsTaskGeneric = [System.WindowsRuntimeSystemExtensions].GetMethods() | Where-Object {
    $_.Name -eq 'AsTask' -and $_.GetParameters().Count -eq 1 -and
    $_.GetParameters()[0].ParameterType.Name -eq 'IAsyncOperation`1'
} | Select-Object -First 1

function Wait-WinRT($operation, [Type]$resultType) {
    $task = $AsTaskGeneric.MakeGenericMethod($resultType).Invoke($null, @($operation))
    $null = $task.Wait(-1)
    $task.Result
}

$script:Ocr = $null
function Get-OcrEngine {
    if (-not $script:Ocr) {
        $en = New-Object Windows.Globalization.Language 'en-US'
        if ([Windows.Media.Ocr.OcrEngine]::IsLanguageSupported($en)) {
            $script:Ocr = [Windows.Media.Ocr.OcrEngine]::TryCreateFromLanguage($en)
        }
        if (-not $script:Ocr) { $script:Ocr = [Windows.Media.Ocr.OcrEngine]::TryCreateFromUserProfileLanguages() }
        if (-not $script:Ocr) {
            throw 'Windows OCR is not available. Add English under Settings > Time & language > Language & region.'
        }
    }
    $script:Ocr
}

# Returns OCR lines: text plus centre position in the captured bitmap's pixels.
function Invoke-Ocr([System.Drawing.Bitmap]$bmp) {
    $max   = [Windows.Media.Ocr.OcrEngine]::MaxImageDimension
    $scale = [Math]::Min(2.0, $max / [double][Math]::Max($bmp.Width, $bmp.Height))   # upscale small text
    $w = [int]($bmp.Width * $scale); $h = [int]($bmp.Height * $scale)
    $big = New-Object System.Drawing.Bitmap $w, $h
    $g = [System.Drawing.Graphics]::FromImage($big)
    $g.InterpolationMode = [System.Drawing.Drawing2D.InterpolationMode]::HighQualityBicubic
    $g.DrawImage($bmp, 0, 0, $w, $h); $g.Dispose()
    $path = Join-Path $env:TEMP 'mayhem-ocr.png'
    $big.Save($path, [System.Drawing.Imaging.ImageFormat]::Png); $big.Dispose()

    $file   = Wait-WinRT ([Windows.Storage.StorageFile]::GetFileFromPathAsync($path)) ([Windows.Storage.StorageFile])
    $stream = Wait-WinRT ($file.OpenAsync([Windows.Storage.FileAccessMode]::Read)) ([Windows.Storage.Streams.IRandomAccessStream])
    try {
        $decoder = Wait-WinRT ([Windows.Graphics.Imaging.BitmapDecoder]::CreateAsync($stream)) ([Windows.Graphics.Imaging.BitmapDecoder])
        $soft    = Wait-WinRT ($decoder.GetSoftwareBitmapAsync()) ([Windows.Graphics.Imaging.SoftwareBitmap])
        $result  = Wait-WinRT ((Get-OcrEngine).RecognizeAsync($soft)) ([Windows.Media.Ocr.OcrResult])
    } finally { $stream.Dispose() }

    foreach ($line in $result.Lines) {
        $words = @($line.Words)
        if (-not $words.Count) { continue }
        $x1 = ($words | ForEach-Object { $_.BoundingRect.X } | Measure-Object -Minimum).Minimum
        $x2 = ($words | ForEach-Object { $_.BoundingRect.X + $_.BoundingRect.Width } | Measure-Object -Maximum).Maximum
        $y1 = ($words | ForEach-Object { $_.BoundingRect.Y } | Measure-Object -Minimum).Minimum
        $y2 = ($words | ForEach-Object { $_.BoundingRect.Y + $_.BoundingRect.Height } | Measure-Object -Maximum).Maximum
        [pscustomobject]@{
            Text = $line.Text
            X    = (($x1 + $x2) / 2) / $scale
            Y    = (($y1 + $y2) / 2) / $scale
            H    = ($y2 - $y1) / $scale
        }
    }
}

# ------------------------------------------------------------------ capture
function Get-RegionRect {
    $b = [System.Windows.Forms.Screen]::PrimaryScreen.Bounds
    New-Object System.Drawing.Rectangle ([int]($b.X + $b.Width * $Region.X)), ([int]($b.Y + $b.Height * $Region.Y)),
        ([int]($b.Width * $Region.W)), ([int]($b.Height * $Region.H))
}

function Get-Capture {
    $r = Get-RegionRect
    $bmp = New-Object System.Drawing.Bitmap $r.Width, $r.Height
    $g = [System.Drawing.Graphics]::FromImage($bmp)
    $g.CopyFromScreen($r.X, $r.Y, 0, 0, $bmp.Size)
    $g.Dispose()
    $script:CapLeft = $r.X
    $bmp
}

function Get-CaptureFromFile([string]$path) {
    $full = [System.Drawing.Image]::FromFile((Resolve-Path $path).Path)
    $r = New-Object System.Drawing.Rectangle ([int]($full.Width * $Region.X)), ([int]($full.Height * $Region.Y)),
        ([int]($full.Width * $Region.W)), ([int]($full.Height * $Region.H))
    $bmp = New-Object System.Drawing.Bitmap $r.Width, $r.Height
    $g = [System.Drawing.Graphics]::FromImage($bmp)
    $g.DrawImage($full, (New-Object System.Drawing.Rectangle 0, 0, $r.Width, $r.Height), $r, [System.Drawing.GraphicsUnit]::Pixel)
    $g.Dispose(); $full.Dispose()
    $script:CapLeft = $r.X
    $bmp
}

# ------------------------------------------------------------------ game + data
# Returns @{ Slug; Level } from the running game, or $null outside a game.
# The player list (for the champion) is only fetched when $knownSlug is empty.
function Get-GameState([string]$knownSlug) {
    try {
        $me = Invoke-RestMethod -Uri 'https://127.0.0.1:2999/liveclientdata/activeplayer' -TimeoutSec 2
        if (-not $me -or -not $me.level) { return $null }
        $slug = $knownSlug
        if (-not $slug) {
            $list = Invoke-RestMethod -Uri 'https://127.0.0.1:2999/liveclientdata/playerlist' -TimeoutSec 2
            $p = $list | Where-Object { $_.riotId -and $_.riotId -eq $me.riotId } | Select-Object -First 1
            if (-not $p) { $p = $list | Where-Object { $_.summonerName -and $_.summonerName -eq $me.summonerName } | Select-Object -First 1 }
            if (-not $p) { return $null }
            # rawChampionName looks like "game_character_displayname_MonkeyKing" -> Data Dragon id
            $slug = ($p.rawChampionName -split '_')[-1].ToLower()
        }
        @{ Slug = $slug; Level = [int]$me.level }
    } catch { return $null }
}

function Get-GameChampion { $g = Get-GameState ''; if ($g) { $g.Slug } }

$script:ChampCache = @{}
function Get-ChampionData([string]$slug) {
    if (-not $script:ChampCache.ContainsKey($slug)) {
        $d = Invoke-RestMethod -Uri "$DataUrl/champ/$slug.json" -TimeoutSec 10
        # Same view as the site: rated augments only, op.gg rank counted within each rarity.
        $rated = @($d.augments | Where-Object { $_.tier } | Sort-Object rank)
        $seen = @{}
        foreach ($a in $rated) {
            $r = if ($a.rarity) { $a.rarity } else { '?' }
            $seen[$r] = 1 + [int]$seen[$r]
            $a | Add-Member -NotePropertyName rrank -NotePropertyValue $seen[$r] -Force
            $a | Add-Member -NotePropertyName norm -NotePropertyValue (Get-Norm $a.name) -Force
        }
        $d | Add-Member -NotePropertyName rated -NotePropertyValue $rated -Force
        # Unrated augments still count for recognising an offer on screen.
        $d | Add-Member -NotePropertyName all -NotePropertyValue @($d.augments | ForEach-Object {
            if (-not $_.norm) { $_ | Add-Member -NotePropertyName norm -NotePropertyValue (Get-Norm $_.name) -Force }; $_ }) -Force
        $script:ChampCache[$slug] = $d
    }
    $script:ChampCache[$slug]
}

function Get-Norm([string]$s) { ($s.ToLowerInvariant() -replace '[^a-z0-9]', '') }

function Get-MatchScore([string]$t, [string]$n) {
    if (-not $t -or -not $n) { return 0 }
    if ($t -eq $n) { return 1.0 }
    # OCR noise around the title, e.g. a stray symbol read as a letter
    if ($n.Length -ge 6 -and $t.Length -le $n.Length + 4 -and $t.Contains($n)) { return 0.93 }
    $len = [Math]::Max($t.Length, $n.Length)
    if ($len -lt 6) { return 0 }   # short names (Deft, RISE, DOOM) must read exactly
    1.0 - ([MayhemNative]::Lev($t, $n) / [double]$len)
}

# Picks up to four offers (one per card, left to right) from OCR lines.
function Find-Offers($lines, $champ, [int]$width) {
    $lines = @($lines)
    $cands = New-Object System.Collections.ArrayList
    for ($i = 0; $i -lt $lines.Count; $i++) {
        $texts = @(@{ T = (Get-Norm $lines[$i].Text); X = $lines[$i].X })
        if ($i + 1 -lt $lines.Count) {   # long names can wrap onto a second line
            $a = $lines[$i]; $b = $lines[$i + 1]
            if ([Math]::Abs($a.X - $b.X) -lt $width * 0.08 -and [Math]::Abs($a.Y - $b.Y) -lt 2.5 * [Math]::Max($a.H, $b.H)) {
                $texts += @{ T = (Get-Norm ($a.Text + $b.Text)); X = ($a.X + $b.X) / 2 }
            }
        }
        foreach ($t in $texts) {
            if ($t.T.Length -lt 3) { continue }
            $best = $null; $bestScore = 0
            foreach ($aug in $champ.all) {
                $s = Get-MatchScore $t.T $aug.norm
                if ($s -gt $bestScore) { $bestScore = $s; $best = $aug }
            }
            if ($best -and $bestScore -ge $MinScore) {
                [void]$cands.Add([pscustomobject]@{ Aug = $best; Score = $bestScore; X = $t.X })
            }
        }
    }
    $picked = @()
    foreach ($c in ($cands | Sort-Object Score -Descending)) {
        if ($picked.Count -ge 4) { break }
        if ($picked | Where-Object { $_.Aug.name -eq $c.Aug.name -or [Math]::Abs($_.X - $c.X) -lt $width * 0.12 }) { continue }
        $picked += $c
    }
    @($picked | Sort-Object X)
}

function Get-Verdict($offers, $champ) {
    # Attach tier / op.gg rank from the rated list; best = lowest tier, then op.gg rank.
    $rows = foreach ($o in $offers) {
        $r = $champ.rated | Where-Object { $_.name -eq $o.Aug.name } | Select-Object -First 1
        [pscustomobject]@{
            Name   = $o.Aug.name
            Rarity = $o.Aug.rarity
            Tier   = if ($r) { [int]$r.tier } else { $null }
            RRank  = if ($r) { [int]$r.rrank } else { $null }
            Rank   = [int]$o.Aug.rank
            Best   = $false
            CX     = [float]($script:CapLeft + $o.X)   # card centre on screen (titles are centred)
        }
    }
    $rows = @($rows)
    $best = $rows | Where-Object { $_.Tier } | Sort-Object Tier, Rank | Select-Object -First 1
    if ($best) { $best.Best = $true }
    $rows
}

# Item icons from Riot Data Dragon, cached for the session.
$script:Icons = @{}; $script:DDragon = $null
function Get-ItemIcon($id) {
    $key = [string]$id
    if (-not $script:Icons.ContainsKey($key)) {
        $img = $null
        try {
            if (-not $script:DDragon) { $script:DDragon = (Invoke-RestMethod -Uri "$DataUrl/meta.json" -TimeoutSec 10).ddragon }
            $bytes = (New-Object Net.WebClient).DownloadData("https://ddragon.leagueoflegends.com/cdn/$($script:DDragon)/img/item/$key.png")
            $ms = New-Object IO.MemoryStream (, $bytes)
            $tmp = [System.Drawing.Image]::FromStream($ms)
            $img = New-Object System.Drawing.Bitmap $tmp   # copy, so the stream can close
            $tmp.Dispose(); $ms.Dispose()
        } catch { }
        $script:Icons[$key] = $img   # $null on failure: drawn as a grey square
    }
    $script:Icons[$key]
}

# Core build + best boots for the build strip (same as the champion page).
function Get-BuildArgs($champ) {
    $core = @(); if ($champ.core -and @($champ.core).Count) { $core = @(@($champ.core)[0]) }
    $boot = if ($champ.boots -and @($champ.boots).Count) { @($champ.boots)[0] } else { $null }
    @{
        Core      = [System.Drawing.Image[]]@($core | ForEach-Object { Get-ItemIcon $_.id })
        CoreNames = [string[]]@($core | ForEach-Object { $_.name })
        Boot      = if ($boot) { Get-ItemIcon $boot.id } else { $null }
        BootName  = if ($boot) { [string]$boot.name } else { '' }
    }
}

# Arrays for CardArt / CardOverlay from verdict rows.
$TierWord = @{ 1 = 'BEST'; 2 = 'STRONG'; 3 = 'OKAY'; 4 = 'WEAK'; 5 = 'AVOID' }
function Get-CardArgs($rows) {
    $rows = @($rows)
    $star = [string][char]0x2605
    @{
        CX    = [float[]]@($rows | ForEach-Object { $_.CX })
        Tier  = [int[]]@($rows | ForEach-Object { if ($_.Tier) { $_.Tier } else { 0 } })
        Badge = [string[]]@($rows | ForEach-Object {
                    if (-not $_.Tier) { 'NOT RATED' }
                    elseif ($_.Best) { "$star T$($_.Tier) $($TierWord[$_.Tier])" }
                    else { "T$($_.Tier) $($TierWord[$_.Tier])" } })
        Sub   = [string[]]@($rows | ForEach-Object { if ($_.Tier) { "op.gg #$($_.RRank) $($_.Rarity)" } else { 'no tier data' } })
        Best  = [bool[]]@($rows | ForEach-Object { [bool]$_.Best })
    }
}

# ------------------------------------------------------------------ test modes
if ($Calibrate -or $Image) {
    $bmp = if ($Image) { Get-CaptureFromFile $Image } else { Get-Capture }
    if ($Calibrate) {
        $out = Join-Path ([Environment]::GetFolderPath('Desktop')) 'mayhem-capture.png'
        $bmp.Save($out, [System.Drawing.Imaging.ImageFormat]::Png)
        Write-Host "Saved capture area to $out"
    }
    $lines = @(Invoke-Ocr $bmp)
    Write-Host "`nOCR read $($lines.Count) lines:"
    $lines | ForEach-Object { Write-Host ("  [x={0,5:N0}] {1}" -f $_.X, $_.Text) }
    $slug = if ($Champion) { $Champion.ToLower() } else { Get-GameChampion }
    if ($slug) {
        $champ = Get-ChampionData $slug
        $rows = Get-Verdict (Find-Offers $lines $champ $bmp.Width) $champ
        Write-Host "`nMatched offers for $($champ.name):"
        if (-not $rows.Count) { Write-Host '  none' }
        foreach ($r in $rows) {
            $t = if ($r.Tier) { "T$($r.Tier)  op.gg #$($r.RRank)" } else { 'unrated' }
            Write-Host ("  {0}{1,-28} {2}  ({3})" -f ($(if ($r.Best) { '* ' } else { '  ' })), $r.Name, $t, $r.Rarity)
        }
        if ($Image -and $rows.Count) {
            # Preview: the frames drawn onto your screenshot, saved next to it.
            $full = New-Object System.Drawing.Bitmap ((Resolve-Path $Image).Path)
            $g = [System.Drawing.Graphics]::FromImage($full)
            $a = Get-CardArgs $rows
            [CardArt]::Draw($g, [float]$full.Height, $a.CX, $a.Tier, $a.Badge, $a.Sub, $a.Best)
            $b = Get-BuildArgs $champ
            [BuildArt]::Draw($g, [float]$full.Width, [float]$full.Height, $b.Core, $b.CoreNames, $b.Boot, $b.BootName)
            $g.Dispose()
            $prev = [IO.Path]::ChangeExtension((Resolve-Path $Image).Path, $null).TrimEnd('.') + '-overlay.png'
            $full.Save($prev, [System.Drawing.Imaging.ImageFormat]::Png); $full.Dispose()
            Write-Host "`nSaved preview to $prev"
            Start-Process $prev
        }
    } else {
        Write-Host "`nNo champion: not in a game and no -Champion given, so no matching was done."
    }
    if ($Calibrate) { Start-Process $out }
    return
}

# ------------------------------------------------------------------ overlay UI
$TierColor = @{
    1 = [System.Drawing.Color]::FromArgb(226, 184, 74); 2 = [System.Drawing.Color]::FromArgb(76, 195, 138)
    3 = [System.Drawing.Color]::FromArgb(79, 156, 245); 4 = [System.Drawing.Color]::FromArgb(139, 147, 161)
    5 = [System.Drawing.Color]::FromArgb(229, 83, 75)
}
$TierName = @{ 1 = 'Best'; 2 = 'Strong'; 3 = 'Okay'; 4 = 'Weak'; 5 = 'Avoid' }
$Muted = [System.Drawing.Color]::FromArgb(139, 147, 161)
$TextColor = [System.Drawing.Color]::FromArgb(230, 232, 235)
$FontN = New-Object System.Drawing.Font 'Segoe UI', 11
$FontB = New-Object System.Drawing.Font 'Segoe UI', 11, ([System.Drawing.FontStyle]::Bold)
$FontS = New-Object System.Drawing.Font 'Segoe UI', 9
$Star  = [string][char]0x2605
$Dot   = [string][char]0x00B7   # kept out of the source: PowerShell 5.1 misreads non-ASCII in BOM-less files

$cards = New-Object CardOverlay
function Show-Cards($rows, $champ) {
    $a = Get-CardArgs $rows
    $b = Get-BuildArgs $champ
    $cards.ShowCards([System.Windows.Forms.Screen]::PrimaryScreen.Bounds, $a.CX, $a.Tier, $a.Badge, $a.Sub, $a.Best,
        $b.Core, $b.CoreNames, $b.Boot, $b.BootName)
}
function Hide-All { $cards.Hide(); $form.Hide() }

$vk = [uint32][System.Windows.Forms.Keys]$HotkeyName
$form = New-Object OverlayForm $vk
$panel = New-Object System.Windows.Forms.FlowLayoutPanel
$panel.FlowDirection = 'TopDown'; $panel.AutoSize = $true; $panel.AutoSizeMode = 'GrowAndShrink'
$panel.WrapContents = $false; $panel.BackColor = $form.BackColor
$form.Controls.Add($panel)

function New-Label([string]$text, $font, $color, $back = $null) {
    $l = New-Object System.Windows.Forms.Label
    $l.Text = $text; $l.Font = $font; $l.ForeColor = $color; $l.AutoSize = $true
    $l.UseMnemonic = $false   # show "&" literally
    $l.Margin = New-Object System.Windows.Forms.Padding 0, 2, 8, 2
    if ($back) { $l.BackColor = $back; $l.Padding = New-Object System.Windows.Forms.Padding 3, 0, 3, 0 }
    $l
}

function New-Row {
    $row = New-Object System.Windows.Forms.FlowLayoutPanel
    $row.FlowDirection = 'LeftToRight'; $row.AutoSize = $true; $row.WrapContents = $false
    $row.Margin = New-Object System.Windows.Forms.Padding 0, 2, 0, 2
    $row.BackColor = $form.BackColor
    $row
}

$hideTimer = New-Object System.Windows.Forms.Timer
$hideTimer.Interval = $ShowSeconds * 1000
$hideTimer.add_Tick({ $hideTimer.Stop(); $form.Hide() })

function Show-Panel([string]$title, $rows, [string]$note, [bool]$autoHide = $true) {
    $panel.SuspendLayout()
    $panel.Controls.Clear()
    $panel.Controls.Add((New-Label $title $FontS $Muted))
    foreach ($r in @($rows)) {
        $row = New-Row
        if ($r.Tier) {
            $fg = if ($r.Tier -eq 1) { [System.Drawing.Color]::FromArgb(26, 18, 0) } else { [System.Drawing.Color]::White }
            $row.Controls.Add((New-Label "T$($r.Tier)" $FontB $fg $TierColor[$r.Tier]))
        } else {
            $row.Controls.Add((New-Label '--' $FontB $Muted))
        }
        $name = if ($r.Best) { "$Star $($r.Name)" } else { $r.Name }
        $row.Controls.Add((New-Label $name ($(if ($r.Best) { $FontB } else { $FontN })) ($(if ($r.Best) { $TierColor[1] } else { $TextColor }))))
        $info = if ($r.Tier) { "$($TierName[$r.Tier]) $Dot op.gg #$($r.RRank) $Dot $($r.Rarity)" } else { 'unrated for this champion' }
        $row.Controls.Add((New-Label $info $FontS $Muted))
        $panel.Controls.Add($row)
    }
    if ($note) { $panel.Controls.Add((New-Label $note $FontS $Muted)) }
    $panel.ResumeLayout()
    $form.PerformLayout()
    $scr = [System.Windows.Forms.Screen]::PrimaryScreen.Bounds
    $form.Location = New-Object System.Drawing.Point ([int]($scr.X + ($scr.Width - $form.Width) / 2)), ([int]($scr.Y + $scr.Height * 0.04))
    if (-not $form.Visible) { $form.Show() }
    $form.Location = New-Object System.Drawing.Point ([int]($scr.X + ($scr.Width - $form.Width) / 2)), ([int]($scr.Y + $scr.Height * 0.04))
    $form.TopMost = $true
    $hideTimer.Stop(); if ($autoHide) { $hideTimer.Start() }
}

function Get-Offers($slug) {
    $champ = Get-ChampionData $slug
    $bmp = Get-Capture
    try {
        $lines = Invoke-Ocr $bmp
        $rows = @(Get-Verdict (Find-Offers $lines $champ $bmp.Width) $champ)
    } finally { $bmp.Dispose() }
    @{ Champ = $champ; Rows = $rows; Title = "$($champ.name) $Dot Mayhem tier $($champ.tier) $Dot patch $($champ.patch)" }
}

# F8: one scan, always answers.
function Invoke-Scan {
    try {
        $slug = if ($Champion) { $Champion.ToLower() } else { Get-GameChampion }
        if (-not $slug) {
            Show-Panel 'Mayhem overlay' @() 'Not in a game. (Start with -Champion jinx to test outside a game.)'
            return
        }
        $r = Get-Offers $slug
        if (-not $r.Rows.Count) {
            Show-Panel $r.Title @() "Couldn't read the offers. Open the augment screen, then press $HotkeyName."
        } else {
            Show-Cards $r.Rows $r.Champ
            if ($r.Rows.Count -lt 3) { Show-Panel $r.Title @() "Missing an offer? Press $HotkeyName again to rescan." }
            # Let the automatic loop clear the frames once you've picked.
            $script:Shown = ($r.Rows | ForEach-Object { $_.Name }) -join '|'
            $script:Until = (Get-Date).AddSeconds($WindowSec); $script:Misses = 0
        }
    } catch {
        Show-Panel 'Mayhem overlay' @() "Error: $($_.Exception.Message)"
    }
}

# Automatic: reads the screen only around augment levels.
$script:Slug = $null; $script:Level = 0; $script:Until = [datetime]::MinValue
$script:Shown = ''; $script:Misses = 0; $script:Busy = $false
function Invoke-AutoScan {
    if ($script:Busy) { return }
    $script:Busy = $true
    try {
        $now = Get-Date
        if ($Champion) {
            # Test mode without a game: always looking.
            $script:Slug = $Champion.ToLower(); $script:Until = $now.AddSeconds(5)
        } else {
            $g = Get-GameState $script:Slug
            if (-not $g) {
                $scanTimer.Interval = $IdleMs
                if ($script:Shown) { Hide-All; $script:Shown = '' }
                $script:Slug = $null; $script:Level = 0; $script:Until = [datetime]::MinValue
                return
            }
            if (-not $script:Slug) {
                # First sight of this game (or started mid-game): look once in case an offer is waiting.
                $script:Until = $now.AddSeconds($WindowSec)
            } elseif ($g.Level -gt $script:Level -and
                      ($AugmentLevels | Where-Object { $_ -gt $script:Level -and $_ -le $g.Level })) {
                $script:Until = $now.AddSeconds($WindowSec)
            }
            $script:Slug = $g.Slug; $script:Level = $g.Level
        }

        if ($now -ge $script:Until -and -not $script:Shown) { $scanTimer.Interval = $LevelMs; return }
        $scanTimer.Interval = $ScanMs

        $r = Get-Offers $script:Slug
        if ($r.Rows.Count -ge 2) {   # two matches = the offer screen, not stray text
            $script:Misses = 0
            $script:Until = $now.AddSeconds($WindowSec)   # offer still open (you can pick later)
            $key = ($r.Rows | ForEach-Object { $_.Name }) -join '|'
            if ($key -ne $script:Shown) {
                Show-Cards $r.Rows $r.Champ
                $script:Shown = $key
            }
        } elseif ($script:Shown) {
            # Picked. Hide after two empty reads in a row so one bad read doesn't flicker,
            # then stop reading the screen until the next augment level.
            $script:Misses++
            if ($script:Misses -ge 2) {
                Hide-All; $script:Shown = ''; $script:Misses = 0
                if (-not $Champion) { $script:Until = $now }
            }
        }
    } catch {
        # Transient (game loading, network blip): try again next tick.
    } finally { $script:Busy = $false }
}

$form.add_HotkeyPressed({ Invoke-Scan })

$scanTimer = New-Object System.Windows.Forms.Timer
$scanTimer.Interval = $IdleMs
$scanTimer.add_Tick({ Invoke-AutoScan })
$scanTimer.Start()
$null = $form.Handle   # create the window (hidden) so the hotkey registers

# Tray icon: the only way the app is visible while idle.
$tray = New-Object System.Windows.Forms.NotifyIcon
$tray.Icon = [System.Drawing.SystemIcons]::Information
$tray.Text = "Mayhem overlay ($HotkeyName)"
$menu = New-Object System.Windows.Forms.ContextMenuStrip
$null = $menu.Items.Add("Scan now ($HotkeyName)", $null, { Invoke-Scan })
$null = $menu.Items.Add('Exit', $null, { $scanTimer.Stop(); $tray.Visible = $false; [System.Windows.Forms.Application]::Exit() })
$tray.ContextMenuStrip = $menu
$tray.Visible = $true

if ($form.HotkeyOk) {
    $tray.ShowBalloonTip(4000, 'Mayhem overlay running', "Augment ratings pop up automatically in game. $HotkeyName forces a scan. Exit from this tray icon.", 'Info')
} else {
    $tray.ShowBalloonTip(6000, 'Mayhem overlay running', "Automatic scanning is on, but $HotkeyName is taken by another app. Change `$HotkeyName at the top of the script.", 'Warning')
}

try {
    [System.Windows.Forms.Application]::Run()
} finally {
    $tray.Visible = $false; $tray.Dispose(); $cards.Dispose(); $form.Dispose()
}
