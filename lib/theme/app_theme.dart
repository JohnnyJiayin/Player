import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

/// 黑金配色。全 App 只从这里取颜色，页面和控件里不写死色值。
abstract final class AppColors {
  /// 页面背景
  static const Color background = Color(0xFF0D0D0D);

  /// 卡片、输入框、弹层背景
  static const Color surface = Color(0xFF1A1A1A);

  /// 分割线、边框
  static const Color divider = Color(0xFF2A2A2A);

  /// 主香槟金：点缀色（当前档位、开关开启、滑块填充、图标按钮）
  static const Color gold = Color(0xFFC8A96A);

  /// 亮香槟金：渐变高光、按下状态
  static const Color goldLight = Color(0xFFE6D3A3);

  /// 暗香槟金：渐变阴影、旋钮滚花
  static const Color goldDark = Color(0xFF8A7344);

  /// 主文字
  static const Color textPrimary = Color(0xFFFFFFFF);

  /// 次要文字
  static const Color textSecondary = Color(0xFF9E9E9E);

  /// 禁用状态（离线时的控件）
  static const Color disabled = Color(0xFF4A4A4A);

  /// 在线绿点
  static const Color online = Color(0xFF4CAF50);

  /// 错误红色
  static const Color error = Color(0xFFE53935);

  /// 金色底上的文字/图标（黑色）
  static const Color onGold = background;

  /// 投影
  static const Color shadow = Color(0xFF000000);

  /// 音量刻度窗背景
  static const Color dialWindow = Color(0xFF111111);

  /// 刻度窗短刻度 / 中刻度
  static const Color tickMinor = Color(0xFF4A4A4A);

  /// 刻度窗长刻度（每 10）
  static const Color tickMajor = Color(0xFF8A8A8A);

  /// 刻度窗底部基线
  static const Color dialBaseline = Color(0xFF3A3A3A);

  /// 离线时整块控件的不透明度
  static const double offlineOpacity = 0.4;

  /// 静音时刻度窗的不透明度
  static const double mutedDialOpacity = 0.35;

  /// 金属高光（拉丝纹理的亮纹、扫光），使用时配合 4%–15% 透明度
  static const Color metalHighlight = Color(0xFFFFFFFF);

  /// 金属暗纹（拉丝纹理的深棕色纹路），使用时配合 4%–8% 透明度
  static const Color metalGroove = Color(0xFF3B2F1C);

  /// 卡片描边：20% 透明度的金色
  static final Color cardBorder = gold.withValues(alpha: 0.2);
}

abstract final class AppTheme {
  static const SystemUiOverlayStyle overlayStyle = SystemUiOverlayStyle(
    statusBarColor: Colors.transparent,
    statusBarIconBrightness: Brightness.light,
    statusBarBrightness: Brightness.dark,
    systemNavigationBarColor: AppColors.background,
    systemNavigationBarIconBrightness: Brightness.light,
  );

  /// 固定深色主题（Material 3），不跟随系统浅色模式。
  static final ThemeData dark = _buildDark();

