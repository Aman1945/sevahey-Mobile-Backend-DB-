import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:uuid/uuid.dart';

import '../api/seva_api.dart';
import '../models.dart';
import '../services.dart';
import '../storage/request_cache.dart';
import 'common.dart';
import 'role_screen.dart';

class FamilyHome extends StatefulWidget {
  const FamilyHome({super.key});

  @override
  State<FamilyHome> createState() => _FamilyHomeState();
}

class _FamilyHomeState extends State<FamilyHome> {
  int _tab = 0;
  final _listKey = GlobalKey<FamilySevasTabState>();
  static const _titles = ['My sevas', 'Book a seva', 'Account'];

  @override
  Widget build(BuildContext context) {
    final s = AppScope.of(context);
    return Scaffold(
      extendBody: true,
      appBar: AppBar(title: Text(_titles[_tab])),
      body: Column(
        children: [
          ConnectionBanner(queue: s.queue),
          Expanded(
            child: IndexedStack(
              index: _tab,
              children: [
                FamilySevasTab(
                    key: _listKey, onBook: () => setState(() => _tab = 1)),
                BookSevaTab(onBooked: () {
                  setState(() => _tab = 0);
                  _listKey.currentState?.refresh();
                }),
                const AccountTab(),
              ],
            ),
          ),
        ],
      ),
      bottomNavigationBar: FloatingNavBar(
        index: _tab,
        onTap: (i) => setState(() => _tab = i),
        items: const [
          NavItem(Icons.list_alt_outlined, Icons.list_alt, 'Sevas'),
          NavItem(Icons.add_circle_outline, Icons.add_circle, 'Book'),
          NavItem(Icons.person_outline, Icons.person, 'Account'),
        ],
      ),
    );
  }
}

// ---------------------------------------------------------------- list

class FamilySevasTab extends StatefulWidget {
  final VoidCallback onBook;
  const FamilySevasTab({super.key, required this.onBook});

  @override
  State<FamilySevasTab> createState() => FamilySevasTabState();
}

class FamilySevasTabState extends State<FamilySevasTab> {
  List<SevaRequest>? _items;
  String? _notice;
  late RequestCache _cache;
  late Services _s;
  bool _started = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_started) return;
    _started = true;
    _s = AppScope.of(context);
    _cache = RequestCache(_s.store, 'cache_family_${_s.profile.value!.name}');
    _cache.read().then((c) {
      if (c != null && mounted && _items == null) {
        setState(() => _items = c.items);
      }
    });
    refresh();
  }

  Future<void> refresh() async {
    try {
      final items =
          await _s.api.listRequests(familyName: _s.profile.value!.name);
      await _cache.save(items);
      if (mounted) setState(() {
        _items = items;
        _notice = null;
      });
    } on NetworkException catch (e) {
      final c = await _cache.read();
      if (mounted) setState(() {
        _items ??= c?.items ?? [];
        _notice = c == null
            ? '${e.message} Pull down to try again.'
            : '${e.message} Showing what was saved at ${formatTime(c.at)}.';
      });
    } on ApiException catch (e) {
      if (mounted) setState(() {
        _items ??= [];
        _notice = e.message;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final items = _items;
    return RefreshIndicator(
      onRefresh: refresh,
      child: ListView(
        physics: const AlwaysScrollableScrollPhysics(),
        padding: const EdgeInsets.fromLTRB(16, 8, 16, kNavClearance),
        children: [
          if (_notice != null) ResponsiveBody(child: _NoticeCard(_notice!)),
          if (items == null)
            const Padding(
              padding: EdgeInsets.only(top: 80),
              child: Center(child: CircularProgressIndicator()),
            )
          else if (items.isEmpty)
            EmptyState(
              icon: Icons.temple_hindu_outlined,
              title: 'No sevas yet',
              message: 'Request a seva and a local Sevak will offer the '
                  'prayer on your behalf.',
              action: FilledButton(
                  onPressed: widget.onBook, child: const Text('Book a seva')),
            )
          else
            for (final r in items)
              Padding(
                padding: const EdgeInsets.only(bottom: 10),
                child: ResponsiveBody(child: _RequestCard(r)),
              ),
        ],
      ),
    );
  }
}

class _NoticeCard extends StatelessWidget {
  final String text;
  const _NoticeCard(this.text);

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Container(
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(
          color: cs.surfaceContainerHighest,
          borderRadius: BorderRadius.circular(12),
        ),
        child: Row(
          children: [
            Icon(Icons.info_outline, size: 18, color: cs.onSurfaceVariant),
            const SizedBox(width: 10),
            Expanded(child: Text(text, style: const TextStyle(fontSize: 13))),
          ],
        ),
      ),
    );
  }
}

