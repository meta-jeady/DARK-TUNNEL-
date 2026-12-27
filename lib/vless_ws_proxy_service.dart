import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';
import 'package:shared_preferences/shared_preferences.dart';

/// Nom exact du mode "VLess • Websocket SSL/TLS • Proxy -> Target"
const String kModeVlessWsProxy =
    'VLess • Websocket SSL/TLS • Proxy -> Target';

/// Modèle contenant uniquement les 7 champs demandés pour ce mode.
class VlessWsProxyConfig {
  final String targetServer;
  final String uuid;
  final String path;
  final String sni;
  final String headerHost;
  final String proxy;
  final String payload;

  const VlessWsProxyConfig({
    this.targetServer = '',
    this.uuid = '',
    this.path = '',
    this.sni = '',
    this.headerHost = '',
    this.proxy = '',
    this.payload = '',
  });

  static const String _prefTargetServer = 'vwp_target_server';
  static const String _prefUuid = 'vwp_uuid';
  static const String _prefPath = 'vwp_path';
  static const String _prefSni = 'vwp_sni';
  static const String _prefHeaderHost = 'vwp_header_host';
  static const String _prefProxy = 'vwp_proxy';
  static const String _prefPayload = 'vwp_payload';

  static const String uriScheme = 'vless-proxy://';

  static const String defaultTargetServer = 'alt13.yt3.ggpht.com:443';
  static const String defaultUuid = 'd8a6b1c2-3f4e-4a5b-8c9d-1e2f3a4b5c6d';
  static const String defaultPath = '/@kcorp-tech237';
  static const String defaultSni = 'alt13.yt3.ggpht.com';
  static const String defaultHeaderHost = 'kcorp-deployer.ai.studio';
  static const String defaultProxy = '157.240.196.32:8080';
  static const String defaultPayloadTemplate =
      'CONNECT [host_port] HTTP/1.1[crlf]user-agent: FBAV/0.0.0[crlf]x-iorg-bsid: @qaysarshansez[crlf][crlf]';

  /// Profil serveur pré-chargé (activable depuis le Panel VPS en temps réel).
  static const VlessWsProxyConfig defaultPreset = VlessWsProxyConfig(
    targetServer: defaultTargetServer,
    uuid: defaultUuid,
    path: defaultPath,
    sni: defaultSni,
    headerHost: defaultHeaderHost,
    proxy: defaultProxy,
    payload: defaultPayloadTemplate,
  );

  static bool isProxyUri(String raw) =>
      raw.trim().toLowerCase().startsWith(uriScheme);

  /// Encode la configuration Proxy -> Target en URI compacte `vless-proxy://...`
  /// stockable directement dans `vpn_clients.vlessConfig` sur Firestore.
  String toUri({String remark = 'VLess-WS-Proxy'}) {
    final target = parsedTarget;
    final cleanTarget = target != null
        ? '${target.host}:${target.port}'
        : targetServer.trim();
    final qp = <String, String>{
      'path': normalizedPath,
      'sni': effectiveSni,
      'host': effectiveHeaderHost,
      'proxy': proxy.trim(),
      'payload': payload.trim().isEmpty ? defaultPayloadTemplate : payload,
    };
    final query = qp.entries
        .map((e) =>
            '${Uri.encodeQueryComponent(e.key)}=${Uri.encodeQueryComponent(e.value)}')
        .join('&');
    final safeRemark = Uri.encodeComponent(remark.trim().isEmpty ? 'VLess-WS-Proxy' : remark.trim());
    return '$uriScheme${Uri.encodeComponent(uuid.trim())}@$cleanTarget?$query#$safeRemark';
  }

  /// Parse une URI `vless-proxy://uuid@target:port?path=...&sni=...&host=...&proxy=...&payload=...#tag`.
  static VlessWsProxyConfig? fromUri(String raw) {
    final trimmed = raw.trim();
    if (!isProxyUri(trimmed)) return null;
    try {
      final body = trimmed.substring(uriScheme.length);
      final hashIdx = body.indexOf('#');
      final beforeHash = hashIdx >= 0 ? body.substring(0, hashIdx) : body;
      final qIdx = beforeHash.indexOf('?');
      final authority = qIdx >= 0 ? beforeHash.substring(0, qIdx) : beforeHash;
      final rawQuery = qIdx >= 0 ? beforeHash.substring(qIdx + 1) : '';
      final atIdx = authority.lastIndexOf('@');
      if (atIdx < 0) return null;

      final uuid = Uri.decodeComponent(authority.substring(0, atIdx)).trim();
      final targetServer =
          authority.substring(atIdx + 1).replaceAll(RegExp(r'/+$'), '').trim();
      if (uuid.isEmpty || targetServer.isEmpty) return null;

      final params = <String, String>{};
      if (rawQuery.isNotEmpty) {
        for (final pair in rawQuery.split('&')) {
          if (pair.isEmpty) continue;
          final eqIdx = pair.indexOf('=');
          final k = (eqIdx >= 0 ? pair.substring(0, eqIdx) : pair)
              .trim()
              .toLowerCase();
          final v = eqIdx >= 0 ? pair.substring(eqIdx + 1) : '';
          if (k.isNotEmpty) {
            params[k] = Uri.decodeQueryComponent(v);
          }
        }
      }

      return VlessWsProxyConfig(
        targetServer: targetServer,
        uuid: uuid,
        path: (params['path'] ?? defaultPath).trim(),
        sni: (params['sni'] ?? defaultSni).trim(),
        headerHost: (params['host'] ?? params['headerhost'] ?? defaultHeaderHost)
            .trim(),
        proxy: (params['proxy'] ?? defaultProxy).trim(),
        payload: (params['payload'] ?? '').isNotEmpty
            ? params['payload']!
            : defaultPayloadTemplate,
      );
    } catch (_) {
      return null;
    }
  }

