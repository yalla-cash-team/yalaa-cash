import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:yalla_cash_admin/src/home_ads_admin.dart';
import 'package:yalla_cash_admin/src/store_offers_admin.dart'
    show OfferImagePicker;
import 'package:yalla_cash_core/yalla_cash_core.dart' hide Banner;

/// Admin management of nearby-store notifications: the activation banner and
/// the notification of each store. Customers' phones read it from the server,
/// so every change works without a new app version.

String _message(Object error, String fallback) => error is! YallaCashFailure
    ? fallback
    : error.statusCode == 404
        ? 'هذه الميزة غير متوفرة على الخادم بعد.'
        // The server explains a refused value in English.
        : error.statusCode == 400 || error.message.isEmpty
            ? fallback
            : error.message;

/// Why customers do not see the activation banner, in plain words.
String proximityBannerStatus(String? hiddenReason) => switch (hiddenReason) {
      null => 'ظاهر للعملاء الذين لم يفعّلوا التنبيهات بعد',
      'inactive' => 'متوقف',
      'feature_disabled' => 'مخفي: ميزة المحلات القريبة متوقفة',
      'carousel_disabled' => 'مخفي: الشريط الثانوي متوقف',
      _ => 'مخفي',
    };

/// Why customers are not notified near a store, in plain words.
String proximityAlertStatus(String? hiddenReason) => switch (hiddenReason) {
      null => 'يعمل: يصل للعملاء الذين فعّلوا التنبيهات',
      'inactive' => 'متوقف لهذا المحل',
      'feature_disabled' => 'لا يعمل: ميزة المحلات القريبة متوقفة',
      'store_unavailable' => 'لا يعمل: المحل غير متاح للعملاء',
      'no_coordinates' => 'لا يعمل: لا توجد إحداثيات للمحل',
      'offer_unavailable' => 'متوقف تلقائياً: العرض المرتبط غير متاح حالياً',
      _ => 'لا يعمل',
    };

/// The section "بانر تفعيل تنبيهات المتاجر القريبة".
class ProximityBannerAdmin extends StatefulWidget {
  const ProximityBannerAdmin({
    required this.repository,
    this.pickImage = pickHomeAdImageFile,
    super.key,
  });

  final YallaCashRepository repository;
  final OfferImagePicker pickImage;

  @override
  State<ProximityBannerAdmin> createState() => _ProximityBannerAdminState();
}

class _ProximityBannerAdminState extends State<ProximityBannerAdmin> {
  final title = TextEditingController();
  final description = TextEditingController();
  final buttonLabel = TextEditingController();
  late final _texts = Listenable.merge([title, description, buttonLabel]);

  /// What the server has; null until it was loaded.
  AdminProximityBanner? saved;
  var active = false;
  StoreLogoUpload? image;
  var removeImage = false;
  var busy = false;
  String? error;

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  @override
  void dispose() {
    title.dispose();
    description.dispose();
    buttonLabel.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    setState(() {
      busy = true;
      error = null;
    });
    try {
      final banner = await widget.repository.getProximityBanner();
      if (!mounted) return;
      title.text = banner.title;
      description.text = banner.description;
      buttonLabel.text = banner.buttonLabel;
      active = banner.isActive;
      saved = banner;
    } on Object catch (failure) {
      error = _message(failure, 'تعذر تحميل البانر.');
    }
    if (mounted) setState(() => busy = false);
  }

  Future<void> _pickImage() async {
    final picked = await widget.pickImage();
    if (!mounted) return;
    setState(() {
      error = picked.error;
      if (picked.image != null) {
        image = picked.image;
        removeImage = false;
      }
    });
  }

  String? _validate() {
    if (title.text.trim().length < 2) return 'اكتب عنوان البانر.';
    if (description.text.trim().length < 2) return 'اكتب وصف البانر.';
    if (buttonLabel.text.trim().length < 2) return 'اكتب نص الزر.';
    return null;
  }

