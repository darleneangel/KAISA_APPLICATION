import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

const _forest = Color(0xFF154E2E);
const _paper = Color(0xFFF5F8F4);
const _types = ['Government', 'Non-government', 'Community-based', 'Other'];
const _categories = ['Youth', 'Environment', 'Health', 'Education', 'Livelihood', 'Civic', 'Other'];
const _statuses = ['Draft', 'Pending review', 'Needs information', 'Registered', 'Rejected', 'Archived'];

class OrganizationRegistryPreviewPage extends StatefulWidget {
  const OrganizationRegistryPreviewPage({super.key});
  @override
  State<OrganizationRegistryPreviewPage> createState() => _RegistryState();
}

class _Org {
  _Org(this.id, this.name, this.type, this.category, this.address, this.contact,
      this.email, this.reference, this.purpose, this.status,
      {this.reason = '', this.representative = 'Not assigned', this.complete = false});
  final String id;
  String name, type, category, address, contact, email, reference, purpose, status;
  String reason, representative;
  bool complete;
}

List<_Org> _seed() => [
  _Org('DEMO-ORG-001', 'Community Volunteers', 'Community-based', 'Civic', 'Sample Barangay A', 'Demo Contact A', 'contact-a@example.com', 'SAMPLE-001', 'Community service and volunteer programs.', 'Registered', complete: true, representative: 'Demo Resident 01 (sample assignment)'),
  _Org('DEMO-ORG-002', 'Youth Volunteers', 'Community-based', 'Youth', 'Sample Barangay B', 'Demo Contact B', 'contact-b@example.com', 'SAMPLE-002', 'Youth leadership and civic participation.', 'Registered', complete: true),
  _Org('DEMO-ORG-003', 'Coastal Care Alliance', 'Non-government', 'Environment', 'Sample Barangay C', 'Demo Contact C', 'contact-c@example.com', 'SAMPLE-003', 'Environmental awareness and coastal protection.', 'Pending review', complete: true),
  _Org('DEMO-ORG-004', 'Community Wellness Network', 'Non-government', 'Health', 'Sample Barangay A', 'Demo Contact D', 'contact-d@example.com', '', 'Health awareness activities.', 'Needs information', reason: 'Sample supporting registration evidence is incomplete.'),
  _Org('DEMO-ORG-005', 'Livelihood Learning Circle', 'Community-based', 'Livelihood', 'Sample Barangay B', 'Demo Contact E', 'contact-e@example.com', '', 'Skills development.', 'Draft'),
  _Org('DEMO-ORG-006', 'Former Civic Circle', 'Community-based', 'Civic', 'Sample Barangay C', 'Demo Contact F', 'contact-f@example.com', 'SAMPLE-006', 'Former community activities.', 'Archived', complete: true, reason: 'Sample voluntary closure.'),
  _Org('DEMO-ORG-007', 'Demo Education Group', 'Other', 'Education', 'Sample Barangay A', 'Demo Contact G', 'contact-g@example.com', 'SAMPLE-007', 'Learning support.', 'Rejected', reason: 'Sample eligibility not established.'),
  _Org('DEMO-ORG-008', 'Demo Public Service Unit', 'Government', 'Civic', 'Sample Barangay B', 'Demo Contact H', 'contact-h@example.com', 'SAMPLE-008', 'Community service coordination.', 'Registered', complete: true),
];

class _RegistryState extends State<OrganizationRegistryPreviewPage> {
  List<_Org> _records = _seed();
  final _search = TextEditingController();
  String _status = 'All', _type = 'All', _category = 'All';
  bool _ascending = true;
  int _page = 0, _next = 9;
  final List<String> _history = [];
  static const _pageSize = 6;

  @override
  void dispose() { _search.dispose(); super.dispose(); }

  void _log(_Org org, String action) {
    _history.insert(0, '${DateTime.now().toLocal().toString().substring(0, 16)} · ${org.id} · $action');
  }

  void _reset({bool empty = false}) => setState(() {
    _records = empty ? [] : _seed(); _next = 9; _page = 0;
    _status = _type = _category = 'All'; _search.clear(); _history.clear();
  });

