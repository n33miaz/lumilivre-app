import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:lumilivre/l10n/app_localizations.dart';
import 'package:lumilivre/models/library_settings.dart';
import 'package:lumilivre/providers/auth.dart';
import 'package:lumilivre/providers/favorites.dart';
import 'package:lumilivre/providers/settings.dart';
import 'package:lumilivre/services/auth_storage.dart';

const String _token = 'jwt-token-mock-123';

/// App mínimo com um leitor autenticado e [home] como tela.
Future<Widget> readerApp({required Widget home}) async {
  SharedPreferences.setMockInitialValues({});
  FlutterSecureStorage.setMockInitialValues({
    AuthStorage.authTokenKey: _token,
    AuthStorage.userDataKey:
        '{"id":"7","email":"leitor@escola.com","role":"READER",'
        '"readerRegistrationNumber":"2025001","token":"$_token",'
        '"isInitialPassword":false}',
  });

  final settings = SettingsProvider(
    loadSettings: (_) async => LibrarySettings(
      libraryType: LibraryType.school,
      readerCanEditAvatar: true,
      guestAccessEnabled: true,
      features: SettingsFeatures(
        academicFields: true,
        ranking: true,
        contents: true,
      ),
    ),
  );
  await settings.load(_token);

  final auth = AuthProvider();
  await auth.tryAutoLogin();

  return MultiProvider(
    providers: [
      ChangeNotifierProvider<AuthProvider>.value(value: auth),
      ChangeNotifierProvider<SettingsProvider>.value(value: settings),
      ChangeNotifierProvider<FavoritesProvider>(
        create: (_) => FavoritesProvider(),
      ),
    ],
    child: MaterialApp(
      locale: const Locale('pt'),
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      home: home,
    ),
  );
}
