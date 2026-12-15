import 'dart:async';

import 'package:equatable/equatable.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:yalla_cash_core/src/core/failure.dart';
import 'package:yalla_cash_core/src/domain/yalla_cash_repository.dart';
import 'package:yalla_cash_core/src/models.dart';

/// Nearby stores map and the secondary Home advertisements.
///
/// Everything here is independent of the main banners ([Banner]) and of the
/// customer's saved city: browsing another city on the map changes nothing in
/// the account.

/// Resolves a server-relative image path to an absolute URL.
typedef DiscoveryUrlResolver = String? Function(Object? value);

YallaCashFailure _invalid(String field) => YallaCashFailure(
      code: 'invalid_response',
      message: 'استجابة الخادم غير متوقعة.',
      details: 'discovery: $field',
    );

String _str(Object? value, String field) =>
    value is String ? value : throw _invalid(field);

double? _num(Object? value) => value is num ? value.toDouble() : null;

Map<String, Object?>? _mapOrNull(Object? value) =>
    value is Map ? value.cast<String, Object?>() : null;

// ---------------------------------------------------------------------------
// Map stores
// ---------------------------------------------------------------------------

/// A partner store as the map sees it. It has no commission rate: the server
/// never sends it here.
class MapStore extends Equatable {
  const MapStore({
    required this.id,
    required this.name,
    required this.category,
    required this.governorateId,
    this.city = '',
    this.cityId,
    this.location = '',
    this.description = '',
    this.logoUrl,
    this.iconSeed = 0,
    this.coordinates,
    this.activeOfferCount = 0,
  });

  factory MapStore.fromJson(
    Map<String, Object?> json,
    DiscoveryUrlResolver resolveUrl,
  ) =>
      MapStore(
        id: _str(json['id'], 'store.id'),
        name: _str(json['name'], 'store.name'),
        category: _str(json['category'], 'store.category'),
        governorateId: _str(json['governorateId'], 'store.governorateId'),
        city: json['city'] as String? ?? '',
        cityId: json['cityId'] as String?,
        location: json['location'] as String? ?? '',
        description: json['description'] as String? ?? '',
        logoUrl: resolveUrl(json['logoUrl']),
        iconSeed: (json['iconSeed'] as num?)?.toInt() ?? 0,
        coordinates: StoreCoordinates.fromPair(
            _num(json['latitude']), _num(json['longitude'])),
        activeOfferCount: (json['activeOfferCount'] as num?)?.toInt() ?? 0,
      );

  final String id;
  final String name;
  final String category;
  final String governorateId;
  final String city;
  final String? cityId;
  final String location;
  final String description;
  final String? logoUrl;
  final int iconSeed;

  /// Null when no verified position was entered for the store.
  final StoreCoordinates? coordinates;

  /// Offers customers can see right now.
  final int activeOfferCount;

  /// For the existing store page. The commission rate is not known here and
  /// the customer app never shows it.
  PartnerStore toPartnerStore() => PartnerStore(
        id: id,
        name: name,
        category: category,
        commissionRate: 0,
        description: description,
        location: location.isEmpty ? city : location,
        iconSeed: iconSeed,
        governorateId: governorateId,
        cityId: cityId,
        logoUrl: logoUrl,
        coordinates: coordinates,
      );

  @override
  List<Object?> get props => [
        id,
        name,
        category,
        governorateId,
        city,
        cityId,
        location,
        description,
        logoUrl,
        iconSeed,
        coordinates,
        activeOfferCount,
      ];
}

/// One line of required map credit, with its link.
class MapAttribution extends Equatable {
  const MapAttribution(this.text, [this.url]);

  final String text;
  final String? url;

  @override
  List<Object?> get props => [text, url];
}

/// Where the map pictures come from. Sent by the server, so the provider can
/// be changed or switched off without an app update.
class MapTiles extends Equatable {
  const MapTiles({
    required this.urlTemplate,
    required this.attribution,
    this.maxZoom = 18,
  });

  final String urlTemplate;
  final int maxZoom;
  final List<MapAttribution> attribution;

  @override
  List<Object?> get props => [urlTemplate, maxZoom, attribution];
}

