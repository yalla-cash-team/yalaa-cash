import 'dart:typed_data';

import 'package:yalla_cash_core/src/core/failure.dart';
import 'package:yalla_cash_core/src/domain/yalla_cash_repository.dart';
import 'package:yalla_cash_core/src/store_offers.dart';

/// Typed access to the platform-expansion endpoints: admin staff and audit,
/// CRM, finance, campaigns, merchant teams and customer engagement.
///
/// Every figure comes from the server as stored; nothing here recalculates
/// commissions, points or settlement amounts.
class PlatformApi {
  const PlatformApi(this.repository);

  final YallaCashRepository repository;

  Future<Map<String, Object?>> _get(String path,
          [Map<String, Object?>? q]) async =>
      jsonMap(await repository.platformRequest('GET', path, query: _clean(q)));

  Future<Map<String, Object?>> _send(
    String method,
    String path, [
    Map<String, Object?>? body,
  ]) async =>
      jsonMap(await repository.platformRequest(method, path, body: body));

  static Map<String, Object?>? _clean(Map<String, Object?>? q) => q == null
      ? null
      : {
          for (final e in q.entries)
            if (e.value != null && e.value != '') e.key: e.value,
        };

  static String? _iso(DateTime? d) => d?.toUtc().toIso8601String();

  // ---- admin access, staff, audit ----

  Future<AdminAccess> adminMe() async =>
      AdminAccess.fromJson(await _get('/admin/me'));

  Future<StaffCatalog> staffCatalog() async =>
      StaffCatalog.fromJson(await _get('/admin/staff/catalog'));

  Future<List<StaffMember>> staff() async {
    final raw = await repository.platformRequest('GET', '/admin/staff');
    return [
      for (final i in jsonList(raw is Map ? raw['items'] : raw))
        StaffMember.fromJson(jsonMap(i))
    ];
  }

  Future<StaffMember> createStaff({
    required String email,
    required String password,
    required String displayName,
    required String staffRole,
  }) async =>
      StaffMember.fromJson(await _send('POST', '/admin/staff', {
        'email': email,
        'password': password,
        'displayName': displayName,
        'staffRole': staffRole,
      }));

  Future<StaffMember> updateStaff(
    String userId, {
    String? displayName,
    String? staffRole,
    List<String>? extraPermissions,
    bool? isActive,
    String? reason,
  }) async =>
      StaffMember.fromJson(await _send('PATCH', '/admin/staff/$userId', {
        if (displayName != null) 'displayName': displayName,
        if (staffRole != null) 'staffRole': staffRole,
        if (extraPermissions != null) 'extraPermissions': extraPermissions,
        if (isActive != null) 'isActive': isActive,
        if (reason != null && reason.isNotEmpty) 'reason': reason,
      }));

  Future<void> resetStaffPassword(String userId, String password,
      {String? reason}) async {
    await repository
        .platformRequest('POST', '/admin/staff/$userId/password', body: {
      'password': password,
      if (reason != null && reason.isNotEmpty) 'reason': reason,
    });
  }

  Future<PlatformPage<AuditLogEntry>> auditLogs({
    String? action,
    String? entityType,
    String? result,
    DateTime? from,
    DateTime? to,
    int page = 1,
    int pageSize = 50,
  }) async =>
      PlatformPage.fromJson(
        await _get('/admin/audit-logs', {
          'action': action,
          'entityType': entityType,
          'result': result,
          'from': _iso(from),
          'to': _iso(to),
          'page': page,
          'pageSize': pageSize,
        }),
        AuditLogEntry.fromJson,
      );

  // ---- CRM ----

  Future<CrmSegments> crmSegments() async =>
      CrmSegments.fromJson(await _get('/admin/crm/segments'));

  Future<PlatformPage<CrmCustomer>> crmCustomers({
    String? segment,
    String? q,
    String? governorateId,
    String? authMethod,
    String sort = 'createdAt',
    bool ascending = false,
    int page = 1,
    int pageSize = 25,
  }) async =>
      PlatformPage.fromJson(
        await _get('/admin/crm/customers', {
          'segment': segment,
          'q': q?.trim(),
          'governorateId': governorateId,
          'authMethod': authMethod,
          'sort': sort,
          'order': ascending ? 'asc' : 'desc',
          'page': page,
          'pageSize': pageSize,
        }),
        CrmCustomer.fromJson,
      );

  Future<List<DuplicateGroup>> crmDuplicates() async => [
        for (final i
            in jsonList((await _get('/admin/crm/duplicates'))['items']))
          DuplicateGroup.fromJson(jsonMap(i)),
      ];

  Future<List<CustomerNote>> customerNotes(String customerId) async => [
        for (final i in jsonList(
            (await _get('/admin/customers/$customerId/notes'))['items']))
          CustomerNote.fromJson(jsonMap(i)),
      ];

  Future<CustomerNote> addCustomerNote(String customerId, String body) async =>
      CustomerNote.fromJson(await _send(
          'POST', '/admin/customers/$customerId/notes', {'body': body}));

  Future<void> deleteCustomerNote(String customerId, String noteId) async {
    await repository.platformRequest(
        'DELETE', '/admin/customers/$customerId/notes/$noteId');
  }

  Future<InsightThresholds> insightSettings() async =>
      InsightThresholds.fromJson(await _get('/admin/insights/settings'));

  Future<InsightThresholds> updateInsightSettings(
          InsightThresholds value) async =>
      InsightThresholds.fromJson(
          await _send('PATCH', '/admin/insights/settings', value.toJson()));

  // ---- finance ----

  Map<String, Object?> _range(DateTime? from, DateTime? to) =>
      {'from': _iso(from), 'to': _iso(to)};

  Future<FinanceSummary> financeSummary({DateTime? from, DateTime? to}) async =>
      FinanceSummary.fromJson(
          await _get('/admin/finance/summary', _range(from, to)));

  Future<List<FinancePoint>> financeTimeseries({
    required DateTime from,
    required DateTime to,
    bool weekly = false,
  }) async =>
      [
        for (final i in jsonList((await _get('/admin/finance/timeseries', {
          ..._range(from, to),
          'granularity': weekly ? 'week' : 'day',
        }))['items']))
          FinancePoint.fromJson(jsonMap(i)),
      ];

  Future<List<StoreFinanceRow>> financeStores(
          {DateTime? from, DateTime? to}) async =>
      [
        for (final i in jsonList(
            (await _get('/admin/finance/stores', _range(from, to)))['items']))
          StoreFinanceRow.fromJson(jsonMap(i)),
      ];

  Future<MonthlyComparison> financeMonthly({int months = 6}) async =>
      MonthlyComparison.fromJson(
          await _get('/admin/finance/stores/monthly', {'months': months}));

  Future<SettlementsReport> financeSettlements({
    String? status,
    DateTime? from,
    DateTime? to,
    int page = 1,
  }) async =>
      SettlementsReport.fromJson(await _get('/admin/finance/settlements', {
        'status': status,
        ..._range(from, to),
        'page': page,
      }));

  Future<Reconciliation> reconciliation() async =>
      Reconciliation.fromJson(await _get('/admin/finance/reconciliation'));

  Future<AlertsPage> financialAlerts(
          {String? status,
          String? kind,
          int page = 1,
          int pageSize = 50}) async =>
      AlertsPage.fromJson(await _get('/admin/finance/alerts', {
        'status': status,
        'kind': kind,
        'page': page,
        'pageSize': pageSize,
      }));

  Future<AlertScanResult> scanAlerts() async => AlertScanResult.fromJson(
      await _send('POST', '/admin/finance/alerts/scan'));

  Future<void> reviewAlert(String alertId, String status,
      {String? note}) async {
    await repository
        .platformRequest('PATCH', '/admin/finance/alerts/$alertId', body: {
      'status': status,
      if (note != null && note.trim().isNotEmpty) 'note': note.trim(),
    });
  }

  /// [report]: daily, weekly, stores, monthly, settlements, transactions or
  /// alerts. Returns the XLSX bytes and a suggested file name.
  Future<DownloadedFile> financeExport(String report,
      {DateTime? from, DateTime? to}) async {
    final file = await repository.platformDownload('/admin/finance/export',
        query: _clean({
          'report': report,
          ..._range(from, to),
        }));
    return file.named('yalla-cash-$report-${_stamp(from)}-${_stamp(to)}.xlsx');
  }

  static String _stamp(DateTime? d) {
    if (d == null) return 'all';
    final l = d.toLocal();
    return '${l.year}${l.month.toString().padLeft(2, '0')}${l.day.toString().padLeft(2, '0')}';
  }

  // ---- campaigns ----

  Future<CampaignPreview> previewCampaign(CampaignAudience audience) async =>
      CampaignPreview.fromJson(await _send(
          'POST', '/admin/campaigns/preview', {'audience': audience.toJson()}));

  Future<Campaign> createCampaign({
    required CampaignAudience audience,
    required String title,
    required String body,
    required String idempotencyKey,
    DateTime? scheduledAt,
  }) async =>
      Campaign.fromJson(await _send('POST', '/admin/campaigns', {
        'audience': audience.toJson(),
        'title': title,
        'body': body,
        'idempotencyKey': idempotencyKey,
        if (scheduledAt != null) 'scheduledAt': _iso(scheduledAt),
      }));

  Future<PlatformPage<Campaign>> campaigns(
          {String? status, int page = 1, int pageSize = 25}) async =>
      PlatformPage.fromJson(
        await _get('/admin/campaigns',
            {'status': status, 'page': page, 'pageSize': pageSize}),
        Campaign.fromJson,
      );

