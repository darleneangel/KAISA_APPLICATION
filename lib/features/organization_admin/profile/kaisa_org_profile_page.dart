import 'dart:async';
import 'dart:math';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:go_router/go_router.dart';
import 'package:image/image.dart' as img;
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../resident/organizations/kaisa_organizations_repository.dart';
import '../../resident/widgets/kaisa_resident_design.dart';

// Runs in an isolate on native Flutter; web compute runs on the main thread.
Map<String, dynamic> _optimizeBranding(Map<String, dynamic> args) {
  final bytes = args['bytes'] as Uint8List;
  final decoder = img.findDecoderForData(bytes);
  final info = decoder?.startDecode(bytes);
  if (decoder == null || info == null) {
    throw const FormatException(
      'Unsupported or damaged image. Export HEIC or SVG as JPG or PNG first.',
    );
  }
  if (info.width * info.height > 40000000) {
    throw const FormatException(
      'Image exceeds 40 megapixels. Choose a smaller image.',
    );
  }
  final decoded = decoder.decodeFrame(0);
  if (decoded == null) throw const FormatException('Could not decode image.');
  var picture = img.bakeOrientation(decoded);
  final ratio = args['ratio'] as double?;
  if (ratio != null) {
    final w = min(
      picture.width,
      (picture.height * ratio).round(),
    ).clamp(1, picture.width).toInt();
    final h = min(
      picture.height,
      (picture.width / ratio).round(),
    ).clamp(1, picture.height).toInt();
    final x = ((picture.width - w) * (args['x'] as double? ?? .5)).round();
    final y = ((picture.height - h) * (args['y'] as double? ?? .5)).round();
    picture = img.copyCrop(picture, x: x, y: y, width: w, height: h);
  }
  final maxSide = args['kind'] == 'logo' ? 1024 : 1920;
  img.Image resize(img.Image im, int limit) {
    if (max(im.width, im.height) <= limit) return im;
    return im.width >= im.height
        ? img.copyResize(im, width: limit)
        : img.copyResize(im, height: limit);
  }

  picture = resize(picture, maxSide);
  // Fresh pixel-only image avoids carrying source EXIF metadata into public uploads.
  final clean = img.Image(
    width: picture.width,
    height: picture.height,
    numChannels: picture.hasAlpha ? 4 : 3,
  );
  img.compositeImage(clean, picture, blend: img.BlendMode.direct);
  picture = clean;
  final alpha = picture.hasAlpha;
  const limit = 2 * 1024 * 1024;
  for (var attempt = 0; attempt < 9; attempt++) {
    if (alpha) {
      final out = img.encodePng(picture, level: 6);
      if (out.length <= limit) {
        return {'bytes': out, 'ext': 'png', 'mime': 'image/png'};
      }
    } else {
      for (final quality in [88, 75, 60, 45]) {
        final out = img.encodeJpg(picture, quality: quality);
        if (out.length <= limit) {
          return {'bytes': out, 'ext': 'jpg', 'mime': 'image/jpeg'};
        }
      }
    }
    picture = resize(
      picture,
      max(1, (max(picture.width, picture.height) * .75).floor()),
    );
  }
  throw const FormatException(
    'Unable to optimize this image. Try a smaller source.',
  );
}

typedef _Profile = Map<String, dynamic>;

class OrganizationProfileData {
  const OrganizationProfileData();

  SupabaseClient get _db => Supabase.instance.client;

  Future<Map<String, dynamic>> load(String id) => _db.rpc<Map<String, dynamic>>(
    'kaisa_org_admin_profile_get',
    params: {'p_organization_id': id},
  );

  Future<Map<String, dynamic>> save(String id, Map<String, dynamic> values) =>
      _db.rpc<Map<String, dynamic>>(
        'kaisa_org_admin_profile_update_v2',
        params: {'p_organization_id': id, ...values},
      );

  Future<void> upload(String path, Uint8List bytes, String mime) async {
    await _db.storage
        .from('kaisa-org-branding')
        .uploadBinary(
          path,
          bytes,
          fileOptions: FileOptions(contentType: mime, upsert: false),
        );
  }

  Future<Map<String, dynamic>> changeImage(
    String id,
    String kind, {
    required bool remove,
    String? path,
    String? reference,
  }) => _db.rpc<Map<String, dynamic>>(
    'kaisa_org_change_branding',
    params: {
      'p_organization_id': id,
      'p_kind': kind,
      'p_action': remove ? 'remove' : 'add',
      'p_path': path,
      'p_reference': reference,
    },
  );

