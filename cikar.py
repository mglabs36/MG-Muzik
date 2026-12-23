"""Kim_Vocal_2 (MDX-Net, Ultimate Vocal Remover model deposu) → Core ML."""
import hashlib, os, urllib.request
import coremltools as ct, coremltools.optimize.coreml as cto, numpy as np, onnx, torch
from onnx2torch import convert
urllib.request.urlretrieve("https://github.com/TRvlvr/model_repo/releases/download/all_public_uvr_models/Kim_Vocal_2.onnx", "m.onnx")
print("sha256", hashlib.sha256(open("m.onnx", "rb").read()).hexdigest())
x = torch.zeros(1, 4, 3072, 256)
net = torch.jit.trace(convert(onnx.load("m.onnx")).eval(), x, check_trace=False)
ml = ct.convert(net, inputs=[ct.TensorType("spektrum", x.shape, dtype=np.float32)], outputs=[ct.TensorType("vokal", dtype=np.float32)],
                minimum_deployment_target=ct.target.iOS17, compute_precision=ct.precision.FLOAT16, skip_model_load=True)
ml.author = "KimberleyJensen / Ultimate Vocal Remover"
ml.short_description = "MDX-Net vokal ayırma"
os.makedirs("out/tam"); os.makedirs("out/kucuk")
ml.save("out/tam/Ayirici.mlpackage")
q = cto.linear_quantize_weights(ml, cto.OptimizationConfig(global_config=cto.OpLinearQuantizerConfig(mode="linear_symmetric")))
q.save("out/kucuk/Ayirici.mlpackage")
os.system("du -sh out/*")
