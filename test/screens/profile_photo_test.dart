import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:image_picker_platform_interface/image_picker_platform_interface.dart';
import 'package:provider/provider.dart';

import 'package:lumilivre/providers/auth.dart';
import 'package:lumilivre/screens/profile.dart';
import 'package:lumilivre/services/api.dart';

import '../helpers/reader_app.dart';

const _jpeg = [0xFF, 0xD8, 0xFF, 0xE0, 0x00, 0x10];
const _uploadingMessage = 'Enviando foto...';
const _successMessage = 'Foto atualizada.';
const _expiredMessage = 'Sua sessão expirou. Entre novamente para continuar.';
const _errorMessage = 'Não foi possível atualizar a foto.';

class _FakePicker extends ImagePickerPlatform {
  _FakePicker(this.pick);

  final FutureOr<XFile> Function() pick;
  ImagePickerOptions? options;

  @override
  Future<XFile?> getImageFromSource({
    required ImageSource source,
    ImagePickerOptions options = const ImagePickerOptions(),
  }) async {
    this.options = options;
    return pick();
  }
}

class _UnreadableFile extends XFile {
  _UnreadableFile() : super('foto');

  @override
  Future<Uint8List> readAsBytes() async =>
      throw const FileSystemException('arquivo ilegível');
}

