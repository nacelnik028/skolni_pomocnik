import 'dart:io';

import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';

import '../app/app_state.dart';
import '../app/updater.dart';
import 'theme.dart';

/// Nová verze: stažení, průběh a instalace. Bez nové verze nic nezabírá.
class UpdateCard extends StatelessWidget {
  final AppState app;
  final EdgeInsets padding;
  const UpdateCard({super.key, required this.app, this.padding = EdgeInsets.zero});

  Future<void> _install(BuildContext context) async {
    if (Platform.isWindows && app.hasUnsavedInput) {
      final go = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('Máš rozepsaný text'),
          content: const Text('Aplikace se kvůli aktualizaci zavře a neuložený text zmizí.'),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Počkat')),
            FilledButton(
                onPressed: () => Navigator.pop(ctx, true), child: const Text('Aktualizovat')),
          ],
        ),
      );
      if (go != true) return;
    }
    await app.updater.install();
  }

  @override
  Widget build(BuildContext context) {
    final release = app.update;
    if (release == null) return const SizedBox.shrink();
    final p = context.plan;
    final updater = app.updater;
    return Padding(
      padding: padding,
      child: ValueListenableBuilder<UpdateState>(
        valueListenable: updater.state,
        builder: (context, st, _) {
          Widget button(String label, VoidCallback onPressed) =>
              TextButton(onPressed: onPressed, child: Text(label));
          final error = Theme.of(context).colorScheme.error;
          return switch (st.phase) {
            UpdatePhase.idle => NoticeBar(
                icon: Icons.system_update_rounded,
                color: p.projekt,
                title: 'Je tu verze ${release.version}',
                action: Updater.assetFor(release) == null
                    ? button('Otevřít', () => _openPage(release.url))
                    : button('Stáhnout', () => updater.prepare(manual: true)),
              ),
            UpdatePhase.downloading => NoticeBar(
                icon: Icons.downloading_rounded,
                color: p.projekt,
                title: 'Stahuji verzi ${release.version}',
                body: '${(st.progress * 100).floor()} %',
              ),
            UpdatePhase.ready => NoticeBar(
                icon: Icons.system_update_rounded,
                color: p.projekt,
                title: 'Verze ${release.version} je stažená',
                body: Platform.isWindows ? 'Aplikace se zavře a znovu otevře.' : null,
                action: button('Nainstalovat', () => _install(context)),
              ),
            UpdatePhase.installing => NoticeBar(
                icon: Icons.hourglass_top_rounded,
                color: p.projekt,
                title: 'Instaluji verzi ${release.version}',
              ),
            UpdatePhase.failed => NoticeBar(
                icon: Icons.error_outline_rounded,
                color: error,
                title: 'Verze ${release.version} se nenainstalovala',
                body: st.error,
                action: Column(
                  children: [
                    button(
                        'Znovu',
                        () => updater.downloaded
                            ? _install(context)
                            : updater.prepare(manual: true)),
                    button('GitHub', () => _openPage(release.url)),
                  ],
                ),
              ),
          };
        },
      ),
    );
  }

  static void _openPage(String url) =>
      launchUrl(Uri.parse(url), mode: LaunchMode.externalApplication);
}
