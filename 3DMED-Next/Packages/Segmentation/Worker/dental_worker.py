#!/usr/bin/env python3
"""Offline, experimental DentalSegmentator adapter. No installation or network I/O.
Private raster representation only; the Swift boundary uses physical LPS mm.
"""
import argparse
import json
import os
from pathlib import Path
import shutil
import sys

LABELS = tuple(range(1, 6))


def phase(directory, name):
    tmp = directory / "progress.tmp"
    tmp.write_text(name, encoding="utf-8")
    tmp.replace(directory / "progress.txt")


def image_geometry(img):
    import numpy as np
    affine = np.asarray(img.affine, dtype=np.float64)
    if len(img.shape) != 3 or any(n < 1 for n in img.shape):
        raise ValueError("Expected one 3D image")
    if img.header.get_xyzt_units()[0] != "mm":
        raise ValueError("Explicit millimetre geometry required")
    if not np.all(np.isfinite(affine)) or abs(np.linalg.det(affine[:3, :3])) < 1e-12:
        raise ValueError("Invalid affine")
    if not np.allclose(affine[3], [0, 0, 0, 1], atol=1e-9, rtol=0):
        raise ValueError("Not an affine transform")
    # NIfTI world is RAS, patient coordinates are LPS.
    return np.diag([-1., -1., 1., 1.]) @ affine


def same_geometry(reference, other):
    import numpy as np
    a, b = image_geometry(reference), image_geometry(other)
    if reference.shape != other.shape:
        raise ValueError("Prediction shape mismatch")
    # Bound physical drift over the entire image, not just affine coefficients.
    import itertools
    for p in itertools.product(*[(0, n - 1) for n in reference.shape]):
        q = np.asarray((*p, 1.))
        if np.linalg.norm((a @ q - b @ q)[:3]) > 0.001:
            raise ValueError("Prediction affine mismatch")


def read_labels(reference, path):
    import nibabel as nib
    import numpy as np
    image = nib.load(str(path))
    same_geometry(reference, image)
    data = np.asanyarray(image.dataobj)
    if not np.all(np.isin(data, (0, *LABELS))):
        raise ValueError("Unexpected model label")
    return data.astype(np.uint8, copy=True)


def apply_brush(mask, affine, stroke):
    import numpy as np
    label = stroke["label"]
    center = np.asarray([stroke["center"][k] for k in ("x", "y", "z")], dtype=float)
    radius = float(stroke["radiusMM"])
    if label not in LABELS or not np.isfinite(radius) or radius <= 0 or not np.all(np.isfinite(center)):
        raise ValueError("Invalid brush")
    inverse = np.linalg.inv(affine)
    origin = (inverse @ np.r_[center, 1.])[:3]
    extent = radius * np.linalg.norm(inverse[:3, :3], axis=1)
    if not np.all(np.isfinite(origin)) or not np.all(np.isfinite(extent)):
        raise ValueError("Invalid brush bounds")
    shape = np.asarray(mask.shape)
    low = np.maximum(0, np.minimum(shape, np.floor(origin - extent))).astype(int)
    high = np.maximum(0, np.minimum(shape, np.ceil(origin + extent) + 1)).astype(int)
    if np.any(high <= low):
        return
    # Chunk by first axis to avoid allocating a second full volume of coordinates.
    j, k = np.ogrid[low[1]:high[1], low[2]:high[2]]
    for i in range(low[0], high[0]):
        distance2 = sum((affine[d, 0] * i + affine[d, 1] * j + affine[d, 2] * k
                         + affine[d, 3] - center[d]) ** 2 for d in range(3))
        slab = mask[i, low[1]:high[1], low[2]:high[2]]
        inside = distance2 <= radius * radius
        if stroke["erase"]:
            slab[inside & (slab == label)] = 0
        else:
            # Never silently overwrite a different anatomical structure.
            slab[inside & (slab == 0)] = label


