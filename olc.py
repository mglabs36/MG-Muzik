import os,time,urllib.request,numpy as np,torch,onnxruntime as ort,musdb,json,traceback
import coremltools as ct
from onnx2torch import convert
import onnx
os.makedirs("out",exist_ok=True)
BASE="https://github.com/TRvlvr/model_repo/releases/download/all_public_uvr_models/"
M=[("Kim_Vocal_2.onnx",7680,3072,"v"),("UVR-MDX-NET-Voc_FT.onnx",7680,3072,"v"),("UVR-MDX-NET-Inst_HQ_3.onnx",6144,3072,"i"),("UVR-MDX-NET-Inst_HQ_4.onnx",5120,2560,"i"),("UVR_MDXNET_3_9662.onnx",6144,2048,"v")]
HOP=1024;T=256
db=musdb.DB(download=True,root="musdb",subsets="test")
clips=[]
for t in db:
    mix=t.audio.T.astype(np.float32); v=t.targets["vocals"].audio.T.astype(np.float32)
    clips.append((mix,v))
print("klip",len(clips),clips[0][0].shape,db[0].rate,flush=True)
def sdr(ref,est): return 10*np.log10((np.sum(ref**2)+1e-7)/(np.sum((ref-est)**2)+1e-7))
def run(fn,mix,nfft,dimf,ov=0.5):
    trim=nfft//2; seg=HOP*(T-1); gen=seg-2*trim; step=int(gen*(1-ov)) if ov else gen
    n=mix.shape[1]; win=torch.hann_window(nfft)
    x=np.pad(mix,((0,0),(trim+gen,seg+gen))); out=np.zeros_like(x); w=np.zeros(x.shape[1],np.float32)
    ramp=np.bartlett(gen+2)[1:-1].astype(np.float32) if ov else np.ones(gen,np.float32)
    for s in range(0,n+gen,step):
        c=torch.from_numpy(x[:,s:s+seg].copy())
        S=torch.stft(c,nfft,HOP,window=win,center=True,return_complex=True)
        X=torch.stack([S[0].real,S[0].imag,S[1].real,S[1].imag])[:,:dimf].clone(); X[:,:3]=0
        Y=torch.from_numpy(fn(X[None].numpy())[0].astype(np.float32)); Y=torch.nn.functional.pad(Y,(0,0,0,nfft//2+1-dimf))
        o=torch.istft(torch.complex(Y[[0,2]],Y[[1,3]]),nfft,HOP,window=win,center=True,length=seg).numpy()[:,trim:trim+gen]
        out[:,s+trim:s+trim+gen]+=o*ramp; w[s+trim:s+trim+gen]+=ramp
    out/=np.maximum(w,1e-6)
    return out[:,trim+gen:trim+gen+n]
def score(fn,nfft,dimf,kind,ov,N=50):
    V=[];I=[];K=[]
    for mix,v in clips[:N]:
        o=run(fn,mix,nfft,dimf,ov); K.append(float((o*(v if kind=="v" else mix-v)).sum()/((o**2).sum()+1e-9)))
        e=o if kind=="v" else mix-o
        if np.sqrt((v**2).mean())>0.005: V.append(sdr(v,e))
        I.append(sdr(mix-v,mix-e))
    return round(float(np.median(V)),2),round(float(np.median(I)),2),round(float(np.median(K)),3)
# eski yöntem: ortayı çıkarma
I=[sdr(mix-v,mix-np.repeat(mix.mean(0,keepdims=True),2,0)) for mix,v in clips]
print("ESKI yontem muzik SDR",np.median(I),flush=True)
for name,nfft,dimf,kind in M:
    try:
        urllib.request.urlretrieve(BASE+name,name)
        s=ort.InferenceSession(name,providers=["CPUExecutionProvider"]); i=s.get_inputs()[0]
        print("==",name,os.path.getsize(name)//1000000,"MB",i.shape,flush=True)
        r=score(lambda x:s.run(None,{i.name:x})[0],nfft,dimf,kind,0.25,24); print("onnx 24 klip vokal/muzik/kazanc",r,flush=True)
        net=convert(onnx.load(name)).eval(); ex=torch.zeros(1,4,dimf,T)
        tr=torch.jit.trace(net,ex,check_trace=False)
        ml=ct.convert(tr,inputs=[ct.TensorType("x",ex.shape,dtype=np.float16)],outputs=[ct.TensorType("y",dtype=np.float16)],minimum_deployment_target=ct.target.iOS17,compute_precision=ct.precision.FLOAT16,compute_units=ct.ComputeUnit.CPU_AND_NE)
        p="out/"+name[:-5]+".mlpackage"; ml.save(p)
        import coremltools.optimize.coreml as cto
        q=cto.palettize_weights(ml,cto.OptimizationConfig(global_config=cto.OpPalettizerConfig(mode="kmeans",nbits=8,granularity="per_tensor"))) if False else cto.linear_quantize_weights(ml,cto.OptimizationConfig(global_config=cto.OpLinearQuantizerConfig(mode="linear_symmetric")))
        q.save(p.replace(".mlpackage","-8bit.mlpackage"))
        for tag,m in (("fp16",ml),("8bit",q)):
            m.predict({"x":ex.numpy().astype(np.float16)}); t=time.time()
            for _ in range(5): m.predict({"x":ex.numpy().astype(np.float16)})
            dt=(time.time()-t)/5
            print("coreml",tag,"parca sn",round(dt,3),"SDR",score(lambda x:m.predict({"x":x.astype(np.float16)})["y"],nfft,dimf,kind,0.25,24),flush=True)
    except Exception: traceback.print_exc()
os.system("du -sh out/*")