void main() {
  late Directory dir;
  late ImagePickerPlatform originalPicker;

  setUp(() {
    dir = Directory.systemTemp.createTempSync('profile_photo_test');
    originalPicker = ImagePickerPlatform.instance;
  });

  tearDown(() {
    // Sem isto o cliente falso do primeiro teste ficaria nos seguintes.
    ApiService().transport = null;
    ImagePickerPlatform.instance = originalPicker;
    dir.deleteSync(recursive: true);
  });

  _FakePicker pickerWith(List<int> bytes) {
    final file = File('${dir.path}/foto')..writeAsBytesSync(bytes);
    return ImagePickerPlatform.instance = _FakePicker(() => XFile(file.path));
  }

  /// Toca no avatar e espera até [done], sem prazo fixo: a leitura do arquivo é
  /// E/S de verdade e a pasta do teste só pode sumir depois dela.
  Future<void> pickPhoto(
    WidgetTester tester, {
    required bool Function() done,
  }) async {
    await tester.tap(find.byType(CircleAvatar).first);

    final elapsed = Stopwatch()..start();
    while (!done()) {
      if (elapsed.elapsed > const Duration(seconds: 30)) {
        fail('O envio da foto não terminou.');
      }
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 5)),
      );
      await tester.pump(const Duration(milliseconds: 20));
    }
  }

  bool shows(String text) => find.text(text).evaluate().isNotEmpty;

  testWidgets('o seletor recebe o limite de tamanho e a qualidade', (
    tester,
  ) async {
    final picker = pickerWith(_jpeg);

    await http.runWithClient(() async {
      await tester.pumpWidget(await readerApp(home: const ProfileScreen()));
      await tester.pump();
      await pickPhoto(tester, done: () => shows(_successMessage));
    }, () => MockClient((_) async => http.Response('{}', 204)));

    expect(find.byIcon(Icons.edit), findsOneWidget);
    expect(picker.options?.maxWidth, 1024);
    expect(picker.options?.maxHeight, 1024);
    expect(picker.options?.imageQuality, 85);
  });

  // Quem troca a foto com sucesso é o leitor do teste acima, com a configuração
  // ligada; estes são os casos em que a foto só aparece.
  for (final (name, registrationNumber, readerCanEditAvatar) in [
    ('conta sem leitor (nulo)', null, true),
    ('conta sem leitor (vazio)', '', true),
    ('leitor com a configuracao desligada', '2025001', false),
  ]) {
    testWidgets('$name nao troca a foto', (tester) async {
      final picker = pickerWith(_jpeg);

      await http.runWithClient(() async {
        await tester.pumpWidget(
          await readerApp(
            home: const ProfileScreen(),
            registrationNumber: registrationNumber,
            readerCanEditAvatar: readerCanEditAvatar,
          ),
        );
        await tester.pump();
        await tester.tap(find.byType(CircleAvatar).first);
        await tester.pump(const Duration(seconds: 1));
      }, () => MockClient((_) async => http.Response('{}', 204)));

      expect(find.byType(CircleAvatar), findsOneWidget);
      expect(find.byIcon(Icons.edit), findsNothing);
      expect(picker.options, isNull);
    });
  }

  testWidgets('tipo recusado mostra o erro e nao envia nada', (tester) async {
    pickerWith(ascii.encode('GIF89a..'));
    var uploads = 0;

    await http.runWithClient(
      () async {
        await tester.pumpWidget(await readerApp(home: const ProfileScreen()));
        await tester.pump();
        await pickPhoto(tester, done: () => shows(_errorMessage));
      },
      () => MockClient((request) async {
        if (request.method == 'POST') uploads++;
        return http.Response('{}', 204);
      }),
    );

    expect(find.text(_errorMessage), findsOneWidget);
    expect(uploads, 0);
  });

  /// A galeria e a leitura podem falhar antes de existir envio: sem o aviso, o
  /// leitor ficava sem resposta ou só com "Enviando foto...".
  Future<void> expectErrorWithoutUpload(WidgetTester tester) async {
    var uploads = 0;

    await http.runWithClient(
      () async {
        await tester.pumpWidget(await readerApp(home: const ProfileScreen()));
        await tester.pump();
        await tester.tap(find.byType(CircleAvatar).first);
        await tester.pump();
        await tester.pump(const Duration(seconds: 1));
      },
      () => MockClient((request) async {
        if (request.method == 'POST') uploads++;
        return http.Response('{}', 204);
      }),
    );

    expect(tester.takeException(), isNull);
    expect(find.text(_errorMessage), findsOneWidget);
    expect(uploads, 0);
  }

  testWidgets('falha ao abrir a galeria mostra o erro', (tester) async {
    ImagePickerPlatform.instance = _FakePicker(
      () => throw PlatformException(code: 'photo_access_denied'),
    );

    await expectErrorWithoutUpload(tester);
  });

  testWidgets('falha ao ler a foto escolhida mostra o erro', (tester) async {
    ImagePickerPlatform.instance = _FakePicker(_UnreadableFile.new);

    await expectErrorWithoutUpload(tester);
  });

  /// Os avisos entram em fila, então um segundo aviso só apareceria depois de o
  /// da sessão sair: olhar uma vez só não basta.
  Future<void> expectOnlyExpiredMessage(WidgetTester tester) async {
    var expiredShown = false;
    for (var i = 0; i < 40; i++) {
      await tester.pump(const Duration(milliseconds: 500));
      expiredShown |= shows(_expiredMessage);
      expect(find.text(_errorMessage), findsNothing);
      if (expiredShown) expect(find.text(_uploadingMessage), findsNothing);
    }
    expect(expiredShown, isTrue);
  }

  testWidgets('sessao expirada no envio mantem o aviso de sessao', (
    tester,
  ) async {
    pickerWith(_jpeg);

    await http.runWithClient(
      () async {
        await tester.pumpWidget(await readerApp(home: const ProfileScreen()));
        await tester.pump();
        await pickPhoto(tester, done: () => shows(_expiredMessage));
        await expectOnlyExpiredMessage(tester);
      },
      () => MockClient(
        (request) async =>
            http.Response('{}', request.method == 'POST' ? 401 : 204),
      ),
    );
  });

  testWidgets('sessao expirada com a galeria aberta mantem o aviso', (
    tester,
  ) async {
    final photo = Completer<XFile>();
    ImagePickerPlatform.instance = _FakePicker(() => photo.future);

    await http.runWithClient(() async {
      await tester.pumpWidget(await readerApp(home: const ProfileScreen()));
      await tester.pump();
      await tester.tap(find.byType(CircleAvatar).first);
      final auth = tester
          .element(find.byType(ProfileScreen))
          .read<AuthProvider>();
      await auth.expireSession(auth.sessionToken!);
      await tester.pump();
      photo.complete(_UnreadableFile());
      await expectOnlyExpiredMessage(tester);
    }, () => MockClient((_) async => http.Response('{}', 204)));
  });

  testWidgets('tela fechada durante o envio nao recarrega o cabecalho', (
    tester,
  ) async {
    pickerWith(_jpeg);
    final uploadStarted = Completer<void>();
    final uploadResponse = Completer<http.Response>();

    await http.runWithClient(
      () async {
        await tester.pumpWidget(await readerApp(home: const ProfileScreen()));
        await tester.pump();
        await pickPhoto(tester, done: () => uploadStarted.isCompleted);

        await tester.pumpWidget(const SizedBox());
        await tester.runAsync(() async {
          uploadResponse.complete(http.Response('', 204));
          await Future<void>.delayed(const Duration(milliseconds: 50));
        });
        await tester.pump();
      },
      () => MockClient((request) async {
        if (request.method != 'POST') return http.Response('{}', 204);
        uploadStarted.complete();
        return uploadResponse.future;
      }),
    );

    expect(tester.takeException(), isNull);
  });
}
