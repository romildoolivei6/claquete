# Procura o defeito das cores piscando: mesmo formato do teste, sementes diferentes, e mede a variação de cor entre os quadros.
import glob, os, random, subprocess, sys, time
import numpy as np
W, H, seeds = int(sys.argv[1]), int(sys.argv[2]), [int(x) for x in sys.argv[3].split(",")]; B = os.getcwd() + "/motor-linux/sd-cli"
P = ["Soft watercolor painting, visible paper texture. A small paper boat floats along a rainy street gutter, raindrops making ripples around it, grey sky, slow side tracking shot. Watercolor, soft washes, loose brush strokes.",
     "Cinematic film still. A brown dog with a red cape runs across a city rooftop at sunset, wind in its fur, slow push in. Cinematic, shallow depth of field."]
def medir():
    f = sorted(glob.glob("/tmp/q/q_*.png"))[5:]; r = subprocess.run(["ffmpeg", "-v", "error", "-framerate", "24", "-start_number", "5", "-i", "/tmp/q/q_%04d.png", "-vf", "scale=32:32", "-f", "rawvideo", "-pix_fmt", "rgb24", "-"], capture_output=True).stdout
    a = np.frombuffer(r, "u1").reshape(-1, 32 * 32, 3).astype(float); m = a.mean(1); return len(f), round(np.abs(np.diff(m, n=2, axis=0)).mean(), 2), m.mean(1).round().astype(int)[::6].tolist()
os.makedirs("/tmp/saida", exist_ok=True)
for s in seeds:
    for k, p in enumerate(P[:1]):
        open("/tmp/p.txt", "w").write(p); pior = 0
        for dec in ["pequeno", "completo"]:
            if dec == "completo" and pior < 4: continue
            os.makedirs("/tmp/q", exist_ok=True); [os.remove(x) for x in glob.glob("/tmp/q/*")]; i = time.time()
            d = ["--taesd", "/mnt/m/tae.safetensors"] if dec == "pequeno" else ["--vae", "/mnt/m/vae.safetensors", "--vae-tiling", "--vae-tile-size", "256x256"]
            r = subprocess.run([B, "-M", "vid_gen", "--diffusion-model", "/mnt/m/dit.gguf", "--t5xxl", "/mnt/m/t5.gguf", *d, "--prompt-file", "/tmp/p.txt", "-W", str(W), "-H", str(H), "--video-frames", "53", "--fps", "24", "-s", str(s), "--rng", "cpu", "--backend", "cpu", "--max-ram", "8.6", "-v", "--steps", "3", "--sampling-method", "lcm", "--cfg-scale", "1", "--sigmas", "1,0.757,0.522,0", "-o", "/tmp/q/q_%04d.png"], stdout=open("/tmp/l.txt", "w"), stderr=subprocess.STDOUT)
            n, v, b = medir(); pior = max(pior, v); print("PISCA", f"{W}x{H}", "semente", s, "texto", k, dec, "código", r.returncode, n, "quadros, variação", v, "brilho", b, round(time.time() - i), "s", flush=True)
            if v > 4: subprocess.run(["ffmpeg", "-v", "error", "-y", "-framerate", "24", "-start_number", "5", "-i", "/tmp/q/q_%04d.png", "-crf", "16", "-pix_fmt", "yuv420p", f"/tmp/saida/p_{W}x{H}_{s}_{k}_{dec}.mp4"])