  /// The picture goes first: a banner being switched on never appears for a
  /// moment with the previous one.
  Future<void> _save() async {
    if (busy) return;
    final problem = _validate();
    setState(() {
      error = problem;
      busy = problem == null;
    });
    if (problem != null) return;
    try {
      final upload = image;
      if (upload != null) {
        saved = await widget.repository.setProximityBannerImage(upload);
        image = null;
      } else if (removeImage) {
        saved = await widget.repository.removeProximityBannerImage();
        removeImage = false;
      }
      saved = await widget.repository.updateProximityBanner(
        AdminProximityBanner(
          isActive: active,
          title: title.text.trim(),
          description: description.text.trim(),
          buttonLabel: buttonLabel.text.trim(),
        ),
      );
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(const SnackBar(content: Text('تم حفظ البانر.')));
      }
    } on Object catch (failure) {
      error = _message(failure, 'تعذر حفظ البانر. راجع النصوص والصورة.');
    }
    if (mounted) setState(() => busy = false);
  }

  Widget? _background() {
    final local = image;
    final remote = removeImage ? null : saved?.imageUrl;
    Widget none(BuildContext _, Object __, StackTrace? ___) =>
        const SizedBox.shrink();
    if (local != null) {
      return Image.memory(Uint8List.fromList(local.bytes),
          fit: BoxFit.cover, errorBuilder: none);
    }
    return remote == null
        ? null
        : Image.network(remote, fit: BoxFit.cover, errorBuilder: none);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final current = saved;
    return ListView(
      padding: const EdgeInsets.all(24),
      children: [
        Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 640),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text('بانر تفعيل تنبيهات المتاجر القريبة',
                    style: theme.textTheme.headlineSmall
                        ?.copyWith(fontWeight: FontWeight.w900)),
                const SizedBox(height: 3),
                Text(
                  'أول بانر في الشريط الثانوي. الضغط عليه يفتح دائماً إعدادات '
                  '"تنبيهات المتاجر القريبة"، ويختفي بعد أن يفعّلها العميل.',
                  style: TextStyle(color: theme.colorScheme.onSurfaceVariant),
                ),
                const SizedBox(height: 18),
                if (current != null)
                  ..._editor(theme, current)
                else if (busy)
                  const Center(child: CircularProgressIndicator())
                else ...[
                  _errorText(theme),
                  const SizedBox(height: 10),
                  OutlinedButton.icon(
                    onPressed: _load,
                    icon: const Icon(Icons.refresh_rounded),
                    label: const Text('إعادة المحاولة'),
                  ),
                ],
                const SizedBox(height: 28),
                const Divider(),
                const SizedBox(height: 16),
                ProximityCombinedAdmin(repository: widget.repository),
              ],
            ),
          ),
        ),
      ],
    );
  }

  Widget _errorText(ThemeData theme) => Text(
        error ?? '',
        key: const Key('proximity-banner-error'),
        style: TextStyle(color: theme.colorScheme.error),
      );

  List<Widget> _editor(ThemeData theme, AdminProximityBanner current) => [
        Text('المعاينة كما تظهر في التطبيق (قبل الحفظ)',
            style: theme.textTheme.labelLarge),
        const SizedBox(height: 8),
        Center(
          child: SizedBox(
            width: 360,
            height: ProximityBannerCard.heightOf(context),
            child: ListenableBuilder(
              listenable: _texts,
              builder: (context, _) => ProximityBannerCard(
                key: const Key('proximity-banner-preview'),
                banner: ProximityBanner(
                  title: title.text,
                  description: description.text,
                  buttonLabel: buttonLabel.text,
                ),
                background: _background(),
              ),
            ),
          ),
        ),
        const SizedBox(height: 10),
        Text(
          proximityBannerStatus(current.hiddenReason),
          key: const Key('proximity-banner-status'),
          style: TextStyle(
            fontWeight: FontWeight.w700,
            color: current.hiddenReason == null
                ? theme.colorScheme.primary
                : theme.colorScheme.onSurfaceVariant,
          ),
        ),
        const SizedBox(height: 10),
        Wrap(spacing: 8, runSpacing: 8, children: [
          OutlinedButton.icon(
            key: const Key('pick-proximity-image'),
            onPressed: busy ? null : _pickImage,
            icon: const Icon(Icons.image_outlined),
            label: const Text('اختيار صورة (1200×360)'),
          ),
          if (_background() != null)
            TextButton.icon(
              key: const Key('remove-proximity-image'),
              onPressed: busy
                  ? null
                  : () => setState(() {
                        image = null;
                        removeImage = current.imageUrl != null;
                      }),
              icon: const Icon(Icons.hide_image_outlined),
              label: const Text('بدون صورة'),
            ),
        ]),
        const SizedBox(height: 4),
        Text(
          'الصورة خلفية اختيارية، ويظهر النص فوقها. بدونها يظهر البانر '
          'بألوان يلا كاش.',
          style: theme.textTheme.bodySmall,
        ),
        const SizedBox(height: 14),
        TextField(
          key: const Key('proximity-banner-title'),
          controller: title,
          maxLength: 60,
          decoration: const InputDecoration(labelText: 'العنوان'),
        ),
        const SizedBox(height: 10),
        TextField(
          key: const Key('proximity-banner-description'),
          controller: description,
          maxLength: 120,
          maxLines: 2,
          decoration: const InputDecoration(labelText: 'الوصف'),
        ),
        const SizedBox(height: 10),
        TextField(
          key: const Key('proximity-banner-button'),
          controller: buttonLabel,
          maxLength: 20,
          decoration: const InputDecoration(labelText: 'نص الزر'),
        ),
        SwitchListTile(
          key: const Key('proximity-banner-active'),
          contentPadding: EdgeInsets.zero,
          value: active,
          onChanged: busy ? null : (value) => setState(() => active = value),
          title: const Text('إظهار البانر للعملاء'),
        ),
        if (error != null)
          Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: _errorText(theme),
          ),
        FilledButton(
          key: const Key('save-proximity-banner'),
          onPressed: busy ? null : _save,
          child: Text(busy ? 'جارٍ الحفظ...' : 'حفظ'),
        ),
        const SizedBox(height: 18),
        Text(
          'نص الإشعار لكل محل يُكتب من: المحلات ← إشعارات القرب.\n'
          'إيقاف خريطة المحلات القريبة من قسم الشريط الثانوي يوقف كل هذه '
          'التنبيهات، ويصل الإيقاف لكل جهاز عند تحديثه التالي من الإنترنت.',
          style: theme.textTheme.bodySmall,
        ),
      ];
}

