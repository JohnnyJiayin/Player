import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../l10n/app_language.dart';
import '../models/digital_filter.dart';
import '../theme/app_theme.dart';
import '../viewmodels/device_view_model.dart';
import 'offline_guard.dart';

/// 点主页标题“滤波器”打开的面板，从屏幕底部弹出，每档一行：编号 + 名称。
///
/// 选了不自动关，方便来回切换对比；点面板外面或往下拖关闭。
///
/// 指令失败、离线的 SnackBar 不能被面板盖住：面板自己带一个透明 [Scaffold]，
/// 面板放在它的 bottomNavigationBar 位置。ScaffoldMessenger 会把 SnackBar
/// 同时显示在所有根 Scaffold 上，浮动的 SnackBar 就出现在面板正上方。
Future<void> showFilterPanel(BuildContext context) => showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      elevation: 0,
      builder: (_) => const FilterPanel(),
    );

class FilterPanel extends StatelessWidget {
  const FilterPanel({super.key});

  @override
  Widget build(BuildContext context) {
    final vm = context.watch<DeviceViewModel>();
    final offline = !vm.canControl;
    return Scaffold(
      backgroundColor: Colors.transparent,
      // 面板上方的空白：点了关闭，和点遮罩一样。
      body: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: () => Navigator.of(context).maybePop(),
      ),
      bottomNavigationBar: ConstrainedBox(
        constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(context).height * 0.8),
        child: DecoratedBox(
          decoration: BoxDecoration(
            color: AppColors.surface,
            borderRadius: const BorderRadius.vertical(top: Radius.circular(20)),
            border: Border(top: BorderSide(color: AppColors.cardBorder, width: 0.8)),
          ),
          child: SafeArea(
            top: false,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                const _Header(),
                Flexible(
                  child: SingleChildScrollView(
                    padding: const EdgeInsets.fromLTRB(8, 0, 8, 12),
                    child: OfflineGuard(
                      isOffline: offline,
                      child: AnimatedOpacity(
                        duration: const Duration(milliseconds: 200),
                        opacity: offline ? AppColors.offlineOpacity : 1,
                        child: FilterSelector(
                          value: vm.filter,
                          enabled: !offline,
                          onChanged: vm.setFilter,
                        ),
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _Header extends StatelessWidget {
  const _Header();

  @override
  Widget build(BuildContext context) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Center(
          child: Container(
            margin: const EdgeInsets.only(top: 10),
            width: 36,
            height: 4,
            decoration: BoxDecoration(
              color: AppColors.divider,
              borderRadius: BorderRadius.circular(2),
            ),
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 14, 20, 8),
          child: Text(
            context.tr('数字滤波器'),
            style: Theme.of(context).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w600),
          ),
        ),
      ],
    );
  }
}

/// 滤波器 6 档，从上到下 1–6，按 [DigitalFilter] 的声明顺序；每行写明这一档是哪种滤波器。
/// 当前档香槟金高亮。点当前那一档不回调。禁用（离线）时的置灰由外层统一处理。
class FilterSelector extends StatelessWidget {
  const FilterSelector({
    super.key,
    required this.value,
    required this.onChanged,
    this.enabled = true,
  });

  final DigitalFilter value;
  final ValueChanged<DigitalFilter> onChanged;
  final bool enabled;

  @override
  Widget build(BuildContext context) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (final f in DigitalFilter.values)
          _FilterRow(
            filter: f,
            selected: f == value,
            onTap: enabled && f != value ? () => onChanged(f) : null,
          ),
      ],
    );
  }
}

/// 一档：左边圆形编号（样式和 LO 按钮一致），右边芯片手册里的滤波器名称。
class _FilterRow extends StatelessWidget {
  const _FilterRow({required this.filter, required this.selected, required this.onTap});

  final DigitalFilter filter;
  final bool selected;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final number = filter.index + 1;
    final text = Theme.of(context).textTheme;
    return Semantics(
      button: true,
      selected: selected,
      label: "${context.tr('滤波器')} $number, ${filter.label}",
      excludeSemantics: true,
      child: Material(
        type: MaterialType.transparency,
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(14),
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 180),
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(14),
              color: selected ? AppColors.gold.withValues(alpha: 0.08) : Colors.transparent,
            ),
            child: Row(
              children: [
                AnimatedContainer(
                  duration: const Duration(milliseconds: 180),
                  width: 36,
                  height: 36,
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: selected ? AppColors.gold.withValues(alpha: 0.16) : Colors.transparent,
                    border: Border.all(
                      color: selected ? AppColors.gold : AppColors.divider,
                      width: selected ? 1.6 : 1,
                    ),
                  ),
                  child: Text(
                    '$number',
                    style: text.titleMedium?.copyWith(
                      color: selected ? AppColors.gold : AppColors.textSecondary,
                      fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
                    ),
                  ),
                ),
                const SizedBox(width: 14),
                Expanded(
                  child: Text(
                    filter.label,
                    style: text.bodyLarge?.copyWith(
                      color: selected ? AppColors.gold : AppColors.textPrimary,
                      fontWeight: selected ? FontWeight.w600 : FontWeight.w400,
                    ),
                  ),
                ),
                if (selected) const Icon(Icons.check_rounded, color: AppColors.gold, size: 20),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
