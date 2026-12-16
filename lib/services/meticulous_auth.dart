import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:device_info_plus/device_info_plus.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:http/http.dart' as http;

import 'connection_log.dart';

// Device authorization of the Meticulous (announced 2026-12-15, API docs
// 0.20.0, https://api.meticulousespresso.com/api-docs/#http-api/tag/auth).
//
// With `require_authorization` on, the machine answers every request without
// a token with 401 and refuses the Socket.IO handshake ("unauthorized").
// Getting a token:
//
//   POST /auth/request {name}  → Allow / Deny on the machine's display (60 s)
//   GET  /auth/request/{id}    → pending … approved + one-time code
//   POST /auth/token {code}    → token (does not expire by default)
//
// Older firmware knows none of this and never asks; then nothing here does
// anything and no header is sent.

/// Where the tokens live: one JSON text in the keystore / keychain, like the
/// AI keys. So they are in no backup, and every phone profile pairs itself.
abstract class MeticulousTokenStore {
  Future<String?> read();
  Future<void> write(String value);
}

class SecureMeticulousTokenStore implements MeticulousTokenStore {
  SecureMeticulousTokenStore({FlutterSecureStorage? storage})
    : _storage = storage ?? const FlutterSecureStorage();

  static const _key = 'meticulous_tokens';
  final FlutterSecureStorage _storage;

  @override
  Future<String?> read() => _storage.read(key: _key);

  @override
  Future<void> write(String value) => _storage.write(key: _key, value: value);
}

/// For tests and the default without a keystore.
class InMemoryMeticulousTokenStore implements MeticulousTokenStore {
  InMemoryMeticulousTokenStore([this.value]);

  String? value;

  @override
  Future<String?> read() async => value;

  @override
  Future<void> write(String value) async => this.value = value;
}

enum PairingPhase { idle, waiting, denied, expired, failed }

class MeticulousAuth extends ChangeNotifier {
  MeticulousAuth({
    MeticulousTokenStore? store,
    http.Client? client,
    Future<String> Function()? deviceName,
    this.pollInterval = const Duration(seconds: 1),
    this.pollGrace = const Duration(seconds: 30),
  }) : _store = store ?? InMemoryMeticulousTokenStore(),
       _injectedClient = client,
       _deviceName = deviceName ?? _systemDeviceName;

  final MeticulousTokenStore _store;
  final http.Client? _injectedClient;
  late final http.Client _client = _injectedClient ?? http.Client();
  final Future<String> Function() _deviceName;
  final Duration pollInterval;

  /// How long after the machine's own deadline the app still asks.
  final Duration pollGrace;

  /// The machine's current address; set by MeticulousSocketService.
  String Function() host = () => '';

  /// A token to try is there: connect again.
  VoidCallback? onTokenChanged;

  // By serial number, not by address: the app may reach the same machine by
  // name or by IP, and an address may later belong to another machine.
  final Map<String, String> _tokens = {};
  String? _token;
  bool _disposed = false;

  String? get token => _token;

  /// The machine refused this device.
  bool get needsPairing => _needsPairing;
  bool _needsPairing = false;

  PairingPhase get phase => _phase;
  PairingPhase _phase = PairingPhase.idle;

  /// Why pairing failed ([PairingPhase.failed]).
  String? get failure => _failure;
  String? _failure;

  Map<String, String> get headers => {
    if (_token case final token?) 'Authorization': 'Bearer $token',
  };

  /// Reads the stored tokens; the last one used is tried first.
  Future<void> load() async {
    try {
      final raw = await _store.read();
      if (raw == null || raw.isEmpty) return;
      final json = jsonDecode(raw) as Map;
      _tokens
        ..clear()
        ..addAll(Map<String, String>.from(json['tokens'] as Map));
      _token = _tokens[json['last']];
    } catch (e) {
      ConnectionLog.write('pairing', 'stored token unreadable');
    }
  }

  Future<void> _remember(String machine, String token) async {
    _tokens[machine] = token;
    _token = token;
    try {
      await _store.write(jsonEncode({'last': machine, 'tokens': _tokens}));
    } catch (_) {
      // Works until the app is closed, then it has to be paired again.
      ConnectionLog.write('pairing', 'token could not be stored');
    }
  }

  /// The machine let the app in.
  void accepted() {
    if (!_needsPairing) return;
    _needsPairing = false;
    _notify();
  }

  /// Another address: what the old machine said no longer counts.
  void machineChanged() {
    _run++;
    _needsPairing = false;
    _phase = PairingPhase.idle;
    _failure = null;
    _notify();
  }

  Future<void>? _refusal;

  /// The machine refused a request or the handshake made with [used]. A
  /// refusal of a token that has been replaced since is old news.
  Future<void> refused(String? used) {
    if (used != _token || _needsPairing) return Future.value();
    return _refusal ??= _handleRefusal(used)
        .whenComplete(() => _refusal = null);
  }

  // Maybe it is just the other machine: then its own token is tried before
  // anyone is asked to pair.
  Future<void> _handleRefusal(String? used) async {
    final address = host();
    final machine = await _machineKey(address);
    if (_disposed || address != host() || used != _token) return;
    final stored = _tokens[machine];
    if (stored != null && stored != used) {
      await _remember(machine, stored);
      if (!_disposed) onTokenChanged?.call();
      return;
    }
    ConnectionLog.write('pairing', 'the machine asks for pairing');
    _needsPairing = true;
    _notify();
  }

