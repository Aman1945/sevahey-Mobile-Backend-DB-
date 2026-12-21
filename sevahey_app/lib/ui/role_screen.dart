import 'package:flutter/material.dart';

import '../services.dart';
import 'common.dart';

class RoleScreen extends StatefulWidget {
  const RoleScreen({super.key});

  @override
  State<RoleScreen> createState() => _RoleScreenState();
}

class _RoleScreenState extends State<RoleScreen> {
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
      await AppScope.of(context).signIn(Profile(_role, name));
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
                Text('Sevahey',
                    style: t.textTheme.headlineMedium
                        ?.copyWith(fontWeight: FontWeight.w700)),
                const SizedBox(height: 8),
                Text(
                  'Families who cannot travel request a seva. '
                  'Local Sevaks offer the prayer and send updates.',
                  style: t.textTheme.bodyLarge
                      ?.copyWith(color: t.colorScheme.onSurfaceVariant),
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
class AccountTab extends StatelessWidget {
  const AccountTab({super.key});

  @override
  Widget build(BuildContext context) {
    final s = AppScope.of(context);
    final p = s.profile.value!;
    final t = Theme.of(context);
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
                child: ListenableBuilder(
                  listenable: s.queue,
                  builder: (context, _) => ListTile(
                    leading: Icon(s.queue.isOnline
                        ? Icons.wifi
                        : Icons.signal_wifi_off_outlined),
                    title: Text(s.queue.isOnline ? 'Online' : 'Offline'),
                    subtitle: Text('Server: ${s.apiUrl}'),
                  ),
                ),
              ),
              const SizedBox(height: 24),
              OutlinedButton.icon(
                onPressed: () => s.switchRole(),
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
