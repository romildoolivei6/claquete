set -e; W=/tmp/m; mkdir -p $W /tmp/mot; L=$PWD/lab
git init -q $W/sd; git -C $W/sd fetch -q --depth 1 https://github.com/leejet/stable-diffusion.cpp $(cat $L/sd.txt); git -C $W/sd checkout -q FETCH_HEAD; git -C $W/sd submodule update -q --init --depth 1 ggml thirdparty/libwebp thirdparty/libwebm thirdparty/opus
git init -q $W/ll; git -C $W/ll fetch -q --depth 1 https://github.com/ggml-org/llama.cpp $(cat $L/llama.txt); git -C $W/ll checkout -q FETCH_HEAD; git -C $W/ll apply $L/voz.patch
F="-G Ninja -DCMAKE_BUILD_TYPE=Release -DGGML_BACKEND_DL=ON -DGGML_NATIVE=OFF -DGGML_CPU_ALL_VARIANTS=ON -DGGML_OPENMP=OFF"
cmake -S $W/sd -B $W/b1 $F -DSD_BUILD_SHARED_LIBS=ON -DSD_BUILD_SHARED_GGML_LIB=ON -DSD_OPENSSL=OFF -DSD_SERVER_BUILD_FRONTEND=OFF | tail -5; cmake --build $W/b1 | tail -2
cmake -S $W/ll -B $W/b2 $F -DBUILD_SHARED_LIBS=ON -DLLAMA_CURL=OFF -DLLAMA_OPENSSL=OFF -DLLAMA_BUILD_TESTS=OFF -DLLAMA_BUILD_EXAMPLES=OFF -DLLAMA_BUILD_WEBUI=OFF | tail -3; cmake --build $W/b2 | tail -2
mkdir -p /tmp/mot/video /tmp/mot/texto; cp -a $W/b1/bin/* /tmp/mot/video/; cp -a $W/b2/bin/llama-server $W/b2/bin/llama-tts $W/b2/bin/*.so* /tmp/mot/texto/; ls /tmp/mot/*; tar czf /tmp/mot.tgz -C /tmp mot
