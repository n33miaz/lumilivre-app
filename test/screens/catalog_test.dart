import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:provider/provider.dart';

import 'package:lumilivre/l10n/app_localizations.dart';
import 'package:lumilivre/providers/auth.dart';
import 'package:lumilivre/screens/catalog.dart';

void main() {
  testWidgets('tela fechada durante a leitura local nao atualiza o estado', (
    tester,
  ) async {
    // O canal, e não `setMockInitialValues`: só ele deixa a leitura pendente.
    const channel = MethodChannel('plugins.flutter.io/shared_preferences');
    final messenger = tester.binding.defaultBinaryMessenger;
    final localRead = Completer<Map<String, Object>>();
    var reading = false;
    messenger.setMockMethodCallHandler(channel, (_) {
      reading = true;
      return localRead.future;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));

    await http.runWithClient(() async {
      await tester.pumpWidget(
        ChangeNotifierProvider<AuthProvider>(
          create: (_) => AuthProvider(),
          child: const MaterialApp(
            locale: Locale('pt'),
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            home: CatalogScreen(),
          ),
        ),
      );
      expect(reading, isTrue);

      await tester.pumpWidget(const SizedBox());
      localRead.complete({});
      await tester.pump();
    }, () => MockClient((_) async => http.Response('[]', 200)));

    expect(tester.takeException(), isNull);
  });
}
