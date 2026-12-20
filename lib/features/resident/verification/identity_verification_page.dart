import 'dart:typed_data';
import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:image_picker/image_picker.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'kaisa_camera_capture.dart';
import 'integrated_identity_api.dart';
import 'local_identity_api.dart';
import 'local_identity_pages.dart';
import 'resident_verification_request.dart';
import 'verification_selfie_section.dart';

class IdentityVerificationPage extends StatelessWidget {
  const IdentityVerificationPage({super.key});

  @override
  Widget build(BuildContext context) => localIdentityLabEnabled
      ? const LocalResidentScreeningPage()
      : integratedIdentityEnabled
      ? const LocalResidentScreeningPage(appIntegrated: true)
      : const _ManualIdentityVerificationPage();
}

class _ManualIdentityVerificationPage extends StatefulWidget {
  const _ManualIdentityVerificationPage();

  @override
  State<_ManualIdentityVerificationPage> createState() =>
      _IdentityVerificationPageState();
}

class _IdentityVerificationPageState
    extends State<_ManualIdentityVerificationPage> {
  final db = Supabase.instance.client;
  final extractedName = TextEditingController();
  final extractedAddress = TextEditingController();
  final form = GlobalKey<FormState>();
  String idType = 'Philippine National ID';
  Uint8List? image;
  String mime = 'image/jpeg';
  bool confirmed = false, busy = false, ocrAvailable = true;
  String? status;
  @override
  void initState() {
    super.initState();
    _status();
  }

  @override
  void dispose() {
    extractedName.dispose();
    extractedAddress.dispose();
    super.dispose();
  }

  Future<void> _status() async {
    try {
      final request = await ResidentVerificationRequest.latest(db);
      if (mounted) {
        setState(() => status = request?.decision.name);
      }
    } catch (_) {
      /* Display application without blocking on status error. */
    }
  }

  Future<void> _pick(ImageSource source) async {
    try {
      final f = await ImagePicker().pickImage(
        source: source,
        maxWidth: 2048,
        imageQuality: 88,
      );
      if (f == null) return;
      final bytes = await f.readAsBytes();
      final contentType = f.mimeType ?? 'image/jpeg';
      if (!['image/jpeg', 'image/png', 'image/webp'].contains(contentType)) {
        throw Exception('Use a JPG, PNG, or WEBP image.');
      }
      if (bytes.lengthInBytes > 5 * 1024 * 1024) {
        throw Exception('ID photo must be under 5 MB.');
      }
      if (mounted) {
        setState(() {
          image = bytes;
          mime = contentType;
        });
      }
    } catch (e) {
      _notice('$e');
    }
  }

  void _notice(String s) {
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(s)));
    }
  }

  Future<void> _camera() async {
    try {
      final bytes = await Navigator.of(context).push<Uint8List>(
        MaterialPageRoute(builder: (_) => const KaisaCameraCapture()),
      );
      if (bytes == null) return;
      if (bytes.lengthInBytes > 5 * 1024 * 1024) {
        throw Exception('Image exceeds 5 MB; use a smaller image.');
      }
      if (mounted) {
        setState(() {
          image = bytes;
          mime = 'image/jpeg';
        });
      }
    } catch (e) {
      _notice('$e');
    }
  }

  Future<void> _submit() async {
    if (image == null || !confirmed || busy || !_validate()) {
      _notice(
        'Add a clear ID photo, review its details, and confirm your consent.',
      );
      return;
    }
    setState(() => busy = true);
    try {
      final uid = db.auth.currentUser!.id;
      final ext = mime == 'image/png'
          ? 'png'
          : mime == 'image/webp'
          ? 'webp'
          : 'jpg';
      final path = '$uid/${DateTime.now().microsecondsSinceEpoch}.$ext';
      await db.storage
          .from('kaisa-identity')
          .uploadBinary(
            path,
            image!,
            fileOptions: FileOptions(contentType: mime, upsert: false),
          );
      final result = await db
          .from('kaisa_identity_requests')
          .insert({
            'user_id': uid,
            'id_type': idType,
            'id_path': path,
            'extracted_name': extractedName.text.trim(),
            'extracted_address': extractedAddress.text.trim(),
          })
          .select('id')
          .single();
      // OCR: Edge Function is OPTIONAL until a private server-side Vision secret is configured.
      // Failed OCR must not silently cancel a successfully saved verification request.
      try {
        await db.functions.invoke(
          'kaisa-id-ocr',
          body: {'request_id': result['id']},
        );
      } catch (_) {
        ocrAvailable = false;
      }
      if (!mounted) return;
      _notice('ID submitted. A KAISA Super Admin will review your request.');
      context.go('/resident/verification-status');
    } on PostgrestException catch (e) {
      _notice(
        e.code == '23505'
            ? 'You already have a pending verification request.'
            : e.message,
      );
    } catch (e) {
      _notice('Unable to submit verification: $e');
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  bool _validate() => form.currentState?.validate() ?? false;
  @override
  Widget build(BuildContext context) => Scaffold(
    backgroundColor: Theme.of(context).scaffoldBackgroundColor,
    appBar: AppBar(
      backgroundColor: Colors.transparent,
      title: Text(
        'Identity verification',
        style: TextStyle(
          fontFamily: 'Outfit',
          color: Theme.of(context).colorScheme.primary,
          fontWeight: FontWeight.w700,
        ),
      ),
    ),
    body: SafeArea(
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 760),
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(20),
            child: Form(
              key: form,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Become a Tier 2 Resident',
                    style: TextStyle(
                      fontFamily: 'Outfit',
                      color: Theme.of(context).colorScheme.primary,
                      fontSize: 27,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  const SizedBox(height: 8),
                  Text(
                    'Submit a clear government-issued ID. Only an authorized KAISA Super Admin can approve Tier 2 access.',
                    style: TextStyle(
                      color: Theme.of(context).colorScheme.onSurfaceVariant,
                      height: 1.5,
                    ),
                  ),
                  const SizedBox(height: 16),
                  Container(
                    padding: const EdgeInsets.all(16),
                    decoration: BoxDecoration(
                      color: Theme.of(context).colorScheme.primaryContainer,
                      borderRadius: BorderRadius.circular(16),
                    ),
                    child: Row(
                      children: [
                        Icon(
                          Icons.privacy_tip_outlined,
                          color: Theme.of(context).colorScheme.primary,
                        ),
                        SizedBox(width: 12),
                        Expanded(
                          child: Text(
                            'Your ID is stored privately. It will never appear in the community feed.',
                            style: TextStyle(
                              color: Theme.of(
                                context,
                              ).colorScheme.onPrimaryContainer,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                  if (status == 'pending') ...[
                    const SizedBox(height: 12),
                    Card(
                      child: ListTile(
                        leading: Icon(
                          Icons.hourglass_top,
                          color: Theme.of(context).colorScheme.primary,
                        ),
                        title: Text('Verification pending'),
                        subtitle: Text(
                          'Your latest request is awaiting Super Admin review.',
                        ),
                      ),
                    ),
                  ],
                  if (status == 'approved') ...[
                    const SizedBox(height: 12),
                    Card(
                      child: ListTile(
                        leading: Icon(
                          Icons.verified,
                          color: Theme.of(context).colorScheme.primary,
                        ),
                        title: Text('Tier 2 approved'),
                        subtitle: Text(
                          'Your community publishing access is active.',
                        ),
                      ),
                    ),
                  ],
                  if (status != 'pending' && status != 'approved') ...[
                    const SizedBox(height: 16),
                    const VerificationSelfieSection(
                      description:
                          'Selfie screening is unavailable in this build. You can submit your ID below for manual review.',
                      showPrompted: false,
                    ),
                  ],
                  const SizedBox(height: 20),
                  DropdownButtonFormField<String>(
                    initialValue: idType,
                    decoration: const InputDecoration(
                      labelText: 'Type of valid ID',
                      border: OutlineInputBorder(),
                    ),
                    items:
                        const [
                              'Philippine National ID',
                              'Driver’s License',
                              'Passport',
                              'UMID',
                              'Postal ID',
                              'Voter’s ID',
                              'Other Government-Issued ID',
                            ]
                            .map(
                              (v) => DropdownMenuItem(value: v, child: Text(v)),
                            )
                            .toList(),
                    onChanged: (v) => setState(() => idType = v ?? idType),
                  ),
                  const SizedBox(height: 16),
                  if (image == null)
                    Container(
                      width: double.infinity,
                      height: 160,
                      decoration: BoxDecoration(
                        border: Border.all(
                          color: Theme.of(context).colorScheme.outlineVariant,
                          width: 2,
                        ),
                        borderRadius: BorderRadius.circular(16),
                      ),
                      child: Column(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          Icon(
                            Icons.badge_outlined,
                            size: 46,
                            color: Theme.of(context).colorScheme.primary,
                          ),
                          SizedBox(height: 8),
                          Text(
                            'No ID photo selected',
                            style: TextStyle(
                              color: Theme.of(
                                context,
                              ).colorScheme.onSurfaceVariant,
                            ),
                          ),
                        ],
                      ),
                    )
                  else
                    ClipRRect(
                      borderRadius: BorderRadius.circular(14),
                      child: Image.memory(
                        image!,
                        height: 230,
                        width: double.infinity,
                        fit: BoxFit.contain,
                      ),
                    ),
                  const SizedBox(height: 12),
                  Wrap(
                    spacing: 10,
                    runSpacing: 8,
                    children: [
                      OutlinedButton.icon(
                        onPressed: busy
                            ? null
                            : () => _pick(ImageSource.gallery),
                        icon: const Icon(Icons.upload_file),
                        label: const Text('Upload ID image'),
                      ),
                      OutlinedButton.icon(
                        onPressed: busy ? null : _camera,
                        icon: const Icon(Icons.camera_alt_outlined),
                        label: const Text('Use camera'),
                      ),
                    ],
                  ),
                  const SizedBox(height: 6),
                  Text(
                    'Live capture works with phone cameras and permitted webcams on HTTPS or localhost. Upload is the fallback.',
                    style: TextStyle(
                      color: Theme.of(context).colorScheme.onSurfaceVariant,
                      fontSize: 12,
                    ),
                  ),
                  const SizedBox(height: 18),
                  TextFormField(
                    controller: extractedName,
                    decoration: const InputDecoration(
                      labelText: 'Name as shown on ID',
                      border: OutlineInputBorder(),
                    ),
                    validator: (v) => v == null || v.trim().isEmpty
                        ? 'Please enter the ID name'
                        : null,
                  ),
                  const SizedBox(height: 12),
                  TextFormField(
                    controller: extractedAddress,
                    maxLines: 2,
                    decoration: const InputDecoration(
                      labelText: 'Address shown on ID (if available)',
                      border: OutlineInputBorder(),
                    ),
                    validator: (_) => null,
                  ),
                  const SizedBox(height: 8),
                  Text(
                    'Review these details carefully. Automatic text extraction is an optional aid, not proof that an ID is valid.',
                    style: TextStyle(
                      fontSize: 12,
                      color: Theme.of(context).colorScheme.onSurfaceVariant,
                    ),
                  ),
                  const SizedBox(height: 14),
                  CheckboxListTile(
                    contentPadding: EdgeInsets.zero,
                    activeColor: Theme.of(context).colorScheme.primary,
                    title: const Text(
                      'I consent to KAISA processing this ID for identity verification and understand it will be reviewed by authorized LGU personnel.',
                    ),
                    value: confirmed,
                    onChanged: busy
                        ? null
                        : (v) => setState(() => confirmed = v ?? false),
                  ),
                  const SizedBox(height: 10),
                  SizedBox(
                    width: double.infinity,
                    child: FilledButton.icon(
                      style: FilledButton.styleFrom(
                        backgroundColor: Theme.of(context).colorScheme.primary,
                        foregroundColor: Theme.of(
                          context,
                        ).colorScheme.onPrimary,
                        padding: const EdgeInsets.all(17),
                      ),
                      onPressed:
                          busy || status == 'pending' || status == 'approved'
                          ? null
                          : _submit,
                      icon: const Icon(Icons.verified_user_outlined),
                      label: Text(
                        busy
                            ? 'Submitting securely...'
                            : 'Submit for LGU review',
                      ),
                    ),
                  ),
                  const SizedBox(height: 28),
                ],
              ),
            ),
          ),
        ),
      ),
    ),
  );
}
