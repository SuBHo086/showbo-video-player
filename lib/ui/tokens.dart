import 'package:flutter/material.dart';

import '../store/app_store.dart';

/// Design tokens. Fixed spacing lives here as constants; everything the user can customise
/// (accent, glass, corners, sizes, motion) comes from [ShowBoStyle], built from the saved settings.
/// Screens use these, never one-off values.
abstract final class Tokens {
  // Brand palette from the logo.
  static const plum = Color(0xFF1D0A1A);
  static const coral = Color(0xFFF16447);
  static const cream = Color(0xFFFDF4E2);
  static const stage = Color(0xFF000000); // behind the picture, in every theme
  static const error = Color(0xFFFF6B6B);

  /// Accent presets offered before the free colour picker.
  static const accents = [0xFFF16447, 0xFFFF8A3D, 0xFFFFC145, 0xFF7BD88F, 0xFF3DDBD9, 0xFF4EA8FF, 0xFF8B7BFF, 0xFFC77DFF, 0xFFFF6FB1, 0xFFFDF4E2];
  static const subtitleColors = [0xFFFFFFFF, 0xFFFFE066, 0xFF9FE2FF, 0xFFB8F2A0, 0xFFFFB3C7];

  static const gap = 6.0;
  static const pad = 12.0;
  static const radiusSm = 9.0;
  static const barMaxWidth = 900.0;
  static const narrow = 520.0;
  static const wide = 1000.0; // computer or tablet: sidebar, grids, side panels
  static const sidebar = 232.0, sidebarCompact = 76.0, panel = 400.0;
  static const roomyBar = 760.0; // phone in landscape and wider: title left, tools right in the bottom bar
  static const logo = 132.0;
  static const thumb = 132.0;
  static const heroMax = 420.0;
  static const heroWide = 480.0; // continue-watching cards on large screens
  static const centreScale = 1.35; // play controls in the middle of the picture (Centre layout)
  static const previewWidth = 176.0; // the picture above the progress bar while seeking
  static const dot = 7.0;
  static const navHeight = 68.0;

  /// Background, surface, raised surface, text and quiet text; [style] null is the light theme.
  static (Color, Color, Color, Color, Color) colours(DarkStyle? style) => switch (style) {
    null => (const Color(0xFFF4ECDD), const Color(0xFFFFFAF1), const Color(0xFFEADFCC), plum, const Color(0xFF6B5560)),
    DarkStyle.plum => (const Color(0xFF150B14), const Color(0xFF241724), const Color(0xFF342337), cream, const Color(0xFFC7B6B1)),
    DarkStyle.oled => (const Color(0xFF000000), const Color(0xFF111111), const Color(0xFF1E1E1E), const Color(0xFFF2F2F2), const Color(0xFFAAAAAA)),
    DarkStyle.contrast => (const Color(0xFF000000), const Color(0xFF000000), const Color(0xFF1A1A1A), const Color(0xFFFFFFFF), const Color(0xFFFFFFFF)),
  };

  static ThemeData theme(Brightness b, AppStore store) {
    final dark = b == Brightness.dark;
    final accent = Color(store.get(S.accent));
    final onAccent = accent.computeLuminance() > 0.45 ? plum : cream;
    final (bg, surface, high, text, text2) = colours(dark ? store.get(S.darkStyle) : null);
    final style = ShowBoStyle.from(store, surface: high, dark: dark);
    final shape = RoundedRectangleBorder(borderRadius: BorderRadius.circular(style.radius));
    return ThemeData(
      useMaterial3: true,
      brightness: b,
      colorScheme: ColorScheme(
        brightness: b,
        primary: accent,
        onPrimary: onAccent,
        secondary: accent,
        onSecondary: onAccent,
        error: error,
        onError: plum,
        surface: surface,
        onSurface: text,
        onSurfaceVariant: text2,
        surfaceContainerHighest: high,
        outline: dark && store.get(S.darkStyle) == DarkStyle.contrast ? text : text2.withValues(alpha: 0.4),
      ),
      scaffoldBackgroundColor: bg,
      extensions: [style],
      appBarTheme: AppBarTheme(backgroundColor: bg, surfaceTintColor: Colors.transparent),
      cardTheme: CardThemeData(color: surface, shape: shape, margin: EdgeInsets.zero, elevation: 0),
      dialogTheme: DialogThemeData(shape: shape, backgroundColor: surface),
      bottomSheetTheme: BottomSheetThemeData(
        backgroundColor: surface,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(style.radius + 6))),
      ),
      snackBarTheme: SnackBarThemeData(behavior: SnackBarBehavior.floating, shape: shape),
      switchTheme: SwitchThemeData(trackOutlineColor: WidgetStateProperty.all(Colors.transparent)),
      sliderTheme: SliderThemeData(
        trackHeight: style.timeline,
        activeTrackColor: accent,
        inactiveTrackColor: text.withValues(alpha: 0.2),
        thumbColor: accent,
        thumbShape: RoundSliderThumbShape(enabledThumbRadius: style.timeline + 3),
        overlayShape: const RoundSliderOverlayShape(overlayRadius: 18),
      ),
      pageTransitionsTheme: style.animate
          ? null
          : const PageTransitionsTheme(builders: {TargetPlatform.android: _NoTransition(), TargetPlatform.windows: _NoTransition()}),
    );
  }
}

class _NoTransition extends PageTransitionsBuilder {
  const _NoTransition();
  @override
  Widget buildTransitions<T>(PageRoute<T> route, BuildContext context, Animation<double> a, Animation<double> b, Widget child) => child;
}

/// The user-customisable part of the design, available to every widget via [ShowBoStyle.of].
@immutable
class ShowBoStyle extends ThemeExtension<ShowBoStyle> {
  const ShowBoStyle({required this.glass, required this.blur, required this.radius, required this.icon, required this.timeline, required this.animate});

  factory ShowBoStyle.from(AppStore s, {required Color surface, required bool dark}) => ShowBoStyle(
    glass: surface.withValues(alpha: s.get(S.glass)),
    blur: s.get(S.blur),
    radius: s.get(S.radius),
    icon: s.get(S.iconSize),
    timeline: s.get(S.timeline),
    animate: s.get(S.motion) == Motion.smooth,
  );

  static ShowBoStyle of(BuildContext context) => Theme.of(context).extension<ShowBoStyle>()!;

  final Color glass; // overlay panels over the picture
  final bool blur;
  final double radius;
  final double icon;
  final double timeline;
  final bool animate;

  double get playSize => icon * 2.4;
  Duration get fade => animate ? const Duration(milliseconds: 220) : Duration.zero;
  Duration get slow => animate ? const Duration(milliseconds: 650) : Duration.zero;

  @override
  ShowBoStyle copyWith() => this;
  @override
  ShowBoStyle lerp(ShowBoStyle? other, double t) => t < 0.5 ? this : (other ?? this);
}
