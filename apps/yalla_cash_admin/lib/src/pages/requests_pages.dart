part of '../admin_app.dart';

String _cashStatusLabel(CashRequestStatus status) => switch (status) {
      CashRequestStatus.pending => 'قيد المعالجة',
      CashRequestStatus.settled => 'تم التسليم',
      CashRequestStatus.rejected => 'مرفوض',
    };

AdminTone _cashStatusTone(CashRequestStatus status) => switch (status) {
      CashRequestStatus.pending => AdminTone.warning,
      CashRequestStatus.settled => AdminTone.success,
      CashRequestStatus.rejected => AdminTone.danger,
    };

AdminTone _redemptionStatusTone(RedemptionStatus status) => switch (status) {
      RedemptionStatus.pending => AdminTone.warning,
      RedemptionStatus.fulfilled => AdminTone.success,
      RedemptionStatus.rejected => AdminTone.danger,
    };

/// Approve / reject buttons of one pending request.
class _ResolveButtons extends StatelessWidget {
  const _ResolveButtons({
    required this.busy,
    required this.onApprove,
    required this.onReject,
    required this.approveKey,
    required this.rejectKey,
  });

  final bool busy;
  final VoidCallback onApprove;
  final VoidCallback onReject;
  final Key approveKey;
  final Key rejectKey;

  @override
  Widget build(BuildContext context) => Wrap(
        spacing: AdminSpace.sm,
        runSpacing: AdminSpace.sm,
        children: [
          FilledButton.icon(
            key: approveKey,
            onPressed: busy ? null : onApprove,
            icon: busy
                ? const SizedBox.square(
                    dimension: 16,
                    child: CircularProgressIndicator(strokeWidth: 2))
                : const Icon(Icons.check_rounded, size: 18),
            label: const Text('تأكيد التسليم'),
          ),
          OutlinedButton.icon(
            key: rejectKey,
            onPressed: busy ? null : onReject,
            icon: const Icon(Icons.close_rounded, size: 18),
            label: const Text('رفض'),
          ),
        ],
      );
}

class CashRequestsAdmin extends StatefulWidget {
  const CashRequestsAdmin({
    required this.cubit,
    required this.requests,
    required this.customers,
    super.key,
  });

  final AdminAppCubit cubit;
  final List<CashRedemptionRequest> requests;
  final List<Customer> customers;

  @override
  State<CashRequestsAdmin> createState() => _CashRequestsAdminState();
}

class _CashRequestsAdminState extends State<CashRequestsAdmin> {
  final Set<String> _resolvingIds = {};

  Future<void> _resolve(CashRedemptionRequest request, bool approve) async {
    final customer = _customerForRequest(request, widget.customers);
    final known = customer.name != request.customerId;
    final confirmed = await confirmAdminAction(
      context,
      title: approve ? 'تأكيد تسليم الكاش' : 'رفض طلب الكاش',
      message: approve
          ? 'سيُخصم عدد النقاط من رصيد الزبون ويُسجَّل الطلب مُسلَّماً نقداً. '
              'لا يمكن التراجع عن هذه العملية.'
          : 'سيُرفض الطلب ولن تُخصم أي نقاط من رصيد الزبون.',
      confirmLabel: approve ? 'تأكيد التسليم' : 'رفض الطلب',
      danger: !approve,
      details: [
        (label: 'الزبون', value: customer.name),
        (label: 'النقاط', value: '${formatNumber(request.pointsRequested)} نقطة'),
        (label: 'المبلغ النقدي', value: _syp(request.cashValueSyp)),
        if (known)
          (
            label: 'الرصيد الحالي',
            value: '${formatNumber(customer.pointsBalance)} نقطة'
          ),
      ],
    );
    if (!confirmed || !mounted) return;
    setState(() => _resolvingIds.add(request.id));
    try {
      final ok = await widget.cubit.resolveCashRequest(request, approve);
      if (!mounted) return;
      final failure = widget.cubit.state.failure?.message;
      showAdminSnack(
        context,
        ok
            ? (approve ? 'تم تسجيل تسليم الكاش.' : 'تم رفض الطلب.')
            : (failure == null || failure.isEmpty
                ? 'تعذر تنفيذ العملية.'
                : failure),
        error: !ok,
      );
    } finally {
      if (mounted) setState(() => _resolvingIds.remove(request.id));
    }
  }

