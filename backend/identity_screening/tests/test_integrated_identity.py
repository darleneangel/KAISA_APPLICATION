
import json
from types import SimpleNamespace
from uuid import UUID

import httpx
from fastapi.testclient import TestClient

from backend.identity_screening import integrated_api, ocr
from backend.identity_screening.integrated_api import PRIVACY_VERSION
from backend.identity_screening.tests.test_identity_screening import SyntheticFaces, submission

UID = str(UUID(int=1))
CASE = str(UUID(int=2))
REVIEWER = str(UUID(int=3))
ORIGIN = "https://portal.example.invalid"
RESIDENT_HEADERS = {"Authorization": "Bearer resident-token"}
REVIEW_HEADERS = {"Authorization": "Bearer review-token"}


def test_ocr_uses_fields_without_accepting_ambiguous_numeric_dates():
    assert ocr.compare_document_text("LAB DOCUMENT Cruz Juan 2 June 1990", "Juan Cruz", "1990-06-02") == "matched"
    assert ocr.compare_document_text("LAB DOCUMENT Cruz Juan 02/06/1990", "Juan Cruz", "1990-06-02") == "review_required"
    assert ocr.compare_document_text("LAB DOCUMENT Different Person 2 June 1990", "Juan Cruz", "1990-06-02") == "review_required"
    assert ocr.compare_document_text("Blur", "Juan Cruz", "1990-06-02") == "unreadable"


def test_integrated_case_requires_independent_authorized_review(monkeypatch):
    for key, value in {
        "KAISA_SUPABASE_URL": "https://database.example.invalid",
        "KAISA_SUPABASE_PUBLISHABLE_KEY": "public-key",
        "KAISA_SUPABASE_SERVICE_ROLE_KEY": "service-key",
        "KAISA_IDENTITY_WEB_ORIGIN": ORIGIN,
    }.items():
        monkeypatch.setenv(key, value)
    state = {"claim": True, "status": "pending", "screening": None}
    uploads = []

    def database(request):
        path = request.url.path
        token = request.headers.get("authorization")
        if path == "/auth/v1/user":
            if token not in ("Bearer resident-token", "Bearer review-token"):
                return httpx.Response(401, json={})
            return httpx.Response(200, json={
                "id": REVIEWER if token == "Bearer review-token" else UID,
                "email_confirmed_at": "2026-12-10T00:00:00+00:00",
            })
        if path.endswith("kaisa_community_affairs_can_review"):
            return httpx.Response(200, json=token == "Bearer review-token")
        if path.endswith("kaisa_community_affairs_review_identity"):
            assert token == "Bearer review-token"
            assert json.loads(request.content)["p_evidence_checked"] is True
            state["status"] = "approved"
            return httpx.Response(204)
        assert token == "Bearer service-key"
        if path.endswith("kaisa_start_identity_capture"):
            return httpx.Response(200, json=[{"id": CASE, "direction": "left", "expires_at": 1900000000}])
        if path.endswith("kaisa_claim_identity_capture"):
            direction = "left" if state["claim"] else None
            state["claim"] = False
            return httpx.Response(200, json=direction)
        if path.endswith("resident_profiles"):
            return httpx.Response(200, json=[{"full_name": "Juan Cruz", "birth_date": "1990-06-02"}])
        if path.startswith("/storage/v1/object/kaisa-screened-identity/"):
            uploads.append(request.content)
            return httpx.Response(200, json={})
        if path.endswith("kaisa_submit_screened_identity"):
            state["screening"] = json.loads(request.content)["p_screening"]
            return httpx.Response(204)
        if path.endswith("kaisa_identity_requests"):
            items = [] if state["screening"] is None else [{
                "id": CASE, "id_type": "Passport", "status": state["status"],
                "submitted_at": "2026-12-12T00:00:00+00:00",
                "kaisa_identity_screenings": {"screening": state["screening"]},
            }]
            if request.url.params.get("status") == "eq.pending" and state["status"] != "pending":
                items = []
            return httpx.Response(200, json=items)
        raise AssertionError("Unexpected request path: " + path)

    actual_client = httpx.Client
    monkeypatch.setattr(integrated_api, "httpx", SimpleNamespace(Client=lambda **kwargs:
        actual_client(transport=httpx.MockTransport(database), **kwargs)
    ))
    monkeypatch.setattr(integrated_api, "face_engine", SyntheticFaces)
    monkeypatch.setattr(integrated_api, "check_document", lambda *_: "review_required")
    with TestClient(integrated_api.create_app()) as client:
        assert client.post("/v1/challenges").status_code == 401
        challenge = client.post("/v1/challenges", headers=RESIDENT_HEADERS).json()
        evidence = submission(challenge)
        evidence["privacy_version"] = PRIVACY_VERSION
        row = client.post("/v1/applications", headers=RESIDENT_HEADERS, json=evidence)
        assert row.status_code == 201
        assert len(uploads) == 1
        assert uploads[0].startswith(b"\xff\xd8")
        assert row.json()["status"] == "pending_review"
        assert row.json()["screening"]["outcome"] == "review_required"
        assert "birth_date" not in row.text and "id_path" not in row.text
        assert client.post("/v1/applications", headers=RESIDENT_HEADERS, json=evidence).status_code == 201
        assert len(uploads) == 1
        assert client.get("/v1/review/queue", headers=RESIDENT_HEADERS).status_code == 403
        assert len(client.get("/v1/review/queue", headers=REVIEW_HEADERS).json()["applications"]) == 1
        route = f"/v1/review/{CASE}/decision"
        assert client.post(route, headers=RESIDENT_HEADERS, json={"approve": True, "evidence_checked": True}).status_code == 403
        assert client.post(route, headers=REVIEW_HEADERS, json={"approve": True, "evidence_checked": False}).status_code == 422
        assert client.post(route, headers=REVIEW_HEADERS, json={"approve": True, "evidence_checked": True}).status_code == 200
        assert client.get("/v1/applications/latest", headers=RESIDENT_HEADERS).json()["application"]["status"] == "approved"