  Future<Campaign> campaign(String id) async =>
      Campaign.fromJson(await _get('/admin/campaigns/$id'));

  Future<Campaign> cancelCampaign(String id) async =>
      Campaign.fromJson(await _send('POST', '/admin/campaigns/$id/cancel'));

  // ---- merchant teams (admin) ----

  Future<CreatedTeamAccount> adminCreateMerchantAccount({
    required String storeId,
    required String displayLabel,
    required String email,
    required String role,
    String? password,
  }) async =>
      CreatedTeamAccount.fromJson(
          await _send('POST', '/admin/merchant-accounts/team', {
        'storeId': storeId,
        'displayLabel': displayLabel,
        'email': email,
        'role': role.toUpperCase(),
        if (password != null && password.isNotEmpty) 'password': password,
      }));

  Future<TeamAccount> adminUpdateMerchantAccount(
    String accountId, {
    String? displayLabel,
    bool? isActive,
    String? role,
    String? reason,
  }) async =>
      TeamAccount.fromJson(
          await _send('PATCH', '/admin/merchant-accounts/$accountId', {
        if (displayLabel != null) 'displayLabel': displayLabel,
        if (isActive != null) 'isActive': isActive,
        if (role != null) 'role': role.toUpperCase(),
        if (reason != null && reason.isNotEmpty) 'reason': reason,
      }));

  Future<String> adminResetMerchantPassword(String accountId) async =>
      jsonString(
          (await _send('POST', '/admin/merchant-accounts/$accountId/password'))[
              'temporaryPassword']);

  Future<List<SettlementRequest>> adminSettlementRequests(
          {String? status}) async =>
      [
        for (final i in jsonList((await _get(
            '/admin/settlement-requests', {'status': status}))['items']))
          SettlementRequest.fromJson(jsonMap(i)),
      ];

  Future<SettlementRequest> answerSettlementRequest(String requestId,
          {required bool resolved, String? adminNote}) async =>
      SettlementRequest.fromJson(
          await _send('PATCH', '/admin/settlement-requests/$requestId', {
        'status': resolved ? 'RESOLVED' : 'DECLINED',
        if (adminNote != null && adminNote.trim().isNotEmpty)
          'adminNote': adminNote.trim(),
      }));

  // ---- merchant teams (merchant app) ----

  Future<List<TeamAccount>> team() async => [
        for (final i in jsonList((await _get('/merchant/team'))['items']))
          TeamAccount.fromJson(jsonMap(i)),
      ];

  Future<CreatedTeamAccount> addTeamMember({
    required String displayLabel,
    required String email,
    required String role,
    String? password,
  }) async =>
      CreatedTeamAccount.fromJson(await _send('POST', '/merchant/team', {
        'displayLabel': displayLabel,
        'email': email,
        'role': role.toUpperCase(),
        if (password != null && password.isNotEmpty) 'password': password,
      }));

  Future<TeamAccount> updateTeamMember(String accountId,
          {String? displayLabel, bool? isActive, String? role}) async =>
      TeamAccount.fromJson(await _send('PATCH', '/merchant/team/$accountId', {
        if (displayLabel != null) 'displayLabel': displayLabel,
        if (isActive != null) 'isActive': isActive,
        if (role != null) 'role': role.toUpperCase(),
      }));

  Future<String> resetTeamMemberPassword(String accountId) async =>
      jsonString((await _send(
          'POST', '/merchant/team/$accountId/password'))['temporaryPassword']);

  Future<TeamReport> teamReport(
          {required DateTime from, required DateTime to}) async =>
      TeamReport.fromJson(
          await _get('/merchant/team/report', _range(from, to)));

  /// Owner only: one store account's sales this month that no completed
  /// settlement covers yet.
  Future<AccountOpenTransactions> accountOpenTransactions(
          String accountId) async =>
      AccountOpenTransactions.fromJson(
          await _get('/merchant/team/$accountId/open-transactions'));

  Future<MerchantSettlements> merchantSettlements() async =>
      MerchantSettlements.fromJson(await _get('/merchant/settlements'));

  Future<DownloadedFile> settlementStatement(String settlementId) async =>
      (await repository.platformDownload(
              '/merchant/settlements/$settlementId/statement'))
          .named('yalla-cash-settlement-$settlementId.xlsx');

  Future<DownloadedFile> exportMerchantTransactions(
          {required DateTime from, required DateTime to}) async =>
      (await repository.platformDownload('/merchant/transactions/export',
              query: _range(from, to)))
          .named('yalla-cash-transactions-${_stamp(from)}-${_stamp(to)}.xlsx');

  Future<SettlementRequest> requestSettlement({String? note}) async =>
      SettlementRequest.fromJson(
          await _send('POST', '/merchant/settlement-requests', {
        if (note != null && note.trim().isNotEmpty) 'note': note.trim(),
      }));

  Future<List<SettlementRequest>> mySettlementRequests() async => [
        for (final i
            in jsonList((await _get('/merchant/settlement-requests'))['items']))
          SettlementRequest.fromJson(jsonMap(i)),
      ];

  Future<MerchantInbox> merchantInbox() async =>
      MerchantInbox.fromJson(await _get('/merchant/notifications'));

  Future<int> markMerchantNotificationRead(String id) async => jsonInt(
      (await _send('POST', '/merchant/notifications/$id/read'))['unreadCount']);

  // ---- engagement ----

  /// Public. Older servers without the endpoint mean "everything off".
  Future<FeatureFlags> features() async {
    try {
      return FeatureFlags.fromJson(
          jsonMap(await repository.platformRequest('GET', '/app/features')));
    } on YallaCashFailure catch (e) {
      if (isPlatformUnavailable(e)) return const FeatureFlags();
      rethrow;
    }
  }

  Future<FeatureFlags> adminFeatures() async =>
      FeatureFlags.fromJson(await _get('/admin/features'));

  Future<FeatureFlags> setFeatures(Map<String, bool> changes,
          {String? reason}) async =>
      FeatureFlags.fromJson(await _send('PATCH', '/admin/features', {
        ...changes,
        if (reason != null && reason.isNotEmpty) 'reason': reason,
      }));

  Future<AnalyticsSummary> analyticsSummary(
          {required DateTime from, required DateTime to}) async =>
      AnalyticsSummary.fromJson(
          await _get('/admin/analytics/summary', _range(from, to)));

  Future<List<StoreRatingRow>> adminRatings() async => [
        for (final i in jsonList((await _get('/admin/ratings'))['items']))
          StoreRatingRow.fromJson(jsonMap(i)),
      ];

  Future<List<String>> setOfferAudience(
          String offerId, List<String> segments) async =>
      [
        for (final s in jsonList((await _send(
            'PUT',
            '/admin/offers/$offerId/audience',
            {'segments': segments}))['audienceSegments']))
          if (s is String) s,
      ];

  /// Returns how many events the server kept (0 when analytics is off).
  Future<int> sendEvents({
    required String sessionId,
    required List<AppEvent> events,
    String? appVersion,
    String? platform,
  }) async {
    final res = await _send('POST', '/customer/events', {
      'sessionId': sessionId,
      if (appVersion != null) 'appVersion': appVersion,
      if (platform != null) 'platform': platform,
      'events': [for (final e in events) e.toJson()],
    });
    return jsonInt(res['accepted']);
  }

  Future<StoreRatingInfo> storeRating(String storeId) async =>
      StoreRatingInfo.fromJson(await _get('/customer/stores/$storeId/rating'));

  Future<StoreRatingInfo> rateStore(String storeId, int rating) async =>
      StoreRatingInfo.fromJson(await _send(
          'PUT', '/customer/stores/$storeId/rating', {'rating': rating}));

  Future<ForYouOffers> forYou() async {
    final json = await _get('/customer/offers/for-you');
    return ForYouOffers(
      enabled: json['enabled'] == true,
      items: [
        for (final i in jsonList(json['items']))
          ForYouOffer(
            offer: StoreOffer.fromJson(jsonMap(i),
                resolveUrl: repository.platformMediaUrl),
            storeName: jsonString(jsonMap(i)['storeName']),
            reason: jsonString(jsonMap(i)['reason']),
          ),
      ],
    );
  }
}

/// A 404 (older server without the route) or 501 (demo repository).
bool isPlatformUnavailable(Object error) =>
    error is YallaCashFailure &&
    (error.statusCode == 404 || error.statusCode == 501);

bool isForbidden(Object error) =>
    error is YallaCashFailure && error.statusCode == 403;

// ---- JSON helpers (lenient: numbers may arrive as strings) ----

Map<String, Object?> jsonMap(Object? v) =>
    v is Map ? v.map((k, value) => MapEntry('$k', value)) : <String, Object?>{};

List<Object?> jsonList(Object? v) => v is List ? v : const [];

String jsonString(Object? v) => v == null ? '' : '$v';

String? jsonStringOrNull(Object? v) => v == null ? null : '$v';

int jsonInt(Object? v) {
  if (v is int) return v;
  if (v is num) return v.round();
  if (v is String) return int.tryParse(v) ?? double.tryParse(v)?.round() ?? 0;
  return 0;
}

int? jsonIntOrNull(Object? v) => v == null ? null : jsonInt(v);

double? jsonDoubleOrNull(Object? v) {
  if (v is num) return v.toDouble();
  if (v is String) return double.tryParse(v);
  return null;
}

