import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'package:lumilivre/screens/ranking_tab.dart';

import '../helpers/reader_app.dart';

void main() {
  testWidgets('tela fechada durante o filtro nao atualiza o estado', (
    tester,
  ) async {
    Completer<http.Response>? pending;
    var filtered = false;

    await http.runWithClient(
      () async {
        await tester.pumpWidget(await readerApp(home: const RankingScreen()));
        await tester.pumpAndSettle();

        pending = Completer<http.Response>();
        await tester.tap(find.byType(FloatingActionButton));
        await tester.pumpAndSettle();
        await tester.tap(find.text('APLICAR FILTROS'));
        await tester.pump();
        expect(filtered, isTrue);

        await tester.pumpWidget(const SizedBox());
        pending!.complete(http.Response('[]', 200));
        await tester.pump();
      },
      () => MockClient((request) async {
        final waiting = pending;
        if (waiting != null && request.url.path.endsWith('/ranking')) {
          filtered = true;
          return waiting.future;
        }
        return http.Response('[]', 204);
      }),
    );

    expect(tester.takeException(), isNull);
  });
}
