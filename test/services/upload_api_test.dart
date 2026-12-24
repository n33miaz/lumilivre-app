import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:lumilivre/services/upload_api.dart';

const _jpeg = [0xFF, 0xD8, 0xFF, 0xE0, 0x00, 0x10];
const _png = [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, 0x00];
final _gif = ascii.encode('GIF89a..');

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory dir;
  late List<String> sent;

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    dir = Directory.systemTemp.createTempSync('upload_api_test');
    sent = [];
  });

  tearDown(() => dir.deleteSync(recursive: true));

  Future<bool> upload(String path, {Uint8List? webBytes}) => http.runWithClient(
    () => UploadApi().uploadProfilePicture(
      '2025001',
      'jwt-leitor',
      path,
      webBytes: webBytes,
    ),
    () => MockClient((request) async {
      sent.add(latin1.decode(request.bodyBytes).toLowerCase());
      return http.Response('', 204);
    }),
  );

  String fileWith(String name, List<int> bytes) =>
      (File('${dir.path}/$name')..writeAsBytesSync(bytes)).path;

  test('PNG sai declarado como PNG', () async {
    expect(await upload(fileWith('foto.png', _png)), isTrue);

    expect(sent.single, contains('content-type: image/png'));
    expect(sent.single, contains('filename="profile.png"'));
  });

  test('JPEG sai declarado como JPEG', () async {
    expect(await upload(fileWith('foto.jpg', _jpeg)), isTrue);

    expect(sent.single, contains('content-type: image/jpeg'));
    expect(sent.single, contains('filename="profile.jpg"'));
  });

  test('o tipo vem do conteudo, nao da extensao', () async {
    expect(await upload(fileWith('foto.jpg', _png)), isTrue);

    expect(sent.single, contains('content-type: image/png'));
  });

  test('bytes lidos no navegador seguem a mesma regra', () async {
    final ok = await upload('blob:foto', webBytes: Uint8List.fromList(_png));

    expect(ok, isTrue);
    expect(sent.single, contains('content-type: image/png'));
  });

  test('outro tipo e recusado sem requisicao', () async {
    expect(await upload(fileWith('foto.gif', _gif)), isFalse);
    expect(sent, isEmpty);
  });

  test('arquivo que nao pode ser lido e recusado sem requisicao', () async {
    expect(await upload('${dir.path}/ausente.jpg'), isFalse);
    expect(sent, isEmpty);
  });
}
