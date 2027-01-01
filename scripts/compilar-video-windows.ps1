# Compila o motor de vídeo (stable-diffusion.cpp) para Windows, com placa de vídeo (Vulkan) e todas as variantes de processador.
# Precisa do Visual Studio Build Tools, do Ninja e do Vulkan SDK. Rode em um terminal do desenvolvedor x64.
$ErrorActionPreference = 'Stop'; $PSNativeCommandUseErrorActionPreference = $true
$raiz = Split-Path $PSScriptRoot; $w = if ($env:WORK) { $env:WORK } else { "$env:TEMP\motores" }; $saida = "$raiz\motores-windows\video"
New-Item -ItemType Directory -Force $w, $saida | Out-Null
git init -q "$w\sd"; git -C "$w\sd" fetch -q --depth 1 https://github.com/leejet/stable-diffusion.cpp (Get-Content "$PSScriptRoot\video-commit.txt").Trim(); git -C "$w\sd" checkout -q FETCH_HEAD
git -C "$w\sd" submodule update -q --init --depth 1 ggml thirdparty/libwebp thirdparty/libwebm thirdparty/opus
cmake -S "$w\sd" -B "$w\b" -G Ninja -DCMAKE_BUILD_TYPE=Release '-DCMAKE_CXX_FLAGS=/bigobj /EHsc' -DSD_VULKAN=ON -DSD_BUILD_SHARED_LIBS=ON -DSD_BUILD_SHARED_GGML_LIB=ON -DGGML_BACKEND_DL=ON -DGGML_NATIVE=OFF -DGGML_CPU_ALL_VARIANTS=ON -DGGML_OPENMP=OFF -DSD_OPENSSL=OFF -DSD_SERVER_BUILD_FRONTEND=OFF | Select-Object -Last 8
cmake --build "$w\b" | Select-Object -Last 3
Copy-Item "$w\b\bin\sd-cli.exe" $saida; Get-ChildItem "$w\b\bin" -Filter '*.dll' | Copy-Item -Destination $saida
Get-ChildItem $saida | Select-Object Name, Length | Format-Table -AutoSize
