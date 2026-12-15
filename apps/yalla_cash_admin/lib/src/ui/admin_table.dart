import 'dart:math';

import 'package:flutter/material.dart';
import 'package:yalla_cash_admin/src/ui/admin_components.dart';
import 'package:yalla_cash_admin/src/ui/admin_theme.dart';

/// One column of an [AdminDataTable].
class AdminColumn<T> {
  const AdminColumn({
    required this.label,
    required this.cell,
    this.sortValue,
    this.flex = 2,
    this.numeric = false,
    this.mobile = true,
  });

  final String label;
  final Widget Function(BuildContext context, T row) cell;

  /// When set, the header is clickable and sorts by this value.
  final Comparable<Object?>? Function(T row)? sortValue;
  final int flex;

  /// Numbers are aligned to the end and use tabular figures.
  final bool numeric;

  /// Whether the column appears in the phone (card) layout.
  final bool mobile;
}

/// A quick filter chip. Exactly one chip (or "الكل") is active at a time.
class AdminFilter<T> {
  const AdminFilter(this.label, this.test, {this.key});

  final String label;
  final bool Function(T row) test;
  final Key? key;
}

/// Matches [query] against [haystack]: case-insensitive text, and digits
/// regardless of spaces, "+963" or a leading zero (phone numbers).
bool adminSearchMatches(String haystack, String query) {
  final q = query.trim().toLowerCase();
  if (q.isEmpty) return true;
  final text = haystack.toLowerCase();
  if (text.contains(q)) return true;
  final qDigits = q.replaceAll(RegExp(r'[^0-9]'), '');
  if (qDigits.length < 3 ||
      qDigits.length != q.replaceAll(RegExp(r'[\s+\-()]'), '').length) {
    return false;
  }
  final digits = text.replaceAll(RegExp(r'[^0-9]'), '');
  if (digits.contains(qDigits)) return true;
  if (qDigits.startsWith('0') && digits.contains(qDigits.substring(1))) {
    return true;
  }
  return false;
}

/// Server-side paging: the table shows the rows it is given as one page and
/// the footer moves between the server's pages.
typedef AdminServerPaging = ({
  int page,
  int pageCount,
  int total,
  ValueChanged<int> onPage,
});

/// Searchable, filterable, sortable and paginated table. Below 720px it
/// renders the same rows as cards. All operations run on the rows the page
/// already loaded; nothing is fetched or computed beyond them.
class AdminDataTable<T> extends StatefulWidget {
  const AdminDataTable({
    required this.rows,
    required this.columns,
    this.searchText,
    this.searchHint = 'بحث',
    this.filters = const [],
    this.toolbar = const [],
    this.initialSort,
    this.initialAscending = false,
    this.pageSize = 25,
    this.onRowTap,
    this.rowKey,
    this.emptyTitle = 'لا توجد بيانات',
    this.emptyMessage,
    this.emptyIcon = Icons.inbox_outlined,
    this.noMatchTitle = 'لا توجد نتائج مطابقة',
    this.loading = false,
    this.error,
    this.onRetry,
    this.title,
    this.subtitle,
    this.trailing,
    this.searchKey,
    this.serverPaging,
    super.key,
  });

  final List<T> rows;

  /// When set, paging happens on the server (see [AdminServerPaging]).
  final AdminServerPaging? serverPaging;
  final List<AdminColumn<T>> columns;
  final String Function(T row)? searchText;
  final String searchHint;
  final List<AdminFilter<T>> filters;

  /// Extra controls placed in the toolbar row (dropdowns, buttons).
  final List<Widget> toolbar;
  final int? initialSort;
  final bool initialAscending;
  final int pageSize;
  final ValueChanged<T>? onRowTap;
  final Key Function(T row)? rowKey;
  final String emptyTitle;
  final String? emptyMessage;
  final IconData emptyIcon;
  final String noMatchTitle;
  final bool loading;
  final String? error;
  final VoidCallback? onRetry;
  final String? title;
  final String? subtitle;
  final Widget? trailing;
  final Key? searchKey;

  @override
  State<AdminDataTable<T>> createState() => _AdminDataTableState<T>();
}

