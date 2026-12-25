import 'dart:math' as math;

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
  /// Page backgrounds of the plum dark style: (start colour, end colour, glow colour).
  static (Color, Color, Color) backdropColours(Backdrop b) => switch (b) {
    Backdrop.plum || Backdrop.flat => (const Color(0xFF160A15), const Color(0xFF2E1819), coral),
    Backdrop.sunset => (const Color(0xFF1A0B12), const Color(0xFF3A1B1A), const Color(0xFFFF8A3D)),
    Backdrop.ocean => (const Color(0xFF06121C), const Color(0xFF0E2D3C), const Color(0xFF3DDBD9)),
    Backdrop.forest => (const Color(0xFF07140E), const Color(0xFF15321F), const Color(0xFF7BD88F)),
    Backdrop.violet => (const Color(0xFF100A1E), const Color(0xFF2B1A46), const Color(0xFFC77DFF)),
    Backdrop.slate => (const Color(0xFF0E1014), const Color(0xFF23282F), const Color(0xFF8AA0C0)),
  };

  /// The gradient and its glow for [angle] degrees (CSS style: 180 = top to bottom, 90 = left to right).
  static BoxDecoration backdropDecoration(Backdrop b, double angle, double glow) {
    final (a, z, g) = backdropColours(b);
    final r = angle * 3.14159265 / 180, dx = math.sin(r), dy = -math.cos(r);
    return BoxDecoration(
      gradient: LinearGradient(begin: Alignment(-dx, -dy), end: Alignment(dx, dy), colors: [a, z]),
    );
  }

  static BoxDecoration backdropGlowDecoration(Backdrop b, double angle, double glow) {
    final r = angle * 3.14159265 / 180;
    return BoxDecoration(
      gradient: RadialGradient(
        center: Alignment(math.sin(r) * 0.8, -math.cos(r) * 1.05),
        radius: 1.0,
        colors: [
          backdropColours(b).$3.withValues(alpha: glow),
          Colors.transparent,
        ],
      ),
    );
  }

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
    final style = ShowBoStyle.from(store, surface: high, dark: dark, page: bg, ink: text);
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
      scaffoldBackgroundColor: style.paintsPage ? Colors.transparent : bg, // the plum style paints its own background: see AppBackdrop
      extensions: [style],
      appBarTheme: AppBarTheme(backgroundColor: style.paintsPage ? Colors.transparent : bg, surfaceTintColor: Colors.transparent),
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
  const ShowBoStyle({
    required this.glass,
    required this.look,
    required this.blur,
    required this.radius,
    required this.icon,
    required this.timeline,
    required this.animate,
    required this.glow,
    required this.backdrop,
    required this.angle,
    required this.glowStrength,
    required this.doodle,
    required this.doodleStrength,
    required this.page,
    required this.ink,
  });

  factory ShowBoStyle.from(AppStore s, {required Color surface, required bool dark, required Color page, required Color ink}) => ShowBoStyle(
    glass: switch (s.get(S.panelLook)) {
      // On dark themes the glass stays see-through at every opacity (Solid is there for opaque); light ink needs the full value.
      PanelLook.glass => surface.withValues(alpha: s.get(S.glass) * (dark ? 0.55 : 1)),
      PanelLook.solid => surface,
      PanelLook.clear => const Color(0x24000000),
      PanelLook.dark => const Color(0xFF0A0A0F).withValues(alpha: s.get(S.glass).clamp(0.45, 0.95)),
      PanelLook.darkSolid => const Color(0xFF0A0A0F),
      // White mist while clear; it turns smoky as it gets denser, so the white icons and text stay readable.
      PanelLook.frosted => Color.lerp(Colors.white, const Color(0xFF3A323C), ((s.get(S.frost) - 0.16) / 0.4).clamp(0, 1))!.withValues(alpha: s.get(S.frost)),
    },
    look: s.get(S.panelLook),
    blur: s.get(S.blur) && s.get(S.panelLook) != PanelLook.solid && s.get(S.panelLook) != PanelLook.darkSolid && s.get(S.panelLook) != PanelLook.clear,
    radius: s.get(S.radius),
    icon: s.get(S.iconSize),
    timeline: s.get(S.timeline),
    animate: s.get(S.motion) == Motion.smooth,
    glow: dark && s.get(S.darkStyle) == DarkStyle.plum && s.get(S.backdrop) != Backdrop.flat,
    backdrop: s.get(S.backdrop),
    angle: s.get(S.backdropAngle),
    glowStrength: s.get(S.backdropGlow),
    doodle: s.get(S.doodle),
    doodleStrength: s.get(S.doodleStrength),
    page: page,
    ink: ink,
  );

  static ShowBoStyle of(BuildContext context) => Theme.of(context).extension<ShowBoStyle>()!;

  final Color glass; // overlay panels over the picture
  final PanelLook look;

  /// Panels that are dark or see-through over the picture: their icons and text are light whatever the theme.
  bool get lightInk => look == PanelLook.clear || look == PanelLook.dark || look == PanelLook.darkSolid || look == PanelLook.frosted;
  final bool blur;
  final double radius;
  final double icon;
  final double timeline;
  final bool animate;
  final bool glow; // the plum dark style with a gradient background (not Flat)
  final Backdrop backdrop;
  final double angle, glowStrength;
  final Doodle doodle;
  final double doodleStrength;
  final Color page, ink; // the theme's flat page colour and text colour

  /// Pages are transparent and [AppBackdrop] paints the background.
  bool get paintsPage => glow || doodle != Doodle.off;

  double get playSize => icon * 2.4;
  Duration get fade => animate ? const Duration(milliseconds: 220) : Duration.zero;
  Duration get slow => animate ? const Duration(milliseconds: 650) : Duration.zero;

  @override
  ShowBoStyle copyWith() => this;
  @override
  ShowBoStyle lerp(ShowBoStyle? other, double t) => t < 0.5 ? this : (other ?? this);
}
