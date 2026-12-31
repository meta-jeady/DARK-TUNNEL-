import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_v2ray/flutter_v2ray.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:encrypt/encrypt.dart' as enc;
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:timezone/timezone.dart' as tz;
import 'package:timezone/data/latest.dart' as tz_data;
import 'package:flutter_timezone/flutter_timezone.dart';
import 'package:http/http.dart' as http;
import 'package:url_launcher/url_launcher.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'vless_ws_proxy_service.dart';

final FlutterLocalNotificationsPlugin flutterLocalNotificationsPlugin =
    FlutterLocalNotificationsPlugin();

/// Clé globale pour afficher un dialogue même depuis une notification
final GlobalKey<NavigatorState> navigatorKey = GlobalKey<NavigatorState>();

/// Message en attente à afficher quand l'utilisateur clique sur la notification
String? _pendingNotifTitle;
String? _pendingNotifBody;

Future<void> _initNotifications() async {
  try {
    tz_data.initializeTimeZones();
    try {
      final String timeZoneName = await FlutterTimezone.getLocalTimezone()
          .timeout(const Duration(seconds: 3));
      tz.setLocalLocation(tz.getLocation(timeZoneName));
    } catch (_) {
      tz.setLocalLocation(tz.getLocation('UTC'));
    }

    const AndroidInitializationSettings androidInit =
        AndroidInitializationSettings('ic_stat_shield');
    const DarwinInitializationSettings iosInit = DarwinInitializationSettings();
    const InitializationSettings initSettings = InitializationSettings(
      android: androidInit,
      iOS: iosInit,
    );

    await flutterLocalNotificationsPlugin
        .initialize(
          initSettings,
          onDidReceiveNotificationResponse: (NotificationResponse response) async {
            final payload = response.payload;

            // 1. Si c'est un lien → ouvrir le navigateur
            if (payload != null && payload.startsWith('http')) {
              final uri = Uri.tryParse(payload);
              if (uri != null) {
                try {
                  await launchUrl(uri, mode: LaunchMode.externalApplication);
                } catch (_) {
                  try {
                    await launchUrl(uri, mode: LaunchMode.platformDefault);
                  } catch (_) {}
                }
              }
              return;
            }

            // 2. Sinon → afficher le message en grand dans l'application
            // Format payload : "TITLE|||BODY"
            if (payload != null && payload.contains('|||')) {
              final parts = payload.split('|||');
              _pendingNotifTitle = parts[0];
              _pendingNotifBody = parts.length > 1 ? parts.sublist(1).join('|||') : '';
            } else if (payload != null && payload.isNotEmpty) {
              _pendingNotifTitle = "XB TUNNEL";
              _pendingNotifBody = payload;
            }

            // Affiche le dialogue dès que possible
            _showPendingNotificationDialog();
          },
        )
        .timeout(const Duration(seconds: 5));

    // Créer le canal avec importance MAX (alertes expiration, quota, broadcast)
    final androidPlugin = flutterLocalNotificationsPlugin
        .resolvePlatformSpecificImplementation<
            AndroidFlutterLocalNotificationsPlugin>();

    await androidPlugin?.createNotificationChannel(
      const AndroidNotificationChannel(
        'orange_vpn_channel',
        'XB TUNNEL',
        description: 'Notifications XB TUNNEL (expiration, quota, broadcast)',
        importance: Importance.max,
        playSound: true,
        enableVibration: true,
        showBadge: true,
      ),
    );

    // Canal silencieux dédié au débit en temps réel (icône bouclier)
    await androidPlugin?.createNotificationChannel(
      const AndroidNotificationChannel(
        'orange_vpn_live_speed',
        'Débit XB TUNNEL en temps réel',
        description: 'Affiche le débit Download/Upload en direct avec icône bouclier',
        importance: Importance.low,
        playSound: false,
        enableVibration: false,
        showBadge: false,
      ),
    );

    // Demander la permission Android 13+ de façon non bloquante (après affichage de l'UI)
    Future.delayed(const Duration(milliseconds: 900), () {
      try {
        androidPlugin?.requestNotificationsPermission();
      } catch (_) {}
    });
  } catch (e) {
    debugPrint('XB TUNNEL: notification init skipped safely: $e');
  }
}

/// Affiche le message de la notification en grand (l'utilisateur doit le lire)
void _showPendingNotificationDialog() {
  if (_pendingNotifTitle == null && _pendingNotifBody == null) return;

  final title = _pendingNotifTitle ?? "XB TUNNEL";
  final body = _pendingNotifBody ?? "";
  _pendingNotifTitle = null;
  _pendingNotifBody = null;

  // Attend que le navigateur soit prêt
  Future.delayed(const Duration(milliseconds: 400), () {
    final ctx = navigatorKey.currentContext;
    if (ctx == null) return;

    showDialog(
      context: ctx,
      barrierDismissible: false, // L'utilisateur DOIT lire et fermer
      builder: (dialogCtx) => AlertDialog(
        backgroundColor: const Color(0xFF111A2E),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
        title: Row(
          children: [
            const Icon(Icons.notifications_active, color: Color(0xFF2563EB), size: 26),
            const SizedBox(width: 10),
            Expanded(
              child: Text(
                title,
                style: const TextStyle(
                  color: Colors.white,
                  fontWeight: FontWeight.w800,
                  fontSize: 16,
                ),
              ),
            ),
          ],
        ),
        content: SingleChildScrollView(
          child: Text(
            body,
            style: const TextStyle(
              color: Color(0xFFCBD5E1),
              fontSize: 15,
              height: 1.45,
            ),
          ),
        ),
        actions: [
          SizedBox(
            width: double.infinity,
            child: ElevatedButton(
              onPressed: () => Navigator.pop(dialogCtx),
              style: ElevatedButton.styleFrom(
                backgroundColor: const Color(0xFF2563EB),
                foregroundColor: Colors.white,
                padding: const EdgeInsets.symmetric(vertical: 14),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(12),
                ),
              ),
              child: const Text(
                "J'ai lu",
                style: TextStyle(fontWeight: FontWeight.w700, fontSize: 15),
              ),
            ),
          ),
        ],
      ),
    );
  });
}

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  SystemChrome.setPreferredOrientations([
    DeviceOrientation.portraitUp,
    DeviceOrientation.portraitDown,
  ]);
  // Afficher immédiatement l'interface VPN sans jamais bloquer sur les plugins natifs
  runApp(const OrangeVpnApp());
  WidgetsBinding.instance.addPostFrameCallback((_) {
    unawaited(_initNotifications());
  });
}

class OrangeVpnApp extends StatefulWidget {
  const OrangeVpnApp({super.key});

  @override
  State<OrangeVpnApp> createState() => _OrangeVpnAppState();
}

class _OrangeVpnAppState extends State<OrangeVpnApp> {
  // 0 = Thème Blanc (défaut), 1 = Thème Bleu
  int _themeMode = 0;

  @override
  void initState() {
    super.initState();
    _loadTheme();
  }

  Future<void> _loadTheme() async {
    final p = await SharedPreferences.getInstance();
    final saved = p.getInt('themeMode');
    if (mounted && (saved == 0 || saved == 1)) {
      setState(() => _themeMode = saved!);
    }
  }

  Future<void> _changeTheme(int mode) async {
    final p = await SharedPreferences.getInstance();
    await p.setInt('themeMode', mode);
    if (mounted) {
      setState(() => _themeMode = mode);
    }
  }

  @override
  Widget build(BuildContext context) {
    final whiteTheme = ThemeData(
      useMaterial3: true,
      brightness: Brightness.light,
      scaffoldBackgroundColor: const Color(0xFFF4F7FB),
      colorScheme: ColorScheme.fromSeed(
        seedColor: const Color(0xFF2563EB),
        brightness: Brightness.light,
        primary: const Color(0xFF2563EB),
        secondary: const Color(0xFF10B981),
        surface: Colors.white,
      ),
      appBarTheme: const AppBarTheme(
        backgroundColor: Colors.transparent,
        elevation: 0,
        scrolledUnderElevation: 0,
        foregroundColor: Color(0xFF0F172A),
      ),
      dialogTheme: DialogThemeData(
        backgroundColor: Colors.white,
        surfaceTintColor: Colors.transparent,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(24),
          side: const BorderSide(color: Color(0xFFE2E8F0)),
        ),
      ),
      dividerTheme: const DividerThemeData(
        color: Color(0xFFE2E8F0),
        thickness: 0.7,
      ),
      snackBarTheme: SnackBarThemeData(
        behavior: SnackBarBehavior.floating,
        backgroundColor: const Color(0xFF111A2E),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
        contentTextStyle: const TextStyle(color: Colors.white, fontWeight: FontWeight.w500),
      ),
    );

    final blueTheme = ThemeData(
      useMaterial3: true,
      brightness: Brightness.dark,
      scaffoldBackgroundColor: const Color(0xFF070C20),
      colorScheme: ColorScheme.fromSeed(
        seedColor: const Color(0xFF00C2FF),
        brightness: Brightness.dark,
        primary: const Color(0xFF00C2FF),
        secondary: const Color(0xFF10B981),
        surface: const Color(0xFF121D38),
      ),
      appBarTheme: const AppBarTheme(
        backgroundColor: Colors.transparent,
        elevation: 0,
        scrolledUnderElevation: 0,
        foregroundColor: Colors.white,
      ),
      dialogTheme: DialogThemeData(
        backgroundColor: const Color(0xFF111C38),
        surfaceTintColor: Colors.transparent,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(24),
          side: const BorderSide(color: Color(0xFF2B3E60)),
        ),
      ),
      dividerTheme: const DividerThemeData(
        color: Color(0xFF223557),
        thickness: 0.7,
      ),
      snackBarTheme: SnackBarThemeData(
        behavior: SnackBarBehavior.floating,
        backgroundColor: const Color(0xFF101C38),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(14),
          side: const BorderSide(color: Color(0xFF00C2FF)),
        ),
        contentTextStyle: const TextStyle(color: Colors.white, fontWeight: FontWeight.w600),
      ),
    );

    return MaterialApp(
      navigatorKey: navigatorKey,
      title: 'XB TUNNEL',
      debugShowCheckedModeBanner: false,
      theme: _themeMode == 1 ? blueTheme : whiteTheme,
      themeMode: ThemeMode.light,
      home: HomeScreen(
        themeMode: _themeMode,
        onThemeChanged: _changeTheme,
      ),
    );
  }
}

// ========== AES-256 CHIFFREMENT ==========
final String _customKey = "orange295425368579".padRight(32, '0');
final String _customIV = "orange_secret_iv".padRight(16, '0');

String _obfuscate(String plain) {
  final key = enc.Key.fromUtf8(_customKey);
  final iv = enc.IV.fromUtf8(_customIV);
  final encrypter = enc.Encrypter(enc.AES(key));
  return encrypter.encrypt(plain, iv: iv).base64;
}

String _deobfuscate(String encoded) {
  final key = enc.Key.fromUtf8(_customKey);
  final iv = enc.IV.fromUtf8(_customIV);
  final encrypter = enc.Encrypter(enc.AES(key));
  return encrypter.decrypt64(encoded, iv: iv);
}

/// Génère un ID unique d'installation (format OR-XXXXXXXX ou XV-XXXXXXXX)
String _generateInstallationId() {
  const chars = 'ABCDEFGHJKLMNPQRSTUVWXYZ23456789';
  final rnd = Random.secure();
  final part1 = List.generate(4, (_) => chars[rnd.nextInt(chars.length)]).join();
  final part2 = List.generate(4, (_) => chars[rnd.nextInt(chars.length)]).join();
  return 'OR-$part1-$part2';
}

// ========== LOGO ROND ORANGE VPN (WIDGET GLOBAL) ==========
class OrangeShield extends StatelessWidget {
  final double size;
  final bool isGlowing;

  const OrangeShield({super.key, this.size = 36, this.isGlowing = false});

  @override
  Widget build(BuildContext context) {
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        boxShadow: isGlowing
            ? [
                BoxShadow(
                  color: const Color(0xFF38BDF8).withOpacity(0.36),
                  blurRadius: size * 0.42,
                  spreadRadius: 1.5,
                  offset: Offset(0, size * 0.08),
                ),
              ]
            : null,
      ),
      child: Image.asset(
        'assets/logo_round.png',
        width: size,
        height: size,
        fit: BoxFit.contain,
        filterQuality: FilterQuality.high,
        errorBuilder: (_, __, ___) => CustomPaint(
          size: Size(size, size),
          painter: _OrangeShieldPainter(),
        ),
      ),
    );
  }
}

class _OrangeShieldPainter extends CustomPainter {
  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width;
    final h = size.height;

    final path = Path();
    path.moveTo(w * 0.5, h * 0.05);
    path.lineTo(w * 0.88, h * 0.22);
    path.cubicTo(w * 0.88, h * 0.62, w * 0.5, h * 0.88, w * 0.5, h * 0.95);
    path.cubicTo(w * 0.5, h * 0.88, w * 0.12, h * 0.62, w * 0.12, h * 0.22);
    path.close();

    final fillPaint = Paint()
      ..shader = const LinearGradient(
        begin: Alignment.topLeft,
        end: Alignment.bottomRight,
        colors: [Color(0xFF60A5FA), Color(0xFF38BDF8), Color(0xFF0284C7)],
      ).createShader(Rect.fromLTWH(0, 0, w, h))
      ..style = PaintingStyle.fill;

    canvas.drawPath(path, fillPaint);

    final borderPaint = Paint()
      ..shader = const LinearGradient(
        begin: Alignment.topCenter,
        end: Alignment.bottomCenter,
        colors: [Color(0xFFBFDBFE), Color(0xFF0EA5E9)],
      ).createShader(Rect.fromLTWH(0, 0, w, h))
      ..style = PaintingStyle.stroke
      ..strokeWidth = w * 0.065;

    canvas.drawPath(path, borderPaint);

    // Inner checkmark / protection symbol
    final emblemPaint = Paint()
      ..color = Colors.white
      ..style = PaintingStyle.stroke
      ..strokeWidth = w * 0.08
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;

    final checkPath = Path();
    checkPath.moveTo(w * 0.35, h * 0.50);
    checkPath.lineTo(w * 0.47, h * 0.62);
    checkPath.lineTo(w * 0.68, h * 0.38);

    canvas.drawPath(checkPath, emblemPaint);
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}