  Future<void> _edit([_Org? org]) async {
    final form = GlobalKey<FormState>();
    final fields = <String, TextEditingController>{
      'Organization name': TextEditingController(text: org?.name),
      'Office address / barangay': TextEditingController(text: org?.address),
      'Contact person': TextEditingController(text: org?.contact),
      'Contact email': TextEditingController(text: org?.email),
      'Registration / supporting reference': TextEditingController(text: org?.reference),
      'Purpose and community benefit': TextEditingController(text: org?.purpose),
    };
    String type = org?.type ?? _types.first, category = org?.category ?? _categories.first;
    bool complete = org?.complete ?? false;
    String? error;
    String value(String key) => fields[key]!.text.trim();
    try {
      await showDialog<void>(context: context, builder: (ctx) => StatefulBuilder(builder: (ctx, update) {
        void save(bool submit) {
          if (!form.currentState!.validate()) return;
          if (_records.any((r) => r.id != org?.id && r.name.toLowerCase() == value('Organization name').toLowerCase())) {
            update(() => error = 'An organization with this name already exists.'); return;
          }
          if (submit && ['Office address / barangay', 'Contact person', 'Contact email', 'Purpose and community benefit'].any((key) => value(key).isEmpty)) {
            update(() => error = 'Complete the contact, location and purpose fields before submitting.'); return;
          }
          if (submit && !RegExp(r'^[^\s@]+@[^\s@]+\.[^\s@]+$').hasMatch(value('Contact email'))) {
            update(() => error = 'Enter a valid contact email.'); return;
          }
          if (complete && value('Registration / supporting reference').isEmpty) {
            update(() => error = 'Add a sample supporting reference before marking evidence complete.'); return;
          }
          setState(() {
            final target = org ?? _Org('DEMO-ORG-${(_next++).toString().padLeft(3, '0')}', '', type, category, '', '', '', '', '', 'Draft');
            target.name = value('Organization name'); target.type = type; target.category = category;
            target.address = value('Office address / barangay'); target.contact = value('Contact person');
            target.email = value('Contact email'); target.reference = value('Registration / supporting reference');
            target.purpose = value('Purpose and community benefit'); target.complete = complete;
            if (submit) target.status = 'Pending review';
            if (org == null) _records.add(target);
            _log(target, submit ? 'Submitted for mock review' : 'Draft / record saved');
            _status = 'All'; _page = 0;
          });
          Navigator.of(ctx).pop();
        }
        return AlertDialog(title: Text(org == null ? 'Register organization' : 'Edit organization record'),
          content: SizedBox(width: 560, child: SingleChildScrollView(child: Form(key: form, child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
            const Text('MOCK ONLY · Do not enter real personal or registration data.'),
            const SizedBox(height: 16),
            for (final entry in fields.entries) ...[
              TextFormField(controller: entry.value, maxLines: entry.key.startsWith('Purpose') ? 3 : 1,
                decoration: InputDecoration(labelText: entry.key, border: const OutlineInputBorder()),
                validator: (v) => entry.key == 'Organization name' && (v ?? '').trim().isEmpty ? 'Organization name is required' : null),
              const SizedBox(height: 12),
            ],
            DropdownButtonFormField<String>(initialValue: type, isExpanded: true, decoration: const InputDecoration(labelText: 'Organization type'), items: [for (final t in _types) DropdownMenuItem(value: t, child: Text(t))], onChanged: (v) => update(() => type = v!)),
            DropdownButtonFormField<String>(initialValue: category, isExpanded: true, decoration: const InputDecoration(labelText: 'Sector / category'), items: [for (final c in _categories) DropdownMenuItem(value: c, child: Text(c))], onChanged: (v) => update(() => category = v!)),
            CheckboxListTile(contentPadding: EdgeInsets.zero, value: complete, title: const Text('Sample supporting evidence complete'), onChanged: (v) => update(() => complete = v ?? false)),
            if (error != null) Text(error!, style: TextStyle(color: Theme.of(ctx).colorScheme.error)),
          ])))),
          actions: [TextButton(onPressed: () => Navigator.of(ctx).pop(), child: const Text('Cancel')),
            if (org == null || org.status == 'Draft') OutlinedButton(onPressed: () => save(false), child: const Text('Save draft')),
            FilledButton(onPressed: () => save(true), child: Text(org?.status == 'Needs information' ? 'Resubmit for review' : 'Submit for review'))],
        );
      }));
    } finally { for (final c in fields.values) { c.dispose(); } }
  }

  Future<void> _decision(_Org org, String status) async {
    final reason = TextEditingController();
    bool legitimacy = false, details = false;
    String? error;
    try {
      await showDialog<void>(context: context, builder: (ctx) => StatefulBuilder(builder: (ctx, update) => AlertDialog(
        title: Text('$status · ${org.name}'),
        content: SizedBox(width: 440, child: SingleChildScrollView(child: Column(mainAxisSize: MainAxisSize.min, children: [
          if (status == 'Registered') ...[
            const Text('Confirm the sample review checklist. Actual LGU criteria must be verified separately.'),
            CheckboxListTile(value: legitimacy, title: const Text('Organization legitimacy established'), onChanged: (v) => update(() => legitimacy = v ?? false)),
            CheckboxListTile(value: details, title: const Text('Registration information and evidence reviewed'), onChanged: (v) => update(() => details = v ?? false)),
          ] else TextField(controller: reason, maxLines: 3, decoration: const InputDecoration(labelText: 'Required reason', border: OutlineInputBorder())),
          if (error != null) Text(error!, style: TextStyle(color: Theme.of(ctx).colorScheme.error)),
          const SizedBox(height: 8), const Text('This action changes fictional records only.'),
        ]))),
        actions: [TextButton(onPressed: () => Navigator.of(ctx).pop(), child: const Text('Cancel')),
          FilledButton(onPressed: () {
            if (status == 'Registered' && (!org.complete || !legitimacy || !details)) { update(() => error = 'Complete supporting evidence and both review checks first.'); return; }
            if (status != 'Registered' && reason.text.trim().isEmpty) { update(() => error = 'A reason is required.'); return; }
            setState(() { org.status = status; org.reason = reason.text.trim(); _log(org, '$status${org.reason.isEmpty ? '' : ': ${org.reason}'}'); _page = 0; });
            Navigator.of(ctx).pop();
          }, child: const Text('Confirm mock decision'))],
      )));
    } finally { reason.dispose(); }
  }

  Future<void> _details(_Org org) async {
    await showDialog<void>(context: context, builder: (ctx) => AlertDialog(
      title: Text(org.name),
      content: SizedBox(width: 540, child: SingleChildScrollView(child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
        Text('${org.id} · ${org.status}', style: const TextStyle(color: _forest, fontWeight: FontWeight.bold)),
        const Divider(),
        for (final entry in <String,String>{'Type':org.type,'Category':org.category,'Location':org.address,'Contact person':org.contact,'Contact email':org.email,'Supporting reference':org.reference,'Purpose':org.purpose,'Evidence':org.complete?'Complete (sample)':'Incomplete (sample)','Representative':org.representative,'Decision reason':org.reason}.entries)
          Padding(padding: const EdgeInsets.only(bottom: 12), child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [Text(entry.key, style: Theme.of(ctx).textTheme.labelMedium), Text(entry.value.isEmpty ? 'Not provided' : entry.value)])),
        const Text('Representative access is managed separately in Admin Assignments. No live access is granted.'),
      ]))),
      actions: [TextButton(onPressed: () => Navigator.of(ctx).pop(), child: const Text('Close'))],
    ));
  }

  Widget _filter(String label, String value, List<String> choices, ValueChanged<String> change) => SizedBox(width: 185, child: DropdownButtonFormField<String>(key: ValueKey('$label-$value'), initialValue: value, isExpanded: true, decoration: InputDecoration(labelText: label, border: const OutlineInputBorder(), isDense: true), items: [for (final c in choices) DropdownMenuItem(value: c, child: Text(c, overflow: TextOverflow.ellipsis))], onChanged: (v) { if (v != null) setState(() { change(v); _page = 0; }); }));

  @override
  Widget build(BuildContext context) {
    if (!kDebugMode) return const Center(child: Text('Development preview unavailable.'));
    final q = _search.text.trim().toLowerCase();
    final filtered = _records.where((o) => (_status == 'All' || o.status == _status) && (_type == 'All' || o.type == _type) && (_category == 'All' || o.category == _category) && '${o.name} ${o.id} ${o.address}'.toLowerCase().contains(q)).toList();
    filtered.sort((a,b) => _ascending ? a.name.compareTo(b.name) : b.name.compareTo(a.name));
    final pages = (filtered.length / _pageSize).ceil();
    final page = pages == 0 ? 0 : _page.clamp(0, pages-1).toInt();
    final visible = filtered.skip(page * _pageSize).take(_pageSize);
    return Material(color: _paper, child: ListView(padding: const EdgeInsets.all(24), children: [
      const Text('KAISA / ORGANIZATION MANAGEMENT', style: TextStyle(color: _forest, fontSize: 11, fontWeight: FontWeight.w700, letterSpacing: 1)),
      const SizedBox(height: 8),
      Wrap(spacing: 16, runSpacing: 12, alignment: WrapAlignment.spaceBetween, crossAxisAlignment: WrapCrossAlignment.center, children: [
        const Text('Organization Registry', style: TextStyle(fontSize: 28, fontWeight: FontWeight.w800, color: _forest)),
        FilledButton.icon(onPressed: () => _edit(), icon: const Icon(Icons.add_business), label: const Text('Register organization')),
      ]),
      const Text('Maintain official organization records and review registration eligibility.'),
      const SizedBox(height: 16),
      Card(child: Padding(padding: const EdgeInsets.all(14), child: Wrap(spacing: 12, runSpacing: 8, crossAxisAlignment: WrapCrossAlignment.center, children: [
        const Icon(Icons.science_outlined, color: _forest), const Text('Mock data · No live database access'),
        TextButton(onPressed: () => _reset(), child: const Text('Reset samples')),
        TextButton(onPressed: () => _reset(empty: true), child: const Text('Test empty state')),
      ]))),
      const SizedBox(height: 12),
      Wrap(spacing: 12, runSpacing: 12, children: [for (final s in ['All', 'Registered', 'Pending review', 'Needs information', 'Archived'])
        SizedBox(width: 185, child: Card(child: InkWell(onTap: () => setState(() { _status = s; _type = _category = 'All'; _search.clear(); _page = 0; }), child: Padding(padding: const EdgeInsets.all(16), child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [Text(s == 'All' ? 'Total records' : s), Text('${s == 'All' ? _records.length : _records.where((o) => o.status == s).length}', style: const TextStyle(fontSize: 27, color: _forest, fontWeight: FontWeight.bold))])))))
      ]),
      const SizedBox(height: 16),
      Card(child: Padding(padding: const EdgeInsets.all(16), child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        const Text('Organization directory', style: TextStyle(fontSize: 19, fontWeight: FontWeight.bold)),
        const SizedBox(height: 12),
        TextField(controller: _search, onChanged: (_) => setState(() => _page = 0), decoration: const InputDecoration(prefixIcon: Icon(Icons.search), hintText: 'Search organization, reference ID or location', border: OutlineInputBorder())),
        const SizedBox(height: 12),
        Wrap(spacing: 12, runSpacing: 12, crossAxisAlignment: WrapCrossAlignment.center, children: [
          _filter('Status', _status, ['All', ..._statuses], (v) => _status = v),
          _filter('Type', _type, ['All', ..._types], (v) => _type = v),
          _filter('Category', _category, ['All', ..._categories], (v) => _category = v),
          TextButton.icon(onPressed: () => setState(() { _ascending = !_ascending; _page = 0; }), icon: const Icon(Icons.sort), label: Text(_ascending ? 'A–Z' : 'Z–A')),
        ]),
        const SizedBox(height: 12), Text('${filtered.length} matching records'),
        if (filtered.isEmpty) const Padding(padding: EdgeInsets.all(32), child: Center(child: Text('No matching organization records.'))),
        for (final org in visible) ...[
          const Divider(),
          ListTile(contentPadding: EdgeInsets.zero, leading: const CircleAvatar(backgroundColor: Color(0xFFE7F2EC), child: Icon(Icons.apartment, color: _forest)),
            title: Text(org.name, style: const TextStyle(fontWeight: FontWeight.w700)), subtitle: Text('${org.id} · ${org.type} · ${org.category}\n${org.status} · ${org.address}'), isThreeLine: true, onTap: () => _details(org)),
          Wrap(spacing: 8, runSpacing: 4, children: [
            TextButton(onPressed: () => _details(org), child: const Text('View details')),
            if (['Draft','Needs information','Rejected'].contains(org.status)) TextButton(onPressed: () => _edit(org), child: const Text('Edit / submit')),
            if (org.status == 'Pending review') ...[
              FilledButton(onPressed: () => _decision(org,'Registered'), child: const Text('Approve')),
              OutlinedButton(onPressed: () => _decision(org,'Needs information'), child: const Text('Request corrections')),
              TextButton(onPressed: () => _decision(org,'Rejected'), child: const Text('Reject')),
            ],
            if (org.status == 'Registered') TextButton(onPressed: () => _decision(org,'Archived'), child: const Text('Archive')),
          ]),
        ],
        const SizedBox(height: 12), Row(mainAxisAlignment: MainAxisAlignment.end, children: [IconButton(onPressed: page > 0 ? () => setState(() => _page = page - 1) : null, icon: const Icon(Icons.chevron_left)), Text('Page ${page+1} of ${pages == 0 ? 1 : pages}'), IconButton(onPressed: page+1 < pages ? () => setState(() => _page = page+1) : null, icon: const Icon(Icons.chevron_right))]),
      ]))),
      const SizedBox(height: 16),
      Card(child: Padding(padding: const EdgeInsets.all(16), child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [const Text('Mock registry activity', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 18)), const SizedBox(height: 8), if (_history.isEmpty) const Text('No simulated changes yet.'), for (final entry in _history) Padding(padding: const EdgeInsets.symmetric(vertical: 5), child: Text(entry))]))),
    ]));
  }
}
