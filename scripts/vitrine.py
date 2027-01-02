# Imagens da vitrine: cenas criadas pelo motor do Claquete na qualidade Alta. De cada uma, fica o quadro mais nítido.
import glob, os, subprocess, sys, time
import numpy as np
B = os.getcwd() + "/motor-linux/sd-cli"; part, parts = int(sys.argv[1]), int(sys.argv[2])
CIN = "Cinema"
DOG = "a caramel-colored short-haired mixed-breed dog with floppy ears"
RED = DOG + " wearing a small bright red superhero cape tied around its neck"
ROOF = f"{DOG[0].upper()}{DOG[1:]} sits on a terracotta rooftop and looks over a colorful hillside town at sunset, full body, seen from the side."
L = [
 ("caramelo-1", "w", CIN, f"Medium shot of {RED}, standing proudly in a sunny backyard with green plants and a clothesline, warm morning light, looking at the camera."),
 ("caramelo-2", "w", CIN, f"Side view of {RED}, running fast down a quiet neighborhood street with colorful houses, the red cape flying behind, tracking shot, warm afternoon light."),
 ("caramelo-3", "w", CIN, f"Wide shot of {RED}, sitting in the middle of a cobblestone street at golden sunset while smiling neighbors behind it clap their hands."),
 ("estilo-cinema", "w", "Cinema", ROOF), ("estilo-documentario", "w", "Documentário", ROOF), ("estilo-animacao-3d", "w", "Animação 3D", ROOF), ("estilo-anime", "w", "Anime", ROOF),
 ("estilo-desenho", "w", "Desenho 2D", ROOF), ("estilo-massinha", "w", "Massinha", ROOF), ("estilo-aquarela", "w", "Aquarela", ROOF), ("estilo-anos-80", "w", "Anos 80", ROOF),
 ("formato-deitado", "w", CIN, "A white lighthouse on a rocky cliff, large ocean waves breaking below, golden hour, seagulls in the sky, slow aerial shot."),
 ("formato-em-pe", "t", CIN, "A white lighthouse on a rocky cliff, large ocean waves breaking below, golden hour, seagulls in the sky, tall vertical composition."),
 ("formato-quadrado", "s", CIN, "A white lighthouse on a rocky cliff, large ocean waves breaking below, golden hour, seagulls in the sky, centered composition."),
 ("cafe-na-chuva", "w", CIN, "Close-up of a steaming cup of black coffee on a dark wooden table, raindrops running down the window behind it, warm lamp light, slow push in."),
 ("rua-a-noite", "w", CIN, "A narrow city street at night after rain, wet pavement reflecting red and teal neon light, a person with a transparent umbrella walking away, slow tracking shot."),
 ("abelhas", "w", "Documentário", "Extreme close-up of a honey bee collecting pollen on a bright yellow sunflower, soft green background, morning light."),
 ("floresta", "w", "Documentário", "Sun rays cross the morning mist in a dense tropical rainforest, giant ferns in the foreground, slow forward movement."),
 ("barco-de-papel", "t", "Aquarela", "A small paper boat floats along a rainy street gutter, raindrops making ripples around it, grey sky."),
 ("semente", "w", "Aquarela", "A tiny green sprout grows from dark soil in the rain, a large old tree in the far background, soft light."),
]
import re
cat = open("app/lib/core/catalog.dart").read(); E = {n: (o + '.', c + '.') for n, o, c in re.findall(r"Style\('([^']+)',\s*'([^']+)',\s*'([^']+)'", cat)}; print("ESTILOS", list(E))
S = {"w": (1280, 704), "t": (704, 1280), "s": (960, 960)}; os.makedirs("/tmp/saida", exist_ok=True)
jobs = [(n, s, st, p, seed) for n, s, st, p in L for seed in (11, 23)][part::parts]
for n, s, st, p, seed in jobs:
    o, c = E[st] if isinstance(st, str) else st; w, h = S[s]; open("/tmp/p.txt", "w").write(f"{o} {p} {c}"); os.makedirs("/tmp/q", exist_ok=True); [os.remove(x) for x in glob.glob("/tmp/q/*")]; i = time.time()
    r = subprocess.run([B, "-M", "vid_gen", "--diffusion-model", "/mnt/m/dit.gguf", "--t5xxl", "/mnt/m/t5.gguf", "--vae", "/mnt/m/vae.safetensors", "--vae-tiling", "--vae-tile-size", "256x256", "--prompt-file", "/tmp/p.txt", "-W", str(w), "-H", str(h), "--video-frames", "13", "--fps", "24", "-s", str(seed), "--rng", "cpu", "--backend", "cpu", "--max-ram", "8.6", "--steps", "3", "--sampling-method", "lcm", "--cfg-scale", "1", "--sigmas", "1,0.757,0.522,0", "-o", "/tmp/q/q_%04d.png"], stdout=open("/tmp/l.txt", "w"), stderr=subprocess.STDOUT)
    f = sorted(glob.glob("/tmp/q/q_*.png"))[5:]
    def nit(x):
        a = np.frombuffer(subprocess.run(["ffmpeg", "-v", "error", "-i", x, "-f", "rawvideo", "-pix_fmt", "gray", "-"], capture_output=True).stdout, "u1").reshape(h, w).astype(float); return (a[1:-1, 1:-1] * 4 - a[:-2, 1:-1] - a[2:, 1:-1] - a[1:-1, :-2] - a[1:-1, 2:]).var()
    if not f: print("FALHOU", n, seed, r.returncode, open("/tmp/l.txt").read()[-600:], flush=True); continue
    k = max(f, key=nit); os.replace(k, f"/tmp/saida/{n}_{seed}.png"); print("PRONTO", n, seed, f"{w}x{h}", round(time.time() - i), "s", flush=True)
