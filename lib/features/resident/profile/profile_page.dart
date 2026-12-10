import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:file_saver/file_saver.dart';
import '../../../core/theme/kaisa_responsive_layout.dart';
import '../feed/feed_event_images.dart';
import '../organizations/organization_profile_widgets.dart';
import 'package:go_router/go_router.dart';
import 'package:image_picker/image_picker.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'kaisa_profile_repository.dart';
import 'kaisa_profile_widgets.dart';
import '../../../shared/organization/kaisa_organization_access.dart';

class ProfilePage extends StatefulWidget {
  const ProfilePage({super.key, this.showCertificates = false});

  final bool showCertificates;
  @override
  State<ProfilePage> createState() => _ProfilePageState();
}

class _ProfilePageState extends State<ProfilePage> {
  final repo = KaisaProfileRepository.instance;
  Map<String, dynamic>? data, privateData;
  List<Map<String, dynamic>> posts = [], attendance = [], certificates = [];
  bool loading = true, saving = false, verified = false;
  List<Map<String, dynamic>> _checkIns = [], _memberships = [];
  String _filter = 'All';
  int _followedCount = 0;
  int _historyLimit = 20;
  late Future<List<List<Map<String, dynamic>>>?> _reviews;
  late Future<List<KaisaManagedOrganization>?> _workspaces;
  String? error;
  String get uid => Supabase.instance.client.auth.currentUser!.id;
  String get name =>
      '${data?['display_name'] ?? privateData?['full_name'] ?? 'KAISA Resident'}';
  String get photoPath => '${data?['avatar_path'] ?? ''}';
  String? get photoUrl => photoPath.isEmpty ? null : repo.avatarUrl(photoPath);

  @override
  void initState() {
    super.initState();
    _reviews = _loadReviews();
    _workspaces = _loadWorkspaces();
    _load();
  }

  Future<void> _load() async {
    setState(() {
      loading = true;
      error = null;
    });
    try {
      final result = await Future.wait<dynamic>([
        repo.publicProfile(uid),
        repo.privateProfile(),
        repo.posts(uid),
        repo.isTier2(),
        repo.attendance(),
        repo.certificates(),
        repo.checkIns(),
        repo.memberships(),
        repo.followedCount(),
      ]);
      if (!mounted) return;
      setState(() {
        data = result[0] as Map<String, dynamic>?;
        privateData = result[1] as Map<String, dynamic>?;
        posts = result[2] as List<Map<String, dynamic>>;
        verified = result[3] == true;
        attendance = result[4] as List<Map<String, dynamic>>;
        certificates = result[5] as List<Map<String, dynamic>>;
        _checkIns = result[6] as List<Map<String, dynamic>>;
        _memberships = result[7] as List<Map<String, dynamic>>;
        _followedCount = result[8] as int;
      });
    } catch (e) {
      if (mounted) {
        setState(
          () => error =
              'Unable to load profile. Check the SQL migration and your connection. ($e)',
        );
      }
    } finally {
      if (mounted) setState(() => loading = false);
    }
  }