class _RequestCard extends StatelessWidget {
  final SevaRequest r;
  const _RequestCard(this.r);

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    return Card(
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: () => Navigator.of(context).push(MaterialPageRoute(
            builder: (_) => FamilyRequestScreen(request: r))),
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text(r.sevaType,
                        style: t.textTheme.titleMedium
                            ?.copyWith(fontWeight: FontWeight.w600)),
                  ),
                  StatusPill(
                      label: r.status.label,
                      color: sevaStatusColor(r.status, t.colorScheme)),
                ],
              ),
              const SizedBox(height: 6),
              Text('${r.place} · ${formatDate(r.date)}',
                  style: t.textTheme.bodyMedium
                      ?.copyWith(color: t.colorScheme.onSurfaceVariant)),
              if (r.sevakName != null) ...[
                const SizedBox(height: 4),
                Text('Sevak: ${r.sevakName}', style: t.textTheme.bodyMedium),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

// ---------------------------------------------------------------- detail

class FamilyRequestScreen extends StatefulWidget {
  final SevaRequest request;
  const FamilyRequestScreen({super.key, required this.request});

  @override
  State<FamilyRequestScreen> createState() => _FamilyRequestScreenState();
}

class _FamilyRequestScreenState extends State<FamilyRequestScreen> {
  List<ServerUpdate>? _updates;
  String? _error;
  Timer? _poll;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _load());
    // New updates show up on their own while this screen is open. Skipped
    // while the app is in the background to save battery and data.
    _poll = Timer.periodic(const Duration(seconds: 20), (_) {
      if (WidgetsBinding.instance.lifecycleState == AppLifecycleState.resumed) {
        _load();
      }
    });
  }

  @override
  void dispose() {
    _poll?.cancel();
    super.dispose();
  }

  Future<void> _load() async {
    if (!mounted) return;
    try {
      final u = await AppScope.of(context)
          .api
          .listUpdates(widget.request.id, asFamily: true);
      if (mounted) setState(() {
        _updates = u;
        _error = null;
      });
    } on NetworkException catch (e) {
      if (mounted) setState(() => _error = '${e.message} Pull down to try again.');
    } on ApiException catch (e) {
      if (mounted) setState(() => _error = e.message);
    }
  }

  @override
  Widget build(BuildContext context) {
    final r = widget.request;
    final t = Theme.of(context);
    final api = AppScope.of(context).api;
    final updates = _updates;
    return Scaffold(
      appBar: AppBar(title: Text(r.sevaType)),
      body: RefreshIndicator(
        onRefresh: _load,
        child: ListView(
          physics: const AlwaysScrollableScrollPhysics(),
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 32),
          children: [
            ResponsiveBody(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Card(
                    child: Padding(
                      padding: const EdgeInsets.all(16),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          StatusPill(
                              label: r.status.label,
                              color: sevaStatusColor(r.status, t.colorScheme)),
                          const SizedBox(height: 12),
                          _Row('Place', r.place),
                          _Row('Date', formatDate(r.date)),
                          if (r.sevakName != null) _Row('Sevak', r.sevakName!),
                          if (r.notes.isNotEmpty) _Row('Notes', r.notes),
                        ],
                      ),
                    ),
                  ),
                  const SectionLabel('Updates from your Sevak'),
                  if (_error != null) _NoticeCard(_error!),
                  if (updates == null && _error == null)
                    const Padding(
                      padding: EdgeInsets.all(32),
                      child: Center(child: CircularProgressIndicator()),
                    )
                  else if (updates != null && updates.isEmpty)
                    Text(
                      'No updates yet. You will see photos and notes here '
                      'during the visit.',
                      style: t.textTheme.bodyMedium
                          ?.copyWith(color: t.colorScheme.onSurfaceVariant),
                    )
                  else if (updates != null)
                    for (final u in updates)
                      Padding(
                        padding: const EdgeInsets.only(bottom: 10),
                        child: Card(
                          clipBehavior: Clip.antiAlias,
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              if (u.photoPath != null)
                                AspectRatio(
                                  aspectRatio: 4 / 3,
                                  child: Image.network(
                                    api.photoUrl(u.photoPath!),
                                    fit: BoxFit.cover,
                                    // Decode at screen size, not camera size:
                                    // much less memory on low-end phones.
                                    cacheWidth: 1080,
                                    loadingBuilder: (c, child, p) => p == null
                                        ? child
                                        : const Center(
                                            child: CircularProgressIndicator()),
                                    errorBuilder: (c, e, s) => Container(
                                      color: t.colorScheme.surfaceContainerHighest,
                                      alignment: Alignment.center,
                                      padding: const EdgeInsets.all(16),
                                      child: const Text(
                                        "Photo couldn't load. Pull down to try again.",
                                        textAlign: TextAlign.center,
                                      ),
                                    ),
                                  ),
                                ),
                              Padding(
                                padding: const EdgeInsets.all(14),
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    if (u.text.isNotEmpty) Text(u.text),
                                    const SizedBox(height: 6),
                                    Text(formatDateTime(u.createdAt.toLocal()),
                                        style: t.textTheme.bodySmall?.copyWith(
                                            color: t.colorScheme.onSurfaceVariant)),
                                  ],
                                ),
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
}

class _Row extends StatelessWidget {
  final String label;
  final String value;
  const _Row(this.label, this.value);

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.only(bottom: 6),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 72,
            child: Text(label,
                style: t.textTheme.bodyMedium
                    ?.copyWith(color: t.colorScheme.onSurfaceVariant)),
          ),
          Expanded(child: Text(value, style: t.textTheme.bodyMedium)),
        ],
      ),
    );
  }
}

