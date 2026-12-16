import 'dart:async';
import 'dart:convert';
import 'dart:io';

/// A Meticulous with device authorization, as far as the app talks to it:
/// the auth routes, a guarded rest of the API and the Socket.IO handshake
/// (Engine.IO 4 over WebSocket). After the API docs 0.20.0.
class FakeMeticulous {
  FakeMeticulous._(this._server, this.serial) {
    _server.listen(_handle);
  }

  static Future<FakeMeticulous> start({String serial = 'S1'}) async =>
      FakeMeticulous._(
        await HttpServer.bind(InternetAddress.loopbackIPv4, 0),
        serial,
      );

  final HttpServer _server;
  final String serial;
  final _sockets = <WebSocket>[];

  String get host => '127.0.0.1:${_server.port}';

  bool required = true;

  /// Tokens the machine accepts.
  final valid = <String>{};
  int _issued = 0;

  /// What the person at the machine does: pending, approved, denied, expired.
  String answer = 'approved';

  /// Status of `POST /auth/request`.
  int requestStatus = 202;

  /// Path and Authorization header of every request.
  final requests = <(String, String?)>[];

  /// The auth payload of every handshake.
  final handshakes = <Map<String, dynamic>>[];
  final names = <String?>[];

  String version = '2026M1602-beta';

  String? _token(String? header) => header?.replaceFirst('Bearer ', '');

  bool _ok(String? token) => !required || valid.contains(token);

  Future<void> _handle(HttpRequest r) async {
    final path = r.uri.path;
    if (path.startsWith('/socket.io')) {
      return _socket(await WebSocketTransformer.upgrade(r));
    }
    final auth = r.headers.value('authorization');
    requests.add((path, auth));
    final raw = await utf8.decodeStream(r);
    final body = raw.isEmpty ? const {} : jsonDecode(raw) as Map;

    void reply(int status, Object json) {
      if (status == 429) r.response.headers.set('Retry-After', '30');
      r.response
        ..statusCode = status
        ..headers.contentType = ContentType.json
        ..write(jsonEncode(json));
    }

    final sub = path.replaceFirst('/api/v1/', '');
    if (sub == 'machine') {
      reply(200, {
        'serial': serial,
        'firmware': '0.2.24-494-g26937e98',
        'software_version': '2026-12-07 19:22:58',
        'image_version': version,
      });
    } else if (sub == 'machine/OS_update_status' && _ok(_token(auth))) {
      reply(200, {'progress': 0, 'status': 'IDLE', 'info': ''});
    } else if (sub == 'auth/request') {
      names.add(body['name'] as String?);
      reply(requestStatus, {'id': 'req1', 'expires_in': 1});
    } else if (sub == 'auth/request/req1') {
      reply(200, {'status': answer, if (answer == 'approved') 'code': 'CODE'});
    } else if (sub == 'auth/token') {
      final token = '$serial-token${++_issued}';
      if (body['code'] == 'CODE') valid.add(token);
      reply(body['code'] == 'CODE' ? 200 : 401, {
        'token': token,
        'device': {'id': 'd', 'name': 'n'},
      });
    } else if (!_ok(_token(auth))) {
      reply(401, {
        'status': 'error',
        'data': {'code': 'UNAUTHORIZED'},
      });
    } else {
      reply(200, sub == 'profile/list' ? [] : {});
    }
    await r.response.close();
  }

  void _socket(WebSocket ws) {
    _sockets.add(ws);
    ws.add(
      '0${jsonEncode({'sid': 'e', 'upgrades': [], 'pingInterval': 25000, 'pingTimeout': 20000})}',
    );
    ws.listen((data) {
      if (data is! String || !data.startsWith('40')) return;
      final auth = data.length > 2
          ? jsonDecode(data.substring(2)) as Map<String, dynamic>
          : <String, dynamic>{};
      handshakes.add(auth);
      ws.add(
        _ok(auth['token'] as String?)
            ? '40{"sid":"s"}'
            : '44{"message":"unauthorized"}',
      );
    });
  }

  void emit(String event, Object data) {
    for (final ws in _sockets) {
      if (ws.readyState == WebSocket.open) {
        ws.add('42${jsonEncode([event, data])}');
      }
    }
  }

  /// "Sign out all devices" on the machine.
  void signOutAll() {
    valid.clear();
    for (final ws in _sockets) {
      if (ws.readyState == WebSocket.open) ws.add('41');
    }
  }

  Future<void> close() async {
    for (final ws in _sockets) {
      unawaited(ws.close());
    }
    await _server.close(force: true);
  }
}
