import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../../core/services/kaisa_pdf_report.dart';

typedef _Review = Map<String, dynamic>;
typedef _ReviewPage = ({List<_Review> items, int total});

class OrgFeedbackReviews extends StatefulWidget {
  const OrgFeedbackReviews({
    super.key,
    required this.client,
    required this.organizationId,
    required this.from,
    required this.to,
    required this.eventId,
    required this.canShowNames,
  });

  final SupabaseClient client;
  final String organizationId, from, to;
  final String? eventId;
  final bool canShowNames;

  @override
  State<OrgFeedbackReviews> createState() => _OrgFeedbackReviewsState();
}

class _OrgFeedbackReviewsState extends State<OrgFeedbackReviews> {
  Future<String?>? _organizationName;
  String? _orgName;

  Future<String?> _loadOrganizationName() async {
    try {
      final row = await widget.client
          .from('kaisa_organizations')
          .select('name')
          .eq('id', widget.organizationId)
          .maybeSingle();
      return row?['name'] as String?;
    } catch (_) {
      return null;
    }
  }

  Future<_ReviewPage> _load(int offset, int limit) async {
    final client = widget.client;
    final user = client.auth.currentUser?.id;
    final result = await client.rpc<Map<String, dynamic>>(
      'kaisa_org_feedback_reviews_v1',
      params: {
        'p_organization_id': widget.organizationId,
        'p_from': widget.from,
        'p_to': widget.to,
        'p_event_id': widget.eventId,
        'p_limit': limit,
        'p_offset': offset,
      },
    );
    if (!mounted || user != client.auth.currentUser?.id) {
      throw StateError('Review access changed');
    }
    final items = (result['items'] as List).map((entry) {
      final item = _Review.from(entry as Map);
      if (!widget.canShowNames) item['reviewer_name'] = 'Name restricted';
      return item;
    }).toList();
    if (items.any((item) => item['source'] == 'Organization')) {
      _orgName = await (_organizationName ??= _loadOrganizationName());
    }
    if (!mounted || user != client.auth.currentUser?.id) {
      throw StateError('Review access changed');
    }
    return (items: items, total: (result['total'] as num).toInt());
  }

  String _name(_Review item) =>
      _text(item['reviewer_name'], 'Name unavailable');

  String _source(_Review item) => item['source'] == 'Organization'
      ? _text(_orgName, 'Organization name unavailable')
      : _text(item['event'], 'Event name unavailable');

  String _text(Object? value, String fallback) {
    final text = value?.toString().trim() ?? '';
    return text.isEmpty ? fallback : text;
  }

  String _date(_Review item) {
    final stamp = DateTime.tryParse(item['created_at']?.toString() ?? '');
    if (stamp == null) return 'Submission time unavailable';
    return '${KaisaPdfReport.date(stamp, withTime: true)} PHT';
  }

  String _comment(_Review review) =>
      _text(review['comment'], 'No written comment provided.');

  Widget _rating(_Review item) {
    final count = (item['rating'] as num?)?.toInt();
    if (count == null || count < 1 || count > 5) {
      return const Text('Rating unavailable');
    }
    return Semantics(
      label: '$count out of 5 stars',
      child: ExcludeSemantics(
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            for (var i = 0; i < 5; i++)
              Icon(
                i < count ? Icons.star : Icons.star_border,
                color: const Color(0xFFFDBC19),
                size: 18,
              ),
          ],
        ),
      ),
    );
  }

  Future<void> _details(BuildContext context, _Review item) => showDialog<void>(
    context: context,
    builder: (dialog) => AlertDialog(
      scrollable: true,
      title: Text(_name(item)),
      content: SizedBox(
        width: 520,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            _rating(item),
            const SizedBox(height: 12),
            Text(_source(item), style: Theme.of(dialog).textTheme.titleSmall),
            Text(_date(item)),
            const Divider(height: 24),
            SelectableText(_comment(item)),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(dialog),
          child: const Text('Close'),
        ),
      ],
    ),
  );

  Widget _item(BuildContext context, _Review item) {
    final theme = Theme.of(context);
    return Card(
      margin: EdgeInsets.zero,
      color: theme.colorScheme.surfaceContainerLow,
      elevation: 0,
      child: InkWell(
        borderRadius: BorderRadius.circular(12),
        onTap: () => _details(context, item),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Wrap(
                alignment: WrapAlignment.spaceBetween,
                crossAxisAlignment: WrapCrossAlignment.center,
                runSpacing: 6,
                spacing: 10,
                children: [
                  Text(_name(item), style: theme.textTheme.titleSmall),
                  _rating(item),
                ],
              ),
              const SizedBox(height: 4),
              Text(
                '${_source(item)} · ${_date(item)}',
                style: theme.textTheme.bodySmall,
              ),
              const SizedBox(height: 6),
              Text(
                _comment(item),
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
              ),
              Align(
                alignment: AlignmentDirectional.centerEnd,
                child: OutlinedButton(
                  onPressed: () => _details(context, item),
                  child: const Text('View Details'),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  void _viewAll() => showDialog<void>(
    context: context,
    builder: (dialog) => Dialog(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 660, maxHeight: 700),
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text(
                      'All Reviews',
                      style: Theme.of(dialog).textTheme.titleLarge,
                    ),
                  ),
                  IconButton(
                    tooltip: 'Close',
                    onPressed: () => Navigator.pop(dialog),
                    icon: const Icon(Icons.close),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              Expanded(
                child: _ReviewList(
                  load: _load,
                  buildItem: _item,
                  paginated: true,
                ),
              ),
            ],
          ),
        ),
      ),
    ),
  );

  @override
  Widget build(BuildContext context) =>
      _ReviewList(load: _load, buildItem: _item, onViewAll: _viewAll);
}

