# sotaque.py pasta: chance de ser português do Brasil, por gravação
import sys,os,wave,json,numpy as np,torch
from transformers import AutoModelForAudioClassification,AutoFeatureExtractor
R='lgris/portuguese-accent-classifier'; m=AutoModelForAudioClassification.from_pretrained(R).eval(); f=AutoFeatureExtractor.from_pretrained(R); print(m.config.id2label)
def onda(p,r=16000):
    w=wave.open(p); x=np.frombuffer(w.readframes(w.getnframes()),dtype=np.int16).astype(np.float32)/32768; n=int(len(x)*r/w.getframerate()); return np.interp(np.linspace(0,len(x)-1,n),np.arange(len(x)),x).astype(np.float32)
def br(p):
    x=onda(p)
    with torch.no_grad(): s=torch.softmax(m(**f(x,sampling_rate=16000,return_tensors='pt')).logits[0],-1)
    return float(sum(s[i] for i,l in m.config.id2label.items() if 'br' in l.lower()))
if __name__=='__main__':
    for n in sorted(os.listdir(sys.argv[1])):
        if n.endswith('.wav'): print('SOTAQUE',n,round(br(os.path.join(sys.argv[1],n)),3))
