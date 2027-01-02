set -e; W=/tmp/m; mkdir -p $W /tmp/sd; L=$PWD/lab
git init -q $W/sd; git -C $W/sd fetch -q --depth 1 https://github.com/leejet/stable-diffusion.cpp $(cat $L/sd.txt); git -C $W/sd checkout -q FETCH_HEAD; git -C $W/sd submodule update -q --init --depth 1 ggml thirdparty/libwebp thirdparty/libwebm thirdparty/opus
# duas variantes bastam para as máquinas do GitHub
cmake -S $W/sd -B $W/b1 -G Ninja -DCMAKE_BUILD_TYPE=Release -DGGML_NATIVE=OFF -DGGML_AVX=ON -DGGML_AVX2=ON -DGGML_FMA=ON -DGGML_F16C=ON -DGGML_BMI2=ON -DGGML_OPENMP=OFF -DSD_OPENSSL=OFF -DSD_SERVER_BUILD_FRONTEND=OFF -DCMAKE_RUNTIME_OUTPUT_DIRECTORY=$W/out1 | tail -3
cmake --build $W/b1 --target sd-cli | tail -1; cp $(find $W -name sd-cli -type f | head -1) /tmp/sd/sd-cli-avx2
cmake -S $W/sd -B $W/b2 -G Ninja -DCMAKE_BUILD_TYPE=Release -DGGML_NATIVE=OFF -DGGML_AVX=ON -DGGML_AVX2=ON -DGGML_FMA=ON -DGGML_F16C=ON -DGGML_BMI2=ON -DGGML_AVX512=ON -DGGML_AVX512_VBMI=ON -DGGML_AVX512_VNNI=ON -DGGML_AVX512_BF16=ON -DGGML_OPENMP=OFF -DSD_OPENSSL=OFF -DSD_SERVER_BUILD_FRONTEND=OFF | tail -3
cmake --build $W/b2 --target sd-cli | tail -1; cp $(find $W/b2 -name sd-cli -type f | head -1) /tmp/sd/sd-cli-avx512
cat > /tmp/sd/sd-cli <<'X'
#!/bin/bash
d=$(dirname "$0"); if grep -q avx512_bf16 /proc/cpuinfo; then exec $d/sd-cli-avx512 "$@"; else exec $d/sd-cli-avx2 "$@"; fi
X
chmod +x /tmp/sd/*; ldd /tmp/sd/sd-cli-avx2 | head; tar czf /tmp/sd.tgz -C /tmp sd
