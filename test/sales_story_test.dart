import 'package:bridge_one/core/app_icons.dart';
import 'package:bridge_one/home/sales_story.dart';
import 'package:bridge_one/home/story_header.dart';
import 'dart:ui' show PictureRecorder;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

/// The home's header over a page of [rows], as Home builds it.
Widget header({String? company, int unread = 0, List<String>? taps, int rows = 40}) => MaterialApp(
  home: Scaffold(
    body: CustomScrollView(
      slivers: [
        StoryHeader(
          company: company,
          unread: unread,
          at: 14,
          onMenu: () => taps?.add('menu'),
          onSearch: () => taps?.add('search'),
          onBell: () => taps?.add('bell'),
        ),
        SliverList.list(children: [for (var i = 0; i < rows; i++) SizedBox(height: 60, child: Text('Row $i'))]),
      ],
    ),
  ),
);

void main() {
  setUpAll(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    await AppIcons.load();
    // These tests are about the story's own clock.
    SalesStoryScene.stillInTests = false;
  });
  tearDownAll(() => SalesStoryScene.stillInTests = true);

  testWidgets('every second of every telling draws without errors', (tester) async {
    for (var look = 0; look < storyLooks.length; look++) {
      for (var at = 0.0; at < storySeconds; at += 0.5) {
        await tester.pumpWidget(MaterialApp(home: Scaffold(body: SalesStoryScene(look: look, at: at))));
        expect(tester.takeException(), isNull, reason: 'look $look at $at s');
      }
    }
  });

  test('each telling hands over with its own cut, never the same twice in a row', () {
    final cuts = [for (var i = 0; i < storyLooks.length; i++) storyTransitionOf(i)];
    expect(cuts.toSet().length, storyLooks.length, reason: 'ten tellings, ten cuts');
    for (var i = 0; i < cuts.length; i++) {
      expect(cuts[i], isNot(cuts[(i + 1) % cuts.length]));
    }
  });

  testWidgets('every cut draws without errors from start to end', (tester) async {
    for (var look = 0; look < storyLooks.length; look++) {
      for (var k = 0; k <= 8; k++) {
        final at = storySeconds - storyBlendSeconds + storyBlendSeconds * k / 8 - 0.001;
        await tester.pumpWidget(MaterialApp(home: Scaffold(body: SalesStoryScene(look: look, at: at))));
        expect(tester.takeException(), isNull, reason: '${storyTransitionOf(look).name} at $at s');
      }
    }
  });

  test('the painter draws any moment of any telling straight onto a canvas', () {
    // People, traffic, customers and birds come and go: many moments, none may throw.
    for (var look = 0; look < storyLooks.length; look++) {
      for (var at = 0.0; at < storySeconds; at += 1.3) {
        final recorder = PictureRecorder();
        StoryPainter(AlwaysStoppedAnimation((look * storySeconds + at) / storyLoopSeconds)).paint(Canvas(recorder), const Size(412, 220));
        recorder.endRecording().dispose();
      }
    }
  });

  test('the tellings take turns between town and village, each at its own grocer', () {
    expect(storyLooks.length, greaterThanOrEqualTo(3));
    for (var i = 1; i < storyLooks.length; i++) {
      expect(storyLooks[i].village, isNot(storyLooks[i - 1].village), reason: 'telling $i');
    }
    expect(storyLooks.map((l) => l.shop).toSet().length, storyLooks.length);
    expect(storyLooks.map((l) => l.shirt).toSet().length, storyLooks.length);
    expect(storyLoopSeconds, storySeconds * storyLooks.length);
  });

  testWidgets('the playing story pauses when asked and loops on its own', (tester) async {
    double now() => (tester.widget<CustomPaint>(find.descendant(of: find.byType(SalesStoryScene), matching: find.byType(CustomPaint))).painter! as StoryPainter).progress.value * storyLoopSeconds;
    await tester.pumpWidget(const MaterialApp(home: Scaffold(body: SalesStoryScene())));
    await tester.pump(const Duration(seconds: 10));
    expect(now(), closeTo(10, 0.2));
    await tester.pump(Duration(seconds: storySeconds.round()));
    expect(now(), closeTo(storySeconds + 10, 0.2), reason: 'the next telling after one');
    await tester.pump(Duration(seconds: storyLoopSeconds.round()));
    expect(now(), closeTo(storySeconds + 10, 0.2), reason: 'all the tellings, then from the first again');
    await tester.pumpWidget(const MaterialApp(home: Scaffold(body: SalesStoryScene(playing: false))));
    final held = now();
    await tester.pump(const Duration(seconds: 5));
    expect(now(), held);
    await tester.pumpWidget(const MaterialApp(home: Scaffold(body: SalesStoryScene())));
    await tester.pump(const Duration(seconds: 2));
    expect(now(), closeTo(held + 2, 0.2), reason: 'goes on from where it stopped');
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
    final away = now();
    await tester.pump(const Duration(seconds: 5));
    expect(now(), away);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    expect(now(), greaterThan(away));
  });

  testWidgets('the home header shows the app bar over the story and keeps both on top when scrolled', (tester) async {
    tester.view.physicalSize = const Size(1080, 2340);
    tester.view.devicePixelRatio = 2.75;
    addTearDown(tester.view.reset);
    final taps = <String>[];
    await tester.pumpWidget(header(company: 'Mariners Group', taps: taps));
    expect(find.text('BridgeOne'), findsOneWidget);
    expect(find.text('Mariners Group'), findsOneWidget);
    expect(find.byTooltip('Notifications'), findsOneWidget);

    // The buttons sit at the far right, the name card at the left.
    final width = tester.view.physicalSize.width / tester.view.devicePixelRatio;
    expect(tester.getRect(find.byKey(const ValueKey('story-bell'))).right, greaterThan(width - 24));
    expect(tester.getRect(find.text('BridgeOne')).left, lessThan(80));

    for (final key in ['story-menu', 'story-search', 'story-bell']) {
      await tester.tap(find.byKey(ValueKey(key)));
    }
    expect(taps, ['menu', 'search', 'bell']);

    double headerHeight() => tester.getSize(find.byType(SalesStoryScene)).height;
    expect(headerHeight(), storyBarHeight + storyOpenHeight);

    await tester.drag(find.byType(CustomScrollView), const Offset(0, -600));
    await tester.pump();
    expect(headerHeight(), storyShortHeight, reason: 'the story stays on top, shorter');
    expect(find.text('BridgeOne').hitTestable(), findsOneWidget, reason: 'the bar stays');
    expect(tester.takeException(), isNull);
  });

  testWidgets('the bell counts the unread notifications', (tester) async {
    await tester.pumpWidget(header(unread: 3));
    expect(find.byTooltip('Notifications, 3 unread'), findsOneWidget);
    expect(find.descendant(of: find.byKey(const Key('unread-badge')), matching: find.text('3')), findsOneWidget);
    await tester.pumpWidget(header(unread: 150));
    expect(find.text('99+'), findsOneWidget);
    await tester.pumpWidget(header());
    expect(find.byKey(const Key('unread-badge')), findsNothing);
  });

  testWidgets('under tests, and when motion is turned down, the story holds still', (tester) async {
    double now() => (tester.widget<CustomPaint>(find.descendant(of: find.byType(SalesStoryScene), matching: find.byType(CustomPaint))).painter! as StoryPainter).progress.value * storyLoopSeconds;
    await tester.pumpWidget(const MaterialApp(home: MediaQuery(data: MediaQueryData(disableAnimations: true), child: SalesStoryScene())));
    await tester.pump(const Duration(seconds: 5));
    expect(now(), closeTo(SalesStoryScene.stillAt, 1e-9));
    expect(tester.binding.hasScheduledFrame, isFalse);
    SalesStoryScene.stillInTests = true;
    addTearDown(() => SalesStoryScene.stillInTests = false);
    await tester.pumpWidget(const MaterialApp(home: Scaffold(body: SalesStoryScene(key: ValueKey('again')))));
    await tester.pump(const Duration(seconds: 5));
    expect(now(), closeTo(SalesStoryScene.stillAt, 1e-9));
  });

  testWidgets('the story draws in a short strip and a tall box alike', (tester) async {
    for (final height in [90.0, 150.0, 400.0]) {
      await tester.pumpWidget(MaterialApp(home: Scaffold(body: Center(child: SizedBox(width: 393, height: height, child: const SalesStoryScene(at: 14, top: 20, floor: 16))))));
      expect(tester.takeException(), isNull, reason: 'height $height');
    }
  });

  testWidgets('the story can start from any telling', (tester) async {
    double now() => (tester.widget<CustomPaint>(find.descendant(of: find.byType(SalesStoryScene), matching: find.byType(CustomPaint))).painter! as StoryPainter).progress.value * storyLoopSeconds;
    await tester.pumpWidget(const MaterialApp(home: Scaffold(body: SalesStoryScene(look: 2))));
    expect(now(), closeTo(2 * storySeconds, 0.01));
    await tester.pumpWidget(const MaterialApp(home: Scaffold(body: SalesStoryScene(look: 1, at: 14))));
    expect(now(), closeTo(storySeconds + 14, 0.01));
  });

  testWidgets('a narrow phone shows the header without overflow', (tester) async {
    tester.view.physicalSize = const Size(720, 1400);
    tester.view.devicePixelRatio = 2;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(header(company: 'A very long business unit name for a small phone', unread: 12));
    expect(tester.takeException(), isNull);
  });
}
