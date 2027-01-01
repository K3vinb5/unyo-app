import 'package:easy_localization/easy_localization.dart';
import 'package:material_ui/material_ui.dart';
import 'package:unyo/presentation/widgets/styled/dark_unyo_button.dart';

/// Shown in place of a catalogue row when its fetch failed (network, 5xx, 429
/// or timeout) instead of leaving the skeleton shimmering forever. The retry
/// button re-runs that row's fetch with `ignoreCache: true`.
class CatalogueErrorRetry extends StatelessWidget {
  final void Function() onRetry;

  const CatalogueErrorRetry({super.key, required this.onRetry});

  @override
  Widget build(BuildContext context) {
    final ColorScheme colors = ColorScheme.of(context);
    return SizedBox(
      height: 140,
      child: Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            Text(
              context.tr('error_catalogue_load_failed'),
              textAlign: TextAlign.center,
              style: TextStyle(
                fontSize: 16,
                color: colors.tertiary,
              ),
            ),
            const SizedBox(height: 12),
            DarkUnyoButton(
              text: context.tr('common_retry'),
              width: 160,
              height: 40,
              onPressed: onRetry,
            ),
          ],
        ),
      ),
    );
  }
}
