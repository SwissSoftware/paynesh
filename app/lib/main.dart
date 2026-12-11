import 'dart:async';

import 'package:flutter/material.dart';

import 'api/api_client.dart';
import 'auth/business.dart';
import 'auth/business_code_screen.dart';
import 'auth/login_screen.dart';
import 'auth/session.dart';
import 'auth/token_store.dart';
import 'branding/paynesh_logo.dart';
import 'bridge/bridge_controller.dart';
import 'bridge/bridge_screen.dart';
import 'config.dart';
import 'home/home_shell.dart';
import 'net/site_trust.dart';
import 'station/station_devices.dart';
import 'ui/phone_theme.dart';

void main() {
  // The session restore below reads the token over a platform channel (secure storage on mobile).
  WidgetsFlutterBinding.ensureInitialized();
  installSiteTrust();
  final api = ApiClient(baseUrl: apiBaseUrl, tokenStore: TokenStore.forPlatform());
  final business = BusinessController.forBuild(
    api,
    cloudDomain: cloudDomain,
    hasFixedAddress: hasFixedApiBaseUrl,
  );
  final session = SessionController(api);
  runApp(
    PosApp(
      session: session,
      business: business,
      stationDevices: StationDevices.platform(),
      bridge: BridgeSetup.platform(),
    ),
  );
}

class PosApp extends StatefulWidget {
  const PosApp({
    super.key,
    required this.session,
    required this.stationDevices,
    required this.bridge,
    this.business,
  });

  /// USB printers and bridge tokens of this device (change
  /// add-escpos-printers); tests pass fakes.
  final BridgeSetup bridge;

  final SessionController session;

  /// Which installation the app talks to; null for a build with a fixed
  /// address (spec app-business-connection).
  final BusinessController? business;

  /// Sound and keep-awake for the station screen; tests pass fakes.
  final StationDevices stationDevices;

  @override
  State<PosApp> createState() => _PosAppState();
}

class _PosAppState extends State<PosApp> {
  // Same seed as the logo's brand blue (change add-app-logo).
  static final _theme = ThemeData(colorSchemeSeed: PayneshLogo.brandSeed, useMaterial3: true);
  static final _phoneTheme = phoneTheme(_theme);

  bool _businessRestored = false;
  late final BridgeController _bridgeController = BridgeController(
    store: widget.bridge.store,
    port: widget.bridge.port,
    httpClient: widget.bridge.httpClient,
  );

  @override
  void initState() {
    super.initState();
    widget.business?.addListener(_businessChanged);
    unawaited(_restore());
  }

  Future<void> _restore() async {
    await widget.business?.restore();
    if (!mounted) return;
    _businessRestored = true;
    await _updateBridgeContext(initial: true);
    if (!mounted) return;
    await widget.session.restore();
  }

  void _businessChanged() {
    if (_businessRestored) unawaited(_updateBridgeContext());
  }

  Future<void> _updateBridgeContext({bool initial = false}) {
    final business = widget.business;
    return _bridgeController.setContext(
      baseUrl: widget.session.api.baseUrl,
      businessCode: business?.chooses == true ? business!.code : null,
      enabled: business?.needsCode != true,
      migrateLegacy: initial && business?.chooses == true && business?.code != null,
      quarantineLegacy: initial && business?.needsCode == true,
    );
  }

  @override
  void dispose() {
    widget.business?.removeListener(_businessChanged);
    _bridgeController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'PayNesh POS',
      theme: _theme,
      // Phone sizing below the breakpoint (change phone-friendly-ui, design
      // D1). Always the same Theme widget, so crossing the breakpoint keeps
      // the state below it, such as the order being built.
      builder: (context, child) => Theme(
        data: MediaQuery.sizeOf(context).width < phoneBreakpoint ? _phoneTheme : _theme,
        child: child ?? const SizedBox.shrink(),
      ),
      // The Print bridge screen (design D10); also opened by its address, e.g.
      // a kiosk window on https://pos.example.ch/#/bridge.
      routes: {
        BridgeScreen.route: (_) => BridgeScreen(controller: _bridgeController, keepAwake: widget.stationDevices.keepAwake),
      },
      home: ListenableBuilder(
        listenable: Listenable.merge([widget.session, widget.business]),
        builder: (context, _) => switch (widget.session.status) {
          SessionStatus.restoring =>
            const Scaffold(
              key: Key('restoring'),
              body: Center(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    PayneshLogo.mark(),
                    SizedBox(height: 32),
                    CircularProgressIndicator(),
                  ],
                ),
              ),
            ),
          _ when widget.business?.needsCode ?? false =>
            BusinessCodeScreen(business: widget.business!, session: widget.session),
          SessionStatus.loggedOut =>
            LoginScreen(session: widget.session, business: widget.business, bridgeStore: widget.bridge.store),
          SessionStatus.loggedIn => HomeShell(
              session: widget.session,
              stationDevices: widget.stationDevices,
              bridge: widget.bridge,
            ),
        },
      ),
    );
  }
}