  static Future<VlessWsProxyConfig> loadFromPrefs() async {
    final p = await SharedPreferences.getInstance();
    return VlessWsProxyConfig(
      targetServer: p.getString(_prefTargetServer) ?? '',
      uuid: p.getString(_prefUuid) ?? '',
      path: p.getString(_prefPath) ?? '',
      sni: p.getString(_prefSni) ?? '',
      headerHost: p.getString(_prefHeaderHost) ?? '',
      proxy: p.getString(_prefProxy) ?? '',
      payload: p.getString(_prefPayload) ?? '',
    );
  }

  Future<void> saveToPrefs() async {
    final p = await SharedPreferences.getInstance();
    await p.setString(_prefTargetServer, targetServer.trim());
    await p.setString(_prefUuid, uuid.trim());
    await p.setString(_prefPath, path.trim());
    await p.setString(_prefSni, sni.trim());
    await p.setString(_prefHeaderHost, headerHost.trim());
    await p.setString(_prefProxy, proxy.trim());
    await p.setString(_prefPayload, payload);
  }

  static Future<void> clearPrefs() async {
    final p = await SharedPreferences.getInstance();
    await p.remove(_prefTargetServer);
    await p.remove(_prefUuid);
    await p.remove(_prefPath);
    await p.remove(_prefSni);
    await p.remove(_prefHeaderHost);
    await p.remove(_prefProxy);
    await p.remove(_prefPayload);
  }

  /// Normalise un chemin WebSocket (assure le `/` initial).
  String get normalizedPath {
    final p = path.trim();
    if (p.isEmpty) return '/';
    return p.startsWith('/') ? p : '/$p';
  }

  /// Parse "host:port" en supportant IPv6 `[::1]:443`.
  static ({String host, int port})? parseHostPort(
    String raw, {
    required int defaultPort,
  }) {
    final trimmed = raw.trim();
    if (trimmed.isEmpty) return null;

    if (trimmed.startsWith('[')) {
      final closeIdx = trimmed.indexOf(']');
      if (closeIdx <= 1) return null;
      final host = trimmed.substring(1, closeIdx).trim();
      final rest = trimmed.substring(closeIdx + 1).trim();
      int port = defaultPort;
      if (rest.startsWith(':') && rest.length > 1) {
        final parsed = int.tryParse(rest.substring(1).trim());
        if (parsed == null || parsed <= 0 || parsed > 65535) return null;
        port = parsed;
      }
      if (host.isEmpty) return null;
      return (host: host, port: port);
    }

    final colonIdx = trimmed.lastIndexOf(':');
    if (colonIdx > 0 && colonIdx == trimmed.indexOf(':')) {
      final host = trimmed.substring(0, colonIdx).trim();
      final portStr = trimmed.substring(colonIdx + 1).trim();
      final port = int.tryParse(portStr);
      if (host.isEmpty || port == null || port <= 0 || port > 65535) {
        return null;
      }
      return (host: host, port: port);
    }

    return (host: trimmed, port: defaultPort);
  }

  ({String host, int port})? get parsedTarget =>
      parseHostPort(targetServer, defaultPort: 443);

  ({String host, int port})? get parsedProxy =>
      parseHostPort(proxy, defaultPort: 8080);

  String get effectiveSni {
    final s = sni.trim();
    if (s.isNotEmpty) return s;
    return parsedTarget?.host ?? '';
  }

  String get effectiveHeaderHost {
    final h = headerHost.trim();
    if (h.isNotEmpty) return h;
    return effectiveSni;
  }

  /// Remplace les marqueurs DarkTunnel du payload personnalisé :
  /// [host_port], [host], [port], [crlf]=\r\n, [lf]=\n, [cr]=\r,
  /// [protocol]=HTTP/1.1, [ua]=user-agent par défaut.
  String buildExpandedPayload({required String host, required int port}) {
    final template =
        payload.trim().isEmpty ? defaultPayloadTemplate : payload;
    return template
        .replaceAll('[host_port]', '$host:$port')
        .replaceAll('[host]', host)
        .replaceAll('[port]', '$port')
        .replaceAll('[protocol]', 'HTTP/1.1')
        .replaceAll('[ua]', 'Mozilla/5.0 (Linux; Android 13) AppleWebKit/537.36')
        .replaceAll('[crlf]', '\r\n')
        .replaceAll('[lf]', '\n')
        .replaceAll('[cr]', '\r');
  }

  /// Découpe un payload contenant `[split]`, `[instant_split]` ou `[delay_split]`
  /// comme DarkTunnel afin de contourner les filtres DPI opérateurs.
  List<({String chunk, Duration delayAfter})> buildPayloadChunks({
    required String host,
    required int port,
  }) {
    final expanded = buildExpandedPayload(host: host, port: port);
    final markerRegex = RegExp(
      r'\[(delay_split|instant_split|split)\]',
      caseSensitive: false,
    );
    final matches = markerRegex.allMatches(expanded).toList();
    if (matches.isEmpty) {
      return [(chunk: expanded, delayAfter: Duration.zero)];
    }

    final chunks = <({String chunk, Duration delayAfter})>[];
    int cursor = 0;
    for (final m in matches) {
      final piece = expanded.substring(cursor, m.start);
      final tag = (m.group(1) ?? 'split').toLowerCase();
      final delay = tag == 'delay_split'
          ? const Duration(milliseconds: 350)
          : tag == 'split'
              ? const Duration(milliseconds: 120)
              : const Duration(milliseconds: 20);
      if (piece.isNotEmpty) {
        chunks.add((chunk: piece, delayAfter: delay));
      }
      cursor = m.end;
    }
    if (cursor < expanded.length) {
      final tail = expanded.substring(cursor);
      if (tail.isNotEmpty) {
        chunks.add((chunk: tail, delayAfter: Duration.zero));
      }
    }
    return chunks.isEmpty
        ? [(chunk: expanded, delayAfter: Duration.zero)]
        : chunks;
  }

