
"""Supabase-authenticated screening. Run separately from the local lab."""

import asyncio
from contextlib import asynccontextmanager
from dataclasses import asdict, replace
from datetime import datetime
from functools import lru_cache
import os
from urllib.parse import urlsplit
from uuid import UUID

import cv2
import httpx
from fastapi import Depends, FastAPI, HTTPException, Request
from fastapi.concurrency import run_in_threadpool
from fastapi.middleware.cors import CORSMiddleware
from fastapi.responses import JSONResponse
from pydantic import BaseModel, ConfigDict, StrictBool

from .api import MAX_REQUEST_BYTES, Submission, _decode, _payload
from .models import DEFAULT_MODEL_DIR
from .ocr import check_document
from .screening import FaceQuality, MAX_ID_BYTES, MAX_SELFIE_BYTES, OpenCvFaces, Result, _decode as read_image, screen

PRIVACY_VERSION = "kaisa-tier2-v1"


class ReviewDecision(BaseModel):
    model_config = ConfigDict(extra="forbid")
    approve: StrictBool
    evidence_checked: StrictBool


class SupabaseIdentity:
    def __init__(self, upstream: httpx.Client, publishable: str, service: str):
        self.upstream = upstream
        self.publishable = publishable
        self.service = service

    def request(self, method: str, path: str, *, token: str | None = None, **kwargs):
        key = self.service if token is None else self.publishable
        response = self.upstream.request(method, path, headers={
            "apikey": key, "Authorization": "Bearer " + (token or self.service),
            **kwargs.pop("headers", {}),
        }, **kwargs)
        return response

    def rpc(self, name: str, parameters: dict, token: str | None = None):
        return self.request("POST", f"/rest/v1/rpc/{name}", token=token, json=parameters)

    def case_rows(self, *, screened_only=True, **parameters):
        relation = "kaisa_identity_screenings!inner(screening)" if screened_only else "kaisa_identity_screenings(screening)"
        response = self.request("GET", "/rest/v1/kaisa_identity_requests", params={
            "select": "id,id_type,status,submitted_at," + relation,
            **parameters,
        })
        response.raise_for_status()
        return response.json()

    def case(self, uid: str, case_id: str | None = None):
        filters = {"user_id": "eq." + uid, "order": "submitted_at.desc,id.desc", "limit": 1}
        if case_id is not None:
            filters["id"] = "eq." + case_id
        rows = self.case_rows(screened_only=case_id is not None, **filters)
        return summarize(rows[0]) if rows else None


def summarize(row: dict):
    joined = row["kaisa_identity_screenings"]
    if isinstance(joined, list):
        joined = joined[0] if joined else None
    return {
        "id": row["id"],
        "id_type": row["id_type"],
        "submitted_at": int(datetime.fromisoformat(row["submitted_at"]).timestamp()),
        "status": "pending_review" if row["status"] == "pending" else row["status"],
        "screening": joined["screening"] if joined else {},
    }


@lru_cache(maxsize=1)
def face_engine():
    return OpenCvFaces(DEFAULT_MODEL_DIR)


