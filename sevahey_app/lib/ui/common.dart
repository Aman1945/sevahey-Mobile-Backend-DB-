import 'package:flutter/material.dart';

import '../models.dart';
import '../sync/upload_queue.dart';

/// Space the content leaves at the bottom so the floating bar never covers it.
const double kNavClearance = 104;

/// Keeps content readable on tablets: centred, never wider than [maxWidth].
class ResponsiveBody extends StatelessWidget {
  final Widget child;
  final double maxWidth;
  const ResponsiveBody({super.key, required this.child, this.maxWidth = 760});

  @override
  Widget build(BuildContext context) => Align(
        alignment: Alignment.topCenter,
        child: ConstrainedBox(
          constraints: BoxConstraints(maxWidth: maxWidth),
          child: child,
        ),
      );
}

class NavItem {
  final IconData icon;
  final IconData selectedIcon;
  final String label;
  final int badge;
  const NavItem(this.icon, this.selectedIcon, this.label, {this.badge = 0});
}

/// Pill-shaped bottom bar that floats above the content.
/// Use with `Scaffold(extendBody: true, bottomNavigationBar: FloatingNavBar(...))`.
class FloatingNavBar extends StatelessWidget {
  final int index;
  final List<NavItem> items;
  final ValueChanged<int> onTap;
  const FloatingNavBar(
      {super.key, required this.index, required this.items, required this.onTap});

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return SafeArea(
      top: false,
      minimum: const EdgeInsets.only(bottom: 12),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16),
        child: Center(
          heightFactor: 1,
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 460),
            child: Material(
              color: Colors.white,
              elevation: 6,
              shadowColor: Colors.black26,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(32),
                side: BorderSide(color: cs.outlineVariant),
              ),
              child: Padding(
                padding: const EdgeInsets.all(6),
                child: Row(
                  children: [
                    for (var i = 0; i < items.length; i++)
                      Expanded(
                        child: _NavButton(
                          item: items[i],
                          selected: i == index,
                          onTap: () => onTap(i),
                        ),
                      ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _NavButton extends StatelessWidget {
  final NavItem item;
  final bool selected;
  final VoidCallback onTap;
  const _NavButton(
      {required this.item, required this.selected, required this.onTap});

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final fg = selected ? cs.onPrimaryContainer : cs.onSurfaceVariant;
    return Semantics(
      selected: selected,
      button: true,
      label: item.label,
      child: InkWell(
        borderRadius: BorderRadius.circular(26),
        onTap: onTap,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 180),
          height: 56,
          decoration: BoxDecoration(
            color: selected ? cs.primaryContainer : Colors.transparent,
            borderRadius: BorderRadius.circular(26),
          ),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Badge(
                isLabelVisible: item.badge > 0,
                label: Text('${item.badge}'),
                child: Icon(selected ? item.selectedIcon : item.icon,
                    color: fg, size: 22),
              ),
              const SizedBox(height: 2),
              Text(
                item.label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 12,
                  color: fg,
                  fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Thin strip shown when the phone is offline or updates need attention.
class ConnectionBanner extends StatelessWidget {
  final UploadQueue queue;
  final VoidCallback? onOpenOutbox;
  const ConnectionBanner({super.key, required this.queue, this.onOpenOutbox});

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: queue,
      builder: (context, _) {
        final cs = Theme.of(context).colorScheme;
        String? text;
        var bg = cs.secondaryContainer;
        var fg = cs.onSecondaryContainer;
        var icon = Icons.cloud_off_outlined;
        if (!queue.isOnline) {
          text = queue.pendingCount > 0
              ? 'No internet. ${queue.pendingCount} update(s) are saved on this '
                  'phone and will send when signal returns.'
              : 'No internet. Anything you save stays on this phone.';
        } else if (queue.needsAttentionCount > 0) {
          text = '${queue.needsAttentionCount} update(s) could not be sent. '
              'Open Outbox to fix.';
          bg = cs.errorContainer;
          fg = cs.onErrorContainer;
          icon = Icons.error_outline;
        }
        if (text == null) return const SizedBox.shrink();
        return Material(
          color: bg,
          child: InkWell(
            onTap: onOpenOutbox,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
              child: Row(
                children: [
                  Icon(icon, size: 18, color: fg),
                  const SizedBox(width: 10),
                  Expanded(
                      child: Text(text, style: TextStyle(color: fg, fontSize: 13))),
                ],
              ),
            ),
          ),
        );
      },
    );
  }
}

class StatusLook {
  final String label;
  final String detail;
  final IconData icon;
  final Color color;
  const StatusLook(this.label, this.detail, this.icon, this.color);
}

/// Plain-language wording for every outbox state.
StatusLook lookFor(OutboxItem i, ColorScheme cs, DateTime now) {
  switch (i.status) {
    case OutboxStatus.savedOnDevice:
      return StatusLook('Saved on this phone',
          i.lastError ?? 'It will send automatically.',
          Icons.phone_android, cs.secondary);
    case OutboxStatus.sending:
      return StatusLook('Sending…',
          'You can close the app. It will finish later if needed.',
          Icons.upload_outlined, cs.primary);
    case OutboxStatus.waiting:
      final when = i.nextAttemptAt == null
          ? 'soon'
          : relativeFuture(i.nextAttemptAt!, now);
      return StatusLook(
          'Will try again',
          'Saved on this phone. Trying again $when.'
              '${i.lastError == null ? '' : ' (${i.lastError})'}',
          Icons.schedule,
          Colors.orange.shade800);
    case OutboxStatus.needsAttention:
      return StatusLook('Not sent',
          i.lastError ?? 'Tap Retry to send again.', Icons.error_outline, cs.error);
    case OutboxStatus.sent:
      return StatusLook('Sent', "The family hasn't opened it yet.",
          Icons.check, Colors.green.shade700);
    case OutboxStatus.delivered:
      return StatusLook('Family received it', 'They have opened this update.',
          Icons.done_all, Colors.green.shade800);
  }
}

class StatusPill extends StatelessWidget {
  final String label;
  final Color color;
  final IconData? icon;
  const StatusPill({super.key, required this.label, required this.color, this.icon});

  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
        decoration: BoxDecoration(
          color: color.withValues(alpha: 0.1),
          borderRadius: BorderRadius.circular(20),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (icon != null) ...[
              Icon(icon, size: 14, color: color),
              const SizedBox(width: 4),
            ],
            Text(label,
                style: TextStyle(
                    color: color, fontSize: 12, fontWeight: FontWeight.w600)),
          ],
        ),
      );
}

Color sevaStatusColor(SevaStatus s, ColorScheme cs) => switch (s) {
      SevaStatus.requested => Colors.orange.shade800,
      SevaStatus.assigned => cs.primary,
      SevaStatus.completed => Colors.green.shade700,
    };

class EmptyState extends StatelessWidget {
  final IconData icon;
  final String title;
  final String message;
  final Widget? action;
  const EmptyState(
      {super.key,
      required this.icon,
      required this.title,
      required this.message,
      this.action});

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(32, 64, 32, kNavClearance),
      child: Column(
        children: [
          Icon(icon, size: 40, color: t.colorScheme.outline),
          const SizedBox(height: 12),
          Text(title, style: t.textTheme.titleMedium, textAlign: TextAlign.center),
          const SizedBox(height: 6),
          Text(message,
              style: t.textTheme.bodyMedium
                  ?.copyWith(color: t.colorScheme.onSurfaceVariant),
              textAlign: TextAlign.center),
          if (action != null) ...[const SizedBox(height: 16), action!],
        ],
      ),
    );
  }
}

class SectionLabel extends StatelessWidget {
  final String text;
  const SectionLabel(this.text, {super.key});

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.fromLTRB(4, 20, 4, 8),
        child: Text(text.toUpperCase(),
            style: Theme.of(context).textTheme.labelMedium?.copyWith(
                letterSpacing: 0.8,
                color: Theme.of(context).colorScheme.onSurfaceVariant)),
      );
}

