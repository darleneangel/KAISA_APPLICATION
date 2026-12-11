
"""CPU-only, one-to-one image screening. No representations leave this module's caller."""

from dataclasses import dataclass
from io import BytesIO
import math
from pathlib import Path
from threading import Lock
from typing import Literal, Protocol

import cv2
import numpy as np
from PIL import Image, ImageOps

from .models import ARTIFACTS, verify

Outcome = Literal["passed", "retry_required", "review_required", "processing_error"]
Direction = Literal["left", "right"]
MAX_ID_BYTES = 5 * 1024 * 1024
MAX_SELFIE_BYTES = 2 * 1024 * 1024
MODEL_VERSION = "yunet-2023mar+sface-2021dec+head-turn-v1"
MIN_MATCH = 0.45


@dataclass(frozen=True)
class Result:
    outcome: Outcome
    reason: str
    quality: str = "not_run"
    face_detection: str = "not_run"
    comparison: str = "not_run"
    liveness: str = "not_run"
    model_version: str = MODEL_VERSION


class FaceQuality(ValueError):
    """Contains a fixed user-facing reason code only."""


class FaceEngine(Protocol):
    def faces(self, image: np.ndarray) -> list[np.ndarray]: ...
    def similarity(
        self, a: np.ndarray, face_a: np.ndarray, b: np.ndarray, face_b: np.ndarray,
    ) -> float: ...


class OpenCvFaces:
    def __init__(self, model_dir: Path):
        paths = []
        for _, name, digest in ARTIFACTS:
            path = model_dir / name
            verify(path, digest)
            paths.append(str(path))
        self._detector = cv2.FaceDetectorYN.create(paths[0], "", (320, 320), 0.82, 0.3, 100)
        self._recognizer = cv2.FaceRecognizerSF.create(paths[1], "")
        self._lock = Lock()

    def faces(self, image: np.ndarray) -> list[np.ndarray]:
        height, width = image.shape[:2]
        with self._lock:
            self._detector.setInputSize((width, height))
            _, faces = self._detector.detect(image)
        return [] if faces is None else list(faces)

    def similarity(
        self, a: np.ndarray, face_a: np.ndarray, b: np.ndarray, face_b: np.ndarray,
    ) -> float:
        with self._lock:
            crop_a = self._recognizer.alignCrop(a, face_a)
            crop_b = self._recognizer.alignCrop(b, face_b)
            feature_a = self._recognizer.feature(crop_a).copy()
            feature_b = self._recognizer.feature(crop_b)
            return float(self._recognizer.match(feature_a, feature_b, cv2.FaceRecognizerSF_FR_COSINE))


def _decode(blob: bytes, limit: int) -> np.ndarray:
    if not blob or len(blob) > limit:
        raise FaceQuality("image_size")
    try:
        with Image.open(BytesIO(blob), formats=("JPEG", "PNG", "WEBP")) as opened:
            width, height = opened.size
            if min(width, height) < 240 or max(width, height) > 5000 or width * height > 12_000_000:
                raise FaceQuality("image_dimensions")
            if getattr(opened, "is_animated", False):
                raise FaceQuality("image_format")
            rgb = np.asarray(ImageOps.exif_transpose(opened).convert("RGB"))
    except FaceQuality:
        raise
    except (OSError, SyntaxError, ValueError, Image.DecompressionBombError):
        raise FaceQuality("image_format") from None
    image = cv2.cvtColor(rgb, cv2.COLOR_RGB2BGR)
    height, width = image.shape[:2]
    if max(height, width) > 1280:
        factor = 1280 / max(height, width)
        image = cv2.resize(image, (round(width * factor), round(height * factor)), interpolation=cv2.INTER_AREA)
    return image


def _check_quality(image: np.ndarray) -> None:
    grey = cv2.cvtColor(image, cv2.COLOR_BGR2GRAY)
    brightness = grey.mean()
    if not 35 <= brightness <= 225:
        raise FaceQuality("exposure")
    if cv2.Laplacian(grey, cv2.CV_64F).var() < 35:
        raise FaceQuality("blur_or_low_detail")


def _portrait(image: np.ndarray, face: np.ndarray) -> np.ndarray:
    x, y, width, height = map(float, face[:4])
    image_height, image_width = image.shape[:2]
    left, top = max(0, round(x)), max(0, round(y))
    right, bottom = min(image_width, round(x + width)), min(image_height, round(y + height))
    if min(right - left, bottom - top) < 56:
        raise FaceQuality("face_too_small")
    return image[top:bottom, left:right]


def _head_pose(face: np.ndarray) -> float:
    first_eye, second_eye, nose = map(float, face[[4, 6, 8]])
    separation = abs(second_eye - first_eye)
    return (nose - (first_eye + second_eye) / 2) / separation if separation >= 10 else math.nan


def liveness_supported(
    engine: FaceEngine, center: np.ndarray, center_face: np.ndarray,
    turned: np.ndarray, turned_face: np.ndarray, direction: Direction,
) -> bool:
    base = _head_pose(center_face)
    shift = _head_pose(turned_face) - base
    # Standard unmirrored camera coordinates: the subject's left moves image-right.
    sign = 1 if direction == "left" else -1
    return (
        math.isfinite(shift)
        and abs(base) <= 0.24
        and shift * sign >= 0.18
        and engine.similarity(center, center_face, turned, turned_face) >= MIN_MATCH
    )


def screen(engine: FaceEngine, id_bytes: bytes, selfie: bytes, turned: bytes, direction: Direction) -> Result:
    images = {}
    for name, raw, size_limit in (
        ("id", id_bytes, MAX_ID_BYTES),
        ("selfie", selfie, MAX_SELFIE_BYTES),
        ("challenge", turned, MAX_SELFIE_BYTES),
    ):
        try:
            image = _decode(raw, size_limit)
            _check_quality(image)
            images[name] = image
        except FaceQuality as error:
            return Result("retry_required", f"{name}_{error}", quality="retry")

    faces = {}
    for name, image in images.items():
        found = engine.faces(image)
        if not found:
            return Result("retry_required", f"{name}_face_missing", "passed", "retry")
        if len(found) != 1:
            # Some IDs contain a second printed portrait. Staff can handle these cases.
            return Result("review_required", f"{name}_multiple_faces", "passed", "inconclusive")
        try:
            _check_quality(_portrait(image, found[0]))
        except FaceQuality as error:
            return Result("retry_required", f"{name}_{error}", "retry", "detected")
        faces[name] = found[0]

    similarity = engine.similarity(images["id"], faces["id"], images["selfie"], faces["selfie"])
    if not math.isfinite(similarity):
        raise ValueError("Invalid recognizer output")
    match = similarity >= MIN_MATCH
    challenge = liveness_supported(
        engine, images["selfie"], faces["selfie"], images["challenge"], faces["challenge"], direction,
    )
    if match and challenge:
        return Result("passed", "configured_checks_passed", "passed", "detected", "supported", "supported")
    reason = "comparison_inconclusive" if not match else "liveness_inconclusive"
    return Result(
        "review_required", reason, "passed", "detected",
        "supported" if match else "inconclusive",
        "supported" if challenge else "inconclusive",
    )