class StoreMapSettings extends Equatable {
  const StoreMapSettings({required this.enabled, this.tiles});

  static const disabled = StoreMapSettings(enabled: false);

  factory StoreMapSettings.fromJson(Map<String, Object?> json) {
    if (json['enabled'] != true) return disabled;
    final tiles = _mapOrNull(json['tiles']);
    final template = tiles?['urlTemplate'];
    final credits = tiles?['attribution'];
    final attribution = [
      if (credits is List)
        for (final item in credits.map(_mapOrNull).nonNulls)
          if (item['text'] case final String text when text.trim().isNotEmpty)
            MapAttribution(text.trim(), item['url'] as String?),
    ];
    // Without an https template and its credit line the map is not drawn.
    if (template is! String ||
        !template.startsWith('https://') ||
        attribution.isEmpty) {
      return const StoreMapSettings(enabled: true);
    }
    return StoreMapSettings(
      enabled: true,
      tiles: MapTiles(
        urlTemplate: template,
        maxZoom: (tiles?['maxZoom'] as num?)?.toInt() ?? 18,
        attribution: attribution,
      ),
    );
  }

  final bool enabled;

  /// Null while map pictures are off: the app shows the store list instead.
  final MapTiles? tiles;

  @override
  List<Object?> get props => [enabled, tiles];
}

// ---------------------------------------------------------------------------
// Secondary advertisements
// ---------------------------------------------------------------------------

enum HomeAdDestination {
  none('NONE', 'بدون إجراء'),
  storesMap('STORES_MAP', 'خريطة المحلات القريبة'),
  store('STORE', 'صفحة محل'),
  offer('OFFER', 'عرض قائم');

  const HomeAdDestination(this.wireName, this.labelAr);

  final String wireName;
  final String labelAr;

  /// An unknown destination (a newer server) is null, never guessed.
  static HomeAdDestination? tryParse(Object? value) {
    if (value is! String) return null;
    for (final item in values) {
      if (item.wireName == value.toUpperCase()) return item;
    }
    return null;
  }
}

/// One advertisement as customers see it.
class HomeAd extends Equatable {
  const HomeAd({
    required this.id,
    required this.title,
    required this.imageUrl,
    this.destination = HomeAdDestination.none,
    this.store,
    this.offerId,
  });

  /// An unknown destination, or a store/offer ad without its store, becomes
  /// a plain picture: tapping it does nothing rather than something wrong.
  factory HomeAd.fromJson(
    Map<String, Object?> json,
    DiscoveryUrlResolver resolveUrl,
  ) {
    final store = _mapOrNull(json['store']);
    final target = store == null ? null : MapStore.fromJson(store, resolveUrl);
    var destination =
        HomeAdDestination.tryParse(json['destination']) ?? HomeAdDestination.none;
    if (target == null &&
        (destination == HomeAdDestination.store ||
            destination == HomeAdDestination.offer)) {
      destination = HomeAdDestination.none;
    }
    return HomeAd(
      id: _str(json['id'], 'ad.id'),
      title: _str(json['title'], 'ad.title'),
      imageUrl: resolveUrl(json['imageUrl']) ?? (throw _invalid('ad.imageUrl')),
      destination: destination,
      store: target,
      offerId: json['offerId'] as String?,
    );
  }

  final String id;
  final String title;
  final String imageUrl;
  final HomeAdDestination destination;

  /// The store a [HomeAdDestination.store] or [HomeAdDestination.offer] ad
  /// opens.
  final MapStore? store;
  final String? offerId;

  bool get isTappable => destination != HomeAdDestination.none;

  @override
  List<Object?> get props =>
      [id, title, imageUrl, destination, store, offerId];
}

/// Fields an admin edits. The image and the active switch are separate calls.
class HomeAdDraft {
  const HomeAdDraft({
    required this.title,
    required this.destination,
    this.storeId,
    this.offerId,
    this.governorateId,
    this.displayOrder = 0,
  });

  final String title;
  final HomeAdDestination destination;
  final String? storeId;
  final String? offerId;
  final String? governorateId;
  final int displayOrder;

