
from base64 import b64encode
from io import BytesIO
from pathlib import Path
import os
import time

import numpy as np
from PIL import Image
import pytest
from fastapi.testclient import TestClient

from backend.identity_screening.api import create_app
from backend.identity_screening.models import DEFAULT_MODEL_DIR
from backend.identity_screening.screening import OpenCvFaces, screen
from backend.identity_screening.store import CaseStore, PRIVACY_VERSION, RETENTION_SECONDS

RESIDENT = {"Authorization": "Bearer " + "r" * 40}
REVIEWER = {"Authorization": "Bearer " + "a" * 40}


class SyntheticFaces:
    def __init__(self, similarity=0.92):
        self.score = similarity

    def faces(self, image):
        marker = image[0, 0, 1]
        offset = {21: 20, 22: -20}.get(marker, 0)
        face = np.array([60, 50, 160, 210, 110, 110, 170, 110, 140 + offset, 150,
                         115, 200, 165, 200, 0.99], dtype=np.float32)
        if marker == 23:
            return []
        return [face, face] if marker == 24 else [face]

    def similarity(self, *_):
        if self.score is None:
            raise RuntimeError("private_fixture_marker")
        return self.score


def fixture_image(marker=20):
    rng = np.random.default_rng(10)
    pixels = rng.integers(30, 230, (300, 300, 3), dtype=np.uint8)
    pixels[0, 0, 1] = marker
    return image_bytes(Image.fromarray(pixels))


def image_bytes(image):
    with BytesIO() as output:
        image.save(output, "PNG")
        return output.getvalue()


@pytest.mark.parametrize("marker, score, expected", [
    (21, 0.92, "passed"),
    (22, 0.92, "review_required"),
    (20, 0.92, "review_required"),
    (21, 0.30, "review_required"),
    (23, 0.92, "retry_required"),
    (24, 0.92, "review_required"),
])
def test_screening_classifies_without_returning_scores(marker, score, expected):
    result = screen(SyntheticFaces(score), fixture_image(), fixture_image(), fixture_image(marker), "left")
    assert result.outcome == expected
    assert "score" not in vars(result)
    assert "embedding" not in vars(result)


def test_blur_invalid_format_and_resolution():
    for blob, reason in [
        (image_bytes(Image.new("RGB", (320, 320), (128, 128, 128))), "id_blur_or_low_detail"),
        (b"bad", "id_image_format"),
        (image_bytes(Image.new("RGB", (100, 100))), "id_image_dimensions"),
    ]:
        result = screen(SyntheticFaces(), blob, fixture_image(), fixture_image(21), "left")
        assert result.outcome == "retry_required"
        assert result.reason == reason


def make_client(path, score=0.92):
    app = create_app(store=CaseStore(path), engine=SyntheticFaces(score),
                     resident_token="r" * 40, reviewer_token="a" * 40)
    return TestClient(app, base_url="http://127.0.0.1", client=("127.0.0.1", 50000))


def submission(challenge, *, same_pose=False):
    return {
        "id_type": "Passport",
        "acknowledge_privacy": True,
        "privacy_version": PRIVACY_VERSION,
        "challenge_id": challenge["id"],
        "id_image": b64encode(fixture_image()).decode(),
        "selfie": b64encode(fixture_image()).decode(),
        "challenge_selfie": b64encode(fixture_image(
            20 if same_pose else 21 if challenge["direction"] == "left" else 22
        )).decode(),
    }