def create_app() -> FastAPI:
    url = os.environ["KAISA_SUPABASE_URL"].rstrip("/")
    parts = urlsplit(url)
    if parts.scheme != "https" or not parts.hostname or parts.path or parts.username or parts.query or parts.fragment:
        raise RuntimeError("KAISA_SUPABASE_URL must be a dedicated HTTPS origin.")
    publishable = os.environ["KAISA_SUPABASE_PUBLISHABLE_KEY"]
    service = os.environ["KAISA_SUPABASE_SERVICE_ROLE_KEY"]
    if not publishable or not service or publishable == service:
        raise RuntimeError("Configure separate Supabase application and service-role credentials.")
    origin = os.environ["KAISA_IDENTITY_WEB_ORIGIN"].rstrip("/")
    if urlsplit(origin).scheme != "https":
        raise RuntimeError("Configure a specific HTTPS web origin.")
    ocr_executable = os.environ.get("KAISA_TESSERACT", "tesseract")
    upstream = httpx.Client(base_url=url, timeout=12, trust_env=False)
    database = SupabaseIdentity(upstream, publishable, service)
    slots = asyncio.Semaphore(2)

    @asynccontextmanager
    async def lifespan(_):
        yield
        upstream.close()

    app = FastAPI(docs_url=None, redoc_url=None, openapi_url=None, lifespan=lifespan)
    app.add_middleware(CORSMiddleware, allow_origins=[origin], allow_methods=["GET", "POST"],
                       allow_headers=["authorization", "content-type"])

    @app.middleware("http")
    async def protect(request, call_next):
        try:
            response = await call_next(request)
        except Exception:
            response = JSONResponse({"detail": "service_unavailable"}, status_code=503)
        response.headers["Cache-Control"] = "no-store"
        return response

    def authorized(request: Request) -> tuple[str, str]:
        scheme, _, token = request.headers.get("authorization", "").partition(" ")
        if scheme.lower() != "bearer" or not token or len(token) > 8192:
            raise HTTPException(401, detail="sign_in_required")
        response = database.request("GET", "/auth/v1/user", token=token)
        if response.status_code in (401, 403):
            raise HTTPException(401, detail="sign_in_required")
        response.raise_for_status()
        user = response.json()
        if user.get("is_anonymous") or not user.get("email_confirmed_at"):
            raise HTTPException(403, detail="verified_session_required")
        return str(UUID(user["id"])), token

    def reviewer(session=Depends(authorized)):
        _, token = session
        permitted = database.rpc("kaisa_community_affairs_can_review", {}, token)
        permitted.raise_for_status()
        if permitted.json() is not True:
            raise HTTPException(403, detail="community_affairs_required")
        return session

    @app.get("/v1/applications/latest")
    def latest(session=Depends(authorized)):
        return {"application": database.case(session[0])}

    @app.post("/v1/challenges")
    def issue(session=Depends(authorized)):
        result = database.rpc("kaisa_start_identity_capture", {"p_user": session[0]})
        if not result.is_success and result.json().get("message") == "KAISA_IDENTITY_PENDING":
            raise HTTPException(409, detail="pending_case_exists")
        result.raise_for_status()
        return result.json()[0]

    def submit_checked(submission: Submission, evidence: tuple[bytes, bytes, bytes], uid: str):
        case_id = str(submission.challenge_id)
        existing = database.case(uid, case_id)
        if existing:
            return existing
        result = database.rpc("kaisa_claim_identity_capture", {"p_user": uid, "p_challenge": case_id})
        result.raise_for_status()
        direction = result.json()
        if direction not in ("left", "right"):
            raise HTTPException(409, detail="capture_challenge_expired")

        try:
            image = read_image(evidence[0], MAX_ID_BYTES)
        except FaceQuality:
            raise HTTPException(422, detail="id_unreadable") from None
        ok, normalized = cv2.imencode(".jpg", image)
        if not ok:
            raise HTTPException(422, detail="id_unreadable")
        try:
            screening = screen(face_engine(), *evidence, direction)
        except Exception:
            screening = Result("processing_error", "screening_unavailable")
        profile = database.request("GET", "/rest/v1/resident_profiles", params={
            "select": "first_name,last_name,full_name,birth_date", "user_id": "eq." + uid, "limit": 1,
        })
        profile.raise_for_status()
        rows = profile.json()
        ocr = check_document(ocr_executable, evidence[0], rows[0] if rows else {})
        if screening.outcome == "passed" and ocr != "matched":
            screening = replace(screening, outcome="review_required", reason="ocr_review_required")

        upload = database.request(
            "POST", f"/storage/v1/object/kaisa-screened-identity/{uid}/{case_id}.jpg",
            headers={"Content-Type": "image/jpeg", "x-upsert": "false"}, content=normalized.tobytes(),
        )
        upload.raise_for_status()
        save = database.rpc("kaisa_submit_screened_identity", {
            "p_id": case_id, "p_user": uid, "p_id_type": submission.id_type,
            "p_screening": {**asdict(screening), "ocr": ocr},
            "p_privacy": submission.privacy_version,
        })
        if not save.is_success:
            existing = database.case(uid, case_id)
            if existing:
                return existing
            database.request("DELETE", "/storage/v1/object/kaisa-screened-identity",
                             json={"prefixes": [f"{uid}/{case_id}.jpg"]})
            if save.json().get("code") == "23505":
                raise HTTPException(409, detail="pending_case_exists")
            save.raise_for_status()
        return database.case(uid, case_id)

    @app.post("/v1/applications", status_code=201)
    async def submit(request: Request, session=Depends(authorized)):
        async with slots:
            body = await _payload(request, Submission, MAX_REQUEST_BYTES)
            if not body.acknowledge_privacy or body.privacy_version != PRIVACY_VERSION:
                raise HTTPException(422, detail="privacy_acknowledgment_required")
            evidence = (_decode(body.id_image, MAX_ID_BYTES), _decode(body.selfie, MAX_SELFIE_BYTES),
                        _decode(body.challenge_selfie, MAX_SELFIE_BYTES))
            return await run_in_threadpool(submit_checked, body, evidence, session[0])

    @app.get("/v1/review/queue")
    def queue(_session=Depends(reviewer)):
        return {"applications": [summarize(row) for row in database.case_rows(
            status="eq.pending", order="submitted_at.asc,id.asc", limit=50,
        )]}

    @app.post("/v1/review/{case_id}/decision")
    async def decide(case_id: UUID, request: Request, session=Depends(reviewer)):
        body = await _payload(request, ReviewDecision, 1024)
        if not body.evidence_checked:
            raise HTTPException(422, detail="independent_review_required")
        result = await run_in_threadpool(
            database.rpc, "kaisa_community_affairs_review_identity", {
                "p_request_id": str(case_id), "p_approve": body.approve,
                "p_evidence_checked": body.evidence_checked,
            }, session[1],
        )
        if not result.is_success:
            raise HTTPException(409, detail="review_could_not_be_recorded")
        return {"recorded": True}

    return app
