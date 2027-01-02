import sys,os,wave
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
from resemblyzer import VoiceEncoder
w=WhisperModel('large-v3-turbo',compute_type='int8',cpu_threads=4); e=VoiceEncoder('cpu',verbose=False); S=sys.argv[1]+'/'; R=sys.argv[2]+'/'
ref={k:e.embed_utterance(onda(R+f)) for k,f in {'marina':'marina_criada1.wav','vantor':'vantor_criada2.wav','narrador':'narrador_criada1.wav'}.items()} if os.path.exists(R+'marina_criada1.wav') else {}
for f in sorted(os.listdir(S)):
    if f.endswith('.wav'):
        x=onda(S+f); g,i=w.transcribe(x,language='pt'); v=e.embed_utterance(x); print('OUVIR',f,round(len(x)/16000,1),'s tom',tom(x),{k:round(float(np.dot(v,r)),2) for k,r in ref.items()},''.join(t.text for t in g))
