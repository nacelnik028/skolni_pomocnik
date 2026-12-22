import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../core/models.dart';

/// Barvy, které Material ColorScheme nemá: barva podle typu položky
/// a tmavý blok pro zadávání věty.
@immutable
class PlanColors extends ThemeExtension<PlanColors> {
  final Color test;
  final Color ukol;
  final Color odevzdat;
  final Color projekt;
  final Color jine;

  /// Pozadí bloku s polem pro větu.
  final Color composer;
  final Color onComposer;

  /// Hlavní akce v bloku (Rozebrat).
  final Color spark;
  final Color onSpark;

  const PlanColors({
    required this.test,
    required this.ukol,
    required this.odevzdat,
    required this.projekt,
    required this.jine,
    required this.composer,
    required this.onComposer,
    required this.spark,
    required this.onSpark,
  });

  static const light = PlanColors(
    test: Color(0xFFD7303F),
    ukol: Color(0xFF2B63D9),
    odevzdat: Color(0xFFD98A00),
    projekt: Color(0xFF0E9465),
    jine: Color(0xFF687083),
    composer: Color(0xFF16254A),
    onComposer: Color(0xFFFFFFFF),
    spark: Color(0xFFFFC23D),
    onSpark: Color(0xFF16254A),
  );

  static const dark = PlanColors(
    test: Color(0xFFFF6E7A),
    ukol: Color(0xFF7FA6FF),
    odevzdat: Color(0xFFFFC23D),
    projekt: Color(0xFF45D29E),
    jine: Color(0xFFA0A8B8),
    composer: Color(0xFF1E2E60),
    onComposer: Color(0xFFFFFFFF),
    spark: Color(0xFFFFC23D),
    onSpark: Color(0xFF16254A),
  );

  Color forType(ItemType t) => switch (t) {
        ItemType.test => test,
        ItemType.ukol => ukol,
        ItemType.odevzdat => odevzdat,
        ItemType.projekt => projekt,
        ItemType.jine => jine,
      };

  /// Barva podle Notion tagu („Test“, „Úkol“, „Projekt“…).
  Color forTags(List<String> tags) {
    final t = tags.map((e) => e.toLowerCase()).toList();
    if (t.any((x) => x.startsWith('test'))) return test;
    if (t.any((x) => x.startsWith('projekt'))) return projekt;
    if (t.any((x) => x.startsWith('odevzd'))) return odevzdat;
    if (t.any((x) => x.startsWith('úkol') || x.startsWith('ukol'))) return ukol;
    return jine;
  }

  /// Čitelná barva textu na plné barvě typu.
  Color onType(Color c) =>
      c.computeLuminance() > 0.22 ? const Color(0xFF101B38) : Colors.white;

  @override
  PlanColors copyWith() => this;

  @override
  PlanColors lerp(ThemeExtension<PlanColors>? other, double t) {
    if (other is! PlanColors) return this;
    Color l(Color a, Color b) => Color.lerp(a, b, t)!;
    return PlanColors(
      test: l(test, other.test),
      ukol: l(ukol, other.ukol),
      odevzdat: l(odevzdat, other.odevzdat),
      projekt: l(projekt, other.projekt),
      jine: l(jine, other.jine),
      composer: l(composer, other.composer),
      onComposer: l(onComposer, other.onComposer),
      spark: l(spark, other.spark),
      onSpark: l(onSpark, other.onSpark),
    );
  }
}

extension PlanTheme on BuildContext {
  PlanColors get plan => Theme.of(this).extension<PlanColors>() ?? PlanColors.light;
}

const _subjectColors = {
  'VWA': Color(0xFFC2410C),
  'HW': Color(0xFF52637A),
  'KYB': Color(0xFF0F766E),
  'CJL': Color(0xFFB91C4B),
  'ANJ': Color(0xFF1D4ED8),
  'OSY': Color(0xFF6D28D9),
  'ELE': Color(0xFFB45309),
  'NEJ': Color(0xFF7C5E10),
  'MAT': Color(0xFF1E7FCB),
  'PSI': Color(0xFF0E7490),
  'PRG': Color(0xFF15803D),
  'OBN': Color(0xFF9D174D),
  'PGR': Color(0xFFA21CAF),
  'EKO': Color(0xFF4D7C0F),
  'PRA': Color(0xFF6B4F3A),
  'CIT': Color(0xFF4338CA),
  'ZDB': Color(0xFF0369A1),
  'TVZ': Color(0xFFD9480F),
};

