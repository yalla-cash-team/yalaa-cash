import 'dart:async';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:yalla_cash_admin/src/store_offers_admin.dart'
    show OfferImagePick, OfferImagePicker, pickOfferImageFile;
import 'package:yalla_cash_core/yalla_cash_core.dart' hide Banner;

/// Admin management of the SECONDARY Home carousel and the stores map.
///
/// Nothing here reads or changes the main banners (the "الإعلانات" section):
/// this carousel has its own advertisements, images and switches.

/// The shape customers see; the backend enforces the same limits.
const double homeAdMinRatio = 2.8;
const double homeAdMaxRatio = 4;
const int homeAdMinWidth = 600;
const int homeAdMaxWidth = 4096;

/// An Arabic error when an image of this size does not fit the carousel.
String? homeAdImageSizeError(int width, int height) {
  final ratio = width / height;
  if (width >= homeAdMinWidth &&
      width <= homeAdMaxWidth &&
      ratio >= homeAdMinRatio &&
      ratio <= homeAdMaxRatio) {
    return null;
  }
  return 'أبعاد الصورة $width×$height غير مناسبة. استخدم صورة عريضة، '
      'والأفضل 1200×360.';
}

/// Picks an image with the shared offer rules (type, signature, 300 KB), then
/// checks its pixel size.
Future<OfferImagePick> pickHomeAdImageFile() async =>
    checkHomeAdImage(await pickOfferImageFile());

Future<OfferImagePick> checkHomeAdImage(OfferImagePick picked) async {
  final image = picked.image;
  if (image == null) return picked;
  try {
    final buffer = await ui.ImmutableBuffer.fromUint8List(
        Uint8List.fromList(image.bytes));
    final descriptor = await ui.ImageDescriptor.encoded(buffer);
    final error = homeAdImageSizeError(descriptor.width, descriptor.height);
    descriptor.dispose();
    buffer.dispose();
    return error == null ? picked : (image: null, error: error);
  } on Object {
    return (image: null, error: 'تعذرت قراءة الصورة. جرّب ملفاً آخر.');
  }
}

/// Why customers do not see an advertisement, in plain words.
String homeAdStatusLabel(AdminHomeAd ad) => switch (ad.hiddenReason) {
      null => 'ظاهر للعملاء',
      'inactive' => 'متوقف',
      'no_image' => 'مخفي: لا توجد صورة',
      'store_unavailable' => 'مخفي: المحل غير متاح',
      'offer_unavailable' => 'مخفي: العرض غير متاح حالياً',
      'map_disabled' => 'مخفي: خريطة المحلات متوقفة',
      'carousel_disabled' => 'مخفي: الشريط متوقف',
      _ => 'مخفي',
    };

String _message(Object error, String fallback) =>
    error is YallaCashFailure && error.message.isNotEmpty
        ? error.message
        : fallback;

class HomeAdsAdmin extends StatefulWidget {
  const HomeAdsAdmin({
    required this.repository,
    this.pickImage = pickHomeAdImageFile,
    super.key,
  });

  final YallaCashRepository repository;
  final OfferImagePicker pickImage;

  @override
  State<HomeAdsAdmin> createState() => _HomeAdsAdminState();
}

class _HomeAdsAdminState extends State<HomeAdsAdmin> {
  List<AdminHomeAd> ads = const [];
  List<Governorate> governorates = const [];
  DiscoverySettings? settings;
  var loading = true;
  String? error;

  /// One change at a time, so a double tap never sends it twice.
  var busy = false;

  @override
  void initState() {
    super.initState();
    unawaited(_refresh());
  }

  Future<void> _refresh() async {
    try {
      final (loadedAds, loadedSettings, loadedGovernorates) = await (
        widget.repository.listAdminHomeAds(),
        widget.repository.getDiscoverySettings(),
        widget.repository.listAdminGovernorates(),
      ).wait;
      if (!mounted) return;
      setState(() {
        ads = loadedAds;
        settings = loadedSettings;
        governorates = loadedGovernorates.toList()
          ..sort((a, b) => a.displayOrder.compareTo(b.displayOrder));
        loading = false;
        error = null;
      });
    } on ParallelWaitError<Object?, (AsyncError?, AsyncError?, AsyncError?)>
        catch (failures) {
      final (first, second, third) = failures.errors;
      final cause = (first ?? second ?? third)?.error ?? failures;
      if (!mounted) return;
      setState(() {
        loading = false;
        error = cause is YallaCashFailure && cause.statusCode == 404
            ? 'هذه الميزة غير متوفرة على الخادم بعد.'
            : _message(cause, 'تعذر تحميل الإعلانات.');
      });
    }
  }