class _AdminDataTableState<T> extends State<AdminDataTable<T>> {
  final _search = TextEditingController();
  int? _filter;
  late int? _sort = widget.initialSort;
  late bool _ascending = widget.initialAscending;
  var _page = 0;
  late int _pageSize = widget.pageSize;

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  List<T> get _visible {
    final query = _search.text;
    var rows = widget.rows.where((row) {
      if (_filter != null && !widget.filters[_filter!].test(row)) return false;
      if (widget.searchText != null &&
          !adminSearchMatches(widget.searchText!(row), query)) {
        return false;
      }
      return true;
    }).toList();
    final sortIndex = _sort;
    if (sortIndex != null) {
      final value = widget.columns[sortIndex].sortValue;
      if (value != null) {
        rows.sort((a, b) {
          final va = value(a);
          final vb = value(b);
          if (va == null && vb == null) return 0;
          if (va == null) return 1;
          if (vb == null) return -1;
          final c = va.compareTo(vb);
          return _ascending ? c : -c;
        });
      }
    }
    return rows;
  }

  void _setSort(int index) => setState(() {
        if (_sort == index) {
          _ascending = !_ascending;
        } else {
          _sort = index;
          _ascending = true;
        }
        _page = 0;
      });

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final visible = _visible;
    final server = widget.serverPaging;
    final pageSize = server == null ? _pageSize : max(1, visible.length);
    final pages = visible.isEmpty ? 1 : ((visible.length - 1) ~/ pageSize) + 1;
    if (_page >= pages) _page = pages - 1;
    final start = _page * pageSize;
    final pageRows = visible.skip(start).take(pageSize).toList();
    final hasToolbar = widget.searchText != null ||
        widget.filters.isNotEmpty ||
        widget.toolbar.isNotEmpty;