DateTime? jsonDate(Object? v) =>
    v is String && v.isNotEmpty ? DateTime.tryParse(v)?.toLocal() : null;

List<String> jsonStrings(Object? v) => [
      for (final s in jsonList(v))
        if (s != null) '$s'
    ];

/// Downloaded file bytes (XLSX reports). Never written to disk by core.
class DownloadedFile {
  const DownloadedFile(
      {required this.bytes,
      required this.contentType,
      this.fileName = 'download'});

  final Uint8List bytes;
  final String contentType;
  final String fileName;

  DownloadedFile named(String name) =>
      DownloadedFile(bytes: bytes, contentType: contentType, fileName: name);
}

class PlatformPage<T> {
  const PlatformPage(
      {required this.total,
      required this.page,
      required this.pageSize,
      required this.items});

  factory PlatformPage.fromJson(
      Map<String, Object?> json, T Function(Map<String, Object?>) item) {
    final items = [for (final i in jsonList(json['items'])) item(jsonMap(i))];
    return PlatformPage(
      total: jsonInt(json['total'] ?? items.length),
      page: jsonInt(json['page'] ?? 1),
      pageSize: jsonInt(json['pageSize'] ?? items.length),
      items: items,
    );
  }

  final int total;
  final int page;
  final int pageSize;
  final List<T> items;

  int get pageCount => pageSize <= 0
      ? 1
      : ((total + pageSize - 1) ~/ pageSize).clamp(1, 1 << 30);
}

// ---- admin access ----

abstract final class AdminPermissions {
  static const dashboardView = 'dashboard.view';
  static const customersView = 'customers.view';
  static const customersNotes = 'customers.notes';
  static const customersPoints = 'customers.points';
  static const customersDelete = 'customers.delete';
  static const requestsView = 'requests.view';
  static const requestsManage = 'requests.manage';
  static const storesView = 'stores.view';
  static const storesManage = 'stores.manage';
  static const contentManage = 'content.manage';
  static const notificationsView = 'notifications.view';
  static const notificationsSend = 'notifications.send';
  static const financeView = 'finance.view';
  static const financeSettle = 'finance.settle';
  static const financeReview = 'finance.review';
  static const settingsManage = 'settings.manage';
  static const auditView = 'audit.view';
  static const staffManage = 'staff.manage';

  static const all = [
    dashboardView,
    customersView,
    customersNotes,
    customersPoints,
    customersDelete,
    requestsView,
    requestsManage,
    storesView,
    storesManage,
    contentManage,
    notificationsView,
    notificationsSend,
    financeView,
    financeSettle,
    financeReview,
    settingsManage,
    auditView,
    staffManage,
  ];
}

class AdminAccess {
  const AdminAccess({
    required this.userId,
    required this.displayName,
    required this.staffRole,
    required this.roleLabel,
    required this.permissions,
    this.email,
    this.isOwner = false,
  });

  factory AdminAccess.fromJson(Map<String, Object?> json) => AdminAccess(
        userId: jsonString(json['userId']),
        displayName: jsonString(json['displayName']),
        email: jsonStringOrNull(json['email']),
        staffRole: jsonString(json['staffRole']),
        roleLabel: jsonString(json['roleLabel']),
        permissions: jsonStrings(json['permissions']).toSet(),
        isOwner: json['isOwner'] == true,
      );

  /// Used with a server that predates staff roles: every admin route there
  /// is open to every admin, exactly as before.
  static const legacy = AdminAccess(
    userId: '',
    displayName: '',
    staffRole: 'SUPER_ADMIN',
    roleLabel: 'مدير عام',
    permissions: {...AdminPermissions.all},
  );

  final String userId;
  final String displayName;
  final String? email;
  final String staffRole;
  final String roleLabel;
  final Set<String> permissions;
  final bool isOwner;

  bool get isSuperAdmin => staffRole == 'SUPER_ADMIN';
  bool can(String permission) => permissions.contains(permission);
  bool canAny(Iterable<String> list) => list.any(permissions.contains);
}

class StaffRoleOption {
  const StaffRoleOption(
      {required this.key, required this.label, required this.permissions});
  final String key;
  final String label;
  final List<String> permissions;
}

class PermissionOption {
  const PermissionOption({required this.key, required this.label});
  final String key;
  final String label;
}

class StaffCatalog {
  const StaffCatalog({required this.roles, required this.permissions});

  factory StaffCatalog.fromJson(Map<String, Object?> json) => StaffCatalog(
        roles: [
          for (final r in jsonList(json['roles']).map(jsonMap))
            StaffRoleOption(
              key: jsonString(r['key']),
              label: jsonString(r['label']),
              permissions: jsonStrings(r['permissions']),
            ),
        ],
        permissions: [
          for (final p in jsonList(json['permissions']).map(jsonMap))
            PermissionOption(
                key: jsonString(p['key']), label: jsonString(p['label'])),
        ],
      );

  final List<StaffRoleOption> roles;
  final List<PermissionOption> permissions;

  String permissionLabel(String key) =>
      permissions.where((p) => p.key == key).map((p) => p.label).firstOrNull ??
      key;
  String roleLabel(String key) =>
      roles.where((r) => r.key == key).map((r) => r.label).firstOrNull ?? key;
}

class StaffMember {
  const StaffMember({
    required this.id,
    required this.displayName,
    required this.staffRole,
    required this.roleLabel,
    required this.permissions,
    required this.extraPermissions,
    required this.isActive,
    required this.isOwner,
    this.email,
    this.createdAt,
  });

  factory StaffMember.fromJson(Map<String, Object?> json) => StaffMember(
        id: jsonString(json['id']),
        email: jsonStringOrNull(json['email']),
        displayName: jsonString(json['displayName']),
        staffRole: jsonString(json['staffRole']),
        roleLabel: jsonString(json['roleLabel']),
        permissions: jsonStrings(json['permissions']),
        extraPermissions: jsonStrings(json['extraPermissions']),
        isActive: json['isActive'] != false,
        isOwner: json['isOwner'] == true,
        createdAt: jsonDate(json['createdAt']),
      );

  final String id;
  final String? email;
  final String displayName;
  final String staffRole;
  final String roleLabel;
  final List<String> permissions;
  final List<String> extraPermissions;
  final bool isActive;
  final bool isOwner;
  final DateTime? createdAt;
}

class AuditLogEntry {
  const AuditLogEntry({
    required this.id,
    required this.actorName,
    required this.actorRole,
    required this.action,
    required this.result,
    required this.method,
    required this.path,
    required this.createdAt,
    this.entityType,
    this.entityId,
    this.before,
    this.after,
    this.input,
    this.reason,
    this.statusCode,
  });

  factory AuditLogEntry.fromJson(Map<String, Object?> json) => AuditLogEntry(
        id: jsonString(json['id']),
        actorName: jsonString(json['actorName']),
        actorRole: jsonString(json['actorRole']),
        action: jsonString(json['action']),
        entityType: jsonStringOrNull(json['entityType']),
        entityId: jsonStringOrNull(json['entityId']),
        before: json['before'],
        after: json['after'],
        input: json['input'],
        reason: jsonStringOrNull(json['reason']),
        result: jsonString(json['result']),
        statusCode: jsonIntOrNull(json['statusCode']),
        method: jsonString(json['method']),
        path: jsonString(json['path']),
        createdAt: jsonDate(json['createdAt']) ??
            DateTime.fromMillisecondsSinceEpoch(0),
      );

  final String id;
  final String actorName;
  final String actorRole;
  final String action;
  final String? entityType;
  final String? entityId;
  final Object? before;
  final Object? after;
  final Object? input;
  final String? reason;
  final String result;
  final int? statusCode;
  final String method;
  final String path;
  final DateTime createdAt;
}

// ---- CRM ----

/// Segment keys shared by CRM, campaigns and offer audiences.
abstract final class CrmSegment {
  static const never = 'never';
  static const low = 'low';
  static const high = 'high';
  static const declining = 'declining';
  static const all = [never, low, high, declining];

  static String label(String key) => switch (key) {
        never => 'لم يشترِ أبداً',
        low => 'شراء منخفض',
        high => 'شراء مرتفع',
        declining => 'نشاط متراجع',
        _ => key,
      };
}

class InsightThresholds {
  const InsightThresholds({
    this.evaluationDays = 90,
    this.highFrequencyMinPurchases = 4,
    this.declineMinPreviousPurchases = 2,
    this.declineDropPercent = 50,
    this.duplicateWindowMinutes = 10,
    this.largePurchaseSyp,
    this.burstCount = 5,
    this.burstWindowMinutes = 60,
    this.conversionWindowDays = 7,
  });

  factory InsightThresholds.fromJson(Map<String, Object?> json) =>
      InsightThresholds(
        evaluationDays: jsonInt(json['evaluationDays']),
        highFrequencyMinPurchases: jsonInt(json['highFrequencyMinPurchases']),
        declineMinPreviousPurchases:
            jsonInt(json['declineMinPreviousPurchases']),
        declineDropPercent: jsonInt(json['declineDropPercent']),
        duplicateWindowMinutes: jsonInt(json['duplicateWindowMinutes']),
        largePurchaseSyp: jsonIntOrNull(json['largePurchaseSyp']),
        burstCount: jsonInt(json['burstCount']),
        burstWindowMinutes: jsonInt(json['burstWindowMinutes']),
        conversionWindowDays: jsonInt(json['conversionWindowDays']),
      );