  Future<({int? members, int? events, double? rating, int? ratings})> stats(
    String id,
  ) async {
    final repository = KaisaOrganizationsRepository.instance;
    final (organization, events, feedback) = await (
      _optional(() => repository.getOrganization(id)),
      _optional(() async {
        final rows = await _db.rpc<List<dynamic>>(
          'kaisa_admin_event_schedule',
          params: {'p_organization_id': id},
        );
        final now = DateTime.now();
        return {
          for (final row in rows)
            if (row['status'] == 'completed' ||
                (row['status'] == 'published' &&
                    (DateTime.tryParse('${row['starts_at']}')?.isBefore(now) ??
                        false)))
              row['event_id'],
        }.length;
      }),
      _optional(() => repository.feedback(id)),
    ).wait;
    return (
      members: organization?.memberCount,
      events: events,
      rating: (feedback?['rating'] as num?)?.toDouble(),
      ratings: (feedback?['count'] as num?)?.toInt(),
    );
  }

  Future<T?> _optional<T>(Future<T?> Function() read) async {
    try {
      return await read();
    } catch (_) {
      return null;
    }
  }
}

class KaisaOrgProfilePage extends StatefulWidget {
  const KaisaOrgProfilePage({
    super.key,
    this.data = const OrganizationProfileData(),
  });
  final OrganizationProfileData data;

  @override
  State<KaisaOrgProfilePage> createState() => _KaisaOrgProfilePageState();
}

class _KaisaOrgProfilePageState extends State<KaisaOrgProfilePage> {
  final _form = GlobalKey<FormState>();
  final fields = {
    for (final key in [
      'description',
      'mission',
      'vision',
      'location',
      'contact_email',
      'website',
      'office_hours',
    ])
      key: TextEditingController(),
  };
  final goals = <int>{};
  static const goalNames = [
    'No Poverty',
    'Zero Hunger',
    'Good Health and Well-being',
    'Quality Education',
    'Gender Equality',
    'Clean Water and Sanitation',
    'Affordable and Clean Energy',
    'Decent Work and Economic Growth',
    'Industry, Innovation and Infrastructure',
    'Reduced Inequalities',
    'Sustainable Cities and Communities',
    'Responsible Consumption and Production',
    'Climate Action',
    'Life Below Water',
    'Life on Land',
    'Peace, Justice and Strong Institutions',
    'Partnerships for the Goals',
  ];
  String? id, error;
  _Profile? record;
  bool loading = false, saving = false, brandingBusy = false;
  ({int? members, int? events, double? rating, int? ratings})? _stats;
  int generation = 0;
  String brandingStage = '';

  bool get _locked => loading || saving || brandingBusy;
  String value(String key) => fields[key]!.text.trim();
  Set<int> _savedGoals() => (record?['sdg_goals'] as List? ?? [])
      .whereType<num>()
      .map((number) => number.toInt())
      .where((n) => n >= 1 && n <= 17)
      .toSet();
  bool get _dirty =>
      record != null &&
      (fields.keys.any((key) => value(key) != '${record![key] ?? ''}'.trim()) ||
          !setEquals(goals, _savedGoals()));

  void stage(String value) {
    if (mounted) setState(() => brandingStage = value);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final next = GoRouterState.of(
      context,
    ).uri.queryParameters['organizationId'];
    if (next == id) return;
    id = next;
    record = null;
    _stats = null;
    error = null;
    saving = false;
    brandingBusy = false;
    brandingStage = '';
    generation++;
    loading = next != null && next.isNotEmpty;
    if (loading) {
      Future.microtask(() {
        if (mounted && id == next) load();
      });
    }
  }

  @override
  void dispose() {
    for (final controller in fields.values) {
      controller.dispose();
    }
    super.dispose();
  }

  void fill(_Profile profile) {
    record = profile;
    for (final key in fields.keys) {
      fields[key]!.text = '${profile[key] ?? ''}';
    }
    goals
      ..clear()
      ..addAll(_savedGoals());
  }

  Future<void> load() async {
    final selected = id;
    if (selected == null || selected.isEmpty || saving || brandingBusy) return;
    final token = ++generation;
    setState(() {
      loading = true;
      error = null;
      record = null;
      _stats = null;
    });
    try {
      final result = await widget.data.load(selected);
      if (!mounted || token != generation) return;
      setState(() => fill(result));
      unawaited(_loadStats(selected, token));
    } catch (failure) {
      if (mounted && token == generation) {
        setState(
          () => error = _profileError(
            failure,
            'Unable to load the organization profile.',
          ),
        );
      }
    } finally {
      if (mounted && token == generation) setState(() => loading = false);
    }
  }

  Future<void> _loadStats(String selected, int token) async {
    try {
      final result = await widget.data.stats(selected);
      if (mounted && token == generation) setState(() => _stats = result);
    } catch (_) {
      // Profile editing stays available if supplemental metrics fail.
    }
  }

