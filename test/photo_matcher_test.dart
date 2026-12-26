import 'package:flutter_test/flutter_test.dart';
import 'package:trip_planner/models/photo_entry.dart';
import 'package:trip_planner/models/trip_models.dart';
import 'package:trip_planner/models/trip_photo.dart';
import 'package:trip_planner/utils/photo_matcher.dart';

void main() {
  final mom = Member(id: 'm-mom', name: '妈妈', role: MemberRole.admin);
  final dad = Member(id: 'm-dad', name: '爸爸', role: MemberRole.member);

  Trip buildTrip() {
    return Trip(
      id: 'trip-p1',
      name: '北京2日家庭游',
      startDate: DateTime(2026, 10, 1),
      endDate: DateTime(2026, 10, 2),
      members: [mom, dad],
      days: [
        TripDay(
          date: DateTime(2026, 10, 1),
          dayNumber: 1,
          locations: [
            Location(
              id: 'loc-gugong',
              name: '故宫博物院',
              address: '景山前街4号',
              city: '北京',
              latitude: 39.9163,
              longitude: 116.3972,
              type: LocationType.attraction,
              arrivalTime: '09:00',
              stayMinutes: 180, // 09:00 -> 12:00
            ),
            Location(
              id: 'loc-duck',
              name: '四季民福烤鸭店',
              address: '南池子大街',
              city: '北京',
              latitude: 39.9150,
              longitude: 116.4030,
              type: LocationType.restaurant,
              transportMinutes: 15,
              stayMinutes: 75, // 12:15 -> 13:30
            ),
          ],
        ),
      ],
    );
  }

  group('PhotoMatcher 地点 × 人物时空匹配与聚合', () {
    test('GPS 命中、时刻窗命中、行程外照片过滤与人物统计同步', () {
      final trip = buildTrip();
      final entries = <PhotoEntry>[
        // 1. 有精确 GPS 落在故宫附近 → gps 命中故宫
        PhotoEntry(
          assetId: 'img-1',
          createdAt: DateTime(2026, 10, 1, 10, 5),
          width: 4000,
          height: 3000,
          latitude: 39.9168,
          longitude: 116.3975,
        ),
        // 2. 无 GPS（例如微信保存），但拍摄时刻 12:40 落在烤鸭店时段 [12:15, 13:30] → timeWindow 命中烤鸭店
        PhotoEntry(
          assetId: 'img-2',
          createdAt: DateTime(2026, 10, 1, 12, 40),
          width: 3000,
          height: 2000,
        ),
        // 3. 当天晚上 21:30 随拍，无 GPS 且不在站点时段 → 诚实归为 dayOnly（不硬塞进烤鸭店）
        PhotoEntry(
          assetId: 'img-3',
          createdAt: DateTime(2026, 10, 1, 21, 30),
          width: 3000,
          height: 2000,
        ),
        // 4. 非行程日期照片 → 自动过滤
        PhotoEntry(
          assetId: 'img-outside',
          createdAt: DateTime(2026, 9, 15, 10, 0),
          width: 1920,
          height: 1080,
        ),
      ];

      var matched = PhotoMatcher.matchEntriesToTrip(
        trip: trip,
        entries: entries,
        uploader: mom,
      );

      expect(matched.length, 3);
      expect(matched[0].locationId, 'loc-gugong');
      expect(matched[0].matchSource, PhotoMatchSource.gps);
      expect(matched[1].locationId, 'loc-duck');
      expect(matched[1].matchSource, PhotoMatchSource.timeWindow);
      expect(matched[2].locationId, isNull);
      expect(matched[2].matchSource, PhotoMatchSource.dayOnly);

      // 给第 1 张照片标记爸爸妈妈同框出镜
      matched = [
        matched[0].copyWith(peopleMemberIds: [mom.id, dad.id]),
        matched[1],
        matched[2],
      ];

      final byLoc = PhotoMatcher.groupByLocation(trip, matched);
      expect(byLoc.length, 3);
      expect(byLoc[0].title, '故宫博物院');
      expect(byLoc[1].title, '四季民福烤鸭店');
      expect(byLoc[2].isUnassigned, isTrue);

      final byPerson = PhotoMatcher.groupByPerson(trip, matched);
      final momBucket = byPerson.firstWhere((b) => b.memberId == mom.id);
      final dadBucket = byPerson.firstWhere((b) => b.memberId == dad.id);
      expect(momBucket.photos.length, 3);
      expect(dadBucket.photos.length, 1);
      expect(dadBucket.taggedCount, 1);

      PhotoMatcher.syncPhotoIdsIntoTrip(trip, matched);
      expect(trip.days[0].locations[0].photoIds.length, 1);
      expect(trip.days[0].locations[1].photoIds.length, 1);
      expect(mom.photoIds.length, 3);
      expect(dad.photoIds.length, 1);
    });
  });
}
