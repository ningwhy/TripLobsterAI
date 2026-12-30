import assert from 'node:assert/strict';
import os from 'node:os';
import path from 'node:path';
import fs from 'node:fs';

import { openDb } from '../src/db.js';
import { decorateAffiliateUrl, recordAffiliateClick, getAffiliateStats } from '../src/affiliate.js';
import { buildContextualLinks } from '../src/booking.js';
import {
  buildArcPoints,
  buildGroundChordPoints,
  parseAmapPolylineString,
  downsampleTrack,
  resolveSegmentTrack,
} from '../src/mapTracks.js';

let passed = 0;
async function test(name, fn) {
  await fn();
  console.log(`  PASS  ${name}`);
  passed++;
}

console.log('=== map_and_affiliate tests ===');

await test('decorateAffiliateUrl injects env affiliate ids for 4 platforms without hardcoding secrets', () => {
  const env = {
    CTRIP_UNION_ALLIANCE_ID: '12345',
    CTRIP_UNION_SID: '67890',
    QUNAR_UNION_ID: 'qnr_abc',
    MEITUAN_UNION_SID: 'mt_xyz',
    FLIGGY_PID: 'mm_111_222_333',
  };
  assert.match(decorateAffiliateUrl('ctrip', 'https://m.ctrip.com/webapp/hotel/list?keyword=foo', env), /AllianceID=12345/);
  assert.match(decorateAffiliateUrl('ctrip', 'https://m.ctrip.com/webapp/hotel/list?keyword=foo', env), /SID=67890/);
  assert.match(decorateAffiliateUrl('qunar', 'https://touch.qunar.com/hotel/hotellist?city=%E4%B8%8A%E6%B5%B7', env), /ex_track=qnr_abc/);
  assert.match(decorateAffiliateUrl('meituan', 'https://i.meituan.com/s/test', env), /sid=mt_xyz/);
  assert.match(decorateAffiliateUrl('fliggy', 'https://h5.m.taobao.com/trip/flight/search/index.html', env), /pid=mm_111_222_333/);

  // No env → untouched clean URL
  assert.equal(decorateAffiliateUrl('qunar', 'https://touch.qunar.com/hotel/hotellist?city=sh', {}), 'https://touch.qunar.com/hotel/hotellist?city=sh');
});

await test('buildContextualLinks includes qunar across hotel, flight, train, and ticket', () => {
  for (const args of [
    { kind: 'hotel', name: '上海西岸美高梅酒店', city: '上海', checkIn: '2027-01-14', checkOut: '2027-01-16' },
    { kind: 'transit', depCity: '北京', arrCity: '上海', date: '2027-01-14', vehicle: 'flight' },
    { kind: 'transit', depCity: '北京', arrCity: '上海', date: '2027-01-14', vehicle: 'highSpeedTrain' },
    { kind: 'ticket', name: '上海迪士尼度假区', city: '上海', date: '2027-01-15' },
  ]) {
    const links = buildContextualLinks(args);
    const platforms = links.map((l) => l.platform);
    assert.ok(platforms.includes('ctrip'), `missing ctrip for ${args.kind}`);
    assert.ok(platforms.includes('qunar'), `missing qunar for ${args.kind}`);
    assert.ok(platforms.includes('meituan'), `missing meituan for ${args.kind}`);
    assert.ok(platforms.includes('fliggy'), `missing fliggy for ${args.kind}`);
  }
});

await test('recordAffiliateClick persists and getAffiliateStats aggregates by platform/kind', () => {
  const tmpDir = fs.mkdtempSync(path.join(os.tmpdir(), 'trip-aff-'));
  const dbPath = path.join(tmpDir, 'test.db');
  try {
    const db = openDb(dbPath);
    const r1 = recordAffiliateClick(db, {
      platform: 'qunar',
      kind: 'hotel',
      tripId: 't-1',
      itemName: '美高梅',
      city: '上海',
      source: 'compare_sheet',
      targetUrl: 'https://touch.qunar.com/hotel/hotellist?city=sh',
    });
    assert.equal(r1.ok, true);
    recordAffiliateClick(db, { platform: 'ctrip', kind: 'flight', targetUrl: 'https://m.ctrip.com/' });
    recordAffiliateClick(db, { platform: 'qunar', kind: 'hotel', targetUrl: 'https://touch.qunar.com/' });

    const stats = getAffiliateStats(db, { days: 7 });
    assert.equal(stats.totalClicks, 3);
    assert.equal(stats.byPlatform[0].platform, 'qunar');
    assert.equal(stats.byPlatform[0].count, 2);

    assert.throws(() => recordAffiliateClick(db, { platform: 'evil', kind: 'hotel' }), /不支持的 OTA 平台/);
    db.close();
  } finally {
    fs.rmSync(tmpDir, { recursive: true, force: true });
  }
});

await test('buildArcPoints / buildGroundChordPoints / parseAmapPolylineString / downsampleTrack', () => {
  const arc = buildArcPoints({ lat: 40.08, lng: 116.58 }, { lat: 31.14, lng: 121.81 }, { lift: 0.24, steps: 20 });
  assert.equal(arc.length, 21);
  assert.ok(Math.abs(arc[0][0] - 40.08) < 0.001);
  assert.ok(Math.abs(arc[20][0] - 31.14) < 0.001);

  const chord = buildGroundChordPoints({ lat: 40.08, lng: 116.58 }, { lat: 31.14, lng: 121.81 }, 10);
  assert.equal(chord.length, 11);

  const parsed = parseAmapPolylineString('121.65,31.14;121.66,31.15;121.67,31.16');
  assert.deepEqual(parsed, [[31.14, 121.65], [31.15, 121.66], [31.16, 121.67]]);

  const big = Array.from({ length: 200 }, (_, i) => [31 + i * 0.001, 121 + i * 0.001]);
  const ds = downsampleTrack(big, 50);
  assert.equal(ds.length, 50);
  assert.deepEqual(ds[0], big[0]);
  assert.deepEqual(ds[49], big[199]);
});

await test('resolveSegmentTrack produces lofted arc for flight and calls Amap for intra-city drive/walk/transit', async () => {
  const flight = await resolveSegmentTrack(
    { id: 'pek', lat: 40.08, lng: 116.58, city: '北京' },
    { id: 'pvg', lat: 31.14, lng: 121.81, city: '上海', vehicle: 'flight', scope: 'intercity' },
    { amapFn: async () => { throw new Error('should not call amap for flight'); } },
  );
  assert.equal(flight.source, 'arc_flight');
  assert.ok(flight.points.length >= 30);
  assert.ok(flight.shadowPoints.length >= 10);
  assert.ok(flight.distanceKm > 1000 && flight.distanceKm < 1200);

  const drive = await resolveSegmentTrack(
    { id: 'a', lat: 31.14, lng: 121.65, city: '上海' },
    { id: 'b', lat: 31.23, lng: 121.47, city: '上海', vehicle: 'taxi', scope: 'intracity' },
    {
      amapFn: async (apiPath) => {
        assert.equal(apiPath, '/v3/direction/driving');
        return {
          status: '1',
          route: { paths: [{ duration: '1800', steps: [{ polyline: '121.65,31.14;121.55,31.18;121.47,31.23' }] }] },
        };
      },
    },
  );
  assert.equal(drive.source, 'amap_drive');
  assert.equal(drive.durationMinutes, 30);
  assert.equal(drive.points.length, 3);
});

console.log(`ALL ${passed} TESTS PASSED`);
