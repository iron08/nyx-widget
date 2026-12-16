# =====================================================================
#  NYX — petit compagnon en haut de l'écran (style Dynamic Island)
#  Musique en cours · minuteurs · rappels. Pas de voix, il ne touche
#  pas à ton PC : il lit seulement la musique en cours (contrôles
#  multimédia de Windows) et range ses rappels dans ce dossier.
#  Personnalisation : theme.txt
# =====================================================================
$ErrorActionPreference = 'Stop'
$NyxVersion = '1.4.7.2'   # à augmenter à chaque publication sur GitHub (ex. 1.4.1) : c'est ce que les autres Nyx comparent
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
public static class NyxC4 {
  // plateau : 42 caractères (6 lignes x 7 colonnes, ligne 0 en haut) : '.', 'X' (joueur), 'O' (Nyx)
  static readonly int[] Order = { 3, 2, 4, 1, 5, 0, 6 };
  static int Drop(char[] b, int c) { for (int r = 5; r >= 0; r--) if (b[r * 7 + c] == '.') return r * 7 + c; return -1; }
  static bool Win(char[] b, char p) {
    for (int r = 0; r < 6; r++) for (int c = 0; c < 7; c++) {
      if (b[r * 7 + c] != p) continue;
      if (c <= 3 && b[r * 7 + c + 1] == p && b[r * 7 + c + 2] == p && b[r * 7 + c + 3] == p) return true;
      if (r <= 2 && b[(r + 1) * 7 + c] == p && b[(r + 2) * 7 + c] == p && b[(r + 3) * 7 + c] == p) return true;
      if (r <= 2 && c <= 3 && b[(r + 1) * 7 + c + 1] == p && b[(r + 2) * 7 + c + 2] == p && b[(r + 3) * 7 + c + 3] == p) return true;
      if (r <= 2 && c >= 3 && b[(r + 1) * 7 + c - 1] == p && b[(r + 2) * 7 + c - 2] == p && b[(r + 3) * 7 + c - 3] == p) return true;
    }
    return false;
  }
  static int Win4(char[] b, char p, char o, int i0, int di) {
    int mine = 0, emp = 0, opp = 0;
    for (int k = 0; k < 4; k++) { char v = b[i0 + di * k]; if (v == p) mine++; else if (v == o) opp++; else emp++; }
    if (mine == 3 && emp == 1) return 5; if (mine == 2 && emp == 2) return 2; if (opp == 3 && emp == 1) return -4; return 0;
  }
  static int Eval(char[] b, char p) {
    char o = p == 'O' ? 'X' : 'O'; int s = 0;
    for (int r = 0; r < 6; r++) if (b[r * 7 + 3] == p) s += 3;
    for (int r = 0; r < 6; r++) for (int c = 0; c < 7; c++) {
      if (c <= 3) s += Win4(b, p, o, r * 7 + c, 1);
      if (r <= 2) s += Win4(b, p, o, r * 7 + c, 7);
      if (r <= 2 && c <= 3) s += Win4(b, p, o, r * 7 + c, 8);
      if (r <= 2 && c >= 3) s += Win4(b, p, o, r * 7 + c, 6);
    }
    return s;
  }
  static int Neg(char[] b, int d, int a, int be, char p) {
    char o = p == 'O' ? 'X' : 'O';
    if (Win(b, o)) return -100000 - d;
    if (d == 0) return Eval(b, p);
    int best = -1000000000; bool any = false;
    foreach (int c in Order) {
      int i = Drop(b, c); if (i < 0) continue; any = true;
      b[i] = p; int v = -Neg(b, d - 1, -be, -a, o); b[i] = '.';
      if (v > best) best = v; if (best > a) a = best; if (a >= be) break;
    }
    return any ? best : 0;
  }
  public static int Best(string s, int depth) {
    char[] b = s.ToCharArray();
    foreach (int c in Order) { int i = Drop(b, c); if (i < 0) continue; b[i] = 'O'; bool w = Win(b, 'O'); b[i] = '.'; if (w) return c; }
    int bc = -1, bv = -2000000000, a = -1000000000, be = 1000000000;
    foreach (int c in Order) {
      int i = Drop(b, c); if (i < 0) continue;
      b[i] = 'O'; int v = -Neg(b, depth - 1, -be, -a, 'X'); b[i] = '.';
      if (bc < 0 || v > bv) { bv = v; bc = c; } if (v > a) a = v;
    }
    return bc < 0 ? 3 : bc;
  }
}
public static class NyxCalc {
  // Calculatrice : + - * / ^ ** % (pourcentage ou modulo) mod ! ( ) sqrt abs round floor ceil sin cos tan (degrés) ln log exp pi e
  public static double Eval(string expr) {
    var p = new NyxCalcParser(expr);
    double v = p.Expr(); p.Ws();
    if (p.Pos < p.Src.Length) throw new System.Exception("Je ne comprends pas « " + p.Src.Substring(p.Pos) + " »");
    return v;
  }
}
public class NyxCalcParser {
  public string Src; public int Pos;
  public NyxCalcParser(string s) { Src = s ?? ""; Pos = 0; }
  public void Ws() { while (Pos < Src.Length && char.IsWhiteSpace(Src[Pos])) Pos++; }
  char Peek() { Ws(); return Pos < Src.Length ? Src[Pos] : '\0'; }
  bool Eat(string t) {
    Ws();
    if (Pos + t.Length <= Src.Length && string.Compare(Src, Pos, t, 0, t.Length, System.StringComparison.OrdinalIgnoreCase) == 0) {
      if (char.IsLetter(t[0]) && Pos + t.Length < Src.Length && char.IsLetter(Src[Pos + t.Length])) return false;
      Pos += t.Length; return true;
    }
    return false;
  }
  static double Mod(double a, double b) { if (b == 0) throw new System.Exception("Modulo par zéro"); double r = a % b; if (r != 0 && ((r < 0) != (b < 0))) r += b; return r; }
  public double Expr() {
    double v = Term();
    while (true) { if (Eat("+")) v += Term(); else if (Eat("-")) v -= Term(); else return v; }
  }
  double Term() {
    double v = Unary();
    while (true) {
      if (Eat("*")) v *= Unary();
      else if (Eat("/")) { double d = Unary(); if (d == 0) throw new System.Exception("Division par zéro"); v /= d; }
      else if (Eat("mod")) v = Mod(v, Unary());
      else if (Eat("%")) v = Mod(v, Unary());
      else return v;
    }
  }
  double Unary() { if (Eat("-")) return -Unary(); if (Eat("+")) return Unary(); return Power(); }
  double Power() {
    double b = Postfix();
    if (Eat("^") || Eat("**")) return System.Math.Pow(b, Unary());
    return b;
  }
  double Postfix() {
    double v = Primary();
    while (true) {
      char c = Peek();
      if (c == '!') { Pos++; v = Fact(v); continue; }
      if (c == '%') {
        // « 15 % » = 0,15 ; mais « 10 % 3 » = modulo (laissé à Term)
        int save = Pos; Pos++; char n = Peek();
        if (char.IsDigit(n) || n == '(' || n == '.' || char.IsLetter(n)) { Pos = save; return v; }
        v /= 100; continue;
      }
      return v;
    }
  }
  static double Fact(double v) {
    if (v < 0 || v != System.Math.Floor(v) || v > 170) throw new System.Exception("Factorielle impossible");
    double r = 1; for (int i = 2; i <= (int)v; i++) r *= i; return r;
  }
  double Primary() {
    char c = Peek();
    if (c == '(') { Pos++; double v = Expr(); if (!Eat(")")) throw new System.Exception("Parenthèse fermante manquante"); return v; }
    if (char.IsDigit(c) || c == '.') {
      int st = Pos;
      while (Pos < Src.Length && (char.IsDigit(Src[Pos]) || Src[Pos] == '.')) Pos++;
      if (Pos < Src.Length && (Src[Pos] == 'e' || Src[Pos] == 'E') && Pos + 1 < Src.Length && (char.IsDigit(Src[Pos + 1]) || ((Src[Pos + 1] == '-' || Src[Pos + 1] == '+') && Pos + 2 < Src.Length && char.IsDigit(Src[Pos + 2])))) {
        Pos += 2; while (Pos < Src.Length && char.IsDigit(Src[Pos])) Pos++;
      }
      double d;
      if (!double.TryParse(Src.Substring(st, Pos - st), System.Globalization.NumberStyles.Float, System.Globalization.CultureInfo.InvariantCulture, out d)) throw new System.Exception("Nombre invalide");
      return d;
    }
    if (char.IsLetter(c)) {
      int st = Pos; while (Pos < Src.Length && char.IsLetter(Src[Pos])) Pos++;
      string name = Src.Substring(st, Pos - st).ToLowerInvariant();
      if (name == "pi") return System.Math.PI;
      if (name == "e") return System.Math.E;
      double a = Peek() == '(' ? Primary() : Power();
      switch (name) {
        case "sqrt": case "racine": if (a < 0) throw new System.Exception("Racine d'un nombre négatif"); return System.Math.Sqrt(a);
        case "abs": return System.Math.Abs(a);
        case "round": case "arrondi": return System.Math.Round(a, System.MidpointRounding.AwayFromZero);
        case "floor": return System.Math.Floor(a);
        case "ceil": return System.Math.Ceiling(a);
        case "sin": return System.Math.Sin(a * System.Math.PI / 180);
        case "cos": return System.Math.Cos(a * System.Math.PI / 180);
        case "tan": return System.Math.Tan(a * System.Math.PI / 180);
        case "ln": if (a <= 0) throw new System.Exception("Logarithme impossible"); return System.Math.Log(a);
        case "log": if (a <= 0) throw new System.Exception("Logarithme impossible"); return System.Math.Log10(a);
        case "exp": return System.Math.Exp(a);
      }
      throw new System.Exception("Fonction inconnue : " + name);
    }
    if (c == '\0') throw new System.Exception("Calcul incomplet");
    throw new System.Exception("Je ne comprends pas « " + c + " »");
  }
}
// ---- Fenêtres : barre de titre sombre, et Nyx séparé de PowerShell dans la barre des tâches
public static class NyxChrome {
  [DllImport("dwmapi.dll")] static extern int DwmSetWindowAttribute(IntPtr h, int attr, ref int val, int size);
  [DllImport("shell32.dll")] static extern int SetCurrentProcessExplicitAppUserModelID([MarshalAs(UnmanagedType.LPWStr)] string id);
  public static void Dark(IntPtr h, int caption, int text) {
    int on = 1;
    if (DwmSetWindowAttribute(h, 20, ref on, 4) != 0) DwmSetWindowAttribute(h, 19, ref on, 4);
    DwmSetWindowAttribute(h, 35, ref caption, 4);   // couleur de la barre (Windows 11)
    DwmSetWindowAttribute(h, 36, ref text, 4);      // couleur du titre (Windows 11)
  }
  public static void Light(IntPtr h) {
    int off = 0, caption = 0x00F0F2F2, text = 0x00211C1C;
    if (DwmSetWindowAttribute(h, 20, ref off, 4) != 0) DwmSetWindowAttribute(h, 19, ref off, 4);
    DwmSetWindowAttribute(h, 35, ref caption, 4); DwmSetWindowAttribute(h, 36, ref text, 4);
  }
  public static void AppId(string id) { try { SetCurrentProcessExplicitAppUserModelID(id); } catch { } }
}
// ---- Menu de l'icône (zone de notification) : sombre, arrondi, icônes et interrupteurs
public class NyxMenuRenderer : System.Windows.Forms.ToolStripProfessionalRenderer {
  [DllImport("dwmapi.dll")] static extern int DwmSetWindowAttribute(IntPtr h, int attr, ref int val, int size);
  System.Drawing.Color acc;
  System.Drawing.Font glyphFont;
  public bool Rounded;
  System.Drawing.Color Bg = System.Drawing.Color.FromArgb(30, 31, 38);
  System.Drawing.Color Line = System.Drawing.Color.FromArgb(58, 59, 70);
  System.Drawing.Color TextCol = System.Drawing.Color.FromArgb(238, 238, 242);
  System.Drawing.Color Dim = System.Drawing.Color.FromArgb(140, 142, 152);
  int borderCol = 0x00463B3A;
  public void SetLight(bool l) {
    Bg = l ? System.Drawing.Color.FromArgb(249, 249, 251) : System.Drawing.Color.FromArgb(30, 31, 38);
    Line = l ? System.Drawing.Color.FromArgb(222, 222, 228) : System.Drawing.Color.FromArgb(58, 59, 70);
    TextCol = l ? System.Drawing.Color.FromArgb(28, 28, 33) : System.Drawing.Color.FromArgb(238, 238, 242);
    Dim = l ? System.Drawing.Color.FromArgb(110, 112, 122) : System.Drawing.Color.FromArgb(140, 142, 152);
    borderCol = l ? 0x00E4DEDE : 0x00463B3A;
  }
  public NyxMenuRenderer(int r, int g, int b) {
    acc = System.Drawing.Color.FromArgb(r, g, b);
    RoundedEdges = false;
    foreach (string fn in new string[] { "Segoe Fluent Icons", "Segoe MDL2 Assets" }) {
      System.Drawing.Font f = new System.Drawing.Font(fn, 10.5f);
      if (f.Name == fn) { glyphFont = f; break; }
      f.Dispose();
    }
  }
  // coins arrondis + liseré discret (Windows 11 ; sans effet sur Windows 10)
  public void Style(IntPtr h) {
    int pref = 2; int col = borderCol;
    if (DwmSetWindowAttribute(h, 33, ref pref, 4) == 0) { Rounded = true; DwmSetWindowAttribute(h, 34, ref col, 4); }
  }
  static System.Drawing.Drawing2D.GraphicsPath RoundRect(System.Drawing.Rectangle r, int rad) {
    System.Drawing.Drawing2D.GraphicsPath p = new System.Drawing.Drawing2D.GraphicsPath(); int d = rad * 2;
    p.AddArc(r.X, r.Y, d, d, 180, 90); p.AddArc(r.Right - d, r.Y, d, d, 270, 90);
    p.AddArc(r.Right - d, r.Bottom - d, d, d, 0, 90); p.AddArc(r.X, r.Bottom - d, d, d, 90, 90);
    p.CloseFigure(); return p;
  }
  protected override void OnRenderToolStripBackground(System.Windows.Forms.ToolStripRenderEventArgs e) {
    using (System.Drawing.SolidBrush br = new System.Drawing.SolidBrush(Bg)) e.Graphics.FillRectangle(br, e.AffectedBounds);
  }
  protected override void OnRenderImageMargin(System.Windows.Forms.ToolStripRenderEventArgs e) { }
  protected override void OnRenderToolStripBorder(System.Windows.Forms.ToolStripRenderEventArgs e) {
    if (Rounded) return;
    using (System.Drawing.Pen p = new System.Drawing.Pen(Line)) e.Graphics.DrawRectangle(p, 0, 0, e.ToolStrip.Width - 1, e.ToolStrip.Height - 1);
  }
  protected override void OnRenderMenuItemBackground(System.Windows.Forms.ToolStripItemRenderEventArgs e) {
    if (!e.Item.Selected || !e.Item.Enabled) return;
    System.Drawing.Graphics g = e.Graphics; g.SmoothingMode = System.Drawing.Drawing2D.SmoothingMode.AntiAlias;
    System.Drawing.Rectangle r = new System.Drawing.Rectangle(4, 1, e.Item.Width - 9, e.Item.Height - 3);
    using (System.Drawing.Drawing2D.GraphicsPath gp = RoundRect(r, 6))
    using (System.Drawing.SolidBrush br = new System.Drawing.SolidBrush(System.Drawing.Color.FromArgb(70, acc))) g.FillPath(br, gp);
  }
  protected override void OnRenderItemCheck(System.Windows.Forms.ToolStripItemImageRenderEventArgs e) { }
  protected override void OnRenderSeparator(System.Windows.Forms.ToolStripSeparatorRenderEventArgs e) {
    int y = e.Item.Height / 2;
    using (System.Drawing.Pen p = new System.Drawing.Pen(Line)) e.Graphics.DrawLine(p, 12, y, e.Item.Width - 12, y);
  }
  protected override void OnRenderItemText(System.Windows.Forms.ToolStripItemTextRenderEventArgs e) {
    System.Windows.Forms.ToolStripMenuItem mi = e.Item as System.Windows.Forms.ToolStripMenuItem;
    bool main = mi == null || e.Text == mi.Text;
    e.TextColor = !e.Item.Enabled ? Dim : (main ? TextCol : Dim);
    base.OnRenderItemText(e);
    if (mi == null || !main) return;
    System.Drawing.Graphics g = e.Graphics;
    g.SmoothingMode = System.Drawing.Drawing2D.SmoothingMode.AntiAlias;
    g.TextRenderingHint = System.Drawing.Text.TextRenderingHint.AntiAliasGridFit;
    string glyph = mi.Tag as string;
    if (glyph != null && glyphFont != null) {
      using (System.Drawing.SolidBrush br = new System.Drawing.SolidBrush(mi.Selected ? TextCol : Dim))
      using (System.Drawing.StringFormat sf = new System.Drawing.StringFormat()) {
        sf.Alignment = System.Drawing.StringAlignment.Center; sf.LineAlignment = System.Drawing.StringAlignment.Center;
        g.DrawString(glyph, glyphFont, br, new System.Drawing.RectangleF(6, 0, 24, mi.Height), sf);
      }
    }
    if (mi.Name == "toggle") {
      // petit interrupteur à droite
      int sw = 28, sh = 15, sx = mi.Width - sw - 14, sy = (mi.Height - sh) / 2;
      System.Drawing.Rectangle tr = new System.Drawing.Rectangle(sx, sy, sw, sh);
      using (System.Drawing.Drawing2D.GraphicsPath gp = RoundRect(tr, sh / 2)) {
        if (mi.Checked) { using (System.Drawing.SolidBrush br = new System.Drawing.SolidBrush(acc)) g.FillPath(br, gp); }
        else { using (System.Drawing.Pen p = new System.Drawing.Pen(Dim, 1.3f)) g.DrawPath(p, gp); }
      }
      int k = sh - 6, kx = mi.Checked ? sx + sw - k - 3 : sx + 3;
      using (System.Drawing.SolidBrush br = new System.Drawing.SolidBrush(mi.Checked ? System.Drawing.Color.White : Dim)) g.FillEllipse(br, kx, sy + 3, k, k);
    }
  }
}
"@ -ReferencedAssemblies System.Windows.Forms, System.Drawing
[NyxChrome]::AppId('Nyx.Widget')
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
  [StructLayout(LayoutKind.Sequential)] struct BMI { public int biSize; public int biWidth; public int biHeight; public short biPlanes; public short biBitCount; public int biCompression; public int biSizeImage; public int biXPels; public int biYPels; public int biClrUsed; public int biClrImportant; public int m0; public int m1; public int m2; }
  [DllImport("gdi32.dll")] static extern int GetDIBits(IntPtr hdc, IntPtr hbmp, uint start, uint lines, [Out] byte[] bits, ref BMI bmi, uint usage);
  Window win; Border pill; Border img; Border rim; Grid inner; double pt; double winW; bool flt; bool below;
  DispatcherTimer timer; string key = ""; double lastW = -1, lastH = -1, lastR = -1;
  WriteableBitmap wb; byte[] src, dst, tmp; int bw, bh;
  double W, H, boxTop, boxH, rr;
  public bool Paused;
  public bool Below { get { return below; } set { if (value != below) { below = value; key = ""; } } }
  public bool Frost;            // verre dépoli : flou fort, pas d'effet de lentille
  public double Refract = 1.0;  // force de la lentille sur les bords
  public double Luma = 0.3;     // luminosité moyenne du fond (0 = noir, 1 = blanc)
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
    foreach (object c in inner.Children) { Border b = c as Border; if (b != null && (b.Name == "GlassTint" || b.Name == "GlassSheen" || b.Name == "GlassImg")) b.CornerRadius = pill.CornerRadius; }
  }
  // distance au bord de la capsule (positive à l'intérieur), en pixels de l'image réduite
  double EdgeDist(double x, double y) {
    double cxp = x - W / 2, cyp = y - (boxTop + boxH / 2);
    double qx = Math.Abs(cxp) - (W / 2 - rr), qy = Math.Abs(cyp) - (boxH / 2 - rr);
    double ox = Math.Max(qx, 0), oy = Math.Max(qy, 0);
    return -(Math.Sqrt(ox * ox + oy * oy) + Math.Min(Math.Max(qx, qy), 0) - rr);
  }
  int Sample(double x, double y, int ch) {
    if (x < 0) x = 0; if (y < 0) y = 0; if (x > bw - 1.001) x = bw - 1.001; if (y > bh - 1.001) y = bh - 1.001;
    int x0 = (int)x, y0 = (int)y; double fx = x - x0, fy = y - y0;
    int i00 = (y0 * bw + x0) * 4 + ch, i10 = i00 + 4, i01 = i00 + bw * 4, i11 = i01 + 4;
    double v = src[i00] * (1 - fx) * (1 - fy) + src[i10] * fx * (1 - fy) + src[i01] * (1 - fx) * fy + src[i11] * fx * fy;
    return (int)v;
  }
  void Blur(byte[] a, byte[] b, int r) {
    // flou « boîte » séparable : horizontal a->b puis vertical b->a (le résultat revient dans a)
    int n = 2 * r + 1;
    for (int y = 0; y < bh; y++) for (int c = 0; c < 3; c++) {
      int sum = 0; for (int k = -r; k <= r; k++) sum += a[(y * bw + Math.Min(bw - 1, Math.Max(0, k))) * 4 + c];
      for (int x = 0; x < bw; x++) {
        b[(y * bw + x) * 4 + c] = (byte)(sum / n);
        int xo = Math.Max(0, x - r), xi = Math.Min(bw - 1, x + r + 1);
        sum += a[(y * bw + xi) * 4 + c] - a[(y * bw + xo) * 4 + c];
      }
    }
    for (int x = 0; x < bw; x++) for (int c = 0; c < 3; c++) {
      int sum = 0; for (int k = -r; k <= r; k++) sum += b[(Math.Min(bh - 1, Math.Max(0, k)) * bw + x) * 4 + c];
      for (int y = 0; y < bh; y++) {
        a[(y * bw + x) * 4 + c] = (byte)(sum / n);
        int yo = Math.Max(0, y - r), yi = Math.Min(bh - 1, y + r + 1);
        sum += b[(yi * bw + x) * 4 + c] - b[(yo * bw + x) * 4 + c];
      }
    }
  }
  [DllImport("user32.dll")] static extern int GetSystemMetrics(int i);
  byte[] side;
  // copie (réduite) d'une zone de l'écran dans buf, en BGRA
  bool Grab(int cx, int cy, int cw, int chh, int sw, int sh, byte[] buf) {
    IntPtr scr = GetDC(IntPtr.Zero); IntPtr mem = CreateCompatibleDC(scr);
    IntPtr bmp = CreateCompatibleBitmap(scr, sw, sh); IntPtr old = SelectObject(mem, bmp);
    SetStretchBltMode(mem, 4);   // HALFTONE : la réduction fait déjà un premier flou propre
    StretchBlt(mem, 0, 0, sw, sh, scr, cx, cy, cw, chh, 0x00CC0020);
    SelectObject(mem, old);
    BMI bi = new BMI(); bi.biSize = 40; bi.biWidth = sw; bi.biHeight = -sh; bi.biPlanes = 1; bi.biBitCount = 32; bi.biCompression = 0;
    int got = GetDIBits(mem, bmp, 0, (uint)sh, buf, ref bi, 0);
    DeleteObject(bmp); DeleteDC(mem); ReleaseDC(IntPtr.Zero, scr);
    return got > 0;
  }
  void Capture() {
    if (Paused) return;
    double w = pill.ActualWidth, h = pill.ActualHeight;
    if (w < 4 || h < 4) return;
    string k = ((int)w) + "x" + ((int)h);
    if (k != key) { key = k; return; }          // en pleine animation : on attend
    PresentationSource ps = PresentationSource.FromVisual(win);
    double d = ps != null ? ps.CompositionTarget.TransformToDevice.M11 : 1;
    Point o = pill.TranslatePoint(new Point(0, 0), win);
    double px = win.Left + o.X, py = win.Top + o.Y;
    int cx = (int)(px * d), cy = (int)(py * d);
    int cw = (int)(w * d), chh = (int)(h * d);
    if (cw < 8 || chh < 8) return;
    double sc = Frost ? 1.0 / 6 : (below ? 1.0 / 4 : 1.0 / 3);
    int sw = Math.Max(6, (int)(cw * sc)), sh = Math.Max(4, (int)(chh * sc));
    if (src == null || src.Length != sw * sh * 4) { src = new byte[sw * sh * 4]; dst = new byte[sw * sh * 4]; tmp = new byte[sw * sh * 4]; }
    if (!below) {
      if (!Grab(cx, cy, cw, chh, sw, sh, src)) return;
    } else {
      // Mode stream : Nyx est visible aux captures, il ne peut pas voir derrière lui.
      // On regarde donc juste à gauche et à droite de la capsule (au-delà de son ombre), ligne par ligne,
      // et on fond ces deux couleurs d'un bord à l'autre : ce qui est caché ressemble presque toujours à ce qui est à côté.
      double m = 34, gap = 22;
      int x0 = (int)((px - m) * d), x1 = (int)((px + w + m) * d);
      int aw = Math.Max(8, (int)((x1 - x0) * sc));
      if (side == null || side.Length != aw * sh * 4) side = new byte[aw * sh * 4];
      if (!Grab(x0, cy, x1 - x0, chh, aw, sh, side)) return;
      int lb = Math.Max(1, (int)((m - gap) * d * sc));
      int vx = GetSystemMetrics(76), vw = GetSystemMetrics(78);
      bool lOk = x0 >= vx, rOk = x1 <= vx + vw;
      if (!lOk && !rOk) { lOk = true; rOk = true; }
      for (int y = 0; y < sh; y++) {
        double[] L = new double[3], R = new double[3];
        for (int c = 0; c < 3; c++) {
          double sl = 0, sr = 0;
          for (int x = 0; x < lb; x++) { sl += side[(y * aw + x) * 4 + c]; sr += side[(y * aw + aw - 1 - x) * 4 + c]; }
          L[c] = sl / lb; R[c] = sr / lb;
        }
        if (!lOk) L = R; if (!rOk) R = L;
        for (int x = 0; x < sw; x++) {
          double t = (x + 0.5) / sw; t = t * t * (3 - 2 * t);   // fondu doux
          int i = (y * sw + x) * 4;
          for (int c = 0; c < 3; c++) src[i + c] = (byte)(L[c] * (1 - t) + R[c] * t);
          src[i + 3] = 255;
        }
      }
    }
    bw = sw; bh = sh;
    Process(d * sc);
    if (wb == null || wb.PixelWidth != sw || wb.PixelHeight != sh) {
      wb = new WriteableBitmap(sw, sh, 96, 96, PixelFormats.Bgra32, null);
      ImageBrush ib = new ImageBrush(wb); ib.Stretch = Stretch.Fill; img.Background = ib;
    }
    wb.WritePixels(new Int32Rect(0, 0, sw, sh), dst, sw * 4, 0);
  }
  void Process(double k) {
    W = bw; H = bh;
    rr = Math.Min(pill.CornerRadius.BottomLeft * k, Math.Min(W, H) / 2);
    boxTop = flt ? 0 : -rr; boxH = flt ? H : H + rr;
    // 1) lentille sur les bords : l'image est prise un peu plus vers l'intérieur, et les couleurs se séparent légèrement
    bool soft = Frost || below;
    double bevel = soft ? 0 : Math.Min(H * 0.3, 12 * k);
    double strength = bevel * 0.9 * Refract;
    for (int y = 0; y < bh; y++) for (int x = 0; x < bw; x++) {
      double fx = x + 0.5, fy = y + 0.5, sx = fx, sy = fy, gx = 0, gy = 0, ca = 0;
      if (bevel > 0) {
        double e = EdgeDist(fx, fy);
        if (e < bevel) {
          double t = 1 - Math.Max(0, e) / bevel; t = t * t;
          gx = EdgeDist(fx + 1, fy) - EdgeDist(fx - 1, fy); gy = EdgeDist(fx, fy + 1) - EdgeDist(fx, fy - 1);
          double gl = Math.Sqrt(gx * gx + gy * gy); if (gl > 1e-6) { gx /= gl; gy /= gl; }
          double off = t * strength; sx = fx + gx * off; sy = fy + gy * off; ca = t * 0.35;
        }
      }
      int i = (y * bw + x) * 4;
      tmp[i] = (byte)Sample(sx - gx * ca - 0.5, sy - gy * ca - 0.5, 0);
      tmp[i + 1] = (byte)Sample(sx - 0.5, sy - 0.5, 1);
      tmp[i + 2] = (byte)Sample(sx + gx * ca - 0.5, sy + gy * ca - 0.5, 2);
      tmp[i + 3] = 255;
    }
    // 2) flou doux (plus fort pour le verre dépoli) ; le résultat reste dans tmp
    Blur(tmp, dst, soft ? 2 : 1);
    if (soft) Blur(tmp, dst, 2);
    // 3) couleurs plus vives (comme le verre d'Apple) + luminosité moyenne pour adapter la teinte
    double sat = soft ? 1.0 : 1.25, lum = 0;
    for (int i = 0; i < bw * bh * 4; i += 4) {
      int px2 = (i / 4) % bw, py2 = (i / 4) / bw;
      double ed = EdgeDist(px2 + 0.5, py2 + 0.5);
      byte al = (byte)(255 * Math.Max(0, Math.Min(1, ed + 0.5)));   // hors de la capsule : transparent (plus de rectangle)
      double b = tmp[i], g = tmp[i + 1], r = tmp[i + 2];
      double l = 0.299 * r + 0.587 * g + 0.114 * b; lum += l;
      dst[i] = (byte)Math.Max(0, Math.Min(255, l + (b - l) * sat));
      dst[i + 1] = (byte)Math.Max(0, Math.Min(255, l + (g - l) * sat));
      dst[i + 2] = (byte)Math.Max(0, Math.Min(255, l + (r - l) * sat));
      dst[i + 3] = al;
    }
    Luma = Luma * 0.6 + (lum / (bw * bh) / 255.0) * 0.4;
  }
}

// ---- Mode clair des fenêtres : traduit les couleurs sombres posées par le code en couleurs claires
public static class NyxFlip {
  public static void Attach(Window w) {
    Apply(w);
    DispatcherTimer t = new DispatcherTimer(DispatcherPriority.Background); t.Interval = TimeSpan.FromMilliseconds(250);
    t.Tick += delegate { try { if (w.IsVisible) Apply(w); } catch { } };
    t.Start();
    w.Closed += delegate { t.Stop(); };
  }
  public static void Apply(DependencyObject root) { Walk(root, 0); }
  static void Walk(DependencyObject d, int depth) {
    if (d == null || depth > 120) return;
    FrameworkElement fe = d as FrameworkElement;
    if (fe != null) {
      if ((fe.Tag as string) == "noflip" || fe.Name == "PvRow") return;
      if (d is Canvas) return;   // dessins (aperçus, jeux) : on n'y touche pas
    }
    Fix(d);
    int n = 0;
    if (d is Visual) { try { n = VisualTreeHelper.GetChildrenCount(d); } catch { n = 0; } }
    for (int i = 0; i < n; i++) Walk(VisualTreeHelper.GetChild(d, i), depth + 1);
    if (n == 0) { foreach (object o in LogicalTreeHelper.GetChildren(d)) { DependencyObject c = o as DependencyObject; if (c != null) Walk(c, depth + 1); } }
  }
  static void Fix(DependencyObject d) {
    Border bd = d as Border;
    if (bd != null) {
      // petites pastilles de couleur vides (nuancier) : leur couleur est la valeur choisie, on la garde
      bool swatch = bd.Child == null && !double.IsNaN(bd.Width) && bd.Width <= 24;
      if (!swatch) Prop(d, Border.BackgroundProperty, false);
      Prop(d, Border.BorderBrushProperty, false);
    } else if (d is Panel) Prop(d, Panel.BackgroundProperty, false);
    if (d is Control) { Prop(d, Control.BackgroundProperty, false); Prop(d, Control.BorderBrushProperty, false); Prop(d, Control.ForegroundProperty, true); }
    if (d is TextBlock) { Prop(d, TextBlock.ForegroundProperty, true); Prop(d, TextBlock.BackgroundProperty, false); }
    if (d is System.Windows.Controls.Primitives.TextBoxBase) Prop(d, System.Windows.Controls.Primitives.TextBoxBase.CaretBrushProperty, true);
    if (d is System.Windows.Shapes.Shape) { Prop(d, System.Windows.Shapes.Shape.FillProperty, false); Prop(d, System.Windows.Shapes.Shape.StrokeProperty, true); }
  }
  static void Prop(DependencyObject d, DependencyProperty dp, bool fg) {
    // seulement les couleurs posées directement (pas celles des modèles, pour garder les effets de survol)
    if (DependencyPropertyHelper.GetValueSource(d, dp).BaseValueSource != BaseValueSource.Local) return;
    Brush b = d.ReadLocalValue(dp) as Brush; if (b == null) return;
    Brush nb = Map(b, fg); if (nb != null) d.SetValue(dp, nb);
  }
  static Brush Map(Brush b, bool fg) {
    SolidColorBrush sb = b as SolidColorBrush;
    if (sb != null) {
      Color c = sb.Color; double a = c.A / 255.0 * sb.Opacity;
      Color m; if (!MapColor(c, a, fg, out m)) return null;
      SolidColorBrush r = new SolidColorBrush(m); r.Freeze(); return r;
    }
    GradientBrush gb = b as GradientBrush;
    if (gb != null) {
      GradientBrush cl = gb.Clone(); bool any = false;
      foreach (GradientStop st in cl.GradientStops) { Color m; if (MapColor(st.Color, st.Color.A / 255.0, fg, out m)) { st.Color = m; any = true; } }
      if (!any) return null; cl.Freeze(); return cl;
    }
    return null;
  }
  static bool MapColor(Color c, double a, bool fg, out Color m) {
    m = c;
    double lum = (0.299 * c.R + 0.587 * c.G + 0.114 * c.B) / 255.0;
    if (fg) {
      if (lum <= 0.6) return false;
      m = lum > 0.85 ? Color.FromArgb(c.A, 28, 28, 33) : Color.FromArgb(c.A, 92, 93, 102);
      return true;
    }
    if (lum > 0.8 && a <= 0.5) { m = Color.FromArgb((byte)Math.Max(8, a * 255 * 0.8), 0, 0, 0); return true; }   // voile blanc -> voile sombre
    if (lum < 0.32 && a > 0.5) {   // fond sombre -> fond clair
      m = Color.FromArgb((byte)(a * 255), (byte)(250 - c.R * 0.35), (byte)(250 - c.G * 0.35), (byte)(250 - c.B * 0.35));
      return true;
    }
    return false;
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
    WinTheme = 'dark'
    Name = 'Nyx'; Background = '#000000'; BackgroundOpacity = '0.3'; Glass = '2'; Float = '1'; StreamVisible = '1'; GlassTint = '#3A3A42'
    Eyes = '#FFFFFF'; Pupil = '#0E0E12'; EyeStyle = 'simple'; Accent = '#1ED760'
    Text = '#FFFFFF'; SubText = '#B9B9C3'; Border = '#00FFFFFF'; BorderWidth = '0'; InputBackground = '#1E1E24'
    Font = 'Segoe UI'; EyeWidth = '7'; EyeHeight = '11'; EyeGap = '7'; EyeRoundness = '1'
    WidthIdle = '84'; WidthWide = '150'; Height = '30'; OpenWidth = '380'; OpenHeight = '112'
    PeekSeconds = '3'; Shadow = '1'; Hotkey = 'Ctrl+Alt+N'; ChatEnabled = '1'; ChatModel = 'llama3.2:3b'; OllamaAuto = '1'; OllamaIdle = '5'; Avatar = 'eyes'; Typewriter = '1'; PostItColor = 'jaune'; Seasonal = '1'; ClipHistory = '1'; SunStyle = 'miroir'; GameMode = '1'; LockPos = '0'; MusicLaunch = '0'; MusicApp = 'spotify'; ClickThrough = '1'
    Look = 'classic'; PillShape = 'pill'; Outline = 'none'; EqStyle = 'bars'; ArtStyle = 'square'; RestFace = 'neutral'; Blink = 'normal'; Scale = '1'; AlertSound = 'exclamation'; IdleShow = 'eyes'; EnterAnim = 'bounce'; CatStyle = 'noir'; CatEars = '1'; Mouth = 'none'; CatColor = '#18181C'; CatMark = '#C9731F'; BarEyes = 'peek'; BarClock = '0'; BarCat = 'auto'; UpdateCheck = '1'; FxOnline = '1'
}
$ThemeDefaults = @{}; foreach ($tk in @($T.Keys)) { $ThemeDefaults[$tk] = $T[$tk] }   # pour « double-clic = valeur par défaut »
$themeFile = Join-Path $dataDir 'theme.txt'
if (Test-Path $themeFile) {
    foreach ($line in Get-Content $themeFile -Encoding UTF8) {
        if ($line -match '^\s*#' -or $line -notmatch '=') { continue }
        if ($line -match '^\s*([A-Za-z]+)\s*=\s*(.*?)\s*$') { $T[$Matches[1]] = $Matches[2] }
    }
}
$inv = [Globalization.CultureInfo]::InvariantCulture
if ($T.Avatar -ne 'cat' -and $T.Look -in $null, '', 'classic' -and $T.EyeWidth -eq '11' -and $T.EyeHeight -eq '9' -and $T.EyeGap -eq '10') { $T.EyeWidth = '7'; $T.EyeHeight = '11'; $T.EyeGap = '7' }
$ScaleKeys = 'EyeWidth', 'EyeHeight', 'EyeGap', 'WidthIdle', 'WidthWide', 'Height', 'OpenWidth', 'OpenHeight'
$UiScale = 1.0; try { $UiScale = [math]::Max(0.6, [math]::Min(1.6, [double]::Parse(([string]$T.Scale -replace ',', '.'), $inv))) } catch {}
function N($k) { $nv = [double]::Parse(($T[$k] -replace ',', '.'), $inv); if ($UiScale -ne 1 -and $ScaleKeys -contains $k) { $nv *= $UiScale }; $nv }
function Col($hex) { [System.Windows.Media.ColorConverter]::ConvertFromString($hex) }
function Br($hex, $op = 1) { $b = New-Object System.Windows.Media.SolidColorBrush (Col $hex); $b.Opacity = $op; $b.Freeze(); $b }

# ---- Listes déroulantes sombres et arrondies (Personnaliser, convertisseur…)
$ComboXaml = @'
<Style xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation" xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml" TargetType="ComboBox">
  <Setter Property="Foreground" Value="#EEEEF2"/>
  <Setter Property="FontSize" Value="13"/>
  <Setter Property="MinHeight" Value="30"/>
  <Setter Property="FocusVisualStyle" Value="{x:Null}"/>
  <Setter Property="ItemContainerStyle">
    <Setter.Value>
      <Style TargetType="ComboBoxItem">
        <Setter Property="Foreground" Value="#E4E4EA"/>
        <Setter Property="FocusVisualStyle" Value="{x:Null}"/>
        <Setter Property="Template">
          <Setter.Value>
            <ControlTemplate TargetType="ComboBoxItem">
              <Border x:Name="Bd" CornerRadius="6" Padding="10,6,10,6" Margin="0,1,0,1" Background="Transparent">
                <ContentPresenter/>
              </Border>
              <ControlTemplate.Triggers>
                <Trigger Property="IsHighlighted" Value="True"><Setter TargetName="Bd" Property="Background" Value="#1FFFFFFF"/></Trigger>
                <Trigger Property="IsSelected" Value="True"><Setter TargetName="Bd" Property="Background" Value="#55ACC0"/><Setter Property="Foreground" Value="#FFFFFF"/></Trigger>
              </ControlTemplate.Triggers>
            </ControlTemplate>
          </Setter.Value>
        </Setter>
      </Style>
    </Setter.Value>
  </Setter>
  <Setter Property="Template">
    <Setter.Value>
      <ControlTemplate TargetType="ComboBox">
        <Grid>
          <ToggleButton Focusable="False" ClickMode="Press" Cursor="Hand"
              IsChecked="{Binding IsDropDownOpen, Mode=TwoWay, RelativeSource={RelativeSource TemplatedParent}}">
            <ToggleButton.Template>
              <ControlTemplate TargetType="ToggleButton">
                <Border x:Name="Bd" CornerRadius="8" Background="#17FFFFFF" BorderBrush="#24FFFFFF" BorderThickness="1">
                  <Path x:Name="Arr" HorizontalAlignment="Right" VerticalAlignment="Center" Margin="0,1,12,0" Data="M0,0 L4.5,4.5 L9,0"
                        Stroke="#A8FFFFFF" StrokeThickness="1.6" StrokeStartLineCap="Round" StrokeEndLineCap="Round" StrokeLineJoin="Round"/>
                </Border>
                <ControlTemplate.Triggers>
                  <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="Bd" Property="Background" Value="#24FFFFFF"/></Trigger>
                  <Trigger Property="IsChecked" Value="True"><Setter TargetName="Bd" Property="BorderBrush" Value="#ACC"/><Setter TargetName="Arr" Property="Stroke" Value="#ACC"/></Trigger>
                </ControlTemplate.Triggers>
              </ControlTemplate>
            </ToggleButton.Template>
          </ToggleButton>
          <ContentPresenter IsHitTestVisible="False" Margin="12,0,32,0" VerticalAlignment="Center" HorizontalAlignment="Left"
              Content="{TemplateBinding SelectionBoxItem}" ContentTemplate="{TemplateBinding SelectionBoxItemTemplate}"/>
          <Popup IsOpen="{Binding IsDropDownOpen, RelativeSource={RelativeSource TemplatedParent}}" Placement="Bottom" VerticalOffset="4"
                 AllowsTransparency="True" Focusable="False" PopupAnimation="Fade">
            <Border Margin="0,0,12,14" MinWidth="{Binding ActualWidth, RelativeSource={RelativeSource TemplatedParent}}"
                    MaxHeight="{TemplateBinding MaxDropDownHeight}" Background="#FA1E1F26" BorderBrush="#30FFFFFF" BorderThickness="1" CornerRadius="10" Padding="4">
              <Border.Effect><DropShadowEffect BlurRadius="16" ShadowDepth="4" Opacity="0.5" Direction="270"/></Border.Effect>
              <Border.Resources>
                <Style TargetType="ScrollBar">
                  <Setter Property="Width" Value="6"/>
                  <Setter Property="MinWidth" Value="6"/>
                  <Setter Property="Template">
                    <Setter.Value>
                      <ControlTemplate TargetType="ScrollBar">
                        <Track x:Name="PART_Track" Orientation="Vertical" IsDirectionReversed="True">
                          <Track.Thumb>
                            <Thumb>
                              <Thumb.Template>
                                <ControlTemplate TargetType="Thumb"><Border CornerRadius="3" Background="#50FFFFFF" Margin="0,2,0,2"/></ControlTemplate>
                              </Thumb.Template>
                            </Thumb>
                          </Track.Thumb>
                        </Track>
                      </ControlTemplate>
                    </Setter.Value>
                  </Setter>
                </Style>
              </Border.Resources>
              <ScrollViewer VerticalScrollBarVisibility="Auto" HorizontalScrollBarVisibility="Disabled">
                <ItemsPresenter KeyboardNavigation.DirectionalNavigation="Contained"/>
              </ScrollViewer>
            </Border>
          </Popup>
        </Grid>
      </ControlTemplate>
    </Setter.Value>
  </Setter>
</Style>
'@
# ---- Curseurs (réglettes) : piste épaisse colorée, gros bouton rond, clic = on y va directement
$SliderXaml = @'
<Style xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation" xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml" TargetType="Slider">
  <Setter Property="FocusVisualStyle" Value="{x:Null}"/>
  <Setter Property="Cursor" Value="Hand"/>
  <Setter Property="Template">
    <Setter.Value>
      <ControlTemplate TargetType="Slider">
        <Grid Height="24" Background="Transparent">
          <Border Height="6" CornerRadius="3" Background="#22FFFFFF" VerticalAlignment="Center"/>
          <Track x:Name="PART_Track">
            <Track.DecreaseRepeatButton>
              <RepeatButton Focusable="False" IsTabStop="False">
                <RepeatButton.Template>
                  <ControlTemplate TargetType="RepeatButton">
                    <Border Background="Transparent"><Border Height="6" CornerRadius="3" Background="#ACC" VerticalAlignment="Center"/></Border>
                  </ControlTemplate>
                </RepeatButton.Template>
              </RepeatButton>
            </Track.DecreaseRepeatButton>
            <Track.IncreaseRepeatButton>
              <RepeatButton Focusable="False" IsTabStop="False">
                <RepeatButton.Template>
                  <ControlTemplate TargetType="RepeatButton"><Border Background="Transparent"/></ControlTemplate>
                </RepeatButton.Template>
              </RepeatButton>
            </Track.IncreaseRepeatButton>
            <Track.Thumb>
              <Thumb Focusable="False">
                <Thumb.Template>
                  <ControlTemplate TargetType="Thumb">
                    <Grid Width="22" Height="22" Background="Transparent">
                      <Ellipse x:Name="Halo" Width="22" Height="22" Fill="#ACC" Opacity="0"/>
                      <Ellipse x:Name="Knob" Width="15" Height="15" Fill="#FFFFFF">
                        <Ellipse.Effect><DropShadowEffect BlurRadius="6" ShadowDepth="1" Opacity="0.45" Direction="270"/></Ellipse.Effect>
                      </Ellipse>
                    </Grid>
                    <ControlTemplate.Triggers>
                      <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="Halo" Property="Opacity" Value="0.3"/><Setter TargetName="Knob" Property="Width" Value="17"/><Setter TargetName="Knob" Property="Height" Value="17"/></Trigger>
                      <Trigger Property="IsDragging" Value="True"><Setter TargetName="Halo" Property="Opacity" Value="0.45"/><Setter TargetName="Knob" Property="Width" Value="17"/><Setter TargetName="Knob" Property="Height" Value="17"/></Trigger>
                    </ControlTemplate.Triggers>
                  </ControlTemplate>
                </Thumb.Template>
              </Thumb>
            </Track.Thumb>
          </Track>
        </Grid>
      </ControlTemplate>
    </Setter.Value>
  </Setter>
</Style>
'@
function Get-SliderStyle {
    $ac = Col $T.Accent; $hx = '{0:X2}{1:X2}{2:X2}' -f $ac.R, $ac.G, $ac.B
    Ui-Style 'slider' $SliderXaml.Replace('"#ACC"', "`"#$hx`"")
}
# ---- Barres de défilement fines et sombres (elles s'élargissent au survol)
$ScrollXaml = @'
<Style xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation" xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml" TargetType="ScrollBar">
  <Setter Property="Width" Value="12"/>
  <Setter Property="MinWidth" Value="12"/>
  <Setter Property="Template">
    <Setter.Value>
      <ControlTemplate TargetType="ScrollBar">
        <Grid Background="Transparent">
          <Track x:Name="PART_Track" Orientation="Vertical" IsDirectionReversed="True">
            <Track.DecreaseRepeatButton>
              <RepeatButton Command="ScrollBar.PageUpCommand" Focusable="False">
                <RepeatButton.Template><ControlTemplate TargetType="RepeatButton"><Border Background="Transparent"/></ControlTemplate></RepeatButton.Template>
              </RepeatButton>
            </Track.DecreaseRepeatButton>
            <Track.IncreaseRepeatButton>
              <RepeatButton Command="ScrollBar.PageDownCommand" Focusable="False">
                <RepeatButton.Template><ControlTemplate TargetType="RepeatButton"><Border Background="Transparent"/></ControlTemplate></RepeatButton.Template>
              </RepeatButton>
            </Track.IncreaseRepeatButton>
            <Track.Thumb>
              <Thumb Focusable="False">
                <Thumb.Template>
                  <ControlTemplate TargetType="Thumb">
                    <Border x:Name="T" Width="5" CornerRadius="3" Margin="0,3,0,3" Background="#40FFFFFF" HorizontalAlignment="Center"/>
                    <ControlTemplate.Triggers>
                      <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="T" Property="Width" Value="8"/><Setter TargetName="T" Property="Background" Value="#70FFFFFF"/></Trigger>
                      <Trigger Property="IsDragging" Value="True"><Setter TargetName="T" Property="Width" Value="8"/><Setter TargetName="T" Property="Background" Value="#90FFFFFF"/></Trigger>
                    </ControlTemplate.Triggers>
                  </ControlTemplate>
                </Thumb.Template>
              </Thumb>
            </Track.Thumb>
          </Track>
        </Grid>
      </ControlTemplate>
    </Setter.Value>
  </Setter>
  <Style.Triggers>
    <Trigger Property="Orientation" Value="Horizontal">
      <Setter Property="Width" Value="Auto"/>
      <Setter Property="MinWidth" Value="0"/>
      <Setter Property="Height" Value="12"/>
      <Setter Property="MinHeight" Value="12"/>
      <Setter Property="Template">
        <Setter.Value>
          <ControlTemplate TargetType="ScrollBar">
            <Grid Background="Transparent">
              <Track x:Name="PART_Track" Orientation="Horizontal">
                <Track.DecreaseRepeatButton>
                  <RepeatButton Command="ScrollBar.PageLeftCommand" Focusable="False">
                    <RepeatButton.Template><ControlTemplate TargetType="RepeatButton"><Border Background="Transparent"/></ControlTemplate></RepeatButton.Template>
                  </RepeatButton>
                </Track.DecreaseRepeatButton>
                <Track.IncreaseRepeatButton>
                  <RepeatButton Command="ScrollBar.PageRightCommand" Focusable="False">
                    <RepeatButton.Template><ControlTemplate TargetType="RepeatButton"><Border Background="Transparent"/></ControlTemplate></RepeatButton.Template>
                  </RepeatButton>
                </Track.IncreaseRepeatButton>
                <Track.Thumb>
                  <Thumb Focusable="False">
                    <Thumb.Template>
                      <ControlTemplate TargetType="Thumb"><Border Height="5" CornerRadius="3" Margin="3,0,3,0" Background="#50FFFFFF" VerticalAlignment="Center"/></ControlTemplate>
                    </Thumb.Template>
                  </Thumb>
                </Track.Thumb>
              </Track>
            </Grid>
          </ControlTemplate>
        </Setter.Value>
      </Setter>
    </Trigger>
  </Style.Triggers>
</Style>
'@
# ---- Boutons arrondis (la couleur de fond de chaque bouton est gardée ; survol = léger éclaircissement)
$ButtonXaml = @'
<Style xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation" xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml" TargetType="Button">
  <Setter Property="Cursor" Value="Hand"/>
  <Setter Property="FocusVisualStyle" Value="{x:Null}"/>
  <Setter Property="Template">
    <Setter.Value>
      <ControlTemplate TargetType="Button">
        <Grid>
          <Border CornerRadius="9" Background="{TemplateBinding Background}" BorderBrush="{TemplateBinding BorderBrush}" BorderThickness="{TemplateBinding BorderThickness}"/>
          <Border x:Name="Hv" CornerRadius="9" Background="#FFFFFF" Opacity="0"/>
          <ContentPresenter Margin="{TemplateBinding Padding}" HorizontalAlignment="Center" VerticalAlignment="Center"/>
        </Grid>
        <ControlTemplate.Triggers>
          <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="Hv" Property="Opacity" Value="0.09"/></Trigger>
          <Trigger Property="IsPressed" Value="True"><Setter TargetName="Hv" Property="Opacity" Value="0.18"/></Trigger>
        </ControlTemplate.Triggers>
      </ControlTemplate>
    </Setter.Value>
  </Setter>
</Style>
'@
$script:uiAutoAt = [datetime]::MinValue; $script:uiAutoVal = $false
function Ui-IsLight {
    # Fenêtres et menus : sombre, clair, ou comme Windows (mode des applications ; relu au plus toutes les 10 s)
    $wm = [string]$T.WinTheme
    if ($wm -eq 'light') { return $true }
    if ($wm -eq 'auto') {
        if (((Get-Date) - $script:uiAutoAt).TotalSeconds -lt 10) { return $script:uiAutoVal }
        $script:uiAutoAt = Get-Date
        try { $script:uiAutoVal = ((Get-ItemProperty 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Themes\Personalize' -Name AppsUseLightTheme -ErrorAction Stop).AppsUseLightTheme -eq 1) } catch { $script:uiAutoVal = $false }
        return $script:uiAutoVal
    }
    $false
}
function Ui-Xaml([string]$x) {
    # version claire d'un style : voiles blancs -> voiles sombres, textes clairs -> foncés, fond de liste clair
    if (-not (Ui-IsLight)) { return $x }
    ($x -replace '#([0-9A-Fa-f]{2})FFFFFF"', '#${1}000000"').Replace('#EEEEF2', '#1C1C21').Replace('#E4E4EA', '#2A2A30').Replace('#FA1E1F26', '#FCFAFAFC').Replace('Background="#FFFFFF" Opacity="0"', 'Background="#000000" Opacity="0"').Replace('Property="Foreground" Value="#FFFFFF"', 'Property="Foreground" Value="#111114"')
}
$script:uiStyles = @{}
function Ui-Style([string]$name, [string]$x) {
    # styles mis en cache par mode (sombre / clair)
    $ck = $name + $(if (Ui-IsLight) { ':l' } else { ':d' })
    if (-not $script:uiStyles.ContainsKey($ck)) {
        try { $script:uiStyles[$ck] = [Windows.Markup.XamlReader]::Parse((Ui-Xaml $x)) } catch { Log "Style $name : $_"; $script:uiStyles[$ck] = $null }
    }
    $script:uiStyles[$ck]
}
function Add-DarkStyles($w) {
    # barres de défilement et boutons modernes pour toute la fenêtre
    try {
        $st1 = Ui-Style 'scroll' $ScrollXaml; if ($st1) { $w.Resources[[System.Windows.Controls.Primitives.ScrollBar]] = $st1 }
        $st2 = Ui-Style 'button' $ButtonXaml; if ($st2) { $w.Resources[[System.Windows.Controls.Button]] = $st2 }
    } catch { Log "Styles : $_" }
    # mode clair : les couleurs de la fenêtre sont traduites (sauf les jeux, dessinés pour un fond sombre)
    if ((Ui-IsLight) -and $w.Title -ne 'Jeux de Nyx') { try { [NyxFlip]::Attach($w) } catch { Log "Mode clair : $_" } }
}
function Set-DarkChrome($w) {
    # barre de titre sombre (assortie à la fenêtre) + icône de Nyx au lieu de celle de PowerShell
    try { if (-not $script:nyxIconSrc) { $script:nyxIconSrc = [System.Windows.Interop.Imaging]::CreateBitmapSourceFromHIcon($tray.Icon.Handle, [System.Windows.Int32Rect]::Empty, [System.Windows.Media.Imaging.BitmapSizeOptions]::FromEmptyOptions()) }; $w.Icon = $script:nyxIconSrc } catch { }
    $w.Add_SourceInitialized({ param($s2, $e2) try { $hw = (New-Object System.Windows.Interop.WindowInteropHelper $s2).Handle; if (Ui-IsLight) { [NyxChrome]::Light($hw) } else { [NyxChrome]::Dark($hw, 0x001B1717, 0x00F2EDED) } } catch { } })
}
function Get-ComboStyle {
    $ac = Col $T.Accent; $hx = '{0:X2}{1:X2}{2:X2}' -f $ac.R, $ac.G, $ac.B
    Ui-Style 'combo' $ComboXaml.Replace('#55ACC0', "#55$hx").Replace('"#ACC"', "`"#$hx`"")
}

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
    <Canvas x:Name="Ears" IsHitTestVisible="True" HorizontalAlignment="Center" Width="0"/>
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
function Mix-Hex($h1, $h2, [double]$k) {
    # mélange de deux couleurs (k = part de la 2e)
    $c1 = Col $h1; $c2 = Col $h2
    '#{0:X2}{1:X2}{2:X2}' -f [int]($c1.R + ($c2.R - $c1.R) * $k), [int]($c1.G + ($c2.G - $c1.G) * $k), [int]($c1.B + ($c2.B - $c1.B) * $k)
}
function Lum-Hex($h) { $c = Col $h; (0.299 * $c.R + 0.587 * $c.G + 0.114 * $c.B) / 255 }
function Safe-Tint($bg, $tint, $txt) {
    # teinte du verre utilisable : si elle jure avec le fond (ex. blanc sur fond sombre avec texte clair), on la rapproche du fond
    try {
        $lb = Lum-Hex $bg; $lt = Lum-Hex $tint; $light = (Lum-Hex $txt) -gt 0.5
        if (($light -and $lt - $lb -gt 0.2) -or (-not $light -and $lb - $lt -gt 0.2)) { return (Mix-Hex $bg $tint 0.15) }
    } catch { }
    $tint
}
function ColA($hex, $a) { $c = Col $hex; $c.A = [byte][math]::Round([math]::Max(0, [math]::Min(1, $a)) * 255); $c }
function Grad($c1, $c2) {
    $g = New-Object System.Windows.Media.LinearGradientBrush
    $g.StartPoint = New-Object System.Windows.Point(0, 0); $g.EndPoint = New-Object System.Windows.Point(0, 1)
    $g.GradientStops.Add((New-Object System.Windows.Media.GradientStop($c1, 0))); $g.GradientStops.Add((New-Object System.Windows.Media.GradientStop($c2, 1)))
    $g.Freeze(); $g
}
$bgOp = N 'BackgroundOpacity'
$glassMode = N 'Glass'
$useCapture = $glassMode -eq 2 -or $glassMode -eq 3   # Liquid Glass ou verre dépoli : on voit le fond (capturé) à travers
$frostMode = $glassMode -eq 3
$float = (N 'Float') -gt 0
# Stream / captures : 1 = toujours visible, 0 = toujours caché, 2 = auto (caché, sauf quand un logiciel de stream tourne)
$streamMode = [int](N 'StreamVisible')
function Stream-AppRunning { [bool](Get-Process -Name 'obs64', 'obs32', 'obs', 'Streamlabs OBS', 'Streamlabs Desktop', 'XSplit.Core', 'TwitchStudio', 'PRISMLiveStudio', 'Meld' -ErrorAction SilentlyContinue) }
$streamVisible = if ($streamMode -eq 2) { Stream-AppRunning } else { $streamMode -gt 0 }
$preSeason = $false
if ($T.Seasonal -ne '0') { $md0 = (Get-Date).Month * 100 + (Get-Date).Day; $preSeason = ($md0 -ge 1201 -or $md0 -le 228 -or ($md0 -ge 1024 -and $md0 -le 1101)) }
if ($preSeason) { $float = $true }
$CatEarsOn = $T.Avatar -eq 'cat' -and $T.CatEars -ne '0'
$PT = if ($preSeason) { 24 } elseif ($T.Avatar -eq 'cat' -and $float -and $CatEarsOn) { 14 } elseif ($float) { 6 } else { 0 }
$U.Pill.Margin = New-Object System.Windows.Thickness(0, $PT, 0, 0)
function PillCR($r) { if ($T.PillShape -eq 'soft') { $r = [math]::Min($r, 11) } elseif ($T.PillShape -eq 'square') { $r = [math]::Min($r, 5) }; if ($float) { New-Object System.Windows.CornerRadius($r) } else { New-Object System.Windows.CornerRadius(0, 0, $r, $r) } }
function GradStops($sx, $sy, $ex, $ey, $stops) {
    $g = New-Object System.Windows.Media.LinearGradientBrush
    $g.StartPoint = New-Object System.Windows.Point($sx, $sy); $g.EndPoint = New-Object System.Windows.Point($ex, $ey)
    foreach ($st in $stops) { $g.GradientStops.Add((New-Object System.Windows.Media.GradientStop((ColA $st[0] $st[1]), $st[2]))) }
    $g.Freeze(); $g
}
if ($useCapture) {
    # Liquid Glass : arrière-plan capturé, déformé sur les bords (lentille), flouté, couleurs vives + teinte + reflets
    # Verre dépoli : même chose sans lentille, avec un flou plus fort
    $U.Pill.Background = Br '#000000' 0.004
    $U.Pill.BorderThickness = New-Object System.Windows.Thickness(0)
    foreach ($n in 'GlassImg', 'GlassTint', 'GlassSheen', 'GlassRim') { $U[$n].Visibility = 'Visible' }
    [System.Windows.Media.RenderOptions]::SetBitmapScalingMode($U.GlassImg, 'Linear')
    $U.GlassImg.Background = Br $T.Background 0.6
    # teinte de base : le Liquid Glass est plus transparent que le réglage « opacité » (qui sert aux autres matières)
    $script:tintBase = $(if ($frostMode) { [math]::Max($bgOp, 0.35) } else { $bgOp * 0.55 })
    $script:tintOp = $script:tintBase
    $U.GlassTint.Background = Br $T.Background $script:tintOp
    $U.GlassSheen.Background = $(if ($frostMode) { GradStops 0 0 0 1 @(@('#FFFFFF', 0.14, 0), @('#FFFFFF', 0.03, 0.45), @('#FFFFFF', 0, 1)) }
        else { GradStops 0 0 0 1 @(@('#FFFFFF', 0.30, 0), @('#FFFFFF', 0.07, 0.38), @('#FFFFFF', 0, 0.55), @('#FFFFFF', 0.06, 1)) })
    $U.GlassRim.BorderThickness = New-Object System.Windows.Thickness($(if ($frostMode) { 1 } else { 1.3 }))
    # liseré lumineux dont le reflet se tourne vers la souris (brosse non figée pour pouvoir la faire tourner)
    $script:rimBr = New-Object System.Windows.Media.LinearGradientBrush
    $rimStops = if ($frostMode) { @(@(0.35, 0), @(0.10, 0.5), @(0.22, 1)) } else { @(@(0.85, 0), @(0.14, 0.3), @(0.06, 0.6), @(0.40, 1)) }
    foreach ($rs in $rimStops) { $script:rimBr.GradientStops.Add((New-Object System.Windows.Media.GradientStop((ColA '#FFFFFF' $rs[0]), $rs[1]))) }
    $script:rimBr.StartPoint = New-Object System.Windows.Point(0, 0); $script:rimBr.EndPoint = New-Object System.Windows.Point(1, 1)
    $U.GlassRim.BorderBrush = $script:rimBr
} elseif ($glassMode -ge 1) {
    # Effet verre : fond sombre translucide, léger reflet, liseré clair
    $U.Pill.Background = Grad (ColA (Safe-Tint $T.Background $T.GlassTint $T.Text) ($bgOp * 0.9)) (ColA $T.Background ($bgOp + 0.08))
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
function Dash-Array([double]$on, [double]$off) { $dc = New-Object System.Windows.Media.DoubleCollection; $dc.Add($on); $dc.Add($off); , $dc }
$script:eqDots = @(); $script:eqWave = $null
if ($T.EqStyle -eq 'dots') {
    foreach ($q in 'Q1', 'Q2', 'Q3') { $U[$q].Visibility = 'Collapsed' }
    foreach ($di in 0..2) {
        $dot = New-Object System.Windows.Shapes.Ellipse; $dot.Width = 4; $dot.Height = 4; $dot.Fill = $accent; $dot.VerticalAlignment = 'Center'
        $dot.Margin = New-Object System.Windows.Thickness(1.5, 0, 1.5, 0); $dot.RenderTransform = New-Object System.Windows.Media.TranslateTransform
        $null = $U.Eq.Children.Add($dot); $script:eqDots += , $dot
    }
} elseif ($T.EqStyle -eq 'wave') {
    foreach ($q in 'Q1', 'Q2', 'Q3') { $U[$q].Visibility = 'Collapsed' }
    $wc = New-Object System.Windows.Controls.Canvas; $wc.Width = 16; $wc.Height = 12; $wc.ClipToBounds = $true
    $wv = New-Object System.Windows.Shapes.Path; $wv.Data = [System.Windows.Media.Geometry]::Parse('M0,6 q2,-5 4,0 t4,0 t4,0 t4,0 t4,0 t4,0')
    $wv.Stroke = $accent; $wv.StrokeThickness = 1.7; $wv.StrokeStartLineCap = 'Round'; $wv.StrokeEndLineCap = 'Round'
    $wv.RenderTransform = New-Object System.Windows.Media.TranslateTransform
    $null = $wc.Children.Add($wv); $null = $U.Eq.Children.Add($wc); $script:eqWave = $wv
}
function EqAlt-Run([bool]$on) {
    foreach ($di in 0..($script:eqDots.Count - 1)) {
        if ($script:eqDots.Count -eq 0) { break }
        $dtf = $script:eqDots[$di].RenderTransform
        if ($on) { Loop $dtf $P.TY -2.6 2.6 (360 + 110 * $di) } else { $dtf.BeginAnimation($P.TY, $null) }
    }
    if ($script:eqWave) {
        $wtf = $script:eqWave.RenderTransform
        if ($on) {
            $wa = New-Object System.Windows.Media.Animation.DoubleAnimation; $wa.From = 0; $wa.To = -8; $wa.Duration = New-Object System.Windows.Duration ([TimeSpan]::FromMilliseconds(520))
            $wa.RepeatBehavior = [System.Windows.Media.Animation.RepeatBehavior]::Forever; $wtf.BeginAnimation($P.TX, $wa)
        } else { $wtf.BeginAnimation($P.TX, $null) }
    }
}
function Set-LiveAccent($brush) {
    # couleur vivante (Aurore) : contour + égaliseur
    $U.Outline.Stroke = $brush
    foreach ($q in 'Q1', 'Q2', 'Q3') { $U[$q].Fill = $brush }
    foreach ($dot in $script:eqDots) { $dot.Fill = $brush }
    if ($script:eqWave) { $script:eqWave.Stroke = $brush }
}

# ---------- Pochette : carrée, ronde, vinyle, cachée (+ anneau HUD) ----------
$artMode = [string]$T.ArtStyle; if ($T.Look -eq 'hud' -and $artMode -ne 'hidden') { $artMode = 'round' }
$script:artRot = $null; $script:artRing = $null
if ($artMode -in 'round', 'vinyl') {
    $U.MiniArt.CornerRadius = New-Object System.Windows.CornerRadius(9); $U.Art.CornerRadius = New-Object System.Windows.CornerRadius(32)
}
if ($artMode -eq 'vinyl') {
    $U.MiniArt.BorderBrush = Br '#141414'; $U.MiniArt.BorderThickness = New-Object System.Windows.Thickness(2.5)
    $U.Art.BorderBrush = Br '#141414'; $U.Art.BorderThickness = New-Object System.Windows.Thickness(7)
    $script:artRot = New-Object System.Windows.Media.RotateTransform
    foreach ($ae in $U.MiniArt, $U.Art) { $ae.RenderTransformOrigin = New-Object System.Windows.Point(0.5, 0.5); $ae.RenderTransform = $script:artRot }
}
if ($T.Look -eq 'hud') {
    $script:artRing = New-Object System.Windows.Shapes.Ellipse; $script:artRing.Width = 24; $script:artRing.Height = 24
    $script:artRing.Stroke = $accent; $script:artRing.StrokeThickness = 1.2; $script:artRing.StrokeDashArray = (Dash-Array 4 3)
    $script:artRing.HorizontalAlignment = 'Left'; $script:artRing.VerticalAlignment = 'Center'; $script:artRing.Margin = New-Object System.Windows.Thickness(6, 0, 0, 0)
    $script:artRing.IsHitTestVisible = $false; $script:artRing.Visibility = 'Collapsed'
    $script:artRing.RenderTransformOrigin = New-Object System.Windows.Point(0.5, 0.5); $ringRot = New-Object System.Windows.Media.RotateTransform; $script:artRing.RenderTransform = $ringRot
    $ra = New-Object System.Windows.Media.Animation.DoubleAnimation; $ra.From = 0; $ra.To = 360; $ra.Duration = New-Object System.Windows.Duration ([TimeSpan]::FromSeconds(6)); $ra.RepeatBehavior = [System.Windows.Media.Animation.RepeatBehavior]::Forever
    $ringRot.BeginAnimation([System.Windows.Media.RotateTransform]::AngleProperty, $ra)
    $null = $U.Small.Children.Add($script:artRing)
}
function Spin-Art([bool]$on) {
    if (-not $script:artRot) { return }
    $angP = [System.Windows.Media.RotateTransform]::AngleProperty
    $cur0 = $script:artRot.Angle % 360; $script:artRot.BeginAnimation($angP, $null); $script:artRot.Angle = $cur0
    if ($on) {
        $sa = New-Object System.Windows.Media.Animation.DoubleAnimation; $sa.From = $cur0; $sa.To = $cur0 + 360; $sa.Duration = New-Object System.Windows.Duration ([TimeSpan]::FromSeconds(5))
        $sa.RepeatBehavior = [System.Windows.Media.Animation.RepeatBehavior]::Forever; $script:artRot.BeginAnimation($angP, $sa)
    }
}
# couleur dominante d'une pochette (pour le contour Aurore)
function Get-ArtColor($bmp) {
    $tb2 = New-Object System.Windows.Media.Imaging.TransformedBitmap
    $tb2.BeginInit(); $tb2.Source = $bmp; $tb2.Transform = New-Object System.Windows.Media.ScaleTransform((16.0 / $bmp.PixelWidth), (16.0 / $bmp.PixelHeight)); $tb2.EndInit()
    $cv = New-Object System.Windows.Media.Imaging.FormatConvertedBitmap
    $cv.BeginInit(); $cv.Source = $tb2; $cv.DestinationFormat = [System.Windows.Media.PixelFormats]::Bgra32; $cv.EndInit()
    $pw2 = $cv.PixelWidth; $ph2 = $cv.PixelHeight; $px = New-Object byte[] ($pw2 * $ph2 * 4); $cv.CopyPixels($px, $pw2 * 4, 0)
    $sr = 0.0; $sg = 0.0; $sb = 0.0; $sw = 0.0
    for ($ix = 0; $ix -lt $px.Length; $ix += 4) {
        $cb = [double]$px[$ix]; $cg = [double]$px[$ix + 1]; $cr = [double]$px[$ix + 2]
        $mx = [math]::Max($cr, [math]::Max($cg, $cb)); $mn = [math]::Min($cr, [math]::Min($cg, $cb))
        $wt = [math]::Pow(($mx - $mn) + 6, 2) * ($mx / 255 + 0.15)   # les couleurs vives comptent plus
        $sr += $cr * $wt; $sg += $cg * $wt; $sb += $cb * $wt; $sw += $wt
    }
    if ($sw -le 0) { return $null }
    $sr /= $sw; $sg /= $sw; $sb /= $sw
    $top = [math]::Max(1, [math]::Max($sr, [math]::Max($sg, $sb))); $k = 235 / $top   # éclaircit pour que le liseré se voie
    [System.Windows.Media.Color]::FromRgb([byte][math]::Min(255, $sr * $k), [byte][math]::Min(255, $sg * $k), [byte][math]::Min(255, $sb * $k))
}
$U.TimerSmall.Foreground = $accent; $U.TimerBig.Foreground = $accent; $U.Note.Foreground = $accent
$U.L1.Foreground = $textBr; $U.L2.Foreground = $subBr
foreach ($b in 'BPrev', 'BPlay', 'BNext') { $U[$b].Foreground = $textBr }
$U.BPrev.Text = [string][char]0xE892; $U.BNext.Text = [string][char]0xE893; $U.BPlay.Text = [string][char]0xE768
$U.Input.Background = Br $T.InputBackground; $U.Input.Foreground = $textBr; $U.Input.CaretBrush = $textBr
$U.Input.SelectionBrush = $accent

# Yeux (sclère, pupille, reflet, paupières)
if ($T.Avatar -notin 'eyes', 'cat') { $T.Avatar = 'eyes' }
$script:ears = @(); $script:whiskerRot = @()
$EW = N 'EyeWidth'; $EH = N 'EyeHeight'; $EG = N 'EyeGap'; $detailed = ($T.EyeStyle -ne 'simple')
$CatStyle = if ($T.CatStyle -in 'kawaii', 'endormi', 'tigre', 'siamois') { $T.CatStyle } else { 'noir' }
if ($T.Avatar -eq 'cat') {
    # yeux du chat (taille fixe selon le style)
    $catSz = switch ($CatStyle) { 'kawaii' { @(10, 10, 10) } 'endormi' { @(11, 8, 10) } default { @(11, 9, 10) } }
    $EW = $catSz[0] * $UiScale; $EH = $catSz[1] * $UiScale; $EG = $catSz[2] * $UiScale
}
# Dessin des yeux : classic, zen (arcs endormis), kawaii (grands yeux brillants), hud (anneaux)
$Look = if ($T.Look -in 'zen', 'kawaii', 'hud') { $T.Look } else { 'classic' }
if ($T.Avatar -eq 'cat') { $Look = switch ($CatStyle) { 'kawaii' { 'kawaii' } 'endormi' { 'zen' } default { 'classic' } } }
if ($Look -eq 'kawaii') { $detailed = $true } elseif ($Look -in 'zen', 'hud') { $detailed = $false }
$script:kawaiiEyes = @()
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
    if ($T.Avatar -eq 'cat' -and $Look -eq 'classic') {
        # yeux en amande
        $g.Clip = [System.Windows.Media.Geometry]::Parse([string]::Format($inv, 'M0 {1} Q{2} {3} {0} {1} Q{2} {4} 0 {1} Z', $EW, ($EH / 2), ($EW / 2), (-$EH * 0.45), ($EH * 1.45)))
    } elseif ($Look -in 'zen', 'hud') { $g.Clip = New-Object System.Windows.Media.RectangleGeometry((New-Object System.Windows.Rect(0, 0, $EW, $EH)))
    } else { $g.Clip = New-Object System.Windows.Media.RectangleGeometry((New-Object System.Windows.Rect(0, 0, $EW, $EH)), $rad, $rad) }
    $g.RenderTransformOrigin = New-Object System.Windows.Point(0.5, 0.5); $g.RenderTransform = $blinkScale
    $sclera = New-Object System.Windows.Controls.Border
    $lineW = [math]::Max(1.6, [math]::Min($EW, $EH) * 0.24)
    if ($Look -eq 'zen') {
        # yeux fermés en arc, comme endormi
        $arcEye = New-Object System.Windows.Shapes.Path; $arcEye.Stroke = $eyeBr; $arcEye.StrokeThickness = $lineW
        $arcEye.StrokeStartLineCap = 'Round'; $arcEye.StrokeEndLineCap = 'Round'
        $arcEye.Data = [System.Windows.Media.Geometry]::Parse([string]::Format($inv, 'M{0},{1} Q{2},{3} {4},{1}', ($lineW / 2 + 0.3), ($EH * 0.36), ($EW / 2), ($EH * 1.12), ($EW - $lineW / 2 - 0.3)))
        $null = $g.Children.Add($arcEye)
    } elseif ($Look -eq 'hud') {
        # anneau + point central
        $ringD = [math]::Min($EW, $EH)
        $ring = New-Object System.Windows.Shapes.Ellipse; $ring.Width = $ringD; $ring.Height = $ringD; $ring.Stroke = $eyeBr; $ring.StrokeThickness = 1.2
        $dotD = [math]::Max(2, $ringD * 0.42)
        $core = New-Object System.Windows.Shapes.Ellipse; $core.Width = $dotD; $core.Height = $dotD; $core.Fill = $eyeBr
        foreach ($hudEl in $ring, $core) { $hudEl.HorizontalAlignment = 'Center'; $hudEl.VerticalAlignment = 'Center'; $null = $g.Children.Add($hudEl) }
    } else { $sclera.Background = $eyeBr; $null = $g.Children.Add($sclera) }
    if ($detailed) {
        if ($T.Avatar -eq 'cat' -and $Look -eq 'classic') { $pw = [math]::Max(1.8, $EW * 0.24); $ph = $EH * 0.9 }   # pupille fendue de chat
        elseif ($Look -eq 'kawaii') { $pw = [math]::Round($EW * 0.8, 1); $ph = [math]::Min($EH * 0.82, $pw * 1.25) }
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
        if ($Look -eq 'kawaii') {
            # second petit reflet, en bas à gauche
            $hl2 = New-Object System.Windows.Shapes.Ellipse; $hl2.Fill = $eyeBr; $hl2.Width = [math]::Max(1, $hl.Width * 0.5); $hl2.Height = $hl2.Width
            $hl2.HorizontalAlignment = 'Left'; $hl2.VerticalAlignment = 'Bottom'; $hl2.Margin = New-Object System.Windows.Thickness(($pw * 0.18), 0, 0, ($ph * 0.16))
            $null = $iris.Children.Add($hl2)
        }
        $null = $g.Children.Add($iris)
    }
    if ($Look -eq 'kawaii') {
        # yeux fermés de plaisir (^ ^), affichés quand Nyx est content
        $joy = New-Object System.Windows.Shapes.Path; $joy.Stroke = $eyeBr; $joy.StrokeThickness = $lineW; $joy.Visibility = 'Collapsed'
        $joy.StrokeStartLineCap = 'Round'; $joy.StrokeEndLineCap = 'Round'
        $joy.Data = [System.Windows.Media.Geometry]::Parse([string]::Format($inv, 'M{0},{1} Q{2},{3} {4},{1}', ($lineW / 2 + 0.3), ($EH * 0.7), ($EW / 2), ($EH * -0.08), ($EW - $lineW / 2 - 0.3)))
        $null = $g.Children.Add($joy)
        $script:kawaiiEyes += , @{ Sc = $sclera; Ir = $iris; Joy = $joy }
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
if ($T.Mouth -in 'cat', 'smile') {
    # bouche : « :3 » de chat ou petit sourire
    $mouth = New-Object System.Windows.Shapes.Path; $mouth.Stroke = Br $T.Text 0.7; $mouth.StrokeThickness = 1; $mouth.StrokeStartLineCap = 'Round'; $mouth.StrokeEndLineCap = 'Round'; $mouth.StrokeLineJoin = 'Round'
    $mouth.Data = [System.Windows.Media.Geometry]::Parse($(if ($T.Mouth -eq 'cat') { 'M-4,0 Q-2,2.6 0,0 Q2,2.6 4,0' } else { 'M-3,0 Q0,2.6 3,0' }))
    $my = $CH / 2 + $EH / 2 + $(if ($T.Avatar -eq 'cat') { 3.6 } else { 2.2 })
    [System.Windows.Controls.Canvas]::SetLeft($mouth, $ECX); [System.Windows.Controls.Canvas]::SetTop($mouth, $my)
    $null = $U.EyesInner.Children.Add($mouth)
}
if ($Look -eq 'kawaii') {
    foreach ($sd in -1, 1) {
        $blush = New-Object System.Windows.Shapes.Ellipse; $blush.Width = [math]::Max(4, $EW * 0.6); $blush.Height = [math]::Max(2, $EW * 0.28)
        $blush.Fill = Br '#FF8FB8' 0.55; $blush.IsHitTestVisible = $false
        [System.Windows.Controls.Canvas]::SetLeft($blush, $ECX + $sd * ($EG + $EW * 0.55) - $blush.Width / 2); [System.Windows.Controls.Canvas]::SetTop($blush, $CH / 2 + $EH / 2 - $blush.Height * 0.4)
        $null = $U.EyesInner.Children.Add($blush)
    }
}

# Heure affichée au repos (option)
$U.Clock = New-Object System.Windows.Controls.TextBlock; $U.Clock.FontSize = 13; $U.Clock.FontWeight = 'SemiBold'; $U.Clock.Foreground = $textBr
$U.Clock.VerticalAlignment = 'Center'; $U.Clock.Opacity = 0; $U.Clock.IsHitTestVisible = $false
if ($T.IdleShow -eq 'both') { $U.Clock.HorizontalAlignment = 'Right'; $U.Clock.Margin = New-Object System.Windows.Thickness(0, 0, 14, 0) } else { $U.Clock.HorizontalAlignment = 'Center' }
$null = $U.Small.Children.Add($U.Clock)

# Contour de la capsule (fin, lumineux, Aurore, pointillés HUD)
function Is-LightColor($hex) { try { $lc = Col $hex; (0.299 * $lc.R + 0.587 * $lc.G + 0.114 * $lc.B) -gt 150 } catch { $false } }
$U.Outline = New-Object System.Windows.Shapes.Rectangle; $U.Outline.IsHitTestVisible = $false
$outlineMode = if ($Look -eq 'hud') { 'hud' } else { [string]$T.Outline }
switch ($outlineMode) {
    'thin' { $U.Outline.Stroke = $(if (Is-LightColor $T.Background) { Br '#000000' 0.16 } else { Br '#FFFFFF' 0.28 }); $U.Outline.StrokeThickness = 1 }
    'glow' {
        $U.Outline.Stroke = $eyeBr; $U.Outline.StrokeThickness = 1.6
        $glowFx = New-Object System.Windows.Media.Effects.DropShadowEffect; $glowFx.ShadowDepth = 0; $glowFx.BlurRadius = 9; $glowFx.Opacity = 0.9; $glowFx.Color = Col $T.Eyes
        $U.Outline.Effect = $glowFx
    }
    'aurore' { $U.Outline.Stroke = Br $T.Accent 0.95; $U.Outline.StrokeThickness = 1.8 }
    'hud' { $U.Outline.Stroke = Br $T.Accent 0.85; $U.Outline.StrokeThickness = 1.1; $U.Outline.StrokeDashArray = (Dash-Array 3 2) }
    default { $U.Outline.Visibility = 'Collapsed' }
}
$null = $U.Inner.Children.Add($U.Outline)
# Barre du mode focus (trait noir épais), posée au-dessus du verre
$U.FocusFill = New-Object System.Windows.Controls.Border; $U.FocusFill.Background = Br '#000000'; $U.FocusFill.Opacity = 0; $U.FocusFill.IsHitTestVisible = $false
$U.Inner.Children.Insert(4, $U.FocusFill)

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
        $catCol = switch ($CatStyle) {
            'tigre'   { @{ Nose = '#E58A6B'; Wh = '#FFE3C2'; In = '#FFB98A'; Tip = $null } }
            'siamois' { @{ Nose = '#8A6A5A'; Wh = '#FFFFFF'; In = '#E7B9A8'; Tip = $null } }
            'kawaii'  { @{ Nose = '#FF8FB8'; Wh = '#FFFFFF'; In = '#FFB3CF'; Tip = $null } }
            default   { @{ Nose = '#FF9AB8'; Wh = '#FFFFFF'; In = '#FF9AB8'; Tip = $null } }
        }
        $catCol.Ear = if ([string]$T.CatColor -match '^#([0-9a-fA-F]{6}|[0-9a-fA-F]{8})$') { $T.CatColor } else { $null }
        $markOk = [string]$T.CatMark -match '^#([0-9a-fA-F]{6}|[0-9a-fA-F]{8})$'
        $markHex = if ($markOk) { $T.CatMark } else { '#C9731F' }
        if ($CatStyle -eq 'siamois') { $catCol.Tip = $markHex }
        if ($CatStyle -eq 'siamois') {
            # une tache de couleur autour de l'œil gauche (derrière l'œil)
            $patch = New-Object System.Windows.Shapes.Ellipse; $patch.Width = $EW + 9; $patch.Height = $EH + 8; $patch.Fill = Br $markHex 0.9; $patch.IsHitTestVisible = $false
            $patch.RenderTransform = New-Object System.Windows.Media.RotateTransform(-12, ($patch.Width / 2), ($patch.Height / 2))
            [System.Windows.Controls.Canvas]::SetLeft($patch, $ECX - $EG - $patch.Width / 2); [System.Windows.Controls.Canvas]::SetTop($patch, $CH / 2 - $patch.Height / 2)
            $U.EyesInner.Children.Insert(0, $patch)
        }
        $pink = Br $catCol.Nose
        if ($CatStyle -eq 'tigre') {
            # rayures sur le front
            foreach ($sx in -4.5, 0, 4.5) {
                $st = New-Object System.Windows.Shapes.Line; $st.X1 = $ECX + $sx; $st.X2 = $ECX + $sx; $st.Y1 = 2; $st.Y2 = $(if ($sx -eq 0) { 7.5 } else { 6 })
                $st.Stroke = Br $markHex; $st.StrokeThickness = 1.8; $st.StrokeStartLineCap = 'Round'; $st.StrokeEndLineCap = 'Round'
                $null = $U.EyesInner.Children.Add($st)
            }
        }
        $nose = New-Object System.Windows.Shapes.Path; $nose.Data = [System.Windows.Media.Geometry]::Parse('M -2.4,0 L 2.4,0 L 0,2.8 Z')
        $nose.Fill = $pink; $nose.Stroke = $pink; $nose.StrokeThickness = 0.8; $nose.StrokeLineJoin = 'Round'
        [System.Windows.Controls.Canvas]::SetLeft($nose, $ECX); [System.Windows.Controls.Canvas]::SetTop($nose, $CH / 2 + $EH / 2 + 0.5)
        $null = $U.EyesInner.Children.Add($nose)
        $wbr = Br $catCol.Wh 0.55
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
        $earBr = if ($catCol.Ear) { Br $catCol.Ear } elseif ($useCapture) { Br $T.Background ([math]::Min(1, $bgOp + 0.5)) } else { $U.Pill.Background }
        $earShape = switch ($CatStyle) { 'kawaii' { @('M0,14 Q0,1 8,1.5 Q16,1 16,14 Z', 'M3.5,13 Q3.5,5 8,5 Q12.5,5 12.5,13 Z') } 'endormi' { @('M0,14 Q3,5 12,6 Q16,7 15.5,10.5 Q9,9.5 3,14 Z', '') } default { @('M0,14 Q-1,-2 9,1 Q14,4 16,14 Z', 'M3.5,13 Q3,3.5 9,4.8 Q12,7 13,13 Z') } }
        foreach ($sd in -1, 1) {
            if ($T.CatEars -eq '0' -or -not $float) { break }   # sans oreilles, ou capsule collée en haut
            $c = New-Object System.Windows.Controls.Canvas; $c.Width = 16; $c.Height = 14
            $o = New-Object System.Windows.Shapes.Path; $o.Data = [System.Windows.Media.Geometry]::Parse($earShape[0])
            $o.Fill = $earBr; $o.Stroke = Br '#FFFFFF' $(if ($catCol.Ear) { 0.12 } else { 0.22 }); $o.StrokeThickness = 0.8
            $null = $c.Children.Add($o)
            if ($catCol.Tip) {
                $tp = New-Object System.Windows.Shapes.Path; $tp.Data = [System.Windows.Media.Geometry]::Parse('M0.6,6 Q0,-1 9,1 Q12.5,3 14,6.5 Z'); $tp.Fill = Br $catCol.Tip
                $null = $c.Children.Add($tp)
            }
            if ($earShape[1]) { $i = New-Object System.Windows.Shapes.Path; $i.Data = [System.Windows.Media.Geometry]::Parse($earShape[1]); $i.Fill = Br $catCol.In 0.8; $null = $c.Children.Add($i) }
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
        if ($script:ears.Count) { $script:earTimer = $earTimer }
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
    mood = ''; pKey = ''; pBase = 0; pAt = [datetime]::UtcNow; lastTl = $null; pWasPlaying = $false; prevCalm = 'normal'; yawnUntil = [datetime]::MinValue; introUntil = (Get-Date).AddSeconds(1.4); nyDone = 0; notesUntil = [datetime]::MinValue; notesShown = $false; replyMood = 'normal'; lastActive = (Get-Date); layoutKey = ''; eqOn = $null; first = $true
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
                if ($T.Outline -eq 'aurore' -and $T.Look -ne 'hud') { $ac = Get-ArtColor $bmp; if ($ac) { $acb = New-Object System.Windows.Media.SolidColorBrush $ac; $acb.Freeze(); Set-LiveAccent $acb } }
            } catch { Log "Pochette : $_" }
        }
        if (-not $S.art -and $T.Outline -eq 'aurore' -and $T.Look -ne 'hud') { Set-LiveAccent $accent }
        $U.Art.Background = $S.art; $U.MiniArt.Background = $S.art
    }
    $S.title = $Shared.title; $S.artist = $Shared.artist; $S.status = $Shared.status
    if ($S.title) { $S.first = $false }
}
function Media-Cmd($what) { $Shared.cmd = $what }

# ------------------------- Cerveau -------------------------
function Play-Sound {
    if ($T.AlertSound -eq 'none') { return }
    $wav = Join-Path $dataDir 'alarm.wav'
    if (Test-Path $wav) { (New-Object System.Media.SoundPlayer $wav).Play(); return }
    switch ($T.AlertSound) { 'doux' { [System.Media.SystemSounds]::Asterisk.Play() } 'grave' { [System.Media.SystemSounds]::Hand.Play() } 'question' { [System.Media.SystemSounds]::Question.Play() } default { [System.Media.SystemSounds]::Exclamation.Play() } }
}
function Reply($l1, $l2, $sec = 5, $mood = 'normal') {
    $S.reply = @($l1, $l2); $S.replyUntil = (Get-Date).AddSeconds($sec); $S.replyMood = $mood
    $S.peekUntil = $S.replyUntil
}
function Push-Alert($l1, $l2) { $alerts.Enqueue(@($l1, $l2)); if ($alerts.Count -eq 1) { Play-Sound } }
# Question dans la capsule : Nyx s'ouvre et propose des boutons ; $choices = @(@('Oui', { ... }), @('Plus tard', { ... }))
function Ask-Alert($l1, $l2, $choices) {
    if ($choices.Count -ge 1 -and $choices[0] -is [string]) { $choices = @(, $choices) }   # un seul bouton
    $alerts.Enqueue(@($l1, $l2, $choices)); if ($alerts.Count -eq 1) { Play-Sound } }
$U.AskBtns = New-Object System.Windows.Controls.StackPanel; $U.AskBtns.Orientation = 'Horizontal'; $U.AskBtns.HorizontalAlignment = 'Left'; $U.AskBtns.VerticalAlignment = 'Bottom'
$U.AskBtns.Margin = New-Object System.Windows.Thickness(94, 0, 0, 12); $U.AskBtns.Visibility = 'Collapsed'
$null = $U.Big.Children.Add($U.AskBtns)
$script:askFor = $null
function Show-AskButtons($alertItem) {
    if ($script:askFor -eq $alertItem) { return }
    $script:askFor = $alertItem; $U.AskBtns.Children.Clear()
    $first = $true
    foreach ($ch in $alertItem[2]) {
        $ab = New-Object System.Windows.Controls.Border; $ab.CornerRadius = New-Object System.Windows.CornerRadius(11); $ab.Padding = New-Object System.Windows.Thickness(14, 4, 14, 5)
        $ab.Margin = New-Object System.Windows.Thickness(0, 0, 8, 0); $ab.Cursor = 'Hand'; $ab.Tag = $ch[1]
        $ab.Background = $(if ($first) { Br $T.Accent 0.9 } else { Br '#FFFFFF' 0.12 })
        $at = New-Object System.Windows.Controls.TextBlock; $at.Text = $ch[0]; $at.FontSize = 12.5; $at.FontWeight = 'SemiBold'
        $at.Foreground = $(if ($first) { Br '#FFFFFF' } else { $textBr }); $ab.Child = $at
        $ab.Add_MouseEnter({ param($s2, $e2) $s2.Opacity = 0.85 }); $ab.Add_MouseLeave({ param($s2, $e2) $s2.Opacity = 1 })
        $ab.Add_MouseLeftButtonUp({ param($s2, $e2)
                $e2.Handled = $true
                $act = $s2.Tag
                if ($alerts.Count -gt 0) { $null = $alerts.Dequeue() }; $script:askFor = $null
                try { if ($act) { & $act } } catch { Log "Choix : $_" }
                Tick })
        $null = $U.AskBtns.Children.Add($ab); $first = $false
    }
}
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
    if ($raw -match '^(ouvre |lance )?(la )?(calculatrice|calculette)\s*$') { Show-Calc; return }
    if ($raw -match '^(ouvre |affiche )?(le |mon )?(calendrier|agenda|planning)\s*$') { Show-Calendar; return }
    if ($raw -match '^(ouvre |lance )?(le )?(convertisseur|conversions?|convertir|convertis)\s*$') { Show-Convert; return }
    if ($raw -match '^calc(ul(e)?)?\s*$') { Show-Calc; return }
    if (Try-Calc $raw) { return }   # un calcul n'est jamais pris pour un minuteur
    Log "> $raw"
    if ($raw -match '^(?:post-?it|colle|épingle|epingle)\s*(?:sur le bureau)?\s*:?\s*(.+)$') { $null = Add-Note $Matches[1] $true; Reply 'Post-it collé !' 'Déplace-le où tu veux · double-clic pour modifier' 5 'happy'; return }
    if ($raw -match '^(?:note|notes?\s*:|pense-?b[eê]te|ajoute une note)\s*:?\s*(.+)$' -and $raw -notmatch '^notes\s*$') { $n = Add-Note $Matches[1]; $S.notesUntil = (Get-Date).AddSeconds(6); Reply 'Noté !' $n.Text 5 'happy'; return }
    if ($raw -match '^(?:mes\s+)?notes\s*\??$') { if ($notes.Count) { $S.notesUntil = (Get-Date).AddSeconds(10); Reply "$($notes.Count) note(s)" 'Survole-moi pour les voir' 6 'happy' } else { Reply 'Aucune note' 'Essaie : « note : acheter du lait »' 6 'normal' }; return }
    if ($raw -match '^(?:efface|supprime|vide)\s+(?:les\s+|mes\s+)?notes\s*(faites|coch[ée]es)?') { if ($Matches[1]) { foreach ($x in @($notes | Where-Object Done)) { $notes.Remove($x); Close-PostIt $x.Id } } else { foreach ($x in @($notes)) { Close-PostIt $x.Id }; $notes.Clear() }; Save-Notes; Render-Notes; Reply 'Notes effacées' '' 4 'normal'; return }
    if ($raw -match '^(?:compte [aà] rebours|[ée]v[ée]nement|evenement|j-|jour j)\s*:?\s*(.+)$') { $evText = $Matches[1]; if ($evText -match $DateRx) { Add-EventFrom $evText; return } }
    if ($raw -match '^(?:mes\s+)?[ée]v[ée]nements\s*\??$') { if ($events.Count) { $i = 0; Reply "$($events.Count) événement(s)" (($events | Sort-Object Date | ForEach-Object { $i++; "$i. $($_.Label) ($([int]($_.Date - (Get-Date).Date).TotalDays) j)" }) -join ' · ') 10 'happy' } else { Reply 'Aucun événement' 'Essaie : « événement vacances le 20/12 »' 6 'normal' }; return }
    if ($raw -match '^(?:supprime|efface|annule)\s+(?:l.)?[ée]v[ée]nement\s*(\d+)') { $sorted = @($events | Sort-Object Date); $k = [int]$Matches[1]; if ($k -ge 1 -and $k -le $sorted.Count) { $events.Remove($sorted[$k - 1]); Save-Events; Reply 'Événement supprimé' $sorted[$k - 1].Label 4 'normal' } else { Reply 'Hmm…' "Pas d'événement n°$k" 4 'confused' }; return }
    if ($raw -match '^(chrono|chronom[eè]tre|lance (le |un )?chrono)\s*$') {
        if ($S.chronoStart) { Reply 'Chrono' (Fmt-Chrono ((Get-Date) - $S.chronoStart).TotalSeconds) 4 'happy' } else { $S.chronoStart = Get-Date; Reply 'Chrono lancé' 'Tape « stop » pour l''arrêter' 4 'happy' }; return }
    if ($raw -match '^(stop|arr[eê]te|pause)\s*(le\s+)?chrono' -or ($raw -match '^stop\s*$' -and $S.chronoStart)) {
        if ($S.chronoStart) { $el = ((Get-Date) - $S.chronoStart).TotalSeconds; $S.chronoStart = $null; Reply 'Chrono arrêté' (Fmt-Chrono $el) 10 'happy' } else { Reply 'Pas de chrono' 'Tape « chrono » pour en lancer un' 4 'normal' }; return }
    if ($raw -match '^(fin du |stop |arr[eê]te le |quitte le )(mode )?focus') { $S.focusUntil = [datetime]::MinValue; Reply 'Focus terminé' 'Bravo pour la concentration !' 5 'happy'; return }
    if ($raw -match '^(?:mode\s+)?focus\s*(.*)$') {
        $d = Parse-Dur (Words-ToDigits $Matches[1])
        if ($d[0] -gt 0) { $S.focusUntil = (Get-Date).AddSeconds($d[0]); Reply 'Mode focus' "Je me fais discret jusqu'à $($S.focusUntil.ToString('HH:mm'))" 4 'think' }
        else { $S.focusUntil = [datetime]::MaxValue; Reply 'Mode focus' 'Je reste discret jusqu''à ce que tu dises « fin du focus »' 4 'think' }
        return }
    if ($raw -match '^(presse-?papiers?|mes copies|copies?|historique des copies|clipboard)\s*\??$') { Show-Clip; return }
    if ($raw -match '^(?:re)?copie\s*(\d+)$') { $k = [int]$Matches[1]; if ($k -ge 1 -and $k -le $clipItems.Count) { $txt = $clipItems[$k - 1]; try { [System.Windows.Clipboard]::SetText($txt); Reply 'Copié !' (Short $txt 60) 4 'happy' } catch { Reply 'Oups' 'Le presse-papiers est occupé, réessaie' 4 'confused' } } else { Reply 'Hmm…' "Pas de copie n°$k" 4 'confused' }; return }
    if ($raw -match '^(jeux|jouer|on joue|joue avec moi|mini-?jeux|liste des jeux)\s*\??$') { Show-Games 'accueil'; return }
    if ($raw -match '^(mets?[- ](toi )?[àa] jour|fais (la )?mise [àa] jour|installe (la )?mise [àa] jour|update)') { Start-Update; return }
    if ($raw -match '(mises? [àa] jour|maj\b|es[- ]tu [àa] jour|tu es [àa] jour)') { Check-Update $true; return }
    if ($raw -match '^(les )?nouveaut[ée]s|^quoi de neuf') { Show-News; return }
    if ($raw -match '^(quelle )?version') { Reply "Nyx $NyxVersion" 'Dis « mise à jour » pour vérifier s''il y a mieux' 5 'happy'; return }
    if ($raw -match '^(morpion|tic-?tac-?toe)') { if ($raw -match '2|deux') { $GS.tttMode = '2j' } else { $GS.tttMode = 'nyx' }; Show-Games 'morpion'; return }
    if ($raw -match '^(chifoumi|pierre[- ]feuille[- ]ciseaux?|shifumi)') { Show-Games 'chifoumi'; return }
    if ($raw -match '^(devine (le|un) nombre|nombre myst[eè]re|juste prix)') { Show-Games 'devine'; return }
    if ($raw -match '^(r[ée]flexe|test de r[ée]flexe)') { Show-Games 'reflexe'; return }
    $two = $raw -match '(à|a) (2|deux)|2 joueurs|deux joueurs|entre amis'
    if ($raw -match '^(d[ée]mineur|minesweeper)') { Show-Games 'demineur'; return }
    if ($raw -match '^2048') { Show-Games '2048'; return }
    if ($raw -match '^(le )?pendu') { $GS.modes.pendu = $(if ($two) { '2j' } else { 'nyx' }); Show-Games 'pendu'; return }
    if ($raw -match '^(la )?bataille navale') { $GS.modes.naval = $(if ($two) { '2j' } else { 'nyx' }); Show-Games 'naval'; return }
    if ($raw -match '^(un )?pong') { $GS.modes.pong = $(if ($two) { '2j' } else { 'nyx' }); Show-Games 'pong'; return }
    if ($raw -match '^(un )?puissance ?4|^puissance quatre') { $GS.modes.p4 = $(if ($two) { '2j' } else { 'nyx' }); Show-Games 'p4'; return }
    if ($raw -match '^(un )?(snake|serpent)') { Show-Games 'snake'; return }
    if ($raw -match '^(un )?tetris') { Show-Games 'tetris'; return }
    if ($raw -match '^(un )?(runner|course|jeu de saut)') { Show-Games 'runner'; return }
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
$memory.best = @{}
try { if (Test-Path $memFile) {
        $mjs = Get-Content $memFile -Raw -Encoding UTF8 | ConvertFrom-Json
        if ($mjs.best) { foreach ($pp in $mjs.best.PSObject.Properties) { $memory.best[$pp.Name] = $pp.Value } }
        if ($mjs.lastVersion) { $memory.lastVersion = [string]$mjs.lastVersion }
        if ($mjs.lastUpdateCheck) { $memory.lastUpdateCheck = [string]$mjs.lastUpdateCheck }
        if ($mjs.pendingUpdate) { $memory.pendingUpdate = [string]$mjs.pendingUpdate } } } catch {}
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

# ------------------------- Calendrier -------------------------
$script:calMonth = (Get-Date).Date.AddDays(1 - (Get-Date).Day); $script:calSel = (Get-Date).Date
function Show-Calendar {
    try {
        if ($script:calWin) { $script:calWin.Activate() | Out-Null; Cal-Render; return }
        $w = [Windows.Markup.XamlReader]::Parse(($gamesXaml -replace 'Width="440"', 'Width="400"' -replace 'Title="Jeux de Nyx"', 'Title="Calendrier de Nyx"')); $script:calWin = $w
        $pb = Popup-Brushes; $card = $w.FindName('Card'); $card.Background = $pb.Bg; $card.BorderBrush = $pb.Rim
        $w.FontFamily = New-Object System.Windows.Media.FontFamily $T.Font
        foreach ($n in 'Title', 'Close', 'Icon') { $w.FindName($n).Foreground = $textBr }
        $w.FindName('Title').Text = 'Calendrier'; $w.FindName('Icon').Text = [string][char]0xE787; $w.FindName('Tabs').Visibility = 'Collapsed'
        $w.FindName('Close').Add_MouseLeftButtonDown({ param($s9, $e9) $e9.Handled = $true; $script:calWin.Close() })
        $w.FindName('Head').Add_MouseLeftButtonDown({ param($s9, $e9) if ($e9.Handled) { return }; try { $script:calWin.DragMove() } catch {} })
        $w.Add_PreviewKeyDown({ param($s2, $e2) if ($e2.Key -eq 'Escape') { $s2.Close() } })
        $w.Add_Closed({ $script:calWin = $null })
        $script:calBody = $w.FindName('Body')
        $script:calMonth = (Get-Date).Date.AddDays(1 - (Get-Date).Day); $script:calSel = (Get-Date).Date
        Cal-Render
        Pop-In $w; $w.Show(); $w.Activate() | Out-Null
    } catch { Log "Calendrier : $_ $($_.ScriptStackTrace)" }
}
function Cal-Items([datetime]$day) {
    # ce qui tombe ce jour-là : événements (comptes à rebours) puis rappels (déjà triés par heure)
    # (une vraie liste, renvoyée telle quelle : PowerShell « aplatissait » un jour à un seul élément)
    $list = New-Object System.Collections.Generic.List[object]
    foreach ($ev in $events) { if ($ev.Date.Date -eq $day.Date) { $list.Add(@('event', $ev.Label, $null, $ev)) } }
    foreach ($rm in $reminders) { if ($rm.When.Date -eq $day.Date) { $list.Add(@('rem', $rm.Msg, $rm.When, $rm)) } }
    , $list
}
function Cal-Render {
    $body = $script:calBody; if (-not $body) { return }; $body.Children.Clear()
    $sp = New-Object System.Windows.Controls.StackPanel; $null = $body.Children.Add($sp)
    # en-tête du mois
    $hd = New-Object System.Windows.Controls.DockPanel; $hd.Margin = New-Object System.Windows.Thickness(0, 0, 0, 8)
    $prev = New-Chip "$([char]0x2039)" { $script:calMonth = $script:calMonth.AddMonths(-1); Cal-Render }; $null = $hd.Children.Add($prev)
    $next = New-Chip "$([char]0x203A)" { $script:calMonth = $script:calMonth.AddMonths(1); Cal-Render }; [System.Windows.Controls.DockPanel]::SetDock($next, 'Right'); $null = $hd.Children.Add($next)
    $tod = New-Chip "Aujourd'hui" { $script:calMonth = (Get-Date).Date.AddDays(1 - (Get-Date).Day); $script:calSel = (Get-Date).Date; Cal-Render }; [System.Windows.Controls.DockPanel]::SetDock($tod, 'Right'); $null = $hd.Children.Add($tod)
    $mt = New-TextBlockG ((Get-Culture).TextInfo.ToTitleCase($script:calMonth.ToString('MMMM yyyy', $fr))) 17 'SemiBold'; $mt.HorizontalAlignment = 'Center'; $mt.VerticalAlignment = 'Center'; $null = $hd.Children.Add($mt)
    $null = $sp.Children.Add($hd)
    # jours de la semaine
    $wk = New-Object System.Windows.Controls.Primitives.UniformGrid; $wk.Columns = 7
    foreach ($dn in 'L', 'M', 'M', 'J', 'V', 'S', 'D') { $wt = New-TextBlockG $dn 11 'SemiBold' $subBr; $wt.HorizontalAlignment = 'Center'; $null = $wk.Children.Add($wt) }
    $null = $sp.Children.Add($wk)
    # grille du mois (6 semaines)
    $grid = New-Object System.Windows.Controls.Primitives.UniformGrid; $grid.Columns = 7; $grid.Rows = 6; $grid.Margin = New-Object System.Windows.Thickness(0, 4, 0, 0)
    $first = $script:calMonth; $offset = ([int]$first.DayOfWeek + 6) % 7; $start = $first.AddDays(-$offset); $today = (Get-Date).Date
    for ($i = 0; $i -lt 42; $i++) {
        $day = $start.AddDays($i); $inMonth = $day.Month -eq $first.Month
        $cell = New-Object System.Windows.Controls.Border; $cell.Height = 42; $cell.Margin = New-Object System.Windows.Thickness(2); $cell.CornerRadius = New-Object System.Windows.CornerRadius(10); $cell.Cursor = 'Hand'; $cell.Tag = $day
        $cell.Background = $(if ($day -eq $script:calSel) { Br $T.Accent 0.35 } else { Br '#FFFFFF' $(if ($inMonth) { 0.05 } else { 0.015 }) })
        if ($day -eq $today) { $cell.BorderBrush = $accent; $cell.BorderThickness = New-Object System.Windows.Thickness(1.5) }
        $cg = New-Object System.Windows.Controls.StackPanel; $cg.VerticalAlignment = 'Center'
        $nt = New-TextBlockG ([string]$day.Day) 13 $(if ($day -eq $today) { 'Bold' } else { 'Normal' }) $(if ($inMonth) { $null } else { $subBr }); $nt.HorizontalAlignment = 'Center'; $null = $cg.Children.Add($nt)
        $its = Cal-Items $day
        if ($its.Count) {
            $dots = New-Object System.Windows.Controls.StackPanel; $dots.Orientation = 'Horizontal'; $dots.HorizontalAlignment = 'Center'; $dots.Margin = New-Object System.Windows.Thickness(0, 2, 0, 0)
            for ($q = 0; $q -lt [math]::Min(3, $its.Count); $q++) { $it = $its[$q]; $dt = New-Object System.Windows.Shapes.Ellipse; $dt.Width = 5; $dt.Height = 5; $dt.Margin = New-Object System.Windows.Thickness(1, 0, 1, 0); $dt.Fill = $(if ($it[0] -eq 'event') { $accent } else { Br '#FFB020' }); $null = $dots.Children.Add($dt) }
            $null = $cg.Children.Add($dots)
        }
        $cell.Child = $cg
        $cell.Add_MouseLeftButtonUp({ param($s2, $e2) $script:calSel = [datetime]$s2.Tag; if ($script:calSel.Month -ne $script:calMonth.Month) { $script:calMonth = $script:calSel.AddDays(1 - $script:calSel.Day) }; Cal-Render })
        $null = $grid.Children.Add($cell)
    }
    $null = $sp.Children.Add($grid)
    # le jour choisi
    $sel = $script:calSel
    $dl = New-TextBlockG ((Get-Culture).TextInfo.ToTitleCase($sel.ToString('dddd d MMMM', $fr)) + $(if ($sel -gt $today) { "  ·  J-$([int]($sel - $today).TotalDays)" } elseif ($sel -eq $today) { "  ·  aujourd'hui" } else { '' })) 14 'SemiBold'
    $dl.Margin = New-Object System.Windows.Thickness(4, 12, 0, 6); $null = $sp.Children.Add($dl)
    $its = Cal-Items $sel
    if (-not $its.Count) { $em = New-TextBlockG 'Rien de prévu ce jour-là' 12 'Normal' $subBr; $em.Margin = New-Object System.Windows.Thickness(4, 0, 0, 6); $null = $sp.Children.Add($em) }
    for ($q = 0; $q -lt $its.Count; $q++) {
        $it = $its[$q]
        $row = New-Object System.Windows.Controls.DockPanel; $row.Margin = New-Object System.Windows.Thickness(0, 2, 0, 2)
        $del = New-TextBlockG ([string][char]0xE711) 10 'Normal' $subBr; $del.FontFamily = New-Object System.Windows.Media.FontFamily 'Segoe MDL2 Assets'; $del.Padding = New-Object System.Windows.Thickness(8, 4, 6, 4); $del.Cursor = 'Hand'; $del.Tag = $it[3]; $del.ToolTip = 'Supprimer'
        $del.Background = Br '#000000' 0.01
        $del.Add_MouseLeftButtonUp({ param($s2, $e2) $obj = $s2.Tag; if ($events.Contains($obj)) { $events.Remove($obj); Save-Events } elseif ($reminders.Contains($obj)) { $reminders.Remove($obj); Save-Reminders }; Cal-Render })
        [System.Windows.Controls.DockPanel]::SetDock($del, 'Right'); $null = $row.Children.Add($del)
        $dot = New-Object System.Windows.Shapes.Ellipse; $dot.Width = 8; $dot.Height = 8; $dot.Margin = New-Object System.Windows.Thickness(6, 0, 8, 0); $dot.Fill = $(if ($it[0] -eq 'event') { $accent } else { Br '#FFB020' }); $null = $row.Children.Add($dot)
        $txt = if ($it[0] -eq 'event') { "$($it[1])  (compte à rebours)" } else { "$($it[2].ToString('HH:mm'))  $($it[1])" }
        $null = $row.Children.Add((New-TextBlockG $txt 13))
        $null = $sp.Children.Add($row)
    }
    # ajouter quelque chose ce jour-là
    $add = New-Object System.Windows.Controls.TextBox; $add.Height = 34; $add.FontSize = 13; $add.Margin = New-Object System.Windows.Thickness(0, 8, 0, 4); $add.Padding = New-Object System.Windows.Thickness(10, 0, 10, 0)
    $add.VerticalContentAlignment = 'Center'; $add.BorderThickness = New-Object System.Windows.Thickness(0); $add.Background = Br '#FFFFFF' 0.08; $add.Foreground = $textBr; $add.CaretBrush = $textBr
    $script:calAdd = $add; $null = $sp.Children.Add($add)
    $hint = New-TextBlockG 'Écris puis Entrée : « anniversaire de Léa » = compte à rebours, « 18h dentiste » = rappel à 18 h' 11 'Normal' $subBr; $hint.Margin = New-Object System.Windows.Thickness(4, 0, 0, 0); $null = $sp.Children.Add($hint)
    $add.Add_KeyDown({ param($s2, $e2) if ($e2.Key -eq 'Return') { $e2.Handled = $true; Cal-Add $script:calAdd.Text } })
}
function Cal-Add([string]$txt) {
    $txt = $txt.Trim(); if (-not $txt) { return }
    $sel = $script:calSel
    $m = [regex]::Match($txt, '(?:\b[aà]\s+)?\b(\d{1,2})\s*(?:h|:)\s*(\d{2})?(?!\d)')
    if ($m.Success -and [int]$m.Groups[1].Value -lt 24) {
        # une heure dans le texte : c'est un rappel
        $when = $sel.AddHours([int]$m.Groups[1].Value).AddMinutes($(if ($m.Groups[2].Success) { [int]$m.Groups[2].Value } else { 0 }))
        $msg = ($txt.Remove($m.Index, $m.Length) -replace '\s+', ' ').Trim(); if (-not $msg) { $msg = 'Rappel' }
        if ($when -le (Get-Date)) { Reply 'Ce moment est passé' 'Choisis un jour ou une heure à venir' 4 'confused'; return }
        $null = $reminders.Add([pscustomobject]@{ When = $when; Msg = ($msg.Substring(0, 1).ToUpper() + $msg.Substring(1)) }); Save-Reminders
    } else {
        if ($sel -lt (Get-Date).Date) { Reply 'Ce jour est passé' 'Choisis un jour à venir' 4 'confused'; return }
        $null = $events.Add([pscustomobject]@{ Label = ($txt.Substring(0, 1).ToUpper() + $txt.Substring(1)); Date = $sel }); Save-Events
    }
    Cal-Render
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
    $x = [regex]::Replace($x, "^(calcule|calcul|combien (font|fait)|ça fait combien|ca fait combien|c'est combien)\s*:?\s*", '')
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
    $ex = Calc-Normalize $x
    if (-not (Calc-IsExpr $ex)) { return $false }
    $r = Calc-Run $ex
    if ($r[0]) { Calc-AddHist $x $r[1]; Reply $x ("= " + $r[1]) 20 'happy' } else { Reply 'Calcul impossible' $r[1] 6 'confused' }
    return $true
}
# ------------------------- Calculatrice -------------------------
$CalcWords = @('mod', 'sqrt', 'racine', 'abs', 'round', 'arrondi', 'floor', 'ceil', 'sin', 'cos', 'tan', 'ln', 'log', 'exp', 'pi', 'e')
$script:calcHist = New-Object System.Collections.Generic.List[object]
function Calc-Normalize([string]$x) {
    $ex = ' ' + $x.ToLower() + ' '
    $ex = $ex -replace '€|\$|\beuros?\b|\beur\b', ' '
    # espaces des milliers : « 24 000 000 » -> 24000000
    do { $old = $ex; $ex = [regex]::Replace($ex, '(\d)[   ](\d{3})(?!\d)', '$1$2') } while ($ex -ne $old)
    $ex = $ex -replace '(\d),(\d)', '$1.$2'
    $ex = $ex -replace 'multipli[ée]e? par|\bfois\b|×|·', '*' -replace '(?<=[\d)])\s*x\s*(?=[\d(])', '*'
    $ex = $ex -replace 'divis[ée]e? par|÷', '/' -replace '\bplus\b', '+' -replace '\bmoins\b|−|–', '-'
    $ex = $ex -replace '\bmodulo\b', ' mod ' -replace '\bpuissance\b|\bexposant\b', '^' -replace '\bau carr[ée]\b|²', '^2' -replace '\bau cube\b|³', '^3'
    $ex = $ex -replace '\bracine (carr[ée]e )?(de )?', 'sqrt ' -replace '√', ' sqrt ' -replace 'π', ' pi '
    $ex.Trim()
}
function Calc-IsExpr([string]$ex) {
    if ($ex -notmatch '\d|\bpi\b') { return $false }
    if ($ex -notmatch '^[\d\.\s\+\-\*/\^\(\)%!a-z]+$') { return $false }
    foreach ($wd in [regex]::Matches($ex, '[a-z]+')) { if ($CalcWords -notcontains $wd.Value -and $wd.Value -notmatch '^e\d') { return $false } }
    ($ex -match '[\+\*/\^%!(]|[a-z]' -or $ex -match '\d\s*-\s*[\d(]')
}
function Calc-Fmt([double]$v) {
    if ([double]::IsNaN($v) -or [double]::IsInfinity($v)) { return 'impossible' }
    $av = [math]::Abs($v)
    if ($av -ne 0 -and ($av -ge 1e15 -or $av -lt 1e-6)) { return $v.ToString('0.#########e0', $fr) }
    ([math]::Round($v, 10)).ToString('#,0.##########', $fr)
}
function Calc-Run([string]$ex) {
    # renvoie @(ok, texte du résultat, valeur)
    try { $v = [NyxCalc]::Eval($ex); return @($true, (Calc-Fmt $v), $v) }
    catch { $msg = if ($_.Exception.InnerException) { $_.Exception.InnerException.Message } else { $_.Exception.Message }; return @($false, $msg, $null) }
}
function Calc-AddHist([string]$expr, [string]$res) {
    $script:calcHist.Insert(0, @($expr, $res)); while ($script:calcHist.Count -gt 12) { $script:calcHist.RemoveAt($script:calcHist.Count - 1) }
    if ($script:calcWin) { Calc-RenderHist }
}

function Show-Calc([string]$start = '') {
    try {
        if ($script:calcWin) { $script:calcWin.Activate() | Out-Null; if ($start) { $script:calcBox.Text = $start; $script:calcBox.CaretIndex = $start.Length }; return }
        $w = [Windows.Markup.XamlReader]::Parse(($gamesXaml -replace 'Width="440"', 'Width="360"' -replace 'Title="Jeux de Nyx"', 'Title="Calculatrice de Nyx"')); $script:calcWin = $w
        $pb = Popup-Brushes; $card = $w.FindName('Card'); $card.Background = $pb.Bg; $card.BorderBrush = $pb.Rim
        $w.FontFamily = New-Object System.Windows.Media.FontFamily $T.Font
        foreach ($n in 'Title', 'Close', 'Icon') { $w.FindName($n).Foreground = $textBr }
        $w.FindName('Title').Text = 'Calculatrice'; $w.FindName('Icon').Text = [string][char]0xE8EF; $w.FindName('Tabs').Visibility = 'Collapsed'
        $w.FindName('Close').Add_MouseLeftButtonDown({ param($s9, $e9) $e9.Handled = $true; $script:calcWin.Close() })
        $w.FindName('Head').Add_MouseLeftButtonDown({ param($s9, $e9) if ($e9.Handled) { return }; try { $script:calcWin.DragMove() } catch {} })
        $sp = New-Object System.Windows.Controls.StackPanel; $null = $w.FindName('Body').Children.Add($sp)
        # écran : le calcul (modifiable au clavier) et le résultat en direct
        $scr = New-Object System.Windows.Controls.Border; $scr.CornerRadius = New-Object System.Windows.CornerRadius(14); $scr.Background = Br '#000000' 0.25; $scr.Padding = New-Object System.Windows.Thickness(12, 8, 12, 10)
        $scrSp = New-Object System.Windows.Controls.StackPanel; $scr.Child = $scrSp
        $box = New-Object System.Windows.Controls.TextBox; $box.FontSize = 20; $box.Background = $null; $box.BorderThickness = New-Object System.Windows.Thickness(0)
        $box.Foreground = $textBr; $box.CaretBrush = $textBr; $box.TextAlignment = 'Right'; $box.Text = $start; $script:calcBox = $box
        $res = New-TextBlockG '' 30 'Bold'; $res.TextAlignment = 'Right'; $res.TextWrapping = 'NoWrap'; $res.Cursor = 'Hand'; $res.ToolTip = 'Cliquer pour copier'; $script:calcRes = $res
        $res.Add_MouseLeftButtonUp({ $tx = $script:calcRes.Text -replace '^=\s*', ''; if ($tx) { try { [System.Windows.Clipboard]::SetText($tx); $script:calcRes.Text = "= $tx  (copié)" } catch {} } })
        $null = $scrSp.Children.Add($box); $null = $scrSp.Children.Add($res); $null = $sp.Children.Add($scr)
        $box.Add_TextChanged({ Calc-Preview })
        $box.Add_PreviewKeyDown({ param($s2, $e2) if ($e2.Key -eq 'Return') { $e2.Handled = $true; Calc-Equals } elseif ($e2.Key -eq 'Escape') { $script:calcWin.Close() } })
        # pavé
        $keys = @('C', '⌫', '(', ')', 'mod', '7', '8', '9', '÷', '√', '4', '5', '6', '×', '^', '1', '2', '3', '−', '%', '0', '.', '±', '+', '=')
        $grid = New-Object System.Windows.Controls.Primitives.UniformGrid; $grid.Columns = 5; $grid.Margin = New-Object System.Windows.Thickness(0, 12, 0, 0)
        foreach ($k in $keys) {
            $kb = New-Object System.Windows.Controls.Border; $kb.CornerRadius = New-Object System.Windows.CornerRadius(12); $kb.Height = 44; $kb.Margin = New-Object System.Windows.Thickness(3); $kb.Cursor = 'Hand'; $kb.Tag = $k
            $isOp = $k -in '÷', '×', '−', '+', '^', '%', 'mod', '√', '(', ')'
            $kb.Background = $(if ($k -eq '=') { Br $T.Accent 0.9 } elseif ($k -in 'C', '⌫') { Br '#FF4D6D' 0.22 } elseif ($isOp) { Br '#FFFFFF' 0.12 } else { Br '#FFFFFF' 0.06 })
            $kt = New-TextBlockG $k $(if ($k -eq 'mod') { 14 } else { 18 }) 'SemiBold'; $kt.HorizontalAlignment = 'Center'; $kt.VerticalAlignment = 'Center'; $kb.Child = $kt
            $kb.Add_MouseEnter({ param($s2, $e2) $s2.Opacity = 0.8 }); $kb.Add_MouseLeave({ param($s2, $e2) $s2.Opacity = 1 })
            $kb.Add_MouseLeftButtonUp({ param($s2, $e2) Calc-Key ([string]$s2.Tag) })
            $null = $grid.Children.Add($kb)
        }
        $null = $sp.Children.Add($grid)
        $hl = New-TextBlockG 'Historique' 12 'SemiBold' $subBr; $hl.Margin = New-Object System.Windows.Thickness(4, 12, 0, 4); $null = $sp.Children.Add($hl)
        $hist = New-Object System.Windows.Controls.StackPanel; $script:calcHistPanel = $hist
        $hsv = New-Object System.Windows.Controls.ScrollViewer; $hsv.MaxHeight = 150; $hsv.VerticalScrollBarVisibility = 'Auto'; $hsv.Content = $hist; $null = $sp.Children.Add($hsv)
        $tip = New-TextBlockG 'Clavier : tape ton calcul puis Entrée · mod = reste · ^ = puissance · 5! = factorielle · sin/cos en degrés' 11 'Normal' $subBr; $tip.Margin = New-Object System.Windows.Thickness(4, 8, 0, 0); $null = $sp.Children.Add($tip)
        $w.Add_Closed({ $script:calcWin = $null })
        Calc-RenderHist; Calc-Preview
        Pop-In $w; $w.Show(); $w.Activate() | Out-Null; $box.Focus() | Out-Null; $box.CaretIndex = $box.Text.Length
    } catch { Log "Calculatrice : $_ $($_.ScriptStackTrace)" }
}
function Calc-Preview {
    $tx = $script:calcBox.Text
    if (-not $tx.Trim()) { $script:calcRes.Text = ''; return }
    $r = Calc-Run (Calc-Normalize $tx)
    $script:calcRes.Text = $(if ($r[0]) { "= $($r[1])" } else { '' })
    $script:calcRes.Foreground = $textBr
}
function Calc-Equals {
    $tx = $script:calcBox.Text; if (-not $tx.Trim()) { return }
    $r = Calc-Run (Calc-Normalize $tx)
    if ($r[0]) {
        Calc-AddHist $tx $r[1]
        $raw = ([double]$r[2]).ToString('R', [Globalization.CultureInfo]::InvariantCulture)
        if ($raw -match 'E') { $raw = ([double]$r[2]).ToString('0.###############', [Globalization.CultureInfo]::InvariantCulture) }
        $script:calcBox.Text = $raw; $script:calcBox.CaretIndex = $raw.Length; $script:calcRes.Text = "= $($r[1])"
    } else { $script:calcRes.Text = $r[1]; $script:calcRes.Foreground = Br '#FF6B6B' }
}
function Calc-Key([string]$k) {
    $box = $script:calcBox
    switch ($k) {
        'C' { $box.Text = '' }
        '⌫' { if ($box.Text.Length) { $box.Text = $box.Text.Substring(0, $box.Text.Length - 1) } }
        '=' { Calc-Equals }
        '±' { $box.Text = $(if ($box.Text -match '^-\((.*)\)$') { $Matches[1] } elseif ($box.Text) { "-($($box.Text))" } else { '-' }) }
        '√' { $box.Text += 'sqrt(' }
        'mod' { $box.Text += ' mod ' }
        '÷' { $box.Text += '/' } '×' { $box.Text += '*' } '−' { $box.Text += '-' }
        default { $box.Text += $k }
    }
    $box.CaretIndex = $box.Text.Length; $box.Focus() | Out-Null
}
function Calc-RenderHist {
    $hp = $script:calcHistPanel; if (-not $hp) { return }; $hp.Children.Clear()
    if ($script:calcHist.Count -eq 0) { $null = $hp.Children.Add((New-TextBlockG 'Tes calculs apparaîtront ici' 12 'Normal' $subBr)); return }
    foreach ($h in $script:calcHist) {
        $row = New-Object System.Windows.Controls.Border; $row.CornerRadius = New-Object System.Windows.CornerRadius(8); $row.Padding = New-Object System.Windows.Thickness(8, 4, 8, 4); $row.Cursor = 'Hand'; $row.Tag = $h[0]
        $row.Background = Br '#FFFFFF' 0.001
        $rt = New-TextBlockG "$($h[0])  =  $($h[1])" 13 'Normal'; $rt.TextWrapping = 'NoWrap'; $rt.TextTrimming = 'CharacterEllipsis'; $row.Child = $rt
        $row.Add_MouseEnter({ param($s2, $e2) $s2.Background = Br '#FFFFFF' 0.08 }); $row.Add_MouseLeave({ param($s2, $e2) $s2.Background = Br '#FFFFFF' 0.001 })
        $row.Add_MouseLeftButtonUp({ param($s2, $e2) $script:calcBox.Text = [string]$s2.Tag; $script:calcBox.CaretIndex = $script:calcBox.Text.Length; $script:calcBox.Focus() | Out-Null })
        $null = $hp.Children.Add($row)
    }
}

$ConvCats = [ordered]@{ L = 'Longueur'; M = 'Masse'; V = 'Volume'; A = 'Surface'; T = 'Température'; S = 'Vitesse'; Ti = 'Durée'; D = 'Données'; DS = 'Débit internet'
    E = 'Énergie'; P = 'Pression'; W = 'Puissance'; Ang = 'Angle'; F = 'Consommation'; C = 'Monnaie' }
# catégorie, facteur vers l'unité de base, symbole, nom, autres façons de l'écrire
$UnitDefs = @(
    @('L', 1000, 'km', 'kilomètre', 'kilometre', 'kilomètres', 'kilometres', 'kms'), @('L', 1, 'm', 'mètre', 'metre', 'mètres', 'metres'), @('L', 0.1, 'dm', 'décimètre', 'décimètres'),
    @('L', 0.01, 'cm', 'centimètre', 'centimetre', 'centimètres', 'centimetres'), @('L', 0.001, 'mm', 'millimètre', 'millimetre', 'millimètres', 'millimetres'),
    @('L', 1e-6, 'µm', 'micromètre', 'um', 'micron', 'microns', 'micromètres'), @('L', 1e-9, 'nm', 'nanomètre', 'nanomètres'),
    @('L', 1609.344, 'mi', 'mile', 'miles'), @('L', 0.9144, 'yd', 'yard', 'yards'), @('L', 0.3048, 'ft', 'pied', 'pieds', 'feet', 'foot', "'"),
    @('L', 0.0254, 'in', 'pouce', 'pouces', 'inch', 'inches', 'po', '"'), @('L', 1852, 'mille marin', 'milles marins', 'nmi', 'mille nautique', 'milles nautiques'),
    @('L', 9.4607304725808e15, 'al', 'année-lumière', 'années-lumière', 'annee lumiere', 'années lumière'), @('L', 1.495978707e11, 'ua', 'unité astronomique', 'unités astronomiques'),
    @('M', 1e6, 't', 'tonne', 'tonnes'), @('M', 1000, 'kg', 'kilogramme', 'kilo', 'kilos', 'kilogrammes'), @('M', 1, 'g', 'gramme', 'grammes', 'gr'), @('M', 0.001, 'mg', 'milligramme', 'milligrammes'),
    @('M', 1e-6, 'µg', 'microgramme', 'microgrammes', 'ug'), @('M', 453.59237, 'lb', 'livre', 'livres', 'pound', 'pounds', 'lbs'), @('M', 28.349523125, 'oz', 'once', 'onces', 'ounce', 'ounces'),
    @('M', 6350.29318, 'st', 'stone', 'stones'), @('M', 0.2, 'ct', 'carat', 'carats'), @('M', 100000, 'q', 'quintal', 'quintaux'),
    @('V', 1e6, 'm³', 'mètre cube', 'm3', 'mètres cubes', 'metre cube'), @('V', 1000, 'l', 'litre', 'litres', 'L'), @('V', 100, 'dl', 'décilitre', 'décilitres'), @('V', 10, 'cl', 'centilitre', 'centilitres'),
    @('V', 1, 'ml', 'millilitre', 'millilitres', 'cm³', 'cm3', 'cc'), @('V', 3785.411784, 'gal', 'gallon', 'gallons', 'gallon us', 'gallons us'), @('V', 4546.09, 'gal UK', 'gallon impérial', 'gallon uk', 'gallons uk'),
    @('V', 473.176473, 'pinte', 'pintes', 'pint', 'pints', 'pinte us'), @('V', 568.26125, 'pinte UK', 'pinte uk', 'pint uk', 'pintes uk'), @('V', 946.352946, 'qt', 'quart', 'quarts'),
    @('V', 29.5735295625, 'fl oz', 'once liquide', 'onces liquides', 'floz'), @('V', 240, 'tasse', 'tasses', 'cup', 'cups'),
    @('V', 15, 'c. à soupe', 'cuillère à soupe', 'cuillères à soupe', 'cas', 'c à soupe', 'tbsp', 'cs'), @('V', 5, 'c. à café', 'cuillère à café', 'cuillères à café', 'cac', 'c à café', 'tsp'),
    @('V', 158987.294928, 'baril', 'barils', 'bbl'),
    @('A', 1e6, 'km²', 'kilomètre carré', 'km2', 'kilomètres carrés'), @('A', 1e4, 'ha', 'hectare', 'hectares'), @('A', 100, 'a', 'are', 'ares'), @('A', 1, 'm²', 'mètre carré', 'm2', 'mètres carrés', 'metre carre'),
    @('A', 1e-4, 'cm²', 'centimètre carré', 'cm2', 'centimètres carrés'), @('A', 1e-6, 'mm²', 'millimètre carré', 'mm2'), @('A', 2589988.110336, 'mi²', 'mile carré', 'mi2', 'miles carrés'),
    @('A', 4046.8564224, 'acre', 'acres'), @('A', 0.09290304, 'ft²', 'pied carré', 'ft2', 'pieds carrés', 'sq ft'), @('A', 0.00064516, 'in²', 'pouce carré', 'in2', 'pouces carrés'),
    @('T', 0, '°C', 'degré Celsius', '°c', 'c', 'celsius', 'degré', 'degrés', 'degre', 'degres'), @('T', 1, '°F', 'degré Fahrenheit', '°f', 'f', 'fahrenheit'), @('T', 2, 'K', 'kelvin', 'k', 'kelvins'),
    @('S', 1, 'km/h', 'kilomètre par heure', 'kmh', 'km h', 'kph', 'km par heure'), @('S', 3.6, 'm/s', 'mètre par seconde', 'mps', 'm par seconde'), @('S', 1.609344, 'mph', 'mile par heure', 'miles par heure'),
    @('S', 1.852, 'nœud', 'nœuds', 'noeud', 'noeuds', 'knot', 'knots', 'kt', 'kn'), @('S', 1.09728, 'ft/s', 'pied par seconde', 'fps'), @('S', 1234.8, 'mach'),
    @('Ti', 0.001, 'ms', 'milliseconde', 'millisecondes'), @('Ti', 1, 's', 'seconde', 'sec', 'secondes'), @('Ti', 60, 'min', 'minute', 'minutes', 'mn'), @('Ti', 3600, 'h', 'heure', 'heures', 'hr', 'hrs'),
    @('Ti', 86400, 'jour', 'jours', 'j'), @('Ti', 604800, 'semaine', 'semaines', 'sem'), @('Ti', 2629746, 'mois'), @('Ti', 31556952, 'an', 'ans', 'année', 'années', 'annee', 'annees', 'yr'),
    @('D', 0.125, 'bit', 'bits'), @('D', 125, 'kbit', 'kilobit', 'kilobits', 'kbits', 'Kb'), @('D', 125000, 'Mbit', 'mégabit', 'mbit', 'mbits', 'megabit', 'megabits', 'Mb'),
    @('D', 1.25e8, 'Gbit', 'gigabit', 'gbit', 'gbits', 'gigabits', 'Gb'), @('D', 1, 'o', 'octet', 'octets', 'byte', 'bytes', 'B'), @('D', 1000, 'Ko', 'kilooctet', 'ko', 'kilooctets', 'KB', 'kB', 'kb'),
    @('D', 1e6, 'Mo', 'mégaoctet', 'mo', 'mégaoctets', 'megaoctet', 'megaoctets', 'MB', 'mb'), @('D', 1e9, 'Go', 'gigaoctet', 'go', 'gigaoctets', 'GB', 'gb'),
    @('D', 1e12, 'To', 'téraoctet', 'to', 'téraoctets', 'teraoctet', 'TB', 'tb'), @('D', 1024, 'Kio', 'kibioctet', 'kio', 'KiB'), @('D', 1048576, 'Mio', 'mébioctet', 'mio', 'MiB'),
    @('D', 1073741824, 'Gio', 'gibioctet', 'gio', 'GiB'), @('D', 1099511627776, 'Tio', 'tébioctet', 'tio', 'TiB'),
    @('DS', 125000, 'Mbit/s', 'mégabit par seconde', 'mbps', 'mbit/s', 'Mb/s', 'mbits/s'), @('DS', 1.25e8, 'Gbit/s', 'gigabit par seconde', 'gbps', 'gbit/s', 'Gb/s'),
    @('DS', 125, 'kbit/s', 'kilobit par seconde', 'kbps', 'kb/s'), @('DS', 1000, 'Ko/s', 'kilooctet par seconde', 'ko/s', 'KB/s'), @('DS', 1e6, 'Mo/s', 'mégaoctet par seconde', 'mo/s', 'MB/s', 'mb/s'),
    @('DS', 1e9, 'Go/s', 'gigaoctet par seconde', 'go/s', 'GB/s'),
    @('E', 1, 'J', 'joule', 'joules'), @('E', 1000, 'kJ', 'kilojoule', 'kj', 'kilojoules'), @('E', 4.184, 'cal', 'calorie', 'calories'), @('E', 4184, 'kcal', 'kilocalorie', 'kilocalories', 'Cal'),
    @('E', 3600, 'Wh', 'wattheure', 'wh', 'watt-heure', 'wattheures'), @('E', 3.6e6, 'kWh', 'kilowattheure', 'kwh', 'kilowatt-heure', 'kilowattheures'), @('E', 1055.05585, 'BTU', 'btu'),
    @('E', 1.602176634e-19, 'eV', 'électronvolt', 'ev', 'électronvolts'),
    @('P', 1, 'Pa', 'pascal', 'pa', 'pascals'), @('P', 100, 'hPa', 'hectopascal', 'hpa', 'hectopascals', 'mbar', 'millibar', 'millibars'), @('P', 1000, 'kPa', 'kilopascal', 'kpa'),
    @('P', 1e5, 'bar', 'bars'), @('P', 101325, 'atm', 'atmosphère', 'atmosphères'), @('P', 6894.757293168, 'psi'), @('P', 133.322387415, 'mmHg', 'millimètre de mercure', 'mmhg', 'torr'),
    @('W', 1, 'W', 'watt', 'w', 'watts'), @('W', 1000, 'kW', 'kilowatt', 'kw', 'kilowatts'), @('W', 1e6, 'MW', 'mégawatt', 'mw', 'mégawatts'),
    @('W', 735.49875, 'ch', 'cheval-vapeur', 'cv', 'chevaux', 'cheval', 'chevaux-vapeur'), @('W', 745.699872, 'hp', 'horsepower'),
    @('Ang', 1, 'deg', 'degré d''angle', 'degrés d''angle', 'degre d''angle'), @('Ang', 57.29577951308232, 'rad', 'radian', 'radians'), @('Ang', 0.9, 'grad', 'grade', 'grades', 'gon'),
    @('Ang', 360, 'tour', 'tours', 'rotation', 'rotations'), @('Ang', (1 / 60), 'arcmin', 'minute d''arc', 'minutes d''arc'), @('Ang', (1 / 3600), 'arcsec', 'seconde d''arc', 'secondes d''arc'),
    @('F', 0, 'L/100 km', 'litres aux 100 km', 'l/100km', 'l/100 km', 'l/100', 'litres aux 100', 'l aux 100'), @('F', 1, 'km/L', 'kilomètres par litre', 'km/l', 'kml'),
    @('F', 2, 'mpg', 'miles par gallon', 'mpg us'), @('F', 3, 'mpg UK', 'miles par gallon impérial', 'mpg uk')
)
$UnitExact = @{}; $UnitMap = @{}; $UnitsByCat = @{}
foreach ($ud in $UnitDefs) {
    $info = @($ud[0], [double]$ud[1], $ud[2], $ud[3])
    if (-not $UnitsByCat.ContainsKey($ud[0])) { $UnitsByCat[$ud[0]] = New-Object System.Collections.Generic.List[object] }
    $UnitsByCat[$ud[0]].Add($info)
    for ($i = 2; $i -lt $ud.Count; $i++) {
        $al = [string]$ud[$i]; $UnitExact[$al] = $info
        $lo = $al.ToLower(); if (-not $UnitMap.ContainsKey($lo)) { $UnitMap[$lo] = $info }
    }
}
# monnaies : nom -> code (les taux viennent de la Banque centrale européenne)
$CurNames = @{ 'euro' = 'EUR'; 'euros' = 'EUR'; '€' = 'EUR'; 'dollar' = 'USD'; 'dollars' = 'USD'; '$' = 'USD'; 'dollar américain' = 'USD'; 'dollars américains' = 'USD'; 'us$' = 'USD'
    'livre sterling' = 'GBP'; 'livres sterling' = 'GBP'; '£' = 'GBP'; 'yen' = 'JPY'; 'yens' = 'JPY'; '¥' = 'JPY'; 'franc suisse' = 'CHF'; 'francs suisses' = 'CHF'
    'dollar canadien' = 'CAD'; 'dollars canadiens' = 'CAD'; 'dollar australien' = 'AUD'; 'dollars australiens' = 'AUD'; 'yuan' = 'CNY'; 'yuans' = 'CNY'; 'renminbi' = 'CNY'
    'roupie' = 'INR'; 'roupies' = 'INR'; 'won' = 'KRW'; 'wons' = 'KRW'; 'real' = 'BRL'; 'reais' = 'BRL'; 'réal' = 'BRL'; 'peso mexicain' = 'MXN'; 'pesos mexicains' = 'MXN'
    'couronne suédoise' = 'SEK'; 'couronnes suédoises' = 'SEK'; 'couronne norvégienne' = 'NOK'; 'couronnes norvégiennes' = 'NOK'; 'couronne danoise' = 'DKK'; 'couronnes danoises' = 'DKK'
    'zloty' = 'PLN'; 'zlotys' = 'PLN'; 'livre turque' = 'TRY'; 'livres turques' = 'TRY'; 'rand' = 'ZAR'; 'rands' = 'ZAR'; 'forint' = 'HUF'; 'forints' = 'HUF' }
$CurLabels = @{ EUR = 'euro'; USD = 'dollar américain'; GBP = 'livre sterling'; JPY = 'yen'; CHF = 'franc suisse'; CAD = 'dollar canadien'; AUD = 'dollar australien'; CNY = 'yuan'
    INR = 'roupie indienne'; KRW = 'won'; BRL = 'réal'; MXN = 'peso mexicain'; SEK = 'couronne suédoise'; NOK = 'couronne norvégienne'; DKK = 'couronne danoise'; PLN = 'zloty'; TRY = 'livre turque'; ZAR = 'rand'; HUF = 'forint' }
$CurSymbols = @{ EUR = '€'; USD = '$'; GBP = '£'; JPY = '¥' }

function Find-Unit([string]$s) {
    $s = ($s.Trim() -replace '\s+', ' ' -replace '^(de |d''|des |du |en |les |la |le )', '' -replace '\.$', '').Trim()
    if (-not $s) { return $null }
    if ($UnitExact.ContainsKey($s)) { return $UnitExact[$s] }
    $lo = $s.ToLower()
    if ($CurNames.ContainsKey($lo)) { $cd = $CurNames[$lo]; return @('C', $cd, $cd, $cd) }
    if ($lo -match '^[a-z]{3}$' -and $script:fx -and $script:fx.rates.ContainsKey($lo.ToUpper())) { $cd = $lo.ToUpper(); return @('C', $cd, $cd, $cd) }
    if ($lo -match '^(eur|usd|gbp|jpy|chf|cad|aud|cny|inr|krw|brl|mxn|sek|nok|dkk|pln|try|zar|huf)$') { $cd = $lo.ToUpper(); return @('C', $cd, $cd, $cd) }
    if ($UnitMap.ContainsKey($lo)) { return $UnitMap[$lo] }
    if ($lo.EndsWith('s') -and $UnitMap.ContainsKey($lo.TrimEnd('s'))) { return $UnitMap[$lo.TrimEnd('s')] }
    $null
}
function Round-Sig([double]$v, [int]$n = 6) {
    if ($v -eq 0 -or [double]::IsNaN($v) -or [double]::IsInfinity($v)) { return $v }
    $dg = [math]::Ceiling([math]::Log10([math]::Abs($v))); $pl = $n - [int]$dg
    if ($pl -lt 0) { $sc = [math]::Pow(10, -$pl); return [math]::Round($v / $sc) * $sc }
    [math]::Round($v, [math]::Min(15, $pl))
}
function Fmt-Conv([double]$v) { Calc-Fmt (Round-Sig $v 6) }
function Unit-Name($u) { if ($u[0] -eq 'C' -and $CurSymbols.ContainsKey($u[2])) { $CurSymbols[$u[2]] } else { $u[2] } }
function Convert-Value([double]$v, $a, $b) {
    switch ($a[0]) {
        'T' {
            $kv = switch ([int]$a[1]) { 0 { $v + 273.15 } 1 { ($v - 32) * 5 / 9 + 273.15 } default { $v } }
            return $(switch ([int]$b[1]) { 0 { $kv - 273.15 } 1 { ($kv - 273.15) * 9 / 5 + 32 } default { $kv } })
        }
        'F' {
            # tout passe par km/L (attention : L/100 km est l'inverse)
            if ($v -eq 0) { throw 'Valeur nulle impossible ici' }
            $kml = switch ([int]$a[1]) { 0 { 100 / $v } 1 { $v } 2 { $v * 0.425143707 } default { $v * 0.354006189 } }
            return $(switch ([int]$b[1]) { 0 { 100 / $kml } 1 { $kml } 2 { $kml / 0.425143707 } default { $kml / 0.354006189 } })
        }
        'C' {
            $ra = $script:fx.rates[[string]$a[2]]; $rb = $script:fx.rates[[string]$b[2]]
            if (-not $ra -or -not $rb) { throw "Taux inconnu pour $(if (-not $ra) { $a[2] } else { $b[2] })" }
            return $v / $ra * $rb
        }
        default { return $v * [double]$a[1] / [double]$b[1] }
    }
}
function Conv-Number([string]$txt) {
    # « 6 000 », « 1,5 », « 1/2 », « 3*4 » : on passe par la calculatrice
    $txt = $txt.Trim(); if (-not $txt) { return $null }
    $d = 0.0
    if ([double]::TryParse(($txt -replace ',', '.'), [Globalization.NumberStyles]::Float, $inv, [ref]$d)) { return $d }
    $r = Calc-Run (Calc-Normalize $txt); if ($r[0]) { return [double]$r[2] }
    $null
}
$DefaultTargets = @{ km = 'mi'; mi = 'km'; m = 'ft'; ft = 'm'; cm = 'in'; in = 'cm'; kg = 'lb'; lb = 'kg'; g = 'oz'; oz = 'g'; l = 'gal'; gal = 'l'; '°C' = '°F'; '°F' = '°C'; K = '°C'
    'km/h' = 'mph'; mph = 'km/h'; 'L/100 km' = 'mpg'; mpg = 'L/100 km'; ha = 'acre'; acre = 'ha'; 'm²' = 'ft²'; 'ft²' = 'm²'; kWh = 'J'; ch = 'kW'; kW = 'ch'; tasse = 'ml'; EUR = 'USD'; USD = 'EUR'; GBP = 'EUR' }

function Try-Convert([string]$raw) {
    $q = $raw.Trim().TrimEnd('?', ' ', '.', '!')
    $explicit = $q -match '^(convertis?|convertir|conversion)\b'
    $q = [regex]::Replace($q, '^(?:convertis?|convertir|conversion|calcule)\s*:?\s*', '', 'IgnoreCase')
    # « combien de cm dans 3 m », « combien de miles font 10 km »
    $m = [regex]::Match($q, "^combien (?:de |d'|d’)?(.+?)\s+(?:dans|font|fait|pour|y a-t-il dans|il y a dans)\s+(.+)$", 'IgnoreCase')
    if ($m.Success) { $q = "$($m.Groups[2].Value) en $($m.Groups[1].Value)" }
    $q = [regex]::Replace($q, "\s*(?:c'est|ça fait|ca fait|ça donne|ca donne|font|fait)\s+combien\s*", ' ', 'IgnoreCase') -replace '\s+', ' '
    # composés : 5 pieds 10 / 5'10" -> pouces ; 1h30 -> minutes
    $q = [regex]::Replace($q, "(\d+)\s*(?:pieds?|ft|')\s*(\d+(?:[.,]\d+)?)\s*(?:pouces?|in|po|"")?(?=\s|$)", [System.Text.RegularExpressions.MatchEvaluator] { param($mm) "$([double]$mm.Groups[1].Value * 12 + [double]($mm.Groups[2].Value -replace ',', '.')) pouces" })
    $q = [regex]::Replace($q, '(\d+)\s*h\s*(\d{1,2})(?![\d/])', [System.Text.RegularExpressions.MatchEvaluator] { param($mm) "$([int]$mm.Groups[1].Value * 60 + [int]$mm.Groups[2].Value) min" })
    $m = [regex]::Match($q, '^(?<num>[-+]?[\d(][\d\s.,/*()+\-^]*?)\s*(?<from>[^\d\s(].*?)\s+(?:en|in|to|vers|=|->|→|en des|en de)\s+(?<to>.+)$', 'IgnoreCase')
    $numTxt = $null; $fromTxt = $null; $toTxt = $null
    if ($m.Success) { $numTxt = $m.Groups['num'].Value; $fromTxt = $m.Groups['from'].Value; $toTxt = $m.Groups['to'].Value }
    elseif ($explicit) {
        $m = [regex]::Match($q, '^(?<num>[-+]?[\d(][\d\s.,/*()+\-^]*?)\s*(?<from>[^\d\s(].*)$')
        if (-not $m.Success) { return $false }
        $numTxt = $m.Groups['num'].Value; $fromTxt = $m.Groups['from'].Value
    } else { return $false }
    $a = Find-Unit $fromTxt; if (-not $a) { return $false }
    if ($toTxt) { $b = Find-Unit $toTxt } else { $tg = $DefaultTargets[[string]$a[2]]; $b = if ($tg) { Find-Unit $tg } else { $null } }
    if (-not $b) { if ($explicit) { Reply 'Je ne connais pas cette unité' "Dis « convertisseur » pour voir toutes les unités" 6 'confused'; return $true }; return $false }
    if ($a[0] -ne $b[0]) {
        if (-not $explicit -and $a[0] -eq 'Ti') { return $false }   # « 5 min en … » peut être autre chose qu'une conversion
        Reply 'Conversion impossible' "On ne peut pas passer de « $($ConvCats[$a[0]]) » à « $($ConvCats[$b[0]]) »" 6 'confused'; return $true }
    $v = Conv-Number $numTxt; if ($null -eq $v) { return $false }
    if ($a[0] -eq 'C' -and -not (Fx-Ready)) { Fx-Fetch $raw; return $true }
    try { $r = Convert-Value $v $a $b } catch { Reply 'Conversion impossible' "$($_.Exception.Message)" 6 'confused'; return $true }
    $left = "$(Fmt-Conv $v) $(Unit-Name $a)"; $right = "$(Fmt-Conv $r) $(Unit-Name $b)"
    $note = if ($a[0] -eq 'C') { "  (taux du $($script:fx.date))" } else { '' }
    Calc-AddHist $left $right
    Reply $left ("= $right$note") 20 'happy'
    return $true
}

# ---- Taux de change (Banque centrale européenne, public et gratuit ; rien n'est envoyé) ----
$fxFile = Join-Path $dataDir 'taux.json'
$script:fx = $null; $script:fxPending = $null; $script:fxTask = $null; $script:fxFailed = $false
try {
    if (Test-Path $fxFile) {
        $fj = Get-Content $fxFile -Raw -Encoding UTF8 | ConvertFrom-Json; $rt = @{}
        foreach ($pp in $fj.rates.PSObject.Properties) { $rt[$pp.Name] = [double]$pp.Value }
        $script:fx = @{ date = [string]$fj.date; fetched = [datetime]::Parse([string]$fj.fetched, $inv, [Globalization.DateTimeStyles]::RoundtripKind).ToLocalTime(); rates = $rt }
    }
} catch { Log "Taux de change (fichier) : $_" }
function Fx-Ready {
    if (-not $script:fx -or $script:fx.rates.Count -lt 2) { return $false }
    if ($script:fxFailed -or $T.FxOnline -eq '0') { return $true }
    ((Get-Date) - $script:fx.fetched).TotalHours -lt 12
}
function Fx-Fetch([string]$pend) {
    if ($T.FxOnline -eq '0') {
        if ($script:fx) { if ($pend) { $null = Try-Convert $pend } } else { Reply 'Monnaies désactivées' 'Active « Taux de change » dans Personnaliser…' 6 'confused' }
        return
    }
    if ($pend) { $script:fxPending = $pend }
    if ($script:fxTask) { return }
    try { [Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12 } catch { }
    $script:fxTask = $script:http.GetStringAsync('https://www.ecb.europa.eu/stats/eurofxref/eurofxref-daily.xml')
    if ($pend) { Reply 'Taux de change' 'Je récupère les taux du jour…' 4 'think' }
    $script:fxTimer.Start()
}
$script:fxTimer = New-Object System.Windows.Threading.DispatcherTimer; $script:fxTimer.Interval = [TimeSpan]::FromMilliseconds(400)
$script:fxTimer.Add_Tick({
    try {
        $tk = $script:fxTask; if (-not $tk -or -not $tk.IsCompleted) { return }
        $script:fxTimer.Stop(); $script:fxTask = $null
        if ($tk.IsFaulted -or $tk.IsCanceled) {
            Log "Taux de change : téléchargement impossible"; $script:fxFailed = $true
            if ($script:fx) { if ($script:fxPending) { $pd = $script:fxPending; $script:fxPending = $null; $null = Try-Convert $pd } }
            else { $script:fxPending = $null; Reply 'Taux de change' 'Impossible de les récupérer (pas d''internet ?)' 5 'confused' }
            return
        }
        [xml]$doc = $tk.Result; $rt = @{ EUR = 1.0 }; $dt = ''
        foreach ($node in $doc.GetElementsByTagName('Cube')) {
            if ($node.HasAttribute('time')) { $dt = $node.GetAttribute('time') }
            if ($node.HasAttribute('currency')) { $rt[$node.GetAttribute('currency')] = [double]::Parse($node.GetAttribute('rate'), $inv) }
        }
        $shown = $dt; try { $shown = ([datetime]::ParseExact($dt, 'yyyy-MM-dd', $inv)).ToString('dd/MM') } catch { }
        $script:fx = @{ date = $shown; fetched = Get-Date; rates = $rt }; $script:fxFailed = $false
        [System.IO.File]::WriteAllText($fxFile, (ConvertTo-Json -InputObject @{ date = $shown; fetched = (Get-Date).ToString('o'); rates = $rt } -Depth 3), $utf8)
        if ($script:fxPending) { $pd = $script:fxPending; $script:fxPending = $null; $null = Try-Convert $pd }
        if ($script:convWin) { Conv-Update $true }
    } catch { Log "Taux de change : $_"; $script:fxTask = $null; $script:fxTimer.Stop() }
})

# ---- Fenêtre « Convertisseur » ----
$script:convCat = 'L'
function Conv-Units([string]$cat) {
    # liste des unités d'une catégorie : @(info, texte affiché)
    $out = New-Object System.Collections.Generic.List[object]
    if ($cat -eq 'C') {
        if (-not $script:fx) { return , $out }
        $codes = @('EUR', 'USD', 'GBP', 'CHF', 'JPY', 'CAD') + @($script:fx.rates.Keys | Sort-Object) | Select-Object -Unique
        foreach ($cd in $codes) { if ($script:fx.rates.ContainsKey($cd)) { $out.Add(@(@('C', $cd, $cd, $cd), "$cd — $(if ($CurLabels.ContainsKey($cd)) { $CurLabels[$cd] } else { $cd })")) } }
        return , $out
    }
    foreach ($u in $UnitsByCat[$cat]) { $out.Add(@($u, "$($u[2]) — $($u[3])")) }
    , $out
}
function Show-Convert {
    try {
        if ($script:convWin) { $script:convWin.Activate() | Out-Null; return }
        $w = [Windows.Markup.XamlReader]::Parse(($gamesXaml -replace 'Width="440"', 'Width="400"' -replace 'Title="Jeux de Nyx"', 'Title="Convertisseur de Nyx"')); $script:convWin = $w
        $pb = Popup-Brushes; $card = $w.FindName('Card'); $card.Background = $pb.Bg; $card.BorderBrush = $pb.Rim
        $w.FontFamily = New-Object System.Windows.Media.FontFamily $T.Font
        foreach ($n in 'Title', 'Close', 'Icon') { $w.FindName($n).Foreground = $textBr }
        $w.FindName('Title').Text = 'Convertisseur'; $w.FindName('Icon').Text = [string][char]0xE8AB; $w.FindName('Tabs').Visibility = 'Collapsed'
        $w.FindName('Close').Add_MouseLeftButtonDown({ param($s9, $e9) $e9.Handled = $true; $script:convWin.Close() })
        $w.FindName('Head').Add_MouseLeftButtonDown({ param($s9, $e9) if ($e9.Handled) { return }; try { $script:convWin.DragMove() } catch {} })
        $w.Add_PreviewKeyDown({ param($s2, $e2) if ($e2.Key -eq 'Escape') { $s2.Close() } })
        $w.Add_Closed({ $script:convWin = $null })
        $sp = New-Object System.Windows.Controls.StackPanel; $null = $w.FindName('Body').Children.Add($sp)
        # catégories en pastilles
        $cats = New-Object System.Windows.Controls.WrapPanel; $cats.Margin = New-Object System.Windows.Thickness(0, 0, 0, 10); $script:convCats = $cats
        foreach ($ck in $ConvCats.Keys) {
            $c = New-Chip $ConvCats[$ck] { param($s2, $e2) $script:convCat = [string]$s2.Tag; Conv-Update $true }; $c.Tag = $ck
            $null = $cats.Children.Add($c)
        }
        $null = $sp.Children.Add($cats)
        $mkCombo = {
            $cb = New-Object System.Windows.Controls.ComboBox; $cb.Height = 32; $cb.FontSize = 13; $cb.VerticalContentAlignment = 'Center'; $cb.MaxDropDownHeight = 320
            $cs = Get-ComboStyle; if ($cs) { $cb.Style = $cs }
            $cb.Add_SelectionChanged({ if (-not $script:convBusy) { Conv-Update $false } }); $cb }
        # valeur + unité de départ
        $row1 = New-Object System.Windows.Controls.DockPanel
        $val = New-Object System.Windows.Controls.TextBox; $val.Width = 120; $val.Height = 32; $val.FontSize = 16; $val.Text = '1'; $val.VerticalContentAlignment = 'Center'; $val.Padding = New-Object System.Windows.Thickness(8, 0, 8, 0)
        $val.BorderThickness = New-Object System.Windows.Thickness(0); $val.Background = Br '#FFFFFF' 0.10; $val.Foreground = $textBr; $val.CaretBrush = $textBr; $val.Margin = New-Object System.Windows.Thickness(0, 0, 8, 0)
        $val.Add_TextChanged({ Conv-Update $false }); $script:convVal = $val
        $null = $row1.Children.Add($val); $fromCb = & $mkCombo; $null = $row1.Children.Add($fromCb); $script:convFrom = $fromCb
        $null = $sp.Children.Add($row1)
        # bouton inverser
        $sw = New-Chip "$([char]0x21C5)  inverser" { $fi = $script:convFrom.SelectedIndex; $script:convBusy = $true; $script:convFrom.SelectedIndex = $script:convTo.SelectedIndex; $script:convTo.SelectedIndex = $fi; $script:convBusy = $false; Conv-Update $false }
        $sw.HorizontalAlignment = 'Center'; $sw.Margin = New-Object System.Windows.Thickness(0, 6, 0, 6); $null = $sp.Children.Add($sw)
        $toCb = & $mkCombo; $script:convTo = $toCb; $null = $sp.Children.Add($toCb)
        # résultat
        $res = New-TextBlockG '' 28 'Bold'; $res.TextAlignment = 'Center'; $res.Margin = New-Object System.Windows.Thickness(0, 14, 0, 2); $res.Cursor = 'Hand'; $res.ToolTip = 'Cliquer pour copier'; $script:convRes = $res
        $res.Add_MouseLeftButtonUp({ $tx = $script:convRes.Tag; if ($tx) { try { [System.Windows.Clipboard]::SetText([string]$tx); $script:convNote.Text = 'Copié !' } catch {} } })
        $null = $sp.Children.Add($res)
        $note = New-TextBlockG '' 11 'Normal' $subBr; $note.TextAlignment = 'Center'; $script:convNote = $note; $null = $sp.Children.Add($note)
        $hl = New-TextBlockG 'Dans toutes les unités' 12 'SemiBold' $subBr; $hl.Margin = New-Object System.Windows.Thickness(4, 12, 0, 4); $null = $sp.Children.Add($hl)
        $all = New-Object System.Windows.Controls.StackPanel; $script:convAll = $all
        $asv = New-Object System.Windows.Controls.ScrollViewer; $asv.MaxHeight = 210; $asv.VerticalScrollBarVisibility = 'Auto'; $asv.Content = $all; $null = $sp.Children.Add($asv)
        $tip = New-TextBlockG 'Astuce : tu peux aussi écrire « 5 miles en km », « combien de cm dans 3 m » ou « 20 € en dollars » dans la capsule.' 11 'Normal' $subBr; $tip.Margin = New-Object System.Windows.Thickness(4, 8, 0, 0); $null = $sp.Children.Add($tip)
        Conv-Update $true
        Pop-In $w; $w.Show(); $w.Activate() | Out-Null; $val.Focus() | Out-Null; $val.SelectAll()
    } catch { Log "Convertisseur : $_ $($_.ScriptStackTrace)" }
}
function Conv-Update([bool]$refill) {
    if (-not $script:convWin) { return }
    $cat = $script:convCat
    foreach ($c in $script:convCats.Children) { $on = [string]$c.Tag -eq $cat; $c.BorderBrush = $(if ($on) { $accent } else { Br '#FFFFFF' 0.12 }); $c.Child.Foreground = $(if ($on) { $accent } else { $textBr }) }
    if ($refill) {
        if ($cat -eq 'C' -and -not (Fx-Ready)) { Fx-Fetch '' }
        $script:convBusy = $true
        $units = Conv-Units $cat; $script:convUnits = $units
        foreach ($cb in $script:convFrom, $script:convTo) { $cb.Items.Clear(); foreach ($uu in $units) { $null = $cb.Items.Add($uu[1]) } }
        $defs = @{ L = @('km', 'mi'); M = @('kg', 'lb'); V = @('l', 'gal'); A = @('m²', 'ft²'); T = @('°C', '°F'); S = @('km/h', 'mph'); Ti = @('h', 'min'); D = @('Go', 'Mo'); DS = @('Mbit/s', 'Mo/s')
            E = @('kcal', 'kJ'); P = @('bar', 'psi'); W = @('ch', 'kW'); Ang = @('deg', 'rad'); F = @('L/100 km', 'mpg'); C = @('EUR', 'USD') }[$cat]
        $script:convFrom.SelectedIndex = 0; $script:convTo.SelectedIndex = [math]::Min(1, [math]::Max(0, $units.Count - 1))
        for ($q = 0; $q -lt $units.Count; $q++) { if ($units[$q][0][2] -eq $defs[0]) { $script:convFrom.SelectedIndex = $q }; if ($units[$q][0][2] -eq $defs[1]) { $script:convTo.SelectedIndex = $q } }
        $script:convBusy = $false
    }
    $units = $script:convUnits; $script:convAll.Children.Clear()
    if (-not $units -or $units.Count -eq 0) { $script:convRes.Text = ''; $script:convNote.Text = $(if ($cat -eq 'C') { 'Chargement des taux de change…' } else { '' }); return }
    $v = Conv-Number $script:convVal.Text
    $fi = $script:convFrom.SelectedIndex; $ti = $script:convTo.SelectedIndex
    if ($null -eq $v -or $fi -lt 0 -or $ti -lt 0) { $script:convRes.Text = '…'; $script:convRes.Tag = $null; return }
    $a = $units[$fi][0]; $b = $units[$ti][0]
    try {
        $r = Convert-Value $v $a $b
        $script:convRes.Text = "$(Fmt-Conv $r) $(Unit-Name $b)"; $script:convRes.Tag = (Fmt-Conv $r)
        $script:convNote.Text = "$(Fmt-Conv $v) $(Unit-Name $a)" + $(if ($cat -eq 'C') { "  ·  taux BCE du $($script:fx.date)" } else { '' })
    } catch { $script:convRes.Text = '—'; $script:convNote.Text = "$($_.Exception.Message)" }
    for ($q = 0; $q -lt $units.Count; $q++) {
        if ($q -eq $fi) { continue }
        try { $rr = Convert-Value $v $a $units[$q][0] } catch { continue }
        $ln = New-TextBlockG "$(Fmt-Conv $rr)  $($units[$q][1])" 13 'Normal'; $ln.Margin = New-Object System.Windows.Thickness(6, 1, 0, 1); $ln.TextTrimming = 'CharacterEllipsis'; $ln.TextWrapping = 'NoWrap'
        $null = $script:convAll.Children.Add($ln)
    }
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
        if ($T.CatEars -eq 'season') { foreach ($e in $script:ears) { $e.El.Visibility = 'Collapsed' } }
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
    # calque centré sur la capsule : 0 = milieu de la capsule
    $w = $U.Pill.ActualWidth
    $earD = [math]::Max(24 * $UiScale, $EG + $EW / 2 + 6)   # oreilles au-dessus des yeux, de part et d'autre du bonnet
    foreach ($e in $script:ears) {
        [System.Windows.Controls.Canvas]::SetLeft($e.El, $e.Sd * $earD - 8); [System.Windows.Controls.Canvas]::SetTop($e.El, $PT - 13)   # posées sur le bord, sans dépasser dans le verre
    }
    if ($script:acc) { [System.Windows.Controls.Canvas]::SetLeft($script:acc, $script:accOff[0]); [System.Windows.Controls.Canvas]::SetTop($script:acc, $PT + $script:accOff[1]) }
    foreach ($f in $script:snow) { [System.Windows.Controls.Canvas]::SetLeft($f.El, $w * ($f.F - 0.5)); [System.Windows.Controls.Canvas]::SetTop($f.El, $PT - 20 + $f.Y) }
}
$U.Pill.Add_SizeChanged({ Place-TopDecor })
# Découpe arrondie du contenu (au lieu d'un cadre rectangulaire qui coupait l'ombre en carré autour de la capsule)
$U.Pill.ClipToBounds = $false
if (-not $useCapture) {
    $U.Pill.Add_SizeChanged({
        $pr = $U.Pill.CornerRadius.BottomLeft; $pw = $U.Pill.ActualWidth; $ph = $U.Pill.ActualHeight
        $prc = if ($float) { New-Object System.Windows.Rect(0, 0, $pw, $ph) } else { New-Object System.Windows.Rect(0, (-$pr), $pw, ($ph + $pr)) }
        $U.Inner.Clip = New-Object System.Windows.Media.RectangleGeometry($prc, $pr, $pr)
    })
}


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
# Capsule « traversable » : un clic rapide passe à travers (onglets, barres de titre…),
# Nyx ne devient cliquable qu'après un court survol (ou tout de suite avec Ctrl).
$S.passThru = $false; $S.overSince = $null; $S.ghost = $false
function Set-PassThru([bool]$on) {
    if ($on -eq $S.passThru -or $script:hwnd -eq [IntPtr]::Zero) { return }
    $ex = [NyxWin]::GetWindowLong($script:hwnd, -20)
    $ex = if ($on) { $ex -bor 0x20 } else { $ex -band (-bnot 0x20) }
    [void][NyxWin]::SetWindowLong($script:hwnd, -20, $ex)
    $S.passThru = $on
    if ($on) { $S.hover = $false }
}
function Screen-Rect($el, [double]$d, [double]$pad = 0) {
    $o = $el.TranslatePoint((New-Object System.Windows.Point(0, 0)), $win)
    New-Object System.Drawing.RectangleF((($win.Left + $o.X - $pad) * $d), (($win.Top + $o.Y - $pad) * $d), (($el.ActualWidth + 2 * $pad) * $d), (($el.ActualHeight + 2 * $pad) * $d))
}
# Barre « encoche » collée au bord haut de l'écran (mode focus et mode jeu)
$script:barOn = $false; $script:barWin = $null; $script:barSlide = $null
# Visage dans la barre (yeux simples, ou version chat)
function Bar-CatMode($cfg) {
    if ($cfg.Avatar -ne 'cat') { return '' }
    $m = [string]$cfg.BarCat
    if ($m -notin 'almond', 'nose', 'face', 'kawaii', 'tigre', 'siamois') {
        $m = switch ([string]$cfg.CatStyle) { 'kawaii' { 'kawaii' } 'tigre' { 'tigre' } 'siamois' { 'siamois' } default { 'face' } }
    }
    $m
}
function Bar-Size($cfg, [double]$zs) {
    $withClock = $cfg.BarClock -eq '1'; $withEyes = $cfg.BarEyes -in 'peek', 'always'
    $cm = if ($withEyes) { Bar-CatMode $cfg } else { '' }
    $hh = if ($withClock) { 17 } elseif ($cm -eq 'almond') { 14 } elseif ($cm) { 16 } else { 12 }
    $extra = if ($withClock -and $withEyes) { $(if ($cm) { 36 } else { 24 }) } else { 0 }
    @(($hh * $zs), ($extra * $zs), $cm)
}
function Add-BarFace($cvx, $cfg, [double]$cx, [double]$bh, [double]$zs, $blink) {
    $cm = Bar-CatMode $cfg
    $markHx = if ([string]$cfg.CatMark -match '^#[0-9a-fA-F]{6,8}$') { $cfg.CatMark } else { '#C9731F' }
    if (-not $cm) {
        # petits yeux simples
        $bew = 3.4 * $zs; $beh = [math]::Min($bh - 4 * $zs, 6 * $zs); $beg = 4.8 * $zs; $bcy = ($bh - 1.5 * $zs) / 2
        foreach ($sd in -1, 1) {
            $be = New-Object System.Windows.Shapes.Rectangle; $be.Width = $bew; $be.Height = $beh; $be.RadiusX = $bew / 2; $be.RadiusY = $bew / 2; $be.Fill = Br $cfg.Eyes
            if ($blink) { $be.RenderTransformOrigin = New-Object System.Windows.Point(0.5, 0.5); $be.RenderTransform = $blink }
            [System.Windows.Controls.Canvas]::SetLeft($be, $cx + $sd * $beg - $bew / 2); [System.Windows.Controls.Canvas]::SetTop($be, $bcy - $beh / 2); $null = $cvx.Children.Add($be)
        }
        return
    }
    $eyeY = if ($cm -eq 'tigre') { 9 * $zs } else { $bh / 2 - 1 * $zs }
    $gap = 7 * $zs
    if ($cm -eq 'tigre') {
        foreach ($sx in -4, 0, 4) {
            $stp = New-Object System.Windows.Shapes.Line; $stp.X1 = $cx + $sx * $zs; $stp.X2 = $stp.X1; $stp.Y1 = 1.5 * $zs; $stp.Y2 = $(if ($sx -eq 0) { 5.5 } else { 4.5 }) * $zs
            $stp.Stroke = Br $markHx; $stp.StrokeThickness = 1.4 * $zs; $stp.StrokeStartLineCap = 'Round'; $stp.StrokeEndLineCap = 'Round'; $null = $cvx.Children.Add($stp)
        }
    }
    if ($cm -eq 'siamois') {
        $pch = New-Object System.Windows.Shapes.Ellipse; $pch.Width = 15 * $zs; $pch.Height = 11.6 * $zs; $pch.Fill = Br $markHx 0.9
        $pch.RenderTransform = New-Object System.Windows.Media.RotateTransform(-12, ($pch.Width / 2), ($pch.Height / 2))
        [System.Windows.Controls.Canvas]::SetLeft($pch, $cx - $gap - $pch.Width / 2); [System.Windows.Controls.Canvas]::SetTop($pch, $eyeY - $pch.Height / 2); $null = $cvx.Children.Add($pch)
    }
    foreach ($sd in -1, 1) {
        $eg2 = New-Object System.Windows.Controls.Grid
        if ($cm -eq 'kawaii') {
            $kd = 8.4 * $zs; $eg2.Width = $kd; $eg2.Height = $kd
            $kw = New-Object System.Windows.Shapes.Ellipse; $kw.Fill = Br $cfg.Eyes; $null = $eg2.Children.Add($kw)
            $kp = New-Object System.Windows.Shapes.Ellipse; $kp.Width = 6 * $zs; $kp.Height = 6 * $zs; $kp.Fill = Br $cfg.Pupil; $kp.Margin = New-Object System.Windows.Thickness(0, (0.8 * $zs), 0, 0); $null = $eg2.Children.Add($kp)
            $kh = New-Object System.Windows.Shapes.Ellipse; $kh.Width = 2.2 * $zs; $kh.Height = 2.2 * $zs; $kh.Fill = Br $cfg.Eyes; $kh.HorizontalAlignment = 'Left'; $kh.VerticalAlignment = 'Top'
            $kh.Margin = New-Object System.Windows.Thickness((2 * $zs), (1.8 * $zs), 0, 0); $null = $eg2.Children.Add($kh)
        } else {
            $aw = 10 * $zs; $ah = 6.4 * $zs; $eg2.Width = $aw; $eg2.Height = $ah
            $am = New-Object System.Windows.Shapes.Path; $am.Fill = Br $cfg.Eyes
            $am.Data = [System.Windows.Media.Geometry]::Parse([string]::Format($inv, 'M0,{1} Q{2},{3} {0},{1} Q{2},{4} 0,{1} Z', $aw, ($ah / 2), ($aw / 2), (-$ah * 0.36), ($ah * 1.36)))
            $null = $eg2.Children.Add($am)
            $ap = New-Object System.Windows.Shapes.Ellipse; $ap.Width = 1.8 * $zs; $ap.Height = $ah * 0.85; $ap.Fill = Br $cfg.Pupil; $null = $eg2.Children.Add($ap)
        }
        if ($blink) { $eg2.RenderTransformOrigin = New-Object System.Windows.Point(0.5, 0.5); $eg2.RenderTransform = $blink }
        [System.Windows.Controls.Canvas]::SetLeft($eg2, $cx + $sd * $gap - $eg2.Width / 2); [System.Windows.Controls.Canvas]::SetTop($eg2, $eyeY - $eg2.Height / 2)
        $null = $cvx.Children.Add($eg2)
        if ($cm -eq 'kawaii') {
            $bsh = New-Object System.Windows.Shapes.Ellipse; $bsh.Width = 5.2 * $zs; $bsh.Height = 2.4 * $zs; $bsh.Fill = Br '#FF8FB8' 0.6
            [System.Windows.Controls.Canvas]::SetLeft($bsh, $cx + $sd * 14 * $zs - $bsh.Width / 2); [System.Windows.Controls.Canvas]::SetTop($bsh, $eyeY + 4 * $zs); $null = $cvx.Children.Add($bsh)
        }
    }
    if ($cm -in 'nose', 'face') {
        $nz = New-Object System.Windows.Shapes.Path; $nz.Fill = Br '#FF9AB8'
        $nz.Data = [System.Windows.Media.Geometry]::Parse([string]::Format($inv, 'M{0},0 L{1},0 L0,{2} Z', (-2 * $zs), (2 * $zs), (2.2 * $zs)))
        [System.Windows.Controls.Canvas]::SetLeft($nz, $cx); [System.Windows.Controls.Canvas]::SetTop($nz, $eyeY + 3.6 * $zs); $null = $cvx.Children.Add($nz)
    }
    if ($cm -eq 'face') {
        foreach ($sd in -1, 1) {
            foreach ($dy in -0.8, 1.2) {
                $wl = New-Object System.Windows.Shapes.Line; $wl.X1 = $cx + $sd * 15 * $zs; $wl.Y1 = $eyeY + 3.6 * $zs + $dy * $zs; $wl.X2 = $cx + $sd * 24 * $zs; $wl.Y2 = $wl.Y1 + $dy * 1.3 * $zs
                $wl.Stroke = Br '#FFFFFF' 0.6; $wl.StrokeThickness = 0.7; $wl.StrokeStartLineCap = 'Round'; $wl.StrokeEndLineCap = 'Round'; $null = $cvx.Children.Add($wl)
            }
        }
    }
}
function Ensure-Bar {
    if ($script:barWin) { return }
    $bw = New-Object System.Windows.Window
    $bw.WindowStyle = 'None'; $bw.AllowsTransparency = $true; $bw.Background = $null; $bw.Topmost = $true; $bw.UseLayoutRounding = $true
    $bw.ShowInTaskbar = $false; $bw.ShowActivated = $false; $bw.ResizeMode = 'NoResize'; $bw.Title = 'Nyx barre'
    $withClock = $T.BarClock -eq '1'; $withEyes = $T.BarEyes -in 'peek', 'always'
    $bsz = Bar-Size $T $UiScale
    $barW = [math]::Max(70, (N 'WidthIdle')) + $bsz[1]
    $barH = $bsz[0]; $fr = 5 * $UiScale; $rb = 4.5 * $UiScale; $wt = $barW + 2 * $fr
    $bw.Width = $wt; $bw.Height = $barH
    $root = New-Object System.Windows.Controls.Grid
    $script:barSlide = New-Object System.Windows.Media.TranslateTransform; $root.RenderTransform = $script:barSlide
    $bp = New-Object System.Windows.Shapes.Path; $bp.Fill = Br '#000000'; $bp.SnapsToDevicePixels = $true
    # trait relié au bord : coins arrondis vers l'intérieur en haut, arrondis en bas
    $bp.Data = [System.Windows.Media.Geometry]::Parse([string]::Format($inv, 'M0,0 L{0},0 Q{1},0 {1},{2} L{1},{3} Q{1},{4} {5},{4} L{6},{4} Q{7},{4} {7},{3} L{7},{2} Q{7},0 0,0 Z',
        $wt, ($wt - $fr), $fr, ($barH - $rb), $barH, ($wt - $fr - $rb), ($fr + $rb), $fr))
    $null = $root.Children.Add($bp)
    $cvb = New-Object System.Windows.Controls.Canvas; $null = $root.Children.Add($cvb)
    $script:barEyes = @(); $script:barEyeScale = New-Object System.Windows.Media.ScaleTransform(1, 1)
    if ($withEyes) {
        # visage dans le noir (yeux simples ou version chat), sans rien ajouter autour
        $bcx = if ($withClock) { $fr + $(if ($bsz[2]) { 26 } else { 16 }) * $UiScale } else { $wt / 2 }
        $faceCv = New-Object System.Windows.Controls.Canvas; $faceCv.Opacity = $(if ($T.BarEyes -eq 'always') { 1 } else { 0 })
        Add-BarFace $faceCv $T $bcx $barH $UiScale $script:barEyeScale
        $null = $cvb.Children.Add($faceCv); $script:barEyes = @($faceCv)
    }
    $script:barClock = $null
    if ($withClock) {
        $bc = New-Object System.Windows.Controls.TextBlock; $bc.FontSize = 10.5 * $UiScale; $bc.FontWeight = 'SemiBold'; $bc.Foreground = Br '#FFFFFF' 0.92
        $bc.Text = (Get-Date).ToString('HH:mm'); $bc.VerticalAlignment = 'Center'; $bc.Margin = New-Object System.Windows.Thickness(0, 0, 0, (1.5 * $UiScale))
        if ($withEyes) { $bc.HorizontalAlignment = 'Right'; $bc.Margin = New-Object System.Windows.Thickness(0, 0, ($fr + 9 * $UiScale), (1.5 * $UiScale)) } else { $bc.HorizontalAlignment = 'Center' }
        $null = $root.Children.Add($bc); $script:barClock = $bc
    }
    $bw.Content = $root
    $bw.Add_SourceInitialized({ param($s2, $e2)
        try {
            $bh = (New-Object System.Windows.Interop.WindowInteropHelper $s2).Handle
            [void][NyxWin]::SetWindowLong($bh, -20, ([NyxWin]::GetWindowLong($bh, -20) -bor 0x80 -bor 0x20))   # hors Alt+Tab, clics traversants
            $script:barHwnd = $bh
        } catch { Log "Barre : $_" } })
    # les yeux jettent un coup d'œil de temps en temps, et clignent
    $script:barEyeTimer = New-Object System.Windows.Threading.DispatcherTimer; $script:barEyeTimer.Interval = [TimeSpan]::FromSeconds(6)
    $script:barEyeTimer.Add_Tick({
        try {
            if (-not $script:barOn -or $script:barEyes.Count -eq 0) { return }
            if ($T.BarEyes -eq 'peek') {
                # apparaît, reste ~3,5 s, puis disparaît
                $pk = New-Object System.Windows.Media.Animation.DoubleAnimationUsingKeyFrames
                foreach ($kf in @(@(0, 0), @(0.35, 1), @(3.8, 1), @(4.25, 0))) { $null = $pk.KeyFrames.Add((New-Object System.Windows.Media.Animation.LinearDoubleKeyFrame($kf[1], [System.Windows.Media.Animation.KeyTime]::FromTimeSpan([TimeSpan]::FromSeconds($kf[0]))))) }
                foreach ($be in $script:barEyes) { $be.BeginAnimation($P.Op, $pk) }
                $script:barEyeTimer.Interval = [TimeSpan]::FromSeconds($rnd.Next(15, 40))
            } else { $script:barEyeTimer.Interval = [TimeSpan]::FromMilliseconds($rnd.Next(2500, 6000)) }
            $ba = New-Object System.Windows.Media.Animation.DoubleAnimation; $ba.From = 1; $ba.To = 0.1; $ba.Duration = New-Object System.Windows.Duration ([TimeSpan]::FromMilliseconds(80)); $ba.AutoReverse = $true
            $ba.BeginTime = [TimeSpan]::FromMilliseconds($(if ($T.BarEyes -eq 'peek') { 1600 } else { 0 }))
            $script:barEyeScale.BeginAnimation($P.SY, $ba)
        } catch { } })
    $script:barWin = $bw
}
function Show-Bar([bool]$on) {
    if ($on -eq $script:barOn) { return }
    $script:barOn = $on
    if ($on) {
        Ensure-Bar
        $bsrc = [System.Windows.PresentationSource]::FromVisual($win); $dpi = if ($bsrc) { $bsrc.CompositionTarget.TransformToDevice.M11 } else { 1 }
        $midX = $win.Left + $WinW / 2
        $scr = [System.Windows.Forms.Screen]::FromPoint((New-Object System.Drawing.Point([int]($midX * $dpi), [int]((Pill-Anchor) * $dpi))))
        $script:barWin.Left = $midX - $script:barWin.Width / 2; $script:barWin.Top = $scr.Bounds.Top / $dpi
        $script:barWin.Show()
        $script:barSlide.Y = -20; Anim $script:barSlide $P.TY 0 320 $easeOut
        $U.Stack.Visibility = 'Hidden'   # Nyx entièrement caché (rien ne dépasse à côté de la barre)
        if ($script:barClock) { $script:barClock.Text = (Get-Date).ToString('HH:mm') }
        if ($script:barEyeTimer) { $script:barEyeTimer.Interval = [TimeSpan]::FromSeconds(4); $script:barEyeTimer.Start() }
    } else {
        if ($script:barEyeTimer) { $script:barEyeTimer.Stop() }
        if ($script:barWin) { $script:barWin.Hide() }
        $U.Stack.Visibility = 'Visible'
    }
}
function Check-PassThru([double]$d, $cur) {
    if ($script:barOn -or $S.fromBar) {
        $curPt = New-Object System.Drawing.PointF([single]$cur.X, [single]$cur.Y)
        $btn = [System.Windows.Forms.Control]::MouseButtons -ne 'None'
        $bwin = $script:barWin
        $barR = New-Object System.Drawing.RectangleF((($bwin.Left - 6) * $d), (($bwin.Top - 6) * $d), (($bwin.Width + 12) * $d), (($bwin.Height + 14) * $d))
        if ($script:barOn) {
            # Nyx est caché : survoler la barre 0,4 s (ou Ctrl) l'affiche
            Set-PassThru $true
            if ($barR.Contains($curPt) -and -not $btn) {
                if (-not $S.overSince) { $S.overSince = Get-Date }
                $ctrl = [System.Windows.Forms.Control]::ModifierKeys -band [System.Windows.Forms.Keys]::Control
                if ($ctrl -or ((Get-Date) - $S.overSince).TotalMilliseconds -ge 400) { $S.overSince = $null; $S.fromBar = $true; $S.hover = $true }
            } else { $S.overSince = $null }
            return
        }
        # ouvert depuis la barre : reste ouvert tant que la souris est sur la barre ou sur Nyx
        $onNyx = (Screen-Rect $U.Stack $d 10).Contains($curPt)
        $nearBar = (New-Object System.Drawing.RectangleF(($barR.X - 30 * $d), $barR.Y, ($barR.Width + 60 * $d), ($barR.Height + 40 * $d))).Contains($curPt)
        if ($onNyx) { Set-PassThru $false; $S.hover = $true }
        elseif (-not $nearBar -and -not $btn -and -not $S.typing) { $S.fromBar = $false; Set-PassThru ($T.ClickThrough -ne '0'); $S.hover = $false }
        return
    }
    $busy = $S.typing -or $alerts.Count -gt 0 -or $S.dragged -or $T.ClickThrough -eq '0'
    if ($busy) { $S.ghost = $false; $S.overSince = $null; Set-PassThru $false; return }
    $curPt = New-Object System.Drawing.PointF([single]$cur.X, [single]$cur.Y)
    $btn = [System.Windows.Forms.Control]::MouseButtons -ne 'None'
    if (-not $S.passThru) {
        # cliquable : on redevient traversant dès que la souris quitte Nyx
        if (-not $btn -and -not (Screen-Rect $U.Stack $d 10).Contains($curPt)) { Set-PassThru $true; $S.overSince = $null }
        return
    }
    $over = (Screen-Rect $U.Pill $d 2).Contains($curPt)
    if (-not $over -or $btn) { $S.overSince = $null; $S.ghost = $false; return }
    if (-not $S.overSince) { $S.overSince = Get-Date }
    $S.ghost = $true
    $ctrl = [System.Windows.Forms.Control]::ModifierKeys -band [System.Windows.Forms.Keys]::Control
    if ($ctrl -or ((Get-Date) - $S.overSince).TotalMilliseconds -ge 400) {
        $S.ghost = $false; $S.overSince = $null; Set-PassThru $false; $S.hover = $true
    }
}
function Glass-Live([double]$d, $cur) {
    # fond très clair : on fonce un peu le verre pour que le texte blanc reste lisible
    $want = [math]::Min(0.7, $script:tintBase + [math]::Max(0, $script:glass.Luma - 0.55) * 0.7)
    if ([math]::Abs($want - $script:tintOp) -gt 0.03) { $script:tintOp = $want; $U.GlassTint.Background = Br $T.Background $want }
    # le reflet du liseré se tourne vers la souris
    if ($script:rimBr) {
        $pr = Screen-Rect $U.Pill $d 0; $cx2 = $pr.X + $pr.Width / 2; $cy2 = $pr.Y + $pr.Height / 2
        $ang = [math]::Atan2(($cur.Y - $cy2) / [math]::Max(1, $pr.Height), ($cur.X - $cx2) / [math]::Max(1, $pr.Width))
        if ($null -eq $script:rimAng -or [math]::Abs($ang - $script:rimAng) -gt 0.04) {
            $script:rimAng = $ang; $ca = [math]::Cos($ang) * 0.5; $sa = [math]::Sin($ang) * 0.5
            $script:rimBr.StartPoint = New-Object System.Windows.Point((0.5 + $ca), (0.5 + $sa)); $script:rimBr.EndPoint = New-Object System.Windows.Point((0.5 - $ca), (0.5 - $sa))
        }
    }
}
$mouseTimer = New-Object System.Windows.Threading.DispatcherTimer
$mouseTimer.Interval = [TimeSpan]::FromMilliseconds(60)
$mouseTimer.Add_Tick({
    try {
        $src = [System.Windows.PresentationSource]::FromVisual($win); if (-not $src) { return }
        $d = $src.CompositionTarget.TransformToDevice.M11
        $c = [System.Windows.Forms.Cursor]::Position
        try { Check-PassThru $d $c } catch { Log "Passe-clic : $_" }
        if ($script:glass) { try { Glass-Live $d $c } catch { } }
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
    # fond des fenêtres (jeux, calendrier, convertisseur…) : toujours lisible avec la couleur du texte,
    # même si la teinte du verre est très différente du fond (ex. teinte blanche + fond noir)
    $base = $T.Background; $top = Mix-Hex $T.Background $T.GlassTint 0.3
    $txtLight = (Lum-Hex $T.Text) -gt 0.5
    foreach ($nm in 'base', 'top') {
        $hc = Get-Variable -Name $nm -ValueOnly; $lv = Lum-Hex $hc
        if ($txtLight -and $lv -gt 0.28) { $hc = Mix-Hex $hc '#000000' (1 - 0.28 / $lv) }          # texte clair : fond assez sombre
        elseif (-not $txtLight -and $lv -lt 0.72) { $hc = Mix-Hex $hc '#FFFFFF' ((0.72 - $lv) / (1 - $lv)) }   # texte foncé : fond assez clair
        Set-Variable -Name $nm -Value $hc
    }
    @{
        Bg  = GradStops 0 0 0 1 @(@($top, 0.97, 0), @($base, 0.97, 1))
        Rim = GradStops 0 0 1 1 @(@('#FFFFFF', 0.45, 0), @('#FFFFFF', 0.06, 0.5), @('#FFFFFF', 0.25, 1))
    }
}
function Pop-In($w) {
    Add-DarkStyles $w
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
    @{ N = 'Calendrier et comptes à rebours'; I = 0xE787; D = 'Un vrai calendrier avec tes événements et rappels, et des comptes à rebours J-x (confettis le jour J).'; X = @('calendrier', 'événement vidéo anglais le 20/12', 'événement anniversaire le 3 mars', 'événements', 'supprime événement 1'); Tip = 'Dans le calendrier, clique sur un jour puis écris : « anniversaire de Léa » (compte à rebours) ou « 18h dentiste » (rappel).' }
    @{ N = 'Notes et post-it'; I = 0xE70B; D = 'Des notes rapides sous la capsule, et des post-it à coller sur ton bureau.'; X = @('note : acheter du lait', 'post-it : appeler Léa', 'notes', 'efface les notes cochées'); Tip = 'Sur un post-it : glisse pour le déplacer, double-clic pour le modifier.' }
    @{ N = 'Calculs et conversions'; I = 0xE8EF; D = 'Calculs instantanés et conversions d''unités, sans Internet.'; X = @('calculatrice', 'convertisseur', '6 000 / 24 000 000', '17 mod 5', '2^10', '15 % de 80', '5 miles en km', '20 € en dollars', 'combien de cm dans 3 m', '5 pieds 10 en cm', '1h30 en minutes', '7 L/100 km en mpg', '500 Go en To'); Tip = 'Dis « calculatrice » ou « convertisseur » pour les ouvrir. 15 types d''unités : longueur, masse, volume, surface, température, vitesse, durée, données, débit, énergie, pression, puissance, angle, consommation et monnaies (taux du jour).' }
    @{ N = 'Presse-papiers'; I = 0xE8C8; D = 'Nyx retient tes 10 dernières copies (en mémoire seulement, jamais enregistrées) pour les ressortir.'; X = @('copies', 'copie 2'); Tip = 'Les copies des gestionnaires de mots de passe sont ignorées.' }
    @{ N = 'Jeux et hasard'; I = 0xE7FC; D = 'Des mini-jeux dans une fenêtre, et du hasard directement dans la capsule.'; X = @('jeux', 'morpion', 'puissance 4', 'puissance 4 à 2', 'bataille navale', 'pong à 2', 'pendu', 'démineur', '2048', 'snake', 'tetris', 'runner', 'chifoumi', 'devine le nombre', 'réflexe', 'lance un dé', 'pile ou face'); Tip = 'Les jeux à deux (morpion, puissance 4, bataille navale, pong, pendu) se jouent contre Nyx ou à 2 joueurs. Tes records sont gardés.' }
    @{ N = 'Courses'; I = 0xE7BF; D = 'Une liste de courses à cocher. Chaque lundi, tout se décoche pour la nouvelle semaine.'; X = @('courses : lait, pain, oeufs', 'courses', 'vide les courses'); Tip = 'Tu peux aussi ajouter des articles directement dans la fenêtre.' }
    @{ N = 'Focus'; I = 0xE890; D = 'Nyx se fait discret pour que tu te concentres. Les alertes importantes passent toujours.'; X = @('focus 1h', 'focus', 'fin du focus'); Tip = 'Sans durée, le focus dure jusqu''à ce que tu dises « fin du focus ».' }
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
$GameNames = [ordered]@{ morpion = 'Morpion'; p4 = 'Puissance 4'; naval = 'Bataille navale'; pong = 'Pong'; pendu = 'Pendu'; demineur = 'Démineur'; '2048' = '2048'
    snake = 'Snake'; tetris = 'Tetris'; runner = 'Runner'; chifoumi = 'Chifoumi'; devine = 'Devine le nombre'; reflexe = 'Réflexe' }
$GS = @{ ttt = $null; tttMode = 'nyx'; tttLevel = 'normal'; score = @{ x = 0; o = 0; n = 0 }; rps = @{ me = 0; nyx = 0 }; guess = 0; tries = 0; refState = 'idle'; refStart = $null; refTimer = $null }
function New-TextBlockG($t, $size = 14, $wt = 'Normal', $col = $null) { $b = New-Object System.Windows.Controls.TextBlock; $b.Text = $t; $b.FontSize = $size; $b.FontWeight = $wt; $b.Foreground = $(if ($col) { $col } else { $textBr }); $b.TextWrapping = 'Wrap'; $b }
function New-BigButton($label, $tag, $handler, $w = 0) {
    $b = New-Object System.Windows.Controls.Border; $b.CornerRadius = New-Object System.Windows.CornerRadius(14); $b.Background = Br '#FFFFFF' 0.08; $b.BorderBrush = Br '#FFFFFF' 0.12; $b.BorderThickness = New-Object System.Windows.Thickness(1)
    $b.Padding = New-Object System.Windows.Thickness(14, 10, 14, 10); $b.Margin = New-Object System.Windows.Thickness(4); $b.Cursor = 'Hand'; $b.Tag = $tag; if ($w) { $b.Width = $w }
    $t = New-TextBlockG $label 15 'SemiBold'; $t.HorizontalAlignment = 'Center'; $t.TextAlignment = 'Center'; $b.Child = $t
    $b.Add_MouseEnter({ param($s2, $e2) $s2.BorderBrush = $accent; $s2.Background = Br $T.Accent 0.16 }); $b.Add_MouseLeave({ param($s2, $e2) $s2.BorderBrush = Br '#FFFFFF' 0.12; $s2.Background = Br '#FFFFFF' 0.08 })
    $b.Add_MouseLeftButtonUp($handler); $b
}
# Menu de tous les jeux : on choisit, puis « Tous les jeux » pour revenir
$GameGroups = @(
    @('À deux (contre Nyx ou entre amis)', @(@('morpion', 'Aligne 3 symboles'), @('p4', 'Aligne 4 jetons'), @('naval', 'Coule la flotte adverse'), @('pong', 'Raquettes et balle'), @('pendu', 'Devine le mot'))),
    @('Réflexion', @(@('demineur', 'Évite les mines'), @('2048', 'Fusionne les tuiles'), @('devine', 'Trouve le nombre'))),
    @('Arcade', @(@('snake', 'Mange sans te mordre'), @('tetris', 'Complète les lignes'), @('runner', 'Saute les obstacles'))),
    @('Rapide', @(@('chifoumi', 'Pierre, feuille, ciseaux'), @('reflexe', 'Teste ta rapidité'))))
function Build-GameHome {
    foreach ($grp in $GameGroups) {
        $hd = New-TextBlockG $grp[0] 12 'SemiBold' $subBr; $hd.Margin = New-Object System.Windows.Thickness(4, 6, 0, 4); $null = $script:gBody.Children.Add($hd)
        $wp = New-Object System.Windows.Controls.Primitives.UniformGrid; $wp.Columns = 2
        foreach ($gm in $grp[1]) {
            $card = New-Object System.Windows.Controls.Border; $card.CornerRadius = New-Object System.Windows.CornerRadius(14); $card.Margin = New-Object System.Windows.Thickness(4)
            $card.Padding = New-Object System.Windows.Thickness(12, 9, 12, 10); $card.Background = Br '#FFFFFF' 0.07; $card.BorderBrush = Br '#FFFFFF' 0.10; $card.BorderThickness = New-Object System.Windows.Thickness(1)
            $card.Cursor = 'Hand'; $card.Tag = $gm[0]
            $cs2 = New-Object System.Windows.Controls.StackPanel
            $null = $cs2.Children.Add((New-TextBlockG $GameNames[$gm[0]] 15 'SemiBold'))
            $ds = New-TextBlockG $gm[1] 12 'Normal' $subBr; $ds.Margin = New-Object System.Windows.Thickness(0, 2, 0, 0); $null = $cs2.Children.Add($ds)
            $card.Child = $cs2
            $card.Add_MouseEnter({ param($s2, $e2) $s2.BorderBrush = $accent; $s2.Background = Br $T.Accent 0.16 })
            $card.Add_MouseLeave({ param($s2, $e2) $s2.BorderBrush = Br '#FFFFFF' 0.10; $s2.Background = Br '#FFFFFF' 0.07 })
            $card.Add_MouseLeftButtonUp({ param($s2, $e2) Game-Tab ([string]$s2.Tag) })
            $null = $wp.Children.Add($card)
        }
        $null = $script:gBody.Children.Add($wp)
    }
}
function Game-Tab([string]$g) {
    $w = $script:gamesWin; if (-not $w) { return }
    $script:gameCur = $g
    if ($GS.refTimer) { $GS.refTimer.Stop() }
    Game-StopLoop; $script:gameKeys = $null; $script:keysDown.Clear()
    $w.FindName('Title').Text = $(if ($g -eq 'accueil') { 'Jeux' } else { $GameNames[$g] })
    foreach ($b in $w.FindName('Tabs').Children) { $sel = $b.Tag -eq $g; $b.Background = $(if ($sel) { Br $T.Accent 0.2 } else { Br '#FFFFFF' 0.06 }); $b.Child.Foreground = $(if ($sel) { $accent } else { $textBr }) }
    $body = $w.FindName('Body'); $body.Children.Clear()
    $sp = New-Object System.Windows.Controls.StackPanel; $null = $body.Children.Add($sp); $script:gBody = $sp
    $tf = New-Object System.Windows.Media.TranslateTransform(0, 16); $sp.RenderTransform = $tf; $sp.Opacity = 0; Anim $tf $P.TY 0 300 $easeOut; Anim $sp $P.Op 1 220
    if ($g -ne 'accueil') {
        $back = New-Chip "$([char]0x2190)  Tous les jeux" { Game-Tab 'accueil' }; $back.HorizontalAlignment = 'Left'; $back.Margin = New-Object System.Windows.Thickness(0, 0, 0, 8)
        $null = $sp.Children.Add($back)
    }
    switch ($g) {
        'accueil' { Build-GameHome }
        'morpion' { Build-TTT } 'chifoumi' { Build-RPS } 'devine' { Build-Guess } 'reflexe' { Build-Reflex }
        'demineur' { Build-Mines } '2048' { Build-2048 } 'pendu' { Build-Pendu } 'naval' { Build-Naval } 'p4' { Build-P4 }
        'pong' { Build-Pong } 'snake' { Build-Snake } 'tetris' { Build-Tetris } 'runner' { Build-Runner }
    }
}
function Show-Games([string]$g = 'accueil') {
    try {
        if ($script:gamesWin) { try { $script:gamesWin.Close() } catch {} }
        $w = [Windows.Markup.XamlReader]::Parse($gamesXaml); $script:gamesWin = $w
        $pb = Popup-Brushes; $card = $w.FindName('Card'); $card.Background = $pb.Bg; $card.BorderBrush = $pb.Rim
        $w.FontFamily = New-Object System.Windows.Media.FontFamily $T.Font
        foreach ($n in 'Title', 'Close', 'Icon') { $w.FindName($n).Foreground = $textBr }
        $tabs = $w.FindName('Tabs'); $tabs.Visibility = 'Collapsed'
        foreach ($k in @()) {
            $b = New-Object System.Windows.Controls.Border; $b.CornerRadius = New-Object System.Windows.CornerRadius(12); $b.Padding = New-Object System.Windows.Thickness(11, 5, 11, 6); $b.Margin = New-Object System.Windows.Thickness(0, 0, 6, 6); $b.Cursor = 'Hand'; $b.Tag = $k
            $b.Child = New-TextBlockG $GameNames[$k] 13; $b.Add_MouseLeftButtonUp({ param($s2, $e2) Game-Tab $s2.Tag }); $null = $tabs.Children.Add($b)
        }
        $w.FindName('Close').Add_MouseLeftButtonDown({ param($s9, $e9) $e9.Handled = $true; $script:gamesWin.Close() })
        $w.FindName('Head').Add_MouseLeftButtonDown({ param($s9, $e9) if ($e9.Handled) { return }; try { $script:gamesWin.DragMove() } catch {} })
        $w.Add_PreviewKeyDown({ param($s2, $e2)
                if ($e2.Key -eq 'Escape') { $s2.Close(); return }
                $kn = $e2.Key.ToString(); $null = $script:keysDown.Add($kn)
                if ($script:gameKeys -and -not ($e2.OriginalSource -is [System.Windows.Controls.TextBox] -or $e2.OriginalSource -is [System.Windows.Controls.PasswordBox])) {
                    try { if (& $script:gameKeys $kn) { $e2.Handled = $true } } catch { Log "Jeux (touche) : $_" }
                } })
        $w.Add_PreviewKeyUp({ param($s2, $e2) $null = $script:keysDown.Remove($e2.Key.ToString()) })
        $w.Add_Deactivated({ $script:keysDown.Clear() })
        $w.Add_Closed({ if ($GS.refTimer) { $GS.refTimer.Stop() }; Game-StopLoop; $script:gameKeys = $null; $script:gamesWin = $null })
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


# ======================== Nouveaux mini-jeux ========================
# Outils communs : boucle de jeu, touches, meilleurs scores, choix du mode
$GS.modes = @{ p4 = 'nyx'; naval = 'nyx'; pong = 'nyx'; pendu = 'nyx' }
$GS.lv = @{ demineur = 'facile'; p4 = 'normal'; pong = 'normal' }
$GS.loop = $null
$script:keysDown = New-Object 'System.Collections.Generic.HashSet[string]'
$script:gameKeys = $null
function Get-Best($k) { if ($memory.best -and $memory.best.ContainsKey($k)) { [double]$memory.best[$k] } else { $null } }
function Set-Best($k, [double]$v, [bool]$low = $false) {
    $cur = Get-Best $k
    if ($null -eq $cur -or ($low -and $v -lt $cur) -or (-not $low -and $v -gt $cur)) { $memory.best[$k] = $v; Save-Memory; return $true }
    $false
}
function Game-StopLoop { if ($GS.loop) { $GS.loop.Stop(); $GS.loop = $null } }
function Game-Loop([int]$ms, [scriptblock]$tick) {
    Game-StopLoop
    $lt = New-Object System.Windows.Threading.DispatcherTimer; $lt.Interval = [TimeSpan]::FromMilliseconds($ms)
    $lt.Add_Tick($tick); $GS.loop = $lt; $lt.Start()
}
function Key-Is($k, [string[]]$names) { $names -contains $k }
$KUp = @('Up', 'W', 'Z'); $KDown = @('Down', 'S'); $KLeft = @('Left', 'A', 'Q'); $KRight = @('Right', 'D')
function Game-Status($text = '', $size = 14) {
    $st = New-TextBlockG $text $size 'SemiBold'; $st.HorizontalAlignment = 'Center'; $st.TextAlignment = 'Center'; $st.Margin = New-Object System.Windows.Thickness(0, 4, 0, 8)
    $null = $script:gBody.Children.Add($st); $st
}
function Game-Small($text) {
    $st = New-TextBlockG $text 12 'Normal' $subBr; $st.HorizontalAlignment = 'Center'; $st.TextAlignment = 'Center'; $st.Margin = New-Object System.Windows.Thickness(0, 8, 0, 0)
    $null = $script:gBody.Children.Add($st); $st
}
function Game-Again($label, [scriptblock]$handler) {
    $ab = New-BigButton $label 'again' $handler 170; $ab.HorizontalAlignment = 'Center'; $ab.Margin = New-Object System.Windows.Thickness(0, 10, 0, 0)
    $null = $script:gBody.Children.Add($ab); $ab
}
function Add-ModeRow([string]$game) {
    $opts = New-Object System.Windows.Controls.WrapPanel; $opts.HorizontalAlignment = 'Center'
    foreach ($o in @(@('nyx', "Contre $($T.Name)"), @('2j', 'À 2 joueurs'))) {
        $mb = New-BigButton $o[1] "$game|$($o[0])" { param($s2, $e2) $pr = ([string]$s2.Tag).Split('|'); $GS.modes[$pr[0]] = $pr[1]; Game-Tab $pr[0] }
        if ($GS.modes[$game] -eq $o[0]) { $mb.BorderBrush = $accent; $mb.Background = Br $T.Accent 0.2; $mb.Child.Foreground = $accent; $mb.Add_MouseLeave({ param($s2, $e2) $s2.BorderBrush = $accent; $s2.Background = Br $T.Accent 0.2 }) }
        $null = $opts.Children.Add($mb)
    }
    $null = $script:gBody.Children.Add($opts)
}
function Add-LevelRow([string]$game, $levels) {
    $lvp = New-Object System.Windows.Controls.WrapPanel; $lvp.HorizontalAlignment = 'Center'; $lvp.Margin = New-Object System.Windows.Thickness(0, 2, 0, 2)
    foreach ($o in $levels) {
        $c = New-Chip $o[1] { param($s2, $e2) $pr = ([string]$s2.Tag).Split('|'); $GS.lv[$pr[0]] = $pr[1]; Game-Tab $pr[0] }; $c.Tag = "$game|$($o[0])"
        if ($GS.lv[$game] -eq $o[0]) { $c.BorderBrush = $accent; $c.Child.Foreground = $accent }
        $null = $lvp.Children.Add($c)
    }
    $null = $script:gBody.Children.Add($lvp)
}
function New-GameCanvas([double]$w, [double]$h) {
    $fr = New-Object System.Windows.Controls.Border; $fr.Width = $w; $fr.Height = $h; $fr.CornerRadius = New-Object System.Windows.CornerRadius(12)
    $fr.Background = Br '#FFFFFF' 0.05; $fr.BorderBrush = Br '#FFFFFF' 0.10; $fr.BorderThickness = New-Object System.Windows.Thickness(1); $fr.HorizontalAlignment = 'Center'; $fr.ClipToBounds = $true
    $cvs = New-Object System.Windows.Controls.Canvas; $cvs.Width = $w; $cvs.Height = $h; $cvs.ClipToBounds = $true; $cvs.Background = Br '#000000' 0.01; $fr.Child = $cvs
    $null = $script:gBody.Children.Add($fr)
    $cvs
}
function Put($el, [double]$x, [double]$y) { [System.Windows.Controls.Canvas]::SetLeft($el, $x); [System.Windows.Controls.Canvas]::SetTop($el, $y) }
function New-Rect([double]$w, [double]$h, $fill, [double]$r = 0) { $rc = New-Object System.Windows.Shapes.Rectangle; $rc.Width = $w; $rc.Height = $h; $rc.Fill = $fill; $rc.RadiusX = $r; $rc.RadiusY = $r; $rc }
function Remove-Accents([string]$txt) {
    $n = $txt.Normalize([Text.NormalizationForm]::FormD); $sb = New-Object System.Text.StringBuilder
    foreach ($cc in $n.ToCharArray()) { if ([Globalization.CharUnicodeInfo]::GetUnicodeCategory($cc) -ne 'NonSpacingMark') { $null = $sb.Append($cc) } }
    $sb.ToString()
}

# ---- Démineur ----
$MineLevels = @{ facile = @(9, 9, 10, 28); moyen = @(12, 12, 24, 24); difficile = @(14, 14, 38, 22) }
$MineColors = @('', '#5AA9FF', '#4CD964', '#FF6B6B', '#B46BFF', '#FF9F43', '#2FE6FF', '#FFFFFF', '#AAAAAA')
function Build-Mines {
    Add-LevelRow 'demineur' @(@('facile', 'Facile'), @('moyen', 'Moyen'), @('difficile', 'Difficile'))
    $cfg = $MineLevels[$GS.lv.demineur]; $mw = $cfg[0]; $mh = $cfg[1]; $cs = $cfg[3]
    $GS.mn = @{ w = $mw; h = $mh; n = $cfg[2]; mine = New-Object bool[] ($mw * $mh); open = New-Object bool[] ($mw * $mh); flag = New-Object bool[] ($mw * $mh)
        cnt = New-Object int[] ($mw * $mh); started = $false; over = $false; opened = 0; sw = $null; cells = @() }
    $script:mnStatus = Game-Status "$($cfg[2]) mines · clic droit pour un drapeau"
    $grid = New-Object System.Windows.Controls.Primitives.UniformGrid; $grid.Rows = $mh; $grid.Columns = $mw; $grid.Width = $mw * $cs; $grid.Height = $mh * $cs
    for ($i = 0; $i -lt $mw * $mh; $i++) {
        $cell = New-Object System.Windows.Controls.Border; $cell.CornerRadius = New-Object System.Windows.CornerRadius(4); $cell.Margin = New-Object System.Windows.Thickness(1)
        $cell.Background = Br '#FFFFFF' 0.12; $cell.Cursor = 'Hand'; $cell.Tag = $i
        $tx = New-TextBlockG '' ($cs * 0.52) 'Bold'; $tx.HorizontalAlignment = 'Center'; $tx.VerticalAlignment = 'Center'; $cell.Child = $tx
        $cell.Add_MouseLeftButtonUp({ param($s2, $e2) Mines-Open ([int]$s2.Tag) })
        $cell.Add_MouseRightButtonUp({ param($s2, $e2) Mines-Flag ([int]$s2.Tag); $e2.Handled = $true })
        $null = $grid.Children.Add($cell); $GS.mn.cells += , $cell
    }
    $null = $script:gBody.Children.Add($grid)
    $best = Get-Best "mines-$($GS.lv.demineur)"
    $script:mnBest = Game-Small $(if ($null -ne $best) { "Record : $([int]$best) s" } else { 'Pas encore de record' })
    $null = Game-Again 'Nouvelle partie' { Game-Tab 'demineur' }
    Game-Loop 500 { if ($GS.mn -and $GS.mn.started -and -not $GS.mn.over) { $script:mnStatus.Text = "$($GS.mn.n - @($GS.mn.flag | Where-Object { $_ }).Count) mines restantes · $([int]$GS.mn.sw.Elapsed.TotalSeconds) s" } }
}
function Mines-Nb([int]$i) {
    $mw = $GS.mn.w; $mh = $GS.mn.h; $x = $i % $mw; $y = [math]::Floor($i / $mw); $res = @()
    foreach ($dy in -1, 0, 1) { foreach ($dx in -1, 0, 1) { if ($dx -eq 0 -and $dy -eq 0) { continue }; $nx = $x + $dx; $ny = $y + $dy; if ($nx -ge 0 -and $ny -ge 0 -and $nx -lt $mw -and $ny -lt $mh) { $res += ($ny * $mw + $nx) } } }
    $res
}
function Mines-Place([int]$first) {
    $mn = $GS.mn; $safe = @($first) + @(Mines-Nb $first); $total = $mn.w * $mn.h; $placed = 0
    while ($placed -lt $mn.n) { $k = $rnd.Next($total); if (-not $mn.mine[$k] -and $safe -notcontains $k) { $mn.mine[$k] = $true; $placed++ } }
    for ($i = 0; $i -lt $total; $i++) { $mn.cnt[$i] = @(Mines-Nb $i | Where-Object { $mn.mine[$_] }).Count }
    $mn.started = $true; $mn.sw = [System.Diagnostics.Stopwatch]::StartNew()
}
function Mines-Show([int]$i) {
    $mn = $GS.mn; $cell = $mn.cells[$i]; $tx = $cell.Child
    if ($mn.open[$i]) {
        $cell.Background = Br '#FFFFFF' 0.03; $cell.Cursor = 'Arrow'
        if ($mn.mine[$i]) { $tx.Text = [string][char]0x2739; $tx.Foreground = Br '#FF4D6D' }
        elseif ($mn.cnt[$i] -gt 0) { $tx.Text = [string]$mn.cnt[$i]; $tx.Foreground = Br $MineColors[$mn.cnt[$i]] } else { $tx.Text = '' }
    } elseif ($mn.flag[$i]) { $tx.Text = [string][char]0x2691; $tx.Foreground = $accent } else { $tx.Text = '' }
}
function Mines-Flag([int]$i) {
    $mn = $GS.mn; if ($mn.over -or $mn.open[$i]) { return }
    $mn.flag[$i] = -not $mn.flag[$i]; Mines-Show $i
}
function Mines-Open([int]$i) {
    $mn = $GS.mn; if ($mn.over -or $mn.flag[$i] -or $mn.open[$i]) { return }
    if (-not $mn.started) { Mines-Place $i }
    if ($mn.mine[$i]) {
        $mn.over = $true
        for ($k = 0; $k -lt $mn.mine.Length; $k++) { if ($mn.mine[$k]) { $mn.open[$k] = $true; Mines-Show $k } }
        $mn.cells[$i].Background = Br '#FF4D6D' 0.45
        $script:mnStatus.Text = 'Boum ! Perdu.'; Reply 'Boum !' 'Une autre partie ?' 4 'wow'; return
    }
    $queue = New-Object System.Collections.Generic.Queue[int]; $queue.Enqueue($i)
    while ($queue.Count) {
        $q = $queue.Dequeue(); if ($mn.open[$q] -or $mn.flag[$q]) { continue }
        $mn.open[$q] = $true; $mn.opened++; Mines-Show $q
        if ($mn.cnt[$q] -eq 0) { foreach ($nb in (Mines-Nb $q)) { if (-not $mn.open[$nb] -and -not $mn.mine[$nb]) { $queue.Enqueue($nb) } } }
    }
    if ($mn.opened -ge $mn.w * $mn.h - $mn.n) {
        $mn.over = $true; $sec = [math]::Round($mn.sw.Elapsed.TotalSeconds, 0)
        for ($k = 0; $k -lt $mn.mine.Length; $k++) { if ($mn.mine[$k]) { $mn.flag[$k] = $true; Mines-Show $k } }
        $rec = Set-Best "mines-$($GS.lv.demineur)" $sec $true
        $script:mnStatus.Text = "Gagné en $sec s !" + $(if ($rec) { ' Record !' } else { '' })
        if ($rec) { $script:mnBest.Text = "Record : $sec s"; Confetti 30 }
        Reply 'Déminé !' "En $sec secondes" 4 'happy'
    }
}

# ---- 2048 ----
$T48Colors = @{ 0 = @('#FFFFFF', 0.06); 2 = @('#EEE4DA', 0.9); 4 = @('#EDE0C8', 0.9); 8 = @('#F2B179', 1); 16 = @('#F59563', 1); 32 = @('#F67C5F', 1); 64 = @('#F65E3B', 1); 128 = @('#EDCF72', 1); 256 = @('#EDCC61', 1); 512 = @('#EDC850', 1); 1024 = @('#EDC53F', 1); 2048 = @('#EDC22E', 1) }
function Build-2048 {
    $GS.t48 = @{ b = New-Object int[] 16; score = 0; over = $false; won = $false; cells = @() }
    $script:t48Status = Game-Status 'Flèches (ou ZQSD) pour faire glisser les tuiles'
    $grid = New-Object System.Windows.Controls.Primitives.UniformGrid; $grid.Rows = 4; $grid.Columns = 4; $grid.Width = 280; $grid.Height = 280
    for ($i = 0; $i -lt 16; $i++) {
        $cell = New-Object System.Windows.Controls.Border; $cell.CornerRadius = New-Object System.Windows.CornerRadius(10); $cell.Margin = New-Object System.Windows.Thickness(4)
        $tx = New-TextBlockG '' 26 'Bold'; $tx.HorizontalAlignment = 'Center'; $tx.VerticalAlignment = 'Center'; $cell.Child = $tx
        $null = $grid.Children.Add($cell); $GS.t48.cells += , $cell
    }
    $null = $script:gBody.Children.Add($grid)
    $best = Get-Best '2048'
    $script:t48Score = Game-Small "Score 0 · record $(if ($null -ne $best) { [int]$best } else { 0 })"
    $null = Game-Again 'Nouvelle partie' { Game-Tab '2048' }
    T48-Spawn; T48-Spawn; T48-Render
    $script:gameKeys = {
        param($k)
        $dir = if (Key-Is $k $KLeft) { 'L' } elseif (Key-Is $k $KRight) { 'R' } elseif (Key-Is $k $KUp) { 'U' } elseif (Key-Is $k $KDown) { 'D' } else { '' }
        if (-not $dir) { return $false }
        T48-Move $dir; $true
    }
}
function T48-Spawn {
    $free = @(0..15 | Where-Object { $GS.t48.b[$_] -eq 0 }); if (-not $free) { return }
    $GS.t48.b[$free[$rnd.Next($free.Count)]] = $(if ($rnd.Next(10) -eq 0) { 4 } else { 2 })
}
function T48-Render {
    for ($i = 0; $i -lt 16; $i++) {
        $v = $GS.t48.b[$i]; $cell = $GS.t48.cells[$i]; $col = $T48Colors[$v]; if (-not $col) { $col = @('#3C3A32', 1) }
        $cell.Background = Br $col[0] $col[1]; $tx = $cell.Child; $tx.Text = $(if ($v) { [string]$v } else { '' })
        $tx.Foreground = Br $(if ($v -le 4) { '#776E65' } else { '#FFFFFF' }); $tx.FontSize = $(if ($v -ge 1024) { 19 } elseif ($v -ge 128) { 22 } else { 26 })
    }
    $best = [math]::Max([double]$GS.t48.score, $(if ($null -ne (Get-Best '2048')) { Get-Best '2048' } else { 0 }))
    $script:t48Score.Text = "Score $($GS.t48.score) · record $([int]$best)"
}
function T48-Move([string]$dir) {
    $t48 = $GS.t48; if ($t48.over) { return }
    $tiles = $t48.b; $moved = $false
    for ($k = 0; $k -lt 4; $k++) {
        $idx = switch ($dir) { 'L' { @(($k * 4), ($k * 4 + 1), ($k * 4 + 2), ($k * 4 + 3)) } 'R' { @(($k * 4 + 3), ($k * 4 + 2), ($k * 4 + 1), ($k * 4)) } 'U' { @($k, (4 + $k), (8 + $k), (12 + $k)) } default { @((12 + $k), (8 + $k), (4 + $k), $k) } }
        $vals = @($idx | ForEach-Object { $tiles[$_] } | Where-Object { $_ -ne 0 })
        $out = New-Object System.Collections.Generic.List[int]; $j = 0
        while ($j -lt $vals.Count) {
            if ($j + 1 -lt $vals.Count -and $vals[$j] -eq $vals[$j + 1]) { $nv = $vals[$j] * 2; $out.Add($nv); $t48.score += $nv; if ($nv -eq 2048 -and -not $t48.won) { $t48.won = $true; $script:t48Status.Text = '2048 ! Bravo, tu peux continuer.'; Confetti 40; Reply '2048 !' 'Incroyable' 4 'wow' }; $j += 2 }
            else { $out.Add($vals[$j]); $j++ }
        }
        while ($out.Count -lt 4) { $out.Add(0) }
        for ($j = 0; $j -lt 4; $j++) { if ($tiles[$idx[$j]] -ne $out[$j]) { $moved = $true; $tiles[$idx[$j]] = $out[$j] } }
    }
    if (-not $moved) { return }
    T48-Spawn; T48-Render
    # partie finie ?
    $canMove = @(0..15 | Where-Object { $tiles[$_] -eq 0 }).Count -gt 0
    if (-not $canMove) { for ($i = 0; $i -lt 16; $i++) { if (($i % 4 -lt 3 -and $tiles[$i] -eq $tiles[$i + 1]) -or ($i -lt 12 -and $tiles[$i] -eq $tiles[$i + 4])) { $canMove = $true; break } } }
    if (-not $canMove) {
        $t48.over = $true; $rec = Set-Best '2048' $t48.score
        $script:t48Status.Text = "Plus de coups possibles ! Score : $($t48.score)" + $(if ($rec) { ' · record !' } else { '' })
        if ($rec) { Confetti 30 }; T48-Render
    }
}

# ---- Pendu ----
$PenduWords = @('CHAT', 'MAISON', 'MUSIQUE', 'ORDINATEUR', 'CLAVIER', 'GUITARE', 'PLANETE', 'ETOILE', 'GALAXIE', 'FUSEE', 'ROBOT', 'DRAGON', 'CHATEAU', 'FROMAGE', 'BAGUETTE',
    'CROISSANT', 'MONTAGNE', 'RIVIERE', 'OCEAN', 'BALEINE', 'DAUPHIN', 'PAPILLON', 'TORTUE', 'GIRAFE', 'ELEPHANT', 'KANGOUROU', 'PINGOUIN', 'CHOCOLAT', 'BONBON', 'GATEAU',
    'VOITURE', 'AVION', 'BATEAU', 'VELO', 'TRAIN', 'HELICOPTERE', 'SOLEIL', 'NUAGE', 'ORAGE', 'ARCENCIEL', 'HIVER', 'PRINTEMPS', 'AUTOMNE', 'VACANCES', 'PLAGE',
    'FORET', 'JARDIN', 'FENETRE', 'TELEPHONE', 'CAMERA', 'MANETTE', 'CONSOLE', 'PIXEL', 'SORCIER', 'PIRATE', 'TRESOR', 'CHEVALIER', 'PRINCESSE', 'VAMPIRE', 'FANTOME',
    'CITROUILLE', 'SAPIN', 'CADEAU', 'FLOCON', 'BONHOMME', 'LUNETTES', 'PARAPLUIE', 'BIBLIOTHEQUE', 'DICTIONNAIRE', 'ANANAS', 'FRAMBOISE', 'PASTEQUE', 'SANDWICH', 'PIZZA', 'KARATE')
function Build-Pendu {
    Add-ModeRow 'pendu'
    if ($GS.modes.pendu -eq '2j' -and -not $GS.penduWord2) {
        $null = Game-Status 'Joueur 1 : écris un mot secret' 15
        $null = Game-Small 'Joueur 2, ne regarde pas l''écran !'
        $pbx = New-Object System.Windows.Controls.PasswordBox; $pbx.Height = 40; $pbx.FontSize = 20; $pbx.Margin = New-Object System.Windows.Thickness(0, 14, 0, 8); $pbx.Padding = New-Object System.Windows.Thickness(12, 0, 12, 0)
        $pbx.VerticalContentAlignment = 'Center'; $pbx.BorderThickness = New-Object System.Windows.Thickness(0); $pbx.Background = Br '#FFFFFF' 0.08; $pbx.Foreground = $textBr; $pbx.CaretBrush = $textBr
        $script:penduPwd = $pbx; $null = $script:gBody.Children.Add($pbx)
        $script:penduErr = Game-Small ''
        $go = { $wd = (Remove-Accents $script:penduPwd.Password).ToUpper() -replace '[^A-Z]', ''
            if ($wd.Length -lt 2) { $script:penduErr.Text = 'Écris un mot d''au moins 2 lettres.'; return }
            $GS.penduWord2 = $wd; Game-Tab 'pendu' }
        $pbx.Add_KeyDown({ param($s2, $e2) if ($e2.Key -eq 'Return') { $e2.Handled = $true; $wd = (Remove-Accents $script:penduPwd.Password).ToUpper() -replace '[^A-Z]', ''
                if ($wd.Length -lt 2) { $script:penduErr.Text = 'Écris un mot d''au moins 2 lettres.'; return }; $GS.penduWord2 = $wd; Game-Tab 'pendu' } })
        $null = Game-Again 'Valider le mot' $go
        $pbx.Focus() | Out-Null
        return
    }
    $word = if ($GS.modes.pendu -eq '2j') { $GS.penduWord2 } else { $PenduWords[$rnd.Next($PenduWords.Count)] }
    $GS.penduWord2 = $null
    $GS.pd = @{ word = $word; found = New-Object 'System.Collections.Generic.HashSet[char]'; wrong = 0; over = $false; keys = @{} }
    $cvs = New-GameCanvas 170 120; $script:penduCv = $cvs
    $script:penduWord = Game-Status '' 26
    $script:penduWord.FontFamily = New-Object System.Windows.Media.FontFamily 'Consolas'
    $script:penduMsg = Game-Small "8 erreurs maximum · tape les lettres au clavier"
    $kb = New-Object System.Windows.Controls.WrapPanel; $kb.HorizontalAlignment = 'Center'; $kb.Margin = New-Object System.Windows.Thickness(0, 8, 0, 0); $kb.MaxWidth = 340
    foreach ($ltr in [char[]]'AZERTYUIOPQSDFGHJKLMWXCVBN') {
        $kbt = New-Object System.Windows.Controls.Border; $kbt.Width = 30; $kbt.Height = 32; $kbt.CornerRadius = New-Object System.Windows.CornerRadius(8); $kbt.Margin = New-Object System.Windows.Thickness(2)
        $kbt.Background = Br '#FFFFFF' 0.08; $kbt.Cursor = 'Hand'; $kbt.Tag = [string]$ltr
        $kt = New-TextBlockG ([string]$ltr) 14 'SemiBold'; $kt.HorizontalAlignment = 'Center'; $kt.VerticalAlignment = 'Center'; $kbt.Child = $kt
        $kbt.Add_MouseLeftButtonUp({ param($s2, $e2) Pendu-Guess ([string]$s2.Tag) })
        $GS.pd.keys[[string]$ltr] = $kbt; $null = $kb.Children.Add($kbt)
    }
    $null = $script:gBody.Children.Add($kb)
    $null = Game-Again $(if ($GS.modes.pendu -eq '2j') { 'Nouveau mot (joueur 1)' } else { 'Nouveau mot' }) { Game-Tab 'pendu' }
    Pendu-Render
    $script:gameKeys = { param($k) if ($k -match '^[A-Z]$') { Pendu-Guess $k; return $true }; $false }
}
function Pendu-Render {
    $pd = $GS.pd
    $script:penduWord.Text = (($pd.word.ToCharArray() | ForEach-Object { if ($pd.found.Contains($_) -or $pd.over) { [string]$_ } else { '_' } }) -join ' ')
    $cvs = $script:penduCv; $cvs.Children.Clear()
    $ln = { param($x1, $y1, $x2, $y2) $l = New-Object System.Windows.Shapes.Line; $l.X1 = $x1; $l.Y1 = $y1; $l.X2 = $x2; $l.Y2 = $y2; $l.Stroke = $textBr; $l.StrokeThickness = 3; $l.StrokeStartLineCap = 'Round'; $l.StrokeEndLineCap = 'Round'; $null = $script:penduCv.Children.Add($l) }
    $wr = $pd.wrong
    if ($wr -ge 1) { & $ln 20 110 90 110; & $ln 45 110 45 12 }
    if ($wr -ge 2) { & $ln 45 12 110 12; & $ln 110 12 110 26 }
    if ($wr -ge 3) { $hd = New-Object System.Windows.Shapes.Ellipse; $hd.Width = 20; $hd.Height = 20; $hd.Stroke = $textBr; $hd.StrokeThickness = 3; Put $hd 100 26; $null = $cvs.Children.Add($hd) }
    if ($wr -ge 4) { & $ln 110 46 110 76 }
    if ($wr -ge 5) { & $ln 110 54 96 68 }
    if ($wr -ge 6) { & $ln 110 54 124 68 }
    if ($wr -ge 7) { & $ln 110 76 98 96 }
    if ($wr -ge 8) { & $ln 110 76 122 96 }
}
function Pendu-Guess([string]$ltr) {
    $pd = $GS.pd; if (-not $pd -or $pd.over) { return }
    $ch1 = [char]$ltr; $kbt = $pd.keys[$ltr]; if ($kbt -and $kbt.Tag -eq 'used') { return }
    if ($kbt) { $kbt.Tag = 'used'; $kbt.Cursor = 'Arrow' }
    if ($pd.word.Contains($ltr)) {
        $null = $pd.found.Add($ch1); if ($kbt) { $kbt.Background = Br '#4CD964' 0.35 }
        if (@($pd.word.ToCharArray() | Where-Object { -not $pd.found.Contains($_) }).Count -eq 0) {
            $pd.over = $true; $script:penduMsg.Text = 'Trouvé ! Bravo.'; Confetti 25
            Reply 'Trouvé !' $pd.word 4 $(if ($GS.modes.pendu -eq 'nyx') { 'wow' } else { 'happy' })
        }
    } else {
        $pd.wrong++; if ($kbt) { $kbt.Background = Br '#FF4D6D' 0.3; $kbt.Opacity = 0.6 }
        $script:penduMsg.Text = "$(8 - $pd.wrong) erreur(s) restante(s)"
        if ($pd.wrong -ge 8) { $pd.over = $true; $script:penduMsg.Text = "Perdu ! Le mot était $($pd.word)."; Reply 'Pendu !' "C'était $($pd.word)" 4 'confused' }
    }
    Pendu-Render
}

# ---- Puissance 4 ----
function Build-P4 {
    Add-ModeRow 'p4'
    if ($GS.modes.p4 -eq 'nyx') { Add-LevelRow 'p4' @(@('facile', 'Facile'), @('normal', 'Normal'), @('difficile', 'Difficile')) }
    $GS.p4 = @{ b = New-Object char[] 42; turn = 'X'; over = $false; busy = $false }
    for ($i = 0; $i -lt 42; $i++) { $GS.p4.b[$i] = '.' }
    $script:p4Status = Game-Status ''
    $cs = 40; $cvs = New-GameCanvas (7 * $cs + 8) (6 * $cs + 8); $script:p4Cv = $cvs
    $cvs.Background = Br $T.Accent 0.18; $cvs.Cursor = 'Hand'
    for ($r = 0; $r -lt 6; $r++) { for ($c = 0; $c -lt 7; $c++) { $hole = New-Object System.Windows.Shapes.Ellipse; $hole.Width = $cs - 8; $hole.Height = $cs - 8; $hole.Fill = Br '#000000' 0.35; Put $hole (4 + $c * $cs + 4) (4 + $r * $cs + 4); $null = $cvs.Children.Add($hole) } }
    $cvs.Add_MouseLeftButtonUp({ param($s2, $e2) $px = $e2.GetPosition($s2).X; P4-Play ([int][math]::Floor(($px - 4) / 40)) })
    $script:p4Score = Game-Small ''
    if (-not $GS.p4score -or $GS.p4mode -ne $GS.modes.p4) { $GS.p4score = @{ X = 0; O = 0 }; $GS.p4mode = $GS.modes.p4 }
    $null = Game-Again 'Nouvelle partie' { Game-Tab 'p4' }
    P4-Status
}
function P4-Names { if ($GS.modes.p4 -eq 'nyx') { @{ X = 'Toi'; O = $T.Name } } else { @{ X = 'Rouge'; O = 'Jaune' } } }
function P4-Status {
    $nm = P4-Names
    if (-not $GS.p4.over) { $script:p4Status.Text = $(if ($GS.modes.p4 -eq 'nyx') { if ($GS.p4.turn -eq 'X') { 'À toi (rouge) : clique sur une colonne' } else { "$($T.Name) réfléchit…" } } else { "Au tour de $($nm[[string]$GS.p4.turn])" }) }
    $script:p4Score.Text = "$($nm.X) $($GS.p4score.X)  ·  $($nm.O) $($GS.p4score.O)"
}
function P4-Win($b, [char]$pl) {
    for ($r = 0; $r -lt 6; $r++) { for ($c = 0; $c -lt 7; $c++) {
            foreach ($dv in @(@(0, 1), @(1, 0), @(1, 1), @(1, -1))) {
                $ok = $true; $cells = @()
                for ($k = 0; $k -lt 4; $k++) { $rr = $r + $dv[0] * $k; $cc = $c + $dv[1] * $k; if ($rr -lt 0 -or $rr -ge 6 -or $cc -lt 0 -or $cc -ge 7 -or $b[$rr * 7 + $cc] -ne $pl) { $ok = $false; break }; $cells += ($rr * 7 + $cc) }
                if ($ok) { return , $cells }
            } } }
    $null
}
function P4-Drop([int]$col, [char]$pl) {
    $b = $GS.p4.b; $row = -1
    for ($r = 5; $r -ge 0; $r--) { if ($b[$r * 7 + $col] -eq '.') { $row = $r; break } }
    if ($row -lt 0) { return $false }
    $b[$row * 7 + $col] = $pl
    $disc = New-Object System.Windows.Shapes.Ellipse; $disc.Width = 32; $disc.Height = 32; $disc.Fill = Br $(if ($pl -eq 'X') { '#FF4D6D' } else { '#FFD24A' })
    Put $disc (8 + $col * 40) (8 + $row * 40); $tf = New-Object System.Windows.Media.TranslateTransform(0, (-40 * ($row + 1))); $disc.RenderTransform = $tf
    $null = $script:p4Cv.Children.Add($disc)
    $bo = New-Object System.Windows.Media.Animation.BounceEase; $bo.Bounces = 1; $bo.Bounciness = 4; $bo.EasingMode = 'EaseOut'
    Anim $tf $P.TY 0 (220 + 45 * $row) $bo
    $true
}
function P4-After([char]$pl) {
    $win4 = P4-Win $GS.p4.b $pl
    if ($win4) {
        $GS.p4.over = $true; $GS.p4score[[string]$pl]++
        foreach ($ci in $win4) { $hl = New-Object System.Windows.Shapes.Ellipse; $hl.Width = 32; $hl.Height = 32; $hl.Stroke = Br '#FFFFFF'; $hl.StrokeThickness = 3; Put $hl (8 + ($ci % 7) * 40) (8 + [math]::Floor($ci / 7) * 40); $null = $script:p4Cv.Children.Add($hl) }
        $nm = P4-Names; $script:p4Status.Text = $(if ($GS.modes.p4 -eq 'nyx') { if ($pl -eq 'X') { 'Bravo, tu as gagné !' } else { "$($T.Name) a gagné !" } } else { "$($nm[[string]$pl]) a gagné !" })
        if ($GS.modes.p4 -eq 'nyx') { Reply $(if ($pl -eq 'X') { 'Bien joué !' } else { 'Puissance 4 !' }) 'Une revanche ?' 4 $(if ($pl -eq 'X') { 'wow' } else { 'happy' }) }
        if ($pl -eq 'X' -or $GS.modes.p4 -eq '2j') { Confetti 25 }
        P4-Status; return $true
    }
    if (-not ($GS.p4.b -contains [char]'.')) { $GS.p4.over = $true; $script:p4Status.Text = 'Match nul !'; P4-Status; return $true }
    $false
}
function P4-Play([int]$col) {
    $p4 = $GS.p4; if ($p4.over -or $p4.busy -or $col -lt 0 -or $col -gt 6) { return }
    if ($GS.modes.p4 -eq 'nyx' -and $p4.turn -ne 'X') { return }
    if (-not (P4-Drop $col $p4.turn)) { return }
    if (P4-After $p4.turn) { return }
    $p4.turn = if ($p4.turn -eq 'X') { [char]'O' } else { [char]'X' }
    P4-Status
    if ($GS.modes.p4 -eq 'nyx') {
        $p4.busy = $true
        $t2 = New-Object System.Windows.Threading.DispatcherTimer; $t2.Interval = [TimeSpan]::FromMilliseconds(450 + $rnd.Next(300))
        $t2.Add_Tick({ param($s2, $e2) $s2.Stop()
                if (-not $GS.p4 -or $GS.p4.over) { return }
                $depth = switch ($GS.lv.p4) { 'facile' { 2 } 'difficile' { 7 } default { 4 } }
                $mv = -1
                if ($GS.lv.p4 -eq 'facile' -and $rnd.Next(10) -lt 3) { $free = @(0..6 | Where-Object { $GS.p4.b[$_] -eq '.' }); $mv = $free[$rnd.Next($free.Count)] }
                else { $mv = [NyxC4]::Best((-join $GS.p4.b), $depth) }
                $null = P4-Drop $mv ([char]'O'); $GS.p4.busy = $false
                if (P4-After ([char]'O')) { return }
                $GS.p4.turn = [char]'X'; P4-Status })
        $t2.Start()
    }
}

# ---- Bataille navale ----
$NavalShips = @(4, 3, 3, 2, 2)
function New-Fleet {
    # ship[i] = numéro du bateau (0 = eau) ; cells[id] = cases du bateau ; left[id] = cases encore intactes
    $fl = @{ ship = New-Object int[] 64; shot = New-Object bool[] 64; hits = 0; cells = @{}; left = @{} }
    $id = 1
    foreach ($len in $NavalShips) {
        for ($try = 0; $try -lt 500; $try++) {
            $hz = $rnd.Next(2) -eq 0
            $x0 = $rnd.Next($(if ($hz) { 9 - $len } else { 8 })); $y0 = $rnd.Next($(if ($hz) { 8 } else { 9 - $len }))
            $cl = New-Object System.Collections.Generic.List[int]; $free = $true
            for ($k = 0; $k -lt $len; $k++) { $ix = if ($hz) { $y0 * 8 + $x0 + $k } else { ($y0 + $k) * 8 + $x0 }; if ($fl.ship[$ix] -ne 0) { $free = $false; break }; $cl.Add($ix) }
            if ($free) { foreach ($ix in $cl) { $fl.ship[$ix] = $id }; $fl.cells[$id] = $cl; $fl.left[$id] = $len; break }
        }
        $id++
    }
    $fl
}
function Build-Naval {
    Add-ModeRow 'naval'
    $GS.nv = @{ fleets = @((New-Fleet), (New-Fleet)); turn = 0; over = $false; busy = $false; grids = @(); ai = New-Object System.Collections.Generic.List[int] }
    $script:nvStatus = Game-Status ''
    $row = New-Object System.Windows.Controls.StackPanel; $row.Orientation = 'Horizontal'; $row.HorizontalAlignment = 'Center'
    $names = if ($GS.modes.naval -eq 'nyx') { @('Ta flotte', "Flotte de $($T.Name)") } else { @('Flotte du joueur 1', 'Flotte du joueur 2') }
    for ($fi = 0; $fi -lt 2; $fi++) {
        $col = New-Object System.Windows.Controls.StackPanel; $col.Margin = New-Object System.Windows.Thickness(8, 0, 8, 0)
        $lb = New-TextBlockG $names[$fi] 12 'SemiBold' $subBr; $lb.HorizontalAlignment = 'Center'; $lb.Margin = New-Object System.Windows.Thickness(0, 0, 0, 4); $null = $col.Children.Add($lb)
        $grid = New-Object System.Windows.Controls.Primitives.UniformGrid; $grid.Rows = 8; $grid.Columns = 8; $grid.Width = 152; $grid.Height = 152
        $cellsF = New-Object System.Collections.Generic.List[object]
        for ($i = 0; $i -lt 64; $i++) {
            $cell = New-Object System.Windows.Controls.Border; $cell.CornerRadius = New-Object System.Windows.CornerRadius(3); $cell.Margin = New-Object System.Windows.Thickness(1); $cell.Tag = "$fi|$i"
            $tx = New-TextBlockG '' 11 'Bold'; $tx.HorizontalAlignment = 'Center'; $tx.VerticalAlignment = 'Center'; $cell.Child = $tx
            $cell.Add_MouseLeftButtonUp({ param($s2, $e2)
                    try { $pr = ([string]$s2.Tag).Split('|'); Naval-Shoot ([int]$pr[0]) ([int]$pr[1]) $false }
                    catch { Log "Bataille navale : $_ $($_.ScriptStackTrace)"; $script:nvStatus.Text = "Oups : $_" } })
            $null = $grid.Children.Add($cell); $cellsF.Add($cell)
        }
        $GS.nv.grids += , $cellsF
        $null = $col.Children.Add($grid); $null = $row.Children.Add($col)
    }
    $null = $script:gBody.Children.Add($row)
    $null = Game-Small 'Bateaux : 4, 3, 3, 2 et 2 cases. Un tir chacun son tour.'
    $null = Game-Again 'Nouvelle partie' { Game-Tab 'naval' }
    for ($fi = 0; $fi -lt 2; $fi++) { for ($i = 0; $i -lt 64; $i++) { Naval-Show $fi $i } }
    Naval-Status
}
function Naval-Status {
    $nv = $GS.nv; if ($nv.over) { return }
    $tgt = 1 - $nv.turn
    $script:nvStatus.Text = if ($GS.modes.naval -eq 'nyx') { if ($nv.turn -eq 0) { "À toi : tire sur la flotte de $($T.Name) (à droite)" } else { "$($T.Name) vise…" } } else { "Joueur $($nv.turn + 1) : tire sur la flotte du joueur $(2 - $nv.turn)" }
    for ($fi = 0; $fi -lt 2; $fi++) {
        $clickable = $fi -eq $tgt -and -not ($GS.modes.naval -eq 'nyx' -and $nv.turn -eq 1)
        foreach ($cell in $nv.grids[$fi]) { $cell.Cursor = $(if ($clickable) { 'Hand' } else { 'Arrow' }) }
    }
}
function Naval-Show([int]$fi, [int]$ci) {
    $flt = $GS.nv.fleets[$fi]; $cell = $GS.nv.grids[$fi][$ci]; $tx = $cell.Child
    $own = $GS.modes.naval -eq 'nyx' -and $fi -eq 0
    $shipId = $flt.ship[$ci]
    if ($flt.shot[$ci] -and $shipId) {
        $isSunk = $flt.left[$shipId] -le 0
        $cell.Background = Br '#FF4D6D' $(if ($isSunk) { 0.9 } else { 0.5 }); $tx.Text = [string][char]0x2715; $tx.Foreground = Br '#FFFFFF'
    } elseif ($flt.shot[$ci]) { $cell.Background = Br '#FFFFFF' 0.03; $tx.Text = [string][char]0x2022; $tx.Foreground = $subBr }
    elseif ($own -and $shipId) { $cell.Background = Br $T.Accent 0.45; $tx.Text = '' }
    else { $cell.Background = Br '#5AA9FF' 0.14; $tx.Text = '' }
}
function Naval-Shoot([int]$fi, [int]$ci, [bool]$byNyx) {
    $nv = $GS.nv; if (-not $nv -or $nv.over) { return $false }
    if (-not $byNyx) { if ($fi -ne (1 - $nv.turn) -or ($GS.modes.naval -eq 'nyx' -and $nv.turn -ne 0) -or $nv.busy) { return $false } }
    $flt = $nv.fleets[$fi]; if ($flt.shot[$ci]) { return $false }
    $flt.shot[$ci] = $true; $shipId = $flt.ship[$ci]
    if ($shipId) {
        $flt.hits++; $flt.left[$shipId] = $flt.left[$shipId] - 1
        $isSunk = $flt.left[$shipId] -le 0
        if ($isSunk) { foreach ($sc in $flt.cells[$shipId]) { Naval-Show $fi $sc } } else { Naval-Show $fi $ci }
        if ($byNyx) { if ($isSunk) { foreach ($sc in $flt.cells[$shipId]) { $null = $nv.ai.Remove($sc) } } else { $nv.ai.Add($ci) } }
        $msg = if ($isSunk) { 'Coulé !' } else { 'Touché !' }
    } else { Naval-Show $fi $ci; $msg = 'Dans l''eau.' }
    if ($flt.hits -ge 14) {
        $nv.over = $true
        $script:nvStatus.Text = if ($GS.modes.naval -eq 'nyx') { if ($byNyx) { "$($T.Name) a coulé toute ta flotte !" } else { 'Bravo, toute la flotte est coulée !' } } else { "Le joueur $($nv.turn + 1) a gagné !" }
        for ($ff = 0; $ff -lt 2; $ff++) { for ($k = 0; $k -lt 64; $k++) { if ($nv.fleets[$ff].ship[$k] -and -not $nv.fleets[$ff].shot[$k]) { $nv.grids[$ff][$k].Background = Br $T.Accent 0.3 } } }
        if (-not $byNyx) { Confetti 30 }
        if ($GS.modes.naval -eq 'nyx') { Reply $(if ($byNyx) { 'Victoire navale !' } else { 'Bien visé !' }) 'Une revanche ?' 4 $(if ($byNyx) { 'happy' } else { 'wow' }) }
        return $true
    }
    $nv.turn = 1 - $nv.turn; Naval-Status
    $script:nvStatus.Text = "$msg  " + $script:nvStatus.Text
    if ($GS.modes.naval -eq 'nyx' -and $nv.turn -eq 1) {
        $nv.busy = $true
        $t2 = New-Object System.Windows.Threading.DispatcherTimer; $t2.Interval = [TimeSpan]::FromMilliseconds(600 + $rnd.Next(400))
        $t2.Add_Tick({ param($s2, $e2) $s2.Stop(); Naval-NyxTurn })
        $t2.Start()
    }
    $true
}
function Naval-NyxTurn {
    $nv = $GS.nv; if (-not $nv -or $nv.over) { return }
    try {
        $nv.busy = $false
        $pick = [int](Naval-AiPick)
        if (-not (Naval-Shoot 0 $pick $true)) {
            # sécurité : si le coup choisi n'est pas valide, Nyx tire sur la première case libre
            for ($k = 0; $k -lt 64; $k++) { if (-not $nv.fleets[0].shot[$k]) { $null = Naval-Shoot 0 $k $true; break } }
        }
    } catch {
        Log "Bataille navale (Nyx) : $_ $($_.ScriptStackTrace)"
        $nv.busy = $false; $nv.turn = 0; Naval-Status
    }
}
function Naval-AiPick {
    # chasse : autour des touches non coulées, sinon au hasard en damier
    $flt = $GS.nv.fleets[0]; $hitList = @($GS.nv.ai)
    $cand = New-Object System.Collections.Generic.List[int]
    if ($hitList.Count -ge 2) {
        $hz = [math]::Floor($hitList[0] / 8) -eq [math]::Floor($hitList[1] / 8)
        foreach ($h in $hitList) {
            $hx = $h % 8; $hy = [math]::Floor($h / 8)
            $nbs = if ($hz) { @(($hx - 1), $hy, ($hx + 1), $hy) } else { @($hx, ($hy - 1), $hx, ($hy + 1)) }
            for ($q = 0; $q -lt 4; $q += 2) { $nx = $nbs[$q]; $ny = $nbs[$q + 1]; if ($nx -ge 0 -and $nx -lt 8 -and $ny -ge 0 -and $ny -lt 8) { $ix = $ny * 8 + $nx; if (-not $flt.shot[$ix]) { $cand.Add($ix) } } }
        }
    }
    if ($cand.Count -eq 0 -and $hitList.Count -ge 1) {
        foreach ($h in $hitList) {
            $hx = $h % 8; $hy = [math]::Floor($h / 8)
            $nbs = @(($hx - 1), $hy, ($hx + 1), $hy, $hx, ($hy - 1), $hx, ($hy + 1))
            for ($q = 0; $q -lt 8; $q += 2) { $nx = $nbs[$q]; $ny = $nbs[$q + 1]; if ($nx -ge 0 -and $nx -lt 8 -and $ny -ge 0 -and $ny -lt 8) { $ix = $ny * 8 + $nx; if (-not $flt.shot[$ix]) { $cand.Add($ix) } } }
        }
    }
    if ($cand.Count -gt 0) { return $cand[$rnd.Next($cand.Count)] }
    $freeL = New-Object System.Collections.Generic.List[int]
    for ($k = 0; $k -lt 64; $k++) { if (-not $flt.shot[$k] -and ((($k % 8) + [math]::Floor($k / 8)) % 2 -eq 0)) { $freeL.Add($k) } }
    if ($freeL.Count -eq 0) { for ($k = 0; $k -lt 64; $k++) { if (-not $flt.shot[$k]) { $freeL.Add($k) } } }
    $freeL[$rnd.Next($freeL.Count)]
}

# ---- Pong ----
function Build-Pong {
    Add-ModeRow 'pong'
    if ($GS.modes.pong -eq 'nyx') { Add-LevelRow 'pong' @(@('facile', 'Facile'), @('normal', 'Normal'), @('difficile', 'Difficile')) }
    $script:pgStatus = Game-Status 'Espace pour lancer'
    $cvs = New-GameCanvas 340 210
    $mid = New-Object System.Windows.Shapes.Line; $mid.X1 = 170; $mid.X2 = 170; $mid.Y1 = 0; $mid.Y2 = 210; $mid.Stroke = Br '#FFFFFF' 0.15; $mid.StrokeThickness = 2; $mid.StrokeDashArray = (Dash-Array 4 4); $null = $cvs.Children.Add($mid)
    $sl = New-TextBlockG '0' 28 'Bold' (Br '#FFFFFF' 0.25); Put $sl 130 6; $null = $cvs.Children.Add($sl)
    $sr = New-TextBlockG '0' 28 'Bold' (Br '#FFFFFF' 0.25); Put $sr 194 6; $null = $cvs.Children.Add($sr)
    $pl = New-Rect 7 44 $accent 3.5; $null = $cvs.Children.Add($pl)
    $pr = New-Rect 7 44 $(if ($GS.modes.pong -eq 'nyx') { Br '#FFFFFF' 0.9 } else { Br '#FFD24A' }) 3.5; $null = $cvs.Children.Add($pr)
    $ball = New-Object System.Windows.Shapes.Ellipse; $ball.Width = 9; $ball.Height = 9; $ball.Fill = Br '#FFFFFF'; $null = $cvs.Children.Add($ball)
    $GS.pg = @{ ly = 83; ry = 83; bx = 165; by = 100; vx = 0; vy = 0; sl = 0; sr = 0; run = $false; over = $false; serve = 1; sw = [System.Diagnostics.Stopwatch]::StartNew(); last = 0.0; aiErr = 0.0
        elL = $pl; elR = $pr; elB = $ball; txL = $sl; txR = $sr }
    $null = Game-Small $(if ($GS.modes.pong -eq 'nyx') { 'Z/W et S (ou flèches) pour ta raquette · 7 points pour gagner' } else { 'Gauche : Z/W et S · Droite : flèches · 7 points pour gagner' })
    $null = Game-Again 'Nouvelle partie' { Game-Tab 'pong' }
    Pong-Draw
    $script:gameKeys = { param($k)
        if ($k -eq 'Space') { if ($GS.pg.over) { Game-Tab 'pong' } elseif (-not $GS.pg.run) { Pong-Serve }; return $true }
        (Key-Is $k @('Up', 'Down', 'W', 'Z', 'S')) }
    Game-Loop 15 { Pong-Tick }
}
function Pong-Draw { $pg = $GS.pg; Put $pg.elL 10 $pg.ly; Put $pg.elR 323 $pg.ry; Put $pg.elB ($pg.bx - 4.5) ($pg.by - 4.5) }
function Pong-Serve {
    $pg = $GS.pg; $pg.bx = 170; $pg.by = 105; $ang = ($rnd.NextDouble() - 0.5) * 0.9
    $pg.vx = 230 * [math]::Cos($ang) * $pg.serve; $pg.vy = 230 * [math]::Sin($ang); $pg.run = $true; $script:pgStatus.Text = ''
}
function Pong-Tick {
    $pg = $GS.pg; if (-not $pg) { return }
    $now = $pg.sw.Elapsed.TotalSeconds; $dt = [math]::Min(0.05, $now - $pg.last); $pg.last = $now
    $kd = $script:keysDown; $sp = 300 * $dt
    $two = $GS.modes.pong -eq '2j'
    $up = $kd.Contains('W') -or $kd.Contains('Z') -or (-not $two -and $kd.Contains('Up')); $dn = $kd.Contains('S') -or (-not $two -and $kd.Contains('Down'))
    if ($up) { $pg.ly -= $sp }; if ($dn) { $pg.ly += $sp }
    if ($two) { if ($kd.Contains('Up')) { $pg.ry -= $sp }; if ($kd.Contains('Down')) { $pg.ry += $sp } }
    elseif ($pg.run) {
        # Nyx suit la balle, avec une vitesse et une précision selon le niveau
        $aiSp = switch ($GS.lv.pong) { 'facile' { 150 } 'difficile' { 330 } default { 220 } }
        $target = if ($pg.vx -gt 0) { $pg.by + $pg.aiErr } else { 105 }
        $dy = $target - ($pg.ry + 22); $mv = [math]::Min([math]::Abs($dy), $aiSp * $dt); $pg.ry += [math]::Sign($dy) * $mv
    }
    $pg.ly = [math]::Max(0, [math]::Min(166, $pg.ly)); $pg.ry = [math]::Max(0, [math]::Min(166, $pg.ry))
    if ($pg.run) {
        $pg.bx += $pg.vx * $dt; $pg.by += $pg.vy * $dt
        if ($pg.by -lt 4.5) { $pg.by = 4.5; $pg.vy = [math]::Abs($pg.vy) }
        if ($pg.by -gt 205.5) { $pg.by = 205.5; $pg.vy = - [math]::Abs($pg.vy) }
        foreach ($side in 'L', 'R') {
            $px = if ($side -eq 'L') { 17 } else { 323 }; $py = if ($side -eq 'L') { $pg.ly } else { $pg.ry }
            $hit = if ($side -eq 'L') { $pg.vx -lt 0 -and $pg.bx - 4.5 -le $px -and $pg.bx -gt 8 } else { $pg.vx -gt 0 -and $pg.bx + 4.5 -ge $px -and $pg.bx -lt 332 }
            if ($hit -and $pg.by -ge $py - 4 -and $pg.by -le $py + 48) {
                $off = (($pg.by - ($py + 22)) / 26); $spd = [math]::Min(560, [math]::Sqrt($pg.vx * $pg.vx + $pg.vy * $pg.vy) * 1.06)
                $ang = $off * 1.0; $dir = if ($side -eq 'L') { 1 } else { -1 }
                $pg.vx = $dir * $spd * [math]::Cos($ang); $pg.vy = $spd * [math]::Sin($ang)
                $pg.bx = $px + $dir * 4.6
                $pg.aiErr = ($rnd.NextDouble() - 0.5) * $(switch ($GS.lv.pong) { 'facile' { 70 } 'difficile' { 14 } default { 40 } })
            }
        }
        if ($pg.bx -lt -10 -or $pg.bx -gt 350) {
            if ($pg.bx -lt 0) { $pg.sr++; $pg.serve = -1 } else { $pg.sl++; $pg.serve = 1 }
            $pg.txL.Text = [string]$pg.sl; $pg.txR.Text = [string]$pg.sr; $pg.run = $false; $pg.bx = 170; $pg.by = 105
            if ($pg.sl -ge 7 -or $pg.sr -ge 7) {
                $pg.over = $true; $leftWon = $pg.sl -ge 7
                $script:pgStatus.Text = $(if ($two) { if ($leftWon) { 'Le joueur de gauche gagne !' } else { 'Le joueur de droite gagne !' } } elseif ($leftWon) { 'Tu as gagné !' } else { "$($T.Name) a gagné !" }) + '  ·  Espace pour rejouer'
                if ($leftWon -or $two) { Confetti 25 }
                if (-not $two) { Reply $(if ($leftWon) { 'Bien joué !' } else { 'Gagné !' }) 'Une revanche ?' 4 $(if ($leftWon) { 'wow' } else { 'happy' }) }
            } else { $script:pgStatus.Text = 'Espace pour relancer' }
        }
    }
    Pong-Draw
}

# ---- Snake ----
function Build-Snake {
    $script:snStatus = Game-Status 'Espace pour commencer · flèches ou ZQSD'
    $cvs = New-GameCanvas 324 252; $script:snCv = $cvs
    $best = Get-Best 'snake'
    $script:snScore = Game-Small "Score 0 · record $(if ($null -ne $best) { [int]$best } else { 0 })"
    $null = Game-Again 'Nouvelle partie' { Game-Tab 'snake' }
    $GS.sn = @{ body = New-Object System.Collections.Generic.List[int]; rects = New-Object System.Collections.Generic.List[object]; dir = 'R'; next = 'R'; food = -1; foodEl = $null; score = 0; over = $false; run = $false; ms = 130 }
    foreach ($ix in @((7 * 18 + 6), (7 * 18 + 5), (7 * 18 + 4))) { $GS.sn.body.Add($ix); $rc = New-Rect 16 16 (Br $T.Accent 0.75) 4; $null = $cvs.Children.Add($rc); $GS.sn.rects.Add($rc) }
    $fe = New-Object System.Windows.Shapes.Ellipse; $fe.Width = 12; $fe.Height = 12; $fe.Fill = Br '#FF4D6D'; $null = $cvs.Children.Add($fe); $GS.sn.foodEl = $fe
    Snake-Food; Snake-Draw
    $script:gameKeys = { param($k)
        $sn = $GS.sn
        if ($k -eq 'Space') { if ($sn.over) { Game-Tab 'snake' } elseif (-not $sn.run) { $sn.run = $true; $script:snStatus.Text = ''; Game-Loop $sn.ms { Snake-Step } }; return $true }
        $nd = if (Key-Is $k $KLeft) { 'L' } elseif (Key-Is $k $KRight) { 'R' } elseif (Key-Is $k $KUp) { 'U' } elseif (Key-Is $k $KDown) { 'D' } else { '' }
        if (-not $nd) { return $false }
        $opp = @{ L = 'R'; R = 'L'; U = 'D'; D = 'U' }
        if ($opp[$nd] -ne $sn.dir) { $sn.next = $nd }
        if (-not $sn.run -and -not $sn.over) { $sn.run = $true; $script:snStatus.Text = ''; Game-Loop $sn.ms { Snake-Step } }
        $true }
}
function Snake-Food {
    $sn = $GS.sn; do { $fi = $rnd.Next(18 * 14) } while ($sn.body.Contains($fi))
    $sn.food = $fi; Put $sn.foodEl (($fi % 18) * 18 + 3) ([math]::Floor($fi / 18) * 18 + 3)
}
function Snake-Draw {
    $sn = $GS.sn
    for ($k = 0; $k -lt $sn.body.Count; $k++) { $ix = $sn.body[$k]; Put $sn.rects[$k] (($ix % 18) * 18 + 1) ([math]::Floor($ix / 18) * 18 + 1) }
}
function Snake-Step {
    $sn = $GS.sn; if (-not $sn -or $sn.over) { return }
    $sn.dir = $sn.next; $hd = $sn.body[0]; $hx = $hd % 18; $hy = [math]::Floor($hd / 18)
    switch ($sn.dir) { 'L' { $hx-- } 'R' { $hx++ } 'U' { $hy-- } 'D' { $hy++ } }
    $nh = $hy * 18 + $hx
    if ($hx -lt 0 -or $hx -ge 18 -or $hy -lt 0 -or $hy -ge 14 -or ($sn.body.Contains($nh) -and $nh -ne $sn.body[$sn.body.Count - 1])) {
        $sn.over = $true; Game-StopLoop
        $rec = Set-Best 'snake' $sn.score
        $script:snStatus.Text = "Perdu ! Score : $($sn.score)" + $(if ($rec) { ' · record !' } else { '' }) + '  ·  Espace pour rejouer'
        foreach ($rc in $sn.rects) { $rc.Fill = Br '#FF4D6D' 0.6 }
        if ($rec -and $sn.score -gt 0) { Confetti 25 }
        return
    }
    if ($nh -eq $sn.food) {
        $sn.body.Insert(0, $nh); $rc = New-Rect 16 16 (Br $T.Accent 0.75) 4; $null = $script:snCv.Children.Add($rc); $sn.rects.Insert(0, $rc)
        $sn.score++; $sn.ms = [math]::Max(60, $sn.ms - 3); if ($GS.loop) { $GS.loop.Interval = [TimeSpan]::FromMilliseconds($sn.ms) }
        $best = Get-Best 'snake'; $script:snScore.Text = "Score $($sn.score) · record $([int][math]::Max($sn.score, $(if ($null -ne $best) { $best } else { 0 })))"
        Snake-Food
    } else {
        $sn.body.RemoveAt($sn.body.Count - 1); $sn.body.Insert(0, $nh)
        $tail = $sn.rects[$sn.rects.Count - 1]; $sn.rects.RemoveAt($sn.rects.Count - 1); $sn.rects.Insert(0, $tail)
    }
    $sn.rects[0].Fill = $accent; if ($sn.rects.Count -gt 1) { $sn.rects[1].Fill = Br $T.Accent 0.75 }
    Put $sn.rects[0] (($nh % 18) * 18 + 1) ([math]::Floor($nh / 18) * 18 + 1)
}

# ---- Tetris ----
$TetPieces = @(
    @{ n = 4; c = '#2FE6FF'; p = @(@(0, 1), @(1, 1), @(2, 1), @(3, 1)) },
    @{ n = 2; c = '#FFD24A'; p = @(@(0, 0), @(1, 0), @(0, 1), @(1, 1)) },
    @{ n = 3; c = '#B46BFF'; p = @(@(1, 0), @(0, 1), @(1, 1), @(2, 1)) },
    @{ n = 3; c = '#4CD964'; p = @(@(1, 0), @(2, 0), @(0, 1), @(1, 1)) },
    @{ n = 3; c = '#FF4D6D'; p = @(@(0, 0), @(1, 0), @(1, 1), @(2, 1)) },
    @{ n = 3; c = '#5AA9FF'; p = @(@(0, 0), @(0, 1), @(1, 1), @(2, 1)) },
    @{ n = 3; c = '#FF9F43'; p = @(@(2, 0), @(0, 1), @(1, 1), @(2, 1)) })
function Build-Tetris {
    $script:ttStatus = Game-Status 'Espace pour commencer'
    $row = New-Object System.Windows.Controls.StackPanel; $row.Orientation = 'Horizontal'; $row.HorizontalAlignment = 'Center'
    $frm = New-Object System.Windows.Controls.Border; $frm.Width = 144; $frm.Height = 284; $frm.CornerRadius = New-Object System.Windows.CornerRadius(8); $frm.Background = Br '#FFFFFF' 0.05; $frm.BorderBrush = Br '#FFFFFF' 0.12; $frm.BorderThickness = New-Object System.Windows.Thickness(1)
    $cvs = New-Object System.Windows.Controls.Canvas; $cvs.Width = 140; $cvs.Height = 280; $cvs.Margin = New-Object System.Windows.Thickness(1); $frm.Child = $cvs; $null = $row.Children.Add($frm)
    $side = New-Object System.Windows.Controls.StackPanel; $side.Margin = New-Object System.Windows.Thickness(16, 0, 0, 0); $side.Width = 120
    $null = $side.Children.Add((New-TextBlockG 'Suivante' 12 'SemiBold' $subBr))
    $nx = New-Object System.Windows.Controls.Canvas; $nx.Width = 56; $nx.Height = 40; $nx.Margin = New-Object System.Windows.Thickness(0, 6, 0, 14); $null = $side.Children.Add($nx)
    $info = New-TextBlockG '' 13 'Normal'; $null = $side.Children.Add($info); $script:ttInfo = $info
    $help = New-TextBlockG "$([char]0x2190) $([char]0x2192) déplacer`n$([char]0x2191) tourner`n$([char]0x2193) descendre`nEspace : tout en bas`nP : pause" 11 'Normal' $subBr; $help.Margin = New-Object System.Windows.Thickness(0, 14, 0, 0); $null = $side.Children.Add($help)
    $null = $row.Children.Add($side); $null = $script:gBody.Children.Add($row)
    $null = Game-Again 'Nouvelle partie' { Game-Tab 'tetris' }
    $cells = @(); for ($i = 0; $i -lt 200; $i++) { $rc = New-Rect 13 13 (Br '#FFFFFF' 0.04) 2.5; Put $rc (($i % 10) * 14) ([math]::Floor($i / 10) * 14); $null = $cvs.Children.Add($rc); $cells += , $rc }
    $GS.tt = @{ grid = New-Object int[] 200; shown = New-Object int[] 200; cells = $cells; cur = $null; next = $rnd.Next(7); score = 0; lines = 0; level = 1; over = $false; run = $false; pause = $false; nxCv = $nx }
    for ($i = 0; $i -lt 200; $i++) { $GS.tt.shown[$i] = -1 }
    Tet-Spawn; Tet-Render
    $script:gameKeys = { param($k)
        $tt = $GS.tt
        if (-not $tt.run) { if ($k -eq 'Space' -or $k -eq 'Return') { if ($tt.over) { Game-Tab 'tetris' } else { $tt.run = $true; $script:ttStatus.Text = ''; Tet-Speed } ; return $true }; return $false }
        if ($k -eq 'P') { $tt.pause = -not $tt.pause; $script:ttStatus.Text = $(if ($tt.pause) { 'Pause' } else { '' }); return $true }
        if ($tt.pause -or $tt.over) { return $false }
        if (Key-Is $k $KLeft) { $null = Tet-Try (-1) 0 $false }
        elseif (Key-Is $k $KRight) { $null = Tet-Try 1 0 $false }
        elseif (Key-Is $k $KUp) { Tet-Rotate }
        elseif (Key-Is $k $KDown) { if (Tet-Try 0 1 $false) { $tt.score++ } }
        elseif ($k -eq 'Space') { while (Tet-Try 0 1 $false) { $tt.score += 2 }; Tet-Lock; if ($tt.over) { return $true } }
        else { return $false }
        Tet-Render; $true }
}
function Tet-Cells($cur) { foreach ($pt2 in $cur.p) { , @(($cur.x + $pt2[0]), ($cur.y + $pt2[1])) } }
function Tet-Fits($cur) {
    foreach ($pt2 in $cur.p) { $x = $cur.x + $pt2[0]; $y = $cur.y + $pt2[1]; if ($x -lt 0 -or $x -ge 10 -or $y -ge 20) { return $false }; if ($y -ge 0 -and $GS.tt.grid[$y * 10 + $x] -ne 0) { return $false } }
    $true
}
function Tet-Spawn {
    $tt = $GS.tt; $k = $tt.next; $tt.next = $rnd.Next(7); $pc = $TetPieces[$k]
    # la pièce apparaît dans la grille (le I a sa ligne pleine en haut)
    $tt.cur = @{ k = $k; n = $pc.n; p = @($pc.p | ForEach-Object { , @($_[0], $_[1]) }); x = $(if ($pc.n -eq 2) { 4 } else { 3 }); y = $(if ($pc.n -eq 4) { -1 } else { 0 }) }
    if (-not (Tet-Fits $tt.cur)) { Tet-GameOver }
    # aperçu de la pièce suivante
    $nxp = $TetPieces[$tt.next]; $tt.nxCv.Children.Clear()
    foreach ($pt2 in $nxp.p) { $rc = New-Rect 12 12 (Br $nxp.c) 2.5; Put $rc ($pt2[0] * 13) ($pt2[1] * 13); $null = $tt.nxCv.Children.Add($rc) }
}
function Tet-GameOver {
    $tt = $GS.tt; if ($tt.over) { return }
    $tt.over = $true; $tt.run = $false; Game-StopLoop
    if ($true) {
        $rec = Set-Best 'tetris' $tt.score
        $script:ttStatus.Text = "Partie finie ! Score : $($tt.score)" + $(if ($rec) { ' · record !' } else { '' }) + '  ·  Espace pour rejouer'
        if ($rec -and $tt.score -gt 0) { Confetti 30 }
        Tet-Render
    }
}
function Tet-Try([int]$dx, [int]$dy, [bool]$rot) {
    $cur = $GS.tt.cur; $cand = @{ k = $cur.k; n = $cur.n; p = $cur.p; x = $cur.x + $dx; y = $cur.y + $dy }
    if (Tet-Fits $cand) { $GS.tt.cur = $cand; return $true }
    $false
}
function Tet-Rotate {
    $cur = $GS.tt.cur; if ($cur.n -eq 2) { return }
    $np = @($cur.p | ForEach-Object { , @(($cur.n - 1 - $_[1]), $_[0]) })
    foreach ($kick in 0, -1, 1, -2, 2) { $cand = @{ k = $cur.k; n = $cur.n; p = $np; x = $cur.x + $kick; y = $cur.y }; if (Tet-Fits $cand) { $GS.tt.cur = $cand; return } }
}
function Tet-Lock {
    $tt = $GS.tt; $outTop = $false
    foreach ($c2 in (Tet-Cells $tt.cur)) { if ($c2[1] -ge 0) { $tt.grid[$c2[1] * 10 + $c2[0]] = $tt.cur.k + 1 } else { $outTop = $true } }
    if ($outTop) { Tet-GameOver; return }
    $cleared = 0
    for ($y = 19; $y -ge 0; $y--) {
        $full = $true; for ($x = 0; $x -lt 10; $x++) { if ($tt.grid[$y * 10 + $x] -eq 0) { $full = $false; break } }
        if ($full) {
            for ($yy = $y; $yy -gt 0; $yy--) { for ($x = 0; $x -lt 10; $x++) { $tt.grid[$yy * 10 + $x] = $tt.grid[($yy - 1) * 10 + $x] } }
            for ($x = 0; $x -lt 10; $x++) { $tt.grid[$x] = 0 }
            $cleared++; $y++
        }
    }
    if ($cleared) {
        $tt.lines += $cleared; $tt.score += @(0, 100, 300, 500, 800)[$cleared] * $tt.level
        $nl = [math]::Floor($tt.lines / 10) + 1; if ($nl -ne $tt.level) { $tt.level = $nl; Tet-Speed }
        if ($cleared -eq 4) { Reply 'Tetris !' '4 lignes d''un coup' 3 'wow' }
    }
    Tet-Spawn
}
function Tet-Speed { Game-Loop ([int][math]::Max(90, 700 - ($GS.tt.level - 1) * 60)) { Tet-Step } }
function Tet-Step {
    $tt = $GS.tt; if (-not $tt -or -not $tt.run -or $tt.pause -or $tt.over) { return }
    if (-not (Tet-Try 0 1 $false)) { Tet-Lock }
    if (-not $tt.over) { Tet-Render }
}
function Tet-Render {
    $tt = $GS.tt; $want = [int[]]$tt.grid.Clone()
    if ($tt.cur -and -not $tt.over) { foreach ($c2 in (Tet-Cells $tt.cur)) { if ($c2[1] -ge 0) { $want[$c2[1] * 10 + $c2[0]] = $tt.cur.k + 1 } } }
    for ($i = 0; $i -lt 200; $i++) {
        if ($want[$i] -ne $tt.shown[$i]) { $tt.shown[$i] = $want[$i]; $tt.cells[$i].Fill = $(if ($want[$i]) { Br $TetPieces[$want[$i] - 1].c } else { Br '#FFFFFF' 0.04 }) }
    }
    $best = Get-Best 'tetris'
    $script:ttInfo.Text = "Score $($tt.score)`nLignes $($tt.lines)`nNiveau $($tt.level)`nRecord $([int]$(if ($null -ne $best) { [math]::Max($best, $tt.score) } else { $tt.score }))"
}

# ---- Runner ----
function Build-Runner {
    $script:rnStatus = Game-Status 'Espace (ou clic) pour sauter'
    $cvs = New-GameCanvas 340 150; $script:rnCv = $cvs
    $gl = New-Object System.Windows.Shapes.Line; $gl.X1 = 0; $gl.X2 = 340; $gl.Y1 = 126; $gl.Y2 = 126; $gl.Stroke = Br '#FFFFFF' 0.3; $gl.StrokeThickness = 1.5; $null = $cvs.Children.Add($gl)
    # Nyx en mini capsule
    $hero = New-Object System.Windows.Controls.Border; $hero.Width = 34; $hero.Height = 20; $hero.CornerRadius = New-Object System.Windows.CornerRadius(10); $hero.Background = Br '#000000' 0.92
    $hero.BorderBrush = Br '#FFFFFF' 0.25; $hero.BorderThickness = New-Object System.Windows.Thickness(1)
    $ey = New-Object System.Windows.Controls.StackPanel; $ey.Orientation = 'Horizontal'; $ey.HorizontalAlignment = 'Center'; $ey.VerticalAlignment = 'Center'
    $script:rnEyeScale = New-Object System.Windows.Media.ScaleTransform(1, 1)
    foreach ($sd in 0, 1) { $eb = New-Rect 4 8 (Br $T.Eyes) 2; $eb.Margin = New-Object System.Windows.Thickness(2.5, 0, 2.5, 0); $eb.RenderTransformOrigin = New-Object System.Windows.Point(0.5, 0.5); $eb.RenderTransform = $script:rnEyeScale; $null = $ey.Children.Add($eb) }
    $hero.Child = $ey; $null = $cvs.Children.Add($hero)
    $sc = New-TextBlockG '0' 13 'SemiBold' $subBr; Put $sc 290 6; $null = $cvs.Children.Add($sc)
    $best = Get-Best 'runner'
    $script:rnBest = Game-Small "Record : $(if ($null -ne $best) { [int]$best } else { 0 })"
    $null = Game-Again 'Nouvelle partie' { Game-Tab 'runner' }
    $GS.rn = @{ y = 106.0; vy = 0.0; obs = New-Object System.Collections.Generic.List[object]; speed = 210.0; dist = 0.0; nextSpawn = 1.0; run = $false; over = $false; sw = [System.Diagnostics.Stopwatch]::StartNew(); last = 0.0; hero = $hero; score = $sc; blink = 2.5 }
    Put $hero 40 $GS.rn.y
    $cvs.Add_MouseLeftButtonDown({ Runner-Jump })
    $script:gameKeys = { param($k) if ($k -eq 'Space' -or (Key-Is $k $KUp)) { Runner-Jump; return $true }; $false }
}
function Runner-Jump {
    $rn = $GS.rn; if (-not $rn) { return }
    if ($rn.over) { Game-Tab 'runner'; return }
    if (-not $rn.run) { $rn.run = $true; $script:rnStatus.Text = ''; $rn.last = $rn.sw.Elapsed.TotalSeconds; Game-Loop 15 { Runner-Tick } }
    if ($rn.y -ge 105.9) { $rn.vy = -560 }
}
function Runner-Tick {
    $rn = $GS.rn; if (-not $rn -or $rn.over) { return }
    $now = $rn.sw.Elapsed.TotalSeconds; $dt = [math]::Min(0.05, $now - $rn.last); $rn.last = $now
    $rn.vy += 1800 * $dt; $rn.y = [math]::Min(106, $rn.y + $rn.vy * $dt); if ($rn.y -ge 106) { $rn.vy = 0 }
    $rn.speed = [math]::Min(520, $rn.speed + 7 * $dt); $rn.dist += $rn.speed * $dt
    $rn.nextSpawn -= $dt
    if ($rn.nextSpawn -le 0) {
        $oh = 16 + $rnd.Next(20); $ow = 10 + $rnd.Next(10)
        $ob = New-Rect $ow $oh (Br $T.Accent 0.8) 3; $null = $script:rnCv.Children.Add($ob)
        $rn.obs.Add(@{ el = $ob; x = 345.0; w = $ow; h = $oh })
        $rn.nextSpawn = (0.75 + $rnd.NextDouble() * 1.1) * (230 / $rn.speed) + 0.35
    }
    for ($k = $rn.obs.Count - 1; $k -ge 0; $k--) {
        $o = $rn.obs[$k]; $o.x -= $rn.speed * $dt
        if ($o.x + $o.w -lt -5) { $script:rnCv.Children.Remove($o.el); $rn.obs.RemoveAt($k); continue }
        Put $o.el $o.x (126 - $o.h)
        # collision (petite marge pour être juste)
        if ($o.x -lt 40 + 34 - 4 -and $o.x + $o.w -gt 40 + 4 -and $rn.y + 20 -gt 126 - $o.h + 3) {
            $rn.over = $true; Game-StopLoop; $script:rnEyeScale.ScaleY = 0.2
            $pts = [int]($rn.dist / 10); $rec = Set-Best 'runner' $pts
            $script:rnStatus.Text = "Aïe ! Score : $pts" + $(if ($rec) { ' · record !' } else { '' }) + '  ·  Espace pour rejouer'
            if ($rec) { $script:rnBest.Text = "Record : $pts"; Confetti 25 }
            return
        }
    }
    $rn.blink -= $dt; if ($rn.blink -le 0) { $rn.blink = 2 + $rnd.NextDouble() * 3; $script:rnEyeScale.ScaleY = 0.15 } elseif ($rn.blink -lt 1.85 -and $script:rnEyeScale.ScaleY -lt 1) { $script:rnEyeScale.ScaleY = 1 }
    Put $rn.hero 40 $rn.y; $rn.score.Text = [string][int]($rn.dist / 10)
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
    content  = @{ b = 0.4 }
    tired    = @{ tl = 0.42; tr = 0.42 }
    sus      = @{ tl = 0.12; tr = 0.5; al = -6; ar = 10 }
}
$script:RestMood = switch ($T.RestFace) { 'happy' { 'content' } 'tired' { 'tired' } 'sus' { 'sus' } default { $null } }
$script:restNext = Get-Date
$BlinkMul = switch ($T.Blink) { 'rare' { 2.0 } 'often' { 0.5 } default { 1.0 } }
$P.Angle = [System.Windows.Media.RotateTransform]::AngleProperty
function Get-MoodVal($m, $k, $d = 0) { if ($m.ContainsKey($k)) { [double]$m[$k] } else { $d } }
function Set-Mood($mood) {
    if ($S.mood -eq $mood) { return }
    $S.mood = $mood
    $m = $Moods[$mood]; if (-not $m) { $m = @{} }
    $lidCap = if ($Look -eq 'zen') { 0.3 } else { 1 }   # les arcs Zen restent visibles
    Anim $eyes.L.Move $P.TY (-$EH + [math]::Min($lidCap, (Get-MoodVal $m 'tl')) * $EH) 240 $easeOut
    Anim $eyes.R.Move $P.TY (-$EH + [math]::Min($lidCap, (Get-MoodVal $m 'tr')) * $EH) 240 $easeOut
    Anim $eyes.L.Tilt $P.Angle (Get-MoodVal $m 'al') 240; Anim $eyes.R.Tilt $P.Angle (Get-MoodVal $m 'ar') 240
    $joyOn = $script:kawaiiEyes.Count -gt 0 -and $mood -in 'happy', 'content'
    foreach ($ke in $script:kawaiiEyes) { Vis $ke.Sc (-not $joyOn); Vis $ke.Ir (-not $joyOn); Vis $ke.Joy $joyOn }
    $bLid = if ($joyOn -or $Look -eq 'zen') { 0 } else { Get-MoodVal $m 'b' }
    Anim $bottomMove $P.TY ($EH - $bLid * $EH) 300 $easeBack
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
    $blinkTimer.Interval = [TimeSpan]::FromMilliseconds($(if ($rnd.Next(6) -eq 0 -and $BlinkMul -le 1) { 240 } elseif ($S.mood -eq 'bored') { [int]($rnd.Next(1500, 3000) * $BlinkMul) } else { [int]($rnd.Next(2200, 5500) / $Day.Energy * $BlinkMul) }))
})
$lookTimer = New-Object System.Windows.Threading.DispatcherTimer
$lookTimer.Interval = [TimeSpan]::FromSeconds(2)
$lookTimer.Add_Tick({
    $rx = $EW * 0.22; $ry = $EH * 0.16
    $lookMood = if ($S.mood -in 'content', 'tired', 'sus') { 'normal' } else { $S.mood }
    switch ($lookMood) {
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
# Capsule ouverte près d'un bord : on la décale le temps qu'elle soit ouverte, puis elle revient à sa place
function Keep-OnScreen {
    if (-not $float) { return }
    $src = [System.Windows.PresentationSource]::FromVisual($win); $d = if ($src) { $src.CompositionTarget.TransformToDevice.M11 } else { 1 }
    $scr = [System.Windows.Forms.Screen]::FromPoint((New-Object System.Drawing.Point([int](($win.Left + $WinW / 2) * $d), [int]((Pill-Anchor) * $d))))
    $scrL = $scr.WorkingArea.Left / $d; $scrR = $scr.WorkingArea.Right / $d
    $pillL = $win.Left + ($WinW - $OW) / 2; $pillR = $pillL + $OW
    $shift = 0
    if ($pillL -lt $scrL + 6) { $shift = $scrL + 6 - $pillL } elseif ($pillR -gt $scrR - 6) { $shift = ($scrR - 6) - $pillR }
    if ([math]::Abs($shift) -gt 0.5) { if ($null -eq $S.homeLeft) { $S.homeLeft = $win.Left }; $win.Left = $win.Left + $shift }
}
function Apply-Layout($open, $wide, $music, $clockOn = $false, $focusBar = $false) {
    if ($open -and -not $focusBar) { Keep-OnScreen } elseif ($null -ne $S.homeLeft) { $win.Left = $S.homeLeft; $S.homeLeft = $null }
    # focus / jeu : Nyx se cache et une barre noire se colle au bord haut de l'écran
    Show-Bar ([bool]$focusBar)
    Anim $U.EyesHost $P.Op $(if ($clockOn -and $T.IdleShow -eq 'clock') { 0 } else { 1 }) 220
    Anim $U.Clock $P.Op $(if ($clockOn) { 1 } else { 0 }) 220
    if ($open) {
        Anim $U.Pill $P.W $OW 480 $easeBack; Anim $U.Pill $P.H $OH 480 $easeBack
        $U.Pill.CornerRadius = PillCR 26; $U.ProgTrack.Margin = New-Object System.Windows.Thickness(26, 0, 26, 4)
        Anim $U.Small $P.Op 0 120; Anim $U.Big $P.Op 1 260 $easeOut 160
        if ($music) { $ex = $OW / 2 - 36; $ey = 22 - $CH / 2; $sc = 0.8 } else { $ex = - $OW / 2 + 48; $ey = 50 - $CH / 2; $sc = 2.0 }
    } else {
        $w = if ($wide) { N 'WidthWide' } else { N 'WidthIdle' }
        if ($clockOn -and $T.IdleShow -eq 'both') { $w += 38 }
        Anim $U.Pill $P.W $w 420 $easeBack; Anim $U.Pill $P.H $CH 380 $easeOut
        $U.Pill.CornerRadius = PillCR ($CH / 2); $U.ProgTrack.Margin = New-Object System.Windows.Thickness(($CH / 2), 0, ($CH / 2), 2)
        Anim $U.Big $P.Op 0 100; Anim $U.Small $P.Op 1 250 $easeOut 150
        $ex = 0; $ey = 0; $sc = 1
        if ($clockOn -and $T.IdleShow -eq 'both') { $ex = - $w / 2 + 30 }
    }
    $U.Outline.RadiusX = $U.Pill.CornerRadius.BottomLeft; $U.Outline.RadiusY = $U.Outline.RadiusX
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
        elseif ($focus) { $l2 = $(if ($S.focusUntil -eq [datetime]::MaxValue) { 'Mode focus · dis « fin du focus » pour arrêter' } else { "Mode focus jusqu'à $($S.focusUntil.ToString('HH:mm'))" }) }
        else { $l2 = $(if ($script:hotkeyText) { "Clique ou $($script:hotkeyText) pour me parler · « aide »" } else { 'Clique pour me parler · tape « aide »' }) }
    }
    if ($now -lt $S.introUntil) { $mood = 'closed' }
    if ($S.typing) { $mood = 'think'; if ($mode -ne 'music') { $l1 = 'Je t''écoute…'; $l2 = '' } }
    SetText $U.L1 $l1; Set-L2 $l2 ($mode -in 'reply', 'alert')
    if ($T.RestFace -eq 'random' -and $now -ge $script:restNext) {
        # expression au hasard, change toutes les 1 à 4 minutes
        $script:RestMood = @($null, 'content', 'tired', 'sus')[$rnd.Next(4)]; $script:restNext = $now.AddSeconds($rnd.Next(60, 240))
    }
    if ($mood -eq 'normal' -and $script:RestMood) { $mood = $script:RestMood }
    Set-Mood $mood

    $evS = $null; if (-not $timerTxt -and -not $playing) { $e0 = Event-Text; if ($e0) { $evS = $e0.Short } }
    $chronoTxt = if ($S.chronoStart) { Fmt-Chrono ($now - $S.chronoStart).TotalSeconds } else { '' }
    $focus = $now -lt $S.focusUntil
    $smallTxt = if ($timerTxt) { $timerTxt } elseif ($chronoTxt) { $chronoTxt } elseif ($evS -and -not $focus) { $evS } else { '' }
    # lunettes de soleil le midi
    SetText $U.TimerSmall $smallTxt; SetText $U.TimerBig $timerTxt
    Vis $U.TimerSmall ([bool]$smallTxt); Vis $U.TimerBig ([bool]$timerTxt)
    $artOk = $S.art -and $T.ArtStyle -ne 'hidden'
    Vis $U.MiniArt ($musicOn -and $artOk); Vis $U.Art ($mode -eq 'music' -and $artOk); Vis $U.Note ($mode -eq 'music' -and -not $artOk)
    if ($script:artRing) { Vis $script:artRing ($musicOn -and $artOk) }
    if ($script:artRot -and $playing -ne $S.artSpin) { $S.artSpin = $playing; Spin-Art $playing }
    if ($T.IdleShow -ne 'eyes') { SetText $U.Clock $now.ToString('HH:mm') }
    if ($script:barOn -and $script:barClock) { SetText $script:barClock $now.ToString('HH:mm') }
    Vis $U.Buttons ($mode -eq 'music' -and -not $S.typing)
    $askItem = if ($sticky) { $alerts.Peek() } else { $null }
    $hasAsk = $askItem -and $askItem.Count -ge 3 -and $askItem[2]
    if ($hasAsk) { Show-AskButtons $askItem } elseif ($script:askFor) { $script:askFor = $null }
    Vis $U.AskBtns ([bool]$hasAsk -and -not $S.typing)
    if ([bool]$hasAsk -ne [bool]$S.askLayout) {
        $S.askLayout = [bool]$hasAsk
        $U.L1.Margin = New-Object System.Windows.Thickness(0, 0, $(if ($hasAsk) { 8 } else { 70 }), 0)
        $U.L2.MaxHeight = $(if ($hasAsk) { 34 } else { 64 })
    }
    SetText $U.BPlay $(if ($playing) { [string][char]0xE769 } else { [string][char]0xE768 })

    $eq = $playing -and -not $smallTxt -and $T.EqStyle -ne 'none'
    Vis $U.Eq $eq
    if ($script:dance) { $script:dance.Active = $playing }
    if ($eq -ne $S.eqOn) {
        $S.eqOn = $eq
        if ($T.EqStyle -in 'dots', 'wave') { EqAlt-Run $eq }
        elseif ($script:dance) { }
        elseif ($eq) { Loop $U.Q1.RenderTransform $P.SY 0.25 1 420; Loop $U.Q2.RenderTransform $P.SY 1 0.3 540; Loop $U.Q3.RenderTransform $P.SY 0.35 0.95 360 }
        else { foreach ($q in 'Q1', 'Q2', 'Q3') { $U[$q].RenderTransform.BeginAnimation($P.SY, $null) } }
    }

    $open = $S.hover -or $S.typing -or $sticky -or ($now -lt $S.peekUntil)
    Check-GameMode
    $S.oriTick = 1 + [int]$S.oriTick; if ($S.oriTick % 7 -eq 3) { try { Update-Orientation } catch {} }
    $quiet = $focus -or $S.gameMode
    $wide = ($musicOn -or [bool]$smallTxt) -and -not ($quiet -and -not $smallTxt)
    $U.Stack.Opacity = $(if ($S.ghost -and -not $open) { 0.45 } else { 1 })
    $showNotes = $open -and $notes.Count -gt 0 -and -not $sticky -and ($S.hover -or $now -lt $S.notesUntil)
    if ($showNotes -ne $S.notesShown) {
        $S.notesShown = $showNotes
        if ($showNotes) { $U.NotesPanel.Visibility = 'Visible'; Anim $U.NotesPanel $P.Op 1 250 $easeOut 120 } else { Anim $U.NotesPanel $P.Op 0 120; $U.NotesPanel.Visibility = 'Collapsed' }
    }
    if (-not $S.typing -and -not $sticky -and -not $focus -and -not $S.gameMode -and $now -ge $S.introUntil) { Try-Greet $now $idleMin }
    if ($now.Hour -eq 0 -and $now.Minute -eq 0 -and $now.Second -lt 2) { Check-CoursesWeek }
    $focusBar = ($focus -or $S.gameMode) -and -not $open   # focus ou jeu en plein écran : simple trait noir
    $clockOn = $T.IdleShow -in 'clock', 'both' -and -not $open -and -not $wide -and -not $focusBar
    $key = "$open|$wide|$($mode -eq 'music')|$clockOn|$focusBar"
    if ($key -ne $S.layoutKey) { $S.layoutKey = $key; Apply-Layout $open $wide ($mode -eq 'music') $clockOn $focusBar }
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
    $S.homeLeft = $null   # nouvelle place choisie à la main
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
    if ($alerts.Count -gt 0) {
        if ($alerts.Peek().Count -ge 3) { return }   # question : il faut cliquer sur un bouton
        $null = $alerts.Dequeue(); if ($alerts.Count -gt 0) { Play-Sound }; Tick; return }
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
    if ($T.ClickThrough -ne '0') { Set-PassThru $true }
    if ($useCapture -and -not $streamVisible) {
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
$menu.Font = New-Object System.Drawing.Font('Segoe UI', 10)
$menu.Padding = New-Object System.Windows.Forms.Padding(2, 6, 2, 6)
$menu.ShowCheckMargin = $false; $menu.ShowImageMargin = $true
try { $acM = Col $T.Accent; $script:menuRend = New-Object NyxMenuRenderer([int]$acM.R, [int]$acM.G, [int]$acM.B); $menu.Renderer = $script:menuRend
    $script:menuRend.SetLight((Ui-IsLight))
    $menu.Add_HandleCreated({ try { $script:menuRend.Style($menu.Handle) } catch {} })
    $menu.Add_Opening({ try { $script:menuRend.SetLight((Ui-IsLight)); if ($menu.IsHandleCreated) { $script:menuRend.Style($menu.Handle) } } catch {} })
} catch { Log "Menu : $_" }
$miTalk = $menu.Items.Add('Lui parler'); $miTalk.ShortcutKeyDisplayString = $T.Hotkey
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
$miUpd = $menu.Items.Add('Vérifier les mises à jour')
$miUpd.Add_Click({ Check-Update $true })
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
# une icône devant chaque ligne, des lignes un peu plus hautes, des interrupteurs pour les options
$menuGlyphs = @{ $miTalk = 0xE8BD; $miTheme = 0xE771; $miGames = 0xE7FC; $miCourses = 0xE7BF; $miBook = 0xE736; $miTeach = 0xE70F; $miLock = 0xE72E
    $miPos = 0xE81D; $miSnap = 0xE722; $miUpd = 0xE895; $miReload = 0xE72C; $miStart = 0xE7E8; $miQuit = 0xE711 }
foreach ($mi in $menu.Items) {
    if ($mi -is [System.Windows.Forms.ToolStripMenuItem]) {
        $mi.Padding = New-Object System.Windows.Forms.Padding(0, 4, 0, 4)
        if ($menuGlyphs.ContainsKey($mi)) { $mi.Tag = [string][char]$menuGlyphs[$mi] }
    }
}
foreach ($mi in $miLock, $miStart) { $mi.Name = 'toggle'; $mi.ShortcutKeyDisplayString = '          ' }
$tray.ContextMenuStrip = $menu
$tray.Add_MouseClick({ param($s2, $e) if ($e.Button -eq 'Left') { Start-Typing } })
$tray.Add_MouseDoubleClick({ Show-Settings })

# ------------------------- Fenêtre de personnalisation -------------------------
$ThemeOrder = 'Name', 'WinTheme', 'Glass', 'Float', 'StreamVisible', 'Background', 'BackgroundOpacity', 'GlassTint', 'Shadow', 'Border', 'BorderWidth', 'Accent', 'Text', 'SubText', 'InputBackground', 'Font',
    'EyeStyle', 'Eyes', 'Pupil', 'EyeWidth', 'EyeHeight', 'EyeGap', 'EyeRoundness', 'WidthIdle', 'WidthWide', 'Height', 'OpenWidth', 'OpenHeight', 'PeekSeconds', 'Hotkey', 'ChatEnabled', 'ChatModel', 'OllamaAuto', 'OllamaIdle', 'Avatar', 'Typewriter', 'PostItColor', 'Seasonal', 'ClipHistory', 'SunStyle', 'GameMode', 'LockPos', 'MusicLaunch', 'MusicApp', 'ClickThrough',
    'Look', 'PillShape', 'Outline', 'EqStyle', 'ArtStyle', 'RestFace', 'Blink', 'Scale', 'AlertSound', 'IdleShow', 'EnterAnim', 'CatStyle', 'CatEars', 'Mouth', 'CatColor', 'CatMark', 'BarEyes', 'BarClock', 'BarCat', 'UpdateCheck', 'FxOnline'
$Presets = [ordered]@{
    'Zen endormi' = @{ Look = 'zen'; Avatar = 'eyes'; Outline = 'none'; Glass = '2'; Float = '1'; Background = '#101114'; BackgroundOpacity = '0.55'; Eyes = '#E8E8EA'; Accent = '#9AA0A6'; Text = '#F2F2F4'; SubText = '#A8ACB3'; EyeWidth = '10'; EyeHeight = '8'; EyeGap = '8'; InputBackground = '#26272C' }
    'Clair'     = @{ Look = 'classic'; Outline = 'thin'; Avatar = 'eyes'; EyeWidth = '7'; EyeHeight = '11'; EyeGap = '7'; Glass = '1'; Background = '#F4F3EF'; BackgroundOpacity = '0.92'; GlassTint = '#FFFFFF'; Eyes = '#1D1D1F'; Pupil = '#FFFFFF'; Accent = '#FF7A45'; Text = '#1D1D1F'; SubText = '#5A5A62'; EyeRoundness = '1'; InputBackground = '#E6E4DE' }
    'Kawaii'    = @{ Look = 'kawaii'; Avatar = 'eyes'; Outline = 'none'; EyeStyle = 'detailed'; Background = '#141017'; BackgroundOpacity = '0.6'; Eyes = '#FFFFFF'; Pupil = '#3A2550'; Accent = '#FF8FB8'; Text = '#FFFFFF'; SubText = '#E8C8D8'; EyeWidth = '11'; EyeHeight = '12'; EyeGap = '9'; EyeRoundness = '1'; InputBackground = '#2A1E30' }
    'HUD'       = @{ Look = 'hud'; Avatar = 'eyes'; Glass = '1'; Background = '#050B12'; BackgroundOpacity = '0.85'; Eyes = '#8FD3FF'; Accent = '#3AA8FF'; Text = '#D2F5FF'; SubText = '#6EAAC3'; EyeWidth = '11'; EyeHeight = '11'; EyeGap = '9'; EqStyle = 'wave'; InputBackground = '#082436' }
    'Aurore'    = @{ Look = 'classic'; Outline = 'aurore'; Avatar = 'eyes'; EyeWidth = '7'; EyeHeight = '11'; EyeGap = '7'; Glass = '2'; Float = '1'; Background = '#0C0C10'; BackgroundOpacity = '0.5'; Eyes = '#FFFFFF'; Pupil = '#0E0E12'; Accent = '#7B6CFF'; Text = '#FFFFFF'; SubText = '#C8C8D0'; InputBackground = '#30303A' }
    'Liquid Glass' = @{ Look = 'classic'; Outline = 'none'; Avatar = 'eyes'; EyeWidth = '7'; EyeHeight = '11'; EyeGap = '7'; Glass = '2'; Float = '1'; Background = '#000000'; BackgroundOpacity = '0.3'; Eyes = '#FFFFFF'; Pupil = '#0E0E12'; Accent = '#1ED760'; Text = '#FFFFFF'; SubText = '#C8C8D0'; EyeRoundness = '1'; InputBackground = '#30303A' }
    'Noir pur'  = @{ Look = 'classic'; Outline = 'none'; Avatar = 'eyes'; EyeWidth = '7'; EyeHeight = '11'; EyeGap = '7'; Glass = '0'; Float = '0'; Background = '#000000'; BackgroundOpacity = '1'; Eyes = '#FFFFFF'; Pupil = '#0E0E12'; Accent = '#1ED760'; Text = '#FFFFFF'; SubText = '#B9B9C3'; EyeRoundness = '1'; InputBackground = '#1E1E24' }
    'Jarvis'    = @{ Look = 'classic'; Outline = 'none'; Avatar = 'eyes'; EyeWidth = '7'; EyeHeight = '11'; EyeGap = '7'; Glass = '1'; Background = '#04101A'; BackgroundOpacity = '0.75'; Eyes = '#5ADCFF'; Pupil = '#04101A'; Accent = '#5ADCFF'; Text = '#D2F5FF'; SubText = '#6EAAC3'; EyeRoundness = '0.4'; InputBackground = '#082436' }
    'Cyberpunk' = @{ Look = 'classic'; Outline = 'none'; Avatar = 'eyes'; EyeWidth = '7'; EyeHeight = '11'; EyeGap = '7'; Glass = '1'; Background = '#0C0612'; BackgroundOpacity = '0.85'; Eyes = '#FFE600'; Pupil = '#FF2878'; Accent = '#FF2878'; Text = '#FFF078'; SubText = '#00E6FF'; EyeRoundness = '0'; InputBackground = '#1E0A23' }
    'Violet'    = @{ Look = 'classic'; Outline = 'none'; Avatar = 'eyes'; EyeWidth = '7'; EyeHeight = '11'; EyeGap = '7'; Glass = '1'; Background = '#1E1030'; BackgroundOpacity = '0.75'; Eyes = '#FFEBFF'; Pupil = '#2A1640'; Accent = '#C896FF'; Text = '#FFFFFF'; SubText = '#C8B4E6'; EyeRoundness = '1'; InputBackground = '#37235A' }
    'Pêche'     = @{ Look = 'classic'; Outline = 'none'; Avatar = 'eyes'; EyeWidth = '7'; EyeHeight = '11'; EyeGap = '7'; Glass = '1'; Background = '#2A1410'; BackgroundOpacity = '0.75'; Eyes = '#FFE9DC'; Pupil = '#2A1410'; Accent = '#FF9F7A'; Text = '#FFF4EE'; SubText = '#E8BCA8'; EyeRoundness = '1'; InputBackground = '#40221A' }
}
# taille d'yeux conseillée pour chaque dessin
$LookSizes = @{ classic = @('7', '11', '7'); zen = @('10', '8', '8'); kawaii = @('11', '12', '9'); hud = @('11', '11', '9') }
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
    $snapT.Add_Tick({ param($s2, $e2) $s2.Stop(); $script:snapMode = $false; if ($script:glass) { $script:glass.Paused = $false }; if ($useCapture -and -not $streamVisible) { [void][NyxWin]::SetWindowDisplayAffinity($script:hwnd, 0x11) } })
    $snapT.Start()
    try { $tray.ShowBalloonTip(3000, $T.Name, 'Mode capture : 10 secondes pour prendre ta capture (Win+Maj+S).', 'Info') } catch {}
}
function Restart-Nyx {
    $tray.Visible = $false
    try { $mutex.ReleaseMutex() } catch {}
    Start-Process wscript.exe "`"$(Join-Path $dir 'Nyx.vbs')`""
    $win.Dispatcher.InvokeShutdown()
}

# ------------------------- Mises à jour (depuis GitHub) -------------------------
# Nyx lit seulement la dernière version publiée sur GitHub (aucune donnée envoyée).
# Il ne remplace que ses propres fichiers programme, jamais tes données (%APPDATA%\Nyx) ni tes phrases (intents.txt).
$UpdateBase = 'https://raw.githubusercontent.com/iron08/nyx-widget/main/'
$UpdateFiles = @('Nyx.ps1', 'Nyx.vbs', 'Nyx-debug.cmd')
$script:upd = @{ state = 'idle'; task = $null; pending = $null; files = $null; remoteVer = $null; manual = $false; thenApply = $false; base = $UpdateBase }
# GitHub garde ses fichiers en cache ~5 min : on demande d'abord le numéro du dernier commit (réponse minuscule),
# puis on lit les fichiers de CE commit précis, qui sont toujours à jour.
$UpdateApi = 'https://api.github.com/repos/iron08/nyx-widget/commits/main'
$script:updTimer = New-Object System.Windows.Threading.DispatcherTimer; $script:updTimer.Interval = [TimeSpan]::FromMilliseconds(400)
function Get-NyxVersionIn([string]$code) { if ($code -match '\$NyxVersion\s*=\s*''([0-9.]+)''') { try { return [version]$Matches[1] } catch { } }; $null }
function Upd-Url([string]$f) { $script:upd.base + $f }
function Upd-Fetch-Version {
    $u2 = $script:upd
    $req = New-Object System.Net.Http.HttpRequestMessage([System.Net.Http.HttpMethod]::Get, (Upd-Url 'Nyx.ps1'))
    $req.Headers.Range = New-Object System.Net.Http.Headers.RangeHeaderValue(0, 4095)   # 4 Ko suffisent pour lire la version
    $u2.task = $script:http.SendAsync($req); $u2.state = 'check'
}
function Check-Update([bool]$manual = $false, [bool]$thenApply = $false) {
    $u2 = $script:upd
    if ($u2.state -eq 'available') { if ($thenApply) { Start-Update } elseif ($manual) { Ask-Alert 'Nouvelle mise à jour disponible' "Version $($u2.remoteVer) (tu as la $NyxVersion). Tu veux la faire ?" @(@('Oui, mettre à jour', { Start-Update }), @('Plus tard', { })) }; return }
    if ($u2.state -ne 'idle') { if ($manual) { Reply 'Mise à jour' 'Je m''en occupe déjà…' 3 'think' }; return }
    try { [Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12 } catch { }
    $u2.manual = $manual; $u2.thenApply = $thenApply; $u2.state = 'sha'; $u2.base = $UpdateBase
    $req = New-Object System.Net.Http.HttpRequestMessage([System.Net.Http.HttpMethod]::Get, $UpdateApi)
    $req.Headers.UserAgent.ParseAdd('Nyx-widget'); $req.Headers.Accept.ParseAdd('application/vnd.github.sha')
    $u2.task = $script:http.SendAsync($req)
    if ($manual) { Reply 'Mise à jour' 'Je regarde sur GitHub…' 4 'think' }
    $script:updTimer.Start()
}
function Start-Update {
    $u2 = $script:upd
    if ($u2.state -ne 'available') { Check-Update $true $true; return }
    $u2.state = 'download'; $u2.pending = @{}
    foreach ($f in $UpdateFiles) { if (-not $u2.files.ContainsKey($f)) { $u2.pending[$f] = $script:http.GetStringAsync((Upd-Url $f)) } }
    Reply 'Mise à jour' "Téléchargement de la version $($u2.remoteVer)…" 6 'think'
    $script:updTimer.Start()
}
function Apply-Update {
    $u2 = $script:upd
    # 1) le nouveau Nyx.ps1 doit être un script PowerShell valide, sinon on ne touche à rien
    $perr = $null; $null = [System.Management.Automation.Language.Parser]::ParseInput($u2.files['Nyx.ps1'], [ref]$null, [ref]$perr)
    if ($perr -and $perr.Count -gt 0) {
        Log "Mise à jour annulée : fichier reçu invalide ($($perr[0].Message))"
        $u2.state = 'idle'; $u2.files = $null; Reply 'Mise à jour annulée' 'Le fichier reçu semble abîmé, rien n''a été changé' 6 'confused'; return
    }
    # 2) écriture à côté (.new), copie de secours (.bak), puis remplacement
    $done = @()
    try {
        foreach ($f in $UpdateFiles) {
            $txt = ($u2.files[$f] -replace "`r?`n", "`r`n")
            $enc = if ($f -like '*.ps1') { New-Object System.Text.UTF8Encoding($true) } else { New-Object System.Text.UTF8Encoding($false) }
            $dst = Join-Path $dir $f
            [System.IO.File]::WriteAllText("$dst.new", $txt, $enc)
        }
        foreach ($f in $UpdateFiles) {
            $dst = Join-Path $dir $f
            if (Test-Path $dst) { Copy-Item $dst "$dst.bak" -Force }
            Move-Item "$dst.new" $dst -Force; $done += $f
        }
    } catch {
        Log "Mise à jour : écriture impossible ($_)"
        # retour arrière avec les copies de secours
        foreach ($f in $done) { $dst = Join-Path $dir $f; if (Test-Path "$dst.bak") { Copy-Item "$dst.bak" $dst -Force } }
        foreach ($f in $UpdateFiles) { $dst = Join-Path $dir $f; if (Test-Path "$dst.new") { Remove-Item "$dst.new" -Force -ErrorAction SilentlyContinue } }
        $u2.state = 'idle'; Reply 'Mise à jour impossible' 'Je n''ai pas pu écrire mes fichiers' 6 'confused'; return
    }
    Log "Mise à jour : $NyxVersion -> $($u2.remoteVer)"
    Reply 'Mis à jour !' "Version $($u2.remoteVer) · je redémarre" 3 'happy'
    $rt = New-Object System.Windows.Threading.DispatcherTimer; $rt.Interval = [TimeSpan]::FromMilliseconds(1800)
    $rt.Add_Tick({ param($s2, $e2) $s2.Stop(); Restart-Nyx }); $rt.Start()
}
$script:updTimer.Add_Tick({
    try {
        $u2 = $script:upd
        if ($u2.state -eq 'sha') {
            $tk = $u2.task; if (-not $tk.IsCompleted) { return }
            # dernier commit trouvé : on lira ses fichiers ; sinon (limite GitHub atteinte…) on lit la branche main
            try {
                if (-not $tk.IsFaulted -and $tk.Result.IsSuccessStatusCode) {
                    $sha = $tk.Result.Content.ReadAsStringAsync().Result.Trim()
                    if ($sha -match '^[0-9a-f]{40}$') { $u2.base = "https://raw.githubusercontent.com/iron08/nyx-widget/$sha/" }
                }
            } catch { }
            Upd-Fetch-Version; return
        }
        if ($u2.state -eq 'check') {
            $tk = $u2.task; if (-not $tk.IsCompleted) { return }
            $script:updTimer.Stop()
            if ($tk.IsFaulted -or $tk.IsCanceled) {
                $u2.state = 'idle'; Log "Mise à jour : GitHub injoignable ($($tk.Exception.InnerException.Message))"
                if ($u2.manual) { Reply 'Mise à jour' 'GitHub est injoignable pour le moment' 5 'confused' }; return
            }
            $resp = $tk.Result
            if (-not $resp.IsSuccessStatusCode) {
                $u2.state = 'idle'; Log "Mise à jour : réponse GitHub $([int]$resp.StatusCode)"
                if ($u2.manual) { Reply 'Mise à jour' 'GitHub ne répond pas correctement pour le moment' 5 'confused' }; return
            }
            $code = $resp.Content.ReadAsStringAsync().Result; $rv = Get-NyxVersionIn $code
            $memory.lastUpdateCheck = (Get-Date).ToString('yyyy-MM-dd'); Save-Memory
            if (-not $rv -or $rv -le [version]$NyxVersion) {
                if ($memory.pendingUpdate) { $memory.Remove('pendingUpdate'); Save-Memory }
                $u2.state = 'idle'; if ($u2.manual) { Reply 'Nyx est à jour' "Version $NyxVersion" 4 'happy' }; return
            }
            $u2.remoteVer = $rv; $u2.files = @{}; $u2.state = 'available'   # les fichiers complets seront téléchargés si on accepte
            $memory.pendingUpdate = [string]$rv; Save-Memory
            if ($u2.thenApply) { Start-Update; return }
            Ask-Alert 'Nouvelle mise à jour disponible' "Version $rv (tu as la $NyxVersion). Tu veux la faire ?" @(@('Oui, mettre à jour', { Start-Update }), @('Plus tard', { Reply 'D''accord' 'Je te la reproposerai au prochain démarrage' 4 'happy' })) 
        } elseif ($u2.state -eq 'download') {
            foreach ($tk in $u2.pending.Values) { if (-not $tk.IsCompleted) { return } }
            $script:updTimer.Stop()
            foreach ($f in @($u2.pending.Keys)) {
                $tk = $u2.pending[$f]
                if ($tk.IsFaulted -or $tk.IsCanceled) { $u2.state = 'available'; Log "Mise à jour : $f non téléchargé"; Reply 'Mise à jour' 'Téléchargement interrompu, réessaie plus tard' 5 'confused'; return }
                $u2.files[$f] = $tk.Result
            }
            Apply-Update
        }
    } catch { Log "Mise à jour : $_"; $script:upd.state = 'idle'; $script:updTimer.Stop() }
})
# Nouveautés de chaque version (affichées après une mise à jour, ou avec « nouveautés »)
$NyxNews = [ordered]@{
    '1.4.7.2' = 'Verre translucide lisible quel que soit le thème, nouveau réglage « Teinte du verre »'
    '1.4.7.1' = 'Fenêtres (jeux, calendrier, convertisseur…) lisibles quel que soit le thème'
    '1.4.7' = 'Convertisseur, Liquid Glass plus réaliste, verre dépoli, mode stream auto, menus et réglages redessinés, mode clair des fenêtres'
    '1.4.6.2' = 'Calendrier (dis « calendrier ») et correction de « événement … le 20/12 »'
    '1.4.6' = 'Calculatrice (dis « calculatrice ») et calculs plus malins : 6 000 / 24 000 000, modulo, puissances, racines'
    '1.4.5' = 'Nyx vérifie les mises à jour à chaque démarrage (et toutes les 6 heures)'
    '1.4.4' = 'Les questions de Nyx s''affichent en entier, avec les bons boutons'
    '1.4.3' = 'Nyx ouvert ne sort plus de l''écran quand il est placé près d''un bord'
    '1.4.2.1' = 'Mise à jour de test : si tu lis ça, les mises à jour marchent !'
    '1.4.2' = 'Nyx s''ouvre pour te proposer les mises à jour : clique sur Oui ou Plus tard'
    '1.4.1' = 'Nyx te prévient quand il vient d''être mis à jour'
    '1.4.0' = 'Mises à jour automatiques, styles et chats, barre focus/jeu, 9 nouveaux jeux'
}
function Show-News { $nw = $NyxNews[$NyxVersion]; Reply "Nouveautés $NyxVersion" $(if ($nw) { $nw } else { 'Petites améliorations' }) 8 'happy' }
# (une version sans ce suivi vient de se mettre à jour : sa copie de secours est toute récente)
$justUpdated = $false
try { $bakF = Join-Path $dir 'Nyx.ps1.bak'; $justUpdated = (-not $memory.lastVersion) -and (Test-Path $bakF) -and ((Get-Date) - (Get-Item $bakF).LastWriteTime).TotalMinutes -lt 10 } catch { }
if (($memory.lastVersion -and $memory.lastVersion -ne $NyxVersion) -or $justUpdated) {
    # on vient d'être mis à jour : on le dit, 5 s après le démarrage
    $newsT = New-Object System.Windows.Threading.DispatcherTimer; $newsT.Interval = [TimeSpan]::FromSeconds(7)
    # message qui reste affiché jusqu'au clic (un simple message pouvait être caché par le bonjour du démarrage)
    $newsT.Add_Tick({ param($s2, $e2) $s2.Stop(); Ask-Alert "Mis à jour en $NyxVersion" $(if ($NyxNews[$NyxVersion]) { $NyxNews[$NyxVersion] } else { 'Petites améliorations' }) @(, @('Super !', { })); Confetti 30 })
    $newsT.Start()
}
if ($memory.lastVersion -ne $NyxVersion) { $memory.lastVersion = $NyxVersion; try { Save-Memory } catch { } }
# mise à jour déjà trouvée mais pas encore faite : Nyx la repropose à chaque démarrage
$pendingVer = $null; try { if ($memory.pendingUpdate) { $pendingVer = [version]$memory.pendingUpdate } } catch { }
if ($pendingVer -and $pendingVer -le [version]$NyxVersion) { $memory.Remove('pendingUpdate'); try { Save-Memory } catch { }; $pendingVer = $null }
if ($pendingVer) {
    $pendT = New-Object System.Windows.Threading.DispatcherTimer; $pendT.Interval = [TimeSpan]::FromSeconds(6)
    $pendT.Add_Tick({ param($s2, $e2) $s2.Stop()
            Ask-Alert 'Une mise à jour t''attend' "Version $($memory.pendingUpdate) (tu as la $NyxVersion). Tu veux la faire ?" @(@('Oui, mettre à jour', { Check-Update $true $true }), @('Plus tard', { Reply 'D''accord' 'Je te la reproposerai au prochain démarrage' 4 'happy' })) })
    $pendT.Start()
}
# vérification discrète à chaque démarrage (15 s après), puis toutes les 6 heures si Nyx reste allumé
if ($T.UpdateCheck -ne '0') {
    $updStart = New-Object System.Windows.Threading.DispatcherTimer; $updStart.Interval = [TimeSpan]::FromSeconds(15)
    $updStart.Add_Tick({ param($s2, $e2)
            $s2.Interval = [TimeSpan]::FromHours(6)
            if ($script:upd.state -eq 'idle' -and -not $memory.pendingUpdate) { Check-Update $false } })
    $updStart.Start()
}

$script:setXaml = @'
<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation" xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"
        Title="Personnaliser Nyx" Width="560" Height="680" Background="#17171B" Foreground="#EDEDF2"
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
        <StackPanel x:Name="PvRow" Orientation="Horizontal" HorizontalAlignment="Center" VerticalAlignment="Center" Margin="0,0,0,16"/>
        <TextBlock x:Name="PvName" Tag="noflip" HorizontalAlignment="Center" VerticalAlignment="Bottom" Margin="0,0,0,14" FontSize="12" Foreground="#E6FFFFFF"/>
      </Grid>
    </Border>
    <ScrollViewer Grid.Row="1" VerticalScrollBarVisibility="Auto" Margin="0,0,0,4">
      <StackPanel x:Name="Form" Margin="20,4,20,12"/>
    </ScrollViewer>
    <Border Grid.Row="2" Background="#1B1B20" BorderBrush="#14FFFFFF" BorderThickness="0,1,0,0" Padding="16,12">
      <StackPanel Orientation="Horizontal" HorizontalAlignment="Right">
        <Button x:Name="BtnCancel" Content="Annuler" Padding="18,8" Margin="0,0,8,0" Background="#14FFFFFF" Foreground="#EDEDF2" BorderBrush="#22FFFFFF" BorderThickness="1"/>
        <Button x:Name="BtnSave" Content="Enregistrer et appliquer" Padding="18,8" Background="#EDEDF2" Foreground="#17171B" BorderThickness="0" FontWeight="SemiBold"/>
      </StackPanel>
    </Border>
  </Grid>
</Window>
'@

function SE-N($k) { [double]::Parse(($script:E[$k] -replace ',', '.'), $inv) }
function PvN($cfg, $k) { [double]::Parse(([string]$cfg[$k] -replace ',', '.'), $inv) }
function Add-PvEyes($cv, $cfg, $lk, [double]$cx, [double]$cy, [double]$zs) {
    $isCat = $cfg.Avatar -eq 'cat'; $cst = [string]$cfg.CatStyle
    $ew = (PvN $cfg 'EyeWidth') * $zs; $eh = (PvN $cfg 'EyeHeight') * $zs; $eg = (PvN $cfg 'EyeGap') * $zs; $er = PvN $cfg 'EyeRoundness'
    if ($isCat) { $csz = switch ($cst) { 'kawaii' { @(10, 10, 10) } 'endormi' { @(11, 8, 10) } default { @(11, 9, 10) } }; $ew = $csz[0] * $zs; $eh = $csz[1] * $zs; $eg = $csz[2] * $zs }
    $almondPv = $isCat -and $lk -eq 'classic'
    $lw = [math]::Max(1.6, [math]::Min($ew, $eh) * 0.24)
    # expression au repos : paupières (haut gauche, haut droite, bas)
    $face = switch ([string]$cfg.RestFace) { 'happy' { @(0, 0, 0.4) } 'tired' { @(0.42, 0.42, 0) } 'sus' { @(0.12, 0.5, 0) } default { @(0, 0, 0) } }
    $joyPv = $lk -eq 'kawaii' -and $cfg.RestFace -eq 'happy'
    if ($lk -eq 'zen') { $face = @([math]::Min(0.3, $face[0]), [math]::Min(0.3, $face[1]), 0) }
    if ($joyPv) { $face = @(0, 0, 0) }
    foreach ($sd in -1, 1) {
        $eb = New-Object System.Windows.Controls.Border; $eb.Width = $ew; $eb.Height = $eh; $eb.Background = Br $cfg.Eyes
        $eb.CornerRadius = New-Object System.Windows.CornerRadius([math]::Min($ew, $eh) / 2 * $er)
        if ($lk -eq 'zen') {
            $eb.Background = $null
            $za = New-Object System.Windows.Shapes.Path; $za.Stroke = Br $cfg.Eyes; $za.StrokeThickness = $lw; $za.StrokeStartLineCap = 'Round'; $za.StrokeEndLineCap = 'Round'
            $za.Data = [System.Windows.Media.Geometry]::Parse([string]::Format($inv, 'M{0},{1} Q{2},{3} {4},{1}', ($lw / 2 + 0.3), ($eh * 0.36), ($ew / 2), ($eh * 1.12), ($ew - $lw / 2 - 0.3)))
            $eb.Child = $za
        } elseif ($lk -eq 'hud') {
            $eb.Background = $null; $hd = [math]::Min($ew, $eh)
            $hg = New-Object System.Windows.Controls.Grid
            $hr = New-Object System.Windows.Shapes.Ellipse; $hr.Width = $hd; $hr.Height = $hd; $hr.Stroke = Br $cfg.Eyes; $hr.StrokeThickness = 1.2
            $hc = New-Object System.Windows.Shapes.Ellipse; $hc.Width = [math]::Max(2, $hd * 0.42); $hc.Height = $hc.Width; $hc.Fill = Br $cfg.Eyes
            $null = $hg.Children.Add($hr); $null = $hg.Children.Add($hc); $eb.Child = $hg
        } elseif ($joyPv) {
            $eb.Background = $null
            $jy = New-Object System.Windows.Shapes.Path; $jy.Stroke = Br $cfg.Eyes; $jy.StrokeThickness = $lw; $jy.StrokeStartLineCap = 'Round'; $jy.StrokeEndLineCap = 'Round'
            $jy.Data = [System.Windows.Media.Geometry]::Parse([string]::Format($inv, 'M{0},{1} Q{2},{3} {4},{1}', ($lw / 2 + 0.3), ($eh * 0.7), ($ew / 2), ($eh * -0.08), ($ew - $lw / 2 - 0.3)))
            $eb.Child = $jy
        } elseif ($lk -eq 'kawaii' -or $cfg.EyeStyle -eq 'detailed') {
            $ig = New-Object System.Windows.Controls.Grid
            $pp = New-Object System.Windows.Shapes.Ellipse; $pp.Fill = Br $cfg.Pupil
            if ($lk -eq 'kawaii') { $pp.Width = $ew * 0.8; $pp.Height = [math]::Min($eh * 0.82, $ew) }
            elseif ($almondPv) { $pp.Width = [math]::Max(1.8, $ew * 0.24); $pp.Height = $eh * 0.9 }
            else { $pp.Width = $ew * 0.66; $pp.Height = [math]::Min($eh * 0.66, $ew * 0.79) }
            $null = $ig.Children.Add($pp)
            $hl = New-Object System.Windows.Shapes.Ellipse; $hl.Fill = Br $cfg.Eyes; $hl.Width = [math]::Max(1.4, [math]::Min($pp.Width, $pp.Height) * 0.42); $hl.Height = $hl.Width
            $hl.HorizontalAlignment = 'Center'; $hl.VerticalAlignment = 'Center'; $hl.Margin = New-Object System.Windows.Thickness(($pp.Width * 0.35), 0, 0, ($pp.Height * 0.35))
            $null = $ig.Children.Add($hl)
            $eb.Child = $ig
        }
        $lidTop = $(if ($sd -lt 0) { $face[0] } else { $face[1] }) * $eh; $lidBot = $eh * (1 - $face[2])
        $lidRect = New-Object System.Windows.Media.RectangleGeometry((New-Object System.Windows.Rect(-2, $lidTop, ($ew + 4), [math]::Max(0.5, $lidBot - $lidTop))))
        if ($almondPv) {
            $eb.CornerRadius = New-Object System.Windows.CornerRadius(0)
            $almond = [System.Windows.Media.Geometry]::Parse([string]::Format($inv, 'M0 {1} Q{2} {3} {0} {1} Q{2} {4} 0 {1} Z', $ew, ($eh / 2), ($ew / 2), (-$eh * 0.45), ($eh * 1.45)))
            $eb.Clip = New-Object System.Windows.Media.CombinedGeometry([System.Windows.Media.GeometryCombineMode]::Intersect, $almond, $lidRect)
        } elseif ($lidTop -gt 0 -or $lidBot -lt $eh) { $eb.Clip = $lidRect }
        [System.Windows.Controls.Canvas]::SetLeft($eb, $cx + $sd * $eg - $ew / 2); [System.Windows.Controls.Canvas]::SetTop($eb, $cy - $eh / 2)
        $null = $cv.Children.Add($eb)
        if ($lk -eq 'kawaii') {
            $bl = New-Object System.Windows.Shapes.Ellipse; $bl.Width = [math]::Max(4, $ew * 0.6); $bl.Height = [math]::Max(2, $ew * 0.28); $bl.Fill = Br '#FF8FB8' 0.55
            [System.Windows.Controls.Canvas]::SetLeft($bl, $cx + $sd * ($eg + $ew * 0.55) - $bl.Width / 2); [System.Windows.Controls.Canvas]::SetTop($bl, $cy + $eh / 2 - $bl.Height * 0.4)
            $null = $cv.Children.Add($bl)
        }
        if ($isCat) {
            # moustaches
            $x0 = $cx + $sd * ($eg + $ew / 2 + 1.5); $y0 = $cy + $eh / 2
            foreach ($dy in @(@(-1.2, -2.2), @(1.2, 2.0))) {
                $ln = New-Object System.Windows.Shapes.Line; $ln.X1 = $x0; $ln.Y1 = $y0 + $dy[0]; $ln.X2 = $x0 + $sd * 9 * $zs; $ln.Y2 = $y0 + $dy[1]
                $ln.Stroke = Br $(if ($cst -eq 'tigre') { '#FFE3C2' } else { '#FFFFFF' }) 0.55; $ln.StrokeThickness = 0.9; $ln.StrokeStartLineCap = 'Round'; $ln.StrokeEndLineCap = 'Round'
                $null = $cv.Children.Add($ln)
            }
        }
    }
    if ($cfg.Mouth -in 'cat', 'smile') {
        $mo = New-Object System.Windows.Shapes.Path; $mo.Stroke = Br $cfg.Text 0.7; $mo.StrokeThickness = 1; $mo.StrokeStartLineCap = 'Round'; $mo.StrokeEndLineCap = 'Round'
        $mo.Data = [System.Windows.Media.Geometry]::Parse($(if ($cfg.Mouth -eq 'cat') { 'M-4,0 Q-2,2.6 0,0 Q2,2.6 4,0' } else { 'M-3,0 Q0,2.6 3,0' }))
        [System.Windows.Controls.Canvas]::SetLeft($mo, $cx); [System.Windows.Controls.Canvas]::SetTop($mo, $cy + $eh / 2 + $(if ($isCat) { 3.6 } else { 2.2 }) * $zs); $null = $cv.Children.Add($mo)
    }
    if ($isCat -and $cst -eq 'siamois') {
        $mk = if ([string]$cfg.CatMark -match '^#[0-9a-fA-F]{6,8}$') { $cfg.CatMark } else { '#B08968' }
        $pt2 = New-Object System.Windows.Shapes.Ellipse; $pt2.Width = $ew + 9 * $zs; $pt2.Height = $eh + 8 * $zs; $pt2.Fill = Br $mk 0.9
        $pt2.RenderTransform = New-Object System.Windows.Media.RotateTransform(-12, ($pt2.Width / 2), ($pt2.Height / 2))
        [System.Windows.Controls.Canvas]::SetLeft($pt2, $cx - $eg - $pt2.Width / 2); [System.Windows.Controls.Canvas]::SetTop($pt2, $cy - $pt2.Height / 2)
        $null = $cv.Children.Insert(0, $pt2)
    }
    if ($isCat -and $cst -eq 'tigre') {
        foreach ($sx in -4.5, 0, 4.5) {
            $sl2 = New-Object System.Windows.Shapes.Line; $sl2.X1 = $cx + $sx * $zs; $sl2.X2 = $sl2.X1; $sl2.Y1 = 2; $sl2.Y2 = $(if ($sx -eq 0) { 7.5 } else { 6 }) * $zs
            $sl2.Stroke = Br $(if ([string]$cfg.CatMark -match '^#[0-9a-fA-F]{6,8}$') { $cfg.CatMark } else { '#C9731F' }); $sl2.StrokeThickness = 1.8; $sl2.StrokeStartLineCap = 'Round'; $sl2.StrokeEndLineCap = 'Round'; $null = $cv.Children.Add($sl2)
        }
    }
    if ($isCat) {
        $nc = switch ($cst) { 'tigre' { '#E58A6B' } 'siamois' { '#8A6A5A' } 'kawaii' { '#FF8FB8' } default { '#FF9AB8' } }
        $ns = New-Object System.Windows.Shapes.Path; $ns.Data = [System.Windows.Media.Geometry]::Parse('M -2.4,0 L 2.4,0 L 0,2.8 Z'); $ns.Fill = Br $nc
        [System.Windows.Controls.Canvas]::SetLeft($ns, $cx); [System.Windows.Controls.Canvas]::SetTop($ns, $cy + $eh / 2 + 0.5); $null = $cv.Children.Add($ns)
    }
}
function New-PvCapsule($cfg, [bool]$music) {
    $zs = 1.0; try { $zs = PvN $cfg 'Scale' } catch {}
    $isCat = $cfg.Avatar -eq 'cat'
    $lk = if ($isCat) { switch ([string]$cfg.CatStyle) { 'kawaii' { 'kawaii' } 'endormi' { 'zen' } default { 'classic' } } } else { [string]$cfg.Look }
    $idle = [string]$cfg.IdleShow
    $hh = (PvN $cfg 'Height') * $zs
    $ww = $(if ($music) { PvN $cfg 'WidthWide' } else { PvN $cfg 'WidthIdle' }) * $zs
    if (-not $music -and $idle -eq 'both') { $ww += 38 * $zs }
    $op = PvN $cfg 'BackgroundOpacity'; $gm = PvN $cfg 'Glass'; $fl = (PvN $cfg 'Float') -gt 0
    $pvGlass = $gm -eq 2 -or $gm -eq 3
    if ($pvGlass) { $op = [math]::Max($op, 0.6) }   # sur l'aperçu coloré, le verre doit rester lisible
    $rr = $hh / 2; if ($cfg.PillShape -eq 'soft') { $rr = [math]::Min($rr, 11) } elseif ($cfg.PillShape -eq 'square') { $rr = [math]::Min($rr, 5) }
    $box = New-Object System.Windows.Controls.Grid; $box.VerticalAlignment = 'Top'; $box.HorizontalAlignment = 'Center'
    $pvSeason = if ($cfg.Seasonal -ne '0') { $Season } else { '' }
    $box.Margin = New-Object System.Windows.Thickness(0, $(if ($pvSeason) { 22 } elseif ($isCat -and $fl -and $cfg.CatEars -ne '0') { 15 } else { 0 }), 0, 0)
    $pl = New-Object System.Windows.Controls.Border; $pl.Width = $ww; $pl.Height = $hh
    $pl.CornerRadius = if ($fl) { New-Object System.Windows.CornerRadius($rr) } else { New-Object System.Windows.CornerRadius(0, 0, $rr, $rr) }
    if ($pvGlass) {
        $pl.Background = GradStops 0 0 0 1 @(@('#FFFFFF', 0.28, 0), @($cfg.Background, ($op * 0.6), 0.45), @($cfg.Background, $op, 1))
        $pl.BorderBrush = GradStops 0 0 1 1 @(@('#FFFFFF', 0.75, 0), @('#FFFFFF', 0.12, 0.35), @('#FFFFFF', 0.45, 1)); $pl.BorderThickness = New-Object System.Windows.Thickness(1.2)
    } elseif ($gm -ge 1) {
        $pl.Background = Grad (ColA (Safe-Tint $cfg.Background $cfg.GlassTint $cfg.Text) ($op * 0.9)) (ColA $cfg.Background ([math]::Min(1, $op + 0.08)))
        $pl.BorderBrush = Grad (ColA '#FFFFFF' 0.05) (ColA '#FFFFFF' 0.22); $pl.BorderThickness = New-Object System.Windows.Thickness(1)
    } else { $pl.Background = Br $cfg.Background $op }
    $ol = if ($lk -eq 'hud') { 'hud' } else { [string]$cfg.Outline }
    switch ($ol) {
        'thin' { $pl.BorderBrush = $(if (Is-LightColor $cfg.Background) { Br '#000000' 0.16 } else { Br '#FFFFFF' 0.3 }); $pl.BorderThickness = New-Object System.Windows.Thickness(1) }
        'glow' {
            $pl.BorderBrush = Br $cfg.Eyes; $pl.BorderThickness = New-Object System.Windows.Thickness(1.5)
            $gfx = New-Object System.Windows.Media.Effects.DropShadowEffect; $gfx.ShadowDepth = 0; $gfx.BlurRadius = 9; $gfx.Color = Col $cfg.Eyes; $pl.Effect = $gfx
        }
        'aurore' { $pl.BorderBrush = Br '#FF9A3C'; $pl.BorderThickness = New-Object System.Windows.Thickness(1.8) }
        'hud' { $pl.BorderBrush = Br $cfg.Accent 0.85; $pl.BorderThickness = New-Object System.Windows.Thickness(1.1) }
    }
    $cv = New-Object System.Windows.Controls.Canvas; $cv.Width = $ww; $cv.Height = $hh; $cv.ClipToBounds = $true
    $pl.Child = $cv; $null = $box.Children.Add($pl)
    $accBr = Br $(if ($ol -eq 'aurore') { '#FF9A3C' } else { $cfg.Accent })
    $ecx = $ww / 2; $showEyes = $true
    if ($music) {
        $artMode = if ($lk -eq 'hud') { 'round' } else { [string]$cfg.ArtStyle }
        if ($artMode -ne 'hidden') {
            $asz = 18 * $zs; $art = New-Object System.Windows.Controls.Border; $art.Width = $asz; $art.Height = $asz
            $art.Background = GradStops 0 0 1 1 @(@('#FF9A62', 1, 0), @('#C04FD8', 1, 0.6), @('#5B6CFF', 1, 1))
            $art.CornerRadius = New-Object System.Windows.CornerRadius($(if ($artMode -in 'round', 'vinyl') { $asz / 2 } else { 5 * $zs }))
            if ($artMode -eq 'vinyl') { $art.BorderBrush = Br '#141414'; $art.BorderThickness = New-Object System.Windows.Thickness(2.5 * $zs) }
            [System.Windows.Controls.Canvas]::SetLeft($art, 9 * $zs); [System.Windows.Controls.Canvas]::SetTop($art, ($hh - $asz) / 2); $null = $cv.Children.Add($art)
            if ($lk -eq 'hud') {
                $rg = New-Object System.Windows.Shapes.Ellipse; $rg.Width = $asz + 6; $rg.Height = $asz + 6; $rg.Stroke = $accBr; $rg.StrokeThickness = 1.2; $rg.StrokeDashArray = (Dash-Array 4 3)
                [System.Windows.Controls.Canvas]::SetLeft($rg, 9 * $zs - 3); [System.Windows.Controls.Canvas]::SetTop($rg, ($hh - $asz) / 2 - 3); $null = $cv.Children.Add($rg)
            }
        }
        $right = $ww - 13 * $zs
        switch ([string]$cfg.EqStyle) {
            'none' { }
            'wave' {
                $wv = New-Object System.Windows.Shapes.Path; $wv.Data = [System.Windows.Media.Geometry]::Parse('M0,6 q2,-5 4,0 t4,0 t4,0 t4,0'); $wv.Stroke = $accBr; $wv.StrokeThickness = 1.7
                $wv.StrokeStartLineCap = 'Round'; $wv.StrokeEndLineCap = 'Round'; $wv.RenderTransform = New-Object System.Windows.Media.ScaleTransform($zs, $zs)
                [System.Windows.Controls.Canvas]::SetLeft($wv, $right - 16 * $zs); [System.Windows.Controls.Canvas]::SetTop($wv, $hh / 2 - 6 * $zs); $null = $cv.Children.Add($wv)
            }
            'dots' {
                foreach ($di in 0..2) {
                    $dt = New-Object System.Windows.Shapes.Ellipse; $dt.Width = 4 * $zs; $dt.Height = 4 * $zs; $dt.Fill = $accBr
                    [System.Windows.Controls.Canvas]::SetLeft($dt, $right - (3 - $di) * 7 * $zs); [System.Windows.Controls.Canvas]::SetTop($dt, $hh / 2 - 2 * $zs + (@(-2, 1, -1)[$di]) * $zs); $null = $cv.Children.Add($dt)
                }
            }
            default {
                foreach ($di in 0..2) {
                    $bh = (@(12, 7, 10)[$di]) * $zs
                    $br2 = New-Object System.Windows.Shapes.Rectangle; $br2.Width = 3 * $zs; $br2.Height = $bh; $br2.RadiusX = 1.5 * $zs; $br2.RadiusY = 1.5 * $zs; $br2.Fill = $accBr
                    [System.Windows.Controls.Canvas]::SetLeft($br2, $right - (3 - $di) * 5 * $zs); [System.Windows.Controls.Canvas]::SetTop($br2, $hh / 2 + 6 * $zs - $bh); $null = $cv.Children.Add($br2)
                }
            }
        }
    } elseif ($idle -in 'clock', 'both') {
        $ck = New-Object System.Windows.Controls.TextBlock; $ck.Text = (Get-Date).ToString('HH:mm'); $ck.FontSize = 13 * $zs; $ck.FontWeight = 'SemiBold'; $ck.Foreground = Br $cfg.Text
        try { $ck.FontFamily = New-Object System.Windows.Media.FontFamily $cfg.Font } catch {}
        $ck.Measure((New-Object System.Windows.Size([double]::PositiveInfinity, [double]::PositiveInfinity)))
        $ckL = if ($idle -eq 'both') { $ww - 14 * $zs - $ck.DesiredSize.Width } else { ($ww - $ck.DesiredSize.Width) / 2 }
        [System.Windows.Controls.Canvas]::SetLeft($ck, $ckL); [System.Windows.Controls.Canvas]::SetTop($ck, ($hh - $ck.DesiredSize.Height) / 2); $null = $cv.Children.Add($ck)
        if ($idle -eq 'clock') { $showEyes = $false } else { $ecx = 30 * $zs }
    }
    if ($showEyes) { Add-PvEyes $cv $cfg $lk $ecx ($hh / 2) $zs }
    if ($pvSeason -and $AccXaml[$pvSeason]) {
        try {
            $hatCv = New-Object System.Windows.Controls.Canvas; $hatCv.IsHitTestVisible = $false
            $hat = [Windows.Markup.XamlReader]::Parse($AccXaml[$pvSeason]); $ho = $AccOffsets[$pvSeason]
            [System.Windows.Controls.Canvas]::SetLeft($hat, $ww / 2 + $ho[0]); [System.Windows.Controls.Canvas]::SetTop($hat, $ho[1])
            $null = $hatCv.Children.Add($hat); $null = $box.Children.Add($hatCv)
        } catch { }
    }
    if ($isCat -and $fl -and $cfg.CatEars -ne '0' -and -not ($pvSeason -and $cfg.CatEars -eq 'season')) {
        # oreilles posées sur la capsule, comme dans Nyx
        $earCv = New-Object System.Windows.Controls.Canvas; $earCv.IsHitTestVisible = $false
        foreach ($sd in -1, 1) {
            $ec = New-Object System.Windows.Controls.Canvas; $ec.Width = 16; $ec.Height = 14
            $cst = [string]$cfg.CatStyle
            $shp = switch ($cst) { 'kawaii' { @('M0,14 Q0,1 8,1.5 Q16,1 16,14 Z', 'M3.5,13 Q3.5,5 8,5 Q12.5,5 12.5,13 Z') } 'endormi' { @('M0,14 Q3,5 12,6 Q16,7 15.5,10.5 Q9,9.5 3,14 Z', '') } default { @('M0,14 Q-1,-2 9,1 Q14,4 16,14 Z', 'M3.5,13 Q3,3.5 9,4.8 Q12,7 13,13 Z') } }
            $eCol = if ([string]$cfg.CatColor -match '^#[0-9a-fA-F]{6,8}$') { $cfg.CatColor } else { $null }
            $iCol = switch ($cst) { 'tigre' { '#FFB98A' } 'siamois' { '#E7B9A8' } 'kawaii' { '#FFB3CF' } default { '#FF9AB8' } }
            $eo = New-Object System.Windows.Shapes.Path; $eo.Data = [System.Windows.Media.Geometry]::Parse($shp[0])
            $eo.Fill = $(if ($eCol) { Br $eCol } elseif ($pvGlass) { Br $cfg.Background ([math]::Min(1, $op + 0.5)) } else { $pl.Background }); $eo.Stroke = Br '#FFFFFF' 0.22; $eo.StrokeThickness = 0.8
            $null = $ec.Children.Add($eo)
            if ($cst -eq 'siamois') { $tp2 = New-Object System.Windows.Shapes.Path; $tp2.Data = [System.Windows.Media.Geometry]::Parse('M0.6,6 Q0,-1 9,1 Q12.5,3 14,6.5 Z'); $tp2.Fill = Br $(if ([string]$cfg.CatMark -match '^#[0-9a-fA-F]{6,8}$') { $cfg.CatMark } else { '#B08968' }); $null = $ec.Children.Add($tp2) }
            if ($shp[1]) { $ei = New-Object System.Windows.Shapes.Path; $ei.Data = [System.Windows.Media.Geometry]::Parse($shp[1]); $ei.Fill = Br $iCol 0.8; $null = $ec.Children.Add($ei) }
            $ec.RenderTransform = New-Object System.Windows.Media.ScaleTransform((-$sd), 1, 8, 14)
            $pvEw = $(if ($cst -eq 'kawaii') { 10 } else { 11 }) * $zs
            $ex2 = $ww / 2 + $sd * [math]::Max(24 * $zs, 10 * $zs + $pvEw / 2 + 6)
            [System.Windows.Controls.Canvas]::SetLeft($ec, $ex2 - 8); [System.Windows.Controls.Canvas]::SetTop($ec, -13)
            $null = $earCv.Children.Add($ec)
        }
        $null = $box.Children.Insert(0, $earCv)
    }
    $box
}
function New-PvBar($cfg) {
    # aperçu de la barre du mode focus / jeu, collée en haut d'un petit bout d'écran
    $zs = 1.0; try { $zs = PvN $cfg 'Scale' } catch {}
    $withClock = $cfg.BarClock -eq '1'; $withEyes = $cfg.BarEyes -in 'peek', 'always'
    $bsz = Bar-Size $cfg $zs
    $barW = [math]::Max(70, (PvN $cfg 'WidthIdle') * $zs) + $bsz[1]
    $barH = $bsz[0]; $fr = 5 * $zs; $rb = 4.5 * $zs; $wt = $barW + 2 * $fr
    $scrBox = New-Object System.Windows.Controls.Border; $scrBox.Width = $wt + 16; $scrBox.Height = $barH + 18; $scrBox.CornerRadius = New-Object System.Windows.CornerRadius(4)
    $scrBox.Background = Br '#FFFFFF' 0.14; $scrBox.BorderBrush = Br '#FFFFFF' 0.35; $scrBox.BorderThickness = New-Object System.Windows.Thickness(0, 1.5, 0, 0)
    $cvb = New-Object System.Windows.Controls.Canvas; $cvb.ClipToBounds = $true; $scrBox.Child = $cvb
    $bp = New-Object System.Windows.Shapes.Path; $bp.Fill = Br '#000000'
    $bp.Data = [System.Windows.Media.Geometry]::Parse([string]::Format($inv, 'M0,0 L{0},0 Q{1},0 {1},{2} L{1},{3} Q{1},{4} {5},{4} L{6},{4} Q{7},{4} {7},{3} L{7},{2} Q{7},0 0,0 Z',
        $wt, ($wt - $fr), $fr, ($barH - $rb), $barH, ($wt - $fr - $rb), ($fr + $rb), $fr))
    [System.Windows.Controls.Canvas]::SetLeft($bp, 8); $null = $cvb.Children.Add($bp)
    if ($withEyes) {
        $bcx = 8 + $(if ($withClock) { $fr + $(if ($bsz[2]) { 26 } else { 16 }) * $zs } else { $wt / 2 })
        Add-BarFace $cvb $cfg $bcx $barH $zs $null
    }
    if ($withClock) {
        $bc = New-Object System.Windows.Controls.TextBlock; $bc.FontSize = 10.5 * $zs; $bc.FontWeight = 'SemiBold'; $bc.Foreground = Br '#FFFFFF' 0.92; $bc.Text = (Get-Date).ToString('HH:mm')
        $bc.Measure((New-Object System.Windows.Size([double]::PositiveInfinity, [double]::PositiveInfinity)))
        $bx = if ($withEyes) { 8 + $wt - $fr - 9 * $zs - $bc.DesiredSize.Width } else { 8 + ($wt - $bc.DesiredSize.Width) / 2 }
        [System.Windows.Controls.Canvas]::SetLeft($bc, $bx); [System.Windows.Controls.Canvas]::SetTop($bc, ($barH - 1.5 * $zs - $bc.DesiredSize.Height) / 2); $null = $cvb.Children.Add($bc)
    }
    $scrBox
}
function Update-Preview {
    if ($script:setWin -and (Ui-IsLight)) { try { [NyxFlip]::Apply($script:setWin) } catch { } }
    try {
        $row = $script:pvRow; $row.Children.Clear()
        foreach ($mu in $false, $true) {
            $colP = New-Object System.Windows.Controls.StackPanel; $colP.Margin = New-Object System.Windows.Thickness(9, 0, 9, 0); $colP.VerticalAlignment = 'Center'
            $null = $colP.Children.Add((New-PvCapsule $script:E $mu))
            $lb = New-Object System.Windows.Controls.TextBlock; $lb.Text = $(if ($mu) { 'musique' } else { 'au repos' }); $lb.FontSize = 11; $lb.Foreground = Br '#FFFFFF' 0.8
            $lb.HorizontalAlignment = 'Center'; $lb.Margin = New-Object System.Windows.Thickness(0, 6, 0, 0)
            $null = $colP.Children.Add($lb)
            $null = $row.Children.Add($colP)
        }
        # 3e aperçu : la barre du mode focus / jeu
        $colB = New-Object System.Windows.Controls.StackPanel; $colB.Margin = New-Object System.Windows.Thickness(9, 0, 9, 0); $colB.VerticalAlignment = 'Center'
        $null = $colB.Children.Add((New-PvBar $script:E))
        $lbB = New-Object System.Windows.Controls.TextBlock; $lbB.Text = 'focus / jeu'; $lbB.FontSize = 11; $lbB.Foreground = Br '#FFFFFF' 0.8
        $lbB.HorizontalAlignment = 'Center'; $lbB.Margin = New-Object System.Windows.Thickness(0, 6, 0, 0); $null = $colB.Children.Add($lbB)
        $null = $row.Children.Add($colB)
        $script:pvName.Text = "$($script:E.Name)  ·  aperçu"
    } catch { Log "Aperçu : $_ $($_.ScriptStackTrace)" }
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
    # valeur dans une petite pastille à droite
    $val = New-Object System.Windows.Controls.TextBlock; $val.TextAlignment = 'Center'; $val.Foreground = Br '#EDEDF2'; $val.FontSize = 12
    $badge = New-Object System.Windows.Controls.Border; $badge.MinWidth = 46; $badge.Padding = New-Object System.Windows.Thickness(6, 3, 6, 3)
    $badge.CornerRadius = New-Object System.Windows.CornerRadius(8); $badge.Background = Br '#FFFFFF' 0.08; $badge.Margin = New-Object System.Windows.Thickness(10, 0, 0, 0)
    $badge.VerticalAlignment = 'Center'; $badge.Child = $val
    [System.Windows.Controls.DockPanel]::SetDock($badge, 'Right')
    $sl = New-Object System.Windows.Controls.Slider; $sl.Minimum = $min; $sl.Maximum = $max; $sl.SmallChange = $step; $sl.LargeChange = $step; $sl.TickFrequency = $step; $sl.IsSnapToTickEnabled = $true
    $ss = Get-SliderStyle; if ($ss) { $sl.Style = $ss }
    $sl.Value = SE-N $key; $val.Text = $sl.Value.ToString($fmt, $inv); $sl.VerticalAlignment = 'Center'
    $sl.Tag = @($key, $val, $fmt, [double]$step)
    if ($ThemeDefaults.ContainsKey($key)) { $sl.ToolTip = "Double-clic : valeur par défaut ($($ThemeDefaults[$key]))" }
    $sl.Add_ValueChanged({ param($s2, $e2) $t2 = $s2.Tag; $script:E[$t2[0]] = $s2.Value.ToString($t2[2], $inv); $t2[1].Text = $script:E[$t2[0]]; Update-Preview })
    # clic n'importe où sur la piste : le bouton y saute et on peut continuer à glisser
    $sl.Add_PreviewMouseLeftButtonDown({ param($s2, $e2)
        try {
            $tr = $s2.Template.FindName('PART_Track', $s2)
            if (-not $tr -or -not $tr.Thumb -or $tr.Thumb.IsMouseOver -or $e2.ClickCount -gt 1) { return }
            $st = $s2.Tag[3]; $v = $tr.ValueFromPoint($e2.GetPosition($tr))
            $v = $s2.Minimum + [math]::Round(($v - $s2.Minimum) / $st) * $st
            $s2.Value = [math]::Max($s2.Minimum, [math]::Min($s2.Maximum, $v)); $s2.UpdateLayout()
            $ma = New-Object System.Windows.Input.MouseButtonEventArgs($e2.MouseDevice, $e2.Timestamp, [System.Windows.Input.MouseButton]::Left)
            $ma.RoutedEvent = [System.Windows.UIElement]::MouseLeftButtonDownEvent; $ma.Source = $tr.Thumb
            $tr.Thumb.RaiseEvent($ma); $e2.Handled = $true
        } catch { }
    })
    # double-clic : retour à la valeur par défaut
    $sl.Add_MouseDoubleClick({ param($s2, $e2)
        $dk = $s2.Tag[0]
        if ($ThemeDefaults.ContainsKey($dk)) { try { $s2.Value = [double]::Parse(($ThemeDefaults[$dk] -replace ',', '.'), $inv) } catch { } }
    })
    $null = $sp.Children.Add($badge); $null = $sp.Children.Add($sl)
    Add-Row $label $sp
}
function Add-Color($key, $label, $palette = $Swatches) {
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
    foreach ($hex in $palette) {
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
    $cs = Get-ComboStyle; if ($cs) { $cb.Style = $cs }
    foreach ($o in $opts) { $it = New-Object System.Windows.Controls.ComboBoxItem; $it.Content = $o[1]; $it.Tag = $o[0]; $null = $cb.Items.Add($it); if ($o[0] -eq $script:E[$key]) { $cb.SelectedItem = $it } }
    $cb.Tag = $key
    $cb.Add_SelectionChanged({ param($s2, $e2)
        if (-not $s2.SelectedItem) { return }
        $old = $script:E[$s2.Tag]; $script:E[$s2.Tag] = [string]$s2.SelectedItem.Tag; Update-Preview
        if ($s2.Tag -eq 'CatStyle' -and $old -ne $script:E.CatStyle) {
            $cc = @{ noir = @('#FFFFFF', '#0E0E12', 'none'); kawaii = @('#FFFFFF', '#3A2550', 'cat'); endormi = @('#E8E8EA', '#0E0E12', 'none'); tigre = @('#FFD24A', '#1B130B', 'none'); siamois = @('#7FC7FF', '#1D2A3A', 'none') }[[string]$script:E.CatStyle]
            if ($cc) { $script:E.Eyes = $cc[0]; $script:E.Pupil = $cc[1]; $script:E.Mouth = $cc[2]; if ($script:E.CatStyle -ne 'endormi') { $script:E.EyeStyle = 'detailed' } }
            $fur = @{ noir = @('#18181C', '#C9731F'); kawaii = @('#18181C', '#C9731F'); endormi = @('#2A2C33', '#C9731F'); tigre = @('#C9731F', '#C9731F'); siamois = @('#EFE6D8', '#B08968') }[[string]$script:E.CatStyle]
            if ($fur) { $script:E.CatColor = $fur[0]; $script:E.CatMark = $fur[1] }
            $null = $script:setWin.Dispatcher.BeginInvoke([Action]{ Build-Form; Update-Preview })
        }
        if ($s2.Tag -eq 'Float' -and $old -ne $script:E.Float) { $null = $script:setWin.Dispatcher.BeginInvoke([Action]{ Build-Form; Update-Preview }) }
        if ($s2.Tag -in 'Look', 'Avatar' -and $old -ne $script:E[$s2.Tag]) {
            $lz = $LookSizes[[string]$script:E.Look]; if (-not $lz) { $lz = $LookSizes.classic }
            if ($script:E.Avatar -ne 'cat') { $script:E.EyeWidth = $lz[0]; $script:E.EyeHeight = $lz[1]; $script:E.EyeGap = $lz[2] }
            $null = $script:setWin.Dispatcher.BeginInvoke([Action]{ Build-Form; Update-Preview }) } })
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
        $b.Add_Click({ param($s2, $e2) $pr = $Presets[$s2.Tag]; foreach ($k in $pr.Keys) { $script:E[$k] = $pr[$k] }
            # un style sans teinte de verre ne doit pas garder celle du style d'avant (ex. le blanc de « Clair »)
            if (-not $pr.ContainsKey('GlassTint') -and $pr.ContainsKey('Background')) { $script:E.GlassTint = Mix-Hex $pr.Background $(if ((Lum-Hex $pr.Background) -lt 0.5) { '#FFFFFF' } else { '#000000' }) 0.12 }
            Build-Form; Update-Preview })
        $null = $wp.Children.Add($b)
    }
    $null = $script:F.Children.Add($wp)
    Add-Section 'Identité'
    Add-Row 'Nom' (New-SetTextBox 'Name')
    Add-Section 'Fond'
    Add-Choice 'Glass' 'Matière' @(@('2', 'Liquid Glass (Apple)'), @('3', 'Verre dépoli (flou)'), @('1', 'Verre translucide'), @('0', 'Opaque'))
    Add-Choice 'StreamVisible' 'Stream / captures' @(@('2', 'Auto (visible seulement si OBS est ouvert)'), @('1', 'Toujours visible (OBS, Discord…)'), @('0', 'Toujours caché (vrai verre)'))
    Add-Choice 'LockPos' 'Déplacement' @(@('0', 'Clic-glisser pour le déplacer'), @('1', 'Position verrouillée'))
    Add-Choice 'Float' 'Position' @(@('1', 'Flottante (capsule)'), @('0', 'Collée en haut (encoche)'))
    Add-Color 'Background' 'Couleur' @('#000000', '#26282E', '#0D1A33', '#2A0F24', '#101114', '#F4F3EF', '#04101A', '#1E1030')
    Add-Color 'GlassTint' 'Teinte du verre' @('#3A3A42', '#2A2C33', '#1E2A40', '#2A1640', '#3A1E18', '#16302A', '#FFFFFF', '#D8D6D0')
    Add-Slider 'BackgroundOpacity' 'Opacité' 0.2 1 0.05 '0.00'
    Add-Section 'Apparence'
    Add-Choice 'WinTheme' 'Fenêtres et menus' @(@('dark', 'Sombre'), @('light', 'Clair'), @('auto', 'Comme Windows'))
    Add-Choice 'PillShape' 'Forme' @(@('pill', 'Pilule'), @('soft', 'Arrondie'), @('square', 'Carrée'))
    if ($script:E.Look -ne 'hud') { Add-Choice 'Outline' 'Contour' @(@('none', 'Aucun'), @('thin', 'Fin'), @('glow', 'Lumineux'), @('aurore', 'Aurore (couleur de la pochette)')) }
    Add-Choice 'IdleShow' 'Au repos, afficher' @(@('eyes', 'Les yeux'), @('clock', 'L''heure'), @('both', 'Les yeux et l''heure'))
    Add-Choice 'Scale' 'Taille globale' @(@('0.85', 'Petit'), @('1', 'Moyen'), @('1.2', 'Grand'))
    Add-Choice 'EnterAnim' 'Animation d''entrée' @(@('bounce', 'Rebond'), @('slide', 'Glisse'), @('fade', 'Fondu'), @('grow', 'Éclosion'))
    Add-Choice 'Font' 'Police' @(@('Segoe UI', 'Segoe UI'), @('Segoe UI Variable Display', 'Segoe UI Variable'), @('Bahnschrift', 'Bahnschrift'), @('Consolas', 'Consolas (code)'), @('Georgia', 'Georgia'))
    Add-Section 'Couleurs'
    Add-Color 'Accent' 'Accent'
    Add-Color 'Text' 'Texte'
    Add-Color 'SubText' 'Texte secondaire'
    Add-Section 'Yeux'
    Add-Choice 'Avatar' 'Avatar' @(@('eyes', 'Yeux'), @('cat', 'Chat'))
    if ($script:E.Avatar -eq 'cat') {
        Add-Choice 'CatStyle' 'Style du chat' @(@('noir', 'Chat (uni)'), @('kawaii', 'Chaton kawaii'), @('endormi', 'Chat endormi'), @('tigre', 'Chat tigré (rayures)'), @('siamois', 'Siamois (taches)'))
        Add-Color 'CatColor' 'Couleur du chat' @('#18181C', '#2A2C33', '#9AA0A6', '#FFFFFF', '#EFE6D8', '#C9731F', '#E0782F', '#8A6A5A')
        if ($script:E.CatStyle -in 'tigre', 'siamois') { Add-Color 'CatMark' $(if ($script:E.CatStyle -eq 'tigre') { 'Couleur des rayures' } else { 'Couleur des taches' }) @('#C9731F', '#B08968', '#4A3528', '#1A1A1A', '#FFFFFF', '#E0782F', '#FFD24A', '#9AA0A6') }
        if ($script:E.Float -ne '0') { Add-Choice 'CatEars' 'Oreilles' @(@('1', 'Toujours (même avec le bonnet)'), @('season', 'Oui, cachées par le bonnet de saison'), @('0', 'Sans oreilles')) }
        else { $null = $script:F.Children.Add((New-Label 'Oreilles : impossibles quand Nyx est collé en haut (choisis « Flottante » pour les avoir).' 12 'Normal' '#8A8A96')) }
    }
    Add-Choice 'Mouth' 'Bouche' @(@('none', 'Aucune'), @('cat', 'Bouche de chat « :3 »'), @('smile', 'Petit sourire'))
    if ($script:E.Avatar -ne 'cat') { Add-Choice 'Look' 'Dessin des yeux' @(@('classic', 'Classiques'), @('zen', 'Zen endormi'), @('kawaii', 'Kawaii'), @('hud', 'HUD Jarvis')) }
    if (($script:E.Avatar -ne 'cat' -and $script:E.Look -notin 'zen', 'hud', 'kawaii') -or ($script:E.Avatar -eq 'cat' -and $script:E.CatStyle -notin 'kawaii', 'endormi')) { Add-Choice 'EyeStyle' 'Style des yeux' @(@('simple', 'Simples'), @('detailed', 'Avec pupilles')) }
    Add-Color 'Eyes' 'Couleur'
    if (($script:E.Avatar -ne 'cat' -and $script:E.Look -notin 'zen', 'hud') -or ($script:E.Avatar -eq 'cat' -and $script:E.CatStyle -ne 'endormi')) { Add-Color 'Pupil' 'Pupilles' }
    Add-Choice 'RestFace' 'Expression au repos' @(@('neutral', 'Neutre'), @('happy', 'Content'), @('tired', 'Fatigué'), @('sus', 'Méfiant'), @('random', 'Aléatoire (change de temps en temps)'))
    Add-Choice 'Blink' 'Clignement' @(@('rare', 'Rare'), @('normal', 'Normal'), @('often', 'Fréquent'))
    if ($script:E.Avatar -ne 'cat') {
        Add-Slider 'EyeWidth' 'Largeur' 4 16 1
        Add-Slider 'EyeHeight' 'Hauteur' 4 20 1
        Add-Slider 'EyeGap' 'Écart' 4 16 1
        if ($script:E.Look -notin 'zen', 'hud') { Add-Slider 'EyeRoundness' 'Arrondi' 0 1 0.1 '0.0' }
    }
    Add-Section 'Taille'
    Add-Slider 'Height' 'Hauteur' 24 42 1
    Add-Slider 'WidthIdle' 'Largeur au repos' 60 160 2
    Add-Slider 'WidthWide' 'Largeur musique' 110 240 2
    Add-Slider 'OpenWidth' 'Largeur ouverte' 320 480 10
    Add-Section 'Musique'
    Add-Choice 'EqStyle' 'Égaliseur' @(@('bars', 'Barres'), @('wave', 'Onde'), @('dots', 'Points'), @('none', 'Aucun'))
    if ($script:E.Look -ne 'hud') { Add-Choice 'ArtStyle' 'Pochette' @(@('square', 'Carrée'), @('round', 'Ronde'), @('vinyl', 'Vinyle qui tourne'), @('hidden', 'Cachée')) }
    Add-Choice 'ClickThrough' 'Clics sur la capsule' @(@('1', 'Traversent (survole 0,4 s pour l''utiliser)'), @('0', 'Toujours cliquable'))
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
    Add-Choice 'ClipHistory' 'Presse-papiers' @(@('1', 'Retenir mes 10 dernières copies'), @('0', 'Ne rien retenir'))
    Add-Choice 'Typewriter' 'Texte animé' @(@('1', 'S''écrit lettre par lettre'), @('0', 'Apparaît d''un coup'))
    Add-Section 'Comportement'
    Add-Slider 'PeekSeconds' 'Ouverture auto (s)' 0 10 1
    Add-Choice 'AlertSound' 'Son des alertes' @(@('exclamation', 'Classique'), @('doux', 'Doux'), @('grave', 'Grave'), @('question', 'Léger'), @('none', 'Aucun'))
    Add-Choice 'BarEyes' 'Yeux dans la barre' @(@('peek', 'De temps en temps'), @('always', 'Toujours'), @('none', 'Jamais'))
    Add-Choice 'BarClock' 'Heure dans la barre' @(@('0', 'Non'), @('1', 'Oui'))
    if ($script:E.Avatar -eq 'cat') { Add-Choice 'BarCat' 'Chat dans la barre' @(@('auto', 'Selon le style du chat'), @('almond', 'Yeux en amande'), @('nose', 'Amande + nez'), @('face', 'Visage complet'), @('kawaii', 'Chaton kawaii'), @('tigre', 'Tigré'), @('siamois', 'Siamois')) }
    Add-Choice 'FxOnline' 'Taux de change' @(@('1', 'En ligne (Banque centrale européenne, 1 fois par jour)'), @('0', 'Jamais (pas de conversion de monnaies)'))
    Add-Choice 'UpdateCheck' 'Mises à jour' @(@('1', 'Vérifier à chaque démarrage'), @('0', 'Seulement quand je demande'))
    Add-Choice 'GameMode' 'Mode jeu' @(@('1', 'Trait noir quand un jeu est en plein écran'), @('0', 'Jamais'))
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
        Add-DarkStyles $sw; Set-DarkChrome $sw
        $bSave = $sw.FindName('BtnSave'); $bSave.Tag = 'noflip'; $acS = Col $T.Accent; $bSave.Background = Br $T.Accent
        $bSave.Foreground = Br $(if ((0.299 * $acS.R + 0.587 * $acS.G + 0.114 * $acS.B) -gt 150) { '#111114' } else { '#FFFFFF' })
        $script:F = $sw.FindName('Form'); $script:pvRow = $sw.FindName('PvRow'); $script:pvName = $sw.FindName('PvName')
        Build-Form; Update-Preview
        $sw.FindName('BtnCancel').Add_Click({ $script:setWin.Close() })
        $sw.FindName('BtnSave').Add_Click({ try { Save-Theme $script:E; $script:setWin.Close(); Restart-Nyx } catch { Log "Enregistrement : $_" } })
        if (Ui-IsLight) { try { [NyxFlip]::Apply($sw) } catch { } }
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
if ($useCapture) { $script:glass = New-Object NyxGlass($win, $U.Pill, $U.Inner, $U.GlassImg, $U.GlassRim, [double]$PT, [double]$WinW, [bool]$float, [bool]$streamVisible); $script:glass.Frost = $frostMode }
if ($useCapture -and $streamMode -eq 2) {
    # mode auto : toutes les 10 s, on regarde si OBS (ou autre) est ouvert, et Nyx se rend visible ou se cache
    $streamTimer = New-Object System.Windows.Threading.DispatcherTimer; $streamTimer.Interval = [TimeSpan]::FromSeconds(10)
    $streamTimer.Add_Tick({
        try {
            $sv = Stream-AppRunning
            if ($sv -ne $script:streamVisible) {
                $script:streamVisible = $sv
                if ($script:glass) { $script:glass.Below = $sv }
                if (-not $script:snapMode -and $script:hwnd -ne [IntPtr]::Zero) { [void][NyxWin]::SetWindowDisplayAffinity($script:hwnd, $(if ($sv) { 0 } else { 0x11 })) }
                Log $(if ($sv) { 'Logiciel de stream détecté : Nyx devient visible.' } else { 'Plus de stream : Nyx se cache des captures (vrai verre).' })
            }
        } catch { }
    })
    $streamTimer.Start()
}
$topTimer = New-Object System.Windows.Threading.DispatcherTimer
$topTimer.Interval = [TimeSpan]::FromSeconds(2)
$topTimer.Add_Tick({ if ($script:hwnd -ne [IntPtr]::Zero -and -not $S.typing) { [NyxWin]::Top($script:hwnd) }; if ($script:barOn -and $script:barHwnd) { [NyxWin]::Top($script:barHwnd) } })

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
        # apparition (option « Animation d'entrée »)
        switch ($T.EnterAnim) {
            'slide' { $drop = New-Object System.Windows.Media.TranslateTransform(0, -90); $U.Stack.RenderTransform = $drop; Anim $drop $P.TY 0 520 $easeOut 150 }
            'fade' { $win.Opacity = 0; Anim $win $P.Op 1 700 $easeOut 150 }
            'grow' {
                $grow = New-Object System.Windows.Media.ScaleTransform(0.15, 0.15); $U.Stack.RenderTransformOrigin = New-Object System.Windows.Point(0.5, 0); $U.Stack.RenderTransform = $grow
                $win.Opacity = 0; Anim $win $P.Op 1 250 $easeOut 150
                $popE = New-Object System.Windows.Media.Animation.BackEase; $popE.EasingMode = 'EaseOut'; $popE.Amplitude = 0.6
                Anim $grow $P.SX 1 620 $popE 150; Anim $grow $P.SY 1 620 $popE 150
            }
            default {
                $drop = New-Object System.Windows.Media.TranslateTransform(0, -90); $U.Stack.RenderTransform = $drop
                $bo = New-Object System.Windows.Media.Animation.BounceEase; $bo.Bounces = 2; $bo.Bounciness = 3; $bo.EasingMode = 'EaseOut'
                Anim $drop $P.TY 0 900 $bo 150
            }
        }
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
