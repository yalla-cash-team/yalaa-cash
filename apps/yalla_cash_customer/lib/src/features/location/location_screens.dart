part of '../../customer_app.dart';

class CustomerGovernorateGate extends StatefulWidget {
  const CustomerGovernorateGate({
    required this.cubit,
    required this.state,
    required this.repository,
    required this.darkMode,
    required this.onDarkModeChanged,
    this.proximity,
    super.key,
  });

  final CustomerAppCubit cubit;
  final CustomerAppState state;
  final YallaCashRepository repository;
  final bool darkMode;
  final ValueChanged<bool> onDarkModeChanged;
  final ProximityController? proximity;

  @override
  State<CustomerGovernorateGate> createState() =>
      _CustomerGovernorateGateState();
}

class _CustomerGovernorateGateState extends State<CustomerGovernorateGate> {
  List<Governorate> governorates = const [];
  bool loading = true;
  String? error;

  // Step 2: the active cities of the selected governorate. null = still
  // loading; a governorate without cities falls back to its whole list.
  List<City>? cities;
  String? _citiesFor;
  String? citiesError;
  bool editingGovernorate = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final stopwatch = Stopwatch()..start();
    try {
      final items = await widget.repository.listActiveGovernorates();
      final selectedId = widget.state.customer?.governorateId;
      if (!mounted) return;
      setState(() {
        governorates = items.where((item) => item.isActive).toList()
          ..sort((a, b) => a.displayOrder.compareTo(b.displayOrder));
        loading = false;
        error = null;
      });
      if (kDebugMode) {
        debugPrint(
          'CUSTOMER_STARTUP governorate_validation_ms=${stopwatch.elapsedMilliseconds}',
        );
      }
      if (selectedId != null &&
          governorates.any((item) => item.id == selectedId)) {
        return;
      }
    } catch (_) {
      if (!mounted) return;
      setState(() {
        loading = false;
        error = 'تعذر تحميل المحافظات المتاحة. حاول مرة أخرى.';
      });
    }
  }

  String? _cityName() {
    final id = widget.state.customer?.cityId;
    final list = cities;
    if (id == null || list == null) return null;
    for (final city in list) {
      if (city.id == id) return city.nameAr;
    }
    return null;
  }

  Future<void> _loadCities(String governorateId) async {
    try {
      final items = await widget.repository
          .listActiveCities(governorateId: governorateId);
      if (!mounted || _citiesFor != governorateId) return;
      setState(() {
        cities = items.where((item) => item.isActive).toList()
          ..sort((a, b) => a.displayOrder.compareTo(b.displayOrder));
        citiesError = null;
      });
    } catch (_) {
      if (!mounted || _citiesFor != governorateId) return;
      setState(() {
        cities = const [];
        citiesError = 'تعذر تحميل المدن المتاحة. حاول مرة أخرى.';
      });
    }
  }

  void _retryCities() {
    final id = _citiesFor;
    if (id == null) return;
    setState(() {
      cities = null;
      citiesError = null;
    });
    _loadCities(id);
  }

  Future<void> _selectCity(City city) async {
    try {
      await widget.cubit.updateCity(city.id);
      if (!mounted) return;
      if (widget.cubit.state.failure != null) {
        setState(() =>
            citiesError = _customerFailureMessage(widget.cubit.state.failure));
      }
    } catch (_) {
      if (!mounted) return;
      setState(() => citiesError = 'تعذر حفظ المدينة المختارة. حاول مرة أخرى.');
    }
  }

  Future<void> _select(Governorate governorate) async {
    if (editingGovernorate &&
        governorate.id == widget.state.customer?.governorateId) {
      // Same governorate again: keep the saved city, just go back to step 2.
      setState(() => editingGovernorate = false);
      return;
    }
    setState(() => loading = true);
    try {
      await widget.cubit.updateGovernorate(governorate.id);
      if (!mounted) return;
      if (widget.cubit.state.failure != null) {
        setState(() {
          loading = false;
          error = _customerFailureMessage(widget.cubit.state.failure);
        });
        return;
      }
      setState(() {
        loading = false;
        editingGovernorate = false;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        loading = false;
        error = 'تعذر حفظ المحافظة المختارة. حاول مرة أخرى.';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final selectedId = widget.state.customer?.governorateId;
    final hasProfileGovernorate = selectedId != null && selectedId.isNotEmpty;
    final validSelection =
        selectedId != null && governorates.any((item) => item.id == selectedId);
    if (validSelection || (loading && hasProfileGovernorate)) {
      if (validSelection) {
        if (_citiesFor != selectedId) {
          // The governorate changed: forget the old cities and fetch anew.
          _citiesFor = selectedId;
          cities = null;
          citiesError = null;
          scheduleMicrotask(() => _loadCities(selectedId));
        }
        final customer = widget.state.customer!;
        if (editingGovernorate) {
          void back() => setState(() => editingGovernorate = false);
          return BackStep(
            enabled: true,
            onBack: back,
            child: GovernorateSelectionScreen(
              governorates: governorates,
              error: error,
              onRetry: _load,
              onSelected: _select,
              step: 1,
              onBack: back,
            ),
          );
        }
        final loaded = cities;
        final savedCity = customer.cityId;
        final savedStillValid = savedCity != null &&
            (loaded == null || loaded.any((c) => c.id == savedCity));
        if (!savedStillValid) {
          if (loaded == null) {
            return const Scaffold(
                body: Center(child: CircularProgressIndicator()));
          }
          // A governorate with cities needs a city; one without keeps the
          // governorate-wide list.
          if (loaded.isNotEmpty || citiesError != null) {
            return CitySelectionScreen(
              governorateName: customer.governorate,
              cities: loaded,
              error: citiesError,
              onRetry: _retryCities,
              onSelected: _selectCity,
              onChangeGovernorate: () =>
                  setState(() => editingGovernorate = true),
            );
          }
        }
      }
      return CustomerShell(
        cubit: widget.cubit,
        state: widget.state,
        repository: widget.repository,
        darkMode: widget.darkMode,
        onDarkModeChanged: widget.onDarkModeChanged,
        cityName: _cityName(),
        proximity: widget.proximity,
      );
    }
    if (loading) {
      return const Scaffold(body: Center(child: CircularProgressIndicator()));
    }
    return GovernorateSelectionScreen(
      governorates: governorates,
      error: error,
      onRetry: _load,
      onSelected: _select,
    );
  }
}

class GovernorateSelectionScreen extends StatelessWidget {
  const GovernorateSelectionScreen({
    required this.governorates,
    required this.onSelected,
    this.error,
    this.onRetry,
    this.step,
    this.onBack,
    super.key,
  });

  final List<Governorate> governorates;
  final String? error;
  final Future<void> Function(Governorate) onSelected;
  final VoidCallback? onRetry;

  /// Shows "الخطوة 1 من 2" when the picker has a city step.
  final int? step;
  final VoidCallback? onBack;

  @override
  Widget build(BuildContext context) => _LocationPage(
        step: step,
        onBack: onBack,
        title: 'اختر محافظتك',
        subtitle: 'نعرض لك المحلات والعروض المتاحة في محافظتك.',
        error: error,
        onRetry: onRetry,
        children: [
          if (governorates.isEmpty && error == null)
            const _LocationEmpty(text: 'لا توجد محافظات متاحة حالياً.')
          else
            for (final governorate in governorates)
              _LocationRow(
                icon: Icons.location_on_outlined,
                label: governorate.nameAr,
                onTap: () => onSelected(governorate),
              ),
        ],
      );
}

/// Small "الخطوة n من 2" caption shared by the two location steps.
class _LocationStepLabel extends StatelessWidget {
  const _LocationStepLabel({required this.step});

  final int step;

  @override
  Widget build(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    return Text(
      'الخطوة $step من 2',
      key: const Key('location-step'),
      style: Theme.of(context).textTheme.labelLarge?.copyWith(
            fontWeight: FontWeight.w700,
            color: dark ? YcBrand.sky : YcBrand.signal,
          ),
    );
  }
}

/// Step 2 of the location picker: the active cities of one governorate.
class CitySelectionScreen extends StatelessWidget {
  const CitySelectionScreen({
    required this.governorateName,
    required this.cities,
    required this.onSelected,
    this.error,
    this.onRetry,
    this.onChangeGovernorate,
    this.onBack,
    super.key,
  });

  final String governorateName;
  final List<City> cities;
  final String? error;
  final Future<void> Function(City) onSelected;
  final VoidCallback? onRetry;

  /// Returns to step 1 (shown as a text button under the list).
  final VoidCallback? onChangeGovernorate;
  final VoidCallback? onBack;

  @override
  Widget build(BuildContext context) => _LocationPage(
        listKey: const Key('city-list'),
        step: 2,
        onBack: onBack,
        title: 'اختر مدينتك',
        subtitle: 'المدن المتاحة في $governorateName',
        error: error,
        onRetry: onRetry,
        children: [
          for (final city in cities)
            _LocationRow(
              key: Key('city-${city.id}'),
              icon: Icons.location_city_outlined,
              label: city.nameAr,
              onTap: () => onSelected(city),
            ),
          if (onChangeGovernorate != null)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Align(
                alignment: AlignmentDirectional.centerStart,
                child: TextButton.icon(
                  key: const Key('change-governorate'),
                  onPressed: onChangeGovernorate,
                  icon: const Icon(Icons.swap_horiz_rounded),
                  label: const Text('تغيير المحافظة'),
                ),
              ),
            ),
        ],
      );
}

/// The shared frame of both location steps: back button, step caption and
/// logo mark on one line, then the heading, help line and the choices.
class _LocationPage extends StatelessWidget {
  const _LocationPage({
    required this.title,
    required this.subtitle,
    required this.children,
    this.step,
    this.onBack,
    this.error,
    this.onRetry,
    this.listKey,
  });

  final String title;
  final String subtitle;
  final List<Widget> children;
  final int? step;
  final VoidCallback? onBack;
  final String? error;
  final VoidCallback? onRetry;
  final Key? listKey;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final dark = theme.brightness == Brightness.dark;
    final muted = dark ? Colors.white70 : YcBrand.inkMuted;
    final canPop = ModalRoute.of(context)?.canPop ?? false;
    final back =
        onBack ?? (canPop ? () => Navigator.of(context).maybePop() : null);
    return Scaffold(
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 520),
            child: ListView(
              key: listKey,
              padding: const EdgeInsets.fromLTRB(20, 12, 20, 28),
              children: [
                ConstrainedBox(
                  constraints: const BoxConstraints(minHeight: 48),
                  child: Row(
                    children: [
                      if (back != null)
                        IconButton(
                          key: const Key('location-back'),
                          tooltip: 'رجوع',
                          padding: EdgeInsets.zero,
                          alignment: AlignmentDirectional.centerStart,
                          onPressed: back,
                          icon: const Icon(Icons.arrow_back_rounded),
                        ),
                      const SizedBox(width: 4),
                      Expanded(
                        child: step == null
                            ? const SizedBox.shrink()
                            : _LocationStepLabel(step: step!),
                      ),
                      const YallaCashLogo(height: 30, markOnly: true),
                    ],
                  ),
                ),
                const SizedBox(height: 28),
                Text(
                  title,
                  style: theme.textTheme.headlineSmall?.copyWith(
                    fontWeight: FontWeight.w800,
                    height: 1.3,
                  ),
                ),
                const SizedBox(height: 8),
                Text(
                  subtitle,
                  style: theme.textTheme.bodyMedium
                      ?.copyWith(color: muted, height: 1.6),
                ),
                const SizedBox(height: 24),
                if (error != null) ...[
                  Container(
                    padding: const EdgeInsets.all(14),
                    decoration: BoxDecoration(
                      color: theme.colorScheme.error.withValues(alpha: .08),
                      borderRadius: BorderRadius.circular(14),
                    ),
                    child: Row(
                      children: [
                        Icon(Icons.error_outline_rounded,
                            size: 20, color: theme.colorScheme.error),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Text(
                            error!,
                            style: TextStyle(
                              color: theme.colorScheme.error,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                        ),
                        if (onRetry != null)
                          TextButton(
                            onPressed: onRetry,
                            child: const Text('إعادة المحاولة'),
                          ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 16),
                ],
                ...children,
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// One choice: icon, name (start-aligned) and a chevron.
class _LocationRow extends StatelessWidget {
  const _LocationRow({
    required this.icon,
    required this.label,
    required this.onTap,
    super.key,
  });

  final IconData icon;
  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final dark = theme.brightness == Brightness.dark;
    final accent = dark ? YcBrand.sky : YcBrand.signal;
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Material(
        color: dark ? YcBrand.darkSurface : Colors.white,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(16),
          side: BorderSide(color: dark ? YcBrand.darkLine : YcBrand.line),
        ),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
            child: Row(
              children: [
                Container(
                  width: 36,
                  height: 36,
                  decoration: BoxDecoration(
                    color: accent.withValues(alpha: .1),
                    borderRadius: BorderRadius.circular(11),
                  ),
                  child: Icon(icon, size: 19, color: accent),
                ),
                const SizedBox(width: 14),
                Expanded(
                  child: Text(
                    label,
                    style: theme.textTheme.titleMedium
                        ?.copyWith(fontWeight: FontWeight.w700),
                  ),
                ),
                Icon(Icons.chevron_left_rounded,
                    color: dark ? Colors.white54 : YcBrand.inkMuted),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _LocationEmpty extends StatelessWidget {
  const _LocationEmpty({required this.text});

  final String text;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 24),
        child: Text(
          text,
          textAlign: TextAlign.center,
          style: Theme.of(context).textTheme.bodyMedium,
        ),
      );
}
