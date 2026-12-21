import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:image_picker/image_picker.dart';

import '../api/seva_api.dart';
import '../models.dart';
import '../services.dart';
import '../storage/drafts.dart';
import '../storage/request_cache.dart';
import '../sync/upload_queue.dart';
import 'common.dart';
import 'role_screen.dart';

class SevakHome extends StatefulWidget {
  const SevakHome({super.key});

  @override
  State<SevakHome> createState() => _SevakHomeState();
}

class _SevakHomeState extends State<SevakHome> {
  int _tab = 0;
  static const _titles = ['Visits', 'My shifts', 'Outbox', 'Account'];

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _recoverLostPhoto());
  }

  /// On low-memory phones Android may kill Sevahey while the camera app is
  /// open. The photo is then handed back on the next launch. Put it back into
  /// the draft it was taken for, so the Sevak doesn't lose it.
  Future<void> _recoverLostPhoto() async {
    final s = AppScope.of(context);
    if (!Platform.isAndroid) return;
    try {
      final lost = await ImagePicker().retrieveLostData();
      final requestId = await s.drafts.pendingPhotoPick();
      if (lost.isEmpty || lost.file == null || requestId == null) return;
      final kept = await s.vault.keep(lost.file!.path);
      final d = await s.drafts.get(requestId);
      await s.vault.discard(d.photoPath);
      await s.drafts.put(requestId, Draft(text: d.text, photoPath: kept));
      await s.drafts.clearPhotoPick();
      if (mounted) {
        showMessage(context,
            'Your last photo was recovered and saved to the visit draft.');
      }
    } catch (_) {}
  }

  @override
  Widget build(BuildContext context) {
    final s = AppScope.of(context);
    return Scaffold(
      extendBody: true,
      appBar: AppBar(title: Text(_titles[_tab])),
      body: Column(
        children: [
          ConnectionBanner(
              queue: s.queue, onOpenOutbox: () => setState(() => _tab = 2)),
          Expanded(
            child: IndexedStack(
              index: _tab,
              children: const [
                VisitsTab(),
                ShiftsTab(),
                OutboxTab(),
                AccountTab(),
              ],
            ),
          ),
        ],
      ),
      bottomNavigationBar: ListenableBuilder(
        listenable: s.queue,
        builder: (context, _) => FloatingNavBar(
          index: _tab,
          onTap: (i) => setState(() => _tab = i),
          items: [
            const NavItem(Icons.map_outlined, Icons.map, 'Visits'),
            const NavItem(
                Icons.calendar_month_outlined, Icons.calendar_month, 'Shifts'),
            NavItem(Icons.outbox_outlined, Icons.outbox, 'Outbox',
                badge: s.queue.pendingCount),
            const NavItem(Icons.person_outline, Icons.person, 'Account'),
          ],
        ),
      ),
    );
  }
}

// ---------------------------------------------------------------- visits

class VisitsTab extends StatefulWidget {
  const VisitsTab({super.key});

  @override
  State<VisitsTab> createState() => _VisitsTabState();
}