  void _toast(String message) {
    if (mounted) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text(message)));
    }
  }

  Future<void> _editProfile() async {
    final controller = TextEditingController(text: '${data?['bio'] ?? ''}');
    String? newPath = photoPath.isEmpty ? null : photoPath;
    bool photoBusy = false;
    final saved = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
        builder: (dialogContext, setDialogState) => AlertDialog(
          title: const Text('Edit public profile'),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Text(
                  'Your photo, name and bio can be seen by other KAISA residents. Your address and account details stay private.',
                  style: TextStyle(fontSize: 12),
                ),
                const SizedBox(height: 16),
                TextField(
                  controller: controller,
                  maxLength: 300,
                  maxLines: 4,
                  decoration: const InputDecoration(
                    labelText: 'Bio',
                    hintText: 'Tell your community a little about yourself',
                    border: OutlineInputBorder(),
                  ),
                ),
                OutlinedButton.icon(
                  onPressed: photoBusy
                      ? null
                      : () async {
                          try {
                            final file = await ImagePicker().pickImage(
                              source: ImageSource.gallery,
                              imageQuality: 75,
                              maxWidth: 1200,
                            );
                            if (file == null) return;
                            setDialogState(() => photoBusy = true);
                            if (await file.length() > 2 * 1024 * 1024) {
                              throw StateError(
                                'Maximum profile photo size is 2 MB.',
                              );
                            }
                            final mime =
                                file.mimeType ??
                                switch (file.name
                                    .split('.')
                                    .last
                                    .toLowerCase()) {
                                  'jpg' || 'jpeg' => 'image/jpeg',
                                  'png' => 'image/png',
                                  'webp' => 'image/webp',
                                  _ => '',
                                };
                            final path = await repo.uploadAvatar(
                              await file.readAsBytes(),
                              mime,
                            );
                            if (dialogContext.mounted) {
                              setDialogState(() => newPath = path);
                            }
                          } catch (e) {
                            _toast('Could not upload photo: $e');
                          } finally {
                            if (dialogContext.mounted) {
                              setDialogState(() => photoBusy = false);
                            }
                          }
                        },
                  icon: photoBusy
                      ? const SizedBox(
                          width: 16,
                          height: 16,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const Icon(Icons.add_a_photo_outlined),
                  label: Text(
                    (newPath ?? '') == photoPath
                        ? 'Choose profile photo'
                        : 'New photo selected',
                  ),
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: photoBusy
                  ? null
                  : () => Navigator.pop(dialogContext, false),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: photoBusy
                  ? null
                  : () => Navigator.pop(dialogContext, true),
              child: const Text('Save profile'),
            ),
          ],
        ),
      ),
    );
    if (saved == true && mounted) {
      setState(() => saving = true);
      try {
        await repo.saveProfile(
          bio: controller.text.trim(),
          avatarPath: newPath,
        );
        await _load();
        _toast('Profile updated successfully.');
      } catch (e) {
        _toast('Could not save profile: $e');
      } finally {
        if (mounted) setState(() => saving = false);
      }
    }
    controller.dispose();
  }

  Future<void> _logout() async {
    final yes = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Sign out of KAISA?'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Sign out'),
          ),
        ],
      ),
    );
    if (yes != true) return;
    try {
      await Supabase.instance.client.auth.signOut();
      if (mounted) context.go('/welcome');
    } catch (e) {
      _toast('Unable to sign out: $e');
    }
  }

  Future<List<List<Map<String, dynamic>>>?> _loadReviews() async {
    try {
      return await Future.wait([repo.ownReviews(false), repo.ownReviews(true)]);
    } catch (_) {
      return null;
    }
  }

  String get _location => ['barangay', 'city_municipality']
      .map((key) => '${privateData?[key] ?? ''}'.trim())
      .where((value) => value.isNotEmpty)
      .join(', ');

  Map<String, dynamic>? _checkIn(String id) =>
      _checkIns.where((entry) => entry['event_id'] == id).firstOrNull;

  int get _completion {
    const fields = [
      'first_name',
      'last_name',
      'birth_date',
      'mobile_number',
      'barangay',
      'city_municipality',
      'province',
      'street_address',
    ];
    final completed = fields
        .where((field) => '${privateData?[field] ?? ''}'.trim().isNotEmpty)
        .length;
    return (completed * 100 / fields.length).round();
  }

  String _date(Object? value) {
    final date = DateTime.tryParse('$value');
    return date == null
        ? ''
        : MaterialLocalizations.of(context).formatMediumDate(date.toLocal());
  }

  Widget _title(String title) => Text(
    title,
    style: Theme.of(context).textTheme.titleLarge?.copyWith(
      fontFamily: 'Plus Jakarta Sans',
      fontWeight: FontWeight.w700,
    ),
  );

  Widget _header() => Card(
    margin: EdgeInsets.zero,
    clipBehavior: Clip.antiAlias,
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const SizedBox(height: 64, child: ColoredBox(color: Color(0xFF00492C))),
        Padding(
          padding: const EdgeInsets.all(18),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            spacing: 14,
            children: [
              Row(
                spacing: 14,
                children: [
                  KaisaProfileAvatar(name: name, url: photoUrl, radius: 40),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      spacing: 5,
                      children: [
                        Text(
                          name,
                          style: Theme.of(context).textTheme.headlineMedium
                              ?.copyWith(
                                fontFamily: 'Plus Jakarta Sans',
                                fontWeight: FontWeight.w700,
                              ),
                        ),
                        if (_location.isNotEmpty) Text(_location),
                        Text(
                          verified
                              ? 'Tier 2 · Identity verified'
                              : 'Tier 1 · Identity verification incomplete',
                        ),
                      ],
                    ),
                  ),
                ],
              ),
              if (privateData != null) ...[
                Text('Profile completion · $_completion%'),
                LinearProgressIndicator(
                  value: _completion / 100,
                  semanticsLabel: 'Profile completion',
                ),
              ],
              Wrap(
                spacing: 8,
                runSpacing: 6,
                children: [
                  FilledButton.icon(
                    onPressed: saving ? null : _editProfile,
                    icon: const Icon(Icons.edit_outlined),
                    label: const Text('Edit Profile'),
                  ),
                  if (!verified)
                    OutlinedButton(
                      onPressed: () =>
                          context.push('/resident/verification-status'),
                      child: const Text('Verification status'),
                    ),
                  if (verified)
                    OutlinedButton.icon(
                      onPressed: () => context.push('/resident/my-qr'),
                      icon: const Icon(Icons.qr_code_2),
                      label: const Text('My QR Pass'),
                    ),
                ],
              ),
            ],
          ),
        ),
      ],
    ),
  );

  Future<List<KaisaManagedOrganization>?> _loadWorkspaces() async {
    try {
      return await KaisaOrganizationAccess.instance.managedOrganizations();
    } catch (_) { return null; }
  }

  Widget _workspacePanel() => FutureBuilder<List<KaisaManagedOrganization>?>(
    future: _workspaces,
    builder: (context, snapshot) {
      if (snapshot.connectionState != ConnectionState.done) {
        return const LinearProgressIndicator();
      }
      if (snapshot.data == null) {
        return TextButton.icon(onPressed: () => setState(() => _workspaces = _loadWorkspaces()),
          icon: const Icon(Icons.refresh), label: const Text('Retry workspace lookup'));
      }
      final admins = snapshot.data!.where((o) => o.role == 'Admin').toList();
      if (!verified || admins.isEmpty) return const SizedBox.shrink();
      return Card(child: Padding(padding: const EdgeInsets.all(16), child: Column(
        crossAxisAlignment: CrossAxisAlignment.start, children: [
          _title('Organization workspaces'),
          for (final org in admins) ListTile(
            contentPadding: EdgeInsets.zero,
            leading: const Icon(Icons.admin_panel_settings_outlined),
            title: Text(org.name), subtitle: const Text('Organization Administrator'),
            trailing: const Icon(Icons.chevron_right),
            onTap: () async {
              final current = await _loadWorkspaces();
              if (!mounted) return;
              if (current == null || !current.any((o) => o.id == org.id && o.role == 'Admin')) {
                _toast('Workspace access is unavailable. Refresh and try again.');
                setState(() => _workspaces = _loadWorkspaces());
                return;
              }
              if (!await repo.isTier2().catchError((_) => false)) {
                if (mounted) _toast('Tier 2 eligibility is required.');
                return;
              }
              if (!mounted) return;
              this.context.go(Uri(path: '/organization-admin/dashboard', queryParameters: {'organizationId':org.id}).toString());
            },
          ),
        ],
      )));
    },
  );

  Widget _overview() => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    spacing: 14,
    children: [
      _title('Community participation'),
      Wrap(
        spacing: 24,
        runSpacing: 12,
        children: [
          for (final (label, count) in [
            ('Events checked in', _checkIns.length),
            ('Approved memberships', _memberships.length),
            ('Organizations followed', _followedCount),
            ('Certificates earned', certificates.length),
          ])
            Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  '$count',
                  style: Theme.of(
                    context,
                  ).textTheme.headlineMedium?.copyWith(fontFamily: 'Outfit'),
                ),
                Text(label),
              ],
            ),
        ],
      ),
      const Divider(),
      _title('About me'),
      Text(
        '${data?['bio'] ?? ''}'.trim().isEmpty
            ? 'Add a short introduction using Edit Profile.'
            : '${data?['bio']}',
      ),
      for (final (key, title) in const [
        ('interests', 'Community interests'),
        ('skills', 'Skills and causes'),
      ])
        if (privateData?[key] case final List values
            when values.isNotEmpty) ...[
          _title(title),
          Wrap(
            spacing: 8,
            children: [for (final value in values) Chip(label: Text('$value'))],
          ),
        ],
      if (_memberships.isNotEmpty) ...[
        _title('Affiliated organizations'),
        for (final row in _memberships)
          ListTile(
            contentPadding: EdgeInsets.zero,
            leading: const Icon(Icons.groups_outlined),
            title: Text('${row['organization']?['name'] ?? 'Organization'}'),
            subtitle: Text('${row['role']}'),
          ),
      ],
      if (attendance.isNotEmpty) ...[
        _title('Recent participation'),
        _activityRow(attendance.first),
      ],
      if (certificates.isNotEmpty) ...[
        _title('Latest certificate'),
        _certificateRow(certificates.first),
      ],
      _title('Feedback opportunities'),
      _reviewsPanel(preview: true),
      if (posts.isNotEmpty) ...[
        _title('Community posts'),
        for (final post in posts)
          KaisaProfilePostCard(post: post, imageUrl: repo.feedImageUrl),
      ],
    ],
  );

  Widget _certificateRow(Map<String, dynamic> cert) {
    final event = cert['event'] as Map?;
    final path = '${cert['storage_path'] ?? ''}'.trim();
    return ListTile(
      contentPadding: EdgeInsets.zero,
      leading: const Icon(Icons.workspace_premium_outlined),
      title: Text('${cert['title']}'),
      subtitle: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            [
                  event?['title'],
                  event?['organization_name'],
                  _date(cert['issued_at']),
                ]
                .whereType<String>()
                .where((value) => value.isNotEmpty)
                .join(' · '),
          ),
          Text('Issued · Record ${cert['id']}'),
          if (path.isNotEmpty) ...[
            const SizedBox(height: 12),
            _CertificateImage(key: ValueKey(path), path: path),
            const SizedBox(height: 6),
          ],
          if (path.isEmpty)
            const Text('A PDF has not been attached to this record.')
          else
            Wrap(
              spacing: 8,
              children: [
                TextButton(
                  onPressed: () => _openCertificate(cert, path, false),
                  child: const Text('View Certificate'),
                ),
                TextButton(
                  onPressed: () => _openCertificate(cert, path, true),
                  child: const Text('Download PDF'),
                ),
              ],
            ),
        ],
      ),
    );
  }

  Future<void> _openCertificate(
    Map<String, dynamic> certificate,
    String path,
    bool download,
  ) async {
    try {
      final bytes = await (download
          ? repo.certificatePdf(path)
          : repo.certificateImage(path));
      if (!mounted) return;
      if (download) {
        await FileSaver.instance.saveFile(
          name: 'kaisa-certificate-${certificate['id']}',
          bytes: bytes,
          fileExtension: 'pdf',
          mimeType: MimeType.pdf,
        );
      } else {
        await showDialog<void>(
          context: context,
          builder: (context) => Dialog(
            child: SizedBox(
              width: 660,
              height: 650,
              child: Column(
                children: [
                  Align(
                    alignment: AlignmentDirectional.centerEnd,
                    child: IconButton(
                      tooltip: 'Close certificate',
                      onPressed: () => Navigator.pop(context),
                      icon: const Icon(Icons.close),
                    ),
                  ),
                  Expanded(
                    child: InteractiveViewer(
                      child: Image.memory(
                        bytes,
                        fit: BoxFit.contain,
                        semanticLabel: 'Issued certificate',
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        );
      }
    } catch (_) {
      _toast(
        download
            ? 'Could not download the issued PDF. Try again or contact the issuer.'
            : 'This certificate image is unavailable. You can still download the PDF.',
      );
    }
  }

  Widget _activityRow(Map<String, dynamic> row) {
    final event = row['event'] as Map?;
    final id = '${row['event_id']}';
    final checkIn = _checkIn(id);
    final status = checkIn != null
        ? (checkIn['checked_out_by'] == null
              ? 'Checked in'
              : 'Attendance verified')
        : row['status'] == 'cancelled'
        ? 'Cancelled'
        : 'Registered';
    return ListTile(
      contentPadding: EdgeInsets.zero,
      leading: ClipRRect(
        borderRadius: BorderRadius.circular(6),
        child: Image.asset(
          feedEventCoverAsset(id),
          width: 52,
          height: 40,
          fit: BoxFit.cover,
        ),
      ),
      title: Text('${event?['title'] ?? 'Event record'}'),
      subtitle: Text(
        [
          '${event?['organization_name'] ?? ''}',
          _date(event?['starts_at'] ?? row['registered_at']),
          status,
          if (checkIn != null) 'Check-in: ${_date(checkIn['checked_in_at'])}',
        ].where((value) => value.isNotEmpty).join(' · '),
      ),
    );
  }

  Widget _activity() {
    final ordered = [...attendance]
      ..sort((a, b) {
        String date(Map row) =>
            '${row['event']?['starts_at'] ?? row['registered_at'] ?? ''}';
        return date(b).compareTo(date(a));
      });
    final shown = ordered.where(
      (row) => switch (_filter) {
        'Attended' => _checkIn('${row['event_id']}') != null,
        'Registered' =>
          row['status'] == 'registered' &&
              _checkIn('${row['event_id']}') == null,
        'Cancelled' => row['status'] == 'cancelled',
        _ => true,
      },
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Wrap(
          spacing: 8,
          children: [
            for (final filter in const [
              'All',
              'Attended',
              'Registered',
              'Cancelled',
            ])
              ChoiceChip(
                label: Text(filter),
                selected: _filter == filter,
                onSelected: (_) => setState(() => _filter = filter),
              ),
          ],
        ),
        if (shown.isEmpty)
          const Padding(
            padding: EdgeInsets.symmetric(vertical: 20),
            child: Text('No activity matches this filter.'),
          ),
        for (final row in shown.take(_historyLimit)) _activityRow(row),
        if (shown.length > _historyLimit)
          TextButton(
            onPressed: () => setState(() => _historyLimit += 20),
            child: const Text('Show more activity'),
          ),
        if (_filter == 'All' && _memberships.isNotEmpty) ...[
          const Divider(),
          _title('Organization participation'),
          for (final row in _memberships)
            ListTile(
              contentPadding: EdgeInsets.zero,
              leading: const Icon(Icons.groups_outlined),
              title: Text('${row['organization']?['name'] ?? 'Organization'}'),
              subtitle: Text(
                'Approved ${row['role']} · ${_date(row['reviewed_at'])}',
              ),
            ),
        ],
      ],
    );
  }

  Widget _reviewsPanel({
    bool preview = false,
  }) => FutureBuilder<List<List<Map<String, dynamic>>>?>(
    future: _reviews,
    builder: (context, snapshot) {
      if (snapshot.connectionState != ConnectionState.done)
        return const LinearProgressIndicator();
      if (!snapshot.hasData)
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text('Reviews are currently unavailable.'),
            TextButton(
              onPressed: () => setState(() => _reviews = _loadReviews()),
              child: const Text('Try again'),
            ),
          ],
        );
      final [events, organizations] = snapshot.requireData!;
      final pending = <(bool, String, String, String, String?)>[
        for (final row in attendance)
          if (_checkIn('${row['event_id']}')?['checked_out_by'] != null &&
              (DateTime.tryParse(
                    '${row['event']?['ends_at']}',
                  )?.isBefore(DateTime.now()) ??
                  false) &&
              !events.any((entry) => entry['event_id'] == row['event_id']))
            (
              false,
              '${row['event_id']}',
              '${row['event']?['title'] ?? 'Event'}',
              'Verified attendance · ${_date(row['event']?['starts_at'])}',
              null,
            ),
        for (final row in _memberships)
          if ('${row['role']}'.toLowerCase() == 'member' &&
              row['organization'] != null &&
              !organizations.any(
                (entry) => entry['organization_id'] == row['organization_id'],
              ))
            (
              true,
              '${row['organization_id']}',
              '${row['organization']?['name'] ?? 'Organization'}',
              'Approved membership',
              row['organization']?['profile']?['logo_image'] as String?,
            ),
      ];
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (!preview) _title('Pending Reviews'),
          if (pending.isEmpty) const Text('No reviews are waiting for you.'),
          for (final (org, id, label, status, logo)
              in (preview ? pending.take(2) : pending))
            ListTile(
              contentPadding: EdgeInsets.zero,
              leading: org
                  ? ClipOval(
                      child: SizedBox.square(
                        dimension: 42,
                        child: OrganizationImage(
                          reference: logo,
                          icon: Icons.groups_outlined,
                        ),
                      ),
                    )
                  : Image.asset(
                      feedEventCoverAsset(id),
                      width: 44,
                      height: 34,
                      fit: BoxFit.cover,
                    ),
              title: Text(label),
              subtitle: Text(status),
              trailing: TextButton(
                onPressed: () => _rate(org, id, label),
                child: const Text('Rate and Review'),
              ),
            ),
          if (!preview) ...[
            const SizedBox(height: 20),
            _title('My Reviews'),
            if (events.isEmpty && organizations.isEmpty)
              const Text('You have not submitted any reviews.'),
            for (final row in events)
              ListTile(
                contentPadding: EdgeInsets.zero,
                leading: const Icon(Icons.star_outline),
                title: Text(
                  '${attendance.where((event) => event['event_id'] == row['event_id']).firstOrNull?['event']?['title'] ?? 'Event review'} · ${row['rating']}/5',
                ),
                subtitle: Text('${row['feedback']}'),
              ),
            for (final row in organizations)
              ListTile(
                contentPadding: EdgeInsets.zero,
                leading: const Icon(Icons.star_outline),
                title: Text(
                  '${_memberships.where((group) => group['organization_id'] == row['organization_id']).firstOrNull?['organization']?['name'] ?? 'Organization review'} · ${row['rating']}/5',
                ),
                subtitle: Text('${row['comment']}'),
              ),
          ],
        ],
      );
    },
  );

  Future<void> _rate(bool organization, String id, String title) async {
    var comment = '';
    int score = 0;
    final result = await showDialog<(int, String)>(
      context: context,
      builder: (dialog) => StatefulBuilder(
        builder: (context, setDialogState) => AlertDialog(
          scrollable: true,
          title: Text('Review $title'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Wrap(
                children: [
                  for (int stars = 1; stars <= 5; stars++)
                    IconButton(
                      tooltip: '$stars out of 5',
                      onPressed: () => setDialogState(() => score = stars),
                      icon: Icon(
                        stars <= score ? Icons.star : Icons.star_border,
                        color: Theme.of(context).colorScheme.primary,
                      ),
                    ),
                ],
              ),
              TextField(
                onChanged: (value) => comment = value,
                maxLength: organization ? 1200 : 2000,
                maxLines: 3,
                decoration: const InputDecoration(
                  labelText: 'Feedback (optional)',
                ),
              ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialog),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: score == 0
                  ? null
                  : () => Navigator.pop(dialog, (score, comment.trim())),
              child: const Text('Submit Review'),
            ),
          ],
        ),
      ),
    );
    if (!mounted || result == null) return;
    try {
      await repo.submitReview(
        organization: organization,
        id: id,
        rating: result.$1,
        comment: result.$2,
      );
      if (!mounted) return;
      setState(() => _reviews = _loadReviews());
      _toast('Review submitted.');
    } catch (_) {
      _toast(
        'Could not submit the review. It may already exist or no longer be eligible.',
      );
    }
  }

  Widget _personal() {
    final user = repo.db.auth.currentUser;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        for (final (heading, rows) in [
          (
            'Basic information',
            [
              ('Full name', name),
              ('Date of birth', _date(privateData?['birth_date'])),
              ('Gender', privateData?['gender']),
            ],
          ),
          (
            'Contact information',
            [
              ('Email address', user?.email),
              ('Phone number', privateData?['mobile_number']),
            ],
          ),
          (
            'Residency information',
            [
              ('Barangay', privateData?['barangay']),
              ('City', privateData?['city_municipality']),
              ('Address', privateData?['street_address']),
            ],
          ),
          (
            'Account and verification',
            [
              (
                'Email verification',
                user?.emailConfirmedAt == null ? 'Not confirmed' : 'Confirmed',
              ),
              ('Account tier', 'Tier ${verified ? 2 : 1}'),
              (
                'Identity verification',
                verified ? 'Verified' : 'Verification incomplete',
              ),
              ('Profile completeness', '$_completion%'),
            ],
          ),
        ]) ...[
          const SizedBox(height: 12),
          _title(heading),
          for (final (label, value) in rows)
            ListTile(
              contentPadding: EdgeInsets.zero,
              title: Text(label),
              subtitle: Text(
                '${value ?? ''}'.trim().isEmpty ? 'Not provided' : '$value',
              ),
            ),
          const Divider(),
        ],
        TextButton(onPressed: _logout, child: const Text('Sign out')),
      ],
    );
  }

  @override
  Widget build(BuildContext context) => DefaultTabController(
    length: 5,
    initialIndex: widget.showCertificates ? 1 : 0,
    child: Scaffold(
      body: RefreshIndicator(
        onRefresh: () async {
          setState(() { _reviews = _loadReviews(); _workspaces = _loadWorkspaces(); });
          await _load();
        },
        child: Column(
          children: [
            const TabBar(
              isScrollable: true,
              tabs: [
                Tab(text: 'Overview'),
                Tab(text: 'My Certificates'),
                Tab(text: 'Activity History'),
                Tab(text: 'Ratings & Reviews'),
                Tab(text: 'Personal Information'),
              ],
            ),
            Expanded(
              child: TabBarView(
                children: [
                  for (final Widget Function() buildTab in [
                    () => Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      spacing: 22,
                      children: [_header(), _workspacePanel(), _overview()],
                    ),
                    () => Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        _title('My Certificates'),
                        if (certificates.isEmpty)
                          const Text(
                            'You have not received an issued certificate yet.',
                          ),
                        for (final certificate in certificates)
                          _certificateRow(certificate),
                      ],
                    ),
                    _activity,
                    () => _reviewsPanel(),
                    _personal,
                  ])
                    ListView(
                      physics: const AlwaysScrollableScrollPhysics(),
                      children: [
                        KaisaAdaptiveContent(
                          child: loading
                              ? const LinearProgressIndicator()
                              : error != null
                              ? Column(
                                  children: [
                                    const Text(
                                      'Your resident profile could not be loaded.',
                                    ),
                                    TextButton(
                                      onPressed: _load,
                                      child: const Text('Try again'),
                                    ),
                                  ],
                                )
                              : buildTab(),
                        ),
                      ],
                    ),
                ],
              ),
            ),
          ],
        ),
      ),
    ),
  );
}

class _CertificateImage extends StatefulWidget {
  const _CertificateImage({super.key, required this.path});
  final String path;

  @override
  State<_CertificateImage> createState() => _CertificateImageState();
}

class _CertificateImageState extends State<_CertificateImage> {
  late final _preview = KaisaProfileRepository.instance
      .certificateImage(widget.path)
      .timeout(const Duration(seconds: 15));

  @override
  Widget build(BuildContext context) => FutureBuilder<Uint8List>(
    future: _preview,
    builder: (context, snapshot) {
      if (snapshot.hasError) {
        return const Text(
          'Preview unavailable. You can still download the PDF.',
        );
      }
      final bytes = snapshot.data;
      if (bytes == null) {
        return const LinearProgressIndicator(
          semanticsLabel: 'Loading certificate image',
        );
      }
      return ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 640, maxHeight: 410),
        child: Image.memory(
          bytes,
          fit: BoxFit.contain,
          semanticLabel: 'Issued certificate',
        ),
      );
    },
  );
}
