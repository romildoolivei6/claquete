# Cria uma cena de amostra com os mesmos ajustes do aplicativo.
import json, os, re, subprocess, sys, time
c = sys.argv[1]; src = open("app/lib/core/catalog.dart", encoding="utf-8").read()
looks = {n: (l, t) for n, l, t in re.findall(r"Style\('([^']+)', '([^']+)', '([^']+)'", src)}
S = {"wide": (832, 480), "tall": (480, 832), "square": (640, 640)}
C = {
 "cinema": ("Cinema", "wide", "A small fishing boat crosses a calm bay at sunrise, a fisherman in a straw hat stands at the bow, seagulls fly past, golden light on the water, slow aerial push in."),
 "documentario": ("Documentário", "wide", "A close view of a honeybee landing on a bright yellow sunflower, its legs covered in pollen, petals moving gently in the breeze, blurred green field behind, static camera."),
 "3d": ("Animação 3D", "tall", "A small orange robot with big round eyes holds a tray of fresh cheese bread in a cozy kitchen and smiles proudly, steam rising, warm light from a window, slow push in."),
 "desenho": ("Desenho 2D", "square", "A happy green turtle with a blue backpack walks along a forest path, big mushrooms and flowers on both sides, sunny day, side tracking shot."),
 "anime": ("Anime", "tall", "A girl with short black hair and a red scarf stands on a hill above a seaside town, wind moving her hair and scarf, big white clouds crossing a blue sky, slow tilt up."),
 "massinha": ("Massinha", "wide", "A round blue clay robot kneads bread dough on a tiny wooden kitchen table, flour puffs up, little clay pots on the shelf behind, warm lamp light, static camera."),
 "aquarela": ("Aquarela", "square", "A small red paper boat floats down a stream between green hills, soft ripples around it, pale blue sky with loose brush strokes, slow side tracking shot."),
 "anos80": ("Anos 80", "wide", "A red convertible car drives along a beach avenue lined with palm trees at sunset, pink and orange sky, seen from the side, slow pan following the car."),
}
st, sh, text = C[c]; lead, tags = looks[st]; w, h = S[sh]; B = os.getcwd() + "/motor-linux/sd-cli"; os.makedirs("/tmp/q", exist_ok=True); os.makedirs("/tmp/saida", exist_ok=True)
seeds = [int(x) for x in sys.argv[2].split(",")]
for s in seeds:
    subprocess.run("rm -f /tmp/q/*", shell=True); open("/tmp/p.txt", "w").write(f"{lead}. {text} {tags}."); i = time.time()
    r = subprocess.run([B, "-M", "vid_gen", "--diffusion-model", "/mnt/m/dit.gguf", "--t5xxl", "/mnt/m/t5.gguf", "--taesd", "/mnt/m/tae.safetensors", "--prompt-file", "/tmp/p.txt", "-W", str(w), "-H", str(h), "--video-frames", "53", "--fps", "24", "-s", str(s), "--rng", "cpu", "--backend", "cpu", "--max-ram", "8.6", "-v", "--steps", "3", "--sampling-method", "lcm", "--cfg-scale", "1", "--sigmas", "1,0.757,0.522,0", "-o", "/tmp/q/q_%04d.png"], stdout=open("/tmp/l.txt", "w"), stderr=subprocess.STDOUT)
    print(c, s, "código", r.returncode, round(time.time() - i), "s", flush=True)
    n = f"/tmp/saida/{c}_{s}"; subprocess.run(["ffmpeg", "-v", "error", "-y", "-framerate", "24", "-start_number", "5", "-i", "/tmp/q/q_%04d.png", "-crf", "16", "-pix_fmt", "yuv420p", n + ".mp4"])
    for k in (12, 28, 46): subprocess.run(["cp", f"/tmp/q/q_{k:04d}.png", f"{n}_{k}.png"])
