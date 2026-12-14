
"""Local OCR. Only categorical checks leave this module."""

import re
import subprocess
import unicodedata
from datetime import date

import cv2

from .screening import FaceQuality, MAX_ID_BYTES, _decode


def _words(value: str) -> list[str]:
    normalized = unicodedata.normalize("NFKD", value.casefold())
    return re.findall(r"[a-z0-9]+", "".join(char for char in normalized if not unicodedata.combining(char)))


def compare_document_text(text: str, full_name: str, birth_date: str) -> str:
    scanned = _words(text)
    if len(scanned) < 3:
        return "unreadable"
    name = _words(full_name)
    try:
        birthday = date.fromisoformat(birth_date)
    except (ValueError, TypeError):
        return "review_required"
    if len(name) < 2:
        return "review_required"
    # The ID may print surname first or split names across separate lines.
    name_found = all(scanned.count(word) >= name.count(word) for word in set(name))
    formats = (
        birthday.isoformat(),
        birthday.strftime("%d %B %Y"), birthday.strftime("%B %d %Y"),
        birthday.strftime("%d %b %Y"), birthday.strftime("%b %d %Y"),
        f"{birthday.day} {birthday:%B %Y}", f"{birthday:%B} {birthday.day} {birthday.year}",
        f"{birthday.day} {birthday:%b %Y}", f"{birthday:%b} {birthday.day} {birthday.year}",
    )
    if birthday.day > 12:
        formats += (f"{birthday.month:02}/{birthday.day:02}/{birthday.year}",
                    f"{birthday.day:02}/{birthday.month:02}/{birthday.year}")
    document = " " + " ".join(scanned) + " "
    birth_date_found = any(" " + " ".join(_words(value)) + " " in document for value in formats)
    return "matched" if name_found and birth_date_found else "review_required"


def check_document(executable: str, image: bytes, profile: dict) -> str:
    try:
        ok, encoded = cv2.imencode(".png", _decode(image, MAX_ID_BYTES))
        if not ok:
            return "unreadable"
        completed = subprocess.run(
            [executable, "stdin", "stdout", "-l", "eng", "--psm", "11"],
            input=encoded.tobytes(), stdout=subprocess.PIPE, stderr=subprocess.DEVNULL,
            timeout=10, check=True,
        )
    except FaceQuality:
        return "unreadable"
    except (OSError, subprocess.SubprocessError, cv2.error):
        return "unavailable"
    name = profile.get("full_name") or " ".join(
        str(profile.get(key) or "") for key in ("first_name", "last_name")
    )
    return compare_document_text(
        completed.stdout.decode("utf-8", "replace"), name, profile.get("birth_date"),
    )