  final int evaluationDays;
  final int highFrequencyMinPurchases;
  final int declineMinPreviousPurchases;
  final int declineDropPercent;
  final int duplicateWindowMinutes;

  /// Null: the large purchase alert is off.
  final int? largePurchaseSyp;
  final int burstCount;
  final int burstWindowMinutes;
  final int conversionWindowDays;

  Map<String, Object?> toJson() => {
        'evaluationDays': evaluationDays,
        'highFrequencyMinPurchases': highFrequencyMinPurchases,
        'declineMinPreviousPurchases': declineMinPreviousPurchases,
        'declineDropPercent': declineDropPercent,
        'duplicateWindowMinutes': duplicateWindowMinutes,
        'largePurchaseSyp': largePurchaseSyp,
        'burstCount': burstCount,
        'burstWindowMinutes': burstWindowMinutes,
        'conversionWindowDays': conversionWindowDays,
      };
}

class SegmentSummary {
  const SegmentSummary({
    required this.key,
    required this.count,
    required this.purchaseCount,
    required this.purchaseAmountSyp,
    required this.lifetimePurchaseCount,
    required this.lifetimeAmountSyp,
  });

  factory SegmentSummary.fromJson(String key, Map<String, Object?> json) =>
      SegmentSummary(
        key: key,
        count: jsonInt(json['count']),
        purchaseCount: jsonInt(json['purchaseCount']),
        purchaseAmountSyp: jsonInt(json['purchaseAmountSyp']),
        lifetimePurchaseCount: jsonInt(json['lifetimePurchaseCount']),
        lifetimeAmountSyp: jsonInt(json['lifetimeAmountSyp']),
      );

  final String key;
  final int count;
  final int purchaseCount;
  final int purchaseAmountSyp;
  final int lifetimePurchaseCount;
  final int lifetimeAmountSyp;
}

class CrmSegments {
  const CrmSegments({
    required this.thresholds,
    required this.totalCustomers,
    required this.segments,
    required this.declining,
    this.from,
    this.to,
  });

  factory CrmSegments.fromJson(Map<String, Object?> json) {
    final period = jsonMap(json['period']);
    return CrmSegments(
      thresholds: InsightThresholds.fromJson(jsonMap(json['thresholds'])),
      from: jsonDate(period['from']),
      to: jsonDate(period['to']),
      totalCustomers: jsonInt(json['totalCustomers']),
      segments: [
        for (final s in jsonList(json['segments']).map(jsonMap))
          SegmentSummary.fromJson(jsonString(s['key']), s),
      ],
      declining: SegmentSummary.fromJson(
          CrmSegment.declining, jsonMap(json['declining'])),
    );
  }

  final InsightThresholds thresholds;
  final DateTime? from;
  final DateTime? to;
  final int totalCustomers;
  final List<SegmentSummary> segments;
  final SegmentSummary declining;

  List<SegmentSummary> get withDeclining => [...segments, declining];
}

class CrmCustomer {
  const CrmCustomer({
    required this.id,
    required this.name,
    required this.authMethod,
    required this.governorate,
    required this.pointsBalance,
    required this.totalCount,
    required this.totalAmountSyp,
    required this.currentCount,
    required this.currentAmountSyp,
    required this.previousCount,
    required this.segment,
    required this.declining,
    this.phone,
    this.createdAt,
    this.lastPurchaseAt,
  });

  factory CrmCustomer.fromJson(Map<String, Object?> json) => CrmCustomer(
        id: jsonString(json['id']),
        name: jsonString(json['name']),
        phone: jsonStringOrNull(json['phone']),
        authMethod: jsonString(json['authMethod']),
        governorate: jsonString(json['governorate']),
        createdAt: jsonDate(json['createdAt']),
        pointsBalance: jsonInt(json['pointsBalance']),
        totalCount: jsonInt(json['totalCount']),
        totalAmountSyp: jsonInt(json['totalAmountSyp']),
        currentCount: jsonInt(json['currentCount']),
        currentAmountSyp: jsonInt(json['currentAmountSyp']),
        previousCount: jsonInt(json['previousCount']),
        lastPurchaseAt: jsonDate(json['lastPurchaseAt']),
        segment: jsonString(json['segment']),
        declining: json['declining'] == true,
      );

  final String id;
  final String name;
  final String? phone;
  final String authMethod;
  final String governorate;
  final DateTime? createdAt;
  final int pointsBalance;
  final int totalCount;
  final int totalAmountSyp;
  final int currentCount;
  final int currentAmountSyp;
  final int previousCount;
  final DateTime? lastPurchaseAt;
  final String segment;
  final bool declining;
}

class DuplicateCustomer {
  const DuplicateCustomer({
    required this.id,
    required this.name,
    required this.authMethod,
    required this.governorate,
    required this.pointsBalance,
    required this.purchaseCount,
    this.phone,
    this.email,
    this.createdAt,
  });

  factory DuplicateCustomer.fromJson(Map<String, Object?> json) =>
      DuplicateCustomer(
        id: jsonString(json['id']),
        name: jsonString(json['name']),
        phone: jsonStringOrNull(json['phone']),
        email: jsonStringOrNull(json['email']),
        authMethod: jsonString(json['authMethod']),
        governorate: jsonString(json['governorate']),
        createdAt: jsonDate(json['createdAt']),
        pointsBalance: jsonInt(json['pointsBalance']),
        purchaseCount: jsonInt(json['purchaseCount']),
      );

  final String id;
  final String name;
  final String? phone;
  final String? email;
  final String authMethod;
  final String governorate;
  final DateTime? createdAt;
  final int pointsBalance;
  final int purchaseCount;
}

class DuplicateGroup {
  const DuplicateGroup({required this.reason, required this.customers});

  factory DuplicateGroup.fromJson(Map<String, Object?> json) => DuplicateGroup(
        reason: jsonString(json['reason']),
        customers: [
          for (final c in jsonList(json['customers']))
            DuplicateCustomer.fromJson(jsonMap(c))
        ],
      );

  final String reason;
  final List<DuplicateCustomer> customers;

  String get reasonLabel => switch (reason) {
        'same_name_governorate' => 'الاسم والمحافظة نفسهما',
        'same_phone_digits' => 'آخر 9 أرقام من الهاتف نفسها',
        _ => reason,
      };
}

class CustomerNote {
  const CustomerNote(
      {required this.id,
      required this.authorName,
      required this.body,
      this.authorUserId,
      this.createdAt});

  factory CustomerNote.fromJson(Map<String, Object?> json) => CustomerNote(
        id: jsonString(json['id']),
        authorUserId: jsonStringOrNull(json['authorUserId']),
        authorName: jsonString(json['authorName']),
        body: jsonString(json['body']),
        createdAt: jsonDate(json['createdAt']),
      );

  final String id;
  final String? authorUserId;
  final String authorName;
  final String body;
  final DateTime? createdAt;
}

// ---- finance ----

class FinanceTotals {
  const FinanceTotals({
    this.transactionCount = 0,
    this.salesSyp = 0,
    this.commissionSyp = 0,
    this.customerRewardsSyp = 0,
    this.platformIncomeSyp = 0,
    this.pointsIssued = 0,
    this.settledCommissionSyp = 0,
    this.outstandingCommissionSyp = 0,
  });

  factory FinanceTotals.fromJson(Map<String, Object?> json) => FinanceTotals(
        transactionCount: jsonInt(json['transactionCount']),
        salesSyp: jsonInt(json['salesSyp']),
        commissionSyp: jsonInt(json['commissionSyp']),
        customerRewardsSyp: jsonInt(json['customerRewardsSyp']),
        platformIncomeSyp: jsonInt(json['platformIncomeSyp']),
        pointsIssued: jsonInt(json['pointsIssued']),
        settledCommissionSyp: jsonInt(json['settledCommissionSyp']),
        outstandingCommissionSyp: jsonInt(json['outstandingCommissionSyp']),
      );

  final int transactionCount;
  final int salesSyp;
  final int commissionSyp;
  final int customerRewardsSyp;
  final int platformIncomeSyp;
  final int pointsIssued;
  final int settledCommissionSyp;
  final int outstandingCommissionSyp;
}

class FinanceSummary {
  const FinanceSummary({
    required this.totals,
    required this.settlementsCompletedCount,
    required this.settlementsCompletedCommissionSyp,
    required this.settlementsCompletedSalesSyp,
    required this.outstandingReceivableSyp,
    this.from,
    this.to,
  });

  factory FinanceSummary.fromJson(Map<String, Object?> json) {
    final settled = jsonMap(json['settlementsCompletedInRange']);
    return FinanceSummary(
      from: jsonDate(json['from']),
      to: jsonDate(json['to']),
      totals: FinanceTotals.fromJson(json),
      settlementsCompletedCount: jsonInt(settled['count']),
      settlementsCompletedCommissionSyp: jsonInt(settled['commissionSyp']),
      settlementsCompletedSalesSyp: jsonInt(settled['salesSyp']),
      outstandingReceivableSyp: jsonInt(json['outstandingReceivableSyp']),
    );
  }

  final DateTime? from;
  final DateTime? to;
  final FinanceTotals totals;
  final int settlementsCompletedCount;
  final int settlementsCompletedCommissionSyp;
  final int settlementsCompletedSalesSyp;

  /// All-time commission still owed by stores (not limited to the range).
  final int outstandingReceivableSyp;
}

class FinancePoint {
  const FinancePoint({required this.date, required this.totals});

