import 'package:material_ui/material_ui.dart';
import 'package:unyo/presentation/widgets/styled/unyo_network_image.dart';

/// Clean banner-slot fallback for a provider that ships no banner art (MAL /
/// Jikan v4 always answers `bannerImage: ''`).
///
/// A poster painted with `BoxFit.cover` into the wide banner slot would be a
/// stretched/cropped poster. Instead the slot shows a theme gradient with the
/// poster kept at its own 2:3 aspect ratio, contained and centered.
class BannerPosterFallback extends StatelessWidget {
  final String coverImage;

  const BannerPosterFallback({super.key, required this.coverImage});

  @override
  Widget build(BuildContext context) {
    final ColorScheme colors = ColorScheme.of(context);
    return DecoratedBox(
      key: const ValueKey<String>('banner-poster-fallback'),
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: <Color>[
            colors.secondary.withValues(alpha: 0.45),
            colors.primary.withValues(alpha: 0.30),
            Colors.black.withValues(alpha: 0.85),
          ],
        ),
      ),
      child: coverImage.isEmpty
          ? const SizedBox.expand()
          : Center(
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 20),
                child: AspectRatio(
                  aspectRatio: 2 / 3,
                  child: UnyoNetworkImage(
                    url: coverImage,
                    fit: BoxFit.contain,
                    borderRadius: 8,
                  ),
                ),
              ),
            ),
    );
  }
}
