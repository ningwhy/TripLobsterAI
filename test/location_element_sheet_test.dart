import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:trip_planner/models/trip_models.dart';
import 'package:trip_planner/widgets/timeline/location_card.dart';
import 'package:trip_planner/widgets/timeline/location_element_sheet.dart';

void main() {
  testWidgets('LocationCard concise 酒店显示「住 · 连住」而非「玩 10小时」', (tester) async {
    final hotel = Location(
      name: '上海西岸美高梅酒店',
      address: '云锦路',
      type: LocationType.hotel,
      stayMinutes: 600,
      stayNote: '连住',
    );
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: LocationCard(
            location: hotel,
            concise: true,
            showPrice: false,
            onTap: () {},
            onOta: () {},
            onEditStay: () {},
            onRemove: () {},
          ),
        ),
      ),
    );
    expect(find.text('住 · 连住'), findsOneWidget);
    expect(find.textContaining('玩 10小时'), findsNothing);
  });

  testWidgets('LocationElementSheet 内聚当前点「票务 · 指南 · 相册」并即时回写状态与凭证', (tester) async {
    final loc = Location(
      id: 'loc-disney',
      name: '上海迪士尼度假区',
      address: '川沙新镇',
      city: '上海',
      type: LocationType.attraction,
      openTime: '08:30',
      closeTime: '21:30',
      photoIds: const ['p1', 'p2'],
    );
    var savedCount = 0;

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: LocationElementSheet(
            location: loc,
            onSaveChanged: () => savedCount++,
            onNav: () {},
            onCtrip: () {},
            onMeituan: () {},
            onEditStay: () {},
            onMoveDay: () {},
            onRemove: () {},
            onManualCost: () {},
            onOpenDayGuide: () {},
            onOpenPhotos: () {},
          ),
        ),
      ),
    );

    // 票务 Tab：切到已订并填写取票码
    await tester.tap(find.text('已订'));
    await tester.pump();
    expect(loc.bookingStatus, 'booked');
    expect(savedCount, 1);

    await tester.enterText(find.widgetWithText(TextField, '取票码 / 确认号'), 'SH8888');
    await tester.tap(find.text('保存'));
    await tester.pump();
    expect(loc.voucherCode, 'SH8888');

    // 切到指南 Tab：能看到营业时间
    await tester.tap(find.text('指南'));
    await tester.pumpAndSettle();
    expect(find.textContaining('08:30–21:30'), findsOneWidget);

    // 切到相册 Tab：能看到照片数量
    await tester.tap(find.text('相册 2'));
    await tester.pumpAndSettle();
    expect(find.text('本站已关联 2 张照片'), findsOneWidget);
  });
}