def test_review_flow_and_audit(tmp_path):
    path = tmp_path / "cases.sqlite3"
    with make_client(path) as client:
        assert client.get("/v1/review/queue", headers=RESIDENT).status_code == 403
        assert client.post("/v1/challenges", headers=REVIEWER).status_code == 403
        assert client.post("/v1/challenges").status_code == 401
        assert client.get("/v1/applications/latest", headers=RESIDENT).json() == {"application": None}
        challenge = client.post("/v1/challenges", headers=RESIDENT).json()
        payload = submission(challenge, same_pose=True)
        response = client.post("/v1/applications", headers=RESIDENT, json=payload)
        assert response.status_code == 201
        assert response.headers["cache-control"] == "no-store"
        case = response.json()
        assert case["screening"]["outcome"] == "review_required"
        assert case["status"] == "pending_review"
        assert case["decision"] is None
        assert client.get("/v1/review/queue", headers=REVIEWER).json()["applications"] == [case]
        decision_url = f"/v1/review/{case['id']}/decision"
        audit_url = f"/v1/review/{case['id']}/audit"
        assert client.get(audit_url, headers=RESIDENT).status_code == 403
        assert client.post(decision_url, headers=RESIDENT, json={"decision": "request_recapture"}).status_code == 403
        assert client.post(decision_url, headers=REVIEWER, json={"decision": "approve"}).status_code == 422
        decision = client.post(decision_url, headers=REVIEWER, json={"decision": "request_recapture"})
        assert decision.json()["status"] == "capture_pending"
        assert client.post(decision_url, headers=REVIEWER, json={"decision": "record_manual_review"}).status_code == 409
        assert client.post("/v1/applications", headers=RESIDENT, json=payload).status_code == 409
        assert client.get("/v1/applications/latest", headers=RESIDENT).json()["application"]["decision"] == "request_recapture"
        assert [item["action"] for item in client.get(audit_url, headers=REVIEWER).json()["events"]] == [
            "submitted", "review_required", "request_recapture",
        ]
        assert client.get("/v1/review/queue", headers=REVIEWER).json() == {"applications": []}
    assert payload["id_image"].encode() not in path.read_bytes()


@pytest.mark.parametrize("score,outcome,status", [
    (0.92, "passed", "pending_review"),
    (None, "processing_error", "capture_pending"),
])
def test_pass_never_grants_access_and_errors_are_sanitized(tmp_path, score, outcome, status):
    with make_client(tmp_path / "cases.sqlite3", score) as client:
        challenge = client.post("/v1/challenges", headers=RESIDENT).json()
        response = client.post("/v1/applications", headers=RESIDENT, json=submission(challenge))
        assert response.status_code == 201
        result = response.json()
        assert result["screening"]["outcome"] == outcome
        assert result["status"] == status
        assert result["decision"] is None
        assert "private_fixture_marker" not in response.text
        assert "tier" not in response.text


def test_privacy_origin_limits_and_retention(tmp_path):
    path = tmp_path / "cases.sqlite3"
    with make_client(path) as client:
        assert client.get("/health", headers={"Origin": "https://elsewhere.invalid"}).status_code == 403
        assert client.get("/health", headers={"Host": "elsewhere.invalid"}).status_code == 400
        assert client.post("/v1/applications", headers={**RESIDENT, "Content-Length": "999999999"},
                           json={}).status_code == 413
        challenge = client.post("/v1/challenges", headers=RESIDENT).json()
        payload = submission(challenge)
        payload["acknowledge_privacy"] = False
        assert client.post("/v1/applications", headers=RESIDENT, json=payload).status_code == 422
        payload["acknowledge_privacy"] = True
        payload["private_id_number"] = "private_fixture_marker"
        invalid = client.post("/v1/applications", headers=RESIDENT, json=payload)
        assert invalid.status_code == 422 and "private_fixture_marker" not in invalid.text
        del payload["private_id_number"]
        case = client.post("/v1/applications", headers=RESIDENT, json=payload).json()
        store = CaseStore(path)
        with store.transaction() as db:
            db.execute("UPDATE cases SET submitted_at=?", (int(time.time()) - RETENTION_SECONDS - 1,))
        store.purge()
        assert store.latest("local_resident") is None
        assert store.audit(case["id"]) == []


def test_real_pretrained_models_with_fictional_portrait():
    source = os.environ.get("KAISA_SYNTHETIC_FACE_FIXTURE")
    if not source:
        pytest.skip("Set KAISA_SYNTHETIC_FACE_FIXTURE to the generated three-panel image.")
    engine = OpenCvFaces(DEFAULT_MODEL_DIR)
    with Image.open(Path(source)) as collage:
        panel = collage.width // 3
        frontal = collage.crop((0, 0, panel, collage.height)).convert("RGB")
        encoded = image_bytes(frontal)
    result = screen(engine, encoded, encoded, encoded, "left")
    assert result.quality == "passed"
    assert result.face_detection == "detected"
    assert result.comparison == "supported"
    assert result.liveness == "inconclusive"
    assert result.outcome == "review_required"
