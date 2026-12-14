import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:image_picker/image_picker.dart';

import 'kaisa_camera_capture.dart';
import 'integrated_identity_api.dart';
import 'local_identity_api.dart';
import 'verification_selfie_section.dart';

const localSubmissionPath = '/resident/identity-verification';
const localStatusPath = '/resident/verification-status';

class LocalVerificationFrame extends StatelessWidget {
  const LocalVerificationFrame({
    super.key,
    required this.title,
    required this.children,
    this.actions,
  });

  final String title;
  final List<Widget> children;
  final List<Widget>? actions;

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: Text(title), actions: actions),
    body: SafeArea(
      child: Align(
        alignment: Alignment.topCenter,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 740),
          child: ListView(
            padding: const EdgeInsets.all(22),
            children: [
              Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                spacing: 16,
                children: children,
              ),
            ],
          ),
        ),
      ),
    ),
  );
}

class LocalLabTokenField extends StatefulWidget {
  const LocalLabTokenField({
    super.key,
    required this.onConnect,
    required this.busy,
  });
  final ValueChanged<String> onConnect;
  final bool busy;

  @override
  State<LocalLabTokenField> createState() => _LocalLabTokenFieldState();
}

class _LocalLabTokenFieldState extends State<LocalLabTokenField> {
  final _input = TextEditingController();

  @override
  void dispose() {
    _input.dispose();
    super.dispose();
  }

  void _connect() {
    final token = _input.text.trim();
    if (token.isEmpty || widget.busy) return;
    _input.clear();
    widget.onConnect(token);
  }

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    spacing: 12,
    children: [
      TextField(
        controller: _input,
        enabled: !widget.busy,
        obscureText: true,
        autocorrect: false,
        enableSuggestions: false,
        onSubmitted: (_) => _connect(),
        decoration: const InputDecoration(
          labelText: 'Local access token',
          border: OutlineInputBorder(),
        ),
      ),
      FilledButton(
        onPressed: widget.busy ? null : _connect,
        child: const Text('Connect'),
      ),
    ],
  );
}

class LocalResidentScreeningPage extends StatefulWidget {
  const LocalResidentScreeningPage({super.key, this.appIntegrated = false});

  final bool appIntegrated;

  @override
  State<LocalResidentScreeningPage> createState() =>
      _LocalResidentScreeningPageState();
}