def surfaces(mask, affine):
    import numpy as np
    from skimage.measure import marching_cubes
    for label in LABELS:
        binary = mask == label
        if not binary.any():
            yield {"label": label, "mesh": None}
            continue
        # Pad to close edge-touching structures; generated boundary is not anatomy.
        vertices, faces, _, _ = marching_cubes(np.pad(binary, 1), level=0.5,
                                               allow_degenerate=False)
        vertices = (vertices.astype(np.float64) - 1.) @ affine[:3, :3].T + affine[:3, 3]
        if np.linalg.det(affine[:3, :3]) < 0:
            faces = faces[:, [0, 2, 1]]
        yield {"label": label, "mesh": {
            "vertices": [dict(zip(("x", "y", "z"), row)) for row in vertices.tolist()],
            "triangles": [dict(zip(("a", "b", "c"), row)) for row in faces.tolist()],
        }}


def predict(input_path, model, directory):
    import torch
    from nnunetv2.inference.predict_from_raw_data import nnUNetPredictor
    model = Path(model)
    if not (model / "fold_0" / "checkpoint_final.pth").is_file():
        raise ValueError("Missing local trusted fold_0 checkpoint")
    metadata = json.loads((model / "dataset.json").read_text(encoding="utf-8"))
    if set(metadata["labels"].values()) != {0, *LABELS}:
        raise ValueError("Unexpected dataset labels")
    incoming = directory / "incoming"
    outgoing = directory / "prediction"
    incoming.mkdir()
    outgoing.mkdir()
    # Copy only to the per-job private local directory, never the network.
    shutil.copyfile(input_path, incoming / "case_0000.nii.gz")
    try:
        # v2.2.1 used perform_everything_on_gpu; later versions renamed it.
        import inspect
        params = inspect.signature(nnUNetPredictor).parameters
        flag = "perform_everything_on_device" if "perform_everything_on_device" in params else "perform_everything_on_gpu"
        predictor = nnUNetPredictor(device=torch.device("cpu"),
                                   use_mirroring=True, verbose=False, **{flag: False})
        predictor.initialize_from_trained_model_folder(
            str(model), use_folds=(0,), checkpoint_name="checkpoint_final.pth")
        predictor.predict_from_files(str(incoming), str(outgoing),
                                     save_probabilities=False, overwrite=True,
                                     num_processes_preprocessing=1,
                                     num_processes_segmentation_export=1)
        return outgoing / "case.nii.gz"
    finally:
        shutil.rmtree(incoming, ignore_errors=True)


def main():
    # Keep multiprocessing workers in a dedicated group for cancellation.
    if os.getpgrp() != os.getpid():
        os.setsid()
    import nibabel as nib
    import numpy as np
    args = argparse.ArgumentParser()
    for name in ("input", "output", "model"):
        args.add_argument("--" + name, type=Path, required=True)
    args.add_argument("--mask", type=Path)
    args.add_argument("--strokes", type=Path)
    opts = args.parse_args()
    directory = opts.output
    phase(directory, "preparing")
    if not str(opts.input).endswith(".nii.gz"):
        raise ValueError("Expected Imaging-prepared .nii.gz")
    reference = nib.load(str(opts.input))
    affine = image_geometry(reference)
    if opts.mask is not None:
        if opts.strokes is None:
            raise ValueError("Missing correction data")
        phase(directory, "correction")
        mask = read_labels(reference, opts.mask)
        for stroke in json.loads(opts.strokes.read_text(encoding="utf-8")):
            apply_brush(mask, affine, stroke)
    else:
        phase(directory, "inference")
        prediction = predict(opts.input, opts.model, directory)
        mask = read_labels(reference, prediction)
        shutil.rmtree(directory / "prediction")
    # Keep the original proposal intact; each refinement has its own mask.
    output = nib.Nifti1Image(mask, reference.affine)
    output.header.set_xyzt_units("mm")
    nib.save(output, str(directory / "mask.nii.gz"))
    phase(directory, "surfaces")
    tmp = directory / "surfaces.tmp"
    with tmp.open("w", encoding="utf-8") as file:
        file.write("[")
        for i, surface in enumerate(surfaces(mask, affine)):
            if i:
                file.write(",")
            json.dump(surface, file, allow_nan=False, separators=(",", ":"))
        file.write("]")
    tmp.replace(directory / "surfaces.json")
    phase(directory, "complete")


if __name__ == "__main__":
    try:
        main()
    except Exception:
        # Do not log paths, image data or patient identifiers.
        sys.exit(1)