  /// Valide la présence et le format des champs indispensables.
  String? validate() {
    if (parsedTarget == null) {
      return 'Champ "target server" invalide (ex: alt13.yt3.ggpht.com:443)';
    }
    if (uuid.trim().isEmpty) {
      return 'Champ "uuid" requis';
    }
    if (parsedProxy == null) {
      return 'Champ "proxy" invalide (ex: 157.240.196.32:8080)';
    }
    return null;
  }
}

/// Service dédié au mode "VLess • Websocket SSL/TLS • Proxy -> Target".
///
/// Utilise `RawSocket` + `RawSecureSocket.secure(..., subscription: sub)` pour
/// effectuer un véritable upgrade TLS sur le MÊME socket TCP après lecture de
/// la réponse `HTTP 200` (sans jamais fermer ni sur-lire le flux TCP).
class _ActiveRelayEntry {
  final void Function() forceClose;
  DateTime lastActivity = DateTime.now();

  _ActiveRelayEntry(this.forceClose);
}

class VlessWsProxyService {
  VlessWsProxyService._();
  static final VlessWsProxyService instance = VlessWsProxyService._();

  ServerSocket? _localRelay;
  Timer? _pingTimer;
  Timer? _watchdogTimer;
  bool _isRunning = false;
  int? _localRelayPort;
  int _localHttpPort = 10809;
  int _localSocksPort = 10808;
  final Set<Socket> _activeClientSockets = <Socket>{};
  final Set<RawSocket> _activeUpstreamSockets = <RawSocket>{};
  final List<_ActiveRelayEntry> _activeRelays = <_ActiveRelayEntry>[];
  void Function(String message)? _onLog;
  DateTime? _lastRelayErrorAt;
  bool _pingInFlight = false;
  int _consecutivePingFailures = 0;
  Future<void> _handshakeGate = Future<void>.value();
  DateTime _lastHandshakeAt = DateTime.fromMillisecondsSinceEpoch(0);
  DateTime _rateLimitUntil = DateTime.fromMillisecondsSinceEpoch(0);

  static const int _maxConcurrentRelays = 20;
  static const Duration _relayIdleTimeout = Duration(seconds: 75);
  static const int _maxPendingWriteBytes = 64 * 1024;

  bool get isRunning => _isRunning;
  int? get localRelayPort => _localRelayPort;
  int get localHttpPort => _localHttpPort;
  int get localSocksPort => _localSocksPort;

  void _logRelayError(String message) {
    final cb = _onLog;
    if (cb == null) return;
    final now = DateTime.now();
    if (_lastRelayErrorAt != null &&
        now.difference(_lastRelayErrorAt!) < const Duration(seconds: 3)) {
      return;
    }
    _lastRelayErrorAt = now;
    cb(message);
  }

  /// Ferme les relais inactifs pour libérer les slots côté proxy (anti-zombie).
  int _purgeIdleRelays(Duration maxIdle) {
    final now = DateTime.now();
    final stale = _activeRelays
        .where((e) => now.difference(e.lastActivity) >= maxIdle)
        .toList(growable: false);
    for (final entry in stale) {
      entry.forceClose();
    }
    return stale.length;
  }

  void _startWatchdog() {
    _watchdogTimer?.cancel();
    _watchdogTimer = Timer.periodic(const Duration(seconds: 15), (_) {
      if (!_isRunning) return;
      _purgeIdleRelays(_relayIdleTimeout);
    });
  }

  /// Espace légèrement les requêtes HTTP CONNECT simultanées vers le proxy
  /// et respecte un cooldown partagé si le proxy renvoie `HTTP/1.1 429`.
  Future<void> _acquireHandshakeSlot() {
    final prev = _handshakeGate;
    final completer = Completer<void>();
    _handshakeGate = completer.future;
    return prev.then((_) async {
      try {
        final now = DateTime.now();
        if (now.isBefore(_rateLimitUntil)) {
          await Future<void>.delayed(_rateLimitUntil.difference(now));
        }
        const minGap = Duration(milliseconds: 420);
        final elapsed = DateTime.now().difference(_lastHandshakeAt);
        if (elapsed < minGap) {
          await Future<void>.delayed(minGap - elapsed);
        }
        _lastHandshakeAt = DateTime.now();
      } finally {
        if (!completer.isCompleted) {
          completer.complete();
        }
      }
    });
  }

