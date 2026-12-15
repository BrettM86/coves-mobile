import 'dart:async';

import 'package:cached_network_image/cached_network_image.dart';
import 'package:coves_flutter/constants/app_theme.dart';
import 'package:coves_flutter/models/community.dart';
import 'package:coves_flutter/theme/coves_palette.dart';
import 'package:coves_flutter/widgets/community_header.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import '../test_helpers/theme_pump.dart';

/// Pins the community banner image in [CommunityHeader]: the served banner
/// URL is drawn full width at the banner height, unsafe or missing URLs fall
/// back to the generated banner, a top scrim keeps the toolbar legible over
/// an image, and the readability overlay is opaque enough at the top of the
/// text block on both platforms.
void main() {
  const bannerUrl = 'https://img.coves.social/banner.jpg';
  const bannerImageKey = Key('communityHeaderBannerImage');
  const fallbackBannerKey = Key('communityHeaderFallbackBanner');
  const scrimKey = Key('communityHeaderBannerScrim');
  const overlayKey = Key('communityHeaderReadabilityOverlay');

  CommunityView community({String? banner}) =>
      CommunityView(did: 'did:plc:c', name: 'gaming', banner: banner);

  /// A 390x844 screen at DPR 3 with a [topInset] status bar (24pt by
  /// default), the header given the expanded extent the community feed's
  /// SliverAppBar gives it ([height], 220 + 24 by default).
  Future<void> pump(
    WidgetTester tester,
    CommunityView view, {
    TargetPlatform platform = TargetPlatform.android,
    ThemeData? theme,
    double topInset = 24,
    double height = 244,
  }) async {
    tester.view.physicalSize = const Size(1170, 2532);
    tester.view.devicePixelRatio = 3;
    tester.view.padding = FakeViewPadding(top: topInset * 3);
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        theme: (theme ?? AppTheme.dark).copyWith(platform: platform),
        themeAnimationDuration: Duration.zero,
        home: Scaffold(
          body: Align(
            alignment: Alignment.topLeft,
            child: SizedBox(
              width: 390,
              height: height,
              child: CommunityHeader(community: view),
            ),
          ),
        ),
      ),
    );
    await tester.pump();
  }

  LinearGradient gradientUnder(WidgetTester tester, Key key) {
    final boxes = tester.widgetList<DecoratedBox>(
      find.descendant(
        of: find.byKey(key),
        matching: find.byType(DecoratedBox),
        matchRoot: true,
      ),
    );
    final gradients = boxes
        .map((box) => box.decoration)
        .whereType<BoxDecoration>()
        .map((decoration) => decoration.gradient)
        .whereType<LinearGradient>()
        .toList();
    expect(gradients, hasLength(1), reason: 'one LinearGradient under $key');
    return gradients.single;
  }

  /// Color of [gradient] at [fraction] along its axis, by linear
  /// interpolation between its stops (evenly spaced when unset).
  Color colorAt(LinearGradient gradient, double fraction) {
    final colors = gradient.colors;
    final stops =
        gradient.stops ??
        [for (var i = 0; i < colors.length; i++) i / (colors.length - 1)];
    if (fraction <= stops.first) {
      return colors.first;
    }
    for (var i = 1; i < stops.length; i++) {
      if (fraction <= stops[i]) {
        final span = stops[i] - stops[i - 1];
        final t = span == 0 ? 1.0 : (fraction - stops[i - 1]) / span;
        return Color.lerp(colors[i - 1], colors[i], t)!;
      }
    }
    return colors.last;
  }

  group('CommunityHeader banner image', () {
    testWidgets('B2 a served banner renders full width at the banner height', (
      tester,
    ) async {
      await pump(tester, community(banner: bannerUrl));

      final finder = find.byKey(bannerImageKey);
      expect(finder, findsOneWidget);
      final image = tester.widget<CachedNetworkImage>(finder);
      expect(image.imageUrl, 'https://img.coves.social/banner.jpg');
      expect(image.fit, BoxFit.cover);
      // 390 logical px at DPR 3 = 1170 px, rounded up to a multiple of 64.
      expect(image.memCacheWidth, 1216);
      expect(image.fadeInDuration, Duration.zero);
      expect(image.fadeOutDuration, Duration.zero);
      expect(tester.getSize(finder), const Size(390, 150));
    });

    testWidgets('B3 only an allowed web URL renders the banner image; '
        'anything else draws the generated banner with no scrim', (
      tester,
    ) async {
      final rows = <({String label, String? banner, bool image})>[
        (label: 'null', banner: null, image: false),
        (label: 'empty', banner: '', image: false),
        (label: 'javascript', banner: 'javascript:alert(1)', image: false),
        (label: 'relative', banner: '/relative.jpg', image: false),
        (label: 'no host', banner: 'https:///banner.jpg', image: false),
        (label: 'http', banner: 'http://img.example/banner.jpg', image: true),
      ];
      for (final row in rows) {
        await pump(tester, community(banner: row.banner));

        if (row.image) {
          expect(find.byKey(bannerImageKey), findsOneWidget, reason: row.label);
          final image = tester.widget<CachedNetworkImage>(
            find.byKey(bannerImageKey),
          );
          expect(
            image.imageUrl,
            'http://img.example/banner.jpg',
            reason: row.label,
          );
        } else {
          expect(find.byKey(bannerImageKey), findsNothing, reason: row.label);
          expect(
            find.byType(CachedNetworkImage),
            findsNothing,
            reason: row.label,
          );
          expect(
            find.byKey(fallbackBannerKey),
            findsOneWidget,
            reason: row.label,
          );
          expect(find.byKey(scrimKey), findsNothing, reason: row.label);
          final overlay = gradientUnder(tester, overlayKey);
          expect(overlay.stops, const [0.0, 0.5, 1.0], reason: row.label);
          expect(overlay.colors.map((color) => color.a).toList(), [
            0.0,
            closeTo(0.3, 0.001),
            1.0,
          ], reason: row.label);
        }
      }
    });

    testWidgets('B4 the banner placeholder and error widget both build the '
        'generated banner', (tester) async {
      await pump(tester, community(banner: bannerUrl));

      final finder = find.byKey(bannerImageKey);
      expect(finder, findsOneWidget);
      final image = tester.widget<CachedNetworkImage>(finder);
      expect(image.placeholder, isNotNull);
      expect(image.errorWidget, isNotNull);
      // Build both while the image's context is still mounted.
      final context = tester.element(finder);
      final placeholder = image.placeholder!(context, bannerUrl);
      final error = image.errorWidget!(
        context,
        bannerUrl,
        Exception('decode failed'),
      );

      await pumpUnderAppTheme(tester, placeholder);
      expect(find.byKey(fallbackBannerKey), findsOneWidget);

      await pumpUnderAppTheme(tester, error);
      expect(find.byKey(fallbackBannerKey), findsOneWidget);
    });

    testWidgets('B5 a banner image gets a dark-to-clear scrim over the '
        'status bar and toolbar, painted above the image', (tester) async {
      await pump(tester, community(banner: bannerUrl));

      final scrim = find.byKey(scrimKey);
      expect(scrim, findsOneWidget);
      // 24 status bar + 56 toolbar.
      expect(tester.getRect(scrim), const Rect.fromLTWH(0, 0, 390, 80));

      final gradient = gradientUnder(tester, scrimKey);
      expect(gradient.begin, Alignment.topCenter);
      expect(gradient.end, Alignment.bottomCenter);
      expect(gradient.colors.first.a, greaterThan(0.25));
      expect(gradient.colors.first.computeLuminance(), lessThan(0.05));
      expect(gradient.colors.last.a, 0.0);

      // Painted above: the scrim follows the image in paint (tree) order and
      // is not inside it.
      final elements = tester.allElements.toList();
      final imageElement = tester.element(find.byKey(bannerImageKey));
      final scrimElement = tester.element(scrim);
      expect(
        elements.indexOf(scrimElement),
        greaterThan(elements.indexOf(imageElement)),
      );
      expect(
        find.descendant(of: find.byKey(bannerImageKey), matching: scrim),
        findsNothing,
      );
    });

    testWidgets('B5 light mode brightens the banner behind dark icons', (
      tester,
    ) async {
      await pump(tester, community(banner: bannerUrl), theme: AppTheme.light);

      final gradient = gradientUnder(tester, scrimKey);
      expect(gradient.begin, Alignment.topCenter);
      expect(gradient.end, Alignment.bottomCenter);
      expect(gradient.colors.first.a, greaterThan(0.25));
      expect(gradient.colors.first.computeLuminance(), greaterThan(0.8));
      expect(gradient.colors.last.a, 0.0);
    });

    testWidgets('B5 no scrim without a banner image', (tester) async {
      await pump(tester, community());
      expect(find.byKey(fallbackBannerKey), findsOneWidget);
      expect(find.byKey(scrimKey), findsNothing);
    });

    for (final theme in [AppTheme.dark, AppTheme.light]) {
      testWidgets('B5 ${theme.brightness} toolbar icons keep 3:1 contrast '
          'over a worst-case banner', (tester) async {
        await pump(tester, community(banner: bannerUrl), theme: theme);
        final palette = theme.extension<CovesPalette>()!;
        final dark = theme.brightness == Brightness.dark;
        final banner = dark ? Colors.white : Colors.black;
        final overlay = gradientUnder(tester, overlayKey);
        final scrim = gradientUnder(tester, scrimKey);
        final icon = palette.textPrimary.computeLuminance();

        // The toolbar starts at y=24. Its icons sit over both gradients.
        for (final y in [24, 48]) {
          final background = Color.alphaBlend(
            colorAt(scrim, y / 80),
            Color.alphaBlend(colorAt(overlay, y / 244), banner),
          ).computeLuminance();
          final lighter = dark ? icon : background;
          final darker = dark ? background : icon;
          expect(
            (lighter + 0.05) / (darker + 0.05),
            greaterThanOrEqualTo(3),
            reason: 'icon contrast at y=$y',
          );
        }
      });

      testWidgets('B6 ${theme.brightness} overlay is at least 0.75 opaque '
          'at the top of the text block on Android and iOS', (tester) async {
        for (final platform in [TargetPlatform.android, TargetPlatform.iOS]) {
          await pump(
            tester,
            community(banner: bannerUrl),
            platform: platform,
            theme: theme,
          );

          final overlay = find.byKey(overlayKey);
          expect(overlay, findsOneWidget, reason: '$platform');
          expect(tester.getSize(overlay).height, 244, reason: '$platform');
          final gradient = gradientUnder(tester, overlayKey);
          expect(gradient.begin, Alignment.topCenter, reason: '$platform');
          expect(gradient.end, Alignment.bottomCenter, reason: '$platform');
          for (final color in gradient.colors.where((color) => color.a > 0)) {
            expect(
              color.withValues(alpha: 1),
              theme.extension<CovesPalette>()!.canvas,
              reason: '$platform overlay colour is the app background',
            );
          }
          // Toolbar bottom: 24 status bar + 56 toolbar, of the 244 extent.
          expect(
            colorAt(gradient, 80 / 244).a,
            greaterThanOrEqualTo(0.75),
            reason: '$platform',
          );
        }
      });
    }

    testWidgets('B7 with a banner image the overlay is opaque by the bottom '
        'edge of the banner image, so the image ends without a seam', (
      tester,
    ) async {
      final rows = <({String label, double topInset, double height})>[
        (label: '24pt status bar', topInset: 24, height: 244),
        (label: 'iPhone 17 Pro 62pt inset', topInset: 62, height: 282),
      ];
      for (final row in rows) {
        await pump(
          tester,
          community(banner: bannerUrl),
          topInset: row.topInset,
          height: row.height,
        );

        final overlay = find.byKey(overlayKey);
        expect(overlay, findsOneWidget, reason: row.label);
        expect(tester.getSize(overlay).height, row.height, reason: row.label);
        expect(
          tester.getSize(find.byKey(bannerImageKey)).height,
          150,
          reason: row.label,
        );
        final gradient = gradientUnder(tester, overlayKey);
        // Banner image bottom edge: 150 from the header's top.
        expect(
          colorAt(gradient, 150 / row.height).a,
          greaterThanOrEqualTo(0.99),
          reason: row.label,
        );
      }
    });

    testWidgets('B8 the banner image keeps its full size while the header '
        'collapses, clipped rather than re-cropped', (tester) async {
      for (final height in [100.0, 80.0]) {
        await pump(tester, community(banner: bannerUrl), height: height);

        expect(
          tester.getSize(find.byKey(bannerImageKey)),
          const Size(390, 150),
          reason: 'header height $height',
        );
      }
    });

    testWidgets('B9 the banner image is decorative and adds no image node '
        'to the semantics tree', (tester) async {
      final semantics = tester.ensureSemantics();
      // The banner's cache manager asks path_provider for its storage,
      // which has no host implementation. Leave it unanswered so the real
      // async window below cannot deliver a MissingPluginException.
      const pathProvider = MethodChannel('plugins.flutter.io/path_provider');
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        pathProvider,
        (call) => Completer<Object?>().future,
      );
      addTearDown(
        () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          pathProvider,
          null,
        ),
      );
      // Host tests cannot download, and while loading the image widget
      // shows only its placeholder. Seed the image cache under the banner's
      // own provider key so the image resolves synchronously as if it had
      // been downloaded, then pump the header again.
      await pump(tester, community(banner: bannerUrl));
      final provider = tester
          .widget<Image>(
            find.descendant(
              of: find.byKey(bannerImageKey),
              matching: find.byType(Image),
            ),
          )
          .image;
      final cacheKey = await provider.obtainKey(ImageConfiguration.empty);
      addTearDown(() => PaintingBinding.instance.imageCache.evict(cacheKey));
      final loaded = (await tester.runAsync(createTestImage))!;
      await tester.pumpWidget(const SizedBox());
      PaintingBinding.instance.imageCache
        ..evict(cacheKey)
        ..putIfAbsent(
          cacheKey,
          () => OneFrameImageStreamCompleter(
            SynchronousFuture(ImageInfo(image: loaded)),
          ),
        );
      await pump(tester, community(banner: bannerUrl));
      expect(find.byKey(bannerImageKey), findsOneWidget);
      expect(
        find.descendant(
          of: find.byKey(bannerImageKey),
          matching: find.byKey(fallbackBannerKey),
        ),
        findsNothing,
        reason: 'the banner image has loaded, not its placeholder',
      );

      final imageNodes = <SemanticsNode>[];
      bool visit(SemanticsNode node) {
        if (node.getSemanticsData().flagsCollection.isImage) {
          imageNodes.add(node);
        }
        node.visitChildren(visit);
        return true;
      }

      visit(tester.getSemantics(find.byType(CommunityHeader)));
      expect(imageNodes, isEmpty);
      semantics.dispose();
    });

    testWidgets('B6 without a banner image the overlay keeps its values', (
      tester,
    ) async {
      final rows =
          <
            ({TargetPlatform platform, List<double> stops, List<double> alphas})
          >[
            (
              platform: TargetPlatform.android,
              stops: [0.0, 0.5, 1.0],
              alphas: [0.0, 0.3, 1.0],
            ),
            (
              platform: TargetPlatform.iOS,
              stops: [0.0, 0.25, 0.55],
              alphas: [0.0, 0.6, 1.0],
            ),
          ];
      for (final row in rows) {
        await pump(tester, community(), platform: row.platform);

        final gradient = gradientUnder(tester, overlayKey);
        expect(gradient.stops, row.stops, reason: '${row.platform}');
        expect(gradient.colors.map((color) => color.a).toList(), [
          for (final alpha in row.alphas) closeTo(alpha, 0.001),
        ], reason: '${row.platform}');
      }
    });
  });
}