    return Card(
      clipBehavior: Clip.antiAlias,
      child: LayoutBuilder(builder: (context, constraints) {
        final compact = constraints.maxWidth < 720;
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (widget.title != null)
              Padding(
                padding: const EdgeInsets.fromLTRB(
                    AdminSpace.xl, AdminSpace.lg + 2, AdminSpace.xl, 0),
                child: Row(children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(widget.title!, style: context.text.titleMedium),
                        if (widget.subtitle != null)
                          Text(widget.subtitle!, style: context.text.bodySmall),
                      ],
                    ),
                  ),
                  if (widget.trailing != null) widget.trailing!,
                ]),
              ),
            if (hasToolbar)
              Padding(
                padding: EdgeInsets.fromLTRB(
                    compact ? AdminSpace.lg : AdminSpace.xl,
                    AdminSpace.lg,
                    compact ? AdminSpace.lg : AdminSpace.xl,
                    AdminSpace.md),
                child: _toolbar(context, compact),
              ),
            Divider(height: 1, color: p.border),
            if (widget.loading)
              const AdminSkeleton()
            else if (widget.error != null)
              AdminErrorState(message: widget.error!, onRetry: widget.onRetry)
            else if (widget.rows.isEmpty)
              AdminEmptyState(
                  title: widget.emptyTitle,
                  message: widget.emptyMessage,
                  icon: widget.emptyIcon)
            else if (visible.isEmpty)
              AdminEmptyState(
                title: widget.noMatchTitle,
                message: 'غيّر كلمات البحث أو المرشحات.',
                icon: Icons.search_off_rounded,
                action: TextButton(
                  onPressed: () => setState(() {
                    _search.clear();
                    _filter = null;
                  }),
                  child: const Text('مسح البحث والمرشحات'),
                ),
              )
            else if (compact)
              _cards(context, pageRows)
            else ...[
              _header(context),
              for (final row in pageRows) _row(context, row),
            ],
            if (server != null && !widget.loading && widget.error == null)
              _serverFooter(context, server, compact)
            else if (!widget.loading &&
                widget.error == null &&
                visible.isNotEmpty)
              _footer(context, visible.length, start, pageRows.length, pages,
                  compact),
          ],
        );
      }),
    );
  }

  Widget _toolbar(BuildContext context, bool compact) {
    final search = widget.searchText == null
        ? null
        : SizedBox(
            width: compact ? double.infinity : 320,
            child: TextField(
              key: widget.searchKey,
              controller: _search,
              onChanged: (_) => setState(() => _page = 0),
              decoration: InputDecoration(
                hintText: widget.searchHint,
                prefixIcon: const Icon(Icons.search_rounded, size: 20),
                suffixIcon: _search.text.isEmpty
                    ? null
                    : IconButton(
                        tooltip: 'مسح',
                        icon: const Icon(Icons.close_rounded, size: 18),
                        onPressed: () => setState(() {
                          _search.clear();
                          _page = 0;
                        }),
                      ),
              ),
            ),
          );
    final chips = widget.filters.isEmpty
        ? null
        : Wrap(
            spacing: AdminSpace.sm,
            runSpacing: AdminSpace.sm,
            children: [
              ChoiceChip(
                label: const Text('الكل'),
                selected: _filter == null,
                onSelected: (_) => setState(() {
                  _filter = null;
                  _page = 0;
                }),
              ),
              for (var i = 0; i < widget.filters.length; i++)
                ChoiceChip(
                  key: widget.filters[i].key,
                  label: Text(widget.filters[i].label),
                  selected: _filter == i,
                  onSelected: (selected) => setState(() {
                    _filter = selected ? i : null;
                    _page = 0;
                  }),
                ),
            ],
          );
    return Wrap(
      spacing: AdminSpace.md,
      runSpacing: AdminSpace.md,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        if (search != null) search,
        ...widget.toolbar,
        if (chips != null) chips,
      ],
    );
  }

  Widget _header(BuildContext context) {
    final p = context.palette;
    return Container(
      color: p.surfaceMuted,
      padding: const EdgeInsets.symmetric(
          horizontal: AdminSpace.xl, vertical: AdminSpace.md),
      child: Row(
        children: [
          for (var i = 0; i < widget.columns.length; i++)
            Expanded(
              flex: widget.columns[i].flex,
              child: Padding(
                padding: const EdgeInsetsDirectional.only(end: AdminSpace.lg),
                child: _headerCell(context, i),
              ),
            ),
        ],
      ),
    );
  }

  Widget _headerCell(BuildContext context, int index) {
    final column = widget.columns[index];
    final p = context.palette;
    final active = _sort == index;
    final label = Text(column.label,
        overflow: TextOverflow.ellipsis,
        style: context.text.labelMedium
            ?.copyWith(color: active ? p.textPrimary : p.textSecondary));
    final content = Row(
      mainAxisAlignment:
          column.numeric ? MainAxisAlignment.end : MainAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Flexible(child: label),
        if (column.sortValue != null) ...[
          const SizedBox(width: 2),
          Icon(
            active
                ? (_ascending
                    ? Icons.arrow_upward_rounded
                    : Icons.arrow_downward_rounded)
                : Icons.unfold_more_rounded,
            size: 14,
            color: active ? p.textPrimary : p.textMuted,
          ),
        ],
      ],
    );
    return Align(
      alignment: column.numeric
          ? AlignmentDirectional.centerEnd
          : AlignmentDirectional.centerStart,
      child: column.sortValue == null
          ? content
          : InkWell(
              borderRadius: BorderRadius.circular(4),
              onTap: () => _setSort(index),
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 2, horizontal: 2),
                child: content,
              ),
            ),
    );
  }

  Widget _row(BuildContext context, T row) {
    final p = context.palette;
    return Material(
      key: widget.rowKey?.call(row),
      color: Colors.transparent,
      child: InkWell(
        onTap: widget.onRowTap == null ? null : () => widget.onRowTap!(row),
        hoverColor: p.surfaceMuted,
        child: Container(
          constraints: const BoxConstraints(minHeight: 56),
          padding: const EdgeInsets.symmetric(
              horizontal: AdminSpace.xl, vertical: AdminSpace.sm),
          decoration: BoxDecoration(
              border: Border(bottom: BorderSide(color: p.border))),
          child: Row(
            children: [
              for (final column in widget.columns)
                Expanded(
                  flex: column.flex,
                  child: Padding(
                    padding:
                        const EdgeInsetsDirectional.only(end: AdminSpace.lg),
                    child: Align(
                      alignment: column.numeric
                          ? AlignmentDirectional.centerEnd
                          : AlignmentDirectional.centerStart,
                      child: DefaultTextStyle.merge(
                        style: column.numeric
                            ? const TextStyle(
                                fontFeatures: [FontFeature.tabularFigures()])
                            : null,
                        child: column.cell(context, row),
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _cards(BuildContext context, List<T> rows) {
    final p = context.palette;
    final mobileColumns = [
      for (final c in widget.columns)
        if (c.mobile) c
    ];
    return Column(
      children: [
        for (final row in rows)
          Material(
            key: widget.rowKey?.call(row),
            color: Colors.transparent,
            child: InkWell(
              onTap:
                  widget.onRowTap == null ? null : () => widget.onRowTap!(row),
              child: Container(
                padding: const EdgeInsets.all(AdminSpace.lg),
                decoration: BoxDecoration(
                    border: Border(bottom: BorderSide(color: p.border))),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    if (mobileColumns.isNotEmpty)
                      DefaultTextStyle.merge(
                        style: context.text.titleSmall,
                        child: mobileColumns.first.cell(context, row),
                      ),
                    for (final column in mobileColumns.skip(1))
                      Padding(
                        padding: const EdgeInsets.only(top: 8),
                        child: Row(
                          crossAxisAlignment: CrossAxisAlignment.center,
                          children: [
                            SizedBox(
                              width: 110,
                              child: Text(column.label,
                                  style: context.text.bodySmall),
                            ),
                            Expanded(
                              child: Align(
                                alignment: AlignmentDirectional.centerStart,
                                child: column.cell(context, row),
                              ),
                            ),
                          ],
                        ),
                      ),
                  ],
                ),
              ),
            ),
          ),
      ],
    );
  }

  Widget _serverFooter(
      BuildContext context, AdminServerPaging server, bool compact) {
    final p = context.palette;
    return Container(
      decoration: BoxDecoration(border: Border(top: BorderSide(color: p.border))),
      padding: EdgeInsets.symmetric(
          horizontal: compact ? AdminSpace.lg : AdminSpace.xl,
          vertical: AdminSpace.sm),
      child: Row(children: [
        Expanded(
          child: Text(
            'الإجمالي ${server.total} • صفحة ${server.page} من ${server.pageCount}',
            style: context.text.bodySmall,
          ),
        ),
        IconButton(
          key: const Key('server-page-prev'),
          tooltip: 'الصفحة السابقة',
          onPressed:
              server.page > 1 ? () => server.onPage(server.page - 1) : null,
          icon: const Icon(Icons.chevron_right_rounded),
        ),
        IconButton(
          key: const Key('server-page-next'),
          tooltip: 'الصفحة التالية',
          onPressed: server.page < server.pageCount
              ? () => server.onPage(server.page + 1)
              : null,
          icon: const Icon(Icons.chevron_left_rounded),
        ),
      ]),
    );
  }

  Widget _footer(BuildContext context, int total, int start, int count,
      int pages, bool compact) {
    final p = context.palette;
    final info = Text(
      'عرض ${start + 1}–${start + count} من $total',
      style: context.text.bodySmall,
    );
    final controls = Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (!compact) ...[
          Text('لكل صفحة', style: context.text.bodySmall),
          const SizedBox(width: AdminSpace.sm),
          DropdownButtonHideUnderline(
            child: DropdownButton<int>(
              value: _pageSize,
              isDense: true,
              style: context.text.bodyMedium,
              items: [
                for (final n
                    in {10, 25, 50, 100, widget.pageSize}.toList()..sort())
                  DropdownMenuItem(value: n, child: Text('$n')),
              ],
              onChanged: (value) => setState(() {
                _pageSize = value ?? _pageSize;
                _page = 0;
              }),
            ),
          ),
          const SizedBox(width: AdminSpace.lg),
        ],
        IconButton(
          key: const Key('table-prev-page'),
          tooltip: 'الصفحة السابقة',
          onPressed: _page == 0 ? null : () => setState(() => _page--),
          icon: const Icon(Icons.chevron_right_rounded),
        ),
        Text('${_page + 1} / $pages', style: context.text.labelMedium),
        IconButton(
          key: const Key('table-next-page'),
          tooltip: 'الصفحة التالية',
          onPressed: _page >= pages - 1 ? null : () => setState(() => _page++),
          icon: const Icon(Icons.chevron_left_rounded),
        ),
      ],
    );
    return Container(
      padding: EdgeInsets.symmetric(
          horizontal: compact ? AdminSpace.lg : AdminSpace.xl, vertical: 6),
      color: p.surfaceMuted,
      child: Row(
        children: [
          Expanded(child: info),
          controls,
        ],
      ),
    );
  }
}

/// Plain text cell that ellipsizes; [ltr] for numbers, phones and emails.
class CellText extends StatelessWidget {
  const CellText(this.text,
      {this.bold = false, this.muted = false, this.ltr = false, super.key});

  final String text;
  final bool bold;
  final bool muted;
  final bool ltr;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return Text(
      text,
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      textDirection: ltr ? TextDirection.ltr : null,
      style: TextStyle(
        fontWeight: bold ? FontWeight.w700 : FontWeight.w400,
        color: muted ? p.textSecondary : p.textPrimary,
        fontSize: 13.5,
      ),
    );
  }
}