  /// Établit la chaîne TCP -> Payload -> 200 OK -> TLS(SNI) -> WS -> VLESS,
  /// démarre le relais local et retourne la configuration JSON Xray à passer
  /// à `v2ray.startV2Ray(...)` pour le branchement sur le TUN existant.
  Future<String> prepareAndStart({
    required VlessWsProxyConfig config,
    required void Function(String message) onLog,
    int preferredHttpPort = 10809,
    int preferredSocksPort = 10808,
  }) async {
    await stop();
    _onLog = onLog;
    _lastRelayErrorAt = null;
    _pingInFlight = false;
    _consecutivePingFailures = 0;
    _handshakeGate = Future<void>.value();
    _lastHandshakeAt = DateTime.fromMillisecondsSinceEpoch(0);
    _rateLimitUntil = DateTime.fromMillisecondsSinceEpoch(0);

    final validationError = config.validate();
    if (validationError != null) {
      throw Exception(validationError);
    }

    final target = config.parsedTarget!;
    final proxy = config.parsedProxy!;
    final sni = config.effectiveSni;
    final headerHost = config.effectiveHeaderHost;
    final wsPath = config.normalizedPath;
    final cleanUuid = config.uuid.trim();

    // 1. Sonde réelle des étapes a -> b -> c -> d -> e -> f avec logs exacts
    RawSocket? probeRaw;
    RawSecureSocket? probeTls;
    try {
      // a) Socket TCP vers le proxy (TCP_NODELAY comme DarkTunnel)
      onLog('Connecting to proxy...');
      probeRaw = await RawSocket.connect(
        proxy.host,
        proxy.port,
        timeout: const Duration(seconds: 12),
      );
      try {
        probeRaw.setOption(SocketOption.tcpNoDelay, true);
      } catch (_) {}

      // b) Envoi du payload avec remplacements & support [split]/[delay_split]
      await _sendPayloadChunks(probeRaw, config, target.host, target.port);
      onLog('Payload sent');

      // c) Lecture octet par octet jusqu'à \r\n\r\n & upgrade TLS sur le même socket
      final upgraded = await _waitForHttp200AndUpgradeTls(
        rawSocket: probeRaw,
        sni: sni.isNotEmpty ? sni : target.host,
        timeout: const Duration(seconds: 12),
      );
      probeRaw = null; // Désormais géré par probeTls
      probeTls = upgraded.tlsSocket;
      onLog('HTTP/1.1 200 OK');

      // d) Handshake TLS OK (effectué sur le même RawSocket via subscription partagée)
      onLog('TLS handshake OK');

      // e) Upgrade WebSocket sur le path, avec Host = header host
      final wsKey = _generateWebSocketKey();
      final wsUpgradeRequest = StringBuffer()
        ..write('GET $wsPath HTTP/1.1\r\n')
        ..write('Host: $headerHost\r\n')
        ..write('Upgrade: websocket\r\n')
        ..write('Connection: Upgrade\r\n')
        ..write('Sec-WebSocket-Key: $wsKey\r\n')
        ..write('Sec-WebSocket-Version: 13\r\n')
        ..write('User-Agent: Mozilla/5.0\r\n')
        ..write('\r\n');
      _writeAllRaw(
        probeTls,
        Uint8List.fromList(utf8.encode(wsUpgradeRequest.toString())),
      );

      final wsStatusLine = await _readHttpStatusLineFromRaw(
        probeTls,
        timeout: const Duration(seconds: 12),
      );
      if (!wsStatusLine.contains('101')) {
        throw Exception(
          'Échec Upgrade WebSocket : ${wsStatusLine.isEmpty ? "réponse vide" : wsStatusLine}',
        );
      }
      onLog('WebSocket connected');

      // f) Connexion VLESS avec l'UUID (en-tête VLESS v0 dans une trame WS binaire)
      final vlessHeader = _buildVlessHandshakeFrame(
        uuid: cleanUuid,
        destHost: target.host,
        destPort: target.port,
      );
      _writeAllRaw(probeTls, _wrapClientBinaryWsFrame(vlessHeader));
      onLog('VLESS connected');
    } finally {
      try {
        probeTls?.shutdown(SocketDirection.both);
        probeTls?.close();
      } catch (_) {}
      try {
        probeRaw?.shutdown(SocketDirection.both);
        probeRaw?.close();
      } catch (_) {}
    }

    // 2. Relais TCP loopback branché directement sous Xray/V2Ray (WS + VLESS + TUN).
    _localRelay = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
    _localRelayPort = _localRelay!.port;
    _localHttpPort = preferredHttpPort;
    _localSocksPort = preferredSocksPort;
    _isRunning = true;

    _localRelay!.listen(
      (Socket clientSocket) {
        unawaited(_handleLocalClient(clientSocket, config, target, proxy, sni));
      },
      onError: (_) {},
      cancelOnError: false,
    );
    _startWatchdog();

    // Marque la fin de la sonde pour espacer la première connexion du relais
    // (évite le 429 immédiat sur les proxys strictement limités).
    _lastHandshakeAt = DateTime.now();

    // 3. Génère la configuration Xray pointant vers le relais local
    return buildLocalXrayConfig(
      relayPort: _localRelayPort!,
      uuid: cleanUuid,
      path: wsPath,
      headerHost: headerHost,
      httpPort: _localHttpPort,
      socksPort: _localSocksPort,
      proxyHost: proxy.host,
    );
  }

