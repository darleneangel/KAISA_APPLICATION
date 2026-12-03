import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

class KaisaThemeController {
  KaisaThemeController._();
  static final KaisaThemeController instance = KaisaThemeController._();
  static const _key = 'kaisa_theme_mode';
  final ValueNotifier<ThemeMode> mode = ValueNotifier(ThemeMode.system);
  SharedPreferences? _preferences;
  String? _accountId;
  int _revision = 0;

  Future<void> restore() async {
    _preferences = await SharedPreferences.getInstance();
    final saved = _preferences?.getString(_key);
    mode.value = ThemeMode.values.firstWhere(
      (candidate) => candidate.name == saved,
      orElse: () => ThemeMode.system,
    );
  }

  void syncWithAccount(SupabaseClient client) {
    Future<void> loadAccount() async {
      final id = client.auth.currentUser?.id;
      if (_accountId == id) return;
      _accountId = id;
      if (id == null) return;
      final revision = _revision;
      try {
        final row = await client
            .from('kaisa_user_preferences')
            .select('theme_mode')
            .eq('user_id', id)
            .maybeSingle();
        if (_accountId != id || revision != _revision || row == null) return;
        final saved = ThemeMode.values.byName(row['theme_mode'] as String);
        await change(saved);
      } catch (_) {
        // Keep the local preference when the account preference is unavailable.
      }
    }

    client.auth.onAuthStateChange.listen((_) => loadAccount());
    loadAccount();
  }

  Future<void> change(ThemeMode next) async {
    _revision++;
    mode.value = next;
    final preferences = _preferences ??= await SharedPreferences.getInstance();
    await preferences.setString(_key, next.name);
  }
}
