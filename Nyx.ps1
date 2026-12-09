# =====================================================================
#  NYX — petit compagnon en haut de l'écran (style Dynamic Island)
#  Musique en cours · minuteurs · rappels. Pas de voix, il ne touche
#  pas à ton PC : il lit seulement la musique en cours (contrôles
#  multimédia de Windows) et range ses rappels dans ce dossier.
#  Personnalisation : theme.txt
# =====================================================================
$ErrorActionPreference = 'Stop'
$dir = $PSScriptRoot
# Les données de l'utilisateur vivent dans %APPDATA%\Nyx : partagées par toutes les copies de Nyx
# (dossier de dev, version installée, debug) et jamais écrasées par une mise à jour.
$dataDir = Join-Path $env:APPDATA 'Nyx'
if (-not (Test-Path $dataDir)) { New-Item -ItemType Directory -Path $dataDir -Force | Out-Null }
foreach ($f in 'theme.txt', 'reminders.json', 'notes.json', 'events.json', 'memory.json', 'courses.json', 'alarm.wav') {
    $src = Join-Path $dir $f; $dst = Join-Path $dataDir $f
    if ((Test-Path $src) -and -not (Test-Path $dst)) { try { Copy-Item $src $dst } catch {} }
}
$logFile = Join-Path $dataDir 'nyx.log'
function Log($m) { try { Add-Content -Path $logFile -Value ("[{0}] {1}" -f (Get-Date -Format 'dd/MM HH:mm:ss'), $m) -Encoding UTF8 } catch {} }

if ([Threading.Thread]::CurrentThread.ApartmentState -ne 'STA') {
    Start-Process powershell.exe -ArgumentList '-NoProfile', '-ExecutionPolicy', 'Bypass', '-STA', '-WindowStyle', 'Hidden', '-File', "`"$PSCommandPath`"" -WindowStyle Hidden
    exit
}

try {
    Get-CimInstance Win32_Process -Filter "Name='powershell.exe'" | Where-Object { $_.ProcessId -ne $PID -and $_.CommandLine -like '*Nyx.ps1*' } | ForEach-Object { Stop-Process -Id $_.ProcessId -Force }
} catch {}
Start-Sleep -Milliseconds 300
$mutex = New-Object System.Threading.Mutex($false, 'Local\NyxAssistant2')
if (-not $mutex.WaitOne(0)) { exit }

try {
Add-Type -AssemblyName PresentationFramework, PresentationCore, WindowsBase, System.Windows.Forms, System.Drawing
Add-Type -AssemblyName System.Runtime.WindowsRuntime
Add-Type @"
using System; using System.Runtime.InteropServices;
public static class NyxWin {
  [DllImport("user32.dll")] public static extern bool SetWindowPos(IntPtr h, IntPtr after, int x, int y, int cx, int cy, uint flags);
  [DllImport("user32.dll")] public static extern int GetWindowLong(IntPtr h, int i);
  [DllImport("user32.dll")] public static extern int SetWindowLong(IntPtr h, int i, int v);
  [DllImport("user32.dll")] public static extern bool RegisterHotKey(IntPtr h, int id, uint mods, uint vk);
  [DllImport("user32.dll")] public static extern bool SetForegroundWindow(IntPtr h);
  [DllImport("user32.dll")] public static extern bool DestroyIcon(IntPtr h);
  public static void Top(IntPtr h) { SetWindowPos(h, new IntPtr(-1), 0, 0, 0, 0, 0x0001 | 0x0002 | 0x0010); }
  [StructLayout(LayoutKind.Sequential)] struct AccentPolicy { public int AccentState; public int AccentFlags; public uint GradientColor; public int AnimationId; }
  [StructLayout(LayoutKind.Sequential)] struct WCAData { public int Attribute; public IntPtr Data; public int SizeOfData; }
  [DllImport("user32.dll")] static extern int SetWindowCompositionAttribute(IntPtr h, ref WCAData d);
  [DllImport("gdi32.dll")] static extern IntPtr CreateRoundRectRgn(int x1, int y1, int x2, int y2, int w, int h);
  [DllImport("user32.dll")] static extern int SetWindowRgn(IntPtr h, IntPtr rgn, bool redraw);
  public static bool Blur(IntPtr h, int state, uint tint) {
    var a = new AccentPolicy { AccentState = state, AccentFlags = 2, GradientColor = tint };
    int sz = Marshal.SizeOf(a); IntPtr p = Marshal.AllocHGlobal(sz); Marshal.StructureToPtr(a, p, false);
    var d = new WCAData { Attribute = 19, Data = p, SizeOfData = sz };
    int r = SetWindowCompositionAttribute(h, ref d); Marshal.FreeHGlobal(p); return r != 0;
  }
  [DllImport("user32.dll")] public static extern bool SetWindowDisplayAffinity(IntPtr h, uint a);
  [DllImport("gdi32.dll")] public static extern bool DeleteObject(IntPtr o);
  [DllImport("user32.dll")] static extern IntPtr GetDC(IntPtr h);
  [DllImport("user32.dll")] static extern int ReleaseDC(IntPtr h, IntPtr dc);
  [DllImport("gdi32.dll")] static extern IntPtr CreateCompatibleDC(IntPtr dc);
  [DllImport("gdi32.dll")] static extern IntPtr CreateCompatibleBitmap(IntPtr dc, int w, int h);
  [DllImport("gdi32.dll")] static extern IntPtr SelectObject(IntPtr dc, IntPtr o);
  [DllImport("gdi32.dll")] static extern bool DeleteDC(IntPtr dc);
  [DllImport("gdi32.dll")] static extern int SetStretchBltMode(IntPtr dc, int m);
  [DllImport("gdi32.dll")] static extern bool StretchBlt(IntPtr d, int x, int y, int w, int h, IntPtr s, int sx, int sy, int sw, int sh, int op);
  // Capture une zone de l'écran directement en petit (= flou rapide)
  public static IntPtr CaptureSmall(int x, int y, int w, int h, int sw, int sh) {
    IntPtr scr = GetDC(IntPtr.Zero); IntPtr mem = CreateCompatibleDC(scr);
    IntPtr bmp = CreateCompatibleBitmap(scr, sw, sh); IntPtr old = SelectObject(mem, bmp);
    SetStretchBltMode(mem, 4);
    StretchBlt(mem, 0, 0, sw, sh, scr, x, y, w, h, 0x00CC0020);
    SelectObject(mem, old); DeleteDC(mem); ReleaseDC(IntPtr.Zero, scr);
    return bmp;
  }
  public static void Region(IntPtr h, int x1, int y1, int x2, int y2, int d) { SetWindowRgn(h, CreateRoundRectRgn(x1, y1, x2, y2, d, d), true); }
}
public class NyxHotkey : System.Windows.Forms.NativeWindow {
  [DllImport("user32.dll")] static extern bool RegisterHotKey(IntPtr h, int id, uint mods, uint vk);
  public event EventHandler Pressed;
  public NyxHotkey() { CreateHandle(new System.Windows.Forms.CreateParams()); }
  public bool Register(uint mods, uint vk) { return RegisterHotKey(Handle, 1, mods | 0x4000, vk); }
  protected override void WndProc(ref System.Windows.Forms.Message m) {
    if (m.Msg == 0x0312 && Pressed != null) Pressed(this, EventArgs.Empty);
    base.WndProc(ref m);
  }
}
public class NyxClip : System.Windows.Forms.NativeWindow {
  [DllImport("user32.dll")] static extern bool AddClipboardFormatListener(IntPtr h);
  public event EventHandler Changed;
  public NyxClip() { CreateHandle(new System.Windows.Forms.CreateParams()); AddClipboardFormatListener(Handle); }
  protected override void WndProc(ref System.Windows.Forms.Message m) {
    if (m.Msg == 0x031D && Changed != null) Changed(this, EventArgs.Empty);
    base.WndProc(ref m);
  }
}
public static class NyxFull {
  [StructLayout(LayoutKind.Sequential)] struct RECT { public int L, T, R, B; }
  [StructLayout(LayoutKind.Sequential)] struct MONITORINFO { public int cbSize; public RECT rcMonitor; public RECT rcWork; public uint dwFlags; }
  [DllImport("user32.dll")] static extern IntPtr GetForegroundWindow();
  [DllImport("user32.dll")] static extern IntPtr GetShellWindow();
  [DllImport("user32.dll")] static extern IntPtr GetDesktopWindow();
  [DllImport("user32.dll")] static extern bool GetWindowRect(IntPtr h, out RECT r);
  [DllImport("user32.dll")] static extern IntPtr MonitorFromWindow(IntPtr h, uint f);
  [DllImport("user32.dll")] static extern bool GetMonitorInfo(IntPtr m, ref MONITORINFO mi);
  [DllImport("user32.dll", CharSet = CharSet.Unicode)] static extern int GetClassName(IntPtr h, System.Text.StringBuilder s, int n);
  // Vrai si la fenêtre active couvre tout l'écran (jeu, vidéo plein écran). Ne lit ni le titre ni le contenu.
  public static bool IsFullscreen(IntPtr self) {
    IntPtr h = GetForegroundWindow();
    if (h == IntPtr.Zero || h == self || h == GetShellWindow() || h == GetDesktopWindow()) return false;
    System.Text.StringBuilder sb = new System.Text.StringBuilder(64); GetClassName(h, sb, 64);
    string c = sb.ToString(); if (c == "WorkerW" || c == "Progman" || c == "Shell_TrayWnd") return false;
    RECT r; if (!GetWindowRect(h, out r)) return false;
    MONITORINFO mi = new MONITORINFO(); mi.cbSize = Marshal.SizeOf(typeof(MONITORINFO));
    if (!GetMonitorInfo(MonitorFromWindow(h, 2), ref mi)) return false;
    return r.L <= mi.rcMonitor.L && r.T <= mi.rcMonitor.T && r.R >= mi.rcMonitor.R && r.B >= mi.rcMonitor.B;
  }
}
public static class NyxTTT {
  static int[][] L = { new int[]{0,1,2}, new int[]{3,4,5}, new int[]{6,7,8}, new int[]{0,3,6}, new int[]{1,4,7}, new int[]{2,5,8}, new int[]{0,4,8}, new int[]{2,4,6} };
  static char Win(char[] b) { foreach (int[] l in L) if (b[l[0]] != ' ' && b[l[0]] == b[l[1]] && b[l[1]] == b[l[2]]) return b[l[0]]; foreach (char c in b) if (c == ' ') return '\0'; return 'D'; }
  static int MM(char[] b, char p, int d) {
    char w = Win(b); if (w == 'O') return 10 - d; if (w == 'X') return d - 10; if (w == 'D') return 0;
    int best = p == 'O' ? -99 : 99;
    for (int i = 0; i < 9; i++) if (b[i] == ' ') { b[i] = p; int v = MM(b, p == 'O' ? 'X' : 'O', d + 1); b[i] = ' '; if (p == 'O') { if (v > best) best = v; } else { if (v < best) best = v; } }
    return best;
  }
  // meilleur coup pour O (Nyx) ; plateau = 9 caractères 'X', 'O' ou ' '
  public static int Best(string board) { char[] b = board.ToCharArray(); int bi = -1, bv = -99; for (int i = 0; i < 9; i++) if (b[i] == ' ') { b[i] = 'O'; int v = MM(b, 'X', 1); b[i] = ' '; if (v > bv) { bv = v; bi = i; } } return bi; }
}
"@ -ReferencedAssemblies System.Windows.Forms
$wpfRefs = @([System.Windows.Window].Assembly.Location, [System.Windows.UIElement].Assembly.Location, [System.Windows.DependencyObject].Assembly.Location, [System.Xaml.XamlReader].Assembly.Location)
Add-Type -TypeDefinition @"
using System; using System.Runtime.InteropServices;
using System.Windows; using System.Windows.Controls; using System.Windows.Media; using System.Windows.Media.Imaging;
using System.Windows.Interop; using System.Windows.Threading;
public class NyxGlass {
  [DllImport("user32.dll")] static extern IntPtr GetDC(IntPtr h);
  [DllImport("user32.dll")] static extern int ReleaseDC(IntPtr h, IntPtr dc);
  [DllImport("gdi32.dll")] static extern IntPtr CreateCompatibleDC(IntPtr dc);
  [DllImport("gdi32.dll")] static extern IntPtr CreateCompatibleBitmap(IntPtr dc, int w, int h);
  [DllImport("gdi32.dll")] static extern IntPtr SelectObject(IntPtr dc, IntPtr o);
  [DllImport("gdi32.dll")] static extern bool DeleteDC(IntPtr dc);
  [DllImport("gdi32.dll")] static extern bool DeleteObject(IntPtr o);
  [DllImport("gdi32.dll")] static extern int SetStretchBltMode(IntPtr dc, int m);
  [DllImport("gdi32.dll")] static extern bool StretchBlt(IntPtr d, int x, int y, int w, int h, IntPtr s, int sx, int sy, int sw, int sh, int op);
  Window win; Border pill; Border img; Border rim; Grid inner; double pt; double winW; bool flt; bool below;
  DispatcherTimer timer; string key = ""; double lastW = -1, lastH = -1, lastR = -1;
  public bool Paused;
  public NyxGlass(Window w, Border pill, Grid inner, Border img, Border rim, double padTop, double winW, bool flt, bool below) {
    this.below = below;
    this.win = w; this.pill = pill; this.inner = inner; this.img = img; this.rim = rim; this.pt = padTop; this.winW = winW; this.flt = flt;
    timer = new DispatcherTimer(DispatcherPriority.Background); timer.Interval = TimeSpan.FromMilliseconds(60);
    timer.Tick += delegate { try { Capture(); } catch { } };
    CompositionTarget.Rendering += delegate { try { Shape(); } catch { } };
  }
  public void Start() { timer.Start(); }
  void Shape() {
    double w = pill.ActualWidth, h = pill.ActualHeight, r = pill.CornerRadius.BottomLeft;
    if (w == lastW && h == lastH && r == lastR) return;
    lastW = w; lastH = h; lastR = r;
    Rect rc = flt ? new Rect(0, 0, w, h) : new Rect(0, -r, w, h + r);
    inner.Clip = new RectangleGeometry(rc, r, r);
    rim.CornerRadius = pill.CornerRadius;
  }
  void Capture() {
    if (Paused) return;
    double w = pill.ActualWidth, h = pill.ActualHeight;
    if (w < 4 || h < 4) return;
    string k = ((int)w) + "x" + ((int)h);
    if (k != key) { key = k; return; }          // en pleine animation : on attend
    PresentationSource src = PresentationSource.FromVisual(win);
    double d = src != null ? src.CompositionTarget.TransformToDevice.M11 : 1;
    Point o = pill.TranslatePoint(new Point(0, 0), win);
    double inset = 0.07, px = win.Left + o.X, py = win.Top + o.Y;
    int cx = (int)((px + w * inset) * d), cy = (int)((py + h * inset) * d);
    // Mode stream : Nyx reste visible aux captures, on prend donc la bande juste sous lui
    if (below) cy = (int)((py + h + 3) * d);
    int cw = (int)(w * (1 - 2 * inset) * d), ch = (int)(h * (1 - 2 * inset) * d);
    if (cw < 4 || ch < 4) return;
    int sw = Math.Max(2, cw / 10), sh = Math.Max(2, ch / 10);
    IntPtr scr = GetDC(IntPtr.Zero); IntPtr mem = CreateCompatibleDC(scr);
    IntPtr bmp = CreateCompatibleBitmap(scr, sw, sh); IntPtr old = SelectObject(mem, bmp);
    SetStretchBltMode(mem, 4);
    StretchBlt(mem, 0, 0, sw, sh, scr, cx, cy, cw, ch, 0x00CC0020);
    SelectObject(mem, old); DeleteDC(mem); ReleaseDC(IntPtr.Zero, scr);
    try {
      BitmapSource bs = Imaging.CreateBitmapSourceFromHBitmap(bmp, IntPtr.Zero, Int32Rect.Empty, BitmapSizeOptions.FromEmptyOptions());
      bs.Freeze();
      ImageBrush ib = new ImageBrush(bs); ib.Stretch = Stretch.Fill; ib.Freeze();
      img.Background = ib;
    } finally { DeleteObject(bmp); }
  }
}

// ---- Danse : lit le niveau sonore de Windows (indicateur de volume) et fait rebondir Nyx sur les temps forts ----
[ComImport, Guid("BCDE0395-E52F-467C-8E3D-C4579291692E")] class NyxMMDeviceEnumerator { }
[Guid("A95664D2-9614-4F35-A746-DE8DB63617E6"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
interface INyxMMDeviceEnumerator { int NotImpl1(); [PreserveSig] int GetDefaultAudioEndpoint(int dataFlow, int role, out INyxMMDevice dev); }
[Guid("D666063F-1587-4E43-81F1-B948E807363F"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
interface INyxMMDevice { [PreserveSig] int Activate(ref Guid iid, int ctx, IntPtr p, [MarshalAs(UnmanagedType.IUnknown)] out object o); }
[Guid("C02216F6-8C67-4B5B-9D00-D008E73E0064"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
interface INyxMeter { [PreserveSig] int GetPeakValue(out float peak); }
public class NyxDance {
  INyxMeter meter; DateTime lastTry = DateTime.MinValue, lastBeat = DateTime.MinValue, meterAt = DateTime.MinValue;
  TranslateTransform tf; ScaleTransform b1, b2, b3; DispatcherTimer t;
  double env, avg, kick; public bool Active; public double Energy = 1; public bool Bars = true; public bool Ok;
  public NyxDance(TranslateTransform tf, ScaleTransform b1, ScaleTransform b2, ScaleTransform b3) {
    this.tf = tf; this.b1 = b1; this.b2 = b2; this.b3 = b3;
    t = new DispatcherTimer(DispatcherPriority.Render); t.Interval = TimeSpan.FromMilliseconds(33);
    t.Tick += delegate { try { Step(); } catch { } };
    Ok = Peak() >= 0;
  }
  public void Start() { t.Start(); }
  float Peak() {
    try {
      if (meter != null && (DateTime.Now - meterAt).TotalSeconds > 60) meter = null;   // suit les changements de sortie audio
      if (meter == null) {
        if ((DateTime.Now - lastTry).TotalSeconds < 3) return 0; lastTry = DateTime.Now;
        INyxMMDeviceEnumerator en = (INyxMMDeviceEnumerator)new NyxMMDeviceEnumerator(); INyxMMDevice dev;
        if (en.GetDefaultAudioEndpoint(0, 1, out dev) != 0) return 0;
        Guid iid = typeof(INyxMeter).GUID; object o; dev.Activate(ref iid, 23, IntPtr.Zero, out o);
        meter = (INyxMeter)o; meterAt = DateTime.Now;
      }
      float p; meter.GetPeakValue(out p); return p;
    } catch { meter = null; return -1; }
  }
  void Step() {
    if (!Active) {
      if (kick > 0.001 || Math.Abs(tf.Y) > 0.01) { kick *= 0.7; tf.Y = -kick * 3; }
      return;
    }
    double p = Math.Max(0, Peak());
    env = Math.Max(p, env * 0.86); avg = avg * 0.965 + p * 0.035;
    DateTime now = DateTime.Now;
    if (p > avg * 1.28 + 0.02 && (now - lastBeat).TotalMilliseconds > 190) { kick = 1; lastBeat = now; }
    kick *= 0.8;
    tf.Y = -kick * 3.0 * Energy;
    if (Bars) {
      double e = Math.Min(1, env * 1.7);
      b1.ScaleY = 0.25 + 0.75 * e; b2.ScaleY = 0.25 + 0.75 * Math.Min(1, avg * 3.2); b3.ScaleY = 0.25 + 0.75 * Math.Min(1, kick * 0.7 + e * 0.4);
    }
  }
}
"@ -ReferencedAssemblies $wpfRefs
Add-Type -TypeDefinition @"
using System; using System.Collections.Generic; using System.Globalization; using System.IO; using System.Text;
// Mini IA de Nyx : classifieur bayésien naïf (mots + paires de mots + morceaux de 3 lettres)
public class NyxBrain {
  Dictionary<string, Dictionary<string, double>> counts = new Dictionary<string, Dictionary<string, double>>();
  Dictionary<string, double> totals = new Dictionary<string, double>();
  Dictionary<string, int> docs = new Dictionary<string, int>();
  HashSet<string> vocab = new HashSet<string>();
  HashSet<string> words = new HashSet<string>();
  int nDocs = 0;
  public int Examples { get { return nDocs; } }
  public static string Norm(string s) {
    string d = s.ToLowerInvariant().Normalize(NormalizationForm.FormD);
    StringBuilder b = new StringBuilder();
    foreach (char c in d) {
      if (CharUnicodeInfo.GetUnicodeCategory(c) == UnicodeCategory.NonSpacingMark) continue;
      if (char.IsDigit(c)) { if (b.Length == 0 || b[b.Length - 1] != '#') b.Append('#'); continue; }
      b.Append(char.IsLetter(c) ? c : ' ');
    }
    return string.Join(" ", b.ToString().Split(new char[] { ' ' }, StringSplitOptions.RemoveEmptyEntries));
  }
  static List<string> Feats(string s) {
    List<string> f = new List<string>(); string n = Norm(s);
    string[] w = n.Split(' ');
    for (int i = 0; i < w.Length; i++) { if (w[i].Length == 0) continue; f.Add("w:" + w[i]); if (i > 0) f.Add("b:" + w[i - 1] + "_" + w[i]); }
    string p = " " + n + " ";
    for (int i = 0; i + 3 <= p.Length; i++) f.Add("c:" + p.Substring(i, 3));
    return f;
  }
  public void Train(string path) {
    foreach (string line in File.ReadAllLines(path, Encoding.UTF8)) {
      string l = line.Trim(); if (l.Length == 0 || l.StartsWith("#")) continue;
      int bar = l.IndexOf('|'); if (bar < 1) continue;
      Add(l.Substring(0, bar).Trim(), l.Substring(bar + 1).Trim());
    }
  }
  public void Add(string intent, string text) {
    if (!counts.ContainsKey(intent)) { counts[intent] = new Dictionary<string, double>(); totals[intent] = 0; docs[intent] = 0; }
    docs[intent]++; nDocs++;
    foreach (string f in Feats(text)) {
      double v; counts[intent].TryGetValue(f, out v); counts[intent][f] = v + 1; totals[intent] += 1; vocab.Add(f);
      if (f.StartsWith("w:")) words.Add(f);
    }
  }
  public string Predict(string text, out double conf) {
    conf = 0; if (nDocs == 0) return "";
    List<string> fs = Feats(text);
    int known = 0, wc = 0;
    foreach (string f in fs) if (f.StartsWith("w:")) { wc++; if (words.Contains(f)) known++; }
    if (wc == 0 || known * 3 < wc) return "";          // trop de mots inconnus : il ne devine pas
    double V = vocab.Count; string best = ""; double bestS = double.NegativeInfinity;
    Dictionary<string, double> sc = new Dictionary<string, double>();
    foreach (string it in counts.Keys) {
      double s = Math.Log((double)docs[it] / nDocs);
      foreach (string f in fs) { double v; counts[it].TryGetValue(f, out v); s += Math.Log((v + 0.5) / (totals[it] + 0.5 * V)); }
      sc[it] = s; if (s > bestS) { bestS = s; best = it; }
    }
    double sum = 0; foreach (double s in sc.Values) sum += Math.Exp((s - bestS) / Math.Max(1, fs.Count / 6.0));
    conf = 1.0 / sum;
    return best;
  }
}
"@

# ------------------------- Thème -------------------------
$T = [ordered]@{
    Name = 'Nyx'; Background = '#000000'; BackgroundOpacity = '0.3'; Glass = '2'; Float = '1'; StreamVisible = '1'; GlassTint = '#3A3A42'
    Eyes = '#FFFFFF'; Pupil = '#0E0E12'; EyeStyle = 'simple'; Accent = '#1ED760'
    Text = '#FFFFFF'; SubText = '#B9B9C3'; Border = '#00FFFFFF'; BorderWidth = '0'; InputBackground = '#1E1E24'
    Font = 'Segoe UI'; EyeWidth = '7'; EyeHeight = '11'; EyeGap = '7'; EyeRoundness = '1'
    WidthIdle = '84'; WidthWide = '150'; Height = '30'; OpenWidth = '380'; OpenHeight = '112'
    PeekSeconds = '3'; Shadow = '1'; Hotkey = 'Ctrl+Alt+N'; ChatEnabled = '1'; ChatModel = 'llama3.2:3b'; OllamaAuto = '1'; OllamaIdle = '5'; Avatar = 'eyes'; Typewriter = '1'; PostItColor = 'jaune'; Seasonal = '1'; ClipHistory = '1'; SunStyle = 'miroir'; GameMode = '1'; LockPos = '0'; MusicLaunch = '0'; MusicApp = 'spotify'
}
$themeFile = Join-Path $dataDir 'theme.txt'
if (Test-Path $themeFile) {
    foreach ($line in Get-Content $themeFile -Encoding UTF8) {
        if ($line -match '^\s*#' -or $line -notmatch '=') { continue }
        if ($line -match '^\s*([A-Za-z]+)\s*=\s*(.*?)\s*$') { $T[$Matches[1]] = $Matches[2] }
    }
}
$inv = [Globalization.CultureInfo]::InvariantCulture
function N($k) { [double]::Parse(($T[$k] -replace ',', '.'), $inv) }
function Col($hex) { [System.Windows.Media.ColorConverter]::ConvertFromString($hex) }
function Br($hex, $op = 1) { $b = New-Object System.Windows.Media.SolidColorBrush (Col $hex); $b.Opacity = $op; $b.Freeze(); $b }

$OW = N 'OpenWidth'; $OH = N 'OpenHeight'; $CH = N 'Height'
$WinW = $OW + 60; $WinH = $OH + 40 + 300

# ------------------------- Interface -------------------------
$xaml = @'
<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation"
        xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"
        WindowStyle="None" AllowsTransparency="True" Background="{x:Null}" Topmost="True"
        ShowInTaskbar="False" ResizeMode="NoResize" ShowActivated="False" Title="Nyx" UseLayoutRounding="True">
  <Grid>
   <StackPanel x:Name="Stack" HorizontalAlignment="Center" VerticalAlignment="Top" Background="#01000000">
    <Grid x:Name="PillHost" HorizontalAlignment="Center">
    <Canvas x:Name="Ears" IsHitTestVisible="True"/>
    <Border x:Name="Pill" HorizontalAlignment="Center" VerticalAlignment="Top" ClipToBounds="True" Cursor="Hand">
      <Grid x:Name="Inner">
        <Border x:Name="GlassImg" Visibility="Collapsed"/>
        <Border x:Name="GlassTint" Visibility="Collapsed"/>
        <Border x:Name="GlassSheen" Visibility="Collapsed"/>
        <Border x:Name="GlassRim" Visibility="Collapsed"/>
        <Border x:Name="ProgTrack" Height="2" VerticalAlignment="Bottom" Margin="15,0,15,3" CornerRadius="1" Visibility="Collapsed" IsHitTestVisible="False">
          <Border x:Name="ProgBar" HorizontalAlignment="Left" CornerRadius="1" Width="0"/>
        </Border>
        <Grid x:Name="Small" VerticalAlignment="Top">
          <Border x:Name="MiniArt" Width="18" Height="18" CornerRadius="5" HorizontalAlignment="Left" VerticalAlignment="Center" Margin="9,0,0,0"/>
          <StackPanel x:Name="Eq" Orientation="Horizontal" HorizontalAlignment="Right" VerticalAlignment="Center" Margin="0,0,13,0" Height="12">
            <Rectangle x:Name="Q1" Width="3" Height="12" RadiusX="1.5" RadiusY="1.5" Margin="1,0" RenderTransformOrigin="0.5,1"/>
            <Rectangle x:Name="Q2" Width="3" Height="12" RadiusX="1.5" RadiusY="1.5" Margin="1,0" RenderTransformOrigin="0.5,1"/>
            <Rectangle x:Name="Q3" Width="3" Height="12" RadiusX="1.5" RadiusY="1.5" Margin="1,0" RenderTransformOrigin="0.5,1"/>
          </StackPanel>
          <TextBlock x:Name="TimerSmall" HorizontalAlignment="Right" VerticalAlignment="Center" Margin="0,0,12,0" FontWeight="SemiBold" FontSize="12"/>
        </Grid>
        <Grid x:Name="Big" HorizontalAlignment="Center" VerticalAlignment="Top" Opacity="0">
          <Border x:Name="Art" Width="64" Height="64" CornerRadius="12" HorizontalAlignment="Left" VerticalAlignment="Top" Margin="16,18,0,0"/>
          <TextBlock x:Name="Note" Text="&#x266A;" FontFamily="Segoe UI Symbol" FontSize="34" HorizontalAlignment="Left" VerticalAlignment="Top" Margin="33,24,0,0"/>
          <StackPanel Margin="94,16,16,0" VerticalAlignment="Top">
            <TextBlock x:Name="L1" FontSize="15" FontWeight="SemiBold" TextTrimming="CharacterEllipsis" Margin="0,0,70,0"/>
            <TextBlock x:Name="L2" FontSize="12" TextWrapping="Wrap" TextTrimming="CharacterEllipsis" MaxHeight="64" Margin="0,2,0,0"/>
          </StackPanel>
          <TextBlock x:Name="TimerBig" HorizontalAlignment="Right" VerticalAlignment="Top" Margin="0,15,64,0" FontSize="13" FontWeight="SemiBold"/>
          <StackPanel x:Name="Buttons" Orientation="Horizontal" HorizontalAlignment="Left" VerticalAlignment="Bottom" Margin="90,0,0,8">
            <TextBlock x:Name="BPrev" FontFamily="Segoe MDL2 Assets" FontSize="14" Padding="10,6" Background="#01000000" Cursor="Hand"/>
            <TextBlock x:Name="BPlay" FontFamily="Segoe MDL2 Assets" FontSize="18" Padding="10,4" Background="#01000000" Cursor="Hand"/>
            <TextBlock x:Name="BNext" FontFamily="Segoe MDL2 Assets" FontSize="14" Padding="10,6" Background="#01000000" Cursor="Hand"/>
          </StackPanel>
          <TextBox x:Name="Input" VerticalAlignment="Bottom" Margin="94,0,16,12" Height="28" Visibility="Collapsed" BorderThickness="0" Padding="8,0" FontSize="13" VerticalContentAlignment="Center"/>
        </Grid>
        <Canvas x:Name="EyesHost" Width="48" HorizontalAlignment="Center" VerticalAlignment="Top" IsHitTestVisible="False">
          <Canvas x:Name="EyesInner">
          </Canvas>
        </Canvas>
      </Grid>
    </Border>
    </Grid>
    <Border x:Name="NotesPanel" Width="300" Margin="0,8,0,0" CornerRadius="16" Padding="12,10,10,10" HorizontalAlignment="Center" Opacity="0" Visibility="Collapsed">
      <StackPanel x:Name="NotesList"/>
    </Border>
   </StackPanel>
   <Canvas x:Name="FxLayer" IsHitTestVisible="False"/>
  </Grid>
</Window>
'@
$win = [Windows.Markup.XamlReader]::Parse($xaml)
$names = 'Pill', 'Inner', 'Small', 'MiniArt', 'Eq', 'Q1', 'Q2', 'Q3', 'TimerSmall', 'Big', 'Art', 'Note', 'L1', 'L2', 'TimerBig', 'Buttons', 'BPrev', 'BPlay', 'BNext', 'Input', 'EyesHost', 'EyesInner', 'GlassImg', 'GlassTint', 'GlassSheen', 'GlassRim', 'Stack', 'NotesPanel', 'NotesList', 'Ears', 'ProgTrack', 'ProgBar', 'FxLayer'
$U = @{}; foreach ($n in $names) { $U[$n] = $win.FindName($n) }

$win.Width = $WinW; $win.Height = $WinH
$win.Left = ([System.Windows.SystemParameters]::PrimaryScreenWidth - $WinW) / 2; $win.Top = 0
$win.FontFamily = New-Object System.Windows.Media.FontFamily $T.Font

$U.Pill.Width = N 'WidthIdle'; $U.Pill.Height = $CH
function ColA($hex, $a) { $c = Col $hex; $c.A = [byte][math]::Round([math]::Max(0, [math]::Min(1, $a)) * 255); $c }
function Grad($c1, $c2) {
    $g = New-Object System.Windows.Media.LinearGradientBrush
    $g.StartPoint = New-Object System.Windows.Point(0, 0); $g.EndPoint = New-Object System.Windows.Point(0, 1)
    $g.GradientStops.Add((New-Object System.Windows.Media.GradientStop($c1, 0))); $g.GradientStops.Add((New-Object System.Windows.Media.GradientStop($c2, 1)))
    $g.Freeze(); $g
}
$bgOp = N 'BackgroundOpacity'
$glassMode = N 'Glass'
$float = (N 'Float') -gt 0
$streamVisible = (N 'StreamVisible') -gt 0
if ($T.Avatar -eq 'cat') { $float = $true }
$preSeason = $false
if ($T.Seasonal -ne '0') { $md0 = (Get-Date).Month * 100 + (Get-Date).Day; $preSeason = ($md0 -ge 1201 -or $md0 -le 228 -or ($md0 -ge 1024 -and $md0 -le 1101)) }
if ($preSeason) { $float = $true }
$PT = if ($preSeason) { 24 } elseif ($T.Avatar -eq 'cat') { 14 } elseif ($float) { 6 } else { 0 }
$U.Pill.Margin = New-Object System.Windows.Thickness(0, $PT, 0, 0)
function PillCR($r) { if ($float) { New-Object System.Windows.CornerRadius($r) } else { New-Object System.Windows.CornerRadius(0, 0, $r, $r) } }
function GradStops($sx, $sy, $ex, $ey, $stops) {
    $g = New-Object System.Windows.Media.LinearGradientBrush
    $g.StartPoint = New-Object System.Windows.Point($sx, $sy); $g.EndPoint = New-Object System.Windows.Point($ex, $ey)
    foreach ($st in $stops) { $g.GradientStops.Add((New-Object System.Windows.Media.GradientStop((ColA $st[0] $st[1]), $st[2]))) }
    $g.Freeze(); $g
}
if ($glassMode -ge 2) {
    # Liquid Glass : arrière-plan capturé, flouté et grossi (lentille) + teinte + reflets
    $U.Pill.Background = Br '#000000' 0.004
    $U.Pill.BorderThickness = New-Object System.Windows.Thickness(0)
    foreach ($n in 'GlassImg', 'GlassTint', 'GlassSheen', 'GlassRim') { $U[$n].Visibility = 'Visible' }
    [System.Windows.Media.RenderOptions]::SetBitmapScalingMode($U.GlassImg, 'Linear')
    $U.GlassImg.Background = Br $T.Background 0.6
    $U.GlassTint.Background = Br $T.Background $bgOp
    $U.GlassSheen.Background = GradStops 0 0 0 1 @(@('#FFFFFF', 0.30, 0), @('#FFFFFF', 0.07, 0.38), @('#FFFFFF', 0, 0.55), @('#FFFFFF', 0.06, 1))
    $U.GlassRim.BorderThickness = New-Object System.Windows.Thickness(1.2)
    $U.GlassRim.BorderBrush = GradStops 0 0 1 1 @(@('#FFFFFF', 0.75, 0), @('#FFFFFF', 0.12, 0.35), @('#FFFFFF', 0.08, 0.65), @('#FFFFFF', 0.45, 1))
} elseif ($glassMode -ge 1) {
    # Effet verre : fond sombre translucide, léger reflet, liseré clair
    $U.Pill.Background = Grad (ColA $T.GlassTint ($bgOp * 0.9)) (ColA $T.Background ($bgOp + 0.08))
    $U.Pill.BorderBrush = Grad (ColA '#FFFFFF' 0.05) (ColA '#FFFFFF' 0.22)
    $U.Pill.BorderThickness = if ($float) { New-Object System.Windows.Thickness(1) } else { New-Object System.Windows.Thickness(1, 0, 1, 1) }
} else {
    $U.Pill.Background = Br $T.Background $bgOp
    $U.Pill.BorderBrush = Br $T.Border
    $bw = N 'BorderWidth'; $U.Pill.BorderThickness = New-Object System.Windows.Thickness($bw, 0, $bw, $bw)
}
$U.Pill.CornerRadius = PillCR ($CH / 2)
if ((N 'Shadow') -gt 0) {
    $fx = New-Object System.Windows.Media.Effects.DropShadowEffect
    $fx.BlurRadius = 16; $fx.ShadowDepth = 2; $fx.Opacity = 0.35; $fx.Direction = 270
    $U.Pill.Effect = $fx
}
$U.Small.Height = $CH
$U.ProgTrack.Background = Br '#FFFFFF' 0.14; $U.ProgBar.Background = $accent
$U.NotesPanel.Background = GradStops 0 0 0 1 @(@($T.Background, ([math]::Min(1, $bgOp + 0.45)), 0), @($T.Background, ([math]::Min(1, $bgOp + 0.6)), 1))
$U.NotesPanel.BorderBrush = GradStops 0 0 1 1 @(@('#FFFFFF', 0.4, 0), @('#FFFFFF', 0.08, 0.5), @('#FFFFFF', 0.25, 1)); $U.NotesPanel.BorderThickness = New-Object System.Windows.Thickness(1)
$U.Big.Width = $OW; $U.Big.Height = $OH
$accent = Br $T.Accent; $textBr = Br $T.Text; $subBr = Br $T.SubText
foreach ($q in 'Q1', 'Q2', 'Q3') { $U[$q].Fill = $accent; $U[$q].RenderTransform = New-Object System.Windows.Media.ScaleTransform(1, 0.3) }
$U.TimerSmall.Foreground = $accent; $U.TimerBig.Foreground = $accent; $U.Note.Foreground = $accent
$U.L1.Foreground = $textBr; $U.L2.Foreground = $subBr
foreach ($b in 'BPrev', 'BPlay', 'BNext') { $U[$b].Foreground = $textBr }
$U.BPrev.Text = [string][char]0xE892; $U.BNext.Text = [string][char]0xE893; $U.BPlay.Text = [string][char]0xE768
$U.Input.Background = Br $T.InputBackground; $U.Input.Foreground = $textBr; $U.Input.CaretBrush = $textBr
$U.Input.SelectionBrush = $accent

# Yeux (sclère, pupille, reflet, paupières)
if ($T.Avatar -notin 'eyes', 'cat') { $T.Avatar = 'eyes' }
if ($T.Avatar -eq 'cat') { $T.EyeWidth = '11'; $T.EyeHeight = '9'; $T.EyeGap = '10' }
$script:ears = @(); $script:whiskerRot = @()
$EW = N 'EyeWidth'; $EH = N 'EyeHeight'; $EG = N 'EyeGap'; $detailed = ($T.EyeStyle -ne 'simple')
$ECX = 24
$U.EyesHost.Width = 48; $U.EyesHost.Height = $CH
$eyeBr = Br $T.Eyes; $pupilBr = Br $T.Pupil; $lidBr = Br $T.Background
$WPF = 'System.Windows'
$blinkScale = New-Object System.Windows.Media.ScaleTransform(1, 1)
$pupilLook = New-Object System.Windows.Media.TranslateTransform
$pupilMouse = New-Object System.Windows.Media.TranslateTransform
$pupilScale = New-Object System.Windows.Media.ScaleTransform(1, 1)
$bottomMove = New-Object System.Windows.Media.TranslateTransform(0, $EH)
$eyes = @{}
foreach ($side in @(@('L', -1), @('R', 1))) {
    $g = New-Object System.Windows.Controls.Grid
    $g.Width = $EW; $g.Height = $EH
    $rad = [math]::Min($EW, $EH) / 2 * (N 'EyeRoundness')
    if ($T.Avatar -eq 'cat') {
        # yeux en amande
        $g.Clip = [System.Windows.Media.Geometry]::Parse([string]::Format($inv, 'M0 {1} Q{2} {3} {0} {1} Q{2} {4} 0 {1} Z', $EW, ($EH / 2), ($EW / 2), (-$EH * 0.45), ($EH * 1.45)))
    } else { $g.Clip = New-Object System.Windows.Media.RectangleGeometry((New-Object System.Windows.Rect(0, 0, $EW, $EH)), $rad, $rad) }
    $g.RenderTransformOrigin = New-Object System.Windows.Point(0.5, 0.5); $g.RenderTransform = $blinkScale
    $sclera = New-Object System.Windows.Controls.Border; $sclera.Background = $eyeBr
    $null = $g.Children.Add($sclera)
    if ($detailed) {
        if ($T.Avatar -eq 'cat') { $pw = [math]::Max(1.8, $EW * 0.24); $ph = $EH * 0.9 }   # pupille fendue de chat
        else { $pw = [math]::Round($EW * 0.66, 1); $ph = [math]::Min($EH * 0.66, $pw * 1.2) }
        $iris = New-Object System.Windows.Controls.Grid
        $iris.Width = $pw; $iris.Height = $ph; $iris.HorizontalAlignment = 'Center'; $iris.VerticalAlignment = 'Center'
        $itf = New-Object System.Windows.Media.TransformGroup; $itf.Children.Add($pupilScale); $itf.Children.Add($pupilLook); $itf.Children.Add($pupilMouse)
        $iris.RenderTransformOrigin = New-Object System.Windows.Point(0.5, 0.5); $iris.RenderTransform = $itf
        $pup = New-Object System.Windows.Shapes.Ellipse; $pup.Fill = $pupilBr
        $hl = New-Object System.Windows.Shapes.Ellipse; $hl.Fill = $eyeBr
        $hl.Width = [math]::Max(1.4, [math]::Min($pw, $ph) * 0.42); $hl.Height = $hl.Width
        $hl.HorizontalAlignment = 'Right'; $hl.VerticalAlignment = 'Top'; $hl.Margin = New-Object System.Windows.Thickness(0, ($ph * 0.08), ($pw * 0.08), 0)
        $null = $iris.Children.Add($pup); $null = $iris.Children.Add($hl)
        $null = $g.Children.Add($iris)
    }
    $top = New-Object System.Windows.Controls.Border; $top.Background = $lidBr
    $top.Width = $EW * 2.2; $top.Height = $EH; $top.VerticalAlignment = 'Top'; $top.HorizontalAlignment = 'Center'
    $top.Margin = New-Object System.Windows.Thickness((-$EW), 0, (-$EW), 0)
    $tilt = New-Object System.Windows.Media.RotateTransform; $tmove = New-Object System.Windows.Media.TranslateTransform(0, (-$EH))
    $ttf = New-Object System.Windows.Media.TransformGroup; $ttf.Children.Add($tilt); $ttf.Children.Add($tmove)
    $top.RenderTransformOrigin = New-Object System.Windows.Point(0.5, 1); $top.RenderTransform = $ttf
    $bot = New-Object System.Windows.Controls.Border; $bot.Background = $lidBr
    $bot.Width = $EW * 1.5; $bot.Height = $EH; $bot.VerticalAlignment = 'Top'; $bot.HorizontalAlignment = 'Center'
    $bot.Margin = New-Object System.Windows.Thickness((-$EW), 0, (-$EW), 0)
    $bot.CornerRadius = New-Object System.Windows.CornerRadius(($EW * 0.75), ($EW * 0.75), 0, 0)
    $bot.RenderTransform = $bottomMove
    $null = $g.Children.Add($top); $null = $g.Children.Add($bot)
    [System.Windows.Controls.Canvas]::SetLeft($g, $ECX + $side[1] * $EG - $EW / 2)
    [System.Windows.Controls.Canvas]::SetTop($g, $CH / 2 - $EH / 2)
    $null = $U.EyesInner.Children.Add($g)
    $eyes[$side[0]] = @{ Move = $tmove; Tilt = $tilt }
}
$moodFx = New-Object System.Windows.Controls.TextBlock
$moodFx.FontSize = 10; $moodFx.FontWeight = 'SemiBold'; $moodFx.Foreground = $eyeBr; $moodFx.Opacity = 0
$fxMove = New-Object System.Windows.Media.TranslateTransform; $moodFx.RenderTransform = $fxMove
[System.Windows.Controls.Canvas]::SetLeft($moodFx, $ECX + $EG + $EW / 2 + 1); [System.Windows.Controls.Canvas]::SetTop($moodFx, $CH / 2 - $EH / 2 - 7)
$null = $U.EyesInner.Children.Add($moodFx)

$moodScale = New-Object System.Windows.Media.ScaleTransform(1, 1, $ECX, ($CH / 2))
$eyesLook = New-Object System.Windows.Media.TranslateTransform
$innerTf = New-Object System.Windows.Media.TransformGroup; $innerTf.Children.Add($moodScale); $innerTf.Children.Add($eyesLook)
$U.EyesInner.RenderTransform = $innerTf
$eyesScale = New-Object System.Windows.Media.ScaleTransform(1, 1, $ECX, ($CH / 2))
$eyesMove = New-Object System.Windows.Media.TranslateTransform
$hostTf = New-Object System.Windows.Media.TransformGroup
$hostTf.Children.Add($eyesScale); $hostTf.Children.Add($eyesMove)
$U.EyesHost.RenderTransform = $hostTf

# ------------------------- Animations -------------------------
$easeBack = New-Object System.Windows.Media.Animation.BackEase; $easeBack.EasingMode = 'EaseOut'; $easeBack.Amplitude = 0.35
$easeOut = New-Object System.Windows.Media.Animation.CubicEase; $easeOut.EasingMode = 'EaseOut'
$easeSine = New-Object System.Windows.Media.Animation.SineEase; $easeSine.EasingMode = 'EaseInOut'
$P = @{
    W = [System.Windows.FrameworkElement]::WidthProperty; H = [System.Windows.FrameworkElement]::HeightProperty
    Op = [System.Windows.UIElement]::OpacityProperty
    SX = [System.Windows.Media.ScaleTransform]::ScaleXProperty; SY = [System.Windows.Media.ScaleTransform]::ScaleYProperty
    TX = [System.Windows.Media.TranslateTransform]::XProperty; TY = [System.Windows.Media.TranslateTransform]::YProperty
}
function Anim($target, $prop, [double]$to, [int]$ms = 350, $ease = $easeOut, [int]$delay = 0) {
    $a = New-Object System.Windows.Media.Animation.DoubleAnimation
    $a.To = $to; $a.Duration = New-Object System.Windows.Duration ([TimeSpan]::FromMilliseconds($ms))
    if ($ease) { $a.EasingFunction = $ease }
    if ($delay) { $a.BeginTime = [TimeSpan]::FromMilliseconds($delay) }
    $target.BeginAnimation($prop, $a)
}
function Loop($target, $prop, [double]$from, [double]$to, [int]$ms) {
    $a = New-Object System.Windows.Media.Animation.DoubleAnimation
    $a.From = $from; $a.To = $to; $a.Duration = New-Object System.Windows.Duration ([TimeSpan]::FromMilliseconds($ms))
    $a.AutoReverse = $true; $a.RepeatBehavior = [System.Windows.Media.Animation.RepeatBehavior]::Forever; $a.EasingFunction = $easeSine
    $target.BeginAnimation($prop, $a)
}

# ---- Avatars : yeux, chat, robot, orbe, minimal ----
$Avatar = $T.Avatar
$eyeGrids = @($U.EyesInner.Children | Where-Object { $_ -is [System.Windows.Controls.Grid] })
$orb = $null; $orbScale = $null
switch ($Avatar) {
    'cat' {
        # Visage : petit nez rose + moustaches (les yeux en amande sont faits plus haut)
        $pink = Br '#FF9AB8'
        $nose = New-Object System.Windows.Shapes.Path; $nose.Data = [System.Windows.Media.Geometry]::Parse('M -2.4,0 L 2.4,0 L 0,2.8 Z')
        $nose.Fill = $pink; $nose.Stroke = $pink; $nose.StrokeThickness = 0.8; $nose.StrokeLineJoin = 'Round'
        [System.Windows.Controls.Canvas]::SetLeft($nose, $ECX); [System.Windows.Controls.Canvas]::SetTop($nose, $CH / 2 + $EH / 2 + 0.5)
        $null = $U.EyesInner.Children.Add($nose)
        $wbr = Br '#FFFFFF' 0.5
        foreach ($sd in -1, 1) {
            $wc = New-Object System.Windows.Controls.Canvas
            $x0 = $ECX + $sd * ($EG + $EW / 2 + 1.5); $y0 = $CH / 2 + $EH / 2
            foreach ($dy in @(@(-1.2, -2.2), @(1.2, 2.0))) {
                $ln = New-Object System.Windows.Shapes.Line; $ln.X1 = $x0; $ln.Y1 = $y0 + $dy[0]; $ln.X2 = $x0 + $sd * 9; $ln.Y2 = $y0 + $dy[1]
                $ln.Stroke = $wbr; $ln.StrokeThickness = 0.9; $ln.StrokeStartLineCap = 'Round'; $ln.StrokeEndLineCap = 'Round'
                $null = $wc.Children.Add($ln)
            }
            $wr = New-Object System.Windows.Media.RotateTransform(0, $x0, $y0); $wc.RenderTransform = $wr
            $null = $U.EyesInner.Children.Add($wc)
            $script:whiskerRot += , $wr
        }
        # Oreilles posées sur la capsule (style A)
        $earBr = if ($glassMode -ge 2) { Br $T.Background ([math]::Min(1, $bgOp + 0.5)) } else { $U.Pill.Background }
        foreach ($sd in -1, 1) {
            $c = New-Object System.Windows.Controls.Canvas; $c.Width = 16; $c.Height = 14
            $o = New-Object System.Windows.Shapes.Path; $o.Data = [System.Windows.Media.Geometry]::Parse('M0,14 Q-1,-2 9,1 Q14,4 16,14 Z')
            $o.Fill = $earBr; $o.Stroke = Br '#FFFFFF' 0.22; $o.StrokeThickness = 0.8
            $i = New-Object System.Windows.Shapes.Path; $i.Data = [System.Windows.Media.Geometry]::Parse('M3.5,13 Q3,3.5 9,4.8 Q12,7 13,13 Z'); $i.Fill = Br '#FF9AB8' 0.75
            $null = $c.Children.Add($o); $null = $c.Children.Add($i)
            $mir = New-Object System.Windows.Media.ScaleTransform((-$sd), 1, 8, 14)
            $rot = New-Object System.Windows.Media.RotateTransform(0, 8, 14)
            $esc = New-Object System.Windows.Media.ScaleTransform(1, 1, 8, 14)
            $tg = New-Object System.Windows.Media.TransformGroup; $tg.Children.Add($mir); $tg.Children.Add($esc); $tg.Children.Add($rot)
            $c.RenderTransform = $tg
            $null = $U.Ears.Children.Add($c)
            $script:ears += , @{ El = $c; Rot = $rot; Sc = $esc; Sd = $sd }
        }
        $earTimer = New-Object System.Windows.Threading.DispatcherTimer; $earTimer.Interval = [TimeSpan]::FromSeconds(4)
        $earTimer.Add_Tick({
            if ($S.mood -in 'normal', 'happy', 'think' -and $rnd.NextDouble() -lt (0.55 * $Day.Energy)) {
                $e = $script:ears[$rnd.Next(2)]
                $a = New-Object System.Windows.Media.Animation.DoubleAnimation; $a.From = 0; $a.To = 13 * $e.Sd * -1
                $a.Duration = New-Object System.Windows.Duration ([TimeSpan]::FromMilliseconds(110)); $a.AutoReverse = $true
                if ($rnd.Next(3) -eq 0) { $a.RepeatBehavior = New-Object System.Windows.Media.Animation.RepeatBehavior(2) }
                $e.Rot.BeginAnimation([System.Windows.Media.RotateTransform]::AngleProperty, $a)
            }
            $earTimer.Interval = [TimeSpan]::FromMilliseconds($rnd.Next(2500, 7000))
        })
        $script:earTimer = $earTimer
    }
    'robot' {
        $bar = New-Object System.Windows.Shapes.Rectangle; $bar.Width = $EG * 1.6; $bar.Height = 1.6; $bar.Fill = $accent; $bar.RadiusX = 0.8; $bar.RadiusY = 0.8
        [System.Windows.Controls.Canvas]::SetLeft($bar, $ECX - $EG * 0.8); [System.Windows.Controls.Canvas]::SetTop($bar, $CH / 2 + $EH / 2 + 2)
        $null = $U.EyesInner.Children.Add($bar)
        $script:robotBar = $bar
    }
    'orb' {
        foreach ($g in $eyeGrids) { $g.Visibility = 'Collapsed' }
        $orb = New-Object System.Windows.Shapes.Ellipse; $orb.Width = 16; $orb.Height = 16
        [System.Windows.Controls.Canvas]::SetLeft($orb, $ECX - 8); [System.Windows.Controls.Canvas]::SetTop($orb, $CH / 2 - 8)
        $orbScale = New-Object System.Windows.Media.ScaleTransform(1, 1); $orb.RenderTransformOrigin = New-Object System.Windows.Point(0.5, 0.5); $orb.RenderTransform = $orbScale
        $glow = New-Object System.Windows.Media.Effects.DropShadowEffect; $glow.ShadowDepth = 0; $glow.BlurRadius = 12; $glow.Opacity = 0.9
        $orb.Effect = $glow
        $null = $U.EyesInner.Children.Add($orb)
    }
    'none' { $U.EyesHost.Visibility = 'Collapsed' }
}
$OrbColors = @{ normal = $T.Accent; happy = $T.Accent; wow = '#FFB020'; think = '#5ADCFF'; sleep = '#6E6E80'; bored = '#8A8AA0'; confused = '#FF6B6B'; love = '#FF7EB6'; angry = '#FF4040' }
function Orb-Mood($mood) {
    if (-not $orb) { return }
    $c = $OrbColors[$mood]; if (-not $c) { $c = $T.Accent }
    $rg = New-Object System.Windows.Media.RadialGradientBrush
    $rg.GradientStops.Add((New-Object System.Windows.Media.GradientStop((ColA '#FFFFFF' 0.95), 0)))
    $rg.GradientStops.Add((New-Object System.Windows.Media.GradientStop((ColA $c 1), 0.45)))
    $rg.GradientStops.Add((New-Object System.Windows.Media.GradientStop((ColA $c 0.15), 1)))
    $orb.Fill = $rg; $orb.Effect.Color = Col $c
    $ms = switch ($mood) { 'wow' { 260 } 'think' { 650 } 'happy' { 500 } 'sleep' { 2200 } 'bored' { 1800 } default { 1200 } }
    $amp = if ($mood -in 'sleep', 'bored') { 0.06 } else { 0.14 }
    Loop $orbScale $P.SX (1 - $amp) (1 + $amp) $ms; Loop $orbScale $P.SY (1 - $amp) (1 + $amp) $ms
    $orb.Opacity = $(if ($mood -eq 'sleep') { 0.55 } else { 1 })
}

# ------------------------- État -------------------------
$S = @{
    hover = $false; typing = $false; peekUntil = [datetime]::MinValue
    reply = $null; replyUntil = [datetime]::MinValue
    title = ''; artist = ''; status = 'None'; art = $null; lastKey = $null; musicTick = 0
    mood = ''; prevCalm = 'normal'; yawnUntil = [datetime]::MinValue; introUntil = (Get-Date).AddSeconds(1.4); nyDone = 0; notesUntil = [datetime]::MinValue; notesShown = $false; replyMood = 'normal'; lastActive = (Get-Date); layoutKey = ''; eqOn = $null; first = $true
}
$timers = New-Object System.Collections.ArrayList
$reminders = New-Object System.Collections.ArrayList
$alerts = New-Object System.Collections.Queue
$fr = [Globalization.CultureInfo]'fr-FR'
$remFile = Join-Path $dataDir 'reminders.json'
$utf8 = New-Object System.Text.UTF8Encoding($false)

if (Test-Path $remFile) {
    foreach ($r in @(Get-Content $remFile -Raw -Encoding UTF8 | ConvertFrom-Json)) {
        if ($r.When) { $null = $reminders.Add([pscustomobject]@{ When = [datetime]::Parse($r.When, $inv, [Globalization.DateTimeStyles]::RoundtripKind).ToLocalTime(); Msg = [string]$r.Msg }) }
    }
}
function Save-Reminders {
    $sorted = @($reminders | Sort-Object When)
    $reminders.Clear(); foreach ($r in $sorted) { $null = $reminders.Add($r) }
    $data = @($sorted | ForEach-Object { @{ When = $_.When.ToString('o'); Msg = $_.Msg } })
    [System.IO.File]::WriteAllText($remFile, (ConvertTo-Json -InputObject $data -Depth 3), $utf8)
}

# ------------------------- Musique (fil séparé, ne bloque jamais l'affichage) -------------------------
$Shared = [hashtable]::Synchronized(@{ title = ''; artist = ''; status = 'None'; artBytes = $null; artKey = ''; cmd = $null; alive = $true; err = '' })
$musicWorker = {
    $ErrorActionPreference = 'SilentlyContinue'
    Add-Type -AssemblyName System.Runtime.WindowsRuntime
    $asTaskGeneric = ([System.WindowsRuntimeSystemExtensions].GetMethods() | Where-Object {
        $_.Name -eq 'AsTask' -and $_.GetParameters().Count -eq 1 -and $_.GetParameters()[0].ParameterType.Name -eq 'IAsyncOperation`1' })[0]
    function Await($op, [Type]$type) {
        $task = $asTaskGeneric.MakeGenericMethod($type).Invoke($null, @($op))
        if (-not $task.Wait(2000)) { throw 'timeout' }
        $task.Result
    }
    $null = [Windows.Media.Control.GlobalSystemMediaTransportControlsSessionManager, Windows.Media.Control, ContentType = WindowsRuntime]
    $null = [Windows.Storage.Streams.IRandomAccessStreamWithContentType, Windows.Storage.Streams, ContentType = WindowsRuntime]
    $null = [Windows.Storage.Streams.IInputStream, Windows.Storage.Streams, ContentType = WindowsRuntime]
    $MgrType = [Windows.Media.Control.GlobalSystemMediaTransportControlsSessionManager]
    $PropsType = [Windows.Media.Control.GlobalSystemMediaTransportControlsSessionMediaProperties]
    $StreamType = [Windows.Storage.Streams.IRandomAccessStreamWithContentType]
    $asRead = [System.IO.WindowsRuntimeStreamExtensions].GetMethod('AsStreamForRead', [type[]]@([Windows.Storage.Streams.IInputStream]))
    $mgr = $null; $lastKey = ''; $n = 0
    while ($Shared.alive) {
        try {
            if (-not $mgr) { $mgr = Await ($MgrType::RequestAsync()) $MgrType }
            $c = $Shared.cmd
            if ($c) {
                $Shared.cmd = $null
                $sess = $mgr.GetCurrentSession()
                if ($sess) {
                    switch ($c) {
                        'toggle' { $null = Await ($sess.TryTogglePlayPauseAsync()) ([bool]) }
                        'play' { $null = Await ($sess.TryPlayAsync()) ([bool]) }
                        'next' { $null = Await ($sess.TrySkipNextAsync()) ([bool]) }
                        'prev' { $null = Await ($sess.TrySkipPreviousAsync()) ([bool]) }
                    }
                }
                $n = 0; Start-Sleep -Milliseconds 250
            }
            if ($n -le 0) {
                $n = 5
                $t = ''; $a = ''; $st = 'None'
                $sess = $mgr.GetCurrentSession()
                if ($sess) {
                    $p = Await ($sess.TryGetMediaPropertiesAsync()) $PropsType
                    $t = [string]$p.Title; $a = [string]$p.Artist
                    $st = [string]$sess.GetPlaybackInfo().PlaybackStatus
                    $key = "$t|$a"
                    if ($t -and $key -ne $lastKey) {
                        $lastKey = $key; $bytes = $null
                        if ($p.Thumbnail) {
                            try {
                                $rs = Await ($p.Thumbnail.OpenReadAsync()) $StreamType
                                $src = $asRead.Invoke($null, @($rs))
                                $ms = New-Object System.IO.MemoryStream; $src.CopyTo($ms); $src.Close()
                                $bytes = $ms.ToArray()
                            } catch { $Shared.err = "Pochette : $_" }
                        }
                        $Shared.artBytes = $bytes; $Shared.artKey = $key
                    }
                }
                if (-not $t) { $st = 'None'; $lastKey = '' }
                if ($sess) { try { $tl = $sess.GetTimelineProperties(); $Shared.posMs = $tl.Position.TotalMilliseconds; $Shared.durMs = ($tl.EndTime - $tl.StartTime).TotalMilliseconds; $Shared.tlAt = $tl.LastUpdatedTime.UtcDateTime } catch { $Shared.durMs = 0 } } else { $Shared.durMs = 0 }
                $Shared.title = $t; $Shared.artist = $a; $Shared.status = $st
            }
            $n--
        } catch { $mgr = $null; $Shared.err = "Musique : $_" }
        Start-Sleep -Milliseconds 150
    }
}
$musicRs = [runspacefactory]::CreateRunspace(); $musicRs.ApartmentState = 'MTA'; $musicRs.Open()
$musicRs.SessionStateProxy.SetVariable('Shared', $Shared)
$musicPs = [powershell]::Create(); $musicPs.Runspace = $musicRs
$null = $musicPs.AddScript($musicWorker); $null = $musicPs.BeginInvoke()

