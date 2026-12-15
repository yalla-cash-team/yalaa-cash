import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:yalla_cash_admin/src/ui/admin_theme.dart';

/// Semantic tone of a badge, stat or message. Status colours are reserved
/// for state and always ship with a text label (never colour alone).
enum AdminTone { info, success, warning, danger, neutral }

extension AdminToneColors on AdminTone {
  Color fg(AdminPalette p) => switch (this) {
        AdminTone.info => p.info,
        AdminTone.success => p.success,
        AdminTone.warning => p.warning,
        AdminTone.danger => p.danger,
        AdminTone.neutral => p.textSecondary,
      };

  Color bg(AdminPalette p) => switch (this) {
        AdminTone.info => p.infoSoft,
        AdminTone.success => p.successSoft,
        AdminTone.warning => p.warningSoft,
        AdminTone.danger => p.dangerSoft,
        AdminTone.neutral => p.neutralSoft,
      };
}

// ---------------------------------------------------------------------------
// Navigation helpers. Pages also run outside the router (widget tests mount
// them in a plain MaterialApp), so every helper has a Navigator fallback.
// ---------------------------------------------------------------------------

/// Opens [location] as a sub-page (browser history keeps the parent), or
/// pushes [fallback] when the page is not hosted by the admin router.
Future<void> openAdminLocation(BuildContext context, String location,
    {WidgetBuilder? fallback}) async {
  final router = GoRouter.maybeOf(context);
  if (router != null) {
    await router.push(location);
    return;
  }
  if (fallback != null) {
    await Navigator.of(context)
        .push(MaterialPageRoute<void>(builder: fallback));
  }
}

/// Goes back one step: pops when there is history inside the app, otherwise
/// opens the [parent] page (deep links and reloads have no history).
void adminGoBack(BuildContext context, String parent) {
  final router = GoRouter.maybeOf(context);
  if (router != null) {
    if (router.canPop()) {
      router.pop();
    } else {
      router.go(parent);
    }
    return;
  }
  Navigator.maybePop(context);
}

// ---------------------------------------------------------------------------
// Page scaffolding
// ---------------------------------------------------------------------------

/// Scrollable page body with responsive padding and a readable max width.
class AdminPage extends StatelessWidget {
  const AdminPage(
      {required this.children,
      this.maxWidth = 1440,
      this.spacing = 0,
      super.key});

  final List<Widget> children;
  final double maxWidth;

  /// Vertical gap between [children].
  final double spacing;

  @override
  Widget build(BuildContext context) {
    final width = MediaQuery.sizeOf(context).width;
    final pad = width < AdminBreakpoints.compact
        ? AdminSpace.lg
        : width < AdminBreakpoints.expanded
            ? AdminSpace.xl
            : AdminSpace.xxl;
    return AdminThemed(
      child: ListView(
        padding: EdgeInsets.fromLTRB(pad, pad, pad, pad + AdminSpace.xl),
        children: [
          Center(
            child: ConstrainedBox(
              constraints: BoxConstraints(maxWidth: maxWidth),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                spacing: spacing,
                children: children,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// Page title row: optional back button, title, subtitle and actions.
class PageHeader extends StatelessWidget {
  const PageHeader({
    required this.title,
    this.subtitle,
    this.actions = const [],
    this.backTo,
    this.backLabel,
    this.leading,
    super.key,
  });

  final String title;
  final String? subtitle;
  final List<Widget> actions;

  /// Parent location; when set, a back button is shown.
  final String? backTo;
  final String? backLabel;
  final Widget? leading;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final heading = Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (leading != null) ...[
          leading!,
          const SizedBox(width: AdminSpace.md)
        ],
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(title, style: context.text.headlineSmall),
              if (subtitle != null) ...[
                const SizedBox(height: 4),
                Text(subtitle!,
                    style: context.text.bodyMedium
                        ?.copyWith(color: p.textSecondary)),
              ],
            ],
          ),
        ),
      ],
    );
    return Padding(
      padding: const EdgeInsets.only(bottom: AdminSpace.xl),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (backTo != null)
            Padding(
              padding: const EdgeInsets.only(bottom: AdminSpace.md),
              child: AdminBackButton(parent: backTo!, label: backLabel),
            ),
          LayoutBuilder(builder: (context, constraints) {
            if (actions.isEmpty) return heading;
            if (constraints.maxWidth < 720) {
              return Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  heading,
                  const SizedBox(height: AdminSpace.lg),
                  Wrap(
                      spacing: AdminSpace.sm,
                      runSpacing: AdminSpace.sm,
                      children: actions),
                ],
              );
            }
            return Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(child: heading),
                const SizedBox(width: AdminSpace.lg),
                Wrap(
                    spacing: AdminSpace.sm,
                    runSpacing: AdminSpace.sm,
                    children: actions),
              ],
            );
          }),
        ],
      ),
    );
  }
}

