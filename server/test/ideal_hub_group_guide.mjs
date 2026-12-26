// 一站式预订清单、当地天气吃玩指南、攻略解析与小队照片协同全链路测试（零网络、零端口监听，沙箱100%可跑）
import assert from 'node:assert/strict';
import { openDb } from '../src/db.js';
import { registerAuthRoutes } from '../src/auth.js';
import { registerSyncRoutes } from '../src/sync.js';
import { buildBookingManifest, registerBookingRoutes } from '../src/booking.js';
import { deriveWeatherTips, deriveSpotExperienceTips, parseTravelNotes, registerGuideRoutes } from '../src/guide.js';
import { registerGroupRoutes } from '../src/group.js';

let passed = 0;
let failed = 0;
function check(name, cond, detail = '') {
  if (cond) {
    passed++;
    console.log(`PASS ${name}${detail ? ` | ${detail}` : ''}`);
  } else {
    failed++;
    console.error(`FAIL ${name}${detail ? ` | ${detail}` : ''}`);
  }
}

// 轻量内存路由调用器（直接驱动注册到 Express 风格 app 上的路由栈，无需绑定 localhost 端口）
function createHarness() {
  const routes = [];
  const app = {
    get: (path, ...handlers) => routes.push({ method: 'GET', path, handlers }),
    post: (path, ...handlers) => routes.push({ method: 'POST', path, handlers }),
    patch: (path, ...handlers) => routes.push({ method: 'PATCH', path, handlers }),
    delete: (path, ...handlers) => routes.push({ method: 'DELETE', path, handlers }),
  };

  function matchPath(pattern, actualPath) {
    const pSegs = pattern.split('/').filter(Boolean);
    const aSegs = actualPath.split('/').filter(Boolean);
    if (pSegs.length !== aSegs.length) return null;
    const params = {};
    for (let i = 0; i < pSegs.length; i++) {
      if (pSegs[i].startsWith(':')) {
        params[pSegs[i].slice(1)] = decodeURIComponent(aSegs[i]);
      } else if (pSegs[i] !== aSegs[i]) {
        return null;
      }
    }
    return params;
  }

  async function call(method, rawUrl, { body = null, token = null } = {}) {
    const u = new URL(rawUrl, 'http://local.test');
    const query = Object.fromEntries(u.searchParams.entries());
    let matched = null;
    let params = {};
    for (const r of routes) {
      if (r.method !== method) continue;
      const m = matchPath(r.path, u.pathname);
      if (m) {
        matched = r;
        params = m;
        break;
      }
    }
    assert.ok(matched, `未找到路由 ${method} ${u.pathname}`);

    let statusCode = 200;
    let payload = null;
    let finished = false;
    const req = {
      method,
      path: u.pathname,
      params,
      query,
      body: body ?? {},
      headers: token ? { authorization: `Bearer ${token}` } : {},
      socket: { remoteAddress: '127.0.0.1' },
    };
    const res = {
      setHeader() {},
      status(code) {
        statusCode = code;
        return this;
      },
      json(obj) {
        payload = obj;
        finished = true;
        return this;
      },
      sendStatus(code) {
        statusCode = code;
        finished = true;
        return this;
      },
    };

    let idx = 0;
    async function runNext(err) {
      if (err) {
        statusCode = err.status || 500;
        payload = { error: err.expose ? err.message : '服务内部错误' };
        finished = true;
        return;
      }
      if (finished || idx >= matched.handlers.length) return;
      const fn = matched.handlers[idx++];
      try {
        await fn(req, res, runNext);
      } catch (e) {
        await runNext(e);
      }
    }
    await runNext();
    return { status: statusCode, data: payload };
  }

  return { app, call };
}