/// Stálá barva předmětu. [onDark] = světlejší odstín na tmavé pozadí.
Color subjectColor(String code, {required bool onDark}) {
  final c = _subjectColors[code] ?? const Color(0xFF687083);
  if (!onDark) return c;
  final h = HSLColor.fromColor(c);
  return h.withLightness(0.72).withSaturation((h.saturation * 0.95).clamp(0, 1)).toColor();
}

/// Číslice stejné šířky – časy pod sebou lícují.
const tabular = [FontFeature.tabularFigures()];

class AppTheme {
  static const _navy = Color(0xFF1F3470);

  static ThemeData light() {
    final cs = ColorScheme.fromSeed(seedColor: _navy).copyWith(
      primary: const Color(0xFF1F3470),
      onPrimary: Colors.white,
      surface: const Color(0xFFEEF1F8),
      surfaceContainerLowest: Colors.white,
      surfaceContainerLow: const Color(0xFFF7F9FD),
      surfaceContainer: const Color(0xFFE7EBF5),
      surfaceContainerHigh: const Color(0xFFDFE4F1),
      outlineVariant: const Color(0xFFD9DFEC),
    );
    return _build(cs, PlanColors.light);
  }

  static ThemeData dark() {
    final cs = ColorScheme.fromSeed(seedColor: _navy, brightness: Brightness.dark)
        .copyWith(
      primary: const Color(0xFFAFC2FF),
      onPrimary: const Color(0xFF101B38),
      surface: const Color(0xFF0B101E),
      surfaceContainerLowest: const Color(0xFF161D31),
      surfaceContainerLow: const Color(0xFF141A2C),
      surfaceContainer: const Color(0xFF1B2339),
      surfaceContainerHigh: const Color(0xFF222B44),
      outlineVariant: const Color(0xFF2A3350),
    );
    return _build(cs, PlanColors.dark);
  }

