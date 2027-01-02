import subprocess,time,json,urllib.request as u,base64,os,wave,sys
S='/tmp/saida/'; os.makedirs(S,exist_ok=True); M='/tmp/mod/'
def servidor(m,mm):
    p=subprocess.Popen(['/tmp/ll/llama-server','-m',M+m,'--mmproj',M+mm,'-t','4','--port','8099','-c','8192','-np','1','--device','none'],stdout=open('/tmp/s.log','a'),stderr=subprocess.STDOUT)
    for _ in range(240):
        try: u.urlopen('http://127.0.0.1:8099/health',timeout=2); return p
        except Exception: time.sleep(.5)
        if p.poll() is not None: break
    print(open('/tmp/s.log').read()[-3000:]); sys.exit(1)
def fala(nome,**b):
    t=time.time(); q=u.Request('http://127.0.0.1:8099/tts',json.dumps({'raw_prompt':True,'lang':'portuguese','n_predict':1500,**b}).encode(),{'Content-Type':'application/json'})
    try: d=u.urlopen(q,timeout=1500).read()
    except u.HTTPError as e: print('ERRO',e.read()[:400]); return None
    open(S+nome+'.wav','wb').write(d); w=wave.open(S+nome+'.wav'); s=w.getnframes()/w.getframerate(); print(f'{nome}: {s:.1f}s de fala em {time.time()-t:.1f}s, {w.getframerate()} Hz'); return d
V={'vantor':('A 45-year-old Brazilian man with a deep, low, slightly hoarse voice. Calm, menacing and measured. Native Brazilian Portuguese accent from São Paulo. Clean studio recording.','Eu esperei muito tempo por esta noite. Agora, ninguém sai daqui antes de ouvir a verdade.'),
 'marina':('A 28-year-old Brazilian woman with a warm, bright, clear voice. Anxious but determined, natural film acting. Native Brazilian Portuguese accent. Clean studio recording.','Eu sei o que você fez naquela casa. E eu não tenho mais medo de contar para todo mundo.'),
 'narrador':('A Brazilian male documentary narrator, around 50 years old, warm baritone voice, slow and captivating storytelling. Native Brazilian Portuguese accent. Clean studio recording.','Naquela cidade pequena, todo mundo guardava um segredo. E alguns segredos não aceitam ficar enterrados.')}
F={'vantor':['Você veio sozinha? Que coragem. Ou que falta de juízo.','Feche a porta. Devagar.'],'marina':['Solta a chave agora, ou eu chamo a polícia!','Por que você nunca me contou que ele era meu irmão?'],'narrador':['Três dias depois, a chuva trouxe de volta o que o rio tinha levado.','Era 23 de agosto, e às 21h45 o telefone tocou pela última vez.']}
p=servidor('Qwen3-TTS-12Hz-1.7B-VoiceDesign-Q4_K_M.gguf','mmproj-Qwen3-TTS-12Hz-1.7B-VoiceDesign-bf16.gguf'); R={}
for k,(d,t) in V.items():
    for s in (1,2): R[k,s]=fala(f'{k}_criada{s}',input=f'<|voice|>{d}<|/voice|>{t}',seed=s)
p.kill(); p.wait()
p=servidor('Qwen3-TTS-12Hz-1.7B-Base-Q8_0.gguf','mmproj-Qwen3-TTS-12Hz-1.7B-Base-bf16.gguf')
for k in F:
    for i,t in enumerate(F[k]): fala(f'{k}_fala{i+1}',input=t,speaker_ref_b64=base64.b64encode(R[k,1]).decode(),speaker_ref_text=V[k][1],seed=7)
p.kill()
import numpy as np
def onda(f,r=16000):
    w=wave.open(f); x=np.frombuffer(w.readframes(w.getnframes()),dtype=np.int16).astype(np.float32)/32768; n=int(len(x)*r/w.getframerate()); return np.interp(np.linspace(0,len(x)-1,n),np.arange(len(x)),x).astype(np.float32)
def tom(x,r=16000):
    v=[]
    for i in range(0,len(x)-1024,800):
        b=x[i:i+1024]; 
        if np.sqrt((b*b).mean())<.02: continue
        c=np.correlate(b,b,'full')[1023:]; k=np.argmax(c[r//400:r//60])+r//400
        if c[k]>.4*c[0]: v.append(r/k)
    return round(float(np.median(v))) if v else 0
from faster_whisper import WhisperModel
w=WhisperModel('large-v3-turbo',compute_type='int8',cpu_threads=4)
for f in sorted(os.listdir(S)):
    if f.endswith('.wav'):
        x=onda(S+f); g,i=w.transcribe(x); print(f,'tom',tom(x),'Hz',i.language,round(i.language_probability,2),''.join(t.text for t in g))
try:
    from resemblyzer import VoiceEncoder; e=VoiceEncoder('cpu',verbose=False); E={f[:-4]:e.embed_utterance(onda(S+f)) for f in sorted(os.listdir(S)) if f.endswith('.wav')}
    for k in V: print('timbre',k,{a:round(float(np.dot(E[k+'_criada1'],E[a])),2) for a in E})
except Exception as x: print('timbre',x)