console.log('=== 1. 一站式票务与连住酒店聚合测试 (booking.js) ===');
{
  const sampleTrip = {
    id: 'trip-1',
    name: '北京-威海4日',
    startDate: '2026-10-01',
    endDate: '2026-10-04',
    adults: 2,
    children: 1,
    rooms: 1,
    roomType: 'family',
    homeLocation: { name: '家', city: '北京' },
    days: [
      {
        dayNumber: 1,
        date: '2026-10-01',
        locations: [
          { id: 'hub-dep', name: '北京南站', city: '北京', type: 'transport' },
          {
            id: 'hub-arr',
            name: '威海站',
            city: '威海',
            type: 'transport',
            transport: {
              type: 'highSpeedTrain',
              scope: 'intercity',
              flightNumber: 'G1085',
              departureTime: '08:00',
              arrivalTime: '13:20',
              price: 360,
              isFixed: true,
              estimated: false,
            },
            bookingStatus: 'booked',
            voucherCode: 'E889911',
            manualCost: 900,
          },
          { id: 'att-1', name: '刘公岛', city: '威海', type: 'attraction', arrivalTime: '14:30' },
          { id: 'hot-1', name: '那香海温德姆酒店', city: '威海', type: 'hotel', manualCost: 1380, voucherCode: 'HT-001' },
        ],
      },
      {
        dayNumber: 2,
        date: '2026-10-02',
        locations: [
          { id: 'att-2', name: '威海博物馆', city: '威海', type: 'attraction', lastEntryTime: '16:30' },
          { id: 'hot-2', name: '那香海温德姆酒店', city: '威海', type: 'hotel', stayNote: '连住' },
        ],
      },
      {
        dayNumber: 3,
        date: '2026-10-03',
        locations: [
          { id: 'hot-3', name: '那香海温德姆酒店', city: '威海', type: 'hotel', stayNote: '连住' },
        ],
      },
      {
        dayNumber: 4,
        date: '2026-10-04',
        locations: [
          { id: 'hot-4', name: '济南泉城大酒店', city: '济南', type: 'hotel' },
        ],
      },
    ],
  };

  const manifest = buildBookingManifest(sampleTrip);
  check('B1 跨城高铁段精准提取出发/到达城与参考票价',
    manifest.transports.length === 1 &&
      manifest.transports[0].depCity === '北京' &&
      manifest.transports[0].arrCity === '威海' &&
      manifest.transports[0].referenceTotal === 360 * 3,
    JSON.stringify({ dep: manifest.transports[0].depCity, arr: manifest.transports[0].arrCity, ref: manifest.transports[0].referenceTotal })
  );
  check('B2 连续3晚同名酒店自动合并为1笔3晚订单，第4晚异城独立',
    manifest.hotels.length === 2 &&
      manifest.hotels[0].nights === 3 &&
      manifest.hotels[0].checkIn === '2026-10-01' &&
      manifest.hotels[0].checkOut === '2026-10-04' &&
      manifest.hotels[1].nights === 1,
    `hotels=${manifest.hotels.map((h) => `${h.name}:${h.checkIn}->${h.checkOut}(${h.nights}晚)`).join(', ')}`
  );
  check('B3 连住酒店深链已携带 checkIn 与 checkOut 参数',
    manifest.hotels[0].links.some((l) => l.url.includes('checkIn=2026-10-01') && l.url.includes('checkOut=2026-10-04'))
  );
  check('B4 博物馆类景点自动附带实名预约提示',
    manifest.tickets.length === 2 && Boolean(manifest.tickets[1].reservationHint),
    manifest.tickets[1].reservationHint
  );
  check('B5 汇总已备齐项数与实付总金额（连住不重复计费）',
    manifest.summary.bookedCount === 2 && manifest.summary.confirmedManualTotal === 900 + 1380,
    `booked=${manifest.summary.bookedCount} manualTotal=${manifest.summary.confirmedManualTotal}`
  );
}

