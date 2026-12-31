import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';
import 'package:sign_in_with_apple/sign_in_with_apple.dart';

import '../l10n/app_language.dart';
import '../theme/app_theme.dart';
import '../viewmodels/auth_view_model.dart';
import 'agreement_page.dart';
import 'support_entry.dart';

/// 登录页（L-02 ~ L-04）。登录成功后用 pushReplacement 进入聊天页（管理员进会话列表）。
class LoginPage extends StatefulWidget {
  const LoginPage({super.key});

  @override
  State<LoginPage> createState() => _LoginPageState();
}

class _LoginPageState extends State<LoginPage> {
  late final AuthViewModel _vm;
  late final TextEditingController _phone;
  late final TextEditingController _code;
  late final TapGestureRecognizer _termsTap;
  late final TapGestureRecognizer _privacyTap;

  @override
  void initState() {
    super.initState();
    _vm = context.read<AuthViewModel>();
    _phone = TextEditingController(text: _vm.phone);
    _code = TextEditingController(text: _vm.code);
    _termsTap = TapGestureRecognizer()..onTap = () => _openAgreement(Agreement.terms);
    _privacyTap = TapGestureRecognizer()..onTap = () => _openAgreement(Agreement.privacy);
  }

  @override
  void dispose() {
    _phone.dispose();
    _code.dispose();
    _termsTap.dispose();
    _privacyTap.dispose();
    super.dispose();
  }

  void _openAgreement(Agreement a) {
    Navigator.of(context).push(
      MaterialPageRoute<void>(builder: (_) => AgreementPage(agreement: a)),
    );
  }

  void _toast(String message) {
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(context.tr(message)), duration: const Duration(seconds: 2)));
  }

  Future<void> _sendCode() async {
    final r = await _vm.sendCode();
    if (!mounted) return;
    if (r.ok) {
      _toast('验证码已发送');
    } else if (r.message != null) {
      _toast(r.message!);
    }
  }

  Future<void> _handleLogin(Future<ActionResult> Function() action) async {
    FocusScope.of(context).unfocus();
    final r = await action();
    if (!mounted) return;
    if (r.ok) {
      // L-08：普通用户进自己的会话，管理员进会话列表。
      Navigator.of(context).pushReplacement(
        MaterialPageRoute<void>(builder: (_) => supportPageFor(context)),
      );
    } else if (r.message != null) {
      _toast(r.message!);
    }
  }

  @override
  Widget build(BuildContext context) {
    final vm = context.watch<AuthViewModel>();
    final textTheme = Theme.of(context).textTheme;
    final showApple = defaultTargetPlatform == TargetPlatform.iOS;

    return Scaffold(
      appBar: AppBar(title: Text(context.tr('登录'))),
      body: SafeArea(
        child: GestureDetector(
          behavior: HitTestBehavior.translucent,
          onTap: () => FocusScope.of(context).unfocus(),
          child: ListView(
            padding: const EdgeInsets.fromLTRB(24, 24, 24, 16),
            children: [
              const _Logo(),
              const SizedBox(height: 32),
              TextField(
                key: const Key('login.phone'),
                controller: _phone,
                keyboardType: TextInputType.phone,
                inputFormatters: [
                  FilteringTextInputFormatter.digitsOnly,
                  LengthLimitingTextInputFormatter(11),
                ],
                decoration: InputDecoration(
                  hintText: context.tr('请输入手机号'),
                  prefixIcon: const Icon(Icons.phone_iphone_rounded),
                ),
                onChanged: vm.setPhone,
              ),
              const SizedBox(height: 12),
              Row(
                children: [
                  Expanded(
                    child: TextField(
                      key: const Key('login.code'),
                      controller: _code,
                      keyboardType: TextInputType.number,
                      inputFormatters: [
                        FilteringTextInputFormatter.digitsOnly,
                        LengthLimitingTextInputFormatter(6),
                      ],
                      decoration: InputDecoration(
                        hintText: context.tr('6 位验证码'),
                        prefixIcon: const Icon(Icons.sms_outlined),
                      ),
                      onChanged: vm.setCode,
                    ),
                  ),
                  const SizedBox(width: 12),
                  SizedBox(
                    width: 120,
                    child: OutlinedButton(
                      key: const Key('login.sendCode'),
                      onPressed: vm.canSendCode ? _sendCode : null,
                      child: Text(vm.secondsLeft > 0 ? context.tr('{} 秒后重发', vm.secondsLeft) : context.tr('获取验证码')),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 24),
              FilledButton(
                key: const Key('login.submit'),
                onPressed: vm.canSubmitSms ? () => _handleLogin(vm.loginWithSms) : null,
                child: vm.isLoggingIn
                    ? const SizedBox.square(
                        dimension: 18,
                        child: CircularProgressIndicator(strokeWidth: 2, color: AppColors.onGold),
                      )
                    : Text(context.tr('登录')),
              ),
              if (showApple) ...[
                const SizedBox(height: 16),
                SignInWithAppleButton(
                  key: const Key('login.apple'),
                  text: context.tr('通过 Apple 登录'),
                  style: SignInWithAppleButtonStyle.white,
                  onPressed: () => _handleLogin(vm.loginWithApple),
                ),
              ],
              const SizedBox(height: 32),
              Row(
                crossAxisAlignment: CrossAxisAlignment.center,
                children: [
                  Checkbox(
                    key: const Key('login.agree'),
                    value: vm.agreed,
                    onChanged: (v) => vm.setAgreed(v ?? false),
                  ),
                  Expanded(
                    child: Text.rich(
                      TextSpan(
                        style: textTheme.bodySmall?.copyWith(color: AppColors.textSecondary),
                        children: [
                          TextSpan(text: context.tr('我已阅读并同意')),
                          TextSpan(
                            text: context.tr('《用户协议》'),
                            style: const TextStyle(color: AppColors.gold),
                            recognizer: _termsTap,
                          ),
                          TextSpan(text: context.tr('和')),
                          TextSpan(
                            text: context.tr('《隐私政策》'),
                            style: const TextStyle(color: AppColors.gold),
                            recognizer: _privacyTap,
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
      ),
    );
  }
}

/// 品牌 logo 图片。
const appLogoAsset = 'assets/icon/app_icon.png';

class _Logo extends StatelessWidget {
  const _Logo();

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        // 品牌 logo（和 App 图标同一张图），裁成圆形，外面一圈金色细边。
        Container(
          width: 76,
          height: 76,
          clipBehavior: Clip.antiAlias,
          decoration: const BoxDecoration(shape: BoxShape.circle, color: Colors.white),
          foregroundDecoration: BoxDecoration(
            shape: BoxShape.circle,
            border: Border.all(color: AppColors.gold.withValues(alpha: 0.5)),
          ),
          child: Image.asset(
            appLogoAsset,
            fit: BoxFit.cover,
            filterQuality: FilterQuality.medium,
            semanticLabel: 'Audirect',
          ),
        ),
        const SizedBox(height: 12),
        Text(
          'Audirect',
          style: Theme.of(context).textTheme.titleLarge?.copyWith(
                color: AppColors.textPrimary,
                fontWeight: FontWeight.w600,
                letterSpacing: 2,
              ),
        ),
      ],
    );
  }
}