/// "رجوع" button: pops, or opens [parent] when there is no history.
class AdminBackButton extends StatelessWidget {
  const AdminBackButton({required this.parent, this.label, super.key});

  final String parent;
  final String? label;

  @override
  Widget build(BuildContext context) => TextButton.icon(
        key: const Key('admin-back'),
        style: TextButton.styleFrom(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
          minimumSize: const Size(0, 34),
          foregroundColor: context.palette.textSecondary,
        ),
        onPressed: () => adminGoBack(context, parent),
        // In RTL, "back" points right.
        // Mirrored by the framework: points right in RTL.
        icon: const Icon(Icons.arrow_back_rounded, size: 18),
        label: Text(label == null ? 'رجوع' : 'رجوع إلى $label'),
      );
}

/// Bordered surface with an optional header row.
class SectionCard extends StatelessWidget {
  const SectionCard({
    required this.child,
    this.title,
    this.subtitle,
    this.trailing,
    this.padding = const EdgeInsets.all(AdminSpace.xl),
    this.headerPadding,
    super.key,
  });

  final Widget child;
  final String? title;
  final String? subtitle;
  final Widget? trailing;
  final EdgeInsetsGeometry padding;
  final EdgeInsetsGeometry? headerPadding;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final hasHeader = title != null || trailing != null;
    return Card(
      clipBehavior: Clip.antiAlias,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (hasHeader)
            Padding(
              padding: headerPadding ??
                  const EdgeInsets.fromLTRB(AdminSpace.xl, AdminSpace.lg + 2,
                      AdminSpace.xl, AdminSpace.lg),
              child: Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        if (title != null)
                          Text(title!, style: context.text.titleMedium),
                        if (subtitle != null) ...[
                          const SizedBox(height: 2),
                          Text(subtitle!, style: context.text.bodySmall),
                        ],
                      ],
                    ),
                  ),
                  if (trailing != null) trailing!,
                ],
              ),
            ),
          if (hasHeader) Divider(height: 1, color: p.border),
          Padding(padding: padding, child: child),
        ],
      ),
    );
  }
}

/// A key figure. [value] is always a real number from the API; callers pass
/// [unavailable] instead of inventing one.
class StatCard extends StatelessWidget {
  const StatCard({
    required this.label,
    required this.value,
    required this.icon,
    this.tone = AdminTone.info,
    this.caption,
    this.onTap,
    this.unavailable = false,
    super.key,
  });