console.log('\n=== 2. 当地天气联动建议与攻略解析测试 (guide.js) ===');
{
  const wTips = deriveWeatherTips(
    { code: 95, max: 30, min: 15, precipProb: 85, windSpeed: 40 },
    [{ name: '刘公岛景区', type: 'attraction' }, { name: '威海博物馆', type: 'attraction' }]
  );
  check('G1 雷暴+大风+大温差生成3条对应实证建议，且点名户外景点而非博物馆',
    wTips.length === 3 &&
      wTips[0].tag === '雷暴预警' &&
      wTips[0].text.includes('刘公岛景区') &&
      !wTips[0].text.includes('威海博物馆'),
    wTips.map((t) => t.tag).join(',')
  );

  const sTips = deriveSpotExperienceTips({
    name: '中国国家博物馆',
    lastEntryTime: '16:00',
    closeTime: '17:00',
    holidayStatus: 'holiday_excluded_close',
    holidayName: '国庆节',
    experienceNote: '地下一层餐厅炸酱面不错',
  });
  check('G2 站点经验同时涵盖停止入场、节假日核实、博物馆预约与用户自记经验',
    sTips.length === 4 && sTips.some((t) => t.tag === '我的笔记'),
    sTips.map((t) => t.tag).join(',')
  );

  const parsed = await parseTravelNotes(
    '国庆从北京开特斯拉带娃去威海6天5晚，中途路过潍坊吃肉火烧，必去【刘公岛】和「那香海」！注意威海博物馆一定要提前3天预约，海边风大注意防晒。'
  );
  check('G3 攻略解析准确识别多城、过路城(潍坊)、天数、纯电自驾、轻松节奏、纯净必去点与避坑经验',
    parsed.isMultiCity === true &&
      parsed.cities.includes('北京') &&
      parsed.cities.includes('潍坊') &&
      parsed.cities.includes('威海') &&
      parsed.waypointCities.includes('潍坊') &&
      parsed.days === 6 &&
      parsed.ev === true &&
      parsed.tripMode === 'pureDrive' &&
      parsed.pace === 'relaxed' &&
      parsed.mustVisit.length === 2 &&
      parsed.mustVisit.includes('刘公岛') &&
      parsed.mustVisit.includes('那香海') &&
      parsed.experienceNotes.length >= 1,
    JSON.stringify(parsed)
  );
}