  static ThemeData _build(ColorScheme cs, PlanColors plan) {
    final base = ThemeData(colorScheme: cs, useMaterial3: true);
    final tt = base.textTheme;
    final text = tt.copyWith(
      headlineMedium: tt.headlineMedium?.copyWith(fontWeight: FontWeight.w800, letterSpacing: -0.6),
      headlineSmall: tt.headlineSmall?.copyWith(fontWeight: FontWeight.w800, letterSpacing: -0.4),
      titleLarge: tt.titleLarge?.copyWith(fontWeight: FontWeight.w800, letterSpacing: -0.3),
      titleMedium: tt.titleMedium?.copyWith(fontWeight: FontWeight.w700),
      titleSmall: tt.titleSmall?.copyWith(fontWeight: FontWeight.w700),
      labelLarge: tt.labelLarge?.copyWith(fontWeight: FontWeight.w700),
    );
    const stadium = StadiumBorder();
    final dark = cs.brightness == Brightness.dark;

    return base.copyWith(
      textTheme: text,
      scaffoldBackgroundColor: cs.surface,
      extensions: [plan],
      appBarTheme: AppBarTheme(
        backgroundColor: cs.surface,
        surfaceTintColor: Colors.transparent,
        scrolledUnderElevation: 0,
        centerTitle: false,
        toolbarHeight: 72,
        titleSpacing: 20,
        titleTextStyle: text.headlineMedium?.copyWith(
          fontSize: 30,
          letterSpacing: -0.8,
          color: cs.onSurface,
        ),
        systemOverlayStyle: overlayFor(cs.brightness),
      ),
      cardTheme: CardTheme(
        color: cs.surfaceContainerLowest,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        margin: EdgeInsets.zero,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(24),
          side: dark ? BorderSide(color: cs.outlineVariant) : BorderSide.none,
        ),
      ),
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: cs.surfaceContainerLowest,
        contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(16),
          borderSide: BorderSide(color: cs.outlineVariant),
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(16),
          borderSide: BorderSide(color: cs.outlineVariant),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(16),
          borderSide: BorderSide(color: cs.primary, width: 2),
        ),
      ),
      filledButtonTheme: FilledButtonThemeData(
        style: FilledButton.styleFrom(
          shape: stadium,
          minimumSize: const Size(64, 48),
          padding: const EdgeInsets.symmetric(horizontal: 22),
          textStyle: text.labelLarge?.copyWith(fontSize: 15),
        ),
      ),
      outlinedButtonTheme: OutlinedButtonThemeData(
        style: OutlinedButton.styleFrom(
          shape: stadium,
          minimumSize: const Size(64, 48),
          side: BorderSide(color: cs.outlineVariant),
          textStyle: text.labelLarge,
        ),
      ),
      textButtonTheme: TextButtonThemeData(
        style: TextButton.styleFrom(
          shape: stadium,
          minimumSize: const Size(48, 48),
          textStyle: text.labelLarge,
        ),
      ),
      chipTheme: ChipThemeData(
        shape: const StadiumBorder(),
        side: BorderSide(color: cs.outlineVariant),
        backgroundColor: cs.surfaceContainerLowest,
        selectedColor: plan.spark,
        checkmarkColor: plan.onSpark,
        labelStyle: text.labelLarge?.copyWith(
          color: WidgetStateColor.resolveWith(
              (s) => s.contains(WidgetState.selected) ? plan.onSpark : cs.onSurface),
        ),
      ),
      navigationBarTheme: NavigationBarThemeData(
        backgroundColor: cs.surfaceContainerLowest,
        surfaceTintColor: Colors.transparent,
        indicatorColor: plan.spark,
        iconTheme: WidgetStateProperty.resolveWith((s) => IconThemeData(
            color: s.contains(WidgetState.selected) ? plan.onSpark : cs.onSurfaceVariant)),
        height: 74,
        labelTextStyle: WidgetStateProperty.resolveWith((s) => text.labelMedium?.copyWith(
              fontWeight: s.contains(WidgetState.selected) ? FontWeight.w800 : FontWeight.w500,
            )),
      ),
      navigationRailTheme: NavigationRailThemeData(
        backgroundColor: cs.surfaceContainerLowest,
        indicatorColor: plan.spark,
        selectedIconTheme: IconThemeData(color: plan.onSpark),
        unselectedIconTheme: IconThemeData(color: cs.onSurfaceVariant),
        selectedLabelTextStyle:
            text.labelMedium?.copyWith(fontWeight: FontWeight.w800, color: cs.onSurface),
        unselectedLabelTextStyle: text.labelMedium?.copyWith(color: cs.onSurfaceVariant),
      ),
      snackBarTheme: SnackBarThemeData(
        behavior: SnackBarBehavior.floating,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
      ),
      dialogTheme: DialogTheme(
        backgroundColor: cs.surfaceContainerLowest,
        surfaceTintColor: Colors.transparent,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(28)),
      ),
      bottomSheetTheme: BottomSheetThemeData(
        backgroundColor: cs.surfaceContainerLowest,
        surfaceTintColor: Colors.transparent,
      ),
      listTileTheme: ListTileThemeData(iconColor: cs.onSurfaceVariant),
      dividerTheme: DividerThemeData(color: cs.outlineVariant, space: 1, thickness: 1),
      progressIndicatorTheme: ProgressIndicatorThemeData(
        linearTrackColor: cs.surfaceContainerHigh,
        linearMinHeight: 4,
      ),
    );
  }

  static SystemUiOverlayStyle overlayFor(Brightness b) =>
      (b == Brightness.dark ? SystemUiOverlayStyle.light : SystemUiOverlayStyle.dark)
          .copyWith(statusBarColor: Colors.transparent);
}

/// Obsah na širokém okně (Windows) drží rozumnou šířku.
class ContentWidth extends StatelessWidget {
  final Widget child;
  final double max;
  const ContentWidth({super.key, required this.child, this.max = 640});
  @override
  Widget build(BuildContext context) => Align(
        alignment: Alignment.topCenter,
        child: ConstrainedBox(constraints: BoxConstraints(maxWidth: max), child: child),
      );
}

