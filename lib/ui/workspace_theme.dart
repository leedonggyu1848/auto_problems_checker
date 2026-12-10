import 'package:material_ui/material_ui.dart';

const ink = Color(0xff22242a),
    mutedInk = Color(0xff61646c),
    green = Color(0xff294f3b),
    background = Color(0xfffcfbf8),
    selectedFill = Color(0xffeaf0ed),
    correctionInk = Color(0xff284d91),
    correctColor = green,
    failureColor = Color(0xffa03832),
    reviewColor = Color(0xff89581b),
    neutralBorder = Color(0xffdfded9);

abstract final class WorkspaceMotion {
  static const reveal = Cubic(.16, 1, .30, 1);
  static const settle = Cubic(.20, 0, 0, 1);
  static const exit = Cubic(.40, 0, 1, 1);
  static const feedback = Cubic(.20, 0, .20, 1);

  static Duration time(BuildContext context, int milliseconds) =>
      MediaQuery.disableAnimationsOf(context)
      ? Duration.zero
      : Duration(milliseconds: milliseconds);

  static AnimationStyle menu(BuildContext context) => AnimationStyle(
    curve: reveal,
    duration: time(context, 140),
    reverseCurve: exit,
    reverseDuration: time(context, 90),
  );

  static AnimationStyle dialog(BuildContext context) => AnimationStyle(
    curve: reveal,
    duration: time(context, 140),
    reverseCurve: exit,
    reverseDuration: time(context, 100),
  );
}

ThemeData workspaceTheme() {
  final scheme = ColorScheme.fromSeed(seedColor: green, surface: Colors.white)
      .copyWith(
        primary: green,
        secondaryContainer: selectedFill,
        onSecondaryContainer: ink,
        onSurface: ink,
        onSurfaceVariant: mutedInk,
        outline: mutedInk,
        outlineVariant: neutralBorder,
        error: failureColor,
      );
  final base = ThemeData(useMaterial3: true, colorScheme: scheme);
  final radius = BorderRadius.circular(10);
  final button = ButtonStyle(
    minimumSize: const WidgetStatePropertyAll(Size(48, 48)),
    padding: const WidgetStatePropertyAll(
      EdgeInsets.symmetric(horizontal: 16, vertical: 10),
    ),
    shape: WidgetStatePropertyAll(RoundedRectangleBorder(borderRadius: radius)),
    elevation: const WidgetStatePropertyAll(0),
    overlayColor: const WidgetStatePropertyAll(Colors.transparent),
    backgroundBuilder: (context, states, child) {
      final pressed = states.contains(WidgetState.pressed);
      final hover = states.contains(WidgetState.hovered);
      return AnimatedContainer(
        duration: WorkspaceMotion.time(context, pressed ? 60 : 100),
        curve: WorkspaceMotion.feedback,
        color: Colors.black.withValues(
          alpha: pressed
              ? .14
              : hover
              ? .06
              : 0,
        ),
        child: child,
      );
    },
    animationDuration: const Duration(milliseconds: 100),
    textStyle: const WidgetStatePropertyAll(
      TextStyle(fontSize: 15, height: 22 / 15, fontWeight: FontWeight.w600),
    ),
    side: WidgetStateProperty.resolveWith(
      (s) => s.contains(WidgetState.focused)
          ? const BorderSide(color: Color(0xff769783), width: 2)
          : null,
    ),
  );
  OutlineInputBorder border(Color color, [double width = 1]) =>
      OutlineInputBorder(
        borderRadius: radius,
        borderSide: BorderSide(color: color, width: width),
      );
  return base.copyWith(
    scaffoldBackgroundColor: background,
    textTheme: base.textTheme.copyWith(
      headlineSmall: const TextStyle(
        fontSize: 22,
        height: 30 / 22,
        fontWeight: FontWeight.w700,
        color: ink,
      ),
      titleLarge: const TextStyle(
        fontSize: 18,
        height: 25 / 18,
        fontWeight: FontWeight.w700,
        color: ink,
      ),
      titleMedium: const TextStyle(
        fontSize: 15,
        height: 22 / 15,
        fontWeight: FontWeight.w600,
        color: ink,
      ),
      bodyMedium: const TextStyle(fontSize: 15, height: 22 / 15, color: ink),
      bodySmall: const TextStyle(
        fontSize: 14,
        height: 20 / 14,
        color: mutedInk,
      ),
    ),
    filledButtonTheme: FilledButtonThemeData(style: button),
    outlinedButtonTheme: OutlinedButtonThemeData(style: button),
    textButtonTheme: TextButtonThemeData(
      style: ButtonStyle(
        backgroundBuilder: button.backgroundBuilder,
        overlayColor: button.overlayColor,
        side: button.side,
      ),
    ),
    iconButtonTheme: IconButtonThemeData(
      style: ButtonStyle(
        backgroundBuilder: button.backgroundBuilder,
        overlayColor: button.overlayColor,
        shape: const WidgetStatePropertyAll(CircleBorder()),
        minimumSize: const WidgetStatePropertyAll(Size(48, 48)),
        iconSize: const WidgetStatePropertyAll(22),
      ),
    ),
    inputDecorationTheme: InputDecorationThemeData(
      filled: true,
      fillColor: Colors.white,
      floatingLabelBehavior: FloatingLabelBehavior.always,
      contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 14),
      enabledBorder: border(neutralBorder),
      focusedBorder: border(green, 2),
      errorBorder: border(failureColor),
      focusedErrorBorder: border(failureColor, 2),
      border: border(neutralBorder),
    ),
    chipTheme: base.chipTheme.copyWith(
      selectedColor: selectedFill,
      backgroundColor: Colors.white,
      side: const BorderSide(color: neutralBorder),
      shape: RoundedRectangleBorder(borderRadius: radius),
    ),
    dialogTheme: DialogThemeData(
      backgroundColor: Colors.white,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
    ),
    navigationRailTheme: const NavigationRailThemeData(
      backgroundColor: Colors.white,
      indicatorColor: selectedFill,
    ),
    navigationBarTheme: const NavigationBarThemeData(
      backgroundColor: Colors.white,
      indicatorColor: selectedFill,
    ),
    tooltipTheme: const TooltipThemeData(
      waitDuration: Duration(milliseconds: 500),
    ),
  );
}
