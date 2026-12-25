import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:provider/provider.dart';

import 'package:lumilivre/l10n/app_localizations.dart';
import 'package:lumilivre/models/book.dart';
import 'package:lumilivre/providers/auth.dart';
import 'package:lumilivre/screens/auth/login.dart';
import 'package:lumilivre/screens/book_details.dart';
import 'package:lumilivre/screens/loans_tab.dart';
import 'package:lumilivre/screens/profile.dart';
import 'package:lumilivre/services/api.dart';
import 'package:lumilivre/widgets/app_modal.dart';
import 'package:lumilivre/widgets/change_password_dialog.dart';
import 'package:lumilivre/widgets/guided_tour.dart';
import 'package:lumilivre/widgets/mandatory_password_dialog.dart';

import '../helpers/session_harness.dart';
import '../helpers/test_helpers.dart';

final _bookId = BookDetailsFixtures.bookResponse['id'] as String;

http.Response _json(Object body) =>
    http.Response.bytes(utf8.encode(jsonEncode(body)), 200);

/// Servidor falso: a ficha sempre responde, as rotas de empréstimo respondem o
/// que o teste mandar.
void _serve(http.Response Function() loans, {List<String>? log}) {
  mockApi((request) async {
    final path = request.url.path;
    log?.add('${request.method} $path');
    if (path.contains('/loan')) return loans();
    if (path.endsWith('/api/books/$_bookId')) {
      return _json(BookDetailsFixtures.bookResponse);
    }
    return http.Response('', 404);
  });
}

/// Como a API e a sessão guardada dizem que a conta não tem leitor vinculado.
const _withoutReader = [('nulo', null), ('vazio', '')];

Never _timeout() => throw TimeoutException('sem resposta');

Map<String, Object?> _loan(String title, {String status = 'ACTIVE'}) => {
  'id': title,
  'bookId': 'b',
  'bookTitle': title,
  'borrowedAt': '2026-03-01T10:00:00Z',
  'dueAt': '2026-03-15T10:00:00Z',
  'status': {'code': status, 'label': status},
};