/// Záhlaví obrazovky zarovnané s obsahem i v širokém okně.
class PageBar extends StatelessWidget implements PreferredSizeWidget {
  final String title;
  final bool busy;
  final VoidCallback? onRefresh;
  final bool showRefresh;
  const PageBar(this.title,
      {super.key, this.busy = false, this.onRefresh, this.showRefresh = true});

  @override
  Size get preferredSize => const Size.fromHeight(76);

  @override
  Widget build(BuildContext context) => AppBar(
        titleSpacing: 16,
        title: ContentWidth(
          child: Row(
            children: [
              const SizedBox(width: 4),
              Expanded(child: Text(title)),
              if (showRefresh)
                IconButton(
                  tooltip: 'Obnovit',
                  onPressed: busy ? null : onRefresh,
                  icon: const Icon(Icons.refresh_rounded),
                ),
            ],
          ),
        ),
        bottom: PreferredSize(
            preferredSize: const Size.fromHeight(4),
            child: busy ? const LinearProgressIndicator() : const SizedBox(height: 4)),
      );
}

/// Výrazný, ale klidný pruh se zprávou (chybí token, chyba, fronta…).
class NoticeBar extends StatelessWidget {
  final IconData icon;
  final String title;
  final String? body;
  final Color color;
  final Widget? action;
  const NoticeBar({
    super.key,
    required this.icon,
    required this.title,
    this.body,
    required this.color,
    this.action,
  });

  @override
  Widget build(BuildContext context) {
    final tt = Theme.of(context).textTheme;
    final cs = Theme.of(context).colorScheme;
    return Container(
      padding: const EdgeInsets.fromLTRB(14, 12, 10, 12),
      decoration: BoxDecoration(
        color: color.withOpacity(cs.brightness == Brightness.dark ? 0.16 : 0.10),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: color.withOpacity(0.28)),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.only(top: 1),
            child: Icon(icon, size: 20, color: color),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(title, style: tt.titleSmall),
                if (body != null) ...[
                  const SizedBox(height: 2),
                  Text(body!, style: tt.bodyMedium?.copyWith(color: cs.onSurfaceVariant)),
                ],
              ],
            ),
          ),
          if (action != null) action!,
        ],
      ),
    );
  }
}

/// Ikona řádku v Nastavení na barevném podkladu.
class TileIcon extends StatelessWidget {
  final IconData icon;
  final Color? color;
  const TileIcon(this.icon, {super.key, this.color});
  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final c = color ?? cs.primary;
    return Container(
      width: 40,
      height: 40,
      decoration: BoxDecoration(
        color: c.withOpacity(cs.brightness == Brightness.dark ? 0.18 : 0.10),
        borderRadius: BorderRadius.circular(13),
      ),
      child: Icon(icon, size: 21, color: c),
    );
  }
}

/// Štítek předmětu v jeho barvě.
class SubjectBadge extends StatelessWidget {
  final String code;
  final String label;
  final bool faded;
  const SubjectBadge({super.key, required this.code, required this.label, this.faded = false});
  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final c = subjectColor(code, onDark: cs.brightness == Brightness.dark);
    return Container(
      constraints: const BoxConstraints(minWidth: 46),
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 5),
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: faded ? cs.surfaceContainerHigh : c,
        borderRadius: BorderRadius.circular(10),
      ),
      child: Text(label,
          style: Theme.of(context).textTheme.labelLarge?.copyWith(
              fontWeight: FontWeight.w800,
              color: faded ? cs.onSurfaceVariant : context.plan.onType(c))),
    );
  }
}

/// Malý nadpis sekce.
class SectionLabel extends StatelessWidget {
  final String text;
  final EdgeInsets padding;
  const SectionLabel(this.text,
      {super.key, this.padding = const EdgeInsets.fromLTRB(4, 24, 4, 10)});
  @override
  Widget build(BuildContext context) => Padding(
        padding: padding,
        child: Text(text,
            style: Theme.of(context).textTheme.titleMedium?.copyWith(
                  fontWeight: FontWeight.w800,
                  letterSpacing: -0.2,
                )),
      );
}