function Poll-Music {
    if ($Shared.err) { Log $Shared.err; $Shared.err = '' }
    $k = $Shared.artKey
    if ($k -and $k -ne $S.lastKey) {
        $S.lastKey = $k; $S.art = $null
        if (-not $S.first -and (N 'PeekSeconds') -gt 0 -and (Get-Date) -ge $S.focusUntil -and -not $S.gameMode) { $S.peekUntil = (Get-Date).AddSeconds((N 'PeekSeconds')) }
        $bytes = $Shared.artBytes
        if ($bytes) {
            try {
                $ms = New-Object System.IO.MemoryStream (, $bytes)
                $bmp = New-Object System.Windows.Media.Imaging.BitmapImage
                $bmp.BeginInit(); $bmp.CacheOption = 'OnLoad'; $bmp.DecodePixelWidth = 128; $bmp.StreamSource = $ms; $bmp.EndInit(); $bmp.Freeze()
                $ib = New-Object System.Windows.Media.ImageBrush $bmp; $ib.Stretch = 'UniformToFill'; $ib.Freeze()
                $S.art = $ib
            } catch { Log "Pochette : $_" }
        }
        $U.Art.Background = $S.art; $U.MiniArt.Background = $S.art
    }
    $S.title = $Shared.title; $S.artist = $Shared.artist; $S.status = $Shared.status
    if ($S.title) { $S.first = $false }
}
function Media-Cmd($what) { $Shared.cmd = $what }

