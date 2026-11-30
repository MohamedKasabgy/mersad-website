import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart' hide Badge;
import 'package:flutter/services.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:go_router/go_router.dart';

import 'state.dart';
import 'ui.dart';
import 'rider_scene.dart';

class AuthPage extends StatefulWidget {
  const AuthPage({
    super.key,
    required this.state,
    required this.role,
    required this.stage,
  });
  final AppState state;
  final String role, stage;
  @override
  State<AuthPage> createState() => _AuthPageState();
}

class _AuthPageState extends State<AuthPage> {
  final form = GlobalKey<FormState>();
  final name = TextEditingController(),
      managerName = TextEditingController(),
      email = TextEditingController(),
      password = TextEditingController(),
      confirm = TextEditingController(),
      phone = TextEditingController(),
      code = TextEditingController(),
      national = TextEditingController(),
      license = TextEditingController(),
      registration = TextEditingController();
  final otp = List.generate(6, (_) => TextEditingController());
  bool remember = false, busy = false, agreed = true;
  String? error, chosenDevice;
  List<Map<String, dynamic>> devices = [];
  Timer? _splashTimer, _reviewTimer;
  bool get manager => widget.role == 'manager';
  bool get fixture => widget.state.previewMode;
  void go(String screen) => context.go('/${widget.role}/$screen');
  TextStyle type(
    double size, {
    FontWeight weight = FontWeight.w400,
    Color? color,
    double? height,
  }) => (manager ? tx : txRider)(
    size,
    weight: weight,
    color: color ?? (manager ? C.ink : RiderC.ink),
  ).copyWith(height: height);
  @override
  void initState() {
    super.initState();
    agreed = fixture;
    _scheduleSplash();
    if (!fixture && manager && widget.stage == 'under-review') {
      _reviewTimer = Timer.periodic(const Duration(seconds: 10), (_) async {
        try {
          await widget.state.refreshCompanyStatus();
          if (mounted && !widget.state.companyPending) go('company-code');
        } catch (_) {
          /* Keep pending status on an unavailable network. */
        }
      });
    }
    password.addListener(() {
      if (mounted) setState(() {});
    });
    if (fixture) {
      if (!manager && widget.stage == 'create-account') {
        name.text = 'Ahmed Al-Harbi';
        national.text = '1XXXXXXXXX';
        license.text = 'XXXXXXXXXX';
        phone.text = '+966 5XXXXXXXX';
        email.text = 'ahmed@example.com';
        password.text = 'Demo123456';
        confirm.text = password.text;
      }
      if (widget.stage == 'forgot-password') {
        email.text = manager ? 'name@company.com' : 'ahmed@example.com';
      }
      if (widget.stage == 'link-company') code.text = 'HS001';
      if (widget.stage == 'verify-phone') {
        for (var i = 0; i < 6; i++) {
          otp[i].text = '482719'[i];
        }
      }
      if (widget.stage == 'connect-device') {
        devices = [
          {'id': 'DC:A6:32:9F:B1:4C', 'name': 'MERSAD-ESP32'},
        ];
        chosenDevice = devices.first['id'];
      }
    } else if (widget.stage == 'connect-device') {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        scanDevices();
      });
    }
  }

  void _scheduleSplash() {
    _splashTimer?.cancel();
    if (!fixture && !manager && widget.stage == 'splash') {
      _splashTimer = Timer(const Duration(milliseconds: 1500), () {
        if (mounted && !fixture && widget.stage == 'splash') go('welcome');
      });
    }
  }

  @override
  void didUpdateWidget(covariant AuthPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.stage != widget.stage || oldWidget.role != widget.role) {
      _scheduleSplash();
    }
  }

  @override
  void dispose() {
    _splashTimer?.cancel();
    _reviewTimer?.cancel();
    for (final c in [
      name,
      managerName,
      email,
      password,
      confirm,
      phone,
      code,
      national,
      license,
      registration,
      ...otp,
    ]) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> run(Future<void> Function() action) async {
    if (busy) return;
    setState(() => busy = true);
    try {
      await action();
    } catch (e) {
      if (mounted) toast(context, readableError(e));
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  void unavailable(String message) => toast(context, message);
  String? riderRegistrationPassword(String? value) {
    final basic = passwordField(value);
    if (basic != null) return basic;
    if (!RegExp('[A-Z]').hasMatch(value ?? '') ||
        !RegExp('[0-9]').hasMatch(value ?? '')) {
      return 'Include an uppercase letter and a number.';
    }
    return null;
  }

  Future<void> signIn() async {
    if (fixture) {
      go(manager ? 'dashboard' : 'home');
      return;
    }
    if (!form.currentState!.validate()) {
      unavailable(error ?? 'Check the highlighted account details.');
      return;
    }
    await widget.state.authenticate(
      role: widget.role,
      email: email.text.trim(),
      password: password.text,
      remember: manager ? remember : true,
    );
    if (mounted && widget.state.lastError.startsWith('Biometric')) {
      unavailable(widget.state.lastError);
    }
    if (mounted) {
      go(
        manager
            ? (widget.state.companyPending ? 'under-review' : 'dashboard')
            : 'home',
      );
    }
  }

  Future<void> register() async {
    if (fixture) {
      go(manager ? 'under-review' : 'verify-phone');
      return;
    }
    if (!form.currentState!.validate()) {
      unavailable(error ?? 'Check the highlighted account details.');
      return;
    }
    if (!agreed) {
      unavailable('Please agree to the terms before continuing.');
      return;
    }
    await widget.state.authenticate(
      role: widget.role,
      email: email.text.trim(),
      password: password.text,
      name: manager ? managerName.text.trim() : name.text.trim(),
      phone: phone.text.trim(),
      companyName: manager ? name.text.trim() : null,
      nationalId: manager ? null : national.text.trim(),
      drivingLicense: manager ? null : license.text.trim(),
      commercialRegistration: manager ? registration.text.trim() : null,
    );
    if (mounted) {
      go(
        manager
            ? (widget.state.companyPending ? 'under-review' : 'company-code')
            : 'link-company',
      );
    }
  }

  Future<void> resetPassword() async {
    if (!form.currentState!.validate()) {
      unavailable(error ?? 'Check the highlighted account details.');
      return;
    }
    if (fixture) {
      go('email-sent');
      return;
    }
    unavailable(
      'Password recovery is not connected. Contact your company administrator.',
    );
  }

  Future<void> scanDevices() async {
    if (fixture) return;
    await run(() async {
      final found = await widget.state.scanBluetooth();
      if (!mounted) return;
      setState(() {
        devices = found;
        if (found.length == 1) chosenDevice = found.first['id'];
      });
    });
  }

  Future<void> connectDevice() async {
    if (fixture) {
      go('device-connected');
      return;
    }
    if (chosenDevice == null) {
      unavailable('Select an available device.');
      return;
    }
    await widget.state.connectBluetooth(chosenDevice!);
    try {
      await widget.state.enablePhoneGps();
    } catch (e) {
      if (mounted) toast(context, readableError(e));
    }
    if (mounted) go('device-connected');
  }

  Widget link(String label, VoidCallback action, {double size = 14}) =>
      TextButton(
        onPressed: busy ? null : action,
        style: TextButton.styleFrom(
          foregroundColor: C.purple,
          textStyle: type(size, weight: FontWeight.w700),
          padding: const EdgeInsets.symmetric(horizontal: 4),
          minimumSize: const Size(44, 40),
        ),
        child: Text(label),
      );
  Widget footer(
    String prefix,
    String label,
    VoidCallback action, {
    double size = 14,
  }) => Wrap(
    alignment: WrapAlignment.center,
    crossAxisAlignment: WrapCrossAlignment.center,
    children: [
      Text(prefix, style: type(size, color: manager ? C.muted : RiderC.muted)),
      link(label, action, size: size),
    ],
  );
  Widget back({String next = 'login'}) => Align(
    alignment: Alignment.centerLeft,
    child: SizedBox(
      width: 44,
      height: 44,
      child: IconButton(
        tooltip: 'Back',
        onPressed: () => go(next),
        style: IconButton.styleFrom(backgroundColor: Colors.white),
        icon: const Icon(Icons.chevron_left, size: 27, color: RiderC.ink),
      ),
    ),
  );
  Widget badgeIcon(IconData icon, {double size = 52}) => Container(
    width: size,
    height: size,
    decoration: BoxDecoration(
      color: C.pale,
      borderRadius: BorderRadius.circular(size * .3),
    ),
    child: Icon(icon, color: C.purple, size: size * .45),
  );
  Widget headline(String title, String subtitle, {double? size}) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Text(
        title,
        style: type(
          size ?? (manager ? 30 : 26),
          weight: FontWeight.w700,
          height: 1.3,
        ),
      ),
      const SizedBox(height: 4),
      Text(
        subtitle,
        style: type(
          manager ? 14.5 : 13,
          color: manager ? C.muted : RiderC.muted,
          height: 1.45,
        ),
      ),
    ],
  );
  Widget input(
    String label,
    TextEditingController controller, {
    IconData? icon,
    String? hint,
    bool secret = false,
    bool inset = false,
    bool outside = false,
    String? Function(String?)? validator,
    TextInputType? keyboard,
    double gap = 8,
  }) => Field(
    label: label,
    controller: controller,
    icon: icon,
    hint: hint,
    password: secret,
    rider: !manager,
    insetLabel: inset,
    externalLabel: outside,
    showLabel: inset || outside,
    bottomGap: gap,
    validator: validator,
    keyboardType: keyboard,
  );
  Widget button(
    String label,
    VoidCallback action, {
    bool outlined = false,
    double? height,
  }) => PrimaryButton(
    label,
    onPressed: busy ? null : action,
    outlined: outlined,
    rider: !manager,
    height: height,
  );
  Widget notice(String message, {IconData icon = Icons.info_outline}) =>
      Container(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
        decoration: BoxDecoration(
          color: C.pale,
          borderRadius: BorderRadius.circular(15),
        ),
        child: Row(
          children: [
            Icon(icon, size: 20, color: C.purple),
            const SizedBox(width: 12),
            Expanded(
              child: Text(
                message,
                style: type(
                  manager ? 13 : 12.5,
                  weight: FontWeight.w600,
                  color: C.purple,
                  height: 1.45,
                ),
              ),
            ),
          ],
        ),
      );
  Widget terms() => Row(
    crossAxisAlignment: CrossAxisAlignment.center,
    children: [
      SizedBox(
        width: 22,
        height: 28,
        child: Checkbox(
          value: agreed,
          onChanged: (v) => setState(() => agreed = v ?? false),
          activeColor: C.purple,
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(5)),
          side: const BorderSide(color: RiderC.border),
        ),
      ),
      const SizedBox(width: 10),
      Expanded(
        child: Wrap(
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            Text(
              'I agree to the ',
              style: type(
                13,
                color: manager ? C.muted : const Color(0xFF5A5670),
              ),
            ),
            _inline(
              manager ? 'Terms' : 'Terms of Use',
              () => unavailable('The terms document has not been provided.'),
            ),
            Text(
              ' and ',
              style: type(
                13,
                color: manager ? C.muted : const Color(0xFF5A5670),
              ),
            ),
            _inline(
              'Privacy Policy',
              () => unavailable('The privacy policy has not been provided.'),
            ),
          ],
        ),
      ),
    ],
  );
  Widget _inline(String text, VoidCallback action) => InkWell(
    onTap: action,
    child: Padding(
      padding: const EdgeInsets.symmetric(vertical: 8),
      child: Text(
        text,
        style: type(13, weight: FontWeight.w700, color: C.purple),
      ),
    ),
  );
  @override
  Widget build(BuildContext context) {
    if (!manager || MediaQuery.sizeOf(context).width >= 1100) {
      return sourceAuth();
    }
    if (!manager && widget.stage == 'welcome') return welcome();
    if (!manager && widget.stage == 'splash') return splash();
    return manager ? managerFrame() : riderFrame();
  }

  final Set<TextEditingController> revealed = {};
  Widget sourceInput(
    TextEditingController controller,
    Rect rect, {
    required String label,
    String? hint,
    bool secret = false,
    bool inset = false,
    bool bold = false,
    TextInputType? keyboard,
    String? Function(String?)? validator,
    double? textLeft,
    double? topPadding,
    double? fontSize,
  }) => Positioned(
    left: rect.left,
    top: rect.top,
    width: rect.width,
    height: rect.height,
    child: Semantics(
      label: label,
      child: TextFormField(
        controller: controller,
        keyboardType: keyboard,
        obscureText: secret && !revealed.contains(controller),
        autocorrect: !secret,
        enableSuggestions: !secret,
        textAlignVertical: TextAlignVertical.top,
        validator: (value) {
          final message = fixture ? null : validator?.call(value);
          if (message != null) error = message;
          return message;
        },
        errorBuilder: (_, _) => const SizedBox.shrink(),
        style: type(
          fontSize ?? (manager ? 14 : 15),
          weight: bold ? FontWeight.w700 : FontWeight.w400,
          height: 1,
        ),
        decoration: InputDecoration(
          isDense: true,
          isCollapsed: true,
          filled: false,
          fillColor: Colors.transparent,
          labelText: null,
          hintText: hint,
          hintStyle: type(
            fontSize ?? (manager ? 14 : 15),
            color: manager ? const Color(0xFFA19BB8) : RiderC.muted,
            height: 1,
          ),
          border: InputBorder.none,
          enabledBorder: InputBorder.none,
          focusedBorder: InputBorder.none,
          errorBorder: InputBorder.none,
          focusedErrorBorder: InputBorder.none,
          contentPadding: EdgeInsets.fromLTRB(
            textLeft ?? 48,
            topPadding ??
                (inset
                    ? 23
                    : manager
                    ? 16
                    : 18),
            secret ? 42 : 12,
            0,
          ),
        ),
      ),
    ),
  );
  void reveal(TextEditingController controller) => setState(() {
    if (!revealed.remove(controller)) revealed.add(controller);
  });
  Widget sourceAuth() {
    final values = <String, String?>{};
    final overlays = <Widget>[];
    final actions = <SceneAction>[];
    void action(
      String label,
      double x,
      double y,
      double w,
      double h,
      VoidCallback callback,
    ) => actions.add(
      SceneAction(label, Rect.fromLTWH(x, y, w, h), busy ? null : callback),
    );
    void field(
      TextEditingController controller,
      String value,
      Rect rect, {
      required String label,
      String? hint,
      bool secret = false,
      bool inset = false,
      bool bold = false,
      TextInputType? keyboard,
      String? Function(String?)? validator,
      double? textLeft,
      double? topPadding,
      double? fontSize,
    }) {
      values[value] = null;
      overlays.add(
        sourceInput(
          controller,
          rect,
          label: label,
          hint: hint,
          secret: secret,
          inset: inset,
          bold: bold,
          keyboard: keyboard,
          validator: validator,
          textLeft: textLeft,
          topPadding: topPadding,
          fontSize: fontSize,
        ),
      );
    }

    void backAction({double y = 44, String next = 'login'}) =>
        action('Back', 20, y, 44, 44, () => go(next));
    if (!manager) {
      switch (widget.stage) {
        case 'welcome':
          action(
            'Create Account',
            22,
            698,
            346,
            54,
            () => go('create-account'),
          );
          action('Sign In', 22, 764, 346, 52, () => go('login'));
          break;
        case 'splash':
          break;
        case 'login':
          field(
            email,
            'Rider ID or phone number',
            const Rect.fromLTWH(40, 352, 310, 54),
            label: 'Rider ID or phone number',
            hint: 'Rider ID or phone number',
            validator: requiredField,
            textLeft: 50,
          );
          field(
            password,
            'Password',
            const Rect.fromLTWH(40, 418, 310, 54),
            label: 'Password',
            hint: 'Password',
            secret: true,
            validator: passwordField,
            textLeft: 50,
          );
          action('Show password', 310, 420, 40, 48, () => reveal(password));
          action(
            'Forgot password?',
            226,
            482,
            132,
            44,
            () => go('forgot-password'),
          );
          action('Sign in', 40, 528, 310, 56, () => run(signIn));
          action(
            'Use Biometric Login',
            128,
            630,
            220,
            44,
            () => run(() async {
              if (fixture) {
                go('home');
                return;
              }
              await widget.state.signInBiometric(identifier: email.text);
              if (mounted) go('home');
            }),
          );
          action(
            'Create account',
            215,
            685,
            125,
            44,
            () => go('create-account'),
          );
          break;
        case 'create-account':
          backAction(next: 'welcome');
          final rows = [
            (name, 'Ahmed Al-Harbi', 'Full name'),
            (national, '1XXXXXXXXX', 'National ID / Iqama number'),
            (license, 'XXXXXXXXXX', 'Driving license number'),
            (phone, '+966 5XXXXXXXX', 'Mobile number'),
            (email, 'ahmed@example.com', 'Email address'),
            (password, '••••••••••', 'Password'),
            (confirm, '••••••••••', 'Confirm password'),
          ];
          for (var i = 0; i < rows.length; i++) {
            final item = rows[i];
            field(
              item.$1,
              item.$2,
              Rect.fromLTWH(22, 172 + i * 54, 346, 48),
              label: item.$3,
              inset: true,
              bold: true,
              secret: i >= 5,
              keyboard: i == 4
                  ? TextInputType.emailAddress
                  : i == 3
                  ? TextInputType.phone
                  : TextInputType.text,
              validator: i == 0 || i == 3
                  ? requiredField
                  : i == 4
                  ? emailField
                  : i == 5
                  ? riderRegistrationPassword
                  : i == 6
                  ? (value) =>
                        value == password.text ? null : 'Passwords do not match'
                  : null,
            );
          }
          action('Show password', 320, 442, 40, 48, () => reveal(password));
          action(
            'Show confirm password',
            320,
            496,
            40,
            48,
            () => reveal(confirm),
          );
          action(
            'I agree to the Terms of Use and Privacy Policy',
            20,
            640,
            28,
            40,
            () => setState(() => agreed = !agreed),
          );
          action(
            'Terms of Use',
            137,
            640,
            88,
            40,
            () => unavailable('The terms document has not been provided.'),
          );
          action(
            'Privacy Policy',
            250,
            640,
            102,
            40,
            () => unavailable('The privacy policy has not been provided.'),
          );
          if (!agreed) {
            overlays.add(
              Positioned(
                left: 22,
                top: 648,
                width: 22,
                height: 22,
                child: Container(
                  decoration: BoxDecoration(
                    color: RiderC.bg,
                    border: Border.all(color: C.purple),
                    borderRadius: BorderRadius.circular(6),
                  ),
                ),
              ),
            );
          }
          if (!fixture) {
            final met = [
              password.text.length >= 8,
              RegExp('[A-Z]').hasMatch(password.text),
              RegExp('[0-9]').hasMatch(password.text),
            ];
            for (var i = 0; i < 3; i++) {
              if (!met[i]) {
                overlays.add(
                  Positioned(
                    left: 36,
                    top: 570 + i * 22,
                    width: 16,
                    height: 16,
                    child: Container(
                      color: RiderC.pale,
                      child: const Icon(
                        Icons.circle_outlined,
                        size: 16,
                        color: RiderC.muted,
                      ),
                    ),
                  ),
                );
              }
            }
          }
          action('Create account', 22, 690, 346, 56, () => run(register));
          action('Sign in', 250, 758, 70, 44, () => go('login'));
          break;
        case 'forgot-password':
          backAction();
          field(
            email,
            'ahmed@example.com',
            const Rect.fromLTWH(22, 323, 346, 55),
            label: 'Email address',
            inset: true,
            bold: true,
            validator: emailField,
            keyboard: TextInputType.emailAddress,
            topPadding: 24,
          );
          action('Send Reset Link', 22, 404, 346, 56, () => run(resetPassword));
          action('Sign in', 250, 474, 70, 44, () => go('login'));
          break;
        case 'email-sent':
          backAction();
          values['ahmed@example.com'] = fixture
              ? 'ahmed@example.com'
              : email.text;
          action('Back to Sign in', 22, 474, 346, 56, () => go('login'));
          action(
            'Resend',
            244,
            539,
            72,
            44,
            () => unavailable('Password recovery is not connected.'),
          );
          break;
        case 'verify-phone':
          backAction(y: 46, next: 'create-account');
          for (var i = 0; i < 6; i++) {
            final x = [26.0, 84.0, 142.0, 200.0, 258.0, 314.0][i];
            field(
              otp[i],
              '482719'[i],
              Rect.fromLTWH(x, 470, 48, 60),
              label: 'Verification digit ${i + 1}',
              bold: true,
              keyboard: TextInputType.number,
              textLeft: 16,
              topPadding: 14,
              fontSize: 24,
            );
          }
          if (!fixture) values['+966 5XXXXXXXX'] = widget.state.phone;
          action(
            'Resend (00:52)',
            218,
            550,
            130,
            44,
            () => unavailable('SMS verification is not connected.'),
          );
          action(
            'Change phone number',
            108,
            585,
            180,
            44,
            () => go('create-account'),
          );
          action(
            'Verify',
            22,
            766,
            346,
            56,
            () => fixture
                ? go('link-company')
                : unavailable('SMS verification is not connected.'),
          );
          break;
        case 'link-company':
          backAction(y: 46, next: 'create-account');
          field(
            code,
            'HS001',
            const Rect.fromLTWH(22, 484, 346, 58),
            label: 'Company code',
            bold: true,
            textLeft: 22,
            topPadding: 20,
            fontSize: 18,
            validator: requiredField,
          );
          action(
            'Verify & Add',
            22,
            766,
            346,
            56,
            () => run(() async {
              if (fixture) {
                go('company-linked');
                return;
              }
              if (!form.currentState!.validate()) {
                unavailable(error ?? 'Enter the company code.');
                return;
              }
              final company = await widget.state.api(
                '/companies/link',
                method: 'POST',
                body: {'code': code.text},
              );
              await widget.state.refreshWorkspace();
              widget.state.selectedEntity = {
                ...Map<String, dynamic>.from(company),
                'code': code.text.trim(),
              };
              if (mounted) go('company-linked');
            }),
          );
          break;
        case 'company-linked':
          if (!fixture) {
            final company = widget.state.selectedEntity;
            final companyName = company?['name']?.toString() ?? '';
            values['HungerStation'] = companyName;
            values['HS001'] = company?['code']?.toString() ?? '';
            values['H'] = companyName.isEmpty
                ? ''
                : companyName.substring(0, 1);
          }
          action(
            'Add Another Company',
            22,
            662,
            346,
            56,
            () => go('link-company'),
          );
          action('Continue', 22, 734, 346, 56, () => go('connect-device'));
          break;
        case 'connect-device':
          backAction(next: 'company-linked');
          if (!fixture) {
            final device = devices.isEmpty ? null : devices.first;
            values['MERSAD-ESP32'] =
                device?['name']?.toString() ??
                (busy ? 'Searching…' : 'No MERSAD device found');
            values['MAC: DC:A6:32:9F:B1:4C'] = device == null
                ? ''
                : 'ID: ${device['id']}';
          }
          action('Refresh devices', 332, 362, 44, 44, scanDevices);
          action('Select device', 22, 410, 346, 76, () {
            if (devices.isNotEmpty) {
              setState(() => chosenDevice = devices.first['id']);
            }
          });
          action('Connect', 22, 750, 346, 56, () => run(connectDevice));
          break;
        case 'device-connected':
          backAction(y: 56, next: 'connect-device');
          if (!fixture) {
            values['MAC: DC:A6:32:9F:B1:4C'] =
                'ID: ${widget.state.pairedDeviceId ?? ''}';
          }
          action('Continue', 22, 722, 346, 56, () => go('home'));
          break;
      }
    } else {
      switch (widget.stage) {
        case 'login':
          field(
            email,
            'name@company.com',
            const Rect.fromLTWH(910, 390, 360, 48),
            label: 'Work email',
            hint: 'name@company.com',
            validator: emailField,
            keyboard: TextInputType.emailAddress,
            textLeft: 46,
          );
          field(
            password,
            'Enter your password',
            const Rect.fromLTWH(910, 470, 360, 48),
            label: 'Password',
            hint: 'Enter your password',
            secret: true,
            validator: passwordField,
            textLeft: 46,
          );
          action('Show password', 1224, 470, 46, 48, () => reveal(password));
          action(
            'Remember me',
            906,
            536,
            150,
            44,
            () => setState(() => remember = !remember),
          );
          if (remember) {
            overlays.add(
              const Positioned(
                left: 910,
                top: 548,
                width: 20,
                height: 20,
                child: Icon(Icons.check, color: C.purple, size: 18),
              ),
            );
          }
          action(
            'Forgot password?',
            1144,
            536,
            135,
            44,
            () => go('forgot-password'),
          );
          action('Sign In', 910, 594, 360, 52, () => run(signIn));
          action(
            'Create account',
            1090,
            660,
            135,
            44,
            () => go('create-account'),
          );
          break;
        case 'create-account':
          field(
            name,
            'e.g. HungerStation',
            const Rect.fromLTWH(870, 252, 212, 48),
            label: 'Company name',
            hint: 'e.g. HungerStation',
            validator: requiredField,
            textLeft: 46,
          );
          field(
            registration,
            '10XXXXXXXX',
            const Rect.fromLTWH(1098, 252, 212, 48),
            label: 'Commercial registration no.',
            hint: '10XXXXXXXX',
            textLeft: 46,
            keyboard: TextInputType.number,
          );
          field(
            managerName,
            'Full name',
            const Rect.fromLTWH(870, 332, 212, 48),
            label: 'Manager full name',
            hint: 'Full name',
            validator: requiredField,
            textLeft: 46,
          );
          field(
            phone,
            '+966 5X XXX XXXX',
            const Rect.fromLTWH(1098, 332, 212, 48),
            label: 'Phone number',
            hint: '+966 5X XXX XXXX',
            validator: requiredField,
            textLeft: 46,
            keyboard: TextInputType.phone,
          );
          field(
            email,
            'name@company.com',
            const Rect.fromLTWH(870, 412, 440, 48),
            label: 'Work email',
            hint: 'name@company.com',
            validator: emailField,
            textLeft: 46,
            keyboard: TextInputType.emailAddress,
          );
          field(
            password,
            'Min. 8 characters',
            const Rect.fromLTWH(870, 492, 212, 48),
            label: 'Password',
            hint: 'Min. 8 characters',
            secret: true,
            validator: passwordField,
            textLeft: 46,
          );
          field(
            confirm,
            'Repeat password',
            const Rect.fromLTWH(1098, 492, 212, 48),
            label: 'Confirm password',
            hint: 'Repeat password',
            secret: true,
            validator: (value) =>
                value == password.text ? null : 'Passwords do not match',
            textLeft: 46,
          );
          action('Show password', 1038, 492, 44, 48, () => reveal(password));
          action(
            'Show confirm password',
            1266,
            492,
            44,
            48,
            () => reveal(confirm),
          );
          action(
            'I agree to the Terms and Privacy Policy',
            866,
            558,
            32,
            44,
            () => setState(() => agreed = !agreed),
          );
          action(
            'Terms',
            982,
            558,
            45,
            44,
            () => unavailable('The terms document has not been provided.'),
          );
          action(
            'Privacy Policy',
            1050,
            558,
            110,
            44,
            () => unavailable('The privacy policy has not been provided.'),
          );
          if (!agreed) {
            overlays.add(
              Positioned(
                left: 870,
                top: 570,
                width: 20,
                height: 20,
                child: Container(
                  decoration: BoxDecoration(
                    color: Colors.white,
                    border: Border.all(color: C.purple),
                    borderRadius: BorderRadius.circular(5),
                  ),
                ),
              ),
            );
          }
          action('Create Account', 870, 678, 440, 52, () => run(register));
          action('Sign in', 1148, 736, 70, 44, () => go('login'));
          break;
        case 'forgot-password':
          field(
            email,
            'name@company.com',
            const Rect.fromLTWH(896, 460, 388, 48),
            label: 'Work email',
            hint: 'name@company.com',
            validator: emailField,
            textLeft: 46,
            keyboard: TextInputType.emailAddress,
          );
          action(
            'Send Reset Link',
            896,
            540,
            388,
            50,
            () => run(resetPassword),
          );
          action('Back to Sign in', 1012, 612, 155, 44, () => go('login'));
          break;
        case 'email-sent':
          if (!fixture) values['name@company.com'] = email.text;
          action('Back to Sign in', 896, 532, 388, 50, () => go('login'));
          action(
            'Resend',
            1142,
            595,
            75,
            44,
            () => unavailable('Password recovery is not connected.'),
          );
          break;
        case 'under-review':
          if (!fixture) {
            values['usually takes 1–2 business days.'] =
                'Approval requires an administrator review.';
            values["We'll email you at name@company.com"] =
                'Approval status updates here.';
            final created = DateTime.tryParse(
              widget.state.accountCreatedAt ?? '',
            )?.toLocal();
            values['Today, 8:15 PM'] = created == null
                ? ''
                : '${created.year}-${created.month.toString().padLeft(2, '0')}-${created.day.toString().padLeft(2, '0')} ${created.hour.toString().padLeft(2, '0')}:${created.minute.toString().padLeft(2, '0')}';
          }
          action(
            'Back to Sign in',
            892,
            666,
            396,
            48,
            () => run(() async {
              if (!fixture) await widget.state.logout();
              if (mounted) go('login');
            }),
          );
          break;
        case 'company-code':
          if (!fixture) {
            values['MRS–JED–4821'] = widget.state.companyCode;
            values['MRS-JED-4821'] = widget.state.companyCode;
          }
          action(
            'Copy',
            1168,
            404,
            96,
            36,
            () => Clipboard.setData(
              ClipboardData(
                text: fixture ? 'MRS–JED–4821' : widget.state.companyCode,
              ),
            ),
          );
          action('Go to Dashboard', 892, 622, 396, 50, () => go('dashboard'));
          break;
      }
    }
    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: !manager && ['splash', 'welcome'].contains(widget.stage)
          ? SystemUiOverlayStyle.light
          : SystemUiOverlayStyle.dark,
      child: Scaffold(
        backgroundColor: manager ? C.bg : RiderC.bg,
        body: Form(
          key: form,
          child: RiderScene(
            scene: 'auth-${widget.role}-${widget.stage}',
            assetDirectory: 'assets/artwork/auth',
            maxWidth: manager ? double.infinity : 460,
            values: values,
            overlays: overlays,
            actions: actions,
          ),
        ),
      ),
    );
  }

  Widget managerFrame() => Scaffold(
    backgroundColor: C.bg,
    body: LayoutBuilder(
      builder: (context, c) {
        final wide = c.maxWidth >= 1100;
        final cardWidth = widget.stage == 'create-account'
            ? 520.0
            : widget.stage == 'login'
            ? 440.0
            : 460.0;
        final card = ConstrainedBox(
          constraints: BoxConstraints(maxWidth: cardWidth),
          child: Container(
            padding: EdgeInsets.all(
              widget.stage == 'login' || widget.stage == 'create-account'
                  ? 40
                  : 36,
            ),
            decoration: BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.circular(28),
            ),
            child: managerContent(),
          ),
        );
        return Stack(
          children: [
            Positioned(
              right: -160,
              top: -200,
              child: Container(
                width: 480,
                height: 480,
                decoration: const BoxDecoration(
                  color: Color(0xFFF0EAFB),
                  shape: BoxShape.circle,
                ),
              ),
            ),
            Positioned(
              left: c.maxWidth * .4,
              bottom: -220,
              child: Container(
                width: 440,
                height: 440,
                decoration: const BoxDecoration(
                  color: Color(0xFFF1ECFC),
                  shape: BoxShape.circle,
                ),
              ),
            ),
            if (wide)
              Positioned(
                left: 40,
                top: 40,
                bottom: 40,
                width: c.maxWidth / 2 - 20,
                child: managerHero(),
              ),
            Positioned.fill(
              left: wide ? c.maxWidth / 2 + 20 : 0,
              child: SafeArea(
                child: SingleChildScrollView(
                  child: ConstrainedBox(
                    constraints: BoxConstraints(
                      minHeight:
                          c.maxHeight - MediaQuery.paddingOf(context).vertical,
                    ),
                    child: Padding(
                      padding: EdgeInsets.symmetric(
                        horizontal: wide ? 20 : 22,
                        vertical: wide ? 40 : 24,
                      ),
                      child: Center(child: card),
                    ),
                  ),
                ),
              ),
            ),
          ],
        );
      },
    ),
  );
  Widget managerContent() {
    switch (widget.stage) {
      case 'login':
        return Form(
          key: form,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisSize: MainAxisSize.min,
            children: [
              Align(
                alignment: Alignment.centerLeft,
                child: badgeIcon(Icons.apartment_outlined),
              ),
              const SizedBox(height: 14),
              headline('Welcome back', 'Sign in to your company dashboard.'),
              const SizedBox(height: 28),
              input(
                'Work email',
                email,
                icon: Icons.mail_outline,
                hint: 'name@company.com',
                outside: true,
                validator: emailField,
                keyboard: TextInputType.emailAddress,
              ),
              input(
                'Password',
                password,
                icon: Icons.lock_outline,
                hint: 'Enter your password',
                outside: true,
                secret: true,
                validator: passwordField,
              ),
              Wrap(
                alignment: WrapAlignment.spaceBetween,
                crossAxisAlignment: WrapCrossAlignment.center,
                spacing: 12,
                children: [
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      SizedBox(
                        width: 20,
                        height: 44,
                        child: Checkbox(
                          value: remember,
                          onChanged: (v) =>
                              setState(() => remember = v ?? false),
                          side: const BorderSide(color: RiderC.border),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(5),
                          ),
                        ),
                      ),
                      const SizedBox(width: 10),
                      Text(
                        'Remember me',
                        style: type(
                          13.5,
                          weight: FontWeight.w700,
                          color: C.muted,
                        ),
                      ),
                    ],
                  ),
                  link(
                    'Forgot password?',
                    () => go('forgot-password'),
                    size: 13.5,
                  ),
                ],
              ),
              const SizedBox(height: 14),
              button(busy ? 'Signing in…' : 'Sign In', () => run(signIn)),
              const SizedBox(height: 16),
              footer(
                'New to MERSAD? ',
                'Create account',
                () => go('create-account'),
              ),
            ],
          ),
        );
      case 'create-account':
        return managerRegister();
      case 'forgot-password':
        return Form(
          key: form,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisSize: MainAxisSize.min,
            children: [
              Align(
                alignment: Alignment.centerLeft,
                child: badgeIcon(Icons.key_outlined),
              ),
              const SizedBox(height: 18),
              headline(
                'Forgot password?',
                'Enter the work email registered with your MERSAD account and we will send you a link to reset your password.',
              ),
              const SizedBox(height: 20),
              input(
                'Work email',
                email,
                icon: Icons.mail_outline,
                hint: 'name@company.com',
                outside: true,
                validator: emailField,
                keyboard: TextInputType.emailAddress,
              ),
              const SizedBox(height: 24),
              button('Send Reset Link', () => run(resetPassword)),
              const SizedBox(height: 22),
              link('‹  Back to Sign in', () => go('login')),
            ],
          ),
        );
      case 'email-sent':
        return emailSent();
      case 'under-review':
        return reviewAccount();
      case 'company-code':
        return companyCode();
      default:
        return const SizedBox.shrink();
    }
  }

  Widget managerRegister() => Form(
    key: form,
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        headline(
          'Create your account',
          'Register your delivery company on MERSAD.',
          size: 28,
        ),
        const SizedBox(height: 26),
        LayoutBuilder(
          builder: (context, c) {
            Widget pair(Widget a, Widget b) => c.maxWidth >= 400
                ? Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Expanded(child: a),
                      const SizedBox(width: 16),
                      Expanded(child: b),
                    ],
                  )
                : Column(children: [a, b]);
            return Column(
              children: [
                pair(
                  input(
                    'Company name',
                    name,
                    hint: 'e.g. HungerStation',
                    icon: Icons.apartment_outlined,
                    outside: true,
                    validator: requiredField,
                  ),
                  input(
                    'Commercial registration no.',
                    registration,
                    hint: '10XXXXXXXX',
                    icon: Icons.badge_outlined,
                    outside: true,
                    keyboard: TextInputType.number,
                  ),
                ),
                pair(
                  input(
                    'Manager full name',
                    managerName,
                    hint: 'Full name',
                    icon: Icons.person_outline,
                    outside: true,
                    validator: requiredField,
                  ),
                  input(
                    'Phone number',
                    phone,
                    hint: '+966 5X XXX XXXX',
                    icon: Icons.phone_outlined,
                    outside: true,
                    validator: requiredField,
                    keyboard: TextInputType.phone,
                  ),
                ),
                input(
                  'Work email',
                  email,
                  hint: 'name@company.com',
                  icon: Icons.mail_outline,
                  outside: true,
                  validator: emailField,
                  keyboard: TextInputType.emailAddress,
                ),
                pair(
                  input(
                    'Password',
                    password,
                    hint: 'Min. 8 characters',
                    icon: Icons.lock_outline,
                    outside: true,
                    secret: true,
                    validator: passwordField,
                  ),
                  input(
                    'Confirm password',
                    confirm,
                    hint: 'Repeat password',
                    icon: Icons.lock_outline,
                    outside: true,
                    secret: true,
                    validator: (v) =>
                        v == password.text ? null : 'Passwords do not match',
                  ),
                ),
              ],
            );
          },
        ),
        const SizedBox(height: 12),
        terms(),
        const SizedBox(height: 12),
        notice('Your Company Code is issued after we verify your account.'),
        const SizedBox(height: 20),
        button(
          busy ? 'Creating account…' : 'Create Account',
          () => run(register),
        ),
        const SizedBox(height: 10),
        footer('Already have an account? ', 'Sign in', () => go('login')),
      ],
    ),
  );
  Widget managerHero() => ClipRRect(
    borderRadius: BorderRadius.circular(32),
    child: LayoutBuilder(
      builder: (context, c) => Stack(
        fit: StackFit.expand,
        children: [
          Positioned(
            left: -123 * c.maxWidth / 700,
            top: 0,
            width: 1012.7 * c.maxWidth / 700,
            height: c.maxHeight,
            child: Image.asset(districtMapAsset, fit: BoxFit.fill),
          ),
          if (widget.stage == 'login' || widget.stage == 'create-account')
            CustomPaint(painter: _HeroRoutes()),
          Positioned(
            left: 32,
            top: 32,
            child: Container(
              width: 170,
              height: 52,
              decoration: BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.circular(28),
              ),
              padding: const EdgeInsets.symmetric(horizontal: 18),
              child: const Brand(size: 16, markWidth: 52, markHeight: 32),
            ),
          ),
          Positioned(
            left: 0,
            right: 0,
            bottom: 0,
            child: Container(
              height: 180,
              padding: const EdgeInsets.fromLTRB(36, 45, 36, 22),
              decoration: const BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  colors: [Color(0x00FFFFFF), Colors.white],
                ),
              ),
              child: Text.rich(
                TextSpan(
                  children: [
                    TextSpan(
                      text: 'Monitor rider safety\n',
                      style: tx(44, weight: FontWeight.w700),
                    ),
                    TextSpan(
                      text: 'in real time.',
                      style: tx(44, weight: FontWeight.w700, color: C.purple),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ],
      ),
    ),
  );
  Widget riderFrame() => Scaffold(
    backgroundColor: RiderC.bg,
    body: DecoratedBox(
      decoration: const BoxDecoration(
        gradient: RadialGradient(
          center: Alignment(.1, -1),
          radius: 1.2,
          colors: [Color(0xFFE9DFFD), RiderC.bg],
        ),
      ),
      child: SafeArea(
        bottom: false,
        child: LayoutBuilder(
          builder: (context, c) => SingleChildScrollView(
            child: ConstrainedBox(
              constraints: BoxConstraints(minHeight: c.maxHeight),
              child: IntrinsicHeight(
                child: Center(
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 430),
                    child: riderContent(),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    ),
  );
  Widget riderContent() {
    switch (widget.stage) {
      case 'login':
        return riderLogin();
      case 'create-account':
        return riderRegister();
      case 'forgot-password':
        return Padding(
          padding: const EdgeInsets.symmetric(horizontal: 22),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              back(),
              const SizedBox(height: 10),
              Align(
                alignment: Alignment.centerLeft,
                child: badgeIcon(Icons.key_outlined, size: 64),
              ),
              const SizedBox(height: 24),
              headline(
                'Forgot password?',
                "Enter the email address linked to your rider account and we'll send you a reset link.",
              ),
              const SizedBox(height: 28),
              Form(
                key: form,
                child: input(
                  'Email address',
                  email,
                  icon: Icons.mail_outline,
                  inset: true,
                  validator: emailField,
                  keyboard: TextInputType.emailAddress,
                ),
              ),
              const SizedBox(height: 18),
              button('Send Reset Link', () => run(resetPassword)),
              const SizedBox(height: 16),
              footer(
                'Remember your password? ',
                'Sign in',
                () => go('login'),
                size: 13.5,
              ),
            ],
          ),
        );
      case 'email-sent':
        return Padding(
          padding: const EdgeInsets.symmetric(horizontal: 22),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [back(), const SizedBox(height: 70), emailSent()],
          ),
        );
      case 'verify-phone':
        return phoneVerification();
      case 'link-company':
        return linkCompany();
      case 'company-linked':
        return linkedCompany();
      case 'connect-device':
        return connectPage();
      case 'device-connected':
        return connectedPage();
      default:
        return const SizedBox.shrink();
    }
  }

  Widget riderLogin() => Stack(
    children: [
      Positioned(
        left: 0,
        right: 0,
        bottom: 0,
        child: SvgPicture.asset(
          'assets/artwork/login-footer.svg',
          width: 390,
          height: 143,
          fit: BoxFit.fill,
        ),
      ),
      Column(
        children: [
          const SizedBox(height: 18),
          Image.asset(logoAsset, width: 108, height: 102, fit: BoxFit.fill),
          const SizedBox(height: 14),
          Text('MERSAD', style: type(28, weight: FontWeight.w700, height: 1.2)),
          const SizedBox(height: 4),
          Text(
            'Rider Safety & Behavior Monitoring',
            style: type(13, color: RiderC.muted),
          ),
          const SizedBox(height: 28),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 22),
            child: Container(
              padding: const EdgeInsets.fromLTRB(18, 22, 18, 30),
              decoration: BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.circular(26),
              ),
              child: Form(
                key: form,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    const Padding(
                      padding: EdgeInsets.symmetric(horizontal: 6),
                      child: SizedBox.shrink(),
                    ),
                    Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 6),
                      child: headline(
                        'Welcome back',
                        'Sign in to your account',
                        size: 24,
                      ),
                    ),
                    const SizedBox(height: 14),
                    input(
                      'Rider ID or phone number',
                      email,
                      icon: Icons.person_outline,
                      hint: 'Rider ID or phone number',
                      validator: requiredField,
                      gap: 12,
                    ),
                    input(
                      'Password',
                      password,
                      icon: Icons.lock_outline,
                      hint: 'Password',
                      secret: true,
                      validator: passwordField,
                      gap: 4,
                    ),
                    Align(
                      alignment: Alignment.centerRight,
                      child: link(
                        'Forgot password?',
                        () => go('forgot-password'),
                        size: 13.5,
                      ),
                    ),
                    const SizedBox(height: 10),
                    button(busy ? 'Signing in…' : 'Sign in', () => run(signIn)),
                  ],
                ),
              ),
            ),
          ),
          const SizedBox(height: 16),
          TextButton.icon(
            onPressed: () => run(() async {
              if (fixture) {
                go('home');
                return;
              }
              await widget.state.signInBiometric(identifier: email.text);
              if (mounted) go('home');
            }),
            icon: Container(
              width: 38,
              height: 38,
              decoration: const BoxDecoration(
                color: C.pale,
                shape: BoxShape.circle,
              ),
              child: const Icon(Icons.fingerprint, color: C.purple, size: 23),
            ),
            label: Text(
              'Use Biometric Login',
              style: type(15, weight: FontWeight.w700, color: C.purple),
            ),
          ),
          const SizedBox(height: 14),
          footer(
            'Don’t have an account? ',
            'Create account',
            () => go('create-account'),
          ),
          const SizedBox(height: 70),
        ],
      ),
    ],
  );
  Widget riderRegister() => Padding(
    padding: const EdgeInsets.symmetric(horizontal: 22),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        back(next: 'welcome'),
        const SizedBox(height: 10),
        headline(
          'Create account',
          'Create your rider account to get started with MERSAD.',
        ),
        const SizedBox(height: 20),
        Form(
          key: form,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              input(
                'Full name',
                name,
                icon: Icons.person_outline,
                inset: true,
                validator: requiredField,
                gap: 6,
              ),
              input(
                'National ID / Iqama number',
                national,
                icon: Icons.badge_outlined,
                inset: true,
                keyboard: TextInputType.number,
                gap: 6,
              ),
              input(
                'Driving license number',
                license,
                icon: Icons.credit_card_outlined,
                inset: true,
                gap: 6,
              ),
              input(
                'Mobile number',
                phone,
                icon: Icons.phone_outlined,
                inset: true,
                validator: requiredField,
                keyboard: TextInputType.phone,
                gap: 6,
              ),
              input(
                'Email address',
                email,
                icon: Icons.mail_outline,
                inset: true,
                validator: emailField,
                keyboard: TextInputType.emailAddress,
                gap: 6,
              ),
              input(
                'Password',
                password,
                icon: Icons.lock_outline,
                inset: true,
                secret: true,
                validator: passwordField,
                gap: 6,
              ),
              input(
                'Confirm password',
                confirm,
                icon: Icons.lock_outline,
                inset: true,
                secret: true,
                validator: (v) =>
                    v == password.text ? null : 'Passwords do not match',
                gap: 12,
              ),
              Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 14,
                  vertical: 10,
                ),
                decoration: BoxDecoration(
                  color: RiderC.pale,
                  borderRadius: BorderRadius.circular(14),
                ),
                child: Column(
                  children: [
                    passwordRule(
                      'At least 8 characters',
                      password.text.length >= 8,
                    ),
                    passwordRule(
                      'One uppercase letter',
                      RegExp('[A-Z]').hasMatch(password.text),
                    ),
                    passwordRule(
                      'One number',
                      RegExp('[0-9]').hasMatch(password.text),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 8),
              terms(),
              const SizedBox(height: 12),
              button(
                busy ? 'Creating account…' : 'Create account',
                () => run(register),
              ),
              const SizedBox(height: 10),
              footer(
                'Already have an account? ',
                'Sign in',
                () => go('login'),
                size: 13.5,
              ),
            ],
          ),
        ),
        const SizedBox(height: 20),
      ],
    ),
  );
  Widget passwordRule(String label, bool valid) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 3),
    child: Row(
      children: [
        Icon(
          valid ? Icons.check_circle : Icons.circle_outlined,
          size: 16,
          color: valid ? const Color(0xFF15904D) : RiderC.muted,
        ),
        const SizedBox(width: 8),
        Text(label, style: type(12.5, color: const Color(0xFF5A5670))),
      ],
    ),
  );
  Widget emailSent() => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    mainAxisSize: MainAxisSize.min,
    children: [
      Center(
        child: Container(
          width: manager ? 88 : 108,
          height: manager ? 88 : 108,
          padding: EdgeInsets.all(manager ? 13 : 16),
          decoration: const BoxDecoration(
            color: C.pale,
            shape: BoxShape.circle,
          ),
          child: Container(
            decoration: const BoxDecoration(
              color: C.purple,
              shape: BoxShape.circle,
            ),
            child: Icon(
              Icons.mail_outline,
              color: Colors.white,
              size: manager ? 30 : 34,
            ),
          ),
        ),
      ),
      SizedBox(height: manager ? 12 : 24),
      Text(
        'Check your email',
        textAlign: TextAlign.center,
        style: type(manager ? 28 : 26, weight: FontWeight.w700),
      ),
      const SizedBox(height: 8),
      Text(
        manager
            ? 'We have sent a password reset link to'
            : "We've sent a password reset link to",
        textAlign: TextAlign.center,
        style: type(14, color: manager ? C.muted : RiderC.muted),
      ),
      Text(
        fixture
            ? (manager ? 'name@company.com' : 'ahmed@example.com')
            : email.text,
        textAlign: TextAlign.center,
        style: type(14, weight: FontWeight.w700),
      ),
      const SizedBox(height: 28),
      notice(
        'The link is valid for 30 minutes.',
        icon: Icons.schedule_outlined,
      ),
      const SizedBox(height: 30),
      button('Back to Sign in', () => go('login')),
      const SizedBox(height: 18),
      footer(
        manager ? 'Did not receive the email? ' : "Didn't receive the email? ",
        'Resend',
        () => unavailable('Password recovery is not connected.'),
        size: 13.5,
      ),
    ],
  );
  Widget phoneVerification() => Padding(
    padding: const EdgeInsets.symmetric(horizontal: 22),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        back(next: 'create-account'),
        const SizedBox(height: 22),
        headline(
          'Verify your phone',
          'We’ve sent a 6-digit verification code to',
        ),
        Text(
          fixture ? '+966 5XXXXXXXX' : widget.state.phone,
          style: type(15, weight: FontWeight.w700),
        ),
        const SizedBox(height: 32),
        const SizedBox(
          height: 220,
          child: Center(
            child: Icon(Icons.sms_outlined, size: 120, color: C.purple),
          ),
        ),
        const SizedBox(height: 30),
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            for (var i = 0; i < 6; i++)
              SizedBox(
                width: 46,
                height: 60,
                child: TextField(
                  controller: otp[i],
                  maxLength: 1,
                  textAlign: TextAlign.center,
                  keyboardType: TextInputType.number,
                  style: type(24, weight: FontWeight.w700),
                  decoration: const InputDecoration(
                    counterText: '',
                    contentPadding: EdgeInsets.zero,
                  ),
                ),
              ),
          ],
        ),
        const SizedBox(height: 20),
        footer(
          'Didn’t receive the code? ',
          'Resend (00:52)',
          () => unavailable('SMS verification is not connected.'),
        ),
        Center(child: link('Change phone number', () => go('create-account'))),
        const Spacer(),
        button(
          'Verify',
          () => fixture
              ? go('link-company')
              : unavailable('SMS verification is not connected.'),
        ),
        const SizedBox(height: 22),
      ],
    ),
  );
  Widget linkCompany() => Padding(
    padding: const EdgeInsets.symmetric(horizontal: 22),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        back(next: 'create-account'),
        const SizedBox(height: 22),
        headline(
          'Link a company',
          'Add a delivery company using the company code.\nYou can link more than one company later.',
        ),
        const SizedBox(height: 22),
        const SizedBox(
          height: 206,
          child: Center(
            child: Icon(Icons.apartment_rounded, size: 120, color: C.purple),
          ),
        ),
        const SizedBox(height: 32),
        Text('Company code', style: type(14, weight: FontWeight.w700)),
        const SizedBox(height: 10),
        Form(
          key: form,
          child: input(
            'Company code',
            code,
            hint: 'Company code',
            validator: requiredField,
          ),
        ),
        if (error != null) Text(error!, style: type(13, color: C.red)),
        const SizedBox(height: 10),
        notice(
          'The code is provided by your delivery company (e.g., HungerStation, Jahez, Keeta).',
        ),
        const Spacer(),
        button(
          'Verify & Add',
          () => run(() async {
            if (fixture) {
              go('company-linked');
              return;
            }
            if (!form.currentState!.validate()) {
              unavailable(error ?? 'Check the highlighted account details.');
              return;
            }
            final message = await widget.state.linkCompany(code.text);
            if (!mounted) return;
            if (message != null) {
              setState(() => error = message);
              return;
            }
            go('company-linked');
          }),
        ),
        const SizedBox(height: 22),
      ],
    ),
  );
  Widget celebration() => SizedBox(
    height: 182,
    child: Center(
      child: Container(
        width: 128,
        height: 128,
        padding: const EdgeInsets.all(16),
        decoration: const BoxDecoration(
          color: Color(0xFFE4F7EC),
          shape: BoxShape.circle,
        ),
        child: Container(
          padding: const EdgeInsets.all(12),
          decoration: const BoxDecoration(
            color: Color(0xFFCCEDDB),
            shape: BoxShape.circle,
          ),
          child: Container(
            decoration: const BoxDecoration(
              color: Color(0xFF15904D),
              shape: BoxShape.circle,
            ),
            child: const Icon(
              Icons.check_rounded,
              color: Colors.white,
              size: 52,
            ),
          ),
        ),
      ),
    ),
  );
  Widget linkedCompany() => Padding(
    padding: const EdgeInsets.symmetric(horizontal: 22),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const SizedBox(height: 36),
        celebration(),
        const SizedBox(height: 20),
        Text(
          'Company Linked\nSuccessfully',
          textAlign: TextAlign.center,
          style: type(26, weight: FontWeight.w700, height: 1.3),
        ),
        const SizedBox(height: 60),
        Container(
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.circular(22),
          ),
          child: Row(
            children: [
              CompanyAvatar(
                fixture
                    ? 'HungerStation'
                    : widget.state.companies.lastOrNull ?? 'Company',
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      fixture
                          ? 'HungerStation'
                          : widget.state.companies.lastOrNull ?? 'Company',
                      style: type(16, weight: FontWeight.w700),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      fixture ? 'HS001' : code.text,
                      style: type(12, color: RiderC.muted),
                    ),
                  ],
                ),
              ),
              const Badge('✓  Linked', color: Color(0xFF15904D)),
            ],
          ),
        ),
        const Spacer(),
        button('Add Another Company', () => go('link-company')),
        const SizedBox(height: 14),
        button('Continue', () => go('connect-device'), outlined: true),
        const SizedBox(height: 52),
      ],
    ),
  );
  Widget connectPage() => Padding(
    padding: const EdgeInsets.symmetric(horizontal: 22),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        back(next: 'company-linked'),
        const SizedBox(height: 10),
        headline(
          'Connect Device',
          'Link your MERSAD monitoring device\n(ESP32 + IMU) to your account.',
        ),
        const SizedBox(height: 18),
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
          decoration: BoxDecoration(
            color: Colors.white,
            border: Border.all(color: const Color(0xFFEEE8FA)),
            borderRadius: BorderRadius.circular(22),
          ),
          child: Column(
            children: [
              for (var i = 0; i < 3; i++) ...[
                if (i > 0) const Divider(height: 1, color: RiderC.pale),
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 12),
                  child: Row(
                    children: [
                      CircleAvatar(
                        radius: 13,
                        backgroundColor: C.pale,
                        child: Text(
                          '${i + 1}',
                          style: type(
                            14,
                            weight: FontWeight.w700,
                            color: C.purple,
                          ),
                        ),
                      ),
                      const SizedBox(width: 14),
                      Icon(
                        [
                          Icons.power_settings_new,
                          Icons.bluetooth,
                          Icons.format_list_bulleted,
                        ][i],
                        color: C.purple,
                        size: 22,
                      ),
                      const SizedBox(width: 14),
                      Expanded(
                        child: Text(
                          [
                            'Turn on your device',
                            'Enable Bluetooth on your phone',
                            'Select the device below',
                          ][i],
                          style: type(14, weight: FontWeight.w700),
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ],
          ),
        ),
        const SizedBox(height: 24),
        Row(
          children: [
            Text('Available Devices', style: type(18, weight: FontWeight.w700)),
            const Spacer(),
            IconButton(
              tooltip: 'Refresh devices',
              onPressed: busy ? null : scanDevices,
              icon: const Icon(Icons.sync, color: C.purple, size: 26),
            ),
          ],
        ),
        const SizedBox(height: 10),
        RadioGroup<String>(
          groupValue: chosenDevice,
          onChanged: (id) => setState(() => chosenDevice = id),
          child: Column(
            children: [
              for (final device in devices)
                Container(
                  margin: const EdgeInsets.only(bottom: 10),
                  decoration: BoxDecoration(
                    color: Colors.white,
                    border: Border.all(color: RiderC.border),
                    borderRadius: BorderRadius.circular(22),
                  ),
                  child: RadioListTile<String>(
                    value: device['id'],
                    controlAffinity: ListTileControlAffinity.trailing,
                    secondary: CircleAvatar(
                      backgroundColor: C.pale,
                      child: const Icon(
                        Icons.memory_outlined,
                        color: C.purple,
                        size: 22,
                      ),
                    ),
                    title: Text(
                      device['name'] ?? 'MERSAD-ESP32',
                      style: type(16, weight: FontWeight.w700),
                    ),
                    subtitle: Text(
                      '${fixture ? 'MAC' : 'ID'}: ${device['id']}',
                      style: type(11.5, color: RiderC.muted),
                    ),
                  ),
                ),
            ],
          ),
        ),
        if (!fixture && devices.isEmpty)
          Text(
            busy ? 'Searching…' : 'No MERSAD device found.',
            style: type(13, color: RiderC.muted),
          ),
        const Spacer(),
        button(busy ? 'Connecting…' : 'Connect', () => run(connectDevice)),
        const SizedBox(height: 38),
      ],
    ),
  );
  Widget connectedPage() => Padding(
    padding: const EdgeInsets.symmetric(horizontal: 22),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        back(next: 'connect-device'),
        const SizedBox(height: 30),
        celebration(),
        const SizedBox(height: 16),
        Text(
          'Device Connected',
          textAlign: TextAlign.center,
          style: type(26, weight: FontWeight.w700),
        ),
        const SizedBox(height: 14),
        Text(
          'Your monitoring device is now linked\nto your account.',
          textAlign: TextAlign.center,
          style: type(14.5, color: RiderC.muted, height: 1.5),
        ),
        const SizedBox(height: 32),
        Container(
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.circular(22),
          ),
          child: Row(
            children: [
              const CircleAvatar(
                backgroundColor: C.pale,
                child: Icon(Icons.memory_outlined, color: C.purple),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'MERSAD-ESP32',
                      style: type(16, weight: FontWeight.w700),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      fixture
                          ? 'MAC: DC:A6:32:9F:B1:4C'
                          : 'ID: ${widget.state.pairedDeviceId ?? ''}',
                      style: type(11.5, color: RiderC.muted),
                    ),
                  ],
                ),
              ),
              const Badge('Connected', color: Color(0xFF15904D)),
            ],
          ),
        ),
        const Spacer(),
        button('Continue', () => go('home')),
        const SizedBox(height: 66),
      ],
    ),
  );
  Widget reviewAccount() => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    mainAxisSize: MainAxisSize.min,
    children: [
      Center(child: badgeIcon(Icons.schedule_outlined, size: 84)),
      const SizedBox(height: 12),
      Text(
        'Account under review',
        textAlign: TextAlign.center,
        style: type(26, weight: FontWeight.w700),
      ),
      const SizedBox(height: 8),
      Text(
        fixture
            ? 'We’re verifying your company details. This\nusually takes 1–2 business days.'
            : 'We’re verifying your company details.\nApproval requires an administrator review.',
        textAlign: TextAlign.center,
        style: type(13.5, color: C.muted, height: 1.5),
      ),
      const SizedBox(height: 30),
      for (final entry in [
        (
          'Account created',
          fixture ? 'Today, 8:15 PM' : (widget.state.accountCreatedAt ?? ''),
        ),
        ('Verifying company details', 'In progress'),
        ('Company Code issued', 'After verification'),
      ])
        ListTile(
          contentPadding: EdgeInsets.zero,
          leading: Icon(
            entry.$1 == 'Account created'
                ? Icons.check_circle
                : Icons.radio_button_checked,
            color: entry.$1 == 'Account created' ? C.green : C.purple,
          ),
          title: Text(entry.$1, style: type(14, weight: FontWeight.w700)),
          subtitle: Text(entry.$2, style: type(12.5, color: C.muted)),
        ),
      const SizedBox(height: 30),
      notice(
        fixture
            ? "We'll email you at name@company.com"
            : 'Approval status updates here.',
        icon: Icons.mail_outline,
      ),
      const SizedBox(height: 16),
      button(
        'Back to Sign in',
        () => run(() async {
          if (!fixture) await widget.state.logout();
          if (mounted) go('login');
        }),
        outlined: true,
      ),
    ],
  );
  Widget companyCode() => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    mainAxisSize: MainAxisSize.min,
    children: [
      celebration(),
      Text(
        'Your company is verified',
        textAlign: TextAlign.center,
        style: type(26, weight: FontWeight.w700),
      ),
      const SizedBox(height: 4),
      Text(
        'Welcome to MERSAD. Here is your Company Code.',
        textAlign: TextAlign.center,
        style: type(13.5, color: C.muted),
      ),
      const SizedBox(height: 34),
      Text(
        'COMPANY CODE',
        style: type(11, weight: FontWeight.w700, color: C.muted),
      ),
      const SizedBox(height: 10),
      Container(
        padding: const EdgeInsets.all(18),
        decoration: BoxDecoration(
          color: C.bg,
          border: Border.all(color: C.purple),
          borderRadius: BorderRadius.circular(18),
        ),
        child: Row(
          children: [
            Expanded(
              child: SelectableText(
                fixture ? 'MRS-JED-4821' : widget.state.companyCode,
                style: type(25, weight: FontWeight.w700),
              ),
            ),
            FilledButton.icon(
              onPressed: () {
                Clipboard.setData(
                  ClipboardData(
                    text: fixture ? 'MRS-JED-4821' : widget.state.companyCode,
                  ),
                );
              },
              icon: const Icon(Icons.copy, size: 16),
              label: const Text('Copy'),
            ),
          ],
        ),
      ),
      const SizedBox(height: 18),
      notice(
        'How riders use it\n\n1   Share this code with your riders.\n2   They enter it in the MERSAD Rider App.\n3   Each rider is then linked to your company.',
      ),
      const SizedBox(height: 24),
      button('Go to Dashboard', () => go('dashboard')),
      const SizedBox(height: 18),
      Text(
        'You can find this code anytime in Settings.',
        textAlign: TextAlign.center,
        style: type(12.5, color: C.muted),
      ),
    ],
  );
  Widget welcome() => AnnotatedRegion<SystemUiOverlayStyle>(
    value: SystemUiOverlayStyle.light,
    child: Scaffold(
      backgroundColor: const Color(0xFF18083E),
      body: LayoutBuilder(
        builder: (context, c) {
          final width = math.min(430.0, c.maxWidth), scale = width / 390;
          return Center(
            child: SizedBox(
              width: width,
              child: SingleChildScrollView(
                child: Stack(
                  children: [
                    SizedBox(
                      height: 560 * scale,
                      width: width,
                      child: FittedBox(
                        fit: BoxFit.fill,
                        child: SvgPicture.asset(
                          'assets/artwork/welcome-hero.svg',
                          width: 390,
                          height: 560,
                        ),
                      ),
                    ),
                    Positioned(
                      top: 290 * scale,
                      left: 0,
                      right: 0,
                      child: FittedBox(
                        fit: BoxFit.fitWidth,
                        child: SvgPicture.asset(
                          'assets/artwork/welcome-rider.svg',
                          width: 390,
                          height: 205,
                        ),
                      ),
                    ),
                    Positioned(
                      top: 56 * scale,
                      left: 22 * scale,
                      child: Row(
                        children: [
                          Container(
                            width: 40,
                            height: 40,
                            padding: const EdgeInsets.all(6),
                            decoration: BoxDecoration(
                              color: Colors.white,
                              borderRadius: BorderRadius.circular(12),
                            ),
                            child: Image.asset(logoAsset, fit: BoxFit.fill),
                          ),
                          const SizedBox(width: 10),
                          Text(
                            'MERSAD',
                            style: txRider(
                              20,
                              weight: FontWeight.w700,
                              color: Colors.white,
                            ),
                          ),
                        ],
                      ),
                    ),
                    Column(
                      children: [
                        SizedBox(height: 524 * scale),
                        Container(
                          width: width,
                          padding: const EdgeInsets.fromLTRB(22, 12, 22, 28),
                          decoration: const BoxDecoration(
                            color: Colors.white,
                            borderRadius: BorderRadius.vertical(
                              top: Radius.circular(34),
                            ),
                          ),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              Center(
                                child: Container(
                                  width: 48,
                                  height: 5,
                                  decoration: BoxDecoration(
                                    color: RiderC.border,
                                    borderRadius: BorderRadius.circular(4),
                                  ),
                                ),
                              ),
                              const SizedBox(height: 48),
                              Text(
                                'A smart solution to monitor rider behavior\nand improve delivery safety.',
                                textAlign: TextAlign.center,
                                style: txRider(
                                  16,
                                  color: const Color(0xFF5A5670),
                                  height: 1.625,
                                ),
                              ),
                              const SizedBox(height: 24),
                              Row(
                                mainAxisAlignment: MainAxisAlignment.center,
                                children: [
                                  for (var i = 0; i < 4; i++)
                                    Container(
                                      width: i == 0 ? 22 : 8,
                                      height: 8,
                                      margin: const EdgeInsets.symmetric(
                                        horizontal: 4,
                                      ),
                                      decoration: BoxDecoration(
                                        color: i == 0
                                            ? C.purple
                                            : const Color(0xFFD8D0EE),
                                        borderRadius: BorderRadius.circular(8),
                                      ),
                                    ),
                                ],
                              ),
                              const SizedBox(height: 22),
                              button(
                                'Create Account',
                                () => go('create-account'),
                                height: 54,
                              ),
                              const SizedBox(height: 12),
                              button(
                                'Sign In',
                                () => go('login'),
                                outlined: true,
                                height: 54,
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
      ),
    ),
  );
  Widget splash() => AnnotatedRegion<SystemUiOverlayStyle>(
    value: SystemUiOverlayStyle.light,
    child: Scaffold(
      backgroundColor: const Color(0xFF18083E),
      body: LayoutBuilder(
        builder: (context, c) => Stack(
          children: [
            Positioned.fill(
              child: DecoratedBox(
                decoration: const BoxDecoration(
                  gradient: RadialGradient(
                    center: Alignment(0, -.2),
                    radius: 1,
                    colors: [Color(0xFF713ADD), Color(0xFF190942)],
                  ),
                ),
              ),
            ),
            Positioned(
              left: 0,
              right: 0,
              bottom: 0,
              child: SvgPicture.asset(
                'assets/artwork/welcome-hero.svg',
                fit: BoxFit.fill,
              ),
            ),
            Positioned(
              left: 0,
              right: 0,
              bottom: 60,
              child: SvgPicture.asset(
                'assets/artwork/welcome-rider.svg',
                width: 390,
                height: 205,
                fit: BoxFit.fitWidth,
              ),
            ),
            Positioned(
              top: 225,
              left: 0,
              right: 0,
              child: Column(
                children: [
                  Container(
                    width: 150,
                    height: 150,
                    padding: const EdgeInsets.all(24),
                    decoration: BoxDecoration(
                      color: Colors.white,
                      border: Border.all(
                        color: const Color(0xFFDCCFFF),
                        width: 2,
                      ),
                      borderRadius: BorderRadius.circular(39),
                    ),
                    child: Image.asset(logoAsset, fit: BoxFit.fill),
                  ),
                  const SizedBox(height: 14),
                  Text(
                    'MERSAD',
                    style: txRider(
                      40,
                      weight: FontWeight.w700,
                      color: Colors.white,
                    ),
                  ),
                  const SizedBox(height: 10),
                  Text(
                    'Rider Safety & Behavior Monitoring',
                    style: txRider(14, color: const Color(0xFFD6CDF4)),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    ),
  );
}

// Native decoration follows the route geometry in the exported manager hero.
class _HeroRoutes extends CustomPainter {
  @override
  void paint(Canvas canvas, Size size) {
    final scale = Offset(size.width / 700, size.height / 820);
    Offset p(double x, double y) => Offset(x * scale.dx, y * scale.dy);
    final paint = Paint()
      ..color = const Color(0xFF15904D).withValues(alpha: .7)
      ..strokeWidth = 3
      ..style = PaintingStyle.stroke;
    final paths = [
      Path()
        ..moveTo(p(285, 0).dx, p(285, 0).dy)
        ..lineTo(p(410, 385).dx, p(410, 385).dy)
        ..lineTo(p(635, 765).dx, p(635, 765).dy),
      Path()
        ..moveTo(p(0, 345).dx, p(0, 345).dy)
        ..lineTo(p(123, 295).dx, p(123, 295).dy)
        ..lineTo(p(383, 340).dx, p(383, 340).dy),
      Path()
        ..moveTo(p(0, 638).dx, p(0, 638).dy)
        ..lineTo(p(410, 385).dx, p(410, 385).dy)
        ..lineTo(p(615, 336).dx, p(615, 336).dy)
        ..lineTo(p(700, 360).dx, p(700, 360).dy),
      Path()
        ..moveTo(p(357, 190).dx, p(357, 190).dy)
        ..lineTo(p(700, 152).dx, p(700, 152).dy),
    ];
    for (final path in paths) {
      canvas.drawPath(
        path,
        Paint()
          ..color = Colors.white
          ..strokeWidth = 7
          ..style = PaintingStyle.stroke,
      );
      canvas.drawPath(path, paint);
    }
    for (final marker in [p(46, 326), p(411, 183), p(509, 540), p(57, 604)]) {
      canvas.save();
      canvas.translate(marker.dx, marker.dy);
      canvas.rotate(-.5);
      canvas.drawRRect(
        RRect.fromRectAndRadius(
          const Rect.fromLTWH(-25, -10, 50, 20),
          const Radius.circular(10),
        ),
        Paint()..color = C.purple,
      );
      canvas.drawCircle(const Offset(4, 0), 8, Paint()..color = Colors.white);
      canvas.drawLine(
        const Offset(14, -16),
        const Offset(14, 16),
        Paint()
          ..color = C.ink
          ..strokeWidth = 5
          ..strokeCap = StrokeCap.round,
      );
      canvas.restore();
    }
  }

  @override
  bool shouldRepaint(covariant CustomPainter old) => false;
}
