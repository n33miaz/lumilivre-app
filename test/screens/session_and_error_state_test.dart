import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:provider/provider.dart';

import 'package:lumilivre/l10n/app_localizations.dart';
import 'package:lumilivre/models/book.dart';
import 'package:lumilivre/providers/auth.dart';
import 'package:lumilivre/screens/auth/login.dart';
import 'package:lumilivre/screens/book_details.dart';
import 'package:lumilivre/screens/loans_tab.dart';
import 'package:lumilivre/services/api.dart';
import 'package:lumilivre/widgets/app_modal.dart';
import 'package:lumilivre/widgets/change_password_dialog.dart';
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

Never _timeout() => throw TimeoutException('sem resposta');

void main() {
  late AppLocalizations l10n;
  late AuthProvider auth;

  setUpAll(() async => l10n = await AppLocalizations.delegate.load(testLocale));

  Future<void> signIn({bool isInitialPassword = false}) async {
    mockSavedSession(isInitialPassword: isInitialPassword);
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
  });
}
