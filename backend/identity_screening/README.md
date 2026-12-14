
# KAISA local Tier 2 identity screening

The lab compares one submitted portrait with live camera captures and adds the result to a local Community Affairs review queue. The default KAISA manual verification flow remains the authority for actual Tier 2 decisions. The lab has no Supabase client, no service-role key, and no account privilege updates.

## Run on a development computer

Use **Python 3.13** and the project's installed Flutter SDK. Run the commands from the repository root. Each local credential is entered into its matching Flutter view at runtime and is held in memory for that tab. Keep the terminal output private.

```powershell
python -m venv backend/identity_screening/.venv
$python = './backend/identity_screening/.venv/Scripts/python.exe'
& $python -m pip install -r backend/identity_screening/requirements-dev.txt
& $python -m backend.identity_screening.models
& $python -m pytest -q backend/identity_screening/tests
$env:KAISA_LAB_RESIDENT_TOKEN = & $python -c "import secrets; print(secrets.token_urlsafe(32))"
$env:KAISA_LAB_REVIEWER_TOKEN = & $python -c "import secrets; print(secrets.token_urlsafe(32))"
Write-Host "Resident token $env:KAISA_LAB_RESIDENT_TOKEN"
Write-Host "Reviewer token $env:KAISA_LAB_REVIEWER_TOKEN"
& $python -m uvicorn backend.identity_screening.api:create_app --factory --host 127.0.0.1 --port 8765 --workers 1 --no-proxy-headers --no-access-log --limit-concurrency 12
```

- The virtual environment isolates the Python packages. The model command downloads two public OpenCV weights, checks their SHA-256 digests against the publisher's files, and stores them in the ignored `models/` directory. Inference uses local files.
- Pytest runs repeatable unit and API tests. The additional real-model test runs when `KAISA_SYNTHETIC_FACE_FIXTURE` points to a three-panel fictional portrait with a frontal face in the first panel. Use only synthetic or explicitly consented images.
- The two tokens create separate local roles. Uvicorn runs one worker bound to loopback with no proxy forwarding or access log.

In a second terminal, launch the Flutter lab:

```powershell
flutter pub get
flutter run -d chrome --web-hostname 127.0.0.1 --web-port 7357 -t lib/identity_screening_lab.dart --dart-define=KAISA_ENABLE_LOCAL_IDENTITY_LAB=true
```

The separate entry point uses KAISA's resident verification and status routes in local lab mode, plus the Community Affairs screening queue. It starts without Supabase. Chrome on loopback provides a secure camera context. The lab API accepts only the browser origins on port 7357. The local setup targets Chrome on the development computer.

1. Connect as **Resident**. Select an ID type, upload a fictional test ID image or photograph a fictional ID with the camera, then acknowledge the local privacy notice. Test camera captures require explicit consent. A real identity document is outside this lab's scope.
2. Choose **Capture front-facing selfie**, then choose **Capture prompted selfie** and follow the server's head-turn prompt. The prompt expires in three minutes and can be used once.
3. Submit. Track progress and the latest screening result on **Verification Status**. A passed or flagged submission is pending administrator review.
4. Switch to **Reviewer** using the separate reviewer token. Review the categorical checks and audit trail. Record a completed review, request a new capture, or refer the case for policy review. A local decision changes the queue and resident status only.

For this workspace's smoke test, the built-in image generation tool produced the fictional portrait at `.dart_tool/identity-fixture/fictional-portrait.png`. The fixture derivations at `.dart_tool/identity-fixture/test-id.png` and `.dart_tool/identity-fixture/webcam.y4m` provide a plainly labeled test image and a static synthetic webcam feed. The static feed should produce `review_required`, since it lacks a genuine response to the head-turn prompt.

> Photorealistic synthetic test fixture. One invented adult, no resemblance to a real person. Landscape image, 3 equal vertical panels with clean straight boundaries, each a separate head and shoulders photo of the SAME fictional adult. Panel 1 straight frontal face, neutral expression like a reference portrait. Panel 2 head turned slightly to viewer's left, both eyes visible. Panel 3 head turned slightly to viewer's right, both eyes visible. Same clothing and lighting, plain different neutral background from clothing, centered head in each panel with space above and below. Sharp face and visible five facial landmarks in each. No text, no official document, no graphic borders, no sunglasses, no reflections or glare. For a computer-vision smoke test with fictional data.

### Screening result categories

| Outcome | Workflow |
| --- | --- |
| `passed` | Quality, single-face detection, similarity, and the head-turn heuristic all supported the screening. The case enters the review queue. |
| `retry_required` | Image format, resolution, exposure, blur, portrait size, or face visibility was inadequate. The resident can recapture. |
| `review_required` | More than one face was detected, comparison was uncertain, or the head-turn signal was inconclusive. The case enters the flagged review queue. |
| `processing_error` | A technical failure or interrupted screening prevented an outcome. The resident can try again. |