  final String label;
  final String value;
  final IconData icon;
  final AdminTone tone;
  final String? caption;
  final VoidCallback? onTap;
  final bool unavailable;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
      builder: (context, constraints) =>
          _card(context, constraints.maxWidth < 240));

  Widget _card(BuildContext context, bool dense) {
    final p = context.palette;
    return Card(
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding:
              EdgeInsets.all(dense ? AdminSpace.md + 2 : AdminSpace.lg + 4),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Row(
                children: [
                  Container(
                    width: dense ? 30 : 36,
                    height: dense ? 30 : 36,
                    decoration: BoxDecoration(
                      color: tone.bg(p),
                      borderRadius: BorderRadius.circular(AdminRadius.md),
                    ),
                    child: Icon(icon, size: dense ? 17 : 20, color: tone.fg(p)),
                  ),
                  SizedBox(width: dense ? AdminSpace.sm : AdminSpace.md),
                  Expanded(
                    child: Text(label,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: context.text.labelMedium),
                  ),
                  if (onTap != null)
                    Icon(Icons.chevron_left_rounded,
                        size: 20, color: p.textMuted),
                ],
              ),
              SizedBox(height: dense ? AdminSpace.md : AdminSpace.lg),
              // A figure is never cut off: long amounts shrink to fit the
              // card instead of ending in an ellipsis.
              FittedBox(
                fit: BoxFit.scaleDown,
                alignment: AlignmentDirectional.centerStart,
                child: Text(
                  unavailable ? 'غير متاح' : value,
                  maxLines: 1,
                  style: unavailable
                      ? context.text.titleMedium?.copyWith(color: p.textMuted)
                      : (dense
                              ? context.text.titleLarge
                              : context.text.headlineMedium)
                          ?.copyWith(
                              fontWeight: FontWeight.w800,
                              fontFeatures: const [
                                FontFeature.tabularFigures()
                              ]),
                ),
              ),
              if (caption != null) ...[
                const SizedBox(height: 4),
                Text(caption!,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style:
                        context.text.bodySmall?.copyWith(color: p.textMuted)),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

/// Responsive grid of [StatCard]s (1, 2 or 4 columns by available width).
class StatGrid extends StatelessWidget {
  const StatGrid({required this.children, this.maxColumns = 4, super.key});

  final List<Widget> children;
  final int maxColumns;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
        builder: (context, constraints) {
          final w = constraints.maxWidth;
          var columns = w >= 1000 ? 4 : (w >= 300 ? 2 : 1);
          if (columns > maxColumns) columns = maxColumns;
          const gap = AdminSpace.lg;
          final itemWidth = (w - gap * (columns - 1)) / columns;
          return Wrap(
            spacing: gap,
            runSpacing: gap,
            children: [
              for (final child in children)
                SizedBox(width: itemWidth, child: child),
            ],
          );
        },
      );
}

/// Small pill with a text label (and optional icon) in a status tone.
class StatusBadge extends StatelessWidget {
  const StatusBadge(this.label,
      {this.tone = AdminTone.neutral, this.icon, super.key});

  final String label;
  final AdminTone tone;
  final IconData? icon;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: tone.bg(p),
        borderRadius: BorderRadius.circular(AdminRadius.sm),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (icon != null) ...[
            Icon(icon, size: 13, color: tone.fg(p)),
            const SizedBox(width: 4),
          ],
          Flexible(
            child: Text(label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w700,
                    color: tone.fg(p),
                    height: 1.3)),
          ),
        ],
      ),
    );
  }
}

/// Count bubble used in the sidebar.
class CountBadge extends StatelessWidget {
  const CountBadge(this.count, {super.key});

  final int count;

  @override
  Widget build(BuildContext context) => Container(
        constraints: const BoxConstraints(minWidth: 20),
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
        decoration: BoxDecoration(
          color: const Color(0xFFE7A93E),
          borderRadius: BorderRadius.circular(10),
        ),
        child: Text(count > 99 ? '99+' : '$count',
            textAlign: TextAlign.center,
            style: const TextStyle(
                color: Color(0xFF2A1C02),
                fontSize: 11,
                fontWeight: FontWeight.w800,
                height: 1.4)),
      );
}

// ---------------------------------------------------------------------------
// States
// ---------------------------------------------------------------------------

class AdminEmptyState extends StatelessWidget {
  const AdminEmptyState({
    required this.title,
    this.message,
    this.icon = Icons.inbox_outlined,
    this.action,
    this.compact = false,
    super.key,
  });

