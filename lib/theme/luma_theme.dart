import 'package:material_ui/material_ui.dart';

@immutable
class LumaColors extends ThemeExtension<LumaColors> {
  const LumaColors({
    required this.ink,
    required this.background,
    required this.panel,
    required this.panelRaised,
    required this.panelSoft,
    required this.border,
    required this.borderSoft,
    required this.textPrimary,
    required this.textSecondary,
    required this.textMuted,
    required this.mint,
    required this.mintSoft,
    required this.amber,
    required this.danger,
    required this.mediaTextPrimary,
    required this.mediaTextSecondary,
    required this.mediaTextMuted,
    required this.mediaBorder,
    required this.stageBackground,
    required this.stageGrid,
    required this.controlBackground,
    required this.controlTextPrimary,
    required this.controlTextSecondary,
    required this.controlBorder,
    required this.overlayBackground,
  });

  final Color ink;
  final Color background;
  final Color panel;
  final Color panelRaised;
  final Color panelSoft;
  final Color border;
  final Color borderSoft;
  final Color textPrimary;
  final Color textSecondary;
  final Color textMuted;
  final Color mint;
  final Color mintSoft;
  final Color amber;
  final Color danger;
  final Color mediaTextPrimary;
  final Color mediaTextSecondary;
  final Color mediaTextMuted;
  final Color mediaBorder;
  final Color stageBackground;
  final Color stageGrid;
  final Color controlBackground;
  final Color controlTextPrimary;
  final Color controlTextSecondary;
  final Color controlBorder;
  final Color overlayBackground;

  static const dark = LumaColors(
    ink: Color(0xFF07110D),
    background: Color(0xFF0A0D0C),
    panel: Color(0xFF111614),
    panelRaised: Color(0xFF171D1A),
    panelSoft: Color(0xFF131816),
    border: Color(0xFF2A332F),
    borderSoft: Color(0xFF1D2522),
    textPrimary: Color(0xFFF4F7F5),
    textSecondary: Color(0xFFA1ACA6),
    textMuted: Color(0xFF6E7A74),
    mint: Color(0xFF73E4C1),
    mintSoft: Color(0xFF16372F),
    amber: Color(0xFFF5C06A),
    danger: Color(0xFFFF796F),
    mediaTextPrimary: Color(0xFFF7FAFC),
    mediaTextSecondary: Color(0xFFC0CAD3),
    mediaTextMuted: Color(0xFF8A98A5),
    mediaBorder: Color(0x33FFFFFF),
    stageBackground: Color(0xFF080B0A),
    stageGrid: Color(0xFF1B2229),
    controlBackground: Color(0xFF0D1210),
    controlTextPrimary: Color(0xFFF7FAFC),
    controlTextSecondary: Color(0xFFC0CAD3),
    controlBorder: Color(0x33FFFFFF),
    overlayBackground: Color(0xF20A0D0C),
  );

  static const light = LumaColors(
    ink: Color(0xFF111713),
    background: Color(0xFFEEF2EF),
    panel: Color(0xFFFCFDFC),
    panelRaised: Color(0xFFFFFFFF),
    panelSoft: Color(0xFFF3F6F4),
    border: Color(0xFFD5DDD8),
    borderSoft: Color(0xFFE4EAE6),
    textPrimary: Color(0xFF111713),
    textSecondary: Color(0xFF5B6861),
    textMuted: Color(0xFF8B9891),
    mint: Color(0xFF087A65),
    mintSoft: Color(0xFFE2F1EB),
    amber: Color(0xFFB86E0B),
    danger: Color(0xFFCE4B3F),
    mediaTextPrimary: Color(0xFFF7FAFC),
    mediaTextSecondary: Color(0xFFC0CAD3),
    mediaTextMuted: Color(0xFF8A98A5),
    mediaBorder: Color(0x33FFFFFF),
    stageBackground: Color(0xFFE5EBE7),
    stageGrid: Color(0xFFE5EBE7),
    controlBackground: Color(0xFFF9FBF9),
    controlTextPrimary: Color(0xFF111713),
    controlTextSecondary: Color(0xFF5B6861),
    controlBorder: Color(0xFFD5DDD8),
    overlayBackground: Color(0xFFF3F6F4),
  );