class _LocalResidentScreeningPageState
    extends State<LocalResidentScreeningPage> {
  late final ResidentScreeningApi _api = widget.appIntegrated
      ? const IntegratedIdentityApi()
      : LocalIdentityApi.resident;
  static const _types = [
    'Philippine National ID',
    'Passport',
    "Driver's License",
    'UMID',
  ];
  String _idType = _types.first;
  Uint8List? _id, _selfie, _turned;
  LocalCaptureChallenge? _challenge;
  bool _consent = false, _busy = false, _screening = false;
  String? _notice;

  Future<void> _work(
    Future<void> Function() action, {
    bool screening = false,
  }) async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _screening = screening;
      _notice = null;
    });
    try {
      await action();
    } on LocalScreeningException catch (error) {
      if (mounted) setState(() => _notice = error.message);
    } catch (_) {
      if (mounted) {
        setState(() => _notice = 'Could not finish this step. Try again.');
      }
    } finally {
      if (mounted) {
        setState(() {
          _busy = false;
          _screening = false;
        });
      }
    }
  }

  void _connect(String token) => _work(() async {
    LocalIdentityApi.resident.connect(token);
    try {
      final current = await _api.latest();
      if (mounted &&
          (current?.status == 'pending_review' ||
              current?.status == 'processing')) {
        context.go(localStatusPath);
      }
    } catch (_) {
      LocalIdentityApi.resident.disconnect();
      rethrow;
    }
  });

  void _pickId({required bool camera}) => _work(() async {
    final Uint8List? bytes;
    if (camera) {
      bytes = await Navigator.of(context).push<Uint8List>(
        MaterialPageRoute(builder: (_) => const KaisaCameraCapture()),
      );
    } else {
      final file = await ImagePicker().pickImage(
        source: ImageSource.gallery,
        imageQuality: 88,
        maxWidth: 2048,
      );
      if (file == null || !mounted) return;
      if (await file.length() > 5 * 1024 * 1024) {
        throw const LocalScreeningException('Choose an ID photo under 5 MB.');
      }
      bytes = await file.readAsBytes();
    }
    if (!mounted || bytes == null) return;
    if (bytes.length > 5 * 1024 * 1024) {
      throw const LocalScreeningException('Choose an ID photo under 5 MB.');
    }
    setState(() => _id = bytes);
  });

  void _capture({required bool turned}) => _work(() async {
    if (!turned) {
      final next = await _api.challenge();
      if (!mounted) return;
      setState(() {
        _challenge = next;
        _selfie = null;
        _turned = null;
      });
    }
    final challenge = _challenge;
    if (challenge == null || !challenge.expiresAt.isAfter(DateTime.now())) {
      throw const LocalScreeningException(
        'The capture prompt expired. Retake the front-facing selfie to start again.',
      );
    }
    final instruction = turned
        ? 'Turn toward your ${challenge.direction} shoulder. Keep both eyes visible.'
        : 'Look directly at the camera and hold still.';
    final bytes = await Navigator.of(context).push<Uint8List>(
      MaterialPageRoute(
        builder: (_) =>
            KaisaCameraCapture(selfie: true, instruction: instruction),
      ),
    );
    if (bytes == null || !mounted) return;
    if (bytes.lengthInBytes > 2 * 1024 * 1024) {
      throw const LocalScreeningException(
        'The selfie exceeds 2 MB. Capture it again.',
      );
    }
    setState(() {
      if (turned) {
        _turned = bytes;
      } else {
        _selfie = bytes;
        _turned = null;
      }
    });
  });

  void _submit() => _work(() async {
    final challenge = _challenge;
    final id = _id, selfie = _selfie, turned = _turned;
    if (challenge == null ||
        id == null ||
        selfie == null ||
        turned == null ||
        !_consent) {
      return;
    }
    if (!challenge.expiresAt.isAfter(DateTime.now())) {
      throw const LocalScreeningException(
        'The capture prompt expired. Start a new capture.',
      );
    }
    await _api.submit(
      idType: _idType,
      challenge: challenge,
      id: id,
      selfie: selfie,
      turnedSelfie: turned,
      acknowledged: _consent,
    );
    if (!mounted) return;
    setState(() {
      _id = null;
      _selfie = null;
      _turned = null;
      _challenge = null;
    });
    context.go(localStatusPath);
  }, screening: true);

  @override
  Widget build(BuildContext context) => LocalVerificationFrame(
    title: 'Tier 2 Identity Screening',
    actions: _api.connected
        ? [
            TextButton(
              onPressed: _busy ? null : () => context.push(localStatusPath),
              child: const Text('Track status'),
            ),
          ]
        : null,
    children: [
      Text(
        widget.appIntegrated ? 'Verify your identity' : 'Local prototype',
        style: Theme.of(context).textTheme.headlineSmall,
      ),
      Text(
        widget.appIntegrated
            ? 'Add your government-issued ID and capture two selfies. KAISA checks the ID text and compares the photos before Community Affairs makes the final decision.'
            : 'Use fictional ID images and synthetic test fixtures, or participate with explicit consent for a local camera test. Keep real identity documents out of this lab.',
      ),
      if (!_api.connected && widget.appIntegrated)
        FilledButton(
          onPressed: () => context.go('/login'),
          child: const Text('Sign in'),
        )
      else if (!_api.connected)
        LocalLabTokenField(onConnect: _connect, busy: _busy)
      else ...[
        DropdownButtonFormField<String>(
          initialValue: _idType,
          decoration: const InputDecoration(
            labelText: 'Government ID type',
            border: OutlineInputBorder(),
          ),
          items: [
            for (final type in _types)
              DropdownMenuItem(value: type, child: Text(type)),
          ],
          onChanged: _busy
              ? null
              : (value) => setState(() => _idType = value ?? _idType),
        ),
        Wrap(
          spacing: 12,
          runSpacing: 8,
          children: [
            OutlinedButton.icon(
              onPressed: _busy ? null : () => _pickId(camera: false),
              icon: const Icon(Icons.upload_file_outlined),
              label: const Text('Upload ID image'),
            ),
            OutlinedButton.icon(
              onPressed: _busy ? null : () => _pickId(camera: true),
              icon: const Icon(Icons.camera_alt_outlined),
              label: const Text('Take photo of ID'),
            ),
          ],
        ),
        if (_id != null) const Text('ID image ready'),
        CheckboxListTile(
          contentPadding: EdgeInsets.zero,
          value: _consent,
          onChanged: _busy
              ? null
              : (value) => setState(() => _consent = value ?? false),
          title: Text(
            widget.appIntegrated
                ? 'I acknowledge the identity screening privacy notice'
                : 'I acknowledge the local screening privacy notice',
          ),
          subtitle: Text(
            widget.appIntegrated
                ? 'KAISA processes your selfies for this screening and keeps the ID privately for authorized review. The reviewer receives categorical screening results.'
                : 'The local service uses the images for this screening attempt, then discards them. Case outcomes and reviewer actions expire after seven days.',
          ),
          controlAffinity: ListTileControlAffinity.leading,
        ),
        VerificationSelfieSection(
          description: _id == null || !_consent
              ? 'Add your ID and acknowledge the privacy notice to enable the camera.'
              : 'Take a front-facing selfie, then follow the head-turn prompt for the second photo.',
          onFrontCapture: _busy || _id == null || !_consent
              ? null
              : () => _capture(turned: false),
          onPromptedCapture: _busy || _selfie == null || !_consent
              ? null
              : () => _capture(turned: true),
          frontCaptured: _selfie != null,
          promptedCaptured: _turned != null,
        ),
        FilledButton.icon(
          onPressed:
              _busy ||
                  !_consent ||
                  _id == null ||
                  _selfie == null ||
                  _turned == null
              ? null
              : _submit,
          icon: const Icon(Icons.shield_outlined),
          label: Text(
            _screening ? 'Screening in progress…' : 'Submit for screening',
          ),
        ),
      ],
      if (_busy)
        LinearProgressIndicator(
          semanticsLabel: _screening ? 'Screening in progress' : 'Working',
        ),
      if (_notice != null)
        Text(
          _notice!,
          style: TextStyle(color: Theme.of(context).colorScheme.error),
        ),
    ],
  );
}

