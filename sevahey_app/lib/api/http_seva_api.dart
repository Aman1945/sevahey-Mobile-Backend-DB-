import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:http/http.dart' as http;

import '../models.dart';
import 'seva_api.dart';

class HttpSevaApi implements SevaApi {
  final String _base;
  final http.Client _client;
  final Duration timeout;
  final Duration uploadTimeout;

  HttpSevaApi(
    String baseUrl, {
    http.Client? client,
    this.timeout = const Duration(seconds: 15),
    this.uploadTimeout = const Duration(seconds: 60),
  })  : _base = baseUrl.endsWith('/')
            ? baseUrl.substring(0, baseUrl.length - 1)
            : baseUrl,
        _client = client ?? http.Client();

  Uri _u(String path, [Map<String, String>? query]) {
    final uri = Uri.parse('$_base$path');
    return (query == null || query.isEmpty)
        ? uri
        : uri.replace(queryParameters: query);
  }

  static const _json = {'Content-Type': 'application/json'};

  Future<dynamic> _send(Future<http.Response> Function() call,
      {Duration? limit}) async {
    http.Response res;
    try {
      res = await call().timeout(limit ?? timeout);
    } on TimeoutException {
      throw NetworkException('The connection is too slow right now.');
    } on SocketException {
      throw NetworkException('No internet connection.');
    } on HttpException {
      throw NetworkException('The connection dropped.');
    } on http.ClientException {
      throw NetworkException('The connection dropped.');
    }
    if (res.statusCode >= 200 && res.statusCode < 300) {
      return res.body.isEmpty ? null : jsonDecode(res.body);
    }
    var msg = 'Server problem (${res.statusCode}).';
    try {
      final body = jsonDecode(res.body);
      if (body is Map && body['error'] is String) msg = body['error'] as String;
    } catch (_) {}
    throw ApiException(res.statusCode, msg);
  }

  @override
  Future<List<SevaRequest>> listRequests(
      {String? familyName, String? sevakName}) async {
    final data = await _send(() => _client.get(_u('/requests', {
          if (familyName != null) 'familyName': familyName,
          if (sevakName != null) 'sevakName': sevakName,
        })));
    return (data as List)
        .map((e) => SevaRequest.fromJson(e as Map<String, dynamic>))
        .toList();
  }

  @override
  Future<SevaRequest> createRequest({
    required String idempotencyKey,
    required String familyName,
    required String sevaType,
    required String place,
    required DateTime date,
    required String notes,
  }) async {
    final data = await _send(() => _client.post(
          _u('/requests'),
          headers: {..._json, 'Idempotency-Key': idempotencyKey},
          body: jsonEncode({
            'familyName': familyName,
            'sevaType': sevaType,
            'place': place,
            'date': date.toIso8601String(),
            'notes': notes,
          }),
        ));
    return SevaRequest.fromJson(data as Map<String, dynamic>);
  }

  @override
  Future<SevaRequest> acceptRequest(String requestId, String sevakName) async {
    final data = await _send(() => _client.post(
          _u('/requests/$requestId/accept'),
          headers: _json,
          body: jsonEncode({'sevakName': sevakName}),
        ));
    return SevaRequest.fromJson(data as Map<String, dynamic>);
  }

  @override
  Future<SevaRequest> completeRequest(String requestId) async {
    final data =
        await _send(() => _client.post(_u('/requests/$requestId/complete')));
    return SevaRequest.fromJson(data as Map<String, dynamic>);
  }

  @override
  Future<Map<String, bool>> getShifts(String sevakName) async {
    final data =
        await _send(() => _client.get(_u('/shifts', {'sevakName': sevakName})));
    return {
      for (final s in (data as List).cast<Map<String, dynamic>>())
        '${s['date']}|${s['slot']}': s['available'] as bool,
    };
  }

  @override
  Future<void> setShift(
      String sevakName, String date, String slot, bool available) async {
    await _send(() => _client.put(
          _u('/shifts'),
          headers: _json,
          body: jsonEncode({
            'sevakName': sevakName,
            'date': date,
            'slot': slot,
            'available': available,
          }),
        ));
  }

  @override
  Future<String> uploadUpdate({
    required String idempotencyKey,
    required String requestId,
    required String text,
    List<int>? photoBytes,
    String? photoName,
  }) async {
    final data = await _send(() async {
      // A MultipartRequest can be sent only once, so build a new one per try.
      final req =
          http.MultipartRequest('POST', _u('/requests/$requestId/updates'))
            ..headers['Idempotency-Key'] = idempotencyKey
            ..fields['text'] = text;
      if (photoBytes != null) {
        req.files.add(http.MultipartFile.fromBytes('photo', photoBytes,
            filename: photoName ?? 'photo.jpg'));
      }
      final streamed = await _client.send(req);
      return http.Response.fromStream(streamed);
    }, limit: uploadTimeout);
    return (data as Map<String, dynamic>)['id'] as String;
  }

  @override
  Future<List<ServerUpdate>> listUpdates(String requestId,
      {bool asFamily = false}) async {
    final data = await _send(() => _client.get(_u(
        '/requests/$requestId/updates', {if (asFamily) 'viewer': 'family'})));
    return (data as List)
        .map((e) => ServerUpdate.fromJson(e as Map<String, dynamic>))
        .toList();
  }

  @override
  Future<Map<String, bool>> seenStatus(List<String> updateIds) async {
    final data = await _send(() => _client.post(
          _u('/updates/seen-status'),
          headers: _json,
          body: jsonEncode({'ids': updateIds}),
        ));
    final statuses = (data as Map<String, dynamic>)['statuses'] as Map;
    return statuses.map((k, v) => MapEntry(k as String, v as bool));
  }

  @override
  String photoUrl(String path) => '$_base$path';
}