void main() {
  late AppLocalizations l10n;
  late AuthProvider auth;

  setUpAll(() async => l10n = await AppLocalizations.delegate.load(testLocale));

  Future<void> signIn({
    bool isInitialPassword = false,
    String? registrationNumber = '2025001',
  }) async {
    mockSavedSession(
      isInitialPassword: isInitialPassword,
      registrationNumber: registrationNumber,
    );
    auth = AuthProvider();
    await auth.tryAutoLogin();
  }

  tearDown(() {
    auth.dispose();
    ApiService().transport = null;
  });

  /// Raiz igual à do app: login sem sessão, [child] com ela.
  Widget rootOf(Widget child) => Consumer<AuthProvider>(
    builder: (_, auth, _) => auth.isAuthenticated ? child : const LoginScreen(),
  );

  // Sem `pumpAndSettle`: a capa do livro mantém um indicador girando.
  Future<void> settle(WidgetTester tester) async {
    for (var i = 0; i < 10; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
  }

  /// Liga o `ApiHealth`, como o app faz ao abrir, com um servidor que não atende
  /// ao ping: as leituras que falham ficam esperando em vez de dar erro. O relógio
  /// é o do `tester`, e o monitor é desligado antes de o teste conferir timers.
  Future<void> withSilentServer(Future<void> Function() body) async {
    ApiHealth.instance
      ..resetForTest()
      ..enable(client: MockClient((_) async => _timeout()));
    try {
      await body();
    } finally {
      ApiHealth.instance.resetForTest();
    }
  }

  group('LoansTab', () {
    testWidgets('timeout mostra erro com nova tentativa, nunca lista vazia', (
      tester,
    ) async {
      await signIn();
      _serve(_timeout);
      await tester.pumpWidget(
        sessionApp(
          auth: auth,
          home: const Scaffold(body: LoansTab()),
        ),
      );
      await settle(tester);

      expect(find.text(l10n.loansActiveEmpty), findsNothing);
      expect(find.text(l10n.connectionErrorMessage), findsOneWidget);

      _serve(() => _json([]));
      await tester.tap(find.text(l10n.retryAction));
      await settle(tester);

      expect(find.text(l10n.connectionErrorMessage), findsNothing);
      expect(find.text(l10n.loansActiveEmpty), findsOneWidget);
    });

    for (final (name, registrationNumber) in _withoutReader) {
      testWidgets('conta sem leitor ($name) nao consulta emprestimos', (
        tester,
      ) async {
        await signIn(registrationNumber: registrationNumber);
        final log = <String>[];
        _serve(_timeout, log: log);
        await tester.pumpWidget(
          sessionApp(
            auth: auth,
            home: const Scaffold(body: LoansTab()),
          ),
        );
        await settle(tester);

        expect(find.text(l10n.loanButtonReadersOnly), findsOneWidget);
        expect(find.text(l10n.loansActiveEmpty), findsNothing);
        expect(find.text(l10n.refreshAction), findsNothing);

        await tester.tap(find.text(l10n.loansTabHistory));
        await settle(tester);

        expect(find.text(l10n.loanButtonReadersOnly), findsOneWidget);
        expect(find.text(l10n.loansHistoryEmpty), findsNothing);
        expect(log.where((entry) => entry.contains('/loan')), isEmpty);
      });

      testWidgets('conta sem leitor ($name) troca a senha sem matricula', (
        tester,
      ) async {
        await signIn(registrationNumber: registrationNumber);
        Object? body;
        mockApi((request) async {
          body = jsonDecode(request.body);
          return http.Response('', 204);
        });

        await auth.changePassword('atual', 'nova');

        expect(body, {'currentPassword': 'atual', 'newPassword': 'nova'});
      });
    }

    for (final (name, isGuest, registrationNumber) in [
      ('convidado', true, null),
      ('conta sem leitor', false, null),
      ('leitor', false, '2025001'),
    ]) {
      testWidgets('perfil mostra os emprestimos para: $name', (tester) async {
        if (isGuest) {
          auth = AuthProvider()..loginAsGuest();
        } else {
          await signIn(registrationNumber: registrationNumber);
        }
        final isReader = registrationNumber != null;
        final log = <String>[];
        _serve(() => _json([_loan('Duna')]), log: log);
        await tester.pumpWidget(
          sessionApp(auth: auth, home: const ProfileScreen()),
        );
        await settle(tester);

        expect(
          find.text(l10n.guestLoansTitle),
          isGuest ? findsOneWidget : findsNothing,
        );
        expect(
          find.text(l10n.loanButtonReadersOnly),
          !isGuest && !isReader ? findsOneWidget : findsNothing,
        );
        expect(find.text('Duna'), isReader ? findsWidgets : findsNothing);
        expect(log.any((entry) => entry.contains('/loan')), isReader);
      });
    }

    testWidgets('leitor sem emprestimos mantem os textos de lista vazia', (
      tester,
    ) async {
      await signIn();
      _serve(() => _json([]));
      await tester.pumpWidget(
        sessionApp(
          auth: auth,
          home: const Scaffold(body: LoansTab()),
        ),
      );
      await settle(tester);

      expect(find.text(l10n.loansActiveEmpty), findsOneWidget);
      expect(find.text(l10n.loanButtonReadersOnly), findsNothing);

      await tester.tap(find.text(l10n.loansTabHistory));
      await settle(tester);

      expect(find.text(l10n.loansHistoryEmpty), findsOneWidget);
      expect(find.text(l10n.loanButtonReadersOnly), findsNothing);
    });

    testWidgets('historico vazio nao esconde falha das solicitacoes', (
      tester,
    ) async {
      await signIn();
      mockApi(
        (request) async => request.url.path.endsWith('/history')
            ? _json([])
            : http.Response('', 500),
      );
      await tester.pumpWidget(
        sessionApp(
          auth: auth,
          home: const Scaffold(body: LoansTab()),
        ),
      );
      await settle(tester);
      await tester.tap(find.text(l10n.loansTabHistory));
      await settle(tester);

      expect(find.text(l10n.loansHistoryEmpty), findsNothing);
      expect(find.text(l10n.connectionErrorMessage), findsOneWidget);
    });

    testWidgets('atualizar sem rede mantem a lista e avisa', (tester) async {
      await signIn();
      _serve(
        () => _json([
          {
            'id': 'a',
            'bookId': 'b',
            'bookTitle': 'Livro na mao',
            'borrowedAt': '2026-03-01T10:00:00Z',
            'dueAt': '2026-03-15T10:00:00Z',
            'status': {'code': 'ACTIVE', 'label': 'Ativo'},
          },
        ]),
      );
      await tester.pumpWidget(
        sessionApp(
          auth: auth,
          home: const Scaffold(body: LoansTab()),
        ),
      );
      await settle(tester);
      expect(find.text('Livro na mao'), findsWidgets);

      _serve(_timeout);
      await tester.fling(find.byType(ListView), const Offset(0, 400), 1000);
      await settle(tester);

      expect(find.text('Livro na mao'), findsWidgets);
      expect(find.text(l10n.connectionErrorMessage), findsOneWidget);
    });

    testWidgets('a lista fica na tela enquanto espera o servidor', (
      tester,
    ) async {
      await signIn();
      await withSilentServer(() async {
        _serve(() => _json([_loan('Livro na mao')]));
        await tester.pumpWidget(
          sessionApp(
            auth: auth,
            home: const Scaffold(body: LoansTab()),
          ),
        );
        await settle(tester);

        _serve(_timeout);
        await tester.fling(find.byType(ListView), const Offset(0, 400), 1000);
        await settle(tester);

        expect(ApiHealth.instance.isWaking, isTrue);
        expect(find.text('Livro na mao'), findsWidgets);

        await tester.pump(const Duration(minutes: 5));
        await settle(tester);

        expect(find.text('Livro na mao'), findsWidgets);
        expect(find.text(l10n.connectionErrorMessage), findsOneWidget);
      });
    });

    testWidgets('o historico fica na tela enquanto espera o servidor', (
      tester,
    ) async {
      await signIn();
      await withSilentServer(() async {
        var title = 'Livro devolvido';
        var online = true;
        mockApi((request) async {
          if (!online) _timeout();
          return request.url.path.endsWith('/history')
              ? _json([_loan(title, status: 'RETURNED')])
              : _json([]);
        });
        await tester.pumpWidget(
          sessionApp(
            auth: auth,
            home: const Scaffold(body: LoansTab()),
          ),
        );
        await settle(tester);
        await tester.tap(find.text(l10n.loansTabHistory));
        await settle(tester);
        expect(find.text('Livro devolvido'), findsWidgets);

        online = false;
        await tester.fling(find.byType(ListView), const Offset(0, 400), 1000);
        await settle(tester);

        expect(ApiHealth.instance.isWaking, isTrue);
        expect(find.text('Livro devolvido'), findsWidgets);

        await tester.pump(const Duration(minutes: 5));
        await settle(tester);

        expect(find.text('Livro devolvido'), findsWidgets);
        expect(find.text(l10n.connectionErrorMessage), findsOneWidget);

        // Com o servidor de volta, a atualização troca a lista.
        online = true;
        title = 'Livro mais recente';
        await tester.fling(find.byType(ListView), const Offset(0, 400), 1000);
        await settle(tester);

        expect(find.text('Livro devolvido'), findsNothing);
        expect(find.text('Livro mais recente'), findsWidgets);
      });
    });
  });

  group('BookDetailsScreen', () {
    final book = Book(
      id: _bookId,
      title: 'Duna',
      author: 'Frank Herbert',
      imageUrl: '',
      rating: 4.8,
    );

    testWidgets('sem saber dos emprestimos nao oferece solicitar de novo', (
      tester,
    ) async {
      await signIn();
      _serve(_timeout);
      await tester.pumpWidget(
        sessionApp(
          auth: auth,
          home: BookDetailsScreen(book: book),
        ),
      );
      await settle(tester);

      expect(find.text('Duna'), findsOneWidget);
      expect(find.text(l10n.loanButtonRequest), findsNothing);
      expect(find.text(l10n.connectionErrorMessage), findsOneWidget);

      _serve(() => _json([]));
      await tester.tap(find.text(l10n.retryAction));
      await settle(tester);

      expect(find.text(l10n.loanButtonRequest), findsOneWidget);
    });

    for (final (name, registrationNumber) in _withoutReader) {
      testWidgets(
        'conta sem leitor ($name) ve que solicitar nao vale para ela',
        (tester) async {
          await signIn(registrationNumber: registrationNumber);
          final log = <String>[];
          _serve(() => _json([]), log: log);
          await tester.pumpWidget(
            sessionApp(
              auth: auth,
              home: BookDetailsScreen(book: book),
            ),
          );
          await settle(tester);

          expect(find.text('Duna'), findsOneWidget);
          expect(find.text(l10n.connectionErrorMessage), findsNothing);
          expect(find.text(l10n.retryAction), findsNothing);
          expect(find.text(l10n.loanButtonReadersOnly), findsOneWidget);

          await tester.tap(find.text(l10n.loanButtonReadersOnly));
          await settle(tester);

          expect(log.where((entry) => entry.contains('/loan')), isEmpty);
        },
      );
    }

    for (final (name, registrationNumber, label) in [
      ('sem leitor', null, (AppLocalizations l) => l.loanButtonReadersOnly),
      ('de leitor', '2025001', (AppLocalizations l) => l.likeAction),
    ]) {
      testWidgets('coracao da conta $name', (tester) async {
        await signIn(registrationNumber: registrationNumber);
        _serve(() => _json([]));
        await tester.pumpWidget(
          sessionApp(
            auth: auth,
            home: BookDetailsScreen(book: book),
          ),
        );
        await settle(tester);

        expect(find.byTooltip(label(l10n)), findsOneWidget);
        final heart = tester.widget<InkWell>(
          find.ancestor(
            of: find.byIcon(Icons.favorite_border),
            matching: find.byType(InkWell),
          ),
        );
        expect(heart.onTap != null, registrationNumber != null);
      });
    }

    testWidgets('401 nos emprestimos mantem o livro e convida ao login', (
      tester,
    ) async {
      await signIn();
      _serve(() => http.Response('', 401));
      await tester.pumpWidget(
        sessionApp(
          auth: auth,
          home: BookDetailsScreen(book: book),
        ),
      );
      await settle(tester);

      expect(auth.isAuthenticated, isFalse);
      expect(find.text('Duna'), findsOneWidget);
      expect(find.text(l10n.loanButtonGuest), findsOneWidget);
      expect(find.text(l10n.sessionExpiredMessage), findsOneWidget);
    });

    testWidgets('pedido aceito nao cobre o aviso de sessao expirada', (
      tester,
    ) async {
      await signIn();
      var requested = false;
      mockApi((request) async {
        if (request.method == 'POST') {
          requested = true;
          return http.Response('', 201);
        }
        if (!request.url.path.contains('/loan')) {
          return _json(BookDetailsFixtures.bookResponse);
        }
        return requested ? http.Response('', 401) : _json([]);
      });
      await tester.pumpWidget(
        sessionApp(
          auth: auth,
          home: BookDetailsScreen(book: book),
        ),
      );
      await settle(tester);
      await tester.tap(find.text(l10n.loanButtonRequest));
      await settle(tester);

      expect(requested, isTrue);
      expect(find.text(l10n.loanRequestSent), findsNothing);
      expect(find.text(l10n.sessionExpiredMessage), findsOneWidget);
    });

    testWidgets('quem entra depois nao ve o estado do leitor anterior', (
      tester,
    ) async {
      await signIn();
      _serve(() => _json([]));
      await tester.pumpWidget(
        sessionApp(
          auth: auth,
          home: BookDetailsScreen(book: book),
        ),
      );
      await settle(tester);
      expect(find.text(l10n.loanButtonRequest), findsOneWidget);

      await auth.expireSession(sessionToken);
      await settle(tester);
      await tester.tap(find.text(l10n.loanButtonGuest));
      await settle(tester);

      // Os empréstimos do novo leitor ficam sem resposta: o botão não pode
      // mostrar o que valia para o anterior.
      final pending = Completer<http.Response>();
      mockApi((request) async {
        final path = request.url.path;
        if (path.contains('/loan')) return pending.future;
        if (path.endsWith('/login')) {
          return _json({
            'id': '8',
            'email': 'outro@escola.com',
            'role': 'READER',
            'readerRegistrationNumber': '2025002',
            'token': 'jwt-outro',
          });
        }
        return _json(BookDetailsFixtures.bookResponse);
      });
      final fields = find.byType(TextFormField);
      await tester.enterText(fields.at(0), 'outro');
      await tester.enterText(fields.at(1), 'senha');
      await tester.tap(find.byType(ElevatedButton).first);
      await settle(tester);

      expect(auth.sessionToken, 'jwt-outro');
      expect(find.byType(LoginScreen), findsNothing);
      expect(find.text(l10n.loanButtonRequest), findsNothing);

      pending.complete(_json([]));
      await settle(tester);
      expect(find.text(l10n.loanButtonRequest), findsOneWidget);
    });

    testWidgets('sem exemplar disponivel o botao nao solicita', (tester) async {
      await signIn();
      mockApi(
        (request) async => request.url.path.contains('/loan')
            ? _json([])
            : _json({
                ...BookDetailsFixtures.bookResponse,
                'availableCopies': 0,
              }),
      );
      await tester.pumpWidget(
        sessionApp(
          auth: auth,
          home: BookDetailsScreen(book: book),
        ),
      );
      await settle(tester);

      expect(find.text(l10n.loanButtonUnavailable), findsOneWidget);
    });

    testWidgets('a ficha aparece sem esperar os emprestimos', (tester) async {
      await signIn();
      await withSilentServer(() async {
        _serve(_timeout);
        await tester.pumpWidget(
          sessionApp(
            auth: auth,
            home: BookDetailsScreen(book: book),
          ),
        );
        await settle(tester);

        expect(ApiHealth.instance.isWaking, isTrue);
        expect(find.text('Duna'), findsOneWidget);
        expect(find.text(l10n.loanButtonRequest), findsNothing);

        await tester.pump(const Duration(minutes: 5));
        await settle(tester);

        expect(find.text(l10n.loanButtonRequest), findsNothing);
        expect(find.text(l10n.connectionErrorMessage), findsOneWidget);
      });
    });

    testWidgets('busca antiga nao responde pelo leitor que entrou depois', (
      tester,
    ) async {
      await signIn();
      final previous = Completer<http.Response>();
      mockApi((request) async {
        final path = request.url.path;
        if (path.contains('/loan')) {
          return request.headers['Authorization'] == 'Bearer $sessionToken'
              ? previous.future
              : _json([]);
        }
        if (path.endsWith('/login')) {
          return _json({
            'id': '8',
            'email': 'outro@escola.com',
            'role': 'READER',
            'readerRegistrationNumber': '2025002',
            'token': 'jwt-outro',
          });
        }
        return _json(BookDetailsFixtures.bookResponse);
      });
      await tester.pumpWidget(
        sessionApp(
          auth: auth,
          home: BookDetailsScreen(book: book),
        ),
      );
      await settle(tester);
      await auth.expireSession(sessionToken);
      await settle(tester);
      await tester.tap(find.text(l10n.loanButtonGuest));
      await settle(tester);
      final fields = find.byType(TextFormField);
      await tester.enterText(fields.at(0), 'outro');
      await tester.enterText(fields.at(1), 'senha');
      await tester.tap(find.byType(ElevatedButton).first);
      await settle(tester);
      expect(find.text(l10n.loanButtonRequest), findsOneWidget);

      previous.completeError(TimeoutException('sem resposta'));
      await settle(tester);

      expect(find.text(l10n.loanButtonRequest), findsOneWidget);
    });

    // Sem resposta ao pedido, o servidor pode tê-lo aceitado: só a lista do
    // leitor diz se dá para oferecer o botão de novo.
    for (final (name, status) in [('sem resposta', null), ('504', 504)]) {
      testWidgets('pedido $name so volta a ser oferecido depois de conferir', (
        tester,
      ) async {
        await signIn();
        await withSilentServer(() async {
          var requested = false;
          var online = true;
          mockApi((request) async {
            if (request.method == 'POST') {
              requested = true;
              online = false;
              if (status != null) return http.Response('', status);
            }
            if (!online) _timeout();
            if (!request.url.path.contains('/loan')) {
              return _json(BookDetailsFixtures.bookResponse);
            }
            return _json([
              if (requested && request.url.path.contains('/loan-requests'))
                {..._loan('Duna', status: 'PENDING'), 'bookId': _bookId},
            ]);
          });
          await tester.pumpWidget(
            sessionApp(
              auth: auth,
              home: BookDetailsScreen(book: book),
            ),
          );
          await settle(tester);
          await tester.tap(find.text(l10n.loanButtonRequest));
          await settle(tester);

          expect(requested, isTrue);
          expect(find.text(l10n.loanButtonRequest), findsNothing);

          await tester.pump(const Duration(minutes: 5));
          await settle(tester);

          expect(find.text('Duna'), findsOneWidget);
          expect(find.text(l10n.loanButtonRequest), findsNothing);
          expect(find.text(l10n.retryAction), findsOneWidget);

          online = true;
          await tester.tap(find.text(l10n.retryAction));
          await settle(tester);

          expect(find.text(l10n.loanButtonPending), findsOneWidget);
          expect(find.text(l10n.loanButtonRequest), findsNothing);
        });
      });
    }

    testWidgets('recusa do servidor devolve o botao na hora', (tester) async {
      await signIn();
      final log = <String>[];
      mockApi((request) async {
        log.add(request.method);
        if (request.method == 'POST') {
          return http.Response('{"message":"Limite atingido"}', 422);
        }
        return request.url.path.contains('/loan')
            ? _json([])
            : _json(BookDetailsFixtures.bookResponse);
      });
      await tester.pumpWidget(
        sessionApp(
          auth: auth,
          home: BookDetailsScreen(book: book),
        ),
      );
      await settle(tester);
      await tester.tap(find.text(l10n.loanButtonRequest));
      await settle(tester);

      expect(find.text('Limite atingido'), findsOneWidget);
      expect(find.text(l10n.loanButtonRequest), findsOneWidget);
      expect(log.last, 'POST');
    });
  });

  group('sessao expirada', () {
    testWidgets('volta ao login dizendo o motivo', (tester) async {
      await signIn();
      _serve(() => http.Response('', 401));
      await tester.pumpWidget(
        sessionApp(
          auth: auth,
          home: rootOf(const Scaffold(body: LoansTab())),
        ),
      );
      await settle(tester);

      expect(find.byType(LoginScreen), findsOneWidget);
      expect(find.text(l10n.sessionExpiredMessage), findsOneWidget);
    });

    Future<void> openDialog(WidgetTester tester, Widget dialog) async {
      await tester.pumpWidget(
        sessionApp(
          auth: auth,
          home: rootOf(
            Builder(
              builder: (context) => Scaffold(
                body: TextButton(
                  onPressed: () => showAppDialog<void>(
                    context: context,
                    dismissible: false,
                    builder: (_) => dialog,
                  ),
                  child: const Text('abrir'),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('abrir'));
      await settle(tester);
    }

    testWidgets('401 em segundo plano fecha o dialogo obrigatorio', (
      tester,
    ) async {
      await signIn(isInitialPassword: true);
      _serve(() => http.Response('', 401));
      await openDialog(tester, const MandatoryPasswordDialog());
      expect(find.byType(MandatoryPasswordDialog), findsOneWidget);

      await ApiService()
          .getMyLoans('2025001', sessionToken)
          .then<void>((_) {}, onError: (_) {});
      await settle(tester);

      expect(find.byType(MandatoryPasswordDialog), findsNothing);
      expect(find.byType(LoginScreen), findsOneWidget);
      expect(find.text(l10n.sessionExpiredMessage), findsOneWidget);
    });

    testWidgets('o dialogo obrigatorio oferece sair da conta', (tester) async {
      await signIn(isInitialPassword: true);
      final log = <String>[];
      _serve(() => _json([]), log: log);
      await openDialog(tester, const MandatoryPasswordDialog());

      await tester.tap(find.text(l10n.logout));
      await settle(tester);

      expect(auth.isAuthenticated, isFalse);
      expect(find.byType(MandatoryPasswordDialog), findsNothing);
      expect(find.byType(LoginScreen), findsOneWidget);
      expect(log, contains('POST /api/auth/logout'));
    });

    // Na troca de senha a API responde 403, e não 401, a um token vencido.
    for (final (name, dialog) in [
      ('obrigatorio', const MandatoryPasswordDialog()),
      ('comum', const ChangePasswordDialog()),
    ]) {
      testWidgets('sessao recusada ao trocar a senha sai do dialogo $name', (
        tester,
      ) async {
        await signIn(isInitialPassword: true);
        mockApi((_) async => http.Response('{"message":"Negado"}', 403));
        await openDialog(tester, dialog);

        final fields = find.byType(TextFormField);
        await tester.enterText(fields.at(0), 'senha-atual');
        await tester.enterText(fields.at(1), 'senha-nova');
        await tester.enterText(fields.at(2), 'senha-nova');
        await tester.tap(find.text(l10n.saveAction));
        await settle(tester);

        expect(find.byType(LoginScreen), findsOneWidget);
        expect(find.text(l10n.sessionExpiredMessage), findsOneWidget);
      });
    }

    // A troca revoga o token no servidor antes de a resposta chegar aqui: o 401
    // de outra requisição nesse intervalo é efeito da troca, não sessão vencida.
    for (final (outcome, status) in [('sucesso', 200), ('falha', 500)]) {
      testWidgets('401 durante a troca de senha espera o desfecho: $outcome', (
        tester,
      ) async {
        await signIn(isInitialPassword: true);
        final change = Completer<http.Response>();
        mockApi(
          (request) async =>
              request.method == 'PUT' ? change.future : http.Response('', 401),
        );
        await openDialog(tester, const MandatoryPasswordDialog());
        final fields = find.byType(TextFormField);
        await tester.enterText(fields.at(0), 'senha-atual');
        await tester.enterText(fields.at(1), 'senha-nova');
        await tester.enterText(fields.at(2), 'senha-nova');
        await tester.tap(find.text(l10n.saveAction));
        await tester.pump();

        await ApiService()
            .getMyLoans('2025001', sessionToken)
            .then<void>((_) {}, onError: (_) {});
        await tester.pump();
        expect(auth.sessionToken, sessionToken);

        change.complete(http.Response('{"token":"jwt-novo"}', status));
        await settle(tester);

        expect(find.byType(MandatoryPasswordDialog), findsNothing);
        expect(auth.sessionToken, status == 200 ? 'jwt-novo' : isNull);
        expect(
          find.text(l10n.sessionExpiredMessage),
          status == 200 ? findsNothing : findsOneWidget,
        );
      });
    }

    testWidgets('troca de senha concluida nao entrega o token a outra conta', (
      tester,
    ) async {
      await signIn(isInitialPassword: true);
      final change = Completer<http.Response>();
      mockApi((request) async {
        if (request.method == 'PUT') return change.future;
        if (request.url.path.endsWith('/login')) {
          return _json({
            'id': '8',
            'email': 'outro@escola.com',
            'role': 'READER',
            'token': 'jwt-outro',
          });
        }
        return http.Response('', 204);
      });
      await openDialog(tester, const ChangePasswordDialog());
      final fields = find.byType(TextFormField);
      await tester.enterText(fields.at(0), 'senha-atual');
      await tester.enterText(fields.at(1), 'senha-nova');
      await tester.enterText(fields.at(2), 'senha-nova');
      await tester.tap(find.text(l10n.saveAction));
      await tester.pump();

      await auth.logout();
      await auth.login('outro', 'senha');
      change.complete(http.Response('{"token":"jwt-novo"}', 200));
      await settle(tester);

      expect(auth.sessionToken, 'jwt-outro');
      expect(find.text(l10n.passwordChangedMessage), findsNothing);
    });

    // O diálogo segue montado durante a animação de saída: a resposta que chega
    // nesse intervalo não pode fechar a página que está embaixo dele.
    testWidgets('trocar a senha com o dialogo ja fechado mantem a pagina', (
      tester,
    ) async {
      await signIn();
      final change = Completer<http.Response>();
      mockApi((_) => change.future);
      await tester.pumpWidget(
        sessionApp(
          auth: auth,
          home: Builder(
            builder: (context) => TextButton(
              onPressed: () => Navigator.of(context).push(
                MaterialPageRoute<void>(
                  builder: (context) => Scaffold(
                    body: Center(
                      child: TextButton(
                        onPressed: () => showAppDialog<bool>(
                          context: context,
                          builder: (_) => const ChangePasswordDialog(),
                        ),
                        child: const Text('trocar'),
                      ),
                    ),
                  ),
                ),
              ),
              child: const Text('abrir'),
            ),
          ),
        ),
      );
      await tester.tap(find.text('abrir'));
      await settle(tester);
      await tester.tap(find.text('trocar'));
      await settle(tester);
      final fields = find.byType(TextFormField);
      await tester.enterText(fields.at(0), 'senha-atual');
      await tester.enterText(fields.at(1), 'senha-nova');
      await tester.enterText(fields.at(2), 'senha-nova');
      await tester.tap(find.text(l10n.saveAction));
      await tester.pump();

      await tester.tapAt(const Offset(5, 5));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 20));
      expect(find.byType(ChangePasswordDialog), findsOneWidget);
      change.complete(http.Response('{"token":"jwt-novo"}', 200));
      await settle(tester);

      expect(auth.sessionToken, 'jwt-novo');
      expect(find.byType(ChangePasswordDialog), findsNothing);
      expect(find.text('trocar'), findsOneWidget);
    });

    for (final skip in [false, true]) {
      for (final status in [401, 204]) {
        final action = skip ? 'pular' : 'concluir';
        testWidgets('$action o tour com $status deixa uma tela', (
          tester,
        ) async {
          await signIn();
          mockApi((_) async => http.Response('', status));
          await tester.pumpWidget(
            sessionApp(
              auth: auth,
              home: rootOf(
                Builder(
                  builder: (context) => Scaffold(
                    body: TextButton(
                      onPressed: () => showGuidedTour(context),
                      child: const Text('abrir'),
                    ),
                  ),
                ),
              ),
            ),
          );
          await tester.tap(find.text('abrir'));
          await settle(tester);

          if (skip) {
            await tester.tap(find.text(l10n.tourSkip));
          } else {
            while (find.text(l10n.tourFinish).evaluate().isEmpty) {
              await tester.tap(find.text(l10n.tourNext));
              await settle(tester);
            }
            await tester.tap(find.text(l10n.tourFinish));
          }
          await settle(tester);

          expect(find.text(l10n.tourSkip), findsNothing);
          expect(
            find.byType(LoginScreen),
            status == 401 ? findsOneWidget : findsNothing,
          );
          expect(
            find.text('abrir'),
            status == 401 ? findsNothing : findsOneWidget,
          );
        });
      }
    }
  });
}
