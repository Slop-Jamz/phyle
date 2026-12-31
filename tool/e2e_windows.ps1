# Checks what Phyle does with Windows itself: starting hidden, staying by the
# clock, File Explorer's menu and one running copy. Expects dist\Phyle-windows-x64.
$ErrorActionPreference = 'Stop'
$exe = (Resolve-Path dist\Phyle-windows-x64\Phyle.exe).Path
New-Item -ItemType Directory -Force shots | Out-Null
$failed = 0
function Check($name, $ok) {
  if ($ok) { Write-Output "PASS $name" } else { Write-Output "FAIL $name"; $script:failed = 1 }
}
Add-Type @'
using System; using System.Runtime.InteropServices;
public static class W {
  [DllImport("user32.dll", CharSet=CharSet.Unicode)] public static extern IntPtr FindWindow(string c, string t);
  [DllImport("user32.dll")] public static extern bool IsWindowVisible(IntPtr w);
  [DllImport("user32.dll")] public static extern bool PostMessage(IntPtr w, uint m, IntPtr a, IntPtr b);
  [DllImport("winmm.dll", CharSet=CharSet.Unicode)] public static extern bool PlaySound(string f, IntPtr m, uint flags);
}
'@
Add-Type -AssemblyName System.Windows.Forms, System.Drawing
function Window { [W]::FindWindow('FLUTTER_RUNNER_WIN32_WINDOW', 'Phyle') }
function Running { @(Get-Process Phyle -ErrorAction SilentlyContinue).Count }
function Shot($name) {
  $b = [System.Windows.Forms.Screen]::PrimaryScreen.Bounds
  $i = New-Object System.Drawing.Bitmap $b.Width, $b.Height
  [System.Drawing.Graphics]::FromImage($i).CopyFromScreen(0, 0, 0, 0, $i.Size)
  $i.Save("$pwd\shots\$name.png")
}

# The settings as the app would have saved them.
$prefs = "$env:APPDATA\app\phyle"
New-Item -ItemType Directory -Force $prefs | Out-Null
@{ 'flutter.settings' = '{"launchAtLogin":true,"explorerMenu":true}' } | ConvertTo-Json | Set-Content -Encoding ascii "$prefs\shared_preferences.json"

Start-Process $exe '--background'
Start-Sleep 12
Check 'starts hidden' ((Running) -eq 1 -and (Window) -ne [IntPtr]::Zero -and -not [W]::IsWindowVisible((Window)))
$saved = Get-Content "$prefs\shared_preferences.json" -Raw
Check 'reads its settings and makes a key' ($saved -match 'flutter.identity')
$listening = @(Get-NetTCPConnection -State Listen -OwningProcess (Get-Process Phyle).Id -ErrorAction SilentlyContinue)
Check 'is ready to receive while hidden' ($listening.Count -ge 1)
$run = (Get-ItemProperty 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Run').Phyle
Check 'starts at login' ($run -eq "`"$exe`" --background")
foreach ($kind in '*', 'Directory') {
  $command = (Get-Item -LiteralPath "HKCU:\Software\Classes\$kind\shell\Phyle\command").GetValue('')
  Check "is in the menu of $kind" ($command -eq "`"$exe`" `"%1`"")
}

# As File Explorer does it: one start per selected item, all at once.
$folder = "$env:TEMP\Trip caf$([char]0xe9)"
New-Item -ItemType Directory -Force "$folder\day 1" | Out-Null
Set-Content "$folder\day 1\a.txt" 'one'; Set-Content "$folder\b.txt" 'two'
foreach ($n in 1..3) { Set-Content "$env:TEMP\picked $n.txt" $n }
foreach ($path in @($folder) + (1..3 | ForEach-Object { "$env:TEMP\picked $_.txt" })) { Start-Process $exe "`"$path`"" }
Start-Sleep 6
Check 'one copy keeps running' ((Running) -eq 1)
Check 'comes to the front with the files' ([W]::IsWindowVisible((Window)))
Shot 'files'

[W]::PostMessage((Window), 0x10, [IntPtr]::Zero, [IntPtr]::Zero) | Out-Null
Start-Sleep 3
Check 'closing leaves it by the clock' ((Running) -eq 1 -and -not [W]::IsWindowVisible((Window)))
Start-Process $exe
Start-Sleep 3
Check 'opening it again shows it' ((Running) -eq 1 -and [W]::IsWindowVisible((Window)))
Get-Process Phyle | Stop-Process; Start-Sleep 2

# Switched off, closing ends it, and a first start takes files too.
@{ 'flutter.settings' = '{}' } | ConvertTo-Json | Set-Content -Encoding ascii "$prefs\shared_preferences.json"
Start-Process $exe "`"$folder`""
Start-Sleep 10
Shot 'first-start'
[W]::PostMessage((Window), 0x10, [IntPtr]::Zero, [IntPtr]::Zero) | Out-Null
Start-Sleep 4
Check 'without the setting, closing ends it' ((Running) -eq 0)

$wav = "$(Split-Path $exe)\data\flutter_assets\assets\request.wav"
Check 'the chimes are included' (Test-Path $wav)
Write-Output "plays here: $([W]::PlaySound($wav, [IntPtr]::Zero, 0x20002))"
exit $failed