The API accepts bounded JSON/base64 to avoid upload spooling. It validates actual file bytes and dimensions and honors EXIF orientation before comparing aligned portraits. OpenCV runs in the local process. The service returns fixed outcome and audit categories, timestamps, and random case IDs. It keeps no ID numbers, file names, pixels, private URLs, landmark arrays, embeddings, or numerical match scores in its records, logs, or responses. Seven days after submission, retained case metadata and its audit events expire. Cleanup runs at startup and every five minutes while the server is active. The SQLite file lives in the ignored `local-data/` directory and follows its host directory permissions.

## Model evaluation

| Option | Evaluation |
| --- | --- |
| OpenCV YuNet + SFace | Selected. Small pretrained YuNet detector and SFace comparison run with the existing OpenCV DNN CPU runtime. Source artifacts are independently versioned and hash checked. [OpenCV recognition tutorial](https://legacy-docs.opencv.org/4.x/d0/dd4/tutorial_dnn_face.html) |
| DeepFace | Useful for comparing pretrained models and trying its FasNet integration. The wrapper's MIT license does not establish permission for its wrapped model weights or training data. This phase uses one inference stack and no automatic model downloads. [DeepFace project and license notes](https://github.com/serengil/deepface) |
| ArcFace | A published angular-margin training method that can be evaluated with suitable pretrained weights. InsightFace distinguishes its MIT code from its non-commercial research model terms. Review the selected weights' license and evaluate them on the same pre-approved test protocol before adoption. [ArcFace paper](https://openaccess.thecvf.com/content_CVPR_2019/papers/Deng_ArcFace_Additive_Angular_Margin_Loss_for_Deep_Face_Recognition_CVPR_2019_paper.pdf), [InsightFace model license](https://github.com/deepinsight/insightface#license) |

The SFace threshold is an experimental setting. A false match can give an impostor a favorable screening result. A false nonmatch may flag a genuine resident, especially when the ID photo is old, blurred, reflective, low resolution, or from a different capture channel. Printed duplicate portraits can also trigger manual review. Benchmark with distinct identities in tuning and holdout sets. Measure false-match and false-nonmatch rates and confidence intervals by ID type, device, lighting, and relevant consented demographic groups. The prototype does not establish an acceptable operating threshold for Cavite City. [NIST one-to-one face verification evaluation](https://pages.nist.gov/frvt/html/frvt11.html)

The separate liveness check tests a server-issued randomized head turn across two camera frames and checks that the two selfies appear to contain the same person. It is a heuristic, not validated presentation-attack detection. It cannot establish trusted camera origin and can be defeated by rehearsed replay or injected media. Mirrored cameras, accessibility constraints, facial occlusion, and pose variation can make the result inconclusive. Before any real pilot, require a reviewed fallback route, device validation, and independent presentation-attack evaluation on consented data. This prototype does not establish document authenticity or verify the issuing authority. [NIST identity proofing and enrollment guidance](https://pages.nist.gov/800-63-4/sp800-63a.html)

## Files and dependencies

| Path | Purpose |
| --- | --- |
| `PLAN.md` | Implementation order and local/production boundaries. |
| `models.py` | Explicit model installer and SHA-256 verification. |
| `screening.py` | Local image decoding, quality gates, YuNet/SFace inference, and the separate head-turn check. |
| `store.py` | SQLite case, challenge, review, audit, and expiration transactions. |
| `api.py` | FastAPI routes, role checks, size limits, and sanitized responses. |
| `requirements*.txt` | FastAPI and Uvicorn for HTTP, Pillow and NumPy for bounded image decoding/arrays, OpenCV for CPU inference, and pytest plus HTTPX for tests. |
| `tests/test_identity_screening.py` | Synthetic image/unit tests, FastAPI integration tests, and the optional real-model smoke test. |
| `.gitignore` | Keeps local runtime data, caches, environments, and model files out of version control. |
| `supabase_design.md` | Proposed schema, storage, role and retention rules. No migration is included. |
| `lib/identity_screening_lab.dart` | Standalone Flutter entry point with local resident and reviewer screens. |
| `lib/features/resident/verification/local_identity_api.dart` | Loopback-only Dart client and typed case/challenge data. Uses the app's existing HTTP package as a direct dependency. |
| `lib/features/resident/verification/local_identity_pages.dart` | Resident capture, acknowledgment, progress, status, and shared lab UI. |
| `lib/features/lgu_admin/community_affairs/local_identity_review_page.dart` | Role-gated review queue, checks, audit and case actions. |

The opt-in resident flow provides both original ID source options and adds the two selfie captures. Without the local build flag, KAISA uses its existing manual-review workflow. The shared camera accepts a selfie mode and instructions, with ID capture as the default. Flutter dependencies otherwise remain the same.
