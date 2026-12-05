library;

import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';

import '../config/env.dart';
import '../core/guardian_artwork.dart';
import '../theme/tokens.dart';

/// Guardian artwork, and the scene it is drawn in.
///
/// Ported from the `.sp-scene` / `.sp-artwork` rules in `spirit.css` and the
/// spirit components in `webapp/components/spirit/index.tsx`.
///
/// **The images are the webapp's, fetched from its origin.** AGENTS.md's
/// image policy is what decides that: a second copy of 40 `.webp` files in
/// this repo is 40 files nothing keeps in step with the PNG sources, and the
/// first time a species is redrawn the web would be right and the app stale.
/// `Env.asset` resolves the same public paths the web uses, so a build
/// pointed at a test stack gets that stack's pictures.
///
/// A code with no artwork falls back to the shared locked egg, and so does
/// every level above the one a guardian has reached. That second rule is a
/// requirement rather than a nicety: a locked stage must never reveal
/// unreleased character artwork.

/// One guardian's picture at one level.
class SpiritImage extends StatelessWidget {
  const SpiritImage({
    super.key,
    required this.code,
    required this.level,
    this.locked = false,
    this.size,
  });

  /// `guardian.code`, which is the join between the database row, the
  /// catalogue entry and the artwork directory.
  final String code;

  final int level;

  /// Draw the locked egg whatever the code says. The growth track passes
  /// true for a stage the guardian has not reached.
  final bool locked;

  final double? size;

  @override
  Widget build(BuildContext context) {
    final path = locked ? null : spiritImagePath(code, level);
    return _Artwork(path: path ?? kLockedEggPath, size: size, contain: true);
  }
}

class _Artwork extends StatelessWidget {
  const _Artwork({required this.path, this.size, this.contain = true});

  final String path;
  final double? size;
  final bool contain;

  @override
  Widget build(BuildContext context) => CachedNetworkImage(
    imageUrl: Env.asset(path).toString(),
    width: size,
    height: size,
    // `contain`, always: a locked egg is a different shape from a
    // grown spirit, and `cover` would crop whichever of the two the box
    // was not sized for.
    fit: contain ? BoxFit.contain : BoxFit.cover,
    placeholder: (context, _) => _ArtworkPlaceholder(size: size),
    // The locked egg is not used as the error widget on purpose: it
    // would make a network failure look like an unreached stage, which
    // is a different thing and one the user might act on.
    errorWidget: (context, _, _) =>
        _ArtworkPlaceholder(size: size, failed: true),
  );
}

class _ArtworkPlaceholder extends StatelessWidget {
  const _ArtworkPlaceholder({this.size, this.failed = false});

  final double? size;
  final bool failed;

  @override
  Widget build(BuildContext context) => SizedBox(
    width: size,
    height: size,
    child: Center(
      child: failed
          ? const Icon(
              Icons.cloud_off_outlined,
              size: SpiritSizes.iconLg,
              color: SpiritColors.disabled,
            )
          : const SizedBox(
              width: SpiritSizes.iconLg,
              height: SpiritSizes.iconLg,
              child: CircularProgressIndicator(strokeWidth: 2),
            ),
    ),
  );
}

/// `.sp-scene`: the dark panel a spirit is displayed in, with its caption.
///
/// Two tones, as the catalogue says: `forest` is the base and `sky` is the
/// only override. The decorative layers are kept subtle and sit behind the
/// artwork -- `pointer-events: none` on the web, which here is simply that
/// they are `IgnorePointer`.
class SpiritScene extends StatelessWidget {
  const SpiritScene({
    super.key,
    required this.code,
    required this.level,
    this.locked = false,
    this.caption,
    this.height = 260,
  });

  final String code;
  final int level;
  final bool locked;
  final String? caption;
  final double height;

  @override
  Widget build(BuildContext context) {
    final tone = spiritCatalog[code]?.tone ?? SpiritTone.forest;
    final colors = tone == SpiritTone.sky
        ? const [Color(0xFF1C4C57), Color(0xFF2A6B70)]
        : const [SpiritColors.deep, Color(0xFF1E5248)];

    return ClipRRect(
      borderRadius: BorderRadius.circular(SpiritRadius.panel),
      child: Container(
        height: height,
        decoration: BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: colors,
          ),
        ),
        child: Stack(
          children: [
            // `.sp-glow`: a soft warm light behind the spirit. Decoration
            // only, so it never takes a tap.
            const IgnorePointer(
              child: Align(alignment: Alignment(0, -0.1), child: _Glow()),
            ),
            Padding(
              padding: const EdgeInsets.all(SpiritSpace.x4),
              child: Column(
                children: [
                  Expanded(
                    child: SpiritImage(
                      code: code,
                      level: level,
                      locked: locked,
                    ),
                  ),
                  if (caption != null)
                    Padding(
                      padding: const EdgeInsets.only(top: SpiritSpace.x2),
                      child: Text(
                        caption!,
                        textAlign: TextAlign.center,
                        style: const TextStyle(
                          fontSize: SpiritText.caption,
                          color: SpiritColors.lightMuted,
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _Glow extends StatelessWidget {
  const _Glow();

  @override
  Widget build(BuildContext context) => Container(
    width: 220,
    height: 220,
    decoration: BoxDecoration(
      shape: BoxShape.circle,
      gradient: RadialGradient(
        colors: [
          const Color(0xFFEDC96D).withValues(alpha: 0.22),
          const Color(0xFFEDC96D).withValues(alpha: 0),
        ],
      ),
    ),
  );
}

/// A decorative image from the webapp's public assets.
///
/// Kept subtle, non-interactive and behind content, which AGENTS.md
/// requires of every decorative layer. A failure draws nothing at all --
/// decoration that cannot load should leave no trace.
class DecorativeImage extends StatelessWidget {
  const DecorativeImage({
    super.key,
    required this.path,
    this.width,
    this.height,
    this.opacity = 1,
    this.fit = BoxFit.contain,
    this.alignment = Alignment.center,
  });

  final String path;
  final double? width;
  final double? height;
  final double opacity;
  final BoxFit fit;
  final Alignment alignment;

  @override
  Widget build(BuildContext context) => IgnorePointer(
    child: ExcludeSemantics(
      child: Opacity(
        opacity: opacity,
        child: CachedNetworkImage(
          imageUrl: Env.asset(path).toString(),
          width: width,
          height: height,
          fit: fit,
          alignment: alignment,
          placeholder: (context, _) => SizedBox(width: width, height: height),
          errorWidget: (context, _, _) =>
              SizedBox(width: width, height: height),
        ),
      ),
    ),
  );
}
