import 'package:flutter/material.dart';
import '../theme/app_colors.dart';

class AppBottomNav extends StatelessWidget {
  const AppBottomNav({super.key, required this.index, required this.items, required this.onSelected});
  final int index;
  final List<NavigationDestination> items;
  final ValueChanged<int> onSelected;
  @override
  Widget build(BuildContext context) => NavigationBar(
    selectedIndex: index,
    onDestinationSelected: onSelected,
    backgroundColor: AppColors.surface,
    indicatorColor: AppColors.lime,
    destinations: items,
  );
}