  static LumaColors of(BuildContext context) {
    return Theme.of(context).extension<LumaColors>() ?? dark;
  }

  @override
  LumaColors copyWith({
    Color? ink,
    Color? background,
    Color? panel,
    Color? panelRaised,
    Color? panelSoft,
    Color? border,
    Color? borderSoft,
    Color? textPrimary,
    Color? textSecondary,
    Color? textMuted,
    Color? mint,
    Color? mintSoft,
    Color? amber,
    Color? danger,
    Color? mediaTextPrimary,
    Color? mediaTextSecondary,
    Color? mediaTextMuted,
    Color? mediaBorder,
    Color? stageBackground,
    Color? stageGrid,
    Color? controlBackground,
    Color? controlTextPrimary,
    Color? controlTextSecondary,
    Color? controlBorder,
    Color? overlayBackground,
  }) {
    return LumaColors(
      ink: ink ?? this.ink,
      background: background ?? this.background,
      panel: panel ?? this.panel,
      panelRaised: panelRaised ?? this.panelRaised,
      panelSoft: panelSoft ?? this.panelSoft,
      border: border ?? this.border,
      borderSoft: borderSoft ?? this.borderSoft,
      textPrimary: textPrimary ?? this.textPrimary,
      textSecondary: textSecondary ?? this.textSecondary,
      textMuted: textMuted ?? this.textMuted,
      mint: mint ?? this.mint,
      mintSoft: mintSoft ?? this.mintSoft,
      amber: amber ?? this.amber,
      danger: danger ?? this.danger,
      mediaTextPrimary: mediaTextPrimary ?? this.mediaTextPrimary,
      mediaTextSecondary: mediaTextSecondary ?? this.mediaTextSecondary,
      mediaTextMuted: mediaTextMuted ?? this.mediaTextMuted,
      mediaBorder: mediaBorder ?? this.mediaBorder,
      stageBackground: stageBackground ?? this.stageBackground,
      stageGrid: stageGrid ?? this.stageGrid,
      controlBackground: controlBackground ?? this.controlBackground,
      controlTextPrimary: controlTextPrimary ?? this.controlTextPrimary,
      controlTextSecondary: controlTextSecondary ?? this.controlTextSecondary,
      controlBorder: controlBorder ?? this.controlBorder,
      overlayBackground: overlayBackground ?? this.overlayBackground,
    );
  }

  @override
  LumaColors lerp(covariant LumaColors? other, double t) {
    if (other == null) {
      return this;
    }
    return LumaColors(
      ink: Color.lerp(ink, other.ink, t)!,
      background: Color.lerp(background, other.background, t)!,
      panel: Color.lerp(panel, other.panel, t)!,
      panelRaised: Color.lerp(panelRaised, other.panelRaised, t)!,
      panelSoft: Color.lerp(panelSoft, other.panelSoft, t)!,
      border: Color.lerp(border, other.border, t)!,
      borderSoft: Color.lerp(borderSoft, other.borderSoft, t)!,
      textPrimary: Color.lerp(textPrimary, other.textPrimary, t)!,
      textSecondary: Color.lerp(textSecondary, other.textSecondary, t)!,
      textMuted: Color.lerp(textMuted, other.textMuted, t)!,
      mint: Color.lerp(mint, other.mint, t)!,
      mintSoft: Color.lerp(mintSoft, other.mintSoft, t)!,
      amber: Color.lerp(amber, other.amber, t)!,
      danger: Color.lerp(danger, other.danger, t)!,
      mediaTextPrimary: Color.lerp(
        mediaTextPrimary,
        other.mediaTextPrimary,
        t,
      )!,
      mediaTextSecondary: Color.lerp(
        mediaTextSecondary,
        other.mediaTextSecondary,
        t,
      )!,
      mediaTextMuted: Color.lerp(mediaTextMuted, other.mediaTextMuted, t)!,
      mediaBorder: Color.lerp(mediaBorder, other.mediaBorder, t)!,
      stageBackground: Color.lerp(stageBackground, other.stageBackground, t)!,
      stageGrid: Color.lerp(stageGrid, other.stageGrid, t)!,
      controlBackground: Color.lerp(
        controlBackground,
        other.controlBackground,
        t,
      )!,
      controlTextPrimary: Color.lerp(
        controlTextPrimary,
        other.controlTextPrimary,
        t,
      )!,
      controlTextSecondary: Color.lerp(
        controlTextSecondary,
        other.controlTextSecondary,
        t,
      )!,
      controlBorder: Color.lerp(controlBorder, other.controlBorder, t)!,
      overlayBackground: Color.lerp(
        overlayBackground,
        other.overlayBackground,
        t,
      )!,
    );
  }
}