  factory FinancePoint.fromJson(Map<String, Object?> json) => FinancePoint(
      date: jsonString(json['date']), totals: FinanceTotals.fromJson(json));

  /// Local Damascus day or week start, `YYYY-MM-DD`.
  final String date;
  final FinanceTotals totals;
}

class StoreFinanceRow {
  const StoreFinanceRow({
    required this.rank,
    required this.storeId,
    required this.storeName,
    required this.isActive,
    required this.totals,
    required this.outstandingReceivableSyp,
  });

  factory StoreFinanceRow.fromJson(Map<String, Object?> json) =>
      StoreFinanceRow(
        rank: jsonInt(json['rank']),
        storeId: jsonString(json['storeId']),
        storeName: jsonString(json['storeName']),
        isActive: json['isActive'] != false,
        totals: FinanceTotals.fromJson(json),
        outstandingReceivableSyp: jsonInt(json['outstandingReceivableSyp']),
      );

  final int rank;
  final String storeId;
  final String storeName;
  final bool isActive;
  final FinanceTotals totals;
  final int outstandingReceivableSyp;
}

class MonthlyStoreRow {
  const MonthlyStoreRow(
      {required this.storeId, required this.storeName, required this.months});

  final String storeId;
  final String storeName;
  final Map<String, FinanceTotals> months;

  FinanceTotals month(String key) => months[key] ?? const FinanceTotals();
}

class MonthlyComparison {
  const MonthlyComparison({required this.months, required this.items});

  factory MonthlyComparison.fromJson(Map<String, Object?> json) =>
      MonthlyComparison(
        months: jsonStrings(json['months']),
        items: [
          for (final i in jsonList(json['items']).map(jsonMap))
            MonthlyStoreRow(
              storeId: jsonString(i['storeId']),
              storeName: jsonString(i['storeName']),
              months: {
                for (final e in jsonMap(i['months']).entries)
                  e.key: FinanceTotals.fromJson(jsonMap(e.value)),
              },
            ),
        ],
      );

  /// `YYYY-MM`, oldest first.
  final List<String> months;
  final List<MonthlyStoreRow> items;

  FinanceTotals total(String month) {
    var count = 0, sales = 0, commission = 0;
    for (final row in items) {
      final t = row.month(month);
      count += t.transactionCount;
      sales += t.salesSyp;
      commission += t.commissionSyp;
    }
    return FinanceTotals(
        transactionCount: count, salesSyp: sales, commissionSyp: commission);
  }
}

class SettlementRow {
  const SettlementRow({
    required this.id,
    required this.storeId,
    required this.storeName,
    required this.kind,
    required this.status,
    required this.transactionCount,
    required this.salesSyp,
    required this.commissionSyp,
    this.periodStart,
    this.periodEnd,
    this.settledAt,
  });

  factory SettlementRow.fromJson(Map<String, Object?> json) => SettlementRow(
        id: jsonString(json['id']),
        storeId: jsonString(json['storeId']),
        storeName: jsonString(json['storeName']),
        kind: jsonString(json['kind']).toUpperCase(),
        status: jsonString(json['status']).toUpperCase(),
        periodStart: jsonDate(json['periodStart']),
        periodEnd: jsonDate(json['periodEnd']),
        transactionCount: jsonInt(json['transactionCount']),
        salesSyp: jsonInt(json['salesSyp'] ?? json['totalSalesSyp']),
        commissionSyp:
            jsonInt(json['commissionSyp'] ?? json['commissionDueSyp']),
        settledAt: jsonDate(json['settledAt']),
      );

  final String id;
  final String storeId;
  final String storeName;
  final String kind;
  final String status;
  final DateTime? periodStart;
  final DateTime? periodEnd;
  final int transactionCount;
  final int salesSyp;
  final int commissionSyp;
  final DateTime? settledAt;

  bool get isSettled => status == 'SETTLED';
}

class OutstandingStore {
  const OutstandingStore(
      {required this.storeId,
      required this.storeName,
      required this.outstandingReceivableSyp});
  final String storeId;
  final String storeName;
  final int outstandingReceivableSyp;
}

class SettlementsReport {
  const SettlementsReport(
      {required this.total,
      required this.items,
      required this.outstandingByStore});

  factory SettlementsReport.fromJson(Map<String, Object?> json) =>
      SettlementsReport(
        total: jsonInt(json['total']),
        items: [
          for (final i in jsonList(json['items']))
            SettlementRow.fromJson(jsonMap(i))
        ],
        outstandingByStore: [
          for (final o in jsonList(json['outstandingByStore']).map(jsonMap))
            OutstandingStore(
              storeId: jsonString(o['storeId']),
              storeName: jsonString(o['storeName']),
              outstandingReceivableSyp: jsonInt(o['outstandingReceivableSyp']),
            ),
        ],
      );

  final int total;
  final List<SettlementRow> items;
  final List<OutstandingStore> outstandingByStore;
}

class ReconciliationIssue {
  const ReconciliationIssue({
    required this.kind,
    required this.details,
    this.customerId,
    this.storeId,
    this.settlementId,
    this.transactionIds = const [],
  });

  factory ReconciliationIssue.fromJson(Map<String, Object?> json) =>
      ReconciliationIssue(
        kind: jsonString(json['kind']),
        customerId: jsonStringOrNull(json['customerId']),
        storeId: jsonStringOrNull(json['storeId']),
        settlementId: jsonStringOrNull(json['settlementId']),
        transactionIds: jsonStrings(json['transactionIds']),
        details: jsonMap(json['details']),
      );

  final String kind;
  final String? customerId;
  final String? storeId;
  final String? settlementId;
  final List<String> transactionIds;
  final Map<String, Object?> details;
}

class Reconciliation {
  const Reconciliation({
    required this.transactionsChecked,
    required this.counts,
    required this.issues,
    required this.truncated,
    required this.totalIssues,
    this.checkedAt,
  });

  factory Reconciliation.fromJson(Map<String, Object?> json) => Reconciliation(
        checkedAt: jsonDate(json['checkedAt']),
        transactionsChecked: jsonInt(json['transactionsChecked']),
        counts: {
          'BALANCE_MISMATCH': jsonInt(json['customersWithBalanceMismatch']),
          'TRANSACTION_MISMATCH': jsonInt(json['transactionFormulaMismatches']),
          'LEDGER_MISMATCH': jsonInt(json['transactionLedgerMismatches']),
          'SETTLEMENT_MISMATCH': jsonInt(json['settlementMismatches']),
          'DOUBLE_SETTLED': jsonInt(json['doubleSettledStores']),
        },
        issues: [
          for (final i in jsonList(json['issues']))
            ReconciliationIssue.fromJson(jsonMap(i))
        ],
        truncated: json['truncated'] == true,
        totalIssues: jsonInt(json['totalIssues']),
      );

  final DateTime? checkedAt;
  final int transactionsChecked;
  final Map<String, int> counts;
  final List<ReconciliationIssue> issues;
  final bool truncated;
  final int totalIssues;

  bool get isClean => totalIssues == 0;
}

/// Arabic labels for reconciliation issues and review alerts.
String financeKindLabel(String kind) => switch (kind) {
      'BALANCE_MISMATCH' => 'رصيد العميل لا يطابق سجل النقاط',
      'TRANSACTION_MISMATCH' => 'عملية لا تطابق معادلة العمولة',
      'LEDGER_MISMATCH' => 'عملية دون قيد نقاط مطابق',
      'SETTLEMENT_MISMATCH' => 'تسوية لا تطابق عملياتها',
      'DOUBLE_SETTLED' => 'عمليات مغطاة بأكثر من تسوية',
      'DUPLICATE_PURCHASE' => 'عملية شراء مكررة محتملة',
      'LARGE_PURCHASE' => 'عملية شراء كبيرة',
      'PURCHASE_BURST' => 'عمليات متتالية كثيرة',
      _ => kind,
    };

class FinancialAlert {
  const FinancialAlert({
    required this.id,
    required this.kind,
    required this.severity,
    required this.status,
    required this.details,
    this.storeId,
    this.storeName,
    this.customerId,
    this.customerName,
    this.transactionIds = const [],
    this.detectedAt,
    this.reviewedAt,
    this.reviewNote,
  });

  factory FinancialAlert.fromJson(Map<String, Object?> json) => FinancialAlert(
        id: jsonString(json['id']),
        kind: jsonString(json['kind']),
        severity: jsonString(json['severity']),
        status: jsonString(json['status']),
        storeId: jsonStringOrNull(json['storeId']),
        storeName: jsonStringOrNull(json['storeName']),
        customerId: jsonStringOrNull(json['customerId']),
        customerName: jsonStringOrNull(json['customerName']),
        transactionIds: jsonStrings(json['transactionIds']),
        details: jsonMap(json['details']),
        detectedAt: jsonDate(json['detectedAt']),
        reviewedAt: jsonDate(json['reviewedAt']),
        reviewNote: jsonStringOrNull(json['reviewNote']),
      );

  final String id;
  final String kind;
  final String severity;
  final String status;
  final String? storeId;
  final String? storeName;
  final String? customerId;
  final String? customerName;
  final List<String> transactionIds;
  final Map<String, Object?> details;
  final DateTime? detectedAt;
  final DateTime? reviewedAt;
  final String? reviewNote;

  bool get isOpen => status == 'OPEN';
}

class AlertsPage {
  const AlertsPage({required this.page, required this.openByKind});

