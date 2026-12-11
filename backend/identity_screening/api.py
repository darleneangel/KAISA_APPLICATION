
"""FastAPI factory for the loopback-only identity screening lab."""

import asyncio
import base64
import binascii
from contextlib import asynccontextmanager, suppress
from hmac import compare_digest
from ipaddress import ip_address
import os
from pathlib import Path
from threading import Lock
from typing import Literal
from uuid import UUID

from fastapi import Depends, FastAPI, HTTPException, Request
from fastapi.concurrency import run_in_threadpool
from fastapi.exceptions import RequestValidationError
from fastapi.middleware.cors import CORSMiddleware
from fastapi.responses import JSONResponse
from pydantic import BaseModel, ConfigDict, StrictBool, ValidationError
from starlette.middleware.trustedhost import TrustedHostMiddleware

from .models import DEFAULT_MODEL_DIR
from .screening import FaceEngine, MAX_ID_BYTES, MAX_SELFIE_BYTES, OpenCvFaces, Result, screen
from .store import CaseStore, Conflict, PRIVACY_VERSION

LOCAL_ROOT = Path(__file__).resolve().parent
ORIGINS = ("http://127.0.0.1:7357", "http://localhost:7357")
MAX_REQUEST_BYTES = 4 * ((MAX_ID_BYTES + 2) // 3 + 2 * ((MAX_SELFIE_BYTES + 2) // 3)) + 4096
ID_TYPES = Literal["Philippine National ID", "Passport", "Driver's License", "UMID"]
DECISIONS = Literal["record_manual_review", "request_recapture", "escalate_for_policy_review"]


class Submission(BaseModel):
    model_config = ConfigDict(extra="forbid")
    acknowledge_privacy: StrictBool
    privacy_version: str
    challenge_id: UUID
    id_type: ID_TYPES
    id_image: str
    selfie: str
    challenge_selfie: str


class Decision(BaseModel):
    model_config = ConfigDict(extra="forbid")
    decision: DECISIONS


def _decode(encoded: str, limit: int) -> bytes:
    if len(encoded) > 4 * ((limit + 2) // 3):
        raise HTTPException(413, detail="image_size_limit")
    try:
        data = base64.b64decode(encoded, validate=True)
    except (ValueError, binascii.Error):
        raise HTTPException(422, detail="invalid_image_encoding") from None
    if len(data) > limit:
        raise HTTPException(413, detail="image_size_limit")
    return data


async def _payload(request: Request, model, limit: int):
    if request.headers.get("content-type", "").split(";")[0].strip().lower() != "application/json":
        raise HTTPException(415, detail="json_required")
    content_length = request.headers.get("content-length")
    if content_length is not None and (not content_length.isdecimal() or int(content_length) > limit):
        raise HTTPException(413, detail="request_size_limit")
    raw = bytearray()
    async for chunk in request.stream():
        if len(chunk) + len(raw) > limit:
            raise HTTPException(413, detail="request_size_limit")
        raw.extend(chunk)
    try:
        return model.model_validate_json(raw)
    except ValidationError:
        raise HTTPException(422, detail="invalid_request") from None


def create_app(
    *,
    store: CaseStore | None = None,
    engine: FaceEngine | None = None,
    resident_token: str | None = None,
    reviewer_token: str | None = None,
) -> FastAPI:
    resident_token = resident_token or os.environ.get("KAISA_LAB_RESIDENT_TOKEN", "")
    reviewer_token = reviewer_token or os.environ.get("KAISA_LAB_REVIEWER_TOKEN", "")
    if (
        min(len(resident_token), len(reviewer_token)) < 32
        or not resident_token.isascii()
        or not reviewer_token.isascii()
        or compare_digest(resident_token, reviewer_token)
    ):
        raise RuntimeError("Configure two distinct local access tokens of at least 32 ASCII characters.")
    db_path = os.environ.get("KAISA_LAB_DB_PATH")
    if store is None:
        store = CaseStore(Path(db_path) if db_path else LOCAL_ROOT / "local-data" / "cases.sqlite3")
    resident_id = "local_resident"
    load_lock = Lock()
    screening_slots = asyncio.Semaphore(2)

    def get_engine() -> FaceEngine:
        nonlocal engine
        with load_lock:
            if engine is None:
                engine = OpenCvFaces(DEFAULT_MODEL_DIR)
            return engine

    @asynccontextmanager
    async def lifespan(_):
        await run_in_threadpool(store.initialize)

        async def purge_expired():
            while True:
                await asyncio.sleep(300)
                await run_in_threadpool(store.purge)

        purge = asyncio.create_task(purge_expired())
        try:
            yield
        finally:
            purge.cancel()
            with suppress(asyncio.CancelledError):
                await purge

    app = FastAPI(title="KAISA Local Identity Screening", docs_url=None, redoc_url=None, openapi_url=None, lifespan=lifespan)
    app.add_middleware(TrustedHostMiddleware, allowed_hosts=["127.0.0.1", "localhost"])
    app.add_middleware(
        CORSMiddleware, allow_origins=list(ORIGINS), allow_methods=["GET", "POST"],
        allow_headers=["Authorization", "Content-Type"],
    )

    @app.middleware("http")
    async def protect(request: Request, call_next):
        try:
            local = request.client is not None and ip_address(request.client.host).is_loopback
        except ValueError:
            local = False
        if not local:
            return JSONResponse({"detail": "loopback_required"}, status_code=403)
        origin = request.headers.get("origin")
        if origin is not None and origin not in ORIGINS:
            return JSONResponse({"detail": "local_origin_required"}, status_code=403)
        try:
            response = await call_next(request)
        except Exception:
            response = JSONResponse({"detail": "service_unavailable"}, status_code=503)
        response.headers["Cache-Control"] = "no-store"
        response.headers["X-Content-Type-Options"] = "nosniff"
        return response

    @app.exception_handler(RequestValidationError)
    async def invalid_request(_request, _error):
        return JSONResponse({"detail": "invalid_request"}, status_code=422)

    @app.exception_handler(Conflict)
    async def conflict(_request, error):
        return JSONResponse({"detail": str(error)}, status_code=409)

    def authorize(request: Request, role: str) -> None:
        scheme, _, supplied = request.headers.get("authorization", "").partition(" ")
        if scheme.lower() != "bearer" or not supplied or not supplied.isascii():
            raise HTTPException(401, detail="local_token_required")
        resident = compare_digest(supplied, resident_token)
        reviewer = compare_digest(supplied, reviewer_token)
        if not (resident or reviewer):
            raise HTTPException(401, detail="local_token_required")
        if (role == "resident" and not resident) or (role == "reviewer" and not reviewer):
            raise HTTPException(403, detail="role_required")

    def require_resident(request: Request):
        authorize(request, "resident")

    def require_reviewer(request: Request):
        authorize(request, "reviewer")

    @app.get("/health")
    def health():
        return {"mode": "local_screening"}

    @app.get("/v1/applications/latest", dependencies=[Depends(require_resident)])
    def latest():
        return {"application": store.latest(resident_id)}

    @app.post("/v1/challenges", dependencies=[Depends(require_resident)])
    def issue():
        return store.challenge(resident_id)

    @app.post("/v1/applications", status_code=201, dependencies=[Depends(require_resident)])
    async def submit(request: Request):
        async with screening_slots:
            upload = await _payload(request, Submission, MAX_REQUEST_BYTES)
            if not upload.acknowledge_privacy or upload.privacy_version != PRIVACY_VERSION:
                raise HTTPException(422, detail="privacy_acknowledgment_required")
            evidence = (
                _decode(upload.id_image, MAX_ID_BYTES),
                _decode(upload.selfie, MAX_SELFIE_BYTES),
                _decode(upload.challenge_selfie, MAX_SELFIE_BYTES),
            )
            case_id, direction = await run_in_threadpool(store.start, resident_id, str(upload.challenge_id), upload.id_type)

            def evaluate():
                try:
                    return screen(get_engine(), *evidence, direction)
                except Exception:
                    return Result("processing_error", "screening_unavailable")

            result = await run_in_threadpool(evaluate)
            return await run_in_threadpool(store.finish, case_id, result)

    @app.get("/v1/review/queue", dependencies=[Depends(require_reviewer)])
    def queue():
        return {"applications": store.queue()}

    @app.post("/v1/review/{case_id}/decision", dependencies=[Depends(require_reviewer)])
    async def decide(case_id: UUID, request: Request):
        choice = await _payload(request, Decision, 1024)
        return await run_in_threadpool(store.decide, str(case_id), choice.decision)

    @app.get("/v1/review/{case_id}/audit", dependencies=[Depends(require_reviewer)])
    def audit(case_id: UUID):
        return {"events": store.audit(str(case_id))}

    return app
