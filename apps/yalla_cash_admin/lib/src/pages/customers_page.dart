part of '../admin_app.dart';

String _authMethodLabel(AuthMethod method) => switch (method) {
      AuthMethod.phone => 'رقم الهاتف',
      AuthMethod.gmail => 'Google',
      AuthMethod.facebook => 'Facebook',
    };

/// Grant or deduct points: amount prompt, then a confirmation with the
/// customer's current balance. Returns true when the backend accepted it.
Future<bool> _adjustCustomerPoints(BuildContext context, AdminAppCubit cubit,
    Customer customer, bool grant) async {
  // The dialog widget owns its TextEditingController (disposed in its
  // State.dispose), so popping the dialog can never leave the exit
  // animation referencing a disposed controller.
  final points = await showDialog<int>(
    context: context,
    builder: (_) => _PointsInputDialog(
      title: grant
          ? 'منح نقاط إلى ${customer.name}'
          : 'خصم نقاط من ${customer.name}',
    ),
  );
  if (points == null || points <= 0 || !context.mounted) return false;
  final confirmed = await confirmAdminAction(
    context,
    title: grant ? 'تأكيد منح النقاط' : 'تأكيد خصم النقاط',
    message: grant
        ? 'ستُضاف النقاط إلى رصيد الزبون وتُسجَّل كتعديل إداري.'
        : 'ستُخصم النقاط من رصيد الزبون وتُسجَّل كتعديل إداري.',
    confirmLabel: grant ? 'منح النقاط' : 'خصم النقاط',
    danger: !grant,
    details: [
      (label: 'الزبون', value: customer.name),
      (
        label: 'الرصيد الحالي',
        value: '${formatNumber(customer.pointsBalance)} نقطة'
      ),
      (
        label: grant ? 'النقاط المضافة' : 'النقاط المخصومة',
        value: '${formatNumber(points)} نقطة'
      ),
    ],
  );
  if (!confirmed || !context.mounted) return false;
  final ok = grant
      ? await cubit.grantPoints(customer, points, _adminPointAdjustmentNote)
      : await cubit.deductPoints(customer, points, _adminPointAdjustmentNote);
  if (!context.mounted) return ok;
  final failure = cubit.state.failure?.message;
  showAdminSnack(
    context,
    ok
        ? (grant ? 'تم منح النقاط.' : 'تم خصم النقاط.')
        : (failure == null || failure.isEmpty
            ? 'تعذر تعديل الرصيد.'
            : failure),
    error: !ok,
  );
  return ok;
}

/// One confirmation path for the deletion queue, the table icon and the
/// profile page. The backend enforces the same rules (pending requests,
/// balance confirmation); the dialog only explains them up front.
/// Returns true when the account was deleted.
Future<bool> _deleteCustomerFlow(
    BuildContext context, AdminAppCubit cubit, _DeletionTarget target) async {
  final confirmBalance = await showDialog<bool>(
    context: context,
    builder: (_) => _DeleteCustomerDialog(target: target),
  );
  if (confirmBalance == null || !context.mounted) return false;
  final messenger = ScaffoldMessenger.of(context);
  final result = await cubit.deleteCustomer(target.customerId,
      confirmBalance: confirmBalance);
  if (result == null) {
    final message = cubit.state.failure?.message;
    messenger.showSnackBar(SnackBar(
        content: Text(message == null || message.isEmpty
            ? 'تعذر حذف الحساب.'
            : message)));
    return false;
  }
  final done = result.anonymised
      ? 'تم حذف بيانات ${target.name} الشخصية، وبقيت سجلاته المالية دون اسم.'
      : 'تم حذف حساب ${target.name} بالكامل.';
  messenger.showSnackBar(SnackBar(
    duration: const Duration(seconds: 8),
    content: Text(result.needsManualFirebaseRemoval
        ? '$done تعذر حذف حساب Google من Firebase تلقائياً؛ '
            'احذفه يدوياً من لوحة Firebase.'
        : done),
  ));
  return true;
}

class CustomersAdmin extends StatefulWidget {
  const CustomersAdmin({
    required this.cubit,
    required this.customers,
    this.deletionRequests = const [],
    this.loading = false,
    super.key,
  });

  final AdminAppCubit cubit;
  final List<Customer> customers;

  /// Open in-app deletion requests (oldest first), shown above the table.
  final List<AdminAccountDeletionRequest> deletionRequests;
  final bool loading;

  @override
  State<CustomersAdmin> createState() => _CustomersAdminState();
}

class _CustomersAdminState extends State<CustomersAdmin> {
  String? _governorate;

