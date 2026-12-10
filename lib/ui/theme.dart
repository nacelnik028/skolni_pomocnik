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
    composer: Color(0xFF24366D),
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
      c.computeLuminance() > 0.45 ? const Color(0xFF16254A) : Colors.white;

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

/// Číslice stejné šířky – časy pod sebou lícují.
const tabular = [FontFeature.tabularFigures()];

class AppTheme {
  static const _navy = Color(0xFF1F3470);

  static ThemeData light() {
    final cs = ColorScheme.fromSeed(seedColor: _navy).copyWith(
      primary: const Color(0xFF1F3470),
      onPrimary: Colors.white,
      surface: const Color(0xFFF3F4F8),
      surfaceContainerLowest: Colors.white,
      surfaceContainerLow: const Color(0xFFFAFAFD),
      surfaceContainer: const Color(0xFFEDEFF5),
      surfaceContainerHigh: const Color(0xFFE6E9F1),
      outlineVariant: const Color(0xFFDDE1EB),
    );
    return _build(cs, PlanColors.light);
  }

  static ThemeData dark() {
    final cs = ColorScheme.fromSeed(seedColor: _navy, brightness: Brightness.dark)
        .copyWith(
      surface: const Color(0xFF0E1322),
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
        titleTextStyle: TextStyle(
          fontSize: 26,
          height: 1.2,
          fontWeight: FontWeight.w800,
          letterSpacing: -0.4,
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
          borderRadius: BorderRadius.circular(22),
          side: BorderSide(color: cs.outlineVariant),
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
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
        side: BorderSide(color: cs.outlineVariant),
        backgroundColor: cs.surfaceContainerLowest,
        labelStyle: text.labelLarge?.copyWith(color: cs.onSurface),
      ),
      navigationBarTheme: NavigationBarThemeData(
        backgroundColor: cs.surfaceContainerLowest,
        surfaceTintColor: Colors.transparent,
        indicatorColor: dark ? cs.primaryContainer : const Color(0xFFDCE3F8),
        height: 72,
        labelTextStyle: WidgetStateProperty.resolveWith((s) => text.labelMedium?.copyWith(
              fontWeight: s.contains(WidgetState.selected) ? FontWeight.w800 : FontWeight.w500,
            )),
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
            style: Theme.of(context).textTheme.titleSmall?.copyWith(
                  color: Theme.of(context).colorScheme.onSurfaceVariant,
                  letterSpacing: 0.2,
                )),
      );
}
