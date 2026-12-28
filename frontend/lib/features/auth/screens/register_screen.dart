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

/// Self-registration is available to customers and operating roles.
/// Admin accounts are provisioned separately and cannot be self-registered.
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
  UserRole _role = UserRole.customer;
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

  bool get _needsBusinessName =>
      _role == UserRole.brand || _role == UserRole.partner;
  bool get _isRetailer => _role == UserRole.retailer;

  Future<void> _submit() async {
    setState(() {
      _submitted = true;
      _error = null;
    });
    final retailerInvalid = _isRetailer &&
        (_shopName.text.trim().isEmpty ||
            _category.text.trim().isEmpty ||
            _address.text.trim().isEmpty ||
            _pincode.text.trim().length != 6);
    if (_name.text.trim().isEmpty ||
        retailerInvalid ||
        (_needsBusinessName && _shopName.text.trim().isEmpty)) {
      return;
    }

    final s = ref.read(stringsProvider);
    setState(() => _busy = true);
    final Map<String, dynamic> profile = switch (_role) {
      UserRole.retailer => {
          'shop_name': _shopName.text.trim(),
          'category': _category.text.trim(),
          'address': _address.text.trim(),
          'pincode': _pincode.text.trim(),
        },
      UserRole.brand => {
          'name': _shopName.text.trim(),
          if (_gstin.text.trim().isNotEmpty) 'gstin': _gstin.text.trim(),
          if (_fssai.text.trim().isNotEmpty) 'fssai_no': _fssai.text.trim(),
        },
      UserRole.partner => {'name': _shopName.text.trim()},
      UserRole.rider || UserRole.customer => {},
      UserRole.admin => {},
    };
    try {
      await ref.read(authControllerProvider.notifier).register(
            name: _name.text.trim(),
            role: _role,
            language: ref.read(localeControllerProvider).code,
            profile: profile,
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
    final pinError = _submitted && _isRetailer && _pincode.text.trim().length != 6
        ? s.t('register.invalid_pincode')
        : null;
    final roles = <(UserRole, IconData)>[
      (UserRole.customer, Icons.person_outline),
      (UserRole.retailer, AppIcons.store),
      (UserRole.brand, AppIcons.brand),
      (UserRole.partner, Icons.handshake_outlined),
      (UserRole.rider, Icons.delivery_dining_outlined),
    ];
    return AuthScaffold(
      title: s.t('register.title'),
      onBack: () => ref.read(authControllerProvider.notifier).cancelPending(),
      children: [
        Text(s.t('register.role_label'),
            style: Theme.of(context).textTheme.titleMedium),
        const SizedBox(height: 8),
        LayoutBuilder(builder: (context, constraints) {
          final width = (constraints.maxWidth - 12) / 2;
          return Wrap(
            spacing: 12,
            runSpacing: 12,
            children: [
              for (final item in roles)
                SizedBox(
                  width: width,
                  child: _RoleCard(
                    icon: item.$2,
                    label: s.t('role.${item.$1.name}'),
                    selected: _role == item.$1,
                    onTap: () => setState(() {
                      _role = item.$1;
                      _submitted = false;
                      _error = null;
                    }),
                  ),
                ),
            ],
          );
        }),
        const SizedBox(height: 20),
        AppTextField(
          label: s.t('register.name_label'),
          controller: _name,
          textInputAction: TextInputAction.next,
          errorText: _required(requiredMsg, _name),
          onChanged: (_) => setState(() {}),
        ),
        if (_needsBusinessName || _isRetailer) ...[
          const SizedBox(height: 16),
          AppTextField(
            label: _role == UserRole.brand
                ? s.t('register.brand_name')
                : _role == UserRole.partner
                    ? 'Partner / agency name'
                    : s.t('register.shop_name'),
            controller: _shopName,
            textInputAction: TextInputAction.next,
            errorText: _submitted && _shopName.text.trim().isEmpty
                ? requiredMsg
                : null,
            onChanged: (_) => setState(() {}),
          ),
        ],
        if (_isRetailer) ...[
          const SizedBox(height: 16),
          AppTextField(
            label: s.t('register.category'),
            controller: _category,
            textInputAction: TextInputAction.next,
            errorText: _required(requiredMsg, _category),
            onChanged: (_) => setState(() {}),
          ),
          const SizedBox(height: 16),
          AppTextField(
            label: s.t('register.address'),
            controller: _address,
            textInputAction: TextInputAction.next,
            errorText: _required(requiredMsg, _address),
            onChanged: (_) => setState(() {}),
          ),
          const SizedBox(height: 16),
          AppTextField(
            label: s.t('register.pincode_label'),
            controller: _pincode,
            keyboardType: TextInputType.number,
            maxLength: 6,
            digitsOnly: true,
            textInputAction: TextInputAction.done,
            errorText: pinError,
            onChanged: (_) => setState(() {}),
            onSubmitted: (_) => _submit(),
          ),
        ],
        if (_role == UserRole.brand) ...[
          const SizedBox(height: 16),
          AppTextField(
            label: s.t('register.gstin_optional'),
            controller: _gstin,
            textInputAction: TextInputAction.next,
          ),
          const SizedBox(height: 16),
          AppTextField(
            label: s.t('register.fssai_optional'),
            controller: _fssai,
            textInputAction: TextInputAction.done,
          ),
        ],
        if (_role == UserRole.customer || _role == UserRole.rider) ...[
          const SizedBox(height: 12),
          Text(
            _role == UserRole.customer
                ? 'Your account is ready after phone verification.'
                : 'Rider access may require operations approval before jobs appear.',
            style: Theme.of(context).textTheme.bodySmall,
          ),
        ],
        if (_error != null) ...[
          const SizedBox(height: 12),
          Text(_error!, style: const TextStyle(color: AppColors.danger)),
        ],
        const SizedBox(height: 24),
        AppButton(
          label: s.t('register.submit'),
          loading: _busy,
          onPressed: _submit,
        ),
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
          padding: const EdgeInsets.symmetric(vertical: 16, horizontal: 8),
          child: Column(
            children: [
              Icon(icon, size: 30, color: AppColors.primary),
              const SizedBox(height: 8),
              Text(
                label,
                textAlign: TextAlign.center,
                style: Theme.of(context).textTheme.titleSmall,
              ),
            ],
          ),
        ),
      ),
    );
  }
}