# ------------------------- Cerveau -------------------------
function Play-Sound {
    $wav = Join-Path $dataDir 'alarm.wav'
    if (Test-Path $wav) { (New-Object System.Media.SoundPlayer $wav).Play() } else { [System.Media.SystemSounds]::Exclamation.Play() }
}
function Reply($l1, $l2, $sec = 5, $mood = 'normal') {
    $S.reply = @($l1, $l2); $S.replyUntil = (Get-Date).AddSeconds($sec); $S.replyMood = $mood
    $S.peekUntil = $S.replyUntil
}
function Push-Alert($l1, $l2) { $alerts.Enqueue(@($l1, $l2)); if ($alerts.Count -eq 1) { Play-Sound } }
function Fmt-Dur($sec) {
    $ts = [TimeSpan]::FromSeconds([math]::Max(0, [math]::Ceiling($sec)))
    if ($ts.TotalHours -ge 1) { '{0}:{1:00}:{2:00}' -f [int][math]::Floor($ts.TotalHours), $ts.Minutes, $ts.Seconds }
    else { '{0:00}:{1:00}' -f $ts.Minutes, $ts.Seconds }
}
function Fmt-When([datetime]$d) {
    $today = (Get-Date).Date; $hm = $d.ToString('HH:mm')
    if ($d.Date -eq $today) { return "aujourd'hui à $hm" }
    if ($d.Date -eq $today.AddDays(1)) { return "demain à $hm" }
    return $d.ToString('ddd d MMM', $fr) + " à $hm"
}
function Parse-Dur([string]$s) {
    $total = 0; $pos = 0; $last = -1
    while ($pos -lt $s.Length) {
        $sub = $s.Substring($pos)
        $m = [regex]::Match($sub, '^\s*(\d+)\s*(heures?|h|minutes?|mins?|mn|m|secondes?|secs?|s)(?![a-zà-ÿ])\s*(?:et\s+)?', 'IgnoreCase')
        if ($m.Success) {
            $u = $m.Groups[2].Value.Substring(0, 1).ToLower()
            $mult = switch ($u) { 'h' { 3600 } 'm' { 60 } default { 1 } }
            $total += [int]$m.Groups[1].Value * $mult; $pos += $m.Length; $last = $mult; continue
        }
        $m = [regex]::Match($sub, '^\s*(\d+)(?![\d/:.,h])\s*')
        if ($m.Success -and $last -gt 1) { $total += [int]$m.Groups[1].Value * ($last / 60); $pos += $m.Length; $last = 0; continue }
        if ($m.Success -and $last -eq -1) { $total += [int]$m.Groups[1].Value * 60; $pos += $m.Length; $last = 0; continue }
        break
    }
    return @($total, $pos)
}
function Clean-Msg([string]$t) {
    $x = ($t -replace '\s+', ' ').Trim()
    for ($i = 0; $i -lt 4; $i++) { $x = ($x -replace "^(de |d'|d’|que |qu'|pour |à |a |: |- |le |, |et )", '').Trim() }
    $x = $x.Trim(' ', ',', '.', ':', '-')
    if (-not $x) { return 'Rappel' }
    return $x.Substring(0, 1).ToUpper() + $x.Substring(1)
}
function Cut([string]$t, $m) { return $t.Remove($m.Index, $m.Length).Insert($m.Index, ' ') }
function Parse-When([string]$s) {
    $now = Get-Date; $t = " $s "
    $m = [regex]::Match($t, '\bdans\s+', 'IgnoreCase')
    if ($m.Success) {
        $d = Parse-Dur $t.Substring($m.Index + $m.Length)
        if ($d[0] -gt 0) { $t = $t.Remove($m.Index, $m.Length + $d[1]); return @{ When = $now.AddSeconds($d[0]); Msg = (Clean-Msg $t) } }
    }
    $date = $null; $hasTime = $false; $hh = 9; $mm = 0; $weekday = $false
    $months = @{ janvier = 1; fevrier = 2; mars = 3; avril = 4; mai = 5; juin = 6; juillet = 7; aout = 8; septembre = 9; octobre = 10; novembre = 11; decembre = 12 }
    $m = [regex]::Match($t, '\b(?:le\s+)?(\d{1,2})[/.-](\d{1,2})(?:[/.-](\d{2,4}))?\b', 'IgnoreCase')
    if ($m.Success) {
        try {
            $yr = if ($m.Groups[3].Success) { [int]$m.Groups[3].Value } else { $now.Year }; if ($yr -lt 100) { $yr += 2000 }
            $date = [datetime]::new($yr, [int]$m.Groups[2].Value, [int]$m.Groups[1].Value)
            if (-not $m.Groups[3].Success -and $date -lt $now.Date) { $date = $date.AddYears(1) }
            $t = Cut $t $m
        } catch { $date = $null }
    }
    if (-not $date) {
        $m = [regex]::Match($t, '\b(?:le\s+)?(\d{1,2})(?:er)?\s+(janvier|f[eé]vrier|mars|avril|mai|juin|juillet|ao[uû]t|septembre|octobre|novembre|d[eé]cembre)(?:\s+(\d{4}))?', 'IgnoreCase')
        if ($m.Success) {
            try {
                $k = $m.Groups[2].Value.ToLower() -replace '[éè]', 'e' -replace 'û', 'u'
                $yr = if ($m.Groups[3].Success) { [int]$m.Groups[3].Value } else { $now.Year }
                $date = [datetime]::new($yr, $months[$k], [int]$m.Groups[1].Value)
                if (-not $m.Groups[3].Success -and $date -lt $now.Date) { $date = $date.AddYears(1) }
                $t = Cut $t $m
            } catch { $date = $null }
        }
    }
    if (-not $date) { $m = [regex]::Match($t, '\bapr[eè]s[- ]demain\b', 'IgnoreCase'); if ($m.Success) { $date = $now.Date.AddDays(2); $t = Cut $t $m } }
    if (-not $date) { $m = [regex]::Match($t, '\bdemain\b', 'IgnoreCase'); if ($m.Success) { $date = $now.Date.AddDays(1); $t = Cut $t $m } }
    if (-not $date) {
        $m = [regex]::Match($t, '\b(?:ce\s+|le\s+)?(lundi|mardi|mercredi|jeudi|vendredi|samedi|dimanche)(?:\s+prochain)?\b', 'IgnoreCase')
        if ($m.Success) {
            $idx = @('dimanche', 'lundi', 'mardi', 'mercredi', 'jeudi', 'vendredi', 'samedi').IndexOf($m.Groups[1].Value.ToLower())
            $date = $now.Date.AddDays(($idx - [int]$now.DayOfWeek + 7) % 7); $weekday = $true; $t = Cut $t $m
        }
    }
    $m = [regex]::Match($t, "\b(aujourd'hui|aujourd’hui|ce soir|ce matin|cet apr[eè]s-midi)", 'IgnoreCase')
    if ($m.Success) {
        if (-not $date) { $date = $now.Date }
        $w = $m.Groups[1].Value.ToLower()
        if ($w -eq 'ce soir') { $hh = 20; $hasTime = $true } elseif ($w -eq 'ce matin') { $hh = 9; $hasTime = $true } elseif ($w -like 'cet*') { $hh = 14; $hasTime = $true }
        $t = Cut $t $m
    }
    $m = [regex]::Match($t, '(?:\b[aà]\s+|\bvers\s+)?\b(\d{1,2})\s*(?:h|:)\s*(\d{2})?(?!\d)', 'IgnoreCase')
    if ($m.Success -and [int]$m.Groups[1].Value -lt 24) {
        $hh = [int]$m.Groups[1].Value; $mm = if ($m.Groups[2].Success) { [int]$m.Groups[2].Value } else { 0 }; $hasTime = $true; $t = Cut $t $m
    } else {
        $m = [regex]::Match($t, '(?:\b[aà]\s+|\bvers\s+)?\b(midi|minuit)\b', 'IgnoreCase')
        if ($m.Success) {
            $hh = if ($m.Groups[1].Value -eq 'midi') { 12 } else { 0 }; $mm = 0; $hasTime = $true
            if ($hh -eq 0 -and -not $date) { $date = $now.Date.AddDays(1) }
            $t = Cut $t $m
        }
    }
    if (-not $date -and -not $hasTime) { return $null }
    if (-not $date) { $when = $now.Date.AddHours($hh).AddMinutes($mm); if ($when -le $now) { $when = $when.AddDays(1) } }
    else {
        $when = $date.AddHours($hh).AddMinutes($mm)
        if ($weekday -and $when -le $now) { $when = $when.AddDays(7) }
        if (-not $hasTime -and $date -eq $now.Date -and $when -le $now) { $when = $now.AddHours(1) }
    }
    if ($when -le $now) { return @{ Past = $true } }
    return @{ When = $when; Msg = (Clean-Msg $t) }
}
function Handle-Say([string]$raw) {
    $raw = $raw.Trim(); if (-not $raw) { return }
    Log "> $raw"
    if ($raw -match '^(?:post-?it|colle|épingle|epingle)\s*(?:sur le bureau)?\s*:?\s*(.+)$') { $null = Add-Note $Matches[1] $true; Reply 'Post-it collé !' 'Déplace-le où tu veux · double-clic pour modifier' 5 'happy'; return }
    if ($raw -match '^(?:note|notes?\s*:|pense-?b[eê]te|ajoute une note)\s*:?\s*(.+)$' -and $raw -notmatch '^notes\s*$') { $n = Add-Note $Matches[1]; $S.notesUntil = (Get-Date).AddSeconds(6); Reply 'Noté !' $n.Text 5 'happy'; return }
    if ($raw -match '^(?:mes\s+)?notes\s*\??$') { if ($notes.Count) { $S.notesUntil = (Get-Date).AddSeconds(10); Reply "$($notes.Count) note(s)" 'Survole-moi pour les voir' 6 'happy' } else { Reply 'Aucune note' 'Essaie : « note : acheter du lait »' 6 'normal' }; return }
    if ($raw -match '^(?:efface|supprime|vide)\s+(?:les\s+|mes\s+)?notes\s*(faites|coch[ée]es)?') { if ($Matches[1]) { foreach ($x in @($notes | Where-Object Done)) { $notes.Remove($x); Close-PostIt $x.Id } } else { foreach ($x in @($notes)) { Close-PostIt $x.Id }; $notes.Clear() }; Save-Notes; Render-Notes; Reply 'Notes effacées' '' 4 'normal'; return }
    if ($raw -match '^(?:compte [aà] rebours|[ée]v[ée]nement|j-|jour j)\s*:?\s*(.+)$' -and $Matches[1] -match $DateRx) { Add-EventFrom $Matches[1]; return }
    if ($raw -match '^(?:mes\s+)?[ée]v[ée]nements\s*\??$') { if ($events.Count) { $i = 0; Reply "$($events.Count) événement(s)" (($events | Sort-Object Date | ForEach-Object { $i++; "$i. $($_.Label) ($([int]($_.Date - (Get-Date).Date).TotalDays) j)" }) -join ' · ') 10 'happy' } else { Reply 'Aucun événement' 'Essaie : « événement vacances le 20/12 »' 6 'normal' }; return }
    if ($raw -match '^(?:supprime|efface|annule)\s+(?:l.)?[ée]v[ée]nement\s*(\d+)') { $sorted = @($events | Sort-Object Date); $k = [int]$Matches[1]; if ($k -ge 1 -and $k -le $sorted.Count) { $events.Remove($sorted[$k - 1]); Save-Events; Reply 'Événement supprimé' $sorted[$k - 1].Label 4 'normal' } else { Reply 'Hmm…' "Pas d'événement n°$k" 4 'confused' }; return }
    if ($raw -match '^(chrono|chronom[eè]tre|lance (le |un )?chrono)\s*$') {
        if ($S.chronoStart) { Reply 'Chrono' (Fmt-Chrono ((Get-Date) - $S.chronoStart).TotalSeconds) 4 'happy' } else { $S.chronoStart = Get-Date; Reply 'Chrono lancé' 'Tape « stop » pour l''arrêter' 4 'happy' }; return }
    if ($raw -match '^(stop|arr[eê]te|pause)\s*(le\s+)?chrono' -or ($raw -match '^stop\s*$' -and $S.chronoStart)) {
        if ($S.chronoStart) { $el = ((Get-Date) - $S.chronoStart).TotalSeconds; $S.chronoStart = $null; Reply 'Chrono arrêté' (Fmt-Chrono $el) 10 'happy' } else { Reply 'Pas de chrono' 'Tape « chrono » pour en lancer un' 4 'normal' }; return }
    if ($raw -match '^(fin du |stop |arr[eê]te le |quitte le )(mode )?focus') { $S.focusUntil = [datetime]::MinValue; Reply 'Focus terminé' 'Bravo pour la concentration !' 5 'happy'; return }
    if ($raw -match '^(?:mode\s+)?focus\s*(.*)$') {
        $d = Parse-Dur (Words-ToDigits $Matches[1]); $sec = if ($d[0] -gt 0) { $d[0] } else { 25 * 60 }
        $S.focusUntil = (Get-Date).AddSeconds($sec); Reply 'Mode focus' "Je me fais discret jusqu'à $($S.focusUntil.ToString('HH:mm'))" 4 'think'; return }
    if ($raw -match '^(presse-?papiers?|mes copies|copies?|historique des copies|clipboard)\s*\??$') { Show-Clip; return }
    if ($raw -match '^(?:re)?copie\s*(\d+)$') { $k = [int]$Matches[1]; if ($k -ge 1 -and $k -le $clipItems.Count) { $txt = $clipItems[$k - 1]; try { [System.Windows.Clipboard]::SetText($txt); Reply 'Copié !' (Short $txt 60) 4 'happy' } catch { Reply 'Oups' 'Le presse-papiers est occupé, réessaie' 4 'confused' } } else { Reply 'Hmm…' "Pas de copie n°$k" 4 'confused' }; return }
    if ($raw -match '^(jeux|jouer|on joue|joue avec moi|mini-?jeux)\s*\??$') { Show-Games 'morpion'; return }
    if ($raw -match '^(morpion|tic-?tac-?toe)') { if ($raw -match '2|deux') { $GS.tttMode = '2j' } else { $GS.tttMode = 'nyx' }; Show-Games 'morpion'; return }
    if ($raw -match '^(chifoumi|pierre[- ]feuille[- ]ciseaux?|shifumi)') { Show-Games 'chifoumi'; return }
    if ($raw -match '^(devine (le|un) nombre|nombre myst[eè]re|juste prix)') { Show-Games 'devine'; return }
    if ($raw -match '^(r[ée]flexe|test de r[ée]flexe)') { Show-Games 'reflexe'; return }
    if ($raw -match '^(?:liste de )?courses?\s*:\s*(.+)$') { $n = Add-Courses $Matches[1]; Reply 'Ajouté aux courses' "$n article(s) · $($courses.Count) dans la liste" 4 'happy'; if ($script:coursesWin) { Render-Courses }; return }
    if ($raw -match '^(?:ma |la )?(?:liste de )?courses?\s*\??$') { Show-Courses; return }
    if ($raw -match '^(vide|efface) (la liste de |les |mes )?courses') { $courses.Clear(); Save-Courses; Reply 'Liste de courses vidée' '' 3 'normal'; return }
    if ($raw -match '^(?:ajoute (?:la |une )?)?playlist\s+(.+?)\s*[=:]\s*(\S+)\s*$') {
        $nm = $Matches[1].Trim().ToLower(); $lk = $Matches[2]
        if (-not (Convert-MusicLink $lk)) { Reply 'Lien non reconnu' 'Colle un lien Spotify, Deezer ou YouTube Music' 6 'confused'; return }
        $pl = Get-Playlists; $pl[$nm] = $lk; Save-Playlists $pl; Reply 'Playlist enregistrée' "« mets ma playlist $nm » pour l'ouvrir" 6 'happy'; return }
    if ($raw -match '^(?:mes\s+)?playlists\s*\??$') { $pl = Get-Playlists; if ($pl.Count) { Reply "$($pl.Count) playlist(s)" (@($pl.Keys) -join ' · ') 8 'happy' } else { Reply 'Aucune playlist' 'Ajoute-en une : « playlist chill = lien »' 7 'normal' }; return }
    if ($raw -match '^(?:mets|lance|joue|ouvre)\s+(?:ma|la|une)?\s*playlist\s+(.+)$') { Open-Playlist $Matches[1]; return }
    if ($raw -match '^(?:lance|ouvre|d[ée]marre)\s+(spotify|deezer|youtube music|apple music|la musique|ma musique)\s*$' -or $raw -match '^(?:mets|lance)\s+(?:de la|la|un peu de)\s+musique') { if ($S.title -and $S.status -ne 'None') { if ($S.status -ne 'Playing') { Media-Cmd 'play' }; Reply 'Musique !' '' 3 'happy' } else { Launch-Music }; return }
    if (Try-Random $raw) { return }
    if (Try-Convert $raw) { return }
    if (Try-Calc $raw) { return }
    if ($raw -match '^(capture|screen|photo)') { Reply 'Mode capture' 'Tu as 10 secondes pour faire ta capture (Win+Maj+S).' 10 'happy'; Start-SnapMode; return }
    if ($raw -match '^(r[eé]glages?|param[eè]tres?|th[eè]me|personnalis)') { Reply 'Personnalisation' 'La fenêtre de réglages est ouverte.' 4 'happy'; Show-Settings; return }
    if ($raw -match '^(aide|help|\?|commandes?|livre|que sais-tu faire)\s*\??$') {
        Reply 'Mon livre' 'Toutes mes commandes, chapitre par chapitre' 4 'happy'; Show-Book
    }
    elseif ($raw -match '^(?:annule|supprime|efface|enl[eè]ve|retire)\s+(?:le\s+)?rappel\s*(?:n°|no|num[eé]ro)?\s*(\d+)') {
        $n = [int]$Matches[1]
        if ($n -ge 1 -and $n -le $reminders.Count) { $r = $reminders[$n - 1]; $reminders.RemoveAt($n - 1); Save-Reminders; Reply 'Rappel supprimé' "$($r.Msg) · $(Fmt-When $r.When)" }
        else { Reply 'Hmm…' "Je n'ai pas de rappel n°$n. Tape « rappels » pour la liste." }
    }
    elseif ($raw -match '^(?:annule|supprime|efface)\s+(?:tous\s+)?(?:les\s+|mes\s+)?rappels') {
        $n = $reminders.Count; $reminders.Clear(); Save-Reminders; Reply 'Rappels effacés' "$n rappel(s) supprimé(s)."
    }
    elseif ($raw -match '^(?:annule|arr[eê]te|stop|supprime|coupe)\s*(?:le\s+|les\s+|mes\s+)?(?:minuteurs?|timers?|chronos?)?\s*$') {
        if ($alerts.Count -gt 0) { $null = $alerts.Dequeue() }
        $n = $timers.Count; $timers.Clear()
        if ($n -gt 0) { Reply 'Minuteur arrêté' "$n minuteur(s) annulé(s)." } else { Reply 'Ok' 'Aucun minuteur en cours.' }
    }
    elseif ($raw -match '^(?:mes\s+)?rappels\s*\??$|^liste') {
        if ($reminders.Count -eq 0) { Reply 'Aucun rappel' 'Essaie : rappel demain 18h appeler maman' }
        else {
            $i = 0
            $txt = ($reminders | Select-Object -First 4 | ForEach-Object { $i++; "$i. $($_.Msg) ($(Fmt-When $_.When))" }) -join ' · '
            Reply "$($reminders.Count) rappel(s)" $txt 10
        }
    }
    elseif ($raw -match '^(?:minuteur|timer|chrono|compte [aà] rebours)\s*(?:de\s+)?(.*)$') {
        $rest = $Matches[1]; $d = Parse-Dur $rest
        if ($d[0] -le 0) { Reply 'Combien de temps ?' 'Ex : minuteur 10 min · minuteur 1h30 pâtes' 5 'confused' }
        else {
            $label = ($rest.Substring($d[1]).Trim() -replace '^(pour|de|les?|la)\s+', '').Trim()
            $null = $timers.Add([pscustomobject]@{ End = (Get-Date).AddSeconds($d[0]); Label = $label })
            Reply 'Minuteur lancé' ((Fmt-Dur $d[0]) + $(if ($label) { " · $label" } else { '' }))
        }
    }
    elseif ($raw -match "^(?:rappelle[- ]?moi|rappel(?:le)?|n'oublie pas|noublie pas)\s*(.*)$") {
        $p = Parse-When $Matches[1]
        if (-not $p) { Reply 'Quand ça ?' 'Ex : rappel demain 18h sport · rappel 25/12 9h cadeau · rappel dans 20 min linge' 8 'confused' }
        elseif ($p.Past) { Reply 'Oups' 'Cette date est déjà passée.' 5 'confused' }
        else { $null = $reminders.Add([pscustomobject]@{ When = $p.When; Msg = $p.Msg }); Save-Reminders; Reply "C'est noté !" "$($p.Msg) · $(Fmt-When $p.When)" 6 'happy' }
    }
    elseif ($raw -match '^(?:quelle\s+)?heure|^date|^on est quel jour') { $n = Get-Date; Reply "Il est $($n.ToString('HH:mm'))" ($n.ToString('dddd d MMMM yyyy', $fr)) }
    elseif ($raw -match '^\s*\d' -and (Parse-Dur $raw)[0] -gt 0) { Handle-Say "minuteur $raw" }
    else { Handle-Intent $raw }
}

# ------------------------- Mini IA (comprend les phrases libres) -------------------------
$brainFile = Join-Path $dir 'intents.txt'
$myBrainFile = Join-Path $dataDir 'mes-phrases.txt'
if (-not (Test-Path $myBrainFile)) {
    $hdr = "# Tes phrases à toi pour la mini IA de Nyx (gardées même après une mise à jour)`r`n# Format :  intention | phrase      Exemple :  timer | lance la cuisson 10 min`r`n# Intentions : timer, reminder, list, note, event, play, pause, next, prev, time, help, hello, thanks, joke, goodnight…`r`n"
    [System.IO.File]::WriteAllText($myBrainFile, $hdr, (New-Object System.Text.UTF8Encoding($true)))
}
$script:brain = New-Object NyxBrain
try { if (Test-Path $brainFile) { $script:brain.Train($brainFile) }; $script:brain.Train($myBrainFile) } catch { Log "Cerveau : $_" }
Log "Cerveau : $($script:brain.Examples) phrases apprises."

function Words-ToDigits([string]$s) {
    $nums = @{ 'un' = 1; 'une' = 1; 'deux' = 2; 'trois' = 3; 'quatre' = 4; 'cinq' = 5; 'six' = 6; 'sept' = 7; 'huit' = 8; 'neuf' = 9; 'dix' = 10; 'onze' = 11; 'douze' = 12; 'quinze' = 15; 'vingt' = 20; 'trente' = 30; 'quarante' = 40; 'cinquante' = 50 }
    $s = [regex]::Replace($s, "\b(une|un)\s+demi[- ]heure\b", '30 min', 'IgnoreCase')
    $s = [regex]::Replace($s, "\bdemi[- ]heure\b", '30 min', 'IgnoreCase')
    $s = [regex]::Replace($s, "\b(un|1)\s+quart d'heure\b", '15 min', 'IgnoreCase')
    $s = [regex]::Replace($s, "\btrois quarts? d'heure\b", '45 min', 'IgnoreCase')
    return [regex]::Replace($s, '\b(une?|deux|trois|quatre|cinq|six|sept|huit|neuf|dix|onze|douze|quinze|vingt|trente|quarante|cinquante)\s+(?=(heures?|h\b|minutes?|mins?|mn|secondes?|secs?))', { param($m) "$($nums[$m.Groups[1].Value.ToLower()]) " }, 'IgnoreCase')
}
function Find-Dur([string]$s) {
    foreach ($m in [regex]::Matches($s, '\d+')) {
        $d = Parse-Dur $s.Substring($m.Index)
        $after = $s.Substring($m.Index)
        if ($d[0] -gt 0 -and $after -match '^\d+\s*(h|heures?|m|mn|mins?|minutes?|s|secs?|secondes?)(?![a-zà-ÿ])|^\d+\s*h\d') { return @($d[0], $m.Index, $d[1]) }
    }
    foreach ($m in [regex]::Matches($s, '\d+')) { $d = Parse-Dur $s.Substring($m.Index); if ($d[0] -gt 0) { return @($d[0], $m.Index, $d[1]) } }
    return $null
}
$Jokes = @(
    @('Pourquoi les plongeurs plongent en arrière ?', 'Parce que sinon ils tombent dans le bateau.'),
    @("Qu'est-ce qu'un crocodile qui surveille la pharmacie ?", 'Un Lacoste garde.'),
    @('Que dit une imprimante dans l''eau ?', 'J''ai papier.'),
    @('Pourquoi les poissons détestent l''ordinateur ?', 'À cause du net.'),
    @("Qu'est-ce qui est jaune et qui attend ?", 'Jonathan.')
)
function Pick($arr) { $arr[$rnd.Next($arr.Count)] }

function Handle-Intent([string]$raw) {
    $conf = 0.0
    $it = $script:brain.Predict($raw, [ref]$conf)
    Log ("IA : « $raw » → $it ({0:P0})" -f $conf)
    $chatOn = (N 'ChatEnabled') -gt 0
    if (-not $it -or $conf -lt 0.42 -or ($chatOn -and $raw.Trim().EndsWith('?') -and $conf -lt 0.7 -and $it -notin @('time', 'list', 'help'))) {
        if ($chatOn) { Ask-Brain $raw; return }
        Reply "Je n'ai pas compris" 'Tape « aide », ou ajoute cette phrase dans intents.txt pour me l''apprendre.' 6 'confused'; return
    }
    switch ($it) {
        'timer' {
            $txt = Words-ToDigits $raw
            $f = Find-Dur $txt
            if (-not $f) { Reply 'Combien de temps ?' 'Ex : « mets un minuteur de 10 min pour les pâtes »' 6 'confused'; return }
            $label = $txt.Remove($f[1], $f[2])
            $label = [regex]::Replace($label, "\b(mets?|met|lance[sz]?|fais|fait|moi|un|une|le|la|les|minuteur|timer|chrono|compte|à|a|rebours|dans|de|du|des|pour|stp|svp|s'il|te|plait|plaît|truc|alarme|sonner?|qui|quand|tu|peux|peut|réveille|reveille|préviens|previens|dis|j'ai|besoin|d'un|d'une|sont|passées|passees|petite|petit)\b", ' ', 'IgnoreCase')
            $label = ($label -replace "[^\p{L}\p{N}' ]", ' ' -replace '\s+', ' ').Trim()
            $null = $timers.Add([pscustomobject]@{ End = (Get-Date).AddSeconds($f[0]); Label = $label })
            Reply 'Minuteur lancé' ((Fmt-Dur $f[0]) + $(if ($label) { " · $label" } else { '' })) 5 'happy'
        }
        'reminder' {
            $txt = Words-ToDigits $raw
            $txt = [regex]::Replace($txt, "^\s*(fais[- ]moi penser (à|a|au|aux)|fait[- ]moi penser (à|a)|rappelle[- ]?moi|rappel|n'oublie pas( de me dire)?|il faut que je|faut que je|je dois|préviens[- ]moi|previens[- ]moi|dis[- ]moi( de)?|note que|souviens[- ]toi que|ajoute un rappel|mets un rappel( pour)?)\s*", '', 'IgnoreCase')
            $p = Parse-When $txt
            if (-not $p) { Reply 'Quand ça ?' 'Ex : « fais-moi penser à appeler Léa demain 18h »' 8 'confused' }
            elseif ($p.Past) { Reply 'Oups' 'Cette date est déjà passée.' 5 'confused' }
            else { $null = $reminders.Add([pscustomobject]@{ When = $p.When; Msg = $p.Msg }); Save-Reminders; Reply "C'est noté !" "$($p.Msg) · $(Fmt-When $p.When)" 6 'happy' }
        }
        'note' { $txt = [regex]::Replace($raw, "^\s*(note|écris|ecris|ajoute une note|garde en tête|garde en tete|retiens|pense-bête|pense bete)\s*(que|:)?\s*", '', 'IgnoreCase'); $n = Add-Note $txt; if ($n) { $S.notesUntil = (Get-Date).AddSeconds(6); Reply 'Noté !' $n.Text 5 'happy' } }
        'event' { Add-EventFrom (Words-ToDigits $raw) }
        'list' { Handle-Say 'rappels' }
        'cancel_timer' { Handle-Say 'annule minuteur' }
        'clear_reminders' { Handle-Say 'efface les rappels' }
        'delete_reminder' { if ($raw -match '(\d+)') { Handle-Say "supprime rappel $($Matches[1])" } else { Handle-Say 'rappels' } }
        'time' { Handle-Say 'heure' }
        'help' { Handle-Say 'aide' }
        'settings' { Handle-Say 'réglages' }
        'capture' { Handle-Say 'capture' }
        'play' { if (-not $S.title -or $S.status -eq 'None') { Launch-Music } elseif ($S.status -ne 'Playing') { Media-Cmd 'play'; Reply 'Musique !' '' 3 'happy' } else { Reply 'Ça joue déjà !' '' 3 'happy' } }
        'pause' { if ($S.status -eq 'Playing') { Media-Cmd 'toggle' }; Reply 'Pause' '' 3 'normal' }
        'next' { Media-Cmd 'next'; Reply 'Suivante !' '' 3 'happy' }
        'prev' { Media-Cmd 'prev'; Reply 'On revient en arrière' '' 3 'normal' }
        'hello' { Reply (Pick @('Coucou !', 'Salut toi !', 'Hey !', 'Yo !')) (Pick @('Besoin de quelque chose ?', 'Je suis là.', 'Tape « aide » si tu veux.')) 5 'happy' }
        'thanks' { Reply (Pick @('Avec plaisir !', 'De rien !', 'Toujours là pour toi.')) '' 3 'love' }
        'howareyou' { Reply (Pick @('Ça va super !', 'Tranquille, et toi ?', 'Au top, merci !')) (Pick @('Je surveille ta musique.', 'Prêt à t''aider.', '')) 5 'happy' }
        'who' { Reply "Moi c'est $($T.Name) !" 'Ton petit compagnon : musique, minuteurs et rappels.' 6 'happy' }
        'goodnight' { Reply (Pick @('Bonne nuit !', 'Dors bien !', 'À demain !')) 'Je veille sur tes rappels.' 5 'sleep' }
        'joke' { $j = Pick $Jokes; Reply $j[0] $j[1] 9 'happy' }
        'love' { Reply (Pick @('Oh, merci…', 'Toi aussi !', 'Je rougis.')) '' 4 'love' }
        default { Reply "Je n'ai pas compris" 'Tape « aide » pour voir les commandes.' 5 'confused' }
    }
}

# ------------------------- Cerveau local (Ollama) : discussion uniquement -------------------------
# Tout reste sur ce PC (http://localhost:11434). Aucune action sur l'ordinateur : il ne fait que répondre du texte.
Add-Type -AssemblyName System.Net.Http
$script:http = New-Object System.Net.Http.HttpClient
$script:http.Timeout = [TimeSpan]::FromSeconds(90)
$chatHistory = New-Object System.Collections.ArrayList
$S.askTask = $null; $S.askText = ''
$S.ollamaProc = $null; $S.pendingAsk = $null; $S.wakeDeadline = [datetime]::MinValue; $S.lastChat = [datetime]::MinValue; $S.wakeTick = 0
function Test-Ollama {
    $c = New-Object System.Net.Sockets.TcpClient
    try { $ok = $c.ConnectAsync('127.0.0.1', 11434).Wait(120) -and $c.Connected } catch { $ok = $false }
    $c.Close(); return $ok
}
function Start-Ollama {
    $exe = Join-Path $env:LOCALAPPDATA 'Programs\Ollama\ollama.exe'
    if (-not (Test-Path $exe)) { $cmd = Get-Command ollama -ErrorAction SilentlyContinue; if ($cmd) { $exe = $cmd.Source } else { return $false } }
    $S.ollamaProc = Start-Process -FilePath $exe -ArgumentList 'serve' -WindowStyle Hidden -PassThru
    Log "Ollama lancé par Nyx (pid $($S.ollamaProc.Id))."
    return $true
}
function Stop-Ollama {
    $pr = $S.ollamaProc; if (-not $pr) { return }
    $S.ollamaProc = $null
    try {
        Get-CimInstance Win32_Process -Filter "ParentProcessId=$($pr.Id)" | ForEach-Object { Stop-Process -Id $_.ProcessId -Force -ErrorAction SilentlyContinue }
        Stop-Process -Id $pr.Id -Force -ErrorAction SilentlyContinue
        Log 'Ollama fermé par Nyx (inactif).'
    } catch { Log "Fermeture Ollama : $_" }
}
# Si un ancien Nyx a lancé Ollama puis a été redémarré, on le récupère pour pouvoir le refermer
try {
    Get-CimInstance Win32_Process -Filter "Name='ollama.exe'" | Where-Object { $_.CommandLine -match '\sserve\s*$' -and -not (Get-Process -Id $_.ParentProcessId -ErrorAction SilentlyContinue) } |
        Select-Object -First 1 | ForEach-Object { $S.ollamaProc = Get-Process -Id $_.ProcessId; $S.lastChat = Get-Date }
} catch {}
function Ask-Brain([string]$text) {
    if ($S.askTask -or $S.pendingAsk) { Reply 'Une seconde…' 'Je réfléchis encore à ta question d''avant.' 4 'think'; return }
    $S.lastChat = Get-Date
    if ((N 'OllamaAuto') -gt 0 -and -not (Test-Ollama)) {
        if (Start-Ollama) {
            $S.pendingAsk = $text; $S.wakeDeadline = (Get-Date).AddSeconds(40)
            Reply 'Je me réveille…' '' 45 'sleep'; return
        }
        Reply 'Ollama introuvable' 'Installe-le (gratuit) : ollama.com' 8 'confused'; return
    }
    Send-Brain $text
}
function Send-Brain([string]$text) {
    $sys = "Tu es $($T.Name), un petit compagnon mignon qui vit en haut de l'écran de l'utilisateur. " +
        "Tu réponds toujours en français, en UNE phrase courte (maximum 120 caractères, jamais plus), avec un ton amical et un peu taquin. " +
        "Tu ne peux rien faire sur l'ordinateur et tu n'as pas internet : pour la météo, l'actualité ou les infos en direct, dis-le simplement en une phrase. Pour les minuteurs, rappels et la musique, l'utilisateur peut taper « aide »."
    # Ce que Nyx sait (reste sur ce PC) : date, rappels, minuteurs, musique
    $now = Get-Date
    $ctx = "Nous sommes le $($now.ToString('dddd d MMMM yyyy', $fr)), il est $($now.ToString('HH:mm')). "
    if ($reminders.Count -gt 0) {
        $ctx += 'Rappels de l''utilisateur : ' + (($reminders | Select-Object -First 6 | ForEach-Object { "$($_.Msg) ($(Fmt-When $_.When))" }) -join ' ; ') + '. '
    } else { $ctx += 'L''utilisateur n''a aucun rappel enregistré. ' }
    if ($timers.Count -gt 0) { $ctx += 'Minuteurs en cours : ' + (($timers | ForEach-Object { "$(Fmt-Dur ($_.End - $now).TotalSeconds) restantes$(if ($_.Label) { " ($($_.Label))" })" }) -join ' ; ') + '. ' }
    if ($S.title) { $ctx += "Musique en cours : $($S.title) de $($S.artist) ($($S.status)). " }
    $sys += " Voici ce que tu sais (utilise-le pour répondre, n'invente rien d'autre) : $ctx"
    $msgs = @(@{ role = 'system'; content = $sys })
    foreach ($m in $chatHistory) { $msgs += $m }
    $msgs += @{ role = 'user'; content = $text }
    $body = @{ model = $T.ChatModel; stream = $false; keep_alive = '2m'; messages = $msgs; options = @{ num_predict = 60; temperature = 0.7 } } | ConvertTo-Json -Depth 6 -Compress
    $content = New-Object System.Net.Http.StringContent($body, [System.Text.Encoding]::UTF8, 'application/json')
    $S.askText = $text
    $S.askTask = $script:http.PostAsync('http://localhost:11434/api/chat', $content)
    Reply 'Je réfléchis…' '' 120 'think'
}
function Check-Brain {
    $now = Get-Date
    if ($S.pendingAsk) {
        $S.wakeTick++
        if ($S.wakeTick % 3 -eq 0 -and (Test-Ollama)) { $q = $S.pendingAsk; $S.pendingAsk = $null; Send-Brain $q }
        elseif ($now -gt $S.wakeDeadline) { $S.pendingAsk = $null; Reply 'Mon cerveau ne démarre pas' 'Réessaie dans un instant.' 6 'confused' }
        return
    }
    if ($S.ollamaProc -and -not $S.askTask -and ($now - $S.lastChat).TotalMinutes -ge (N 'OllamaIdle')) { Stop-Ollama }
    $task = $S.askTask
    if (-not $task -or -not $task.IsCompleted) { return }
    $S.askTask = $null
    try {
        if ($task.IsFaulted -or $task.IsCanceled) { throw 'injoignable' }
        $resp = $task.Result
        if (-not $resp.IsSuccessStatusCode) {
            $err = $resp.Content.ReadAsStringAsync().Result
            if ($err -match 'not found') { Reply 'Il me manque mon cerveau' "Tape dans un terminal : ollama pull $($T.ChatModel)" 10 'confused'; return }
            throw "HTTP $([int]$resp.StatusCode)"
        }
        $json = $resp.Content.ReadAsStringAsync().Result | ConvertFrom-Json
        $answer = ([string]$json.message.content -replace '\s+', ' ').Trim()
        if (-not $answer) { $answer = '…' }
        $S.lastChat = Get-Date
        $null = $chatHistory.Add(@{ role = 'user'; content = $S.askText }); $null = $chatHistory.Add(@{ role = 'assistant'; content = $answer })
        while ($chatHistory.Count -gt 6) { $chatHistory.RemoveAt(0) }
        Reply $T.Name $answer ([math]::Min(20, 4 + $answer.Length / 14)) 'happy'
    } catch {
        Log "Cerveau local : $_"
        Reply 'Mon cerveau est éteint' 'Installe Ollama (gratuit, ollama.com) pour discuter avec moi.' 8 'sleep'
    }
}

# ------------------------- Notes, post-it et événements -------------------------
$notesFile = Join-Path $dataDir 'notes.json'; $eventsFile = Join-Path $dataDir 'events.json'; $memFile = Join-Path $dataDir 'memory.json'
$notes = New-Object System.Collections.ArrayList
$events = New-Object System.Collections.ArrayList
$memory = @{ lastGreet = '' }
try { if (Test-Path $notesFile) { foreach ($n in @(Get-Content $notesFile -Raw -Encoding UTF8 | ConvertFrom-Json)) { if ($n.Text) { $null = $notes.Add([pscustomobject]@{ Id = [string]$n.Id; Text = [string]$n.Text; Done = [bool]$n.Done; Pinned = [bool]$n.Pinned; X = $n.X; Y = $n.Y; Color = [string]$n.Color }) } } } } catch { Log "Notes : $_" }
try { if (Test-Path $eventsFile) { foreach ($e in @(Get-Content $eventsFile -Raw -Encoding UTF8 | ConvertFrom-Json)) { if ($e.Label) { $null = $events.Add([pscustomobject]@{ Label = [string]$e.Label; Date = [datetime]::Parse($e.Date, $inv).Date }) } } } } catch { Log "Événements : $_" }
try { if (Test-Path $memFile) { $m = Get-Content $memFile -Raw -Encoding UTF8 | ConvertFrom-Json; if ($m.lastGreet) { $memory.lastGreet = [string]$m.lastGreet }; if ($m.reflexBest) { $memory.reflexBest = [int]$m.reflexBest }; if ($null -ne $m.posX) { $memory.posX = [double]$m.posX; $memory.posY = [double]$m.posY } } } catch {}
function Save-Notes { [System.IO.File]::WriteAllText($notesFile, (ConvertTo-Json -InputObject @($notes) -Depth 3), $utf8) }
function Save-Events { $data = @($events | Sort-Object Date | ForEach-Object { @{ Label = $_.Label; Date = $_.Date.ToString('yyyy-MM-dd') } }); [System.IO.File]::WriteAllText($eventsFile, (ConvertTo-Json -InputObject $data -Depth 3), $utf8) }
function Save-Memory { [System.IO.File]::WriteAllText($memFile, (ConvertTo-Json -InputObject $memory), $utf8) }
function Get-NoteById($id) { foreach ($n in $notes) { if ($n.Id -eq $id) { return $n } }; $null }

$PostColors = [ordered]@{
    jaune = @('#FFE97A', '#3A3000'); rose = @('#FFB8CB', '#4A1020'); bleu = @('#AEDBFF', '#0A2A4A')
    vert = @('#BDF2B4', '#103A10'); violet = @('#DCC8FF', '#2A1450'); verre = @('#14141A', '#FFFFFF')
}
function Add-Note([string]$text, [bool]$pin = $false) {
    $text = $text.Trim(); if (-not $text) { return $null }
    $n = [pscustomobject]@{ Id = [guid]::NewGuid().ToString('N').Substring(0, 8); Text = ($text.Substring(0, 1).ToUpper() + $text.Substring(1)); Done = $false; Pinned = $pin; X = $null; Y = $null; Color = $T.PostItColor }
    $null = $notes.Add($n); Save-Notes; Render-Notes
    if ($pin) { Show-PostIt $n }
    return $n
}