  @override
  Widget build(BuildContext context) {
    final pending = widget.requests
        .where((r) => r.status == CashRequestStatus.pending)
        .toList();
    final pendingValue =
        pending.fold<int>(0, (sum, r) => sum + r.cashValueSyp);
    return AdminPage(children: [
      const PageHeader(
          title: 'طلبات استبدال النقاط بكاش',
          subtitle: 'راجع الطلب ثم أكد التسليم النقدي أو ارفضه'),
      StatGrid(maxColumns: 2, children: [
        StatCard(
          label: 'طلبات معلقة',
          value: formatNumber(pending.length),
          icon: Icons.pending_actions_outlined,
          tone: pending.isEmpty ? AdminTone.neutral : AdminTone.warning,
        ),
        StatCard(
          label: 'قيمة الطلبات المعلقة',
          value: _syp(pendingValue),
          icon: Icons.payments_outlined,
          tone: AdminTone.neutral,
        ),
      ]),
      const SizedBox(height: AdminSpace.lg),
      AdminDataTable<CashRedemptionRequest>(
        rows: widget.requests,
        searchHint: 'بحث بالاسم أو الهاتف أو المعرّف',
        searchText: (r) {
          final c = _customerForRequest(r, widget.customers);
          return '${c.name} ${c.phone ?? ''} ${r.customerId} ${r.id}';
        },
        initialSort: 3,
        initialAscending: true,
        emptyTitle: 'لا توجد طلبات معلقة',
        emptyMessage: 'ستظهر هنا طلبات استبدال النقاط بالكاش.',
        emptyIcon: Icons.check_circle_outline_rounded,
        rowKey: (r) => Key('cash-request-${r.id}'),
        columns: [
          AdminColumn(
            label: 'الزبون',
            flex: 4,
            sortValue: (r) => _customerForRequest(r, widget.customers).name,
            cell: (context, r) {
              final c = _customerForRequest(r, widget.customers);
              return _PersonCell(
                name: c.name,
                detail: c.phone,
                onTap: () => openAdminLocation(context, '/customers/${r.customerId}'),
              );
            },
          ),
          AdminColumn(
            label: 'النقاط',
            flex: 2,
            numeric: true,
            sortValue: (r) => r.pointsRequested,
            cell: (context, r) =>
                CellText('${formatNumber(r.pointsRequested)} نقطة', bold: true),
          ),
          AdminColumn(
            label: 'المبلغ',
            flex: 2,
            numeric: true,
            sortValue: (r) => r.cashValueSyp,
            cell: (context, r) => CellText(_syp(r.cashValueSyp)),
          ),
          AdminColumn(
            label: 'التاريخ',
            flex: 2,
            sortValue: (r) => r.createdAt,
            cell: (context, r) => CellText(formatDate(r.createdAt), muted: true),
          ),
          AdminColumn(
            label: 'الإجراء',
            flex: 4,
            cell: (context, r) => r.status == CashRequestStatus.pending
                ? _ResolveButtons(
                    busy: _resolvingIds.contains(r.id),
                    approveKey: Key('cash-approve-${r.id}'),
                    rejectKey: Key('cash-reject-${r.id}'),
                    onApprove: () => _resolve(r, true),
                    onReject: () => _resolve(r, false),
                  )
                : StatusBadge(_cashStatusLabel(r.status),
                    tone: _cashStatusTone(r.status)),
          ),
        ],
      ),
    ]);
  }
}

class ProductRedemptionsAdmin extends StatefulWidget {
  const ProductRedemptionsAdmin({
    required this.cubit,
    required this.redemptions,
    super.key,
  });

  final AdminAppCubit cubit;
  final List<ProductRedemption> redemptions;

  @override
  State<ProductRedemptionsAdmin> createState() =>
      _ProductRedemptionsAdminState();
}

class _ProductRedemptionsAdminState extends State<ProductRedemptionsAdmin> {
  final Set<String> _resolvingIds = {};

  Future<void> _resolve(ProductRedemption redemption, bool approve) async {
    final confirmed = await confirmAdminAction(
      context,
      title: approve ? 'تأكيد تسليم المنتج' : 'رفض طلب المنتج',
      message: approve
          ? 'سيُخصم عدد النقاط من رصيد الزبون ويُسجَّل المنتج مُسلَّماً. '
              'لا يمكن التراجع عن هذه العملية.'
          : 'سيُرفض الطلب ولن تُخصم أي نقاط من رصيد الزبون.',
      confirmLabel: approve ? 'تأكيد التسليم' : 'رفض الطلب',
      danger: !approve,
      details: [
        (
          label: 'الزبون',
          value: redemption.customerName ?? redemption.customerId
        ),
        (
          label: 'المنتج',
          value: redemption.productName ?? redemption.productId
        ),
        (
          label: 'النقاط',
          value: '${formatNumber(redemption.pointsCostSnapshot)} نقطة'
        ),
        if ((redemption.phoneNumber ?? '').isNotEmpty)
          (label: 'رقم الاستلام', value: redemption.phoneNumber!),
      ],
    );
    if (!confirmed || !mounted) return;
    setState(() => _resolvingIds.add(redemption.id));
    try {
      final ok =
          await widget.cubit.resolveProductRedemption(redemption, approve);
      if (!mounted) return;
      final failure = widget.cubit.state.failure?.message;
      showAdminSnack(
        context,
        ok
            ? (approve ? 'تم تسجيل تسليم المنتج.' : 'تم رفض الطلب.')
            : (failure == null || failure.isEmpty
                ? 'تعذر تنفيذ العملية.'
                : failure),
        error: !ok,
      );
    } finally {
      if (mounted) setState(() => _resolvingIds.remove(redemption.id));
    }
  }