  /// Construit la configuration JSON Xray pour raccorder le relais local au TUN.
  String buildLocalXrayConfig({
    required int relayPort,
    required String uuid,
    required String path,
    required String headerHost,
    int httpPort = 10809,
    int socksPort = 10808,
    String? proxyHost,
  }) {
    final directIps = <String>[
      '127.0.0.0/8',
      '10.0.0.0/8',
      '172.16.0.0/12',
      '192.168.0.0/16',
      '::1/128',
    ];
    final cleanProxy = proxyHost?.trim();
    if (cleanProxy != null && cleanProxy.isNotEmpty) {
      final parsedIp = InternetAddress.tryParse(cleanProxy);
      if (parsedIp != null) {
        final suffix = parsedIp.type == InternetAddressType.IPv6 ? '/128' : '/32';
        directIps.add('${parsedIp.address}$suffix');
      }
    }

    final cfg = <String, dynamic>{
      'log': {'loglevel': 'warning'},
      'policy': {
        'levels': {
          '0': {
            'handshake': 8,
            'connIdle': 90,
            'uplinkOnly': 2,
            'downlinkOnly': 4,
          },
        },
      },
      'dns': {
        'queryStrategy': 'UseIPv4',
        'servers': ['1.1.1.1', '8.8.8.8'],
      },
      'inbounds': [
        {
          'tag': 'socks-in',
          'port': socksPort,
          'listen': '127.0.0.1',
          'protocol': 'socks',
          'settings': {'auth': 'noauth', 'udp': true},
          'sniffing': {
            'enabled': true,
            'destOverride': ['http', 'tls', 'quic'],
          },
        },
        {
          'tag': 'http-hotspot',
          'port': httpPort,
          'listen': '127.0.0.1',
          'protocol': 'http',
          'settings': {'allowTransparent': false},
        },
      ],
      'outbounds': [
        {
          'tag': 'proxy',
          'protocol': 'vless',
          'settings': {
            'vnext': [
              {
                'address': '127.0.0.1',
                'port': relayPort,
                'users': [
                  {
                    'id': uuid,
                    'encryption': 'none',
                  },
                ],
              },
            ],
          },
          'streamSettings': {
            'network': 'ws',
            'security': 'none',
            'sockopt': {
              'tcpKeepAliveInterval': 15,
            },
            'wsSettings': {
              'path': path,
              'headers': {
                'Host': headerHost,
                'User-Agent': 'Mozilla/5.0',
              },
            },
          },
        },
        {
          'tag': 'direct',
          'protocol': 'freedom',
          'settings': {},
        },
        {
          'tag': 'block',
          'protocol': 'blackhole',
          'settings': {},
        },
      ],
      'routing': {
        'domainStrategy': 'AsIs',
        'rules': [
          {
            'type': 'field',
            'ip': directIps,
            'outboundTag': 'direct',
          },
        ],
      },
    };
    return jsonEncode(cfg);
  }

  /// Démarre le HTTP Ping périodique toutes les 15 secondes afin de surveiller
  /// le tunnel réel sans saturer les proxys limités en `HTTP 429`.
  void startHttpPing({
    required void Function(String message) onLog,
    String pingUrl = 'http://connectivitycheck.gstatic.com/generate_204',
  }) {
    _pingTimer?.cancel();
    _pingTimer = Timer.periodic(const Duration(seconds: 15), (_) {
      if (!_isRunning) return;
      unawaited(_executeSingleHttpPing(onLog: onLog, pingUrl: pingUrl));
    });
  }

  Future<void> _executeSingleHttpPing({
    required void Function(String message) onLog,
    required String pingUrl,
  }) async {
    if (_pingInFlight || !_isRunning) return;
    _pingInFlight = true;
    final sw = Stopwatch()..start();
    HttpClient? client;
    try {
      client = HttpClient();
      client.connectionTimeout = const Duration(seconds: 6);
      // Passe strictement par l'inbound HTTP local de Xray pour vérifier le
      // vrai trafic dans le tunnel (l'app étant exclue du TUN via blockedApps).
      client.findProxy = (_) => 'PROXY 127.0.0.1:$_localHttpPort';
      final req = await client.getUrl(Uri.parse(pingUrl)).timeout(
            const Duration(seconds: 6),
          );
      req.headers.set(HttpHeaders.connectionHeader, 'close');
      final resp = await req.close().timeout(const Duration(seconds: 6));
      await resp.drain<void>();
      sw.stop();
      _consecutivePingFailures = 0;
      if (_isRunning) {
        onLog(
            'HTTP Ping: ${sw.elapsedMilliseconds} ms (HTTP ${resp.statusCode})');
      }
    } catch (err) {
      sw.stop();
      _consecutivePingFailures++;
      if (_isRunning) {
        onLog('HTTP Ping failed (${sw.elapsedMilliseconds} ms): $err');
        // Auto-récupération : si le tunnel ne répond plus, libère les sockets
        // zombies inactifs pour que le proxy accorde de nouveaux slots.
        if (_consecutivePingFailures >= 2) {
          final closedCount = _purgeIdleRelays(const Duration(seconds: 18));
          if (closedCount > 0) {
            onLog(
              'Auto-récupération : $closedCount socket(s) inactif(s) libéré(s)',
            );
          }
          _consecutivePingFailures = 0;
        }
      }
    } finally {
      try {
        client?.close(force: true);
      } catch (_) {}
      _pingInFlight = false;
    }
  }

