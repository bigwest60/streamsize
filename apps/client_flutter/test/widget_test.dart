import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:streamsize_client/main.dart';
import 'package:streamsize_platform_discovery/streamsize_platform_discovery.dart';

/// Scrolls [finder] into view (the flow content is taller than the test
/// viewport) and taps it.
Future<void> tapInViewport(WidgetTester tester, Finder finder) async {
  await tester.ensureVisible(finder);
  await tester.pumpAndSettle();
  await tester.tap(finder);
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('renders smarter device scan step and resets on Start over',
      (tester) async {
    await tester.binding.setSurfaceSize(const Size(1400, 1200));
    addTearDown(() => tester.binding.setSurfaceSize(null));

    await tester.pumpWidget(
      MaterialApp(
        home: RecommendationFlowPage(discovery: MockDiscoveryService()),
      ),
    );

    expect(find.text('Find the plan your home actually needs.'), findsOneWidget);

    await tester.pumpAndSettle();
    expect(find.bySemanticsLabel('Visible devices: 5'), findsOneWidget);

    await tapInViewport(tester, find.text('Continue'));
    expect(find.text('Review your home scan'), findsOneWidget);

    await tapInViewport(tester, find.text('Add a device manually'));

    expect(find.text('Add a device'), findsOneWidget);
    await tester.enterText(find.byType(TextField), 'My Custom NAS');
    await tester.tap(find.text('Add device'));
    await tester.pumpAndSettle();

    // Manual devices count toward the sidebar total (#13 regression cover).
    expect(find.bySemanticsLabel('Visible devices: 6'), findsOneWidget);

    await tapInViewport(tester, find.text('Continue'));
    expect(find.text('How busy does your home get?'), findsOneWidget);

    await tapInViewport(tester, find.text('Continue'));
    expect(find.text('Your right-sized plan'), findsOneWidget);

    await tapInViewport(tester, find.text('Start over'));

    // Start over resets to a clean initial state (#12 regression cover).
    expect(find.text('Find the plan your home actually needs.'), findsOneWidget);
    expect(find.bySemanticsLabel('Visible devices: 5'), findsOneWidget);
  });
}