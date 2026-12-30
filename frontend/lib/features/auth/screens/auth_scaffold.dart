import 'package:flutter/material.dart';
import '../../../core/theme/app_colors.dart';
import '../../../core/widgets/demandly_logo.dart';
import '../../../core/widgets/login_motion_background.dart';

/// Deep-green animated sign-in scene with an accessible, responsive cream card.
class AuthScaffold extends StatelessWidget {
  const AuthScaffold({super.key, required this.title, required this.children, this.onBack});
  final String title;
  final List<Widget> children;
  final VoidCallback? onBack;

  @override
  Widget build(BuildContext context) => Scaffold(
    backgroundColor: AppColors.primary,
    body: Stack(children: [
      const Positioned.fill(child: LoginMotionBackground()),
      SafeArea(child: LayoutBuilder(builder: (context, constraints) =>
        SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(20, 18, 20, 24),
          child: ConstrainedBox(
            constraints: BoxConstraints(minHeight: constraints.maxHeight - 42),
            child: Center(child: TweenAnimationBuilder<double>(
              tween: Tween(begin: 26, end: 0),
              duration: const Duration(milliseconds: 320),
              curve: Curves.easeOutCubic,
              builder: (context, offset, child) => Opacity(
                opacity: 1 - (offset / 26),
                child: Transform.translate(offset: Offset(0, offset), child: child),
              ),
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 480),
                child: Container(
                  padding: const EdgeInsets.fromLTRB(26, 24, 26, 28),
                  decoration: BoxDecoration(
                    color: AppColors.sand,
                    borderRadius: BorderRadius.circular(28),
                    boxShadow: [BoxShadow(color: Colors.black.withValues(alpha: .18), blurRadius: 36, offset: const Offset(0, 16))],
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      if (onBack != null)
                        Align(alignment: Alignment.centerLeft,
                          child: IconButton(onPressed: onBack, icon: const Icon(Icons.arrow_back_rounded))),
                      const Center(child: DemoraLogo(size: 48)),
                      const SizedBox(height: 26),
                      Text(title, style: Theme.of(context).textTheme.headlineSmall,
                        textAlign: TextAlign.center),
                      const SizedBox(height: 22),
                      ...children,
                    ],
                  ),
                ),
              ),
            )),
          ),
        ),
      )),
    ]),
  );
}
