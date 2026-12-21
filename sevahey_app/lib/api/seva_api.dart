import '../models.dart';

/// The request never got a clear answer: no signal, timeout, dropped socket.
/// The server may or may not have received it, so it is always safe to retry
/// with the same idempotency key.
class NetworkException implements Exception {
  final String message;
  NetworkException(this.message);
  @override
  String toString() => message;
}

/// The server answered with an error.
class ApiException implements Exception {
  final int statusCode;
  final String message;
  ApiException(this.statusCode, this.message);

  /// 5xx, 408 and 429 are temporary. Other 4xx mean retrying won't help.
  bool get retriable =>
      statusCode >= 500 || statusCode == 408 || statusCode == 429;

  @override
  String toString() => message;
}

/// The signed-in account, as the server returns it from /auth/login.
class LoginResult {
  final String token;
  final String userId;
  final String loginId;
  final String name;

  /// 'family' (Public) or 'sevak'.
  final String role;
  final String city;
  const LoginResult({
    required this.token,
    required this.userId,
    required this.loginId,
    required this.name,
    required this.role,
    required this.city,
  });
}

abstract class SevaApi {
  /// Checks the Login ID and password. [role] is 'family' or 'sevak'; the
  /// server refuses an ID of the other kind with a plain message.
  Future<LoginResult> login(
      {required String loginId, required String password, required String role});

  /// Sent as a Bearer token on every call. Null when signed out.
  set token(String? value);

  /// Headers for loading a protected URL directly (e.g. Image.network).
  Map<String, String> get authHeaders;

  Future<List<SevaRequest>> listRequests({String? familyName, String? sevakName});

  Future<SevaRequest> createRequest({
    required String idempotencyKey,
    required String familyName,
    required String sevaType,
    required String place,
    required DateTime date,
    required String notes,
  });

  Future<SevaRequest> acceptRequest(String requestId, String sevakName);

  Future<SevaRequest> completeRequest(String requestId);

  /// Keys look like "2026-12-21|morning".
  Future<Map<String, bool>> getShifts(String sevakName);

  Future<void> setShift(
      String sevakName, String date, String slot, bool available);

  /// Returns the server's id for the update. Calling twice with the same
  /// [idempotencyKey] returns the same id and stores the update once.
  Future<String> uploadUpdate({
    required String idempotencyKey,
    required String requestId,
    required String text,
    List<int>? photoBytes,
    String? photoName,
  });

  /// When [asFamily] is true the server records that the family has seen them.
  Future<List<ServerUpdate>> listUpdates(String requestId,
      {bool asFamily = false});

  /// updateId -> seen by family.
  Future<Map<String, bool>> seenStatus(List<String> updateIds);

  /// Full URL for a server photo path.
  String photoUrl(String path);
}
