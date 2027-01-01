# Instala o aplicativo de verdade, abre, confere a tela e a memória entre aberturas, e desinstala.
$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName System.Windows.Forms, System.Drawing
Add-Type 'using System;using System.Runtime.InteropServices;public class W{[DllImport("user32.dll")]public static extern bool SetForegroundWindow(IntPtr h);[DllImport("user32.dll")]public static extern bool ShowWindow(IntPtr h,int c);}'
$telas = "$PWD\app\build\telas"; New-Item -ItemType Directory -Force $telas | Out-Null; $falhas = 0
function Confere($nome, $ok) { if ($ok) { "OK    $nome" } else { "FALHA $nome"; $script:falhas++ } }
function Foto($nome) { $b = [Windows.Forms.Screen]::PrimaryScreen.Bounds; $i = New-Object Drawing.Bitmap $b.Width, $b.Height; $g = [Drawing.Graphics]::FromImage($i); $g.CopyFromScreen(0, 0, 0, 0, $i.Size); $i.Save("$telas\$nome.png"); $g.Dispose(); $i.Dispose() }
$setup = Get-ChildItem /tmp/saida -Filter '*-Setup.exe' | Select-Object -First 1; "$($setup.Name) $([math]::Round($setup.Length/1MB)) MB"
Start-Process -Wait $setup.FullName -ArgumentList '/VERYSILENT', '/SUPPRESSMSGBOXES', '/NORESTART', '/LOG=instalacao.log'
$exe = "$env:LOCALAPPDATA\Programs\Claquete\Claquete.exe"; Confere 'instala sem administrador' (Test-Path $exe)
Confere 'atalho no menu Iniciar' (Test-Path "$env:APPDATA\Microsoft\Windows\Start Menu\Programs\Claquete.lnk")
$p = Start-Process $exe -PassThru; Start-Sleep 12; $p.Refresh()
Confere 'abre' (!$p.HasExited -and $p.MainWindowTitle -eq 'Claquete')
[W]::ShowWindow($p.MainWindowHandle, 3) | Out-Null; [W]::SetForegroundWindow($p.MainWindowHandle) | Out-Null; Start-Sleep 3; Foto '30-instalado'
Confere 'nenhuma janela de console' (@(Get-Process | Where-Object { $_.MainWindowTitle -match 'llama|sd-cli' }).Count -eq 0)
$q = Start-Process $exe -PassThru; Start-Sleep 4; $q.Refresh(); Confere 'abrir de novo usa a mesma janela' $q.HasExited
$motor = Get-Process llama-server -ErrorAction SilentlyContinue
$p.CloseMainWindow() | Out-Null; Start-Sleep 4; $p.Refresh(); Confere 'fecha' $p.HasExited
Confere 'nenhum motor fica aberto' (@(Get-Process llama-server, sd-cli, ffmpeg -ErrorAction SilentlyContinue).Count -eq 0)
Confere 'atualização por cima' ((Start-Process -Wait -PassThru $setup.FullName -ArgumentList '/VERYSILENT', '/SUPPRESSMSGBOXES').ExitCode -eq 0)
$run = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Run'; Set-ItemProperty $run Claquete "`"$exe`" --segundo-plano"
$p = Start-Process $exe -ArgumentList '--segundo-plano' -PassThru; Start-Sleep 8; $p.Refresh()
Confere 'abre escondido junto com o Windows' (!$p.HasExited -and $p.MainWindowHandle -eq 0)
$q = Start-Process $exe -PassThru; Start-Sleep 4; $p.Refresh(); Confere 'abrir de novo mostra a janela' ($p.MainWindowHandle -ne 0)
$p.CloseMainWindow() | Out-Null; Start-Sleep 4; $p.Refresh(); Confere 'fecha sem nada no calendário' $p.HasExited
$un = Get-ChildItem "$env:LOCALAPPDATA\Programs\Claquete" -Filter 'unins*.exe' | Select-Object -First 1
Start-Process -Wait $un.FullName -ArgumentList '/VERYSILENT', '/SUPPRESSMSGBOXES'; Start-Sleep 3
Confere 'não abre mais com o Windows' ($null -eq (Get-ItemProperty $run -Name Claquete -ErrorAction SilentlyContinue)); Confere 'desinstala' (!(Test-Path $exe)); Confere 'dados da pessoa ficam' (Test-Path "$env:LOCALAPPDATA\Claquete")
exit $falhas
