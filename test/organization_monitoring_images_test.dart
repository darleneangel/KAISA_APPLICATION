import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kaisa_application/features/resident/organizations/organization_profile_widgets.dart';

void main() {
  test('organization media resolver accepts authorized references', () {
    const asset = 'assets/images/cavite/stitch-organization-coast.jpg';
    const url =
        'https://example.supabase.co/storage/v1/object/public/kaisa-org-branding/id/cover/image.jpg';
    expect(OrganizationImage.resolvedSource(asset), asset);
    expect(OrganizationImage.resolvedSource(url), url);
    expect(OrganizationImage.resolvedSource('../private/image.jpg'), isNull);
    expect(OrganizationImage.resolvedSource(null), isNull);
  });

  testWidgets('neutral fallback still renders a stored asset image', (
    tester,
  ) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: SizedBox(
            width: 100,
            height: 100,
            child: OrganizationImage(
              reference: 'assets/images/cavite/stitch-organization-coast.jpg',
              icon: Icons.apartment,
              neutralFallback: true,
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.byType(Image), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
