import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import '../../../core/services/database_reconciler.dart';
import 'package:go_router/go_router.dart';
import '../../../shared/organization/kaisa_organization_access.dart';
import '../widgets/kaisa_resident_design.dart';
import '../widgets/kaisa_notification_card.dart';
import '../widgets/resident_collection_page.dart';
import 'kaisa_notification_repository.dart';

class NotificationsPage extends StatefulWidget {
  const NotificationsPage({super.key});
  @override
  State<NotificationsPage> createState() => _NotificationsPageState();
}

class _NotificationsPageState extends State<NotificationsPage> {
  final _repo = KaisaNotificationRepository();
  final _items = <KaisaNotification>[];
  String? _expanded, _kind, _error;
  bool _loading = true, _busy = false, _more = true, _unreadOnly = false;
  int _generation = 0;
  int? _unread;
  DatabaseReconciler? _sync;

  @override
  void initState() {
    super.initState();
    _load();
    final client = Supabase.instance.client;
    final user = client.auth.currentUser;
    if (user != null) {
      _sync = DatabaseReconciler(
        client: client,
        tables: {
          'kaisa_notifications': PostgresChangeFilter(
            type: PostgresChangeFilterType.eq,
            column: 'recipient_id',
            value: user.id,
          ),
        },
        refresh: () async {
          await _load();
        },
        visible: () => mounted && ModalRoute.isCurrentOf(context) != false,
      );
    }
  }

  @override
  void dispose() {
    _sync?.dispose();
    super.dispose();
  }

