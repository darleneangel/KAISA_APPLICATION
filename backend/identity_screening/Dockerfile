FROM python:3.13-slim-bookworm

RUN apt-get update \
    && apt-get install -y --no-install-recommends tesseract-ocr tesseract-ocr-eng \
    && rm -rf /var/lib/apt/lists/*

WORKDIR /app
COPY requirements.txt backend/identity_screening/requirements.txt
RUN python -m pip install --no-cache-dir -r backend/identity_screening/requirements.txt

COPY api.py integrated_api.py models.py ocr.py screening.py store.py backend/identity_screening/
RUN python -m backend.identity_screening.models

USER 10001:10001
ENV PYTHONDONTWRITEBYTECODE=1
EXPOSE 8080
CMD ["sh", "-c", "exec python -m uvicorn backend.identity_screening.integrated_api:create_app --factory --host 0.0.0.0 --port \"${PORT:-8080}\" --no-access-log"]