  Map<String, Object?> toJson() => {
        'title': title,
        'destination': destination.wireName,
        if (destination == HomeAdDestination.store) 'storeId': storeId,
        if (destination == HomeAdDestination.offer) 'offerId': offerId,
        'governorateId': governorateId,
        'displayOrder': displayOrder,
      };
}

/// One advertisement as the admin manages it.
class AdminHomeAd extends Equatable {
  const AdminHomeAd({
    required this.id,
    required this.title,
    required this.destination,
    this.storeId,
    this.storeName,
    this.offerId,
    this.offerTitle,
    this.governorateId,
    this.imageUrl,
    this.isActive = false,
    this.displayOrder = 0,
    this.hiddenReason,
  });

  factory AdminHomeAd.fromJson(
    Map<String, Object?> json,
    DiscoveryUrlResolver resolveUrl,
  ) =>
      AdminHomeAd(
        id: _str(json['id'], 'ad.id'),
        title: _str(json['title'], 'ad.title'),
        destination: HomeAdDestination.tryParse(json['destination']) ??
            (throw _invalid('ad.destination')),
        storeId: json['storeId'] as String?,
        storeName: json['storeName'] as String?,
        offerId: json['offerId'] as String?,
        offerTitle: json['offerTitle'] as String?,
        governorateId: json['governorateId'] as String?,
        imageUrl: resolveUrl(json['imageUrl']),
        isActive: json['isActive'] == true,
        displayOrder: (json['displayOrder'] as num?)?.toInt() ?? 0,
        hiddenReason: json['hiddenReason'] as String?,
      );

  final String id;
  final String title;
  final HomeAdDestination destination;

  /// The store of a store ad, or the store that owns the offer of an offer ad.
  final String? storeId;
  final String? storeName;
  final String? offerId;
  final String? offerTitle;
  final String? governorateId;
  final String? imageUrl;
  final bool isActive;
  final int displayOrder;

  /// Why customers do not see the ad now (`inactive`, `no_image`,
  /// `store_unavailable`, `offer_unavailable`, `map_disabled`,
  /// `carousel_disabled`), or null when they do.
  final String? hiddenReason;

  @override
  List<Object?> get props => [
        id,
        title,
        destination,
        storeId,
        storeName,
        offerId,
        offerTitle,
        governorateId,
        imageUrl,
        isActive,
        displayOrder,
        hiddenReason,
      ];
}

/// Admin settings of the secondary carousel and the map.
class DiscoverySettings extends Equatable {
  const DiscoverySettings({
    this.homeAdsEnabled = true,
    this.mapEnabled = false,
    this.tilesEnabled = false,
    this.tileUrlTemplate = '',
    this.tileAttribution = '',
    this.tileAttributionUrl = '',
    this.tileMaxZoom = 18,
    this.apiKeyConfigured = false,
  });

  factory DiscoverySettings.fromJson(Map<String, Object?> json) =>
      DiscoverySettings(
        homeAdsEnabled: json['homeAdsEnabled'] == true,
        mapEnabled: json['mapEnabled'] == true,
        tilesEnabled: json['tilesEnabled'] == true,
        tileUrlTemplate: json['tileUrlTemplate'] as String? ?? '',
        tileAttribution: json['tileAttribution'] as String? ?? '',
        tileAttributionUrl: json['tileAttributionUrl'] as String? ?? '',
        tileMaxZoom: (json['tileMaxZoom'] as num?)?.toInt() ?? 18,
        apiKeyConfigured: json['apiKeyConfigured'] == true,
      );

  final bool homeAdsEnabled;
  final bool mapEnabled;
  final bool tilesEnabled;
  final String tileUrlTemplate;
  final String tileAttribution;
  final String tileAttributionUrl;
  final int tileMaxZoom;

  /// Whether the server has a provider key. The key itself is never sent.
  final bool apiKeyConfigured;