  Map<String, AdminAccountDeletionRequest> get _requestsByCustomer => {
        for (final r in widget.deletionRequests) r.customerId: r,
      };

  void _openProfile(BuildContext context, Customer customer) =>
      openAdminLocation(
        context,
        '/customers/${customer.id}',
        fallback: (_) => Scaffold(
          body: CustomerProfilePage(
            cubit: widget.cubit,
            customer: customer,
            deletionRequest: _requestsByCustomer[customer.id],
          ),
        ),
      );

  @override
  Widget build(BuildContext context) {
    final requests = _requestsByCustomer;
    final governorates = {
      for (final c in widget.customers)
        if (c.governorate.trim().isNotEmpty) c.governorate,
    }.toList()
      ..sort();
    final rows = _governorate == null
        ? widget.customers
        : widget.customers.where((c) => c.governorate == _governorate).toList();
    final totalPoints =
        widget.customers.fold<int>(0, (sum, c) => sum + c.pointsBalance);

    return AdminPage(children: [
      const PageHeader(
          title: 'المستخدمون', subtitle: 'إدارة أرصدة الزبائن وحساباتهم'),
      StatGrid(maxColumns: 3, children: [
        StatCard(
          label: 'عدد الزبائن',
          value: formatNumber(widget.customers.length),
          icon: Icons.people_alt_outlined,
        ),
        StatCard(
          label: 'مجموع أرصدة النقاط',
          value: '${formatNumber(totalPoints)} نقطة',
          icon: Icons.stars_outlined,
          tone: AdminTone.neutral,
          caption: 'مجموع أرصدة الزبائن الحاليين',
        ),
        StatCard(
          label: 'طلبات حذف مفتوحة',
          value: formatNumber(widget.deletionRequests.length),
          icon: Icons.person_remove_outlined,
          tone: widget.deletionRequests.isEmpty
              ? AdminTone.neutral
              : AdminTone.warning,
        ),
      ]),
      const SizedBox(height: AdminSpace.lg),
      if (widget.deletionRequests.isNotEmpty) ...[
        _DeletionRequestsCard(
          requests: widget.deletionRequests,
          onOpen: (request) {
            final customer = widget.customers
                .where((c) => c.id == request.customerId)
                .firstOrNull;
            if (customer != null) _openProfile(context, customer);
          },
          onDelete: (request) => _deleteCustomerFlow(
            context,
            widget.cubit,
            _DeletionTarget(
              customerId: request.customerId,
              name: request.name,
              pointsBalance: request.pointsBalance,
              pendingCashRequests: request.pendingCashRequests,
              pendingProductRedemptions: request.pendingProductRedemptions,
            ),
          ),
        ),
        const SizedBox(height: AdminSpace.lg),
      ],
      AdminDataTable<Customer>(
        rows: rows,
        loading: widget.loading,
        searchKey: const Key('customers-search'),
        searchHint: 'بحث بالاسم أو الهاتف أو البريد أو المعرّف',
        searchText: (c) => '${c.name} ${c.phone ?? ''} ${c.contactPhone ?? ''} ${c.id} '
            '${requests[c.id]?.email ?? ''} ${requests[c.id]?.phone ?? ''}',
        initialSort: 3,
        emptyTitle: 'لا يوجد زبائن بعد',
        emptyIcon: Icons.people_outline_rounded,
        onRowTap: (c) => _openProfile(context, c),
        rowKey: (c) => Key('customer-row-${c.id}'),
        toolbar: [
          if (governorates.length > 1)
            SizedBox(
              width: 200,
              child: DropdownButtonFormField<String?>(
                key: const Key('customers-governorate'),
                initialValue: _governorate,
                isDense: true,
                decoration: const InputDecoration(
                    labelText: 'المحافظة',
                    prefixIcon: Icon(Icons.place_outlined, size: 20)),
                items: [
                  const DropdownMenuItem<String?>(
                      value: null, child: Text('كل المحافظات')),
                  for (final g in governorates)
                    DropdownMenuItem<String?>(value: g, child: Text(g)),
                ],
                onChanged: (value) => setState(() => _governorate = value),
              ),
            ),
        ],
        filters: [
          AdminFilter('لديه رصيد', (c) => c.pointsBalance > 0,
              key: const Key('filter-has-balance')),
          AdminFilter('طلب حذف', (c) => requests.containsKey(c.id),
              key: const Key('filter-deletion')),
          AdminFilter('دخول بالهاتف', (c) => c.authMethod == AuthMethod.phone),
          AdminFilter('دخول Google', (c) => c.authMethod == AuthMethod.gmail),
        ],
        columns: [
          AdminColumn(
            label: 'الزبون',
            flex: 4,
            sortValue: (c) => c.name,
            cell: (context, c) => _PersonCell(name: c.name, detail: c.phone),
          ),
          AdminColumn(
            label: 'المحافظة',
            flex: 2,
            sortValue: (c) => c.governorate,
            cell: (context, c) => CellText(
                c.governorate.isEmpty ? '—' : c.governorate,
                muted: c.governorate.isEmpty),
          ),
          AdminColumn(
            label: 'الرصيد',
            flex: 2,
            numeric: true,
            sortValue: (c) => c.pointsBalance,
            cell: (context, c) =>
                CellText('${formatNumber(c.pointsBalance)} نقطة', bold: true),
          ),
          AdminColumn(
            label: 'تاريخ الانضمام',
            flex: 2,
            sortValue: (c) => c.createdAt,
            cell: (context, c) => CellText(formatDate(c.createdAt), muted: true),
          ),
          AdminColumn(
            label: 'الحالة',
            flex: 2,
            mobile: false,
            cell: (context, c) => requests.containsKey(c.id)
                ? const StatusBadge('طلب حذف', tone: AdminTone.warning)
                : StatusBadge(_authMethodLabel(c.authMethod)),
          ),
          AdminColumn(
            label: 'إجراءات',
            flex: 3,
            cell: (context, c) => Wrap(spacing: 2, children: [
              IconButton(
                  tooltip: 'منح نقاط',
                  onPressed: () =>
                      _adjustCustomerPoints(context, widget.cubit, c, true),
                  icon: const Icon(Icons.add_circle_outline_rounded)),
              IconButton(
                  tooltip: 'خصم نقاط',
                  onPressed: () =>
                      _adjustCustomerPoints(context, widget.cubit, c, false),
                  icon: const Icon(Icons.remove_circle_outline_rounded)),
              IconButton(
                  tooltip: 'حذف',
                  onPressed: () => _deleteCustomerFlow(
                      context,
                      widget.cubit,
                      _DeletionTarget.fromState(widget.cubit.state, c)),
                  icon: Icon(Icons.delete_outline_rounded,
                      color: context.palette.danger)),
            ]),
          ),
        ],
      ),
    ]);
  }
}