class _VisitsTabState extends State<VisitsTab> {
  List<SevaRequest>? _items;
  String? _notice;
  final Set<String> _accepting = {};
  late Services _s;
  late RequestCache _cache;
  bool _started = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_started) return;
    _started = true;
    _s = AppScope.of(context);
    _cache = RequestCache(_s.store, 'cache_sevak_${_s.profile.value!.name}');
    _cache.read().then((c) {
      if (c != null && mounted && _items == null) setState(() => _items = c.items);
    });
    _refresh();
  }

  Future<void> _refresh() async {
    try {
      final items = await _s.api.listRequests(sevakName: _s.profile.value!.name);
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
            : '${e.message} Showing the list from ${formatTime(c.at)}. '
                'You can still write updates; they will send later.';
      });
    } on ApiException catch (e) {
      if (mounted) setState(() {
        _items ??= [];
        _notice = e.message;
      });
    }
  }

  Future<void> _accept(SevaRequest r) async {
    setState(() => _accepting.add(r.id));
    try {
      await _s.api.acceptRequest(r.id, _s.profile.value!.name);
      if (mounted) showMessage(context, 'Visit accepted. The family has been told.');
      await _refresh();
    } on NetworkException catch (e) {
      if (mounted) showMessage(context, '${e.message} Try again.', error: true);
    } on ApiException catch (e) {
      if (mounted) showMessage(context, e.message, error: true);
      await _refresh();
    } finally {
      if (mounted) setState(() => _accepting.remove(r.id));
    }
  }

  @override
  Widget build(BuildContext context) {
    final me = _s.profile.value!.name;
    final items = _items;
    final mine = items
            ?.where((r) => r.sevakName == me && r.status == SevaStatus.assigned)
            .toList() ??
        [];
    final open =
        items?.where((r) => r.status == SevaStatus.requested).toList() ?? [];
    final done = items
            ?.where((r) => r.sevakName == me && r.status == SevaStatus.completed)
            .toList() ??
        [];

    return RefreshIndicator(
      onRefresh: _refresh,
      child: ListView(
        physics: const AlwaysScrollableScrollPhysics(),
        padding: const EdgeInsets.fromLTRB(16, 0, 16, kNavClearance),
        children: [
          ResponsiveBody(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (_notice != null)
                  Padding(
                    padding: const EdgeInsets.only(top: 8),
                    child: Text(_notice!,
                        style: TextStyle(
                            fontSize: 13,
                            color: Theme.of(context).colorScheme.onSurfaceVariant)),
                  ),
                if (items == null)
                  const Padding(
                    padding: EdgeInsets.only(top: 80),
                    child: Center(child: CircularProgressIndicator()),
                  )
                else if (items.isEmpty)
                  const EmptyState(
                    icon: Icons.event_available_outlined,
                    title: 'No visits right now',
                    message: 'New requests from families will show here. '
                        'Mark your free shifts so we can send you visits.',
                  )
                else ...[
                  if (mine.isNotEmpty) const SectionLabel('Your visits'),
                  for (final r in mine)
                    _VisitCard(
                      r: r,
                      onTap: () => Navigator.of(context)
                          .push(MaterialPageRoute(
                              builder: (_) => VisitScreen(request: r)))
                          .then((_) => _refresh()),
                    ),
                  if (open.isNotEmpty) const SectionLabel('Open requests'),
                  for (final r in open)
                    _VisitCard(
                      r: r,
                      action: FilledButton.tonal(
                        onPressed:
                            _accepting.contains(r.id) ? null : () => _accept(r),
                        child: Text(
                            _accepting.contains(r.id) ? 'Accepting…' : 'Accept'),
                      ),
                    ),
                  if (done.isNotEmpty) const SectionLabel('Completed'),
                  for (final r in done)
                    _VisitCard(
                      r: r,
                      onTap: () => Navigator.of(context).push(MaterialPageRoute(
                          builder: (_) => VisitScreen(request: r))),
                    ),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _VisitCard extends StatelessWidget {
  final SevaRequest r;
  final VoidCallback? onTap;
  final Widget? action;
  const _VisitCard({required this.r, this.onTap, this.action});

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    final queue = AppScope.of(context).queue;
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Card(
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(r.sevaType,
                          style: t.textTheme.titleMedium
                              ?.copyWith(fontWeight: FontWeight.w600)),
                      const SizedBox(height: 4),
                      Text('${r.place} · ${formatDate(r.date)}',
                          style: t.textTheme.bodyMedium
                              ?.copyWith(color: t.colorScheme.onSurfaceVariant)),
                      Text('For ${r.familyName}', style: t.textTheme.bodyMedium),
                      ListenableBuilder(
                        listenable: queue,
                        builder: (context, _) {
                          final pending = queue
                              .itemsFor(r.id)
                              .where((i) => !i.isFinished)
                              .length;
                          if (pending == 0) return const SizedBox.shrink();
                          return Padding(
                            padding: const EdgeInsets.only(top: 8),
                            child: StatusPill(
                              label: '$pending update(s) not sent yet',
                              color: Colors.orange.shade800,
                              icon: Icons.schedule,
                            ),
                          );
                        },
                      ),
                    ],
                  ),
                ),
                if (action != null) action!,
                if (action == null && onTap != null)
                  Icon(Icons.chevron_right, color: t.colorScheme.outline),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

// ---------------------------------------------------------------- one visit

class VisitScreen extends StatefulWidget {
  final SevaRequest request;
  const VisitScreen({super.key, required this.request});

  @override
  State<VisitScreen> createState() => _VisitScreenState();
}

class _VisitScreenState extends State<VisitScreen> with WidgetsBindingObserver {
  final _text = TextEditingController();
  String? _photoPath;
  bool _busy = false;
  late SevaRequest _r = widget.request;
  late Services _s;
  bool _started = false;
  Timer? _debounce;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_started) return;
    _started = true;
    _s = AppScope.of(context);
    _s.drafts.get(_r.id).then((d) {
      if (!mounted) return;
      setState(() {
        _text.text = d.text;
        _photoPath = d.photoPath;
      });
      _text.addListener(_onTyping); // only after the saved draft is shown
    });
  }

  // Going to the background: write the draft now, not after the debounce.
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.inactive) {
      _flushDraft();
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _text.removeListener(_onTyping);
    _flushDraft();
    _text.dispose();
    super.dispose();
  }

  // Typing saves after a short pause instead of on every keystroke: far
  // fewer disk writes on slow phones, and the draft still survives a kill
  // because leaving the app flushes it at once.
  void _onTyping() {
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 400), _saveDraft);
  }

  void _flushDraft() {
    if (_debounce?.isActive ?? false) {
      _debounce!.cancel();
      _saveDraft();
    }
  }

  Future<void> _saveDraft() {
    _debounce?.cancel();
    return _s.drafts
        .put(_r.id, Draft(text: _text.text, photoPath: _photoPath));
  }

  Future<void> _pick(ImageSource source) async {
    await _s.drafts.markPhotoPick(_r.id);
    try {
      final x = await ImagePicker().pickImage(
        source: source,
        // Smaller files upload faster on weak signal and use less memory.
        maxWidth: 1600,
        imageQuality: 70,
      );
      if (x == null) return;
      // Copy out of the cache folder at once so the photo survives the app
      // sitting in the background or being closed.
      final kept = await _s.vault.keep(x.path);
      final old = _photoPath;
      setState(() => _photoPath = kept);
      await _saveDraft();
      await _s.vault.discard(old);
    } on PlatformException catch (e) {
      if (!mounted) return;
      final denied = e.code.contains('access_denied');
      showMessage(
        context,
        denied
            ? (source == ImageSource.camera
                ? 'Camera permission is off. Turn it on in Settings > Apps > '
                    'Sevahey, or send a text update for now.'
                : 'Photo permission is off. Turn it on in Settings > Apps > '
                    'Sevahey, or send a text update for now.')
            : "Couldn't open the ${source == ImageSource.camera ? 'camera' : 'gallery'}.",
        error: true,
      );
    } on FileSystemException {
      if (mounted) {
        showMessage(context, "Couldn't save the photo. Your phone may be full.",
            error: true);
      }
    } finally {
      await _s.drafts.clearPhotoPick();
    }
  }

  Future<void> _removePhoto() async {
    final old = _photoPath;
    setState(() => _photoPath = null);
    await _saveDraft();
    await _s.vault.discard(old);
  }

  Future<void> _send() async {
    final text = _text.text.trim();
    if (text.isEmpty && _photoPath == null) {
      showMessage(context, 'Write a note or add a photo first.', error: true);
      return;
    }
    setState(() => _busy = true);
    try {
      await _s.queue.enqueue(requestId: _r.id, text: text, photoPath: _photoPath);
      _debounce?.cancel();
      _text.removeListener(_onTyping);
      _text.clear();
      _text.addListener(_onTyping);
      setState(() => _photoPath = null); // the outbox owns the photo now
      await _s.drafts.clear(_r.id);
      if (mounted) {
        showMessage(
            context,
            _s.queue.isOnline
                ? 'Saved on this phone. Sending now.'
                : 'Saved on this phone. It will send when signal returns.');
      }
    } catch (_) {
      if (mounted) {
        showMessage(context,
            "Couldn't save on this phone. Free up some space and try again.",
            error: true);
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _complete() async {
    final pending =
        _s.queue.itemsFor(_r.id).where((i) => !i.isFinished).length;
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: const Text('Mark seva completed?'),
        content: Text(pending > 0
            ? '$pending update(s) are not sent yet. They will still send '
                'after you mark this complete.'
            : 'The family will see that the seva is done.'),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(c, false),
              child: const Text('Cancel')),
          FilledButton(
              onPressed: () => Navigator.pop(c, true),
              child: const Text('Mark completed')),
        ],
      ),
    );
    if (ok != true) return;
    try {
      final r = await _s.api.completeRequest(_r.id);
      if (mounted) setState(() => _r = r);
    } on NetworkException catch (e) {
      if (mounted) showMessage(context, '${e.message} Try again.', error: true);
    } on ApiException catch (e) {
      if (mounted) showMessage(context, e.message, error: true);
    }
  }

  @override
  Widget build(BuildContext context) {
    final details = _detailsCard(context);
    final composer = _r.status == SevaStatus.completed
        ? const SizedBox.shrink()
        : _composer(context);
    final timeline = _timeline(context);

    return Scaffold(
      appBar: AppBar(title: Text(_r.sevaType)),
      body: Column(
        children: [
          ConnectionBanner(queue: _s.queue),
          Expanded(
            child: LayoutBuilder(builder: (context, c) {
              // Tablet / landscape: compose on the left, updates on the right.
              if (c.maxWidth >= 900) {
                return Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(
                      child: ListView(
                        padding: const EdgeInsets.all(20),
                        children: [details, const SizedBox(height: 16), composer],
                      ),
                    ),
                    const VerticalDivider(width: 1),
                    Expanded(
                      child: ListView(
                          padding: const EdgeInsets.all(20), children: [timeline]),
                    ),
                  ],
                );
              }
              return ListView(
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 32),
                children: [
                  ResponsiveBody(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        details,
                        const SizedBox(height: 16),
                        composer,
                        timeline,
                      ],
                    ),
                  ),
                ],
              );
            }),
          ),
        ],
      ),
    );
  }

  Widget _detailsCard(BuildContext context) {
    final t = Theme.of(context);
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text('For ${_r.familyName}',
                      style: t.textTheme.titleMedium
                          ?.copyWith(fontWeight: FontWeight.w600)),
                ),
                StatusPill(
                    label: _r.status.label,
                    color: sevaStatusColor(_r.status, t.colorScheme)),
              ],
            ),
            const SizedBox(height: 8),
            Text('${_r.place} · ${formatDate(_r.date)}'),
            if (_r.notes.isNotEmpty) ...[
              const SizedBox(height: 8),
              Text(_r.notes,
                  style: t.textTheme.bodyMedium
                      ?.copyWith(color: t.colorScheme.onSurfaceVariant)),
            ],
            if (_r.status == SevaStatus.assigned) ...[
              const SizedBox(height: 12),
              OutlinedButton.icon(
                onPressed: _complete,
                icon: const Icon(Icons.task_alt),
                label: const Text('Mark seva completed'),
              ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _composer(BuildContext context) {
    final t = Theme.of(context);
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text('Send an update to the family', style: t.textTheme.titleSmall),
            const SizedBox(height: 12),
            TextField(
              controller: _text,
              minLines: 2,
              maxLines: 5,
              maxLength: 1000,
              decoration: const InputDecoration(
                hintText: 'e.g. Reached the temple. Archana starting now.',
              ),
            ),
            if (_photoPath != null) ...[
              ClipRRect(
                borderRadius: BorderRadius.circular(12),
                child: Stack(
                  children: [
                    AspectRatio(
                      aspectRatio: 4 / 3,
                      child: Image.file(
                        File(_photoPath!),
                        fit: BoxFit.cover,
                        cacheWidth: 800, // keep memory low on small phones
                        errorBuilder: (c, e, s) => Container(
                          color: t.colorScheme.surfaceContainerHighest,
                          alignment: Alignment.center,
                          child: const Text('Photo missing. Please add it again.'),
                        ),
                      ),
                    ),
                    Positioned(
                      top: 8,
                      right: 8,
                      child: IconButton.filledTonal(
                        tooltip: 'Remove photo',
                        onPressed: _busy ? null : _removePhoto,
                        icon: const Icon(Icons.close),
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 6),
              Text('Photo saved on this phone.',
                  style: t.textTheme.bodySmall
                      ?.copyWith(color: t.colorScheme.onSurfaceVariant)),
              const SizedBox(height: 12),
            ],
            Row(
              children: [
                Expanded(
                  child: OutlinedButton.icon(
                    onPressed: _busy ? null : () => _pick(ImageSource.camera),
                    icon: const Icon(Icons.photo_camera_outlined),
                    label: const Text('Camera'),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: OutlinedButton.icon(
                    onPressed: _busy ? null : () => _pick(ImageSource.gallery),
                    icon: const Icon(Icons.photo_library_outlined),
                    label: const Text('Gallery'),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 12),
            FilledButton.icon(
              onPressed: _busy ? null : _send,
              icon: const Icon(Icons.send),
              label: const Text('Save & send'),
            ),
          ],
        ),
      ),
    );
  }

  Widget _timeline(BuildContext context) {
    return ListenableBuilder(
      listenable: _s.queue,
      builder: (context, _) {
        final items = _s.queue.itemsFor(_r.id);
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const SectionLabel('Updates from this phone'),
            if (items.isEmpty)
              Text('Nothing sent yet.',
                  style: TextStyle(
                      color: Theme.of(context).colorScheme.onSurfaceVariant))
            else
              for (final i in items) OutboxTile(item: i, queue: _s.queue),
          ],
        );
      },
    );
  }
}

// ---------------------------------------------------------------- outbox

class OutboxTile extends StatelessWidget {
  final OutboxItem item;
  final UploadQueue queue;
  const OutboxTile({super.key, required this.item, required this.queue});

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    final look = lookFor(item, t.colorScheme, DateTime.now());
    final hasPhoto = item.photoPath != null;
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Card(
        child: Padding(
          padding: const EdgeInsets.all(14),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  StatusPill(label: look.label, color: look.color, icon: look.icon),
                  const Spacer(),
                  Text(formatTime(item.createdAt),
                      style: t.textTheme.bodySmall
                          ?.copyWith(color: t.colorScheme.onSurfaceVariant)),
                ],
              ),
              const SizedBox(height: 10),
              if (item.text.isNotEmpty)
                Text(item.text, maxLines: 3, overflow: TextOverflow.ellipsis),
              if (hasPhoto)
                Padding(
                  padding: const EdgeInsets.only(top: 4),
                  child: Row(
                    children: [
                      Icon(Icons.image_outlined,
                          size: 16, color: t.colorScheme.onSurfaceVariant),
                      const SizedBox(width: 4),
                      Text(item.isFinished ? 'Photo sent' : 'Photo attached',
                          style: t.textTheme.bodySmall),
                    ],
                  ),
                ),
              const SizedBox(height: 6),
              Text(look.detail,
                  style: t.textTheme.bodySmall
                      ?.copyWith(color: t.colorScheme.onSurfaceVariant)),
              if (item.status == OutboxStatus.needsAttention ||
                  item.status == OutboxStatus.waiting) ...[
                const SizedBox(height: 10),
                Wrap(
                  spacing: 8,
                  children: [
                    FilledButton.tonal(
                      onPressed: () => queue.retry(item.id),
                      child: const Text('Retry now'),
                    ),
                    if (item.status == OutboxStatus.needsAttention)
                      TextButton(
                        onPressed: () => _confirmRemove(context),
                        child: const Text('Remove'),
                      ),
                  ],
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _confirmRemove(BuildContext context) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: const Text('Remove this update?'),
        content: const Text(
            'It was never delivered. The family will not see it.'),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(c, false),
              child: const Text('Keep')),
          FilledButton(
              onPressed: () => Navigator.pop(c, true),
              child: const Text('Remove')),
        ],
      ),
    );
    if (ok == true) await queue.remove(item.id);
  }
}