  factory AlertsPage.fromJson(Map<String, Object?> json) => AlertsPage(
        page: PlatformPage.fromJson(json, FinancialAlert.fromJson),
        openByKind: {
          for (final e in jsonMap(json['openByKind']).entries)
            e.key: jsonInt(e.value)
        },
      );

  final PlatformPage<FinancialAlert> page;
  final Map<String, int> openByKind;

  int get openTotal => openByKind.values.fold(0, (a, b) => a + b);
}

class AlertScanResult {
  const AlertScanResult({required this.findings, required this.newAlerts});

  factory AlertScanResult.fromJson(Map<String, Object?> json) =>
      AlertScanResult(
          findings: jsonInt(json['findings']),
          newAlerts: jsonInt(json['newAlerts']));

  final int findings;
  final int newAlerts;
}

// ---- campaigns ----

class CampaignAudience {
  const CampaignAudience(
      {this.kind = 'ALL',
      this.customerId,
      this.segments = const [],
      this.governorateId,
      this.cityId});

  const CampaignAudience.all({this.governorateId, this.cityId})
      : kind = 'ALL',
        customerId = null,
        segments = const [];

  const CampaignAudience.customer(String this.customerId)
      : kind = 'CUSTOMER',
        segments = const [],
        governorateId = null,
        cityId = null;

  const CampaignAudience.segments(this.segments,
      {this.governorateId, this.cityId})
      : kind = 'SEGMENTS',
        customerId = null;

  factory CampaignAudience.fromJson(Map<String, Object?> json) =>
      CampaignAudience(
        kind: json['kind'] == null ? 'ALL' : jsonString(json['kind']),
        customerId: jsonStringOrNull(json['customerId']),
        segments: jsonStrings(json['segments']),
        governorateId: jsonStringOrNull(json['governorateId']),
        cityId: jsonStringOrNull(json['cityId']),
      );

  final String kind;
  final String? customerId;
  final List<String> segments;
  final String? governorateId;
  final String? cityId;

  Map<String, Object?> toJson() => {
        'kind': kind,
        if (customerId != null) 'customerId': customerId,
        if (segments.isNotEmpty) 'segments': segments,
        if (governorateId != null) 'governorateId': governorateId,
        if (cityId != null) 'cityId': cityId,
      };
}

class CampaignPreview {
  const CampaignPreview(
      {required this.recipients,
      required this.withDevice,
      required this.label});

  factory CampaignPreview.fromJson(Map<String, Object?> json) =>
      CampaignPreview(
        recipients: jsonInt(json['recipients']),
        withDevice: jsonInt(json['withDevice']),
        label: jsonString(json['label']),
      );

  final int recipients;
  final int withDevice;
  final String label;
}

class CampaignConversion {
  const CampaignConversion({
    required this.windowDays,
    required this.method,
    required this.convertedCustomers,
    required this.purchases,
    required this.amountSyp,
    required this.recipientsWhoPurchased,
  });

  factory CampaignConversion.fromJson(Map<String, Object?> json) =>
      CampaignConversion(
        windowDays: jsonInt(json['windowDays']),
        method: jsonString(json['method']),
        convertedCustomers: jsonInt(json['convertedCustomers']),
        purchases: jsonInt(json['purchases']),
        amountSyp: jsonInt(json['amountSyp']),
        recipientsWhoPurchased: jsonInt(json['recipientsWhoPurchased']),
      );

  final int windowDays;
  final String method;
  final int convertedCustomers;
  final int purchases;
  final int amountSyp;
  final int recipientsWhoPurchased;
}

class Campaign {
  const Campaign({
    required this.id,
    required this.title,
    required this.body,
    required this.status,
    required this.audience,
    required this.audienceLabel,
    required this.recipientCount,
    required this.pushAccepted,
    required this.pushFailed,
    required this.delivered,
    required this.opened,
    required this.finished,
    this.createdAt,
    this.scheduledAt,
    this.sendStartedAt,
    this.completedAt,
    this.cancelledAt,
    this.errorMessage,
    this.openEvents,
    this.conversion,
  });

  factory Campaign.fromJson(Map<String, Object?> json) => Campaign(
        id: jsonString(json['id']),
        title: jsonString(json['title']),
        body: jsonString(json['body']),
        status: jsonString(json['status']),
        audience: CampaignAudience.fromJson(jsonMap(json['audience'])),
        audienceLabel: jsonString(json['audienceLabel']),
        createdAt: jsonDate(json['createdAt']),
        scheduledAt: jsonDate(json['scheduledAt']),
        sendStartedAt: jsonDate(json['sendStartedAt']),
        completedAt: jsonDate(json['completedAt']),
        cancelledAt: jsonDate(json['cancelledAt']),
        recipientCount: jsonInt(json['recipientCount']),
        pushAccepted: jsonInt(json['pushAccepted']),
        pushFailed: jsonInt(json['pushFailed']),
        errorMessage: jsonStringOrNull(json['errorMessage']),
        finished: json['finished'] == true,
        delivered: jsonInt(json['delivered']),
        opened: jsonInt(json['opened']),
        openEvents: jsonIntOrNull(json['openEvents']),
        conversion: json['conversion'] is Map
            ? CampaignConversion.fromJson(jsonMap(json['conversion']))
            : null,
      );

  final String id;
  final String title;
  final String body;
  final String status;
  final CampaignAudience audience;
  final String audienceLabel;
  final DateTime? createdAt;
  final DateTime? scheduledAt;
  final DateTime? sendStartedAt;
  final DateTime? completedAt;
  final DateTime? cancelledAt;
  final int recipientCount;
  final int pushAccepted;
  final int pushFailed;
  final String? errorMessage;
  final bool finished;

  /// Inbox rows created (one per recipient).
  final int delivered;

  /// Inbox rows the customer opened.
  final int opened;

  /// Push taps reported by newer apps (detail only).
  final int? openEvents;
  final CampaignConversion? conversion;

  bool get canCancel => status == 'SCHEDULED';

  String get statusLabel => campaignStatusLabel(status);
}

String campaignStatusLabel(String status) => switch (status) {
      'PENDING' => 'قيد الإرسال',
      'SENDING' => 'جارٍ الإرسال',
      'SCHEDULED' => 'مجدولة',
      'SENT' => 'أُرسلت',
      'PARTIAL' => 'أُرسلت جزئياً',
      'FAILED' => 'فشلت',
      'CANCELLED' => 'أُلغيت',
      _ => status,
    };

// ---- merchant teams ----

abstract final class MerchantTeamRole {
  static const owner = 'owner';
  static const cashier = 'cashier';
  static const employee = 'employee';

  static String label(String role) => switch (role.toLowerCase()) {
        owner => 'مالك',
        cashier => 'كاشير',
        employee => 'موظف',
        _ => role,
      };
}

class TeamAccount {
  const TeamAccount({
    required this.id,
    required this.storeId,
    required this.displayLabel,
    required this.role,
    required this.isActive,
    this.storeName,
    this.email,
    this.deviceCount = 0,
    this.createdAt,
  });

  factory TeamAccount.fromJson(Map<String, Object?> json) => TeamAccount(
        id: jsonString(json['id']),
        storeId: jsonString(json['storeId']),
        storeName: jsonStringOrNull(json['storeName']),
        email: jsonStringOrNull(json['email']),
        displayLabel: jsonString(json['displayLabel']),
        isActive: json['isActive'] != false,
        role: json['role'] == null
            ? MerchantTeamRole.owner
            : jsonString(json['role']).toLowerCase(),
        deviceCount: jsonInt(json['deviceCount']),
        createdAt: jsonDate(json['createdAt']),
      );

  final String id;
  final String storeId;
  final String? storeName;
  final String? email;
  final String displayLabel;
  final String role;
  final bool isActive;
  final int deviceCount;
  final DateTime? createdAt;

  bool get isOwner => role == MerchantTeamRole.owner;
}

class CreatedTeamAccount {
  const CreatedTeamAccount(
      {required this.account, required this.temporaryPassword});

  factory CreatedTeamAccount.fromJson(Map<String, Object?> json) =>
      CreatedTeamAccount(
        account: TeamAccount.fromJson(jsonMap(json['account'])),
        temporaryPassword: jsonString(json['temporaryPassword']),
      );

  final TeamAccount account;

  /// Shown once; never stored by the app.
  final String temporaryPassword;
}

class SalesTotals {
  const SalesTotals(
      {this.transactionCount = 0, this.salesSyp = 0, this.commissionSyp = 0});

  factory SalesTotals.fromJson(Map<String, Object?> json) => SalesTotals(
        transactionCount: jsonInt(json['transactionCount']),
        salesSyp: jsonInt(json['salesSyp']),
        commissionSyp: jsonInt(json['commissionSyp']),
      );

  final int transactionCount;
  final int salesSyp;
  final int commissionSyp;
}

class TeamReportRow {
  const TeamReportRow({
    required this.accountId,
    required this.displayLabel,
    required this.role,
    required this.isActive,
    required this.current,
    required this.previous,
  });

  factory TeamReportRow.fromJson(Map<String, Object?> json) => TeamReportRow(
        accountId: jsonString(json['accountId']),
        displayLabel: jsonString(json['displayLabel']),
        role: jsonString(json['role']).toLowerCase(),
        isActive: json['isActive'] != false,
        current: SalesTotals.fromJson(jsonMap(json['current'])),
        previous: SalesTotals.fromJson(jsonMap(json['previous'])),
      );

  final String accountId;
  final String displayLabel;
  final String role;
  final bool isActive;
  final SalesTotals current;
  final SalesTotals previous;
}

