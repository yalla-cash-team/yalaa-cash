import 'package:flutter/material.dart';
import 'package:yalla_cash_core/yalla_cash_core.dart' hide Banner;
import 'package:yalla_cash_customer/src/ui/components.dart';
import 'package:yalla_cash_customer/src/ui/premium.dart';
import 'package:yalla_cash_customer/src/ui/tokens.dart';

/// A place chosen for browsing; [city] null means the whole governorate.
typedef BrowsedPlace = ({String governorateId, City? city});

/// Chooses which city the stores map shows. The saved city of the account is
/// not involved. Null when closed without a choice.
Future<BrowsedPlace?> showPlacePicker(
  BuildContext context, {
  required List<Governorate> governorates,
  required String? governorateId,
  required City? city,
  required Future<List<City>> Function(String governorateId) listCities,
}) =>
    showModalBottomSheet<BrowsedPlace>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (_) => _PlacePicker(
        governorates: governorates,
        governorateId: governorateId,
        city: city,
        listCities: listCities,
      ),
    );

class _PlacePicker extends StatefulWidget {
  const _PlacePicker({
    required this.governorates,
    required this.governorateId,
    required this.city,
    required this.listCities,
  });

  final List<Governorate> governorates;
  final String? governorateId;
  final City? city;
  final Future<List<City>> Function(String governorateId) listCities;

  @override
  State<_PlacePicker> createState() => _PlacePickerState();
}

class _PlacePickerState extends State<_PlacePicker> {
  late String? _governorateId = widget.governorateId;
  late Future<List<City>> _cities = _loadCities();

  Future<List<City>> _loadCities() async {
    final id = _governorateId;
    return id == null ? const [] : await widget.listCities(id);
  }

  void _choose(City? city) =>
      Navigator.pop(context, (governorateId: _governorateId!, city: city));

  Widget _option(String label, City? city) {
    final selected = _governorateId == widget.governorateId &&
        city?.id == widget.city?.id;
    return ListTile(
      title: Text(label),
      selected: selected,
      trailing: selected ? const Icon(Icons.check_rounded) : null,
      onTap: () => _choose(city),
    );
  }

  @override
  Widget build(BuildContext context) => ConstrainedBox(
        constraints:
            BoxConstraints(maxHeight: MediaQuery.sizeOf(context).height * .75),
        child: ListView(
          shrinkWrap: true,
          padding: const EdgeInsets.fromLTRB(
              YcSpace.gutter, 0, YcSpace.gutter, YcSpace.xl),
          children: [
            const YcSectionHeader(
              'تصفّح مدينة تانية',
              subtitle: 'للتصفّح بس، ومدينتك المحفوظة ما بتتغيّر.',
            ),
            const SizedBox(height: YcSpace.sm),
            Wrap(
              spacing: YcSpace.xs,
              children: [
                for (final item in widget.governorates)
                  ChoiceChip(
                    label: Text(item.nameAr),
                    selected: item.id == _governorateId,
                    onSelected: (_) => setState(() {
                      _governorateId = item.id;
                      _cities = _loadCities();
                    }),
                  ),
              ],
            ),
            const SizedBox(height: YcSpace.xs),
            if (_governorateId != null)
              FutureBuilder<List<City>>(
                future: _cities,
                builder: (context, snapshot) => Column(
                  children: [
                    _option('كل المحافظة', null),
                    if (snapshot.connectionState != ConnectionState.done)
                      const Padding(
                        padding: EdgeInsets.all(YcSpace.md),
                        child: CircularProgressIndicator(),
                      )
                    else if (snapshot.hasError)
                      YcInlineBanner(
                        message: 'ما قدرنا نحمّل المدن.',
                        tone: YcTone.danger,
                        actionLabel: 'جرّب كمان مرة',
                        onAction: () =>
                            setState(() => _cities = _loadCities()),
                      )
                    else
                      for (final city in snapshot.data ?? const <City>[])
                        _option(city.nameAr, city),
                  ],
                ),
              ),
          ],
        ),
      );
}