/// The notification naming several stores at once ("الإشعار المجمّع"). Phones
/// read it with the other settings, so a change needs no new app version.
class ProximityCombinedAdmin extends StatefulWidget {
  const ProximityCombinedAdmin({required this.repository, super.key});

  final YallaCashRepository repository;

  /// Invented names for the preview only.
  static const sampleStores = [
    'المحل الأول',
    'المحل الثاني',
    'المحل الثالث',
    'المحل الرابع',
    'المحل الخامس',
  ];

  @override
  State<ProximityCombinedAdmin> createState() => _ProximityCombinedAdminState();
}

class _ProximityCombinedAdminState extends State<ProximityCombinedAdmin> {
  final title = TextEditingController();
  final body = TextEditingController();
  late final _texts = Listenable.merge([title, body]);

  /// The field that receives a placeholder chip.
  late TextEditingController _target = body;

  AdminProximityCombined? saved;
  var busy = false;
  String? error;

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  @override
  void dispose() {
    title.dispose();
    body.dispose();
    super.dispose();
  }

  void _show(AdminProximityCombined text) {
    title.text = text.title;
    body.text = text.body;
    saved = text;
  }

  Future<void> _run(
    Future<AdminProximityCombined> Function() action, {
    required String failed,
    String? done,
  }) async {
    if (busy) return;
    setState(() {
      busy = true;
      error = null;
    });
    try {
      final text = await action();
      if (!mounted) return;
      _show(text);
      if (done != null) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(done)));
      }
    } on Object catch (failure) {
      error = _message(failure, failed);
    }
    if (mounted) setState(() => busy = false);
  }

  Future<void> _load() => _run(widget.repository.getProximityCombined,
      failed: 'تعذر تحميل نص الإشعار المجمّع.');

  Future<void> _save() async {
    final problem = proximityCombinedProblem(title.text, body.text);
    if (problem != null) {
      setState(() => error = problem);
      return;
    }
    await _run(
      () => widget.repository.updateProximityCombined(
          AdminProximityCombined(title: title.text, body: body.text)),
      failed: 'تعذر الحفظ. راجع النصوص والمتغيرات.',
      done: 'تم حفظ نص الإشعار المجمّع.',
    );
  }

  Future<void> _reset() => _run(widget.repository.resetProximityCombined,
      failed: 'تعذر استعادة النص الافتراضي.', done: 'عاد النص الافتراضي.');

  /// Puts [placeholder] where the cursor is in the chosen field.
  void _insert(String placeholder) {
    final field = _target;
    final selection = field.selection;
    final text = field.text;
    final start = selection.isValid ? selection.start : text.length;
    final end = selection.isValid ? selection.end : text.length;
    field.value = TextEditingValue(
      text: text.replaceRange(start, end, placeholder),
      selection: TextSelection.collapsed(offset: start + placeholder.length),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final current = saved;
    return Column(
      key: const Key('proximity-combined'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text('الإشعار المجمّع لعدة متاجر',
            style: theme.textTheme.titleLarge
                ?.copyWith(fontWeight: FontWeight.w900)),
        const SizedBox(height: 3),
        Text(
          'يظهر بدل إشعار كل محل عندما يقترب العميل من أكثر من محل مشارك في '
          'وقت واحد. تبقى القواعد نفسها: ثلاثة إشعارات في اليوم كحد أقصى، '
          'و6 ساعات بين إشعارين لنفس المحل.',
          style: TextStyle(color: theme.colorScheme.onSurfaceVariant),
        ),
        const SizedBox(height: 14),
        if (current == null)
          busy
              ? const Center(child: CircularProgressIndicator())
              : Row(children: [
                  Expanded(child: _errorText(theme)),
                  OutlinedButton.icon(
                    onPressed: _load,
                    icon: const Icon(Icons.refresh_rounded),
                    label: const Text('إعادة المحاولة'),
                  ),
                ])
        else
          ..._editor(theme, current),
      ],
    );
  }

  Widget _errorText(ThemeData theme) => Text(
        error ?? '',
        key: const Key('proximity-combined-error'),
        style: TextStyle(color: theme.colorScheme.error),
      );

  List<Widget> _editor(ThemeData theme, AdminProximityCombined current) => [
        Text('المعاينة (قبل الحفظ)', style: theme.textTheme.labelLarge),
        const SizedBox(height: 8),
        ListenableBuilder(
          listenable: _texts,
          builder: (context, _) {
            final text =
                AdminProximityCombined(title: title.text, body: body.text);
            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                for (final count in [2, 5]) ...[
                  Text(
                      count == 2
                          ? 'عند الاقتراب من متجرين'
                          : 'عند الاقتراب من 5 متاجر',
                      style: theme.textTheme.bodySmall),
                  const SizedBox(height: 4),
                  Builder(builder: (context) {
                    final shown = renderProximityCombined(
                        text,
                        ProximityCombinedAdmin.sampleStores
                            .take(count)
                            .toList());
                    return NotificationPreview(
                      key: Key('proximity-combined-preview-$count'),
                      title: shown.title,
                      body: shown.body,
                    );
                  }),
                  const SizedBox(height: 10),
                ],
              ],
            );
          },
        ),
        Text(
          current.isDefault
              ? 'يُستخدم الآن النص الافتراضي.'
              : 'يُستخدم الآن نص الإدارة.',
          key: const Key('proximity-combined-status'),
          style: const TextStyle(fontWeight: FontWeight.w700),
        ),
        const SizedBox(height: 12),
        Focus(
          onFocusChange: (focused) {
            if (focused) _target = title;
          },
          child: TextField(
            key: const Key('proximity-combined-title'),
            controller: title,
            maxLength: 80,
            decoration: const InputDecoration(labelText: 'العنوان'),
          ),
        ),
        const SizedBox(height: 10),
        Focus(
          onFocusChange: (focused) {
            if (focused) _target = body;
          },
          child: TextField(
            key: const Key('proximity-combined-body'),
            controller: body,
            maxLength: 240,
            maxLines: 3,
            decoration: const InputDecoration(labelText: 'النص'),
          ),
        ),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            Text('إدراج في مكان المؤشر:', style: theme.textTheme.bodySmall),
            ActionChip(
              key: const Key('insert-stores'),
              label: const Text('{stores} أسماء المتاجر'),
              onPressed:
                  busy ? null : () => _insert(proximityStoresPlaceholder),
            ),
            ActionChip(
              key: const Key('insert-count'),
              label: const Text('{count} عدد المتاجر'),
              onPressed: busy ? null : () => _insert(proximityCountPlaceholder),
            ),
          ],
        ),
        const SizedBox(height: 6),
        Text(
          '{stores}: حتى أربعة أسماء ثم "وغيرها". {count}: "متجران" أو '
          '"3 متاجر" أو "11 متجراً". لا يُسمح بمتغيرات أخرى، ويجب أن يظهر '
          '{stores} في العنوان أو النص.',
          style: theme.textTheme.bodySmall,
        ),
        const SizedBox(height: 10),
        if (error != null)
          Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: _errorText(theme),
          ),
        Wrap(spacing: 8, runSpacing: 8, children: [
          FilledButton(
            key: const Key('save-proximity-combined'),
            onPressed: busy ? null : _save,
            child: Text(busy ? 'جارٍ الحفظ...' : 'حفظ'),
          ),
          if (!current.isDefault)
            TextButton.icon(
              key: const Key('reset-proximity-combined'),
              onPressed: busy ? null : _reset,
              icon: const Icon(Icons.restore_rounded),
              label: const Text('استعادة النص الافتراضي'),
            ),
        ]),
        const SizedBox(height: 8),
        Text(
          'يصل التعديل لكل جهاز عند تحديثه التالي من الإنترنت، دون إصدار '
          'نسخة جديدة من التطبيق.',
          style: theme.textTheme.bodySmall,
        ),
      ];
}