  /// Relaye chaque connexion locale Xray à travers :
  /// RawSocket TCP Proxy -> Payload personnalisé -> HTTP 200 -> RawSecureSocket(SNI).
  Future<void> _handleLocalClient(
    Socket clientSocket,
    VlessWsProxyConfig config,
    ({String host, int port}) target,
    ({String host, int port}) proxy,
    String sni,
  ) async {
    _activeClientSockets.add(clientSocket);
    RawSocket? rawUpstream;
    RawSecureSocket? tlsUpstream;
    StreamSubscription<Uint8List>? clientSub;
    StreamSubscription<RawSocketEvent>? tlsSub;
    Timer? writeStallTimer;
    bool closed = false;
    late final _ActiveRelayEntry relayEntry;

    void cleanup({bool graceful = false}) {
      if (closed) return;
      closed = true;
      writeStallTimer?.cancel();
      writeStallTimer = null;
      _activeRelays.remove(relayEntry);
      clientSub?.cancel();
      tlsSub?.cancel();
      _activeClientSockets.remove(clientSocket);
      final tls = tlsUpstream;
      if (tls != null) {
        _activeUpstreamSockets.remove(tls);
        try {
          tls.shutdown(SocketDirection.both);
          tls.close();
        } catch (_) {}
      }
      final raw = rawUpstream;
      if (raw != null) {
        _activeUpstreamSockets.remove(raw);
        try {
          raw.shutdown(SocketDirection.both);
          raw.close();
        } catch (_) {}
      }
      try {
        if (graceful) {
          clientSocket.close();
        } else {
          clientSocket.destroy();
        }
      } catch (_) {}
    }

    relayEntry = _ActiveRelayEntry(() => cleanup());
    // Empêche la saturation du pool de sockets côté proxy (anti-0 B/s).
    if (_activeRelays.length >= _maxConcurrentRelays) {
      _activeRelays.sort((a, b) => a.lastActivity.compareTo(b.lastActivity));
      _activeRelays.first.forceClose();
    }
    _activeRelays.add(relayEntry);

    try {
      try {
        clientSocket.setOption(SocketOption.tcpNoDelay, true);
      } catch (_) {}

      // Jusqu'à 3 tentatives avec cooldown global adapté au rate-limit HTTP 429
      RawSecureSocket? establishedTls;
      for (int attempt = 0; attempt < 3; attempt++) {
        if (!_isRunning || closed) {
          cleanup();
          return;
        }
        await _acquireHandshakeSlot();
        if (!_isRunning || closed) {
          cleanup();
          return;
        }

        RawSocket? candidateRaw;
        try {
          candidateRaw = await RawSocket.connect(
            proxy.host,
            proxy.port,
            timeout: const Duration(seconds: 12),
          );
          try {
            candidateRaw.setOption(SocketOption.tcpNoDelay, true);
          } catch (_) {}
          rawUpstream = candidateRaw;
          _activeUpstreamSockets.add(candidateRaw);

          await _sendPayloadChunks(
            candidateRaw,
            config,
            target.host,
            target.port,
          );

          final upgraded = await _waitForHttp200AndUpgradeTls(
            rawSocket: candidateRaw,
            sni: sni.isNotEmpty ? sni : target.host,
            timeout: const Duration(seconds: 12),
          );
          _activeUpstreamSockets.remove(candidateRaw);
          rawUpstream = null;
          establishedTls = upgraded.tlsSocket;
          relayEntry.lastActivity = DateTime.now();
          break;
        } catch (err) {
          if (candidateRaw != null) {
            _activeUpstreamSockets.remove(candidateRaw);
            try {
              candidateRaw.shutdown(SocketDirection.both);
              candidateRaw.close();
            } catch (_) {}
            rawUpstream = null;
          }
          final errText = err.toString();
          final isRateLimited = errText.contains('429');
          if (isRateLimited) {
            // Pause partagée pour éviter que plusieurs sockets martèlent le proxy.
            final cooldown = Duration(milliseconds: 2200 + attempt * 1200);
            final candidateUntil = DateTime.now().add(cooldown);
            if (candidateUntil.isAfter(_rateLimitUntil)) {
              _rateLimitUntil = candidateUntil;
            }
            _logRelayError(
              'Relay proxy: HTTP 429, pause globale de ${cooldown.inMilliseconds} ms...',
            );
          }
          final canRetry = attempt < 2 &&
              _isRunning &&
              !closed &&
              (isRateLimited || attempt == 0);
          if (canRetry) {
            if (!isRateLimited) {
              await Future<void>.delayed(const Duration(milliseconds: 450));
            }
            continue;
          }
          _logRelayError('Relay échec: $errText');
          rethrow;
        }
      }

      if (establishedTls == null || closed) {
        cleanup();
        return;
      }

      tlsUpstream = establishedTls;
      _activeUpstreamSockets.add(establishedTls);

      final activeTls = establishedTls;

      // Bidirectionnel : Xray (clientSocket) <-> Proxy+TLS (activeTls)
      // avec contrôle de backpressure et watchdog anti-blocage d'écriture.
      final pendingWrites = BytesBuilder(copy: false);

      void flushPendingToTls() {
        if (closed || pendingWrites.isEmpty) {
          writeStallTimer?.cancel();
          writeStallTimer = null;
          if (!closed && clientSub?.isPaused == true) {
            clientSub?.resume();
          }
          return;
        }
        final data = pendingWrites.takeBytes();
        try {
          final written = activeTls.write(data);
          if (written > 0) {
            relayEntry.lastActivity = DateTime.now();
          }
          if (written < data.length) {
            pendingWrites.add(data.sublist(written));
            activeTls.writeEventsEnabled = true;
            if (pendingWrites.length >= _maxPendingWriteBytes &&
                clientSub?.isPaused == false) {
              clientSub?.pause();
            }
            writeStallTimer ??= Timer(const Duration(seconds: 12), () {
              if (!closed && pendingWrites.isNotEmpty) {
                cleanup();
              }
            });
          } else {
            activeTls.writeEventsEnabled = false;
            writeStallTimer?.cancel();
            writeStallTimer = null;
            if (clientSub?.isPaused == true) {
              clientSub?.resume();
            }
          }
        } catch (_) {
          cleanup();
        }
      }

      void drainTlsReads() {
        while (!closed) {
          final chunk = activeTls.read();
          if (chunk == null || chunk.isEmpty) break;
          relayEntry.lastActivity = DateTime.now();
          try {
            clientSocket.add(chunk);
          } catch (_) {
            cleanup();
            return;
          }
        }
      }

      tlsSub = activeTls.listen(
        (RawSocketEvent event) {
          if (event == RawSocketEvent.read) {
            drainTlsReads();
          } else if (event == RawSocketEvent.write) {
            flushPendingToTls();
          } else if (event == RawSocketEvent.readClosed) {
            drainTlsReads();
            cleanup(graceful: true);
          } else if (event == RawSocketEvent.closed) {
            cleanup(graceful: true);
          }
        },
        onError: (_) => cleanup(),
        onDone: () => cleanup(graceful: true),
        cancelOnError: true,
      );

      clientSub = clientSocket.listen(
        (Uint8List data) {
          if (data.isEmpty || closed) return;
          relayEntry.lastActivity = DateTime.now();
          pendingWrites.add(data);
          flushPendingToTls();
        },
        onError: (_) => cleanup(),
        onDone: () => cleanup(graceful: true),
        cancelOnError: true,
      );
    } catch (_) {
      cleanup();
    }
  }

