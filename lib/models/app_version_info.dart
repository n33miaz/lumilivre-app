import '../utils/parsers.dart';

/// Informações de versão do app devolvidas por `GET /api/app-version`.
///
/// Endpoint público (sem autenticação) usado para o gate de atualização
/// obrigatória. Os builds ([latestBuild] / [minSupportedBuild]) são comparados
/// por número inteiro contra o `buildNumber` de runtime.
class AppVersionInfo {
  final int latestBuild;
  final int minSupportedBuild;
  final bool forceUpdate;
  final String? updateMessage;
  final String? storeUrl;

  const AppVersionInfo({
    required this.latestBuild,
    required this.minSupportedBuild,
    required this.forceUpdate,
    this.updateMessage,
    this.storeUrl,
  });

  factory AppVersionInfo.fromJson(Map<String, dynamic> json) {
    return AppVersionInfo(
      latestBuild: safeParseInt(json['latestBuild']),
      minSupportedBuild: safeParseInt(json['minSupportedBuild']),
      forceUpdate: json['forceUpdate'] == true,
      updateMessage: _stringOrNull(json['updateMessage']),
      storeUrl: _stringOrNull(json['storeUrl']),
    );
  }

  static String? _stringOrNull(dynamic value) {
    if (value == null) {
      return null;
    }
    final text = value.toString().trim();
    return text.isEmpty ? null : text;
  }
}
