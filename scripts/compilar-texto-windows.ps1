# Compila o motor de texto (llama.cpp), que escreve ideias e roteiros e cria as vozes.
$ErrorActionPreference = 'Stop'; $PSNativeCommandUseErrorActionPreference = $true
$raiz = Split-Path $PSScriptRoot; $w = if ($env:WORK) { $env:WORK } else { "$env:TEMP\motores" }; $saida = "$raiz\motores-windows\texto"
New-Item -ItemType Directory -Force $w, $saida | Out-Null
git init -q "$w\llama"; git -C "$w\llama" fetch -q --depth 1 https://github.com/ggml-org/llama.cpp (Get-Content "$PSScriptRoot\llama-commit.txt").Trim(); git -C "$w\llama" checkout -q FETCH_HEAD
# Ajuste nosso: a descrição da voz entra antes da fala, como no programa original do Qwen3-TTS.
git -C "$w\llama" apply --ignore-whitespace "$PSScriptRoot\voz.patch"
cmake -S "$w\llama" -B "$w\b" -G Ninja -DCMAKE_BUILD_TYPE=Release -DGGML_BACKEND_DL=ON -DGGML_NATIVE=OFF -DGGML_CPU_ALL_VARIANTS=ON -DGGML_OPENMP=OFF -DGGML_VULKAN=ON -DBUILD_SHARED_LIBS=ON -DLLAMA_CURL=OFF -DLLAMA_OPENSSL=OFF -DLLAMA_BUILD_TESTS=OFF -DLLAMA_BUILD_EXAMPLES=OFF -DLLAMA_BUILD_WEBUI=OFF | Select-Object -Last 3
cmake --build "$w\b" | Select-Object -Last 2
Copy-Item "$w\b\bin\llama-server.exe" $saida; Get-ChildItem "$w\b\bin" -Filter '*.dll' | Copy-Item -Destination $saida
Get-ChildItem $saida | Select-Object Name, Length | Format-Table -AutoSize
