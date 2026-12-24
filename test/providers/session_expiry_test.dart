import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;

import 'package:lumilivre/providers/auth.dart';
import 'package:lumilivre/services/api.dart';
import 'package:lumilivre/services/auth_storage.dart';

import '../helpers/session_harness.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late AuthProvider auth;
  late List<String> requestedPaths;

  void answerWith(int status) => mockApi((request) async {
    requestedPaths.add(request.url.path);
    return http.Response('', status);
  });

  setUp(() async {
    mockSavedSession();
    requestedPaths = [];
    auth = AuthProvider();
    await auth.tryAutoLogin();
    expect(auth.isAuthenticated, isTrue);
  });

  tearDown(() {
    auth.dispose();
    ApiService().transport = null;
  });

  // Um por jeito de falar com a rede: serviço com cliente próprio, serviço que
  // usa `http.get` solto, e os que engolem o erro e devolvem vazio.
  final calls = <String, Future<Object?> Function(String token)>{
    'emprestimos': (token) => ApiService().getMyLoans('2025001', token),
    'configuracoes': (token) => ApiService().getSettings(token),
    'cadastro do leitor': (token) =>
        ApiService().getReaderData('2025001', token),
    'ranking': (token) => ApiService().getRanking(token: token),
  };

  for (final MapEntry(key: name, value: call) in calls.entries) {
    test('401 em $name encerra a sessao e apaga o token gravado', () async {
      answerWith(401);

      await call(sessionToken).then<void>((_) {}, onError: (_) {});
      await pumpEventQueue();

      expect(auth.isAuthenticated, isFalse);
      expect(await AuthStorage().getToken(), isNull);
      // Token morto não tem o que revogar no servidor.
      expect(requestedPaths, hasLength(1));
    });
  }

  test('401 de um token que ja nao e o atual nao derruba a sessao', () async {
    answerWith(401);

    await ApiService().getReaderData('2025001', 'jwt-anterior');
    await pumpEventQueue();

    expect(auth.sessionToken, sessionToken);
  });

  test('401 de requisicao sem token nao derruba a sessao', () async {
    answerWith(401);

    await expectLater(ApiService().login('x', 'y'), throwsA(anything));
    await pumpEventQueue();

    expect(auth.sessionToken, sessionToken);
  });

  for (final status in [200, 403, 500]) {
    test('$status nao derruba a sessao', () async {
      answerWith(status);

      await ApiService().getReaderData('2025001', sessionToken);
      await pumpEventQueue();

      expect(auth.sessionToken, sessionToken);
    });
  }

  // A suíte injeta o transporte; este é o caminho do app, em que ele nasce na
  // primeira chamada. Nascer dentro do `runWithClient` faria ele ser ele mesmo.
  test(
    'a primeira chamada pode ser de um servico sem cliente proprio',
    () async {
      ApiService().transport = null;

      expect(await ApiService().getRanking(token: sessionToken), isEmpty);
    },
  );
}