  final String title;
  final String? message;
  final IconData icon;
  final Widget? action;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return Padding(
      padding: EdgeInsets.symmetric(
          vertical: compact ? AdminSpace.xl : 56, horizontal: AdminSpace.xl),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 48,
            height: 48,
            decoration: BoxDecoration(
              color: p.neutralSoft,
              borderRadius: BorderRadius.circular(AdminRadius.lg),
            ),
            child: Icon(icon, color: p.textMuted),
          ),
          const SizedBox(height: AdminSpace.md),
          Text(title,
              textAlign: TextAlign.center, style: context.text.titleSmall),
          if (message != null) ...[
            const SizedBox(height: 4),
            ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 420),
              child: Text(message!,
                  textAlign: TextAlign.center, style: context.text.bodySmall),
            ),
          ],
          if (action != null) ...[
            const SizedBox(height: AdminSpace.lg),
            action!,
          ],
        ],
      ),
    );
  }
}

class AdminErrorState extends StatelessWidget {
  const AdminErrorState({
    required this.message,
    this.title = 'تعذر تحميل البيانات',
    this.onRetry,
    super.key,
  });

  final String title;
  final String message;
  final VoidCallback? onRetry;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 48, horizontal: 24),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 48,
            height: 48,
            decoration: BoxDecoration(
              color: p.dangerSoft,
              borderRadius: BorderRadius.circular(AdminRadius.lg),
            ),
            child: Icon(Icons.error_outline_rounded, color: p.danger),
          ),
          const SizedBox(height: AdminSpace.md),
          Text(title, style: context.text.titleSmall),
          const SizedBox(height: 4),
          Text(message,
              textAlign: TextAlign.center, style: context.text.bodySmall),
          if (onRetry != null) ...[
            const SizedBox(height: AdminSpace.lg),
            OutlinedButton.icon(
              onPressed: onRetry,
              icon: const Icon(Icons.refresh_rounded, size: 18),
              label: const Text('إعادة المحاولة'),
            ),
          ],
        ],
      ),
    );
  }
}

/// Inline banner for page-level messages.
class AdminBanner extends StatelessWidget {
  const AdminBanner({
    required this.message,
    this.tone = AdminTone.info,
    this.icon,
    this.action,
    super.key,
  });

  final String message;
  final AdminTone tone;
  final IconData? icon;
  final Widget? action;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
      decoration: BoxDecoration(
        color: tone.bg(p),
        borderRadius: BorderRadius.circular(AdminRadius.md),
        border: Border.all(color: tone.fg(p).withValues(alpha: .25)),
      ),
      child: Row(
        children: [
          Icon(
              icon ??
                  switch (tone) {
                    AdminTone.danger => Icons.error_outline_rounded,
                    AdminTone.warning => Icons.warning_amber_rounded,
                    AdminTone.success => Icons.check_circle_outline_rounded,
                    _ => Icons.info_outline_rounded,
                  },
              size: 20,
              color: tone.fg(p)),
          const SizedBox(width: AdminSpace.md),
          Expanded(
              child: Text(message,
                  style: context.text.bodyMedium?.copyWith(color: tone.fg(p)))),
          if (action != null) action!,
        ],
      ),
    );
  }
}

/// Skeleton placeholder rows shown while a section loads.
class AdminSkeleton extends StatelessWidget {
  const AdminSkeleton({this.rows = 5, this.height = 14, super.key});

  final int rows;
  final double height;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return Padding(
      key: const Key('admin-skeleton'),
      padding: const EdgeInsets.all(AdminSpace.xl),
      child: Column(
        children: [
          for (var i = 0; i < rows; i++)
            Padding(
              padding: const EdgeInsets.only(bottom: 14),
              child: Row(children: [
                Expanded(flex: 3, child: _bar(p, height)),
                const SizedBox(width: 16),
                Expanded(flex: 2, child: _bar(p, height)),
                const SizedBox(width: 16),
                Expanded(flex: 1 + i % 2, child: _bar(p, height)),
              ]),
            ),
        ],
      ),
    );
  }

  Widget _bar(AdminPalette p, double h) => Container(
        height: h,
        decoration: BoxDecoration(
          color: p.neutralSoft,
          borderRadius: BorderRadius.circular(4),
        ),
      );
}