// ========== HOME SCREEN ==========
class HomeScreen extends StatefulWidget {
  final int themeMode;
  final Function(int) onThemeChanged;
  const HomeScreen(
      {super.key, required this.themeMode, required this.onThemeChanged});

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen>
    with TickerProviderStateMixin, WidgetsBindingObserver {
  late FlutterV2ray v2ray;
  late AnimationController _pulseController;
  late AnimationController _rotateController;
  late AnimationController _electricController;
  late Animation<double> _pulseAnimation;
  final GlobalKey<ScaffoldState> _scaffoldKey = GlobalKey<ScaffoldState>();
  final PageController _pageController = PageController();
  int _currentPage = 0;
  final List<Map<String, String>> _alerts = [];
  int _unreadAlerts = 0;

  String statut = "DÉCONNECTÉ";
  bool estConnecte = false;
  bool enCours = false;
  String modeSelectionne = "VLESS / VMess";
  bool isLocked = false;

  DateTime? connectedAt;
  String connectionTime = "00:00:00";

  String? lockedHost;
  String? lockedConfig;
  String? lockedName;
  DateTime? lockedExpireDate;

  // Auto-configuration parsed fields
  String profileName = "";
  String detectedHost = "";
  String detectedPath = "";
  String detectedServer = "";
  bool hasConfig = false;

  /// ID unique de cette installation (format OR-XXXXXXXX)
  String installationId = "";

  /// Personnage manga du bouton start ('shinobi' ou 'ronin')
  String selectedCharacter = "shinobi";

  final List<String> modes = [
    "VLESS / VMess",
    kModeVlessWsProxy,
  ];

  bool get _isVlessWsProxyMode => modeSelectionne == kModeVlessWsProxy;

  final TextEditingController hostCtrl = TextEditingController();
  final TextEditingController configCtrl = TextEditingController();
  final List<String> logs = [];
  List<String> blockedApps = [];

  List<double> uploadPoints = [];
  List<double> downloadPoints = [];
  static const int maxGraphPoints = 60;
  int uploadTotal = 0;
  int downloadTotal = 0;
  double currentUpSpeed = 0;
  double currentDownSpeed = 0;
  int lastUpSession = 0;
  int lastDownSession = 0;
  DateTime? _lastSpeedSampleAt;
  bool _hasBaselineTrafficSample = false;

  // ===== Quota / Data limit (per Orange link) =====
  /// Unique key embedded in the generated link to track usage across sessions
  String? usageKey;
  /// Quota in bytes (null = unlimited)
  int? dataQuotaBytes;
  /// Bytes already consumed for this usageKey (persisted, survives disconnect)
  int consumedBytes = 0;
  /// True when quota is exhausted
  bool get isQuotaExhausted =>
      dataQuotaBytes != null && dataQuotaBytes! > 0 && consumedBytes >= dataQuotaBytes!;

  // ===== Profil utilisateur & Features README v2.3.4 =====
  String userName = "";
  bool hasUserName = false;
  String lastBroadcastId = "";
  bool hasShown200MoAlert = false;
  /// Dernier seuil de 100 Mo pour lequel une notification a été envoyée
  int lastNotified100MbThreshold = 0;
  Timer? _broadcastPollTimer;
  Timer? _panelSyncTimer;
  Timer? _clockTimer;
  Timer? _reconnectTimer;
  Timer? _v2rayHealthTimer;
  bool autoReconnect = true;
  bool killSwitch = true;
  String dnsServer = '1.1.1.1';
  bool _userWantsConnected = false;
  bool _isReconnecting = false;
  bool _connectAttemptInFlight = false;
  int _reconnectAttempts = 0;
  int _v2rayConsecutiveHealthFailures = 0;
  bool _v2rayHealthInFlight = false;
  String? _cachedPackageName;
  bool _isPanelSuspended = false;
  bool _isPanelManaged = false;
  bool _isSyncingPanel = false;
  bool _isPushingConsumedBytes = false;
  DateTime? _startingV2RayUntil;
  int _lastSyncedConsumedBytes = 0;
  DateTime? _lastConsumedSyncAt;
  static const String _panelProjectId = "intricate-mile-5v4kj";
  static const String _panelDatabaseId =
      "ai-studio-darktunnel-378fad6e-12df-460c-9c91-3aa4921b312b";
  static const String _panelApiKey =
      "AIzaSyCVE6ZByoNGhZKUwAVNQjawrANrYbrScbw";
  static const String _broadcastUrl =
      "https://raw.githubusercontent.com/meta-jeady/Versan/main/public/broadcast.json";
  static const String _updateUrl =
      "https://raw.githubusercontent.com/meta-jeady/Versan/main/public/app-update.json";
  static const int _threshold200Mo = 200 * 1024 * 1024; // 200 Mo en bytes
  static const int _threshold100Mo = 100 * 1024 * 1024; // 100 Mo en bytes

  /// Horaires quotidiens des rappels d'expiration (heure, minute)
  static const List<List<int>> _expirationReminderTimes = [
    [5, 0],   // 05:00
    [12, 30], // 12:30
    [14, 0],  // 14:00
    [20, 45], // 20:45
    [22, 6],  // 22:06
  ];

  bool get isBlue => widget.themeMode == 1;
  bool get isLight => !isBlue;

  // Palette fidèle au modèle (Deep Teal-Ocean vers Midnight Navy & Cyan Électrique)
  Color get bg => isBlue ? const Color(0xFF070C20) : const Color(0xFFF4F7FB);
  Color get card => isBlue ? const Color(0xFF111C38) : Colors.white;
  Color get surface => isBlue ? const Color(0xFF182546) : const Color(0xFFEEF2F7);
  Color get text => isBlue ? const Color(0xFFF1F5F9) : const Color(0xFF0F172A);
  Color get text2 => isBlue ? const Color(0xFF9BB0C9) : const Color(0xFF475569);
  Color get text3 => isBlue ? const Color(0xFF7D9AB8) : const Color(0xFF64748B);
  Color get border =>
      isBlue ? const Color(0xFF2B3E60) : const Color(0xFFE2E8F0);
  Color get orangeAccent => const Color(0xFF00C2FF);
  Color get orangeGradientEnd => const Color(0xFF00A4F4);
  Color get green => const Color(0xFF10B981);
  Color get greenVolt => const Color(0xFF34D399);
  Color get greenDark => const Color(0xFF059669);
  Color get red => const Color(0xFFEF4444);

  Color get statusColor {
    if (_isPanelSuspended) return red;
    if (estConnecte) return green;
    if (enCours) return orangeAccent;
    return const Color(0xFF8AA0B8);
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _pulseController = AnimationController(
      duration: const Duration(milliseconds: 1600),
      vsync: this,
    );
    _pulseAnimation = Tween<double>(begin: 1.0, end: 1.08).animate(
      CurvedAnimation(parent: _pulseController, curve: Curves.easeInOut),
    );
    _rotateController = AnimationController(
      duration: const Duration(milliseconds: 1150),
      vsync: this,
    );
    _electricController = AnimationController(
      duration: const Duration(milliseconds: 1800),
      vsync: this,
    );

    _clockTimer?.cancel();
    _clockTimer = Timer.periodic(const Duration(seconds: 1), (_) {
      if (estConnecte && connectedAt != null && mounted) {
        final d = DateTime.now().difference(connectedAt!);
        setState(() {
          connectionTime =
              "${d.inHours.toString().padLeft(2, '0')}:${(d.inMinutes % 60).toString().padLeft(2, '0')}:${(d.inSeconds % 60).toString().padLeft(2, '0')}";
        });
        _updateLiveSpeedNotification();
      }
    });

    v2ray = FlutterV2ray(
      onStatusChanged: (status) {
        if (!mounted) return;
        final state = status.state.toUpperCase();
        setState(() {
          if (state == "CONNECTED") {
            final now = DateTime.now();
            final up = status.upload ?? 0;
            final down = status.download ?? 0;

            int deltaUp = 0;
            int deltaDown = 0;

            // Premier échantillon ou compteur remis à zéro : initialise la référence sans pic artificiel
            if (!_hasBaselineTrafficSample ||
                _lastSpeedSampleAt == null ||
                up < lastUpSession ||
                down < lastDownSession) {
              lastUpSession = up;
              lastDownSession = down;
              _lastSpeedSampleAt = now;
              _hasBaselineTrafficSample = true;
              currentUpSpeed = 0;
              currentDownSpeed = 0;
            } else {
              final dtMs = now.difference(_lastSpeedSampleAt!).inMilliseconds;
              // Ignorer les callbacks trop rapprochés (< 350 ms) pour éviter l'oscillation 0 KB/s / pics
              if (dtMs >= 350) {
                final dtSec = (dtMs / 1000.0).clamp(0.35, 10.0);
                deltaUp = up - lastUpSession;
                deltaDown = down - lastDownSession;

                final rawUpKbps = (deltaUp / 1024.0) / dtSec;
                final rawDownKbps = (deltaDown / 1024.0) / dtSec;

                // Protection contre les valeurs aberrantes (> 500 MB/s)
                final safeUp = rawUpKbps.clamp(0.0, 512000.0);
                final safeDown = rawDownKbps.clamp(0.0, 512000.0);

                // Lissage exponentiel (EMA) pour une lecture stable façon NPV Tunnel / Play Store Pro
                currentUpSpeed = currentUpSpeed <= 0.1
                    ? safeUp
                    : (currentUpSpeed * 0.40) + (safeUp * 0.60);
                currentDownSpeed = currentDownSpeed <= 0.1
                    ? safeDown
                    : (currentDownSpeed * 0.40) + (safeDown * 0.60);

                if (currentUpSpeed < 0.05) currentUpSpeed = 0;
                if (currentDownSpeed < 0.05) currentDownSpeed = 0;

                lastUpSession = up;
                lastDownSession = down;
                _lastSpeedSampleAt = now;

                // Courbe de vitesse en temps réel (KB/s) stabilisée
                uploadPoints.add(currentUpSpeed);
                if (uploadPoints.length > maxGraphPoints) uploadPoints.removeAt(0);
                downloadPoints.add(currentDownSpeed);
                if (downloadPoints.length > maxGraphPoints) downloadPoints.removeAt(0);
              }
            }

            uploadTotal = up;
            downloadTotal = down;
            saveTrafficData();

            // Accumuler la consommation pour le quota (ne se réinitialise pas au disconnect)
            if (usageKey != null && (deltaUp > 0 || deltaDown > 0)) {
              final added = (deltaUp > 0 ? deltaUp : 0) + (deltaDown > 0 ? deltaDown : 0);
              final previous = consumedBytes;
              consumedBytes += added;
              _saveConsumedBytes();
              _pushConsumedBytesToPanel();
              if (isQuotaExhausted) {
                addLog("⚠️ Quota de données atteint – déconnexion automatique");
                // Auto-stop will be handled after setState by calling stop
              }
              // Alerte tous les 100 Mo consommés
              _checkAndNotify100MbThresholds(previous, consumedBytes);
              // Alerte 200 Mo (README v2.3.4) – conservée en plus
              if (!hasShown200MoAlert &&
                  previous < _threshold200Mo &&
                  consumedBytes >= _threshold200Mo) {
                _trigger200MoAlert();
              }
            }

            if (statut != "CONNECTÉ") {
              addLog("→ Tunnel XB TUNNEL établi avec succès");
              _startingV2RayUntil = null;
              _cancelReconnectTimer();
              _reconnectAttempts = 0;
              _isReconnecting = false;
              _v2rayConsecutiveHealthFailures = 0;
              statut = "CONNECTÉ";
              estConnecte = true;
              enCours = false;
              connectedAt = DateTime.now();
              _pulseController.repeat(reverse: true);
              _electricController.repeat();
              _rotateController.stop();
              _updateLiveSpeedNotification();
              showSnack("Connexion XB TUNNEL réussie avec succès", greenDark);
              if (_isVlessWsProxyMode &&
                  VlessWsProxyService.instance.isRunning) {
                _stopV2RayHealthMonitor();
                VlessWsProxyService.instance.startHttpPing(
                  onLog: addLog,
                  onConnectionLost: (reason) =>
                      _handleUnexpectedTunnelLoss(reason, forceRestart: true),
                );
              } else {
                _verifyTunnelConnectivity();
                _startV2RayHealthMonitor();
              }
            }
          } else if (state == "CONNECTING") {
            if (!_isReconnecting) {
              statut = "CONNEXION...";
            }
            enCours = true;
            estConnecte = false;
            _rotateController.repeat();
            _electricController.repeat();
          } else {
            // Ne jamais tuer le relais local pendant le démarrage initial de V2Ray
            // (flutter_v2ray peut émettre un état DISCONNECTED transitoire).
            final startupGuard = _startingV2RayUntil;
            if (startupGuard != null && DateTime.now().isBefore(startupGuard)) {
              return;
            }
            _startingV2RayUntil = null;
            _stopV2RayHealthMonitor();
            final shouldReconnect = _userWantsConnected &&
                autoReconnect &&
                !_isPanelSuspended &&
                !isQuotaExhausted &&
                (lockedExpireDate == null ||
                    !DateTime.now().isAfter(lockedExpireDate!));
            if (VlessWsProxyService.instance.isRunning) {
              unawaited(VlessWsProxyService.instance.stop());
            }
            currentUpSpeed = 0;
            currentDownSpeed = 0;
            _hasBaselineTrafficSample = false;
            _lastSpeedSampleAt = null;
            connectedAt = null;
            connectionTime = "00:00:00";
            _pulseController.stop();
            _cancelLiveSpeedNotification();
            _pushConsumedBytesToPanel(force: true);
            if (shouldReconnect) {
              estConnecte = false;
              enCours = true;
              _isReconnecting = true;
              _rotateController.repeat();
              _electricController.repeat();
              statut = "RECONNEXION...";
            } else {
              statut = "DÉCONNECTÉ";
              estConnecte = false;
              enCours = false;
              _isReconnecting = false;
              _rotateController.stop();
              _electricController.stop();
            }
          }
        });

        // Déclencher la reconnexion automatique hors setState
        if (state != "CONNECTED" && state != "CONNECTING") {
          final startupGuard = _startingV2RayUntil;
          if ((startupGuard == null || !DateTime.now().isBefore(startupGuard)) &&
              !_connectAttemptInFlight &&
              _userWantsConnected &&
              autoReconnect &&
              !_isPanelSuspended &&
              !isQuotaExhausted &&
              (lockedExpireDate == null ||
                  !DateTime.now().isAfter(lockedExpireDate!))) {
            Future.microtask(
              () => _scheduleAutoReconnect(
                reason: "Coupure détectée — reconnexion automatique...",
              ),
            );
          }
        }

        // Si quota épuisé pendant la session, on coupe le tunnel
        if (state == "CONNECTED" && isQuotaExhausted) {
          _userWantsConnected = false;
          _cancelReconnectTimer();
          _stopV2RayHealthMonitor();
          Future.microtask(() async {
            await _pushConsumedBytesToPanel(force: true);
            try {
              await v2ray.stopV2Ray();
            } catch (_) {}
            if (mounted) {
              showSnack(
                "🚨 Quota de données épuisé. Ce lien ne peut plus être utilisé.",
                red,
              );
            }
          });
        }
      },
    );

    initCore();
    _ensureInstallationId().then((_) {
      if (mounted) _startPanelSyncPolling();
    });
    loadTrafficData();
    loadSettingsData();
    _loadUserProfile();

    // Charge la config puis lance les features README
    loadSavedConfig().then((_) {
      if (mounted) {
        _scheduleDailyExpirationNotification();
      }
    });

    // Affichage automatique du message de bienvenue + nom obligatoire
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _checkMandatoryUserName();
      _checkForAppUpdate();
      _startBroadcastPolling();
      // Si l'utilisateur a cliqué sur une notification pendant que l'app était fermée
      _showPendingNotificationDialog();
    });
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed &&
        _userWantsConnected &&
        autoReconnect &&
        !estConnecte &&
        !_connectAttemptInFlight &&
        !_isPanelSuspended &&
        !isQuotaExhausted &&
        _reconnectTimer == null) {
      unawaited(
        _scheduleAutoReconnect(
          reason: "Reprise réseau — reconnexion automatique...",
          immediate: true,
        ),
      );
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _userWantsConnected = false;
    _cancelReconnectTimer();
    _stopV2RayHealthMonitor();
    _clockTimer?.cancel();
    _broadcastPollTimer?.cancel();
    _panelSyncTimer?.cancel();
    unawaited(VlessWsProxyService.instance.stop());
    _pulseController.dispose();
    _rotateController.dispose();
    _electricController.dispose();
    _pageController.dispose();
    hostCtrl.dispose();
    configCtrl.dispose();
    super.dispose();
  }

  /// Charge le nom d'utilisateur et flags depuis SharedPreferences
  Future<void> _loadUserProfile() async {
    final p = await SharedPreferences.getInstance();
    final name = p.getString('userName') ?? "";
    final lastId = p.getString('lastBroadcastId') ?? "";
    final shown200 = p.getBool('hasShown200MoAlert') ?? false;
    final last100 = p.getInt('lastNotified100MbThreshold') ?? 0;
    final savedChar = p.getString('selectedMangaCharacter') ?? "shinobi";
    if (mounted) {
      setState(() {
        userName = name;
        hasUserName = name.trim().isNotEmpty;
        lastBroadcastId = lastId;
        hasShown200MoAlert = shown200;
        lastNotified100MbThreshold = last100;
        selectedCharacter = savedChar == "ronin" ? "ronin" : "shinobi";
      });
    }
  }

  Future<void> _selectMangaCharacter(String id) async {
    final normalized = id == "ronin" ? "ronin" : "shinobi";
    setState(() => selectedCharacter = normalized);
    final p = await SharedPreferences.getInstance();
    await p.setString('selectedMangaCharacter', normalized);
  }

  /// Force la saisie du nom (obligatoire selon README)
  /// Le nom est mémorisé définitivement → ne redemande JAMAIS après la 1ère saisie
  Future<void> _checkMandatoryUserName() async {
    if (!mounted) return;

    // Toujours lire depuis SharedPreferences (évite le bug au redémarrage)
    final p = await SharedPreferences.getInstance();
    final savedName = (p.getString('userName') ?? "").trim();

    if (savedName.isNotEmpty) {
      // Nom déjà enregistré → on ne redemande JAMAIS
      if (mounted) {
        setState(() {
          userName = savedName;
          hasUserName = true;
        });
      }
      return;
    }

    // Première ouverture uniquement → dialogue obligatoire
    await _showNameInputDialog();
  }

  Future<void> _showNameInputDialog() async {
    final TextEditingController nameCtrl = TextEditingController();
    bool canSubmit = false;

    await showDialog(
      context: context,
      barrierDismissible: false, // OBLIGATOIRE
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDialogState) => AlertDialog(
          backgroundColor: card,
          surfaceTintColor: Colors.transparent,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(24),
            side: BorderSide(color: border),
          ),
          contentPadding: const EdgeInsets.fromLTRB(24, 26, 24, 20),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const OrangeShield(size: 56, isGlowing: true),
              const SizedBox(height: 16),
              Text(
                "Bienvenue sur XB TUNNEL",
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontSize: 20,
                  fontWeight: FontWeight.w800,
                  color: text,
                  letterSpacing: -0.3,
                ),
              ),
              const SizedBox(height: 4),
              Text(
                "Tunnel chiffré haute performance • @kcorp-tech",
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w500,
                  color: text3,
                ),
              ),
              const SizedBox(height: 16),
              Container(
                padding: const EdgeInsets.all(14),
                decoration: BoxDecoration(
                  color: surface,
                  borderRadius: BorderRadius.circular(14),
                ),
                child: Column(
                  children: [
                    Row(
                      children: [
                        Icon(Icons.bolt_rounded, size: 17, color: orangeAccent),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Text(
                            "Configuration automatique sécurisée",
                            style: TextStyle(fontSize: 12, color: text2, height: 1.35),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 8),
                    Row(
                      children: [
                        Icon(Icons.notifications_active_rounded, size: 16, color: orangeAccent),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Text(
                            "Alertes de consommation et rappels d'expiration personnalisés",
                            style: TextStyle(fontSize: 12, color: text2, height: 1.35),
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 18),
              Align(
                alignment: Alignment.centerLeft,
                child: Text(
                  "Votre prénom ou nom",
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w700,
                    color: text2,
                  ),
                ),
              ),
              const SizedBox(height: 6),
              TextField(
                controller: nameCtrl,
                autofocus: true,
                textCapitalization: TextCapitalization.words,
                style: TextStyle(color: text, fontSize: 15, fontWeight: FontWeight.w600),
                decoration: InputDecoration(
                  hintText: "Ex: Jean-Paul, Alain...",
                  hintStyle: TextStyle(color: text3, fontWeight: FontWeight.w400),
                  prefixIcon: Icon(Icons.person_outline_rounded, size: 20, color: text3),
                  filled: true,
                  fillColor: surface,
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(14),
                    borderSide: BorderSide(color: border),
                  ),
                  enabledBorder: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(14),
                    borderSide: BorderSide(color: border),
                  ),
                  focusedBorder: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(14),
                    borderSide: BorderSide(color: orangeAccent, width: 1.5),
                  ),
                  contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 14),
                ),
                onChanged: (v) {
                  setDialogState(() => canSubmit = v.trim().length >= 2);
                },
              ),
              const SizedBox(height: 18),
              SizedBox(
                width: double.infinity,
                child: ElevatedButton(
                  onPressed: canSubmit
                      ? () async {
                          final name = nameCtrl.text.trim();
                          if (name.length < 2) return;
                          final p = await SharedPreferences.getInstance();
                          await p.setString('userName', name);
                          await p.setBool('orange_welcome_seen', true);
                          if (mounted) {
                            setState(() {
                              userName = name;
                              hasUserName = true;
                            });
                          }
                          Navigator.pop(ctx);
                          showSnack("compte activer avec succès", greenDark);
                        }
                      : null,
                  style: ElevatedButton.styleFrom(
                    backgroundColor: orangeAccent,
                    foregroundColor: Colors.white,
                    disabledBackgroundColor: orangeAccent.withOpacity(0.35),
                    disabledForegroundColor: Colors.white.withOpacity(0.8),
                    elevation: 0,
                    padding: const EdgeInsets.symmetric(vertical: 14),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(14),
                    ),
                  ),
                  child: const Text(
                    "Activer mon espace sécurisé",
                    style: TextStyle(fontWeight: FontWeight.w700, fontSize: 14.5),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  // ========== FEATURES README v2.3.4 ==========

  String get _displayName => userName.trim().isEmpty ? "Utilisateur" : userName.trim();

  /// Alerte système à 200 Mo de consommation
  Future<void> _trigger200MoAlert() async {
    if (hasShown200MoAlert) return;
    hasShown200MoAlert = true;
    final p = await SharedPreferences.getInstance();
    await p.setBool('hasShown200MoAlert', true);

    // Force le vrai nom
    final savedName = (p.getString('userName') ?? "").trim();
    final displayName = savedName.isEmpty ? "Utilisateur" : savedName;

    String remaining = "illimité";
    if (dataQuotaBytes != null && dataQuotaBytes! > 0) {
      final left = (dataQuotaBytes! - consumedBytes).clamp(0, dataQuotaBytes!);
      remaining = formatBytes(left);
    }

    final title = "XB TUNNEL • Consommation";
    final body =
        "Cher $displayName, vous venez de consommer 200 Mo de votre forfait ! Il vous reste $remaining. Veuillez souscrire à nouveau après l'expiration.";

    await _showSystemNotification(
      id: 200,
      title: title,
      body: body,
      payload: null,
    );

    if (mounted) {
      showSnack(body, orangeAccent);
      addLog("📊 Alerte 200 Mo déclenchée pour $displayName");
    }
  }

  /// Notification système générique (reste dans la barre jusqu'au clic)
  /// Quand l'utilisateur clique → l'app s'ouvre et affiche le message en grand
  Future<void> _showSystemNotification({
    required int id,
    required String title,
    required String body,
    String? payload,
  }) async {
    // Toujours recharger le nom depuis le stockage (évite le nom vide)
    final p = await SharedPreferences.getInstance();
    final savedName = (p.getString('userName') ?? "").trim();
    final displayName = savedName.isEmpty ? "Utilisateur" : savedName;

    // Force le vrai nom dans le message
    String finalBody = body;
    if (savedName.isNotEmpty) {
      finalBody = body.replaceAllMapped(
        RegExp(r'Cher\s+[^,]+'),
        (m) => "Cher $displayName",
      );
    }

    // Payload = titre + message pour afficher le dialogue au clic
    // Si un lien est fourni on le garde, sinon on met le message
    final String finalPayload = (payload != null && payload.startsWith('http'))
        ? payload
        : "$title|||$finalBody";

    final AndroidNotificationDetails androidDetails = AndroidNotificationDetails(
      'orange_vpn_channel',
      'XB TUNNEL',
      channelDescription: 'Notifications XB TUNNEL (expiration, quota, broadcast)',
      importance: Importance.max,
      priority: Priority.max,
      showWhen: true,
      icon: 'ic_stat_shield',
      color: const Color(0xFF2563EB),
      playSound: true,
      enableVibration: true,
      autoCancel: true, // disparaît seulement après le clic
      ongoing: false,
      category: AndroidNotificationCategory.message,
      visibility: NotificationVisibility.public,
      channelShowBadge: true,
      styleInformation: BigTextStyleInformation(
        finalBody,
        contentTitle: title,
        summaryText: 'XB TUNNEL • Touchez pour lire',
      ),
    );

    final NotificationDetails details = NotificationDetails(android: androidDetails);

    await flutterLocalNotificationsPlugin.show(
      id,
      title,
      finalBody,
      details,
      payload: finalPayload,
    );
  }

  String _formatSpeedValue(double kbps) {
    if (kbps >= 1024.0) {
      return "${(kbps / 1024.0).toStringAsFixed(2)} MB/s";
    }
    return "${kbps.toStringAsFixed(kbps >= 100 ? 0 : 1)} KB/s";
  }

  /// Notification persistante Android avec icône bouclier et débit en temps réel
  Future<void> _updateLiveSpeedNotification() async {
    try {
      final p = await SharedPreferences.getInstance();
      final enabled = p.getBool('liveSpeedNotif') ?? true;
      if (!enabled) {
        await _cancelLiveSpeedNotification();
        return;
      }
      final downStr = _formatSpeedValue(currentDownSpeed);
      final upStr = _formatSpeedValue(currentUpSpeed);
      final totalStr = formatBytes(uploadTotal + downloadTotal);
      final speedLine = "↓ $downStr  •  ↑ $upStr";
      final androidDetails = AndroidNotificationDetails(
        'orange_vpn_live_speed',
        'Débit XB TUNNEL en temps réel',
        channelDescription: 'Affiche le débit Download/Upload en direct avec icône bouclier',
        importance: Importance.low,
        priority: Priority.low,
        ongoing: true,
        autoCancel: false,
        onlyAlertOnce: true,
        showWhen: false,
        icon: 'ic_stat_shield',
        color: const Color(0xFF2563EB),
        subText: totalStr,
        category: AndroidNotificationCategory.service,
        visibility: NotificationVisibility.public,
        styleInformation: BigTextStyleInformation(
          "$speedLine\nSession : $connectionTime  •  Total : $totalStr",
          contentTitle: "XB TUNNEL • Protégé ($connectionTime)",
          summaryText: "↓ $downStr  ↑ $upStr",
        ),
      );
      await flutterLocalNotificationsPlugin.show(
        100,
        'XB TUNNEL • Protégé ($connectionTime)',
        speedLine,
        NotificationDetails(android: androidDetails),
      );
    } catch (_) {}
  }

  Future<void> _cancelLiveSpeedNotification() async {
    try {
      await flutterLocalNotificationsPlugin.cancel(100);
    } catch (_) {}
  }

  /// Polling du fichier broadcast.json sur GitHub
  void _startBroadcastPolling() {
    _checkBroadcastOnce(); // Vérifie immédiatement au démarrage
    _broadcastPollTimer?.cancel();
    // Vérifie toutes les 45 secondes (au lieu de 3 minutes)
    _broadcastPollTimer = Timer.periodic(const Duration(seconds: 45), (_) {
      _checkBroadcastOnce();
    });
  }

  Future<void> _checkBroadcastOnce() async {
    try {
      final resp = await http.get(Uri.parse(_broadcastUrl)).timeout(const Duration(seconds: 8));
      if (resp.statusCode != 200) return;
      final map = jsonDecode(resp.body) as Map<String, dynamic>;
      final id = map['id']?.toString() ?? "";
      if (id.isEmpty || id == lastBroadcastId) return;

      final title = map['title']?.toString() ?? "XB TUNNEL • Info";
      final message = map['message']?.toString() ?? "";
      final actionUrl = map['actionUrl']?.toString();

      lastBroadcastId = id;
      final p = await SharedPreferences.getInstance();
      await p.setString('lastBroadcastId', id);

      await _showSystemNotification(
        id: 100 + (id.hashCode % 900),
        title: title,
        body: message.isNotEmpty ? message : "Nouveau message de diffusion XB TUNNEL",
        payload: actionUrl,
      );

      if (mounted) {
        final now = TimeOfDay.now();
        final timeStr =
            "${now.hour.toString().padLeft(2, '0')}:${now.minute.toString().padLeft(2, '0')}";
        setState(() {
          _alerts.insert(0, {
            'title': title,
            'message': message,
            'time': timeStr,
          });
          if (_currentPage != 3) _unreadAlerts++;
        });
        addLog("📡 Broadcast reçu : $id");
        showSnack("$title\n$message", orangeAccent);
      }
    } catch (e) {
      // Silencieux en arrière-plan
    }
  }

  // ========== SYNCHRONISATION TEMPS RÉEL AVEC LE PANEL VPS ==========

  String _fsString(Map<String, dynamic> fields, String key) {
    final val = fields[key];
    if (val is Map && val['stringValue'] != null) {
      return val['stringValue'].toString();
    }
    return '';
  }

  int _fsInt(Map<String, dynamic> fields, String key) {
    final val = fields[key];
    if (val is Map) {
      if (val['integerValue'] != null) {
        return int.tryParse(val['integerValue'].toString()) ?? 0;
      }
      if (val['doubleValue'] != null) {
        final d = double.tryParse(val['doubleValue'].toString()) ?? 0.0;
        return d.round();
      }
    }
    return 0;
  }

  bool _fsBool(Map<String, dynamic> fields, String key, {bool fallback = true}) {
    final val = fields[key];
    if (val is Map && val['booleanValue'] != null) {
      return val['booleanValue'] == true;
    }
    return fallback;
  }

  void _startPanelSyncPolling() {
    _syncFromVpsPanel(manual: false);
    _panelSyncTimer?.cancel();
    _panelSyncTimer = Timer.periodic(const Duration(seconds: 8), (_) {
      _syncFromVpsPanel(manual: false);
    });
  }

  Future<void> _syncFromVpsPanel({bool manual = false}) async {
    if (installationId.isEmpty || _isSyncingPanel) return;
    _isSyncingPanel = true;
    try {
      final url = Uri.parse(
        "https://firestore.googleapis.com/v1/projects/$_panelProjectId/databases/$_panelDatabaseId/documents/vpn_clients/$installationId?key=$_panelApiKey",
      );
      final resp = await http.get(url).timeout(const Duration(seconds: 8));
      final p = await SharedPreferences.getInstance();

      if (resp.statusCode == 404) {
        _isPanelManaged = false;
        final wasPanelManaged = p.getBool('isPanelManaged') ?? false;
        if (wasPanelManaged) {
          _userWantsConnected = false;
          _cancelReconnectTimer();
          _stopV2RayHealthMonitor();
          if (estConnecte || enCours) {
            try {
              await v2ray.stopV2Ray();
            } catch (_) {}
            try {
              await VlessWsProxyService.instance.stop();
            } catch (_) {}
          }
          await p.setBool('isPanelManaged', false);
          await p.remove('panelLastRevision');
          await p.remove('panelLastUsageKey');
          _lastSyncedConsumedBytes = 0;
          if (mounted) {
            setState(() {
              _isPanelSuspended = false;
              hasConfig = false;
              isLocked = false;
              lockedHost = null;
              lockedConfig = null;
              lockedName = null;
              profileName = "";
              detectedHost = "";
              detectedPath = "";
              detectedServer = "";
              hostCtrl.clear();
              configCtrl.clear();
              dataQuotaBytes = null;
              statut = "DÉCONNECTÉ";
              estConnecte = false;
              enCours = false;
            });
            addLog("Configuration révoquée depuis le Panel VPS");
          }
        } else if (manual && mounted) {
          showSnack("Aucune config assignée à $installationId sur le Panel.", orangeAccent);
        }
        return;
      }

      if (resp.statusCode != 200) {
        if (manual && mounted) {
          showSnack("Serveur Panel inaccessible (${resp.statusCode})", red);
        }
        return;
      }

      final decoded = jsonDecode(resp.body);
      if (decoded is! Map<String, dynamic> || decoded['fields'] is! Map) return;
      final fields = Map<String, dynamic>.from(decoded['fields'] as Map);

      final status = _fsString(fields, 'status');
      final clientName = _fsString(fields, 'clientName').trim();
      final host = _fsString(fields, 'host').trim();
      final vlessConfig = _fsString(fields, 'vlessConfig').trim();
      final quotaBytes = _fsInt(fields, 'quotaBytes');
      final expireDateStr = _fsString(fields, 'expireDate').trim();
      final locked = _fsBool(fields, 'locked', fallback: true);
      final remoteUsageKey = _fsString(fields, 'usageKey').trim();
      final remoteRev = _fsInt(fields, 'configRevision');
      final remoteConsumed = _fsInt(fields, 'consumedBytes');

      _isPanelManaged = true;

      if (status == 'suspended') {
        final alreadySuspended = _isPanelSuspended;
        _userWantsConnected = false;
        _cancelReconnectTimer();
        _stopV2RayHealthMonitor();
        if (estConnecte || enCours) {
          try {
            await v2ray.stopV2Ray();
          } catch (_) {}
          try {
            await VlessWsProxyService.instance.stop();
          } catch (_) {}
        }
        if (mounted) {
          setState(() {
            _isPanelSuspended = true;
            estConnecte = false;
            enCours = false;
            statut = "SUSPENDU";
          });
          if (!alreadySuspended || manual) {
            addLog("⛔ Accès suspendu par l'administrateur VPS");
            showSnack("⛔ Accès suspendu par l'administrateur VPS.", red);
          }
        }
        return;
      }

      final lastRev = p.getInt('panelLastRevision') ?? 0;
      final prevUsageKey = p.getString('panelLastUsageKey') ?? '';
      final effectiveUsageKeyEarly = remoteUsageKey.isNotEmpty
          ? remoteUsageKey
          : "uk_panel_$installationId";

      // Synchroniser la consommation si l'admin a réinitialisé la clé d'usage ou si le serveur a une valeur plus haute
      if (effectiveUsageKeyEarly != prevUsageKey) {
        await p.setString('panelLastUsageKey', effectiveUsageKeyEarly);
        await p.setInt(_usageStorageKey(effectiveUsageKeyEarly), remoteConsumed);
        _lastSyncedConsumedBytes = remoteConsumed;
        _lastConsumedSyncAt = DateTime.now();
        if (mounted) {
          setState(() {
            usageKey = effectiveUsageKeyEarly;
            consumedBytes = remoteConsumed;
            lastNotified100MbThreshold = remoteConsumed ~/ _threshold100Mo;
          });
        }
      } else {
        if (remoteConsumed > _lastSyncedConsumedBytes) {
          _lastSyncedConsumedBytes = remoteConsumed;
        }
        if (remoteConsumed > consumedBytes) {
          await p.setInt(_usageStorageKey(effectiveUsageKeyEarly), remoteConsumed);
          if (mounted) {
            setState(() {
              consumedBytes = remoteConsumed;
            });
          }
        }
      }

      final wasSuspended = _isPanelSuspended;
      if (_isPanelSuspended && mounted) {
        setState(() => _isPanelSuspended = false);
      }

      if (vlessConfig.isEmpty) return;

      final shouldApply =
          remoteRev != lastRev || !hasConfig || wasSuspended || manual;
      if (!shouldApply) return;

      await p.setBool('isPanelManaged', true);
      await p.setInt('panelLastRevision', remoteRev);

      if (clientName.isNotEmpty) {
        await p.setString('userName', clientName);
        if (mounted) {
          setState(() {
            userName = clientName;
            hasUserName = true;
          });
        }
      }

      final parsedExpire =
          expireDateStr.isNotEmpty ? DateTime.tryParse(expireDateStr) : null;
      final effectiveUsageKey = effectiveUsageKeyEarly;
      await _loadConsumedBytes(effectiveUsageKey);

      final displayProfileName = clientName.isNotEmpty
          ? clientName
          : "Orange VPS Profil";
      final isProxyConfig = VlessWsProxyConfig.isProxyUri(vlessConfig);
      final targetMode = isProxyConfig ? kModeVlessWsProxy : "VLESS / VMess";
      await p.setString('selectedMode', targetMode);

      if (locked) {
        await saveLockedConfig(
          name: displayProfileName,
          mode: targetMode,
          host: host,
          config: vlessConfig,
          expireDate: expireDateStr,
          quotaBytes: quotaBytes > 0 ? quotaBytes : null,
          usageKeyParam: effectiveUsageKey,
        );
        if (mounted) {
          setState(() {
            isLocked = true;
            hasConfig = true;
            lockedName = displayProfileName;
            profileName = displayProfileName;
            lockedHost = host;
            lockedConfig = vlessConfig;
            lockedExpireDate = parsedExpire;
            modeSelectionne = targetMode;
            hostCtrl.text = "*******";
            configCtrl.text = "******** Configuration Sécurisée ********";
            detectedHost = "Chiffré & Verrouillé";
            detectedPath = "Protégé";
            detectedServer = "Serveur Privé VPS";
            dataQuotaBytes = quotaBytes > 0 ? quotaBytes : null;
            usageKey = effectiveUsageKey;
          });
        }
      } else {
        String resolvedServer = "Serveur VPS";
        String resolvedPath = "/";
        String resolvedHost = host;
        if (isProxyConfig) {
          final proxyInfo = VlessWsProxyConfig.fromUri(vlessConfig);
          if (proxyInfo != null) {
            resolvedServer =
                "${proxyInfo.proxy.trim()} → ${proxyInfo.targetServer.trim()}";
            resolvedPath = proxyInfo.normalizedPath;
            resolvedHost =
                host.isNotEmpty ? host : proxyInfo.effectiveHeaderHost;
          }
        } else {
          final vlessInfo = _parseVlessDetails(vlessConfig);
          resolvedServer = vlessInfo != null
              ? "${vlessInfo['server']}:${vlessInfo['port']}"
              : "Serveur VPS";
          resolvedPath = vlessInfo?['path'] ?? "/";
          resolvedHost = host.isNotEmpty ? host : (vlessInfo?['host'] ?? "");
        }
        await _persistNormalConfig(
          raw: vlessConfig,
          host: resolvedHost,
          name: displayProfileName,
          server: resolvedServer,
          path: resolvedPath,
        );
        if (mounted) {
          setState(() {
            isLocked = false;
            hasConfig = true;
            profileName = displayProfileName;
            lockedExpireDate = parsedExpire;
            modeSelectionne = targetMode;
            hostCtrl.text = resolvedHost;
            configCtrl.text = vlessConfig;
            detectedHost = resolvedHost;
            detectedPath = resolvedPath;
            detectedServer = resolvedServer;
            dataQuotaBytes = quotaBytes > 0 ? quotaBytes : null;
            usageKey = effectiveUsageKey;
          });
        }
      }

      if (parsedExpire != null) {
        await _scheduleDailyExpirationNotification();
      }

      if (remoteRev != lastRev) {
        final quotaText = quotaBytes > 0 ? formatBytes(quotaBytes) : "Illimité";
        await _showSystemNotification(
          id: 777,
          title: "compte activer avec succès",
          body:
              "Bonjour $displayProfileName, votre forfait ($quotaText) est actif.",
        );
        if (mounted) {
          final now = TimeOfDay.now();
          final timeStr =
              "${now.hour.toString().padLeft(2, '0')}:${now.minute.toString().padLeft(2, '0')}";
          setState(() {
            _alerts.insert(0, {
              'title': 'compte activer avec succès',
              'message':
                  'Bonjour $displayProfileName, votre forfait ($quotaText) est actif.',
              'time': timeStr,
            });
            if (_currentPage != 3) _unreadAlerts++;
          });
          addLog("☁️ compte activer avec succès ($displayProfileName • $quotaText)");
          showSnack("compte activer avec succès", greenDark);
        }
      } else if (manual && mounted) {
        showSnack("Synchronisation Panel à jour.", greenDark);
      }
    } catch (_) {
      if (manual && mounted) {
        showSnack("Erreur réseau lors de la synchronisation.", red);
      }
    } finally {
      _isSyncingPanel = false;
    }
  }

  /// Envoie la consommation réelle (consumedBytes) vers Firestore via REST :commit
  /// avec lastActivityAt horodaté par le serveur (REQUEST_TIME) pour le Panel Admin temps réel.
  Future<void> _pushConsumedBytesToPanel({bool force = false}) async {
    if (installationId.isEmpty ||
        !_isPanelManaged ||
        _isPanelSuspended ||
        _isPushingConsumedBytes) {
      return;
    }
    final bytesToSend = consumedBytes.clamp(0, 10000000000000);
    if (bytesToSend <= _lastSyncedConsumedBytes) return;

    final now = DateTime.now();
    if (!force) {
      final elapsedSec = _lastConsumedSyncAt == null
          ? 999
          : now.difference(_lastConsumedSyncAt!).inSeconds;
      final delta = bytesToSend - _lastSyncedConsumedBytes;
      if (elapsedSec < 12 || delta < 256 * 1024) return;
    }

    _isPushingConsumedBytes = true;
    _lastConsumedSyncAt = now;
    try {
      final url = Uri.parse(
        "https://firestore.googleapis.com/v1/projects/$_panelProjectId/databases/$_panelDatabaseId/documents:commit?key=$_panelApiKey",
      );
      final docName =
          "projects/$_panelProjectId/databases/$_panelDatabaseId/documents/vpn_clients/$installationId";
      final payload = jsonEncode({
        "writes": [
          {
            "update": {
              "name": docName,
              "fields": {
                "consumedBytes": {"integerValue": "$bytesToSend"},
              },
            },
            "updateMask": {
              "fieldPaths": ["consumedBytes"],
            },
            "currentDocument": {"exists": true},
            "updateTransforms": [
              {
                "fieldPath": "lastActivityAt",
                "setToServerValue": "REQUEST_TIME",
              },
            ],
          },
        ],
      });
      final resp = await http
          .post(
            url,
            headers: {"Content-Type": "application/json"},
            body: payload,
          )
          .timeout(const Duration(seconds: 8));
      if (resp.statusCode == 200) {
        _lastSyncedConsumedBytes = bytesToSend;
      }
    } catch (_) {
      // Échec réseau non bloquant : nouvelle tentative au prochain palier ou à la déconnexion
    } finally {
      _isPushingConsumedBytes = false;
    }
  }

  /// Vérifie les nouvelles versions via app-update.json
  Future<void> _checkForAppUpdate() async {
    try {
      final resp = await http.get(Uri.parse(_updateUrl)).timeout(const Duration(seconds: 8));
      if (resp.statusCode != 200) return;
      final map = jsonDecode(resp.body) as Map<String, dynamic>;
      final remoteVersion = map['currentVersion']?.toString() ?? "";
      final force = map['forceUpdate'] == true;
      final notes = map['releaseNotes']?.toString() ?? "";
      final downloadUrl = map['downloadUrl']?.toString() ?? "";

      if (remoteVersion.isEmpty) return;

      final packageInfo = await PackageInfo.fromPlatform();
      final localVersion = packageInfo.version; // "2.3.4"

      if (_isVersionGreater(remoteVersion, localVersion)) {
        if (!mounted) return;
        showDialog(
          context: context,
          barrierDismissible: !force,
          builder: (ctx) => AlertDialog(
            backgroundColor: card,
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(22)),
            title: Text(
              "Nouvelle version disponible !",
              style: TextStyle(color: text, fontWeight: FontWeight.w800),
            ),
            content: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  "Version $remoteVersion (vous avez $localVersion)",
                  style: TextStyle(color: text2, fontSize: 14),
                ),
                if (notes.isNotEmpty) ...[
                  const SizedBox(height: 12),
                  Text(notes, style: TextStyle(color: text, fontSize: 13, height: 1.4)),
                ],
              ],
            ),
            actions: [
              if (!force)
                TextButton(
                  onPressed: () => Navigator.pop(ctx),
                  child: Text("Plus tard", style: TextStyle(color: text3)),
                ),
              ElevatedButton(
                onPressed: () async {
                  Navigator.pop(ctx);
                  await _openDownloadUrl(downloadUrl);
                },
                style: ElevatedButton.styleFrom(
                  backgroundColor: orangeAccent,
                  foregroundColor: Colors.white,
                ),
                child: const Text("Télécharger maintenant"),
              ),
            ],
          ),
        );
      }
    } catch (_) {}
  }

  /// Ouvre l'URL de téléchargement de manière robuste (app fermée / navigateur externe)
  Future<void> _openDownloadUrl(String? rawUrl) async {
    // URL de secours si le JSON est vide ou invalide
    const fallbackUrl = "https://github.com/meta-jeady/Versan/releases/latest";
    final url = (rawUrl != null && rawUrl.trim().isNotEmpty)
        ? rawUrl.trim()
        : fallbackUrl;

    final uri = Uri.tryParse(url);
    if (uri == null) {
      if (mounted) {
        showSnack("Lien de téléchargement invalide", red);
      }
      return;
    }

    try {
      // Ne pas bloquer sur canLaunchUrl (souvent false sur Android 11+ sans <queries>)
      final launched = await launchUrl(
        uri,
        mode: LaunchMode.externalApplication,
      );
      if (!launched) {
        // Deuxième tentative en mode platformDefault
        final launched2 = await launchUrl(
          uri,
          mode: LaunchMode.platformDefault,
        );
        if (!launched2 && mounted) {
          showSnack(
            "Impossible d'ouvrir le lien. Copiez-le manuellement : $url",
            orangeAccent,
          );
          await Clipboard.setData(ClipboardData(text: url));
        }
      }
    } catch (e) {
      // Dernier recours : copier le lien dans le presse-papier
      try {
        await Clipboard.setData(ClipboardData(text: url));
        if (mounted) {
          showSnack(
            "Lien copié dans le presse-papier. Collez-le dans votre navigateur.",
            orangeAccent,
          );
        }
      } catch (_) {
        if (mounted) {
          showSnack("Erreur d'ouverture du lien de téléchargement", red);
        }
      }
    }
  }

  bool _isVersionGreater(String remote, String local) {
    try {
      final r = remote.split('.').map((e) => int.tryParse(e) ?? 0).toList();
      final l = local.split('.').map((e) => int.tryParse(e) ?? 0).toList();
      for (int i = 0; i < 3; i++) {
        final rv = i < r.length ? r[i] : 0;
        final lv = i < l.length ? l[i] : 0;
        if (rv > lv) return true;
        if (rv < lv) return false;
      }
      return false;
    } catch (_) {
      return false;
    }
  }

  /// Calcule le prochain TZDateTime pour une heure:minute donnée (aujourd'hui ou demain)
  tz.TZDateTime _nextInstanceOfTime(int hour, int minute) {
    final now = tz.TZDateTime.now(tz.local);
    var scheduled = tz.TZDateTime(
      tz.local,
      now.year,
      now.month,
      now.day,
      hour,
      minute,
    );
    if (scheduled.isBefore(now) || scheduled.isAtSameMomentAs(now)) {
      scheduled = scheduled.add(const Duration(days: 1));
    }
    return scheduled;
  }

  /// Construit le message d'expiration personnalisé
  Future<Map<String, String>> _buildExpirationMessage() async {
    final expire = lockedExpireDate!;
    final now = DateTime.now();
    final daysLeft = expire.difference(now).inDays;
    final dateStr =
        "${expire.day.toString().padLeft(2, '0')}/${expire.month.toString().padLeft(2, '0')}/${expire.year}";

    final p = await SharedPreferences.getInstance();
    final savedName = (p.getString('userName') ?? "").trim();
    final displayName = savedName.isEmpty ? "Utilisateur" : savedName;

    final title = "XB TUNNEL • Expiration";
    final body =
        "Cher $displayName, votre forfait XB TUNNEL expire le $dateStr (dans $daysLeft jour${daysLeft > 1 ? 's' : ''}). Pensez à renouveler votre abonnement.";
    return {"title": title, "body": body};
  }

  /// Programme les notifications d'expiration aux 5 horaires quotidiens
  /// (05:00, 12:30, 14:00, 20:45, 22:06) — fonctionne même app fermée
  Future<void> _scheduleDailyExpirationNotification() async {
    if (lockedExpireDate == null) return;

    final expire = lockedExpireDate!;
    final now = DateTime.now();
    if (expire.isBefore(now)) {
      // Forfait déjà expiré → annuler les rappels programmés
      for (int i = 0; i < _expirationReminderTimes.length; i++) {
        await flutterLocalNotificationsPlugin.cancel(60 + i);
      }
      return;
    }

    final msg = await _buildExpirationMessage();
    final title = msg["title"]!;
    final body = msg["body"]!;

    // Notification immédiate à l'ouverture (max 1x / jour)
    final p = await SharedPreferences.getInstance();
    final lastDay = p.getString('lastExpirationNotifDay') ?? "";
    final today = "${now.year}-${now.month}-${now.day}";
    if (lastDay != today) {
      await p.setString('lastExpirationNotifDay', today);
      await _showSystemNotification(
        id: 50,
        title: title,
        body: body,
      );
      if (mounted) {
        final daysLeft = expire.difference(now).inDays;
        addLog("📅 Rappel d'expiration envoyé ($daysLeft j restants)");
      }
    }

    // Programmer les 5 rappels quotidiens récurrents
    // IDs 60 à 64 — matchDateTimeComponents.time = répétition chaque jour
    final androidDetails = AndroidNotificationDetails(
      'orange_vpn_channel',
      'XB TUNNEL',
      channelDescription: 'Notifications XB TUNNEL (expiration, quota, broadcast)',
      importance: Importance.max,
      priority: Priority.max,
      icon: 'ic_stat_shield',
      color: const Color(0xFF2563EB),
      playSound: true,
      enableVibration: true,
      autoCancel: true,
      styleInformation: BigTextStyleInformation(
        body,
        contentTitle: title,
        summaryText: 'XB TUNNEL • Touchez pour lire',
      ),
    );
    final details = NotificationDetails(android: androidDetails);
    final payload = "$title|||$body";

    for (int i = 0; i < _expirationReminderTimes.length; i++) {
      final hour = _expirationReminderTimes[i][0];
      final minute = _expirationReminderTimes[i][1];
      final scheduledDate = _nextInstanceOfTime(hour, minute);
      final notifId = 60 + i;

      try {
        // Annuler l'ancienne planification pour cet ID avant de reprogrammer
        await flutterLocalNotificationsPlugin.cancel(notifId);

        await flutterLocalNotificationsPlugin.zonedSchedule(
          notifId,
          title,
          body,
          scheduledDate,
          details,
          androidScheduleMode: AndroidScheduleMode.exactAllowWhileIdle,
          uiLocalNotificationDateInterpretation:
              UILocalNotificationDateInterpretation.absoluteTime,
          matchDateTimeComponents: DateTimeComponents.time,
          payload: payload,
        );
      } catch (e) {
        // Sur certains appareils exact alarms nécessitent permission
        if (mounted) {
          addLog("Impossible de programmer le rappel $hour:${minute.toString().padLeft(2, '0')}: $e");
        }
      }
    }

    if (mounted) {
      addLog("📅 Rappels d'expiration programmés : 05:00 • 12:30 • 14:00 • 20:45 • 22:06");
    }
  }

  /// Envoie une notification à chaque palier de 100 Mo consommé
  Future<void> _checkAndNotify100MbThresholds(int previousBytes, int currentBytes) async {
    // Nombre de paliers de 100 Mo franchis
    final prevThreshold = previousBytes ~/ _threshold100Mo;
    final currThreshold = currentBytes ~/ _threshold100Mo;

    if (currThreshold <= prevThreshold) return;
    if (currThreshold <= lastNotified100MbThreshold) return;

    // Notifier pour chaque palier franchi (au cas où un gros delta saute plusieurs 100 Mo)
    for (int t = prevThreshold + 1; t <= currThreshold; t++) {
      if (t <= lastNotified100MbThreshold) continue;

      final consumedMb = t * 100;
      final p = await SharedPreferences.getInstance();
      final savedName = (p.getString('userName') ?? "").trim();
      final displayName = savedName.isEmpty ? "Utilisateur" : savedName;

      String remainingInfo = "";
      if (dataQuotaBytes != null && dataQuotaBytes! > 0) {
        final left = (dataQuotaBytes! - currentBytes).clamp(0, dataQuotaBytes!);
        remainingInfo = " Il vous reste ${formatBytes(left)}.";
      }

      final title = "XB TUNNEL • Consommation";
      final body =
          "Cher $displayName, vous venez de consommer $consumedMb Mo de données.$remainingInfo";

      await _showSystemNotification(
        id: 300 + (t % 100), // IDs distincts pour éviter les collisions
        title: title,
        body: body,
      );

      lastNotified100MbThreshold = t;
      await p.setInt('lastNotified100MbThreshold', t);

      if (mounted) {
        addLog("📊 Alerte ${consumedMb} Mo déclenchée pour $displayName");
        showSnack(body, orangeAccent);
      }
    }
  }

  void _showWelcomeDialog({bool canDismissForever = false}) {
    bool dontShowAgain = false;
    showDialog(
      context: context,
      barrierDismissible: true,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDialogState) => AlertDialog(
          backgroundColor: card,
          surfaceTintColor: Colors.transparent,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(24),
            side: BorderSide(color: border),
          ),
          contentPadding: const EdgeInsets.fromLTRB(24, 16, 24, 16),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                SizedBox(
                  width: double.infinity,
                  child: Stack(
                    alignment: Alignment.center,
                    children: [
                      const Padding(
                        padding: EdgeInsets.only(top: 8),
                        child: OrangeShield(size: 56, isGlowing: true),
                      ),
                      Positioned(
                        top: 0,
                        right: 0,
                        child: Tooltip(
                          message: "Fermer",
                          child: Material(
                            color: surface,
                            shape: CircleBorder(side: BorderSide(color: border)),
                            child: InkWell(
                              customBorder: const CircleBorder(),
                              onTap: () => Navigator.pop(ctx),
                              child: Padding(
                                padding: const EdgeInsets.all(7),
                                child: Icon(
                                  Icons.close_rounded,
                                  size: 18,
                                  color: text2,
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 14),
                Text(
                  "Bienvenue sur XB TUNNEL",
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    fontSize: 20,
                    fontWeight: FontWeight.w800,
                    color: text,
                    letterSpacing: -0.3,
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  "Client réseau chiffré • Propulsé par @kcorp-tech",
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                    color: orangeAccent,
                  ),
                ),
                const SizedBox(height: 16),
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.all(14),
                  decoration: BoxDecoration(
                    color: surface,
                    borderRadius: BorderRadius.circular(14),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        "Démarrage rapide",
                        style: TextStyle(
                          fontSize: 12.5,
                          fontWeight: FontWeight.w800,
                          color: text,
                        ),
                      ),
                      const SizedBox(height: 8),
                      Text(
                        "1. Envoyez votre ID appareil (OR-XXXX-XXXX) à l'administrateur pour activer votre accès.",
                        style: TextStyle(fontSize: 12.5, height: 1.4, color: text2),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        "2. Dès l'activation depuis le panel administrateur, votre profil se synchronise automatiquement.",
                        style: TextStyle(fontSize: 12.5, height: 1.4, color: text2),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        "3. Touchez le logo rond central pour démarrer. Glissez l'écran vers la gauche pour voir les logs.",
                        style: TextStyle(fontSize: 12.5, height: 1.4, color: text2),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 14),
                Row(
                  children: [
                    Expanded(
                      child: TextButton.icon(
                        onPressed: () async {
                          const url = "https://wa.me/237687960259";
                          final uri = Uri.parse(url);
                          try {
                            final launched = await launchUrl(
                              uri,
                              mode: LaunchMode.externalApplication,
                            );
                            if (!launched) {
                              await launchUrl(uri, mode: LaunchMode.platformDefault);
                            }
                          } catch (_) {
                            await Clipboard.setData(
                              const ClipboardData(text: "687960259"),
                            );
                            if (mounted) {
                              showSnack("Numéro DEV copié : 687960259", orangeAccent);
                            }
                          }
                        },
                        icon: const Icon(Icons.support_agent_rounded, size: 17, color: Color(0xFF059669)),
                        label: const Text(
                          "Support DEV",
                          style: TextStyle(
                            fontSize: 12.5,
                            fontWeight: FontWeight.w700,
                            color: Color(0xFF059669),
                          ),
                        ),
                        style: TextButton.styleFrom(
                          backgroundColor: const Color(0xFF10B981).withOpacity(0.10),
                          padding: const EdgeInsets.symmetric(vertical: 11),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(12),
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: TextButton.icon(
                        onPressed: () {
                          Navigator.pop(ctx);
                          _openWhatsAppGroup();
                        },
                        icon: const Icon(Icons.groups_rounded, size: 17, color: Color(0xFF059669)),
                        label: const Text(
                          "Communauté",
                          style: TextStyle(
                            fontSize: 12.5,
                            fontWeight: FontWeight.w700,
                            color: Color(0xFF059669),
                          ),
                        ),
                        style: TextButton.styleFrom(
                          backgroundColor: surface,
                          padding: const EdgeInsets.symmetric(vertical: 11),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(12),
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
                if (canDismissForever) ...[
                  const SizedBox(height: 10),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Checkbox(
                        value: dontShowAgain,
                        activeColor: orangeAccent,
                        onChanged: (v) {
                          setDialogState(() => dontShowAgain = v ?? false);
                        },
                      ),
                      Text(
                        "Ne plus afficher au démarrage",
                        style: TextStyle(fontSize: 11.5, color: text3),
                      ),
                    ],
                  ),
                ],
              ],
            ),
          ),
          actionsAlignment: MainAxisAlignment.center,
          actionsPadding: const EdgeInsets.fromLTRB(24, 0, 24, 20),
          actions: [
            SizedBox(
              width: double.infinity,
              child: ElevatedButton(
                onPressed: () async {
                  if (dontShowAgain) {
                    final p = await SharedPreferences.getInstance();
                    await p.setBool('orange_welcome_seen', true);
                  }
                  Navigator.pop(ctx);
                },
                style: ElevatedButton.styleFrom(
                  backgroundColor: orangeAccent,
                  foregroundColor: Colors.white,
                  elevation: 0,
                  padding: const EdgeInsets.symmetric(vertical: 13),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(14),
                  ),
                ),
                child: Text(
                  canDismissForever ? "Commencer" : "Fermer",
                  style: const TextStyle(fontSize: 14.5, fontWeight: FontWeight.w700),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  /// Crée ou charge l'ID unique de cette installation
  Future<void> _ensureInstallationId() async {
    final p = await SharedPreferences.getInstance();
    String? id = p.getString('installationId');
    if (id == null || id.isEmpty) {
      id = _generateInstallationId();
      await p.setString('installationId', id);
      addLog("Nouvel identifiant XB TUNNEL généré : $id");
    }
    if (mounted) {
      setState(() => installationId = id!);
    }
  }

  void showSnack(String msg, Color color) {
    ScaffoldMessenger.of(context).hideCurrentSnackBar();
    final isSuccess = color == green || color == greenDark;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Row(
          children: [
            Icon(
              isSuccess ? Icons.check_circle_rounded : Icons.info_outline_rounded,
              color: color,
              size: 20,
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Text(
                msg,
                style: TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w600,
                  color: isSuccess ? const Color(0xFFA7F3D0) : Colors.white,
                ),
              ),
            ),
          ],
        ),
        backgroundColor: isSuccess ? const Color(0xFF064E3B) : const Color(0xFF1E1E24),
        behavior: SnackBarBehavior.floating,
        margin: const EdgeInsets.all(16),
        duration: Duration(seconds: msg.length > 40 ? 4 : 2),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(14),
          side: BorderSide(color: color.withOpacity(0.45), width: 1),
        ),
      ),
    );
  }

  void addDataPoint(List<double> list, double value) {
    setState(() {
      list.add(value);
      if (list.length > maxGraphPoints) list.removeAt(0);
    });
  }

  Future<void> saveTrafficData() async {
    final p = await SharedPreferences.getInstance();
    await p.setInt('uploadTotal', uploadTotal);
    await p.setInt('downloadTotal', downloadTotal);
  }

  Future<void> loadTrafficData() async {
    try {
      final p = await SharedPreferences.getInstance();
      if (!mounted) return;
      setState(() {
        uploadTotal = p.getInt('uploadTotal') ?? 0;
        downloadTotal = p.getInt('downloadTotal') ?? 0;
        lastUpSession = uploadTotal;
        lastDownSession = downloadTotal;
      });
    } catch (_) {}
  }

  Future<void> loadSettingsData() async {
    try {
      final p = await SharedPreferences.getInstance();
      if (!mounted) return;
      setState(() {
        blockedApps = p.getStringList('blockedApps') ?? [];
        autoReconnect = p.getBool('autoReconnect') ?? true;
        killSwitch = p.getBool('killSwitch') ?? true;
        dnsServer = p.getString('dnsServer') ?? '1.1.1.1';
      });
    } catch (_) {}
  }

  String formatBytes(int bytes) {
    if (bytes < 1024) return "$bytes B";
    if (bytes < 1024 * 1024) return "${(bytes / 1024).toStringAsFixed(1)} KB";
    if (bytes < 1024 * 1024 * 1024) {
      return "${(bytes / 1024 / 1024).toStringAsFixed(2)} MB";
    }
    return "${(bytes / 1024 / 1024 / 1024).toStringAsFixed(2)} GB";
  }

  /// Clé de stockage pour le volume consommé d'un lien (usageKey)
  String _usageStorageKey(String key) => 'orange_usage_$key';

  Future<void> _saveConsumedBytes() async {
    if (usageKey == null || usageKey!.isEmpty) return;
    final p = await SharedPreferences.getInstance();
    await p.setInt(_usageStorageKey(usageKey!), consumedBytes);
  }

  Future<void> _loadConsumedBytes(String key) async {
    final p = await SharedPreferences.getInstance();
    final saved = p.getInt(_usageStorageKey(key)) ?? 0;
    // Aligner le dernier seuil notifié avec la conso déjà enregistrée
    // (évite de re-notifier les paliers déjà franchis)
    final existingThreshold = p.getInt('lastNotified100MbThreshold') ?? 0;
    final computedThreshold = saved ~/ _threshold100Mo;
    final syncedThreshold =
        existingThreshold > computedThreshold ? existingThreshold : computedThreshold;
    if (mounted) {
      setState(() {
        usageKey = key;
        consumedBytes = saved;
        lastNotified100MbThreshold = syncedThreshold;
      });
    }
  }

  /// Ratio 0.0 → 1.0 pour la barre de progression
  double get quotaProgress {
    if (dataQuotaBytes == null || dataQuotaBytes! <= 0) return 0.0;
    return (consumedBytes / dataQuotaBytes!).clamp(0.0, 1.0);
  }

  Future<void> initCore() async {
    addLog("Initialisation du moteur sécurisé...");
    try {
      await v2ray.initializeV2Ray().timeout(const Duration(seconds: 10));
      final v = await v2ray.getCoreVersion();
      addLog("Moteur sécurisé opérationnel (v$v)");
    } catch (e) {
      addLog("Initialisation différée : $e");
    }
  }

  Future<void> saveLockedConfig({
    required String name,
    required String mode,
    required String host,
    required String config,
    String? expireDate,
    int? quotaBytes,
    String? usageKeyParam,
  }) async {
    final p = await SharedPreferences.getInstance();
    await p.setBool('isLocked', true);
    await p.setString('lockedName', name);
    await p.setString('lockedMode', mode);
    await p.setString('lockedHost', host);
    await p.setString('lockedConfig', config);
    if (expireDate != null && expireDate.isNotEmpty) {
      await p.setString('lockedExpireDate', expireDate);
    } else {
      await p.remove('lockedExpireDate');
    }
    if (quotaBytes != null) {
      await p.setInt('lockedQuotaBytes', quotaBytes);
    } else {
      await p.remove('lockedQuotaBytes');
    }
    if (usageKeyParam != null && usageKeyParam.isNotEmpty) {
      await p.setString('lockedUsageKey', usageKeyParam);
    } else {
      await p.remove('lockedUsageKey');
    }
  }

  Future<void> _saveSelectedMode(String m) async {
    final p = await SharedPreferences.getInstance();
    await p.setString('selectedMode', m);
  }

  Future<void> loadSavedConfig() async {
    try {
      final p = await SharedPreferences.getInstance();
      if (!mounted) return;
      final savedMode = p.getString('selectedMode');
      if (p.getBool('isLocked') ?? false) {
        final expStr = p.getString('lockedExpireDate');
        final savedQuota = p.getInt('lockedQuotaBytes');
        final savedUsageKey = p.getString('lockedUsageKey');
        final storedLockedConfig = p.getString('lockedConfig');
        final resolvedMode = (storedLockedConfig != null &&
                VlessWsProxyConfig.isProxyUri(storedLockedConfig))
            ? kModeVlessWsProxy
            : (p.getString('lockedMode') ?? "VLESS / VMess");
        setState(() {
          isLocked = true;
          hasConfig = true;
          lockedName = p.getString('lockedName');
          profileName = lockedName ?? "Configuration Orange";
          modeSelectionne = resolvedMode;
          lockedHost = p.getString('lockedHost');
          lockedConfig = storedLockedConfig;
          lockedExpireDate = expStr != null ? DateTime.tryParse(expStr) : null;
          hostCtrl.text = "*******";
          configCtrl.text = "******** Configuration Sécurisée ********";
          detectedHost = "Chiffré & Verrouillé";
          detectedPath = "Protégé";
          detectedServer = "Serveur Privé";
          dataQuotaBytes = savedQuota;
          usageKey = savedUsageKey;
        });
        if (savedUsageKey != null && savedUsageKey.isNotEmpty) {
          await _loadConsumedBytes(savedUsageKey);
        }
        addLog("Profil verrouillé chargé : $profileName");
        return;
      }

      final raw = p.getString('savedConfig');
      final host = p.getString('savedHost');
      final pName = p.getString('savedProfileName');
      final srv = p.getString('savedServer');
      final pth = p.getString('savedPath');

      if (raw != null && raw.isNotEmpty && mounted) {
        final isProxy = VlessWsProxyConfig.isProxyUri(raw);
        setState(() {
          isLocked = false;
          hasConfig = true;
          modeSelectionne = isProxy
              ? kModeVlessWsProxy
              : (savedMode != null && modes.contains(savedMode)
                  ? savedMode
                  : "VLESS / VMess");
          configCtrl.text = raw;
          hostCtrl.text = host ?? "";
          profileName = pName ?? "Profil XB TUNNEL";
          detectedHost = host ?? "";
          detectedPath = pth ?? "/";
          detectedServer = srv ?? "";
        });
      } else if (savedMode != null && modes.contains(savedMode) && mounted) {
        setState(() {
          modeSelectionne = savedMode;
        });
      }
    } catch (e) {
      addLog("Chargement config ignoré : $e");
    }
  }

  Future<void> _persistNormalConfig({
    required String raw,
    required String host,
    required String name,
    required String server,
    required String path,
  }) async {
    final p = await SharedPreferences.getInstance();
    await p.setBool('isLocked', false);
    await p.setString('savedConfig', raw);
    await p.setString('savedHost', host);
    await p.setString('savedProfileName', name);
    await p.setString('savedServer', server);
    await p.setString('savedPath', path);
  }

  void addLog(String msg) {
    String safe = msg;
    // Masquer Host
    if (lockedHost != null && lockedHost!.isNotEmpty) {
      safe = safe.replaceAll(lockedHost!, "*******");
    }
    if (hostCtrl.text.isNotEmpty && hostCtrl.text != "*******") {
      safe = safe.replaceAll(hostCtrl.text, "*******");
    }
    // Masquer Path (détecté ou connu)
    if (detectedPath.isNotEmpty &&
        detectedPath != "/" &&
        detectedPath != "Protégé" &&
        detectedPath != "Personnalisé") {
      safe = safe.replaceAll(detectedPath, "*******");
    }
    // Masquer aussi les patterns Path=... courants
    safe = safe.replaceAllMapped(
      RegExp(r'Path=[^\s,]+', caseSensitive: false),
      (_) => 'Path=*******',
    );
    final t = DateTime.now().toString().substring(11, 19);
    setState(() => logs.add("[$t] $safe"));
  }

  String get notificationName {
    return "XB TUNNEL";
  }

  /// Normalise n'importe quel UUID / ID VLESS
  String _normalizeUuid(String rawId) {
    String id = rawId.trim();
    for (int i = 0; i < 3; i++) {
      try {
        final decoded = Uri.decodeComponent(id);
        if (decoded == id) break;
        id = decoded;
      } catch (_) {
        break;
      }
    }
    return id.trim();
  }

  /// Analyse sûre d'un lien VLESS (supporte @ dans path=%2F@... et #@TAG, SNI != Host)
  Map<String, String>? _parseVlessDetails(String rawUrl) {
    final trimmed = rawUrl.trim();
    if (!trimmed.toLowerCase().startsWith("vless://")) return null;
    try {
      final body = trimmed.substring("vless://".length);
      final hashIdx = body.indexOf('#');
      final beforeHash = hashIdx >= 0 ? body.substring(0, hashIdx) : body;
      final rawHash = hashIdx >= 0 ? body.substring(hashIdx + 1) : '';

      final qIdx = beforeHash.indexOf('?');
      final authority = qIdx >= 0 ? beforeHash.substring(0, qIdx) : beforeHash;
      final rawQuery = qIdx >= 0 ? beforeHash.substring(qIdx + 1) : '';

      final atIdx = authority.lastIndexOf('@');
      if (atIdx < 0) return null;

      final uuid = _normalizeUuid(authority.substring(0, atIdx));
      final hostPort = authority.substring(atIdx + 1).replaceAll(RegExp(r'/+$'), '').trim();
      if (uuid.isEmpty || hostPort.isEmpty) return null;

      String server = hostPort;
      String port = '443';
      if (hostPort.startsWith('[')) {
        final closeIdx = hostPort.indexOf(']');
        if (closeIdx < 0) return null;
        server = hostPort.substring(1, closeIdx);
        final rest = hostPort.substring(closeIdx + 1);
        if (rest.startsWith(':') && rest.length > 1) {
          port = rest.substring(1);
        }
      } else {
        final colonIdx = hostPort.lastIndexOf(':');
        if (colonIdx > 0) {
          server = hostPort.substring(0, colonIdx).trim();
          final candidate = hostPort.substring(colonIdx + 1).trim();
          if (RegExp(r'^\d+$').hasMatch(candidate)) {
            port = candidate;
          }
        }
      }

      final params = <String, String>{};
      if (rawQuery.isNotEmpty) {
        for (final pair in rawQuery.split('&')) {
          if (pair.isEmpty) continue;
          final eqIdx = pair.indexOf('=');
          final k = (eqIdx >= 0 ? pair.substring(0, eqIdx) : pair).trim().toLowerCase();
          final v = eqIdx >= 0 ? pair.substring(eqIdx + 1) : '';
          if (k.isNotEmpty) params[k] = v;
        }
      }

      final rawHostParam = params['host'] != null ? _normalizeUuid(params['host']!) : '';
      final lowerHostParam = rawHostParam.toLowerCase();
      final isPlaceholder = lowerHostParam == 'votre-host.domaine.com' ||
          lowerHostParam.contains('mon host ici') ||
          lowerHostParam.contains('{{host}}');
      final cleanHostParam = isPlaceholder ? '' : rawHostParam;
      final sni = params['sni'] != null ? _normalizeUuid(params['sni']!) : '';
      final path = params['path'] != null ? _normalizeUuid(params['path']!) : '/';
      final type = (params['type'] ?? 'ws').toLowerCase();
      final security = (params['security'] ?? 'tls').toLowerCase();
      final encryption = (params['encryption'] ?? 'none').toLowerCase();
      final flow = params['flow'] != null ? _normalizeUuid(params['flow']!) : '';
      final fp = params['fp'] != null ? _normalizeUuid(params['fp']!) : '';
      final alpn = params['alpn'] != null ? _normalizeUuid(params['alpn']!) : '';
      final rawAllowInsecure = (params['allowinsecure'] ?? '').toLowerCase();
      final isFrontedSni = security == 'tls' &&
          sni.isNotEmpty &&
          sni.toLowerCase() != server.toLowerCase();
      final allowInsecure = rawAllowInsecure == '1' ||
          rawAllowInsecure == 'true' ||
          (rawAllowInsecure.isEmpty && isFrontedSni);
      final name = rawHash.isNotEmpty ? _normalizeUuid(rawHash) : 'Orange VLESS Profil';

      return {
        'uuid': uuid,
        'server': server,
        'port': port,
        'host': cleanHostParam.isNotEmpty ? cleanHostParam : (sni.isNotEmpty ? sni : server),
        'hostExplicit': cleanHostParam,
        'sni': sni,
        'path': path.isNotEmpty ? path : '/',
        'type': type,
        'security': security,
        'encryption': encryption,
        'flow': flow,
        'fp': fp,
        'alpn': alpn,
        'allowInsecure': allowInsecure ? 'true' : 'false',
        'name': name,
      };
    } catch (_) {
      return null;
    }
  }

  Future<void> _verifyTunnelConnectivity() async {
    try {
      await Future.delayed(const Duration(seconds: 2));
      if (!mounted || !estConnecte) return;
      final sw = Stopwatch()..start();
      final resp = await http
          .get(Uri.parse('https://cp.cloudflare.com/generate_204'))
          .timeout(const Duration(seconds: 6));
      sw.stop();
      if (!mounted || !estConnecte) return;
      if (resp.statusCode == 204 || resp.statusCode == 200) {
        _v2rayConsecutiveHealthFailures = 0;
        addLog("✓ Trafic Internet vérifié (${sw.elapsedMilliseconds} ms)");
      } else {
        addLog("⚠️ Tunnel local actif mais réponse HTTP ${resp.statusCode} (vérifiez Host/SNI/Path)");
      }
    } catch (_) {
      if (mounted && estConnecte) {
        addLog("⚠️ Connecté localement mais aucun trafic ne passe (vérifiez Host, SNI, Path ou UUID)");
      }
    }
  }

  /// Surveillance continue pour le mode VLESS / VMess (auto-reconnexion si le
  /// tunnel se fige silencieusement lors d'un changement Wi-Fi ↔ 4G/5G).
  void _startV2RayHealthMonitor() {
    _stopV2RayHealthMonitor();
    _v2rayConsecutiveHealthFailures = 0;
    _v2rayHealthTimer = Timer.periodic(const Duration(seconds: 20), (_) {
      if (!mounted || !estConnecte || !_userWantsConnected || _isVlessWsProxyMode) {
        return;
      }
      unawaited(_runSingleV2RayHealthCheck());
    });
  }

  void _stopV2RayHealthMonitor() {
    _v2rayHealthTimer?.cancel();
    _v2rayHealthTimer = null;
    _v2rayHealthInFlight = false;
    _v2rayConsecutiveHealthFailures = 0;
  }

  Future<void> _runSingleV2RayHealthCheck() async {
    if (_v2rayHealthInFlight || !mounted || !estConnecte) return;
    _v2rayHealthInFlight = true;
    try {
      final resp = await http
          .get(Uri.parse('http://connectivitycheck.gstatic.com/generate_204'))
          .timeout(const Duration(seconds: 5));
      if (resp.statusCode == 204 || resp.statusCode == 200) {
        _v2rayConsecutiveHealthFailures = 0;
      } else {
        _v2rayConsecutiveHealthFailures++;
      }
    } catch (_) {
      _v2rayConsecutiveHealthFailures++;
    } finally {
      _v2rayHealthInFlight = false;
    }

    if (mounted &&
        estConnecte &&
        _userWantsConnected &&
        autoReconnect &&
        _v2rayConsecutiveHealthFailures >= 3) {
      _v2rayConsecutiveHealthFailures = 0;
      _handleUnexpectedTunnelLoss(
        "Tunnel sans réponse (3 échecs) — reconnexion automatique...",
        forceRestart: true,
      );
    }
  }

  void _cancelReconnectTimer() {
    _reconnectTimer?.cancel();
    _reconnectTimer = null;
  }

  /// Applique les optimisations vitesse type DarkTunnel sur toute config Xray :
  /// buffers 512 KB, TCP NoDelay/FastOpen/KeepAlive, blocage QUIC (UDP 443),
  /// DNS chiffré avec cache IPv4, routing AsIs sans double résolution DNS,
  /// ALPN http/1.1 par défaut pour WebSocket TLS.
  void _applyXraySpeedOptimizations(
    Map<String, dynamic> json, {
    String? serverHost,
    String? network,
  }) {
    // 1. Log léger pour éviter la latence I/O sur Android
    json['log'] = {'loglevel': 'warning'};

    // 2. Policy haute vitesse (buffers 512 KB comme DarkTunnel)
    json['policy'] = {
      'levels': {
        '0': {
          'handshake': 8,
          'connIdle': 300,
          'uplinkOnly': 2,
          'downlinkOnly': 5,
          'bufferSize': 512,
        },
      },
    };

    // 3. DNS rapide IPv4 avec cache actif (respecte le DNS choisi dans Paramètres)
    final dnsList = <String>[
      if (dnsServer.trim().isNotEmpty) dnsServer.trim(),
      '1.1.1.1',
      '8.8.8.8',
    ].toSet().toList();
    json['dns'] = {
      'queryStrategy': 'UseIPv4',
      'disableCache': false,
      'servers': dnsList,
    };

    // 4. Optimisation des outbounds (sockopt TCP NoDelay/FastOpen + ALPN WS)
    if (json['outbounds'] is List) {
      final outbounds = json['outbounds'] as List;
      bool hasDirect = false;
      bool hasBlock = false;
      for (final ob in outbounds) {
        if (ob is! Map) continue;
        final tag = ob['tag']?.toString() ?? '';
        final proto = ob['protocol']?.toString() ?? '';
        if (tag == 'direct' || proto == 'freedom') {
          hasDirect = true;
          ob['tag'] = tag.isEmpty ? 'direct' : tag;
          ob['settings'] = {'domainStrategy': 'UseIPv4'};
        } else if (tag == 'block' || proto == 'blackhole') {
          hasBlock = true;
          ob['tag'] = tag.isEmpty ? 'block' : tag;
        }
      }
      if (!hasDirect) {
        outbounds.add({
          'tag': 'direct',
          'protocol': 'freedom',
          'settings': {'domainStrategy': 'UseIPv4'},
        });
      }
      if (!hasBlock) {
        outbounds.add({
          'tag': 'block',
          'protocol': 'blackhole',
          'settings': {},
        });
      }

      if (outbounds.isNotEmpty && outbounds[0] is Map) {
        final primary = outbounds[0] as Map;
        final stream = Map<String, dynamic>.from(
          (primary['streamSettings'] as Map?) ?? {},
        );
        final sockopt = Map<String, dynamic>.from(
          (stream['sockopt'] as Map?) ?? {},
        );
        sockopt['tcpNoDelay'] = true;
        sockopt['tcpKeepAliveInterval'] = 15;
        sockopt['tcpFastOpen'] = true;
        stream['sockopt'] = sockopt;

        final effectiveNet =
            (network ?? stream['network'] ?? 'ws').toString().toLowerCase();
        final sec = (stream['security'] ?? '').toString().toLowerCase();
        if (effectiveNet == 'ws' && sec == 'tls') {
          final tls = Map<String, dynamic>.from(
            (stream['tlsSettings'] as Map?) ?? {},
          );
          if (tls['alpn'] == null ||
              (tls['alpn'] is List && (tls['alpn'] as List).isEmpty)) {
            tls['alpn'] = ['http/1.1'];
          }
          stream['tlsSettings'] = tls;
        }
        primary['streamSettings'] = stream;
      }
    }

    // 5. Sniffing routeOnly pour éviter la réécriture DNS inutile
    if (json['inbounds'] is List) {
      for (final ib in (json['inbounds'] as List)) {
        if (ib is Map && ib['protocol']?.toString() == 'socks') {
          final settings = Map<String, dynamic>.from(
            (ib['settings'] as Map?) ?? {},
          );
          settings['auth'] = settings['auth'] ?? 'noauth';
          settings['udp'] = true;
          ib['settings'] = settings;
          ib['sniffing'] = {
            'enabled': true,
            'destOverride': ['http', 'tls', 'quic'],
            'routeOnly': true,
          };
        }
      }
    }

    // 6. Routing AsIs + blocage UDP 443 (QUIC) pour chargement instantané
    //    (force Chrome/YouTube/TikTok sur TCP/HTTPS ultra-rapide via VLESS).
    final directIps = <String>[
      '127.0.0.0/8',
      '10.0.0.0/8',
      '172.16.0.0/12',
      '192.168.0.0/16',
      '::1/128',
    ];
    final cleanSrv = serverHost?.trim();
    if (cleanSrv != null && cleanSrv.isNotEmpty) {
      final parsedIp = InternetAddress.tryParse(cleanSrv);
      if (parsedIp != null) {
        final suffix =
            parsedIp.type == InternetAddressType.IPv6 ? '/128' : '/32';
        final cidr = '${parsedIp.address}$suffix';
        if (!directIps.contains(cidr)) directIps.add(cidr);
      }
    }
    json['routing'] = {
      'domainStrategy': 'AsIs',
      'rules': [
        {
          'type': 'field',
          'network': 'udp',
          'port': '443',
          'outboundTag': 'block',
        },
        {
          'type': 'field',
          'ip': directIps,
          'outboundTag': 'direct',
        },
      ],
    };
  }

  /// Construit un JSON Xray VLESS complet de secours si parseFromURL échoue
  Map<String, dynamic> _buildFallbackVlessJson(
    Map<String, String> v,
    String overrideHost,
  ) {
    final effectiveHost = overrideHost.isNotEmpty ? overrideHost : (v['host'] ?? '');
    final security = v['security'] ?? 'tls';
    final network = v['type'] ?? 'ws';
    final sni = (v['sni'] ?? '').isNotEmpty ? v['sni']! : effectiveHost;
    final portInt = int.tryParse(v['port'] ?? '443') ?? 443;

    final streamSettings = <String, dynamic>{
      'network': network,
      'security': security,
    };

    if (security == 'tls') {
      final tlsSettings = <String, dynamic>{
        'serverName': sni,
        'allowInsecure': v['allowInsecure'] == 'true',
      };
      if ((v['fp'] ?? '').isNotEmpty) {
        tlsSettings['fingerprint'] = v['fp']!;
      }
      if ((v['alpn'] ?? '').isNotEmpty) {
        tlsSettings['alpn'] = v['alpn']!
            .split(',')
            .map((e) => e.trim())
            .where((e) => e.isNotEmpty)
            .toList();
      }
      streamSettings['tlsSettings'] = tlsSettings;
    }

    if (network == 'ws') {
      streamSettings['wsSettings'] = {
        'path': v['path'] ?? '/',
        'headers': effectiveHost.isNotEmpty ? {'Host': effectiveHost} : {},
      };
    } else if (network == 'http' || network == 'h2') {
      streamSettings['httpSettings'] = {
        'path': v['path'] ?? '/',
        'host': effectiveHost.isNotEmpty ? [effectiveHost] : [],
      };
    }

    return {
      'dns': {
        'servers': ['1.1.1.1', '8.8.8.8'],
      },
      'inbounds': [
        {
          'tag': 'socks',
          'port': 10808,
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
          'port': 10809,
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
                'address': v['server'] ?? '',
                'port': portInt,
                'users': [
                  {
                    'id': v['uuid'] ?? '',
                    'encryption': v['encryption'] ?? 'none',
                  },
                ],
              },
            ],
          },
          'streamSettings': streamSettings,
        },
        {'tag': 'direct', 'protocol': 'freedom'},
        {'tag': 'block', 'protocol': 'blackhole'},
      ],
    };
  }

  /// Moteur V2Ray - Construit la configuration Xray
  String? buildFinalConfig(String raw, String host) {
    try {
      final trimmedRaw = raw.trim();
      if (trimmedRaw.startsWith("{")) {
        addLog("Configuration JSON détectée");
        return trimmedRaw;
      }
      final lowerRaw = trimmedRaw.toLowerCase();
      if (!lowerRaw.startsWith("vless://") &&
          !lowerRaw.startsWith("vmess://") &&
          !lowerRaw.startsWith("trojan://")) {
        return null;
      }

      addLog("Génération de la configuration sécurisée...");
      final vlessDetails =
          lowerRaw.startsWith("vless://") ? _parseVlessDetails(trimmedRaw) : null;

      Map<String, dynamic> json;
      try {
        final parser = FlutterV2ray.parseFromURL(trimmedRaw);
        final full = parser.getFullConfiguration();
        json = jsonDecode(full);
      } catch (parseErr) {
        if (vlessDetails != null) {
          addLog("Analyse avancée activée");
          json = _buildFallbackVlessJson(vlessDetails, host);
        } else {
          rethrow;
        }
      }

      if (json["outbounds"] != null && json["outbounds"].isNotEmpty) {
        final outbound = json["outbounds"][0];
        final settings = outbound["settings"];

        if (settings != null &&
            settings["vnext"] != null &&
            settings["vnext"].isNotEmpty) {
          if (vlessDetails != null) {
            settings["vnext"][0]["address"] = vlessDetails["server"];
            settings["vnext"][0]["port"] =
                int.tryParse(vlessDetails["port"] ?? "443") ?? 443;
          }
          final users = settings["vnext"][0]["users"];
          if (users != null && users.isNotEmpty) {
            final originalId =
                vlessDetails?["uuid"] ?? users[0]["id"]?.toString() ?? "";
            final normalized = _normalizeUuid(originalId);
            users[0]["id"] = normalized;
            if (vlessDetails != null &&
                (vlessDetails["encryption"] ?? "").isNotEmpty) {
              users[0]["encryption"] = vlessDetails["encryption"];
            }
            final preview = normalized.length > 8
                ? "${normalized.substring(0, 5)}****"
                : "****";
            addLog("UUID validé : $preview");
          }
        }

        if (settings != null &&
            settings["servers"] != null &&
            settings["servers"].isNotEmpty) {
          final server = settings["servers"][0];
          if (server["password"] != null) {
            server["password"] = _normalizeUuid(server["password"].toString());
          }
        }
      }

      final cleanOverrideHost = () {
        final h = host.trim();
        final hl = h.toLowerCase();
        if (hl == 'votre-host.domaine.com' ||
            hl.contains('mon host ici') ||
            hl.contains('{{host}}')) {
          return '';
        }
        return h;
      }();

      final effectiveHost = cleanOverrideHost.isNotEmpty
          ? cleanOverrideHost
          : (vlessDetails?["host"] ?? "");

      if (json["outbounds"] != null && json["outbounds"].isNotEmpty) {
        final outbound = json["outbounds"][0];
        final stream = Map<String, dynamic>.from(
          (outbound["streamSettings"] as Map?) ?? {},
        );
        final network = (stream["network"] ?? "ws").toString().toLowerCase();

        if (vlessDetails != null) {
          if ((vlessDetails["type"] ?? "").isNotEmpty) {
            stream["network"] = vlessDetails["type"];
          }
          if ((vlessDetails["security"] ?? "").isNotEmpty) {
            stream["security"] = vlessDetails["security"];
          }
          if (vlessDetails["security"] == "tls") {
            final tls = Map<String, dynamic>.from(
              (stream["tlsSettings"] as Map?) ?? {},
            );
            final sniVal = vlessDetails["sni"] ?? "";
            if (sniVal.isNotEmpty) {
              tls["serverName"] = sniVal;
            }
            if ((vlessDetails["fp"] ?? "").isNotEmpty) {
              tls["fingerprint"] = vlessDetails["fp"];
            }
            if ((vlessDetails["alpn"] ?? "").isNotEmpty) {
              tls["alpn"] = vlessDetails["alpn"]!
                  .split(',')
                  .map((e) => e.trim())
                  .where((e) => e.isNotEmpty)
                  .toList();
            }
            if (vlessDetails["allowInsecure"] == "true") {
              tls["allowInsecure"] = true;
              addLog("TLS allowInsecure activé (SNI ≠ serveur)");
            }
            stream["tlsSettings"] = tls;
          }
          final flowVal = vlessDetails["flow"] ?? "";
          if (flowVal.isNotEmpty &&
              outbound["settings"] is Map &&
              outbound["settings"]["vnext"] is List &&
              outbound["settings"]["vnext"].isNotEmpty &&
              outbound["settings"]["vnext"][0]["users"] is List &&
              outbound["settings"]["vnext"][0]["users"].isNotEmpty) {
            outbound["settings"]["vnext"][0]["users"][0]["flow"] = flowVal;
          }
        }

        final effectiveNetwork = (stream["network"] ?? network).toString().toLowerCase();
        if (effectiveNetwork == "ws") {
          final ws = Map<String, dynamic>.from(
            (stream["wsSettings"] as Map?) ?? {},
          );
          final parsedPath = vlessDetails?["path"];
          if (parsedPath != null && parsedPath.isNotEmpty) {
            ws["path"] = parsedPath;
          } else if (ws["path"] != null) {
            ws["path"] = _normalizeUuid(ws["path"].toString());
          } else {
            ws["path"] = "/";
          }
          final headers = Map<String, dynamic>.from(
            (ws["headers"] as Map?) ?? {},
          );
          if (effectiveHost.isNotEmpty) {
            headers["Host"] = effectiveHost;
            addLog("Host injecté : *******");
          }
          ws["headers"] = headers;
          stream["wsSettings"] = ws;
        } else if (effectiveNetwork == "http" || effectiveNetwork == "h2") {
          final httpCfg = Map<String, dynamic>.from(
            (stream["httpSettings"] as Map?) ?? {},
          );
          if (effectiveHost.isNotEmpty) {
            httpCfg["host"] = [effectiveHost];
            addLog("Host HTTP injecté : *******");
          }
          if ((vlessDetails?["path"] ?? "").isNotEmpty) {
            httpCfg["path"] = vlessDetails!["path"];
          }
          stream["httpSettings"] = httpCfg;
        }
        outbound["streamSettings"] = stream;
      }

      // S'assurer que l'inbound HTTP local existe sans collision de port pour le relais Hotspot
      if (json["inbounds"] is List) {
        final inbounds = json["inbounds"] as List;
        int httpPort = 10809;
        int socksPort = 10808;
        bool hasHttp = false;
        final usedPorts = <int>{};
        for (final ib in inbounds) {
          if (ib is Map) {
            final proto = ib["protocol"]?.toString();
            final port = int.tryParse(ib["port"]?.toString() ?? "");
            if (port != null) usedPorts.add(port);
            if (proto == "http" && port != null) {
              hasHttp = true;
              httpPort = port;
            } else if (proto == "socks" && port != null) {
              socksPort = port;
              if (ib["sniffing"] is! Map) {
                ib["sniffing"] = {
                  "enabled": true,
                  "destOverride": ["http", "tls", "quic"],
                };
              }
            }
          }
        }
        if (!hasHttp) {
          while (usedPorts.contains(httpPort)) {
            httpPort++;
          }
          inbounds.add({
            "tag": "http-hotspot",
            "port": httpPort,
            "listen": "127.0.0.1",
            "protocol": "http",
            "settings": {"allowTransparent": false}
          });
        }
        HotspotProxyService.instance.setUpstreamPorts(
          httpPort: httpPort,
          socksPort: socksPort,
        );
      }

      // Appliquer toutes les optimisations de vitesse Xray (buffers, sockopt,
      // blocage QUIC UDP 443, DNS IPv4 en cache, ALPN http/1.1 pour WS).
      String? resolvedServerAddr = vlessDetails?['server'];
      String? resolvedNetwork = vlessDetails?['type'];
      if (json['outbounds'] is List && (json['outbounds'] as List).isNotEmpty) {
        final ob0 = (json['outbounds'] as List)[0];
        if (ob0 is Map) {
          final st = ob0['streamSettings'];
          if (st is Map && resolvedNetwork == null) {
            resolvedNetwork = st['network']?.toString();
          }
          final setts = ob0['settings'];
          if (resolvedServerAddr == null && setts is Map) {
            if (setts['vnext'] is List && (setts['vnext'] as List).isNotEmpty) {
              resolvedServerAddr =
                  (setts['vnext'] as List)[0]['address']?.toString();
            } else if (setts['servers'] is List &&
                (setts['servers'] as List).isNotEmpty) {
              resolvedServerAddr =
                  (setts['servers'] as List)[0]['address']?.toString();
            }
          }
        }
      }
      _applyXraySpeedOptimizations(
        json,
        serverHost: resolvedServerAddr,
        network: resolvedNetwork,
      );

      return jsonEncode(json);
    } catch (e) {
      addLog("Erreur core: $e");
      return null;
    }
  }

  Future<List<String>> _getEffectiveProxyBlockedApps() async {
    final effectiveBlockedApps = List<String>.from(blockedApps);
    String pkg = _cachedPackageName ?? '';
    if (pkg.isEmpty) {
      try {
        final info = await PackageInfo.fromPlatform();
        pkg = info.packageName;
        if (pkg.isNotEmpty) _cachedPackageName = pkg;
      } catch (_) {
        pkg = 'com.kco4p.kco4p_vpn';
      }
    }
    if (pkg.isNotEmpty && !effectiveBlockedApps.contains(pkg)) {
      effectiveBlockedApps.add(pkg);
    }
    return effectiveBlockedApps;
  }

  void _handleUnexpectedTunnelLoss(String reason, {bool forceRestart = false}) {
    if (!mounted || !_userWantsConnected || !autoReconnect) return;
    if (_isPanelSuspended || isQuotaExhausted) return;
    if (lockedExpireDate != null && DateTime.now().isAfter(lockedExpireDate!)) {
      return;
    }
    unawaited(
      _scheduleAutoReconnect(
        reason: reason,
        forceStopFirst: forceRestart,
        immediate: forceRestart,
      ),
    );
  }

  Future<void> _scheduleAutoReconnect({
    required String reason,
    bool forceStopFirst = false,
    bool immediate = false,
    bool isSilentInitialRetry = false,
  }) async {
    if (!mounted || !_userWantsConnected) return;
    if (_isPanelSuspended || isQuotaExhausted) {
      _userWantsConnected = false;
      _cancelReconnectTimer();
      return;
    }
    if (lockedExpireDate != null && DateTime.now().isAfter(lockedExpireDate!)) {
      _userWantsConnected = false;
      _cancelReconnectTimer();
      return;
    }

    final raw = isLocked ? (lockedConfig ?? "") : configCtrl.text.trim();
    final host = isLocked ? (lockedHost ?? "") : hostCtrl.text.trim();
    final isProxyUri = VlessWsProxyConfig.isProxyUri(raw);
    final inSilentMode = _isVlessWsProxyMode || isProxyUri;

    // Sur le démarrage du mode Silent Tunnel (Proxy -> Target), on réessaie
    // TOUJOURS jusqu'à connexion établie (même sans action manuelle).
    if (!inSilentMode && !autoReconnect) return;
    if (_connectAttemptInFlight && !forceStopFirst) return;
    if (_reconnectTimer != null && !immediate) return;

    _cancelReconnectTimer();
    if (forceStopFirst) {
      _startingV2RayUntil = DateTime.now().add(const Duration(seconds: 6));
      _stopV2RayHealthMonitor();
      try {
        await VlessWsProxyService.instance.stop();
      } catch (_) {}
      try {
        await v2ray.stopV2Ray();
      } catch (_) {}
    }

    if (!mounted || !_userWantsConnected) return;

    _reconnectAttempts++;
    const delaysMs = [1000, 1500, 2000, 3000, 5000];
    final delayMs = immediate
        ? 400
        : delaysMs[(_reconnectAttempts - 1).clamp(0, delaysMs.length - 1)];

    final label = isSilentInitialRetry || inSilentMode
        ? "TENTATIVE #$_reconnectAttempts..."
        : "RECONNEXION #$_reconnectAttempts...";

    setState(() {
      _isReconnecting = true;
      enCours = true;
      estConnecte = false;
      statut = label;
    });
    _rotateController.repeat();
    _electricController.repeat();
    addLog(
      "$reason (tentative #$_reconnectAttempts dans ${(delayMs / 1000).toStringAsFixed(1)}s)",
    );

    _reconnectTimer = Timer(Duration(milliseconds: delayMs), () {
      _reconnectTimer = null;
      if (!mounted || !_userWantsConnected) return;
      if (inSilentMode) {
        final proxyCfg = VlessWsProxyConfig.fromUri(raw);
        if (proxyCfg != null && proxyCfg.validate() == null) {
          unawaited(_connectVlessWsProxy(proxyCfg: proxyCfg, isRetry: true));
        } else {
          _userWantsConnected = false;
          setState(() {
            enCours = false;
            estConnecte = false;
            _isReconnecting = false;
            statut = "CONFIG INVALIDE";
          });
          _rotateController.stop();
          _electricController.stop();
        }
      } else {
        unawaited(_connectV2Ray(raw: raw, host: host, isRetry: true));
      }
    });
  }

  Future<void> _connectVlessWsProxy({
    required VlessWsProxyConfig proxyCfg,
    bool isRetry = false,
  }) async {
    if (!mounted || !_userWantsConnected || _connectAttemptInFlight) return;
    _connectAttemptInFlight = true;

    if (!isRetry) {
      _reconnectAttempts = 0;
      setState(() {
        enCours = true;
        estConnecte = false;
        _isReconnecting = false;
        statut = "CONNEXION...";
      });
      _rotateController.repeat();
      _electricController.repeat();
    } else {
      setState(() {
        enCours = true;
        estConnecte = false;
        statut = "TENTATIVE #$_reconnectAttempts...";
      });
      _rotateController.repeat();
      _electricController.repeat();
    }

    try {
      if (!isRetry) {
        final ok = await v2ray.requestPermission();
        if (!ok) {
          _userWantsConnected = false;
          _cancelReconnectTimer();
          addLog("Permission VPN refusée par l'utilisateur");
          setState(() {
            enCours = false;
            _isReconnecting = false;
            statut = "PERMISSION REFUSÉE";
          });
          _rotateController.stop();
          _electricController.stop();
          return;
        }
      }

      if (!mounted || !_userWantsConnected) return;

      final xrayJson = await VlessWsProxyService.instance.prepareAndStart(
        config: proxyCfg,
        onLog: addLog,
        onConnectionLost: (reason) =>
            _handleUnexpectedTunnelLoss(reason, forceRestart: true),
        dnsServer: dnsServer,
        connectTimeout: const Duration(seconds: 8),
      );
      if (!mounted || !_userWantsConnected) {
        await VlessWsProxyService.instance.stop();
        return;
      }

      HotspotProxyService.instance.setUpstreamPorts(
        httpPort: VlessWsProxyService.instance.localHttpPort,
        socksPort: VlessWsProxyService.instance.localSocksPort,
      );

      final effectiveBlockedApps = await _getEffectiveProxyBlockedApps();
      if (!mounted || !_userWantsConnected) {
        await VlessWsProxyService.instance.stop();
        return;
      }

      _startingV2RayUntil = DateTime.now().add(const Duration(seconds: 12));
      await v2ray.startV2Ray(
        remark: notificationName,
        config: xrayJson,
        blockedApps: effectiveBlockedApps,
      );
    } catch (e) {
      _startingV2RayUntil = null;
      await VlessWsProxyService.instance.stop();
      if (!mounted || !_userWantsConnected) return;
      // Silent Tunnel : continue de réessayer automatiquement jusqu'à
      // ce que la connexion soit établie (ou que l'utilisateur arrête).
      _connectAttemptInFlight = false;
      unawaited(
        _scheduleAutoReconnect(
          reason: "Échec Silent Tunnel : $e",
          isSilentInitialRetry: true,
        ),
      );
    } finally {
      _connectAttemptInFlight = false;
    }
  }

  Future<void> _connectV2Ray({
    required String raw,
    required String host,
    bool isRetry = false,
  }) async {
    if (!mounted || !_userWantsConnected || _connectAttemptInFlight) return;
    _connectAttemptInFlight = true;

    final config = buildFinalConfig(raw, host);
    if (config == null) {
      _connectAttemptInFlight = false;
      _userWantsConnected = false;
      _cancelReconnectTimer();
      setState(() {
        statut = "CONFIG INVALIDE";
        enCours = false;
        estConnecte = false;
        _isReconnecting = false;
      });
      _rotateController.stop();
      _electricController.stop();
      addLog("Configuration invalide");
      showSnack("Format de configuration invalide", red);
      return;
    }

    setState(() {
      enCours = true;
      estConnecte = false;
      statut = isRetry ? "RECONNEXION #$_reconnectAttempts..." : "CONNEXION...";
    });
    _rotateController.repeat();
    _electricController.repeat();
    if (!isRetry) {
      _reconnectAttempts = 0;
      addLog("Lancement XB TUNNEL...");
    }

    try {
      if (!isRetry) {
        final ok = await v2ray.requestPermission();
        if (!ok) {
          _userWantsConnected = false;
          _cancelReconnectTimer();
          addLog("Permission VPN refusée par l'utilisateur");
          setState(() {
            enCours = false;
            _isReconnecting = false;
            statut = "PERMISSION REFUSÉE";
          });
          _rotateController.stop();
          _electricController.stop();
          return;
        }
      }
      if (!mounted || !_userWantsConnected) return;
      addLog("Activation du tunnel sécurisé...");
      _startingV2RayUntil = DateTime.now().add(const Duration(seconds: 10));
      await v2ray.startV2Ray(
        remark: notificationName,
        config: config,
        blockedApps: blockedApps,
      );
    } catch (e) {
      _startingV2RayUntil = null;
      if (!mounted || !_userWantsConnected) return;
      _connectAttemptInFlight = false;
      if (autoReconnect) {
        unawaited(
          _scheduleAutoReconnect(
            reason: "Échec V2Ray : $e",
          ),
        );
      } else {
        _userWantsConnected = false;
        addLog("Échec: $e");
        setState(() {
          enCours = false;
          estConnecte = false;
          _isReconnecting = false;
          statut = "ÉCHEC DE CONNEXION";
        });
        _rotateController.stop();
        _electricController.stop();
        showSnack("Erreur lors du lancement du VPN", red);
      }
    } finally {
      _connectAttemptInFlight = false;
    }
  }

  /// Bascule la connexion VPN
  Future<void> toggle() async {
    if (estConnecte || enCours || _userWantsConnected) {
      addLog("Arrêt du tunnel XB TUNNEL...");
      _userWantsConnected = false;
      _isReconnecting = false;
      _connectAttemptInFlight = false;
      _reconnectAttempts = 0;
      _cancelReconnectTimer();
      _stopV2RayHealthMonitor();
      _startingV2RayUntil = null;
      await _pushConsumedBytesToPanel(force: true);
      try {
        await v2ray.stopV2Ray();
      } catch (e) {
        addLog("Erreur arrêt: $e");
      }
      try {
        await VlessWsProxyService.instance.stop();
      } catch (_) {}
      setState(() {
        estConnecte = false;
        enCours = false;
        statut = "DÉCONNECTÉ";
        currentUpSpeed = 0;
        currentDownSpeed = 0;
        _hasBaselineTrafficSample = false;
        _lastSpeedSampleAt = null;
        connectedAt = null;
        connectionTime = "00:00:00";
        _pulseController.stop();
        _rotateController.stop();
        _electricController.stop();
      });
      addLog("Déconnecté - Session totale: ${formatBytes(uploadTotal + downloadTotal)}");
      return;
    }

    if (_isPanelSuspended) {
      addLog("Connexion bloquée : accès suspendu par le Panel VPS");
      setState(() => statut = "SUSPENDU");
      showSnack(
        "⛔ Votre accès a été suspendu depuis le Panel administrateur.",
        red,
      );
      return;
    }

    final raw = isLocked ? (lockedConfig ?? "") : configCtrl.text.trim();
    final host = isLocked ? (lockedHost ?? "") : hostCtrl.text.trim();

    if (lockedExpireDate != null &&
        DateTime.now().isAfter(lockedExpireDate!)) {
      addLog("Configuration expirée");
      setState(() => statut = "EXPIRÉ");
      showSnack(
        "🚨 Configuration expirée. Veuillez faire appel aux DEV : 687960259",
        red,
      );
      return;
    }

    // Vérification du quota de données
    if (isQuotaExhausted) {
      addLog("Quota de données épuisé pour ce profil");
      setState(() => statut = "QUOTA ÉPUISÉ");
      showSnack(
        "🚨 Quota de données épuisé (${formatBytes(consumedBytes)} / ${formatBytes(dataQuotaBytes!)}). "
        "Ce lien Orange ne peut plus être utilisé sur cet appareil.",
        red,
      );
      return;
    }

    // Mode dédié activé depuis le Panel VPS : "VLess • Websocket SSL/TLS • Proxy -> Target"
    final isProxyUri = VlessWsProxyConfig.isProxyUri(raw);
    if (_isVlessWsProxyMode || isProxyUri) {
      if (raw.isEmpty) {
        addLog("Profil non activé — en attente du Panel VPS");
        showSnack(
          "Veuillez envoyer votre ID à l'administrateur pour activer votre accès.",
          orangeAccent,
        );
        return;
      }
      final proxyCfg = VlessWsProxyConfig.fromUri(raw);
      if (proxyCfg == null) {
        addLog("Configuration manquante ou non poussée");
        showSnack(
          "Activez cet ID depuis le Panel VPS pour vous connecter.",
          orangeAccent,
        );
        return;
      }
      final err = proxyCfg.validate();
      if (err != null) {
        addLog("Erreur: $err");
        showSnack(err, red);
        return;
      }

      if (modeSelectionne != kModeVlessWsProxy) {
        setState(() => modeSelectionne = kModeVlessWsProxy);
        unawaited(_saveSelectedMode(kModeVlessWsProxy));
      }

      _userWantsConnected = true;
      await _connectVlessWsProxy(proxyCfg: proxyCfg, isRetry: false);
      return;
    }

    if (raw.isEmpty) {
      addLog("Compte non activé — en attente d'activation par l'administrateur");
      if (!mounted) return;
      ScaffoldMessenger.of(context).hideCurrentSnackBar();
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          behavior: SnackBarBehavior.floating,
          backgroundColor: isLight ? const Color(0xFF13161F) : const Color(0xFF1A1E29),
          duration: const Duration(seconds: 4),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(14),
            side: BorderSide(color: orangeAccent.withOpacity(0.45)),
          ),
          content: Row(
            children: [
              Icon(Icons.lock_clock_rounded, color: orangeAccent, size: 19),
              const SizedBox(width: 10),
              const Expanded(
                child: Text(
                  "Veuillez envoyer votre ID à l'administrateur pour l'activation.",
                  style: TextStyle(
                    color: Colors.white,
                    fontSize: 12.5,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
            ],
          ),
          action: installationId.isNotEmpty
              ? SnackBarAction(
                  label: "COPIER",
                  textColor: orangeAccent,
                  onPressed: _copyInstallationId,
                )
              : null,
        ),
      );
      return;
    }

    if (modeSelectionne == "UDP" ||
        modeSelectionne == "SlowDNS" ||
        modeSelectionne == "SSH") {
      addLog("Mode $modeSelectionne en cours d'optimisation");
      showSnack("Mode $modeSelectionne bientôt disponible", orangeAccent);
      return;
    }

    _userWantsConnected = true;
    await _connectV2Ray(raw: raw, host: host, isRetry: false);
  }

  // ========== AUTO-CONFIGURATION SANS SAISIE MANUELLE ==========

  /// Appelé dès que l'utilisateur appuie sur "Coller la configuration"
  Future<void> pasteAndAutoConfigure() async {
    String textToParse = "";

    // Tentative de lecture automatique du presse-papier
    try {
      final cdata = await Clipboard.getData(Clipboard.kTextPlain);
      if (cdata != null && cdata.text != null && cdata.text!.trim().isNotEmpty) {
        textToParse = cdata.text!.trim();
      }
    } catch (_) {}

    // Si le presse-papier est vide ou ne contient pas un lien valide, ouvrir une boîte rapide
    final looksValid = textToParse.startsWith("vless://") ||
        textToParse.startsWith("vmess://") ||
        textToParse.startsWith("trojan://") ||
        textToParse.startsWith("orange://") ||
        textToParse.startsWith("xv2ray://") ||
        textToParse.startsWith("{");

    if (!looksValid) {
      final manualResult = await _showPasteDialog(initialText: textToParse);
      if (manualResult != null && manualResult.isNotEmpty) {
        textToParse = manualResult;
      } else {
        return;
      }
    }

    _applyConfigurationString(textToParse);
  }

  /// Boîte de dialogue au cas où le presse-papier doit être confirmé manuellement
  Future<String?> _showPasteDialog({String initialText = ""}) async {
    final textCtrl = TextEditingController(text: initialText);
    return showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: card,
        surfaceTintColor: Colors.transparent,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(24),
          side: BorderSide(color: border),
        ),
        title: Row(
          children: [
            const OrangeShield(size: 30, isGlowing: true),
            const SizedBox(width: 12),
            Expanded(
              child: Text(
                "Importer une configuration",
                style: TextStyle(
                  color: text,
                  fontSize: 17,
                  fontWeight: FontWeight.w800,
                  letterSpacing: -0.2,
                ),
              ),
            ),
          ],
        ),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              "Collez votre lien ou clé de configuration sécurisée. Tout est configuré automatiquement.",
              style: TextStyle(color: text2, fontSize: 12.5, height: 1.4),
            ),
            const SizedBox(height: 14),
            TextField(
              controller: textCtrl,
              maxLines: 4,
              style: TextStyle(color: text, fontSize: 12.5, fontFamily: 'monospace'),
              decoration: InputDecoration(
                hintText: "vless://... ou orange://config/...",
                hintStyle: TextStyle(color: text3),
                filled: true,
                fillColor: surface,
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(14),
                  borderSide: BorderSide(color: border),
                ),
                enabledBorder: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(14),
                  borderSide: BorderSide(color: border),
                ),
                focusedBorder: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(14),
                  borderSide: BorderSide(color: orangeAccent, width: 1.5),
                ),
              ),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: Text("Annuler", style: TextStyle(color: text2, fontWeight: FontWeight.w600)),
          ),
          ElevatedButton.icon(
            onPressed: () => Navigator.pop(ctx, textCtrl.text.trim()),
            icon: const Icon(Icons.check_rounded, size: 18),
            label: const Text("Appliquer", style: TextStyle(fontWeight: FontWeight.w700)),
            style: ElevatedButton.styleFrom(
              backgroundColor: orangeAccent,
              foregroundColor: Colors.white,
              elevation: 0,
              padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 11),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(12),
              ),
            ),
          ),
        ],
      ),
    );
  }

  /// Analyse et applique automatiquement n'importe quel type de configuration
  Future<void> _applyConfigurationString(String rawInput) async {
    String content = rawInput.trim();

    try {
      // 1. Profil chiffré orange:// ou xv2ray://
      if (content.startsWith("orange://config/") ||
          content.startsWith("xv2ray://config/")) {
        content = content.replaceFirst("orange://config/", "");
        content = content.replaceFirst("xv2ray://config/", "");
        content = _deobfuscate(content);

        bool wasLocked = false;
        if (content.startsWith("XV2RAY_LOCKED:") ||
            content.startsWith("ORANGE_LOCKED:")) {
          wasLocked = true;
          content = utf8.decode(base64.decode(
            content
                .replaceFirst("ORANGE_LOCKED:", "")
                .replaceFirst("XV2RAY_LOCKED:", ""),
          ));
        }

        final map = jsonDecode(content);
        final appName = map["app"]?.toString() ?? "";
        if (appName != "Orange VPN" &&
            appName != "XB TUNNEL" &&
            appName != "XV2ray") {
          showSnack("Lien incompatible avec XB TUNNEL", red);
          return;
        }

        // Vérification de l'ID client
        final List<String> allowedIds = [];
        if (map["allowedClientIds"] is List) {
          for (final e in map["allowedClientIds"]) {
            final id = e.toString().trim().toUpperCase();
            if (id.isNotEmpty) allowedIds.add(id);
          }
        }
        final singleId =
            map["allowedClientId"]?.toString().trim().toUpperCase() ?? "";
        if (singleId.isNotEmpty && !allowedIds.contains(singleId)) {
          allowedIds.add(singleId);
        }

        if (allowedIds.isNotEmpty) {
          if (installationId.isEmpty) await _ensureInstallationId();
          final local = installationId.toUpperCase();
          if (!allowedIds.contains(local)) {
            addLog("Appareil non autorisé");
            showSnack("Ce profil est réservé à un autre appareil", red);
            return;
          }
          addLog("Autorisation appareil validée ✓");
        }

        final expireStr = map["expire_date"]?.toString();
        DateTime? parsedExpire;
        if (expireStr != null && expireStr.isNotEmpty) {
          parsedExpire = DateTime.tryParse(expireStr);
          if (parsedExpire != null && DateTime.now().isAfter(parsedExpire)) {
            showSnack(
              "🚨 Configuration expirée. Veuillez faire appel aux DEV : 687960259",
              red,
            );
            return;
          }
        }

        // ===== Quota de données =====
        int? parsedQuotaBytes;
        final quotaRaw = map["dataQuotaBytes"];
        if (quotaRaw != null) {
          if (quotaRaw is int) {
            parsedQuotaBytes = quotaRaw;
          } else if (quotaRaw is num) {
            parsedQuotaBytes = quotaRaw.toInt();
          } else {
            parsedQuotaBytes = int.tryParse(quotaRaw.toString());
          }
        }
        // Fallback: ancien format quotaMB / quotaGB
        if (parsedQuotaBytes == null) {
          final qMb = map["quotaMB"];
          if (qMb != null) {
            final mb = (qMb is num) ? qMb.toDouble() : double.tryParse(qMb.toString()) ?? 0;
            parsedQuotaBytes = (mb * 1024 * 1024).round();
          }
          final qGb = map["quotaGB"];
          if (qGb != null) {
            final gb = (qGb is num) ? qGb.toDouble() : double.tryParse(qGb.toString()) ?? 0;
            parsedQuotaBytes = (gb * 1024 * 1024 * 1024).round();
          }
        }

        // Clé unique pour suivre la consommation (persistée localement)
        String? linkUsageKey = map["usageKey"]?.toString();
        if (linkUsageKey == null || linkUsageKey.isEmpty) {
          // Fallback stable basé sur le nom + host + allowed ids
          final seed = "${map["name"]}_${map["host"]}_${map["allowedClientId"] ?? ""}";
          linkUsageKey = "uk_${seed.hashCode.abs().toRadixString(16)}";
        }

        // Charger la consommation déjà enregistrée pour ce usageKey
        await _loadConsumedBytes(linkUsageKey);

        // Si le quota est déjà épuisé, on refuse le chargement
        if (parsedQuotaBytes != null &&
            parsedQuotaBytes > 0 &&
            consumedBytes >= parsedQuotaBytes) {
          addLog("Quota déjà épuisé pour ce lien ($linkUsageKey)");
          showSnack(
            "🚨 Ce lien Orange a déjà épuisé son quota de données "
            "(${formatBytes(consumedBytes)} / ${formatBytes(parsedQuotaBytes)}).\n"
            "Il ne peut plus être utilisé sur cet appareil.",
            red,
          );
          // On charge quand même l'état pour afficher la barre rouge
          setState(() {
            dataQuotaBytes = parsedQuotaBytes;
            usageKey = linkUsageKey;
          });
          return;
        }

        final name = map["name"] ?? "Configuration Orange";
        final mode = map["mode"] ?? "VLESS / VMess";
        final host = map["host"] ?? "";
        final config = map["config"] ?? "";
        final locked = map["locked"] == true || wasLocked;

        if (locked) {
          await saveLockedConfig(
            name: name,
            mode: mode,
            host: host,
            config: config,
            expireDate: expireStr,
            quotaBytes: parsedQuotaBytes,
            usageKeyParam: linkUsageKey,
          );
          setState(() {
            isLocked = true;
            hasConfig = true;
            lockedName = name;
            profileName = name;
            lockedHost = host;
            lockedConfig = config;
            lockedExpireDate = parsedExpire;
            modeSelectionne = mode;
            hostCtrl.text = "*******";
            configCtrl.text = "******** Configuration Sécurisée ********";
            detectedHost = "Chiffré & Verrouillé";
            detectedPath = "Protégé";
            detectedServer = "Serveur Privé";
            dataQuotaBytes = parsedQuotaBytes;
            usageKey = linkUsageKey;
          });
        } else {
          await _persistNormalConfig(
            raw: config,
            host: host,
            name: name,
            server: "Serveur Configuré",
            path: "/",
          );
          setState(() {
            isLocked = false;
            hasConfig = true;
            profileName = name;
            lockedExpireDate = parsedExpire;
            modeSelectionne = mode;
            hostCtrl.text = host;
            configCtrl.text = config;
            detectedHost = host;
            detectedPath = "/";
            detectedServer = "Serveur Configuré";
            dataQuotaBytes = parsedQuotaBytes;
            usageKey = linkUsageKey;
          });
        }
        final quotaInfo = parsedQuotaBytes != null
            ? " • Quota: ${formatBytes(parsedQuotaBytes)}"
            : "";
        showSnack("Profil Orange chargé : $name$quotaInfo", green);

        // Programmer les rappels d'expiration quotidiens si une date est définie
        if (parsedExpire != null) {
          await _scheduleDailyExpirationNotification();
        }
        return;
      }

      // 2. Lien VLESS (Extraction automatique de Host, SNI, Path, Server, Port, Remark)
      if (content.toLowerCase().startsWith("vless://")) {
        final parsed = _parseVlessDetails(content);
        if (parsed == null) {
          showSnack("Lien invalide", red);
          return;
        }
        final extractedHost = parsed['host'] ?? '';
        final extractedPath = parsed['path'] ?? '/';
        final serverAddr = "${parsed['server']}:${parsed['port']}";
        final remark = parsed['name'] ?? "Profil XB TUNNEL";

        await _persistNormalConfig(
          raw: content,
          host: extractedHost,
          name: remark,
          server: serverAddr,
          path: extractedPath,
        );

        setState(() {
          isLocked = false;
          hasConfig = true;
          modeSelectionne = "VLESS / VMess";
          configCtrl.text = content;
          hostCtrl.text = extractedHost;
          profileName = remark;
          detectedHost = extractedHost;
          detectedPath = extractedPath;
          detectedServer = serverAddr;
        });

        addLog("Configuration appliquée : Host=*******, Path=*******");
        showSnack("✅ Configuration appliquée avec succès !", green);
        return;
      }

      // 3. Lien VMess (Base64 JSON décodé automatiquement)
      if (content.startsWith("vmess://")) {
        String b64 = content.replaceFirst("vmess://", "").trim();
        while (b64.length % 4 != 0) {
          b64 += "=";
        }
        final decodedJson = utf8.decode(base64Decode(b64));
        final map = jsonDecode(decodedJson);

        final server = map['add']?.toString() ?? "";
        final port = map['port']?.toString() ?? "443";
        final extractedHost =
            map['host']?.toString() ?? map['sni']?.toString() ?? server;
        final extractedPath = map['path']?.toString() ?? "/";
        final remark = map['ps']?.toString() ?? "Profil XB TUNNEL";
        final serverAddr = "$server:$port";

        await _persistNormalConfig(
          raw: content,
          host: extractedHost,
          name: remark,
          server: serverAddr,
          path: extractedPath,
        );

        setState(() {
          isLocked = false;
          hasConfig = true;
          modeSelectionne = "VLESS / VMess";
          configCtrl.text = content;
          hostCtrl.text = extractedHost;
          profileName = remark;
          detectedHost = extractedHost;
          detectedPath = extractedPath;
          detectedServer = serverAddr;
        });

        addLog("Configuration appliquée : Host=*******, Path=*******");
        showSnack("✅ Configuration appliquée avec succès !", green);
        return;
      }

      // 4. Lien Trojan
      if (content.startsWith("trojan://")) {
        final uri = Uri.parse(content);
        final q = uri.queryParameters;
        final extractedHost = q['sni'] ?? q['host'] ?? uri.host;
        final extractedPath =
            q['path'] != null ? Uri.decodeComponent(q['path']!) : '/';
        final serverAddr = "${uri.host}:${uri.port}";
        final remark = uri.fragment.isNotEmpty
            ? Uri.decodeComponent(uri.fragment)
            : "Profil XB TUNNEL";

        await _persistNormalConfig(
          raw: content,
          host: extractedHost,
          name: remark,
          server: serverAddr,
          path: extractedPath,
        );

        setState(() {
          isLocked = false;
          hasConfig = true;
          modeSelectionne = "Trojan";
          configCtrl.text = content;
          hostCtrl.text = extractedHost;
          profileName = remark;
          detectedHost = extractedHost;
          detectedPath = extractedPath;
          detectedServer = serverAddr;
        });

        addLog("Configuration appliquée : Host=$extractedHost");
        showSnack("✅ Configuration appliquée !", green);
        return;
      }

      // 5. JSON Brut
      if (content.startsWith("{")) {
        await _persistNormalConfig(
          raw: content,
          host: "",
          name: "Profil personnalisé",
          server: "Serveur personnalisé",
          path: "Direct",
        );
        setState(() {
          isLocked = false;
          hasConfig = true;
          configCtrl.text = content;
          hostCtrl.text = "";
          profileName = "Profil personnalisé";
          detectedHost = "Personnalisé";
          detectedPath = "Personnalisé";
          detectedServer = "Serveur personnalisé";
        });
        showSnack("✅ Profil appliqué !", green);
        return;
      }

      showSnack("Format de lien non reconnu.", red);
    } catch (e) {
      addLog("Erreur traitement configuration: $e");
      showSnack("Lien invalide ou corrompu", red);
    }
  }

  /// Efface la configuration active
  Future<void> cleanConfig() async {
    final confirm = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: card,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
        title: Text(
          "Effacer la configuration",
          style: TextStyle(color: text, fontWeight: FontWeight.w700),
        ),
        content: Text(
          'Supprimer la configuration active « ${profileName.isNotEmpty ? profileName : "actuelle"} » ?',
          style: TextStyle(color: text2),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: Text("Annuler", style: TextStyle(color: text2)),
          ),
          ElevatedButton(
            onPressed: () => Navigator.pop(ctx, true),
            style: ElevatedButton.styleFrom(
              backgroundColor: red,
              foregroundColor: Colors.white,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(10),
              ),
            ),
            child: const Text("Effacer"),
          ),
        ],
      ),
    );
    if (confirm != true) return;

    _userWantsConnected = false;
    _cancelReconnectTimer();
    _stopV2RayHealthMonitor();
    if (estConnecte || enCours) {
      try {
        await v2ray.stopV2Ray();
      } catch (_) {}
      try {
        await VlessWsProxyService.instance.stop();
      } catch (_) {}
    }

    final p = await SharedPreferences.getInstance();
    await p.remove('isLocked');
    await p.remove('lockedName');
    await p.remove('lockedMode');
    await p.remove('lockedHost');
    await p.remove('lockedConfig');
    await p.remove('lockedExpireDate');
    await p.remove('lockedQuotaBytes');
    await p.remove('lockedUsageKey');
    await p.remove('savedConfig');
    await p.remove('savedHost');
    await p.remove('savedProfileName');
    await p.remove('savedServer');
    await p.remove('savedPath');
    // IMPORTANT : on ne supprime PAS les clés orange_usage_* 
    // → le volume consommé reste enregistré même après effacement du profil.

    setState(() {
      isLocked = false;
      hasConfig = false;
      lockedHost = null;
      lockedConfig = null;
      lockedName = null;
      lockedExpireDate = null;
      profileName = "";
      detectedHost = "";
      detectedPath = "";
      detectedServer = "";
      hostCtrl.clear();
      configCtrl.clear();
      modeSelectionne = "VLESS / VMess";
      statut = "DÉCONNECTÉ";
      estConnecte = false;
      enCours = false;
      // Note: on ne touche PAS à consumedBytes / usageKey stockés → le quota reste épuisé
      // même après effacement, pour empêcher la réutilisation du même lien.
      dataQuotaBytes = null;
      // usageKey et consumedBytes restent en mémoire jusqu'à nouvel import
    });

    // Annuler les rappels d'expiration (plus de date de forfait)
    for (int i = 0; i < _expirationReminderTimes.length; i++) {
      try {
        await flutterLocalNotificationsPlugin.cancel(60 + i);
      } catch (_) {}
    }

    addLog("Configuration effacée");
    showSnack("Configuration effacée avec succès", orangeAccent);
  }

  /// Réinitialisation complète de l'application (config + quotas + stats)
  Future<void> _resetEntireApp() async {
    final confirm = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: card,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
        title: Text(
          "Réinitialiser l'application ?",
          style: TextStyle(color: text, fontWeight: FontWeight.w700),
        ),
        content: Text(
          "Cette action va tout supprimer :\n\n"
          "• Configuration VPN actuelle\n"
          "• Quotas consommés (les anciens liens redeviendront utilisables)\n"
          "• Statistiques de trafic\n"
          "• Préférences (thème, applications bloquées…)\n\n"
          "L'identifiant appareil (OR-XXXX-XXXX) sera conservé.",
          style: TextStyle(color: text2, height: 1.4),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: Text("Annuler", style: TextStyle(color: text2)),
          ),
          ElevatedButton(
            onPressed: () => Navigator.pop(ctx, true),
            style: ElevatedButton.styleFrom(
              backgroundColor: red,
              foregroundColor: Colors.white,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(10),
              ),
            ),
            child: const Text("Tout réinitialiser"),
          ),
        ],
      ),
    );
    if (confirm != true) return;

    // Arrêter le VPN s'il tourne
    _userWantsConnected = false;
    _cancelReconnectTimer();
    _stopV2RayHealthMonitor();
    if (estConnecte || enCours) {
      try {
        await v2ray.stopV2Ray();
      } catch (_) {}
      try {
        await VlessWsProxyService.instance.stop();
      } catch (_) {}
    }

    final p = await SharedPreferences.getInstance();
    final keepId = p.getString('installationId');
    await p.clear(); // Efface TOUT, y compris les orange_usage_*
    if (keepId != null) {
      await p.setString('installationId', keepId);
    }

    setState(() {
      isLocked = false;
      hasConfig = false;
      lockedHost = null;
      lockedConfig = null;
      lockedName = null;
      lockedExpireDate = null;
      profileName = "";
      detectedHost = "";
      detectedPath = "";
      detectedServer = "";
      hostCtrl.clear();
      configCtrl.clear();
      modeSelectionne = "VLESS / VMess";
      statut = "DÉCONNECTÉ";
      estConnecte = false;
      enCours = false;
      dataQuotaBytes = null;
      usageKey = null;
      consumedBytes = 0;
      lastNotified100MbThreshold = 0;
      hasShown200MoAlert = false;
      uploadTotal = 0;
      downloadTotal = 0;
      lastUpSession = 0;
      lastDownSession = 0;
      currentUpSpeed = 0;
      currentDownSpeed = 0;
      _hasBaselineTrafficSample = false;
      _lastSpeedSampleAt = null;
      uploadPoints.clear();
      downloadPoints.clear();
      connectionTime = "00:00:00";
      connectedAt = null;
      logs.clear();
      blockedApps = [];
    });

    // Annuler les rappels d'expiration programmés
    for (int i = 0; i < _expirationReminderTimes.length; i++) {
      try {
        await flutterLocalNotificationsPlugin.cancel(60 + i);
      } catch (_) {}
    }

    addLog("Application entièrement réinitialisée");
    showSnack("Application réinitialisée avec succès", green);
  }

  void exportConfig() {
    if (isLocked) return;
    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => ExportPage(
          mode: modeSelectionne,
          host: hostCtrl.text,
          config: configCtrl.text,
          isLight: isLight,
        ),
      ),
    );
  }

  void _copyInstallationId() {
    if (installationId.isEmpty) return;
    Clipboard.setData(ClipboardData(text: installationId));
    showSnack("ID copié : $installationId", green);
  }

  /// Ouvre le groupe WhatsApp officiel
  Future<void> _openWhatsAppGroup() async {
    const url =
        "https://chat.whatsapp.com/GtBg9UmAV0k0ZwyfA07NkX?s=cl&p=a&mlu=4&ilr=4&iam=2";
    final uri = Uri.parse(url);
    try {
      final launched = await launchUrl(uri, mode: LaunchMode.externalApplication);
      if (!launched) {
        await launchUrl(uri, mode: LaunchMode.platformDefault);
      }
    } catch (_) {
      await Clipboard.setData(const ClipboardData(text: url));
      if (mounted) {
        showSnack("Lien WhatsApp copié dans le presse-papier", orangeAccent);
      }
    }
  }

  // ========== BUILD DE L'INTERFACE PRINCIPALE (MODÈLE EXACT) ==========

  BoxDecoration _modelBackgroundDecoration() {
    if (_isPanelSuspended) {
      return const BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [
            Color(0xFF4F1B2B),
            Color(0xFF2C1224),
            Color(0xFF100E22),
            Color(0xFF070B1C),
          ],
          stops: [0.0, 0.34, 0.72, 1.0],
        ),
      );
    }
    if (estConnecte) {
      return const BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [
            Color(0xFF095C52),
            Color(0xFF063C3B),
            Color(0xFF071A29),
            Color(0xFF060E1B),
          ],
          stops: [0.0, 0.34, 0.72, 1.0],
        ),
      );
    }
    return const BoxDecoration(
      gradient: LinearGradient(
        begin: Alignment.topCenter,
        end: Alignment.bottomCenter,
        colors: [
          Color(0xFF0B586B),
          Color(0xFF07384A),
          Color(0xFF07192D),
          Color(0xFF070C20),
        ],
        stops: [0.0, 0.34, 0.72, 1.0],
      ),
    );
  }

  void _goToPage(int index) {
    setState(() {
      _currentPage = index;
      if (index == 3) _unreadAlerts = 0;
    });
    _pageController.animateToPage(
      index,
      duration: const Duration(milliseconds: 260),
      curve: Curves.easeOutCubic,
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      key: _scaffoldKey,
      backgroundColor: const Color(0xFF070C20),
      extendBody: true,
      drawer: _buildModelDrawer(),
      bottomNavigationBar: _buildModernBottomBar(),
      body: Container(
        decoration: _modelBackgroundDecoration(),
        child: SafeArea(
          bottom: false,
          child: Column(
            children: [
              _buildModelTopBar(),
              Expanded(
                child: PageView(
                  controller: _pageController,
                  onPageChanged: (index) {
                    setState(() {
                      _currentPage = index;
                      if (index == 3) _unreadAlerts = 0;
                    });
                  },
                  children: [
                    // PAGE 0 : HOME (fidèle au modèle de référence)
                    _buildModelHomePage(),

                    // PAGE 1 : HISTORY (Courbe de débit en temps réel + Journaux)
                    _buildModelHistoryPage(),

                    // PAGE 2 : PROFILE (ID appareil, Quota, Actions rapides)
                    _buildModelProfilePage(),

                    // PAGE 3 : ALERTS (Message d'activation + Broadcasts)
                    _buildModelAlertsPage(),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  /// Barre supérieure minimaliste fidèle au modèle (Menu | ORANGE VPN | Voyant)
  Widget _buildModelTopBar() {
    final Color dotColor = _isPanelSuspended
        ? const Color(0xFFF87171)
        : (estConnecte
            ? const Color(0xFF34D399)
            : (enCours ? const Color(0xFF00C2FF) : const Color(0xFF8AA0B8)));

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
      child: SizedBox(
        height: 48,
        child: Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            IconButton(
              onPressed: () => _scaffoldKey.currentState?.openDrawer(),
              icon: const Icon(Icons.menu_rounded, color: Colors.white, size: 26),
              tooltip: 'Menu',
            ),
            GestureDetector(
              onTap: () => _goToPage(0),
              child: const Text(
                'ORANGE VPN',
                style: TextStyle(
                  color: Colors.white,
                  fontSize: 16.5,
                  fontWeight: FontWeight.w700,
                  letterSpacing: 4.5,
                ),
              ),
            ),
            IconButton(
              onPressed: () => _goToPage(3),
              tooltip: estConnecte ? 'Protégé' : 'Non protégé',
              icon: Container(
                width: 13,
                height: 13,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: dotColor,
                  boxShadow: (estConnecte || enCours || _isPanelSuspended)
                      ? [
                          BoxShadow(
                            color: dotColor.withOpacity(0.75),
                            blurRadius: 10,
                            spreadRadius: 1,
                          ),
                        ]
                      : null,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  /// Menu latéral coulissant donnant accès à toutes les fonctions existantes
  Widget _buildModelDrawer() {
    return Drawer(
      backgroundColor: const Color(0xFF0C1730),
      child: SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(20),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text(
                'ORANGE VPN',
                style: TextStyle(
                  color: Colors.white,
                  fontSize: 17,
                  fontWeight: FontWeight.w800,
                  letterSpacing: 3.0,
                ),
              ),
              const SizedBox(height: 4),
              const Text(
                'XB TUNNEL • @kcorp-tech',
                style: TextStyle(color: Color(0xFF7DA0BE), fontSize: 11.5),
              ),
              const SizedBox(height: 18),
              Container(
                width: double.infinity,
                padding: const EdgeInsets.all(14),
                decoration: BoxDecoration(
                  color: const Color(0xFF101F3D),
                  borderRadius: BorderRadius.circular(16),
                  border: Border.all(color: const Color(0xFF22385E)),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text(
                      'STATUT DU COMPTE',
                      style: TextStyle(
                        color: Color(0xFF7DA0BE),
                        fontSize: 10,
                        fontWeight: FontWeight.w700,
                        letterSpacing: 1.5,
                      ),
                    ),
                    const SizedBox(height: 6),
                    Text(
                      _isPanelSuspended
                          ? 'Accès suspendu'
                          : (hasConfig
                              ? 'compte activer avec succès'
                              : "En attente d'activation"),
                      style: TextStyle(
                        color: _isPanelSuspended
                            ? red
                            : (hasConfig ? greenVolt : const Color(0xFF38D6FF)),
                        fontSize: 13,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      'ID : ${installationId.isEmpty ? "---" : installationId}',
                      style: const TextStyle(
                        color: Colors.white70,
                        fontSize: 11.5,
                        fontFamily: 'monospace',
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 18),
              _drawerItem(Icons.home_rounded, 'Accueil VPN', () {
                Navigator.pop(context);
                _goToPage(0);
              }),
              _drawerItem(Icons.access_time_rounded, 'Historique & Débit', () {
                Navigator.pop(context);
                _goToPage(1);
              }),
              _drawerItem(Icons.person_outline_rounded, 'Mon Profil & Forfait', () {
                Navigator.pop(context);
                _goToPage(2);
              }),
              _drawerItem(Icons.notifications_none_rounded, 'Alertes & Messages', () {
                Navigator.pop(context);
                _goToPage(3);
              }),
              _drawerItem(Icons.wifi_tethering_rounded, 'Partager Hotspot VPN', () {
                Navigator.pop(context);
                Navigator.push(
                  context,
                  MaterialPageRoute(
                    builder: (_) => HotspotSharePage(
                      isVpnConnected: estConnecte,
                      isLight: isLight,
                      onLog: addLog,
                    ),
                  ),
                );
              }),
              _drawerItem(Icons.sync_rounded, 'Synchroniser Panel VPS', () {
                Navigator.pop(context);
                _syncFromVpsPanel(manual: true);
              }),
              _drawerItem(Icons.tune_rounded, 'Paramètres', () async {
                Navigator.pop(context);
                await Navigator.push(
                  context,
                  MaterialPageRoute(
                    builder: (_) => SettingsPage(
                      v2ray: v2ray,
                      themeMode: widget.themeMode,
                      onThemeChanged: widget.onThemeChanged,
                      installationId: installationId,
                      onCopyId: _copyInstallationId,
                    ),
                  ),
                );
                loadSettingsData();
              }),
              _drawerItem(Icons.info_outline_rounded, 'À propos & Aide', () {
                Navigator.pop(context);
                _showWelcomeDialog();
              }),
              const Spacer(),
              SizedBox(
                width: double.infinity,
                child: ElevatedButton.icon(
                  onPressed: () {
                    Navigator.pop(context);
                    _openWhatsAppGroup();
                  },
                  icon: const Icon(Icons.chat_bubble_outline_rounded, size: 17),
                  label: const Text('Support WhatsApp'),
                  style: ElevatedButton.styleFrom(
                    backgroundColor: const Color(0xFF10B981).withOpacity(0.18),
                    foregroundColor: const Color(0xFF6EE7B7),
                    elevation: 0,
                    padding: const EdgeInsets.symmetric(vertical: 12),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(14),
                      side: BorderSide(color: const Color(0xFF34D399).withOpacity(0.4)),
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _drawerItem(IconData icon, String label, VoidCallback onTap) {
    return ListTile(
      dense: true,
      contentPadding: const EdgeInsets.symmetric(horizontal: 8, vertical: 0),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      leading: Icon(icon, color: const Color(0xFF00C2FF), size: 20),
      title: Text(
        label,
        style: const TextStyle(
          color: Colors.white,
          fontSize: 13.5,
          fontWeight: FontWeight.w600,
        ),
      ),
      onTap: onTap,
    );
  }

  /// PAGE 0 : Écran d'accueil fidèle à la capture de référence
  Widget _buildModelHomePage() {
    final String heading = _isPanelSuspended
        ? 'Accès suspendu'
        : (hasConfig ? 'compte activer avec succès' : 'Activez votre accès');

    final String cta = _isPanelSuspended
        ? 'Accès suspendu'
        : (estConnecte
            ? 'Tap to disconnect'
            : (enCours ? 'Connecting...' : 'Tap to connect'));

    final String statusLabel = _isPanelSuspended
        ? 'Suspended'
        : (estConnecte
            ? 'Protected'
            : (enCours ? 'Connecting' : 'Unprotected'));

    final Color statusDot = _isPanelSuspended
        ? const Color(0xFFF87171)
        : (estConnecte
            ? const Color(0xFF34D399)
            : (enCours ? const Color(0xFF00C2FF) : const Color(0xFF8DA4BD)));

    final Color powerColor = _isPanelSuspended
        ? const Color(0xFFF87171)
        : (estConnecte ? const Color(0xFF34D399) : const Color(0xFF00BFFF));

    return LayoutBuilder(
      builder: (context, constraints) {
        return SingleChildScrollView(
          physics: const BouncingScrollPhysics(
            parent: AlwaysScrollableScrollPhysics(),
          ),
          child: ConstrainedBox(
            constraints: BoxConstraints(minHeight: constraints.maxHeight),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(20, 8, 20, 112),
              child: Column(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  // WELCOME + Titre principal
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Text(
                        'WELCOME',
                        style: TextStyle(
                          color: Color(0xFF9AC0D1),
                          fontSize: 12,
                          fontWeight: FontWeight.w600,
                          letterSpacing: 2.8,
                        ),
                      ),
                      const SizedBox(height: 6),
                      Text(
                        heading,
                        style: TextStyle(
                          color: _isPanelSuspended
                              ? const Color(0xFFFCA5A5)
                              : Colors.white,
                          fontSize: 27,
                          fontWeight: FontWeight.w800,
                          height: 1.15,
                          letterSpacing: -0.3,
                        ),
                      ),
                      const SizedBox(height: 20),
                      // Pastille centrale bordure cyan ("ORANGE")
                      Center(
                        child: GestureDetector(
                          onTap: hasConfig ? () => _goToPage(2) : _copyInstallationId,
                          child: Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 20,
                              vertical: 8,
                            ),
                            decoration: BoxDecoration(
                              color: const Color(0xFF0F1B38).withOpacity(0.92),
                              borderRadius: BorderRadius.circular(999),
                              border: Border.all(
                                color: const Color(0xFF00B8F5).withOpacity(0.85),
                                width: 1.2,
                              ),
                              boxShadow: [
                                BoxShadow(
                                  color: const Color(0xFF00B8F5).withOpacity(0.24),
                                  blurRadius: 18,
                                ),
                              ],
                            ),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Container(
                                  width: 9,
                                  height: 9,
                                  decoration: BoxDecoration(
                                    shape: BoxShape.circle,
                                    color: _isPanelSuspended
                                        ? const Color(0xFFF87171)
                                        : (estConnecte
                                            ? const Color(0xFF34D399)
                                            : Colors.white),
                                  ),
                                ),
                                const SizedBox(width: 9),
                                const Text(
                                  'ORANGE',
                                  style: TextStyle(
                                    color: Colors.white,
                                    fontSize: 13,
                                    fontWeight: FontWeight.w800,
                                    letterSpacing: 1.8,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),

                  // Bouton central à 4 anneaux concentriques cyan + "Tap to connect"
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 16),
                    child: Column(
                      children: [
                        SizedBox(
                          width: 262,
                          height: 262,
                          child: Stack(
                            alignment: Alignment.center,
                            children: [
                              Positioned.fill(
                                child: AnimatedBuilder(
                                  animation: _electricController,
                                  builder: (context, _) {
                                    return CustomPaint(
                                      painter: _ElectricVpnPainter(
                                        progress: _electricController.value,
                                        isConnected: estConnecte,
                                        isConnecting: enCours,
                                        isSuspended: _isPanelSuspended,
                                        isBlue: true,
                                      ),
                                    );
                                  },
                                ),
                              ),
                              GestureDetector(
                                onTap: toggle,
                                behavior: HitTestBehavior.opaque,
                                child: ScaleTransition(
                                  scale: estConnecte
                                      ? _pulseAnimation
                                      : const AlwaysStoppedAnimation(1.0),
                                  child: Stack(
                                    clipBehavior: Clip.none,
                                    alignment: Alignment.center,
                                    children: [
                                      AnimatedContainer(
                                        duration: const Duration(milliseconds: 280),
                                        width: 130,
                                        height: 130,
                                        decoration: BoxDecoration(
                                          shape: BoxShape.circle,
                                          color: _isPanelSuspended
                                              ? const Color(0xFF2A1220)
                                              : (estConnecte
                                                  ? const Color(0xFF0B232B)
                                                  : const Color(0xFF101836)),
                                          border: Border.all(
                                            color: _isPanelSuspended
                                                ? const Color(0xFFEF4444).withOpacity(0.55)
                                                : (estConnecte
                                                    ? const Color(0xFF10B981).withOpacity(0.55)
                                                    : const Color(0xFF1B2B4E)),
                                            width: 1.2,
                                          ),
                                          boxShadow: [
                                            BoxShadow(
                                              color: _isPanelSuspended
                                                  ? const Color(0xFFEF4444).withOpacity(0.28)
                                                  : (estConnecte
                                                      ? const Color(0xFF10B981).withOpacity(0.32)
                                                      : Colors.black.withOpacity(0.45)),
                                              blurRadius: 30,
                                              offset: const Offset(0, 12),
                                            ),
                                          ],
                                        ),
                                        child: Center(
                                          child: Icon(
                                            _isPanelSuspended
                                                ? Icons.shield_outlined
                                                : (estConnecte
                                                    ? Icons.verified_user_rounded
                                                    : Icons.power_settings_new_rounded),
                                            size: 54,
                                            color: powerColor,
                                          ),
                                        ),
                                      ),
                                      Positioned(
                                        bottom: -10,
                                        child: Text(
                                          _isPanelSuspended
                                              ? 'Suspendu'
                                              : (estConnecte
                                                  ? 'Connected'
                                                  : (enCours ? 'Connecting' : 'Connect')),
                                          style: const TextStyle(
                                            color: Colors.white,
                                            fontSize: 16,
                                            fontWeight: FontWeight.w800,
                                            shadows: [
                                              Shadow(
                                                color: Colors.black87,
                                                blurRadius: 10,
                                                offset: Offset(0, 2),
                                              ),
                                            ],
                                          ),
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(height: 22),
                        Text(
                          cta,
                          textAlign: TextAlign.center,
                          style: const TextStyle(
                            color: Colors.white,
                            fontSize: 22,
                            fontWeight: FontWeight.w800,
                            letterSpacing: -0.2,
                          ),
                        ),
                        if (estConnecte) ...[
                          const SizedBox(height: 6),
                          Text(
                            '↓ ${_formatSpeedValue(currentDownSpeed)}  •  ↑ ${_formatSpeedValue(currentUpSpeed)}',
                            style: const TextStyle(
                              color: Color(0xFF92D9F5),
                              fontSize: 12,
                              fontWeight: FontWeight.w700,
                              fontFamily: 'monospace',
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),

                  // Carte Connection time + pastille Unprotected
                  Column(
                    children: [
                      Container(
                        width: double.infinity,
                        padding: const EdgeInsets.symmetric(
                          horizontal: 20,
                          vertical: 16,
                        ),
                        decoration: BoxDecoration(
                          color: const Color(0xFF121D38).withOpacity(0.90),
                          borderRadius: BorderRadius.circular(22),
                          border: Border.all(
                            color: const Color(0xFF2C3F63),
                            width: 1.1,
                          ),
                          boxShadow: [
                            BoxShadow(
                              color: Colors.black.withOpacity(0.30),
                              blurRadius: 22,
                              offset: const Offset(0, 8),
                            ),
                          ],
                        ),
                        child: Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            const Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Icon(
                                  Icons.access_time_rounded,
                                  color: Color(0xFF9BB0C9),
                                  size: 22,
                                ),
                                SizedBox(width: 11),
                                Text(
                                  'Connection time',
                                  style: TextStyle(
                                    color: Color(0xFF9BB0C9),
                                    fontSize: 15.5,
                                    fontWeight: FontWeight.w500,
                                  ),
                                ),
                              ],
                            ),
                            Text(
                              connectionTime,
                              style: const TextStyle(
                                color: Colors.white,
                                fontSize: 23,
                                fontWeight: FontWeight.w800,
                                fontFamily: 'monospace',
                                letterSpacing: 1.2,
                              ),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(height: 14),
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 18,
                          vertical: 6,
                        ),
                        decoration: BoxDecoration(
                          color: _isPanelSuspended
                              ? const Color(0xFF2A1525)
                              : (estConnecte
                                  ? const Color(0xFF0F2A2A)
                                  : const Color(0xFF14223E)),
                          borderRadius: BorderRadius.circular(999),
                          border: Border.all(
                            color: _isPanelSuspended
                                ? const Color(0xFFEF4444).withOpacity(0.45)
                                : (estConnecte
                                    ? const Color(0xFF34D399).withOpacity(0.5)
                                    : const Color(0xFF33476B)),
                          ),
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Container(
                              width: 9,
                              height: 9,
                              decoration: BoxDecoration(
                                shape: BoxShape.circle,
                                color: statusDot,
                              ),
                            ),
                            const SizedBox(width: 9),
                            Text(
                              statusLabel,
                              style: TextStyle(
                                color: _isPanelSuspended
                                    ? const Color(0xFFFCA5A5)
                                    : (estConnecte
                                        ? const Color(0xFF6EE7B7)
                                        : const Color(0xFF9BB0C9)),
                                fontSize: 13,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }

  /// PAGE 1 : Historique, Débit temps réel et Journaux
  Widget _buildModelHistoryPage() {
    return SingleChildScrollView(
      physics: const BouncingScrollPhysics(
        parent: AlwaysScrollableScrollPhysics(),
      ),
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 118),
      child: Column(
        children: [
          _buildLiveChartCard(),
          const SizedBox(height: 14),
          Container(
            width: double.infinity,
            padding: const EdgeInsets.all(16),
            decoration: BoxDecoration(
              color: const Color(0xFF111C38).withOpacity(0.92),
              borderRadius: BorderRadius.circular(24),
              border: Border.all(color: const Color(0xFF2B3E60)),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    const Text(
                      'Journaux de session',
                      style: TextStyle(
                        color: Colors.white,
                        fontSize: 15,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                    TextButton(
                      onPressed: () {
                        Navigator.push(
                          context,
                          MaterialPageRoute(
                            builder: (_) => LogsScreen(
                              logs: logs,
                              onClear: () => setState(() => logs.clear()),
                              isLight: false,
                              embedded: false,
                              onBack: () => Navigator.pop(context),
                            ),
                          ),
                        );
                      },
                      child: const Text(
                        'Tout voir',
                        style: TextStyle(
                          color: Color(0xFF00C2FF),
                          fontWeight: FontWeight.w700,
                          fontSize: 12,
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 6),
                if (logs.isEmpty)
                  const Padding(
                    padding: EdgeInsets.symmetric(vertical: 20),
                    child: Center(
                      child: Text(
                        'Aucun événement enregistré.',
                        style: TextStyle(color: Color(0xFF8CA4C0), fontSize: 12.5),
                      ),
                    ),
                  )
                else
                  ...logs.take(12).map(
                        (entry) => Padding(
                          padding: const EdgeInsets.symmetric(vertical: 5),
                          child: Text(
                            entry,
                            style: const TextStyle(
                              color: Color(0xFFCBD5E1),
                              fontSize: 11.5,
                              fontFamily: 'monospace',
                            ),
                          ),
                        ),
                      ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  /// PAGE 2 : Profil, ID appareil, Quota et raccourcis
  Widget _buildModelProfilePage() {
    return SingleChildScrollView(
      physics: const BouncingScrollPhysics(
        parent: AlwaysScrollableScrollPhysics(),
      ),
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 118),
      child: Column(
        children: [
          Container(
            width: double.infinity,
            padding: const EdgeInsets.all(18),
            decoration: BoxDecoration(
              color: const Color(0xFF111C38).withOpacity(0.92),
              borderRadius: BorderRadius.circular(24),
              border: Border.all(color: const Color(0xFF2B3E60)),
            ),
            child: Column(
              children: [
                Row(
                  children: [
                    Container(
                      width: 48,
                      height: 48,
                      decoration: BoxDecoration(
                        color: const Color(0xFF00C2FF).withOpacity(0.16),
                        borderRadius: BorderRadius.circular(16),
                        border: Border.all(
                          color: const Color(0xFF00C2FF).withOpacity(0.45),
                        ),
                      ),
                      child: const Icon(
                        Icons.person_rounded,
                        color: Color(0xFF00C2FF),
                        size: 24,
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            hasUserName ? userName : 'Client Orange VPN',
                            style: const TextStyle(
                              color: Colors.white,
                              fontSize: 16.5,
                              fontWeight: FontWeight.w800,
                            ),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            _isPanelSuspended
                                ? 'Accès suspendu'
                                : (hasConfig
                                    ? 'compte activer avec succès'
                                    : "En attente d'activation"),
                            style: TextStyle(
                              color: _isPanelSuspended
                                  ? red
                                  : (hasConfig
                                      ? greenVolt
                                      : const Color(0xFF89C8E4)),
                              fontSize: 12,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 16),
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.all(14),
                  decoration: BoxDecoration(
                    color: const Color(0xFF0B142A),
                    borderRadius: BorderRadius.circular(16),
                    border: Border.all(color: const Color(0xFF223456)),
                  ),
                  child: Column(
                    children: [
                      const Text(
                        'VOTRE ID APPAREIL',
                        style: TextStyle(
                          color: Color(0xFF7D9AB8),
                          fontSize: 10,
                          fontWeight: FontWeight.w700,
                          letterSpacing: 1.8,
                        ),
                      ),
                      const SizedBox(height: 6),
                      SelectableText(
                        installationId.isEmpty ? '---' : installationId,
                        style: const TextStyle(
                          color: Color(0xFF00C2FF),
                          fontSize: 19,
                          fontWeight: FontWeight.w800,
                          fontFamily: 'monospace',
                          letterSpacing: 1.4,
                        ),
                      ),
                      const SizedBox(height: 10),
                      SizedBox(
                        width: double.infinity,
                        child: ElevatedButton.icon(
                          onPressed: _copyInstallationId,
                          icon: const Icon(Icons.copy_rounded, size: 16),
                          label: const Text('Copier mon ID'),
                          style: ElevatedButton.styleFrom(
                            backgroundColor: const Color(0xFF00A4F4),
                            foregroundColor: Colors.white,
                            elevation: 0,
                            padding: const EdgeInsets.symmetric(vertical: 12),
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(12),
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 14),
          _buildQuotaAndTrafficSection(),
          const SizedBox(height: 14),
          Row(
            children: [
              Expanded(
                child: _quickActionTile(
                  Icons.wifi_tethering_rounded,
                  'Hotspot VPN',
                  () {
                    Navigator.push(
                      context,
                      MaterialPageRoute(
                        builder: (_) => HotspotSharePage(
                          isVpnConnected: estConnecte,
                          isLight: isLight,
                          onLog: addLog,
                        ),
                      ),
                    );
                  },
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: _quickActionTile(
                  Icons.tune_rounded,
                  'Paramètres',
                  () async {
                    await Navigator.push(
                      context,
                      MaterialPageRoute(
                        builder: (_) => SettingsPage(
                          v2ray: v2ray,
                          themeMode: widget.themeMode,
                          onThemeChanged: widget.onThemeChanged,
                          installationId: installationId,
                          onCopyId: _copyInstallationId,
                        ),
                      ),
                    );
                    loadSettingsData();
                  },
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          Row(
            children: [
              Expanded(
                child: _quickActionTile(
                  Icons.sync_rounded,
                  'Synchro VPS',
                  () => _syncFromVpsPanel(manual: true),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: _quickActionTile(
                  Icons.info_outline_rounded,
                  'À propos',
                  () => _showWelcomeDialog(),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _quickActionTile(IconData icon, String label, VoidCallback onTap) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(18),
      child: Container(
        padding: const EdgeInsets.all(15),
        decoration: BoxDecoration(
          color: const Color(0xFF111C38).withOpacity(0.92),
          borderRadius: BorderRadius.circular(18),
          border: Border.all(color: const Color(0xFF2B3E60)),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Container(
              width: 36,
              height: 36,
              decoration: BoxDecoration(
                color: const Color(0xFF00C2FF).withOpacity(0.15),
                borderRadius: BorderRadius.circular(11),
              ),
              child: Icon(icon, color: const Color(0xFF00C2FF), size: 19),
            ),
            const SizedBox(height: 10),
            Text(
              label,
              style: const TextStyle(
                color: Colors.white,
                fontSize: 12.5,
                fontWeight: FontWeight.w700,
              ),
            ),
          ],
        ),
      ),
    );
  }

  /// PAGE 3 : Alertes & Notifications
  Widget _buildModelAlertsPage() {
    return SingleChildScrollView(
      physics: const BouncingScrollPhysics(
        parent: AlwaysScrollableScrollPhysics(),
      ),
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 118),
      child: Container(
        width: double.infinity,
        padding: const EdgeInsets.all(18),
        decoration: BoxDecoration(
          color: const Color(0xFF111C38).withOpacity(0.92),
          borderRadius: BorderRadius.circular(24),
          border: Border.all(color: const Color(0xFF2B3E60)),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                const Text(
                  'Alerts & Notifications',
                  style: TextStyle(
                    color: Colors.white,
                    fontSize: 16.5,
                    fontWeight: FontWeight.w800,
                  ),
                ),
                if (_alerts.isNotEmpty)
                  TextButton(
                    onPressed: () => setState(() => _alerts.clear()),
                    child: const Text(
                      'Effacer',
                      style: TextStyle(
                        color: Color(0xFFF87171),
                        fontSize: 12,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
              ],
            ),
            const SizedBox(height: 10),
            if (hasConfig && !_isPanelSuspended)
              Container(
                width: double.infinity,
                margin: const EdgeInsets.only(bottom: 12),
                padding: const EdgeInsets.all(14),
                decoration: BoxDecoration(
                  color: const Color(0xFF10B981).withOpacity(0.14),
                  borderRadius: BorderRadius.circular(16),
                  border: Border.all(
                    color: const Color(0xFF34D399).withOpacity(0.45),
                  ),
                ),
                child: const Row(
                  children: [
                    Icon(
                      Icons.check_circle_rounded,
                      color: Color(0xFF34D399),
                      size: 22,
                    ),
                    SizedBox(width: 10),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'compte activer avec succès',
                            style: TextStyle(
                              color: Color(0xFF6EE7B7),
                              fontSize: 13,
                              fontWeight: FontWeight.w800,
                            ),
                          ),
                          SizedBox(height: 2),
                          Text(
                            'Votre accès est synchronisé en temps réel.',
                            style: TextStyle(
                              color: Colors.white70,
                              fontSize: 11.5,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            if (_alerts.isEmpty)
              const Padding(
                padding: EdgeInsets.symmetric(vertical: 28),
                child: Center(
                  child: Text(
                    'Aucune alerte pour le moment.',
                    style: TextStyle(color: Color(0xFF8CA4C0), fontSize: 12.5),
                  ),
                ),
              )
            else
              ..._alerts.map(
                (item) => Container(
                  width: double.infinity,
                  margin: const EdgeInsets.only(bottom: 10),
                  padding: const EdgeInsets.all(13),
                  decoration: BoxDecoration(
                    color: const Color(0xFF0B142A),
                    borderRadius: BorderRadius.circular(16),
                    border: Border.all(color: const Color(0xFF223456)),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          Expanded(
                            child: Text(
                              item['title'] ?? '',
                              style: const TextStyle(
                                color: Color(0xFF38D6FF),
                                fontSize: 12.5,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                          ),
                          Text(
                            item['time'] ?? '',
                            style: const TextStyle(
                              color: Color(0xFF7D9AB8),
                              fontSize: 10.5,
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 4),
                      Text(
                        item['message'] ?? '',
                        style: const TextStyle(
                          color: Color(0xFFCBD5E1),
                          fontSize: 12,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }

  /// Barre de navigation inférieure flottante à 4 tuiles (exactement comme le modèle)
  Widget _buildModernBottomBar() {
    return SafeArea(
      top: false,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 9),
          decoration: BoxDecoration(
            color: const Color(0xFF1B203B).withOpacity(0.96),
            borderRadius: BorderRadius.circular(28),
            border: Border.all(
              color: const Color(0xFF2E3B62).withOpacity(0.85),
              width: 1.0,
            ),
            boxShadow: [
              BoxShadow(
                color: Colors.black.withOpacity(0.55),
                blurRadius: 28,
                offset: const Offset(0, 12),
              ),
            ],
          ),
          child: Row(
            children: [
              _bottomNavItem(
                icon: Icons.home_rounded,
                label: "Home",
                isActive: _currentPage == 0,
                showBadge: false,
                onTap: () => _goToPage(0),
              ),
              _bottomNavItem(
                icon: Icons.access_time_rounded,
                label: "History",
                isActive: _currentPage == 1,
                showBadge: false,
                onTap: () => _goToPage(1),
              ),
              _bottomNavItem(
                icon: Icons.person_outline_rounded,
                label: "Profile",
                isActive: _currentPage == 2,
                showBadge: false,
                onTap: () => _goToPage(2),
              ),
              _bottomNavItem(
                icon: Icons.notifications_none_rounded,
                label: "Alerts",
                isActive: _currentPage == 3,
                showBadge: _unreadAlerts > 0,
                onTap: () => _goToPage(3),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _bottomNavItem({
    required IconData icon,
    required String label,
    required bool isActive,
    required bool showBadge,
    required VoidCallback onTap,
  }) {
    return Expanded(
      child: GestureDetector(
        onTap: onTap,
        behavior: HitTestBehavior.opaque,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Stack(
              clipBehavior: Clip.none,
              children: [
                AnimatedContainer(
                  duration: const Duration(milliseconds: 200),
                  width: 52,
                  height: 52,
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(18),
                    gradient: isActive
                        ? const LinearGradient(
                            begin: Alignment.topCenter,
                            end: Alignment.bottomCenter,
                            colors: [
                              Color(0xFF00CCFF),
                              Color(0xFF00A4F4),
                            ],
                          )
                        : null,
                    color: isActive ? null : const Color(0xFF2E344F),
                    boxShadow: isActive
                        ? [
                            BoxShadow(
                              color: const Color(0xFF00C2FF).withOpacity(0.42),
                              blurRadius: 16,
                              offset: const Offset(0, 6),
                            ),
                          ]
                        : null,
                  ),
                  child: Icon(
                    icon,
                    size: 25,
                    color: isActive ? Colors.white : const Color(0xFF9DA7C2),
                  ),
                ),
                if (showBadge)
                  Positioned(
                    top: 5,
                    right: 5,
                    child: Container(
                      width: 11,
                      height: 11,
                      decoration: BoxDecoration(
                        color: const Color(0xFFFF4D4F),
                        shape: BoxShape.circle,
                        border: Border.all(
                          color: const Color(0xFF2E344F),
                          width: 2,
                        ),
                      ),
                    ),
                  ),
              ],
            ),
            const SizedBox(height: 5),
            Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 11,
                fontWeight: isActive ? FontWeight.w800 : FontWeight.w500,
                color: isActive ? Colors.white : const Color(0xFF8E9BB7),
              ),
            ),
            const SizedBox(height: 3),
            AnimatedOpacity(
              duration: const Duration(milliseconds: 180),
              opacity: isActive ? 1.0 : 0.0,
              child: Container(
                width: 20,
                height: 3,
                decoration: BoxDecoration(
                  color: const Color(0xFF00C2FF),
                  borderRadius: BorderRadius.circular(999),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  /// Bandeau discret d'accueil personnalisé
  Widget _buildGreetingStrip() {
    String subtitle = "Profil actif";
    if (lockedExpireDate != null) {
      final daysLeft = lockedExpireDate!.difference(DateTime.now()).inDays;
      final d = lockedExpireDate!;
      final dateStr =
          "${d.day.toString().padLeft(2, '0')}/${d.month.toString().padLeft(2, '0')}/${d.year}";
      subtitle = daysLeft >= 0
          ? "Expire le $dateStr ($daysLeft j)"
          : "Forfait expiré le $dateStr";
    }

    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      decoration: BoxDecoration(
        color: card,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: border),
        boxShadow: isLight
            ? [
                BoxShadow(
                  color: Colors.black.withOpacity(0.03),
                  blurRadius: 12,
                  offset: const Offset(0, 4),
                ),
              ]
            : null,
      ),
      child: Row(
        children: [
          Container(
            width: 38,
            height: 38,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: orangeAccent.withOpacity(0.11),
              border: Border.all(color: orangeAccent.withOpacity(0.22)),
            ),
            alignment: Alignment.center,
            child: Text(
              _displayName.substring(0, _displayName.length >= 2 ? 2 : 1).toUpperCase(),
              style: TextStyle(
                color: orangeAccent,
                fontWeight: FontWeight.w800,
                fontSize: 13,
              ),
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  "Bonjour, $_displayName",
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: text,
                    fontSize: 13.5,
                    fontWeight: FontWeight.w700,
                    letterSpacing: -0.1,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  subtitle,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: text3,
                    fontSize: 11.5,
                    fontWeight: FontWeight.w500,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(width: 6),
          InkWell(
            onTap: _copyInstallationId,
            borderRadius: BorderRadius.circular(10),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    installationId.isEmpty ? "..." : installationId,
                    style: TextStyle(
                      color: orangeAccent,
                      fontSize: 11.5,
                      fontWeight: FontWeight.w800,
                      fontFamily: 'monospace',
                    ),
                  ),
                  const SizedBox(width: 5),
                  Icon(Icons.copy_rounded, size: 13.5, color: orangeAccent),
                ],
              ),
            ),
          ),
          Container(
            width: 1,
            height: 20,
            margin: const EdgeInsets.symmetric(horizontal: 2),
            color: border,
          ),
          IconButton(
            onPressed: () => _syncFromVpsPanel(manual: true),
            tooltip: "Synchroniser avec le Panel VPS",
            icon: Icon(Icons.sync_rounded, color: text2, size: 19),
            padding: EdgeInsets.zero,
            constraints: const BoxConstraints(minWidth: 34, minHeight: 34),
          ),
        ],
      ),
    );
  }

  /// Header épuré Play Store Pro : logo rond, titre, actions tonales
  Widget _buildHeader() {
    return Row(
      children: [
        Container(
          width: 40,
          height: 40,
          padding: const EdgeInsets.all(2),
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            border: Border.all(
              color: estConnecte
                  ? green.withOpacity(0.65)
                  : orangeAccent.withOpacity(0.35),
              width: 1.5,
            ),
          ),
          child: ClipOval(
            child: Image.asset(
              'assets/logo_round.png',
              fit: BoxFit.cover,
              filterQuality: FilterQuality.high,
              errorBuilder: (_, __, ___) => const OrangeShield(size: 36),
            ),
          ),
        ),
        const SizedBox(width: 11),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                "XB TUNNEL",
                style: TextStyle(
                  fontWeight: FontWeight.w800,
                  color: text,
                  fontSize: 18,
                  letterSpacing: -0.4,
                ),
              ),
              Text(
                estConnecte
                    ? "Protégé · Connexion chiffrée"
                    : enCours
                        ? "Connexion au serveur..."
                        : (_isPanelSuspended
                            ? "Accès suspendu"
                            : (hasConfig ? "Prêt à connecter" : "En attente d'activation")),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 11,
                  fontWeight: FontWeight.w600,
                  color: _isPanelSuspended
                      ? red
                      : (!hasConfig && !estConnecte && !enCours ? orangeAccent : statusColor),
                ),
              ),
            ],
          ),
        ),
        _headerIconBtn(
          icon: isBlue ? Icons.wb_sunny_rounded : Icons.palette_rounded,
          color: isBlue ? const Color(0xFF10B981) : const Color(0xFF0284C7),
          tooltip: isBlue ? "Mode Clair (Vert · Bleu · Blanc)" : "Mode Nuit (Vert · Bleu · Blanc)",
          onTap: () => widget.onThemeChanged(isBlue ? 0 : 1),
        ),
        const SizedBox(width: 6),
        _headerIconBtn(
          icon: Icons.info_outline_rounded,
          color: text2,
          tooltip: "À propos",
          onTap: () => _showWelcomeDialog(canDismissForever: false),
        ),
        const SizedBox(width: 6),
        Container(
          width: 38,
          height: 38,
          decoration: BoxDecoration(
            color: card,
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: border),
          ),
          child: PopupMenuButton<String>(
            padding: EdgeInsets.zero,
            icon: Icon(Icons.more_vert_rounded, color: text2, size: 19),
            color: card,
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
            onSelected: (v) {
              if (v == 'whatsapp') _openWhatsAppGroup();
              if (v == 'sync') _syncFromVpsPanel(manual: true);
            },
            itemBuilder: (_) => [
              PopupMenuItem(
                value: 'sync',
                child: Row(
                  children: [
                    Icon(Icons.sync_rounded, size: 18, color: orangeAccent),
                    const SizedBox(width: 12),
                    Text("Synchroniser le profil",
                        style: TextStyle(color: text, fontSize: 13.5)),
                  ],
                ),
              ),
              PopupMenuItem(
                value: 'whatsapp',
                child: Row(
                  children: [
                    const Icon(Icons.chat_rounded, size: 18, color: Color(0xFF25D366)),
                    const SizedBox(width: 12),
                    Text("Groupe WhatsApp",
                        style: TextStyle(color: text, fontSize: 13.5)),
                  ],
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _headerIconBtn({
    required IconData icon,
    required Color color,
    required String tooltip,
    required VoidCallback onTap,
  }) {
    return Material(
      color: card,
      borderRadius: BorderRadius.circular(12),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(12),
        child: Tooltip(
          message: tooltip,
          child: Container(
            width: 38,
            height: 38,
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: border),
            ),
            child: Icon(icon, color: color, size: 18.5),
          ),
        ),
      ),
    );
  }

  /// Sélecteur de protocole moderne (défilement horizontal tactile)
  Widget _buildModeAndSpeedBar() {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: card,
        borderRadius: BorderRadius.circular(22),
        border: Border.all(color: border),
        boxShadow: isLight
            ? [
                BoxShadow(
                  color: Colors.black.withOpacity(0.03),
                  blurRadius: 14,
                  offset: const Offset(0, 4),
                ),
              ]
            : null,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(Icons.public_rounded, size: 15, color: orangeAccent),
              const SizedBox(width: 7),
              Text(
                "Protocole de transport",
                style: TextStyle(
                  color: text,
                  fontSize: 12.5,
                  fontWeight: FontWeight.w800,
                ),
              ),
              const Spacer(),
              if (isLocked)
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(Icons.lock_rounded, size: 12.5, color: text3),
                    const SizedBox(width: 4),
                    Text(
                      "Verrouillé AES",
                      style: TextStyle(
                        fontSize: 10.5,
                        color: text3,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ],
                ),
            ],
          ),
          const SizedBox(height: 10),
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            physics: const BouncingScrollPhysics(),
            child: Row(
              children: modes.map((m) {
                final selected = modeSelectionne == m;
                final label = m == "VLESS / VMess" ? "VLESS/VMess" : m;
                return Padding(
                  padding: const EdgeInsets.only(right: 8),
                  child: InkWell(
                    onTap: isLocked
                        ? null
                        : () {
                            setState(() => modeSelectionne = m);
                            unawaited(_saveSelectedMode(m));
                            addLog("Protocole sélectionné : $m");
                          },
                    borderRadius: BorderRadius.circular(12),
                    child: AnimatedContainer(
                      duration: const Duration(milliseconds: 180),
                      padding: const EdgeInsets.symmetric(
                        horizontal: 14,
                        vertical: 9,
                      ),
                      decoration: BoxDecoration(
                        color: selected
                            ? (estConnecte
                                ? green.withOpacity(isBlue ? 0.20 : 0.12)
                                : orangeAccent)
                            : surface,
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(
                          color: selected
                              ? (estConnecte ? green : orangeAccent)
                              : border,
                          width: 1,
                        ),
                      ),
                      child: Text(
                        label,
                        style: TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w700,
                          color: selected
                              ? (estConnecte ? green : Colors.white)
                              : text2,
                        ),
                      ),
                    ),
                  ),
                );
              }).toList(),
            ),
          ),
        ],
      ),
    );
  }

  /// Section Consommation : Jauge circulaire pure (aucune barre horizontale)
  Widget _buildQuotaAndTrafficSection() {
    final totalSession = uploadTotal + downloadTotal;
    final hasQuota = dataQuotaBytes != null && dataQuotaBytes! > 0;
    final double ratio = hasQuota
        ? quotaProgress
        : (estConnecte ? ((totalSession % (200 * 1024 * 1024)) / (200 * 1024 * 1024)) : 0.0);
    final Color ringColor = isQuotaExhausted
        ? red
        : (hasQuota
            ? (ratio > 0.85 ? const Color(0xFFF59E0B) : orangeAccent)
            : (estConnecte ? green : orangeAccent));
    final String remainingText = hasQuota
        ? formatBytes((dataQuotaBytes! - consumedBytes).clamp(0, dataQuotaBytes!))
        : "Illimité";
    final int percentInt = hasQuota ? (ratio * 100).round().clamp(0, 100) : 0;

    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 20),
      decoration: BoxDecoration(
        color: card,
        borderRadius: BorderRadius.circular(24),
        border: Border.all(color: border),
        boxShadow: [
          BoxShadow(
            color: const Color(0xFF0F172A).withOpacity(0.03),
            blurRadius: 18,
            offset: const Offset(0, 6),
          ),
        ],
      ),
      child: Row(
        children: [
          // Cercle de consommation principal
          SizedBox(
            width: 126,
            height: 126,
            child: Stack(
              alignment: Alignment.center,
              children: [
                CustomPaint(
                  size: const Size(126, 126),
                  painter: _CircularQuotaPainter(
                    progress: hasQuota ? ratio : (estConnecte ? 0.25 + ratio * 0.65 : 0.0),
                    trackColor: surface,
                    progressColor: ringColor,
                    strokeWidth: 8.5,
                  ),
                ),
                Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      formatBytes(hasQuota ? consumedBytes : totalSession),
                      style: TextStyle(
                        color: text,
                        fontSize: 15,
                        fontWeight: FontWeight.w800,
                        fontFamily: 'monospace',
                        letterSpacing: -0.3,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      hasQuota ? "$percentInt% utilisé" : "Session",
                      style: TextStyle(
                        color: isQuotaExhausted ? red : text2,
                        fontSize: 10.5,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
          const SizedBox(width: 20),

          // Informations synthétiques à droite du cercle
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  "Consommation",
                  style: TextStyle(
                    color: orangeAccent,
                    fontSize: 11.5,
                    fontWeight: FontWeight.w700,
                    letterSpacing: 0.2,
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  hasQuota
                      ? (isQuotaExhausted ? "Quota épuisé" : "$remainingText restants")
                      : "Volume illimité",
                  style: TextStyle(
                    color: isQuotaExhausted ? red : text,
                    fontSize: 17,
                    fontWeight: FontWeight.w800,
                    letterSpacing: -0.3,
                  ),
                ),
                const SizedBox(height: 10),
                if (hasQuota)
                  _infoRow("Forfait", formatBytes(dataQuotaBytes!))
                else
                  _infoRow("Téléchargé", formatBytes(downloadTotal)),
                const SizedBox(height: 5),
                _infoRow("Envoyé", formatBytes(uploadTotal)),
                const SizedBox(height: 10),
                Text(
                  hasQuota
                      ? (isQuotaExhausted
                          ? "Ce lien ne peut plus être utilisé."
                          : "Alerte auto tous les 100 / 200 Mo · persiste après déconnexion.")
                      : "Suivi continu de votre trafic chiffré.",
                  style: TextStyle(
                    fontSize: 10.5,
                    color: text3,
                    height: 1.35,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  /// Carte Hero VPN Électrique (Bouton central à arcs électriques + débits en direct)
  Widget _buildPowerButtonSection() {
    final bool isActive = estConnecte || enCours;
    final Color accentColor = _isPanelSuspended
        ? red
        : (estConnecte ? green : orangeAccent);

    return AnimatedContainer(
      duration: const Duration(milliseconds: 380),
      width: double.infinity,
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 16),
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: estConnecte
              ? (isBlue
                  ? const [Color(0xFF0B3B45), Color(0xFF111A2E), Color(0xFF0B1120)]
                  : const [Color(0xFFECFCF5), Color(0xFFF0F9FF), Colors.white])
              : (enCours
                  ? (isBlue
                      ? const [Color(0xFF0C3A57), Color(0xFF111A2E), Color(0xFF0B1120)]
                      : const [Color(0xFFE0F2FE), Color(0xFFECFDF5), Colors.white])
                  : [card, card]),
        ),
        borderRadius: BorderRadius.circular(28),
        border: Border.all(
          color: estConnecte
              ? green.withOpacity(isBlue ? 0.50 : 0.55)
              : (enCours
                  ? const Color(0xFF0284C7).withOpacity(0.50)
                  : border),
          width: isActive ? 1.4 : 1.0,
        ),
        boxShadow: [
          BoxShadow(
            color: estConnecte
                ? green.withOpacity(isBlue ? 0.24 : 0.14)
                : (enCours
                    ? const Color(0xFF0284C7).withOpacity(0.18)
                    : Colors.black.withOpacity(isLight ? 0.035 : 0.18)),
            blurRadius: isActive ? 28 : 16,
            offset: const Offset(0, 8),
          ),
        ],
      ),
      child: Column(
        children: [
          // Ligne de statut minimale en haut de la carte Hero
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(
                    estConnecte
                        ? Icons.bolt_rounded
                        : (enCours
                            ? Icons.sync_rounded
                            : (_isPanelSuspended
                                ? Icons.block_rounded
                                : Icons.shield_outlined)),
                    size: 16,
                    color: _isPanelSuspended
                        ? red
                        : (estConnecte
                            ? green
                            : (enCours ? orangeAccent : text3)),
                  ),
                  const SizedBox(width: 6),
                  Text(
                    _isPanelSuspended
                        ? "Suspendu"
                        : (estConnecte
                            ? "Protégé · $connectionTime"
                            : (enCours ? "Connexion..." : "Déconnecté")),
                    style: TextStyle(
                      fontSize: 12.5,
                      fontWeight: FontWeight.w800,
                      fontFamily: estConnecte ? 'monospace' : null,
                      color: _isPanelSuspended
                          ? red
                          : (estConnecte
                              ? green
                              : (enCours ? orangeAccent : text2)),
                    ),
                  ),
                ],
              ),
            ],
          ),
          const SizedBox(height: 8),

          // Bouton VPN Vortex Circulaire Compact (Vert + Bleu + Blanc)
          SizedBox(
            width: 178,
            height: 178,
            child: Stack(
              alignment: Alignment.center,
              children: [
                // Anneaux orbitaux Vortex animés
                Positioned.fill(
                  child: AnimatedBuilder(
                    animation: _electricController,
                    builder: (context, _) {
                      return CustomPaint(
                        painter: _ElectricVpnPainter(
                          progress: _electricController.value,
                          isConnected: estConnecte,
                          isConnecting: enCours,
                          isSuspended: _isPanelSuspended,
                          isBlue: isBlue,
                        ),
                      );
                    },
                  ),
                ),

                // Disque central compact Vert + Bleu + Blanc
                GestureDetector(
                  onTap: toggle,
                  behavior: HitTestBehavior.opaque,
                  child: ScaleTransition(
                    scale: estConnecte
                        ? _pulseAnimation
                        : const AlwaysStoppedAnimation(1.0),
                    child: AnimatedContainer(
                      duration: const Duration(milliseconds: 280),
                      width: 118,
                      height: 118,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        gradient: LinearGradient(
                          begin: Alignment.topLeft,
                          end: Alignment.bottomRight,
                          colors: _isPanelSuspended
                              ? const [Color(0xFFEF4444), Color(0xFFB91C1C)]
                              : (estConnecte
                                  ? const [
                                      Color(0xFF10B981),
                                      Color(0xFF0D9488),
                                      Color(0xFF0284C7),
                                    ]
                                  : (enCours
                                      ? const [
                                          Color(0xFF0284C7),
                                          Color(0xFF0EA5E9),
                                          Color(0xFF10B981),
                                        ]
                                      : (isBlue
                                          ? const [
                                              Color(0xFF0E3F6B),
                                              Color(0xFF0B3256),
                                              Color(0xFF073B3E),
                                            ]
                                          : const [
                                              Colors.white,
                                              Color(0xFFF4FBFF),
                                              Color(0xFFECFDF5),
                                            ]))),
                        ),
                        border: Border.all(
                          color: _isPanelSuspended
                              ? const Color(0xFFFCA5A5).withOpacity(0.6)
                              : (estConnecte
                                  ? Colors.white.withOpacity(0.75)
                                  : (enCours
                                      ? Colors.white.withOpacity(0.8)
                                      : (isBlue
                                          ? const Color(0xFF10B981).withOpacity(0.45)
                                          : const Color(0xFFBFDBFE)))),
                          width: 1.6,
                        ),
                        boxShadow: [
                          BoxShadow(
                            color: _isPanelSuspended
                                ? red.withOpacity(0.36)
                                : (estConnecte
                                    ? const Color(0xFF10B981).withOpacity(0.40)
                                    : (enCours
                                        ? const Color(0xFF0284C7).withOpacity(0.36)
                                        : const Color(0xFF0284C7).withOpacity(isBlue ? 0.35 : 0.12))),
                            blurRadius: isActive ? 26 : 18,
                            offset: const Offset(0, 8),
                          ),
                        ],
                      ),
                      child: Column(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          Icon(
                            _isPanelSuspended
                                ? Icons.gpp_bad_rounded
                                : (estConnecte
                                    ? Icons.verified_user_rounded
                                    : Icons.power_settings_new_rounded),
                            size: 36,
                            color: (estConnecte || enCours || _isPanelSuspended)
                                ? Colors.white
                                : (isBlue
                                    ? const Color(0xFF34D399)
                                    : const Color(0xFF0284C7)),
                          ),
                          const SizedBox(height: 4),
                          Text(
                            _isPanelSuspended
                                ? "SUSPENDU"
                                : (estConnecte
                                    ? "PROTÉGÉ"
                                    : (enCours ? "CONNEXION" : "CONNECTER")),
                            style: TextStyle(
                              color: (estConnecte || enCours || _isPanelSuspended)
                                  ? Colors.white
                                  : text,
                              fontSize: 10,
                              fontWeight: FontWeight.w800,
                              letterSpacing: 1.0,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),

          const SizedBox(height: 12),

          // Titre d'état Vortex principal
          Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              if (estConnecte) ...[
                Icon(
                  Icons.verified_user_rounded,
                  size: 17,
                  color: green,
                ),
                const SizedBox(width: 5),
              ],
              Text(
                _isPanelSuspended
                    ? "Accès suspendu"
                    : (estConnecte
                        ? "Connexion chiffrée active"
                        : (enCours
                            ? "Connexion au tunnel..."
                            : "Prêt à protéger votre connexion")),
                style: TextStyle(
                  color: _isPanelSuspended
                      ? red
                      : (estConnecte
                          ? green
                          : (enCours ? orangeAccent : text)),
                  fontSize: 15.5,
                  fontWeight: FontWeight.w800,
                  letterSpacing: -0.3,
                ),
              ),
            ],
          ),
          const SizedBox(height: 3),
          Text(
            estConnecte
                ? "Tunnel sécurisé actif · Débit affiché sur la notification bouclier"
                : (enCours
                    ? "Établissement de la connexion sécurisée..."
                    : (hasConfig
                        ? "Profil synchronisé · ${blockedApps.isEmpty ? 'Toutes les applications protégées' : '${blockedApps.length} application(s) exclue(s)'}"
                        : "Envoyez votre ID à l'administrateur")),
            textAlign: TextAlign.center,
            style: TextStyle(
              color: text3,
              fontSize: 11.5,
              fontWeight: FontWeight.w500,
            ),
          ),
          const SizedBox(height: 6),
          InkWell(
            onTap: () async {
              const url = "https://wa.me/237687960259";
              try {
                final uri = Uri.parse(url);
                final launched = await launchUrl(
                  uri,
                  mode: LaunchMode.externalApplication,
                );
                if (!launched) {
                  await Clipboard.setData(
                    const ClipboardData(text: "237687960259"),
                  );
                  showSnack("Num du dev copié : 237687960259", orangeAccent);
                }
              } catch (_) {
                await Clipboard.setData(
                  const ClipboardData(text: "237687960259"),
                );
                showSnack("Num du dev copié : 237687960259", orangeAccent);
              }
            },
            borderRadius: BorderRadius.circular(8),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
              child: Text(
                "Num du dev : 237687960259",
                style: TextStyle(
                  color: isBlue
                      ? const Color(0xFF60A5FA)
                      : const Color(0xFF0284C7),
                  fontSize: 12,
                  fontFamily: 'monospace',
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
          ),
          const SizedBox(height: 14),

          // Bandeau Pro Download / Upload en direct
          Container(
            decoration: BoxDecoration(
              color: isBlue ? const Color(0xFF0B1120) : const Color(0xFFF6F8FC),
              borderRadius: BorderRadius.circular(18),
              border: Border.all(color: border),
            ),
            child: IntrinsicHeight(
              child: Row(
                children: [
                  Expanded(
                    child: _heroSpeedTile(
                      label: "Téléchargement",
                      value: _formatSpeedValue(currentDownSpeed),
                      icon: Icons.arrow_downward_rounded,
                      color: green,
                      active: estConnecte,
                    ),
                  ),
                  VerticalDivider(width: 1, thickness: 0.8, color: border),
                  Expanded(
                    child: _heroSpeedTile(
                      label: "Envoi",
                      value: _formatSpeedValue(currentUpSpeed),
                      icon: Icons.arrow_upward_rounded,
                      color: orangeAccent,
                      active: estConnecte,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _characterChip(String id, String label) {
    final active = selectedCharacter == id;
    final thumbAsset = id == 'ronin'
        ? (estConnecte
            ? 'assets/hero_ronin_full_legend.png'
            : 'assets/hero_ronin_full_normal.png')
        : (estConnecte
            ? 'assets/hero_shinobi_full_legend.png'
            : 'assets/hero_shinobi_full_normal.png');
    return InkWell(
      onTap: () => _selectMangaCharacter(id),
      borderRadius: BorderRadius.circular(10),
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 200),
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
        decoration: BoxDecoration(
          color: active
              ? (estConnecte ? const Color(0xFF0EA5E9) : card)
              : Colors.transparent,
          borderRadius: BorderRadius.circular(10),
          boxShadow: active && !estConnecte && isLight
              ? [
                  BoxShadow(
                    color: Colors.black.withOpacity(0.06),
                    blurRadius: 6,
                    offset: const Offset(0, 2),
                  ),
                ]
              : null,
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Image.asset(
              thumbAsset,
              width: 18,
              height: 22,
              fit: BoxFit.contain,
              alignment: Alignment.topCenter,
            ),
            const SizedBox(width: 7),
            Text(
              label,
              style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w700,
                color: active
                    ? (estConnecte ? Colors.white : text)
                    : text2,
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _heroSpeedTile({
    required String label,
    required String value,
    required IconData icon,
    required Color color,
    required bool active,
  }) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 10.5,
                    color: text3,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  value,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 14.5,
                    fontWeight: FontWeight.w800,
                    fontFamily: 'monospace',
                    color: text,
                  ),
                ),
              ],
            ),
          ),
          Container(
            width: 32,
            height: 32,
            decoration: BoxDecoration(
              color: active ? color.withOpacity(0.15) : surface,
              borderRadius: BorderRadius.circular(10),
            ),
            child: Icon(icon, size: 17, color: active ? color : text3),
          ),
        ],
      ),
    );
  }

  /// Carte du vrai graphique fin de débit en temps réel (Vert + Bleu + Blanc)
  Widget _buildLiveChartCard() {
    final peakDown = downloadPoints.isEmpty ? 0.0 : downloadPoints.reduce(max);
    final peakUp = uploadPoints.isEmpty ? 0.0 : uploadPoints.reduce(max);
    final nonZeroDown = downloadPoints.where((v) => v > 0).toList();
    final avgDown = nonZeroDown.isEmpty
        ? 0.0
        : nonZeroDown.reduce((a, b) => a + b) / nonZeroDown.length;
    const blueUpload = Color(0xFF0EA5E9);

    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: card,
        borderRadius: BorderRadius.circular(24),
        border: Border.all(color: border),
        boxShadow: isLight
            ? [
                BoxShadow(
                  color: const Color(0xFF0284C7).withOpacity(0.05),
                  blurRadius: 14,
                  offset: const Offset(0, 5),
                ),
              ]
            : null,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                width: 26,
                height: 26,
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    colors: [
                      green.withOpacity(0.16),
                      blueUpload.withOpacity(0.16),
                    ],
                  ),
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Icon(Icons.show_chart_rounded,
                    size: 16, color: estConnecte ? green : blueUpload),
              ),
              const SizedBox(width: 8),
              Text(
                "Télémétrie de connexion",
                style: TextStyle(
                  color: text,
                  fontSize: 13,
                  fontWeight: FontWeight.w800,
                ),
              ),
              const SizedBox(width: 7),
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Container(
                    width: 6,
                    height: 6,
                    decoration: BoxDecoration(
                      color: estConnecte ? green : text3,
                      shape: BoxShape.circle,
                    ),
                  ),
                  const SizedBox(width: 4),
                  Text(
                    estConnecte ? "LIVE" : "VEILLE",
                    style: TextStyle(
                      color: estConnecte ? green : text3,
                      fontSize: 9.5,
                      fontWeight: FontWeight.w800,
                      letterSpacing: 0.6,
                    ),
                  ),
                ],
              ),
              const Spacer(),
              Text(
                "60s",
                style: TextStyle(
                  color: text3,
                  fontSize: 10,
                  fontFamily: 'monospace',
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          Row(
            children: [
              Container(width: 12, height: 2, color: green),
              const SizedBox(width: 5),
              Text(
                "↓ ${_formatSpeedValue(currentDownSpeed)}",
                style: TextStyle(
                  color: green,
                  fontSize: 10.5,
                  fontWeight: FontWeight.w800,
                  fontFamily: 'monospace',
                ),
              ),
              const SizedBox(width: 14),
              Container(width: 12, height: 2, color: blueUpload),
              const SizedBox(width: 5),
              Text(
                "↑ ${_formatSpeedValue(currentUpSpeed)}",
                style: const TextStyle(
                  color: blueUpload,
                  fontSize: 10.5,
                  fontWeight: FontWeight.w800,
                  fontFamily: 'monospace',
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          Container(
            height: 162,
            width: double.infinity,
            padding: const EdgeInsets.fromLTRB(6, 10, 6, 6),
            decoration: BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                colors: isBlue
                    ? const [Color(0xFF0B1120), Color(0xFF082235)]
                    : const [Colors.white, Color(0xFFEFF9FB)],
              ),
              borderRadius: BorderRadius.circular(16),
              border: Border.all(
                color: isBlue
                    ? const Color(0xFF1E2D4A)
                    : const Color(0xFFBFDBFE),
              ),
            ),
            child: CustomPaint(
              painter: _TrafficGraphPainter(
                uploadPoints: List.from(uploadPoints),
                downloadPoints: List.from(downloadPoints),
                upColor: blueUpload,
                downColor: green,
                isLight: isLight,
                isActive: estConnecte,
              ),
            ),
          ),
          const SizedBox(height: 10),
          Row(
            children: [
              Expanded(
                child: _miniChartStat("Pic ↓", _formatSpeedValue(peakDown), green),
              ),
              const SizedBox(width: 6),
              Expanded(
                child: _miniChartStat("Moy ↓", _formatSpeedValue(avgDown), text),
              ),
              const SizedBox(width: 6),
              Expanded(
                child: _miniChartStat("Pic ↑", _formatSpeedValue(peakUp), blueUpload),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _miniChartStat(String label, String value, Color valueColor) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
      decoration: BoxDecoration(
        color: isBlue ? const Color(0xFF0B1120) : const Color(0xFFF3FAFD),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: border.withOpacity(0.75)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            label,
            style: TextStyle(color: text3, fontSize: 9.5, fontWeight: FontWeight.w600),
          ),
          const SizedBox(height: 2),
          Text(
            value,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              color: valueColor,
              fontSize: 10.5,
              fontWeight: FontWeight.w800,
              fontFamily: 'monospace',
            ),
          ),
        ],
      ),
    );
  }

  /// Section Activation administrateur (aucune configuration ou importation manuelle)
  Widget _buildAutoConfigSection() {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
        color: card,
        borderRadius: BorderRadius.circular(24),
        border: Border.all(color: border),
        boxShadow: isLight
            ? [
                BoxShadow(
                  color: Colors.black.withOpacity(0.035),
                  blurRadius: 14,
                  offset: const Offset(0, 5),
                ),
              ]
            : null,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text(
                "ACTIVATION DU COMPTE",
                style: TextStyle(
                  color: orangeAccent,
                  fontSize: 10.5,
                  fontWeight: FontWeight.w800,
                  letterSpacing: 1.0,
                ),
              ),
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(
                    _isPanelSuspended
                        ? Icons.block_rounded
                        : (hasConfig ? Icons.verified_rounded : Icons.schedule_rounded),
                    size: 13.5,
                    color: _isPanelSuspended
                        ? red
                        : (hasConfig ? green : orangeAccent),
                  ),
                  const SizedBox(width: 5),
                  Text(
                    _isPanelSuspended
                        ? "SUSPENDU"
                        : (hasConfig ? "ACTIVÉ" : "EN ATTENTE"),
                    style: TextStyle(
                      color: _isPanelSuspended
                          ? red
                          : (hasConfig ? green : orangeAccent),
                      fontSize: 10,
                      fontWeight: FontWeight.w800,
                      letterSpacing: 0.5,
                    ),
                  ),
                ],
              ),
            ],
          ),
          const SizedBox(height: 14),

          if (!hasConfig) ...[
            Container(
              width: double.infinity,
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(
                color: surface.withOpacity(isLight ? 0.85 : 0.75),
                borderRadius: BorderRadius.circular(16),
                border: Border.all(color: border.withOpacity(0.7)),
              ),
              child: Column(
                children: [
                  Text(
                    "VOTRE ID APPAREIL",
                    style: TextStyle(
                      color: text3,
                      fontSize: 10,
                      fontWeight: FontWeight.w700,
                      letterSpacing: 0.9,
                    ),
                  ),
                  const SizedBox(height: 6),
                  SelectableText(
                    installationId.isEmpty ? "OR-XXXX-XXXX" : installationId,
                    style: TextStyle(
                      color: orangeAccent,
                      fontSize: 19,
                      fontWeight: FontWeight.w800,
                      fontFamily: 'monospace',
                      letterSpacing: 1.2,
                    ),
                  ),
                  const SizedBox(height: 6),
                  Text(
                    "Veuillez envoyer votre ID à l'administrateur pour l'activation.",
                    textAlign: TextAlign.center,
                    style: TextStyle(color: text2, fontSize: 11.5, height: 1.35),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 12),
            Row(
              children: [
                Expanded(
                  child: ElevatedButton.icon(
                    onPressed: _copyInstallationId,
                    icon: const Icon(Icons.copy_rounded, size: 17),
                    label: const Text(
                      "Copier mon ID",
                      style: TextStyle(fontSize: 13, fontWeight: FontWeight.w800),
                    ),
                    style: ElevatedButton.styleFrom(
                      backgroundColor: orangeAccent,
                      foregroundColor: Colors.white,
                      elevation: 0,
                      padding: const EdgeInsets.symmetric(vertical: 13),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(14),
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: OutlinedButton.icon(
                    onPressed: () => _syncFromVpsPanel(manual: true),
                    icon: Icon(Icons.sync_rounded, size: 17, color: orangeAccent),
                    label: Text(
                      "Actualiser",
                      style: TextStyle(
                        color: orangeAccent,
                        fontSize: 13,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    style: OutlinedButton.styleFrom(
                      side: BorderSide(color: orangeAccent.withOpacity(0.5)),
                      padding: const EdgeInsets.symmetric(vertical: 13),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(14),
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ] else ...[
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
              decoration: BoxDecoration(
                color: surface.withOpacity(isLight ? 0.65 : 0.75),
                borderRadius: BorderRadius.circular(16),
                border: Border.all(color: border.withOpacity(0.7)),
              ),
              child: Column(
                children: [
                  _infoRow("Profil", profileName.isNotEmpty ? profileName : "XB TUNNEL"),
                  Divider(height: 16, thickness: 0.6, color: border),
                  _infoRow("Gestion", "Panel administrateur"),
                  if (detectedHost.isNotEmpty) ...[
                    Divider(height: 16, thickness: 0.6, color: border),
                    _infoRow("Host / SNI", detectedHost),
                  ],
                  if (detectedServer.isNotEmpty) ...[
                    Divider(height: 16, thickness: 0.6, color: border),
                    _infoRow("Serveur", detectedServer),
                  ],
                ],
              ),
            ),
            const SizedBox(height: 12),
            SizedBox(
              width: double.infinity,
              child: OutlinedButton.icon(
                onPressed: () => _syncFromVpsPanel(manual: true),
                icon: Icon(Icons.sync_rounded, size: 17, color: orangeAccent),
                label: Text(
                  "Synchroniser avec l'administrateur",
                  style: TextStyle(
                    color: orangeAccent,
                    fontSize: 12.5,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                style: OutlinedButton.styleFrom(
                  side: BorderSide(color: orangeAccent.withOpacity(0.45)),
                  padding: const EdgeInsets.symmetric(vertical: 11),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(12),
                  ),
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _infoRow(String label, String value) {
    return Row(
      mainAxisAlignment: MainAxisAlignment.spaceBetween,
      children: [
        Text(
          label,
          style: TextStyle(fontSize: 11.5, color: text3, fontWeight: FontWeight.w600),
        ),
        const SizedBox(width: 10),
        Expanded(
          child: Text(
            value,
            textAlign: TextAlign.end,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontSize: 12,
              color: text,
              fontWeight: FontWeight.w700,
              fontFamily: 'monospace',
            ),
          ),
        ),
      ],
    );
  }

  /// Footer minimaliste avec logo rond
  Widget _buildFooter() {
    return Column(
      children: [
        Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            const OrangeShield(size: 18),
            const SizedBox(width: 7),
            Text(
              "powered by @kcorp-tech",
              style: TextStyle(
                color: orangeAccent,
                fontSize: 11.5,
                fontWeight: FontWeight.w800,
                letterSpacing: 0.3,
              ),
            ),
          ],
        ),
        const SizedBox(height: 4),
        Text(
          "XB TUNNEL v2.3.8",
          style: TextStyle(
            color: text3,
            fontSize: 10.5,
            fontWeight: FontWeight.w500,
          ),
        ),
      ],
    );
  }
}

// ========== PARAMÈTRES (SETTINGS) ==========
class SettingsPage extends StatefulWidget {
  final FlutterV2ray v2ray;
  final int themeMode;
  final Function(int) onThemeChanged;
  final String installationId;
  final VoidCallback onCopyId;

  const SettingsPage({
    super.key,
    required this.v2ray,
    required this.themeMode,
    required this.onThemeChanged,
    required this.installationId,
    required this.onCopyId,
  });

  @override
  State<SettingsPage> createState() => _SettingsPageState();
}

class _SplitAppEntry {
  final String name;
  final String packageName;
  final String category;
  final IconData icon;
  final Color color;

  const _SplitAppEntry({
    required this.name,
    required this.packageName,
    required this.category,
    required this.icon,
    required this.color,
  });
}

class _SettingsPageState extends State<SettingsPage> {
  static const List<_SplitAppEntry> _knownApps = [
    _SplitAppEntry(name: 'WhatsApp', packageName: 'com.whatsapp', category: 'Messagerie', icon: Icons.chat_rounded, color: Color(0xFF25D366)),
    _SplitAppEntry(name: 'Telegram', packageName: 'org.telegram.messenger', category: 'Messagerie', icon: Icons.send_rounded, color: Color(0xFF229ED9)),
    _SplitAppEntry(name: 'Google Chrome', packageName: 'com.android.chrome', category: 'Navigateur', icon: Icons.public_rounded, color: Color(0xFF4285F4)),
    _SplitAppEntry(name: 'YouTube', packageName: 'com.google.android.youtube', category: 'Streaming', icon: Icons.play_arrow_rounded, color: Color(0xFFFF0000)),
    _SplitAppEntry(name: 'TikTok', packageName: 'com.zhiliaoapp.musically', category: 'Réseaux', icon: Icons.music_note_rounded, color: Color(0xFF0EA5E9)),
    _SplitAppEntry(name: 'Instagram', packageName: 'com.instagram.android', category: 'Réseaux', icon: Icons.camera_alt_rounded, color: Color(0xFFE1306C)),
    _SplitAppEntry(name: 'Facebook', packageName: 'com.facebook.katana', category: 'Réseaux', icon: Icons.group_rounded, color: Color(0xFF1877F2)),
    _SplitAppEntry(name: 'Netflix', packageName: 'com.netflix.mediaclient', category: 'Streaming', icon: Icons.movie_rounded, color: Color(0xFFE50914)),
    _SplitAppEntry(name: 'Spotify', packageName: 'com.spotify.music', category: 'Streaming', icon: Icons.headphones_rounded, color: Color(0xFF1DB954)),
    _SplitAppEntry(name: 'Gmail', packageName: 'com.google.android.gm', category: 'Système', icon: Icons.mail_rounded, color: Color(0xFFEA4335)),
    _SplitAppEntry(name: 'Google Maps', packageName: 'com.google.android.apps.maps', category: 'Système', icon: Icons.map_rounded, color: Color(0xFF34A853)),
    _SplitAppEntry(name: 'Play Store', packageName: 'com.android.vending', category: 'Système', icon: Icons.shopping_bag_rounded, color: Color(0xFF00A1F1)),
    _SplitAppEntry(name: 'Orange Money', packageName: 'com.orange.myorange.ocm', category: 'Finance', icon: Icons.account_balance_wallet_rounded, color: Color(0xFF2563EB)),
    _SplitAppEntry(name: 'MTN MoMo', packageName: 'com.mtn.momo', category: 'Finance', icon: Icons.payments_rounded, color: Color(0xFFF59E0B)),
    _SplitAppEntry(name: 'Zoom', packageName: 'us.zoom.videomeetings', category: 'Messagerie', icon: Icons.videocam_rounded, color: Color(0xFF2D8CFF)),
    _SplitAppEntry(name: 'X (Twitter)', packageName: 'com.twitter.android', category: 'Réseaux', icon: Icons.share_rounded, color: Color(0xFF64748B)),
    _SplitAppEntry(name: 'Snapchat', packageName: 'com.snapchat.android', category: 'Réseaux', icon: Icons.bolt_rounded, color: Color(0xFFEAB308)),
    _SplitAppEntry(name: 'Discord', packageName: 'com.discord', category: 'Messagerie', icon: Icons.forum_rounded, color: Color(0xFF5865F2)),
  ];

  final TextEditingController _appSearchCtrl = TextEditingController();
  String _appQuery = '';
  List<String> blockedApps = [];
  bool loadingApps = true;
  bool liveSpeedNotif = true;
  bool autoReconnect = true;
  bool killSwitch = true;
  String dnsServer = '1.1.1.1';
  late int localThemeMode;

  bool get isBlue => localThemeMode == 1;
  bool get isLight => !isBlue;

  Color get bg => isBlue ? const Color(0xFF0B1120) : const Color(0xFFF3FAFD);
  Color get card => isBlue ? const Color(0xFF111A2E) : Colors.white;
  Color get surface => isBlue ? const Color(0xFF18233C) : const Color(0xFFE6F4F9);
  Color get text => isBlue ? const Color(0xFFF0FAFF) : const Color(0xFF0A2540);
  Color get text2 => isBlue ? const Color(0xFF94A3B8) : const Color(0xFF3D5E78);
  Color get border =>
      isBlue ? const Color(0xFF1E2D4A) : const Color(0xFFD0E7EE);
  Color get orangeAccent => const Color(0xFF2563EB);

  @override
  void initState() {
    super.initState();
    localThemeMode = widget.themeMode;
    _init();
  }

  @override
  void dispose() {
    _appSearchCtrl.dispose();
    super.dispose();
  }

  Future<void> _init() async {
    final p = await SharedPreferences.getInstance();
    blockedApps = p.getStringList('blockedApps') ?? [];
    liveSpeedNotif = p.getBool('liveSpeedNotif') ?? true;
    autoReconnect = p.getBool('autoReconnect') ?? true;
    killSwitch = p.getBool('killSwitch') ?? true;
    dnsServer = p.getString('dnsServer') ?? '1.1.1.1';
    if (mounted) {
      setState(() => loadingApps = false);
    }
  }

  Future<void> _setTheme(int mode) async {
    final p = await SharedPreferences.getInstance();
    await p.setInt('themeMode', mode);
    setState(() => localThemeMode = mode);
    widget.onThemeChanged(mode);
  }

  Future<void> _toggleApp(String pkg, bool val) async {
    final p = await SharedPreferences.getInstance();
    setState(() {
      if (val) {
        blockedApps.add(pkg);
      } else {
        blockedApps.remove(pkg);
      }
    });
    await p.setStringList('blockedApps', blockedApps);
  }

  Future<void> _clearAll() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: card,
        surfaceTintColor: Colors.transparent,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(24),
          side: BorderSide(color: border),
        ),
        title: Text("Réinitialiser l'application ?",
            style: TextStyle(color: text, fontWeight: FontWeight.w800, fontSize: 18)),
        content: Text(
          "Cette action va supprimer :\n"
          "• La configuration VPN actuelle\n"
          "• Les statistiques de trafic\n"
          "• Les quotas consommés (usage)\n"
          "• Les préférences (thème, apps bloquées…)\n\n"
          "L'identifiant appareil (OR-XXXX-XXXX) sera conservé.",
          style: TextStyle(color: text2, height: 1.45, fontSize: 13),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: Text("Annuler", style: TextStyle(color: text2, fontWeight: FontWeight.w600)),
          ),
          ElevatedButton(
            onPressed: () => Navigator.pop(ctx, true),
            style: ElevatedButton.styleFrom(
              backgroundColor: const Color(0xFFEF4444),
              foregroundColor: Colors.white,
              elevation: 0,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(12),
              ),
            ),
            child: const Text("Tout réinitialiser", style: TextStyle(fontWeight: FontWeight.w700)),
          ),
        ],
      ),
    );
    if (ok == true) {
      try {
        await widget.v2ray.stopV2Ray();
      } catch (_) {}

      final p = await SharedPreferences.getInstance();
      final keepId = p.getString('installationId');
      await p.clear();
      if (keepId != null) {
        await p.setString('installationId', keepId);
      }
      if (mounted) {
        Navigator.pop(context);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: bg,
      appBar: AppBar(
        title: Text(
          "Paramètres",
          style: TextStyle(
            fontSize: 18.5,
            fontWeight: FontWeight.w800,
            color: text,
            letterSpacing: -0.3,
          ),
        ),
        backgroundColor: Colors.transparent,
        elevation: 0,
        scrolledUnderElevation: 0,
        iconTheme: IconThemeData(color: text),
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(20, 8, 20, 28),
        children: [
          _sectionTitle("IDENTIFIANT APPAREIL"),
          const SizedBox(height: 8),
          Container(
            decoration: BoxDecoration(
              color: card,
              borderRadius: BorderRadius.circular(20),
              border: Border.all(color: border),
              boxShadow: isLight
                  ? [
                      BoxShadow(
                        color: Colors.black.withOpacity(0.03),
                        blurRadius: 12,
                        offset: const Offset(0, 4),
                      ),
                    ]
                  : null,
            ),
            child: ListTile(
              contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
              leading: const OrangeShield(size: 36, isGlowing: true),
              title: Text(
                widget.installationId.isEmpty
                    ? "Chargement..."
                    : widget.installationId,
                style: TextStyle(
                  fontSize: 15,
                  fontWeight: FontWeight.w800,
                  fontFamily: 'monospace',
                  color: orangeAccent,
                  letterSpacing: 0.5,
                ),
              ),
              subtitle: Text(
                "ID à envoyer à l'administrateur pour activation",
                style: TextStyle(fontSize: 11.5, color: text2),
              ),
              trailing: IconButton(
                icon: Icon(Icons.copy_rounded, color: orangeAccent, size: 20),
                onPressed: widget.onCopyId,
              ),
            ),
          ),
          const SizedBox(height: 22),

          _sectionTitle("APPARENCE"),
          const SizedBox(height: 8),
          Container(
            decoration: BoxDecoration(
              color: card,
              borderRadius: BorderRadius.circular(20),
              border: Border.all(color: border),
              boxShadow: isLight
                  ? [
                      BoxShadow(
                        color: Colors.black.withOpacity(0.03),
                        blurRadius: 12,
                        offset: const Offset(0, 4),
                      ),
                    ]
                  : null,
            ),
            child: Column(
              children: [
                _themeTile(
                  0,
                  Icons.wb_sunny_rounded,
                  "Clair (Vert · Bleu · Blanc)",
                  "Fond blanc pur, accents vert émeraude & bleu océan",
                ),
                Divider(height: 1, indent: 16, endIndent: 16, color: border),
                _themeTile(
                  1,
                  Icons.water_drop_rounded,
                  "Nuit (Vert · Bleu · Blanc)",
                  "Surface océan profonde, émeraude & texte blanc pur",
                ),
              ],
            ),
          ),
          const SizedBox(height: 22),

          _sectionTitle("TUNNEL & NOTIFICATIONS"),
          const SizedBox(height: 8),
          Container(
            decoration: BoxDecoration(
              color: card,
              borderRadius: BorderRadius.circular(20),
              border: Border.all(color: border),
            ),
            child: Column(
              children: [
                SwitchListTile(
                  secondary: Icon(Icons.verified_user_rounded,
                      color: liveSpeedNotif ? const Color(0xFF10B981) : text2),
                  title: Text(
                    "Débit en direct (icône bouclier)",
                    style: TextStyle(
                        fontSize: 13.5, color: text, fontWeight: FontWeight.w600),
                  ),
                  subtitle: Text(
                    "Affiche ↓/↑ en temps réel sur la notification Android",
                    style: TextStyle(fontSize: 11, color: text2),
                  ),
                  value: liveSpeedNotif,
                  activeColor: const Color(0xFF10B981),
                  onChanged: (v) async {
                    setState(() => liveSpeedNotif = v);
                    final p = await SharedPreferences.getInstance();
                    await p.setBool('liveSpeedNotif', v);
                  },
                ),
                Divider(height: 1, indent: 16, endIndent: 16, color: border),
                SwitchListTile(
                  secondary: Icon(Icons.lock_rounded,
                      color: killSwitch ? orangeAccent : text2),
                  title: Text(
                    "Kill Switch anti-fuite",
                    style: TextStyle(
                        fontSize: 13.5, color: text, fontWeight: FontWeight.w600),
                  ),
                  subtitle: Text(
                    "Bloque le trafic si le tunnel se coupe",
                    style: TextStyle(fontSize: 11, color: text2),
                  ),
                  value: killSwitch,
                  activeColor: orangeAccent,
                  onChanged: (v) async {
                    setState(() => killSwitch = v);
                    final p = await SharedPreferences.getInstance();
                    await p.setBool('killSwitch', v);
                  },
                ),
                Divider(height: 1, indent: 16, endIndent: 16, color: border),
                SwitchListTile(
                  secondary: Icon(Icons.sync_rounded,
                      color: autoReconnect ? const Color(0xFF38BDF8) : text2),
                  title: Text(
                    "Reconnexion automatique",
                    style: TextStyle(
                        fontSize: 13.5, color: text, fontWeight: FontWeight.w600),
                  ),
                  subtitle: Text(
                    "Relance le VPN lors du changement Wi-Fi ↔ 4G/5G",
                    style: TextStyle(fontSize: 11, color: text2),
                  ),
                  value: autoReconnect,
                  activeColor: const Color(0xFF38BDF8),
                  onChanged: (v) async {
                    setState(() => autoReconnect = v);
                    final p = await SharedPreferences.getInstance();
                    await p.setBool('autoReconnect', v);
                  },
                ),
                Divider(height: 1, indent: 16, endIndent: 16, color: border),
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 12, 16, 14),
                  child: Row(
                    children: [
                      Text(
                        "DNS chiffré",
                        style: TextStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.w600,
                          color: text,
                        ),
                      ),
                      const Spacer(),
                      ...['1.1.1.1', '8.8.8.8', '9.9.9.9'].map((ip) {
                        final selected = dnsServer == ip;
                        return Padding(
                          padding: const EdgeInsets.only(left: 6),
                          child: InkWell(
                            onTap: () async {
                              setState(() => dnsServer = ip);
                              final p = await SharedPreferences.getInstance();
                              await p.setString('dnsServer', ip);
                            },
                            borderRadius: BorderRadius.circular(10),
                            child: Container(
                              padding: const EdgeInsets.symmetric(
                                  horizontal: 10, vertical: 6),
                              decoration: BoxDecoration(
                                color: selected ? orangeAccent : surface,
                                borderRadius: BorderRadius.circular(10),
                              ),
                              child: Text(
                                ip,
                                style: TextStyle(
                                  fontFamily: 'monospace',
                                  fontSize: 10.5,
                                  fontWeight: FontWeight.w700,
                                  color: selected ? Colors.white : text2,
                                ),
                              ),
                            ),
                          ),
                        );
                      }),
                    ],
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 22),

          _sectionTitle(
            "APPLICATIONS (SPLIT TUNNELING • ${_knownApps.length - blockedApps.where((pkg) => _knownApps.any((a) => a.packageName == pkg)).length}/${_knownApps.length} PROTÉGÉES)",
          ),
          const SizedBox(height: 8),
          Container(
            decoration: BoxDecoration(
              color: card,
              borderRadius: BorderRadius.circular(20),
              border: Border.all(color: border),
              boxShadow: isLight
                  ? [
                      BoxShadow(
                        color: Colors.black.withOpacity(0.03),
                        blurRadius: 12,
                        offset: const Offset(0, 4),
                      ),
                    ]
                  : null,
            ),
            child: loadingApps
                ? Padding(
                    padding: const EdgeInsets.all(32),
                    child: Center(
                        child: CircularProgressIndicator(color: orangeAccent)),
                  )
                : Column(
                    children: [
                      Padding(
                        padding: const EdgeInsets.fromLTRB(12, 12, 12, 8),
                        child: TextField(
                          controller: _appSearchCtrl,
                          onChanged: (v) => setState(() => _appQuery = v.trim().toLowerCase()),
                          style: TextStyle(fontSize: 12.5, color: text),
                          decoration: InputDecoration(
                            hintText: "Rechercher une application...",
                            hintStyle: TextStyle(fontSize: 12, color: text2),
                            prefixIcon: Icon(Icons.search_rounded, size: 18, color: text2),
                            filled: true,
                            fillColor: surface,
                            contentPadding: const EdgeInsets.symmetric(vertical: 10),
                            border: OutlineInputBorder(
                              borderRadius: BorderRadius.circular(12),
                              borderSide: BorderSide.none,
                            ),
                          ),
                        ),
                      ),
                      Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 12),
                        child: Row(
                          children: [
                            Expanded(
                              child: Text(
                                "Activée = passe par XB TUNNEL",
                                style: TextStyle(fontSize: 10.5, color: text2),
                              ),
                            ),
                            TextButton(
                              onPressed: () async {
                                final p = await SharedPreferences.getInstance();
                                setState(() => blockedApps = []);
                                await p.setStringList('blockedApps', []);
                              },
                              child: const Text(
                                "Tout protéger",
                                style: TextStyle(
                                  fontSize: 11,
                                  fontWeight: FontWeight.w700,
                                  color: Color(0xFF10B981),
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                      Divider(height: 1, color: border),
                      SizedBox(
                        height: 310,
                        child: Builder(
                          builder: (_) {
                            final filtered = _knownApps.where((app) {
                              if (_appQuery.isEmpty) return true;
                              return app.name.toLowerCase().contains(_appQuery) ||
                                  app.packageName.toLowerCase().contains(_appQuery) ||
                                  app.category.toLowerCase().contains(_appQuery);
                            }).toList();

                            if (filtered.isEmpty) {
                              return Center(
                                child: Text(
                                  "Aucune application trouvée.",
                                  style: TextStyle(color: text2, fontSize: 12),
                                ),
                              );
                            }

                            return ListView.separated(
                              itemCount: filtered.length,
                              separatorBuilder: (_, __) =>
                                  Divider(height: 1, indent: 64, color: border),
                              itemBuilder: (_, i) {
                                final app = filtered[i];
                                final isProtected =
                                    !blockedApps.contains(app.packageName);
                                return SwitchListTile(
                                  secondary: Container(
                                    width: 36,
                                    height: 36,
                                    decoration: BoxDecoration(
                                      color: app.color,
                                      borderRadius: BorderRadius.circular(10),
                                    ),
                                    child: Icon(app.icon,
                                        color: Colors.white, size: 19),
                                  ),
                                  title: Text(
                                    app.name,
                                    style: TextStyle(
                                      fontSize: 13,
                                      color: text,
                                      fontWeight: FontWeight.w700,
                                    ),
                                  ),
                                  subtitle: Text(
                                    "${app.category} • ${app.packageName}",
                                    style: TextStyle(
                                      fontSize: 10,
                                      color: text2,
                                      fontFamily: 'monospace',
                                    ),
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                  value: isProtected,
                                  activeColor: const Color(0xFF10B981),
                                  onChanged: (protect) =>
                                      _toggleApp(app.packageName, !protect),
                                );
                              },
                            );
                          },
                        ),
                      ),
                    ],
                  ),
          ),
          const SizedBox(height: 20),

          OutlinedButton.icon(
            onPressed: _clearAll,
            icon: const Icon(Icons.restart_alt_rounded,
                color: Color(0xFFEF4444), size: 18),
            label: const Text(
              "Réinitialiser les données de l'application",
              style: TextStyle(
                color: Color(0xFFEF4444),
                fontWeight: FontWeight.w700,
                fontSize: 12.5,
              ),
            ),
            style: OutlinedButton.styleFrom(
              padding: const EdgeInsets.symmetric(vertical: 14),
              side: BorderSide(color: const Color(0xFFEF4444).withOpacity(0.45)),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(14),
              ),
            ),
          ),
          const SizedBox(height: 24),

          Center(
            child: Column(
              children: [
                const OrangeShield(size: 38, isGlowing: true),
                const SizedBox(height: 10),
                Text(
                  "XB TUNNEL v2.3.8",
                  style: TextStyle(color: text, fontWeight: FontWeight.w800, fontSize: 13.5),
                ),
                const SizedBox(height: 3),
                Text(
                  "powered by @kcorp-tech",
                  style: TextStyle(
                    color: orangeAccent,
                    fontWeight: FontWeight.w700,
                    fontSize: 11.5,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _sectionTitle(String t, {Color? color}) {
    return Padding(
      padding: const EdgeInsets.only(left: 4),
      child: Text(
        t,
        style: TextStyle(
          color: color ?? orangeAccent,
          fontWeight: FontWeight.w800,
          fontSize: 10.5,
          letterSpacing: 1.0,
        ),
      ),
    );
  }

  Widget _themeTile(int value, IconData icon, String title, String sub) {
    final selected = localThemeMode == value;
    return RadioListTile<int>(
      title: Text(title,
          style: TextStyle(fontSize: 14, color: text, fontWeight: FontWeight.w600)),
      subtitle: Text(sub, style: TextStyle(fontSize: 11, color: text2)),
      value: value,
      groupValue: localThemeMode,
      activeColor: orangeAccent,
      onChanged: (v) {
        if (v != null) _setTheme(v);
      },
      secondary: Icon(icon, color: selected ? orangeAccent : text2),
    );
  }
}

// ========== LOGS SCREEN (AMÉLIORÉ) ==========
class LogsScreen extends StatefulWidget {
  final List<String> logs;
  final VoidCallback onClear;
  final bool isLight;
  final bool embedded;
  final VoidCallback? onBack;

  const LogsScreen({
    super.key,
    required this.logs,
    required this.onClear,
    this.isLight = true,
    this.embedded = false,
    this.onBack,
  });

  @override
  State<LogsScreen> createState() => _LogsScreenState();
}

class _LogsScreenState extends State<LogsScreen> {
  String _filter = 'all'; // all | success | tunnel | alerts
  String _search = '';

  bool get isBlue => !widget.isLight;
  Color get bg => isBlue ? const Color(0xFF0B1120) : const Color(0xFFF4F7FB);
  Color get card => isBlue ? const Color(0xFF111A2E) : Colors.white;
  Color get surface => isBlue ? const Color(0xFF163266) : const Color(0xFFEEF2F7);
  Color get text => isBlue ? Colors.white : const Color(0xFF0F172A);
  Color get text2 => isBlue ? const Color(0xFF96B8EE) : const Color(0xFF475569);
  Color get border => isBlue ? const Color(0xFF214482) : const Color(0xFFE2E8F0);
  Color get orangeAccent => const Color(0xFF2563EB);

  String _classify(String log) {
    if (log.contains("Erreur") ||
        log.contains("Échec") ||
        log.contains("invalide") ||
        log.contains("refusée") ||
        log.contains("failed") ||
        log.contains("suspendu") ||
        log.contains("non activé")) {
      return 'error';
    }
    if (log.contains("⚠️") || log.contains("Alerte") || log.contains("Broadcast")) {
      return 'alert';
    }
    if (log.contains("succès") ||
        log.contains("établi") ||
        log.contains("appliquée") ||
        log.contains("validé") ||
        log.contains("chargé") ||
        log.contains("200 OK") ||
        log.contains("handshake OK") ||
        log.contains("connected") ||
        log.contains("reçue")) {
      return 'success';
    }
    if (log.contains("Tunnel") ||
        log.contains("VLESS") ||
        log.contains("CONNEXION") ||
        log.contains("Connecting to proxy") ||
        log.contains("Payload sent") ||
        log.contains("HTTP Ping") ||
        log.contains("Protocole") ||
        log.contains("Hotspot")) {
      return 'tunnel';
    }
    return 'info';
  }

  Color _badgeColor(String kind) {
    switch (kind) {
      case 'success':
        return const Color(0xFF10B981);
      case 'error':
        return const Color(0xFFEF4444);
      case 'alert':
        return const Color(0xFFF59E0B);
      case 'tunnel':
        return const Color(0xFF3B82F6);
      default:
        return isBlue ? const Color(0xFF96B8EE) : const Color(0xFF64748B);
    }
  }

  String _badgeLabel(String kind) {
    switch (kind) {
      case 'success':
        return 'OK';
      case 'error':
        return 'ERR';
      case 'alert':
        return 'ALERTE';
      case 'tunnel':
        return 'TUNNEL';
      default:
        return 'INFO';
    }
  }

  @override
  Widget build(BuildContext context) {
    final allLogs = widget.logs.reversed.toList();
    int successCount = 0;
    int tunnelCount = 0;
    int alertCount = 0;
    for (final l in allLogs) {
      final k = _classify(l);
      if (k == 'success') successCount++;
      else if (k == 'tunnel') tunnelCount++;
      else if (k == 'alert' || k == 'error') alertCount++;
    }

    final filtered = allLogs.where((l) {
      if (_search.isNotEmpty && !l.toLowerCase().contains(_search.toLowerCase())) {
        return false;
      }
      if (_filter == 'all') return true;
      final k = _classify(l);
      if (_filter == 'success') return k == 'success';
      if (_filter == 'tunnel') return k == 'tunnel';
      return k == 'alert' || k == 'error';
    }).toList();

    return Scaffold(
      backgroundColor: bg,
      appBar: AppBar(
        automaticallyImplyLeading: !widget.embedded,
        leading: widget.embedded && widget.onBack != null
            ? IconButton(
                icon: Icon(Icons.arrow_back_ios_new_rounded, size: 18, color: text),
                tooltip: "Retour",
                onPressed: widget.onBack,
              )
            : null,
        title: Text(
          "Journal",
          style: TextStyle(
            color: text,
            fontSize: 18,
            fontWeight: FontWeight.w800,
            letterSpacing: -0.3,
          ),
        ),
        backgroundColor: Colors.transparent,
        elevation: 0,
        scrolledUnderElevation: 0,
        iconTheme: IconThemeData(color: text),
        actions: [
          if (widget.logs.isNotEmpty) ...[
            IconButton(
              tooltip: "Copier les logs",
              onPressed: () {
                Clipboard.setData(ClipboardData(text: widget.logs.join('\n')));
                ScaffoldMessenger.of(context).showSnackBar(
                  const SnackBar(content: Text("Logs copiés dans le presse-papier")),
                );
              },
              icon: Icon(Icons.copy_rounded, size: 18, color: text2),
            ),
            TextButton(
              onPressed: () {
                widget.onClear();
                if (!widget.embedded) Navigator.pop(context);
              },
              child: const Text(
                "Vider",
                style: TextStyle(
                  color: Color(0xFFEF4444),
                  fontSize: 12.5,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
          ],
        ],
      ),
      body: Padding(
        padding: const EdgeInsets.fromLTRB(16, 4, 16, 18),
        child: Column(
          children: [
            // Barre de statistiques rapides
            Row(
              children: [
                _statBox("Total", "${allLogs.length}", text),
                const SizedBox(width: 8),
                _statBox("Succès", "$successCount", const Color(0xFF10B981)),
                const SizedBox(width: 8),
                _statBox("Tunnel", "$tunnelCount", const Color(0xFF3B82F6)),
                const SizedBox(width: 8),
                _statBox("Alertes", "$alertCount", const Color(0xFFF59E0B)),
              ],
            ),
            const SizedBox(height: 12),

            // Champ de recherche
            TextField(
              style: TextStyle(color: text, fontSize: 12.5),
              onChanged: (v) => setState(() => _search = v.trim()),
              decoration: InputDecoration(
                hintText: "Rechercher dans les événements...",
                hintStyle: TextStyle(color: text2, fontSize: 12),
                prefixIcon: Icon(Icons.search_rounded, size: 18, color: text2),
                filled: true,
                fillColor: card,
                isDense: true,
                contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(14),
                  borderSide: BorderSide(color: border),
                ),
                enabledBorder: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(14),
                  borderSide: BorderSide(color: border),
                ),
                focusedBorder: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(14),
                  borderSide: BorderSide(color: orangeAccent, width: 1.4),
                ),
              ),
            ),
            const SizedBox(height: 10),

            // Filtres rapides
            SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Row(
                children: [
                  _filterChip('all', "Tous (${allLogs.length})"),
                  const SizedBox(width: 6),
                  _filterChip('success', "Succès ($successCount)"),
                  const SizedBox(width: 6),
                  _filterChip('tunnel', "Tunnel ($tunnelCount)"),
                  const SizedBox(width: 6),
                  _filterChip('alerts', "Alertes ($alertCount)"),
                ],
              ),
            ),
            const SizedBox(height: 12),

            // Liste structurée des logs
            Expanded(
              child: filtered.isEmpty
                  ? Center(
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Container(
                            width: 56,
                            height: 56,
                            decoration: BoxDecoration(
                              color: card,
                              shape: BoxShape.circle,
                              border: Border.all(color: border),
                            ),
                            child: Icon(Icons.terminal_rounded, color: text2, size: 24),
                          ),
                          const SizedBox(height: 12),
                          Text(
                            "Aucun événement enregistré",
                            style: TextStyle(
                              color: text,
                              fontSize: 13.5,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                          const SizedBox(height: 4),
                          Text(
                            "Les connexions et alertes apparaîtront ici.",
                            style: TextStyle(color: text2, fontSize: 11.5),
                          ),
                        ],
                      ),
                    )
                  : Container(
                      width: double.infinity,
                      decoration: BoxDecoration(
                        color: card,
                        borderRadius: BorderRadius.circular(20),
                        border: Border.all(color: border),
                      ),
                      child: ListView.separated(
                        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                        itemCount: filtered.length,
                        separatorBuilder: (_, __) => Divider(
                          height: 1,
                          color: border.withOpacity(0.55),
                        ),
                        itemBuilder: (_, i) {
                          final raw = filtered[i];
                          final match = RegExp(r'^\[([^\]]+)\]\s*(.*)$').firstMatch(raw);
                          final time = match?.group(1) ?? '';
                          final msg = match?.group(2) ?? raw;
                          final kind = _classify(raw);
                          final col = _badgeColor(kind);

                          return Padding(
                            padding: const EdgeInsets.symmetric(vertical: 8),
                            child: Row(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                if (time.isNotEmpty) ...[
                                  Text(
                                    time,
                                    style: TextStyle(
                                      color: text2,
                                      fontSize: 10,
                                      fontFamily: 'monospace',
                                    ),
                                  ),
                                  const SizedBox(width: 8),
                                ],
                                Container(
                                  padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                                  decoration: BoxDecoration(
                                    color: col.withOpacity(0.14),
                                    borderRadius: BorderRadius.circular(6),
                                    border: Border.all(color: col.withOpacity(0.35)),
                                  ),
                                  child: Text(
                                    _badgeLabel(kind),
                                    style: TextStyle(
                                      color: col,
                                      fontSize: 8.5,
                                      fontWeight: FontWeight.w800,
                                      letterSpacing: 0.4,
                                    ),
                                  ),
                                ),
                                const SizedBox(width: 8),
                                Expanded(
                                  child: Text(
                                    msg,
                                    style: TextStyle(
                                      color: text,
                                      fontSize: 11,
                                      height: 1.35,
                                      fontFamily: 'monospace',
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          );
                        },
                      ),
                    ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _statBox(String label, String value, Color accent) {
    return Expanded(
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 9),
        decoration: BoxDecoration(
          color: card,
          borderRadius: BorderRadius.circular(14),
          border: Border.all(color: border),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              label,
              style: TextStyle(
                color: text2,
                fontSize: 9.5,
                fontWeight: FontWeight.w600,
              ),
            ),
            const SizedBox(height: 2),
            Text(
              value,
              style: TextStyle(
                color: accent,
                fontSize: 15,
                fontWeight: FontWeight.w800,
                fontFamily: 'monospace',
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _filterChip(String id, String label) {
    final active = _filter == id;
    return ChoiceChip(
      label: Text(label),
      selected: active,
      onSelected: (_) => setState(() => _filter = id),
      selectedColor: orangeAccent.withOpacity(0.16),
      backgroundColor: card,
      side: BorderSide(color: active ? orangeAccent : border),
      labelStyle: TextStyle(
        color: active ? orangeAccent : text2,
        fontSize: 11,
        fontWeight: FontWeight.w700,
      ),
      visualDensity: VisualDensity.compact,
    );
  }
}

// ========== GÉNÉRATEUR DE CLÉ ORANGE (EXPORT) ==========
class ExportPage extends StatefulWidget {
  final String mode;
  final String host;
  final String config;
  final bool isLight;

  const ExportPage({
    super.key,
    required this.mode,
    required this.host,
    required this.config,
    this.isLight = false,
  });

  @override
  State<ExportPage> createState() => _ExportPageState();
}

class _ExportPageState extends State<ExportPage> {
  final nameCtrl = TextEditingController();
  final clientIdCtrl = TextEditingController();
  final quotaAmountCtrl = TextEditingController();
  bool lockConfig = true;
  bool hasExpire = false;
  bool hasQuota = false;
  String quotaUnit = "GB"; // "MB" or "GB"
  DateTime? expireDate;
  String? generatedLink;

  bool get isLight => widget.isLight;
  Color get bg => isLight ? const Color(0xFFF4F7FB) : const Color(0xFF0B1120);
  Color get card => isLight ? Colors.white : const Color(0xFF111A2E);
  Color get surface => isLight ? const Color(0xFFEEF2F7) : const Color(0xFF163266);
  Color get border => isLight ? const Color(0xFFE2E8F0) : const Color(0xFF214482);
  Color get text => isLight ? const Color(0xFF0F172A) : Colors.white;
  Color get text2 => isLight ? const Color(0xFF475569) : const Color(0xFF96B8EE);
  Color get text3 => isLight ? const Color(0xFF94A3B8) : const Color(0xFF6B93D6);
  Color get orangeAccent => const Color(0xFF2563EB);

  void generateOrangeLink() {
    if (nameCtrl.text.trim().isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text("Nommez d'abord la configuration")),
      );
      return;
    }

    final raw = clientIdCtrl.text.trim().toUpperCase();
    if (raw.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            "Saisissez au moins un ID client (ex: OR-XXXX-XXXX ou XV-XXXX-XXXX)",
          ),
        ),
      );
      return;
    }

    final parts = raw
        .split(RegExp(r'[,;\s\n]+'))
        .map((e) => e.trim())
        .where((e) => e.isNotEmpty)
        .toList();

    // Supporte les préfixes OR- et XV-
    final idPattern = RegExp(r'^(OR|XV)-[A-Z0-9]{4}-[A-Z0-9]{4}$');
    final List<String> validIds = [];
    for (final id in parts) {
      if (!idPattern.hasMatch(id)) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              "Format ID invalide : $id\nAttendu : OR-XXXX-XXXX",
            ),
          ),
        );
        return;
      }
      if (!validIds.contains(id)) validIds.add(id);
    }

    if (validIds.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text("Aucun ID client valide")),
      );
      return;
    }

    // Calcul du quota en octets
    int? dataQuotaBytes;
    if (hasQuota) {
      final amount = double.tryParse(quotaAmountCtrl.text.trim().replaceAll(',', '.'));
      if (amount == null || amount <= 0) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text("Indiquez un volume valide (ex: 5 ou 500)")),
        );
        return;
      }
      if (quotaUnit == "GB") {
        dataQuotaBytes = (amount * 1024 * 1024 * 1024).round();
      } else {
        dataQuotaBytes = (amount * 1024 * 1024).round();
      }
    }

    // Clé unique pour ce lien (permet de suivre la conso même après réimport)
    final usageKey = "uk_${DateTime.now().millisecondsSinceEpoch}_${Random().nextInt(999999).toRadixString(16)}";

    final data = {
      "app": "Orange VPN",
      "name": nameCtrl.text.trim(),
      "mode": widget.mode,
      "host": widget.host,
      "config": widget.config,
      "locked": lockConfig,
      "allowedClientId": validIds.first,
      "allowedClientIds": validIds,
      "expire_date":
          hasExpire && expireDate != null ? expireDate!.toIso8601String() : null,
      "created_at": DateTime.now().toIso8601String(),
      "signature": "@kcorp-tech",
      "usageKey": usageKey,
      if (dataQuotaBytes != null) "dataQuotaBytes": dataQuotaBytes,
    };

    String content = jsonEncode(data);
    if (lockConfig) {
      content = "ORANGE_LOCKED:${base64.encode(utf8.encode(content))}";
    }

    // Le lien régénéré devient orange://config/...
    final link = "orange://config/${_obfuscate(content)}";
    setState(() => generatedLink = link);
    Clipboard.setData(ClipboardData(text: link));

    final quotaMsg = dataQuotaBytes != null
        ? " • Quota ${quotaAmountCtrl.text} $quotaUnit"
        : "";
    ScaffoldMessenger.of(context).hideCurrentSnackBar();
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Row(
          children: [
            const Icon(Icons.check_circle, color: Color(0xFF10B981), size: 20),
            const SizedBox(width: 12),
            Expanded(
              child: Text(
                "Lien XB TUNNEL copié ! (${validIds.length} appareil(s)$quotaMsg)",
              ),
            ),
          ],
        ),
        backgroundColor: const Color(0xFF1A1A22),
        behavior: SnackBarBehavior.floating,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
      ),
    );
  }

  @override
  void dispose() {
    nameCtrl.dispose();
    clientIdCtrl.dispose();
    quotaAmountCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: bg,
      appBar: AppBar(
        title: Row(
          children: [
            const OrangeShield(size: 28),
            const SizedBox(width: 10),
            Expanded(
              child: Text(
                "Générateur AES-256",
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 17.5,
                  fontWeight: FontWeight.w800,
                  color: text,
                  letterSpacing: -0.3,
                ),
              ),
            ),
          ],
        ),
        backgroundColor: Colors.transparent,
        elevation: 0,
        scrolledUnderElevation: 0,
        iconTheme: IconThemeData(color: text),
      ),
      body: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(20, 8, 20, 28),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              "NOM DU PROFIL",
              style: TextStyle(
                fontWeight: FontWeight.w800,
                color: orangeAccent,
                fontSize: 10.5,
                letterSpacing: 1.0,
              ),
            ),
            const SizedBox(height: 8),
            TextField(
              controller: nameCtrl,
              style: TextStyle(color: text, fontWeight: FontWeight.w600),
              decoration: InputDecoration(
                hintText: "Ex: Orange Cameroun VIP 1",
                hintStyle: TextStyle(color: text3, fontWeight: FontWeight.w400),
                filled: true,
                fillColor: card,
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(16),
                  borderSide: BorderSide(color: border),
                ),
                enabledBorder: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(16),
                  borderSide: BorderSide(color: border),
                ),
                focusedBorder: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(16),
                  borderSide: BorderSide(color: orangeAccent, width: 1.5),
                ),
                contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
              ),
            ),
            const SizedBox(height: 20),

            Text(
              "ID APPAREIL CLIENT(S)",
              style: TextStyle(
                fontWeight: FontWeight.w800,
                color: orangeAccent,
                fontSize: 10.5,
                letterSpacing: 1.0,
              ),
            ),
            const SizedBox(height: 4),
            Text(
              "Le lien chiffré ne fonctionnera que sur les appareils listés (ex: OR-XXXX-XXXX).",
              style: TextStyle(color: text2, fontSize: 11.5, height: 1.35),
            ),
            const SizedBox(height: 8),
            TextField(
              controller: clientIdCtrl,
              maxLines: 3,
              style: TextStyle(
                color: text,
                fontFamily: 'monospace',
                fontWeight: FontWeight.w700,
                letterSpacing: 0.8,
                fontSize: 13,
              ),
              textCapitalization: TextCapitalization.characters,
              decoration: InputDecoration(
                hintText: "OR-ABCD-1234, OR-EFGH-5678",
                hintStyle: TextStyle(
                  color: text3,
                  fontFamily: 'monospace',
                  fontSize: 12,
                ),
                prefixIcon: Icon(
                  Icons.fingerprint_rounded,
                  color: orangeAccent,
                  size: 22,
                ),
                filled: true,
                fillColor: card,
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(16),
                  borderSide: BorderSide(color: border),
                ),
                enabledBorder: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(16),
                  borderSide: BorderSide(color: border),
                ),
                focusedBorder: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(16),
                  borderSide: BorderSide(color: orangeAccent, width: 1.5),
                ),
              ),
            ),
            const SizedBox(height: 18),

            Container(
              decoration: BoxDecoration(
                color: card,
                borderRadius: BorderRadius.circular(20),
                border: Border.all(color: border),
                boxShadow: isLight
                    ? [
                        BoxShadow(
                          color: Colors.black.withOpacity(0.03),
                          blurRadius: 12,
                          offset: const Offset(0, 4),
                        ),
                      ]
                    : null,
              ),
              child: Column(
                children: [
                  SwitchListTile(
                    title: Text(
                      "Sécuriser la configuration",
                      style: TextStyle(fontSize: 14, color: text, fontWeight: FontWeight.w700),
                    ),
                    subtitle: Text(
                      "Chiffrement AES-256 anti-copie",
                      style: TextStyle(fontSize: 11.5, color: text2),
                    ),
                    value: lockConfig,
                    activeColor: orangeAccent,
                    onChanged: (v) => setState(() => lockConfig = v),
                  ),
                  Divider(height: 1, indent: 16, endIndent: 16, color: border),
                  SwitchListTile(
                    title: Text(
                      "Date d'expiration",
                      style: TextStyle(fontSize: 14, color: text, fontWeight: FontWeight.w700),
                    ),
                    subtitle: Text(
                      expireDate == null || !hasExpire
                          ? "Désactiver après une date précise"
                          : "Expire le ${expireDate!.day.toString().padLeft(2, '0')}/${expireDate!.month.toString().padLeft(2, '0')}/${expireDate!.year}",
                      style: TextStyle(fontSize: 11.5, color: text2),
                    ),
                    value: hasExpire,
                    activeColor: orangeAccent,
                    onChanged: (v) => setState(() => hasExpire = v),
                  ),
                  if (hasExpire)
                    Padding(
                      padding: const EdgeInsets.fromLTRB(16, 0, 16, 14),
                      child: InkWell(
                        borderRadius: BorderRadius.circular(14),
                        onTap: () async {
                          final picked = await showDatePicker(
                            context: context,
                            initialDate: DateTime.now().add(const Duration(days: 30)),
                            firstDate: DateTime.now(),
                            lastDate: DateTime(2035),
                          );
                          if (picked != null) {
                            setState(() => expireDate = picked);
                          }
                        },
                        child: Container(
                          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                          decoration: BoxDecoration(
                            color: surface,
                            borderRadius: BorderRadius.circular(14),
                            border: Border.all(color: border),
                          ),
                          child: Row(
                            children: [
                              Icon(Icons.calendar_month_rounded, color: orangeAccent, size: 19),
                              const SizedBox(width: 10),
                              Expanded(
                                child: Text(
                                  expireDate == null
                                      ? "Choisir une date d'expiration"
                                      : "${expireDate!.day.toString().padLeft(2, '0')}/${expireDate!.month.toString().padLeft(2, '0')}/${expireDate!.year}",
                                  style: TextStyle(fontSize: 13, color: text, fontWeight: FontWeight.w600),
                                ),
                              ),
                              Icon(Icons.chevron_right_rounded, color: text3, size: 19),
                            ],
                          ),
                        ),
                      ),
                    ),
                  Divider(height: 1, indent: 16, endIndent: 16, color: border),
                  SwitchListTile(
                    title: Text(
                      "Quota de données",
                      style: TextStyle(fontSize: 14, color: text, fontWeight: FontWeight.w700),
                    ),
                    subtitle: Text(
                      "Bloque la connexion une fois la limite atteinte",
                      style: TextStyle(fontSize: 11.5, color: text2),
                    ),
                    value: hasQuota,
                    activeColor: orangeAccent,
                    onChanged: (v) => setState(() => hasQuota = v),
                  ),
                  if (hasQuota)
                    Padding(
                      padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
                      child: Row(
                        children: [
                          Expanded(
                            child: TextField(
                              controller: quotaAmountCtrl,
                              keyboardType: const TextInputType.numberWithOptions(decimal: true),
                              style: TextStyle(color: text, fontWeight: FontWeight.w800, fontFamily: 'monospace'),
                              decoration: InputDecoration(
                                hintText: "Ex: 5",
                                hintStyle: TextStyle(color: text3),
                                filled: true,
                                fillColor: surface,
                                border: OutlineInputBorder(
                                  borderRadius: BorderRadius.circular(14),
                                  borderSide: BorderSide(color: border),
                                ),
                                enabledBorder: OutlineInputBorder(
                                  borderRadius: BorderRadius.circular(14),
                                  borderSide: BorderSide(color: border),
                                ),
                                focusedBorder: OutlineInputBorder(
                                  borderRadius: BorderRadius.circular(14),
                                  borderSide: BorderSide(color: orangeAccent, width: 1.5),
                                ),
                                contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                              ),
                            ),
                          ),
                          const SizedBox(width: 10),
                          Container(
                            padding: const EdgeInsets.all(4),
                            decoration: BoxDecoration(
                              color: surface,
                              borderRadius: BorderRadius.circular(14),
                              border: Border.all(color: border),
                            ),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: ["MB", "GB"].map((u) {
                                final selected = quotaUnit == u;
                                return GestureDetector(
                                  onTap: () => setState(() => quotaUnit = u),
                                  child: Container(
                                    padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
                                    decoration: BoxDecoration(
                                      color: selected ? orangeAccent : Colors.transparent,
                                      borderRadius: BorderRadius.circular(10),
                                    ),
                                    child: Text(
                                      u,
                                      style: TextStyle(
                                        color: selected ? Colors.white : text2,
                                        fontWeight: FontWeight.w800,
                                        fontSize: 12.5,
                                      ),
                                    ),
                                  ),
                                );
                              }).toList(),
                            ),
                          ),
                        ],
                      ),
                    ),
                ],
              ),
            ),
            const SizedBox(height: 22),

            SizedBox(
              width: double.infinity,
              child: ElevatedButton.icon(
                onPressed: generateOrangeLink,
                icon: const Icon(Icons.key_rounded, size: 19),
                label: const Text(
                  "Générer & Copier le lien AES",
                  style: TextStyle(fontWeight: FontWeight.w800, fontSize: 14.5),
                ),
                style: ElevatedButton.styleFrom(
                  backgroundColor: orangeAccent,
                  foregroundColor: Colors.white,
                  elevation: 0,
                  padding: const EdgeInsets.symmetric(vertical: 15),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(16),
                  ),
                ),
              ),
            ),

            if (generatedLink != null) ...[
              const SizedBox(height: 18),
              Container(
                padding: const EdgeInsets.all(16),
                decoration: BoxDecoration(
                  color: card,
                  borderRadius: BorderRadius.circular(20),
                  border: Border.all(color: const Color(0xFF10B981).withOpacity(0.45)),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        const Icon(Icons.check_circle_rounded, color: Color(0xFF10B981), size: 16),
                        const SizedBox(width: 6),
                        const Expanded(
                          child: Text(
                            "LIEN CHIFFRÉ PRÊT & COPIÉ",
                            style: TextStyle(
                              fontSize: 10.5,
                              fontWeight: FontWeight.w800,
                              color: Color(0xFF10B981),
                              letterSpacing: 0.7,
                            ),
                          ),
                        ),
                        IconButton(
                          visualDensity: VisualDensity.compact,
                          icon: Icon(Icons.copy_rounded, size: 18, color: orangeAccent),
                          onPressed: () {
                            Clipboard.setData(ClipboardData(text: generatedLink!));
                            ScaffoldMessenger.of(context).showSnackBar(
                              const SnackBar(content: Text("Lien Orange copié")),
                            );
                          },
                        ),
                      ],
                    ),
                    const SizedBox(height: 8),
                    Container(
                      width: double.infinity,
                      padding: const EdgeInsets.all(12),
                      decoration: BoxDecoration(
                        color: surface,
                        borderRadius: BorderRadius.circular(12),
                      ),
                      child: SelectableText(
                        generatedLink!,
                        style: TextStyle(
                          fontSize: 11,
                          color: text2,
                          fontFamily: 'monospace',
                          height: 1.4,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ],
            const SizedBox(height: 26),
            Center(
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const OrangeShield(size: 16),
                  const SizedBox(width: 6),
                  Text(
                    "powered by @kcorp-tech",
                    style: TextStyle(
                      color: orangeAccent,
                      fontWeight: FontWeight.w700,
                      fontSize: 11,
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

// ========== VRAI GRAPHIQUE FIN DE DÉBIT (CustomPainter haute précision) ==========
class _TrafficGraphPainter extends CustomPainter {
  final List<double> uploadPoints;
  final List<double> downloadPoints;
  final Color upColor;
  final Color downColor;
  final bool isLight;
  final bool isActive;

  _TrafficGraphPainter({
    required this.uploadPoints,
    required this.downloadPoints,
    required this.upColor,
    required this.downColor,
    this.isLight = true,
    this.isActive = false,
  });

  void _drawDashedLine(
    Canvas canvas,
    Offset start,
    Offset end,
    Paint paint, {
    double dash = 3.0,
    double gap = 4.0,
  }) {
    final dx = end.dx - start.dx;
    final dy = end.dy - start.dy;
    final dist = sqrt(dx * dx + dy * dy);
    if (dist <= 0) return;
    final ux = dx / dist;
    final uy = dy / dist;
    double progress = 0.0;
    while (progress < dist) {
      final segEnd = min(progress + dash, dist);
      canvas.drawLine(
        Offset(start.dx + ux * progress, start.dy + uy * progress),
        Offset(start.dx + ux * segEnd, start.dy + uy * segEnd),
        paint,
      );
      progress += dash + gap;
    }
  }

  @override
  void paint(Canvas canvas, Size size) {
    const double padLeft = 36;
    const double padRight = 38;
    const double padTop = 10;
    const double padBottom = 18;
    final double plotW = size.width - padLeft - padRight;
    final double plotH = size.height - padTop - padBottom;
    if (plotW <= 12 || plotH <= 12) return;

    final double rawPeak = [
      ...uploadPoints,
      ...downloadPoints,
      0.0,
    ].reduce((a, b) => a > b ? a : b);

    final double rawMax = max(80.0, rawPeak * 1.18);
    const List<double> niceSteps = [
      100,
      250,
      500,
      1024,
      2048,
      4096,
      8192,
      10240,
      20480,
      51200,
    ];
    final double maxVal = niceSteps.firstWhere(
      (step) => step >= rawMax,
      orElse: () => (rawMax / 10240).ceil() * 10240.0,
    );
    final gridColor = isLight
        ? const Color(0xFF0F172A).withOpacity(0.08)
        : const Color(0xFF94A3B8).withOpacity(0.12);
    final axisColor = isLight
        ? const Color(0xFF0F172A).withOpacity(0.16)
        : const Color(0xFF94A3B8).withOpacity(0.24);
    final labelColor =
        isLight ? const Color(0xFF64748B) : const Color(0xFF8B9BB4);

    // Grille horizontale ultra-fine + labels axe Y
    const steps = 4;
    for (int i = 0; i <= steps; i++) {
      final frac = i / steps;
      final y = padTop + plotH - frac * plotH;
      final paint = Paint()
        ..color = i == 0 ? axisColor : gridColor
        ..strokeWidth = i == 0 ? 0.9 : 0.6;
      if (i == 0) {
        canvas.drawLine(
            Offset(padLeft, y), Offset(size.width - padRight, y), paint);
      } else {
        _drawDashedLine(
          canvas,
          Offset(padLeft, y),
          Offset(size.width - padRight, y),
          paint,
          dash: 2.5,
          gap: 3.8,
        );
      }

      final val = maxVal * frac;
      final txt = val == 0
          ? '0'
          : (val >= 1024
              ? '${(val / 1024).toStringAsFixed(1)}M'
              : '${val.round()}K');
      final tp = TextPainter(
        text: TextSpan(
          text: txt,
          style: TextStyle(
              color: labelColor, fontSize: 8.2, fontFamily: 'monospace'),
        ),
        textDirection: TextDirection.ltr,
      )..layout();
      tp.paint(canvas, Offset(padLeft - tp.width - 5, y - tp.height / 2));
    }

    // Sub-grille verticale fine (toutes les 15s)
    for (final frac in const [0.0, 0.25, 0.5, 0.75, 1.0]) {
      final x = padLeft + plotW * frac;
      _drawDashedLine(
        canvas,
        Offset(x, padTop),
        Offset(x, padTop + plotH),
        Paint()
          ..color = gridColor
          ..strokeWidth = 0.55,
        dash: 1.5,
        gap: 4.0,
      );
    }

    // Labels axe X
    for (final item in const [
      (0.0, '-60s', TextAlign.left),
      (0.5, '-30s', TextAlign.center),
      (1.0, 'Live', TextAlign.right),
    ]) {
      final x = padLeft + plotW * item.$1;
      final tp = TextPainter(
        text: TextSpan(
          text: item.$2,
          style: TextStyle(
            color: item.$3 == TextAlign.right && isActive
                ? downColor
                : labelColor,
            fontSize: 8.2,
            fontWeight: item.$3 == TextAlign.right && isActive
                ? FontWeight.w800
                : FontWeight.w400,
            fontFamily: 'monospace',
          ),
        ),
        textDirection: TextDirection.ltr,
      )..layout();
      double dx = x - tp.width / 2;
      if (item.$3 == TextAlign.left) dx = padLeft;
      if (item.$3 == TextAlign.right) dx = size.width - padRight - tp.width;
      tp.paint(canvas, Offset(dx, padTop + plotH + 4));
    }

    // Ligne de référence moyenne Download
    final nonZeroDown = downloadPoints.where((v) => v > 0).toList();
    if (nonZeroDown.isNotEmpty) {
      final avgDown = nonZeroDown.reduce((a, b) => a + b) / nonZeroDown.length;
      if (avgDown > 2) {
        final avgY =
            padTop + plotH - (avgDown / maxVal).clamp(0.0, 1.0) * plotH;
        _drawDashedLine(
          canvas,
          Offset(padLeft, avgY),
          Offset(size.width - padRight, avgY),
          Paint()
            ..color = downColor.withOpacity(0.45)
            ..strokeWidth = 0.8,
          dash: 4.0,
          gap: 3.5,
        );
      }
    }

    final baseY = padTop + plotH;

    List<Offset> buildOffsets(List<double> pts) {
      final series = pts.length >= 2 ? pts : [0.0, 0.0];
      final stepX = plotW / (series.length - 1).clamp(1, 9999);
      return [
        for (int i = 0; i < series.length; i++)
          Offset(
            padLeft + i * stepX,
            baseY - (series[i] / maxVal).clamp(0.0, 1.0) * plotH,
          ),
      ];
    }

    void drawSeries(List<double> pts, Color color, double strokeWidth,
        {bool isPrimary = false}) {
      final offsets = buildOffsets(pts);
      final linePath = Path();
      final fillPath = Path();

      linePath.moveTo(offsets.first.dx, offsets.first.dy);
      fillPath.moveTo(offsets.first.dx, baseY);
      fillPath.lineTo(offsets.first.dx, offsets.first.dy);
      for (int i = 1; i < offsets.length - 1; i++) {
        final midX = (offsets[i].dx + offsets[i + 1].dx) / 2;
        final midY = (offsets[i].dy + offsets[i + 1].dy) / 2;
        linePath.quadraticBezierTo(offsets[i].dx, offsets[i].dy, midX, midY);
        fillPath.quadraticBezierTo(offsets[i].dx, offsets[i].dy, midX, midY);
      }
      linePath.lineTo(offsets.last.dx, offsets.last.dy);
      fillPath.lineTo(offsets.last.dx, offsets.last.dy);
      fillPath.lineTo(offsets.last.dx, baseY);
      fillPath.close();

      final fillPaint = Paint()
        ..shader = LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [
            color.withOpacity(isPrimary ? 0.22 : 0.15),
            color.withOpacity(0.00),
          ],
        ).createShader(Rect.fromLTWH(padLeft, padTop, plotW, plotH))
        ..style = PaintingStyle.fill;
      canvas.drawPath(fillPath, fillPaint);

      final strokePaint = Paint()
        ..color = color
        ..strokeWidth = strokeWidth
        ..style = PaintingStyle.stroke
        ..strokeCap = StrokeCap.round
        ..strokeJoin = StrokeJoin.round;
      canvas.drawPath(linePath, strokePaint);

      // Marqueur pic discret sur la courbe Download
      if (isPrimary && pts.isNotEmpty) {
        final peak = pts.reduce(max);
        if (peak > 5) {
          final peakIdx = pts.indexOf(peak);
          if (peakIdx >= 0 && peakIdx < offsets.length) {
            final p = offsets[peakIdx];
            canvas.drawCircle(p, 2.3, Paint()..color = color);
            canvas.drawCircle(
              p,
              2.3,
              Paint()
                ..color = isLight ? Colors.white : const Color(0xFF0B1120)
                ..style = PaintingStyle.stroke
                ..strokeWidth = 1.0,
            );
          }
        }
      }

      if (isActive && offsets.isNotEmpty) {
        final last = offsets.last;
        canvas.drawCircle(
          last,
          isPrimary ? 6.0 : 4.8,
          Paint()..color = color.withOpacity(0.22),
        );
        canvas.drawCircle(last, isPrimary ? 2.8 : 2.3, Paint()..color = color);
        canvas.drawCircle(
          last,
          isPrimary ? 2.8 : 2.3,
          Paint()
            ..color = Colors.white
            ..style = PaintingStyle.stroke
            ..strokeWidth = 1.2,
        );

        // Badge valeur temps réel sur le bord droit pour la courbe principale
        if (isPrimary && pts.isNotEmpty) {
          final liveVal = pts.last;
          final badgeTxt = liveVal >= 1024
              ? '${(liveVal / 1024).toStringAsFixed(1)}M'
              : '${liveVal >= 10 ? liveVal.round() : liveVal.toStringAsFixed(1)}K';
          final badgeY = last.dy.clamp(padTop + 7.0, padTop + plotH - 7.0);
          _drawDashedLine(
            canvas,
            Offset(padLeft, last.dy),
            Offset(size.width - padRight + 2, last.dy),
            Paint()
              ..color = color.withOpacity(0.32)
              ..strokeWidth = 0.65,
            dash: 2.0,
            gap: 3.0,
          );
          final rect = RRect.fromRectAndRadius(
            Rect.fromLTWH(size.width - padRight + 3, badgeY - 7.5, 34, 15),
            const Radius.circular(4),
          );
          canvas.drawRRect(rect, Paint()..color = color);
          final tp = TextPainter(
            text: TextSpan(
              text: badgeTxt,
              style: const TextStyle(
                color: Colors.white,
                fontSize: 7.5,
                fontWeight: FontWeight.w800,
                fontFamily: 'monospace',
              ),
            ),
            textDirection: TextDirection.ltr,
          )..layout();
          tp.paint(
            canvas,
            Offset(
              size.width - padRight + 3 + (34 - tp.width) / 2,
              badgeY - tp.height / 2,
            ),
          );
        }
      }
    }

    drawSeries(uploadPoints, upColor, 1.15);
    drawSeries(downloadPoints, downColor, 1.4, isPrimary: true);
  }

  @override
  bool shouldRepaint(covariant _TrafficGraphPainter oldDelegate) => true;
}

// ========== JAUGE CIRCULAIRE DE CONSOMMATION (CustomPainter) ==========
class _CircularQuotaPainter extends CustomPainter {
  final double progress;
  final Color trackColor;
  final Color progressColor;
  final double strokeWidth;

  _CircularQuotaPainter({
    required this.progress,
    required this.trackColor,
    required this.progressColor,
    this.strokeWidth = 8.5,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final center = Offset(size.width / 2, size.height / 2);
    final radius = (min(size.width, size.height) - strokeWidth) / 2;

    final trackPaint = Paint()
      ..color = trackColor
      ..strokeWidth = strokeWidth
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round;
    canvas.drawCircle(center, radius, trackPaint);

    final clamped = progress.clamp(0.0, 1.0);
    if (clamped > 0.001) {
      final sweepPaint = Paint()
        ..color = progressColor
        ..strokeWidth = strokeWidth
        ..style = PaintingStyle.stroke
        ..strokeCap = StrokeCap.round;
      canvas.drawArc(
        Rect.fromCircle(center: center, radius: radius),
        -pi / 2,
        2 * pi * clamped,
        false,
        sweepPaint,
      );
    }
  }

  @override
  bool shouldRepaint(covariant _CircularQuotaPainter oldDelegate) {
    return oldDelegate.progress != progress ||
        oldDelegate.progressColor != progressColor ||
        oldDelegate.trackColor != trackColor;
  }
}

// ========== ARC DE ROTATION FIN PENDANT LA CONNEXION ==========
class _ConnectingArcPainter extends CustomPainter {
  final Color color;

  _ConnectingArcPainter({required this.color});

  @override
  void paint(Canvas canvas, Size size) {
    final center = Offset(size.width / 2, size.height / 2);
    final radius = (min(size.width, size.height) / 2) - 2;
    final paint = Paint()
      ..color = color
      ..strokeWidth = 2.0
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round;
    canvas.drawArc(
      Rect.fromCircle(center: center, radius: radius),
      -pi / 2,
      pi * 0.65,
      false,
      paint,
    );
  }

  @override
  bool shouldRepaint(covariant _ConnectingArcPainter oldDelegate) =>
      oldDelegate.color != color;
}

// ========== PEINTRE 4 ANNEAUX CONCENTRIQUES CYAN (MODÈLE EXACT) ==========
class _ElectricVpnPainter extends CustomPainter {
  final double progress;
  final bool isConnected;
  final bool isConnecting;
  final bool isSuspended;
  final bool isBlue;

  _ElectricVpnPainter({
    required this.progress,
    required this.isConnected,
    required this.isConnecting,
    required this.isSuspended,
    required this.isBlue,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width;
    final h = size.height;
    final center = Offset(w / 2, h / 2);
    final maxR = min(w, h) * 0.48;

    final Color accent = isSuspended
        ? const Color(0xFFEF4444)
        : (isConnected ? const Color(0xFF10B981) : const Color(0xFF00C2FF));

    final Color ringSoft = accent.withOpacity(0.24);
    final Color ringMid = accent.withOpacity(0.36);

    // Halo radial doux
    canvas.drawCircle(
      center,
      maxR * 1.12,
      Paint()
        ..shader = RadialGradient(
          colors: [
            accent.withOpacity(isConnected ? 0.28 : 0.20),
            Colors.transparent,
          ],
        ).createShader(Rect.fromCircle(center: center, radius: maxR * 1.12)),
    );

    // Onde expansive quand connecté
    if (isConnected) {
      for (final offset in [0.0, 0.5]) {
        final phase = (progress + offset) % 1.0;
        final waveR = maxR * 0.72 + phase * (maxR * 0.34);
        canvas.drawCircle(
          center,
          waveR,
          Paint()
            ..color = accent.withOpacity((1.0 - phase) * 0.50)
            ..style = PaintingStyle.stroke
            ..strokeWidth = 1.6,
        );
      }
    }

    // 4 anneaux concentriques fins (exactement comme la capture de référence)
    final radii = [maxR * 0.96, maxR * 0.82, maxR * 0.69, maxR * 0.58];
    for (int i = 0; i < radii.length; i++) {
      canvas.drawCircle(
        center,
        radii[i],
        Paint()
          ..color = i.isOdd ? ringMid : ringSoft
          ..style = PaintingStyle.stroke
          ..strokeWidth = i < 2 ? 1.6 : 1.4,
      );
    }

    // Arc épais cyan lumineux rotatif sur le 2e anneau
    final spin = (isConnected || isConnecting) ? progress * 2 * pi : -0.25;
    final outerArcPaint = Paint()
      ..color = accent
      ..style = PaintingStyle.stroke
      ..strokeWidth = 5.0
      ..strokeCap = StrokeCap.round;

    canvas.drawArc(
      Rect.fromCircle(center: center, radius: radii[1]),
      spin,
      pi * 0.60,
      false,
      outerArcPaint,
    );

    // Petit arc secondaire sur le 3e anneau (côté gauche)
    final subArcPaint = Paint()
      ..color = accent.withOpacity(0.75)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 3.2
      ..strokeCap = StrokeCap.round;

    canvas.drawArc(
      Rect.fromCircle(center: center, radius: radii[2]),
      spin + pi * 0.98,
      pi * 0.16,
      false,
      subArcPaint,
    );

    // Arc interne contre-rotatif quand connecté / connexion
    if (isConnected || isConnecting) {
      final innerPaint = Paint()
        ..color = (isConnected ? const Color(0xFF34D399) : const Color(0xFF38BDF8))
            .withOpacity(0.85)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2.4
        ..strokeCap = StrokeCap.round;
      canvas.drawArc(
        Rect.fromCircle(center: center, radius: radii[3]),
        -spin * 1.3,
        pi * 0.34,
        false,
        innerPaint,
      );
    }
  }

  @override
  bool shouldRepaint(covariant _ElectricVpnPainter oldDelegate) {
    return oldDelegate.progress != progress ||
        oldDelegate.isConnected != isConnected ||
        oldDelegate.isConnecting != isConnecting ||
        oldDelegate.isSuspended != isSuspended ||
        oldDelegate.isBlue != isBlue;
  }
}

// ========== SERVICE RELAIS PROXY HOTSPOT (NATIF DART, 0 DÉPENDANCE) ==========
class HotspotProxyService {
  HotspotProxyService._();
  static final HotspotProxyService instance = HotspotProxyService._();

  final ValueNotifier<bool> isRunningNotifier = ValueNotifier<bool>(false);
  final ValueNotifier<int> activeClientsNotifier = ValueNotifier<int>(0);
  final ValueNotifier<int> relayedBytesNotifier = ValueNotifier<int>(0);

  ServerSocket? _server;
  int listenPort = 8080;
  String protocolMode = 'HTTP'; // 'HTTP' ou 'SOCKS5'
  int upstreamHttpPort = 10809;
  int upstreamSocksPort = 10808;

  bool get isRunning => isRunningNotifier.value;

  void setUpstreamPorts({required int httpPort, required int socksPort}) {
    upstreamHttpPort = httpPort;
    upstreamSocksPort = socksPort;
  }

  /// Détecte l'adresse IP locale du Hotspot Android (ap0 / wlan / swlan / 192.168.43.1)
  Future<String> detectHotspotIp() async {
    try {
      final interfaces = await NetworkInterface.list(
        includeLoopback: false,
        type: InternetAddressType.IPv4,
      );

      // 1. Priorité aux sous-réseaux Hotspot Android standards
      for (final iface in interfaces) {
        final name = iface.name.toLowerCase();
        for (final addr in iface.addresses) {
          final ip = addr.address;
          if (ip.startsWith('192.168.43.') ||
              ip.startsWith('192.168.49.') ||
              ip.startsWith('192.168.137.')) {
            return ip;
          }
          if ((name.contains('ap') ||
                  name.contains('swlan') ||
                  name.contains('rndis')) &&
              ip.startsWith('192.168.')) {
            return ip;
          }
        }
      }

      // 2. Fallback sur interface Wi-Fi locale (192.168.x.x / 10.x.x.x)
      for (final iface in interfaces) {
        final name = iface.name.toLowerCase();
        if (name.contains('tun') || name.contains('rmnet')) continue;
        for (final addr in iface.addresses) {
          final ip = addr.address;
          if (ip.startsWith('192.168.') || ip.startsWith('10.')) {
            return ip;
          }
        }
      }
    } catch (_) {}
    return '192.168.43.1';
  }

  Future<void> start({required int port, required String mode}) async {
    await stop();
    listenPort = port;
    protocolMode = mode;

    _server = await ServerSocket.bind(
      InternetAddress.anyIPv4,
      listenPort,
      shared: true,
    );
    isRunningNotifier.value = true;

    _server!.listen(
      (Socket client) {
        _handleClient(client);
      },
      onError: (_) {},
      onDone: () {
        isRunningNotifier.value = false;
      },
    );
  }

  Future<void> _handleClient(Socket client) async {
    activeClientsNotifier.value = activeClientsNotifier.value + 1;
    Socket? upstream;
    bool closed = false;

    void closeBoth() {
      if (closed) return;
      closed = true;
      activeClientsNotifier.value =
          (activeClientsNotifier.value - 1).clamp(0, 9999);
      try {
        client.destroy();
      } catch (_) {}
      try {
        upstream?.destroy();
      } catch (_) {}
    }

    try {
      final targetPort =
          protocolMode == 'SOCKS5' ? upstreamSocksPort : upstreamHttpPort;
      upstream = await Socket.connect(
        InternetAddress.loopbackIPv4,
        targetPort,
        timeout: const Duration(seconds: 6),
      );

      client.listen(
        (Uint8List data) {
          relayedBytesNotifier.value = relayedBytesNotifier.value + data.length;
          try {
            upstream?.add(data);
          } catch (_) {
            closeBoth();
          }
        },
        onError: (_) => closeBoth(),
        onDone: closeBoth,
        cancelOnError: true,
      );

      upstream.listen(
        (Uint8List data) {
          relayedBytesNotifier.value = relayedBytesNotifier.value + data.length;
          try {
            client.add(data);
          } catch (_) {
            closeBoth();
          }
        },
        onError: (_) => closeBoth(),
        onDone: closeBoth,
        cancelOnError: true,
      );
    } catch (_) {
      closeBoth();
    }
  }

  Future<void> stop() async {
    try {
      await _server?.close();
    } catch (_) {}
    _server = null;
    isRunningNotifier.value = false;
    activeClientsNotifier.value = 0;
  }
}

// ========== PAGE PARTAGE VPN VIA HOTSPOT ==========
class HotspotSharePage extends StatefulWidget {
  final bool isVpnConnected;
  final bool isLight;
  final Function(String) onLog;

  const HotspotSharePage({
    super.key,
    required this.isVpnConnected,
    required this.isLight,
    required this.onLog,
  });

  @override
  State<HotspotSharePage> createState() => _HotspotSharePageState();
}

class _HotspotSharePageState extends State<HotspotSharePage> {
  final TextEditingController _portCtrl = TextEditingController(text: '8080');
  String _hotspotIp = '192.168.43.1';
  String _protocolMode = 'HTTP';
  bool _detectingIp = false;

  bool get isLight => widget.isLight;
  Color get bg => isLight ? const Color(0xFFF4F7FB) : const Color(0xFF0B1120);
  Color get card => isLight ? Colors.white : const Color(0xFF111A2E);
  Color get surface => isLight ? const Color(0xFFEEF2F7) : const Color(0xFF163266);
  Color get text => isLight ? const Color(0xFF0F172A) : Colors.white;
  Color get text2 => isLight ? const Color(0xFF475569) : const Color(0xFF96B8EE);
  Color get text3 => isLight ? const Color(0xFF94A3B8) : const Color(0xFF6B93D6);
  Color get border => isLight ? const Color(0xFFE2E8F0) : const Color(0xFF214482);
  Color get orangeAccent => const Color(0xFF2563EB);
  Color get green => const Color(0xFF10B981);

  @override
  void initState() {
    super.initState();
    _loadPrefsAndIp();
  }

  Future<void> _loadPrefsAndIp() async {
    final p = await SharedPreferences.getInstance();
    final savedPort = p.getInt('hotspot_proxy_port') ?? 8080;
    final savedMode = p.getString('hotspot_proxy_mode') ?? 'HTTP';
    if (mounted) {
      setState(() {
        _portCtrl.text = savedPort.toString();
        _protocolMode = savedMode == 'SOCKS5' ? 'SOCKS5' : 'HTTP';
      });
    }
    await _refreshIp();
  }

  Future<void> _refreshIp() async {
    if (mounted) setState(() => _detectingIp = true);
    final ip = await HotspotProxyService.instance.detectHotspotIp();
    if (mounted) {
      setState(() {
        _hotspotIp = ip;
        _detectingIp = false;
      });
    }
  }

  String _formatBytes(int bytes) {
    if (bytes < 1024) return "$bytes B";
    if (bytes < 1024 * 1024) return "${(bytes / 1024).toStringAsFixed(1)} KB";
    if (bytes < 1024 * 1024 * 1024) {
      return "${(bytes / (1024 * 1024)).toStringAsFixed(2)} MB";
    }
    return "${(bytes / (1024 * 1024 * 1024)).toStringAsFixed(2)} GB";
  }

  Future<void> _toggleHotspotRelay() async {
    final service = HotspotProxyService.instance;
    if (service.isRunning) {
      await service.stop();
      widget.onLog("Partage Hotspot VPN arrêté");
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text("Partage Hotspot désactivé")),
        );
      }
      return;
    }

    final parsedPort = int.tryParse(_portCtrl.text.trim());
    if (parsedPort == null || parsedPort < 1024 || parsedPort > 65535) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text("Port invalide (1024 - 65535)")),
      );
      return;
    }

    try {
      final p = await SharedPreferences.getInstance();
      await p.setInt('hotspot_proxy_port', parsedPort);
      await p.setString('hotspot_proxy_mode', _protocolMode);

      await service.start(port: parsedPort, mode: _protocolMode);
      await _refreshIp();
      widget.onLog("Partage Hotspot activé sur $_hotspotIp:$parsedPort ($_protocolMode)");
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              widget.isVpnConnected
                  ? "Partage VPN actif sur $_hotspotIp:$parsedPort"
                  : "Relais prêt ($_hotspotIp:$parsedPort). Connectez le VPN !",
            ),
          ),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text("Impossible d'ouvrir le port $parsedPort : $e")),
        );
      }
    }
  }

  void _copyValue(String label, String value) {
    Clipboard.setData(ClipboardData(text: value));
    ScaffoldMessenger.of(context).hideCurrentSnackBar();
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text("$label copié : $value")),
    );
  }

  @override
  void dispose() {
    _portCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: bg,
      appBar: AppBar(
        title: Row(
          children: [
            const OrangeShield(size: 28),
            const SizedBox(width: 10),
            Expanded(
              child: Text(
                "Partage VPN Hotspot",
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 17.5,
                  fontWeight: FontWeight.w800,
                  color: text,
                  letterSpacing: -0.3,
                ),
              ),
            ),
          ],
        ),
        backgroundColor: Colors.transparent,
        elevation: 0,
        scrolledUnderElevation: 0,
        iconTheme: IconThemeData(color: text),
      ),
      body: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(20, 8, 20, 28),
        child: ValueListenableBuilder<bool>(
          valueListenable: HotspotProxyService.instance.isRunningNotifier,
          builder: (context, isRunning, _) {
            final activeColor = isRunning ? green : orangeAccent;
            return Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                // Carte statut principal avec anneau tactile premium
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.all(22),
                  decoration: BoxDecoration(
                    color: card,
                    borderRadius: BorderRadius.circular(24),
                    border: Border.all(
                      color: isRunning ? green.withOpacity(0.45) : border,
                    ),
                    boxShadow: isLight
                        ? [
                            BoxShadow(
                              color: Colors.black.withOpacity(0.035),
                              blurRadius: 16,
                              offset: const Offset(0, 6),
                            ),
                          ]
                        : null,
                  ),
                  child: Column(
                    children: [
                      GestureDetector(
                        onTap: _toggleHotspotRelay,
                        child: Container(
                          width: 96,
                          height: 96,
                          decoration: BoxDecoration(
                            shape: BoxShape.circle,
                            color: activeColor.withOpacity(0.10),
                            border: Border.all(
                              color: activeColor.withOpacity(isRunning ? 0.55 : 0.25),
                              width: 1.5,
                            ),
                            boxShadow: isRunning
                                ? [
                                    BoxShadow(
                                      color: green.withOpacity(0.28),
                                      blurRadius: 24,
                                      spreadRadius: 2,
                                    ),
                                  ]
                                : null,
                          ),
                          child: Icon(
                            Icons.wifi_tethering_rounded,
                            size: 42,
                            color: activeColor,
                          ),
                        ),
                      ),
                      const SizedBox(height: 14),
                      Text(
                        isRunning
                            ? "Relais Hotspot Actif"
                            : "Partager la connexion VPN",
                        style: TextStyle(
                          fontSize: 18,
                          fontWeight: FontWeight.w800,
                          color: text,
                          letterSpacing: -0.3,
                        ),
                      ),
                      const SizedBox(height: 5),
                      Text(
                        isRunning
                            ? "Saisissez les paramètres proxy ci-dessous sur l'autre téléphone connecté à votre Wi-Fi."
                            : "Permet à un second appareil de naviguer via XB TUNNEL depuis votre point d'accès.",
                        textAlign: TextAlign.center,
                        style: TextStyle(fontSize: 12.5, color: text2, height: 1.4),
                      ),
                      if (!widget.isVpnConnected) ...[
                        const SizedBox(height: 14),
                        Container(
                          width: double.infinity,
                          padding: const EdgeInsets.all(12),
                          decoration: BoxDecoration(
                            color: orangeAccent.withOpacity(0.08),
                            borderRadius: BorderRadius.circular(14),
                            border: Border.all(
                                color: orangeAccent.withOpacity(0.30)),
                          ),
                          child: Row(
                            children: [
                              Icon(Icons.info_outline_rounded,
                                  color: orangeAccent, size: 18),
                              const SizedBox(width: 9),
                              Expanded(
                                child: Text(
                                  "Connectez d'abord XB TUNNEL sur l'écran principal.",
                                  style: TextStyle(
                                    fontSize: 12,
                                    color: text,
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],
                      const SizedBox(height: 18),
                      SizedBox(
                        width: double.infinity,
                        child: ElevatedButton.icon(
                          onPressed: _toggleHotspotRelay,
                          icon: Icon(
                            isRunning
                                ? Icons.stop_circle_rounded
                                : Icons.play_circle_fill_rounded,
                            size: 20,
                          ),
                          label: Text(
                            isRunning
                                ? "Arrêter le partage"
                                : "Activer le partage Hotspot",
                            style: const TextStyle(
                              fontWeight: FontWeight.w800,
                              fontSize: 14.5,
                            ),
                          ),
                          style: ElevatedButton.styleFrom(
                            backgroundColor: isRunning
                                ? const Color(0xFFEF4444)
                                : orangeAccent,
                            foregroundColor: Colors.white,
                            elevation: 0,
                            padding: const EdgeInsets.symmetric(vertical: 14),
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(14),
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(height: 18),
                      Divider(height: 1, color: border),
                      const SizedBox(height: 14),
                      Row(
                        children: [
                          Expanded(
                            child: ValueListenableBuilder<int>(
                              valueListenable: HotspotProxyService
                                  .instance.activeClientsNotifier,
                              builder: (_, clients, __) => Column(
                                children: [
                                  Text(
                                    "$clients",
                                    style: TextStyle(
                                      fontSize: 18,
                                      fontWeight: FontWeight.w800,
                                      fontFamily: 'monospace',
                                      color: isRunning ? green : text,
                                    ),
                                  ),
                                  const SizedBox(height: 2),
                                  Text(
                                    "Connexions",
                                    style: TextStyle(fontSize: 11, color: text3, fontWeight: FontWeight.w600),
                                  ),
                                ],
                              ),
                            ),
                          ),
                          Container(width: 1, height: 32, color: border),
                          Expanded(
                            child: ValueListenableBuilder<int>(
                              valueListenable: HotspotProxyService
                                  .instance.relayedBytesNotifier,
                              builder: (_, bytes, __) => Column(
                                children: [
                                  Text(
                                    _formatBytes(bytes),
                                    style: TextStyle(
                                      fontSize: 16.5,
                                      fontWeight: FontWeight.w800,
                                      fontFamily: 'monospace',
                                      color: orangeAccent,
                                    ),
                                  ),
                                  const SizedBox(height: 2),
                                  Text(
                                    "Trafic partagé",
                                    style: TextStyle(fontSize: 11, color: text3, fontWeight: FontWeight.w600),
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),

                const SizedBox(height: 22),

                Padding(
                  padding: const EdgeInsets.only(left: 4),
                  child: Text(
                    "PARAMÈTRES PROXY",
                    style: TextStyle(
                      color: orangeAccent,
                      fontSize: 10.5,
                      fontWeight: FontWeight.w800,
                      letterSpacing: 1.0,
                    ),
                  ),
                ),
                const SizedBox(height: 8),
                Container(
                  padding: const EdgeInsets.all(18),
                  decoration: BoxDecoration(
                    color: card,
                    borderRadius: BorderRadius.circular(20),
                    border: Border.all(color: border),
                    boxShadow: isLight
                        ? [
                            BoxShadow(
                              color: Colors.black.withOpacity(0.03),
                              blurRadius: 12,
                              offset: const Offset(0, 4),
                            ),
                          ]
                        : null,
                  ),
                  child: Column(
                    children: [
                      Row(
                        children: [
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  "Adresse IP du Hotspot (Hôte)",
                                  style: TextStyle(fontSize: 11.5, color: text2, fontWeight: FontWeight.w600),
                                ),
                                const SizedBox(height: 4),
                                Text(
                                  _detectingIp ? "Détection..." : _hotspotIp,
                                  style: TextStyle(
                                    fontSize: 18,
                                    fontWeight: FontWeight.w800,
                                    fontFamily: 'monospace',
                                    color: orangeAccent,
                                  ),
                                ),
                              ],
                            ),
                          ),
                          IconButton(
                            onPressed: _refreshIp,
                            tooltip: "Actualiser l'IP Hotspot",
                            icon: Icon(Icons.refresh_rounded, color: text2),
                          ),
                          IconButton(
                            onPressed: () =>
                                _copyValue("Adresse IP", _hotspotIp),
                            tooltip: "Copier l'IP",
                            icon: Icon(Icons.copy_rounded, color: orangeAccent),
                          ),
                        ],
                      ),
                      Divider(height: 24, color: border),
                      Row(
                        children: [
                          Expanded(
                            child: TextField(
                              controller: _portCtrl,
                              enabled: !isRunning,
                              keyboardType: TextInputType.number,
                              style: TextStyle(
                                color: text,
                                fontFamily: 'monospace',
                                fontWeight: FontWeight.w800,
                                fontSize: 15,
                              ),
                              decoration: InputDecoration(
                                labelText: "Port Proxy",
                                labelStyle: TextStyle(color: text2, fontSize: 12),
                                filled: true,
                                fillColor: surface,
                                border: OutlineInputBorder(
                                  borderRadius: BorderRadius.circular(14),
                                  borderSide: BorderSide(color: border),
                                ),
                                enabledBorder: OutlineInputBorder(
                                  borderRadius: BorderRadius.circular(14),
                                  borderSide: BorderSide(color: border),
                                ),
                                focusedBorder: OutlineInputBorder(
                                  borderRadius: BorderRadius.circular(14),
                                  borderSide: BorderSide(color: orangeAccent, width: 1.5),
                                ),
                                contentPadding: const EdgeInsets.symmetric(
                                    horizontal: 14, vertical: 12),
                              ),
                            ),
                          ),
                          const SizedBox(width: 10),
                          Container(
                            padding: const EdgeInsets.symmetric(horizontal: 10),
                            decoration: BoxDecoration(
                              color: surface,
                              borderRadius: BorderRadius.circular(14),
                              border: Border.all(color: border),
                            ),
                            child: DropdownButtonHideUnderline(
                              child: DropdownButton<String>(
                                value: _protocolMode,
                                dropdownColor: card,
                                borderRadius: BorderRadius.circular(14),
                                style: TextStyle(
                                  color: orangeAccent,
                                  fontWeight: FontWeight.w800,
                                  fontSize: 13,
                                ),
                                items: const [
                                  DropdownMenuItem(
                                      value: 'HTTP', child: Text('HTTP')),
                                  DropdownMenuItem(
                                      value: 'SOCKS5', child: Text('SOCKS5')),
                                ],
                                onChanged: isRunning
                                    ? null
                                    : (v) {
                                        if (v != null) {
                                          setState(() => _protocolMode = v);
                                        }
                                      },
                              ),
                            ),
                          ),
                          IconButton(
                            onPressed: () =>
                                _copyValue("Port", _portCtrl.text.trim()),
                            tooltip: "Copier le port",
                            icon: Icon(Icons.copy_rounded, color: orangeAccent),
                          ),
                        ],
                      ),
                      const SizedBox(height: 14),
                      SizedBox(
                        width: double.infinity,
                        child: OutlinedButton.icon(
                          onPressed: () => _copyValue(
                            "Configuration Hotspot",
                            "Proxy XB TUNNEL\nHôte : $_hotspotIp\nPort : ${_portCtrl.text.trim()}\nMode : $_protocolMode",
                          ),
                          icon: Icon(Icons.share_rounded,
                              size: 16, color: orangeAccent),
                          label: Text(
                            "Copier la configuration Hotspot",
                            style: TextStyle(
                              color: orangeAccent,
                              fontWeight: FontWeight.w700,
                              fontSize: 13,
                            ),
                          ),
                          style: OutlinedButton.styleFrom(
                            side: BorderSide(
                                color: orangeAccent.withOpacity(0.5)),
                            padding: const EdgeInsets.symmetric(vertical: 12),
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(14),
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),

                const SizedBox(height: 22),

                Padding(
                  padding: const EdgeInsets.only(left: 4),
                  child: Text(
                    "GUIDE DE CONNEXION",
                    style: TextStyle(
                      color: orangeAccent,
                      fontSize: 10.5,
                      fontWeight: FontWeight.w800,
                      letterSpacing: 1.0,
                    ),
                  ),
                ),
                const SizedBox(height: 8),
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.all(18),
                  decoration: BoxDecoration(
                    color: card,
                    borderRadius: BorderRadius.circular(20),
                    border: Border.all(color: border),
                    boxShadow: isLight
                        ? [
                            BoxShadow(
                              color: Colors.black.withOpacity(0.03),
                              blurRadius: 12,
                              offset: const Offset(0, 4),
                            ),
                          ]
                        : null,
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      _stepItem(
                        "1",
                        "Activez le Point d'accès Wi-Fi sur ce téléphone et connectez le 2e appareil.",
                      ),
                      const SizedBox(height: 12),
                      _stepItem(
                        "2",
                        "Connectez XB TUNNEL puis activez « Partage Hotspot » ci-dessus.",
                      ),
                      const SizedBox(height: 12),
                      _stepItem(
                        "3",
                        "Sur le 2e téléphone : Wi-Fi → Modifier le réseau → Options avancées → Proxy Manuel.",
                      ),
                      const SizedBox(height: 12),
                      _stepItem(
                        "4",
                        "Saisissez Hôte = $_hotspotIp et Port = ${_portCtrl.text.trim()}, puis Enregistrer.",
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 20),
              ],
            );
          },
        ),
      ),
    );
  }

  Widget _stepItem(String num, String textContent) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Container(
          width: 24,
          height: 24,
          alignment: Alignment.center,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            color: orangeAccent.withOpacity(0.12),
          ),
          child: Text(
            num,
            style: TextStyle(
              color: orangeAccent,
              fontWeight: FontWeight.w800,
              fontSize: 11.5,
            ),
          ),
        ),
        const SizedBox(width: 12),
        Expanded(
          child: Text(
            textContent,
            style: TextStyle(fontSize: 12.5, color: text2, height: 1.45),
          ),
        ),
      ],
    );
  }
}