extension LumaThemeContext on BuildContext {
  LumaColors get luma => LumaColors.of(this);
}

abstract final class LumaTheme {
  static ThemeData get dark => _build(LumaColors.dark, Brightness.dark);

  static ThemeData get light => _build(LumaColors.light, Brightness.light);

  static ThemeData _build(LumaColors colors, Brightness brightness) {
    final colorScheme =
        ColorScheme.fromSeed(
          seedColor: colors.mint,
          brightness: brightness,
        ).copyWith(
          primary: colors.mint,
          onPrimary: colors.ink,
          secondary: colors.amber,
          onSecondary: colors.ink,
          surface: colors.panel,
          onSurface: colors.textPrimary,
          error: colors.danger,
          onError: colors.mediaTextPrimary,
          outline: colors.border,
        );

    final base = ThemeData(
      useMaterial3: true,
      brightness: brightness,
      colorScheme: colorScheme,
      scaffoldBackgroundColor: colors.background,
      fontFamily: 'Manrope',
      fontFamilyFallback: const [
        'Microsoft YaHei UI',
        'Microsoft YaHei',
        'Segoe UI',
      ],
      extensions: <ThemeExtension<dynamic>>[colors],
    );

    return base.copyWith(
      textTheme: base.textTheme
          .apply(
            bodyColor: colors.textPrimary,
            displayColor: colors.textPrimary,
          )
          .copyWith(
            headlineSmall: TextStyle(
              fontSize: 22,
              fontWeight: FontWeight.w700,
              letterSpacing: 0,
              color: colors.textPrimary,
            ),
            titleMedium: TextStyle(
              fontSize: 15,
              fontWeight: FontWeight.w600,
              letterSpacing: 0,
              color: colors.textPrimary,
            ),
            bodyMedium: TextStyle(
              fontSize: 13,
              height: 1.45,
              letterSpacing: 0,
              color: colors.textPrimary,
            ),
            bodySmall: TextStyle(
              fontSize: 12,
              height: 1.45,
              letterSpacing: 0,
              color: colors.textSecondary,
            ),
            labelLarge: const TextStyle(
              fontSize: 13,
              fontWeight: FontWeight.w600,
              letterSpacing: 0,
            ),
          ),
      dividerTheme: DividerThemeData(
        color: colors.borderSoft,
        thickness: 1,
        space: 1,
      ),
      sliderTheme: SliderThemeData(
        trackHeight: 3,
        activeTrackColor: colors.mint,
        inactiveTrackColor: colors.border,
        thumbColor: colors.textPrimary,
        overlayColor: colors.mint.withValues(alpha: 0.15),
        thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 5),
        overlayShape: const RoundSliderOverlayShape(overlayRadius: 14),
      ),
      tooltipTheme: TooltipThemeData(
        decoration: BoxDecoration(
          color: colors.panelRaised,
          borderRadius: const BorderRadius.all(Radius.circular(8)),
          border: Border.fromBorderSide(BorderSide(color: colors.border)),
        ),
        textStyle: TextStyle(
          color: colors.textPrimary,
          fontSize: 12,
          letterSpacing: 0,
        ),
        waitDuration: const Duration(milliseconds: 450),
      ),
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: colors.panelSoft,
        hintStyle: TextStyle(color: colors.textMuted),
        labelStyle: TextStyle(color: colors.textSecondary),
        contentPadding: const EdgeInsets.symmetric(
          horizontal: 14,
          vertical: 15,
        ),
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(8),
          borderSide: BorderSide(color: colors.border),
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(8),
          borderSide: BorderSide(color: colors.border),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(8),
          borderSide: BorderSide(color: colors.mint, width: 1.4),
        ),
        errorBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(8),
          borderSide: BorderSide(color: colors.danger),
        ),
        focusedErrorBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(8),
          borderSide: BorderSide(color: colors.danger, width: 1.4),
        ),
      ),
      switchTheme: SwitchThemeData(
        thumbColor: WidgetStateProperty.resolveWith((states) {
          return states.contains(WidgetState.selected)
              ? colors.ink
              : colors.textSecondary;
        }),
        trackColor: WidgetStateProperty.resolveWith((states) {
          return states.contains(WidgetState.selected)
              ? colors.mint
              : colors.panelRaised;
        }),
        trackOutlineColor: WidgetStatePropertyAll(colors.border),
      ),
      scrollbarTheme: ScrollbarThemeData(
        thumbColor: WidgetStatePropertyAll(colors.textMuted),
        radius: const Radius.circular(2),
        thickness: const WidgetStatePropertyAll(4),
      ),
      dialogTheme: DialogThemeData(
        backgroundColor: Color.alphaBlend(
          colors.panel,
          colors.background.withValues(alpha: 1),
        ),
        surfaceTintColor: Colors.transparent,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(12),
          side: BorderSide(color: colors.borderSoft),
        ),
      ),
      filledButtonTheme: FilledButtonThemeData(
        style: ButtonStyle(
          textStyle: const WidgetStatePropertyAll(
            TextStyle(fontSize: 12, fontWeight: FontWeight.w700),
          ),
          shape: WidgetStatePropertyAll(
            RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
          ),
          padding: const WidgetStatePropertyAll(
            EdgeInsets.symmetric(horizontal: 15, vertical: 11),
          ),
        ),
      ),
      outlinedButtonTheme: OutlinedButtonThemeData(
        style: ButtonStyle(
          textStyle: const WidgetStatePropertyAll(
            TextStyle(fontSize: 12, fontWeight: FontWeight.w600),
          ),
          shape: WidgetStatePropertyAll(
            RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
          ),
          side: WidgetStatePropertyAll(BorderSide(color: colors.border)),
          padding: const WidgetStatePropertyAll(
            EdgeInsets.symmetric(horizontal: 15, vertical: 11),
          ),
        ),
      ),
      iconButtonTheme: IconButtonThemeData(
        style: ButtonStyle(
          overlayColor: WidgetStatePropertyAll(
            colors.mint.withValues(alpha: 0.12),
          ),
          shape: WidgetStatePropertyAll(
            RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
          ),
        ),
      ),
      popupMenuTheme: PopupMenuThemeData(
        color: Color.alphaBlend(
          colors.panelRaised,
          colors.background.withValues(alpha: 1),
        ),
        surfaceTintColor: Colors.transparent,
        elevation: 12,
        textStyle: TextStyle(color: colors.textPrimary, fontSize: 12),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(8),
          side: BorderSide(color: colors.border),
        ),
      ),
      chipTheme: base.chipTheme.copyWith(
        backgroundColor: colors.panelSoft,
        selectedColor: colors.mintSoft,
        side: BorderSide(color: colors.border),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
        labelStyle: TextStyle(color: colors.textPrimary, fontSize: 11),
        secondaryLabelStyle: TextStyle(
          color: colors.textPrimary,
          fontSize: 11,
          fontWeight: FontWeight.w600,
        ),
      ),
      progressIndicatorTheme: ProgressIndicatorThemeData(
        color: colors.mint,
        linearTrackColor: colors.borderSoft,
        circularTrackColor: colors.borderSoft,
      ),
      snackBarTheme: SnackBarThemeData(
        backgroundColor: colors.panelRaised,
        contentTextStyle: TextStyle(color: colors.textPrimary, fontSize: 12),
        behavior: SnackBarBehavior.floating,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(8),
          side: BorderSide(color: colors.border),
        ),
      ),
    );
  }
}