  String _profileError(Object failure, String fallback) => switch (failure) {
    FormatException(:final message) => message,
    PostgrestException(code: '42501') =>
      'You need profile editing access for this organization.',
    PostgrestException(message: 'KAISA_BRANDING_CHANGED_REFRESH') =>
      'This image was changed in another session. Reopen the profile and try again.',
    PostgrestException(message: 'KAISA_GALLERY_LIMIT') =>
      'The photo gallery already has six images.',
    PostgrestException(message: 'KAISA_INVALID_WEBSITE') =>
      'Enter a valid HTTPS website.',
    PostgrestException(message: 'KAISA_INVALID_CONTACT_EMAIL') =>
      'Enter a valid public contact email.',
    PostgrestException(message: 'KAISA_PROFILE_VALUE_TOO_LONG') =>
      'One or more fields exceed the allowed length.',
    _ => fallback,
  };

  void _notice(String message) {
    if (mounted) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text(message)));
    }
  }

  Future<void> save() async {
    final selected = id;
    if (selected == null || !_dirty || _locked) return;
    if (!(_form.currentState?.validate() ?? false)) {
      _notice('Review the highlighted profile fields before saving.');
      return;
    }
    final token = generation;
    setState(() {
      saving = true;
      error = null;
    });
    try {
      final result = await widget.data.save(selected, {
        for (final key in fields.keys) 'p_$key': value(key),
        'p_sdg_goals': goals.toList()..sort(),
      });
      if (!mounted || token != generation) return;
      setState(() => fill(result));
      _notice('Public organization profile saved.');
    } catch (failure) {
      if (mounted && token == generation) {
        setState(
          () => error = _profileError(
            failure,
            'Unable to save the public profile. Please try again.',
          ),
        );
      }
    } finally {
      if (mounted && token == generation) setState(() => saving = false);
    }
  }

  List<String> get gallery =>
      (record?['gallery_images'] as List? ?? []).whereType<String>().toList();
  Future<void> changeImage(
    String kind, {
    String? reference,
    bool remove = false,
  }) async {
    final selected = id;
    if (selected == null || record == null || _locked) return;
    final token = generation;
    setState(() {
      brandingBusy = true;
      error = null;
    });
    try {
      String? path;
      if (remove) {
        final yes = await showDialog<bool>(
          context: context,
          builder: (ctx) => AlertDialog(
            title: const Text('Remove public image?'),
            content: const Text(
              'This removes the image from the profile, not from Storage. Existing public links may still work.',
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(ctx, false),
                child: const Text('Cancel'),
              ),
              FilledButton(
                onPressed: () => Navigator.pop(ctx, true),
                child: const Text('Remove'),
              ),
            ],
          ),
        );
        if (yes != true || !mounted || token != generation) return;
      } else {
        stage('Choose an image…');
        final file = await FilePicker.pickFile(
          type: FileType.custom,
          allowedExtensions: [
            'jpg',
            'jpeg',
            'png',
            'webp',
            'gif',
            'bmp',
            'tif',
            'tiff',
          ],
        );
        if (file == null || !mounted || token != generation) return;
        const maxSource = 25 * 1024 * 1024;
        final size = await file.length();
        if (!mounted || token != generation) return;
        if (size != null && size > maxSource) {
          throw const FormatException(
            'Original image must be 25 MB or smaller.',
          );
        }
        final original = await file.readAsBytes();
        if (!mounted || token != generation) return;
        if (original.isEmpty || original.length > maxSource) {
          throw const FormatException('Choose a non-empty image up to 25 MB.');
        }
        stage('Optimizing image…');
        final optimized = await compute(_optimizeBranding, <String, dynamic>{
          'bytes': original,
          'kind': kind,
        });
        if (!mounted || token != generation) return;
        final selection = await previewImage(
          optimized['bytes'] as Uint8List,
          kind,
        );
        if (selection == null || !mounted || token != generation) return;
        var output = optimized;
        if (selection['ratio'] != null) {
          stage('Applying crop…');
          output = await compute(_optimizeBranding, <String, dynamic>{
            'bytes': original,
            'kind': kind,
            ...selection,
          });
        }
        if (!mounted || token != generation) return;
        final bytes = output['bytes'] as Uint8List;
        final extension = output['ext'] as String;
        final mime = output['mime'] as String;
        stage('Uploading image…');
        final random = Random.secure();
        final unique = List.generate(
          16,
          (_) => random.nextInt(256).toRadixString(16).padLeft(2, '0'),
        ).join();
        path = '$selected/$kind/$unique.$extension';
        await widget.data.upload(path, bytes, mime);
        if (!mounted || token != generation) return;
      }
      stage('Saving public profile image…');
      final updated = await widget.data.changeImage(
        selected,
        kind,
        remove: remove,
        path: path,
        reference: reference,
      );
      if (!mounted || token != generation) return;
      // Do not overwrite unsaved text or SDG changes.
      setState(() {
        for (final key in ['logo_image', 'cover_image', 'gallery_images']) {
          record![key] = updated[key];
        }
      });
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            remove ? 'Image removed from profile.' : 'Public image saved.',
          ),
        ),
      );
    } catch (e) {
      if (mounted && token == generation) {
        final message = _profileError(
          e,
          'Unable to update the image. Please try again.',
        );
        setState(() => error = message);
        _notice(message);
      }
    } finally {
      if (mounted && token == generation) {
        setState(() {
          brandingBusy = false;
          brandingStage = '';
        });
      }
    }
  }

  Future<Map<String, dynamic>?> previewImage(
    Uint8List bytes,
    String kind,
  ) async {
    bool crop = false;
    double x = .5, y = .5;
    final ratio = kind == 'logo'
        ? 1.0
        : kind == 'cover'
        ? 3.0
        : 4 / 3;
    return showDialog<Map<String, dynamic>>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, update) => AlertDialog(
          title: const Text('Preview image'),
          content: SizedBox(
            width: 480,
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Center(
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(
                        maxHeight: 240,
                        maxWidth: 420,
                      ),
                      child: crop
                          ? AspectRatio(
                              aspectRatio: ratio,
                              child: ClipRect(
                                child: Image.memory(
                                  bytes,
                                  fit: BoxFit.cover,
                                  alignment: Alignment(x * 2 - 1, y * 2 - 1),
                                ),
                              ),
                            )
                          : Image.memory(bytes, fit: BoxFit.contain),
                    ),
                  ),
                  SwitchListTile(
                    title: Text(
                      kind == 'logo'
                          ? 'Square crop'
                          : kind == 'cover'
                          ? 'Wide crop (3:1)'
                          : 'Landscape crop (4:3)',
                    ),
                    value: crop,
                    onChanged: (v) => update(() => crop = v),
                  ),
                  if (crop) ...[
                    const Text('Horizontal position'),
                    Slider(value: x, onChanged: (v) => update(() => x = v)),
                    const Text('Vertical position'),
                    Slider(value: y, onChanged: (v) => update(() => y = v)),
                  ],
                  Text(
                    'Optimized preview: ${(bytes.length / 1024).round()} KB. Saving makes the image public.',
                  ),
                ],
              ),
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: const Text('Cancel'),
            ),
            FilledButton.icon(
              onPressed: () => Navigator.pop(ctx, {
                'ratio': crop ? ratio : null,
                'x': x,
                'y': y,
              }),
              icon: const Icon(Icons.cloud_upload_outlined),
              label: const Text('Upload image'),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _discard() async {
    final token = generation;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Discard unsaved profile edits?'),
        content: const Text(
          'The form will return to the last saved public profile.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Keep editing'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Discard edits'),
          ),
        ],
      ),
    );
    if (confirmed != true ||
        !mounted ||
        token != generation ||
        record == null) {
      return;
    }
    _form.currentState?.reset();
    setState(() {
      fill(record!);
      error = null;
    });
  }

  Future<void> _copyId() async {
    final current = id;
    if (current == null) return;
    try {
      await Clipboard.setData(ClipboardData(text: current));
      _notice('Organization ID copied.');
    } catch (_) {
      _notice('Unable to copy the organization ID.');
    }
  }

  void _showPreview() {
    showDialog<void>(
      context: context,
      builder: (ctx) => Theme(
        data: KaisaTypography.homeTheme(ctx),
        child: Dialog(
          insetPadding: const EdgeInsets.symmetric(
            horizontal: 16,
            vertical: 18,
          ),
          clipBehavior: Clip.antiAlias,
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 650),
            child: SingleChildScrollView(
              padding: const EdgeInsets.all(18),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                mainAxisSize: MainAxisSize.min,
                children: [
                  _publicPreview(full: true),
                  const SizedBox(height: 12),
                  Align(
                    alignment: Alignment.centerRight,
                    child: FilledButton(
                      onPressed: () => Navigator.pop(ctx),
                      child: const Text('Close'),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  String? _validate(String key, String text, int limit) {
    if (text.length > limit) return 'Use $limit characters or fewer.';
    if (text.isEmpty) return null;
    if (key == 'contact_email' &&
        !RegExp(r'^[^\s@]+@[^\s@]+\.[^\s@]+$').hasMatch(text)) {
      return 'Enter a valid public contact email.';
    }
    if (key == 'website') {
      final uri = Uri.tryParse(text);
      if (uri == null ||
          uri.scheme != 'https' ||
          uri.host.isEmpty ||
          uri.userInfo.isNotEmpty ||
          RegExp(r'\s').hasMatch(text)) {
        return 'Enter a valid HTTPS website.';
      }
    }
    return null;
  }

  Widget _field(
    String key,
    String label,
    int limit, {
    int lines = 1,
    IconData? icon,
  }) {
    final colors = Theme.of(context).colorScheme;
    return TextFormField(
      controller: fields[key],
      readOnly: saving,
      maxLines: lines,
      maxLength: limit,
      keyboardType: switch (key) {
        'contact_email' => TextInputType.emailAddress,
        'website' => TextInputType.url,
        _ => lines > 1 ? TextInputType.multiline : TextInputType.text,
      },
      onChanged: (_) => setState(() {}),
      validator: (text) => _validate(key, (text ?? '').trim(), limit),
      decoration: InputDecoration(
        labelText: label,
        alignLabelWithHint: lines > 1,
        prefixIcon: icon == null ? null : Icon(icon, size: 19),
        filled: true,
        fillColor: colors.surfaceContainerLow,
        border: OutlineInputBorder(borderRadius: BorderRadius.circular(8)),
      ),
    );
  }

  Widget _image(String? source, IconData icon, {BoxFit fit = BoxFit.cover}) {
    return Builder(
      builder: (context) {
        final colors = Theme.of(context).colorScheme;
        Widget fallback() => ColoredBox(
          color: colors.primaryContainer,
          child: Center(
            child: Icon(icon, color: colors.onPrimaryContainer, size: 30),
          ),
        );
        if (source == null || source.isEmpty) return fallback();
        if (RegExp(
          r'^assets/images/cavite/[a-zA-Z0-9_\-.]+$',
        ).hasMatch(source)) {
          return Image.asset(
            source,
            fit: fit,
            errorBuilder: (_, _, _) => fallback(),
          );
        }
        final uri = Uri.tryParse(source);
        if (uri?.scheme != 'https' || uri!.host.isEmpty) return fallback();
        return Image.network(
          source,
          fit: fit,
          errorBuilder: (_, _, _) => fallback(),
        );
      },
    );
  }

  String _identity(String key, {String fallback = 'Not recorded'}) {
    final text = record?[key]?.toString().trim() ?? '';
    return text.isEmpty ? fallback : text;
  }

  @override
  Widget build(BuildContext context) => Theme(
    data: KaisaTypography.homeTheme(context),
    child: Builder(
      builder: (context) {
        final theme = Theme.of(context);
        return Material(
          color: theme.colorScheme.surfaceContainerLow,
          child: LayoutBuilder(
            builder: (context, bounds) {
              final compact = bounds.maxWidth < 670;
              return ListView(
                padding: EdgeInsets.fromLTRB(
                  compact ? 14 : 28,
                  24,
                  compact ? 14 : 28,
                  32,
                ),
                children: [
                  Center(
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 1280),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          _header(context, compact),
                          const SizedBox(height: 20),
                          if (loading) const LinearProgressIndicator(),
                          if (error != null) ...[
                            _ProfilePanel(
                              child: Semantics(
                                liveRegion: true,
                                child: Text(
                                  error!,
                                  style: TextStyle(
                                    color: theme.colorScheme.error,
                                  ),
                                ),
                              ),
                            ),
                            const SizedBox(height: 14),
                          ],
                          if (record == null && !loading)
                            _ProfilePanel(
                              child: Column(
                                children: [
                                  Text(
                                    id == null || id!.isEmpty
                                        ? 'Choose an organization to manage its profile.'
                                        : 'The organization profile could not be loaded.',
                                  ),
                                  if (id?.isNotEmpty == true)
                                    TextButton(
                                      onPressed: load,
                                      child: const Text('Retry'),
                                    ),
                                ],
                              ),
                            ),
                          if (record != null) ...[
                            _identityCard(context),
                            const SizedBox(height: 18),
                            _editor(context),
                          ],
                        ],
                      ),
                    ),
                  ),
                ],
              );
            },
          ),
        );
      },
    ),
  );

  Widget _header(BuildContext context, bool compact) {
    final theme = Theme.of(context);
    return Wrap(
      alignment: WrapAlignment.spaceBetween,
      crossAxisAlignment: WrapCrossAlignment.end,
      spacing: 14,
      runSpacing: 10,
      children: [
        Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'KAISA / ORGANIZATION ADMINISTRATION',
              style: theme.textTheme.labelSmall?.copyWith(
                color: theme.colorScheme.primary,
                letterSpacing: 1,
              ),
            ),
            const SizedBox(height: 5),
            Text(
              'Organization Profile',
              style: compact
                  ? theme.textTheme.headlineMedium
                  : theme.textTheme.headlineLarge,
            ),
            const SizedBox(height: 4),
            const Text(
              'Manage the profile residents see in the organization directory.',
            ),
          ],
        ),
        if (record != null)
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              if (_dirty)
                TextButton(
                  onPressed: _locked ? null : _discard,
                  child: const Text('Discard edits'),
                ),
              OutlinedButton.icon(
                onPressed: _showPreview,
                icon: const Icon(Icons.visibility_outlined, size: 18),
                label: const Text('View Public Preview'),
              ),
              FilledButton.icon(
                onPressed: _dirty && !_locked ? save : null,
                icon: const Icon(Icons.save_outlined, size: 18),
                label: Text(saving ? 'Saving…' : 'Save Profile'),
              ),
            ],
          ),
      ],
    );
  }

  Widget _identityCard(BuildContext context) {
    final theme = Theme.of(context);
    final stats = _stats;
    return _ProfilePanel(
      child: Wrap(
        alignment: WrapAlignment.spaceBetween,
        crossAxisAlignment: WrapCrossAlignment.center,
        spacing: 18,
        runSpacing: 14,
        children: [
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              ClipRRect(
                borderRadius: BorderRadius.circular(10),
                child: SizedBox(
                  width: 66,
                  height: 66,
                  child: _image(
                    record?['logo_image'] as String?,
                    Icons.apartment_outlined,
                    fit: BoxFit.contain,
                  ),
                ),
              ),
              const SizedBox(width: 13),
              Flexible(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Wrap(
                      crossAxisAlignment: WrapCrossAlignment.center,
                      spacing: 8,
                      runSpacing: 4,
                      children: [
                        Text(
                          _identity('name'),
                          style: theme.textTheme.headlineMedium,
                        ),
                        const _ProfileBadge('Official Record'),
                      ],
                    ),
                    Text(
                      '${_identity('category')} · Cavite City LGU Directory',
                      style: theme.textTheme.bodySmall,
                    ),
                  ],
                ),
              ),
            ],
          ),
          _ProfilePanel(
            tinted: true,
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
            child: Wrap(
              spacing: 14,
              runSpacing: 6,
              children: [
                _stat(
                  Icons.groups_outlined,
                  stats?.members?.toString() ?? '—',
                  'Approved Members',
                ),
                _stat(
                  Icons.event_available_outlined,
                  stats?.events?.toString() ?? '—',
                  'Events Hosted',
                ),
                _stat(
                  Icons.star_outline,
                  stats?.rating?.toStringAsFixed(1) ??
                      (stats?.ratings == 0 ? 'Unrated' : '—'),
                  'Avg Rating',
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _stat(IconData icon, String number, String label) => Builder(
    builder: (context) {
      final theme = Theme.of(context);
      return Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 17, color: theme.colorScheme.primary),
          const SizedBox(width: 5),
          Text(
            number,
            style: KaisaTypography.metric(theme.textTheme.labelLarge!),
          ),
          const SizedBox(width: 5),
          Text(label, style: theme.textTheme.bodySmall),
        ],
      );
    },
  );

  Widget _editor(BuildContext context) => LayoutBuilder(
    builder: (context, box) {
      final form = Form(
        key: _form,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _section('General Information', Icons.description_outlined, [
              _field('description', 'About the Organization', 2000, lines: 3),
              const SizedBox(height: 8),
              _field('mission', 'Public Mission', 2000, lines: 3),
              const SizedBox(height: 8),
              _field('vision', 'Vision', 2000, lines: 3),
            ], note: 'Visible in Public Directory'),
            const SizedBox(height: 16),
            _section('Contact & Office Details', Icons.contact_mail_outlined, [
              const Text('Use the organization’s public contact channels.'),
              const SizedBox(height: 12),
              _columns([
                _field(
                  'contact_email',
                  'Public Contact Email',
                  254,
                  icon: Icons.mail_outline,
                ),
                _field(
                  'location',
                  'Public Office Location',
                  250,
                  icon: Icons.place_outlined,
                ),
                _field(
                  'office_hours',
                  'Office Hours',
                  300,
                  icon: Icons.schedule,
                ),
                _field('website', 'Website (HTTPS)', 2048, icon: Icons.link),
              ]),
            ]),
            const SizedBox(height: 16),
            _branding(),
            const SizedBox(height: 16),
            _section('SDG Alignment', Icons.eco_outlined, [
              Text('${goals.length} of 17 goals selected'),
              const SizedBox(height: 8),
              _columns(
                [
                  for (final (index, name) in goalNames.indexed)
                    FilterChip(
                      label: Text('${index + 1}. $name'),
                      selected: goals.contains(index + 1),
                      onSelected: _locked
                          ? null
                          : (checked) => setState(() {
                              if (checked) {
                                goals.add(index + 1);
                              } else {
                                goals.remove(index + 1);
                              }
                            }),
                    ),
                ],
                threshold: 520,
                maxColumns: 3,
              ),
            ]),
          ],
        ),
      );
      final sidebar = Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [_publicPreview(), const SizedBox(height: 16), _governance()],
      );
      if (box.maxWidth < 855) {
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [form, const SizedBox(height: 16), sidebar],
        );
      }
      return Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(flex: 8, child: form),
          const SizedBox(width: 18),
          Expanded(flex: 4, child: sidebar),
        ],
      );
    },
  );

  Widget _columns(
    List<Widget> children, {
    double threshold = 520,
    int maxColumns = 2,
  }) => LayoutBuilder(
    builder: (context, box) {
      final columns = box.maxWidth >= threshold ? maxColumns : 1;
      const gap = 12.0;
      final width = (box.maxWidth - (columns - 1) * gap) / columns;
      return Wrap(
        spacing: gap,
        runSpacing: 10,
        children: [
          for (final child in children) SizedBox(width: width, child: child),
        ],
      );
    },
  );

  Widget _section(
    String title,
    IconData icon,
    List<Widget> children, {
    String? note,
  }) => _ProfilePanel(
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _ProfileSectionTitle(
          title,
          icon,
          trailing: note == null ? null : Text(note),
        ),
        const Divider(height: 24),
        ...children,
      ],
    ),
  );

  Widget _branding() => _section(
    'Branding & Media Gallery',
    Icons.photo_library_outlined,
    [
      const Text(
        'Use public images up to 25 MB. Uploads are optimized and saved immediately.',
      ),
      const SizedBox(height: 10),
      if (brandingBusy && brandingStage.isNotEmpty) ...[
        const LinearProgressIndicator(),
        Semantics(liveRegion: true, child: Text(brandingStage)),
        const SizedBox(height: 10),
      ],
      _brandingTile(
        'Organization Logo',
        'logo',
        record?['logo_image'] as String?,
      ),
      const Divider(height: 24),
      _brandingTile(
        'Cover Photograph',
        'cover',
        record?['cover_image'] as String?,
      ),
      const Divider(height: 24),
      Builder(
        builder: (context) => Text(
          'Photo Gallery (${gallery.length}/6)',
          style: Theme.of(context).textTheme.titleSmall,
        ),
      ),
      const SizedBox(height: 8),
      _columns(
        [
          for (final source in gallery)
            Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                ClipRRect(
                  borderRadius: BorderRadius.circular(8),
                  child: SizedBox(
                    height: 104,
                    child: _image(source, Icons.photo_outlined),
                  ),
                ),
                TextButton.icon(
                  onPressed: _locked
                      ? null
                      : () => changeImage(
                          'gallery',
                          reference: source,
                          remove: true,
                        ),
                  icon: const Icon(Icons.delete_outline, size: 17),
                  label: const Text('Remove Photo'),
                ),
              ],
            ),
          if (gallery.length < 6)
            ConstrainedBox(
              constraints: const BoxConstraints(minHeight: 104),
              child: OutlinedButton.icon(
                onPressed: _locked ? null : () => changeImage('gallery'),
                icon: const Icon(Icons.add_photo_alternate_outlined),
                label: const Text('Add Gallery Image'),
              ),
            ),
        ],
        threshold: 365,
        maxColumns: 3,
      ),
    ],
  );

  Widget _brandingTile(String title, String kind, String? source) {
    final actions = Wrap(
      spacing: 7,
      runSpacing: 6,
      children: [
        OutlinedButton.icon(
          onPressed: _locked
              ? null
              : () => changeImage(kind, reference: source),
          icon: const Icon(Icons.upload_outlined, size: 18),
          label: Text(source?.isNotEmpty == true ? 'Replace' : 'Upload'),
        ),
        if (source?.isNotEmpty == true)
          TextButton.icon(
            onPressed: _locked
                ? null
                : () => changeImage(kind, reference: source, remove: true),
            icon: const Icon(Icons.delete_outline, size: 17),
            label: const Text('Remove'),
          ),
      ],
    );
    final square = kind == 'logo';
    final image = ClipRRect(
      borderRadius: BorderRadius.circular(8),
      child: SizedBox(
        width: square ? 78 : double.infinity,
        height: square ? 78 : 132,
        child: _image(
          source,
          square ? Icons.apartment_outlined : Icons.panorama_outlined,
          fit: square ? BoxFit.contain : BoxFit.cover,
        ),
      ),
    );
    final details = Builder(
      builder: (context) => Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(title, style: Theme.of(context).textTheme.titleSmall),
          Text(square ? 'Square image recommended' : 'Wide image recommended'),
          const SizedBox(height: 6),
          actions,
        ],
      ),
    );
    return square
        ? Wrap(
            spacing: 14,
            runSpacing: 8,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [image, details],
          )
        : Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [image, const SizedBox(height: 8), details],
          );
  }

  Widget _publicPreview({bool full = false}) {
    return Builder(
      builder: (context) {
        final theme = Theme.of(context);
        final selectedGoals = goals.toList()..sort();
        final mission = value('mission');
        final description = value('description');
        return _ProfilePanel(
          padding: const EdgeInsets.all(14),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _ProfileSectionTitle(
                'Live Public Preview',
                Icons.visibility_outlined,
                trailing: _ProfileBadge(
                  _dirty ? 'Unsaved edits' : 'Saved',
                  attention: _dirty,
                ),
              ),
              const SizedBox(height: 12),
              ClipRRect(
                borderRadius: BorderRadius.circular(8),
                child: SizedBox(
                  height: full ? 145 : 98,
                  child: _image(
                    record?['cover_image'] as String?,
                    Icons.panorama_outlined,
                  ),
                ),
              ),
              const SizedBox(height: 9),
              Row(
                children: [
                  ClipRRect(
                    borderRadius: BorderRadius.circular(8),
                    child: SizedBox(
                      height: 42,
                      width: 42,
                      child: _image(
                        record?['logo_image'] as String?,
                        Icons.apartment_outlined,
                        fit: BoxFit.contain,
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          _identity('name'),
                          style: theme.textTheme.titleSmall,
                        ),
                        Text(
                          _identity('category'),
                          style: theme.textTheme.bodySmall,
                        ),
                      ],
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 10),
              if (description.isNotEmpty && full) ...[
                Text(
                  'About the organization',
                  style: theme.textTheme.titleSmall,
                ),
                Text(description),
                const SizedBox(height: 8),
              ],
              if (mission.isNotEmpty || description.isNotEmpty)
                Text(
                  mission.isEmpty ? description : mission,
                  maxLines: full ? null : 3,
                  overflow: full ? null : TextOverflow.ellipsis,
                ),
              if (full && value('vision').isNotEmpty) ...[
                const SizedBox(height: 8),
                Text('Vision', style: theme.textTheme.titleSmall),
                Text(value('vision')),
              ],
              const SizedBox(height: 9),
              for (final (key, icon) in [
                ('location', Icons.place_outlined),
                ('contact_email', Icons.mail_outline),
                ('office_hours', Icons.schedule),
                ('website', Icons.link),
              ])
                if (value(key).isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 5),
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Icon(icon, size: 16, color: theme.colorScheme.primary),
                        const SizedBox(width: 6),
                        Expanded(child: Text(value(key))),
                      ],
                    ),
                  ),
              if (selectedGoals.isNotEmpty) ...[
                const SizedBox(height: 9),
                Wrap(
                  spacing: 6,
                  runSpacing: 5,
                  children: [
                    for (final goal in selectedGoals)
                      Tooltip(
                        message: goalNames[goal - 1],
                        child: _ProfileBadge('SDG $goal'),
                      ),
                  ],
                ),
              ],
              if (full && gallery.isNotEmpty) ...[
                const SizedBox(height: 12),
                Text('Photo gallery', style: theme.textTheme.titleSmall),
                const SizedBox(height: 7),
                _columns(
                  [
                    for (final source in gallery)
                      ClipRRect(
                        borderRadius: BorderRadius.circular(8),
                        child: SizedBox(
                          height: 98,
                          child: _image(source, Icons.photo_outlined),
                        ),
                      ),
                  ],
                  threshold: 365,
                  maxColumns: 3,
                ),
              ],
            ],
          ),
        );
      },
    );
  }

  Widget _governance() => _section(
    'Official Record & Governance',
    Icons.gavel_outlined,
    [
      const Text(
        'Community Affairs maintains the organization’s official registration and publication status.',
      ),
      const SizedBox(height: 12),
      const Text('Organization ID'),
      Row(
        children: [
          Expanded(child: SelectableText(id ?? 'Unavailable')),
          IconButton(
            tooltip: 'Copy organization ID',
            onPressed: _copyId,
            icon: const Icon(Icons.copy_outlined, size: 18),
          ),
        ],
      ),
      const SizedBox(height: 6),
      Row(
        children: [
          const Expanded(child: Text('Registry Status')),
          _ProfileBadge(_identity('status')),
        ],
      ),
    ],
  );
}

