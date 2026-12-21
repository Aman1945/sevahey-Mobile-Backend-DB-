import 'dart:convert';

import 'package:flutter/widgets.dart';

import 'api/seva_api.dart';
import 'storage/drafts.dart';
import 'storage/local_store.dart';
import 'storage/photo_vault.dart';
import 'sync/upload_queue.dart';

enum Role { family, sevak }

class Profile {
  final Role role;
  final String name;
  const Profile(this.role, this.name);

  String toJson() => jsonEncode({'role': role.name, 'name': name});

  static Profile? tryParse(String? raw) {
    if (raw == null) return null;
    try {
      final j = jsonDecode(raw) as Map<String, dynamic>;
      return Profile(Role.values.byName(j['role'] as String), j['name'] as String);
    } catch (_) {
      return null;
    }
  }
}

class Services {
  static const _profileKey = 'profile_v1';

  final KeyValueStore store;
  final SevaApi api;
  final UploadQueue queue;
  final PhotoVault vault;
  final DraftStore drafts;
  final String apiUrl;
  final ValueNotifier<Profile?> profile;

  Services({
    required this.store,
    required this.api,
    required this.queue,
    required this.vault,
    required this.drafts,
    required this.apiUrl,
    Profile? initialProfile,
  }) : profile = ValueNotifier(initialProfile);

  static Future<Profile?> loadProfile(KeyValueStore store) async =>
      Profile.tryParse(await store.read(_profileKey));

  Future<void> signIn(Profile p) async {
    await store.write(_profileKey, p.toJson());
    profile.value = p;
  }

  Future<void> switchRole() async {
    await store.delete(_profileKey);
    profile.value = null;
  }
}

class AppScope extends InheritedWidget {
  final Services services;
  const AppScope({super.key, required this.services, required super.child});

  static Services of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<AppScope>()!.services;

  @override
  bool updateShouldNotify(AppScope oldWidget) => services != oldWidget.services;
}
