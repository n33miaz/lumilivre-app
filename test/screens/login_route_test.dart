import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:lumilivre/l10n/app_localizations.dart';
import 'package:lumilivre/models/library_settings.dart';
import 'package:lumilivre/providers/auth.dart';
import 'package:lumilivre/providers/settings.dart';
import 'package:lumilivre/providers/theme.dart';
import 'package:lumilivre/screens/auth/login.dart';
import 'package:lumilivre/services/api.dart';

import '../helpers/session_harness.dart';

const _testLocale = Locale('pt', 'BR');

/// App mínimo com a mesma vizinhança de providers que a tela de login espera,
/// e uma primeira rota qualquer para o login poder ser **empilhado** sobre ela —
/// que é o caso do convidado tocando em "Entrar" dentro do app.
Widget _appWith(AuthProvider auth) {
  return MultiProvider(
    providers: [
      ChangeNotifierProvider<AuthProvider>.value(value: auth),
      ChangeNotifierProvider(create: (_) => SettingsProvider()),
      ChangeNotifierProvider(create: (_) => ThemeProvider()),
    ],
    child: MaterialApp(
      // Idioma fixo: sem isto o teste roda no locale da máquina e o botão que
      // ele procura muda de língua junto. O texto vem do próprio ARB abaixo,
      // então mudar a copy não derruba o teste — mudar o comportamento, sim.
      locale: _testLocale,
      supportedLocales: AppLocalizations.supportedLocales,
      localizationsDelegates: const [
        AppLocalizations.delegate,
        GlobalMaterialLocalizations.delegate,
        GlobalWidgetsLocalizations.delegate,
        GlobalCupertinoLocalizations.delegate,
      ],
      home: Builder(
        builder: (context) => Scaffold(
          body: Center(
            child: ElevatedButton(
              onPressed: () => Navigator.of(
                context,
              ).push(MaterialPageRoute(builder: (_) => const LoginScreen())),
              child: const Text('abrir login'),
            ),
          ),
        ),
      ),
    ),
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late AppLocalizations l10n;

  setUpAll(() async {
    l10n = await AppLocalizations.delegate.load(_testLocale);
  });

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    FlutterSecureStorage.setMockInitialValues({});
  });

  testWidgets('login empilhado nao se fecha sozinho em modo convidado', (
    tester,
  ) async {
    // Regressão: o pop era disparado só por o usuário ser convidado, então a
    // rota se fechava no primeiro frame e todo botão "Entrar" do modo convidado
    // ficava inerte.
    final auth = AuthProvider()..loginAsGuest();

    await tester.pumpWidget(_appWith(auth));
    await tester.tap(find.text('abrir login'));
    await tester.pumpAndSettle();

    expect(find.byType(LoginScreen), findsOneWidget);
  });

  testWidgets('entrar como convidado fecha o login empilhado', (tester) async {
    final auth = AuthProvider()..loginAsGuest();

    await tester.pumpWidget(_appWith(auth));
    await tester.tap(find.text('abrir login'));
    await tester.pumpAndSettle();

    await tester.tap(find.text(l10n.loginAsGuest));
    await tester.pumpAndSettle();

    expect(find.byType(LoginScreen), findsNothing);
    expect(find.text('abrir login'), findsOneWidget);
  });

  // Voltar deixa o login montado durante a animação de saída: a resposta que
  // chega nesse intervalo não pode fechar a página que está embaixo dele.
  testWidgets('entrar com o login ja fechado mantem a pagina', (tester) async {
    addTearDown(() => ApiService().transport = null);
    final auth = AuthProvider()..loginAsGuest();
    final login = Completer<http.Response>();
    mockApi((_) => login.future);

    await tester.pumpWidget(_appWith(auth));
    final navigator = tester.state<NavigatorState>(find.byType(Navigator));
    unawaited(
      navigator.push(
        MaterialPageRoute<void>(
          builder: (_) => const Scaffold(body: Text('ficha do livro')),
        ),
      ),
    );
    await tester.pumpAndSettle();
    unawaited(
      navigator.push(
        MaterialPageRoute<void>(builder: (_) => const LoginScreen()),
      ),
    );
    await tester.pumpAndSettle();
    final fields = find.byType(TextFormField);
    await tester.enterText(fields.at(0), '2025001');
    await tester.enterText(fields.at(1), 'senha');
    await tester.tap(find.text(l10n.loginSubmit));
    await tester.pump();

    navigator.pop();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 20));
    expect(find.byType(LoginScreen), findsOneWidget);
    login.complete(
      http.Response(
        '{"id":"7","email":"leitor@escola.com","role":"READER",'
        '"readerRegistrationNumber":"2025001","token":"$sessionToken"}',
        200,
      ),
    );
    await tester.pumpAndSettle();

    expect(auth.sessionToken, sessionToken);
    expect(find.byType(LoginScreen), findsNothing);
    expect(find.text('ficha do livro'), findsOneWidget);
  });

  testWidgets('sem modo convidado a tela nao oferece entrada de visitante', (
    tester,
  ) async {
    final settings = SettingsProvider(
      loadSettings: (_) async => LibrarySettings.fromJson(const {
        'libraryType': 'SCHOOL',
        'guestAccessEnabled': false,
      }),
    );
    await settings.load('token-de-teste');

    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider(create: (_) => AuthProvider()),
          ChangeNotifierProvider<SettingsProvider>.value(value: settings),
          ChangeNotifierProvider(create: (_) => ThemeProvider()),
        ],
        child: MaterialApp(
          locale: _testLocale,
          supportedLocales: AppLocalizations.supportedLocales,
          localizationsDelegates: const [
            AppLocalizations.delegate,
            GlobalMaterialLocalizations.delegate,
            GlobalWidgetsLocalizations.delegate,
            GlobalCupertinoLocalizations.delegate,
          ],
          home: const LoginScreen(),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text(l10n.loginAsGuest), findsNothing);
  });
}