class OutboxTab extends StatelessWidget {
  const OutboxTab({super.key});

  @override
  Widget build(BuildContext context) {
    final queue = AppScope.of(context).queue;
    return ListenableBuilder(
      listenable: queue,
      builder: (context, _) {
        final items = queue.items;
        final t = Theme.of(context);
        if (items.isEmpty) {
          return const SingleChildScrollView(
            child: EmptyState(
              icon: Icons.outbox_outlined,
              title: 'Outbox is empty',
              message: 'Updates you send from a visit appear here '
                  'until the family receives them.',
            ),
          );
        }
        // Builder: only the tiles on screen are built, so a long outbox
        // stays smooth on low-end phones.
        return ListView.builder(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, kNavClearance),
          itemCount: items.length + 1,
          itemBuilder: (context, index) {
            if (index == 0) {
              return ResponsiveBody(
                child: Padding(
                  padding: const EdgeInsets.only(bottom: 8),
                  child: Row(
                    children: [
                      Expanded(
                        child: Text(
                          queue.pendingCount == 0
                              ? 'Everything is sent.'
                              : '${queue.pendingCount} not sent yet. '
                                  'They are safe on this phone.',
                          style: t.textTheme.bodyMedium,
                        ),
                      ),
                      if (queue.pendingCount > 0)
                        TextButton.icon(
                          onPressed: queue.retryWaitingNow,
                          icon: const Icon(Icons.refresh),
                          label: const Text('Try now'),
                        ),
                    ],
                  ),
                ),
              );
            }
            final item = items[index - 1];
            return ResponsiveBody(
              key: ValueKey(item.id),
              child: OutboxTile(item: item, queue: queue),
            );
          },
        );
      },
    );
  }
}