  Future<void> stop() async {
    _isRunning = false;
    _pingInFlight = false;
    _consecutivePingFailures = 0;
    _onLog = null;
    _pingTimer?.cancel();
    _pingTimer = null;
    _watchdogTimer?.cancel();
    _watchdogTimer = null;
    _activeRelays.clear();

    final clients = List<Socket>.from(_activeClientSockets);
    _activeClientSockets.clear();
    for (final s in clients) {
      try {
        s.destroy();
      } catch (_) {}
    }

    final upstreams = List<RawSocket>.from(_activeUpstreamSockets);
    _activeUpstreamSockets.clear();
    for (final s in upstreams) {
      try {
        s.shutdown(SocketDirection.both);
        s.close();
      } catch (_) {}
    }

    try {
      await _localRelay?.close();
    } catch (_) {}
    _localRelay = null;
    _localRelayPort = null;
  }

  /// Lit la réponse HTTP octet par octet jusqu'à `\r\n\r\n` pour ne jamais
  /// consommer d'octets du handshake TLS suivant, vérifie `HTTP 200`, puis
  /// reprend la subscription avec des handlers neutres juste avant de la passer
  /// à `RawSecureSocket.secure(...)` (qui exige une subscription active).
  static Future<({String statusLine, RawSecureSocket tlsSocket})>
      _waitForHttp200AndUpgradeTls({
    required RawSocket rawSocket,
    required String sni,
    required Duration timeout,
  }) async {
    final completer = Completer<String>();
    final headerBytes = <int>[];
    Timer? timer;
    late final StreamSubscription<RawSocketEvent> sub;

    timer = Timer(timeout, () {
      if (!completer.isCompleted) {
        completer.completeError(
          TimeoutException('Timeout en attente de la réponse HTTP 200 du proxy'),
        );
      }
    });

    sub = rawSocket.listen(
      (RawSocketEvent event) {
        if (completer.isCompleted) return;
        if (event == RawSocketEvent.read) {
          while (true) {
            final one = rawSocket.read(1);
            if (one == null || one.isEmpty) break;
            headerBytes.add(one[0]);
            final n = headerBytes.length;
            if (n >= 4 &&
                headerBytes[n - 4] == 13 &&
                headerBytes[n - 3] == 10 &&
                headerBytes[n - 2] == 13 &&
                headerBytes[n - 1] == 10) {
              timer?.cancel();
              sub.pause();
              final rawHeader = latin1.decode(
                headerBytes.sublist(0, n - 4),
                allowInvalid: true,
              );
              final statusLine = rawHeader.split('\r\n').first.trim();
              if (!completer.isCompleted) {
                completer.complete(statusLine);
              }
              return;
            }
          }
        } else if (event == RawSocketEvent.readClosed ||
            event == RawSocketEvent.closed) {
          timer?.cancel();
          if (!completer.isCompleted) {
            final rawHeader = latin1.decode(headerBytes, allowInvalid: true);
            final statusLine = rawHeader.split('\r\n').first.trim();
            completer.completeError(
              Exception(
                'Connexion fermée par le proxy : ${statusLine.isEmpty ? "réponse vide" : statusLine}',
              ),
            );
          }
        }
      },
      onError: (Object err) {
        timer?.cancel();
        if (!completer.isCompleted) {
          completer.completeError(err);
        }
      },
      cancelOnError: true,
    );

    String statusLine;
    try {
      statusLine = await completer.future;
    } catch (e) {
      timer?.cancel();
      await sub.cancel();
      rethrow;
    }

    if (!_isHttp200Status(statusLine)) {
      await sub.cancel();
      throw Exception(
        'Connexion refusée par le proxy : ${statusLine.isEmpty ? "réponse vide" : statusLine}',
      );
    }

    // `RawSecureSocket.secure(..., subscription: sub)` lève ArgumentError si
    // `sub.isPaused == true`. On neutralise nos handlers, on reprend `sub`,
    // puis on transfère immédiatement le contrôle sans aucun `await` entre les
    // deux pour ne jamais sur-lire d'octets du handshake TLS.
    sub.onData((_) {});
    sub.onError((Object _) {});
    sub.onDone(() {});
    if (sub.isPaused) {
      sub.resume();
    }

    // Force ALPN `http/1.1` (comme DarkTunnel) pour éviter la négociation `h2`
    // qui ferait échouer l'Upgrade WebSocket `101 Switching Protocols`.
    RawSecureSocket tlsSocket;
    try {
      tlsSocket = await RawSecureSocket.secure(
        rawSocket,
        subscription: sub,
        host: sni,
        supportedProtocols: const ['http/1.1'],
        onBadCertificate: (_) => true,
      ).timeout(timeout);
    } catch (_) {
      try {
        await sub.cancel();
      } catch (_) {}
      rethrow;
    }

    return (statusLine: statusLine, tlsSocket: tlsSocket);
  }

  /// Envoie le payload en 1 bloc ou en plusieurs paquets si `[split]` /
  /// `[delay_split]` / `[instant_split]` est présent.
  static Future<void> _sendPayloadChunks(
    RawSocket socket,
    VlessWsProxyConfig config,
    String host,
    int port,
  ) async {
    final chunks = config.buildPayloadChunks(host: host, port: port);
    for (final item in chunks) {
      _writeAllRaw(socket, Uint8List.fromList(utf8.encode(item.chunk)));
      if (item.delayAfter > Duration.zero) {
        await Future<void>.delayed(item.delayAfter);
      }
    }
  }