  Future<void> _load({bool append = false}) async {
    final token = ++_generation;
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final rows = await _repo.fetch(
        offset: append ? _items.length : 0,
        unreadOnly: _unreadOnly,
        kind: _kind,
      );
      final count = await _repo.unreadCount();
      if (!mounted || token != _generation) return;
      setState(() {
        if (!append) _items.clear();
        _items.addAll(rows);
        _more = rows.length == 50;
        _unread = count;
        _loading = false;
      });
    } catch (e) {
      if (!mounted || token != _generation) return;
      setState(() {
        _error = 'Could not load notifications. Please retry.';
        _loading = false;
      });
    }
  }

  void _message(String message) => ScaffoldMessenger.of(
    context,
  ).showSnackBar(SnackBar(content: Text(message)));
  Future<void> _change(
    Future<void> Function() action, {
    bool reload = true,
  }) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      await action();
      if (mounted && reload) await _load();
    } catch (_) {
      if (mounted)
        _message('Unable to update notifications. Please try again.');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _open(KaisaNotification n) async {
    final uri = Uri.tryParse(n.targetPath);
    const allowed = {
      '/resident/feed',
      '/resident/events',
      '/resident/my-events',
      '/resident/organizations',
      '/resident/my-organizations',
      '/resident/verification-status',
      '/resident/profile',
      '/resident/home',
    };
    final message =
        uri != null &&
        RegExp(r'^/resident/messages/[0-9a-fA-F-]{36}$').hasMatch(uri.path);
    final organization =
        uri != null &&
        uri.path == '/resident/organization-details' &&
        RegExp(
          r'^[0-9a-fA-F]{8}(-[0-9a-fA-F]{4}){3}-[0-9a-fA-F]{12}$',
        ).hasMatch(uri.queryParameters['organization'] ?? '');
    final invitation =
        uri != null && KaisaStaffInvitationLink.invitationId(uri) != null;
    if (uri == null ||
        uri.hasScheme ||
        uri.hasAuthority ||
        (!allowed.contains(uri.path) &&
            !message &&
            !organization &&
            !invitation)) {
      _message('The related page is unavailable.');
      return;
    }
    if (_busy) return;
    setState(() => _busy = true);
    try {
      if (!n.isRead) await _repo.markRead(n.id);
      if (mounted) {
        await context.push(n.targetPath);
        if (mounted) await _load();
      }
    } catch (_) {
      if (mounted) _message('Unable to open the related page.');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _delete(KaisaNotification n) async {
    final yes = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(
          'Remove notification?',
          style: KaisaTypography.heading(const TextStyle(fontSize: 22)),
        ),
        content: const Text(
          'This removes only the notification, not the event or registration.',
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
    if (yes == true && mounted) await _change(() => _repo.delete(n.id));
  }

  void _filter({bool? unreadOnly, String? category}) {
    setState(() {
      if (unreadOnly != null) {
        _unreadOnly = unreadOnly;
      } else {
        _kind = category == 'all' ? null : category;
      }
      _expanded = null;
    });
    _load();
  }

  @override
  Widget build(BuildContext context) => ResidentCollectionPage(
    title: 'Notifications',
    description: _unread == null
        ? 'Updates about your events, memberships, and account.'
        : '$_unread unread ${_unread == 1 ? 'notification' : 'notifications'}',
    maxWidth: 960,
    onRefresh: () => _load(),
    actions: [
      FilledButton.tonalIcon(
        onPressed: _busy || (_unread ?? 0) == 0
            ? null
            : () => _change(_repo.markAllRead),
        icon: const Icon(Icons.done_all),
        label: const Text('Mark all as read'),
      ),
      IconButton(
        tooltip: 'Refresh notifications',
        onPressed: _busy || _loading ? null : () => _load(),
        icon: const Icon(Icons.refresh_rounded),
      ),
    ],
    children: [
      KaisaResidentCard(
        padding: const EdgeInsets.all(12),
        child: Wrap(
          spacing: 16,
          runSpacing: 12,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            Wrap(
              spacing: 8,
              children: [
                ChoiceChip(
                  label: const Text('All'),
                  selected: !_unreadOnly,
                  onSelected: _busy ? null : (_) => _filter(unreadOnly: false),
                ),
                ChoiceChip(
                  label: const Text('Unread'),
                  selected: _unreadOnly,
                  onSelected: _busy ? null : (_) => _filter(unreadOnly: true),
                ),
              ],
            ),
            ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 240),
              child: DropdownButtonFormField<String>(
                initialValue: _kind ?? 'all',
                isExpanded: true,
                decoration: const InputDecoration(labelText: 'Category'),
                items: [
                  for (final (value, label) in const [
                    ('all', 'All categories'),
                    ('event', 'Events'),
                    ('organization', 'Organizations'),
                    ('verification', 'Verification'),
                    ('like', 'Likes'),
                    ('comment', 'Comments'),
                    ('message', 'Messages'),
                    ('certificate', 'Certificates'),
                  ])
                    DropdownMenuItem(value: value, child: Text(label)),
                ],
                onChanged: _busy
                    ? null
                    : (value) {
                        if (value != null) _filter(category: value);
                      },
              ),
            ),
          ],
        ),
      ),
      const SizedBox(height: 16),
      if (_loading)
        const LinearProgressIndicator(semanticsLabel: 'Loading notifications'),
      if (_error != null)
        ResidentCollectionNotice(
          icon: Icons.error_outline,
          title: _error!,
          action: TextButton(
            onPressed: () => _load(),
            child: const Text('Try again'),
          ),
        )
      else if (!_loading && _items.isEmpty)
        ResidentCollectionNotice(
          icon: Icons.notifications_none_rounded,
          title: _unreadOnly
              ? 'No unread notifications'
              : 'No notifications here',
          message: _unreadOnly ? null : 'New updates will appear here.',
        )
      else ...[
        for (final notification in _items)
          Padding(
            padding: const EdgeInsets.only(bottom: 12),
            child: KaisaNotificationCard(
              key: ValueKey(notification.id),
              notification: notification,
              expanded: _expanded == notification.id,
              busy: _busy || _loading,
              onExpand: () => setState(
                () => _expanded = _expanded == notification.id
                    ? null
                    : notification.id,
              ),
              onRead: () => _change(() => _repo.markRead(notification.id)),
              onOpen: () => _open(notification),
              onDelete: () => _delete(notification),
            ),
          ),
        if (_more && !_loading && _items.isNotEmpty)
          Align(
            alignment: AlignmentDirectional.center,
            child: OutlinedButton(
              onPressed: _busy ? null : () => _load(append: true),
              child: const Text('Load more'),
            ),
          ),
      ],
    ],
  );
}
