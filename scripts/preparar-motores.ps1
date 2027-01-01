# Últimos ajustes nos motores: caminhos com acento (UTF-8), nenhuma janela preta ao abrir e as bibliotecas do Visual C++ ao lado.
$ErrorActionPreference = 'Stop'; $PSNativeCommandUseErrorActionPreference = $true
$m = "$(Split-Path $PSScriptRoot)\motores-windows"
@'
<?xml version="1.0" encoding="UTF-8" standalone="yes"?>
<assembly xmlns="urn:schemas-microsoft-com:asm.v1" manifestVersion="1.0"><application xmlns="urn:schemas-microsoft-com:asm.v3"><windowsSettings>
<activeCodePage xmlns="http://schemas.microsoft.com/SMI/2019/WindowsSettings">UTF-8</activeCodePage>
<longPathAware xmlns="http://schemas.microsoft.com/SMI/2016/WindowsSettings">true</longPathAware>
</windowsSettings></application></assembly>
'@ | Set-Content -Encoding utf8NoBOM "$env:TEMP\utf8.manifest"
Get-ChildItem "$m\texto" -Filter 'llama-*-impl.dll' | Where-Object Name -ne 'llama-server-impl.dll' | Remove-Item  # ferramentas que o aplicativo não usa
if (Test-Path "$m\cpu") { Copy-Item "$m\cpu\*.dll" "$m\video" -Force; Remove-Item -Recurse "$m\cpu" }  # variantes de processador feitas com o Clang
# FFmpeg em versão LGPL, sem partes proprietárias: junta os quadros, as cenas e a trilha.
if (!(Test-Path "$m\video\ffmpeg.exe")) {
  $PSNativeCommandUseErrorActionPreference = $false
  foreach ($f in 'ffmpeg-n8.1-latest-win64-lgpl-8.1', 'ffmpeg-n9.1-latest-win64-lgpl-9.1', 'ffmpeg-master-latest-win64-lgpl') {
    curl.exe -fsSL --retry 3 -o "$env:TEMP\ff.zip" "https://github.com/BtbN/FFmpeg-Builds/releases/download/latest/$f.zip"; if (!$LASTEXITCODE) { break }
  }
  if ($LASTEXITCODE) { throw 'O FFmpeg não baixou' }; $PSNativeCommandUseErrorActionPreference = $true; "FFmpeg: $f"
  Expand-Archive -Force "$env:TEMP\ff.zip" "$env:TEMP\ff"; Copy-Item "$env:TEMP\ff\$f\bin\ffmpeg.exe" "$m\video"; Copy-Item "$env:TEMP\ff\$f\LICENSE.txt" "$m\video\FFmpeg-LICENSE.txt"
}
foreach ($e in Get-ChildItem $m -Recurse -Filter *.exe) {
  mt.exe -nologo -manifest "$env:TEMP\utf8.manifest" "-outputresource:$($e.FullName);1"
  editbin.exe /NOLOGO /SUBSYSTEM:WINDOWS $e.FullName
}
$crt = (Get-ChildItem "$env:VCToolsRedistDir\x64" -Directory -Filter 'Microsoft.VC*.CRT' | Select-Object -First 1).FullName
foreach ($d in "$m\video", "$m\texto") { Copy-Item "$crt\*.dll" $d -Force }
"CRT=$crt" >> $env:GITHUB_ENV