  DiscoverySettings copyWith({
    bool? homeAdsEnabled,
    bool? mapEnabled,
    bool? tilesEnabled,
    String? tileUrlTemplate,
    String? tileAttribution,
    String? tileAttributionUrl,
    int? tileMaxZoom,
  }) =>
      DiscoverySettings(
        homeAdsEnabled: homeAdsEnabled ?? this.homeAdsEnabled,
        mapEnabled: mapEnabled ?? this.mapEnabled,
        tilesEnabled: tilesEnabled ?? this.tilesEnabled,
        tileUrlTemplate: tileUrlTemplate ?? this.tileUrlTemplate,
        tileAttribution: tileAttribution ?? this.tileAttribution,
        tileAttributionUrl: tileAttributionUrl ?? this.tileAttributionUrl,
        tileMaxZoom: tileMaxZoom ?? this.tileMaxZoom,
        apiKeyConfigured: apiKeyConfigured,
      );

  Map<String, Object?> toJson() => {
        'homeAdsEnabled': homeAdsEnabled,
        'mapEnabled': mapEnabled,
        'tilesEnabled': tilesEnabled,
        'tileUrlTemplate': tileUrlTemplate,
        'tileAttribution': tileAttribution,
        'tileAttributionUrl': tileAttributionUrl,
        'tileMaxZoom': tileMaxZoom,
      };

  @override
  List<Object?> get props => [
        homeAdsEnabled,
        mapEnabled,
        tilesEnabled,
        tileUrlTemplate,
        tileAttribution,
        tileAttributionUrl,
        tileMaxZoom,
        apiKeyConfigured,
      ];
}

// ---------------------------------------------------------------------------
// Cubits
// ---------------------------------------------------------------------------

/// The secondary advertisements on Home. Failures are silent: an older server
/// without this endpoint, or a lost connection, only means no (new) ads, and
/// never disturbs the rest of Home.
class HomeAdsCubit extends Cubit<List<HomeAd>> {
  HomeAdsCubit(this._repository) : super(const []);

  final YallaCashRepository _repository;
  String? _governorateId;
  var _request = 0;

  /// Keeps the current ads until the new ones arrive, unless the customer
  /// moved to another governorate (their ads may not apply there).
  Future<void> load(String? governorateId) async {
    final request = ++_request;
    if (governorateId != _governorateId) {
      _governorateId = governorateId;
      _show(const []);
    }
    try {
      final ads = await _repository.listHomeAds(governorateId: governorateId);
      if (!isClosed && request == _request) _show(ads);
    } on Object catch (error) {
      debugPrint('HOME ADS: not loaded ($error)');
    }
  }

  /// Equal lists are not emitted, so a refresh without changes never
  /// restarts the carousel.
  void _show(List<HomeAd> ads) {
    if (!listEquals(ads, state)) emit(List.unmodifiable(ads));
  }
}

class StoresMapState extends Equatable {
  const StoresMapState({
    this.status = LoadStatus.initial,
    this.settings = StoreMapSettings.disabled,
    this.governorates = const [],
    this.governorateId,
    this.city,
    this.category,
    this.stores = const [],
    this.failure,
  });

  final LoadStatus status;
  final StoreMapSettings settings;
  final List<Governorate> governorates;
  final String? governorateId;

  /// The browsed city; null means the whole governorate.
  final City? city;

  /// Null means every category.
  final String? category;

  /// Every eligible store of the browsed place, whatever the [category].
  final List<MapStore> stores;
  final YallaCashFailure? failure;

  /// Categories of the loaded stores, in their order, without repeats.
  List<String> get categories =>
      {for (final store in stores) store.category}.toList();

  /// The list view: stores with and without coordinates.
  List<MapStore> get visibleStores => category == null
      ? stores
      : [for (final s in stores) if (s.category == category) s];

  /// The map view: only stores with a verified position.
  List<MapStore> get pinnedStores =>
      [for (final s in visibleStores) if (s.coordinates != null) s];

  String? get governorateName {
    for (final g in governorates) {
      if (g.id == governorateId) return g.nameAr;
    }
    return null;
  }

  @override
  List<Object?> get props => [
        status,
        settings,
        governorates,
        governorateId,
        city?.id,
        category,
        stores,
        failure,
      ];
}

/// Browsing state of the stores map. Deliberately separate from
/// `CustomerAppCubit`: choosing a city here never changes the saved city.
class StoresMapCubit extends Cubit<StoresMapState> {
  StoresMapCubit(this._repository) : super(const StoresMapState());

