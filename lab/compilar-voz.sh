set -e; W=/tmp/m; mkdir -p $W /tmp/ll; L=$PWD/lab
git init -q $W/ll; git -C $W/ll fetch -q --depth 1 https://github.com/ggml-org/llama.cpp $(cat $L/llama.txt); git -C $W/ll checkout -q FETCH_HEAD; git -C $W/ll apply $L/voz.patch
cmake -S $W/ll -B $W/b2 -G Ninja -DCMAKE_BUILD_TYPE=Release -DGGML_NATIVE=OFF -DGGML_AVX=ON -DGGML_AVX2=ON -DGGML_FMA=ON -DGGML_F16C=ON -DGGML_BMI2=ON -DGGML_OPENMP=OFF -DBUILD_SHARED_LIBS=OFF -DLLAMA_CURL=OFF -DLLAMA_OPENSSL=OFF -DLLAMA_BUILD_TESTS=OFF -DLLAMA_BUILD_EXAMPLES=OFF -DLLAMA_BUILD_WEBUI=OFF | tail -3
cmake --build $W/b2 --target llama-server llama-tts llama-quantize | tail -2; cp $W/b2/bin/llama-server $W/b2/bin/llama-tts $W/b2/bin/llama-quantize /tmp/ll/; tar czf /tmp/ll.tgz -C /tmp ll
