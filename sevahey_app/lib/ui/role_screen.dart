import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:google_fonts/google_fonts.dart';

import '../state/providers.dart';
import 'common.dart';
import 'theme.dart';

class RoleScreen extends ConsumerStatefulWidget {
  const RoleScreen({super.key});

  @override
  ConsumerState<RoleScreen> createState() => _RoleScreenState();
}

class _RoleScreenState extends ConsumerState<RoleScreen> {
  final _name = TextEditingController();
  Role _role = Role.family;
  bool _saving = false;

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  Future<void> _continue() async {
    final name = _name.text.trim();
    if (name.isEmpty) {
      showMessage(context, 'Please enter your name.', error: true);
      return;
    }
    setState(() => _saving = true);
    try {
      await ref.read(profileProvider.notifier).signIn(Profile(_role, name));
    } catch (_) {
      if (mounted) {
        setState(() => _saving = false);
        showMessage(context, "Couldn't save on this phone. Try again.",
            error: true);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    return Scaffold(
      body: SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(24),
          child: ResponsiveBody(
            maxWidth: 460,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                const SizedBox(height: 48),
                Row(
                  crossAxisAlignment: CrossAxisAlignment.baseline,
                  textBaseline: TextBaseline.alphabetic,
                  children: [
                    Text('Sevahey',
                        style: GoogleFonts.sourceSerif4(
                            fontSize: 26, color: SevaColors.ink)),
                    const SizedBox(width: 8),
                    Text('सेवहे',
                        style: GoogleFonts.notoSansDevanagari(
                            fontSize: 16, color: SevaColors.stone)),
                  ],
                ),
                const SizedBox(height: 40),
                Text('A prayer,',
                    style: t.textTheme.displaySmall?.copyWith(height: 1.1)),
                Text('offered for you.',
                    style: t.textTheme.displaySmall?.copyWith(
                        height: 1.1, fontStyle: FontStyle.italic)),
                const SizedBox(height: 16),
                Text(
                  'Families who cannot travel request a seva. '
                  'A local Sevak offers the prayer and sends updates.',
                  style: GoogleFonts.sourceSerif4(
                      fontSize: 18,
                      fontWeight: FontWeight.w300,
                      color: SevaColors.slate,
                      height: 1.4),
                ),
                const SizedBox(height: 40),
                Text('I am', style: t.textTheme.titleSmall),
                const SizedBox(height: 8),
                SegmentedButton<Role>(
                  segments: const [
                    ButtonSegment(
                        value: Role.family,
                        icon: Icon(Icons.family_restroom_outlined),
                        label: Text('Family')),
                    ButtonSegment(
                        value: Role.sevak,
                        icon: Icon(Icons.volunteer_activism_outlined),
                        label: Text('Sevak')),
                  ],
                  selected: {_role},
                  onSelectionChanged: (s) => setState(() => _role = s.first),
                ),
                const SizedBox(height: 20),
                TextField(
                  controller: _name,
                  textCapitalization: TextCapitalization.words,
                  decoration: const InputDecoration(labelText: 'Your name'),
                  onSubmitted: (_) => _continue(),
                ),
                const SizedBox(height: 24),
                FilledButton(
                  onPressed: _saving ? null : _continue,
                  child: const Text('Continue'),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Shared "Account" tab for both roles.
class AccountTab extends ConsumerWidget {
  const AccountTab({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final p = ref.watch(profileProvider);
    final online = ref.watch(outboxProvider.select((b) => b.online));
    final apiUrl = ref.watch(apiUrlProvider);
    final t = Theme.of(context);
    if (p == null) return const SizedBox.shrink();
    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, kNavClearance),
      children: [
        ResponsiveBody(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Card(
                child: ListTile(
                  leading: CircleAvatar(
                      child: Text(p.name.characters.first.toUpperCase())),
                  title: Text(p.name),
                  subtitle: Text(p.role == Role.family ? 'Family' : 'Sevak'),
                ),
              ),
              const SectionLabel('Connection'),
              Card(
                child: ListTile(
                  leading: Icon(
                      online ? Icons.wifi : Icons.signal_wifi_off_outlined),
                  title: Text(online ? 'Online' : 'Offline'),
                  subtitle: Text('Server: $apiUrl'),
                ),
              ),
              const SizedBox(height: 24),
              OutlinedButton.icon(
                onPressed: () => ref.read(profileProvider.notifier).switchRole(),
                icon: const Icon(Icons.swap_horiz),
                label: const Text('Switch role'),
              ),
              const SizedBox(height: 8),
              Text(
                'Unsent updates stay saved on this phone when you switch.',
                textAlign: TextAlign.center,
                style: t.textTheme.bodySmall
                    ?.copyWith(color: t.colorScheme.onSurfaceVariant),
              ),
            ],
          ),
        ),
      ],
    );
  }
}