/// Label/value pairs laid out in 1–3 columns.
class InfoGrid extends StatelessWidget {
  const InfoGrid({required this.items, super.key});

  final List<InfoItem> items;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
        builder: (context, constraints) {
          final w = constraints.maxWidth;
          final columns = w >= 900 ? 3 : (w >= 520 ? 2 : 1);
          const gap = AdminSpace.xl;
          final itemWidth = (w - gap * (columns - 1)) / columns;
          return Wrap(
            spacing: gap,
            runSpacing: AdminSpace.lg + 4,
            children: [
              for (final item in items)
                SizedBox(width: itemWidth, child: _InfoTile(item: item)),
            ],
          );
        },
      );
}

class InfoItem {
  const InfoItem(this.label, this.value,
      {this.ltr = false, this.unavailable = false, this.child, this.note});

  final String label;
  final String value;
  final bool ltr;
  final bool unavailable;
  final Widget? child;
  final String? note;
}

class _InfoTile extends StatelessWidget {
  const _InfoTile({required this.item});

  final InfoItem item;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(item.label, style: context.text.labelMedium),
        const SizedBox(height: 4),
        item.child ??
            Align(
              alignment: AlignmentDirectional.centerStart,
              child: SelectableText(
                item.unavailable ? 'غير متاح' : item.value,
                textDirection: item.ltr ? TextDirection.ltr : null,
                style: item.unavailable
                    ? context.text.bodyMedium?.copyWith(color: p.textMuted)
                    : context.text.bodyLarge
                        ?.copyWith(fontWeight: FontWeight.w700),
              ),
            ),
        if (item.note != null) ...[
          const SizedBox(height: 2),
          Text(item.note!,
              style: context.text.bodySmall?.copyWith(color: p.textMuted)),
        ],
      ],
    );
  }
}

// ---------------------------------------------------------------------------
// Dialogs and panels
// ---------------------------------------------------------------------------

/// One labelled line in a confirmation summary.
typedef ConfirmDetail = ({String label, String value});

/// Confirmation for an action with consequences. Returns true only when the
/// admin presses the confirm button.
Future<bool> confirmAdminAction(
  BuildContext context, {
  required String title,
  required String message,
  required String confirmLabel,
  List<ConfirmDetail> details = const [],
  bool danger = false,
  String? warning,
}) async {
  final confirmed = await showDialog<bool>(
    context: context,
    builder: (outerContext) =>
        AdminThemed(child: Builder(builder: (dialogContext) {
      final p = dialogContext.palette;
      return AlertDialog(
        key: const Key('admin-confirm-dialog'),
        title: Text(title),
        content: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 440),
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(message),
                if (details.isNotEmpty) ...[
                  const SizedBox(height: AdminSpace.lg),
                  Container(
                    decoration: BoxDecoration(
                      color: p.surfaceMuted,
                      borderRadius: BorderRadius.circular(AdminRadius.md),
                      border: Border.all(color: p.border),
                    ),
                    padding: const EdgeInsets.symmetric(
                        horizontal: AdminSpace.lg, vertical: AdminSpace.sm),
                    child: Column(
                      children: [
                        for (final d in details)
                          Padding(
                            padding: const EdgeInsets.symmetric(vertical: 6),
                            child: Row(
                              children: [
                                Expanded(
                                    child: Text(d.label,
                                        style: dialogContext.text.bodySmall)),
                                const SizedBox(width: AdminSpace.md),
                                Text(d.value,
                                    style: dialogContext.text.titleSmall),
                              ],
                            ),
                          ),
                      ],
                    ),
                  ),
                ],
                if (warning != null) ...[
                  const SizedBox(height: AdminSpace.md),
                  AdminBanner(message: warning, tone: AdminTone.warning),
                ],
              ],
            ),
          ),
        ),
        actions: [
          TextButton(
            key: const Key('admin-confirm-cancel'),
            onPressed: () => Navigator.pop(dialogContext, false),
            child: const Text('إلغاء'),
          ),
          FilledButton(
            key: const Key('admin-confirm-ok'),
            style: danger
                ? FilledButton.styleFrom(
                    backgroundColor: p.danger, foregroundColor: Colors.white)
                : null,
            onPressed: () => Navigator.pop(dialogContext, true),
            child: Text(confirmLabel),
          ),
        ],
      );
    })),
  );
  return confirmed ?? false;
}