  Future<void> _run(Future<Object?> Function() action, String failed) async {
    if (busy) return;
    setState(() => busy = true);
    try {
      await action();
      await _refresh();
    } on Object catch (failure) {
      _snack(_message(failure, failed));
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  void _snack(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text(message)));
  }

  Future<void> _openEditor([AdminHomeAd? ad]) async {
    final List<PartnerStore> stores;
    try {
      stores = [
        for (final store in await widget.repository.listAdminStores())
          if (store.isActive && store.cityId != null) store,
      ]..sort((a, b) => a.name.compareTo(b.name));
    } on Object catch (failure) {
      return _snack(_message(failure, 'تعذر تحميل قائمة المحلات.'));
    }
    if (!mounted) return;
    final saved = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (_) => HomeAdEditorDialog(
        repository: widget.repository,
        pickImage: widget.pickImage,
        governorates: governorates,
        stores: stores,
        ad: ad,
        nextDisplayOrder: ads.length + 1,
      ),
    );
    if (saved != null) await _refresh();
    if (saved == true) _snack('تم حفظ الإعلان.');
  }

  Future<void> _delete(AdminHomeAd ad) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('حذف الإعلان'),
        content: Text('هل تريد حذف "${ad.title}" من الشريط الثانوي؟'),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(dialogContext, false),
              child: const Text('إلغاء')),
          FilledButton(
              onPressed: () => Navigator.pop(dialogContext, true),
              child: const Text('حذف')),
        ],
      ),
    );
    if (confirmed != true) return;
    await _run(
        () => widget.repository.deleteHomeAd(ad.id), 'تعذر حذف الإعلان.');
  }

  Future<void> _saveSettings(DiscoverySettings next) => _run(
      () => widget.repository.updateDiscoverySettings(next),
      'تعذر حفظ الإعدادات.');

  Future<void> _editProvider() async {
    final next = await showDialog<DiscoverySettings>(
      context: context,
      builder: (_) => _MapProviderDialog(settings: settings!),
    );
    if (next != null) await _saveSettings(next);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final current = settings;
    return ListView(
      padding: const EdgeInsets.all(24),
      children: [
        Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 1280),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Wrap(
                  spacing: 16,
                  runSpacing: 10,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    SizedBox(
                      width: 520,
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text('الشريط الإعلاني الثانوي',
                              style: theme.textTheme.headlineSmall
                                  ?.copyWith(fontWeight: FontWeight.w900)),
                          const SizedBox(height: 3),
                          Text(
                              'شريط مستقل أسفل الإعلان الرئيسي، وإعدادات '
                              'خريطة المحلات القريبة',
                              style: TextStyle(
                                  color: theme.colorScheme.onSurfaceVariant)),
                        ],
                      ),
                    ),
                    FilledButton.icon(
                      key: const Key('add-home-ad'),
                      // The app theme makes filled buttons full-width.
                      style:
                          FilledButton.styleFrom(minimumSize: const Size(0, 48)),
                      onPressed: loading || busy || current == null
                          ? null
                          : () => _openEditor(),
                      icon: const Icon(Icons.add_rounded),
                      label: const Text('إضافة إعلان'),
                    ),
                  ],
                ),
                const SizedBox(height: 18),
                if (loading)
                  const Center(child: CircularProgressIndicator())
                else if (error != null)
                  Card(
                    child: ListTile(
                      leading: Icon(Icons.warning_amber_rounded,
                          color: theme.colorScheme.error),
                      title: Text(error!),
                      trailing: TextButton(
                        onPressed: _refresh,
                        child: const Text('إعادة المحاولة'),
                      ),
                    ),
                  )
                else ...[
                  if (busy) const LinearProgressIndicator(),
                  if (current != null)
                    _SettingsCard(
                      settings: current,
                      enabled: !busy,
                      onChanged: _saveSettings,
                      onEditProvider: _editProvider,
                    ),
                  const SizedBox(height: 12),
                  if (ads.isEmpty)
                    const Card(
                      child: Padding(
                        padding: EdgeInsets.all(40),
                        child: Text(
                          'لا توجد إعلانات في الشريط الثانوي، لذلك لا يظهر '
                          'للعملاء.',
                          textAlign: TextAlign.center,
                        ),
                      ),
                    ),
                  for (final ad in ads)
                    _HomeAdCard(
                      key: ValueKey(ad.id),
                      ad: ad,
                      governorateName: governorates
                          .where((g) => g.id == ad.governorateId)
                          .firstOrNull
                          ?.nameAr,
                      enabled: !busy,
                      onEdit: () => _openEditor(ad),
                      onDelete: () => _delete(ad),
                      onToggle: (active) => _run(
                        () => widget.repository
                            .setHomeAdActive(ad.id, active: active),
                        'تعذر تغيير حالة الإعلان.',
                      ),
                    ),
                ],
              ],
            ),
          ),
        ),
      ],
    );
  }
}

