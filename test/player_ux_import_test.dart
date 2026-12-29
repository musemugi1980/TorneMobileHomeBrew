/// Player UX import (plan 185 supplement, adopted from tak's
/// KAI derivative): Windows mini-player geometry and channel,
/// click-to-toggle OSD, Android volume gesture with coalesced
/// application, persisted volume/mute, Jikkyo reference scaling
/// and the feature credit.
library;

import 'dart:async';

import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tmhb/app/desktop_mini_player.dart';
import 'package:tmhb/app/providers.dart';
import 'package:tmhb/core/core.dart';
import 'package:tmhb/ui/feature_credits.dart';
import 'package:tmhb/ui/jikkyo_overlay.dart';
import 'package:tmhb/ui/mini_player_presentation.dart';
import 'package:tmhb/ui/player_click_osd.dart';
import 'package:tmhb/ui/player_volume.dart';

Future<void> flush() async {
  await Future<void>.delayed(Duration.zero);
  await Future<void>.delayed(Duration.zero);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('mini player geometry', () {
    test('parses a valid rectangle and rejects broken values', () {
      final geometry = MiniPlayerGeometry.fromJsonString(
        '{"x":10,"y":20,"width":640,"height":360,"dpi":144,"pinned":false}',
      );
      expect(geometry, isNotNull);
      expect(geometry!.width, 640);
      expect(geometry.pinned, isFalse);
      expect(MiniPlayerGeometry.fromJsonString('not json'), isNull);
      expect(
        MiniPlayerGeometry.fromJsonString(
          '{"x":0,"y":0,"width":10,"height":10}',
        ),
        isNull,
      );
      expect(MiniPlayerGeometry.fromMap(null), isNull);
    });

    test('corrupt store falls back and save deduplicates', () async {
      final store = InMemoryKeyValueStore();
      await store.write(DesktopMiniPlayer.geometryKey, '{broken');
      const channel = MethodChannel('test/window_control');
      final calls = <MethodCall>[];
      var geometry = <String, Object?>{
        'x': 100,
        'y': 80,
        'width': 640,
        'height': 360,
        'dpi': 96,
        'pinned': true,
      };
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (call) async {
            calls.add(call);
            return switch (call.method) {
              'miniPlayerGeometry' => geometry,
              _ => true,
            };
          });
      addTearDown(() {
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(channel, null);
      });

      final mini = DesktopMiniPlayer(store, channel: channel);
      expect(await mini.enter(), isTrue);
      expect(calls.single.method, 'enterMiniPlayer');
      expect(calls.single.arguments, isNull);

      await mini.save();
      final saved = await store.read(DesktopMiniPlayer.geometryKey);
      expect(MiniPlayerGeometry.fromJsonString(saved)?.width, 640);

      // The same rectangle again: no rewrite of the store.
      await store.write(DesktopMiniPlayer.geometryKey, 'sentinel');
      await mini.save();
      expect(await store.read(DesktopMiniPlayer.geometryKey), 'sentinel');

      geometry = {...geometry, 'x': 120};
      await mini.save();
      final updated = await store.read(DesktopMiniPlayer.geometryKey);
      expect(MiniPlayerGeometry.fromJsonString(updated)?.x, 120);
    });

    test('reference scale and video rectangle', () {
      const reference = MiniPlayerReference(
        normalPictureHeight: 720,
        normalOverlayHeight: 800,
      );
      expect(reference.scaleFor(180), 0.25);
      expect(reference.scaleFor(0), 1.0);
      final rect = miniPlayerVideoRect(const Size(800, 600), 16 / 9);
      expect(rect.width, 800);
      expect(rect.height, closeTo(450, 0.01));
      expect(rect.top, closeTo(75, 0.01));
    });
  });

  group('volume', () {
    test('applier coalesces to the latest pending value', () async {
      final applied = <double>[];
      final gate = Completer<void>();
      var first = true;
      final applier = VolumeApplier((value) async {
        applied.add(value);
        if (first) {
          first = false;
          await gate.future;
        }
      });
      final done = applier.set(10);
      unawaited(applier.set(20));
      unawaited(applier.set(30));
      gate.complete();
      await done;
      await flush();
      expect(applied, [10, 30]);
      applier.close();
    });

    test('drag volume clamps to the 0-100 range', () {
      expect(
        playerVolumeForDrag(startVolume: 50, dy: -160, dragHeight: 320),
        100,
      );
      expect(playerVolumeForDrag(startVolume: 50, dy: 320, dragHeight: 320), 0);
    });

    test('providers restore and persist volume, mute and click OSD', () async {
      final store = InMemoryKeyValueStore();
      await store.write(PlayerVolumeNotifier.key, '42');
      await store.write(PlayerMutedNotifier.key, 'true');
      await store.write(PlayerClickOsdNotifier.key, 'true');
      final container = ProviderContainer(
        overrides: [keyValueStoreProvider.overrideWithValue(store)],
      );
      addTearDown(container.dispose);
      expect(container.read(playerVolumeProvider), 100);
      container.read(playerMutedProvider);
      container.read(playerClickOsdProvider);
      await flush();
      expect(container.read(playerVolumeProvider), 42);
      expect(container.read(playerMutedProvider), isTrue);
      expect(container.read(playerClickOsdProvider), isTrue);

      container.read(playerVolumeProvider.notifier).setVolume(65);
      container.read(playerMutedProvider.notifier).setMuted(false);
      await container.read(playerVolumeProvider.notifier).save();
      await container.read(playerMutedProvider.notifier).save();
      expect(await store.read(PlayerVolumeNotifier.key), '65.0');
      expect(await store.read(PlayerMutedNotifier.key), 'false');
    });

    testWidgets('Android edge gesture adjusts only on vertical drag', (
      tester,
    ) async {
      final volumes = <double>[];
      var ended = 0;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Stack(
              children: [
                Positioned(
                  top: 0,
                  right: 0,
                  bottom: 0,
                  width: 88,
                  child: AndroidVolumeGestureOverlay(
                    volume: 50,
                    muted: false,
                    onVolume: volumes.add,
                    onVolumeEnd: () => ended++,
                    onToggleMute: () {},
                  ),
                ),
              ],
            ),
          ),
        ),
      );

      final center = tester.getCenter(find.byType(AndroidVolumeGestureOverlay));
      await tester.dragFrom(center, const Offset(-60, 4));
      await tester.pump();
      expect(volumes, isEmpty);
      expect(ended, 0);

      await tester.dragFrom(center, const Offset(0, -120));
      await tester.pump();
      expect(volumes, isNotEmpty);
      expect(volumes.last, greaterThan(50));
      expect(ended, 1);
      expect(find.textContaining('%'), findsOneWidget);
    });
  });

  group('click OSD', () {
    testWidgets('hover does not show it, click toggles it', (tester) async {
      var toggledPlay = 0;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SizedBox(
              width: 800,
              height: 450,
              child: PlayerClickOsd(
                playingStream: const Stream<bool>.empty(),
                positionStream: const Stream<Duration>.empty(),
                durationStream: const Stream<Duration>.empty(),
                initialPlaying: true,
                initialPosition: Duration.zero,
                initialDuration: Duration.zero,
                onTogglePlay: () => toggledPlay++,
                live: true,
                chapters: const [],
                seekable: ValueNotifier<bool>(false),
                volume: 80,
                muted: false,
                jikkyoAvailable: false,
                jikkyoOn: false,
                isFullscreen: false,
                onSkip: (_) {},
                onChapter: (_) {},
                onSeek: (_) {},
                onPrevious: () {},
                onNext: () {},
                onVolume: (_) {},
                onVolumeEnd: () {},
                onToggleMute: () {},
                onToggleJikkyo: () {},
                onMiniPlayer: () {},
                onToggleFullscreen: () {},
              ),
            ),
          ),
        ),
      );

      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      await mouse.addPointer(location: const Offset(100, 100));
      await mouse.moveTo(const Offset(400, 200));
      await tester.pump();
      expect(find.text('LIVE'), findsNothing);

      await tester.tapAt(const Offset(400, 200));
      await tester.pump();
      expect(find.text('LIVE'), findsOneWidget);
      expect(find.byIcon(Icons.pause), findsOneWidget);

      await tester.tap(find.byIcon(Icons.pause));
      await tester.pump();
      expect(toggledPlay, 1);
      expect(find.text('LIVE'), findsOneWidget);

      await tester.tapAt(const Offset(400, 100));
      await tester.pump();
      expect(find.text('LIVE'), findsNothing);
    });

    test('time formatting', () {
      expect(formatPlayerOsdTime(const Duration(seconds: 65)), '01:05');
      expect(
        formatPlayerOsdTime(const Duration(hours: 1, minutes: 2, seconds: 3)),
        '1:02:03',
      );
    });
  });

  group('mini controls and Jikkyo scaling', () {
    testWidgets('compact controls fire their actions', (tester) async {
      final actions = <String>[];
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SizedBox(
              width: 480,
              height: 270,
              child: MiniPlayerControls(
                playing: false,
                volume: 70,
                muted: false,
                jikkyoAvailable: true,
                jikkyoOn: false,
                pinned: true,
                live: true,
                onTogglePlay: () => actions.add('play'),
                onVolume: (_) {},
                onVolumeEnd: () {},
                onToggleMute: () => actions.add('mute'),
                onToggleJikkyo: () => actions.add('jikkyo'),
                onPrevious: () => actions.add('previous'),
                onNext: null,
                onTogglePinned: () => actions.add('pin'),
                onExit: () => actions.add('exit'),
                onDrag: () => actions.add('drag'),
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.byIcon(Icons.play_arrow));
      await tester.tap(find.byIcon(Icons.push_pin));
      await tester.tap(find.byIcon(Icons.open_in_full));
      await tester.pump();
      expect(actions, ['play', 'pin', 'exit']);
      final next = tester.widget<IconButton>(
        find.ancestor(
          of: find.byIcon(Icons.skip_next),
          matching: find.byType(IconButton),
        ),
      );
      expect(next.onPressed, isNull);
    });

    test('Jikkyo text shrinks below the normal minimum in mini mode', () {
      final normal = resolveJikkyoBaseFontSize(
        JikkyoTextSizePreset.normal,
        720,
      );
      expect(normal, closeTo(47.52, 0.01));
      final mini = resolveJikkyoBaseFontSize(
        JikkyoTextSizePreset.normal,
        180,
        referencePictureHeight: 720,
        pictureHeight: 180,
      );
      expect(mini, closeTo(11.88, 0.01));
      expect(mini, lessThan(14));
      // Without a reference the usual minimum still applies.
      expect(resolveJikkyoBaseFontSize(JikkyoTextSizePreset.normal, 180), 14);
    });

    test('the player UX tak credit appears exactly once', () {
      final tak = featureCredits
          .where((credit) => credit.name.contains('プレイヤー操作性'))
          .toList();
      expect(tak, hasLength(1));
      expect(tak.single.source, contains('tak'));
      // No credit entry is duplicated by the branch merges.
      final names = featureCredits.map((credit) => credit.name).toList();
      expect(names.toSet(), hasLength(names.length));
    });
  });
}