// ---------------------------------------------------------------- shifts

class ShiftsTab extends StatefulWidget {
  const ShiftsTab({super.key});

  @override
  State<ShiftsTab> createState() => _ShiftsTabState();
}

class _ShiftsTabState extends State<ShiftsTab> {
  static const _slots = ['morning', 'evening'];
  Map<String, bool>? _shifts;
  String? _error;
  final Set<String> _saving = {};
  bool _started = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_started) return;
    _started = true;
    _load();
  }

  Future<void> _load() async {
    final s = AppScope.of(context);
    try {
      final m = await s.api.getShifts(s.profile.value!.name);
      if (mounted) setState(() {
        _shifts = m;
        _error = null;
      });
    } on NetworkException catch (e) {
      if (mounted) setState(() => _error = '${e.message} Pull down to try again.');
    } on ApiException catch (e) {
      if (mounted) setState(() => _error = e.message);
    }
  }

  Future<void> _toggle(String day, String slot, bool value) async {
    final s = AppScope.of(context);
    final key = '$day|$slot';
    final before = _shifts![key] ?? false;
    setState(() {
      _shifts![key] = value;
      _saving.add(key);
    });
    try {
      await s.api.setShift(s.profile.value!.name, day, slot, value);
    } catch (e) {
      if (!mounted) return;
      setState(() => _shifts![key] = before);
      showMessage(context, "Couldn't save your shift. Check signal and try again.",
          error: true);
    } finally {
      if (mounted) setState(() => _saving.remove(key));
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    final today = DateTime.now();
    final days = [for (var i = 0; i < 7; i++) today.add(Duration(days: i))];
    final shifts = _shifts;
    return RefreshIndicator(
      onRefresh: _load,
      child: ListView(
        physics: const AlwaysScrollableScrollPhysics(),
        padding: const EdgeInsets.fromLTRB(16, 8, 16, kNavClearance),
        children: [
          ResponsiveBody(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text('Tap the times you are free to do visits.',
                    style: t.textTheme.bodyMedium
                        ?.copyWith(color: t.colorScheme.onSurfaceVariant)),
                const SizedBox(height: 12),
                if (_error != null)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 12),
                    child: Text(_error!, style: TextStyle(color: t.colorScheme.error)),
                  ),
                if (shifts == null && _error == null)
                  const Padding(
                    padding: EdgeInsets.all(40),
                    child: Center(child: CircularProgressIndicator()),
                  ),
                if (shifts != null)
                  for (final d in days)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 8),
                      child: Card(
                        child: Padding(
                          padding: const EdgeInsets.symmetric(
                              horizontal: 16, vertical: 12),
                          child: Row(
                            children: [
                              Expanded(
                                child: Text(
                                  d.day == today.day && d.month == today.month
                                      ? 'Today'
                                      : formatDate(d),
                                  style: t.textTheme.titleSmall,
                                ),
                              ),
                              for (final slot in _slots) ...[
                                const SizedBox(width: 8),
                                FilterChip(
                                  label: Text(slot == 'morning'
                                      ? 'Morning'
                                      : 'Evening'),
                                  selected: shifts['${isoDay(d)}|$slot'] ?? false,
                                  onSelected:
                                      _saving.contains('${isoDay(d)}|$slot')
                                          ? null
                                          : (v) => _toggle(isoDay(d), slot, v),
                                ),
                              ],
                            ],
                          ),
                        ),
                      ),
                    ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
