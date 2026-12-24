import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:http_parser/http_parser.dart';
import 'package:image_picker/image_picker.dart' show XFile;

import '../utils/constants.dart';
import 'request_context.dart';

class UploadApi {
  static const _jpegSignature = [0xFF, 0xD8, 0xFF];
  static const _pngSignature = [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A];

  Future<bool> uploadProfilePicture(
    String readerRegistrationNumber,
    String token,
    String filePath, {
    Uint8List? webBytes,
  }) async {
    try {
      final bytes = webBytes ?? await XFile(filePath).readAsBytes();
      final type = _imageTypeOf(bytes);
      if (type == null) {
        if (kDebugMode) debugPrint('Foto recusada: tipo não aceito');
        return false;
      }

      final url = Uri.parse(
        '$apiBaseUrl/api/readers/$readerRegistrationNumber/avatar',
      );
      final request = http.MultipartRequest('POST', url);
      request.headers.addAll(await RequestContext.headers(token: token));
      request.files.add(
        http.MultipartFile.fromBytes(
          'file',
          bytes,
          filename: type.filename,
          contentType: type.mediaType,
        ),
      );

      final streamedResponse = await request.send().timeout(ApiTimeouts.upload);
      final response = await http.Response.fromStream(streamedResponse);

      if (response.statusCode == 204) {
        return true;
      }
      // Só o status: o corpo da resposta da API carrega dado do aluno e nunca
      // deve ir para o log (que no Android é legível por qualquer ferramenta de
      // captura ligada ao aparelho).
      if (kDebugMode) debugPrint('Erro upload: status ${response.statusCode}');
      return false;
    } catch (e) {
      if (kDebugMode) debugPrint('Erro ao enviar foto: $e');
      return false;
    }
  }

  /// Tipo da foto pela assinatura do conteúdo.
  ///
  /// A extensão não serve: o seletor pode converter a foto sem trocar o nome do
  /// arquivo, e no navegador o caminho é um `blob:` sem extensão nenhuma.
  static ({String filename, MediaType mediaType})? _imageTypeOf(
    Uint8List bytes,
  ) {
    if (_startsWith(bytes, _jpegSignature)) {
      return (filename: 'profile.jpg', mediaType: MediaType('image', 'jpeg'));
    }
    if (_startsWith(bytes, _pngSignature)) {
      return (filename: 'profile.png', mediaType: MediaType('image', 'png'));
    }
    return null;
  }

  static bool _startsWith(Uint8List bytes, List<int> signature) =>
      bytes.length >= signature.length &&
      listEquals(bytes.sublist(0, signature.length), signature);
}