class TeamReport {
  const TeamReport({
    required this.items,
    required this.current,
    required this.previous,
    this.from,
    this.to,
    this.previousFrom,
    this.previousTo,
  });

  factory TeamReport.fromJson(Map<String, Object?> json) {
    final totals = jsonMap(json['totals']);
    return TeamReport(
      from: jsonDate(json['from']),
      to: jsonDate(json['to']),
      previousFrom: jsonDate(json['previousFrom']),
      previousTo: jsonDate(json['previousTo']),
      items: [
        for (final i in jsonList(json['items']))
          TeamReportRow.fromJson(jsonMap(i))
      ],
      current: SalesTotals.fromJson(jsonMap(totals['current'])),
      previous: SalesTotals.fromJson(jsonMap(totals['previous'])),
    );
  }

  final DateTime? from;
  final DateTime? to;
  final DateTime? previousFrom;
  final DateTime? previousTo;
  final List<TeamReportRow> items;
  final SalesTotals current;
  final SalesTotals previous;
}

class MerchantSettlements {
  const MerchantSettlements({
    required this.outstandingCount,
    required this.outstandingSalesSyp,
    required this.outstandingCommissionSyp,
    required this.items,
    this.outstandingSince,
    this.pendingRequestId,
    this.pendingRequestAt,
  });

  factory MerchantSettlements.fromJson(Map<String, Object?> json) {
    final o = jsonMap(json['outstanding']);
    final pending =
        json['pendingRequest'] is Map ? jsonMap(json['pendingRequest']) : null;
    return MerchantSettlements(
      outstandingSince: jsonDate(o['since']),
      outstandingCount: jsonInt(o['transactionCount']),
      outstandingSalesSyp: jsonInt(o['salesSyp']),
      outstandingCommissionSyp: jsonInt(o['commissionSyp']),
      pendingRequestId: pending == null ? null : jsonString(pending['id']),
      pendingRequestAt: pending == null ? null : jsonDate(pending['createdAt']),
      items: [
        for (final i in jsonList(json['items']))
          SettlementRow.fromJson(jsonMap(i))
      ],
    );
  }

  final DateTime? outstandingSince;
  final int outstandingCount;
  final int outstandingSalesSyp;
  final int outstandingCommissionSyp;
  final String? pendingRequestId;
  final DateTime? pendingRequestAt;
  final List<SettlementRow> items;
}

class SettlementRequest {
  const SettlementRequest({
    required this.id,
    required this.storeId,
    required this.status,
    required this.outstandingCount,
    required this.outstandingSalesSyp,
    required this.outstandingCommissionSyp,
    this.note,
    this.adminNote,
    this.settlementId,
    this.handledAt,
    this.createdAt,
    this.storeName,
    this.requestedByLabel,
  });

  factory SettlementRequest.fromJson(Map<String, Object?> json) =>
      SettlementRequest(
        id: jsonString(json['id']),
        storeId: jsonString(json['storeId']),
        status: jsonString(json['status']).toLowerCase(),
        note: jsonStringOrNull(json['note']),
        adminNote: jsonStringOrNull(json['adminNote']),
        outstandingCount: jsonInt(json['outstandingCountAtRequest']),
        outstandingSalesSyp: jsonInt(json['outstandingSalesSypAtRequest']),
        outstandingCommissionSyp:
            jsonInt(json['outstandingCommissionSypAtRequest']),
        settlementId: jsonStringOrNull(json['settlementId']),
        handledAt: jsonDate(json['handledAt']),
        createdAt: jsonDate(json['createdAt']),
        storeName: jsonStringOrNull(json['storeName']),
        requestedByLabel: jsonStringOrNull(json['requestedByLabel']),
      );

  final String id;
  final String storeId;

  /// pending, resolved or declined.
  final String status;
  final String? note;
  final String? adminNote;
  final int outstandingCount;
  final int outstandingSalesSyp;
  final int outstandingCommissionSyp;
  final String? settlementId;
  final DateTime? handledAt;
  final DateTime? createdAt;
  final String? storeName;
  final String? requestedByLabel;

  bool get isPending => status == 'pending';

  String get statusLabel => switch (status) {
        'pending' => 'قيد المراجعة',
        'resolved' => 'تمت المعالجة',
        'declined' => 'مرفوض',
        _ => status,
      };
}

class MerchantInboxItem {
  const MerchantInboxItem({
    required this.id,
    required this.kind,
    required this.title,
    required this.body,
    this.readAt,
    this.createdAt,
  });

  factory MerchantInboxItem.fromJson(Map<String, Object?> json) =>
      MerchantInboxItem(
        id: jsonString(json['id']),
        kind: jsonString(json['kind']),
        title: jsonString(json['title']),
        body: jsonString(json['body']),
        readAt: jsonDate(json['readAt']),
        createdAt: jsonDate(json['createdAt']),
      );

  final String id;
  final String kind;
  final String title;
  final String body;
  final DateTime? readAt;
  final DateTime? createdAt;

  bool get isRead => readAt != null;
}

/// One sale in [AccountOpenTransactions]; amounts are the stored figures.
class OpenTransaction {
  const OpenTransaction({
    required this.id,
    required this.amountSyp,
    required this.commissionSyp,
    this.createdAt,
  });

  factory OpenTransaction.fromJson(Map<String, Object?> json) =>
      OpenTransaction(
        id: jsonString(json['id']),
        createdAt: jsonDate(json['createdAt']),
        amountSyp: jsonInt(json['amountSyp']),
        commissionSyp: jsonInt(json['commissionSyp']),
      );

  final String id;
  final DateTime? createdAt;
  final int amountSyp;
  final int commissionSyp;
}

/// A store account's unsettled sales of the current month. Sales leave this
/// list only when a completed settlement covers them (never on a request).
class AccountOpenTransactions {
  const AccountOpenTransactions({
    required this.accountId,
    required this.displayLabel,
    required this.role,
    required this.transactionCount,
    required this.salesSyp,
    required this.commissionSyp,
    required this.items,
    this.from,
  });

  factory AccountOpenTransactions.fromJson(Map<String, Object?> json) {
    final account = jsonMap(json['account']);
    final totals = jsonMap(json['totals']);
    return AccountOpenTransactions(
      accountId: jsonString(account['id']),
      displayLabel: jsonString(account['displayLabel']),
      role: jsonString(account['role']).toLowerCase(),
      from: jsonDate(json['from']),
      transactionCount: jsonInt(totals['transactionCount']),
      salesSyp: jsonInt(totals['salesSyp']),
      commissionSyp: jsonInt(totals['commissionSyp']),
      items: [
        for (final i in jsonList(json['items']))
          OpenTransaction.fromJson(jsonMap(i)),
      ],
    );
  }

  final String accountId;
  final String displayLabel;
  final String role;
  final DateTime? from;
  final int transactionCount;
  final int salesSyp;
  final int commissionSyp;
  final List<OpenTransaction> items;
}

class MerchantInbox {
  const MerchantInbox({required this.unreadCount, required this.items});

  factory MerchantInbox.fromJson(Map<String, Object?> json) => MerchantInbox(
        unreadCount: jsonInt(json['unreadCount']),
        items: [
          for (final i in jsonList(json['items']))
            MerchantInboxItem.fromJson(jsonMap(i))
        ],
      );

  final int unreadCount;
  final List<MerchantInboxItem> items;
}

// ---- engagement ----

class FeatureFlags {
  const FeatureFlags({
    this.analytics = false,
    this.storeRatings = false,
    this.personalizedOffers = false,
    this.merchantTeams = false,
  });

  factory FeatureFlags.fromJson(Map<String, Object?> json) => FeatureFlags(
        analytics: json['analytics'] == true,
        storeRatings: json['storeRatings'] == true,
        personalizedOffers: json['personalizedOffers'] == true,
        merchantTeams: json['merchantTeams'] == true,
      );

  final bool analytics;
  final bool storeRatings;
  final bool personalizedOffers;
  final bool merchantTeams;

  Map<String, bool> toJson() => {
        'analytics': analytics,
        'storeRatings': storeRatings,
        'personalizedOffers': personalizedOffers,
        'merchantTeams': merchantTeams,
      };

  static const labels = {
    'analytics': 'تحليلات الاستخدام في تطبيق العميل',
    'storeRatings': 'تقييم المتاجر بعد الشراء',
    'personalizedOffers': 'عروض مخصصة "لك"',
    'merchantTeams': 'حسابات فريق المتجر في تطبيق التاجر',
  };
}

class CountRow {
  const CountRow({required this.id, required this.label, required this.count});
  final String id;
  final String label;
  final int count;
}

class AnalyticsDay {
  const AnalyticsDay(
      {required this.date, required this.opens, required this.activeCustomers});
  final String date;
  final int opens;
  final int activeCustomers;
}

class AnalyticsSummary {
  const AnalyticsSummary({
    required this.appOpens,
    required this.activeCustomers,
    required this.screenViews,
    required this.storeViews,
    required this.offerViews,
    required this.notificationOpens,
    required this.topScreens,
    required this.topStores,
    required this.topOffers,
    required this.daily,
    this.activeCustomersExact = true,
  });

