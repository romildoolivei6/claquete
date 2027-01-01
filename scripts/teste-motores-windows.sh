#!/usr/bin/env bash
# Confere o motor de vídeo no caminho da placa (aqui, Vulkan por software) contra o processador, com o modelo de verdade e uma etapa só.
set -uo pipefail
M=$PWD/motores-windows/video; O=$PWD/app/build/placa; mkdir -p $O; W=/d/teste; mkdir -p $W 2>/dev/null || W=/c/teste; mkdir -p $W; cd $W; H=https://huggingface.co
curl -fsSL -o dit.gguf $H/Green-Sky/FastWan2.2-TI2V-5B-FullAttn-GGUF/resolve/main/FastWan2.2-TI2V-5B-q6_k.gguf & curl -fsSL -o t5.gguf $H/city96/umt5-xxl-encoder-gguf/resolve/main/umt5-xxl-encoder-Q4_K_M.gguf &
curl -fsSL -o tae.safetensors $H/Kijai/WanVideo_comfy/resolve/main/taew2_2.safetensors & wait
export GGML_VK_VISIBLE_DEVICES=0  # aceita o Vulkan por software, que o motor ignora sozinho
echo "== placas no motor de vídeo"; "$M/sd-cli.exe" --list-devices 2>&1 | tail -2; echo "== placas no motor de texto"; "$M/../texto/llama-server.exe" --list-devices 2>&1 | tail -1
echo "A red apple on a wooden table, soft daylight, static camera." > cena.txt
S="GGML_VK_DISABLE_COOPMAT=1 GGML_VK_DISABLE_COOPMAT2=1"
roda() { local n=$1 b=$2; shift 2; local i=$(date +%s); mkdir -p $n; env "$@" timeout 2400 "$M/sd-cli.exe" --backend $b -M vid_gen --diffusion-model dit.gguf --t5xxl t5.gguf --taesd tae.safetensors --prompt-file cena.txt --steps 1 --sigmas 1,0 --sampling-method lcm --cfg-scale 1 -W 256 -H 256 --video-frames 9 --fps 24 -s 7 --rng cpu -v -o $n/q_%04d.png > $n.log 2>&1; local c=$?
  echo "== $n: código $c em $(( $(date +%s)-i )) s, $(ls $n | wc -l) quadros"; tr '\r' '\n' < $n.log | grep -aE "s/it|completed in|ERROR|WARN" | tail -8 | cut -c1-160; cp $n/q_0004.png $O/$n.png; }
roda cpu cpu A=1
roda placa Vulkan0 $S
roda placa_texto_cpu te=cpu,diffusion=Vulkan0,vae=cpu $S
roda placa_rapida te=cpu,diffusion=Vulkan0,vae=cpu A=1
pip install -q pillow numpy; PYTHONIOENCODING=utf-8 python - <<'P'
import numpy as n
from PIL import Image
g=lambda p:n.asarray(Image.open(p).convert("L").resize((64,64)),float).ravel()
for k in ["placa","placa_texto_cpu","placa_rapida"]:
    try: print("SEMELHANCA", k, round(float(n.corrcoef(g("cpu/q_0004.png"),g(k+"/q_0004.png"))[0,1]),4))
    except Exception as e: print("SEMELHANCA", k, "sem imagem", e)
P