# ---- Panneau des notes (sous la pastille) ----
function New-Glyph($code, $size = 11) {
    $g = New-Object System.Windows.Controls.TextBlock; $g.Text = [string][char]$code; $g.FontFamily = New-Object System.Windows.Media.FontFamily 'Segoe MDL2 Assets'
    $g.FontSize = $size; $g.Foreground = $subBr; $g.VerticalAlignment = 'Center'; $g.Cursor = 'Hand'; $g.Padding = New-Object System.Windows.Thickness(5, 3, 5, 3)
    $g.Background = Br '#000000' 0.004
    $g.Add_MouseEnter({ param($s2, $e2) $s2.Foreground = $textBr }); $g.Add_MouseLeave({ param($s2, $e2) $s2.Foreground = $subBr })
    $g
}
function Render-Notes {
    $L = $U.NotesList; $L.Children.Clear()
    $hd = New-Object System.Windows.Controls.TextBlock; $hd.Text = "Notes · $($notes.Count)"; $hd.FontSize = 11; $hd.Foreground = $subBr; $hd.Margin = New-Object System.Windows.Thickness(2, 0, 0, 4)
    $null = $L.Children.Add($hd)
    foreach ($n in $notes) {
        $row = New-Object System.Windows.Controls.DockPanel; $row.Margin = New-Object System.Windows.Thickness(0, 1, 0, 1); $row.LastChildFill = $true
        $ck = New-Object System.Windows.Controls.Border; $ck.Width = 14; $ck.Height = 14; $ck.CornerRadius = New-Object System.Windows.CornerRadius(7)
        $ck.BorderThickness = New-Object System.Windows.Thickness(1.5); $ck.BorderBrush = $(if ($n.Done) { $accent } else { $subBr })
        $ck.Background = $(if ($n.Done) { $accent } else { Br '#000000' 0.004 }); $ck.Margin = New-Object System.Windows.Thickness(2, 0, 8, 0); $ck.Cursor = 'Hand'; $ck.Tag = $n.Id
        $ck.Add_MouseLeftButtonUp({ param($s2, $e2) $x = Get-NoteById $s2.Tag; if ($x) { $x.Done = -not $x.Done; Save-Notes; Render-Notes; Update-PostIt $x }; $e2.Handled = $true })
        [System.Windows.Controls.DockPanel]::SetDock($ck, 'Left')
        $del = New-Glyph 0xE711 9; $del.Tag = $n.Id; $del.ToolTip = 'Supprimer'
        $del.Add_MouseLeftButtonUp({ param($s2, $e2) $x = Get-NoteById $s2.Tag; if ($x) { $notes.Remove($x); Close-PostIt $x.Id; Save-Notes; Render-Notes }; $e2.Handled = $true })
        [System.Windows.Controls.DockPanel]::SetDock($del, 'Right')
        $pin = New-Glyph $(if ($n.Pinned) { 0xE77A } else { 0xE718 }) 11; $pin.Tag = $n.Id; $pin.ToolTip = $(if ($n.Pinned) { 'Retirer du bureau' } else { 'Coller sur le bureau' })
        if ($n.Pinned) { $pin.Foreground = $accent }
        $pin.Add_MouseLeftButtonUp({ param($s2, $e2) $x = Get-NoteById $s2.Tag; if ($x) { $x.Pinned = -not $x.Pinned; Save-Notes; if ($x.Pinned) { Show-PostIt $x } else { Close-PostIt $x.Id }; Render-Notes }; $e2.Handled = $true })
        [System.Windows.Controls.DockPanel]::SetDock($pin, 'Right')
        $tx = New-Object System.Windows.Controls.TextBlock; $tx.Text = $n.Text; $tx.TextWrapping = 'Wrap'; $tx.FontSize = 13; $tx.Foreground = $textBr; $tx.VerticalAlignment = 'Center'
        if ($n.Done) { $tx.TextDecorations = [System.Windows.TextDecorations]::Strikethrough; $tx.Opacity = 0.5 }
        $null = $row.Children.Add($ck); $null = $row.Children.Add($del); $null = $row.Children.Add($pin); $null = $row.Children.Add($tx)
        $null = $L.Children.Add($row)
    }
}

# ---- Post-it sur le bureau ----
$postWins = @{}
$postXaml = @'
<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation" xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"
        WindowStyle="None" AllowsTransparency="True" Background="Transparent" ShowInTaskbar="False" Topmost="False"
        ResizeMode="NoResize" SizeToContent="Height" Width="210" ShowActivated="False" Title="Post-it">
  <Border x:Name="Card" CornerRadius="12" Padding="12,8,10,12" Margin="10" Cursor="SizeAll">
    <Border.Effect><DropShadowEffect BlurRadius="14" ShadowDepth="3" Opacity="0.3" Direction="270"/></Border.Effect>
    <StackPanel>
      <DockPanel>
        <TextBlock x:Name="Close" DockPanel.Dock="Right" Text="&#xE711;" FontFamily="Segoe MDL2 Assets" FontSize="9" Cursor="Hand" Opacity="0.55" Padding="4" Background="#01000000"/>
        <TextBlock x:Name="Swap" DockPanel.Dock="Right" Text="&#xE790;" FontFamily="Segoe MDL2 Assets" FontSize="11" Cursor="Hand" Opacity="0.55" Padding="4" Background="#01000000" Margin="0,0,2,0"/>
        <TextBlock x:Name="Check" DockPanel.Dock="Right" Text="&#xE73E;" FontFamily="Segoe MDL2 Assets" FontSize="11" Cursor="Hand" Opacity="0.55" Padding="4" Background="#01000000" Margin="0,0,2,0"/>
        <TextBlock Text=""/>
      </DockPanel>
      <TextBlock x:Name="Txt" TextWrapping="Wrap" FontSize="14" FontFamily="Segoe UI" Margin="2,2,2,0"/>
      <TextBox x:Name="Edit" Visibility="Collapsed" TextWrapping="Wrap" AcceptsReturn="False" FontSize="14" BorderThickness="0" Background="#22000000" Padding="2"/>
    </StackPanel>
  </Border>
</Window>
'@
function Paint-PostIt($w, $n) {
    $c = $PostColors[$n.Color]; if (-not $c) { $c = $PostColors['jaune'] }
    $card = $w.FindName('Card'); $fg = Br $c[1]
    if ($n.Color -eq 'verre') { $card.Background = Br $c[0] 0.78; $card.BorderBrush = GradStops 0 0 1 1 @(@('#FFFFFF', 0.5, 0), @('#FFFFFF', 0.08, 0.5), @('#FFFFFF', 0.3, 1)); $card.BorderThickness = New-Object System.Windows.Thickness(1) }
    else { $card.Background = Br $c[0]; $card.BorderThickness = New-Object System.Windows.Thickness(0) }
    foreach ($nm in 'Txt', 'Close', 'Swap', 'Check', 'Edit') { $w.FindName($nm).Foreground = $fg }
    $tb = $w.FindName('Txt'); $tb.Text = $n.Text
    if ($n.Done) { $tb.TextDecorations = [System.Windows.TextDecorations]::Strikethrough; $tb.Opacity = 0.55 } else { $tb.TextDecorations = $null; $tb.Opacity = 1 }
}
function Update-PostIt($n) { $w = $postWins[$n.Id]; if ($w) { Paint-PostIt $w $n } }
function Close-PostIt($id) { $w = $postWins[$id]; if ($w) { $postWins.Remove($id); $w.Close() } }
function Commit-PostItEdit($s2) {
    $pw = [System.Windows.Window]::GetWindow($s2); $x = Get-NoteById $s2.Tag
    if ($x -and $s2.Text.Trim()) { $x.Text = $s2.Text.Trim(); Save-Notes; Render-Notes }
    $s2.Visibility = 'Collapsed'; $pw.FindName('Txt').Visibility = 'Visible'; if ($x) { Paint-PostIt $pw $x }
}
function Show-PostIt($n) {
    if ($postWins[$n.Id]) { return }
    try {
        $w = [Windows.Markup.XamlReader]::Parse($postXaml); $w.Tag = $n.Id
        $sw = [System.Windows.SystemParameters]::PrimaryScreenWidth
        if ($null -eq $n.X) { $k = $postWins.Count; $n.X = $sw - 260 - ($k % 4) * 30; $n.Y = 120 + ($k % 4) * 40; Save-Notes }
        $w.Left = [double]$n.X; $w.Top = [double]$n.Y
        Paint-PostIt $w $n
        $card = $w.FindName('Card'); $card.Tag = $n.Id
        $card.Add_MouseLeftButtonDown({ param($s2, $e2)
            $pw = [System.Windows.Window]::GetWindow($s2); $x = Get-NoteById $s2.Tag
            if ($e2.ClickCount -ge 2) {
                $ed = $pw.FindName('Edit'); $ed.Text = $x.Text; $ed.Visibility = 'Visible'; $pw.FindName('Txt').Visibility = 'Collapsed'
                $pw.Activate() | Out-Null; $ed.Focus() | Out-Null; $ed.SelectAll(); return
            }
            try { $pw.DragMove() } catch {}
            if ($x) { $x.X = [int]$pw.Left; $x.Y = [int]$pw.Top; Save-Notes }
        })
        $ed = $w.FindName('Edit'); $ed.Tag = $n.Id
        $ed.Add_KeyDown({ param($s2, $e2) if ($e2.Key -eq 'Return') { Commit-PostItEdit $s2; $e2.Handled = $true } elseif ($e2.Key -eq 'Escape') { $s2.Visibility = 'Collapsed'; [System.Windows.Window]::GetWindow($s2).FindName('Txt').Visibility = 'Visible' } })
        $ed.Add_LostKeyboardFocus({ param($s2, $e2) if ($s2.Visibility -eq 'Visible') { Commit-PostItEdit $s2 } })
        foreach ($nm in 'Close', 'Swap', 'Check') {
            $b = $w.FindName($nm); $b.Tag = @($nm, $n.Id)
            $b.Add_MouseEnter({ param($s2, $e2) $s2.Opacity = 1 }); $b.Add_MouseLeave({ param($s2, $e2) $s2.Opacity = 0.55 })
            $b.Add_MouseLeftButtonDown({ param($s2, $e2) $e2.Handled = $true })
            $b.Add_MouseLeftButtonUp({ param($s2, $e2)
                $x = Get-NoteById $s2.Tag[1]; if (-not $x) { return }
                switch ($s2.Tag[0]) {
                    'Close' { $x.Pinned = $false; Close-PostIt $x.Id }
                    'Check' { $x.Done = -not $x.Done; Update-PostIt $x }
                    'Swap' { $keys = @($PostColors.Keys); $i = [array]::IndexOf($keys, $x.Color); $x.Color = $keys[($i + 1) % $keys.Count]; Update-PostIt $x }
                }
                Save-Notes; Render-Notes; $e2.Handled = $true })
        }
        $postWins[$n.Id] = $w
        $w.Show()
    } catch { Log "Post-it : $_" }
}

# ---- Événements (J-x) ----
function Event-Text {
    $today = (Get-Date).Date
    $next = $events | Where-Object { $_.Date -ge $today } | Sort-Object Date | Select-Object -First 1
    if (-not $next) { return $null }
    $d = [int]($next.Date - $today).TotalDays
    return [pscustomobject]@{ Short = $(if ($d -eq 0) { 'Jour J' } else { "J-$d" }); Long = $(if ($d -eq 0) { "$($next.Label) : c'est aujourd'hui !" } elseif ($d -eq 1) { "$($next.Label) : demain !" } else { "$($next.Label) dans $d jours" }) }
}
$DateRx = '\d{1,2}[/.-]\d{1,2}|janvier|f[eé]vrier|mars|avril|mai|juin|juillet|ao[uû]t|septembre|octobre|novembre|d[eé]cembre|demain|lundi|mardi|mercredi|jeudi|vendredi|samedi|dimanche'
function Add-EventFrom([string]$text) {
    $text = [regex]::Replace($text, "^\s*(compte les jours (jusqu'au|avant)|combien de jours (avant|jusqu'au)|j-combien (avant)?|c'est quand)\s*", '', 'IgnoreCase')
    $p = Parse-When $text
    if (-not $p -or $p.Past) { Reply 'Quelle date ?' 'Ex : « événement vacances le 20/12 »' 6 'confused'; return }
    $label = ($p.Msg -replace "^(les?|la|l'|mon|ma|mes|du|de|c'est)\s+", '' -replace "\s+(c'est|est|sont)$", '').Trim()
    if (-not $label -or $label -eq 'Rappel') { $label = 'Événement' }
    $label = $label.Substring(0, 1).ToUpper() + $label.Substring(1)
    $null = $events.Add([pscustomobject]@{ Label = $label; Date = $p.When.Date }); Save-Events
    $d = [int]($p.When.Date - (Get-Date).Date).TotalDays
    Reply 'Compte à rebours lancé' "$label · J-$d" 6 'happy'
}

# ---- Bonjour du matin ----
function Try-Greet($now, $idleMin) {
    $today = $now.ToString('yyyy-MM-dd')
    if ($memory.lastGreet -eq $today -or $now.Hour -lt 5 -or $idleMin -gt 1) { return }
    $memory.lastGreet = $today; Save-Memory
    $hi = if ($now.Hour -lt 12) { 'Bonjour !' } elseif ($now.Hour -lt 18) { 'Salut !' } else { 'Bonsoir !' }
    $todayRem = @($reminders | Where-Object { $_.When.Date -eq $now.Date })
    $parts = @($now.ToString('dddd d MMMM', $fr))
    if ($todayRem.Count -gt 0) { $parts += "$($todayRem.Count) rappel(s) : " + (($todayRem | Select-Object -First 2 | ForEach-Object { "$($_.Msg) à $($_.When.ToString('HH:mm'))" }) -join ', ') }
    else { $parts += 'rien de prévu aujourd''hui' }
    $ev = Event-Text; if ($ev) { $parts += $ev.Long }
    $parts += $(switch ($Day.Kind) { 'joueur' { 'je suis en pleine forme aujourd''hui !' } 'fatigué' { 'je suis un peu fatigué aujourd''hui…' } default { 'tranquille aujourd''hui' } })
    Reply $hi ($parts -join ' · ') 10 'happy'
    if ($ev -and $ev.Short -eq 'Jour J') { Confetti 50 }
}

# ---- Texte qui s'écrit tout seul ----
$S.twTarget = ''; $S.twPos = 0
$twTimer = New-Object System.Windows.Threading.DispatcherTimer
$twTimer.Interval = [TimeSpan]::FromMilliseconds(22)
$twTimer.Add_Tick({
    $S.twPos = [math]::Min($S.twTarget.Length, $S.twPos + 2)
    $U.L2.Text = $S.twTarget.Substring(0, $S.twPos)
    if ($S.twPos -ge $S.twTarget.Length) { $twTimer.Stop() }
})
function Set-L2([string]$txt, [bool]$anim) {
    if ($txt -eq $S.twTarget) { return }
    $S.twTarget = $txt
    if (-not $anim -or -not $txt -or (N 'Typewriter') -le 0) { $twTimer.Stop(); $U.L2.Text = $txt; return }
    $S.twPos = 0; $U.L2.Text = ''; $twTimer.Start()
}

# ------------------------- Personnalité du jour -------------------------
function Get-DayMood {
    $d = Get-Date
    $r = New-Object System.Random ([int]$d.ToString('yyyyMMdd'))
    $en = 0.8 + $r.NextDouble() * 0.45
    $kind = if ($en -gt 1.1) { 'joueur' } elseif ($en -lt 0.9) { 'fatigué' } else { 'tranquille' }
    return @{ Date = $d.Date; Energy = $en; SleepMin = 6 + $r.Next(0, 10); Kind = $kind }
}
$Day = Get-DayMood

# ------------------------- Calculatrice, convertisseur -------------------------
Add-Type -AssemblyName System.Data
function Fmt-Num($v) { $v = [double]$v; if ([math]::Abs($v) -ge 1e12) { return $v.ToString('0.###e0', $fr) }; return ([math]::Round($v, 4)).ToString('#,0.####', $fr) }
function Fmt-HM($sec) { $neg = $sec -lt 0; $sec = [math]::Abs($sec); $h = [math]::Floor($sec / 3600); $m = [math]::Floor(($sec % 3600) / 60); $s2 = [math]::Round($sec % 60)
    $o = if ($h -gt 0) { "$h h $('{0:00}' -f $m)" } elseif ($m -gt 0) { "$m min" + $(if ($s2) { " $s2 s" } else { '' }) } else { "$s2 s" }
    if ($neg) { "-$o" } else { $o } }
function Try-Calc([string]$raw) {
    $x = $raw.ToLower().Trim().TrimEnd('?', '=', ' ')
    $x = [regex]::Replace($x, "^(calcule|calcul|combien (font|fait)|ça fait combien|ca fait combien|c'est combien)\s*", '')
    # durées : 3h20 + 45 min
    if ($x -match '\d\s*(h|min|mn|s)\b|\dh\d' -and $x -match '[+\-]' -and $x -notmatch '[a-gi-ln-rt-z]{3,}') {
        $total = 0; $ok = $true
        foreach ($m in [regex]::Matches($x, '([+\-]?)\s*([^+\-]+)')) {
            $part = $m.Groups[2].Value.Trim(); if (-not $part) { continue }
            $d = Parse-Dur $part
            if ($d[0] -le 0 -or $d[1] -lt $part.Length) { $ok = $false; break }
            $total += $(if ($m.Groups[1].Value -eq '-') { - $d[0] } else { $d[0] })
        }
        if ($ok) { Reply $raw ("= " + (Fmt-HM $total)) 8 'happy'; return $true }
    }
    # 15 % de 80
    $m = [regex]::Match($x, '^(-?\d+(?:[.,]\d+)?)\s*%\s*(?:de|du|des|of|sur)\s*(-?\d+(?:[.,]\d+)?)\s*(?:€|eur|euros?|\$)?$')
    if ($m.Success) { $v = [double]($m.Groups[1].Value -replace ',', '.') / 100 * [double]($m.Groups[2].Value -replace ',', '.'); Reply $raw ("= " + (Fmt-Num $v)) 8 'happy'; return $true }
    $e = $x -replace '€|\$|\beuros?\b|\beur\b', '' -replace '(\d),(\d)', '$1.$2'
    $e = $e -replace '\bfois\b|×', '*' -replace '(?<=\d)\s*x\s*(?=[\d(])', '*' -replace 'divis[ée]e? par|÷', '/' -replace '\bplus\b', '+' -replace '\bmoins\b', '-'
    $e = [regex]::Replace($e, '(\d+(?:\.\d+)?)\s*%', '($1/100)')
    $e = $e.Trim()
    if ($e -match '^[\d\.\s\+\-\*/\(\)]+$' -and $e -match '\d' -and $e -match '\d\s*[\+\-\*/]\s*[\d(]') {
        try { $v = (New-Object System.Data.DataTable).Compute($e, $null); Reply $raw ("= " + (Fmt-Num $v)) 8 'happy'; return $true } catch { }
    }
    return $false
}
$UnitDefs = @(
    @('L', 1000, 'km', 'kilometre', 'kilomètre', 'kilometres', 'kilomètres'), @('L', 1, 'm', 'metre', 'mètre', 'metres', 'mètres'), @('L', 0.01, 'cm', 'centimetre', 'centimètre', 'centimètres'), @('L', 0.001, 'mm', 'millimètre', 'millimètres'),
    @('L', 1609.344, 'mile', 'miles', 'mi'), @('L', 0.9144, 'yard', 'yards', 'yd'), @('L', 0.3048, 'pied', 'pieds', 'ft', 'feet', 'foot'), @('L', 0.0254, 'pouce', 'pouces', 'inch', 'inches', 'po'),
    @('M', 1000, 'kg', 'kilo', 'kilos', 'kilogramme', 'kilogrammes'), @('M', 1, 'g', 'gramme', 'grammes'), @('M', 0.001, 'mg', 'milligramme', 'milligrammes'), @('M', 1000000, 'tonne', 'tonnes'),
    @('M', 453.592, 'lb', 'lbs', 'livre', 'livres', 'pound', 'pounds'), @('M', 28.3495, 'oz', 'once', 'onces', 'ounce', 'ounces'),
    @('V', 1000, 'l', 'litre', 'litres'), @('V', 1, 'ml', 'millilitre', 'millilitres'), @('V', 10, 'cl', 'centilitre', 'centilitres'), @('V', 100, 'dl', 'décilitre', 'décilitres'),
    @('V', 240, 'tasse', 'tasses', 'cup', 'cups'), @('V', 15, 'cuillère à soupe', 'cuillères à soupe', 'cas', 'c. à soupe', 'tbsp'), @('V', 5, 'cuillère à café', 'cuillères à café', 'cac', 'c. à café', 'tsp'),
    @('V', 3785.41, 'gallon', 'gallons'), @('V', 29.5735, 'fl oz'), @('V', 473.176, 'pinte', 'pintes', 'pint', 'pints'),
    @('S', 1, 'km/h', 'kmh', 'km h'), @('S', 1.609344, 'mph'), @('S', 3.6, 'm/s'), @('S', 1.852, 'noeud', 'noeuds', 'nœud', 'nœuds', 'knot', 'knots'),
    @('T', 0, '°c', 'c', 'celsius', 'degré', 'degrés', 'degres'), @('T', 1, '°f', 'f', 'fahrenheit'), @('T', 2, 'k', 'kelvin', 'kelvins')
)
$UnitMap = @{}; foreach ($ud in $UnitDefs) { for ($i = 2; $i -lt $ud.Count; $i++) { $UnitMap[$ud[$i]] = @($ud[0], $ud[1], $ud[2]) } }
function Find-Unit([string]$s) { $s = $s.Trim().ToLower() -replace '\s+', ' ' -replace '^(de |d''|des |en )', ''; if ($UnitMap.ContainsKey($s)) { return $UnitMap[$s] }; if ($s.EndsWith('s') -and $UnitMap.ContainsKey($s.TrimEnd('s'))) { return $UnitMap[$s.TrimEnd('s')] }; $null }
function Try-Convert([string]$raw) {
    $m = [regex]::Match($raw.Trim().TrimEnd('?', ' '), '^(?:convertis?|conversion|combien (?:font|fait|de))?\s*(-?\d+(?:[.,]\d+)?)\s*(.+?)\s+(?:en|in|to|vers|=|->)\s+(.+)$', 'IgnoreCase')
    if (-not $m.Success) { return $false }
    $v = [double]($m.Groups[1].Value -replace ',', '.'); $a = Find-Unit $m.Groups[2].Value; $b = Find-Unit $m.Groups[3].Value
    if (-not $a -or -not $b -or $a[0] -ne $b[0]) { return $false }
    if ($a[0] -eq 'T') {
        $k = switch ($a[1]) { 0 { $v + 273.15 } 1 { ($v - 32) * 5 / 9 + 273.15 } default { $v } }
        $r = switch ($b[1]) { 0 { $k - 273.15 } 1 { ($k - 273.15) * 9 / 5 + 32 } default { $k } }
        $lbl = @('°C', '°F', 'K'); Reply "$(Fmt-Num $v) $($lbl[$a[1]])" "= $(Fmt-Num $r) $($lbl[$b[1]])" 8 'happy'; return $true
    }
    $r = $v * $a[1] / $b[1]
    Reply "$(Fmt-Num $v) $($a[2])" "= $(Fmt-Num $r) $($b[2])" 8 'happy'; return $true
}

# ------------------------- Chrono, focus -------------------------
$S.chronoStart = $null; $S.focusUntil = [datetime]::MinValue
function Fmt-Chrono($sec) { $ts = [TimeSpan]::FromSeconds([math]::Floor($sec)); if ($ts.TotalHours -ge 1) { '{0}:{1:00}:{2:00}' -f [int][math]::Floor($ts.TotalHours), $ts.Minutes, $ts.Seconds } else { '{0:00}:{1:00}' -f $ts.Minutes, $ts.Seconds } }

# ------------------------- Presse-papiers (en mémoire seulement) -------------------------
$clipItems = New-Object System.Collections.ArrayList
function On-Clip {
    try {
        if ((N 'ClipHistory') -le 0) { return }
        $do = [System.Windows.Clipboard]::GetDataObject()
        if (-not $do) { return }
        $fmts = $do.GetFormats()
        # les gestionnaires de mots de passe marquent leurs copies : on les ignore
        if ($fmts -contains 'ExcludeClipboardContentFromMonitorProcessing' -or $fmts -contains 'Clipboard Viewer Ignore') { return }
        if (-not [System.Windows.Clipboard]::ContainsText()) { return }
        $t2 = [System.Windows.Clipboard]::GetText(); if (-not $t2 -or $t2.Length -gt 5000) { return }
        if ($clipItems.Count -and $clipItems[0] -eq $t2) { return }
        $clipItems.Remove($t2); $clipItems.Insert(0, $t2); while ($clipItems.Count -gt 10) { $clipItems.RemoveAt(10) }
    } catch { }
}
try { $script:clipWatch = New-Object NyxClip; $script:clipWatch.add_Changed({ On-Clip }) } catch { Log "Presse-papiers : $_" }
function Short($s, $n = 28) { $s = ($s -replace '\s+', ' ').Trim(); if ($s.Length -gt $n) { $s.Substring(0, $n) + '…' } else { $s } }

# ------------------------- Confettis -------------------------
$ConfColors = '#FF4D6D', '#FFD23F', '#3DDC97', '#4CC9F0', '#B388FF', '#FF9F1C'
function Confetti($count = 36) {
    try {
        $po = $U.Pill.TranslatePoint((New-Object System.Windows.Point(($U.Pill.ActualWidth / 2), $U.Pill.ActualHeight)), $win); $cx = $po.X; $cy = $po.Y
        for ($i = 0; $i -lt $count; $i++) {
            $r = New-Object System.Windows.Shapes.Rectangle; $r.Width = 4 + $rnd.Next(4); $r.Height = 3 + $rnd.Next(5); $r.RadiusX = 1; $r.RadiusY = 1
            $r.Fill = Br $ConfColors[$rnd.Next($ConfColors.Count)]
            $tt = New-Object System.Windows.Media.TranslateTransform; $rt = New-Object System.Windows.Media.RotateTransform
            $g = New-Object System.Windows.Media.TransformGroup; $g.Children.Add($rt); $g.Children.Add($tt); $r.RenderTransform = $g; $r.RenderTransformOrigin = New-Object System.Windows.Point(0.5, 0.5)
            [System.Windows.Controls.Canvas]::SetLeft($r, $cx + $rnd.Next(-30, 30)); [System.Windows.Controls.Canvas]::SetTop($r, $cy - 6)
            $null = $U.FxLayer.Children.Add($r)
            $ms = 1100 + $rnd.Next(700)
            Anim $tt $P.TX ($rnd.Next(-170, 170)) $ms $easeOut; Anim $tt $P.TY (90 + $rnd.Next(170)) $ms $null
            Anim $rt $P.Angle ($rnd.Next(-540, 540)) $ms $null; Anim $r $P.Op 0 400 $null ($ms - 300)
        }
        $ct = New-Object System.Windows.Threading.DispatcherTimer; $ct.Interval = [TimeSpan]::FromMilliseconds(2100)
        $ct.Add_Tick({ param($s2, $e2) $s2.Stop(); $U.FxLayer.Children.Clear() }); $ct.Start()
    } catch { Log "Confettis : $_" }
}

# ------------------------- Saisons et lunettes de soleil -------------------------
function Get-Season {
    $d = Get-Date; $md = $d.Month * 100 + $d.Day
    if ($md -ge 1220 -and $md -le 1226) { return 'santa' }
    if (($md -ge 1024 -and $md -le 1031) -or $md -eq 1101) { return 'pumpkin' }
    if ($md -ge 210 -and $md -le 214) { return 'heart' }
    if ($md -ge 1201 -or $md -le 228) { return 'bonnet' }
    return ''
}
$Season = if ((N 'Seasonal') -gt 0) { Get-Season } else { '' }
# ------------------------- Décos de saison v2 (dessins vectoriels animés) -------------------------
$xns = 'xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation" xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"'
$FluffXaml = '<RadialGradientBrush Center="0.35,0.3" GradientOrigin="0.35,0.3" RadiusX="0.75" RadiusY="0.75"><GradientStop Color="#FFFFFF" Offset="0"/><GradientStop Color="#EDEDF2" Offset="0.7"/><GradientStop Color="#C9CAD6" Offset="1"/></RadialGradientBrush>'
$CuffXaml = '<LinearGradientBrush StartPoint="0,0" EndPoint="0,1"><GradientStop Color="#FFFFFF" Offset="0"/><GradientStop Color="#D5D6E0" Offset="1"/></LinearGradientBrush>'
$SwayXaml = '<Canvas.Triggers><EventTrigger RoutedEvent="Loaded"><BeginStoryboard><Storyboard><DoubleAnimation Storyboard.TargetProperty="(UIElement.RenderTransform).(RotateTransform.Angle)" From="-4" To="4" Duration="0:0:1.5" AutoReverse="True" RepeatBehavior="Forever"><DoubleAnimation.EasingFunction><SineEase EasingMode="EaseInOut"/></DoubleAnimation.EasingFunction></DoubleAnimation></Storyboard></BeginStoryboard></EventTrigger></Canvas.Triggers>'
$AccXaml = @{
    bonnet = @"
<Canvas $xns Width="30" Height="19">
  <Canvas.RenderTransform><RotateTransform CenterX="15" CenterY="18"/></Canvas.RenderTransform>
  $SwayXaml
  <Path Data="M2,15 Q2,1 15,1 Q28,1 28,15 Z"><Path.Fill><LinearGradientBrush StartPoint="0,0" EndPoint="1,1"><GradientStop Color="#7FA4FF" Offset="0"/><GradientStop Color="#4C74E0" Offset="0.55"/><GradientStop Color="#2D4FB0" Offset="1"/></LinearGradientBrush></Path.Fill></Path>
  <Path Data="M6,14 Q6,6 9,3 M10.5,14 Q10.5,4 12.5,1.8 M15,14 L15,1.2 M19.5,14 Q19.5,4 17.5,1.8 M24,14 Q24,6 21,3" Stroke="#591E3A8A" StrokeThickness="0.9"/>
  <Path Data="M5,9 Q15,6.5 25,9" Stroke="#80FFFFFF" StrokeThickness="1.2" StrokeDashArray="1.2 1.3"/>
  <Rectangle Canvas.Top="13" Width="30" Height="5.5" RadiusX="2.7" RadiusY="2.7"><Rectangle.Fill>$CuffXaml</Rectangle.Fill></Rectangle>
  <Path Data="M2,15.7 H28" Stroke="#B9BBC9" StrokeThickness="0.6" StrokeDashArray="1.6 2"/>
  <Ellipse Canvas.Left="10.8" Canvas.Top="-5" Width="8.4" Height="8.4"><Ellipse.Fill>$FluffXaml</Ellipse.Fill></Ellipse>
</Canvas>
"@
    santa = @"
<Canvas $xns Width="38" Height="19">
  <Path Data="M2,14 Q3,4 12,1.5 Q22,-1 33,7 Q30,9 27,9 Q26,12 28,14 Z"><Path.Fill><LinearGradientBrush StartPoint="0,0" EndPoint="1,1"><GradientStop Color="#FF6B6B" Offset="0"/><GradientStop Color="#D93A3A" Offset="0.55"/><GradientStop Color="#9E1F1F" Offset="1"/></LinearGradientBrush></Path.Fill></Path>
  <Path Data="M12,1.5 Q22,-1 33,7" Stroke="#40FFFFFF" StrokeThickness="1"/>
  <Ellipse Canvas.Left="29.7" Canvas.Top="4.2" Width="7.6" Height="7.6"><Ellipse.Fill>$FluffXaml</Ellipse.Fill></Ellipse>
  <Rectangle Canvas.Top="12.5" Width="30" Height="6" RadiusX="3" RadiusY="3"><Rectangle.Fill>$CuffXaml</Rectangle.Fill></Rectangle>
  <Ellipse Canvas.Left="3.9" Canvas.Top="14.4" Width="2.2" Height="2.2" Fill="#E6FFFFFF"/>
  <Ellipse Canvas.Left="11.1" Canvas.Top="13.9" Width="1.8" Height="1.8" Fill="#E6FFFFFF"/>
  <Ellipse Canvas.Left="19" Canvas.Top="14.6" Width="2" Height="2" Fill="#E6FFFFFF"/>
</Canvas>
"@
    pumpkin = @"
<Canvas $xns Width="30" Height="23">
  <Canvas.RenderTransform><RotateTransform CenterX="15" CenterY="22"/></Canvas.RenderTransform>
  $SwayXaml
  <Canvas.Resources><RadialGradientBrush x:Key="P" Center="0.38,0.32" GradientOrigin="0.38,0.32" RadiusX="0.8" RadiusY="0.8"><GradientStop Color="#FFB45C" Offset="0"/><GradientStop Color="#FF8A1F" Offset="0.6"/><GradientStop Color="#C45A00" Offset="1"/></RadialGradientBrush></Canvas.Resources>
  <Path Data="M14,6 Q13,1 16,0 Q17,2 15.5,6 Z" Fill="#4E8B2F"/>
  <Path Data="M15.5,3 Q20,0 22,3 Q19,4 16.5,4" Fill="#6DBA43"/>
  <Ellipse Canvas.Left="1" Canvas.Top="5.5" Width="16" Height="17" Fill="{StaticResource P}"/>
  <Ellipse Canvas.Left="13" Canvas.Top="5.5" Width="16" Height="17" Fill="{StaticResource P}"/>
  <Ellipse Canvas.Left="7.5" Canvas.Top="5" Width="15" Height="18" Fill="{StaticResource P}"/>
  <Path Data="M9,6.5 Q6,14 9,22 M21,6.5 Q24,14 21,22" Stroke="#8CB85200" StrokeThickness="0.8"/>
  <Canvas x:Name="Glow">
    <Canvas.Triggers><EventTrigger RoutedEvent="Loaded"><BeginStoryboard><Storyboard><DoubleAnimation Storyboard.TargetProperty="Opacity" From="0.55" To="1" Duration="0:0:0.9" AutoReverse="True" RepeatBehavior="Forever"/></Storyboard></BeginStoryboard></EventTrigger></Canvas.Triggers>
    <Path Data="M10,11 L12.5,13.5 L9,13.5Z M20,11 L21,13.5 L17.5,13.5Z M9.5,16.5 Q15,20.5 20.5,16.5 L19,17.8 L17.3,16.8 L15,18.3 L12.7,16.8 L11,17.8Z" Fill="#FFE27A"/>
  </Canvas>
</Canvas>
"@
    heart = @"
<Canvas $xns Width="28" Height="21">
  <Canvas.RenderTransform><ScaleTransform CenterX="14" CenterY="16"/></Canvas.RenderTransform>
  <Canvas.Triggers><EventTrigger RoutedEvent="Loaded"><BeginStoryboard><Storyboard RepeatBehavior="Forever">
    <DoubleAnimationUsingKeyFrames Storyboard.TargetProperty="(UIElement.RenderTransform).(ScaleTransform.ScaleX)" Duration="0:0:1.3"><LinearDoubleKeyFrame KeyTime="0:0:0" Value="1"/><LinearDoubleKeyFrame KeyTime="0:0:0.2" Value="1.14"/><LinearDoubleKeyFrame KeyTime="0:0:0.39" Value="1"/><LinearDoubleKeyFrame KeyTime="0:0:0.58" Value="1.1"/><LinearDoubleKeyFrame KeyTime="0:0:0.8" Value="1"/></DoubleAnimationUsingKeyFrames>
    <DoubleAnimationUsingKeyFrames Storyboard.TargetProperty="(UIElement.RenderTransform).(ScaleTransform.ScaleY)" Duration="0:0:1.3"><LinearDoubleKeyFrame KeyTime="0:0:0" Value="1"/><LinearDoubleKeyFrame KeyTime="0:0:0.2" Value="1.14"/><LinearDoubleKeyFrame KeyTime="0:0:0.39" Value="1"/><LinearDoubleKeyFrame KeyTime="0:0:0.58" Value="1.1"/><LinearDoubleKeyFrame KeyTime="0:0:0.8" Value="1"/></DoubleAnimationUsingKeyFrames>
  </Storyboard></BeginStoryboard></EventTrigger></Canvas.Triggers>
  <Path Data="M14,20 C2,12 2,2 8.5,2 C11.5,2 13.3,4 14,6 C14.7,4 16.5,2 19.5,2 C26,2 26,12 14,20 Z"><Path.Fill><RadialGradientBrush Center="0.35,0.3" GradientOrigin="0.35,0.3" RadiusX="0.85" RadiusY="0.85"><GradientStop Color="#FF9DBA" Offset="0"/><GradientStop Color="#FF4F81" Offset="0.55"/><GradientStop Color="#C3204F" Offset="1"/></RadialGradientBrush></Path.Fill></Path>
  <Ellipse Canvas.Left="6.4" Canvas.Top="4.9" Width="5.2" Height="3.2" Fill="#B3FFFFFF"><Ellipse.RenderTransform><RotateTransform Angle="-30" CenterX="2.6" CenterY="1.6"/></Ellipse.RenderTransform></Ellipse>
</Canvas>
"@
}
# décalage (x par rapport au centre de la capsule, y par rapport à son haut)
$AccOffsets = @{ bonnet = @(-15, -18); santa = @(-16, -17); pumpkin = @(-14, -23); heart = @(-14, -21) }
$script:acc = $null; $script:accOff = $null; $script:snow = @()
if ($Season) {
    try {
        $script:acc = [Windows.Markup.XamlReader]::Parse($AccXaml[$Season]); $script:accOff = $AccOffsets[$Season]
        $null = $U.Ears.Children.Add($script:acc)
        # le chat range ses oreilles quand il porte une déco
        foreach ($e in $script:ears) { $e.El.Visibility = 'Collapsed' }
        if ($Season -eq 'bonnet') {
            $fr0 = @(@(-0.1, 6, 1.3, 0), @(1.12, 2, 1.1, 1.1), @(1.02, 10, 0.9, 2.0), @(0.02, -2, 0.9, 1.6), @(0.55, -4, 0.8, 2.6))
            foreach ($f in $fr0) {
                $fl = New-Object System.Windows.Shapes.Ellipse; $fl.Width = $f[2] * 2; $fl.Height = $f[2] * 2; $fl.Fill = Br '#FFFFFF'; $fl.Opacity = 0; $fl.IsHitTestVisible = $false
                $tt = New-Object System.Windows.Media.TranslateTransform; $fl.RenderTransform = $tt
                $a = New-Object System.Windows.Media.Animation.DoubleAnimation(-6, 46, (New-Object System.Windows.Duration ([TimeSpan]::FromSeconds(3))))
                $a.RepeatBehavior = [System.Windows.Media.Animation.RepeatBehavior]::Forever; $a.BeginTime = [TimeSpan]::FromSeconds($f[3])
                $o = New-Object System.Windows.Media.Animation.DoubleAnimationUsingKeyFrames; $o.Duration = New-Object System.Windows.Duration ([TimeSpan]::FromSeconds(3))
                $o.RepeatBehavior = [System.Windows.Media.Animation.RepeatBehavior]::Forever; $o.BeginTime = [TimeSpan]::FromSeconds($f[3])
                foreach ($kf in @(@(0, 0), @(0.6, 0.9), @(2.4, 0.7), @(3, 0))) { $null = $o.KeyFrames.Add((New-Object System.Windows.Media.Animation.LinearDoubleKeyFrame($kf[1], [System.Windows.Media.Animation.KeyTime]::FromTimeSpan([TimeSpan]::FromSeconds($kf[0]))))) }
                $tt.BeginAnimation($P.TY, $a); $fl.BeginAnimation([System.Windows.UIElement]::OpacityProperty, $o)
                $null = $U.Ears.Children.Add($fl); $script:snow += , @{ El = $fl; F = $f[0]; Y = $f[1] }
            }
        }
        if ($Season -in 'santa', 'heart') {
            foreach ($sd in -1, 1) {
                $ck = New-Object System.Windows.Shapes.Ellipse; $ck.Width = 5.2; $ck.Height = 5.2; $ck.Fill = Br '#FF7E9E' $(if ($Season -eq 'heart') { 0.45 } else { 0.35 })
                [System.Windows.Controls.Canvas]::SetLeft($ck, $ECX + $sd * 14 - 2.6); [System.Windows.Controls.Canvas]::SetTop($ck, $CH / 2 + 0.4)
                $null = $U.EyesInner.Children.Insert(0, $ck)
            }
        }
    } catch { Log "Déco de saison : $_" }
}

