# Recompila só a parte do processador do motor de vídeo com o Clang: nos testes, cada etapa ficou cerca de 1,4 vez mais rápida que com o MSVC.
$ErrorActionPreference = 'Stop'; $PSNativeCommandUseErrorActionPreference = $true
$raiz = Split-Path $PSScriptRoot; $w = if ($env:WORK) { $env:WORK } else { "$env:TEMP\motores" }; $saida = "$raiz\motores-windows\cpu"
New-Item -ItemType Directory -Force $w, $saida | Out-Null; $env:Path = "C:\Program Files\LLVM\bin;$env:Path"
git init -q "$w\sd"; git -C "$w\sd" fetch -q --depth 1 https://github.com/leejet/stable-diffusion.cpp (Get-Content "$PSScriptRoot\video-commit.txt").Trim(); git -C "$w\sd" checkout -q FETCH_HEAD
git -C "$w\sd" submodule update -q --init --depth 1 ggml thirdparty/libwebp thirdparty/libwebm thirdparty/opus
# O Clang exige declarar o AVX-VNNI; o MSVC não.
$c = "$w\sd\ggml\src\ggml-cpu\CMakeLists.txt"; $t = Get-Content $c -Raw; $alvo = 'list(APPEND ARCH_DEFINITIONS __AVXVNNI__ GGML_AVX_VNNI)'
if (!$t.Contains($alvo)) { throw 'o ajuste do AVX-VNNI não se aplica mais' }
Set-Content $c $t.Replace($alvo, "$alvo`n if (CMAKE_C_COMPILER_ID STREQUAL `"Clang`")`n list(APPEND ARCH_FLAGS -mavxvnni)`n endif()") -NoNewline
$d = '/D_ALLOW_COMPILER_AND_STL_VERSION_MISMATCH'
cmake -S "$w\sd" -B "$w\b" -G Ninja -DCMAKE_BUILD_TYPE=Release -DCMAKE_C_COMPILER=clang-cl -DCMAKE_CXX_COMPILER=clang-cl "-DCMAKE_C_FLAGS=$d" "-DCMAKE_CXX_FLAGS=/EHsc $d" -DSD_BUILD_SHARED_LIBS=ON -DSD_BUILD_SHARED_GGML_LIB=ON -DGGML_BACKEND_DL=ON -DGGML_NATIVE=OFF -DGGML_CPU_ALL_VARIANTS=ON -DGGML_OPENMP=OFF -DSD_OPENSSL=OFF -DSD_SERVER_BUILD_FRONTEND=OFF | Select-Object -Last 2
$alvos = @(ninja -C "$w\b" -t targets all | Select-String '^ggml-cpu-[a-z0-9]+:' | ForEach-Object { $_.Line.Split(':')[0] }); "Variantes: $alvos"
cmake --build "$w\b" --target $alvos | Select-Object -Last 2
Copy-Item "$w\b\bin\ggml-cpu-*.dll" $saida; Get-ChildItem $saida | Select-Object Name, Length | Format-Table -AutoSize
