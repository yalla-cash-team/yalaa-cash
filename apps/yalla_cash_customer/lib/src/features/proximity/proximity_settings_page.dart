import 'dart:async';

import 'package:flutter/material.dart' hide Banner;
import 'package:yalla_cash_customer/src/features/proximity/proximity_controller.dart';
import 'package:yalla_cash_customer/src/ui/components.dart';
import 'package:yalla_cash_customer/src/ui/tokens.dart';

/// "تنبيهات المتاجر القريبة" in the settings: the only place that switches the
/// notifications on or off and asks Android for permissions.
class ProximitySettingsPage extends StatefulWidget {
  const ProximitySettingsPage({required this.controller, super.key});

  final ProximityController controller;

  @override
  State<ProximitySettingsPage> createState() => _ProximitySettingsPageState();
}

class _ProximitySettingsPageState extends State<ProximitySettingsPage>
    with WidgetsBindingObserver {
  ProximityController get _controller => widget.controller;
  var _busy = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    unawaited(_controller.load());
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  /// The customer may come back from Android's settings.
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed && !_busy) {
      unawaited(_controller.reloadStatus());
    }
  }

  Future<void> _run(Future<void> Function() action) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      await action();
    } on Object catch (error) {
      debugPrint('PROXIMITY: $error');
      _say('تعذر إكمال العملية. حاول مرة أخرى.');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  void _say(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text(message)));
  }

  // ------------------------------------------------------------- activation

  /// First the explanation, then one Android question at a time. Any refusal
  /// ends it; nothing is asked again until the customer taps again.
  Future<void> _activate() async {
    if (await _explain() != true) return _refused();
    for (final permission in ProximityPermission.values) {
      if (permission == ProximityPermission.background &&
          !_controller.status.backgroundLocation) {
        if (await _explainBackground() != true) return _refused();
      }
      final answer = await _controller.platform.request(permission);
      if (!mounted) return;
      if (answer != ProximityAnswer.granted) {
        await _refused();
        if (answer == ProximityAnswer.blocked) {
          await _offerSettings(permission);
        } else {
          _say(_deniedMessage(permission));
        }
        return;
      }
      await _controller.reloadStatus();
      if (!mounted) return;
    }
    await _controller.enable();
    _say('تم تفعيل تنبيهات المتاجر القريبة.');
  }

  /// Already enabled, but a permission was taken away later: that stays the
  /// customer's choice of "on", only incomplete.
  Future<void> _refused() async {
    if (_controller.status.enabled) return _controller.reloadStatus();
    await _controller.disable(declined: true);
  }

  String _deniedMessage(ProximityPermission permission) => switch (permission) {
        ProximityPermission.notifications =>
          'بدون إذن الإشعارات لا يمكن تنبيهك. يمكنك التفعيل لاحقاً من هنا.',
        ProximityPermission.location =>
          'تحتاج هذه الميزة إلى «الموقع الدقيق». يمكنك متابعة تصفح المتاجر '
              'حسب مدينتك بدونه.',
        ProximityPermission.background =>
          'بدون «السماح طوال الوقت» لا تصل التنبيهات والتطبيق مغلق. يمكنك '
              'التفعيل لاحقاً من هنا.',
      };

  /// The disclosure Google Play requires before the location question.
  Future<bool?> _explain() => showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          key: const Key('proximity-disclosure'),
          scrollable: true,
          icon: const Icon(Icons.location_on_rounded),
          title: const Text('كيف نستخدم موقعك؟'),
          content: const Text(
            'يستخدم تطبيق يلا كاش موقعك الجغرافي لإرسال إشعارات حول المحلات '
            'المشاركة والعروض القريبة منك، حتى عندما يكون التطبيق مغلقاً أو '
            'غير مستخدم. تتم معالجة موقعك على جهازك دون إرساله إلى خوادمنا. '
            'هذه الخدمة اختيارية، ويمكنك تعطيلها في أي وقت من إعدادات '
            'التطبيق.\n\n'
            '• لا نشارك موقعك مع المتاجر.\n\n'
            'سيطلب منك الهاتف الآن إذن الإشعارات، ثم إذن الموقع.',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('ليس الآن'),
            ),
            TextButton(
              key: const Key('proximity-disclosure-accept'),
              onPressed: () => Navigator.pop(context, true),
              child: const Text('أوافق، متابعة'),
            ),
          ],
        ),
      );

  Future<bool?> _explainBackground() => showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          key: const Key('proximity-background'),
          scrollable: true,
          title: const Text('بقيت خطوة واحدة'),
          content: const Text(
            'حتى يصلك التنبيه والتطبيق مغلق، اختر «السماح طوال الوقت» في '
            'الشاشة التالية، ثم ارجع إلى يلا كاش.',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('ليس الآن'),
            ),
            TextButton(
              key: const Key('proximity-background-accept'),
              onPressed: () => Navigator.pop(context, true),
              child: const Text('متابعة'),
            ),
          ],
        ),
      );

  Future<void> _offerSettings(ProximityPermission permission) async {
    final open = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        scrollable: true,
        title: const Text('الإذن متوقف من إعدادات الهاتف'),
        content: Text(switch (permission) {
          ProximityPermission.notifications =>
            'اسمح بإشعارات يلا كاش من إعدادات الهاتف، ثم ارجع وفعّل '
                'التنبيهات.',
          _ => 'من إعدادات الهاتف افتح الأذونات ← الموقع، واختر «السماح طوال '
              'الوقت» مع «الموقع الدقيق»، ثم ارجع وفعّل التنبيهات.',
        }),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('إغلاق'),
          ),
          TextButton(
            key: const Key('proximity-open-settings'),
            onPressed: () => Navigator.pop(context, true),
            child: const Text('فتح الإعدادات'),
          ),
        ],
      ),
    );
    if (open == true) await _controller.platform.openSettings(permission);
  }

  // --------------------------------------------------------------- the page

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: const Text('تنبيهات المتاجر القريبة')),
        body: SafeArea(
          child: ListenableBuilder(
            listenable: _controller,
            builder: (context, _) => ListView(
              padding: const EdgeInsets.fromLTRB(
                YcSpace.gutter,
                YcSpace.md,
                YcSpace.gutter,
                YcSpace.xxl,
              ),
              children: _content(context),
            ),
          ),
        ),
      );

  List<Widget> _content(BuildContext context) {
    final status = _controller.status;
    final on = status.enabled;
    if (!status.supported) {
      return const [
        YcCard(
          child: YcEmptyState(
            key: Key('proximity-unsupported'),
            icon: Icons.location_off_outlined,
            title: 'غير متاحة على هذا الهاتف',
            description: 'تحتاج هذه الميزة إلى خدمات Google Play محدّثة. باقي '
                'التطبيق يعمل كالمعتاد، ويمكنك تصفح المتاجر حسب مدينتك.',
          ),
        ),
      ];
    }
    final serverOff = !_controller.config.enabled;
    final canToggle = !_busy && (on || !serverOff);
    void toggle(bool value) =>
        unawaited(_run(value ? _activate : () => _controller.disable()));
    return [
      YcCard(
        padding: EdgeInsets.zero,
        child: YcListRow(
          icon: Icons.notifications_active_outlined,
          title: 'نبّهني عند الاقتراب من متجر مشارك',
          titleMaxLines: 2,
          subtitle: _controller.summary,
          trailing: Switch(
            key: const Key('proximity-switch'),
            value: on,
            onChanged: canToggle ? toggle : null,
          ),
          onTap: canToggle ? () => toggle(!on) : null,
        ),
      ),
      if (on) ...[
        const SizedBox(height: YcSpace.md),
        YcCard(
          padding: EdgeInsets.zero,
          child: Column(children: [
            _permissionRow('الإشعارات', status.notifications),
            _permissionRow('الموقع الدقيق', status.preciseLocation),
            _permissionRow('الموقع طوال الوقت', status.backgroundLocation),
            _permissionRow('خدمة الموقع في الهاتف', status.locationServices),
          ]),
        ),
        if (!status.permitted) ...[
          const SizedBox(height: YcSpace.sm),
          FilledButton(
            key: const Key('proximity-repair'),
            onPressed: _busy ? null : () => _run(_activate),
            child: const Text('إكمال الأذونات'),
          ),
        ] else if (!status.locationServices) ...[
          const SizedBox(height: YcSpace.sm),
          FilledButton(
            key: const Key('proximity-location-on'),
            onPressed: _busy
                ? null
                : () => _run(() => _controller.platform.openSettings(null)),
            child: const Text('تشغيل خدمة الموقع'),
          ),
        ],
      ],
      const SizedBox(height: YcSpace.md),
      YcCard(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('ماذا تتوقع؟', style: YcType.item(context)),
            const SizedBox(height: YcSpace.xs),
            for (final line in const [
              'إشعار عند اقترابك نحو 150 متراً من متجر مشارك، حتى لو كان '
                  'التطبيق مغلقاً.',
              'ثلاثة تنبيهات في اليوم كحد أقصى، ولا يتكرر نفس المتجر خلال 6 '
                  'ساعات.',
              'قد يتأخر التنبيه أو لا يصل: توفير البطارية في هاتفك وضعف '
                  'إشارة الموقع يؤثران عليه.',
              'يبقى موقعك على هاتفك ولا يُرسل إلى يلا كاش.',
              'لا تحتاج هذه الميزة لتصفح المتاجر والعروض حسب مدينتك.',
            ])
              Padding(
                padding: const EdgeInsets.only(top: YcSpace.xs),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('•  ', style: YcType.meta(context)),
                    Expanded(child: Text(line, style: YcType.meta(context))),
                  ],
                ),
              ),
          ],
        ),
      ),
    ];
  }

  Widget _permissionRow(String title, bool ok) => YcListRow(
        icon: ok ? Icons.check_circle_outline_rounded : Icons.error_outline,
        iconTone: ok ? YcTone.success : YcTone.warning,
        title: title,
        trailing: Text(ok ? 'مسموح' : 'متوقف', style: YcType.meta(context)),
      );
}
