import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:image_picker_platform_interface/image_picker_platform_interface.dart';

import 'package:lumilivre/screens/profile.dart';

import '../helpers/reader_app.dart';

const _jpeg = [0xFF, 0xD8, 0xFF, 0xE0, 0x00, 0x10];

class _FakePicker extends ImagePickerPlatform {
  _FakePicker(this.path);

  final String path;
  ImagePickerOptions? options;

  @override
  Future<XFile?> getImageFromSource({
    required ImageSource source,
    ImagePickerOptions options = const ImagePickerOptions(),
  }) async {
    this.options = options;
    return XFile(path);
  }
}

void main() {
  late Directory dir;
  late ImagePickerPlatform originalPicker;

  setUp(() {
    dir = Directory.systemTemp.createTempSync('profile_photo_test');
    originalPicker = ImagePickerPlatform.instance;
  });

  tearDown(() {
    ImagePickerPlatform.instance = originalPicker;
    dir.deleteSync(recursive: true);
  });

  _FakePicker pickerWith(List<int> bytes) {
    final file = File('${dir.path}/foto')..writeAsBytesSync(bytes);
    return ImagePickerPlatform.instance = _FakePicker(file.path);
  }

  /// Toca no avatar e espera a leitura do arquivo, que é E/S de verdade.
  Future<void> pickPhoto(WidgetTester tester) async {
    await tester.runAsync(() async {
      await tester.tap(find.byType(CircleAvatar).first);
      await Future<void>.delayed(const Duration(milliseconds: 200));
    });
    await tester.pump();
  }

  testWidgets('o seletor recebe o limite de tamanho e a qualidade', (
    tester,
  ) async {
    final picker = pickerWith(_jpeg);

    await http.runWithClient(() async {
      await tester.pumpWidget(await readerApp(home: const ProfileScreen()));
      await tester.pump();
      await pickPhoto(tester);
    }, () => MockClient((_) async => http.Response('{}', 204)));

    expect(picker.options?.maxWidth, 1024);
    expect(picker.options?.maxHeight, 1024);
    expect(picker.options?.imageQuality, 85);
  });

  testWidgets('tipo recusado mostra o erro e nao envia nada', (tester) async {
    pickerWith(ascii.encode('GIF89a..'));
    var uploads = 0;

    await http.runWithClient(
      () async {
        await tester.pumpWidget(await readerApp(home: const ProfileScreen()));
        await tester.pump();
        await pickPhoto(tester);
        await tester.pump(const Duration(seconds: 1));
      },
      () => MockClient((request) async {
        if (request.method == 'POST') uploads++;
        return http.Response('{}', 204);
      }),
    );

    expect(find.text('Não foi possível atualizar a foto.'), findsOneWidget);
    expect(uploads, 0);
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
        await pickPhoto(tester);
        expect(uploadStarted.isCompleted, isTrue);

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