  static ThemeData _buildDark() {
    const scheme = ColorScheme(
      brightness: Brightness.dark,
      primary: AppColors.gold,
      onPrimary: AppColors.onGold,
      primaryContainer: AppColors.goldDark,
      onPrimaryContainer: AppColors.goldLight,
      secondary: AppColors.goldLight,
      onSecondary: AppColors.onGold,
      tertiary: AppColors.goldDark,
      onTertiary: AppColors.textPrimary,
      error: AppColors.error,
      onError: AppColors.textPrimary,
      surface: AppColors.background,
      onSurface: AppColors.textPrimary,
      onSurfaceVariant: AppColors.textSecondary,
      surfaceContainerLowest: AppColors.background,
      surfaceContainerLow: AppColors.surface,
      surfaceContainer: AppColors.surface,
      surfaceContainerHigh: AppColors.surface,
      surfaceContainerHighest: AppColors.divider,
      outline: AppColors.disabled,
      outlineVariant: AppColors.divider,
      shadow: AppColors.shadow,
      scrim: AppColors.shadow,
      surfaceTint: Colors.transparent,
      inverseSurface: AppColors.textPrimary,
      onInverseSurface: AppColors.background,
      inversePrimary: AppColors.goldDark,
    );

    final base = ThemeData(
      useMaterial3: true,
      brightness: Brightness.dark,
      colorScheme: scheme,
      scaffoldBackgroundColor: AppColors.background,
      canvasColor: AppColors.background,
      dividerColor: AppColors.divider,
      disabledColor: AppColors.disabled,
      splashColor: AppColors.gold.withValues(alpha: 0.10),
      highlightColor: AppColors.goldLight.withValues(alpha: 0.06),
      appBarTheme: const AppBarThemeData(
        backgroundColor: AppColors.background,
        foregroundColor: AppColors.textPrimary,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        scrolledUnderElevation: 0,
        centerTitle: true,
        iconTheme: IconThemeData(color: AppColors.gold),
        actionsIconTheme: IconThemeData(color: AppColors.gold),
        systemOverlayStyle: overlayStyle,
        titleTextStyle: TextStyle(
          color: AppColors.textPrimary,
          fontSize: 17,
          fontWeight: FontWeight.w600,
          letterSpacing: 0.5,
        ),
      ),
      cardTheme: CardThemeData(
        color: AppColors.surface,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        margin: EdgeInsets.zero,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(18),
          side: BorderSide(color: AppColors.cardBorder, width: 0.8),
        ),
      ),
      dividerTheme: const DividerThemeData(
        color: AppColors.divider,
        thickness: 0.6,
        space: 1,
      ),
      iconTheme: const IconThemeData(color: AppColors.gold),
      // 开启：香槟金轨道 + 黑色圆点；关闭：#2A2A2A 轨道 + 灰色圆点。
      // 禁用（离线）时颜色不变，由外层统一降低不透明度。
      switchTheme: SwitchThemeData(
        thumbColor: WidgetStateProperty.resolveWith((states) {
          if (states.contains(WidgetState.selected)) return AppColors.onGold;
          return AppColors.textSecondary;
        }),
        trackColor: WidgetStateProperty.resolveWith((states) {
          if (states.contains(WidgetState.selected)) return AppColors.gold;
          return AppColors.divider;
        }),
        trackOutlineColor: WidgetStateProperty.resolveWith((states) {
          if (states.contains(WidgetState.selected)) return Colors.transparent;
          return AppColors.divider;
        }),
        trackOutlineWidth: const WidgetStatePropertyAll(1),
        overlayColor: WidgetStateProperty.resolveWith((states) {
          if (states.contains(WidgetState.pressed)) {
            return AppColors.goldLight.withValues(alpha: 0.14);
          }
          return null;
        }),
      ),
      sliderTheme: SliderThemeData(
        trackHeight: 4,
        activeTrackColor: AppColors.gold,
        inactiveTrackColor: AppColors.divider,
        thumbColor: AppColors.goldLight,
        overlayColor: AppColors.gold.withValues(alpha: 0.14),
        disabledActiveTrackColor: AppColors.disabled,
        disabledInactiveTrackColor: AppColors.divider,
        disabledThumbColor: AppColors.disabled,
        thumbShape: const RoundSliderThumbShape(
          enabledThumbRadius: 9,
          disabledThumbRadius: 8,
          elevation: 2,
          pressedElevation: 4,
        ),
        overlayShape: const RoundSliderOverlayShape(overlayRadius: 20),
        trackShape: const RoundedRectSliderTrackShape(),
        tickMarkShape: SliderTickMarkShape.noTickMark,
        showValueIndicator: ShowValueIndicator.never,
      ),
      inputDecorationTheme: InputDecorationThemeData(
        filled: true,
        fillColor: AppColors.surface,
        hintStyle: const TextStyle(color: AppColors.textSecondary),
        contentPadding:
            const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(22),
          borderSide: const BorderSide(color: AppColors.divider),
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(22),
          borderSide: const BorderSide(color: AppColors.divider),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(22),
          borderSide: BorderSide(
            color: AppColors.gold.withValues(alpha: 0.6),
          ),
        ),
      ),
      textSelectionTheme: TextSelectionThemeData(
        cursorColor: AppColors.gold,
        selectionColor: AppColors.gold.withValues(alpha: 0.3),
        selectionHandleColor: AppColors.gold,
      ),
      bottomSheetTheme: const BottomSheetThemeData(
        backgroundColor: AppColors.surface,
        modalBackgroundColor: AppColors.surface,
        surfaceTintColor: Colors.transparent,
        showDragHandle: true,
        dragHandleColor: AppColors.disabled,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(top: Radius.circular(22)),
        ),
      ),
      listTileTheme: ListTileThemeData(
        iconColor: AppColors.gold,
        textColor: AppColors.textPrimary,
        selectedColor: AppColors.textPrimary,
        selectedTileColor: AppColors.gold.withValues(alpha: 0.06),
      ),
      snackBarTheme: const SnackBarThemeData(
        backgroundColor: AppColors.surface,
        contentTextStyle: TextStyle(color: AppColors.textPrimary, fontSize: 14),
        behavior: SnackBarBehavior.floating,
        elevation: 0,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.all(Radius.circular(12)),
          side: BorderSide(color: AppColors.divider),
        ),
      ),
      badgeTheme: const BadgeThemeData(
        backgroundColor: AppColors.error,
        smallSize: 8,
      ),
      progressIndicatorTheme: const ProgressIndicatorThemeData(
        color: AppColors.gold,
      ),
      tooltipTheme: const TooltipThemeData(
        decoration: BoxDecoration(
          color: AppColors.divider,
          borderRadius: BorderRadius.all(Radius.circular(8)),
        ),
        textStyle: TextStyle(color: AppColors.textPrimary, fontSize: 12),
      ),
    );

    return base.copyWith(
      textTheme: base.textTheme.apply(
        bodyColor: AppColors.textPrimary,
        displayColor: AppColors.textPrimary,
      ),
    );
  }
}