class _ReviewList extends StatefulWidget {
  const _ReviewList({
    required this.load,
    required this.buildItem,
    this.onViewAll,
    this.paginated = false,
  });

  final Future<_ReviewPage> Function(int, int) load;
  final Widget Function(BuildContext, _Review) buildItem;
  final VoidCallback? onViewAll;
  final bool paginated;

  @override
  State<_ReviewList> createState() => _ReviewListState();
}

class _ReviewListState extends State<_ReviewList> {
  int _offset = 0;
  int get _limit => widget.paginated ? 10 : 5;
  late Future<_ReviewPage> _future = widget.load(_offset, _limit);

  void _go(int offset) => setState(() {
    _offset = offset;
    _future = widget.load(_offset, _limit);
  });

  @override
  Widget build(BuildContext context) => FutureBuilder<_ReviewPage>(
    future: _future,
    builder: (context, snapshot) {
      if (snapshot.connectionState != ConnectionState.done) {
        return const Center(
          child: Padding(
            padding: EdgeInsets.all(16),
            child: CircularProgressIndicator(semanticsLabel: 'Loading reviews'),
          ),
        );
      }
      if (snapshot.hasError) {
        final error = snapshot.error;
        final denied = error is PostgrestException && error.code == '42501';
        return Wrap(
          spacing: 8,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            Text(
              denied
                  ? 'Your role cannot view these reviews.'
                  : 'Unable to load reviews.',
            ),
            OutlinedButton(
              onPressed: () => _go(_offset),
              child: const Text('Retry'),
            ),
          ],
        );
      }
      final page = snapshot.requireData;
      final rows = [
        if (page.items.isEmpty)
          const Padding(
            padding: EdgeInsets.symmetric(vertical: 16),
            child: Text('No reviews in this selection.'),
          ),
        for (final item in page.items)
          Padding(
            padding: const EdgeInsets.only(bottom: 10),
            child: widget.buildItem(context, item),
          ),
      ];
      if (!widget.paginated) {
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            ...rows,
            if (page.total > 0)
              Align(
                alignment: AlignmentDirectional.centerEnd,
                child: OutlinedButton(
                  onPressed: widget.onViewAll,
                  child: const Text('View All Reviews'),
                ),
              ),
          ],
        );
      }
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Expanded(child: ListView(children: rows)),
          if (page.total > 0 || _offset > 0)
            Wrap(
              alignment: WrapAlignment.end,
              crossAxisAlignment: WrapCrossAlignment.center,
              spacing: 8,
              children: [
                OutlinedButton(
                  onPressed: _offset == 0 ? null : () => _go(_offset - _limit),
                  child: const Text('Previous'),
                ),
                Text('Page ${_offset ~/ _limit + 1} · ${page.total} reviews'),
                OutlinedButton(
                  onPressed: _offset + _limit < page.total
                      ? () => _go(_offset + _limit)
                      : null,
                  child: const Text('Next'),
                ),
              ],
            ),
        ],
      );
    },
  );
}