  /// Lit uniquement la première ligne HTTP (ex: `HTTP/1.1 101 Switching Protocols`)
  /// depuis le `RawSecureSocket` lors de la sonde WebSocket.
  static Future<String> _readHttpStatusLineFromRaw(
    RawSecureSocket socket, {
    required Duration timeout,
  }) async {
    final completer = Completer<String>();
    final headerBytes = <int>[];
    Timer? timer;
    late final StreamSubscription<RawSocketEvent> sub;

    timer = Timer(timeout, () {
      if (!completer.isCompleted) {
        sub.cancel();
        completer.completeError(
          TimeoutException('Timeout en attente de la réponse WebSocket'),
        );
      }
    });

    sub = socket.listen(
      (RawSocketEvent event) {
        if (event == RawSocketEvent.read) {
          while (true) {
            final one = socket.read(1);
            if (one == null || one.isEmpty) break;
            headerBytes.add(one[0]);
            final n = headerBytes.length;
            if (n >= 4 &&
                headerBytes[n - 4] == 13 &&
                headerBytes[n - 3] == 10 &&
                headerBytes[n - 2] == 13 &&
                headerBytes[n - 1] == 10) {
              timer?.cancel();
              sub.cancel();
              final rawHeader = latin1.decode(
                headerBytes.sublist(0, n - 4),
                allowInvalid: true,
              );
              final statusLine = rawHeader.split('\r\n').first.trim();
              if (!completer.isCompleted) {
                completer.complete(statusLine);
              }
              return;
            }
          }
        } else if (event == RawSocketEvent.readClosed ||
            event == RawSocketEvent.closed) {
          timer?.cancel();
          if (!completer.isCompleted) {
            final rawHeader = latin1.decode(headerBytes, allowInvalid: true);
            completer.complete(rawHeader.split('\r\n').first.trim());
          }
        }
      },
      onError: (Object err) {
        timer?.cancel();
        if (!completer.isCompleted) {
          completer.completeError(err);
        }
      },
      cancelOnError: true,
    );

    return completer.future;
  }

  /// Écrit un buffer complet sur un `RawSocket` (gère les écritures partielles).
  static void _writeAllRaw(RawSocket socket, Uint8List data) {
    int offset = 0;
    while (offset < data.length) {
      final written = socket.write(data, offset, data.length - offset);
      if (written <= 0) break;
      offset += written;
    }
  }

  static bool _isHttp200Status(String statusLine) {
    return RegExp(r'^HTTP\/\d(?:\.\d)?\s+200\b', caseSensitive: false)
        .hasMatch(statusLine.trim());
  }

  static String _generateWebSocketKey() {
    final rnd = Random.secure();
    final bytes = List<int>.generate(16, (_) => rnd.nextInt(256));
    return base64Encode(bytes);
  }

  /// Construit un en-tête VLESS v0 minimal (version + UUID 16B + addonLen + CMD TCP + port + host).
  static Uint8List _buildVlessHandshakeFrame({
    required String uuid,
    required String destHost,
    required int destPort,
  }) {
    final uuidBytes = _parseUuidBytes(uuid);
    final hostBytes = utf8.encode(destHost);
    final out = BytesBuilder(copy: false);
    out.addByte(0x00); // VLESS version 0
    out.add(uuidBytes); // 16-byte UUID
    out.addByte(0x00); // Addons length
    out.addByte(0x01); // Command: TCP
    out.addByte((destPort >> 8) & 0xFF);
    out.addByte(destPort & 0xFF);
    out.addByte(0x02); // Address type: domain
    out.addByte(hostBytes.length & 0xFF);
    out.add(hostBytes);
    return out.toBytes();
  }

  static Uint8List _parseUuidBytes(String uuid) {
    final hex = uuid.replaceAll('-', '').trim();
    if (hex.length == 32 && RegExp(r'^[0-9a-fA-F]+$').hasMatch(hex)) {
      final bytes = Uint8List(16);
      for (int i = 0; i < 16; i++) {
        bytes[i] = int.parse(hex.substring(i * 2, i * 2 + 2), radix: 16);
      }
      return bytes;
    }
    final raw = utf8.encode(uuid);
    final out = Uint8List(16);
    for (int i = 0; i < 16; i++) {
      out[i] = i < raw.length ? raw[i] : 0;
    }
    return out;
  }

  /// Emballe des octets dans une trame binaire WebSocket client masquée (RFC 6455).
  static Uint8List _wrapClientBinaryWsFrame(Uint8List payload) {
    final rnd = Random.secure();
    final mask = Uint8List.fromList(
      List<int>.generate(4, (_) => rnd.nextInt(256)),
    );
    final frame = BytesBuilder(copy: false);
    frame.addByte(0x82); // FIN=1, opcode=0x02 (binary)
    final len = payload.length;
    if (len < 126) {
      frame.addByte(0x80 | len);
    } else if (len <= 0xFFFF) {
      frame.addByte(0x80 | 126);
      frame.addByte((len >> 8) & 0xFF);
      frame.addByte(len & 0xFF);
    } else {
      frame.addByte(0x80 | 127);
      for (int i = 7; i >= 0; i--) {
        frame.addByte((len >> (8 * i)) & 0xFF);
      }
    }
    frame.add(mask);
    for (int i = 0; i < len; i++) {
      frame.addByte(payload[i] ^ mask[i % 4]);
    }
    return frame.toBytes();
  }
}
