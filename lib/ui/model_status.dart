/// Ukazatele, jestli se používá lokální model.
library;

import 'package:flutter/material.dart';

import '../app/parse_service.dart';
import 'theme.dart';

({IconData icon, Color color, String text}) _describe(
    BuildContext context, ModelStatus s) {
  final p = context.plan;
  final cs = Theme.of(context).colorScheme;
  final name = s.modelLabel ?? 'model';
  return switch (s.phase) {
    ModelPhase.ready => (
        icon: Icons.auto_awesome_rounded,
        color: p.ukol,
        text: 'Model $name je připravený'
      ),
    ModelPhase.working => (
        icon: Icons.auto_awesome_rounded,
        color: p.spark,
        text: 'Model $name přemýšlí…'
      ),
    ModelPhase.loading => (
        icon: Icons.hourglass_top_rounded,
        color: p.odevzdat,
        text: 'Model $name se načítá…'
      ),
    ModelPhase.missing => (
        icon: Icons.download_rounded,
        color: cs.error,
        text: 'Model není stažený – jedou jen pravidla'
      ),
    ModelPhase.off => (
        icon: Icons.block_rounded,
        color: cs.onSurfaceVariant,
        text: 'Model je vypnutý – jedou jen pravidla'
      ),
    ModelPhase.failed => (
        icon: Icons.error_outline_rounded,
        color: cs.error,
        text: 'Model $name selhal${s.error != null ? ': ${s.error}' : ''}'
      ),
  };
}

/// Malý odznak stavu modelu (hlavní obrazovka).
class ModelStatusChip extends StatelessWidget {
  final ParseService parser;
  final VoidCallback? onTap;
  const ModelStatusChip({super.key, required this.parser, this.onTap});

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<ModelStatus>(
      valueListenable: parser.status,
      builder: (context, s, _) {
        final d = _describe(context, s);
        final tt = Theme.of(context).textTheme;
        return Material(
          color: d.color.withOpacity(0.14),
          shape: StadiumBorder(side: BorderSide(color: d.color.withOpacity(0.4))),
          child: InkWell(
            customBorder: const StadiumBorder(),
            onTap: onTap,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (s.phase == ModelPhase.working || s.phase == ModelPhase.loading)
                    SizedBox(
                      width: 14,
                      height: 14,
                      child: CircularProgressIndicator(strokeWidth: 2, color: d.color),
                    )
                  else
                    Icon(d.icon, size: 16, color: d.color),
                  const SizedBox(width: 8),
                  Flexible(
                    child: Text(d.text,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: tt.labelMedium?.copyWith(fontWeight: FontWeight.w700)),
                  ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }
}

/// Řádek se stavem modelu v Nastavení.
class ModelStatusTile extends StatelessWidget {
  final ParseService parser;
  const ModelStatusTile({super.key, required this.parser});

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<ModelStatus>(
      valueListenable: parser.status,
      builder: (context, s, _) {
        final d = _describe(context, s);
        return ListTile(
          leading: TileIcon(d.icon, color: d.color),
          title: Text(d.text),
          subtitle: const Text('Stav teď, na tomhle zařízení'),
        );
      },
    );
  }
}

/// Kdo zprávu rozebral – ukazuje se nad návrhy.
class ParseSourceBanner extends StatelessWidget {
  final ParseResult result;
  const ParseSourceBanner({super.key, required this.result});

  @override
  Widget build(BuildContext context) {
    final p = context.plan;
    final secs = (result.elapsed.inMilliseconds / 1000).toStringAsFixed(1);
    if (result.fromModel) {
      return NoticeBar(
        icon: Icons.auto_awesome_rounded,
        color: p.ukol,
        title: 'Rozebral lokální model ${result.modelLabel ?? ''} ($secs s)',
      );
    }
    return NoticeBar(
      icon: Icons.rule_rounded,
      color: p.odevzdat,
      title: 'Rozebrala pravidla, ne model',
      body: result.reason == null ? null : 'Proč: ${result.reason}.',
    );
  }
}