console.log('\n=== 3. 小队6位邀请码协同同步与「地点×人物」共享相册测试 (group.js + sync.js) ===');
{
  const db = openDb(':memory:');
  const { app, call } = createHarness();
  registerAuthRoutes(app, db);
  registerSyncRoutes(app, db);
  registerBookingRoutes(app);
  registerGuideRoutes(app);
  registerGroupRoutes(app, db);

  // 用户 A（创建者）与 用户 B（同行队友）注册
  const regA = await call('POST', '/api/auth/register', { body: { username: 'alice', password: 'password123' } });
  const regB = await call('POST', '/api/auth/register', { body: { username: 'bob', password: 'password123' } });
  check('C1 双用户注册成功', regA.status === 200 && regB.status === 200);
  const tokenA = regA.data.token;
  const tokenB = regB.data.token;

  // A 推送行程到云端
  const tripId = 'trip-collab-001';
  const baseTrip = {
    id: tripId,
    name: '川西小队5日游',
    startDate: '2026-10-01',
    endDate: '2026-10-05',
    members: [{ id: 'mem-alice', name: 'Alice', role: 'admin', photoIds: [] }],
    days: [{ dayNumber: 1, date: '2026-10-01', locations: [{ id: 'loc-kd', name: '康定情歌广场', type: 'attraction' }] }],
  };
  const pushA = await call('POST', '/api/sync/push', {
    token: tokenA,
    body: { trips: [{ tripId, data: baseTrip, updatedAt: 1000 }], deleted: [] },
  });
  check('C2 创建者推送行程成功', pushA.status === 200 && pushA.data.applied === 1);

  // A 生成 6 位邀请码
  const invRes = await call('POST', `/api/trips/${tripId}/invite`, { token: tokenA });
  check('C3 成功生成6位小队邀请码', invRes.status === 200 && /^[A-Z0-9]{6}$/.test(invRes.data.code), invRes.data?.code);

  // B 凭邀请码加入行程
  const joinRes = await call('POST', '/api/trips/join', {
    token: tokenB,
    body: { code: invRes.data.code, memberName: '摄影师老王' },
  });
  check('C4 队友凭邀请码入队成功，自动写入行程 members',
    joinRes.status === 200 &&
      joinRes.data.trip.members.length === 2 &&
      joinRes.data.member.name === '摄影师老王'
  );
  const bobMemberId = joinRes.data.member.id;

  // B 拉取云同步，能拿到该共享行程
  const pullB = await call('GET', '/api/sync/pull?since=0', { token: tokenB });
  check('C5 队友通过 /api/sync/pull 可拉取共享行程且标记 shared=true',
    pullB.status === 200 && pullB.data.trips.length === 1 && pullB.data.trips[0].shared === true
  );

  // B 编辑共享行程并推送，A 拉取能看到更新
  const editedByB = { ...joinRes.data.trip, name: '川西小队5日游（老王已补充机位）' };
  const pushB = await call('POST', '/api/sync/push', {
    token: tokenB,
    body: { trips: [{ tripId, data: editedByB, updatedAt: Date.now() + 5000 }], deleted: [] },
  });
  const pullA = await call('GET', '/api/sync/pull?since=0', { token: tokenA });
  check('C6 队友编辑共享行程后，创建者拉取立即可见',
    pushB.status === 200 && pullA.data.trips[0].data.name.includes('老王已补充机位')
  );

  // A 与 B 分别上传带地点与出镜人物的照片
  const pushPhotoA = await call('POST', `/api/trips/${tripId}/photos`, {
    token: tokenA,
    body: {
      photos: [
        {
          photoId: 'mem-alice:asset-1',
          uploaderMemberId: 'mem-alice',
          uploaderName: 'Alice',
          takenAt: '2026-10-01T10:15:00.000Z',
          dayNumber: 1,
          locationId: 'loc-kd',
          locationName: '康定情歌广场',
          matchSource: 'gps',
          peopleMemberIds: ['mem-alice', bobMemberId],
          caption: '广场合影',
          thumbBase64: 'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mP4z8DwHwAFAAH/VscvDQAAAABJRU5ErkJggg==',
          updatedAt: 2000,
        },
      ],
    },
  });
  const pushPhotoB = await call('POST', `/api/trips/${tripId}/photos`, {
    token: tokenB,
    body: {
      photos: [
        {
          photoId: `${bobMemberId}:asset-9`,
          uploaderMemberId: bobMemberId,
          uploaderName: '摄影师老王',
          takenAt: '2026-10-01T11:00:00.000Z',
          dayNumber: 1,
          locationId: null,
          matchSource: 'dayOnly',
          peopleMemberIds: ['mem-alice'],
          updatedAt: 2100,
        },
      ],
    },
  });
  check('C7 创建者与队友各自推送照片成功', pushPhotoA.status === 200 && pushPhotoB.status === 200);

  // 超大缩略图拦截防爆测试
  const oversize = await call('POST', `/api/trips/${tripId}/photos`, {
    token: tokenB,
    body: {
      photos: [{ photoId: 'oversize:1', takenAt: '2026-10-01T12:00:00Z', thumbBase64: 'A'.repeat(95_000) }],
    },
  });
  check('C8 超过64KB的缩略图被服务端 400 拒绝（防存储炸弹）', oversize.status === 400);

  // PATCH 重新归类地点与人物标签
  const patchRes = await call('PATCH', `/api/trips/${tripId}/photos/${encodeURIComponent(`${bobMemberId}:asset-9`)}`, {
    token: tokenA,
    body: {
      locationId: 'loc-kd',
      locationName: '康定情歌广场',
      matchSource: 'manual',
      peopleMemberIds: ['mem-alice', bobMemberId],
      caption: '补标地点与人物',
    },
  });
  check('C9 组内成员可协同修改照片归属地点与出镜人物标签',
    patchRes.status === 200 &&
      patchRes.data.photo.locationId === 'loc-kd' &&
      patchRes.data.photo.peopleMemberIds.length === 2
  );

  // 拉取合并相册核验
  const albumRes = await call('GET', `/api/trips/${tripId}/photos?since=0`, { token: tokenB });
  check('C10 队友拉取共享相册拿到全组 2 张按地点与人物归好类的照片',
    albumRes.status === 200 &&
      albumRes.data.photos.length === 2 &&
      albumRes.data.photos.every((p) => p.locationId === 'loc-kd')
  );

  // 删除单张照片软墓碑
  const delRes = await call('DELETE', `/api/trips/${tripId}/photos/${encodeURIComponent(`${bobMemberId}:asset-9`)}`, {
    token: tokenB,
  });
  const afterDel = await call('GET', `/api/trips/${tripId}/photos?since=0`, { token: tokenA });
  const tomb = afterDel.data.photos.find((p) => p.photoId === `${bobMemberId}:asset-9`);
  check('C11 删除照片后置 deleted=true 且清空缩略图释放空间',
    delRes.status === 200 && tomb?.deleted === true && tomb?.thumbBase64 === null
  );
}

console.log(`\nSUMMARY: ${passed} passed, ${failed} failed`);
process.exit(failed ? 1 : 0);