# Lunettes de soleil v2 (le midi) : miroir coucher de soleil ou noires
$ShadesXaml = @{
    miroir = @"
<Canvas $xns>
  <Canvas.Resources><LinearGradientBrush x:Key="L" StartPoint="0,0" EndPoint="0,1"><GradientStop Color="#5B4BFF" Offset="0"/><GradientStop Color="#C23BD4" Offset="0.5"/><GradientStop Color="#FF8A3D" Offset="1"/></LinearGradientBrush>
  <Storyboard x:Key="Shine" RepeatBehavior="Forever"><DoubleAnimationUsingKeyFrames Storyboard.TargetProperty="(UIElement.RenderTransform).(TransformGroup.Children)[1].(TranslateTransform.X)" Duration="0:0:2.2"><LinearDoubleKeyFrame KeyTime="0:0:0" Value="-14"/><LinearDoubleKeyFrame KeyTime="0:0:1.3" Value="-14"/><LinearDoubleKeyFrame KeyTime="0:0:2.2" Value="16"/></DoubleAnimationUsingKeyFrames></Storyboard></Canvas.Resources>
  <Path Data="M6,8.5 H42" Stroke="#111111" StrokeThickness="2" StrokeStartLineCap="Round" StrokeEndLineCap="Round"/>
  <Rectangle Canvas.Left="7" Canvas.Top="7.5" Width="15" Height="10" RadiusX="4" RadiusY="4" Fill="{StaticResource L}"/>
  <Rectangle Canvas.Left="26" Canvas.Top="7.5" Width="15" Height="10" RadiusX="4" RadiusY="4" Fill="{StaticResource L}"/>
  <Canvas Canvas.Left="7" Canvas.Top="7.5" Width="15" Height="10"><Canvas.Clip><RectangleGeometry Rect="0,0,15,10" RadiusX="4" RadiusY="4"/></Canvas.Clip>
    <Rectangle x:Name="S1" Canvas.Left="3" Canvas.Top="-4" Width="3" Height="18" Fill="#8CFFFFFF"><Rectangle.RenderTransform><TransformGroup><SkewTransform AngleX="-20"/><TranslateTransform/></TransformGroup></Rectangle.RenderTransform></Rectangle></Canvas>
  <Canvas Canvas.Left="26" Canvas.Top="7.5" Width="15" Height="10"><Canvas.Clip><RectangleGeometry Rect="0,0,15,10" RadiusX="4" RadiusY="4"/></Canvas.Clip>
    <Rectangle x:Name="S2" Canvas.Left="3" Canvas.Top="-4" Width="3" Height="18" Fill="#8CFFFFFF"><Rectangle.RenderTransform><TransformGroup><SkewTransform AngleX="-20"/><TranslateTransform/></TransformGroup></Rectangle.RenderTransform></Rectangle></Canvas>
  <Rectangle Canvas.Left="7" Canvas.Top="7.5" Width="15" Height="10" RadiusX="4" RadiusY="4" Stroke="#111111" StrokeThickness="1.2"/>
  <Rectangle Canvas.Left="26" Canvas.Top="7.5" Width="15" Height="10" RadiusX="4" RadiusY="4" Stroke="#111111" StrokeThickness="1.2"/>
</Canvas>
"@
    noir = @"
<Canvas $xns>
  <Canvas.Resources><LinearGradientBrush x:Key="L" StartPoint="0,0" EndPoint="0,1"><GradientStop Color="#3A3A46" Offset="0"/><GradientStop Color="#07070A" Offset="1"/></LinearGradientBrush></Canvas.Resources>
  <Path Data="M6,8 H42" Stroke="#2B2B33" StrokeThickness="2.2" StrokeStartLineCap="Round" StrokeEndLineCap="Round"/>
  <Path Data="M7,8 H22 V13 Q22,18 16,18 H12 Q7,18 7,13Z" Fill="{StaticResource L}" Stroke="#2B2B33" StrokeThickness="1"/>
  <Path Data="M26,8 H41 V13 Q41,18 35,18 H31 Q26,18 26,13Z" Fill="{StaticResource L}" Stroke="#2B2B33" StrokeThickness="1"/>
  <Path Data="M9.5,10 L12.5,14 M28.5,10 L31.5,14" Stroke="#99FFFFFF" StrokeThickness="0.9" StrokeStartLineCap="Round" StrokeEndLineCap="Round"/>
</Canvas>
"@
}
$shadeStyle = if ($T.SunStyle -eq 'noir') { 'noir' } else { 'miroir' }
$shades = [Windows.Markup.XamlReader]::Parse($ShadesXaml[$shadeStyle])
[System.Windows.Controls.Canvas]::SetLeft($shades, $ECX - 24); [System.Windows.Controls.Canvas]::SetTop($shades, $CH / 2 - 15)
$shades.Visibility = 'Collapsed'; $shadesDrop = New-Object System.Windows.Media.TranslateTransform; $shades.RenderTransform = $shadesDrop
$null = $U.EyesInner.Children.Add($shades)
$S.shadesOn = $false
function Set-Shades([bool]$show) {
    if ($show -eq $S.shadesOn) { return }
    $S.shadesOn = $show
    if ($show) {
        $shades.Visibility = 'Visible'; $shadesDrop.Y = -14; $shades.Opacity = 0
        Anim $shadesDrop $P.TY 0 520 $easeBack; Anim $shades $P.Op 1 300
        if ($shadeStyle -eq 'miroir') { try { $sb = $shades.Resources['Shine']; foreach ($nm in 'S1', 'S2') { $sb2 = $sb.Clone(); [System.Windows.Media.Animation.Storyboard]::SetTarget($sb2.Children[0], $shades.FindName($nm)); $sb2.Begin() } } catch { } }
    } else { $shades.Visibility = 'Collapsed' }
}

# Positionne oreilles, déco et flocons sur le haut de la capsule
function Place-TopDecor {
    $w = $U.Pill.ActualWidth
    foreach ($e in $script:ears) {
        $cx = if ($e.Sd -lt 0) { [math]::Max(14, $w * 0.2) } else { $w - [math]::Max(14, $w * 0.2) }
        [System.Windows.Controls.Canvas]::SetLeft($e.El, $cx - 8); [System.Windows.Controls.Canvas]::SetTop($e.El, $PT - 8)
    }
    if ($script:acc) { [System.Windows.Controls.Canvas]::SetLeft($script:acc, $w / 2 + $script:accOff[0]); [System.Windows.Controls.Canvas]::SetTop($script:acc, $PT + $script:accOff[1]) }
    foreach ($f in $script:snow) { [System.Windows.Controls.Canvas]::SetLeft($f.El, $w * $f.F); [System.Windows.Controls.Canvas]::SetTop($f.El, $PT - 20 + $f.Y) }
}
$U.Pill.Add_SizeChanged({ Place-TopDecor })


# ------------------------- Regard vers la souris, réveil -------------------------
$mouseLook = New-Object System.Windows.Media.TranslateTransform
$stretch = New-Object System.Windows.Media.ScaleTransform(1, 1, $ECX, ($CH / 2))
$danceTf = New-Object System.Windows.Media.TranslateTransform
$innerTf.Children.Add($mouseLook); $innerTf.Children.Add($stretch); $innerTf.Children.Add($danceTf)
$S.mx = 0; $S.my = 0; $S.px = 0; $S.py = 0; $S.mouseNear = $false; $S.downPt = $null; $S.dragged = $false
function Stretch-Wake {
    $a = New-Object System.Windows.Media.Animation.DoubleAnimation; $a.To = 1.35; $a.Duration = New-Object System.Windows.Duration ([TimeSpan]::FromMilliseconds(260)); $a.AutoReverse = $true; $a.EasingFunction = $easeSine
    $b = New-Object System.Windows.Media.Animation.DoubleAnimation; $b.To = 0.6; $b.Duration = New-Object System.Windows.Duration ([TimeSpan]::FromMilliseconds(260)); $b.AutoReverse = $true; $b.EasingFunction = $easeSine
    $stretch.BeginAnimation($P.SX, $a); $stretch.BeginAnimation($P.SY, $b)
}
$mouseTimer = New-Object System.Windows.Threading.DispatcherTimer
$mouseTimer.Interval = [TimeSpan]::FromMilliseconds(60)
$mouseTimer.Add_Tick({
    try {
        $src = [System.Windows.PresentationSource]::FromVisual($win); if (-not $src) { return }
        $d = $src.CompositionTarget.TransformToDevice.M11
        $c = [System.Windows.Forms.Cursor]::Position
        $po = $U.Pill.TranslatePoint((New-Object System.Windows.Point(($U.Pill.ActualWidth / 2), ($U.Pill.ActualHeight / 2))), $win)
        $px = ($win.Left + $po.X) * $d; $py = ($win.Top + $po.Y) * $d
        $dx = $c.X - $px; $dy = $c.Y - $py; $dist = [math]::Sqrt($dx * $dx + $dy * $dy)
        $near = $dist -lt 320 * $d -and $S.mood -notin 'sleep', 'closed', 'wow'
        if ($dist -lt 320 * $d) { $S.lastActive = Get-Date }
        $nx = 0; $ny = 0
        if ($near) { $f = [math]::Min(1, $dist / (120 * $d)); $nx = $dx / [math]::Max(1, $dist) * $f; $ny = $dy / [math]::Max(1, $dist) * $f }
        if ($detailed) {
            # mode pupilles : ce sont les pupilles qui regardent la souris, les yeux bougent à peine
            $tx = $nx * 0.8; $ty = $ny * 0.5; $px = $nx * $EW * 0.24; $py = $ny * $EH * 0.2
            if ([math]::Abs($px - $S.px) -gt 0.15 -or [math]::Abs($py - $S.py) -gt 0.15) { $S.px = $px; $S.py = $py; Anim $pupilMouse $P.TX $px 120; Anim $pupilMouse $P.TY $py 120 }
        } else { $tx = $nx * 3; $ty = $ny * 2 }
        if ([math]::Abs($tx - $S.mx) -gt 0.25 -or [math]::Abs($ty - $S.my) -gt 0.25) { $S.mx = $tx; $S.my = $ty; Anim $mouseLook $P.TX $tx 140; Anim $mouseLook $P.TY $ty 140 }
        $S.mouseNear = $near
    } catch { }
})

# ------------------------- Danse -------------------------
$script:dance = $null
try {
    $script:dance = New-Object NyxDance($danceTf, $U.Q1.RenderTransform, $U.Q2.RenderTransform, $U.Q3.RenderTransform)
    if (-not $script:dance.Ok) { Log 'Niveau sonore indisponible : danse simulée.'; $script:dance = $null } else { $script:dance.Energy = $Day.Energy }
} catch { Log "Danse : $_"; $script:dance = $null }

# ------------------------- Fenêtres : presse-papiers et livre des commandes -------------------------
function Popup-Brushes {
    @{
        Bg  = GradStops 0 0 0 1 @(@($T.GlassTint, 0.97, 0), @($T.Background, 0.97, 1))
        Rim = GradStops 0 0 1 1 @(@('#FFFFFF', 0.45, 0), @('#FFFFFF', 0.06, 0.5), @('#FFFFFF', 0.25, 1))
    }
}
function Pop-In($w) {
    $card = $w.FindName('Card'); $sc = New-Object System.Windows.Media.ScaleTransform(0.92, 0.92); $card.RenderTransformOrigin = New-Object System.Windows.Point(0.5, 0); $card.RenderTransform = $sc
    $card.Opacity = 0; Anim $card $P.Op 1 220; Anim $sc $P.SX 1 380 $easeBack; Anim $sc $P.SY 1 380 $easeBack
}
function New-Chip($text, $handler) {
    $b = New-Object System.Windows.Controls.Border; $b.CornerRadius = New-Object System.Windows.CornerRadius(12); $b.Padding = New-Object System.Windows.Thickness(11, 5, 11, 6)
    $b.Margin = New-Object System.Windows.Thickness(0, 0, 6, 6); $b.Background = Br '#FFFFFF' 0.08; $b.BorderBrush = Br '#FFFFFF' 0.10; $b.BorderThickness = New-Object System.Windows.Thickness(1); $b.Cursor = 'Hand'
    $tb = New-Object System.Windows.Controls.TextBlock; $tb.Text = $text; $tb.FontSize = 13; $tb.Foreground = $textBr; $b.Child = $tb; $b.Tag = $text
    $b.Add_MouseEnter({ param($s2, $e2) $s2.BorderBrush = $accent; $s2.Background = Br $T.Accent 0.16 })
    $b.Add_MouseLeave({ param($s2, $e2) $s2.BorderBrush = Br '#FFFFFF' 0.10; $s2.Background = Br '#FFFFFF' 0.08 })
    $b.Add_MouseLeftButtonUp($handler)
    $b
}
function Type-Into([string]$text) {
    Start-Typing
    $U.Input.Text = $text; $U.Input.CaretIndex = $text.Length
}

# ---- Presse-papiers ----
$clipXaml = @'
<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation" xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"
        WindowStyle="None" AllowsTransparency="True" Background="Transparent" Topmost="True" ShowInTaskbar="False" Width="380" SizeToContent="Height" ResizeMode="NoResize" Title="Presse-papiers">
  <Border x:Name="Card" CornerRadius="18" Margin="14" Padding="14,12,10,12" BorderThickness="1">
    <Border.Effect><DropShadowEffect BlurRadius="26" ShadowDepth="5" Opacity="0.45" Direction="270"/></Border.Effect>
    <StackPanel>
      <DockPanel x:Name="Head" Margin="2,0,0,8" Background="#01000000">
        <TextBlock x:Name="Close" DockPanel.Dock="Right" Text="&#xE711;" FontFamily="Segoe MDL2 Assets" FontSize="10" Cursor="Hand" Padding="6" Opacity="0.6" Background="#01000000"/>
        <TextBlock x:Name="Clear" DockPanel.Dock="Right" Text="Tout effacer" FontSize="11" Cursor="Hand" Padding="6,5" Opacity="0.6" Margin="0,0,4,0" Background="#01000000"/>
        <TextBlock Text="&#xE8C8;" FontFamily="Segoe MDL2 Assets" FontSize="15" VerticalAlignment="Center"/>
        <TextBlock x:Name="Title" Text="Presse-papiers" FontSize="15" FontWeight="SemiBold" Margin="9,0,0,0" VerticalAlignment="Center"/>
      </DockPanel>
      <TextBlock x:Name="Hint" Text="Clique sur une copie pour la remettre dans le presse-papiers." FontSize="11" Opacity="0.6" Margin="2,0,0,8" TextWrapping="Wrap"/>
      <ScrollViewer MaxHeight="330" VerticalScrollBarVisibility="Auto"><StackPanel x:Name="List"/></ScrollViewer>
    </StackPanel>
  </Border>
</Window>
'@
function Show-Clip {
    try {
        if ($script:clipWin) { try { $script:clipWin.Close() } catch {} }
        $w = [Windows.Markup.XamlReader]::Parse($clipXaml); $script:clipWin = $w
        $pb = Popup-Brushes; $card = $w.FindName('Card'); $card.Background = $pb.Bg; $card.BorderBrush = $pb.Rim
        foreach ($n in 'Title', 'Close', 'Clear', 'Hint') { $w.FindName($n).Foreground = $textBr }
        $w.FontFamily = New-Object System.Windows.Media.FontFamily $T.Font
        $list = $w.FindName('List')
        if ($clipItems.Count -eq 0) {
            $e0 = New-Object System.Windows.Controls.TextBlock; $e0.Text = 'Rien pour l''instant. Copie du texte (Ctrl+C) et il apparaîtra ici.'; $e0.Foreground = $subBr; $e0.TextWrapping = 'Wrap'; $e0.Margin = New-Object System.Windows.Thickness(2, 6, 2, 10)
            $null = $list.Children.Add($e0)
        }
        $i = 0
        foreach ($item in @($clipItems)) {
            $i++
            $row = New-Object System.Windows.Controls.Border; $row.CornerRadius = New-Object System.Windows.CornerRadius(12); $row.Padding = New-Object System.Windows.Thickness(10, 8, 10, 8)
            $row.Margin = New-Object System.Windows.Thickness(0, 0, 4, 6); $row.Background = Br '#FFFFFF' 0.06; $row.Cursor = 'Hand'; $row.Tag = $item
            $g = New-Object System.Windows.Controls.DockPanel
            $num = New-Object System.Windows.Controls.TextBlock; $num.Text = "$i"; $num.Width = 18; $num.Foreground = $accent; $num.FontWeight = 'SemiBold'; $num.VerticalAlignment = 'Top'
            [System.Windows.Controls.DockPanel]::SetDock($num, 'Left')
            $tx = New-Object System.Windows.Controls.TextBlock; $tx.Text = ($item -replace "`r", '').Trim(); $tx.TextWrapping = 'Wrap'; $tx.TextTrimming = 'CharacterEllipsis'; $tx.MaxHeight = 56; $tx.Foreground = $textBr; $tx.FontSize = 13
            $null = $g.Children.Add($num); $null = $g.Children.Add($tx); $row.Child = $g
            $row.Add_MouseEnter({ param($s2, $e2) $s2.Background = Br $T.Accent 0.16 }); $row.Add_MouseLeave({ param($s2, $e2) $s2.Background = Br '#FFFFFF' 0.06 })
            $row.Add_MouseLeftButtonUp({ param($s2, $e2)
                try { [System.Windows.Clipboard]::SetText([string]$s2.Tag) } catch { return }
                $ok = New-Object System.Windows.Controls.TextBlock; $ok.Text = "$([char]0x2713)  Copié !"; $ok.Foreground = $accent; $ok.FontWeight = 'SemiBold'; $ok.FontSize = 13
                $s2.Child = $ok; $s2.Background = Br $T.Accent 0.22
                $ct = New-Object System.Windows.Threading.DispatcherTimer; $ct.Interval = [TimeSpan]::FromMilliseconds(650)
                $ct.Add_Tick({ param($t2, $e3) $t2.Stop(); try { $script:clipWin.Close() } catch {} }); $ct.Start()
            })
            $null = $list.Children.Add($row)
        }
        $w.FindName('Close').Add_MouseLeftButtonDown({ param($s9, $e9) $e9.Handled = $true; $script:clipWin.Close() })
        $w.FindName('Clear').Add_MouseLeftButtonDown({ param($s9, $e9) $e9.Handled = $true; $clipItems.Clear(); $script:clipWin.Close(); Reply 'Presse-papiers vidé' '' 3 'normal' })
        $w.FindName('Head').Add_MouseLeftButtonDown({ try { $script:clipWin.DragMove() } catch {} })
        $w.Add_KeyDown({ param($s2, $e2) if ($e2.Key -eq 'Escape') { $s2.Close() } })
        $w.Add_Deactivated({ param($s2, $e2) try { $s2.Close() } catch {} })
        $w.Left = $win.Left + $WinW / 2 - 190; $w.Top = Popup-Top 400
        Pop-In $w; $w.Show(); $w.Activate() | Out-Null
    } catch { Log "Fenêtre presse-papiers : $_" }
}

# ---- Livre des commandes ----
$Book = @(
    @{ N = 'Musique'; I = 0xE8D6; D = 'Nyx affiche ce que tu écoutes (Spotify, YouTube, Deezer…), danse sur le son et peut contrôler la lecture.'; X = @('mets de la musique', 'pause', 'suivante', 'reviens en arrière', 'mets ma playlist chill', 'playlist chill = lien', 'c''est quoi cette musique ?'); Tip = 'Pour que Nyx ouvre ton appli de musique, active-le dans Personnaliser… → Musique. Lien d''une playlist : dans Spotify, clic droit → Partager → Copier le lien.' }
    @{ N = 'Minuteurs et chrono'; I = 0xE916; D = 'Lance un ou plusieurs minuteurs, ou un chronomètre. Le temps restant s''affiche dans la capsule.'; X = @('minuteur 10 min pâtes', '5 min', 'réveille-moi dans une demi-heure', 'annule le minuteur', 'chrono', 'stop'); Tip = 'Quand un minuteur sonne, clique sur Nyx pour arrêter l''alerte.' }
    @{ N = 'Rappels'; I = 0xE7ED; D = 'Des rappels à une date et une heure. Ils sont gardés même après un redémarrage.'; X = @('rappel demain 18h sport', 'fais-moi penser à sortir les poubelles ce soir', 'rappel dans 20 min linge', 'rappel le 24/12 cadeau', 'rappels', 'supprime rappel 2'); Tip = 'Sans heure précisée, un rappel est mis à 9 h.' }
    @{ N = 'Comptes à rebours'; I = 0xE787; D = 'Compte les jours jusqu''à un événement. La capsule affiche J-x, avec des confettis le jour J.'; X = @('événement vacances le 20/12', 'mon anniversaire le 3 mars', 'événements', 'supprime événement 1'); Tip = 'Le bonjour du matin te rappelle ton prochain événement.' }
    @{ N = 'Notes et post-it'; I = 0xE70B; D = 'Des notes rapides sous la capsule, et des post-it à coller sur ton bureau.'; X = @('note : acheter du lait', 'post-it : appeler Léa', 'notes', 'efface les notes cochées'); Tip = 'Sur un post-it : glisse pour le déplacer, double-clic pour le modifier.' }
    @{ N = 'Calculs et conversions'; I = 0xE8EF; D = 'Calculs instantanés et conversions d''unités, sans Internet.'; X = @('15 % de 80', '120 € / 4', '3h20 + 45 min', '5 miles en km', '350 °F en °C', '2 tasses en ml'); Tip = 'Marche aussi avec livres, onces, pieds, pouces, km/h, mph…' }
    @{ N = 'Presse-papiers'; I = 0xE8C8; D = 'Nyx retient tes 10 dernières copies (en mémoire seulement, jamais enregistrées) pour les ressortir.'; X = @('copies', 'copie 2'); Tip = 'Les copies des gestionnaires de mots de passe sont ignorées.' }
    @{ N = 'Jeux et hasard'; I = 0xE7FC; D = 'Des mini-jeux dans une fenêtre, et du hasard directement dans la capsule.'; X = @('jeux', 'morpion', 'morpion à 2', 'chifoumi', 'devine le nombre', 'réflexe', 'lance un dé', '2 dés', 'pile ou face', 'choisis entre pizza et sushi'); Tip = 'Au morpion contre Nyx, choisis Facile, Normal ou Imbattable.' }
    @{ N = 'Courses'; I = 0xE7BF; D = 'Une liste de courses à cocher. Chaque lundi, tout se décoche pour la nouvelle semaine.'; X = @('courses : lait, pain, oeufs', 'courses', 'vide les courses'); Tip = 'Tu peux aussi ajouter des articles directement dans la fenêtre.' }
    @{ N = 'Focus'; I = 0xE890; D = 'Nyx se fait discret pour que tu te concentres. Les alertes importantes passent toujours.'; X = @('focus 1h', 'focus', 'fin du focus'); Tip = 'Sans durée, le focus dure 25 minutes.' }
    @{ N = 'Discussion'; I = 0xE8BD; D = 'Avec Ollama, Nyx peut discuter et répondre à tes questions, 100 % sur ton PC.'; X = @('c''est quoi un trou noir ?', 'donne-moi une idée de repas', 'j''ai un rendez-vous aujourd''hui ?', 'raconte une blague', 'ça va ?'); Tip = 'Il n''a pas Internet : pas de météo ni d''actualité.' }
    @{ N = 'Nyx'; I = 0xE713; D = 'Personnalise Nyx, montre-le en capture, ou ouvre ce livre.'; X = @('réglages', 'capture', 'quelle heure il est ?', 'aide'); Tip = "Raccourci pour lui parler : $($T.Hotkey). Clic droit sur l'icône près de l'horloge pour plus d'options." }
)
$bookXaml = @'
<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation" xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"
        WindowStyle="None" AllowsTransparency="True" Background="Transparent" Topmost="True" ShowInTaskbar="False" Width="720" Height="540" ResizeMode="NoResize" WindowStartupLocation="CenterScreen" Title="Livre de Nyx">
  <Border x:Name="Card" CornerRadius="20" Margin="16" BorderThickness="1">
    <Border.Effect><DropShadowEffect BlurRadius="34" ShadowDepth="7" Opacity="0.5" Direction="270"/></Border.Effect>
    <Grid>
      <Grid.ColumnDefinitions><ColumnDefinition Width="200"/><ColumnDefinition/></Grid.ColumnDefinitions>
      <Border Grid.Column="0" Background="#12FFFFFF" CornerRadius="19,0,0,19" Padding="12,18,10,14">
        <DockPanel>
          <StackPanel DockPanel.Dock="Top" x:Name="Head" Background="#01000000" Margin="6,0,0,14">
            <TextBlock x:Name="BookTitle" FontSize="19" FontWeight="SemiBold"/>
            <TextBlock x:Name="BookSub" Text="Livre des commandes" FontSize="11" Opacity="0.6"/>
          </StackPanel>
          <ScrollViewer VerticalScrollBarVisibility="Hidden" PanningMode="VerticalOnly"><StackPanel x:Name="Chapters"/></ScrollViewer>
        </DockPanel>
      </Border>
      <Rectangle Grid.Column="1" Width="18" HorizontalAlignment="Left" IsHitTestVisible="False">
        <Rectangle.Fill><LinearGradientBrush StartPoint="0,0" EndPoint="1,0"><GradientStop Color="#55000000" Offset="0"/><GradientStop Color="#00000000" Offset="1"/></LinearGradientBrush></Rectangle.Fill>
      </Rectangle>
      <Grid Grid.Column="1" Margin="30,18,18,14">
        <Grid.RowDefinitions><RowDefinition Height="Auto"/><RowDefinition/><RowDefinition Height="Auto"/></Grid.RowDefinitions>
        <DockPanel>
          <TextBlock x:Name="Close" DockPanel.Dock="Right" Text="&#xE711;" FontFamily="Segoe MDL2 Assets" FontSize="11" Cursor="Hand" Padding="7" Opacity="0.6" Background="#01000000" VerticalAlignment="Top"/>
          <TextBlock x:Name="PageIcon" FontFamily="Segoe MDL2 Assets" FontSize="22" VerticalAlignment="Center"/>
          <TextBlock x:Name="PageTitle" FontSize="21" FontWeight="SemiBold" Margin="12,0,0,0" VerticalAlignment="Center"/>
        </DockPanel>
        <ScrollViewer Grid.Row="1" VerticalScrollBarVisibility="Auto" Margin="0,14,0,8"><StackPanel x:Name="Page"/></ScrollViewer>
        <DockPanel Grid.Row="2">
          <TextBlock x:Name="Prev" DockPanel.Dock="Left" Text="&#xE76B;" FontFamily="Segoe MDL2 Assets" FontSize="13" Cursor="Hand" Padding="8" Background="#01000000"/>
          <TextBlock x:Name="Next" DockPanel.Dock="Right" Text="&#xE76C;" FontFamily="Segoe MDL2 Assets" FontSize="13" Cursor="Hand" Padding="8" Background="#01000000"/>
          <TextBlock x:Name="PageNum" HorizontalAlignment="Center" VerticalAlignment="Center" FontSize="11" Opacity="0.55"/>
        </DockPanel>
      </Grid>
    </Grid>
  </Border>
</Window>
'@
function Book-Page([int]$i) {
    $w = $script:bookWin; if (-not $w) { return }
    $i = [math]::Max(0, [math]::Min($Book.Count - 1, $i)); $dir = if ($i -ge $script:bookIdx) { 1 } else { -1 }; $script:bookIdx = $i
    $chap = $Book[$i]
    $w.FindName('PageIcon').Text = [string][char]$chap.I; $w.FindName('PageTitle').Text = $chap.N
    $w.FindName('PageNum').Text = "$($i + 1) / $($Book.Count)"
    $k = 0
    foreach ($b in $w.FindName('Chapters').Children) {
        $sel = ($k -eq $i); $b.Background = $(if ($sel) { Br $T.Accent 0.18 } else { Br '#000000' 0.004 }); if ($sel) { $b.BringIntoView() }
        foreach ($c in $b.Child.Children) { $c.Foreground = $(if ($sel) { $accent } else { $textBr }) }
        $k++
    }
    $pg = $w.FindName('Page'); $pg.Children.Clear()
    $d = New-Object System.Windows.Controls.TextBlock; $d.Text = $chap.D; $d.TextWrapping = 'Wrap'; $d.FontSize = 14; $d.Foreground = $subBr; $d.Margin = New-Object System.Windows.Thickness(0, 0, 0, 16)
    $null = $pg.Children.Add($d)
    $h = New-Object System.Windows.Controls.TextBlock; $h.Text = 'Essaie (clique pour l''écrire à Nyx)'; $h.FontSize = 11; $h.Foreground = $accent; $h.FontWeight = 'SemiBold'; $h.Margin = New-Object System.Windows.Thickness(0, 0, 0, 8)
    $null = $pg.Children.Add($h)
    $wp = New-Object System.Windows.Controls.WrapPanel
    foreach ($x in $chap.X) { $null = $wp.Children.Add((New-Chip $x { param($s2, $e2) $t2 = [string]$s2.Tag; try { $script:bookWin.Close() } catch {}; Type-Into $t2 })) }
    $null = $pg.Children.Add($wp)
    if ($chap.Tip) {
        $tip = New-Object System.Windows.Controls.Border; $tip.CornerRadius = New-Object System.Windows.CornerRadius(12); $tip.Background = Br $T.Accent 0.10; $tip.Padding = New-Object System.Windows.Thickness(12, 9, 12, 10); $tip.Margin = New-Object System.Windows.Thickness(0, 14, 0, 0)
        $dp = New-Object System.Windows.Controls.DockPanel
        $ic = New-Object System.Windows.Controls.TextBlock; $ic.Text = [string][char]0xE82F; $ic.FontFamily = New-Object System.Windows.Media.FontFamily 'Segoe MDL2 Assets'; $ic.Foreground = $accent; $ic.Margin = New-Object System.Windows.Thickness(0, 2, 10, 0)
        [System.Windows.Controls.DockPanel]::SetDock($ic, 'Left')
        $tt = New-Object System.Windows.Controls.TextBlock; $tt.Text = $chap.Tip; $tt.TextWrapping = 'Wrap'; $tt.Foreground = $textBr; $tt.FontSize = 13
        $null = $dp.Children.Add($ic); $null = $dp.Children.Add($tt); $tip.Child = $dp
        $null = $pg.Children.Add($tip)
    }
    # tourne la page
    $tf = New-Object System.Windows.Media.TranslateTransform((34 * $dir), 0); $pg.RenderTransform = $tf; $pg.Opacity = 0
    Anim $tf $P.TX 0 320 $easeOut; Anim $pg $P.Op 1 260
}
function Show-Book([int]$start = 0) {
    try {
        if ($script:bookWin) { try { $script:bookWin.Close() } catch {} }
        $w = [Windows.Markup.XamlReader]::Parse($bookXaml); $script:bookWin = $w; $script:bookIdx = 0
        $pb = Popup-Brushes; $card = $w.FindName('Card'); $card.Background = $pb.Bg; $card.BorderBrush = $pb.Rim
        $w.FontFamily = New-Object System.Windows.Media.FontFamily $T.Font
        foreach ($n in 'BookTitle', 'BookSub', 'Close', 'PageIcon', 'PageTitle', 'Prev', 'Next', 'PageNum') { $w.FindName($n).Foreground = $textBr }
        $w.FindName('BookTitle').Text = "Le livre de $($T.Name)"
        $chs = $w.FindName('Chapters'); $k = 0
        foreach ($chap in $Book) {
            $b = New-Object System.Windows.Controls.Border; $b.CornerRadius = New-Object System.Windows.CornerRadius(10); $b.Padding = New-Object System.Windows.Thickness(9, 5, 8, 5); $b.Margin = New-Object System.Windows.Thickness(0, 0, 0, 1); $b.Cursor = 'Hand'; $b.Tag = $k
            $sp = New-Object System.Windows.Controls.StackPanel; $sp.Orientation = 'Horizontal'
            $ic = New-Object System.Windows.Controls.TextBlock; $ic.Text = [string][char]$chap.I; $ic.FontFamily = New-Object System.Windows.Media.FontFamily 'Segoe MDL2 Assets'; $ic.FontSize = 13; $ic.Width = 24; $ic.VerticalAlignment = 'Center'
            $nm = New-Object System.Windows.Controls.TextBlock; $nm.Text = $chap.N; $nm.FontSize = 13; $nm.VerticalAlignment = 'Center'
            $null = $sp.Children.Add($ic); $null = $sp.Children.Add($nm); $b.Child = $sp
            $b.Add_MouseLeftButtonUp({ param($s2, $e2) Book-Page ([int]$s2.Tag) })
            $null = $chs.Children.Add($b); $k++
        }
        $w.FindName('Close').Add_MouseLeftButtonDown({ param($s9, $e9) $e9.Handled = $true; $script:bookWin.Close() })
        $w.FindName('Prev').Add_MouseLeftButtonUp({ Book-Page ($script:bookIdx - 1) })
        $w.FindName('Next').Add_MouseLeftButtonUp({ Book-Page ($script:bookIdx + 1) })
        $w.FindName('Head').Add_MouseLeftButtonDown({ try { $script:bookWin.DragMove() } catch {} })
        $w.Add_KeyDown({ param($s2, $e2)
            switch ($e2.Key) { 'Escape' { $s2.Close() } 'Right' { Book-Page ($script:bookIdx + 1) } 'Left' { Book-Page ($script:bookIdx - 1) } 'Down' { Book-Page ($script:bookIdx + 1) } 'Up' { Book-Page ($script:bookIdx - 1) } } })
        $w.Add_Closed({ $script:bookWin = $null })
        Book-Page $start
        Pop-In $w; $w.Show(); $w.Activate() | Out-Null
    } catch { Log "Livre : $_ $($_.ScriptStackTrace)" }
}