  Uri _uri(String address, String path) =>
      Uri.parse('http://$address/api/v1/$path');

  static const _timeout = Duration(seconds: 6);

  // GET /machine needs no token.
  Future<String> _machineKey(String address) async {
    try {
      final response = await _client
          .get(_uri(address, 'machine'))
          .timeout(_timeout);
      if (response.statusCode == 200) {
        final serial = (jsonDecode(response.body) as Map)['serial'];
        if (serial is String && serial.trim().isNotEmpty) return serial.trim();
      }
    } catch (_) {}
    return 'host:$address';
  }

  // Counts up on every start and cancel, so an abandoned run ends by itself.
  int _run = 0;

  /// Asks on the machine's display and waits for the answer.
  Future<void> pair() async {
    if (_phase == PairingPhase.waiting) return;
    final run = ++_run;
    final address = host();
    bool abandoned() => _disposed || run != _run || address != host();
    _set(PairingPhase.waiting);
    try {
      final name = await _deviceName();
      final asked = await _post(address, 'auth/request', {'name': name});
      if (abandoned()) return;
      if (asked.statusCode != 202 && asked.statusCode != 200) {
        return _fail(_reason(asked));
      }
      final request = jsonDecode(asked.body) as Map;
      final id = request['id'] as String;
      final seconds = (request['expires_in'] as num?)?.toInt() ?? 60;
      final giveUpAt = DateTime.now()
          .add(Duration(seconds: seconds))
          .add(pollGrace);

      String? code;
      while (code == null) {
        await Future<void>.delayed(pollInterval);
        if (abandoned()) return;
        // Checked before asking: after the app was in the background the
        // time is long over, but the machine may still have the answer.
        final late = DateTime.now().isAfter(giveUpAt);
        http.Response? answer;
        try {
          answer = await _client
              .get(_uri(address, 'auth/request/${Uri.encodeComponent(id)}'))
              .timeout(_timeout);
        } catch (_) {
          // A lost answer: ask again.
        }
        if (abandoned()) return;
        if (answer?.statusCode == 404) return _set(PairingPhase.expired);
        if (answer?.statusCode == 200) {
          final json = jsonDecode(answer!.body) as Map;
          switch (json['status']) {
            case 'approved':
              code = json['code'] as String;
              continue;
            case 'denied':
              return _set(PairingPhase.denied);
            case 'expired':
              return _set(PairingPhase.expired);
          }
        }
        if (late) return _set(PairingPhase.expired);
      }

      final exchanged = await _post(address, 'auth/token', {
        'code': code,
        'name': name,
      });
      if (abandoned()) return;
      if (exchanged.statusCode != 200) return _fail(_reason(exchanged));
      final token = (jsonDecode(exchanged.body) as Map)['token'] as String;
      final machine = await _machineKey(address);
      if (abandoned()) return;
      await _remember(machine, token);
      if (abandoned()) return;
      ConnectionLog.write('pairing', 'paired');
      _needsPairing = false;
      _set(PairingPhase.idle);
      onTokenChanged?.call();
    } catch (_) {
      if (!abandoned()) _fail('No answer from the machine');
    }
  }

  /// Stops waiting. The question on the machine runs out by itself.
  void cancel() {
    _run++;
    _set(PairingPhase.idle);
  }

  Future<http.Response> _post(
    String address,
    String path,
    Map<String, String> body,
  ) => _client
      .post(
        _uri(address, path),
        headers: const {'Content-Type': 'application/json'},
        body: jsonEncode(body),
      )
      .timeout(_timeout);

  static String _reason(http.Response response) {
    switch (response.statusCode) {
      case 409:
        return 'The machine is already asking';
      case 429:
        final seconds = int.tryParse(response.headers['retry-after'] ?? '');
        return seconds == null
            ? 'Too many attempts, try later'
            : 'Too many attempts, wait $seconds s';
      default:
        return 'Pairing failed (HTTP ${response.statusCode})';
    }
  }

  void _fail(String reason) {
    ConnectionLog.write('pairing', reason);
    _failure = reason;
    _set(PairingPhase.failed);
  }

  void _set(PairingPhase phase) {
    _phase = phase;
    if (phase != PairingPhase.failed) _failure = null;
    _notify();
  }

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  // Shown on the machine's display when it asks.
  static Future<String> _systemDeviceName() async {
    try {
      final device = DeviceInfoPlugin();
      if (Platform.isAndroid) {
        return "bean'd (${(await device.androidInfo).model})";
      }
      if (Platform.isIOS) {
        return "bean'd (${(await device.iosInfo).model})";
      }
    } catch (_) {}
    return "bean'd";
  }

  @override
  void dispose() {
    _disposed = true;
    _client.close();
    super.dispose();
  }
}

/// Sends the token along, to the machine only, and reports a refusal.
class MeticulousHttpClient extends http.BaseClient {
  MeticulousHttpClient(this.auth, [http.Client? inner])
    : _inner = inner ?? http.Client();

  final MeticulousAuth auth;
  final http.Client _inner;

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    final toMachine =
        Uri.parse('http://${auth.host()}').authority == request.url.authority;
    final used = auth.token;
    if (toMachine) request.headers.addAll(auth.headers);
    final response = await _inner.send(request);
    if (toMachine && response.statusCode == 401) unawaited(auth.refused(used));
    return response;
  }

  @override
  void close() => _inner.close();
}
