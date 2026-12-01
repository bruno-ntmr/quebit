<#
.SYNOPSIS
  Takes a README screenshot of the Windows app in demo mode (2000 torrents, no notifications) at 2810×1680 px.
  Run in the VM after a Release build; scale the PNG to 1405×840 for .github/assets/screenshots.
.EXAMPLE
  ./scripts/screenshot.ps1 dark 0 C:\Users\Public\win-dark.png        # General tab, a downloading torrent
  ./scripts/screenshot.ps1 light 1 C:\Users\Public\win-light.png 2    # Files tab of a multi-file torrent
#>
param([string]$theme, [int]$tab, [string]$out, [int]$row = 8)
Add-Type -AssemblyName UIAutomationClient, UIAutomationTypes, System.Drawing
Add-Type -Namespace W -Name U -MemberDefinition @'
[DllImport("user32.dll")] public static extern bool SetProcessDPIAware();
[DllImport("user32.dll")] public static extern bool SetWindowPos(IntPtr h, IntPtr a, int x, int y, int cx, int cy, uint f);
[DllImport("user32.dll")] public static extern bool SetForegroundWindow(IntPtr h);
[DllImport("user32.dll")] public static extern bool SetCursorPos(int x, int y);
[DllImport("user32.dll")] public static extern void mouse_event(int f, int x, int y, int d, int e);
[DllImport("dwmapi.dll")] public static extern int DwmGetWindowAttribute(IntPtr h, int a, out RECT r, int s);
[StructLayout(LayoutKind.Sequential)] public struct RECT { public int L, T, R, B; }
'@
[W.U]::SetProcessDPIAware() | Out-Null
$AE=[System.Windows.Automation.AutomationElement]; $TS=[System.Windows.Automation.TreeScope]
Get-Process QueBit -ea 0 | Stop-Process -Force; Start-Sleep 1
$p = Start-Process 'C:\src\QueBit\windows\src\QueBit.App\bin\Release\net10.0-windows\QueBit.exe' -ArgumentList '--demo','2000','--static','--no-notify','--theme',$theme,'--lang','en' -PassThru
Start-Sleep 7
$h = (Get-Process -Id $p.Id).MainWindowHandle
[W.U]::SetWindowPos($h, [IntPtr]::Zero, 40, 40, 2810, 1680, 0x0040) | Out-Null
[W.U]::SetForegroundWindow($h) | Out-Null
Start-Sleep 2
$main = $AE::RootElement.FindFirst($TS::Children,(New-Object System.Windows.Automation.PropertyCondition($AE::ProcessIdProperty,$p.Id)))
$rows=$main.FindAll($TS::Descendants,(New-Object System.Windows.Automation.PropertyCondition($AE::ControlTypeProperty,[System.Windows.Automation.ControlType]::DataItem)))
$r=$rows[$row].Current.BoundingRectangle
[W.U]::SetCursorPos([int]($r.X+80),[int]($r.Y+$r.Height/2)); [W.U]::mouse_event(2,0,0,0,0); [W.U]::mouse_event(4,0,0,0,0); Start-Sleep 2
if ($tab -gt 0) {
  $tabs=$main.FindAll($TS::Descendants,(New-Object System.Windows.Automation.PropertyCondition($AE::ControlTypeProperty,[System.Windows.Automation.ControlType]::TabItem)))
  $tabs[$tab].GetCurrentPattern([System.Windows.Automation.SelectionItemPattern]::Pattern).Select(); Start-Sleep 2
}
[W.U]::SetCursorPos(3400, 1880); Start-Sleep 14   # cursor away, let speeds tick
$rect = New-Object W.U+RECT
[W.U]::DwmGetWindowAttribute($h, 9, [ref]$rect, 16) | Out-Null   # extended frame bounds, no shadow
$w=$rect.R-$rect.L; $hh=$rect.B-$rect.T
$bmp = New-Object System.Drawing.Bitmap $w, $hh
$g=[System.Drawing.Graphics]::FromImage($bmp); $g.CopyFromScreen($rect.L, $rect.T, 0, 0, $bmp.Size); $g.Dispose()
$bmp.Save($out, [System.Drawing.Imaging.ImageFormat]::Png); $bmp.Dispose()
"saved $out ${w}x${hh}"
Stop-Process $p -Force
