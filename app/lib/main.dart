import 'package:flutter/material.dart';

import 'api/api_client.dart';
import 'auth/business.dart';
import 'auth/business_code_screen.dart';
import 'auth/login_screen.dart';
import 'auth/session.dart';
import 'auth/token_store.dart';
import 'bridge/bridge_screen.dart';
import 'config.dart';
import 'home/home_shell.dart';
import 'net/site_trust.dart';
import 'station/station_devices.dart';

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
  // The business decides the backend address, so it is known before the session is restored.
  business.restore().then((_) => session.restore());
  runApp(
    PosApp(
      session: session,
      business: business,
      stationDevices: StationDevices.platform(),
      bridge: BridgeSetup.platform(),
    ),
  );
}

class PosApp extends StatelessWidget {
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
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'paynesh POS',
      theme: ThemeData(colorSchemeSeed: Colors.lightBlueAccent, useMaterial3: true),
      // The Print bridge screen (design D10); also opened by its address, e.g.
      // a kiosk window on https://pos.example.ch/#/bridge.
      routes: {
        BridgeScreen.route: (_) =>
            BridgeScreen(setup: bridge, baseUrl: () => session.api.baseUrl, keepAwake: stationDevices.keepAwake),
      },
      home: ListenableBuilder(
        listenable: Listenable.merge([session, business]),
        builder: (context, _) => switch (session.status) {
          _ when business?.needsCode ?? false =>
            BusinessCodeScreen(business: business!, session: session),
          SessionStatus.restoring =>
            const Scaffold(body: Center(child: CircularProgressIndicator())),
          SessionStatus.loggedOut => LoginScreen(session: session, business: business, bridgeStore: bridge.store),
          SessionStatus.loggedIn => HomeShell(session: session, stationDevices: stationDevices, bridge: bridge),
        },
      ),
    );
  }
}