  final YallaCashRepository _repository;
  var _request = 0;

  /// Opens on the customer's own city. Safe to call again as a retry: the
  /// place chosen on the map in the meantime is kept.
  Future<void> start({String? governorateId, String? cityId}) async {
    final request = ++_request;
    final place = state.governorateId ?? governorateId;
    emit(StoresMapState(
      status: LoadStatus.loading,
      settings: state.settings,
      governorates: state.governorates,
      governorateId: place,
      city: state.city,
      category: state.category,
      stores: state.stores,
    ));
    try {
      final settings = await _settings();
      if (!settings.enabled) {
        if (_current(request)) {
          emit(const StoresMapState(status: LoadStatus.success));
        }
        return;
      }
      final governorates = await _repository.listActiveGovernorates();
      final chosen = governorates.any((g) => g.id == place)
          ? place
          : governorates.firstOrNull?.id;
      // A city is only ever shown with its own governorate: a kept or saved
      // city of another governorate is dropped (whole governorate instead).
      var city = state.city;
      if (city != null && city.governorateId != chosen) city = null;
      if (city == null && cityId != null && chosen == governorateId) {
        final cities = await listCities(chosen!);
        city = cities
            .where((c) => c.id == cityId && c.governorateId == chosen)
            .firstOrNull;
      }
      final stores = await _repository.listMapStores(
          governorateId: chosen, cityId: city?.id);
      if (!_current(request)) return;
      emit(StoresMapState(
        status: LoadStatus.success,
        settings: settings,
        governorates: governorates,
        governorateId: chosen,
        city: city,
        category: _keep(state.category, stores),
        stores: stores,
      ));
    } on Object catch (error) {
      _fail(request, error);
    }
  }

  /// Shows another place on the map only; [city] null = whole governorate.
  Future<void> browse(String governorateId, City? city) async {
    final request = ++_request;
    // Never pair a governorate with another governorate's city.
    if (city != null && city.governorateId != governorateId) city = null;
    StoresMapState next(LoadStatus status, List<MapStore> stores) =>
        StoresMapState(
          status: status,
          settings: state.settings,
          governorates: state.governorates,
          governorateId: governorateId,
          city: city,
          category: _keep(state.category, stores),
          stores: stores,
        );
    // The previous city's stores must not show under the new city's name.
    emit(next(LoadStatus.loading, const []));
    try {
      final stores = await _repository.listMapStores(
          governorateId: governorateId, cityId: city?.id);
      if (_current(request)) emit(next(LoadStatus.success, stores));
    } on Object catch (error) {
      _fail(request, error);
    }
  }

  void selectCategory(String? category) => emit(StoresMapState(
        status: state.status,
        settings: state.settings,
        governorates: state.governorates,
        governorateId: state.governorateId,
        city: state.city,
        category: category,
        stores: state.stores,
        failure: state.failure,
      ));

  Future<List<City>> listCities(String governorateId) =>
      _repository.listActiveCities(governorateId: governorateId);

  /// A server without the map endpoint (404) is the same as "switched off".
  Future<StoreMapSettings> _settings() async {
    try {
      return await _repository.getStoreMapSettings();
    } on YallaCashFailure catch (failure) {
      if (failure.statusCode == 404) return StoreMapSettings.disabled;
      rethrow;
    }
  }

  static String? _keep(String? category, List<MapStore> stores) =>
      stores.any((s) => s.category == category) ? category : null;

  bool _current(int request) => !isClosed && request == _request;

  void _fail(int request, Object error) {
    if (!_current(request)) return;
    emit(StoresMapState(
      status: LoadStatus.failure,
      settings: state.settings,
      governorates: state.governorates,
      governorateId: state.governorateId,
      city: state.city,
      category: state.category,
      stores: state.stores,
      failure: error is YallaCashFailure
          ? error
          : YallaCashFailure(
              code: 'unexpected_error',
              message: 'حدث خطأ غير متوقع. حاول مرة أخرى.',
              details: error,
            ),
    ));
  }
}