/// Independent switches: the carousel, the map screen, and map pictures.
class _SettingsCard extends StatelessWidget {
  const _SettingsCard({
    required this.settings,
    required this.enabled,
    required this.onChanged,
    required this.onEditProvider,
  });

  final DiscoverySettings settings;
  final bool enabled;
  final ValueChanged<DiscoverySettings> onChanged;
  final VoidCallback onEditProvider;

  @override
  Widget build(BuildContext context) {
    final configured = settings.tileUrlTemplate.isNotEmpty &&
        settings.tileAttribution.isNotEmpty;
    final String tilesNote;
    if (!configured) {
      tilesNote = 'متوقفة: لم يُحدد مزوّد الخريطة بعد. تظهر المحلات كقائمة.';
    } else if (settings.tileUrlTemplate.contains('{apiKey}') &&
        !settings.apiKeyConfigured) {
      tilesNote = 'مفتاح المزوّد غير مضاف على الخادم، لذلك تظهر المحلات كقائمة.';
    } else {
      tilesNote = 'لا تفعّلها قبل تأكيد شروط المزوّد للاستخدام التجاري وفي سوريا.';
    }
    return Card(
      child: Column(
        children: [
          SwitchListTile(
            key: const Key('switch-home-ads'),
            value: settings.homeAdsEnabled,
            onChanged: enabled
                ? (v) => onChanged(settings.copyWith(homeAdsEnabled: v))
                : null,
            title: const Text('إظهار الشريط الثانوي'),
            subtitle: const Text('لا يؤثر على الإعلان الرئيسي.'),
          ),
          SwitchListTile(
            key: const Key('switch-map'),
            value: settings.mapEnabled,
            onChanged: enabled
                ? (v) => onChanged(settings.copyWith(mapEnabled: v))
                : null,
            title: const Text('تفعيل شاشة المحلات القريبة'),
            subtitle: const Text('عند إيقافها تختفي إعلانات الخريطة تلقائياً.'),
          ),
          SwitchListTile(
            key: const Key('switch-tiles'),
            value: settings.tilesEnabled,
            onChanged: enabled && (configured || settings.tilesEnabled)
                ? (v) => onChanged(settings.copyWith(tilesEnabled: v))
                : null,
            title: const Text('صور الخريطة'),
            subtitle: Text(tilesNote),
          ),
          ListTile(
            leading: const Icon(Icons.map_outlined),
            title: const Text('مزوّد الخريطة'),
            subtitle:
                Text(configured ? settings.tileAttribution : 'غير محدد'),
            trailing: TextButton(
              key: const Key('edit-map-provider'),
              onPressed: enabled ? onEditProvider : null,
              child: const Text('تعديل'),
            ),
          ),
        ],
      ),
    );
  }
}

class _HomeAdCard extends StatelessWidget {
  const _HomeAdCard({
    required this.ad,
    required this.governorateName,
    required this.enabled,
    required this.onEdit,
    required this.onDelete,
    required this.onToggle,
    super.key,
  });

