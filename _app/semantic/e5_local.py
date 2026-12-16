"""Optional multilingual-e5-small adapter. Nothing downloads at runtime."""
from pathlib import Path

class LocalE5:
    dimension = 384

    def __init__(self, package_dir, threads=2):
        import numpy as np
        import onnxruntime as ort
        from tokenizers import Tokenizer

        ort.disable_telemetry_events()
        self.np = np
        path = Path(package_dir).resolve(strict=True)
        self.tokenizer = Tokenizer.from_file(str(path / "tokenizer.json"))
        self.tokenizer.enable_truncation(max_length=512)
        pad_token = "<pad>"  # E5 uses an XLM-R tokenizer.
        pad = self.tokenizer.token_to_id(pad_token)
        if pad is None:
            raise ValueError("missing E5 pad token")
        self.tokenizer.enable_padding(pad_id=pad, pad_token=pad_token)
        so = ort.SessionOptions()
        so.intra_op_num_threads = max(1, min(int(threads), 4))
        so.inter_op_num_threads = 1
        self.session = ort.InferenceSession(str(path / "model.onnx"), so,
                                            providers=["CPUExecutionProvider"])
        self.inputs = {item.name: item.type for item in self.session.get_inputs()}
        if not {"input_ids", "attention_mask"} <= self.inputs.keys() or (
            not self.inputs.keys() <= {"input_ids", "attention_mask", "token_type_ids"}
        ) or not all(t in ("tensor(int64)", "tensor(int32)") for t in self.inputs.values()):
            raise ValueError("unsupported E5 ONNX input signature")
        if not any(x.name == "last_hidden_state" for x in self.session.get_outputs()):
            raise ValueError("expected unpooled E5 last_hidden_state output")

    def embed(self, texts, *, queries=False):
        np = self.np
        prefix = "query: " if queries else "passage: "
        if not 1 <= len(texts) <= 64 or any(not isinstance(t, str) or not t.strip() for t in texts):
            raise ValueError("expected 1–64 nonempty strings")
        if any(len(t) > 20_000 for t in texts):
            raise ValueError("split long text before embedding")
        items = self.tokenizer.encode_batch([prefix + t for t in texts])
        mask = np.asarray([t.attention_mask for t in items], dtype=np.int64)
        feed = {"input_ids": [t.ids for t in items], "attention_mask": mask,
                "token_type_ids": [t.type_ids for t in items]}
        feed = {k: np.asarray(feed[k], dtype=np.int32 if t == "tensor(int32)" else np.int64)
                for k, t in self.inputs.items()}
        out, = self.session.run(["last_hidden_state"], feed)
        if out.shape != (*mask.shape, self.dimension):
            raise ValueError("unexpected E5 vector shape")
        out = np.where(mask[..., None], out, 0).sum(axis=1) / mask.sum(axis=1)[:, None]
        norm = np.linalg.norm(out, axis=1, keepdims=True)
        if (norm <= 0).any() or not np.isfinite(norm).all():
            raise ValueError("invalid E5 embedding")
        return (out/norm).astype(np.float32)
