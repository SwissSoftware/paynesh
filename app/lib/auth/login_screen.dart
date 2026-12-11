import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../api/api_client.dart';
import '../branding/paynesh_logo.dart';
import '../bridge/bridge_screen.dart';
import '../bridge/bridge_store.dart';
import 'business.dart';
import 'session.dart';

class LoginScreen extends StatefulWidget {
  const LoginScreen({
    super.key,
    required this.session,
    this.business,
    this.bridgeStore,
  });

  /// When this device holds a bridge token, "Print bridge" opens the Print
  /// bridge screen without a PIN (change add-escpos-printers, design D10).
  final BridgeStore? bridgeStore;

  final SessionController session;

  /// Set in store builds: the screen shows the business and offers to change
  /// it (spec app-business-connection, "Change the business").
  final BusinessController? business;

  @override
  State<LoginScreen> createState() => _LoginScreenState();
}

class _LoginScreenState extends State<LoginScreen> {
  final _username = TextEditingController();
  final _pin = TextEditingController();
  bool _busy = false;
  String? _error;

  /// Whether this device has a paired USB printer.
  bool _paired = false;
  int _pairingCheck = 0;

  @override
  void initState() {
    super.initState();
    widget.bridgeStore?.addListener(_checkPaired);
    _checkPaired();
  }

  @override
  void didUpdateWidget(covariant LoginScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.bridgeStore != widget.bridgeStore) {
      oldWidget.bridgeStore?.removeListener(_checkPaired);
      widget.bridgeStore?.addListener(_checkPaired);
      _checkPaired();
    }
  }

  Future<void> _checkPaired() async {
    final check = ++_pairingCheck;
    final store = widget.bridgeStore;
    if (store == null) {
      if (mounted) setState(() => _paired = false);
      return;
    }
    try {
      final paired = (await store.list()).isNotEmpty;
      if (mounted && check == _pairingCheck) setState(() => _paired = paired);
    } catch (_) {
      // No storage: no bridge entry.
    }
  }

  Future<void> _openBridge() async {
    await Navigator.of(context).pushNamed(BridgeScreen.route);
    await _checkPaired();
  }

  Future<void> _submit() async {
    if (_username.text.trim().isEmpty || _pin.text.isEmpty) {
      setState(() => _error = 'Enter username and PIN');
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await widget.session.login(_username.text.trim(), _pin.text);
    } on ApiError catch (e) {
      if (!mounted) return;
      setState(() {
        _error = e.message;
        _pin.clear();
      });
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _changeBusiness() async {
    setState(() => _busy = true);
    // Ends any session of this business on the device before the address changes.
    await widget.session.logout();
    await widget.business!.forget();
  }

  @override
  void dispose() {
    widget.bridgeStore?.removeListener(_checkPaired);
    _username.dispose();
    _pin.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final notice = widget.session.notice;
    final business = widget.business;
    return Scaffold(
      body: Center(
        // Scrolls when the keyboard leaves too little room (design D4).
        child: SingleChildScrollView(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 360),
            child: Padding(
              padding: const EdgeInsets.all(24),
              child: AutofillGroup(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    const Center(child: PayneshLogo.full()),
                    if (business != null && business.chooses) ...[
                      const SizedBox(height: 8),
                      Text(
                        business.name ?? business.code ?? '',
                        key: const Key('login-business-name'),
                        style: Theme.of(context).textTheme.titleMedium,
                        textAlign: TextAlign.center,
                      ),
                    ],
                    const SizedBox(height: 24),
                    if (notice != null && _error == null) ...[
                      Text(notice, textAlign: TextAlign.center),
                      const SizedBox(height: 12),
                    ],
                    TextField(
                      key: const Key('login-username'),
                      controller: _username,
                      decoration: const InputDecoration(labelText: 'Username'),
                      autofillHints: const [AutofillHints.username],
                      textInputAction: TextInputAction.next,
                      enabled: !_busy,
                    ),
                    const SizedBox(height: 12),
                    TextField(
                      key: const Key('login-pin'),
                      controller: _pin,
                      decoration: const InputDecoration(labelText: 'PIN'),
                      obscureText: true,
                      keyboardType: TextInputType.number,
                      inputFormatters: [
                        FilteringTextInputFormatter.digitsOnly,
                        LengthLimitingTextInputFormatter(8),
                      ],
                      onSubmitted: (_) => _submit(),
                      enabled: !_busy,
                    ),
                    const SizedBox(height: 12),
                    if (_error != null)
                      Text(
                        _error!,
                        style: TextStyle(
                          color: Theme.of(context).colorScheme.error,
                        ),
                        textAlign: TextAlign.center,
                      ),
                    const SizedBox(height: 12),
                    FilledButton(
                      key: const Key('login-submit'),
                      onPressed: _busy ? null : _submit,
                      child: _busy
                          ? const SizedBox.square(
                              dimension: 20,
                              child: CircularProgressIndicator(strokeWidth: 2),
                            )
                          : const Text('Log in'),
                    ),
                    if (_paired) ...[
                      const SizedBox(height: 24),
                      OutlinedButton.icon(
                        key: const Key('login-bridge'),
                        onPressed: _busy ? null : _openBridge,
                        icon: const Icon(Icons.print_outlined),
                        label: const Text('Print bridge'),
                      ),
                    ],
                    if (business != null && business.chooses) ...[
                      const SizedBox(height: 12),
                      TextButton(
                        key: const Key('change-business'),
                        onPressed: _busy ? null : _changeBusiness,
                        child: const Text('Change business'),
                      ),
                    ],
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