/// "طلبات حذف الحساب (N)": requests sent from the customer app, oldest first.
class _DeletionRequestsCard extends StatelessWidget {
  const _DeletionRequestsCard(
      {required this.requests, required this.onDelete, this.onOpen});

  final List<AdminAccountDeletionRequest> requests;
  final ValueChanged<AdminAccountDeletionRequest> onDelete;
  final ValueChanged<AdminAccountDeletionRequest>? onOpen;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return SectionCard(
      key: const Key('account-deletion-requests'),
      title: 'طلبات حذف الحساب (${requests.length})',
      subtitle: 'يُنفَّذ الحذف خلال 30 يوماً من الطلب بعد التواصل '
          'مع الزبون بشأن رصيده وطلباته المعلقة.',
      padding: EdgeInsets.zero,
      child: Column(
        children: [
          for (final request in requests)
            Container(
              padding: const EdgeInsets.symmetric(
                  horizontal: AdminSpace.xl, vertical: AdminSpace.md),
              decoration: BoxDecoration(
                  border: Border(bottom: BorderSide(color: p.border))),
              child: Wrap(
                spacing: AdminSpace.lg,
                runSpacing: AdminSpace.sm,
                crossAxisAlignment: WrapCrossAlignment.center,
                alignment: WrapAlignment.spaceBetween,
                children: [
                  ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 640),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        InkWell(
                          onTap: onOpen == null ? null : () => onOpen!(request),
                          child: Text(request.name,
                              style: context.text.titleSmall),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          [
                            if (request.phone != null) request.phone!,
                            if (request.email != null) request.email!,
                            '${formatNumber(request.pointsBalance)} نقطة',
                            if (request.hasPendingRequests)
                              'طلبات معلقة: ${request.pendingCashRequests + request.pendingProductRedemptions}',
                            'منذ ${formatDate(request.requestedAt)}',
                          ].join(' · '),
                          style: context.text.bodySmall,
                        ),
                      ],
                    ),
                  ),
                  OutlinedButton.icon(
                    style: OutlinedButton.styleFrom(
                        foregroundColor: p.danger,
                        side: BorderSide(color: p.danger.withValues(alpha: .4))),
                    onPressed: () => onDelete(request),
                    icon: const Icon(Icons.person_remove_outlined, size: 18),
                    label: const Text('تنفيذ الحذف'),
                  ),
                ],
              ),
            ),
        ],
      ),
    );
  }
}
