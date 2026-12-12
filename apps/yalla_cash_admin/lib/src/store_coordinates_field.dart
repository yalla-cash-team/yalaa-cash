import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:yalla_cash_core/yalla_cash_core.dart' hide Banner;

/// Same-city stores are never this far apart; more is most likely a typo or
/// swapped numbers.
const double _farFromCityKm = 30;

/// A position that is valid but looks wrong, or null. Never blocks saving:
/// the admin may know better. [others] are the stores of the same city.
String? storeCoordinatesWarning(
  StoreCoordinates value,
  Iterable<StoreCoordinates> others,
) {
  final inSyria = value.latitude >= 32.2 &&
      value.latitude <= 37.4 &&
      value.longitude >= 35.6 &&
      value.longitude <= 42.5;
  if (!inSyria) return 'هذا الموقع خارج سوريا. تأكد من ترتيب الرقمين.';
  if (others.isEmpty) return null;
  final nearest = others
      .map(value.distanceKmTo)
      .reduce((best, km) => km < best ? km : best);
  if (nearest <= _farFromCityKm) return null;
  return 'هذا الموقع يبعد نحو ${nearest.round()} كم عن أقرب محل في المدينة '
      'نفسها. تأكد من ترتيب الرقمين.';
}

/// One field for the whole position ("latitude, longitude", exactly as maps
/// apps copy it), so half a position cannot be entered.
class StoreCoordinatesField extends StatelessWidget {
  const StoreCoordinatesField({
    required this.controller,
    required this.others,
    required this.onChanged,
    this.errorText,
    super.key,
  });

  final TextEditingController controller;
  final Iterable<StoreCoordinates> others;
  final VoidCallback onChanged;
  final String? errorText;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final value = StoreCoordinates.tryParse(controller.text);
    final warning =
        value == null ? null : storeCoordinatesWarning(value, others);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        TextField(
          key: const Key('store-coordinates'),
          controller: controller,
          textDirection: TextDirection.ltr,
          keyboardType: TextInputType.text,
          onChanged: (_) => onChanged(),
          decoration: InputDecoration(
            labelText: 'الإحداثيات (اختياري)',
            hintText: '35.000000, 36.000000',
            hintTextDirection: TextDirection.ltr,
            helperMaxLines: 3,
            errorMaxLines: 2,
            helperText: 'انسخ الموقع الحقيقي للمحل من تطبيق الخرائط: '
                'خط العرض ثم خط الطول. بدونها يظهر المحل في القائمة فقط.',
            errorText: errorText,
          ),
        ),
        if (value != null)
          Wrap(
            crossAxisAlignment: WrapCrossAlignment.center,
            spacing: 8,
            children: [
              Text(
                'خط العرض ${value.latitude} · خط الطول ${value.longitude}',
                style: Theme.of(context).textTheme.bodySmall,
              ),
              TextButton.icon(
                onPressed: () {
                  Clipboard.setData(ClipboardData(
                    text: 'https://www.google.com/maps/search/?api=1&query='
                        '${value.latitude},${value.longitude}',
                  ));
                  ScaffoldMessenger.maybeOf(context)?.showSnackBar(
                      const SnackBar(content: Text('تم نسخ رابط الموقع.')));
                },
                icon: const Icon(Icons.copy_rounded, size: 18),
                label: const Text('نسخ رابط للتأكد'),
              ),
            ],
          ),
        if (warning != null)
          Row(
            key: const Key('store-coordinates-warning'),
            children: [
              Icon(Icons.warning_amber_rounded, size: 18, color: scheme.error),
              const SizedBox(width: 6),
              Expanded(
                child: Text(warning, style: TextStyle(color: scheme.error)),
              ),
            ],
          ),
      ],
    );
  }
}
