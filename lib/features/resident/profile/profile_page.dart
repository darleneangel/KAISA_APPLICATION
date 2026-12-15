import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:file_saver/file_saver.dart';
import '../../../core/services/database_reconciler.dart';
import '../../../core/theme/kaisa_responsive_layout.dart';
import '../feed/feed_event_images.dart';
import '../organizations/organization_profile_widgets.dart';
import 'package:go_router/go_router.dart';
import 'package:image_picker/image_picker.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'kaisa_profile_repository.dart';
import 'kaisa_profile_widgets.dart';
import 'resident_profile_design.dart';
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
  List<Map<String, dynamic>> attendance = [], certificates = [];
  bool loading = true, saving = false, verified = false;
  List<Map<String, dynamic>> _checkIns = [], _memberships = [];
  String _filter = 'All';
  int _followedCount = 0;
  int _activityPage = 0;
  String _activityQuery = '', _activityPeriod = 'All time';
  String _certificateQuery = '',
      _certificateType = 'All',
      _certificatePeriod = 'All years';
  String _reviewQuery = '',
      _reviewRating = 'All ratings',
      _reviewSort = 'Most recent';
  bool _exportingLedger = false,
      _openingCertificate = false,
      _submittingReview = false;
  late Future<List<List<Map<String, dynamic>>>?> _reviews;
  late Future<List<KaisaManagedOrganization>?> _workspaces;
  String? error;
  DatabaseReconciler? _reconciler;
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
    final client = Supabase.instance.client;
    final user = client.auth.currentUser?.id;
    if (user != null) {
      PostgresChangeFilter own(String column) => PostgresChangeFilter(
        type: PostgresChangeFilterType.eq,
        column: column,
        value: user,
      );
      _reconciler = DatabaseReconciler(
        client: client,
        tables: {
          'kaisa_resident_certificates': own('resident_id'),
          'kaisa_event_attendance': own('user_id'),
          'kaisa_organization_memberships': own('user_id'),
          'kaisa_entitlements': own('user_id'),
          'resident_profiles': own('user_id'),
        },
        refresh: () async {
          if (!loading &&
              !saving &&
              !_openingCertificate &&
              !_exportingLedger) {
            await _load(background: true);
          }
        },
        visible: () => mounted && ModalRoute.isCurrentOf(context) != false,
      );
    }
  }

  @override
  void dispose() {
    _reconciler?.dispose();
    super.dispose();
  }

  Future<void> _load({bool background = false}) async {
    if (!background)
      setState(() {
        loading = true;
        error = null;
      });
    try {
      final result = await Future.wait<dynamic>([
        repo.publicProfile(uid),
        repo.privateProfile(),
        repo.isTier2(),
        repo.attendance(),
        repo.certificates(),
        repo.checkIns(),
        repo.memberships(),
        repo.followedCount(),
      ]);
      if (!mounted) return;
      setState(() {
        error = null;
        data = result[0] as Map<String, dynamic>?;
        privateData = result[1] as Map<String, dynamic>?;
        verified = result[2] == true;
        attendance = result[3] as List<Map<String, dynamic>>;
        certificates = result[4] as List<Map<String, dynamic>>;
        _checkIns = result[5] as List<Map<String, dynamic>>;
        _memberships = result[6] as List<Map<String, dynamic>>;
        _followedCount = result[7] as int;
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
    style: Theme.of(context).textTheme.titleMedium?.copyWith(
      fontFamily: 'Outfit',
      fontWeight: FontWeight.w700,
    ),
  );

  Widget _section(
    String heading,
    Widget body, {
    Widget? action,
    bool gold = false,
  }) => ResidentProfilePanel(
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: 16,
      children: [
        Row(
          spacing: 9,
          children: [
            Container(
              width: 4,
              height: 22,
              decoration: BoxDecoration(
                color: gold ? profileGold : profileAccent(context),
                borderRadius: BorderRadius.circular(4),
              ),
            ),
            Expanded(child: _title(heading)),
            ?action,
          ],
        ),
        body,
      ],
    ),
  );

  Widget _header() => ResidentProfilePanel(
    padding: EdgeInsets.zero,
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Container(
          height: 96,
          padding: const EdgeInsets.all(14),
          alignment: Alignment.topRight,
          decoration: const BoxDecoration(
            gradient: LinearGradient(
              colors: [Color(0xFF032A1D), profileGreen, Color(0xFF314822)],
            ),
          ),
          child: const ResidentProfileBadge(
            'Cavite City Resident Portal',
            gold: true,
          ),
        ),
        Transform.translate(
          offset: const Offset(0, -24),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(18, 0, 18, 0),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              spacing: 13,
              children: [
                Row(
                  spacing: 15,
                  children: [
                    KaisaProfileAvatar(name: name, url: photoUrl, radius: 40),
                    Expanded(
                      child: Padding(
                        padding: const EdgeInsets.only(top: 28),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          spacing: 6,
                          children: [
                            Text(
                              name,
                              style: Theme.of(context).textTheme.headlineSmall
                                  ?.copyWith(
                                    fontFamily: 'Inter',
                                    fontWeight: FontWeight.w600,
                                  ),
                            ),
                            ResidentProfileBadge(
                              verified
                                  ? 'Tier 2 · Identity verified'
                                  : 'Tier 1 · Resident',
                              gold: !verified,
                            ),
                            if (_location.isNotEmpty)
                              Text(
                                _location,
                                style: TextStyle(color: profileMuted(context)),
                              ),
                          ],
                        ),
                      ),
                    ),
                  ],
                ),
                Align(
                  alignment: Alignment.centerRight,
                  child: Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      if (verified)
                        FilledButton.icon(
                          onPressed: () => context.push('/resident/my-qr'),
                          icon: const Icon(Icons.qr_code_2),
                          label: const Text('View Digital ID & QR Pass'),
                        )
                      else
                        OutlinedButton.icon(
                          onPressed: () =>
                              context.push('/resident/verification-status'),
                          icon: const Icon(Icons.verified_user_outlined),
                          label: const Text('Verification status'),
                        ),
                      OutlinedButton.icon(
                        onPressed: saving ? null : _editProfile,
                        icon: const Icon(Icons.edit_outlined),
                        label: const Text('Edit Profile'),
                      ),
                    ],
                  ),
                ),
                if ('${data?['bio'] ?? ''}'.trim().isNotEmpty)
                  Text('${data!['bio']}'),
              ],
            ),
          ),
        ),
      ],
    ),
  );

  Widget _overview() => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    spacing: 20,
    children: [
      _header(),
      ResidentProfileGrid(
        maxColumns: 4,
        minimumWidth: 140,
        children: [
          ResidentProfileMetric(
            'Bayanihan hours',
            _hours(_totalMinutes),
            Icons.schedule,
          ),
          ResidentProfileMetric(
            'Events attended',
            '${_checkIns.length}',
            Icons.event_available_outlined,
          ),
          ResidentProfileMetric(
            'Active organizations',
            '${_memberships.length}',
            Icons.groups_outlined,
          ),
          ResidentProfileMetric(
            'Certificates earned',
            '${certificates.length}',
            Icons.workspace_premium_outlined,
            gold: true,
          ),
        ],
      ),
      _section(
        'Civic Engagement & Impact Overview',
        ResidentProfileColumns(
          primary: _inset(
            Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              spacing: 10,
              children: [
                _title('Attendance breakdown'),
                Text(
                  '$_completedCount verified check-outs across ${_checkIns.length} check-ins',
                ),
                LinearProgressIndicator(
                  value: _checkIns.isEmpty
                      ? 0
                      : _completedCount / _checkIns.length,
                  semanticsLabel:
                      'Share of check-ins with a verified check-out',
                ),
                Text(
                  '${_hours(_totalMinutes)} recorded between check-in and verified check-out',
                ),
              ],
            ),
          ),
          secondary: _inset(
            Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              spacing: 10,
              children: [
                _title('Civic tier'),
                ResidentProfileBadge(
                  verified
                      ? 'Tier 2 · Identity verified'
                      : 'Tier 1 · Basic residency profile',
                ),
                Text('$_followedCount organizations followed'),
              ],
            ),
          ),
        ),
      ),
      Builder(
        builder: (tabContext) => ResidentProfileColumns(
          primary: _section(
            'Recent Participation',
            _orderedActivity.isEmpty
                ? const Text('Your event participation will appear here.')
                : Column(
                    spacing: 8,
                    children: [
                      for (final row in _orderedActivity.take(3))
                        _activityTile(row),
                    ],
                  ),
            action: TextButton(
              onPressed: () => DefaultTabController.of(tabContext).animateTo(2),
              child: const Text('View all'),
            ),
          ),
          secondary: _section(
            'Latest Certificate',
            certificates.isEmpty
                ? const Text('Issued certificates will appear here.')
                : _certificateBody(certificates.first),
            gold: true,
            action: IconButton(
              tooltip: 'My Certificates',
              onPressed: () => DefaultTabController.of(tabContext).animateTo(1),
              icon: const Icon(Icons.arrow_forward),
            ),
          ),
        ),
      ),
      Builder(
        builder: (tabContext) => ResidentProfileColumns(
          primary: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: 18,
            children: [
              _section(
                'Personal & Residency Information',
                _fields([
                  ('Full name', name),
                  ('Email address', repo.db.auth.currentUser?.email),
                  ('Mobile number', privateData?['mobile_number']),
                  ('Date of birth', _birthDate),
                  ('Residential address', _address),
                ], filled: true),
                action: IconButton(
                  tooltip: 'Personal Information',
                  onPressed: () =>
                      DefaultTabController.of(tabContext).animateTo(4),
                  icon: const Icon(Icons.arrow_forward),
                ),
              ),
              _section(
                'Affiliated Civic Organizations',
                _memberships.isEmpty
                    ? const Text('Approved memberships will appear here.')
                    : Column(
                        spacing: 8,
                        children: [
                          for (final entry in _memberships)
                            _inset(
                              Row(
                                spacing: 10,
                                children: [
                                  ClipRRect(
                                    borderRadius: BorderRadius.circular(6),
                                    child: SizedBox.square(
                                      dimension: 36,
                                      child: OrganizationImage(
                                        reference:
                                            entry['organization']?['profile']?['logo_image']
                                                as String?,
                                        icon: Icons.groups_outlined,
                                      ),
                                    ),
                                  ),
                                  Expanded(
                                    child: _summary(
                                      _text(
                                        entry['organization']?['name'],
                                        'Organization',
                                      ),
                                      _text(entry['role'], 'Member'),
                                    ),
                                  ),
                                  const ResidentProfileBadge('Approved'),
                                ],
                              ),
                            ),
                        ],
                      ),
                gold: true,
              ),
            ],
          ),
          secondary: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: 18,
            children: [
              _section(
                'Identity & Security',
                Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  spacing: 9,
                  children: [
                    ResidentProfileBadge(
                      verified
                          ? 'Identity verified'
                          : 'Verification incomplete',
                      gold: !verified,
                    ),
                    Text('Profile completion · $_completion%'),
                    LinearProgressIndicator(
                      value: _completion / 100,
                      semanticsLabel: 'Profile completion',
                    ),
                    if (!verified)
                      TextButton(
                        onPressed: () =>
                            context.push('/resident/verification-status'),
                        child: const Text('View verification status'),
                      ),
                  ],
                ),
              ),
              _section(
                'Preferences & Privacy',
                Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  spacing: 9,
                  children: [
                    const Text('Manage notifications and account preferences.'),
                    OutlinedButton.icon(
                      onPressed: () => context.push('/resident/settings'),
                      icon: const Icon(Icons.settings_outlined),
                      label: const Text('Open Settings'),
                    ),
                    TextButton.icon(
                      onPressed: _logout,
                      icon: Icon(
                        Icons.logout,
                        color: Theme.of(context).colorScheme.error,
                      ),
                      label: Text(
                        'Sign out of KAISA',
                        style: TextStyle(
                          color: Theme.of(context).colorScheme.error,
                        ),
                      ),
                    ),
                  ],
                ),
                gold: true,
              ),
            ],
          ),
        ),
      ),
      Align(
        alignment: AlignmentDirectional.centerStart,
        child: OutlinedButton.icon(
          onPressed: () async {
            await context.push(KaisaStaffInvitationLink.path);
            if (mounted) setState(() => _workspaces = _loadWorkspaces());
          },
          icon: const Icon(Icons.badge_outlined),
          label: const Text('Staff Invitations'),
        ),
      ),
      _workspacePanel(),
    ],
  );

  String _text(Object? value, [String fallback = 'Not provided']) {
    final text = '${value ?? ''}'.trim();
    return text.isEmpty ? fallback : text;
  }

  Widget _summary(String title, String description) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    spacing: 4,
    children: [
      Text(title, style: const TextStyle(fontWeight: FontWeight.w700)),
      if (description.isNotEmpty)
        Text(
          description,
          style: TextStyle(color: profileMuted(context), fontSize: 13),
        ),
    ],
  );

  Widget _inset(Widget child) => Container(
    padding: const EdgeInsets.all(12),
    decoration: BoxDecoration(
      color: profileLow(context),
      borderRadius: BorderRadius.circular(6),
    ),
    child: child,
  );

  Widget _fields(List<(String, Object?)> fields, {bool filled = false}) =>
      ResidentProfileGrid(
        maxColumns: 2,
        minimumWidth: 150,
        children: [
          for (final (label, value) in fields)
            if (filled) _inset(_field(label, value)) else _field(label, value),
        ],
      );

  Widget _field(String label, Object? value) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    spacing: 5,
    children: [
      Text(
        label,
        style: TextStyle(
          color: profileMuted(context),
          fontSize: 12,
          fontWeight: FontWeight.w600,
        ),
      ),
      Text(_text(value)),
    ],
  );

  String get _birthDate {
    final date = DateTime.tryParse('${privateData?['birth_date']}');
    return date == null
        ? ''
        : MaterialLocalizations.of(context).formatMediumDate(date);
  }

  String get _address =>
      [privateData?['street_address'], _location, privateData?['province']]
          .map((value) => _text(value, ''))
          .where((value) => value.isNotEmpty)
          .join(', ');

  Future<List<KaisaManagedOrganization>?> _loadWorkspaces() async {
    try {
      return await KaisaOrganizationAccess.instance.managedOrganizations();
    } catch (_) {
      return null;
    }
  }

  Widget _workspacePanel() => FutureBuilder<List<KaisaManagedOrganization>?>(
    future: _workspaces,
    builder: (context, snapshot) {
      if (snapshot.connectionState != ConnectionState.done) {
        return const LinearProgressIndicator();
      }
      if (snapshot.data == null) {
        return TextButton.icon(
          onPressed: () => setState(() => _workspaces = _loadWorkspaces()),
          icon: const Icon(Icons.refresh),
          label: const Text('Retry workspace lookup'),
        );
      }
      final staff = snapshot.data!;
      if (!verified || staff.isEmpty) return const SizedBox.shrink();
      return Card(
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              _title('Organization workspaces'),
              for (final org in staff)
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading: const Icon(Icons.admin_panel_settings_outlined),
                  title: Text(org.name),
                  subtitle: Text(
                    org.role == 'Admin'
                        ? 'Organization Administrator'
                        : 'Organization Officer',
                  ),
                  trailing: const Icon(Icons.chevron_right),
                  onTap: () async {
                    if (!await repo.isTier2().catchError((_) => false)) {
                      if (mounted) _toast('Tier 2 eligibility is required.');
                      return;
                    }
                    if (!mounted) return;
                    this.context.go(org.workspaceUri.toString());
                  },
                ),
            ],
          ),
        ),
      );
    },
  );

  Widget _search(
    String hint,
    ValueChanged<String> change, {
    required String value,
  }) => TextFormField(
    initialValue: value,
    onChanged: change,
    decoration: InputDecoration(
      hintText: hint,
      prefixIcon: const Icon(Icons.search, size: 19),
      isDense: true,
      border: const OutlineInputBorder(),
    ),
  );

  Widget _select(
    String label,
    String value,
    Iterable<String> values,
    ValueChanged<String> change,
  ) => DropdownButtonFormField<String>(
    key: ValueKey((label, value)),
    initialValue: values.contains(value) ? value : values.first,
    isExpanded: true,
    decoration: InputDecoration(
      labelText: label,
      isDense: true,
      border: const OutlineInputBorder(),
    ),
    items: [
      for (final option in values)
        DropdownMenuItem(
          value: option,
          child: Text(option, overflow: TextOverflow.ellipsis),
        ),
    ],
    onChanged: (selected) {
      if (selected != null) change(selected);
    },
  );

  Widget _filterBar(List<Widget> controls) => ResidentProfilePanel(
    padding: const EdgeInsets.all(12),
    child: ResidentProfileGrid(
      maxColumns: controls.length,
      minimumWidth: 160,
      children: controls,
    ),
  );

  bool _matches(String query, Iterable<Object?> values) => values.any(
    (item) =>
        _text(item, '').toLowerCase().contains(query.trim().toLowerCase()),
  );

  String _certificateCategory(Map<String, dynamic> cert) =>
      _text(cert['event']?['category'], 'Certificate');

  String _certificateYear(Map<String, dynamic> cert) =>
      DateTime.tryParse('${cert['issued_at']}')?.toLocal().year.toString() ??
      '';

  Widget _certificates() {
    final categories = certificates.map(_certificateCategory).toSet().toList()
      ..sort();
    final years =
        certificates
            .map(_certificateYear)
            .where((year) => year.isNotEmpty)
            .toSet()
            .toList()
          ..sort((a, b) => b.compareTo(a));
    final rows = certificates.where(
      (cert) =>
          (_certificateType == 'All' ||
              !categories.contains(_certificateType) ||
              _certificateType == _certificateCategory(cert)) &&
          (_certificatePeriod == 'All years' ||
              !years.contains(_certificatePeriod) ||
              _certificatePeriod == _certificateYear(cert)) &&
          _matches(_certificateQuery, [
            cert['id'],
            cert['title'],
            cert['event']?['title'],
            cert['event']?['organization_name'],
          ]),
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: 18,
      children: [
        ResidentProfileIntro(
          title: 'My Certificates & Honors',
          description:
              'Your issued digital credentials and participation records.',
          action: ResidentProfileBadge('${certificates.length} issued records'),
        ),
        _filterBar([
          _search(
            'Search title, organizer, or record ID',
            (value) => setState(() => _certificateQuery = value),
            value: _certificateQuery,
          ),
          _select('Category', _certificateType, [
            'All',
            ...categories.where((value) => value != 'All'),
          ], (value) => setState(() => _certificateType = value)),
          _select('Year', _certificatePeriod, [
            'All years',
            ...years,
          ], (value) => setState(() => _certificatePeriod = value)),
        ]),
        if (rows.isEmpty)
          ResidentProfilePanel(
            child: Text(
              certificates.isEmpty
                  ? 'You have not received an issued certificate yet.'
                  : 'No certificates match these filters.',
            ),
          )
        else
          ResidentProfileGrid(
            maxColumns: 3,
            minimumWidth: 252,
            children: [
              for (final cert in rows)
                ResidentProfilePanel(
                  key: ValueKey(cert['id']),
                  padding: const EdgeInsets.all(14),
                  child: _certificateBody(cert, uniform: true),
                ),
            ],
          ),
      ],
    );
  }

  Widget _certificateBody(Map<String, dynamic> cert, {bool uniform = false}) {
    final event = cert['event'] as Map?;
    final path = _text(cert['storage_path'], '');
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: 10,
      children: [
        AspectRatio(
          aspectRatio: 1.55,
          child: DecoratedBox(
            decoration: BoxDecoration(
              color: profileLow(context),
              borderRadius: BorderRadius.circular(6),
              border: Border.all(color: profileBorder(context)),
            ),
            child: Padding(
              padding: const EdgeInsets.all(8),
              child: path.isEmpty
                  ? const Center(
                      child: Icon(Icons.workspace_premium_outlined, size: 36),
                    )
                  : _CertificateImage(key: ValueKey(path), path: path),
            ),
          ),
        ),
        Wrap(
          spacing: 7,
          runSpacing: 6,
          children: [
            ResidentProfileBadge(_certificateCategory(cert)),
            Tooltip(
              message: _text(cert['id']),
              child: ResidentProfileBadge(
                'Record ${_text(cert['id'], '').split('-').first}',
              ),
            ),
          ],
        ),
        ConstrainedBox(
          constraints: BoxConstraints(minHeight: uniform ? 76 : 0),
          child: _summary(
            _text(cert['title'], 'Issued certificate'),
            _text(event?['organization_name'], ''),
          ),
        ),
        const Divider(height: 1),
        Wrap(
          spacing: 10,
          runSpacing: 5,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            const Icon(Icons.calendar_today_outlined, size: 15),
            Text(
              'Issued ${_date(cert['issued_at'])}',
              style: const TextStyle(fontSize: 12),
            ),
          ],
        ),
        if (path.isEmpty)
          const Text('A PDF has not been attached to this record.')
        else
          Wrap(
            spacing: 8,
            runSpacing: 7,
            children: [
              FilledButton.tonalIcon(
                onPressed: _openingCertificate
                    ? null
                    : () => _openCertificate(cert, path, false),
                icon: const Icon(Icons.visibility_outlined, size: 16),
                label: const Text('View certificate'),
              ),
              OutlinedButton.icon(
                onPressed: _openingCertificate
                    ? null
                    : () => _openCertificate(cert, path, true),
                icon: const Icon(Icons.download_outlined, size: 16),
                label: const Text('Download PDF'),
              ),
            ],
          ),
      ],
    );
  }

  Future<void> _openCertificate(
    Map<String, dynamic> certificate,
    String path,
    bool download,
  ) async {
    if (_openingCertificate) return;
    setState(() => _openingCertificate = true);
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
    } finally {
      if (mounted) setState(() => _openingCertificate = false);
    }
  }

  Map<String, dynamic>? _verifiedCheckIn(Map<String, dynamic> row) {
    final checkIn = _checkIn('${row['event_id']}');
    return checkIn?['checked_out_by'] != null &&
            checkIn?['checked_out_at'] != null
        ? checkIn
        : null;
  }

  int _checkedMinutes(Map<String, dynamic>? checkIn) {
    if (checkIn?['checked_out_by'] == null) return 0;
    final start = DateTime.tryParse('${checkIn?['checked_in_at']}');
    final end = DateTime.tryParse('${checkIn?['checked_out_at']}');
    return start != null && end != null && end.isAfter(start)
        ? end.difference(start).inMinutes
        : 0;
  }

  int get _totalMinutes =>
      _checkIns.fold(0, (sum, entry) => sum + _checkedMinutes(entry));
  int get _completedCount => _checkIns
      .where(
        (entry) =>
            entry['checked_out_by'] != null && entry['checked_out_at'] != null,
      )
      .length;
  String _hours(int minutes) {
    final hours = minutes / 60;
    return '${hours.toStringAsFixed(minutes % 60 == 0 ? 0 : 1)} hrs';
  }

  String _activityStatus(Map<String, dynamic> row) =>
      _verifiedCheckIn(row) != null
      ? 'Completed'
      : _checkIn('${row['event_id']}') != null
      ? 'Checked in'
      : row['status'] == 'cancelled'
      ? 'Cancelled'
      : 'Registered';

  Object? _activityDate(Map<String, dynamic> row) =>
      row['event']?['starts_at'] ?? row['registered_at'];

  List<Map<String, dynamic>> get _orderedActivity =>
      [...attendance]..sort((a, b) {
        final first = DateTime.tryParse('${_activityDate(a)}');
        final second = DateTime.tryParse('${_activityDate(b)}');
        return (second?.millisecondsSinceEpoch ?? 0).compareTo(
          first?.millisecondsSinceEpoch ?? 0,
        );
      });

  Widget _activityTile(Map<String, dynamic> row) => _inset(
    Row(
      spacing: 9,
      children: [
        ClipRRect(
          borderRadius: BorderRadius.circular(5),
          child: Image.asset(
            feedEventCoverAsset('${row['event_id']}'),
            width: 44,
            height: 38,
            fit: BoxFit.cover,
          ),
        ),
        Expanded(
          child: _summary(
            _text(row['event']?['title'], 'Event record'),
            [
              _text(row['event']?['organization_name'], ''),
              _date(_activityDate(row)),
            ].where((text) => text.isNotEmpty).join(' · '),
          ),
        ),
        ResidentProfileBadge(
          _activityStatus(row),
          gold: _activityStatus(row) != 'Completed',
        ),
      ],
    ),
  );

  String _eventTime(Map<String, dynamic> row) {
    final start = DateTime.tryParse('${row['event']?['starts_at']}')?.toLocal();
    final end = DateTime.tryParse('${row['event']?['ends_at']}')?.toLocal();
    if (start == null) return '';
    final format = MaterialLocalizations.of(context);
    final startTime = format.formatTimeOfDay(TimeOfDay.fromDateTime(start));
    if (end == null) return startTime;
    final endTime = format.formatTimeOfDay(TimeOfDay.fromDateTime(end));
    return '$startTime – $endTime';
  }

  Future<void> _exportLedger(List<Map<String, dynamic>> rows) async {
    setState(() => _exportingLedger = true);
    try {
      final font = pw.Font.ttf(
        await rootBundle.load('assets/fonts/Inter-Variable.ttf'),
      );
      final document = pw.Document(
        theme: pw.ThemeData.withFont(base: font, bold: font),
      );
      if (!mounted) return;
      final tableRows = [
        for (final row in rows)
          [
            _text(row['event']?['title'], 'Event record'),
            _text(row['event']?['organization_name'], ''),
            _date(_activityDate(row)),
            _text(row['event']?['location'], ''),
            _hours(_checkedMinutes(_verifiedCheckIn(row))),
            _activityStatus(row),
          ],
      ];
      document.addPage(
        pw.MultiPage(
          pageFormat: PdfPageFormat.a4.landscape,
          maxPages: 100,
          build: (_) => [
            pw.Text(
              'KAISA | Activity History & Bayanihan Ledger',
              style: const pw.TextStyle(fontSize: 21),
            ),
            pw.SizedBox(height: 6),
            pw.Text(name),
            pw.SizedBox(height: 18),
            pw.TableHelper.fromTextArray(
              headers: [
                'Event',
                'Organizer',
                'Date',
                'Location',
                'Recorded hours',
                'Status',
              ],
              data: tableRows,
              headerDecoration: const pw.BoxDecoration(
                color: PdfColors.green100,
              ),
              cellStyle: const pw.TextStyle(fontSize: 9),
            ),
          ],
        ),
      );
      final bytes = await document.save();
      if (!mounted) return;
      await FileSaver.instance.saveFile(
        name: 'kaisa-activity-ledger',
        bytes: bytes,
        fileExtension: 'pdf',
        mimeType: MimeType.pdf,
      );
    } catch (_) {
      _toast('Could not export the activity ledger. Try again.');
    } finally {
      if (mounted) setState(() => _exportingLedger = false);
    }
  }

  Widget _activity() {
    final now = DateTime.now();
    final since = switch (_activityPeriod) {
      'Last 30 days' => now.subtract(const Duration(days: 30)),
      'Last 6 months' => DateTime(now.year, now.month - 6, now.day),
      _ => null,
    };
    bool isInRange(Map<String, dynamic> row) {
      if (since == null) return true;
      final date = DateTime.tryParse('${_activityDate(row)}');
      return date != null && !date.isBefore(since) && !date.isAfter(now);
    }

    final matching = _orderedActivity
        .where(
          (row) =>
              (_filter == 'All' || _activityStatus(row) == _filter) &&
              isInRange(row) &&
              _matches(_activityQuery, [
                row['event']?['title'],
                row['event']?['organization_name'],
                row['event']?['location'],
              ]),
        )
        .toList();
    const pageSize = 6;
    final start = matching.isEmpty
        ? 0
        : _activityPage.clamp(0, (matching.length - 1) ~/ pageSize) * pageSize;
    final rows = matching.skip(start).take(pageSize).toList();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: 18,
      children: [
        ResidentProfileIntro(
          title: 'Activity History & Bayanihan Ledger',
          description:
              'Review your civic participation, event check-ins, and recorded Bayanihan hours.',
          action: FilledButton.icon(
            onPressed: matching.isEmpty || _exportingLedger
                ? null
                : () => _exportLedger(matching),
            icon: const Icon(Icons.download_outlined),
            label: const Text('Export Activity Ledger (PDF)'),
          ),
        ),
        ResidentProfileGrid(
          maxColumns: 3,
          minimumWidth: 175,
          children: [
            ResidentProfileMetric(
              'Total Bayanihan hours',
              _hours(_totalMinutes),
              Icons.schedule,
            ),
            ResidentProfileMetric(
              'Completed events',
              '$_completedCount',
              Icons.event_available_outlined,
            ),
            ResidentProfileMetric(
              'Verified check-outs',
              _checkIns.isEmpty
                  ? '—'
                  : '${(100 * _completedCount / _checkIns.length).round()}%',
              Icons.verified_outlined,
              gold: true,
            ),
          ],
        ),
        _filterBar([
          _search(
            'Search event, organizer, or location',
            (value) => setState(() {
              _activityQuery = value;
              _activityPage = 0;
            }),
            value: _activityQuery,
          ),
          _select(
            'Status',
            _filter,
            const ['All', 'Completed', 'Checked in', 'Registered', 'Cancelled'],
            (value) => setState(() {
              _filter = value;
              _activityPage = 0;
            }),
          ),
          _select(
            'Date range',
            _activityPeriod,
            const ['All time', 'Last 30 days', 'Last 6 months'],
            (value) => setState(() {
              _activityPeriod = value;
              _activityPage = 0;
            }),
          ),
        ]),
        ResidentProfilePanel(
          padding: EdgeInsets.zero,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (rows.isEmpty)
                const Padding(
                  padding: EdgeInsets.all(20),
                  child: Text('No activity matches these filters.'),
                )
              else
                LayoutBuilder(
                  builder: (context, constraints) => constraints.maxWidth < 690
                      ? Padding(
                          padding: const EdgeInsets.all(12),
                          child: Column(
                            spacing: 8,
                            children: [
                              for (final row in rows)
                                Column(
                                  crossAxisAlignment:
                                      CrossAxisAlignment.stretch,
                                  spacing: 4,
                                  children: [
                                    _activityTile(row),
                                    Padding(
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 10,
                                      ),
                                      child: Text(
                                        [
                                              _eventTime(row),
                                              _text(
                                                row['event']?['location'],
                                                '',
                                              ),
                                              _hours(
                                                _checkedMinutes(
                                                  _verifiedCheckIn(row),
                                                ),
                                              ),
                                            ]
                                            .where((value) => value.isNotEmpty)
                                            .join(' · '),
                                        style: TextStyle(
                                          fontSize: 12,
                                          color: profileMuted(context),
                                        ),
                                      ),
                                    ),
                                  ],
                                ),
                            ],
                          ),
                        )
                      : Table(
                          columnWidths: const {
                            0: FlexColumnWidth(2.4),
                            1: FlexColumnWidth(1.25),
                            2: FlexColumnWidth(1.35),
                            3: FlexColumnWidth(),
                            4: FlexColumnWidth(1.15),
                          },
                          defaultVerticalAlignment:
                              TableCellVerticalAlignment.middle,
                          border: TableBorder(
                            horizontalInside: BorderSide(
                              color: profileBorder(context),
                            ),
                          ),
                          children: [
                            TableRow(
                              decoration: BoxDecoration(
                                color: profileLow(context),
                              ),
                              children: [
                                for (final title in [
                                  'Event & organizer',
                                  'Date & time',
                                  'Location',
                                  'Hours',
                                  'Status',
                                ])
                                  _cell(
                                    Text(
                                      title.toUpperCase(),
                                      style: const TextStyle(
                                        fontSize: 11,
                                        fontWeight: FontWeight.w700,
                                      ),
                                    ),
                                  ),
                              ],
                            ),
                            for (final row in rows)
                              TableRow(
                                children: [
                                  _cell(
                                    _summary(
                                      _text(
                                        row['event']?['title'],
                                        'Event record',
                                      ),
                                      _text(
                                        row['event']?['organization_name'],
                                        '',
                                      ),
                                    ),
                                  ),
                                  _cell(
                                    _summary(
                                      _date(_activityDate(row)),
                                      _eventTime(row),
                                    ),
                                  ),
                                  _cell(
                                    Text(_text(row['event']?['location'], '—')),
                                  ),
                                  _cell(
                                    Text(
                                      _hours(
                                        _checkedMinutes(_verifiedCheckIn(row)),
                                      ),
                                    ),
                                  ),
                                  _cell(
                                    Align(
                                      alignment: Alignment.centerLeft,
                                      child: ResidentProfileBadge(
                                        _activityStatus(row),
                                        gold:
                                            _activityStatus(row) != 'Completed',
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                          ],
                        ),
                ),
              DecoratedBox(
                decoration: BoxDecoration(color: profileLow(context)),
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 14,
                    vertical: 6,
                  ),
                  child: Wrap(
                    alignment: WrapAlignment.spaceBetween,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    runSpacing: 6,
                    children: [
                      Text(
                        rows.isEmpty
                            ? '0 activities'
                            : 'Showing ${start + 1}–${start + rows.length} of ${matching.length} activities',
                      ),
                      Wrap(
                        spacing: 8,
                        children: [
                          OutlinedButton(
                            onPressed: start == 0
                                ? null
                                : () => setState(
                                    () => _activityPage = start ~/ pageSize - 1,
                                  ),
                            child: const Text('Previous'),
                          ),
                          OutlinedButton(
                            onPressed: start + pageSize >= matching.length
                                ? null
                                : () => setState(
                                    () => _activityPage = start ~/ pageSize + 1,
                                  ),
                            child: const Text('Next'),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _cell(Widget child) => Padding(
    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 14),
    child: child,
  );

  Widget _reviewsPanel() => FutureBuilder<List<List<Map<String, dynamic>>>?>(
    future: _reviews,
    builder: (context, snapshot) {
      if (snapshot.connectionState != ConnectionState.done) {
        return const LinearProgressIndicator(
          semanticsLabel: 'Loading your reviews',
        );
      }
      if (!snapshot.hasData) {
        return ResidentProfilePanel(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text('Reviews are currently unavailable.'),
              TextButton(
                onPressed: () => setState(() => _reviews = _loadReviews()),
                child: const Text('Try again'),
              ),
            ],
          ),
        );
      }
      final [events, organizations] = snapshot.requireData!;
      final pending = <(bool, String, String, String, String)>[
        for (final row in attendance)
          if (_verifiedCheckIn(row) != null &&
              (DateTime.tryParse(
                    '${row['event']?['ends_at']}',
                  )?.isBefore(DateTime.now()) ??
                  false) &&
              !events.any((review) => review['event_id'] == row['event_id']))
            (
              false,
              '${row['event_id']}',
              _text(row['event']?['title'], 'Event'),
              [
                _text(row['event']?['organization_name'], ''),
                _text(row['event']?['location'], ''),
              ].where((text) => text.isNotEmpty).join(' · '),
              _date(_activityDate(row)),
            ),
        for (final row in _memberships)
          if ('${row['role']}'.toLowerCase() == 'member' &&
              row['organization'] != null &&
              !organizations.any(
                (review) => review['organization_id'] == row['organization_id'],
              ))
            (
              true,
              '${row['organization_id']}',
              _text(row['organization']?['name'], 'Organization'),
              'Approved membership',
              _date(row['reviewed_at']),
            ),
      ];
      final submitted = [
        for (final review in events)
          (
            true,
            review,
            attendance
                    .where((event) => event['event_id'] == review['event_id'])
                    .firstOrNull?['event']
                as Map?,
          ),
        for (final review in organizations)
          (
            false,
            review,
            _memberships
                    .where(
                      (member) =>
                          member['organization_id'] ==
                          review['organization_id'],
                    )
                    .firstOrNull?['organization']
                as Map?,
          ),
      ];
      final score = submitted.isEmpty
          ? null
          : submitted.fold<int>(
                  0,
                  (sum, review) => sum + (review.$2['rating'] as int),
                ) /
                submitted.length;
      final filtered =
          submitted.where((entry) {
            final (event, review, target) = entry;
            return (_reviewRating == 'All ratings' ||
                    _reviewRating == '${review['rating']} stars') &&
                _matches(_reviewQuery, [
                  target?[event ? 'title' : 'name'],
                  target?['organization_name'],
                  review[event ? 'feedback' : 'comment'],
                ]);
          }).toList()..sort((a, b) {
            if (_reviewSort == 'Highest rated') {
              final compare = (b.$2['rating'] as int).compareTo(
                a.$2['rating'] as int,
              );
              if (compare != 0) return compare;
            }
            return '${b.$2['created_at']}'.compareTo('${a.$2['created_at']}');
          });
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: 18,
        children: [
          ResidentProfileIntro(
            title: 'Ratings & Reviews',
            description:
                'Your feedback on completed civic events and organizations you have joined.',
            action: ResidentProfileBadge(
              '${submitted.length} reviews submitted',
            ),
          ),
          ResidentProfileGrid(
            maxColumns: 3,
            minimumWidth: 168,
            children: [
              ResidentProfileMetric(
                'Events reviewed',
                '${events.length}',
                Icons.star_border,
              ),
              ResidentProfileMetric(
                'Pending feedback',
                '${pending.length}',
                Icons.rate_review_outlined,
                gold: true,
              ),
              ResidentProfileMetric(
                'Average rating given',
                score == null ? '—' : '${score.toStringAsFixed(1)} / 5',
                Icons.star_rate_rounded,
              ),
            ],
          ),
          Row(
            children: [
              Expanded(child: _title('Pending Feedback Opportunities')),
              ResidentProfileBadge(
                '${pending.length} awaiting review',
                gold: true,
              ),
            ],
          ),
          if (pending.isEmpty)
            const ResidentProfilePanel(
              child: Text('No reviews are waiting for you.'),
            )
          else
            ResidentProfileGrid(
              maxColumns: 2,
              minimumWidth: 280,
              children: [
                for (final (org, id, label, description, date) in pending)
                  ResidentProfilePanel(
                    accent: profileGold,
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      spacing: 9,
                      children: [
                        Wrap(
                          alignment: WrapAlignment.spaceBetween,
                          runSpacing: 6,
                          children: [
                            const ResidentProfileBadge(
                              'Awaiting review',
                              gold: true,
                            ),
                            if (date.isNotEmpty)
                              Text(
                                date,
                                style: TextStyle(
                                  color: profileMuted(context),
                                  fontSize: 12,
                                ),
                              ),
                          ],
                        ),
                        _summary(label, description),
                        const Divider(),
                        Align(
                          alignment: Alignment.centerRight,
                          child: FilledButton.icon(
                            onPressed: _submittingReview
                                ? null
                                : () => _rate(org, id, label),
                            icon: const Icon(Icons.edit_note, size: 18),
                            label: const Text('Write Review'),
                          ),
                        ),
                      ],
                    ),
                  ),
              ],
            ),
          const SizedBox(height: 1),
          _title('Submitted Reviews & Ratings'),
          if (submitted.isNotEmpty)
            _filterBar([
              _search(
                'Search events or organizations',
                (value) => setState(() => _reviewQuery = value),
                value: _reviewQuery,
              ),
              _select('Rating', _reviewRating, [
                'All ratings',
                for (var stars = 5; stars > 0; stars--) '$stars stars',
              ], (value) => setState(() => _reviewRating = value)),
              _select('Sort by', _reviewSort, const [
                'Most recent',
                'Highest rated',
              ], (value) => setState(() => _reviewSort = value)),
            ]),
          if (filtered.isEmpty)
            ResidentProfilePanel(
              child: Text(
                submitted.isEmpty
                    ? 'You have not submitted a review yet.'
                    : 'No submitted reviews match these filters.',
              ),
            ),
          for (final (event, review, target) in filtered)
            _submittedReview(event, review, target),
        ],
      );
    },
  );

  Widget _submittedReview(
    bool event,
    Map<String, dynamic> review,
    Map? target,
  ) {
    final label = _text(
      target?[event ? 'title' : 'name'],
      event ? 'Event review' : 'Organization review',
    );
    final comment = _text(review[event ? 'feedback' : 'comment'], '');
    final rating = review['rating'] as int;
    return ResidentProfilePanel(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        spacing: 12,
        children: [
          ResidentProfileColumns(
            breakpoint: 430,
            primary: _summary(
              label,
              [
                _text(target?[event ? 'organization_name' : 'category'], ''),
                _date(review['created_at']),
              ].where((value) => value.isNotEmpty).join(' · '),
            ),
            secondary: Align(
              alignment: Alignment.centerRight,
              child: Semantics(
                label: '$rating out of 5',
                child: Wrap(
                  spacing: 2,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    for (int star = 1; star <= 5; star++)
                      Icon(
                        star <= rating ? Icons.star : Icons.star_border,
                        color: const Color(0xFFBE8100),
                        size: 19,
                      ),
                    Padding(
                      padding: const EdgeInsets.only(left: 6),
                      child: Text('$rating / 5'),
                    ),
                  ],
                ),
              ),
            ),
          ),
          if (comment.isNotEmpty) Text(comment),
          const Divider(height: 1),
          Row(
            children: [
              Expanded(
                child: Align(
                  alignment: Alignment.centerLeft,
                  child: ResidentProfileBadge(event ? 'Event' : 'Organization'),
                ),
              ),
              if (!event &&
                  target != null &&
                  _memberships.any(
                    (row) =>
                        row['organization_id'] == review['organization_id'] &&
                        '${row['role']}'.toLowerCase() == 'member',
                  ))
                OutlinedButton.icon(
                  onPressed: _submittingReview
                      ? null
                      : () => _rate(
                          true,
                          '${review['organization_id']}',
                          label,
                          initialRating: rating,
                          initialComment: comment,
                        ),
                  icon: const Icon(Icons.edit_outlined, size: 17),
                  label: const Text('Edit Review'),
                ),
            ],
          ),
        ],
      ),
    );
  }

  Future<void> _rate(
    bool organization,
    String id,
    String title, {
    int? initialRating,
    String initialComment = '',
  }) async {
    var comment = initialComment;
    int score = initialRating ?? 0;
    final result = await showDialog<(int, String)>(
      context: context,
      builder: (dialog) => StatefulBuilder(
        builder: (context, setDialogState) => AlertDialog(
          scrollable: true,
          title: Text(
            initialRating == null ? 'Review $title' : 'Edit review for $title',
          ),
          content: SizedBox(
            width: 360,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Wrap(
                  children: [
                    for (int stars = 1; stars <= 5; stars++)
                      IconButton(
                        tooltip: '$stars out of 5',
                        isSelected: stars <= score,
                        onPressed: () => setDialogState(() => score = stars),
                        icon: const Icon(
                          Icons.star_border,
                          color: Color(0xFFBE8100),
                        ),
                        selectedIcon: const Icon(
                          Icons.star,
                          color: Color(0xFFBE8100),
                        ),
                      ),
                  ],
                ),
                TextFormField(
                  initialValue: initialComment,
                  onChanged: (value) => comment = value,
                  maxLength: organization ? 1200 : 2000,
                  maxLines: 3,
                  decoration: const InputDecoration(
                    labelText: 'Feedback (optional)',
                    border: OutlineInputBorder(),
                  ),
                ),
              ],
            ),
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
              child: Text(
                initialRating == null ? 'Submit Feedback' : 'Save Review',
              ),
            ),
          ],
        ),
      ),
    );
    if (!mounted || result == null || _submittingReview) return;
    setState(() => _submittingReview = true);
    try {
      await repo.submitReview(
        organization: organization,
        id: id,
        rating: result.$1,
        comment: result.$2,
        editing: initialRating != null,
      );
      if (!mounted) return;
      setState(() => _reviews = _loadReviews());
      _toast(initialRating == null ? 'Review submitted.' : 'Review updated.');
    } catch (_) {
      _toast(
        'Could not save the review. Check your connection and review eligibility.',
      );
    } finally {
      if (mounted) setState(() => _submittingReview = false);
    }
  }

  List<String> _personalTags(String key) =>
      (privateData?[key] as List? ?? const [])
          .map((item) => item.toString())
          .toList();

  Future<void> _editInformation() async {
    final form = GlobalKey<FormState>();
    final values = <String, String>{
      'mobile_number': _text(privateData?['mobile_number'], ''),
      'street_address': _text(privateData?['street_address'], ''),
      'skills': _personalTags('skills').join(', '),
      'interests': _personalTags('interests').join(', '),
    };
    final changes = await showDialog<Map<String, dynamic>>(
      context: context,
      builder: (dialog) => AlertDialog(
        scrollable: true,
        title: const Text('Edit Information'),
        content: SizedBox(
          width: 410,
          child: Form(
            key: form,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              spacing: 12,
              children: [
                for (final (key, label, limit) in const [
                  ('mobile_number', 'Mobile number', 24),
                  ('street_address', 'Street address', 200),
                  ('skills', 'Skills (comma separated)', 300),
                  ('interests', 'Community interests (comma separated)', 300),
                ])
                  TextFormField(
                    initialValue: values[key],
                    keyboardType: key == 'mobile_number'
                        ? TextInputType.phone
                        : TextInputType.text,
                    maxLength: limit,
                    decoration: InputDecoration(
                      labelText: label,
                      border: const OutlineInputBorder(),
                      counterText: '',
                    ),
                    onChanged: (value) => values[key] = value,
                    validator: (value) {
                      final phone = (value ?? '').replaceAll(
                        RegExp(r'[ ().-]'),
                        '',
                      );
                      if (key == 'mobile_number' &&
                          phone.isNotEmpty &&
                          !RegExp(r'^\+?\d{7,15}$').hasMatch(phone)) {
                        return 'Enter a valid phone number';
                      }
                      return null;
                    },
                  ),
              ],
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialog),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () {
              if (!form.currentState!.validate()) return;
              final changes = <String, dynamic>{};
              for (final entry in values.entries) {
                final original =
                    entry.key == 'skills' || entry.key == 'interests'
                    ? _personalTags(entry.key).join(', ')
                    : _text(privateData?[entry.key], '');
                final value = entry.value.trim();
                if (value == original) continue;
                changes[entry.key] = switch (entry.key) {
                  'skills' || 'interests' =>
                    value
                        .split(',')
                        .map((item) => item.trim())
                        .where((item) => item.isNotEmpty)
                        .toSet()
                        .toList(),
                  _ => value.isEmpty ? null : value,
                };
              }
              Navigator.pop(dialog, changes);
            },
            child: const Text('Save information'),
          ),
        ],
      ),
    );
    if (!mounted || changes == null || changes.isEmpty) return;
    setState(() => saving = true);
    try {
      await repo.savePersonalDetails(changes);
      await _load();
      _toast('Personal information updated.');
    } catch (_) {
      _toast(
        'Could not save your information. Check your connection and try again.',
      );
    } finally {
      if (mounted) setState(() => saving = false);
    }
  }

  Widget _personal() {
    final user = repo.db.auth.currentUser;
    final tags = {..._personalTags('skills'), ..._personalTags('interests')};
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: 20,
      children: [
        ResidentProfileIntro(
          title: 'Personal & Residency Information',
          description: 'Your resident account information and contact details.',
          action: FilledButton.icon(
            onPressed: saving || privateData == null ? null : _editInformation,
            icon: const Icon(Icons.edit_outlined),
            label: const Text('Edit Information'),
          ),
        ),
        ResidentProfileColumns(
          primary: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: 18,
            children: [
              _section(
                'Basic Identity',
                _fields([
                  ('Full name', privateData?['full_name'] ?? name),
                  ('Date of birth', _birthDate),
                  ('Gender', privateData?['gender']),
                  (
                    'Identity verification',
                    verified ? 'Verified' : 'Incomplete',
                  ),
                ]),
                action: ResidentProfileBadge(
                  verified ? 'Tier 2 verified' : 'Tier 1',
                  gold: !verified,
                ),
              ),
              _section(
                'Residency & Contact Details',
                _fields([
                  ('Residential address', _address),
                  ('Barangay', privateData?['barangay']),
                  ('Mobile number', privateData?['mobile_number']),
                  ('Email address', user?.email),
                ]),
              ),
            ],
          ),
          secondary: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: 18,
            children: [
              _section(
                'Skills, Causes & Community Interests',
                tags.isEmpty
                    ? const Text(
                        'Add your skills and interests using Edit Information.',
                      )
                    : Wrap(
                        spacing: 8,
                        runSpacing: 6,
                        children: [
                          for (final tag in tags) ResidentProfileBadge(tag),
                        ],
                      ),
              ),
              _section(
                'Data Privacy',
                Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  spacing: 8,
                  children: [
                    const Text(
                      'Your contact information and residency details are private. Manage your account preferences in Settings.',
                    ),
                    TextButton.icon(
                      onPressed: () => context.push('/resident/settings'),
                      icon: const Icon(Icons.shield_outlined),
                      label: const Text('Account Settings'),
                    ),
                  ],
                ),
                gold: true,
              ),
            ],
          ),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) => DefaultTabController(
    length: 5,
    initialIndex: widget.showCertificates ? 1 : 0,
    child: Scaffold(
      backgroundColor: Theme.of(context).brightness == Brightness.light
          ? profileBackdrop
          : null,
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          KaisaAdaptiveContent(
            verticalPadding: 0,
            child: const TabBar(
              isScrollable: true,
              tabAlignment: TabAlignment.start,
              tabs: [
                Tab(text: 'Overview'),
                Tab(text: 'My Certificates'),
                Tab(text: 'Activity History'),
                Tab(text: 'Ratings & Reviews'),
                Tab(text: 'Personal Information'),
              ],
            ),
          ),
          Expanded(
            child: TabBarView(
              children: [
                for (final (index, buildTab) in [
                  _overview,
                  _certificates,
                  _activity,
                  _reviewsPanel,
                  _personal,
                ].indexed)
                  Builder(
                    builder: (tabContext) => RefreshIndicator(
                      onRefresh: () async {
                        setState(() {
                          _reviews = _loadReviews();
                          _workspaces = _loadWorkspaces();
                        });
                        await _load();
                      },
                      child: ListView(
                        key: PageStorageKey('resident-profile-$index'),
                        physics: const AlwaysScrollableScrollPhysics(),
                        children: [
                          KaisaAdaptiveContent(
                            verticalPadding: 24,
                            child: loading
                                ? const LinearProgressIndicator(
                                    semanticsLabel: 'Loading resident profile',
                                  )
                                : error != null
                                ? ResidentProfilePanel(
                                    child: Column(
                                      children: [
                                        const Text(
                                          'Your resident profile could not be loaded.',
                                        ),
                                        TextButton(
                                          onPressed: _load,
                                          child: const Text('Try again'),
                                        ),
                                      ],
                                    ),
                                  )
                                : buildTab(),
                          ),
                        ],
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ],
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
        return const Center(
          child: Padding(
            padding: EdgeInsets.all(8),
            child: Text(
              'Preview unavailable. The PDF is still downloadable.',
              textAlign: TextAlign.center,
            ),
          ),
        );
      }
      final bytes = snapshot.data;
      if (bytes == null) {
        return const Center(
          child: CircularProgressIndicator(
            semanticsLabel: 'Loading certificate image',
            strokeWidth: 2,
          ),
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
