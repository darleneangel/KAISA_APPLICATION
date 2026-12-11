
"""Known model artifacts. Runtime only opens files already verified on disk."""

import hashlib
from pathlib import Path
from urllib.request import urlopen

ARTIFACTS = (
    ("face_detection_yunet", "face_detection_yunet_2023mar.onnx",
     "8f2383e4dd3cfbb4553ea8718107fc0423210dc964f9f4280604804ed2552fa4"),
    ("face_recognition_sface", "face_recognition_sface_2021dec.onnx",
     "0ba9fbfa01b5270c96627c4ef784da859931e02f04419c829e83484087c34e79"),
)
DEFAULT_MODEL_DIR = Path(__file__).resolve().parent / "models"


def verify(path: Path, digest: str) -> None:
    with path.open("rb") as file:
        if hashlib.file_digest(file, "sha256").hexdigest() != digest:
            raise ValueError("Unexpected model checksum")


def install(directory: Path = DEFAULT_MODEL_DIR) -> None:
    directory.mkdir(parents=True, exist_ok=True)
    for repo, name, digest in ARTIFACTS:
        path = directory / name
        if path.exists():
            verify(path, digest)
            continue
        url = f"https://huggingface.co/opencv/{repo}/resolve/main/{name}"
        with urlopen(url, timeout=60) as response:
            content = response.read(45_000_001)
        if len(content) > 45_000_000 or hashlib.sha256(content).hexdigest() != digest:
            raise ValueError("Unexpected model download")
        with path.open("xb") as file:
            file.write(content)


if __name__ == "__main__":
    install()
    print("YuNet and SFace checksums verified.")