  factory AnalyticsSummary.fromJson(Map<String, Object?> json) =>
      AnalyticsSummary(
        appOpens: jsonInt(json['appOpens']),
        activeCustomers: jsonInt(json['activeCustomers']),
        activeCustomersExact: json['activeCustomersExact'] != false,
        screenViews: jsonInt(json['screenViews']),
        storeViews: jsonInt(json['storeViews']),
        offerViews: jsonInt(json['offerViews']),
        notificationOpens: jsonInt(json['notificationOpens']),
        topScreens: [
          for (final s in jsonList(json['topScreens']).map(jsonMap))
            CountRow(
                id: jsonString(s['screen']),
                label: jsonString(s['screen']),
                count: jsonInt(s['views'])),
        ],
        topStores: [
          for (final s in jsonList(json['topStores']).map(jsonMap))
            CountRow(
                id: jsonString(s['storeId']),
                label: jsonString(s['name']),
                count: jsonInt(s['views'])),
        ],
        topOffers: [
          for (final s in jsonList(json['topOffers']).map(jsonMap))
            CountRow(
                id: jsonString(s['offerId']),
                label: jsonString(s['title']),
                count: jsonInt(s['views'])),
        ],
        daily: [
          for (final d in jsonList(json['daily']).map(jsonMap))
            AnalyticsDay(
              date: jsonString(d['date']),
              opens: jsonInt(d['opens']),
              activeCustomers: jsonInt(d['activeCustomers']),
            ),
        ],
      );

  final int appOpens;
  final int activeCustomers;
  final int screenViews;
  final int storeViews;
  final int offerViews;
  final int notificationOpens;
  final List<CountRow> topScreens;
  final List<CountRow> topStores;
  final List<CountRow> topOffers;
  final List<AnalyticsDay> daily;

  /// False when the period reaches days older than 90 days, which survive
  /// only as anonymous daily totals: [activeCustomers] is then a lower bound.
  final bool activeCustomersExact;
}

class StoreRatingRow {
  const StoreRatingRow(
      {required this.storeId,
      required this.storeName,
      required this.average,
      required this.count});

  factory StoreRatingRow.fromJson(Map<String, Object?> json) => StoreRatingRow(
        storeId: jsonString(json['storeId']),
        storeName: jsonString(json['storeName']),
        average: jsonDoubleOrNull(json['average']) ?? 0,
        count: jsonInt(json['count']),
      );

  final String storeId;
  final String storeName;
  final double average;
  final int count;
}

class StoreRatingInfo {
  const StoreRatingInfo({
    this.enabled = false,
    this.canRate = false,
    this.myRating,
    this.average,
    this.count = 0,
  });

  factory StoreRatingInfo.fromJson(Map<String, Object?> json) =>
      StoreRatingInfo(
        enabled: json['enabled'] != false,
        canRate: json['canRate'] == true,
        myRating: jsonIntOrNull(json['myRating']),
        average: jsonDoubleOrNull(json['average']),
        count: jsonInt(json['count']),
      );

  final bool enabled;

  /// Only after a recorded purchase at this store.
  final bool canRate;
  final int? myRating;
  final double? average;
  final int count;
}

class ForYouOffer {
  const ForYouOffer(
      {required this.offer, required this.storeName, required this.reason});

  final StoreOffer offer;
  final String storeName;

  /// purchased_store, your_city, your_governorate or popular.
  final String reason;

  String get reasonLabel => switch (reason) {
        'purchased_store' => 'من متجر اشتريت منه',
        'your_city' => 'في مدينتك',
        'your_governorate' => 'في محافظتك',
        _ => 'عرض مميز',
      };
}

class ForYouOffers {
  const ForYouOffers({required this.enabled, required this.items});
  final bool enabled;
  final List<ForYouOffer> items;
}

/// One usage event. Never carries typed text, passwords, codes or location.
class AppEvent {
  const AppEvent({
    required this.eventId,
    required this.name,
    required this.occurredAt,
    this.screen,
    this.storeId,
    this.offerId,
    this.broadcastId,
  });

  static const names = {
    'app_open',
    'screen_view',
    'store_view',
    'offer_view',
    'notification_open'
  };

  final String eventId;
  final String name;
  final DateTime occurredAt;
  final String? screen;
  final String? storeId;
  final String? offerId;
  final String? broadcastId;

  Map<String, Object?> toJson() => {
        'eventId': eventId,
        'name': name,
        'occurredAt': occurredAt.toUtc().toIso8601String(),
        if (screen != null) 'screen': screen,
        if (storeId != null) 'storeId': storeId,
        if (offerId != null) 'offerId': offerId,
        if (broadcastId != null) 'broadcastId': broadcastId,
      };
}

/// Arabic text for the platform endpoints' (English) error messages.
const Map<String, String> _platformErrorsAr = {
  'A campaign can be scheduled up to 60 days ahead.': 'يمكن جدولة الحملة حتى 60 يوماً مقدماً فقط.',
  'A store must keep at least one active owner.': 'يجب أن يبقى للمتجر مالك واحد نشط على الأقل.',
  'Alert was not found.': 'التنبيه غير موجود.',
  'An identical campaign to the same audience was just created.':
      'أُنشئت للتو حملة مطابقة للجمهور نفسه. انتظر قليلاً قبل إعادة الإرسال.',
  'At least one active Super Admin must remain.': 'يجب أن يبقى مدير عام نشط واحد على الأقل.',
  'Campaign was not found.': 'الحملة غير موجودة.',
  'Choose at least one valid segment.': 'اختر شريحة صحيحة واحدة على الأقل.',
  'Choose the customer.': 'اختر العميل.',
  'Customer was not found.': 'العميل غير موجود.',
  'Invalid period.': 'الفترة المحددة غير صحيحة.',
  'Invalid schedule time.': 'وقت الجدولة غير صحيح.',
  'Merchant account is not active.': 'حساب المتجر غير نشط.',
  'Merchant account was not found.': 'حساب المتجر غير موجود.',
  'No customers match this audience.': 'لا يوجد عملاء ضمن هذا الجمهور.',
  'Note was not found.': 'الملاحظة غير موجودة.',
  'Notification was not found.': 'الإشعار غير موجود.',
  'Offer was not found.': 'العرض غير موجود.',
  'Only a Super Admin can manage the admin team.': 'إدارة فريق الإدارة متاحة للمدير العام فقط.',
  'Only a scheduled campaign that has not started can be cancelled.':
      'يمكن إلغاء الحملة المجدولة فقط قبل بدء إرسالها.',
  "Only the owner can change the owner's password.": 'لا يغيّر كلمة مرور المالك إلا المالك نفسه.',
  'Only the store owner can do this.': 'هذا الإجراء متاح لمالك المتجر فقط.',
  'Owner accounts are created by the platform.': 'تنشئ إدارة المنصة حسابات المالكين.',
  'Owner accounts are managed by the platform.': 'تدير إدارة المنصة حسابات المالكين.',
  'Owner passwords are reset by the platform.': 'تعيد إدارة المنصة تعيين كلمة مرور المالك.',
  'Rating must be 1 to 5 stars.': 'التقييم من نجمة إلى 5 نجوم.',
  'Schedule the campaign at least one minute ahead.': 'جدول الحملة بعد دقيقة واحدة على الأقل من الآن.',
  'Settlement request was not found.': 'طلب التسوية غير موجود.',
  'Settlement was not found.': 'التسوية غير موجودة.',
  'Staff member was not found.': 'عضو الفريق غير موجود.',
  'Store ratings are not available yet.': 'تقييم المتاجر غير متاح حالياً.',
  'Store was not found.': 'المتجر غير موجود.',
  'Team member was not found.': 'عضو الفريق غير موجود.',
  'The owner account is protected and always keeps full access.':
      'حساب المالك محمي ويحتفظ دائماً بكامل الصلاحيات.',
  'There is nothing to settle yet.': 'لا توجد عمليات غير مسوّاة حالياً.',
  'This email is already used by another account.': 'هذا البريد الإلكتروني مستخدم في حساب آخر.',
  'This request was already answered.': 'تمت معالجة هذا الطلب مسبقاً.',
  'Unknown audience.': 'الجمهور غير معروف.',
  'Unknown segment.': 'الشريحة غير معروفة.',
  'Unknown staff role.': 'الدور غير معروف.',
  'You can rate a store after a purchase there.': 'يمكن تقييم المتجر بعد الشراء منه.',
  'You cannot change your own role, permissions or status.': 'لا يمكنك تغيير دورك أو صلاحياتك أو حالتك بنفسك.',
  'You do not have permission for this action.': 'لا تملك صلاحية لهذا الإجراء.',
  'from and to are required.': 'حدد بداية الفترة ونهايتها.',
};

final _arabicLetters = RegExp(r'[؀-ۿ]');

/// A readable Arabic message for a failed platform call.
String platformErrorMessage(Object error, {String fallback = 'تعذرت العملية. حاول مرة أخرى.'}) {
  if (error is! YallaCashFailure) return fallback;
  final message = error.message.trim();
  final known = _platformErrorsAr[message];
  if (known != null) return known;
  if (_arabicLetters.hasMatch(message)) return message;
  return switch (error.statusCode) {
    401 => 'انتهت الجلسة. سجّل الدخول من جديد.',
    403 => 'لا تملك صلاحية لهذا الإجراء.',
    404 => 'العنصر غير موجود، أو أن الخادم لا يدعم هذه الميزة بعد.',
    409 => 'تعارض مع حالة البيانات الحالية. حدّث الصفحة وحاول مرة أخرى.',
    429 => 'محاولات كثيرة. انتظر قليلاً ثم حاول مجدداً.',
    501 => 'هذه الميزة متاحة مع الخادم فقط.',
    _ => fallback,
  };
}
