"""Export the public RacketVision checkpoints for local app evaluation.

Run on macOS in the upstream RacketPose environment with coremltools 8.3.
Set --source to the upstream source/RacketPose directory with its checkpoints.
Keep the exported packages local until the checkpoint terms are confirmed.
"""

import argparse
import hashlib
import pickletools
import shutil
import sys
from pathlib import Path
from tempfile import TemporaryFile
from types import ModuleType
from zipfile import ZipFile

import coremltools as ct
import numpy as np
import torch
from mmengine.config import Config
from mmengine.registry import DefaultScope


def allow_tensor_only_mmcv():
    # The model definitions import MMCV operators even though neither export graph uses them.
    # With mmcv-lite installed, allow module import and fail if any native operator actually runs.
    extension = ModuleType("mmcv._ext")

    def resolve(name):
        if name.startswith("__"):
            raise AttributeError(name)

        def unavailable(*args, **kwargs):
            raise RuntimeError(f"Export unexpectedly used MMCV native operator {name}")

        return unavailable

    extension.__getattr__ = resolve
    sys.modules[extension.__name__] = extension


def load_weights(path: Path, sha256: str):
    with path.open("rb") as file:
        if hashlib.file_digest(file, "sha256").hexdigest() != sha256:
            raise ValueError(f"Unexpected RacketVision checkpoint: {path}")

    # These published files pickle training metadata after the state dictionary.
    # Keep only tensor weights and use PyTorch's restricted loader.
    with ZipFile(path) as source, TemporaryFile() as buffer:
        pickle_path = next(name for name in source.namelist() if name.endswith("/data.pkl"))
        data = source.read(pickle_path)
        offsets = {
            value: position
            for op, value, position in pickletools.genops(data)
            if op.name == "BINUNICODE" and value in ("state_dict", "message_hub")
        }
        weights = data[:6] + data[offsets["state_dict"]:offsets["message_hub"]] + b"u."
        with ZipFile(buffer, "w") as stripped:
            stripped.writestr(pickle_path, weights)
            for name in source.namelist():
                if name != pickle_path:
                    with source.open(name) as inp, stripped.open(name, "w") as out:
                        shutil.copyfileobj(inp, out)
        buffer.seek(0)
        return torch.load(buffer, map_location="cpu", weights_only=True)["state_dict"]


class BoxModel(torch.nn.Module):
    def __init__(self, model):
        super().__init__()
        self.model = model
        priors = model.bbox_head.prior_generator.grid_priors(
            [(80, 80), (40, 40), (20, 20)], dtype=torch.float32, device="cpu"
        )
        self.register_buffer("centers", torch.cat(priors, dim=0).repeat(1, 2))
        self.register_buffer("sign", torch.tensor([-1, -1, 1, 1], dtype=torch.float32))
        self.register_buffer("mean", torch.tensor([103.53, 116.28, 123.675]).view(1, 3, 1, 1))
        self.register_buffer("std", torch.tensor([57.375, 57.12, 58.395]).view(1, 3, 1, 1))

    def forward(self, image):
        features = self.model.extract_feat((image - self.mean) / self.std)
        classes, distances = self.model.bbox_head(features)
        scores = torch.cat([level[:, 2].flatten() for level in classes]).sigmoid()
        offsets = torch.cat([level.permute(0, 2, 3, 1).reshape(-1, 4) for level in distances])
        boxes = self.centers + offsets * self.sign
        values, indices = torch.topk(scores, 32)
        return torch.cat((boxes.index_select(0, indices), values[:, None]), dim=1)[None]


class KeypointModel(torch.nn.Module):
    def __init__(self, model):
        super().__init__()
        self.model = model
        self.register_buffer("indices", torch.arange(5))
        self.register_buffer("mean", torch.tensor([123.675, 116.28, 103.53]).view(1, 3, 1, 1))
        self.register_buffer("std", torch.tensor([58.395, 57.12, 57.375]).view(1, 3, 1, 1))

    def forward(self, image):
        features = self.model.extract_feat((image - self.mean) / self.std)
        simcc_x, simcc_y = self.model.head(features)
        score_x, x = simcc_x.index_select(1, self.indices).max(dim=-1)
        score_y, y = simcc_y.index_select(1, self.indices).max(dim=-1)
        return torch.stack((x / 512, y / 512, torch.minimum(score_x, score_y)), dim=-1)


def export(model, side, layout, output_name, path, precision=ct.precision.FLOAT16):
    image = torch.zeros((1, 3, side, side))
    with torch.inference_mode():
        trace = torch.jit.trace(model.eval(), image, check_trace=False)
    model = ct.convert(
        trace,
        inputs=[ct.ImageType(name="image", shape=tuple(image.shape), color_layout=layout)],
        outputs=[ct.TensorType(name=output_name, dtype=np.float32)],
        convert_to="mlprogram",
        minimum_deployment_target=ct.target.iOS18,
        compute_precision=precision,
        skip_model_load=True,
    )
    model.save(str(path))


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--source", type=Path, required=True)
    parser.add_argument("--output", type=Path, default=Path("Tennis Trainer/Models"))
    parser.add_argument("--mmcv-lite", action="store_true", help="Export on Mac without MMCV native ops")
    args = parser.parse_args()
    if args.mmcv_lite:
        allow_tensor_only_mmcv()

    from mmdet.registry import MODELS as detection_models
    from mmpose.registry import MODELS as pose_models

    checkpoints = args.source / "checkpoints"
    args.output.mkdir(parents=True, exist_ok=True)
    torch.set_num_threads(4)

    box_weights = load_weights(checkpoints / "epoch_300.pth",
        "e6ad74371259d844b11529a64b09052edaec4277ce9ebeeca64d77b9131a19cd")
    det_config = Config.fromfile(args.source / "configs/detection/rtmdet_m_racket_infer.py")
    with DefaultScope.overwrite_default_scope("mmdet"):
        detector = detection_models.build(det_config.model)
    detector.load_state_dict(box_weights)
    del box_weights
    export(BoxModel(detector), 640, ct.colorlayout.BGR, "boxes", args.output / "RacketBoxes.mlpackage")

    pose_weights = load_weights(checkpoints / "best_PCK_epoch_90.pth",
        "faab22d4c8753759a6c6d4b48241e97b560f5a1b4374ba5cd4074932801a51e2")
    pose_config = Config.fromfile(args.source / "configs/pose/rtmpose_m_racket_infer.py")
    with DefaultScope.overwrite_default_scope("mmpose"):
        pose = pose_models.build(pose_config.model)
    pose.load_state_dict(pose_weights)
    del pose_weights
    # Uniform FP16 zeroes parts of the SimCC output on-device. Keep the convolutions
    # compact while preserving FP32 attention and landmark decoding.
    precision = ct.transform.FP16ComputePrecision(
        op_selector=lambda op: op.op_type in {"conv", "relu", "silu", "batch_norm"}
    )
    export(KeypointModel(pose), 256, ct.colorlayout.RGB, "landmarks",
           args.output / "RacketKeypoints.mlpackage", precision=precision)


if __name__ == "__main__":
    main()