# ------------------------- Hasard -------------------------
function Try-Random([string]$raw) {
    $x = $raw.ToLower().Trim().TrimEnd('?', '!', '.')
    if ($x -match '^(pile ou face|pile ou face \?|lance une pi[eè]ce|tire? (une )?pi[eè]ce)') {
        $r = if ($rnd.Next(2)) { 'Pile !' } else { 'Face !' }; Reply 'Pile ou face…' $r 5 'happy'; return $true }
    $m = [regex]::Match($x, '(?:nombre|chiffre)\s+(?:au hasard|al[ée]atoire)?\s*entre\s+(-?\d+)\s+et\s+(-?\d+)')
    if ($m.Success) { $a = [int]$m.Groups[1].Value; $b = [int]$m.Groups[2].Value; if ($a -gt $b) { $a, $b = $b, $a }; Reply "Entre $a et $b" "$($rnd.Next($a, $b + 1)) !" 5 'happy'; return $true }
    $m = [regex]::Match($x, '^(?:lance|jette|tire|roule)?\s*(?:(\d+|un|une|deux|trois|quatre|cinq)\s+)?d[ée]s?(?:\s*(?:à|de)?\s*(\d+)(?:\s*faces)?)?$|^(?:lance|jette)?\s*(\d*)d(\d+)$')
    if ($m.Success) {
        $words = @{ un = 1; une = 1; deux = 2; trois = 3; quatre = 4; cinq = 5 }
        $cnt = 1; $faces = 6
        if ($m.Groups[1].Success) { $cnt = if ($words.ContainsKey($m.Groups[1].Value)) { $words[$m.Groups[1].Value] } else { [int]$m.Groups[1].Value } }
        if ($m.Groups[2].Success) { $faces = [int]$m.Groups[2].Value }
        if ($m.Groups[4].Success) { $faces = [int]$m.Groups[4].Value; if ($m.Groups[3].Value) { $cnt = [int]$m.Groups[3].Value } }
        $cnt = [math]::Max(1, [math]::Min(10, $cnt)); $faces = [math]::Max(2, [math]::Min(1000, $faces))
        $rolls = @(1..$cnt | ForEach-Object { $rnd.Next(1, $faces + 1) })
        $txt = if ($cnt -eq 1) { "Tu as fait $($rolls[0]) !" } else { (($rolls -join ' + ') + " = $(($rolls | Measure-Object -Sum).Sum)") }
        Reply $(if ($cnt -eq 1) { "Dé à $faces faces" } else { "$cnt dés à $faces faces" }) $txt 6 'happy'; return $true
    }
    $m = [regex]::Match($raw.Trim().TrimEnd('?', '!', '.'), '^(?:choisis|choisi|choisir|tire au sort|d[ée]cide)\s*(?:pour moi\s*)?(?:entre\s+)?(.+)$', 'IgnoreCase')
    if ($m.Success) {
        $opts = @($m.Groups[1].Value -split '\s*,\s*|\s+ou\s+|\s+et\s+' | Where-Object { $_.Trim() })
        if ($opts.Count -ge 2) { $c = $opts[$rnd.Next($opts.Count)].Trim(); Reply 'Je choisis…' "$($c.Substring(0,1).ToUpper() + $c.Substring(1)) !" 6 'happy'; return $true }
    }
    return $false
}

# ------------------------- Liste de courses (se décoche chaque lundi) -------------------------
$coursesFile = Join-Path $dataDir 'courses.json'
$courses = New-Object System.Collections.ArrayList
$script:coursesWeek = ''
function Week-Key($d) { $cal = [Globalization.CultureInfo]::InvariantCulture.Calendar; "$($d.Year)-$($cal.GetWeekOfYear($d, 'FirstFourDayWeek', 'Monday'))" }
try { if (Test-Path $coursesFile) { $cj = Get-Content $coursesFile -Raw -Encoding UTF8 | ConvertFrom-Json; $script:coursesWeek = [string]$cj.Week; foreach ($c in @($cj.Items)) { if ($c.Text) { $null = $courses.Add([pscustomobject]@{ Text = [string]$c.Text; Done = [bool]$c.Done }) } } } } catch { Log "Courses : $_" }
function Save-Courses { [System.IO.File]::WriteAllText($coursesFile, (ConvertTo-Json -InputObject @{ Week = $script:coursesWeek; Items = @($courses) } -Depth 4), $utf8) }
function Check-CoursesWeek {
    $wk = Week-Key (Get-Date)
    if ($script:coursesWeek -ne $wk) { foreach ($c in $courses) { $c.Done = $false }; $script:coursesWeek = $wk; Save-Courses }
}
Check-CoursesWeek
function Add-Courses([string]$txt) {
    $n = 0
    foreach ($it in ($txt -split '\s*,\s*|\s+et\s+|\s*;\s*')) {
        $it = $it.Trim(); if (-not $it) { continue }
        $it = $it.Substring(0, 1).ToUpper() + $it.Substring(1)
        if (-not ($courses | Where-Object { $_.Text -eq $it })) { $null = $courses.Add([pscustomobject]@{ Text = $it; Done = $false }); $n++ }
    }
    Save-Courses; return $n
}
$listXaml = @'
<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation" xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"
        WindowStyle="None" AllowsTransparency="True" Background="Transparent" Topmost="True" ShowInTaskbar="False" Width="360" SizeToContent="Height" ResizeMode="NoResize" Title="Courses">
  <Border x:Name="Card" CornerRadius="18" Margin="14" Padding="14,12,10,12" BorderThickness="1">
    <Border.Effect><DropShadowEffect BlurRadius="26" ShadowDepth="5" Opacity="0.45" Direction="270"/></Border.Effect>
    <StackPanel>
      <DockPanel x:Name="Head" Margin="2,0,0,6" Background="#01000000">
        <TextBlock x:Name="Close" DockPanel.Dock="Right" Text="&#xE711;" FontFamily="Segoe MDL2 Assets" FontSize="10" Cursor="Hand" Padding="6" Opacity="0.6" Background="#01000000"/>
        <TextBlock x:Name="Clear" DockPanel.Dock="Right" Text="Tout effacer" FontSize="11" Cursor="Hand" Padding="6,5" Opacity="0.6" Margin="0,0,4,0" Background="#01000000"/>
        <TextBlock x:Name="Icon" Text="&#xE7BF;" FontFamily="Segoe MDL2 Assets" FontSize="15" VerticalAlignment="Center"/>
        <TextBlock x:Name="Title" Text="Courses" FontSize="15" FontWeight="SemiBold" Margin="9,0,0,0" VerticalAlignment="Center"/>
      </DockPanel>
      <TextBlock x:Name="Hint" FontSize="11" Opacity="0.6" Margin="2,0,0,8" TextWrapping="Wrap"/>
      <ScrollViewer MaxHeight="300" VerticalScrollBarVisibility="Auto"><StackPanel x:Name="List"/></ScrollViewer>
      <TextBox x:Name="Add" Margin="0,8,4,0" Height="30" Padding="8,0" VerticalContentAlignment="Center" BorderThickness="0" FontSize="13"/>
    </StackPanel>
  </Border>
</Window>
'@
function Render-Courses {
    $w = $script:coursesWin; if (-not $w) { return }
    $list = $w.FindName('List'); $list.Children.Clear()
    $left = @($courses | Where-Object { -not $_.Done }).Count
    $w.FindName('Hint').Text = if ($courses.Count) { "$left à acheter · tout se décoche chaque lundi" } else { 'Ta liste est vide. Écris un article ci-dessous (ou plusieurs séparés par des virgules).' }
    foreach ($c in $courses) {
        $row = New-Object System.Windows.Controls.DockPanel; $row.Margin = New-Object System.Windows.Thickness(0, 1, 4, 1); $row.Background = Br '#000000' 0.004; $row.Cursor = 'Hand'; $row.Tag = $c.Text
        $ck = New-Object System.Windows.Controls.Border; $ck.Width = 16; $ck.Height = 16; $ck.CornerRadius = New-Object System.Windows.CornerRadius(8); $ck.BorderThickness = New-Object System.Windows.Thickness(1.5)
        $ck.BorderBrush = $(if ($c.Done) { $accent } else { $subBr }); $ck.Background = $(if ($c.Done) { $accent } else { Br '#000000' 0.004 }); $ck.Margin = New-Object System.Windows.Thickness(2, 5, 10, 5)
        [System.Windows.Controls.DockPanel]::SetDock($ck, 'Left')
        $del = New-Object System.Windows.Controls.TextBlock; $del.Text = [string][char]0xE711; $del.FontFamily = New-Object System.Windows.Media.FontFamily 'Segoe MDL2 Assets'; $del.FontSize = 9; $del.Foreground = $subBr; $del.Padding = New-Object System.Windows.Thickness(6); $del.VerticalAlignment = 'Center'; $del.Tag = $c.Text
        [System.Windows.Controls.DockPanel]::SetDock($del, 'Right')
        $del.Add_MouseLeftButtonUp({ param($s2, $e2) $x = $courses | Where-Object { $_.Text -eq $s2.Tag } | Select-Object -First 1; if ($x) { $courses.Remove($x); Save-Courses; Render-Courses }; $e2.Handled = $true })
        $tx = New-Object System.Windows.Controls.TextBlock; $tx.Text = $c.Text; $tx.FontSize = 14; $tx.Foreground = $textBr; $tx.VerticalAlignment = 'Center'
        if ($c.Done) { $tx.TextDecorations = [System.Windows.TextDecorations]::Strikethrough; $tx.Opacity = 0.45 }
        $null = $row.Children.Add($ck); $null = $row.Children.Add($del); $null = $row.Children.Add($tx)
        $row.Add_MouseLeftButtonUp({ param($s2, $e2) $x = $courses | Where-Object { $_.Text -eq $s2.Tag } | Select-Object -First 1; if ($x) { $x.Done = -not $x.Done; Save-Courses; Render-Courses } })
        $null = $list.Children.Add($row)
    }
}
function Show-Courses {
    try {
        Check-CoursesWeek
        if ($script:coursesWin) { try { $script:coursesWin.Close() } catch {} }
        $w = [Windows.Markup.XamlReader]::Parse($listXaml); $script:coursesWin = $w
        $pb = Popup-Brushes; $card = $w.FindName('Card'); $card.Background = $pb.Bg; $card.BorderBrush = $pb.Rim
        $w.FontFamily = New-Object System.Windows.Media.FontFamily $T.Font
        foreach ($n in 'Title', 'Close', 'Clear', 'Hint', 'Icon') { $w.FindName($n).Foreground = $textBr }
        $add = $w.FindName('Add'); $add.Background = Br '#FFFFFF' 0.08; $add.Foreground = $textBr; $add.CaretBrush = $textBr
        $add.Add_KeyDown({ param($s2, $e2) if ($e2.Key -eq 'Return' -and $s2.Text.Trim()) { $null = Add-Courses $s2.Text; $s2.Text = ''; Render-Courses; $e2.Handled = $true } elseif ($e2.Key -eq 'Escape') { $script:coursesWin.Close() } })
        $w.FindName('Close').Add_MouseLeftButtonDown({ param($s9, $e9) $e9.Handled = $true; $script:coursesWin.Close() })
        $w.FindName('Clear').Add_MouseLeftButtonDown({ param($s9, $e9) $e9.Handled = $true; $courses.Clear(); Save-Courses; Render-Courses })
        $w.FindName('Head').Add_MouseLeftButtonDown({ try { $script:coursesWin.DragMove() } catch {} })
        $w.Add_Closed({ $script:coursesWin = $null })
        $w.Left = $win.Left + $WinW / 2 - 180; $w.Top = Popup-Top 420
        Render-Courses; Pop-In $w; $w.Show(); $w.Activate() | Out-Null; $add.Focus() | Out-Null
    } catch { Log "Courses : $_" }
}

# ------------------------- Mini-jeux -------------------------
$gamesXaml = @'
<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation" xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"
        WindowStyle="None" AllowsTransparency="True" Background="Transparent" Topmost="True" ShowInTaskbar="False" Width="440" SizeToContent="Height" ResizeMode="NoResize" WindowStartupLocation="CenterScreen" Title="Jeux de Nyx">
  <Border x:Name="Card" CornerRadius="20" Margin="16" Padding="18,14,18,16" BorderThickness="1">
    <Border.Effect><DropShadowEffect BlurRadius="30" ShadowDepth="6" Opacity="0.5" Direction="270"/></Border.Effect>
    <DockPanel>
      <DockPanel DockPanel.Dock="Top" x:Name="Head" Background="#01000000" Margin="0,0,0,10">
        <TextBlock x:Name="Close" DockPanel.Dock="Right" Text="&#xE711;" FontFamily="Segoe MDL2 Assets" FontSize="11" Cursor="Hand" Padding="7" Opacity="0.6" Background="#01000000"/>
        <TextBlock x:Name="Icon" Text="&#xE7FC;" FontFamily="Segoe MDL2 Assets" FontSize="17" VerticalAlignment="Center"/>
        <TextBlock x:Name="Title" FontSize="17" FontWeight="SemiBold" Margin="10,0,0,0" VerticalAlignment="Center"/>
      </DockPanel>
      <WrapPanel x:Name="Tabs" DockPanel.Dock="Top" Margin="0,0,0,12"/>
      <Grid x:Name="Body"/>
    </DockPanel>
  </Border>
</Window>
'@
$GameNames = [ordered]@{ morpion = 'Morpion'; chifoumi = 'Chifoumi'; devine = 'Devine le nombre'; reflexe = 'Réflexe' }
$GS = @{ ttt = $null; tttMode = 'nyx'; tttLevel = 'normal'; score = @{ x = 0; o = 0; n = 0 }; rps = @{ me = 0; nyx = 0 }; guess = 0; tries = 0; refState = 'idle'; refStart = $null; refTimer = $null }
function New-TextBlockG($t, $size = 14, $wt = 'Normal', $col = $null) { $b = New-Object System.Windows.Controls.TextBlock; $b.Text = $t; $b.FontSize = $size; $b.FontWeight = $wt; $b.Foreground = $(if ($col) { $col } else { $textBr }); $b.TextWrapping = 'Wrap'; $b }
function New-BigButton($label, $tag, $handler, $w = 0) {
    $b = New-Object System.Windows.Controls.Border; $b.CornerRadius = New-Object System.Windows.CornerRadius(14); $b.Background = Br '#FFFFFF' 0.08; $b.BorderBrush = Br '#FFFFFF' 0.12; $b.BorderThickness = New-Object System.Windows.Thickness(1)
    $b.Padding = New-Object System.Windows.Thickness(14, 10, 14, 10); $b.Margin = New-Object System.Windows.Thickness(4); $b.Cursor = 'Hand'; $b.Tag = $tag; if ($w) { $b.Width = $w }
    $t = New-TextBlockG $label 15 'SemiBold'; $t.HorizontalAlignment = 'Center'; $t.TextAlignment = 'Center'; $b.Child = $t
    $b.Add_MouseEnter({ param($s2, $e2) $s2.BorderBrush = $accent; $s2.Background = Br $T.Accent 0.16 }); $b.Add_MouseLeave({ param($s2, $e2) $s2.BorderBrush = Br '#FFFFFF' 0.12; $s2.Background = Br '#FFFFFF' 0.08 })
    $b.Add_MouseLeftButtonUp($handler); $b
}
function Game-Tab([string]$g) {
    $w = $script:gamesWin; if (-not $w) { return }
    $script:gameCur = $g
    if ($GS.refTimer) { $GS.refTimer.Stop() }
    $w.FindName('Title').Text = $GameNames[$g]
    foreach ($b in $w.FindName('Tabs').Children) { $sel = $b.Tag -eq $g; $b.Background = $(if ($sel) { Br $T.Accent 0.2 } else { Br '#FFFFFF' 0.06 }); $b.Child.Foreground = $(if ($sel) { $accent } else { $textBr }) }
    $body = $w.FindName('Body'); $body.Children.Clear()
    $sp = New-Object System.Windows.Controls.StackPanel; $null = $body.Children.Add($sp); $script:gBody = $sp
    $tf = New-Object System.Windows.Media.TranslateTransform(0, 16); $sp.RenderTransform = $tf; $sp.Opacity = 0; Anim $tf $P.TY 0 300 $easeOut; Anim $sp $P.Op 1 220
    switch ($g) { 'morpion' { Build-TTT } 'chifoumi' { Build-RPS } 'devine' { Build-Guess } 'reflexe' { Build-Reflex } }
}
function Show-Games([string]$g = 'morpion') {
    try {
        if ($script:gamesWin) { try { $script:gamesWin.Close() } catch {} }
        $w = [Windows.Markup.XamlReader]::Parse($gamesXaml); $script:gamesWin = $w
        $pb = Popup-Brushes; $card = $w.FindName('Card'); $card.Background = $pb.Bg; $card.BorderBrush = $pb.Rim
        $w.FontFamily = New-Object System.Windows.Media.FontFamily $T.Font
        foreach ($n in 'Title', 'Close', 'Icon') { $w.FindName($n).Foreground = $textBr }
        $tabs = $w.FindName('Tabs')
        foreach ($k in $GameNames.Keys) {
            $b = New-Object System.Windows.Controls.Border; $b.CornerRadius = New-Object System.Windows.CornerRadius(12); $b.Padding = New-Object System.Windows.Thickness(11, 5, 11, 6); $b.Margin = New-Object System.Windows.Thickness(0, 0, 6, 6); $b.Cursor = 'Hand'; $b.Tag = $k
            $b.Child = New-TextBlockG $GameNames[$k] 13; $b.Add_MouseLeftButtonUp({ param($s2, $e2) Game-Tab $s2.Tag }); $null = $tabs.Children.Add($b)
        }
        $w.FindName('Close').Add_MouseLeftButtonDown({ param($s9, $e9) $e9.Handled = $true; $script:gamesWin.Close() })
        $w.FindName('Head').Add_MouseLeftButtonDown({ param($s9, $e9) if ($e9.Handled) { return }; try { $script:gamesWin.DragMove() } catch {} })
        $w.Add_KeyDown({ param($s2, $e2) if ($e2.Key -eq 'Escape') { $s2.Close() } })
        $w.Add_Closed({ if ($GS.refTimer) { $GS.refTimer.Stop() }; $script:gamesWin = $null })
        Game-Tab $g
        Pop-In $w; $w.Show(); $w.Activate() | Out-Null
    } catch { Log "Jeux : $_ $($_.ScriptStackTrace)" }
}

# ---- Morpion ----
$TTTLines = @(@(0, 1, 2), @(3, 4, 5), @(6, 7, 8), @(0, 3, 6), @(1, 4, 7), @(2, 5, 8), @(0, 4, 8), @(2, 4, 6))
function TTT-Winner($b) { foreach ($l in $TTTLines) { if ($b[$l[0]] -and $b[$l[0]] -eq $b[$l[1]] -and $b[$l[1]] -eq $b[$l[2]]) { return @($b[$l[0]], $l) } }; if (-not ($b -contains '')) { return @('nul', $null) }; $null }
function TTT-NyxMove {
    $b = $GS.ttt; $free = @(0..8 | Where-Object { $b[$_] -eq '' }); if (-not $free) { return }
    $mist = switch ($GS.tttLevel) { 'facile' { 0.55 } 'normal' { 0.2 } default { 0 } }
    if ($rnd.NextDouble() -lt $mist -or $free.Count -eq 9) { return $free[$rnd.Next($free.Count)] }
    return [NyxTTT]::Best((($b | ForEach-Object { if ($_) { $_ } else { ' ' } }) -join ''))
}
function Build-TTT {
    $sp = $script:gBody
    $opts = New-Object System.Windows.Controls.WrapPanel; $opts.HorizontalAlignment = 'Center'
    foreach ($o in @(@('nyx', "Contre $($T.Name)"), @('2j', 'À 2 joueurs'))) {
        $mb = New-BigButton $o[1] $o[0] { param($s2, $e2) $GS.tttMode = $s2.Tag; $GS.score = @{ x = 0; o = 0; n = 0 }; Game-Tab 'morpion' }
        if ($GS.tttMode -eq $o[0]) { $mb.BorderBrush = $accent; $mb.Background = Br $T.Accent 0.2; $mb.Child.Foreground = $accent; $mb.Add_MouseLeave({ param($s2, $e2) $s2.BorderBrush = $accent; $s2.Background = Br $T.Accent 0.2 }) }
        $null = $opts.Children.Add($mb)
    }
    $null = $sp.Children.Add($opts)
    if ($GS.tttMode -eq 'nyx') {
        $lv = New-Object System.Windows.Controls.WrapPanel; $lv.HorizontalAlignment = 'Center'; $lv.Margin = New-Object System.Windows.Thickness(0, 0, 0, 4)
        foreach ($o in @(@('facile', 'Facile'), @('normal', 'Normal'), @('imbattable', 'Imbattable'))) {
            $c = New-Chip $o[1] { param($s2, $e2) $GS.tttLevel = $s2.Tag; Game-Tab 'morpion' }; $c.Tag = $o[0]
            if ($GS.tttLevel -eq $o[0]) { $c.BorderBrush = $accent; $c.Child.Foreground = $accent }
            $null = $lv.Children.Add($c)
        }
        $null = $sp.Children.Add($lv)
    }
    $st = New-TextBlockG '' 14 'SemiBold'; $st.HorizontalAlignment = 'Center'; $st.Margin = New-Object System.Windows.Thickness(0, 4, 0, 8); $script:tttStatus = $st; $null = $sp.Children.Add($st)
    $grid = New-Object System.Windows.Controls.Primitives.UniformGrid; $grid.Rows = 3; $grid.Columns = 3; $grid.Width = 246; $grid.Height = 246; $script:tttGrid = $grid
    for ($i = 0; $i -lt 9; $i++) {
        $cell = New-Object System.Windows.Controls.Border; $cell.CornerRadius = New-Object System.Windows.CornerRadius(14); $cell.Margin = New-Object System.Windows.Thickness(4); $cell.Background = Br '#FFFFFF' 0.07; $cell.Cursor = 'Hand'; $cell.Tag = $i
        $tx = New-TextBlockG '' 40 'Bold'; $tx.HorizontalAlignment = 'Center'; $tx.VerticalAlignment = 'Center'; $cell.Child = $tx
        $cell.Add_MouseEnter({ param($s2, $e2) if (-not $GS.tttOver -and $GS.ttt[$s2.Tag] -eq '') { $s2.Background = Br '#FFFFFF' 0.13 } }); $cell.Add_MouseLeave({ param($s2, $e2) if ($s2.Tag -ne $null) { $s2.Background = Br '#FFFFFF' 0.07 } })
        $cell.Add_MouseLeftButtonUp({ param($s2, $e2) TTT-Play ([int]$s2.Tag) })
        $null = $grid.Children.Add($cell)
    }
    $null = $sp.Children.Add($grid)
    $sc = New-TextBlockG '' 12; $sc.HorizontalAlignment = 'Center'; $sc.Opacity = 0.7; $sc.Margin = New-Object System.Windows.Thickness(0, 10, 0, 0); $script:tttScore = $sc; $null = $sp.Children.Add($sc)
    $again = New-BigButton 'Rejouer' 'again' { TTT-New } 160; $again.HorizontalAlignment = 'Center'; $null = $sp.Children.Add($again)
    TTT-New
}
function TTT-Render {
    $cells = $script:tttGrid.Children
    for ($i = 0; $i -lt 9; $i++) {
        $v = $GS.ttt[$i]; $tx = $cells[$i].Child; $tx.Text = $v
        $tx.Foreground = $(if ($v -eq 'X') { $accent } else { $textBr })
    }
    $sX = if ($GS.tttMode -eq 'nyx') { 'Toi' } else { 'X' }; $sO = if ($GS.tttMode -eq 'nyx') { $T.Name } else { 'O' }
    $script:tttScore.Text = "$sX $($GS.score.x)  ·  $sO $($GS.score.o)  ·  nuls $($GS.score.n)"
}
function TTT-New {
    if ($script:gameCur -eq 'morpion' -and -not $script:tttGrid) { return }
    $GS.ttt = @('', '', '', '', '', '', '', '', ''); $GS.tttTurn = 'X'; $GS.tttOver = $false
    foreach ($c in $script:tttGrid.Children) { $c.Background = Br '#FFFFFF' 0.07 }
    $script:tttStatus.Text = if ($GS.tttMode -eq 'nyx') { 'À toi de jouer (tu es X)' } else { 'Au tour de X' }
    TTT-Render
}
function TTT-End($res) {
    $GS.tttOver = $true
    if ($res[0] -eq 'nul') { $GS.score.n++; $script:tttStatus.Text = 'Match nul !' }
    else {
        if ($res[0] -eq 'X') { $GS.score.x++ } else { $GS.score.o++ }
        foreach ($i in $res[1]) { $script:tttGrid.Children[$i].Background = Br $T.Accent 0.3 }
        $script:tttStatus.Text = if ($GS.tttMode -eq 'nyx') { if ($res[0] -eq 'X') { 'Bravo, tu as gagné !' } else { "$($T.Name) a gagné !" } } else { "$($res[0]) a gagné !" }
        if ($GS.tttMode -eq 'nyx') { Reply $(if ($res[0] -eq 'X') { 'Bien joué !' } else { 'Gagné !' }) 'Une revanche ?' 4 $(if ($res[0] -eq 'X') { 'wow' } else { 'happy' }) }
    }
    TTT-Render
}
function TTT-Play([int]$i) {
    if ($GS.tttOver -or $GS.ttt[$i] -ne '') { return }
    if ($GS.tttMode -eq 'nyx' -and $GS.tttTurn -ne 'X') { return }
    $GS.ttt[$i] = $GS.tttTurn; TTT-Render
    $res = TTT-Winner $GS.ttt; if ($res) { TTT-End $res; return }
    $GS.tttTurn = if ($GS.tttTurn -eq 'X') { 'O' } else { 'X' }
    if ($GS.tttMode -eq '2j') { $script:tttStatus.Text = "Au tour de $($GS.tttTurn)"; return }
    $script:tttStatus.Text = "$($T.Name) réfléchit…"
    $t2 = New-Object System.Windows.Threading.DispatcherTimer; $t2.Interval = [TimeSpan]::FromMilliseconds(450 + $rnd.Next(400))
    $t2.Add_Tick({ param($s2, $e2) $s2.Stop()
        if ($GS.tttOver) { return }
        $m = TTT-NyxMove; if ($null -ne $m) { $GS.ttt[$m] = 'O' }
        TTT-Render; $res = TTT-Winner $GS.ttt; if ($res) { TTT-End $res; return }
        $GS.tttTurn = 'X'; $script:tttStatus.Text = 'À toi !' })
    $t2.Start()
}

# ---- Chifoumi ----
$RPS = @(@('pierre', "$([char]0x270A)  Pierre"), @('feuille', "$([char]0x270B)  Feuille"), @('ciseaux', "$([char]0x270C)  Ciseaux"))
function Build-RPS {
    $sp = $script:gBody
    $null = $sp.Children.Add((New-TextBlockG "Choisis ton coup, $($T.Name) choisit en même temps." 13 'Normal' $subBr))
    $row = New-Object System.Windows.Controls.Primitives.UniformGrid; $row.Columns = 3; $row.Margin = New-Object System.Windows.Thickness(0, 12, 0, 12)
    foreach ($r in $RPS) { $null = $row.Children.Add((New-BigButton $r[1] $r[0] { param($s2, $e2) RPS-Play $s2.Tag })) }
    $null = $sp.Children.Add($row)
    $res = New-TextBlockG 'À toi !' 22 'SemiBold'; $res.HorizontalAlignment = 'Center'; $res.TextAlignment = 'Center'; $res.Margin = New-Object System.Windows.Thickness(0, 18, 0, 6); $script:rpsRes = $res; $null = $sp.Children.Add($res)
    $det = New-TextBlockG '' 14 'Normal' $subBr; $det.HorizontalAlignment = 'Center'; $det.TextAlignment = 'Center'; $script:rpsDet = $det; $null = $sp.Children.Add($det)
    $sc = New-TextBlockG '' 13; $sc.HorizontalAlignment = 'Center'; $sc.Opacity = 0.7; $sc.Margin = New-Object System.Windows.Thickness(0, 26, 0, 0); $script:rpsScore = $sc; $null = $sp.Children.Add($sc)
    $script:rpsScore.Text = "Toi $($GS.rps.me)  ·  $($T.Name) $($GS.rps.nyx)"
}
function RPS-Play($me) {
    $k = @('pierre', 'feuille', 'ciseaux'); $nyx = $k[$rnd.Next(3)]
    $beats = @{ pierre = 'ciseaux'; feuille = 'pierre'; ciseaux = 'feuille' }
    $lbl = @{}; foreach ($r in $RPS) { $lbl[$r[0]] = $r[1] }
    if ($me -eq $nyx) { $script:rpsRes.Text = 'Égalité !'; $mood = 'confused' }
    elseif ($beats[$me] -eq $nyx) { $script:rpsRes.Text = 'Tu gagnes !'; $GS.rps.me++; $mood = 'wow' }
    else { $script:rpsRes.Text = "$($T.Name) gagne !"; $GS.rps.nyx++; $mood = 'happy' }
    $script:rpsDet.Text = "Toi : $($lbl[$me])     $($T.Name) : $($lbl[$nyx])"
    $script:rpsScore.Text = "Toi $($GS.rps.me)  ·  $($T.Name) $($GS.rps.nyx)"
    $sc = New-Object System.Windows.Media.ScaleTransform(0.7, 0.7); $script:rpsRes.RenderTransformOrigin = New-Object System.Windows.Point(0.5, 0.5); $script:rpsRes.RenderTransform = $sc
    Anim $sc $P.SX 1 350 $easeBack; Anim $sc $P.SY 1 350 $easeBack
    Reply $script:rpsRes.Text $script:rpsDet.Text 3 $mood
}

# ---- Devine le nombre ----
function Build-Guess {
    $sp = $script:gBody
    $GS.guess = $rnd.Next(1, 101); $GS.tries = 0
    $null = $sp.Children.Add((New-TextBlockG "J'ai choisi un nombre entre 1 et 100. Trouve-le !" 15 'SemiBold'))
    $tb = New-Object System.Windows.Controls.TextBox; $tb.Height = 40; $tb.FontSize = 20; $tb.Margin = New-Object System.Windows.Thickness(0, 16, 0, 10); $tb.Padding = New-Object System.Windows.Thickness(12, 0, 12, 0)
    $tb.VerticalContentAlignment = 'Center'; $tb.BorderThickness = New-Object System.Windows.Thickness(0); $tb.Background = Br '#FFFFFF' 0.08; $tb.Foreground = $textBr; $tb.CaretBrush = $textBr
    $tb.Add_KeyDown({ param($s2, $e2) if ($e2.Key -eq 'Return') { Guess-Try $s2; $e2.Handled = $true } })
    $null = $sp.Children.Add($tb)
    $msg = New-TextBlockG 'Écris un nombre puis Entrée.' 18 'SemiBold'; $msg.HorizontalAlignment = 'Center'; $msg.Margin = New-Object System.Windows.Thickness(0, 14, 0, 4); $script:guessMsg = $msg; $null = $sp.Children.Add($msg)
    $tr = New-TextBlockG '' 13 'Normal' $subBr; $tr.HorizontalAlignment = 'Center'; $script:guessTries = $tr; $null = $sp.Children.Add($tr)
    $again = New-BigButton 'Nouveau nombre' 'again' { Game-Tab 'devine' } 200; $again.HorizontalAlignment = 'Center'; $again.Margin = New-Object System.Windows.Thickness(0, 24, 0, 0); $null = $sp.Children.Add($again)
    $tb.Focus() | Out-Null
}
function Guess-Try($tb) {
    $v = 0; if (-not [int]::TryParse($tb.Text.Trim(), [ref]$v)) { $script:guessMsg.Text = 'Un nombre, s''il te plaît !'; return }
    $GS.tries++; $tb.Text = ''
    if ($v -eq $GS.guess) { $script:guessMsg.Text = "Bravo ! C'était $v."; $script:guessTries.Text = "Trouvé en $($GS.tries) essai(s)"; Reply 'Trouvé !' "En $($GS.tries) essai(s)" 4 'wow' }
    elseif ($v -lt $GS.guess) { $script:guessMsg.Text = "Plus grand que $v $([char]0x2191)"; $script:guessTries.Text = "$($GS.tries) essai(s)" }
    else { $script:guessMsg.Text = "Plus petit que $v $([char]0x2193)"; $script:guessTries.Text = "$($GS.tries) essai(s)" }
}