class LocalResidentStatusPage extends StatefulWidget {
  const LocalResidentStatusPage({super.key, this.appIntegrated = false});

  final bool appIntegrated;

  @override
  State<LocalResidentStatusPage> createState() =>
      _LocalResidentStatusPageState();
}

class _LocalResidentStatusPageState extends State<LocalResidentStatusPage> {
  late final ResidentScreeningApi _api = widget.appIntegrated
      ? const IntegratedIdentityApi()
      : LocalIdentityApi.resident;
  LocalVerificationCase? _case;
  bool _busy = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    if (_api.connected) _load();
  }

  Future<void> _load() async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final value = await _api.latest();
      if (mounted) setState(() => _case = value);
    } on LocalScreeningException catch (error) {
      if (mounted) setState(() => _error = error.message);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  String? _guidance(LocalVerificationCase current) {
    if (widget.appIntegrated && current.status == 'pending_review') {
      return 'Community Affairs will independently review your application before deciding on Tier 2.';
    }
    if (current.status == 'rejected') {
      return 'You may submit a new application for Community Affairs review.';
    }
    if (current.decision == 'request_recapture') {
      return 'An administrator requested a new capture.';
    }
    if (current.decision == 'escalate_for_policy_review') {
      return 'The case was referred for further policy review.';
    }
    final reason = current.screening['reason'] as String? ?? '';
    if (current.outcome == 'retry_required') {
      final target = reason.startsWith('id_') ? 'ID photo' : 'selfie';
      return 'Retake the $target with good lighting, a visible face, and a steady camera.';
    }
    return switch (current.outcome) {
      'processing_error' =>
        'The service could not complete screening. You can start another capture.',
      'review_required' =>
        'An administrator will review the screening outcome.',
      'passed' =>
        'The configured screening checks passed. Administrative review is a separate step.',
      _ => null,
    };
  }

  @override
  Widget build(BuildContext context) {
    final current = _case;
    final guidance = current == null ? null : _guidance(current);
    return LocalVerificationFrame(
      title: 'Verification Status',
      children: [
        OutlinedButton.icon(
          onPressed: () => context.go(localSubmissionPath),
          icon: const Icon(Icons.arrow_back),
          label: Text(
            current?.status == 'capture_pending' ||
                    current?.status == 'rejected'
                ? 'Start another capture'
                : 'Back to verification',
          ),
        ),
        if (_busy)
          const LinearProgressIndicator(
            semanticsLabel: 'Refreshing verification status',
          ),
        if (_error != null)
          Text(
            _error!,
            style: TextStyle(color: Theme.of(context).colorScheme.error),
          ),
        if (!_api.connected)
          Text(
            widget.appIntegrated
                ? 'Sign in to see your verification status.'
                : 'Connect with your resident lab token from the verification screen.',
          )
        else if (current != null) ...[
          Text(
            current.screening.isEmpty && widget.appIntegrated
                ? 'Identity verification'
                : current.outcomeLabel,
            style: Theme.of(context).textTheme.headlineSmall,
          ),
          Text(
            current.statusLabel,
            style: Theme.of(context).textTheme.titleMedium,
          ),
          if (guidance != null) Text(guidance),
          if (widget.appIntegrated && current.screening.containsKey('ocr')) ...[
            Text(
              'ID text check · ${verificationCheckLabel(current.screening['ocr'])}',
            ),
            SelectableText('Application reference · ${current.id}'),
          ],
          const Text(
            'Account tier changes follow KAISA’s approved authorization process.',
          ),
        ] else if (!_busy && _error == null)
          Text(
            widget.appIntegrated
                ? 'You have no screening applications.'
                : 'You have no local screening applications.',
          ),
        if (_api.connected)
          FilledButton.tonalIcon(
            onPressed: _busy ? null : _load,
            icon: const Icon(Icons.refresh),
            label: const Text('Refresh status'),
          ),
      ],
    );
  }
}