  @override
  Widget build(BuildContext context) {
    final pending = widget.redemptions
        .where((r) => r.status == RedemptionStatus.pending)
        .toList();
    final pendingPoints =
        pending.fold<int>(0, (sum, r) => sum + r.pointsCostSnapshot);
    return AdminPage(children: [
      const PageHeader(
          title: 'طلبات استبدال المنتجات الرقمية',
          subtitle: 'راجع الطلب ثم أكد التسليم أو ارفضه'),
      StatGrid(maxColumns: 2, children: [
        StatCard(
          label: 'طلبات معلقة',
          value: formatNumber(pending.length),
          icon: Icons.pending_actions_outlined,
          tone: pending.isEmpty ? AdminTone.neutral : AdminTone.warning,
        ),
        StatCard(
          label: 'نقاط الطلبات المعلقة',
          value: '${formatNumber(pendingPoints)} نقطة',
          icon: Icons.stars_outlined,
          tone: AdminTone.neutral,
        ),
      ]),
      const SizedBox(height: AdminSpace.lg),
      AdminDataTable<ProductRedemption>(
        rows: widget.redemptions,
        searchHint: 'بحث بالاسم أو الهاتف أو المنتج',
        searchText: (r) =>
            '${r.customerName ?? ''} ${r.customerPhone ?? ''} ${r.phoneNumber ?? ''} '
            '${r.productName ?? ''} ${r.customerId} ${r.id}',
        initialSort: 4,
        initialAscending: true,
        emptyTitle: 'لا توجد طلبات معلقة',
        emptyMessage: 'ستظهر هنا طلبات استبدال المنتجات الرقمية.',
        emptyIcon: Icons.check_circle_outline_rounded,
        rowKey: (r) => Key('product-request-${r.id}'),
        columns: [
          AdminColumn(
            label: 'الزبون',
            flex: 4,
            sortValue: (r) => r.customerName ?? r.customerId,
            cell: (context, r) => _PersonCell(
              name: r.customerName ?? r.customerId,
              detail: r.customerPhone,
              onTap: () =>
                  openAdminLocation(context, '/customers/${r.customerId}'),
            ),
          ),
          AdminColumn(
            label: 'المنتج',
            flex: 3,
            sortValue: (r) => r.productName ?? r.productId,
            cell: (context, r) => Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                CellText(r.productName ?? r.productId, bold: true),
                Text('${formatNumber(r.pointsCostSnapshot)} نقطة',
                    style: context.text.bodySmall),
              ],
            ),
          ),
          AdminColumn(
            label: 'رقم الاستلام',
            flex: 3,
            cell: (context, r) => (r.phoneNumber ?? '').isEmpty
                ? const CellText('—', muted: true)
                : CellText(r.phoneNumber!, ltr: true),
          ),
          AdminColumn(
            label: 'الحالة',
            flex: 2,
            cell: (context, r) => StatusBadge(_redemptionStatusLabel(r.status),
                tone: _redemptionStatusTone(r.status)),
          ),
          AdminColumn(
            label: 'التاريخ',
            flex: 2,
            sortValue: (r) => r.createdAt,
            cell: (context, r) => CellText(formatDate(r.createdAt), muted: true),
          ),
          AdminColumn(
            label: 'الإجراء',
            flex: 4,
            cell: (context, r) => r.status == RedemptionStatus.pending
                ? _ResolveButtons(
                    busy: _resolvingIds.contains(r.id),
                    approveKey: Key('product-approve-${r.id}'),
                    rejectKey: Key('product-reject-${r.id}'),
                    onApprove: () => _resolve(r, true),
                    onReject: () => _resolve(r, false),
                  )
                : const SizedBox.shrink(),
          ),
        ],
      ),
    ]);
  }
}

/// Name with a smaller second line (phone, email); optional link.
class _PersonCell extends StatelessWidget {
  const _PersonCell({required this.name, this.detail, this.onTap});

  final String name;
  final String? detail;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final initial = name.trim().isEmpty ? '؟' : name.trim().characters.first;
    final body = Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        CircleAvatar(
          radius: 16,
          backgroundColor: p.infoSoft,
          child: Text(initial,
              style: TextStyle(
                  color: p.info, fontWeight: FontWeight.w700, fontSize: 13)),
        ),
        const SizedBox(width: 10),
        Flexible(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              CellText(name, bold: true),
              if ((detail ?? '').isNotEmpty)
                Text(detail!,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    textDirection: TextDirection.ltr,
                    style: context.text.bodySmall),
            ],
          ),
        ),
      ],
    );
    if (onTap == null) return body;
    return InkWell(
      borderRadius: BorderRadius.circular(AdminRadius.sm),
      onTap: onTap,
      child: Padding(padding: const EdgeInsets.all(2), child: body),
    );
  }
}
