import 'dart:convert';

LoginResponse loginResponseFromJson(String str) =>
    LoginResponse.fromJson(json.decode(str));

class LoginResponse {
  final String id;
  final String email;
  final String role;
  final String? readerRegistrationNumber;
  final String token;
  final bool isInitialPassword;
  final bool guidedTourCompleted;

  LoginResponse({
    required this.id,
    required this.email,
    required this.role,
    String? readerRegistrationNumber,
    required this.token,
    required this.isInitialPassword,
    this.guidedTourCompleted = true,
  }) : readerRegistrationNumber = filledNumber(readerRegistrationNumber);

  /// Vazio é o mesmo que ausente: conta sem leitor vinculado. O que não é vazio
  /// fica como veio, porque a API compara com o número que ela guardou.
  static String? filledNumber(String? number) =>
      (number?.trim().isEmpty ?? true) ? null : number;

  factory LoginResponse.fromJson(Map<String, dynamic> json) {
    return LoginResponse(
      id: json["id"]?.toString() ?? '',
      email: json["email"],
      role: json["role"],
      readerRegistrationNumber:
          filledNumber(json["readerRegistrationNumber"]) ??
          filledNumber(json["registrationNumber"]) ??
          filledNumber(json["matriculaAluno"]) ??
          json["studentRegistrationNumber"],
      token: json["token"],
      isInitialPassword:
          json["initialPasswordChange"] ?? json["isInitialPassword"] ?? false,
      // Ausência da chave é tratada como "concluído" para não exibir o tour
      // a usuários existentes.
      guidedTourCompleted: json["guidedTourCompleted"] ?? true,
    );
  }

  Map<String, dynamic> toJson() => {
    "id": id,
    "email": email,
    "role": role,
    "readerRegistrationNumber": readerRegistrationNumber,
    "token": token,
    "initialPasswordChange": isInitialPassword,
    "guidedTourCompleted": guidedTourCompleted,
  };
}
