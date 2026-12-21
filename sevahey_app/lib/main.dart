import 'dart:async';

import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'api/http_seva_api.dart';
import 'state/providers.dart';
import 'storage/drafts.dart';
import 'storage/local_store.dart';
import 'storage/photo_vault.dart';
import 'sync/upload_queue.dart';
import 'ui/family_screens.dart';
import 'ui/role_screen.dart';
import 'ui/sevak_screens.dart';
import 'ui/theme.dart';

/// The live server (Node + MongoDB on the Oracle box). For a local backend:
/// flutter run --dart-define=API_URL=http://10.0.2.2:4000   (Android emulator)
const apiUrl = String.fromEnvironment('API_URL',
    defaultValue: 'http://sevahey.130-210-71-51.sslip.io');

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();

  final store = await HiveStore.open();
  final vault = await PhotoVault.open();
  final drafts = DraftStore(store);
  final api = HttpSevaApi(apiUrl);
  final queue = UploadQueue(
    store: store,
    api: api,
    readPhoto: readPhotoFile,
    onPhotoSent: vault.discard,
  );

  // Restores the outbox; anything that was mid-upload when the app died is
  // put back in line to send again (safely, thanks to the idempotency key).
  await queue.load();

  // Delete photos nothing points to any more (e.g. app died right after a send).
  unawaited(vault.removeUnused(
      {...queue.photoPathsInUse, ...await drafts.photoPaths()}));

  final profile = await ProfileNotifier.load(store);
  api.token = profile?.token;

  runApp(ProviderScope(
    overrides: [
      storeProvider.overrideWithValue(store),
      apiProvider.overrideWithValue(api),
      apiUrlProvider.overrideWithValue(apiUrl),
      vaultProvider.overrideWithValue(vault),
      draftsProvider.overrideWithValue(drafts),
      uploadQueueProvider.overrideWithValue(queue),
      initialProfileProvider.overrideWithValue(profile),
    ],
    child: const SevaheyApp(),
  ));
}

class SevaheyApp extends ConsumerStatefulWidget {
  const SevaheyApp({super.key});

  @override
  ConsumerState<SevaheyApp> createState() => _SevaheyAppState();
}

class _SevaheyAppState extends ConsumerState<SevaheyApp>
    with WidgetsBindingObserver {
  StreamSubscription<List<ConnectivityResult>>? _conn;

  UploadQueue get _queue => ref.read(uploadQueueProvider);

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    // The saved token expired or was revoked: back to the login screen.
    (ref.read(apiProvider) as HttpSevaApi).onUnauthorized = () => ref
        .read(profileProvider.notifier)
        .signOut(reason: 'Your session ended. Please sign in again.');
    final c = Connectivity();
    _conn = c.onConnectivityChanged.listen(_onConnectivity);
    c.checkConnectivity().then(_onConnectivity);
    _queue.processNow();
  }

  void _onConnectivity(List<ConnectivityResult> r) {
    _queue.setOnline(r.any((x) => x != ConnectivityResult.none));
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // Coming back to the app (after minutes in the background, a phone call,
    // the camera...) is a good moment to try the outbox again right away.
    if (state == AppLifecycleState.resumed) _queue.retryWaitingNow();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _conn?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final profile = ref.watch(profileProvider);
    final Widget home;
    if (profile == null) {
      home = const RoleScreen();
    } else {
      final key = ValueKey('${profile.role.name}:${profile.userId}');
      home = profile.role == Role.family
          ? FamilyHome(key: key)
          : SevakHome(key: key);
    }
    return MaterialApp(
      title: 'Sevahey',
      debugShowCheckedModeBanner: false,
      theme: buildTheme(),
      home: home,
    );
  }
}
