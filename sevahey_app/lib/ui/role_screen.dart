import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:google_fonts/google_fonts.dart';

import '../api/seva_api.dart';
import '../state/providers.dart';
import 'common.dart';
import 'theme.dart';

/// Seeded demo accounts (see sevahey_backend/scripts/seed.js). Hide them in
/// a real release with --dart-define=DEMO_LOGINS=false.
const _showDemoLogins = bool.fromEnvironment('DEMO_LOGINS', defaultValue: true);
const _demo = {
  Role.family: ('public01', 'Seva@123', 'Rakesh Sharma, Pune'),
  Role.sevak: ('sevak01', 'Seva@123', 'Ravi Shankar Mishra, Varanasi'),
};

class RoleScreen extends ConsumerStatefulWidget {
  const RoleScreen({super.key});

  @override
  ConsumerState<RoleScreen> createState() => _RoleScreenState();
}

class _RoleScreenState extends ConsumerState<RoleScreen> {
  final _loginId = TextEditingController();
  final _password = TextEditingController();
  final _passwordFocus = FocusNode();
  Role _role = Role.family;
  bool _saving = false;
  bool _hidePassword = true;
  String? _error;

  @override
  void initState() {
    super.initState();
    _error = ref.read(profileProvider.notifier).signedOutReason;
  }

  @override
  void dispose() {
    _loginId.dispose();
    _password.dispose();
    _passwordFocus.dispose();
    super.dispose();
  }

  Future<void> _signIn() async {
    final loginId = _loginId.text.trim().toLowerCase();
    final password = _password.text;
    if (loginId.isEmpty || password.isEmpty) {
      setState(() => _error = 'Please enter your Login ID and password.');
      return;
    }
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      final r = await ref.read(apiProvider).login(
          loginId: loginId, password: password, role: _role.name);
      await ref.read(profileProvider.notifier).signIn(Profile.fromLogin(r));
    } on NetworkException catch (e) {
      _fail('${e.message} Signing in needs internet.');
    } on ApiException catch (e) {
      _fail(e.message);
    } catch (_) {
      _fail("Couldn't sign in. Try again.");
    }
  }

  void _fail(String message) {
    if (!mounted) return;
    setState(() {
      _saving = false;
      _error = message;
    });
  }

  void _fillDemo() {
    final (id, pw, _) = _demo[_role]!;
    setState(() {
      _loginId.text = id;
      _password.text = pw;
      _error = null;
    });
  }

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    final isSevak = _role == Role.sevak;
    return Scaffold(
      body: SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(24),
          child: ResponsiveBody(
            maxWidth: 460,
            child: AutofillGroup(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  const SizedBox(height: 32),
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
                  const SizedBox(height: 32),
                  Text('A prayer,',
                      style: t.textTheme.displaySmall?.copyWith(height: 1.1)),
                  Text('offered for you.',
                      style: t.textTheme.displaySmall?.copyWith(
                          height: 1.1, fontStyle: FontStyle.italic)),
                  const SizedBox(height: 32),
                  Text('Sign in as', style: t.textTheme.titleSmall),
                  const SizedBox(height: 8),
                  SegmentedButton<Role>(
                    segments: const [
                      ButtonSegment(
                          value: Role.family,
                          icon: Icon(Icons.family_restroom_outlined),
                          label: Text('Public')),
                      ButtonSegment(
                          value: Role.sevak,
                          icon: Icon(Icons.volunteer_activism_outlined),
                          label: Text('Sevak')),
                    ],
                    selected: {_role},
                    onSelectionChanged: _saving
                        ? null
                        : (s) => setState(() {
                              _role = s.first;
                              _error = null;
                            }),
                  ),
                  const SizedBox(height: 8),
                  Text(
                    isSevak
                        ? 'For Sevaks who visit temples and send updates.'
                        : 'For families who book a seva and follow its updates.',
                    style: t.textTheme.bodySmall
                        ?.copyWith(color: t.colorScheme.onSurfaceVariant),
                  ),
                  const SizedBox(height: 20),
                  TextField(
                    controller: _loginId,
                    enabled: !_saving,
                    autocorrect: false,
                    textInputAction: TextInputAction.next,
                    autofillHints: const [AutofillHints.username],
                    decoration: InputDecoration(
                      labelText: isSevak ? 'Sevak ID' : 'Login ID',
                      hintText: isSevak ? 'e.g. sevak01' : 'e.g. public01',
                      prefixIcon: const Icon(Icons.badge_outlined),
                    ),
                    onSubmitted: (_) => _passwordFocus.requestFocus(),
                  ),
                  const SizedBox(height: 12),
                  TextField(
                    controller: _password,
                    focusNode: _passwordFocus,
                    enabled: !_saving,
                    obscureText: _hidePassword,
                    autofillHints: const [AutofillHints.password],
                    decoration: InputDecoration(
                      labelText: 'Password',
                      prefixIcon: const Icon(Icons.lock_outline),
                      suffixIcon: IconButton(
                        tooltip: _hidePassword ? 'Show password' : 'Hide password',
                        icon: Icon(_hidePassword
                            ? Icons.visibility_outlined
                            : Icons.visibility_off_outlined),
                        onPressed: () =>
                            setState(() => _hidePassword = !_hidePassword),
                      ),
                    ),
                    onSubmitted: (_) => _signIn(),
                  ),
                  if (_error != null) ...[
                    const SizedBox(height: 12),
                    Text(_error!,
                        style: t.textTheme.bodyMedium
                            ?.copyWith(color: t.colorScheme.error)),
                  ],
                  const SizedBox(height: 24),
                  FilledButton(
                    onPressed: _saving ? null : _signIn,
                    child: _saving
                        ? const SizedBox.square(
                            dimension: 18,
                            child: CircularProgressIndicator(strokeWidth: 2))
                        : Text('Sign in as ${_role.label}'),
                  ),
                  if (_showDemoLogins) ...[
                    const SizedBox(height: 24),
                    Card(
                      child: ListTile(
                        leading: const Icon(Icons.key_outlined),
                        title: Text('Demo ${_role.label} account'),
                        subtitle: Text(
                            '${_demo[_role]!.$1} · ${_demo[_role]!.$2}\n${_demo[_role]!.$3}'),
                        isThreeLine: true,
                        trailing: TextButton(
                          onPressed: _saving ? null : _fillDemo,
                          child: const Text('Use'),
                        ),
                      ),
                    ),
                  ],
                ],
              ),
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
                  subtitle: Text([
                    '${p.role.label} · ${p.loginId}',
                    if (p.city.isNotEmpty) p.city,
                  ].join('\n')),
                  isThreeLine: p.city.isNotEmpty,
                ),
              ),
              const SectionLabel('Connection'),
              Card(
                child: ListTile(
                  leading: Icon(
                      online ? Icons.wifi : Icons.signal_wifi_off_outlined),
                  title: Text(online ? 'Online' : 'Offline'),
                ),
              ),
              const SizedBox(height: 24),
              OutlinedButton.icon(
                onPressed: () => ref.read(profileProvider.notifier).signOut(),
                icon: const Icon(Icons.logout),
                label: const Text('Sign out'),
              ),
              const SizedBox(height: 8),
              Text(
                'Unsent updates stay saved on this phone when you sign out.',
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