/// "إشعارات القرب" of one store. Pops the saved alert.
class StoreProximityDialog extends StatefulWidget {
  const StoreProximityDialog({
    required this.repository,
    required this.store,
    super.key,
  });

  final YallaCashRepository repository;
  final PartnerStore store;

  @override
  State<StoreProximityDialog> createState() => _StoreProximityDialogState();
}

class _StoreProximityDialogState extends State<StoreProximityDialog> {
  static const _noOffer = '';

  final title = TextEditingController();
  final body = TextEditingController();
  late final _texts = Listenable.merge([title, body]);
  StoreProximityAlert? saved;
  var enabled = false;
  var offerId = _noOffer;

  /// Offers of this store that are running or scheduled.
  List<StoreOffer> offers = const [];
  var busy = false;
  String? error;

  bool get _pinned => widget.store.coordinates != null;

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  @override
  void dispose() {
    title.dispose();
    body.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    setState(() {
      busy = true;
      error = null;
    });
    try {
      final alert =
          await widget.repository.getStoreProximityAlert(widget.store.id);
      final loaded = [
        for (final offer
            in await widget.repository.listAdminStoreOffers(widget.store.id))
          if (switch (offer.serverStatus ?? offer.statusAt(DateTime.now())) {
            OfferStatus.active || OfferStatus.scheduled => true,
            _ => false,
          })
            offer,
      ];
      if (!mounted) return;
      title.text = alert.title;
      body.text = alert.body;
      enabled = alert.isEnabled;
      offers = loaded;
      offerId = alert.offerId ?? _noOffer;
      saved = alert;
    } on Object catch (failure) {
      error = _message(failure, 'تعذر تحميل إعدادات الإشعار.');
    }
    if (mounted) setState(() => busy = false);
  }