// ---------------------------------------------------------------- booking

const sevaTypes = [
  'Archana',
  'Abhishekam',
  'Deepam (lamp)',
  'Prayer for health',
  'Prayer for a departed soul',
  'Other',
];

class BookSevaTab extends StatefulWidget {
  final VoidCallback onBooked;
  const BookSevaTab({super.key, required this.onBooked});

  @override
  State<BookSevaTab> createState() => _BookSevaTabState();
}

/// The booking form is saved to Hive with its idempotency key the moment the
/// family taps "Request seva". If the app dies before the answer arrives,
/// tapping again re-sends the same key, so the seva is never booked twice.
class _BookSevaTabState extends State<BookSevaTab> {
  static const _draftKey = 'booking_draft_v1';

  final _place = TextEditingController();
  final _notes = TextEditingController();
  String _type = sevaTypes.first;
  DateTime _date = DateTime.now().add(const Duration(days: 1));
  String _key = const Uuid().v4();
  bool _sending = false;
  String? _error;
  bool _restored = false;
  bool _started = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_started) return;
    _started = true;
    _restore();
  }

  Future<void> _restore() async {
    final raw = await AppScope.of(context).store.read(_draftKey);
    if (raw == null || !mounted) return;
    final j = jsonDecode(raw) as Map<String, dynamic>;
    setState(() {
      _key = j['key'] as String;
      _type = j['type'] as String;
      _place.text = j['place'] as String;
      _notes.text = j['notes'] as String;
      _date = DateTime.parse(j['date'] as String);
      _restored = true;
    });
  }

  @override
  void dispose() {
    _place.dispose();
    _notes.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    final s = AppScope.of(context);
    if (_place.text.trim().isEmpty) {
      setState(() => _error = 'Please tell us the temple or place.');
      return;
    }
    setState(() {
      _sending = true;
      _error = null;
    });
    await s.store.write(
        _draftKey,
        jsonEncode({
          'key': _key,
          'type': _type,
          'place': _place.text.trim(),
          'notes': _notes.text.trim(),
          'date': _date.toIso8601String(),
        }));
    try {
      await s.api.createRequest(
        idempotencyKey: _key,
        familyName: s.profile.value!.name,
        sevaType: _type,
        place: _place.text.trim(),
        date: _date,
        notes: _notes.text.trim(),
      );
      await s.store.delete(_draftKey);
      if (!mounted) return;
      setState(() {
        _sending = false;
        _restored = false;
        _key = const Uuid().v4();
        _place.clear();
        _notes.clear();
      });
      showMessage(context, 'Seva requested. We will tell you when a Sevak accepts.');
      widget.onBooked();
    } on NetworkException catch (e) {
      if (mounted) setState(() {
        _sending = false;
        _error = '${e.message} Your details are saved. Tap "Request seva" '
            'again; it will not be booked twice.';
      });
    } on ApiException catch (e) {
      if (mounted) setState(() {
        _sending = false;
        _error = e.message;
      });
    }
  }

  Future<void> _pickDate() async {
    final now = DateTime.now();
    final d = await showDatePicker(
      context: context,
      initialDate: _date,
      firstDate: DateTime(now.year, now.month, now.day),
      lastDate: now.add(const Duration(days: 90)),
    );
    if (d != null) setState(() => _date = d);
  }

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, kNavClearance),
      children: [
        ResponsiveBody(
          maxWidth: 600,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (_restored)
                const _NoticeCard('You started sending this request earlier. '
                    'Tap "Request seva" to finish. It will not be booked twice.'),
              Text('Seva', style: t.textTheme.titleSmall),
              const SizedBox(height: 8),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  for (final type in sevaTypes)
                    ChoiceChip(
                      label: Text(type),
                      selected: _type == type,
                      onSelected: _sending
                          ? null
                          : (_) => setState(() => _type = type),
                    ),
                ],
              ),
              const SizedBox(height: 20),
              TextField(
                controller: _place,
                enabled: !_sending,
                decoration: const InputDecoration(
                    labelText: 'Temple or place',
                    hintText: 'e.g. Siddhivinayak, Prabhadevi'),
              ),
              const SizedBox(height: 16),
              OutlinedButton.icon(
                onPressed: _sending ? null : _pickDate,
                icon: const Icon(Icons.event_outlined),
                label: Text(formatDate(_date)),
              ),
              const SizedBox(height: 16),
              TextField(
                controller: _notes,
                enabled: !_sending,
                minLines: 3,
                maxLines: 6,
                decoration: const InputDecoration(
                  labelText: 'Names and special requests (optional)',
                  alignLabelWithHint: true,
                ),
              ),
              if (_error != null) ...[
                const SizedBox(height: 16),
                Container(
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: t.colorScheme.errorContainer,
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Text(_error!,
                      style: TextStyle(color: t.colorScheme.onErrorContainer)),
                ),
              ],
              const SizedBox(height: 24),
              FilledButton(
                onPressed: _sending ? null : _submit,
                child: _sending
                    ? const SizedBox(
                        width: 20,
                        height: 20,
                        child: CircularProgressIndicator(strokeWidth: 2))
                    : const Text('Request seva'),
              ),
            ],
          ),
        ),
      ],
    );
  }
}