class _ProfilePanel extends StatelessWidget {
  const _ProfilePanel({
    required this.child,
    this.tinted = false,
    this.padding = const EdgeInsets.all(17),
  });
  final Widget child;
  final bool tinted;
  final EdgeInsetsGeometry padding;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Material(
      color: tinted ? colors.surfaceContainerLow : colors.surface,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(11),
        side: BorderSide(color: colors.outlineVariant),
      ),
      clipBehavior: Clip.antiAlias,
      child: Padding(padding: padding, child: child),
    );
  }
}

class _ProfileSectionTitle extends StatelessWidget {
  const _ProfileSectionTitle(this.title, this.icon, {this.trailing});
  final String title;
  final IconData icon;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Wrap(
      crossAxisAlignment: WrapCrossAlignment.center,
      alignment: WrapAlignment.spaceBetween,
      spacing: 7,
      runSpacing: 6,
      children: [
        Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 19, color: theme.colorScheme.primary),
            const SizedBox(width: 7),
            Flexible(child: Text(title, style: theme.textTheme.titleLarge)),
          ],
        ),
        if (trailing != null)
          DefaultTextStyle(
            style: theme.textTheme.labelSmall!,
            child: trailing!,
          ),
      ],
    );
  }
}

class _ProfileBadge extends StatelessWidget {
  const _ProfileBadge(this.label, {this.attention = false});
  final String label;
  final bool attention;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    return DecoratedBox(
      decoration: BoxDecoration(
        color: attention ? colors.secondaryContainer : colors.primaryContainer,
        borderRadius: BorderRadius.circular(999),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
        child: Text(
          label,
          style: theme.textTheme.labelSmall?.copyWith(
            color: attention
                ? colors.onSecondaryContainer
                : colors.onPrimaryContainer,
          ),
        ),
      ),
    );
  }
}