  /// The linked offer when it can no longer be shown.
  String? get _endedOfferId {
    final linked = saved?.offerId;
    return linked == null || offers.any((offer) => offer.id == linked)
        ? null
        : linked;
  }

  String? _validate() {
    if (title.text.trim().length < 2) return 'اكتب عنوان الإشعار.';
    if (body.text.trim().length < 2) return 'اكتب نص الإشعار.';
    if (enabled && !_pinned) {
      return 'أضف إحداثيات المحل أولاً من "تعديل"، ثم فعّل الإشعار.';
    }
    if (enabled && offerId != _noOffer && offerId == _endedOfferId) {
      return 'انتهى العرض المرتبط. اختر عرضاً قائماً، أو عدّل النص واختر '
          '"بدون عرض".';
    }
    return null;
  }

  Future<void> _save() async {
    if (busy) return;
    final problem = _validate();
    setState(() {
      error = problem;
      busy = problem == null;
    });
    if (problem != null) return;
    try {
      final alert = await widget.repository.updateStoreProximityAlert(
        StoreProximityAlert(
          storeId: widget.store.id,
          isEnabled: enabled,
          title: title.text.trim(),
          body: body.text.trim(),
          offerId: offerId == _noOffer ? null : offerId,
        ),
      );
      if (mounted) Navigator.pop(context, alert);
    } on Object catch (failure) {
      if (!mounted) return;
      setState(() {
        busy = false;
        error = _message(
            failure, 'لم يُقبل الحفظ. راجع النص والإحداثيات والعرض المرتبط.');
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final current = saved;
    return AlertDialog(
      title: Text('إشعارات القرب — ${widget.store.name}'),
      content: SizedBox(
        width: 520,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (current != null)
                ..._editor(theme, current)
              else if (busy)
                const Center(child: CircularProgressIndicator()),
              if (error != null)
                Padding(
                  padding: const EdgeInsets.only(top: 10),
                  child: Text(error!,
                      key: const Key('proximity-alert-error'),
                      style: TextStyle(color: theme.colorScheme.error)),
                ),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: busy ? null : () => Navigator.pop(context),
          child: const Text('إلغاء'),
        ),
        FilledButton(
          key: const Key('save-proximity-alert'),
          style: FilledButton.styleFrom(minimumSize: const Size(0, 44)),
          onPressed: busy
              ? null
              : current == null
                  ? _load
                  : _save,
          child: Text(current == null ? 'إعادة المحاولة' : 'حفظ'),
        ),
      ],
    );
  }

  List<Widget> _editor(ThemeData theme, StoreProximityAlert current) => [
        Text(
          proximityAlertStatus(current.hiddenReason),
          key: const Key('proximity-alert-status'),
          style: TextStyle(
            fontWeight: FontWeight.w700,
            color: switch (current.hiddenReason) {
              null => theme.colorScheme.primary,
              'inactive' => theme.colorScheme.onSurfaceVariant,
              _ => theme.colorScheme.error,
            },
          ),
        ),
        const SizedBox(height: 12),
        Text('المعاينة', style: theme.textTheme.labelLarge),
        const SizedBox(height: 8),
        ListenableBuilder(
          listenable: _texts,
          builder: (context, _) =>
              NotificationPreview(title: title.text, body: body.text),
        ),
        const SizedBox(height: 14),
        TextField(
          key: const Key('proximity-alert-title'),
          controller: title,
          maxLength: 80,
          decoration: InputDecoration(
            labelText: 'عنوان الإشعار',
            hintText: '${widget.store.name} قريب منك!',
          ),
        ),
        const SizedBox(height: 10),
        TextField(
          key: const Key('proximity-alert-body'),
          controller: body,
          maxLength: 240,
          maxLines: 3,
          decoration: const InputDecoration(
            labelText: 'نص الإشعار',
            hintText: 'مرّ علينا واكتشف أحدث العروض، واستفد من نقاط يلا كاش '
                'على مشترياتك.',
          ),
        ),
        const SizedBox(height: 10),
        DropdownButtonFormField<String>(
          key: const Key('proximity-alert-offer'),
          initialValue: offerId,
          isExpanded: true,
          decoration: InputDecoration(
            labelText: 'العرض المرتبط (اختياري)',
            helperMaxLines: 2,
            helperText: offers.isEmpty
                ? 'لا توجد عروض قائمة لهذا المحل.'
                : 'إذا كان النص عن عرض، اختره هنا ليتوقف الإشعار تلقائياً '
                    'عند انتهاء العرض.',
          ),
          items: [
            const DropdownMenuItem(value: _noOffer, child: Text('بدون عرض')),
            // Kept visible, so saving never turns the text of an ended offer
            // into a general one by itself.
            if (_endedOfferId case final ended?)
              DropdownMenuItem(
                  value: ended,
                  child: Text('${current.offerTitle ?? ''} (انتهى)',
                      overflow: TextOverflow.ellipsis)),
            for (final offer in offers)
              DropdownMenuItem(
                  value: offer.id,
                  child: Text(offer.title, overflow: TextOverflow.ellipsis)),
          ],
          onChanged: busy
              ? null
              : (value) => setState(() => offerId = value ?? _noOffer),
        ),
        SwitchListTile(
          key: const Key('proximity-alert-enabled'),
          contentPadding: EdgeInsets.zero,
          value: enabled,
          onChanged: busy ? null : (value) => setState(() => enabled = value),
          title: const Text('تفعيل إشعار القرب لهذا المحل'),
          subtitle: _pinned
              ? null
              : const Text('المحل بدون إحداثيات: أضفها من "تعديل".'),
        ),
        Text(
          'يصل تقريباً عند 150 متراً، وقد يتأخر. الهاتف يمنع تكراره لنفس '
          'المحل خلال 6 ساعات، ويكتفي بثلاثة تنبيهات في اليوم. عند قرب أكثر '
          'من محل يصل إشعار واحد يجمع أسماءها.',
          style: theme.textTheme.bodySmall,
        ),
      ];
}

/// How the phone's notification will read. Phones differ in shape; the app
/// name, title and text are what every one of them shows.
class NotificationPreview extends StatelessWidget {
  const NotificationPreview({
    required this.title,
    required this.body,
    super.key,
  });

  final String title;
  final String body;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Container(
      key: const Key('notification-preview'),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: theme.colorScheme.surfaceContainerHighest,
        borderRadius: BorderRadius.circular(20),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const YallaCashLogo(height: 28, markOnly: true),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('يلا كاش · الآن', style: theme.textTheme.bodySmall),
                const SizedBox(height: 2),
                Text(title.trim().isEmpty ? 'عنوان الإشعار' : title.trim(),
                    style: const TextStyle(fontWeight: FontWeight.w800)),
                const SizedBox(height: 2),
                Text(body.trim().isEmpty ? 'نص الإشعار' : body.trim()),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
