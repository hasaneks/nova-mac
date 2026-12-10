"""Convert AuraFace glintr100.onnx to a Core ML FP16 package with an RGB image input and check parity."""
import sys, numpy as np, torch, onnx, onnxruntime as ort, coremltools as ct
from onnx2torch import convert
from PIL import Image

src, dst = sys.argv[1], sys.argv[2]
model = convert(onnx.load(src)).eval()
example = torch.rand(1, 3, 112, 112) * 2 - 1
traced = torch.jit.trace(model, example)
mlmodel = ct.convert(
    traced,
    inputs=[ct.ImageType(name="face", shape=(1, 3, 112, 112), scale=1 / 127.5, bias=[-1, -1, -1],
                         color_layout=ct.colorlayout.RGB)],
    outputs=[ct.TensorType(name="embedding")],
    minimum_deployment_target=ct.target.macOS15,
    compute_precision=ct.precision.FLOAT16,
    convert_to="mlprogram",
)
mlmodel.short_description = "AuraFace v1 (fal.ai, Apache-2.0) face embedding, 112x112 RGB aligned crop -> 512-d"
mlmodel.license = "Apache-2.0 (https://huggingface.co/fal/AuraFace-v1)"
mlmodel.author = "fal.ai AuraFace; converted for Nova"
mlmodel.save(dst)

session = ort.InferenceSession(src, providers=["CPUExecutionProvider"])
rng = np.random.default_rng(7)
worst = 1.0
for _ in range(8):
    rgb = rng.integers(0, 256, size=(112, 112, 3), dtype=np.uint8)
    blob = ((rgb.astype(np.float32) - 127.5) / 127.5).transpose(2, 0, 1)[None]
    ref = session.run(None, {session.get_inputs()[0].name: blob})[0][0]
    out = np.array(mlmodel.predict({"face": Image.fromarray(rgb)})["embedding"]).reshape(-1)
    cos = float(np.dot(ref, out) / (np.linalg.norm(ref) * np.linalg.norm(out)))
    worst = min(worst, cos)
print(f"parity worst cosine vs onnxruntime: {worst:.5f}")