# ---- Réflexe ----
function Build-Reflex {
    $sp = $script:gBody
    $null = $sp.Children.Add((New-TextBlockG "Clique sur la zone dès que $($T.Name) cligne des yeux. Pas avant !" 14 'Normal' $subBr))
    $zone = New-Object System.Windows.Controls.Border; $zone.Height = 230; $zone.CornerRadius = New-Object System.Windows.CornerRadius(20); $zone.Margin = New-Object System.Windows.Thickness(0, 14, 0, 10); $zone.Background = Br '#FFFFFF' 0.06; $zone.Cursor = 'Hand'
    $g = New-Object System.Windows.Controls.Grid
    $pill = New-Object System.Windows.Controls.Border; $pill.Width = 170; $pill.Height = 62; $pill.CornerRadius = New-Object System.Windows.CornerRadius(31); $pill.Background = Br '#000000' 0.85; $pill.HorizontalAlignment = 'Center'; $pill.VerticalAlignment = 'Center'
    $eyes = New-Object System.Windows.Controls.StackPanel; $eyes.Orientation = 'Horizontal'; $eyes.HorizontalAlignment = 'Center'; $eyes.VerticalAlignment = 'Center'
    $script:refEyeScale = New-Object System.Windows.Media.ScaleTransform(1, 1)
    foreach ($sd in 0, 1) { $e = New-Object System.Windows.Controls.Border; $e.Width = 15; $e.Height = 26; $e.CornerRadius = New-Object System.Windows.CornerRadius(7.5); $e.Background = Br '#FFFFFF'; $e.Margin = New-Object System.Windows.Thickness(9, 0, 9, 0); $e.RenderTransformOrigin = New-Object System.Windows.Point(0.5, 0.5); $e.RenderTransform = $script:refEyeScale; $null = $eyes.Children.Add($e) }
    $pill.Child = $eyes; $null = $g.Children.Add($pill)
    $lbl = New-TextBlockG 'Clique pour commencer' 16 'SemiBold'; $lbl.HorizontalAlignment = 'Center'; $lbl.VerticalAlignment = 'Bottom'; $lbl.Margin = New-Object System.Windows.Thickness(0, 0, 0, 18); $script:refLbl = $lbl; $null = $g.Children.Add($lbl)
    $zone.Child = $g; $script:refZone = $zone
    $zone.Add_MouseLeftButtonDown({ Reflex-Click })
    $null = $sp.Children.Add($zone)
    $best = if ($memory.reflexBest) { "Meilleur temps : $($memory.reflexBest) ms" } else { 'Pas encore de record' }
    $bt = New-TextBlockG $best 13 'Normal' $subBr; $bt.HorizontalAlignment = 'Center'; $script:refBest = $bt; $null = $sp.Children.Add($bt)
    $GS.refState = 'idle'
}
function Reflex-Click {
    switch ($GS.refState) {
        'idle' {
            $GS.refState = 'wait'; $script:refLbl.Text = 'Attends qu''il cligne…'; $script:refZone.Background = Br '#FFFFFF' 0.06; $script:refEyeScale.ScaleY = 1
            $GS.refTimer = New-Object System.Windows.Threading.DispatcherTimer; $GS.refTimer.Interval = [TimeSpan]::FromMilliseconds(1400 + $rnd.Next(2800))
            $GS.refTimer.Add_Tick({ param($s2, $e2) $s2.Stop(); if ($GS.refState -ne 'wait') { return }
                $GS.refState = 'go'; $GS.refStart = [System.Diagnostics.Stopwatch]::StartNew()
                $script:refEyeScale.ScaleY = 0.08; $script:refZone.Background = Br $T.Accent 0.28; $script:refLbl.Text = 'MAINTENANT !' })
            $GS.refTimer.Start()
        }
        'wait' { $GS.refTimer.Stop(); $GS.refState = 'idle'; $script:refLbl.Text = 'Trop tôt ! Clique pour réessayer'; $script:refZone.Background = Br '#FF4D6D' 0.22; Reply 'Trop tôt !' 'Attends que je cligne' 3 'angry' }
        'go' {
            $ms = [int]$GS.refStart.ElapsedMilliseconds; $GS.refState = 'idle'; $script:refEyeScale.ScaleY = 1; $script:refZone.Background = Br '#FFFFFF' 0.06
            $rec = (-not $memory.reflexBest) -or $ms -lt [int]$memory.reflexBest
            if ($rec) { $memory.reflexBest = $ms; Save-Memory; $script:refBest.Text = "Meilleur temps : $ms ms" }
            $script:refLbl.Text = "$ms ms" + $(if ($rec) { ' · record !' } else { '' }) + '  —  clique pour rejouer'
            Reply "$ms ms" $(if ($rec) { 'Nouveau record !' } elseif ($ms -lt 250) { 'Super rapide !' } else { 'Pas mal !' }) 4 $(if ($rec) { 'wow' } else { 'happy' })
            if ($rec) { Confetti 30 }
        }
    }
}

# ------------------------- Mode jeu (plein écran) -------------------------
$S.gameMode = $false; $S.gameCheck = 0
function Check-GameMode {
    if ((N 'GameMode') -le 0 -or $script:hwnd -eq [IntPtr]::Zero) { $S.gameMode = $false; return }
    $S.gameCheck++; if ($S.gameCheck % 7 -ne 0) { return }
    $fs = $false; try { $fs = [NyxFull]::IsFullscreen($script:hwnd) } catch { }
    if ($fs -ne $S.gameMode) { $S.gameMode = $fs; Log $(if ($fs) { 'Mode jeu activé (plein écran détecté).' } else { 'Mode jeu désactivé.' }) }
}

# ------------------------- Ouvrir l'appli de musique (option, désactivée par défaut) -------------------------
# Nyx n'ouvre QUE l'appli de musique choisie, via son lien Windows (spotify:, deezer:…), et seulement quand on le lui demande.
$MusicApps = [ordered]@{
    spotify = @{ Label = 'Spotify'; Uri = 'spotify:'; Proc = 'Spotify'; Reg = 'spotify' }
    deezer  = @{ Label = 'Deezer'; Uri = 'deezer://www.deezer.com'; Proc = 'Deezer'; Reg = 'deezer' }
    ytmusic = @{ Label = 'YouTube Music (navigateur)'; Uri = 'https://music.youtube.com'; Proc = ''; Reg = '' }
    applemusic = @{ Label = 'Apple Music (navigateur)'; Uri = 'https://music.apple.com'; Proc = ''; Reg = '' }
}
function Get-MusicApps {
    $list = @()
    foreach ($k in $MusicApps.Keys) {
        $a = $MusicApps[$k]
        $ok = (-not $a.Reg) -or (Test-Path "Registry::HKEY_CLASSES_ROOT\$($a.Reg)") -or (Test-Path "Registry::HKEY_CURRENT_USER\Software\Classes\$($a.Reg)")
        if ($ok) { $list += , @($k, $a.Label) }
    }
    return $list
}
$playlistsFile = Join-Path $dataDir 'playlists.txt'
function Get-Playlists {
    $h = [ordered]@{}
    if (Test-Path $playlistsFile) { foreach ($l in Get-Content $playlistsFile -Encoding UTF8) { if ($l -match '^\s*([^#=][^=]*?)\s*=\s*(\S+)\s*$') { $h[$Matches[1].Trim().ToLower()] = $Matches[2] } } }
    $h
}
function Save-Playlists($h) {
    $lines = @('# Tes playlists pour Nyx :  nom = lien (Spotify, Deezer ou YouTube Music)')
    foreach ($k in $h.Keys) { $lines += "$k = $($h[$k])" }
    [System.IO.File]::WriteAllLines($playlistsFile, $lines, (New-Object System.Text.UTF8Encoding($true)))
}
function Convert-MusicLink([string]$url) {
    # n'accepte que des liens de services de musique, et les transforme en lien d'appli quand c'est possible
    $m = [regex]::Match($url, '^https?://open\.spotify\.com/(?:intl-[a-z]+/)?(playlist|album|artist|track)/([A-Za-z0-9]+)')
    if ($m.Success) { return "spotify:$($m.Groups[1].Value):$($m.Groups[2].Value)" }
    if ($url -match '^spotify:(playlist|album|artist|track):[A-Za-z0-9]+$') { return $url }
    $m = [regex]::Match($url, '^https?://(?:www\.)?deezer\.com/(?:[a-z]{2}/)?(playlist|album|artist|track)/(\d+)')
    if ($m.Success) { return "deezer://www.deezer.com/$($m.Groups[1].Value)/$($m.Groups[2].Value)" }
    if ($url -match '^https?://music\.youtube\.com/') { return $url }
    return $null
}
$S.pendingPlayUntil = [datetime]::MinValue
function Launch-Music {
    if ((N 'MusicLaunch') -le 0) { Reply 'Aucune musique ouverte' 'Active « Ouvrir mon appli » dans Personnaliser… → Musique' 7 'confused'; return }
    $a = $MusicApps[$T.MusicApp]; if (-not $a) { $a = $MusicApps['spotify'] }
    $running = $a.Proc -and (Get-Process -Name $a.Proc -ErrorAction SilentlyContinue)
    if (-not $running -and -not $S.title) {
        try { Start-Process $a.Uri } catch { Reply 'Oups' "Je n'arrive pas à ouvrir $($a.Label)" 5 'confused'; return }
        Reply "J'ouvre $($a.Label)…" 'La musique arrive' 6 'happy'
    } else { Reply 'Musique !' '' 3 'happy' }
    $S.pendingPlayUntil = (Get-Date).AddSeconds(15)
    $Shared.cmd = 'play'
}
function Open-Playlist([string]$name) {
    if ((N 'MusicLaunch') -le 0) { Reply 'Option désactivée' 'Active « Ouvrir mon appli » dans Personnaliser… → Musique' 7 'confused'; return }
    $pl = Get-Playlists; $key = $name.Trim().ToLower()
    if (-not $pl.Contains($key)) {
        $known = if ($pl.Count) { 'Tes playlists : ' + (@($pl.Keys) -join ', ') } else { 'Ajoute-la : « playlist ' + $key + ' = lien »' }
        Reply "Je ne connais pas « $key »" $known 8 'confused'; return
    }
    $uri = Convert-MusicLink $pl[$key]; if (-not $uri) { Reply 'Lien invalide' 'Seuls les liens Spotify, Deezer ou YouTube Music sont acceptés' 6 'confused'; return }
    try { Start-Process $uri; Reply "Playlist « $key »" 'Elle s''ouvre dans ton appli' 5 'happy' } catch { Reply 'Oups' 'Impossible d''ouvrir la playlist' 5 'confused' }
}
function Check-PendingPlay {
    if ((Get-Date) -gt $S.pendingPlayUntil) { return }
    if ($S.status -eq 'Playing') { $S.pendingPlayUntil = [datetime]::MinValue; return }
    if ($S.status -in 'Paused', 'Stopped', 'Opened') { $Shared.cmd = 'play'; $S.pendingPlayUntil = (Get-Date).AddSeconds(2.5) }
}

# ------------------------- Humeurs -------------------------
# tl/tr = paupière haute gauche/droite (0 ouverte → 1 fermée), al/ar = inclinaison,
# b = paupière basse (sourire), s = taille des yeux, ps = taille pupille, px/py = regard fixe
$Moods = @{
    normal   = @{}
    happy    = @{ b = 0.5; bob = 1 }
    wow      = @{ s = 1.25; ps = 0.65; shake = 1 }
    sleep    = @{ tl = 0.82; tr = 0.82; py = 2; fx = 'z' }
    bored    = @{ tl = 0.5; tr = 0.5; py = 2 }
    think    = @{ tl = 0.12; tr = 0.12; px = 2; py = -2.5; fx = '…' }
    confused = @{ tl = 0.05; tr = 0.42; al = -14; ar = 14; px = -1; py = -1.5; fx = '?' }
    love     = @{ tr = 1; b = 0.35; fx = [string][char]0x2665 }
    angry    = @{ tl = 0.35; tr = 0.35; al = 18; ar = -18 }
    yawn     = @{ tl = 0.72; tr = 0.72; s = 1.12; py = -1 }
    closed   = @{ tl = 1; tr = 1 }
}
$P.Angle = [System.Windows.Media.RotateTransform]::AngleProperty
function Get-MoodVal($m, $k, $d = 0) { if ($m.ContainsKey($k)) { [double]$m[$k] } else { $d } }
function Set-Mood($mood) {
    if ($S.mood -eq $mood) { return }
    $S.mood = $mood
    $m = $Moods[$mood]; if (-not $m) { $m = @{} }
    Anim $eyes.L.Move $P.TY (-$EH + (Get-MoodVal $m 'tl') * $EH) 240 $easeOut
    Anim $eyes.R.Move $P.TY (-$EH + (Get-MoodVal $m 'tr') * $EH) 240 $easeOut
    Anim $eyes.L.Tilt $P.Angle (Get-MoodVal $m 'al') 240; Anim $eyes.R.Tilt $P.Angle (Get-MoodVal $m 'ar') 240
    Anim $bottomMove $P.TY ($EH - (Get-MoodVal $m 'b') * $EH) 300 $easeBack
    $sc = Get-MoodVal $m 's' 1; Anim $moodScale $P.SX $sc 280 $easeBack; Anim $moodScale $P.SY $sc 280 $easeBack
    $ps = Get-MoodVal $m 'ps' 1; Anim $pupilScale $P.SX $ps 200; Anim $pupilScale $P.SY $ps 200
    Anim $pupilLook $P.TX (Get-MoodVal $m 'px') 220; Anim $pupilLook $P.TY (Get-MoodVal $m 'py') 220
    if ($m.bob -and -not $script:dance) { Anim $eyesLook $P.TX 0 150; Loop $eyesLook $P.TY -1.6 1.6 380 }
    elseif ($m.shake) { Anim $eyesLook $P.TY 0 150; Loop $eyesLook $P.TX -1.6 1.6 55 }
    else { Anim $eyesLook $P.TX 0 200; Anim $eyesLook $P.TY 0 200 }
    if ($m.fx) {
        $moodFx.Text = $m.fx
        Loop $moodFx $P.Op 0.25 1 900; Loop $fxMove $P.TY 0 -3 900
    } else { Anim $moodFx $P.Op 0 200; $fxMove.BeginAnimation($P.TY, $null) }
    Orb-Mood $mood
    if ($script:ears.Count) {
        $ang = switch ($mood) { 'confused' { 30 } 'sleep' { 20 } 'bored' { 12 } 'angry' { 24 } default { 0 } }
        $esY = switch ($mood) { 'wow' { 1.18 } 'confused' { 0.85 } 'sleep' { 0.9 } default { 1 } }
        foreach ($e in $script:ears) { Anim $e.Rot ([System.Windows.Media.RotateTransform]::AngleProperty) ($ang * $e.Sd) 260 $easeBack; Anim $e.Sc $P.SY $esY 260 $easeBack }
    }
    foreach ($wr in $script:whiskerRot) { if ($mood -eq 'happy') { Loop $wr ([System.Windows.Media.RotateTransform]::AngleProperty) -4 4 380 } else { Anim $wr ([System.Windows.Media.RotateTransform]::AngleProperty) 0 200 } }
    if ($script:robotBar) { Loop $script:robotBar $P.Op 0.3 1 $(if ($mood -eq 'think') { 300 } else { 900 }) }
}
$rnd = New-Object System.Random
$blinkTimer = New-Object System.Windows.Threading.DispatcherTimer
$blinkTimer.Interval = [TimeSpan]::FromSeconds(3)
$blinkTimer.Add_Tick({
    if ($S.mood -ne 'sleep' -and $S.mood -ne 'love') {
        $a = New-Object System.Windows.Media.Animation.DoubleAnimation
        $a.From = 1; $a.To = 0.08; $a.Duration = New-Object System.Windows.Duration ([TimeSpan]::FromMilliseconds(70)); $a.AutoReverse = $true
        $blinkScale.BeginAnimation($P.SY, $a)
    }
    $blinkTimer.Interval = [TimeSpan]::FromMilliseconds($(if ($rnd.Next(6) -eq 0) { 240 } elseif ($S.mood -eq 'bored') { $rnd.Next(1500, 3000) } else { [int]($rnd.Next(2200, 5500) / $Day.Energy) }))
})
$lookTimer = New-Object System.Windows.Threading.DispatcherTimer
$lookTimer.Interval = [TimeSpan]::FromSeconds(2)
$lookTimer.Add_Tick({
    $rx = $EW * 0.22; $ry = $EH * 0.16
    switch ($S.mood) {
        'normal' {
            if ($S.mouseNear) { Anim $pupilLook $P.TX 0 200; Anim $pupilLook $P.TY 0 200; break }
            if ($detailed) { Anim $pupilLook $P.TX ($rnd.NextDouble() * 2 * $rx - $rx) 140; Anim $pupilLook $P.TY ($rnd.NextDouble() * 2 * $ry - $ry) 140 }
            if ($rnd.Next(3) -eq 0 -or -not $detailed) { Anim $eyesLook $P.TX ($rnd.Next(-3, 4)) 180 }
        }
        'bored' { Anim $pupilLook $P.TX ($(if ($rnd.Next(2)) { $rx } else { -$rx })) 400; Anim $pupilLook $P.TY $ry 400 }
        'happy' { if ($detailed) { Anim $pupilLook $P.TX ($rnd.NextDouble() * $rx - $rx / 2) 200 } }
    }
    $lookTimer.Interval = [TimeSpan]::FromMilliseconds([int]($rnd.Next(1400, 3600) / $Day.Energy))
})

# ------------------------- Mise en page -------------------------
function Apply-Layout($open, $wide, $music) {
    if ($open) {
        Anim $U.Pill $P.W $OW 480 $easeBack; Anim $U.Pill $P.H $OH 480 $easeBack
        $U.Pill.CornerRadius = PillCR 26; $U.ProgTrack.Margin = New-Object System.Windows.Thickness(26, 0, 26, 4)
        Anim $U.Small $P.Op 0 120; Anim $U.Big $P.Op 1 260 $easeOut 160
        if ($music) { $ex = $OW / 2 - 36; $ey = 22 - $CH / 2; $sc = 0.8 } else { $ex = - $OW / 2 + 48; $ey = 50 - $CH / 2; $sc = 2.0 }
    } else {
        $w = if ($wide) { N 'WidthWide' } else { N 'WidthIdle' }
        Anim $U.Pill $P.W $w 420 $easeBack; Anim $U.Pill $P.H $CH 380 $easeOut
        $U.Pill.CornerRadius = PillCR ($CH / 2); $U.ProgTrack.Margin = New-Object System.Windows.Thickness(($CH / 2), 0, ($CH / 2), 2)
        Anim $U.Big $P.Op 0 100; Anim $U.Small $P.Op 1 250 $easeOut 150
        $ex = 0; $ey = 0; $sc = 1
    }
    Anim $eyesMove $P.TX $ex 480 $easeBack; Anim $eyesMove $P.TY $ey 480 $easeBack
    Anim $eyesScale $P.SX $sc 480 $easeBack; Anim $eyesScale $P.SY $sc 480 $easeBack
}
function Vis($el, $show) { $v = if ($show) { 'Visible' } else { 'Collapsed' }; if ($el.Visibility -ne $v) { $el.Visibility = $v } }
function SetText($el, $txt) { if ($el.Text -ne $txt) { $el.Text = $txt } }

function Tick {
    $now = Get-Date
    Poll-Music
    Check-Brain
    Check-PendingPlay

    foreach ($tm in @($timers)) {
        if ($tm.End -le $now) { $timers.Remove($tm); Push-Alert 'Minuteur terminé !' $(if ($tm.Label) { $tm.Label } else { 'Le temps est écoulé.' }) }
    }
    $changed = $false
    foreach ($r in @($reminders)) {
        if ($r.When -le $now) {
            $reminders.Remove($r); $changed = $true
            $late = if (($now - $r.When).TotalMinutes -gt 2) { " (prévu $(Fmt-When $r.When))" } else { '' }
            Push-Alert 'Rappel' "$($r.Msg)$late"
        }
    }
    if ($changed) { Save-Reminders }

    $musicOn = $S.title -and ($S.status -in @('Playing', 'Paused', 'Changing', 'Opened'))
    $playing = $S.status -eq 'Playing'
    $timerTxt = ''
    if ($timers.Count -gt 0) { $nx = $timers | Sort-Object End | Select-Object -First 1; $timerTxt = Fmt-Dur ($nx.End - $now).TotalSeconds }
    $sticky = $alerts.Count -gt 0

    if ($playing -or $S.hover -or $S.typing -or $sticky) { $S.lastActive = $now }
    $chronoTxt = if ($S.chronoStart) { Fmt-Chrono ($now - $S.chronoStart).TotalSeconds } else { '' }
    $focus = $now -lt $S.focusUntil
    $idleMin = ($now - $S.lastActive).TotalMinutes
    if ($Day.Date -ne $now.Date) { $script:Day = Get-DayMood; if ($script:dance) { $script:dance.Energy = $Day.Energy } }
    $calm = $(if ((($now.Hour -ge 23 -or $now.Hour -lt 7) -and $idleMin -gt 1) -or $idleMin -ge $Day.SleepMin) { 'sleep' } elseif ($idleMin -gt 3) { 'bored' } else { 'normal' })
    if ($calm -eq 'sleep' -and $S.prevCalm -ne 'sleep') { $S.yawnUntil = $now.AddSeconds(1.8) }
    if ($S.prevCalm -in 'sleep', 'bored' -and $calm -eq 'normal') { Stretch-Wake }
    if ($calm -eq 'normal' -and $now.Hour -ge 22 -and $rnd.Next(2500) -eq 0) { $S.yawnUntil = $now.AddSeconds(1.6) }
    $S.prevCalm = $calm
    if ($now -lt $S.yawnUntil -and $calm -ne 'normal') { $calm = 'yawn' } elseif ($now -lt $S.yawnUntil) { $calm = 'yawn' }
    if ($now.Month -eq 1 -and $now.Day -eq 1 -and $now.Hour -eq 0 -and $now.Minute -lt 2 -and $S.nyDone -ne $now.Year) {
        $S.nyDone = $now.Year; Reply "Bonne année $($now.Year) !" 'Plein de bonnes choses pour cette nouvelle année' 12 'love'; Confetti 60
    }
    if ($sticky) { $a = $alerts.Peek(); $mode = 'alert'; $l1 = $a[0]; $l2 = $a[1]; $mood = 'wow' }
    elseif ($S.reply -and $now -lt $S.replyUntil) { $mode = 'reply'; $l1 = $S.reply[0]; $l2 = $S.reply[1]; $mood = $S.replyMood }
    elseif ($musicOn) { $mode = 'music'; $l1 = $S.title; $l2 = $S.artist; $mood = $(if ($playing) { 'happy' } else { $calm }) }
    else {
        $mode = 'idle'; $l1 = $T.Name; $mood = $calm
        $ev = Event-Text
        if ($reminders.Count -gt 0) { $r = $reminders[0]; $l2 = "Prochain rappel : $($r.Msg) · $(Fmt-When $r.When)" + $(if ($ev) { " · $($ev.Long)" } else { '' }) }
        elseif ($ev) { $l2 = $ev.Long }
        elseif ($timerTxt) { $l2 = 'Minuteur en cours' }
        elseif ($chronoTxt) { $l2 = "Chrono : $chronoTxt" }
        elseif ($focus) { $l2 = "Mode focus jusqu'à $($S.focusUntil.ToString('HH:mm'))" }
        else { $l2 = $(if ($script:hotkeyText) { "Clique ou $($script:hotkeyText) pour me parler · « aide »" } else { 'Clique pour me parler · tape « aide »' }) }
    }
    if ($now -lt $S.introUntil) { $mood = 'closed' }
    if ($S.typing) { $mood = 'think'; if ($mode -ne 'music') { $l1 = 'Je t''écoute…'; $l2 = '' } }
    SetText $U.L1 $l1; Set-L2 $l2 ($mode -in 'reply', 'alert')
    Set-Mood $mood

    $evS = $null; if (-not $timerTxt -and -not $playing) { $e0 = Event-Text; if ($e0) { $evS = $e0.Short } }
    $chronoTxt = if ($S.chronoStart) { Fmt-Chrono ($now - $S.chronoStart).TotalSeconds } else { '' }
    $focus = $now -lt $S.focusUntil
    $smallTxt = if ($timerTxt) { $timerTxt } elseif ($chronoTxt) { $chronoTxt } elseif ($evS -and -not $focus) { $evS } else { '' }
    # barre de progression de la musique
    $frac = -1
    if ($musicOn -and $Shared.durMs -gt 1000) {
        $pos = [double]$Shared.posMs; if ($playing -and $Shared.tlAt) { $pos += ([datetime]::UtcNow - $Shared.tlAt).TotalMilliseconds }
        $frac = [math]::Max(0, [math]::Min(1, $pos / $Shared.durMs))
    }
    Vis $U.ProgTrack ($frac -ge 0)
    if ($frac -ge 0) { $U.ProgBar.Width = [math]::Max(0, $U.ProgTrack.ActualWidth * $frac) }
    # lunettes de soleil le midi
    Set-Shades ($now.Hour -ge 12 -and $now.Hour -lt 14 -and $S.mood -in 'normal', 'happy', 'bored')
    SetText $U.TimerSmall $smallTxt; SetText $U.TimerBig $timerTxt
    Vis $U.TimerSmall ([bool]$smallTxt); Vis $U.TimerBig ([bool]$timerTxt)
    Vis $U.MiniArt ($musicOn -and $S.art); Vis $U.Art ($mode -eq 'music' -and $S.art); Vis $U.Note ($mode -eq 'music' -and -not $S.art)
    Vis $U.Buttons ($mode -eq 'music' -and -not $S.typing)
    SetText $U.BPlay $(if ($playing) { [string][char]0xE769 } else { [string][char]0xE768 })

    $eq = $playing -and -not $smallTxt
    Vis $U.Eq $eq
    if ($script:dance) { $script:dance.Active = $playing }
    if ($eq -ne $S.eqOn) {
        $S.eqOn = $eq
        if ($script:dance) { }
        elseif ($eq) { Loop $U.Q1.RenderTransform $P.SY 0.25 1 420; Loop $U.Q2.RenderTransform $P.SY 1 0.3 540; Loop $U.Q3.RenderTransform $P.SY 0.35 0.95 360 }
        else { foreach ($q in 'Q1', 'Q2', 'Q3') { $U[$q].RenderTransform.BeginAnimation($P.SY, $null) } }
    }

    $open = $S.hover -or $S.typing -or $sticky -or ($now -lt $S.peekUntil)
    Check-GameMode
    $S.oriTick = 1 + [int]$S.oriTick; if ($S.oriTick % 7 -eq 3) { try { Update-Orientation } catch {} }
    $quiet = $focus -or $S.gameMode
    $wide = ($musicOn -or [bool]$smallTxt) -and -not ($quiet -and -not $smallTxt)
    $U.Stack.Opacity = $(if ($S.gameMode -and -not $open) { 0.35 } elseif ($focus -and -not $open) { 0.6 } else { 1 })
    $showNotes = $open -and $notes.Count -gt 0 -and -not $sticky -and ($S.hover -or $now -lt $S.notesUntil)
    if ($showNotes -ne $S.notesShown) {
        $S.notesShown = $showNotes
        if ($showNotes) { $U.NotesPanel.Visibility = 'Visible'; Anim $U.NotesPanel $P.Op 1 250 $easeOut 120 } else { Anim $U.NotesPanel $P.Op 0 120; $U.NotesPanel.Visibility = 'Collapsed' }
    }
    if (-not $S.typing -and -not $sticky -and -not $focus -and -not $S.gameMode -and $now -ge $S.introUntil) { Try-Greet $now $idleMin }
    if ($now.Hour -eq 0 -and $now.Minute -eq 0 -and $now.Second -lt 2) { Check-CoursesWeek }
    $key = "$open|$wide|$($mode -eq 'music')"
    if ($key -ne $S.layoutKey) { $S.layoutKey = $key; Apply-Layout $open $wide ($mode -eq 'music') }
}

# ------------------------- Saisie -------------------------
function Start-Typing {
    if ($S.typing) { return }
    $S.typing = $true; $U.Input.Text = ''; Vis $U.Input $true
    [void][NyxWin]::SetForegroundWindow($script:hwnd); $win.Activate() | Out-Null
    $U.Input.Focus() | Out-Null; [System.Windows.Input.Keyboard]::Focus($U.Input) | Out-Null
    Tick
}
function Stop-Typing { if (-not $S.typing) { return }; $S.typing = $false; Vis $U.Input $false; Tick }

$U.Input.Add_KeyDown({
    param($sender, $e)
    if ($e.Key -eq 'Return') { $txt = $U.Input.Text; Stop-Typing; Handle-Say $txt; Tick; $e.Handled = $true }
    elseif ($e.Key -eq 'Escape') { Stop-Typing; $e.Handled = $true }
})
$U.Input.Add_LostKeyboardFocus({ Stop-Typing })
$win.Add_Deactivated({ Stop-Typing })

$U.Stack.Add_MouseEnter({ $S.hover = $true; Tick })
$U.Stack.Add_MouseLeave({ $S.hover = $false; Tick })
# Capsule flottante : clic-glisser pour la déplacer (un simple clic ouvre toujours la saisie)
$U.Pill.Add_PreviewMouseLeftButtonDown({ $S.downPt = [System.Windows.Forms.Cursor]::Position; $S.dragged = $false })
$U.Pill.Add_PreviewMouseMove({ param($s2, $e2)
    if (-not $float -or $T.LockPos -eq '1' -or $S.typing -or -not $S.downPt -or $e2.LeftButton -ne 'Pressed') { return }
    $c = [System.Windows.Forms.Cursor]::Position
    if ([math]::Abs($c.X - $S.downPt.X) + [math]::Abs($c.Y - $S.downPt.Y) -lt 8) { return }
    $S.downPt = $null; $S.dragged = $true
    try { $win.DragMove() } catch {}
    $memory.posX = [math]::Round($win.Left); $memory.posY = [math]::Round((Pill-Anchor) - $PT); Save-Memory
    Update-Orientation
})
$S.up = $false
function Pill-Anchor { if ($S.up) { $win.Top + $WinH - 8 - $CH } else { $win.Top + $PT } }   # haut de la capsule fermée (écran)
function Update-Orientation {
    if (-not $float) { return }
    $src = [System.Windows.PresentationSource]::FromVisual($win); $d = if ($src) { $src.CompositionTarget.TransformToDevice.M11 } else { 1 }
    $ay = Pill-Anchor
    $scr = [System.Windows.Forms.Screen]::FromPoint((New-Object System.Drawing.Point([int](($win.Left + $WinW / 2) * $d), [int]($ay * $d))))
    $bottom = $scr.WorkingArea.Bottom / $d
    $need = $OH + 24 + $(if ($notes.Count) { 220 } else { 0 })
    $up = ($ay + $need) -gt $bottom
    if ($up -eq $S.up) { return }
    $S.up = $up
    $U.Stack.Children.Remove($U.NotesPanel)
    if ($up) {
        # pas assez de place en dessous : Nyx s'ouvre vers le haut, les notes passent au-dessus
        $U.Stack.VerticalAlignment = 'Bottom'; $U.Stack.Margin = New-Object System.Windows.Thickness(0, 0, 0, 8)
        $U.Stack.Children.Insert(0, $U.NotesPanel); $U.NotesPanel.Margin = New-Object System.Windows.Thickness(0, 0, 0, 8)
        $win.Top = $ay + $CH + 8 - $WinH
    } else {
        $U.Stack.VerticalAlignment = 'Top'; $U.Stack.Margin = New-Object System.Windows.Thickness(0)
        $null = $U.Stack.Children.Add($U.NotesPanel); $U.NotesPanel.Margin = New-Object System.Windows.Thickness(0, 8, 0, 0)
        $win.Top = $ay - $PT
    }
}
function Popup-Top([double]$h = 380) { $ay = Pill-Anchor; if ($S.up) { [math]::Max(0, $ay - $h - 8) } else { $ay + $CH + 6 } }
function Reset-Position {
    $S.up = $false; $U.Stack.VerticalAlignment = 'Top'; $U.Stack.Margin = New-Object System.Windows.Thickness(0)
    if ($U.Stack.Children.IndexOf($U.NotesPanel) -eq 0) { $U.Stack.Children.Remove($U.NotesPanel); $null = $U.Stack.Children.Add($U.NotesPanel); $U.NotesPanel.Margin = New-Object System.Windows.Thickness(0, 8, 0, 0) }
    $win.Left = ([System.Windows.SystemParameters]::PrimaryScreenWidth - $WinW) / 2; $win.Top = 0
    $memory.Remove('posX'); $memory.Remove('posY'); Save-Memory
}
$U.Pill.Add_MouseLeftButtonUp({
    param($sender, $e)
    if ($S.dragged) { $S.dragged = $false; return }
    if ($alerts.Count -gt 0) { $null = $alerts.Dequeue(); if ($alerts.Count -gt 0) { Play-Sound }; Tick; return }
    Start-Typing
})
$U.BPrev.Add_MouseLeftButtonUp({ param($s2, $e) Media-Cmd 'prev'; $e.Handled = $true })
$U.BPlay.Add_MouseLeftButtonUp({ param($s2, $e) Media-Cmd 'toggle'; $e.Handled = $true })
$U.BNext.Add_MouseLeftButtonUp({ param($s2, $e) Media-Cmd 'next'; $e.Handled = $true })
foreach ($b in 'BPrev', 'BPlay', 'BNext') {
    $U[$b].Opacity = 0.8
    $U[$b].Add_MouseEnter({ param($s2, $e) $s2.Opacity = 1 })
    $U[$b].Add_MouseLeave({ param($s2, $e) $s2.Opacity = 0.8 })
}

# ------------------------- Fenêtre, raccourci, icône -------------------------
$script:hwnd = [IntPtr]::Zero
$win.Add_SourceInitialized({
  try {
    $script:hwnd = (New-Object System.Windows.Interop.WindowInteropHelper $win).Handle
    $ex = [NyxWin]::GetWindowLong($script:hwnd, -20)
    [void][NyxWin]::SetWindowLong($script:hwnd, -20, ($ex -bor 0x80))   # pas dans Alt+Tab
    if ($glassMode -ge 2 -and -not $streamVisible) {
        # Nyx s'exclut des captures d'écran pour pouvoir « voir » ce qu'il y a derrière lui
        if (-not [NyxWin]::SetWindowDisplayAffinity($script:hwnd, 0x11)) { Log 'Liquid Glass indisponible (Windows trop ancien) : passage en translucide.'; $script:noLiquid = $true }
    }
  } catch { Log "SourceInitialized : $_" }
})

