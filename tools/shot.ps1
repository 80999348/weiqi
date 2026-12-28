param([string]$exe, [string]$out, [string]$clicks="", [string]$arg="", [int]$wait=8, [int]$after=3)
Add-Type -AssemblyName System.Drawing
Add-Type @"
using System; using System.Runtime.InteropServices;
public class W {
  [DllImport("user32.dll")] public static extern bool PrintWindow(IntPtr h, IntPtr dc, uint f);
  [DllImport("user32.dll")] public static extern bool GetWindowRect(IntPtr h, out RECT r);
  [DllImport("user32.dll")] public static extern bool EnumWindows(EnumProc p, IntPtr l);
  [DllImport("user32.dll")] public static extern bool IsWindowVisible(IntPtr h);
  [DllImport("user32.dll")] public static extern uint GetWindowThreadProcessId(IntPtr h, out uint pid);
  [DllImport("user32.dll")] public static extern bool PostMessage(IntPtr h, uint m, IntPtr w, IntPtr l);
  [DllImport("user32.dll")] public static extern bool ClientToScreen(IntPtr h, ref POINT p);
  [DllImport("user32.dll")] public static extern bool EnumChildWindows(IntPtr h, EnumProc p, IntPtr l);
  public struct POINT { public int X, Y; }
  // 面板是子窗口: 找到最大的子窗口, 返回它相对窗体客户区的偏移
  public static int[] PanelOffset(IntPtr form) {
    POINT c = new POINT(); ClientToScreen(form, ref c);
    IntPtr best = IntPtr.Zero; int area = 0;
    EnumChildWindows(form, delegate(IntPtr h, IntPtr l) {
      if (!IsWindowVisible(h)) return true;
      RECT r; GetWindowRect(h, out r);
      int a = (r.R - r.L) * (r.B - r.T);
      if (a > area) { area = a; best = h; }
      return true;
    }, IntPtr.Zero);
    if (best == IntPtr.Zero) return new int[] { 0, 0 };
    RECT pr; GetWindowRect(best, out pr);
    return new int[] { pr.L - c.X, pr.T - c.Y };
  }
  public struct RECT { public int L, T, R, B; }
  public delegate bool EnumProc(IntPtr h, IntPtr l);
  public static IntPtr Find(uint pid) {
    IntPtr best = IntPtr.Zero; int area = 0;
    EnumWindows(delegate(IntPtr h, IntPtr l) {
      uint p; GetWindowThreadProcessId(h, out p);
      if (p != pid || !IsWindowVisible(h)) return true;
      RECT r; GetWindowRect(h, out r);
      int a = (r.R - r.L) * (r.B - r.T);
      if (a > area) { area = a; best = h; }
      return true;
    }, IntPtr.Zero);
    return best;
  }
}
"@
if ($arg -ne "") { $p = Start-Process -FilePath $exe -ArgumentList $arg -PassThru }
else { $p = Start-Process -FilePath $exe -PassThru }
Start-Sleep -Seconds $wait
$h = [W]::Find([uint32]$p.Id)
if ($h -eq [IntPtr]::Zero) { Write-Output "nowin"; exit 1 }
$off = [W]::PanelOffset($h)
Write-Output ("panel offset: {0},{1}" -f $off[0], $off[1])
foreach ($c in ($clicks -split ";")) {
  if ($c -eq "") { continue }
  # "h" 前缀 = 只移动鼠标不点击(测悬停/闪烁)
  $hoverOnly = $false
  if ($c.StartsWith('h')) { $hoverOnly = $true; $c = $c.Substring(1) }
  $xy = $c -split ","
  # 注意: 坐标是【面板】坐标(消息不经过平移), 面板在工具栏下方
  $lp = [IntPtr]([int]$xy[0] + ([int]$xy[1] -shl 16))
  [W]::PostMessage($h, 0x0200, [IntPtr]0, $lp) | Out-Null
  if (-not $hoverOnly) {
    [W]::PostMessage($h, 0x0201, [IntPtr]1, $lp) | Out-Null
    [W]::PostMessage($h, 0x0202, [IntPtr]0, $lp) | Out-Null
  }
  Start-Sleep -Seconds $after
}
Start-Sleep -Seconds 1
$r = New-Object W+RECT
[W]::GetWindowRect($h, [ref]$r) | Out-Null
$bmp = New-Object System.Drawing.Bitmap ($r.R - $r.L), ($r.B - $r.T)
$g = [System.Drawing.Graphics]::FromImage($bmp)
$hdc = $g.GetHdc()
[W]::PrintWindow($h, $hdc, 0) | Out-Null
$g.ReleaseHdc($hdc); $g.Dispose()
$bmp.Save($out, [System.Drawing.Imaging.ImageFormat]::Png)
$bmp.Dispose()
[W]::PostMessage($h, 0x0010, [IntPtr]0, [IntPtr]0) | Out-Null
Start-Sleep -Seconds 4
Stop-Process -Id $p.Id -ErrorAction SilentlyContinue
Write-Output "shot=True"