/// Drop-in replacement for [AlertDialog] used by the editors: a side panel
/// (anchored to the end side) on wide windows, full screen on phones.
/// Shown with the regular `showDialog`, so the editors keep their results.
class AdminEditorPanel extends StatelessWidget {
  const AdminEditorPanel({
    this.title,
    this.content,
    this.actions,
    this.width = 560,
    super.key,
  });

  final Widget? title;
  final Widget? content;
  final List<Widget>? actions;
  final double width;

  @override
  Widget build(BuildContext context) =>
      AdminThemed(child: Builder(builder: _build));

  Widget _build(BuildContext context) {
    final p = context.palette;
    final size = MediaQuery.sizeOf(context);
    final full = size.width < 720;
    final body = Material(
      color: p.surface,
      elevation: full ? 0 : 12,
      shadowColor: Colors.black26,
      child: SafeArea(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Container(
              padding: const EdgeInsetsDirectional.fromSTEB(
                  AdminSpace.xl, AdminSpace.md, AdminSpace.sm, AdminSpace.md),
              decoration: BoxDecoration(
                  border: Border(bottom: BorderSide(color: p.border))),
              child: Row(
                children: [
                  Expanded(
                    child: DefaultTextStyle.merge(
                      style: context.text.titleLarge,
                      child: title ?? const SizedBox.shrink(),
                    ),
                  ),
                  IconButton(
                    tooltip: 'إغلاق',
                    onPressed: () => Navigator.maybePop(context),
                    icon: const Icon(Icons.close_rounded),
                  ),
                ],
              ),
            ),
            Expanded(
              child: SingleChildScrollView(
                padding: const EdgeInsets.all(AdminSpace.xl),
                child: DefaultTextStyle.merge(
                  style: context.text.bodyMedium,
                  child: content ?? const SizedBox.shrink(),
                ),
              ),
            ),
            if (actions != null && actions!.isNotEmpty)
              Container(
                padding: const EdgeInsets.symmetric(
                    horizontal: AdminSpace.xl, vertical: AdminSpace.md),
                decoration: BoxDecoration(
                  color: p.surfaceMuted,
                  border: Border(top: BorderSide(color: p.border)),
                ),
                child: Wrap(
                  alignment: WrapAlignment.end,
                  spacing: AdminSpace.sm,
                  runSpacing: AdminSpace.sm,
                  children: actions!,
                ),
              ),
          ],
        ),
      ),
    );
    if (full) return body;
    return Align(
      alignment: AlignmentDirectional.centerEnd,
      child: SizedBox(
        width: width.clamp(320, size.width - 48).toDouble(),
        height: size.height,
        child: body,
      ),
    );
  }
}

void showAdminSnack(BuildContext context, String message,
    {bool error = false, Duration? duration}) {
  final messenger = ScaffoldMessenger.maybeOf(context);
  if (messenger == null) return;
  final width = MediaQuery.sizeOf(context).width;
  messenger.showSnackBar(SnackBar(
    width: width >= 720 ? 440 : null,
    duration: duration ?? const Duration(seconds: 4),
    content: Row(children: [
      Icon(error ? Icons.error_outline_rounded : Icons.check_circle_outline,
          color: error ? const Color(0xFFF7A19B) : const Color(0xFF7DDBB3),
          size: 20),
      const SizedBox(width: 10),
      Expanded(child: Text(message)),
    ]),
  ));
}
