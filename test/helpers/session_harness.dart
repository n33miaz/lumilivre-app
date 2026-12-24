/// Sessão gravada e rede falsa para testes que passam pelo `ApiService`.
library;

import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:lumilivre/l10n/app_localizations.dart';
import 'package:lumilivre/providers/auth.dart';
import 'package:lumilivre/providers/favorites.dart';
import 'package:lumilivre/providers/settings.dart';
import 'package:lumilivre/providers/theme.dart';
import 'package:lumilivre/services/api.dart';
import 'package:lumilivre/services/auth_storage.dart';

const testLocale = Locale('pt', 'BR');
const sessionToken = 'jwt-atual';

/// Grava uma sessão, como o app encontraria ao abrir: de leitor ou, com
/// [isReader] falso, de bibliotecário sem leitor vinculado.
void mockSavedSession({bool isInitialPassword = false, bool isReader = true}) {
  final account = isReader
      ? '"role":"READER","readerRegistrationNumber":"2025001"'
      : '"role":"LIBRARIAN","readerRegistrationNumber":null';
  SharedPreferences.setMockInitialValues({});
  FlutterSecureStorage.setMockInitialValues({
    AuthStorage.authTokenKey: sessionToken,
    AuthStorage.userDataKey:
        '{"id":"7","email":"leitor@escola.com",$account,'
        '"token":"$sessionToken",'
        '"isInitialPassword":$isInitialPassword}',
  });
}

/// Troca a rede do `ApiService` por [handler].
void mockApi(Future<http.Response> Function(http.Request request) handler) =>
    ApiService().transport = MockClient(handler);

/// [home] com os providers e as traduções que as telas esperam.
Widget sessionApp({required AuthProvider auth, required Widget home}) {
  return MultiProvider(
    providers: [
      ChangeNotifierProvider<AuthProvider>.value(value: auth),
      ChangeNotifierProvider(create: (_) => SettingsProvider()),
      ChangeNotifierProvider(create: (_) => ThemeProvider()),
      ChangeNotifierProvider(create: (_) => FavoritesProvider()),
    ],
    child: MaterialApp(
      locale: testLocale,
      supportedLocales: AppLocalizations.supportedLocales,
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      home: home,
    ),
  );
}
