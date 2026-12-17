import 'package:flutter/material.dart';

import '../core/theme.dart';
import '../widgets/logo_refresh.dart';

/// A feature not built yet: says so plainly instead of a button that does nothing.
class ComingSoonScreen extends StatelessWidget {
  const ComingSoonScreen({super.key, required this.title, required this.icon, required this.about});
  final String title;
  final IconData icon;
  final String about;

  static Future<void> open(BuildContext context, {required String title, required IconData icon, required String about}) => Navigator.of(context).push(
    MaterialPageRoute(
      builder: (_) => ComingSoonScreen(title: title, icon: icon, about: about),
    ),
  );

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: Text(title, style: const TextStyle(fontWeight: FontWeight.w700)),
      ),
      body: SafeArea(
        top: false,
        child: ComingSoonBody(title: title, icon: icon, about: about),
      ),
    );
  }
}

/// The "coming soon" message on its own, for a page or a tab.
class ComingSoonBody extends StatelessWidget {
  const ComingSoonBody({super.key, required this.title, required this.icon, required this.about});
  final String title;
  final IconData icon;
  final String about;

  @override
  Widget build(BuildContext context) {
    // Pull to refresh works here as on every page; there is nothing to fetch yet.
    return LayoutBuilder(
      builder: (context, box) => LogoRefresh(
        onRefresh: () async {},
        child: SingleChildScrollView(
          physics: const AlwaysScrollableScrollPhysics(),
          child: ConstrainedBox(
            constraints: BoxConstraints(minHeight: box.maxHeight),
            child: Center(
              child: Padding(
                padding: const EdgeInsets.all(32),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Container(
                      width: 72,
                      height: 72,
                      decoration: BoxDecoration(color: AppColors.accent.withValues(alpha: 0.1), borderRadius: BorderRadius.circular(20)),
                      child: Icon(icon, size: 36, color: AppColors.accent),
                    ),
                    const SizedBox(height: 18),
                    Text(
                      title,
                      textAlign: TextAlign.center,
                      style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w700, color: AppColors.ink),
                    ),
                    const SizedBox(height: 8),
                    Text(
                      about,
                      textAlign: TextAlign.center,
                      style: const TextStyle(color: AppColors.inkMuted, height: 1.4),
                    ),
                    const SizedBox(height: 14),
                    const Text(
                      'Coming next in Bridge One.',
                      style: TextStyle(color: AppColors.accent, fontWeight: FontWeight.w600),
                    ),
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