void showMessage(BuildContext context, String text, {bool error = false}) {
  final cs = Theme.of(context).colorScheme;
  ScaffoldMessenger.of(context)
    ..hideCurrentSnackBar()
    ..showSnackBar(SnackBar(
      content: Text(text),
      backgroundColor: error ? cs.error : null,
      margin: const EdgeInsets.fromLTRB(16, 0, 16, kNavClearance - 8),
    ));
}

const _months = [
  'Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun',
  'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'
];
const _days = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];

String formatDate(DateTime d) =>
    '${_days[d.weekday - 1]}, ${d.day} ${_months[d.month - 1]}';

String formatTime(DateTime d) {
  final h = d.hour % 12 == 0 ? 12 : d.hour % 12;
  final m = d.minute.toString().padLeft(2, '0');
  return '$h:$m ${d.hour < 12 ? 'AM' : 'PM'}';
}

String formatDateTime(DateTime d) => '${formatDate(d)}, ${formatTime(d)}';

String relativeFuture(DateTime t, DateTime now) {
  final s = t.difference(now).inSeconds;
  if (s <= 1) return 'now';
  if (s < 60) return 'in ${s}s';
  return 'in ${(s / 60).ceil()} min';
}

String isoDay(DateTime d) =>
    '${d.year}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';