  final AdminHomeAd ad;
  final String? governorateName;
  final bool enabled;
  final VoidCallback onEdit;
  final VoidCallback onDelete;
  final ValueChanged<bool> onToggle;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final target = switch (ad.destination) {
      HomeAdDestination.store => 'محل: ${ad.storeName ?? 'غير موجود'}',
      HomeAdDestination.offer =>
        'عرض: ${ad.offerTitle ?? 'محذوف'}${ad.storeName == null ? '' : ' — ${ad.storeName}'}',
      _ => ad.destination.labelAr,
    };
    final problem = ad.hiddenReason != null && ad.hiddenReason != 'inactive';
    return Card(
      margin: const EdgeInsets.only(bottom: 12),
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Wrap(
          spacing: 16,
          runSpacing: 10,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            SizedBox(width: 260, child: HomeAdPreview(url: ad.imageUrl)),
            SizedBox(
              width: 380,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(ad.title,
                      style: const TextStyle(fontWeight: FontWeight.w800)),
                  const SizedBox(height: 4),
                  Text(target),
                  Text(
                    '${governorateName ?? 'كل المحافظات'} · '
                    'الترتيب ${ad.displayOrder}',
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                  const SizedBox(height: 4),
                  Text(
                    homeAdStatusLabel(ad),
                    style: TextStyle(
                      fontWeight: FontWeight.w700,
                      color: problem
                          ? scheme.error
                          : ad.isActive
                              ? scheme.primary
                              : scheme.onSurfaceVariant,
                    ),
                  ),
                ],
              ),
            ),
            Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Switch(
                    value: ad.isActive, onChanged: enabled ? onToggle : null),
                IconButton(
                  tooltip: 'تعديل',
                  onPressed: enabled ? onEdit : null,
                  icon: const Icon(Icons.edit_outlined),
                ),
                IconButton(
                  tooltip: 'حذف',
                  onPressed: enabled ? onDelete : null,
                  icon: const Icon(Icons.delete_outline),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

/// The advertisement in the shape and crop customers see on a phone.
class HomeAdPreview extends StatelessWidget {
  const HomeAdPreview({this.bytes, this.url, super.key});

  final List<int>? bytes;
  final String? url;

  @override
  Widget build(BuildContext context) {
    final fill = Theme.of(context).colorScheme.surfaceContainerHighest;
    Widget icon(IconData data) => Center(child: Icon(data));
    final local = bytes;
    final remote = url;
    return ClipRRect(
      borderRadius: BorderRadius.circular(18),
      child: AspectRatio(
        aspectRatio: 10 / 3,
        child: ColoredBox(
          color: fill,
          child: local != null
              ? Image.memory(
                  Uint8List.fromList(local),
                  fit: BoxFit.cover,
                  errorBuilder: (_, __, ___) =>
                      icon(Icons.image_not_supported_outlined),
                )
              : remote != null
                  ? Image.network(
                      remote,
                      fit: BoxFit.cover,
                      errorBuilder: (_, __, ___) =>
                          icon(Icons.image_not_supported_outlined),
                    )
                  : icon(Icons.image_outlined),
        ),
      ),
    );
  }
}

/// Add/edit one advertisement. Saves by itself and stays open with a message
/// when a step fails; pops true when saved, false when it was created but a
/// later step failed and the admin closed it.
class HomeAdEditorDialog extends StatefulWidget {
  const HomeAdEditorDialog({
    required this.repository,
    required this.pickImage,
    required this.governorates,
    required this.stores,
    required this.nextDisplayOrder,
    this.ad,
    super.key,
  });

  final YallaCashRepository repository;
  final OfferImagePicker pickImage;
  final List<Governorate> governorates;

  /// Stores an advertisement may point to: active, with a city.
  final List<PartnerStore> stores;
  final int nextDisplayOrder;
  final AdminHomeAd? ad;

  @override
  State<HomeAdEditorDialog> createState() => _HomeAdEditorDialogState();
}

class _HomeAdEditorDialogState extends State<HomeAdEditorDialog> {
  static const _everywhere = '';

  late final title = TextEditingController(text: widget.ad?.title);
  late final order = TextEditingController(
      text: '${widget.ad?.displayOrder ?? widget.nextDisplayOrder}');
  late var destination = widget.ad?.destination ?? HomeAdDestination.storesMap;
  late String? storeId = widget.stores.any((s) => s.id == widget.ad?.storeId)
      ? widget.ad!.storeId
      : null;
  late String? offerId = widget.ad?.offerId;
  late String governorateId =
      widget.governorates.any((g) => g.id == widget.ad?.governorateId)
          ? widget.ad!.governorateId!
          : _everywhere;
  late var active = widget.ad?.isActive ?? true;

  /// Offers of the chosen store that can still be shown; null while loading.
  List<StoreOffer>? offers = const [];
  StoreLogoUpload? image;
  String? error;
  var saving = false;

  /// The advertisement on the server: set at once after creating it, so a
  /// retry continues with it instead of creating a second one.
  late AdminHomeAd? saved = widget.ad;

  @override
  void initState() {
    super.initState();
    if (destination == HomeAdDestination.offer) unawaited(_loadOffers());
  }

  @override
  void dispose() {
    title.dispose();
    order.dispose();
    super.dispose();
  }

  Future<void> _loadOffers() async {
    final store = storeId;
    if (store == null) {
      setState(() {
        offers = const [];
        offerId = null;
      });
      return;
    }
    setState(() => offers = null);
    List<StoreOffer> loaded;
    try {
      loaded = [
        for (final offer in await widget.repository.listAdminStoreOffers(store))
          if (switch (offer.serverStatus ?? offer.statusAt(DateTime.now())) {
            OfferStatus.active || OfferStatus.scheduled => true,
            _ => false,
          })
            offer,
      ];
    } on Object catch (failure) {
      loaded = const [];
      if (mounted) {
        setState(() => error = _message(failure, 'تعذر تحميل عروض المحل.'));
      }
    }
    if (!mounted || storeId != store) return;
    setState(() {
      offers = loaded;
      if (!loaded.any((offer) => offer.id == offerId)) offerId = null;
    });
  }

  Future<void> _pickImage() async {
    final picked = await widget.pickImage();
    if (!mounted) return;
    setState(() {
      error = picked.error;
      image = picked.image ?? image;
    });
  }

  String? _validate() {
    if (title.text.trim().length < 2) return 'اكتب عنوان الإعلان.';
    if (int.tryParse(order.text.trim()) == null) {
      return 'ترتيب الظهور يجب أن يكون رقماً.';
    }
    if (destination == HomeAdDestination.store && storeId == null) {
      return 'اختر المحل.';
    }
    if (destination == HomeAdDestination.offer && offerId == null) {
      return 'اختر عرضاً قائماً للمحل.';
    }
    if (active && image == null && saved?.imageUrl == null) {
      return 'اختر صورة قبل تفعيل الإعلان.';
    }
    return null;
  }

  Future<void> _save() async {
    if (saving) return;
    final problem = _validate();
    setState(() {
      error = problem;
      saving = problem == null;
    });
    if (problem != null) return;
    final draft = HomeAdDraft(
      title: title.text.trim(),
      destination: destination,
      storeId: storeId,
      offerId: offerId,
      governorateId: governorateId == _everywhere ? null : governorateId,
      displayOrder: int.parse(order.text.trim()),
    );
    try {
      final existing = saved;
      var current = existing == null
          ? await widget.repository.createHomeAd(draft)
          : await widget.repository.updateHomeAd(existing.id, draft);
      saved = current;
      final upload = image;
      if (upload != null) {
        current = saved =
            await widget.repository.setHomeAdImage(current.id, upload);
        image = null;
      }
      if (current.isActive != active) {
        saved = await widget.repository
            .setHomeAdActive(current.id, active: active);
      }
      if (mounted) Navigator.pop(context, true);
    } on Object catch (failure) {
      if (!mounted) return;
      setState(() {
        saving = false;
        error = _message(failure, 'تعذر حفظ الإعلان.');
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final needsStore = destination == HomeAdDestination.store ||
        destination == HomeAdDestination.offer;
    final loadedOffers = offers;
    return AlertDialog(
      title: Text(widget.ad == null ? 'إضافة إعلان' : 'تعديل الإعلان'),
      content: SizedBox(
        width: 520,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text('المعاينة كما تظهر في التطبيق',
                  style: Theme.of(context).textTheme.labelLarge),
              const SizedBox(height: 8),
              HomeAdPreview(bytes: image?.bytes, url: saved?.imageUrl),
              const SizedBox(height: 8),
              Align(
                alignment: AlignmentDirectional.centerStart,
                child: OutlinedButton.icon(
                  key: const Key('pick-home-ad-image'),
                  onPressed: saving ? null : _pickImage,
                  icon: const Icon(Icons.image_outlined),
                  label: const Text('اختيار صورة (1200×360)'),
                ),
              ),
              const SizedBox(height: 10),
              TextField(
                key: const Key('home-ad-title'),
                controller: title,
                maxLength: 120,
                decoration: const InputDecoration(
                  labelText: 'العنوان',
                  helperText: 'لا يُكتب فوق الصورة، ويقرؤه قارئ الشاشة.',
                ),
              ),
              const SizedBox(height: 10),
              DropdownButtonFormField<HomeAdDestination>(
                key: const Key('home-ad-destination'),
                initialValue: destination,
                isExpanded: true,
                decoration:
                    const InputDecoration(labelText: 'ماذا يفتح الإعلان؟'),
                items: [
                  for (final item in HomeAdDestination.values)
                    DropdownMenuItem(value: item, child: Text(item.labelAr)),
                ],
                onChanged: (value) {
                  setState(() => destination = value ?? destination);
                  if (destination == HomeAdDestination.offer) {
                    unawaited(_loadOffers());
                  }
                },
              ),
              if (needsStore) ...[
                const SizedBox(height: 10),
                DropdownButtonFormField<String>(
                  key: const Key('home-ad-store'),
                  initialValue: storeId,
                  isExpanded: true,
                  decoration: const InputDecoration(labelText: 'المحل'),
                  items: [
                    for (final store in widget.stores)
                      DropdownMenuItem(
                          value: store.id,
                          child: Text('${store.name} — ${store.category}',
                              overflow: TextOverflow.ellipsis)),
                  ],
                  onChanged: (value) {
                    setState(() => storeId = value);
                    if (destination == HomeAdDestination.offer) {
                      unawaited(_loadOffers());
                    }
                  },
                ),
              ],
              if (destination == HomeAdDestination.offer) ...[
                const SizedBox(height: 10),
                if (loadedOffers == null)
                  const LinearProgressIndicator()
                else
                  DropdownButtonFormField<String>(
                    key: ValueKey('home-ad-offer-$storeId'),
                    initialValue: offerId,
                    isExpanded: true,
                    decoration: InputDecoration(
                      labelText: 'العرض',
                      helperText: storeId != null && loadedOffers.isEmpty
                          ? 'لا توجد عروض قائمة لهذا المحل.'
                          : 'يختفي الإعلان تلقائياً عند انتهاء العرض.',
                    ),
                    items: [
                      for (final offer in loadedOffers)
                        DropdownMenuItem(
                            value: offer.id,
                            child: Text(offer.title,
                                overflow: TextOverflow.ellipsis)),
                    ],
                    onChanged: (value) => setState(() => offerId = value),
                  ),
              ],
              const SizedBox(height: 10),
              DropdownButtonFormField<String>(
                initialValue: governorateId,
                isExpanded: true,
                decoration: const InputDecoration(labelText: 'يظهر في'),
                items: [
                  const DropdownMenuItem(
                      value: _everywhere, child: Text('كل المحافظات')),
                  for (final governorate in widget.governorates)
                    DropdownMenuItem(
                        value: governorate.id,
                        child: Text(governorate.nameAr)),
                ],
                onChanged: (value) =>
                    setState(() => governorateId = value ?? _everywhere),
              ),
              const SizedBox(height: 10),
              TextField(
                key: const Key('home-ad-order'),
                controller: order,
                keyboardType: TextInputType.number,
                decoration: const InputDecoration(
                  labelText: 'ترتيب الظهور',
                  helperText: 'الرقم الأصغر يظهر أولاً.',
                ),
              ),
              SwitchListTile(
                key: const Key('home-ad-active'),
                contentPadding: EdgeInsets.zero,
                value: active,
                onChanged: (value) => setState(() => active = value),
                title: const Text('نشط'),
              ),
              if (error != null)
                Text(
                  error!,
                  key: const Key('home-ad-error'),
                  style:
                      TextStyle(color: Theme.of(context).colorScheme.error),
                ),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: saving
              ? null
              // False: the list must reload if something was already saved.
              : () => Navigator.pop(
                  context, identical(saved, widget.ad) ? null : false),
          child: const Text('إلغاء'),
        ),
        FilledButton(
          key: const Key('save-home-ad'),
          style: FilledButton.styleFrom(minimumSize: const Size(0, 44)),
          onPressed: saving ? null : _save,
          child: Text(saving ? 'جارٍ الحفظ...' : 'حفظ'),
        ),
      ],
    );
  }
}

/// Where map pictures come from. The provider key is never typed here: it
/// belongs on the server, and the URL refers to it as {apiKey}.
class _MapProviderDialog extends StatefulWidget {
  const _MapProviderDialog({required this.settings});

  final DiscoverySettings settings;

  @override
  State<_MapProviderDialog> createState() => _MapProviderDialogState();
}

class _MapProviderDialogState extends State<_MapProviderDialog> {
  late final url =
      TextEditingController(text: widget.settings.tileUrlTemplate);
  late final credit =
      TextEditingController(text: widget.settings.tileAttribution);
  late final creditUrl =
      TextEditingController(text: widget.settings.tileAttributionUrl);
  String? error;

  @override
  void dispose() {
    url.dispose();
    credit.dispose();
    creditUrl.dispose();
    super.dispose();
  }

  void _fillGeoapify() => setState(() {
        url.text = 'https://maps.geoapify.com/v1/tile/osm-bright/'
            '{z}/{x}/{y}.png?apiKey={apiKey}';
        credit.text = 'Powered by Geoapify · © OpenMapTiles';
        creditUrl.text = 'https://www.geoapify.com/';
      });

  void _save() {
    final template = url.text.trim();
    if (template.isNotEmpty) {
      if (!template.startsWith('https://') ||
          !['{z}', '{x}', '{y}'].every(template.contains)) {
        setState(() =>
            error = 'الرابط يجب أن يبدأ بـ https:// ويحتوي {z} و{x} و{y}.');
        return;
      }
      if (credit.text.trim().isEmpty) {
        setState(() => error = 'اكتب نص نسبة الخريطة الذي يشترطه المزوّد.');
        return;
      }
    }
    Navigator.pop(
      context,
      widget.settings.copyWith(
        tileUrlTemplate: template,
        tileAttribution: credit.text.trim(),
        tileAttributionUrl: creditUrl.text.trim(),
        // Without a provider there is nothing to show.
        tilesEnabled: template.isEmpty ? false : null,
      ),
    );
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
        title: const Text('مزوّد الخريطة'),
        content: SizedBox(
          width: 520,
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                TextButton.icon(
                  onPressed: _fillGeoapify,
                  icon: const Icon(Icons.auto_fix_high_rounded),
                  label: const Text('تعبئة إعدادات Geoapify'),
                ),
                const SizedBox(height: 8),
                TextField(
                  key: const Key('tile-url'),
                  controller: url,
                  textDirection: TextDirection.ltr,
                  decoration: const InputDecoration(
                    labelText: 'رابط صور الخريطة',
                    helperMaxLines: 2,
                    helperText: 'لا تكتب المفتاح هنا. اكتب {apiKey} وأضف '
                        'المفتاح على الخادم باسم MAP_TILE_API_KEY.',
                  ),
                ),
                const SizedBox(height: 10),
                TextField(
                  key: const Key('tile-credit'),
                  controller: credit,
                  decoration: const InputDecoration(
                    labelText: 'نص نسبة المزوّد',
                    helperText: 'نسبة OpenStreetMap تظهر دائماً تلقائياً.',
                  ),
                ),
                const SizedBox(height: 10),
                TextField(
                  controller: creditUrl,
                  textDirection: TextDirection.ltr,
                  decoration:
                      const InputDecoration(labelText: 'رابط نسبة المزوّد'),
                ),
                if (error != null)
                  Padding(
                    padding: const EdgeInsets.only(top: 8),
                    child: Text(error!,
                        style: TextStyle(
                            color: Theme.of(context).colorScheme.error)),
                  ),
              ],
            ),
          ),
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('إلغاء')),
          FilledButton(
              style: FilledButton.styleFrom(minimumSize: const Size(0, 44)),
              onPressed: _save,
              child: const Text('حفظ')),
        ],
      );
}