function Make-Icon {
    $bmp = New-Object System.Drawing.Bitmap 32, 32
    $g = [System.Drawing.Graphics]::FromImage($bmp); $g.SmoothingMode = 'AntiAlias'
    $g.FillEllipse([System.Drawing.Brushes]::Black, 1, 1, 30, 30)
    $c = [System.Drawing.ColorTranslator]::FromHtml($T.Eyes)
    $eb = New-Object System.Drawing.SolidBrush $c
    $g.FillEllipse($eb, 9, 10, 5, 11); $g.FillEllipse($eb, 18, 10, 5, 11)
    $g.Dispose()
    return [System.Drawing.Icon]::FromHandle($bmp.GetHicon())
}
$startupLnk = Join-Path ([Environment]::GetFolderPath('Startup')) 'Nyx.lnk'
$tray = New-Object System.Windows.Forms.NotifyIcon
$tray.Icon = Make-Icon; $tray.Text = $T.Name; $tray.Visible = $true
$menu = New-Object System.Windows.Forms.ContextMenuStrip
$miTalk = $menu.Items.Add("Lui parler  ($($T.Hotkey))")
$miTalk.Add_Click({ Start-Typing })
$miTheme = $menu.Items.Add('Personnaliser…')
$miTheme.Font = New-Object System.Drawing.Font($miTheme.Font, [System.Drawing.FontStyle]::Bold)
$miTheme.Add_Click({ Show-Settings })
$miGames = $menu.Items.Add('Jeux')
$miGames.Add_Click({ Show-Games })
$miCourses = $menu.Items.Add('Liste de courses')
$miCourses.Add_Click({ Show-Courses })
$miBook = $menu.Items.Add('Livre des commandes')
$miBook.Add_Click({ Show-Book })
$miTeach = $menu.Items.Add('Lui apprendre des phrases (intents.txt)')
$miTeach.Add_Click({ Start-Process notepad.exe "`"$myBrainFile`"" })
$miLock = New-Object System.Windows.Forms.ToolStripMenuItem 'Verrouiller la position'
$miLock.Checked = ($T.LockPos -eq '1')
$miLock.Add_Click({
    $T.LockPos = $(if ($T.LockPos -eq '1') { '0' } else { '1' }); $miLock.Checked = ($T.LockPos -eq '1')
    try { Set-ThemeKey 'LockPos' $T.LockPos } catch { Log "Verrou : $_" }
    Reply $(if ($T.LockPos -eq '1') { 'Position verrouillée' } else { 'Position déverrouillée' }) $(if ($T.LockPos -eq '1') { 'Je ne bouge plus' } else { 'Clic-glisser pour me déplacer' }) 3 'happy'
})
$null = $menu.Items.Add($miLock)
$miPos = $menu.Items.Add('Remettre Nyx en haut au centre')
$miPos.Add_Click({ Reset-Position })
$miSnap = $menu.Items.Add('Mode capture d''écran (10 s)')
$miSnap.Add_Click({ Start-SnapMode })
$miReload = $menu.Items.Add('Redémarrer')
$miReload.Add_Click({ Restart-Nyx })
$miStart = New-Object System.Windows.Forms.ToolStripMenuItem 'Lancer au démarrage de Windows'
$miStart.Checked = Test-Path $startupLnk
$miStart.Add_Click({
    if (Test-Path $startupLnk) { Remove-Item $startupLnk -Force; $miStart.Checked = $false }
    else {
        $sh = New-Object -ComObject WScript.Shell; $l = $sh.CreateShortcut($startupLnk)
        $l.TargetPath = 'wscript.exe'; $l.Arguments = "`"$(Join-Path $dir 'Nyx.vbs')`""; $l.WorkingDirectory = $dir; $l.Save()
        $miStart.Checked = $true
    }
})
$null = $menu.Items.Add($miStart)
$null = $menu.Items.Add('-')
$miQuit = $menu.Items.Add('Quitter')
$miQuit.Add_Click({ $tray.Visible = $false; $win.Dispatcher.InvokeShutdown() })
$tray.ContextMenuStrip = $menu
$tray.Add_MouseClick({ param($s2, $e) if ($e.Button -eq 'Left') { Start-Typing } })
$tray.Add_MouseDoubleClick({ Show-Settings })

# ------------------------- Fenêtre de personnalisation -------------------------
$ThemeOrder = 'Name', 'Glass', 'Float', 'StreamVisible', 'Background', 'BackgroundOpacity', 'GlassTint', 'Shadow', 'Border', 'BorderWidth', 'Accent', 'Text', 'SubText', 'InputBackground', 'Font',
    'EyeStyle', 'Eyes', 'Pupil', 'EyeWidth', 'EyeHeight', 'EyeGap', 'EyeRoundness', 'WidthIdle', 'WidthWide', 'Height', 'OpenWidth', 'OpenHeight', 'PeekSeconds', 'Hotkey', 'ChatEnabled', 'ChatModel', 'OllamaAuto', 'OllamaIdle', 'Avatar', 'Typewriter', 'PostItColor', 'Seasonal', 'ClipHistory', 'SunStyle', 'GameMode', 'LockPos', 'MusicLaunch', 'MusicApp'
$Presets = [ordered]@{
    'Liquid Glass' = @{ Glass = '2'; Float = '1'; Background = '#000000'; BackgroundOpacity = '0.3'; Eyes = '#FFFFFF'; Pupil = '#0E0E12'; Accent = '#1ED760'; Text = '#FFFFFF'; SubText = '#C8C8D0'; EyeRoundness = '1'; InputBackground = '#30303A' }
    'Noir pur'  = @{ Glass = '0'; Float = '0'; Background = '#000000'; BackgroundOpacity = '1'; Eyes = '#FFFFFF'; Pupil = '#0E0E12'; Accent = '#1ED760'; Text = '#FFFFFF'; SubText = '#B9B9C3'; EyeRoundness = '1'; InputBackground = '#1E1E24' }
    'Jarvis'    = @{ Glass = '1'; Background = '#04101A'; BackgroundOpacity = '0.75'; Eyes = '#5ADCFF'; Pupil = '#04101A'; Accent = '#5ADCFF'; Text = '#D2F5FF'; SubText = '#6EAAC3'; EyeRoundness = '0.4'; InputBackground = '#082436' }
    'Cyberpunk' = @{ Glass = '1'; Background = '#0C0612'; BackgroundOpacity = '0.85'; Eyes = '#FFE600'; Pupil = '#FF2878'; Accent = '#FF2878'; Text = '#FFF078'; SubText = '#00E6FF'; EyeRoundness = '0'; InputBackground = '#1E0A23' }
    'Violet'    = @{ Glass = '1'; Background = '#1E1030'; BackgroundOpacity = '0.75'; Eyes = '#FFEBFF'; Pupil = '#2A1640'; Accent = '#C896FF'; Text = '#FFFFFF'; SubText = '#C8B4E6'; EyeRoundness = '1'; InputBackground = '#37235A' }
    'Pêche'     = @{ Glass = '1'; Background = '#2A1410'; BackgroundOpacity = '0.75'; Eyes = '#FFE9DC'; Pupil = '#2A1410'; Accent = '#FF9F7A'; Text = '#FFF4EE'; SubText = '#E8BCA8'; EyeRoundness = '1'; InputBackground = '#40221A' }
}
$Swatches = '#FFFFFF', '#000000', '#1ED760', '#5ADCFF', '#3D7BFF', '#C896FF', '#FF2878', '#FF9F7A', '#FFE600', '#B9B9C3'

function Set-ThemeKey($k, $v) {
    # change une seule ligne de theme.txt sans toucher au reste
    $lines = @(); if (Test-Path $themeFile) { $lines = @(Get-Content $themeFile -Encoding UTF8) }
    $found = $false
    $lines = @($lines | ForEach-Object { if ($_ -match "^\s*$k\s*=") { $found = $true; "$k = $v" } else { $_ } })
    if (-not $found) { $lines += "$k = $v" }
    [System.IO.File]::WriteAllLines($themeFile, $lines, (New-Object System.Text.UTF8Encoding($true)))
}
function Save-Theme($E) {
    $lines = @('# Thème de Nyx — modifiable depuis le menu « Personnaliser… » (clic droit sur l''icône)', '')
    foreach ($k in $ThemeOrder) { if ($E.Contains($k)) { $lines += "$k = $($E[$k])" } }
    [System.IO.File]::WriteAllLines($themeFile, $lines, (New-Object System.Text.UTF8Encoding($true)))
}
function Start-SnapMode {
    # Rend Nyx visible aux captures pendant 10 s (l'effet verre est figé pendant ce temps)
    $script:snapMode = $true; if ($script:glass) { $script:glass.Paused = $true }
    [void][NyxWin]::SetWindowDisplayAffinity($script:hwnd, 0)
    $S.peekUntil = (Get-Date).AddSeconds(10)
    $snapT = New-Object System.Windows.Threading.DispatcherTimer; $snapT.Interval = [TimeSpan]::FromSeconds(10)
    $snapT.Add_Tick({ param($s2, $e2) $s2.Stop(); $script:snapMode = $false; if ($script:glass) { $script:glass.Paused = $false }; if ($glassMode -ge 2 -and -not $streamVisible) { [void][NyxWin]::SetWindowDisplayAffinity($script:hwnd, 0x11) } })
    $snapT.Start()
    try { $tray.ShowBalloonTip(3000, $T.Name, 'Mode capture : 10 secondes pour prendre ta capture (Win+Maj+S).', 'Info') } catch {}
}
function Restart-Nyx {
    $tray.Visible = $false
    try { $mutex.ReleaseMutex() } catch {}
    Start-Process wscript.exe "`"$(Join-Path $dir 'Nyx.vbs')`""
    $win.Dispatcher.InvokeShutdown()
}

$script:setXaml = @'
<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation" xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"
        Title="Personnaliser Nyx" Width="480" Height="680" Background="#17171B" Foreground="#EDEDF2"
        WindowStartupLocation="CenterScreen" FontFamily="Segoe UI" FontSize="13" Topmost="True">
  <Grid>
    <Grid.RowDefinitions><RowDefinition Height="Auto"/><RowDefinition Height="*"/><RowDefinition Height="Auto"/></Grid.RowDefinitions>
    <Border Grid.Row="0" Height="130" Margin="16,16,16,8" CornerRadius="14" ClipToBounds="True">
      <Border.Background>
        <LinearGradientBrush StartPoint="0,0" EndPoint="1,1">
          <GradientStop Color="#5B6CFF" Offset="0"/><GradientStop Color="#C04FD8" Offset="0.5"/><GradientStop Color="#FF9A62" Offset="1"/>
        </LinearGradientBrush>
      </Border.Background>
      <Grid>
        <Border x:Name="PvPill" HorizontalAlignment="Center" VerticalAlignment="Top">
          <Grid>
            <Canvas x:Name="PvEyes" HorizontalAlignment="Center" VerticalAlignment="Top" Width="48"/>
            <StackPanel x:Name="PvEq" Orientation="Horizontal" HorizontalAlignment="Right" VerticalAlignment="Center" Margin="0,0,13,0" Height="12">
              <Rectangle Width="3" Height="12" Margin="1,0" RadiusX="1.5" RadiusY="1.5"/><Rectangle Width="3" Height="7" Margin="1,0" VerticalAlignment="Bottom" RadiusX="1.5" RadiusY="1.5"/><Rectangle Width="3" Height="10" Margin="1,0" VerticalAlignment="Bottom" RadiusX="1.5" RadiusY="1.5"/>
            </StackPanel>
          </Grid>
        </Border>
        <TextBlock x:Name="PvName" HorizontalAlignment="Center" VerticalAlignment="Bottom" Margin="0,0,0,14" FontSize="12" Foreground="#E6FFFFFF"/>
      </Grid>
    </Border>
    <ScrollViewer Grid.Row="1" VerticalScrollBarVisibility="Auto" Margin="0,0,0,4">
      <StackPanel x:Name="Form" Margin="20,4,20,12"/>
    </ScrollViewer>
    <Border Grid.Row="2" Background="#1F1F25" Padding="16,12">
      <StackPanel Orientation="Horizontal" HorizontalAlignment="Right">
        <Button x:Name="BtnCancel" Content="Annuler" Padding="16,6" Margin="0,0,8,0" Background="#2C2C34" Foreground="#EDEDF2" BorderThickness="0"/>
        <Button x:Name="BtnSave" Content="Enregistrer et appliquer" Padding="16,6" Background="#EDEDF2" Foreground="#17171B" BorderThickness="0" FontWeight="SemiBold"/>
      </StackPanel>
    </Border>
  </Grid>
</Window>
'@

function SE-N($k) { [double]::Parse(($script:E[$k] -replace ',', '.'), $inv) }
function Update-Preview {
    try {
        $E = $script:E; $pvPill = $script:pvPill; $pvEyes = $script:pvEyes
        $h = SE-N 'Height'; $w = SE-N 'WidthWide'; $op = SE-N 'BackgroundOpacity'; $glass = SE-N 'Glass'
        $pvPill.Width = $w; $pvPill.Height = $h
        if ((SE-N 'Float') -gt 0) { $pvPill.CornerRadius = New-Object System.Windows.CornerRadius($h / 2); $pvPill.Margin = New-Object System.Windows.Thickness(0, 8, 0, 0) }
        else { $pvPill.CornerRadius = New-Object System.Windows.CornerRadius(0, 0, ($h / 2), ($h / 2)); $pvPill.Margin = New-Object System.Windows.Thickness(0) }
        if ($glass -ge 2) {
            $pvPill.Background = GradStops 0 0 0 1 @(@('#FFFFFF', 0.28, 0), @($E.Background, ($op * 0.6), 0.45), @($E.Background, $op, 1))
            $pvPill.BorderBrush = GradStops 0 0 1 1 @(@('#FFFFFF', 0.75, 0), @('#FFFFFF', 0.12, 0.35), @('#FFFFFF', 0.45, 1)); $pvPill.BorderThickness = New-Object System.Windows.Thickness(1.2)
        } elseif ($glass -ge 1) {
            $pvPill.Background = Grad (ColA $E.GlassTint ($op * 0.9)) (ColA $E.Background ([math]::Min(1, $op + 0.08)))
            $pvPill.BorderBrush = Grad (ColA '#FFFFFF' 0.05) (ColA '#FFFFFF' 0.22); $pvPill.BorderThickness = New-Object System.Windows.Thickness(1, 0, 1, 1)
        } else { $pvPill.Background = Br $E.Background $op; $pvPill.BorderThickness = New-Object System.Windows.Thickness(0) }
        $pvEyes.Height = $h; $pvEyes.Children.Clear()
        $ew = SE-N 'EyeWidth'; $eh = SE-N 'EyeHeight'; $eg = SE-N 'EyeGap'; $er = SE-N 'EyeRoundness'
        if ($E.Avatar -eq 'robot') { $er = 0.15 }
        if ($E.Avatar -eq 'orb') {
            $o = New-Object System.Windows.Shapes.Ellipse; $o.Width = 16; $o.Height = 16; $o.Fill = Br $E.Accent
            $gl = New-Object System.Windows.Media.Effects.DropShadowEffect; $gl.ShadowDepth = 0; $gl.BlurRadius = 12; $gl.Color = Col $E.Accent; $o.Effect = $gl
            [System.Windows.Controls.Canvas]::SetLeft($o, 16); [System.Windows.Controls.Canvas]::SetTop($o, $h / 2 - 8); $null = $pvEyes.Children.Add($o)
        }
        if ($E.Avatar -eq 'cat') {
            $ew = 11; $eh = 9; $eg = 10
            $pvPill.Margin = New-Object System.Windows.Thickness(0, 20, 0, 0)
            foreach ($sd in -1, 1) {
                $c = New-Object System.Windows.Controls.Canvas
                $o = New-Object System.Windows.Shapes.Path; $o.Data = [System.Windows.Media.Geometry]::Parse('M0,14 Q-1,-2 9,1 Q14,4 16,14 Z'); $o.Fill = Br $E.Background ([math]::Min(1, $op + 0.5))
                $i = New-Object System.Windows.Shapes.Path; $i.Data = [System.Windows.Media.Geometry]::Parse('M3.5,13 Q3,3.5 9,4.8 Q12,7 13,13 Z'); $i.Fill = Br '#FF9AB8' 0.75
                $null = $c.Children.Add($o); $null = $c.Children.Add($i)
                $c.RenderTransform = New-Object System.Windows.Media.ScaleTransform(($sd * -1), 1, 8, 14)
                $cx = if ($sd -lt 0) { 24 - $w / 2 + [math]::Max(14, $w * 0.2) } else { 24 + $w / 2 - [math]::Max(14, $w * 0.2) }
                [System.Windows.Controls.Canvas]::SetLeft($c, $cx - 8); [System.Windows.Controls.Canvas]::SetTop($c, -8)
                $null = $pvEyes.Children.Add($c)
            }
            $ns = New-Object System.Windows.Shapes.Path; $ns.Data = [System.Windows.Media.Geometry]::Parse('M -2.4,0 L 2.4,0 L 0,2.8 Z'); $ns.Fill = Br '#FF9AB8'
            [System.Windows.Controls.Canvas]::SetLeft($ns, 24); [System.Windows.Controls.Canvas]::SetTop($ns, $h / 2 + $eh / 2 + 0.5); $null = $pvEyes.Children.Add($ns)
        }
        if ($E.Avatar -notin 'orb', 'none') { foreach ($sd in -1, 1) {
            $eb = New-Object System.Windows.Controls.Border; $eb.Width = $ew; $eb.Height = $eh; $eb.Background = Br $E.Eyes
            $eb.CornerRadius = New-Object System.Windows.CornerRadius([math]::Min($ew, $eh) / 2 * $er)
            if ($E.Avatar -eq 'cat') { $eb.CornerRadius = New-Object System.Windows.CornerRadius(0); $eb.Clip = [System.Windows.Media.Geometry]::Parse([string]::Format($inv, 'M0 {1} Q{2} {3} {0} {1} Q{2} {4} 0 {1} Z', $ew, ($eh / 2), ($ew / 2), (-$eh * 0.45), ($eh * 1.45))) }
            if ($E.EyeStyle -eq 'detailed') {
                $pp = New-Object System.Windows.Shapes.Ellipse; if ($E.Avatar -eq 'cat') { $pp.Width = [math]::Max(1.8, $ew * 0.24); $pp.Height = $eh * 0.9 } else { $pp.Width = $ew * 0.66; $pp.Height = [math]::Min($eh * 0.66, $ew * 0.79) }; $pp.Fill = Br $E.Pupil
                $eb.Child = $pp
            }
            [System.Windows.Controls.Canvas]::SetLeft($eb, 24 + $sd * $eg - $ew / 2); [System.Windows.Controls.Canvas]::SetTop($eb, $h / 2 - $eh / 2)
            $null = $pvEyes.Children.Add($eb)
        } }
        foreach ($r in $script:pvEq.Children) { $r.Fill = Br $E.Accent }
        $script:pvName.Text = "$($E.Name)  ·  aperçu"
    } catch { Log "Aperçu : $_" }
}
function New-Label($t, $sz = 13, $wt = 'Normal', $col = '#EDEDF2', $top = 0) {
    $l = New-Object System.Windows.Controls.TextBlock; $l.Text = $t; $l.FontSize = $sz; $l.FontWeight = $wt
    $l.Foreground = Br $col; $l.Margin = New-Object System.Windows.Thickness(0, $top, 0, 6); $l
}
function Add-Section($t) { $null = $script:F.Children.Add((New-Label $t 15 'SemiBold' '#FFFFFF' 14)) }
function Add-Row($label, $ctrl) {
    $g = New-Object System.Windows.Controls.Grid; $g.Margin = New-Object System.Windows.Thickness(0, 2, 0, 8)
    $c1 = New-Object System.Windows.Controls.ColumnDefinition; $c1.Width = New-Object System.Windows.GridLength(130)
    $c2 = New-Object System.Windows.Controls.ColumnDefinition
    $g.ColumnDefinitions.Add($c1); $g.ColumnDefinitions.Add($c2)
    $l = New-Label $label 13 'Normal' '#B8B8C4'; $l.VerticalAlignment = 'Center'; $l.Margin = New-Object System.Windows.Thickness(0)
    [System.Windows.Controls.Grid]::SetColumn($ctrl, 1)
    $null = $g.Children.Add($l); $null = $g.Children.Add($ctrl); $null = $script:F.Children.Add($g)
}
function New-SetTextBox($key) {
    $tb = New-Object System.Windows.Controls.TextBox; $tb.Text = $script:E[$key]; $tb.Background = Br '#26262E'; $tb.Foreground = Br '#FFFFFF'
    $tb.BorderThickness = New-Object System.Windows.Thickness(0); $tb.Padding = New-Object System.Windows.Thickness(6, 4, 6, 4); $tb.CaretBrush = Br '#FFFFFF'
    $tb.Tag = $key; $tb.Add_TextChanged({ param($s2, $e2) $script:E[$s2.Tag] = $s2.Text; Update-Preview }); $tb
}
function Add-Slider($key, $label, $min, $max, $step, $fmt = '0') {
    $sp = New-Object System.Windows.Controls.DockPanel
    $val = New-Object System.Windows.Controls.TextBlock; $val.Width = 44; $val.TextAlignment = 'Right'; $val.Foreground = Br '#EDEDF2'
    [System.Windows.Controls.DockPanel]::SetDock($val, 'Right')
    $sl = New-Object System.Windows.Controls.Slider; $sl.Minimum = $min; $sl.Maximum = $max; $sl.SmallChange = $step; $sl.TickFrequency = $step; $sl.IsSnapToTickEnabled = $true
    $sl.Value = SE-N $key; $val.Text = $sl.Value.ToString($fmt, $inv); $sl.VerticalAlignment = 'Center'
    $sl.Tag = @($key, $val, $fmt)
    $sl.Add_ValueChanged({ param($s2, $e2) $t2 = $s2.Tag; $script:E[$t2[0]] = $s2.Value.ToString($t2[2], $inv); $t2[1].Text = $script:E[$t2[0]]; Update-Preview })
    $null = $sp.Children.Add($val); $null = $sp.Children.Add($sl)
    Add-Row $label $sp
}
function Add-Color($key, $label) {
    $sp = New-Object System.Windows.Controls.WrapPanel
    $prev = New-Object System.Windows.Controls.Border; $prev.Width = 22; $prev.Height = 22; $prev.CornerRadius = New-Object System.Windows.CornerRadius(11)
    $prev.BorderBrush = Br '#55FFFFFF'; $prev.BorderThickness = New-Object System.Windows.Thickness(1); $prev.Margin = New-Object System.Windows.Thickness(0, 0, 8, 0)
    try { $prev.Background = Br $script:E[$key] } catch {}
    $tb = New-Object System.Windows.Controls.TextBox; $tb.Width = 78; $tb.Text = $script:E[$key]; $tb.Background = Br '#26262E'; $tb.Foreground = Br '#FFFFFF'
    $tb.BorderThickness = New-Object System.Windows.Thickness(0); $tb.Padding = New-Object System.Windows.Thickness(6, 3, 6, 3); $tb.CaretBrush = Br '#FFFFFF'; $tb.Margin = New-Object System.Windows.Thickness(0, 0, 8, 0)
    $tb.Tag = @($key, $prev)
    $tb.Add_TextChanged({ param($s2, $e2)
        if ($s2.Text -match '^#([0-9a-fA-F]{6}|[0-9a-fA-F]{8})$') { $script:E[$s2.Tag[0]] = $s2.Text.ToUpper(); $s2.Tag[1].Background = Br $s2.Text; Update-Preview } })
    $null = $sp.Children.Add($prev); $null = $sp.Children.Add($tb)
    foreach ($hex in $Swatches) {
        $b = New-Object System.Windows.Controls.Border; $b.Width = 16; $b.Height = 16; $b.CornerRadius = New-Object System.Windows.CornerRadius(8)
        $b.Background = Br $hex; $b.BorderBrush = Br '#40FFFFFF'; $b.BorderThickness = New-Object System.Windows.Thickness(1)
        $b.Margin = New-Object System.Windows.Thickness(2, 3, 2, 3); $b.Cursor = 'Hand'; $b.Tag = @($tb, $hex)
        $b.Add_MouseLeftButtonUp({ param($s2, $e2) $s2.Tag[0].Text = $s2.Tag[1] })
        $null = $sp.Children.Add($b)
    }
    Add-Row $label $sp
}
function Add-Choice($key, $label, $opts) {
    $cb = New-Object System.Windows.Controls.ComboBox
    foreach ($o in $opts) { $it = New-Object System.Windows.Controls.ComboBoxItem; $it.Content = $o[1]; $it.Tag = $o[0]; $null = $cb.Items.Add($it); if ($o[0] -eq $script:E[$key]) { $cb.SelectedItem = $it } }
    $cb.Tag = $key
    $cb.Add_SelectionChanged({ param($s2, $e2) if ($s2.SelectedItem) { $script:E[$s2.Tag] = [string]$s2.SelectedItem.Tag; Update-Preview } })
    Add-Row $label $cb
}
function Build-Form {
    $script:F.Children.Clear()
    Add-Section 'Styles prêts à l''emploi'
    $wp = New-Object System.Windows.Controls.WrapPanel
    foreach ($pn in $Presets.Keys) {
        $b = New-Object System.Windows.Controls.Button; $b.Content = $pn; $b.Padding = New-Object System.Windows.Thickness(12, 5, 12, 5)
        $b.Margin = New-Object System.Windows.Thickness(0, 0, 6, 6); $b.Background = Br '#2C2C34'; $b.Foreground = Br '#FFFFFF'; $b.BorderThickness = New-Object System.Windows.Thickness(0)
        $b.Tag = $pn
        $b.Add_Click({ param($s2, $e2) $pr = $Presets[$s2.Tag]; foreach ($k in $pr.Keys) { $script:E[$k] = $pr[$k] }; Build-Form; Update-Preview })
        $null = $wp.Children.Add($b)
    }
    $null = $script:F.Children.Add($wp)
    Add-Section 'Identité'
    Add-Row 'Nom' (New-SetTextBox 'Name')
    Add-Section 'Fond'
    Add-Choice 'Glass' 'Matière' @(@('2', 'Liquid Glass (Apple)'), @('1', 'Verre translucide'), @('0', 'Opaque'))
    Add-Choice 'StreamVisible' 'Stream / captures' @(@('1', 'Visible (OBS, Discord…)'), @('0', 'Caché (verre plus fidèle)'))
    Add-Choice 'LockPos' 'Déplacement' @(@('0', 'Clic-glisser pour le déplacer'), @('1', 'Position verrouillée'))
    Add-Choice 'Float' 'Position' @(@('1', 'Flottante (capsule)'), @('0', 'Collée en haut (encoche)'))
    Add-Color 'Background' 'Couleur'
    Add-Slider 'BackgroundOpacity' 'Opacité' 0.2 1 0.05 '0.00'
    Add-Section 'Couleurs'
    Add-Color 'Accent' 'Accent'
    Add-Color 'Text' 'Texte'
    Add-Color 'SubText' 'Texte secondaire'
    Add-Section 'Yeux'
    Add-Choice 'Avatar' 'Avatar' @(@('eyes', 'Yeux'), @('cat', 'Chat'))
    Add-Choice 'EyeStyle' 'Style des yeux' @(@('simple', 'Simples'), @('detailed', 'Avec pupilles'))
    Add-Color 'Eyes' 'Couleur'
    Add-Color 'Pupil' 'Pupilles'
    Add-Slider 'EyeWidth' 'Largeur' 4 16 1
    Add-Slider 'EyeHeight' 'Hauteur' 4 20 1
    Add-Slider 'EyeGap' 'Écart' 4 16 1
    Add-Slider 'EyeRoundness' 'Arrondi' 0 1 0.1 '0.0'
    Add-Section 'Taille'
    Add-Slider 'Height' 'Hauteur' 24 42 1
    Add-Slider 'WidthIdle' 'Largeur au repos' 60 160 2
    Add-Slider 'WidthWide' 'Largeur musique' 110 240 2
    Add-Slider 'OpenWidth' 'Largeur ouverte' 320 480 10
    Add-Section 'Musique'
    Add-Choice 'MusicLaunch' 'Ouvrir mon appli' @(@('0', 'Non, jamais'), @('1', 'Oui, quand je le demande'))
    $apps = Get-MusicApps; if ($apps.Count) { Add-Choice 'MusicApp' 'Mon appli' $apps }
    Add-Section 'Cerveau (discussion, 100 % local)'
    Add-Choice 'ChatEnabled' 'Discussion' @(@('1', 'Activée (Ollama)'), @('0', 'Désactivée'))
    Add-Row 'Modèle' (New-SetTextBox 'ChatModel')
    Add-Choice 'OllamaAuto' 'Ollama' @(@('1', 'Lancé et fermé par Nyx'), @('0', 'Je le gère moi-même'))
    Add-Slider 'OllamaIdle' 'Fermer après (min)' 1 30 1
    Add-Section 'Notes et post-it'
    Add-Choice 'PostItColor' 'Couleur des post-it' @(@('jaune', 'Jaune'), @('rose', 'Rose'), @('bleu', 'Bleu'), @('vert', 'Vert'), @('violet', 'Violet'), @('verre', 'Verre (comme Nyx)'))
    Add-Choice 'Seasonal' 'Déco de saison' @(@('1', 'Bonnet, citrouille, cœur…'), @('0', 'Jamais'))
    Add-Choice 'SunStyle' 'Lunettes du midi' @(@('miroir', 'Miroir coucher de soleil'), @('noir', 'Noires classiques'))
    Add-Choice 'ClipHistory' 'Presse-papiers' @(@('1', 'Retenir mes 10 dernières copies'), @('0', 'Ne rien retenir'))
    Add-Choice 'Typewriter' 'Texte animé' @(@('1', 'S''écrit lettre par lettre'), @('0', 'Apparaît d''un coup'))
    Add-Section 'Comportement'
    Add-Slider 'PeekSeconds' 'Ouverture auto (s)' 0 10 1
    Add-Choice 'GameMode' 'Mode jeu' @(@('1', 'Discret quand un jeu est en plein écran'), @('0', 'Jamais'))
    Add-Row 'Raccourci' (New-SetTextBox 'Hotkey')
    $ck = New-Object System.Windows.Controls.CheckBox; $ck.Content = 'Lancer au démarrage de Windows'; $ck.Foreground = Br '#EDEDF2'
    $ck.IsChecked = Test-Path $startupLnk; $ck.Margin = New-Object System.Windows.Thickness(0, 6, 0, 0)
    $ck.Add_Click({ param($s2, $e2)
        if ($s2.IsChecked) {
            $sh = New-Object -ComObject WScript.Shell; $l = $sh.CreateShortcut($startupLnk)
            $l.TargetPath = 'wscript.exe'; $l.Arguments = "`"$(Join-Path $dir 'Nyx.vbs')`""; $l.WorkingDirectory = $dir; $l.Save()
        } elseif (Test-Path $startupLnk) { Remove-Item $startupLnk -Force }
        $miStart.Checked = Test-Path $startupLnk })
    $null = $script:F.Children.Add($ck)
}
function Show-Settings {
    try {
        if ($script:setWin -and $script:setWin.IsVisible) { $script:setWin.Activate() | Out-Null; return }
        $script:E = [ordered]@{}; foreach ($k in $T.Keys) { $script:E[$k] = $T[$k] }
        $sw = [Windows.Markup.XamlReader]::Parse($script:setXaml); $script:setWin = $sw
        $script:F = $sw.FindName('Form'); $script:pvPill = $sw.FindName('PvPill'); $script:pvEyes = $sw.FindName('PvEyes')
        $script:pvEq = $sw.FindName('PvEq'); $script:pvName = $sw.FindName('PvName')
        Build-Form; Update-Preview
        $sw.FindName('BtnCancel').Add_Click({ $script:setWin.Close() })
        $sw.FindName('BtnSave').Add_Click({ try { Save-Theme $script:E; $script:setWin.Close(); Restart-Nyx } catch { Log "Enregistrement : $_" } })
        $sw.Show(); $sw.Activate() | Out-Null
    } catch { Log "Réglages : $_ $($_.ScriptStackTrace)" }
}

# Raccourci clavier global (theme.txt : Hotkey)
$script:hotkeyText = $T.Hotkey
try {
    $mods = 0; $vk = 0
    foreach ($part in ($T.Hotkey -split '\+')) {
        $k = $part.Trim().ToLower()
        switch ($k) { 'ctrl' { $mods = $mods -bor 2 } 'alt' { $mods = $mods -bor 1 } 'shift' { $mods = $mods -bor 4 } 'win' { $mods = $mods -bor 8 }
            'space' { $vk = 0x20 } 'espace' { $vk = 0x20 }
            default { if ($k.Length -eq 1) { $vk = [int][char]$k.ToUpper() } elseif ($k -match '^f(\d+)$') { $vk = 0x6F + [int]$Matches[1] } } }
    }
    $script:hk = New-Object NyxHotkey
    $script:hk.add_Pressed({ try { Start-Typing } catch { Log "Hotkey : $_" } })
    if (-not $script:hk.Register($mods, $vk)) { Log "Raccourci $($T.Hotkey) déjà pris par une autre appli."; $script:hotkeyText = '' }
} catch { Log "Raccourci : $_"; $script:hotkeyText = '' }

# ------------------------- Boucles -------------------------
$mainTimer = New-Object System.Windows.Threading.DispatcherTimer
$mainTimer.Interval = [TimeSpan]::FromMilliseconds(150)
$mainTimer.Add_Tick({ try { Tick } catch { Log "Tick : $_ $($_.ScriptStackTrace)" } })
$script:hwnd = [IntPtr]::Zero
$script:snapMode = $false
$script:glass = $null
if ($glassMode -ge 2) { $script:glass = New-Object NyxGlass($win, $U.Pill, $U.Inner, $U.GlassImg, $U.GlassRim, [double]$PT, [double]$WinW, [bool]$float, [bool]$streamVisible) }
$topTimer = New-Object System.Windows.Threading.DispatcherTimer
$topTimer.Interval = [TimeSpan]::FromSeconds(2)
$topTimer.Add_Tick({ if ($script:hwnd -ne [IntPtr]::Zero -and -not $S.typing) { [NyxWin]::Top($script:hwnd) } })

$win.Add_Loaded({
    try {
        Log 'Fenêtre chargée.'
        Set-Mood 'normal'; Tick
        $mainTimer.Start(); $blinkTimer.Start(); $lookTimer.Start(); $topTimer.Start(); if ($script:glass -and -not $script:noLiquid) { $script:glass.Start() }
        if ($script:earTimer) { $script:earTimer.Start() }
        $mouseTimer.Start(); if ($script:dance) { $script:dance.Start() }
        Place-TopDecor
        if ($float -and $null -ne $memory.posX) {
            $vl = [System.Windows.SystemParameters]::VirtualScreenLeft; $vt = [System.Windows.SystemParameters]::VirtualScreenTop
            $vw = [System.Windows.SystemParameters]::VirtualScreenWidth; $vh = [System.Windows.SystemParameters]::VirtualScreenHeight
            if ($memory.posX -ge $vl - $WinW / 2 -and $memory.posX -le $vl + $vw - $WinW / 2 -and $memory.posY -ge $vt - 20 -and $memory.posY -le $vt + $vh - 60) { $win.Left = $memory.posX; $win.Top = $memory.posY }
            Update-Orientation
        }
        $S.introUntil = (Get-Date).AddSeconds(1.3)
        # apparition : la capsule tombe du haut avec un rebond
        $drop = New-Object System.Windows.Media.TranslateTransform(0, -90); $U.Stack.RenderTransform = $drop
        $bo = New-Object System.Windows.Media.Animation.BounceEase; $bo.Bounces = 2; $bo.Bounciness = 3; $bo.EasingMode = 'EaseOut'
        Anim $drop $P.TY 0 900 $bo 150
        Render-Notes; foreach ($n in @($notes | Where-Object Pinned)) { Show-PostIt $n }
        Log 'Nyx démarré.'
    } catch { Log "Loaded : $_ $($_.ScriptStackTrace)" }
})
$win.Dispatcher.add_UnhandledException({ param($s2, $e) Log "Exception : $($e.Exception.Message)"; $e.Handled = $true })
Log 'Affichage de la fenêtre…'
$win.Show()
[System.Windows.Threading.Dispatcher]::Run()
$tray.Visible = $false; $tray.Dispose()
$Shared.alive = $false
try { Stop-Ollama } catch {}
}
catch {
    Log "ERREUR : $_`n$($_.ScriptStackTrace)"
    try { [System.Windows.Forms.MessageBox]::Show("Nyx n'a pas pu démarrer :`n`n$_`n`nDétails dans nyx.log", 'Nyx') | Out-Null } catch {}
}
