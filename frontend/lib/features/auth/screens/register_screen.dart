import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/i18n/locale_controller.dart';
import '../../../core/theme/app_colors.dart';
import '../../../core/theme/app_icons.dart';
import '../../../core/theme/app_radii.dart';
import '../../../core/widgets/app_button.dart';
import '../../../core/widgets/app_text_field.dart';
import '../../../core/widgets/state_views.dart';
import '../data/app_user.dart';
import '../state/auth_controller.dart';
import 'auth_scaffold.dart';

/// Only retailer and brand can self-register (contract: POST /auth/register).
///
class RegisterScreen extends ConsumerStatefulWidget {
  const RegisterScreen({super.key});

  @override
  ConsumerState<RegisterScreen> createState() => _RegisterScreenState();
}

class _RegisterScreenState extends ConsumerState<RegisterScreen> {
  final _name = TextEditingController();
  final _shopName = TextEditingController();
  final _category = TextEditingController();
  final _address = TextEditingController();
  final _pincode = TextEditingController();
  final _gstin = TextEditingController();
  final _fssai = TextEditingController();
  UserRole _role = UserRole.retailer;
  bool _busy = false;
  bool _submitted = false;
  String? _error;

  @override
  void dispose() {
    _name.dispose();
    _shopName.dispose();
    _category.dispose();
    _address.dispose();
    _pincode.dispose();
    _gstin.dispose();
    _fssai.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    setState(() {
      _submitted = true;
      _error = null;
    });
    final retailerInvalid = _role == UserRole.retailer &&
        (_shopName.text.trim().isEmpty || _category.text.trim().isEmpty ||
         _address.text.trim().isEmpty || _pincode.text.trim().length != 6);
    if (_name.text.trim().isEmpty || retailerInvalid ||
        (_role == UserRole.brand && _shopName.text.trim().isEmpty)) return;
    final s = ref.read(stringsProvider);
    setState(() => _busy = true);
    try {
      await ref.read(authControllerProvider.notifier).register(
        name: _name.text.trim(),
        role: _role,
        language: ref.read(localeControllerProvider).code,
        profile: _role == UserRole.retailer
            ? {'shop_name': _shopName.text.trim(), 'category': _category.text.trim(),
               'address': _address.text.trim(), 'pincode': _pincode.text.trim()}
            : {'name': _shopName.text.trim(),
               if (_gstin.text.trim().isNotEmpty) 'gstin': _gstin.text.trim(),
               if (_fssai.text.trim().isNotEmpty) 'fssai_no': _fssai.text.trim()},
      );
    } catch (e) {
      if (mounted) setState(() => _error = errorMessage(s, e));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  String? _required(String message, TextEditingController c) =>
      _submitted && c.text.trim().isEmpty ? message : null;

  @override
  Widget build(BuildContext context) {
    final s = ref.watch(stringsProvider);
    final requiredMsg = s.t('register.required');
    final pinError = _submitted && _pincode.text.trim().length != 6
        ? s.t('register.invalid_pincode')
        : null;
    return AuthScaffold(
      title: s.t('register.title'),
      onBack: () => ref.read(authControllerProvider.notifier).cancelPending(),
      children: [
        Text(s.t('register.role_label'),
            style: Theme.of(context).textTheme.titleMedium),
        const SizedBox(height: 8),
        Row(
          children: [
            Expanded(
              child: _RoleCard(
                icon: AppIcons.store,
                label: s.t('role.retailer'),
                selected: _role == UserRole.retailer,
                onTap: () => setState(() => _role = UserRole.retailer),
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: _RoleCard(
                icon: AppIcons.brand,
                label: s.t('role.brand'),
                selected: _role == UserRole.brand,
                onTap: () => setState(() => _role = UserRole.brand),
              ),
            ),
          ],
        ),
        const SizedBox(height: 20),
        AppTextField(
          label: s.t('register.name_label'),
          controller: _name,
          textInputAction: TextInputAction.next,
          errorText: _required(requiredMsg, _name),
          onChanged: (_) => setState(() {}),
        ),
        const SizedBox(height: 16),
        AppTextField(
          label: _role == UserRole.brand ? s.t('register.brand_name') : s.t('register.shop_name'),
          controller: _shopName,
          textInputAction: TextInputAction.next,
          errorText: _submitted && _shopName.text.trim().isEmpty ? requiredMsg : null,
          onChanged: (_) => setState(() {}),
        ),
        const SizedBox(height: 16),
        if (_role == UserRole.retailer) ...[
          AppTextField(label: s.t('register.category'), controller: _category,
            textInputAction: TextInputAction.next,
            errorText: _required(requiredMsg, _category), onChanged: (_) => setState(() {})),
          const SizedBox(height: 16),
          AppTextField(label: s.t('register.address'), controller: _address,
            textInputAction: TextInputAction.next,
            errorText: _required(requiredMsg, _address), onChanged: (_) => setState(() {})),
          const SizedBox(height: 16),
          AppTextField(label: s.t('register.pincode_label'), controller: _pincode,
            keyboardType: TextInputType.number, maxLength: 6, digitsOnly: true,
            textInputAction: TextInputAction.done,
            errorText: pinError, onChanged: (_) => setState(() {}),
            onSubmitted: (_) => _submit()),
        ] else ...[
          AppTextField(label: s.t('register.gstin_optional'), controller: _gstin,
            textInputAction: TextInputAction.next),
          const SizedBox(height: 16),
          AppTextField(label: s.t('register.fssai_optional'), controller: _fssai,
            textInputAction: TextInputAction.done),
        ],
        if (_error != null) ...[
          const SizedBox(height: 12),
          Text(_error!, style: const TextStyle(color: AppColors.danger)),
        ],
        const SizedBox(height: 24),
        AppButton(
            label: s.t('register.submit'), loading: _busy, onPressed: _submit),
      ],
    );
  }
}

class _RoleCard extends StatelessWidget {
  const _RoleCard({
    required this.icon,
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final IconData icon;
  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: selected ? AppColors.sand : AppColors.surface,
      shape: RoundedRectangleBorder(
        borderRadius: AppRadii.cardRadius,
        side: BorderSide(
          color: selected ? AppColors.primary : AppColors.border,
          width: selected ? 2 : 1,
        ),
      ),
      child: InkWell(
        borderRadius: AppRadii.cardRadius,
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 20, horizontal: 8),
          child: Column(
            children: [
              Icon(icon, size: 36, color: AppColors.primary),
              const SizedBox(height: 8),
              Text(label,
                  textAlign: TextAlign.center,
                  style: Theme.of(context).textTheme.titleMedium),
            ],
          ),
        ),
      ),
    );
  }
}
