// 五段式点线行程规划流水线 · 零网络纯逻辑单测
// 覆盖：
//   Stage 1: 大模型专注输出四类停留点（吃/住/玩/购），经高德落盘去幻觉，忽略闭馆点
//   Stage 2: 首尾枢纽引力锚排序、全天乐园隔离、过夜锚点酒店锁定、同城连住
//   Stage 3: 按用户选择注入第五类点（机场/车站/取车点/返程枢纽，标 isAutoAdded=true）
//   Stage 4: 游玩宽松度（relaxed vs packed）伸缩停留与柔性裁剪非必去点进 suggestions
//   Stage 5: 相邻两点逐对实时调用算路（含跨天衔接），回填 routeSummary / 起止时刻 / 票价
//
// 运行：node test/pipeline_five_stages.mjs
import {
  stage1RecallFourCategories,
  stage2OrderStayPoints,
  stage3InjectTransportHubs,
  stage4ElasticPaceChain,
  stage5HydrateEdgesWithAmap,
  runFiveStagePipeline,
} from '../src/pipeline.js';
import { buildBookingManifest } from '../src/booking.js';

let failed = 0;
function check(name, cond, extra = '') {
  console.log(`${cond ? 'PASS' : 'FAIL'} ${name}${extra ? ' | ' + extra : ''}`);
  if (!cond) failed++;
}

const POI_DB = {
  上海迪士尼度假区: { id: 'p_disney', name: '上海迪士尼度假区', lat: 31.1413, lng: 121.6670, city: '上海', typecode: '110200', rating: 4.9, address: '川沙新镇', cost: null },
  迪士尼小镇: { id: 'p_town', name: '迪士尼小镇', lat: 31.1440, lng: 121.6615, city: '上海', typecode: '060101', rating: 4.7, address: '迪士尼西门', cost: null },
  外滩: { id: 'p_bund', name: '外滩', lat: 31.2400, lng: 121.4900, city: '上海', typecode: '110200', rating: 4.8, address: '中山东一路', cost: null },
  南京路步行街: { id: 'p_nanjing', name: '南京路步行街', lat: 31.2360, lng: 121.4760, city: '上海', typecode: '060100', rating: 4.7, address: '南京东路', cost: null },
  豫园: { id: 'p_yuyuan', name: '豫园', lat: 31.2270, lng: 121.4920, city: '上海', typecode: '110100', rating: 4.6, address: '福佑路', cost: null },
  上海博物馆: { id: 'p_mus', name: '上海博物馆', lat: 31.2280, lng: 121.4750, city: '上海', typecode: '140100', rating: 4.8, address: '人民大道', cost: null },
  上海科技馆: { id: 'p_sci', name: '上海科技馆', lat: 31.2190, lng: 121.5420, city: '上海', typecode: '140100', rating: 4.7, address: '世纪大道', cost: null },
  老正兴: { id: 'r_lzx', name: '老正兴菜馆', lat: 31.2350, lng: 121.4780, city: '上海', typecode: '050100', rating: 4.6, address: '福州路', cost: '120.00' },
  蓝蛙: { id: 'r_bf', name: 'bluefrog蓝蛙(迪士尼小镇店)', lat: 31.1445, lng: 121.6610, city: '上海', typecode: '050100', rating: 4.5, address: '迪士尼小镇', cost: '150.00' },
  上海迪士尼乐园酒店: { id: 'h_disney', name: '上海迪士尼乐园酒店', lat: 31.1390, lng: 121.6590, city: '上海', typecode: '100100', rating: 4.8, address: '申迪西路1009号', cost: null },
  上海外滩酒店: { id: 'h_bund', name: '上海和平饭店', lat: 31.2395, lng: 121.4890, city: '上海', typecode: '100100', rating: 4.9, address: '南京东路20号', cost: null },
  上海浦东国际机场: { id: 'hub_pvg', name: '上海浦东国际机场', lat: 31.1424, lng: 121.8086, city: '上海', typecode: '150100', rating: 0, address: '浦东机场' },
  北京首都国际机场: { id: 'hub_pek', name: '北京首都国际机场', lat: 40.0799, lng: 116.6031, city: '北京', typecode: '150100', rating: 0, address: '顺义区' },
  浦东机场租车中心: { id: 'hub_rent', name: '浦东机场租车中心', lat: 31.1450, lng: 121.8050, city: '上海', typecode: 'rental', rating: 0, address: 'T2停车楼' },
};

const edgeCalls = [];
function makeDeps({ llmPayload = null } = {}) {
  return {
    INTERESTS: {
      nature: { label: '自然风光' },
      culture: { label: '历史人文' },
      fun: { label: '主题乐园' },
      shopping: { label: '购物商圈' },
      museum: { label: '博物馆' },
    },
    PER_DAY_CAP: { relaxed: 2, normal: 3, packed: 4 },
    VEHICLE_CONF: {
      flight: { hubKw: '机场', fallbackCode: '150100', hubKind: 'airport', speedKmh: 800, emoji: '✈️', label: '飞机', prep: 150 },
      highSpeedTrain: { hubKw: '火车站', fallbackCode: '150200', hubKind: 'station', speedKmh: 300, emoji: '🚄', label: '高铁', prep: 60 },
    },
    addDays: (iso, n) => {
      const [y, m, d] = iso.split('-').map(Number);
      return new Date(Date.UTC(y, m - 1, d + n)).toISOString().slice(0, 10);
    },
    toMin: (hhmm) => {
      if (!hhmm) return null;
      const [h, m] = hhmm.split(':').map(Number);
      return h * 60 + m;
    },
    fmt: (min) => {
      const m = ((min % 1440) + 1440) % 1440;
      return `${String(Math.floor(m / 60)).padStart(2, '0')}:${String(Math.round(m % 60)).padStart(2, '0')}`;
    },
    haversineKm: (a, b) => {
      const R = 6371;
      const dLat = ((b.lat - a.lat) * Math.PI) / 180;
      const dLng = ((b.lng - a.lng) * Math.PI) / 180;
      const s = Math.sin(dLat / 2) ** 2 + Math.cos((a.lat * Math.PI) / 180) * Math.cos((b.lat * Math.PI) / 180) * Math.sin(dLng / 2) ** 2;
      return 2 * R * Math.asin(Math.sqrt(s));
    },
    classifyType: (tc = '') => {
      if (tc.startsWith('05')) return 'restaurant';
      if (tc.startsWith('10')) return 'hotel';
      if (tc.startsWith('06')) return 'shopping';
      if (tc.startsWith('15')) return 'transport';
      return 'attraction';
    },
    isFullDayAnchor: (p) => {
      const name = p?.name || '';
      if (/小镇|酒店|地铁/.test(name)) return false;
      return /迪士尼|环球影城/.test(name);
    },
    baseStay: (p) => (/小镇/.test(p?.name || '') ? 75 : (/迪士尼/.test(p?.name || '') ? 360 : 90)),
    extractHints: (desc = '') => ({
      interests: /\d+小|亲子/.test(desc) ? ['fun'] : [],
      pace: null,
      notes: [],
      overnightAnchors: /迪士尼.*过夜/.test(desc) ? ['迪士尼'] : [],
      implicitMust: /迪士尼/.test(desc) ? ['迪士尼'] : [],
    }),
    queryPois: async (_city, q) => {
      const kw = q.keywords || '';
      const hit = Object.values(POI_DB).find((p) => p.name.includes(kw) || kw.includes(p.name));
      return hit ? [hit] : [];
    },
    normalizePoi: (p) => (p ? { ...p } : null),
    gatherCandidates: async () => [POI_DB.外滩, POI_DB.南京路步行街, POI_DB.豫园, POI_DB.上海博物馆, POI_DB.上海迪士尼度假区, POI_DB.迪士尼小镇],
    parseOpenTime: (poi, dateISO) => {
      // 模拟：上海科技馆周一（2026-05-04）闭馆
      if (poi.name === '上海科技馆' && dateISO === '2026-05-04') {
        return { open: null, close: null, lastEntry: null, closedOnThisDate: true, openHoursRaw: '周一闭馆', segments: [], reason: 'closed' };
      }
      return { open: '09:00', close: '21:00', lastEntry: '20:00', closedOnThisDate: false, openHoursRaw: '09:00-21:00', segments: [{ open: '09:00', close: '21:00', lastEntry: '20:00' }], reason: 'ok' };
    },
    emptyOpenHours: (r) => ({ open: null, close: null, lastEntry: null, closedOnThisDate: null, openHoursRaw: null, segments: [], reason: r }),
    clusterByDay: (pool, days) => {
      const out = Array.from({ length: days }, () => []);
      pool.forEach((p, idx) => out[idx % days].push(p));
      return out;
    },
    findNearbyRestaurant: async () => POI_DB.老正兴,
    findHotels: async (anchors) => {
      const nearDisney = anchors.some((a) => /迪士尼/.test(a.poi?.name || ''));
      const poi = nearDisney ? POI_DB.上海迪士尼乐园酒店 : POI_DB.上海外滩酒店;
      return [{ poi, score: 0.95, reason: '位置优·口碑高' }];
    },
    findRentalHub: async () => POI_DB.浦东机场租车中心,
    findRestStop: async () => null,
    buildIntercityPrefix: async () => ({
      depPoi: POI_DB.北京首都国际机场,
      arrPoi: POI_DB.上海浦东国际机场,
      depMin: 510,
      arrMin: 640,
      dur: 130,
      distKm: 1068,
      originGeo: { lat: 39.9042, lng: 116.4074 },
      destGeo: { lat: 31.2304, lng: 121.4737 },
      arrHub: { transport: { flightNumber: null, departureTime: '08:30', arrivalTime: '10:40', price: null } },
    }),
    segmentMinutes: async (from, to, _city, mode) => {
      edgeCalls.push({ from: from.name || 'home', to: to.name, mode });
      const R = 6371;
      const dLat = ((to.lat - from.lat) * Math.PI) / 180;
      const dLng = ((to.lng - from.lng) * Math.PI) / 180;
      const s = Math.sin(dLat / 2) ** 2 + Math.cos((from.lat * Math.PI) / 180) * Math.cos((to.lat * Math.PI) / 180) * Math.sin(dLng / 2) ** 2;
      const distKm = 2 * R * Math.asin(Math.sqrt(s));
      if (mode === 'drive') {
        return { minutes: 28, mode: 'drive', subMode: 'selfDrive', km: Math.max(1, distKm), routeSummary: '途经 S32申嘉湖高速 · 过路费¥9', walkingMeters: null, transitCost: null, taxiCost: 85, tolls: 9 };
      }
      if (distKm < 1.2) {
        const m = Math.max(150, Math.round(distKm * 1000));
        return { minutes: 8, mode: 'walk', subMode: 'walk', km: m / 1000, routeSummary: `步行 ${m}米`, walkingMeters: m, transitCost: null, taxiCost: null, tolls: null };
      }
      return { minutes: 42, mode: 'transit', subMode: 'subway', km: distKm, routeSummary: '地铁11号线(迪士尼方向 · 6站) · 票价¥5', walkingMeters: 420, transitCost: 5, taxiCost: 85, tolls: null };
    },
    toLocation: (poi, arrival, stay, travel, extra = {}) => ({
      name: poi.name,
      address: poi.address || '',
      latitude: poi.lat,
      longitude: poi.lng,
      city: poi.city || '',
      type: extra.isMeal ? 'restaurant' : (poi.typecode === 'home' ? 'home' : (poi.typecode === 'rental' ? 'transport' : (poi.typecode?.startsWith('15') ? 'transport' : (poi.typecode?.startsWith('10') ? 'hotel' : (poi.typecode?.startsWith('06') ? 'shopping' : 'attraction'))))),
      hubKind: poi.typecode === 'rental' ? 'rental' : (poi.typecode?.startsWith('1501') ? 'airport' : null),
      stayMinutes: stay,
      transportMinutes: travel ? travel.minutes : null,
      transportMode: travel ? (travel.subMode || travel.mode) : null,
      transport: travel
        ? {
            type: travel.subMode || travel.mode,
            scope: 'intraCity',
            durationMinutes: travel.minutes,
            distance: Math.round((travel.km || 0) * 1000),
            departureTime: travel.departureTime ?? null,
            arrivalTime: travel.arrivalTime ?? null,
            routeSummary: travel.routeSummary ?? null,
            walkingMeters: travel.walkingMeters ?? null,
            transitCost: travel.transitCost ?? null,
            taxiCost: travel.taxiCost ?? null,
          }
        : null,
      arrivalTime: `${String(Math.floor(((arrival % 1440) + 1440) % 1440 / 60)).padStart(2, '0')}:${String(Math.round(((arrival % 1440) + 1440) % 1440 % 60)).padStart(2, '0')}`,
      leaveTime: `${String(Math.floor((((arrival + stay) % 1440) + 1440) % 1440 / 60)).padStart(2, '0')}:${String(Math.round((((arrival + stay) % 1440) + 1440) % 1440 % 60)).padStart(2, '0')}`,
      cost: poi.cost ?? null,
      mealFor: extra.isMeal || null,
      boundaryRole: extra.boundaryRole ?? poi._boundaryRole ?? null,
      _must: Boolean(extra.must || poi._must),
    }),
    isLlmEnabled: () => Boolean(llmPayload),
    llmChat: async () => (llmPayload ? JSON.stringify(llmPayload) : null),
  };
}

// ---------- 测试 1：LLM 产出四类停留点（吃/住/玩/购），全流程五段跑通 ----------
const llmMock = {
  days: [
    {
      day: 1,
      theme: '童话狂欢日',
      attractions: [{ name: '上海迪士尼度假区', isFullDay: true }],
      shopping: [{ name: '迪士尼小镇' }],
      restaurants: [{ meal: 'dinner', name: '蓝蛙' }],
      hotelArea: { keyword: '上海迪士尼度假区', reason: '就近观看烟花过夜' },
    },
    {
      day: 2,
      theme: '外滩人文漫步',
      attractions: [{ name: '外滩' }, { name: '豫园' }, { name: '上海博物馆' }],
      shopping: [{ name: '南京路步行街' }],
      restaurants: [{ meal: 'lunch', name: '老正兴' }, { meal: 'dinner', name: '老正兴' }],
      hotelArea: { keyword: '外滩', reason: '市中心方便返程' },
    },
    {
      day: 3,
      theme: '轻松返程',
      attractions: [{ name: '上海科技馆' }],
      shopping: [],
      restaurants: [{ meal: 'lunch', name: '老正兴' }],
      hotelArea: null,
    },
  ],
};

edgeCalls.length = 0;
const res = await runFiveStagePipeline(
  {
    city: '上海',
    fromCity: '北京',
    days: 3,
    startDate: '2026-05-02', // 2026-05-04 是周一（上海博物馆闭馆）
    pace: 'relaxed',
    tripMode: 'pureTransit',
    intercityVehicle: 'flight',
    roundTrip: true,
    interests: ['fun', 'culture', 'shopping'],
    description: '飞机到上海，迪士尼游玩并过夜，其他时间看着安排，2大2小',
    adults: 2,
    children: 2,
    rooms: 1,
    budget: 'comfort',
  },
  makeDeps({ llmPayload: llmMock })
);

check('P1 source=llm+rule 且包含 5 阶段标识', res.stats.source === 'llm+rule' && res.stats.pipeline.length === 5, res.stats.pipeline.join('>'));
check('P2 Day1 包含家起点→去程成对机场枢纽且标 isAutoAdded', (() => {
  const d1 = res.trip.days[0].locations;
  return d1[0].type === 'home' && d1[0].boundaryRole === 'dayStart' && d1[0].stayMinutes === 0 && d1[0].transport === null
    && d1[1].hubKind === 'airport' && d1[1].isAutoAdded === true && d1[1].transport?.scope === 'intraCity'
    && d1[2].transport?.scope === 'intercity';
})());
check('P3 Day1 迪士尼游玩并锁定迪士尼乐园酒店过夜', res.trip.days[0].locations.some((l) => l.name === '上海迪士尼度假区') && res.trip.days[0].locations.some((l) => l.name === '上海迪士尼乐园酒店' && l.boundaryRole === 'nightStay'));
check('P4 Day1 包含购物点「迪士尼小镇」与餐饮「蓝蛙」四类齐备', res.trip.days[0].locations.some((l) => l.type === 'shopping') && res.trip.days[0].locations.some((l) => l.type === 'restaurant'));
check('P5 Day3 尾部对称注入返程机场枢纽、跨城航班与家终点闭环', (() => {
  const d3 = res.trip.days[2].locations;
  const retArr = d3[d3.length - 2];
  const homeEnd = d3[d3.length - 1];
  return retArr.hubKind === 'airport' && retArr.name === '北京首都国际机场' && retArr.transport?.scope === 'intercity'
    && homeEnd.type === 'home' && homeEnd.boundaryRole === 'tripEnd' && homeEnd.stayMinutes === 0 && homeEnd.transport?.scope === 'intraCity';
})());
check('P11 Day2 首站为昨晚酒店 dayStart 镜像（无悬空线），末站为当晚酒店', (() => {
  const d2 = res.trip.days[1].locations;
  return d2[0].type === 'hotel' && d2[0].boundaryRole === 'dayStart' && d2[0].stayMinutes === 0 && d2[0].transport === null
    && d2[1].transport?.scope === 'intraCity'
    && d2[d2.length - 1].type === 'hotel' && d2[d2.length - 1].boundaryRole === 'nightStay';
})());
check('P12 Day3 首站为第2晚酒店 dayStart 镜像（无悬空线）', (() => {
  const d3 = res.trip.days[2].locations;
  return d3[0].type === 'hotel' && d3[0].boundaryRole === 'dayStart' && d3[0].stayMinutes === 0 && d3[0].transport === null
    && d3[1].transport?.scope === 'intraCity';
})());
check('P13 每一天首站 transport===null 且后续每一站均有真实交通线（零悬空）',
  res.trip.days.every((d) => d.locations[0].transport === null && d.locations.slice(1).every((l) => Boolean(l.transport))));
const bookingManifest = buildBookingManifest(res.trip);
check('P14 buildBookingManifest 严守防双计：3天2晚仅生成 2 笔酒店订单', bookingManifest.hotels.length === 2, `hotels=${bookingManifest.hotels.map((h) => h.name).join(',')}`);
check('P15 每一天点与线严格满足零缝隙公理（line.dep===prev.leave, line.arr===cur.arr, Δ===duration）', (() => {
  const toM = (hhmm) => {
    const [h, m] = String(hhmm).split(':').map(Number);
    return h * 60 + m;
  };
  for (const d of res.trip.days) {
    const locs = d.locations;
    for (let i = 1; i < locs.length; i++) {
      const prev = locs[i - 1];
      const cur = locs[i];
      const t = cur.transport;
      if (!t) return false;
      if (t.departureTime !== prev.leaveTime) {
        console.log('GAP_DEP_MISMATCH', d.dayNumber, prev.name, prev.leaveTime, 'vs', t.departureTime);
        return false;
      }
      if (t.arrivalTime !== cur.arrivalTime) {
        console.log('GAP_ARR_MISMATCH', d.dayNumber, cur.name, t.arrivalTime, 'vs', cur.arrivalTime);
        return false;
      }
      const diff = ((toM(t.arrivalTime) - toM(t.departureTime)) + 1440) % 1440;
      const durMod = ((t.durationMinutes % 1440) + 1440) % 1440;
      if (diff !== durMod) {
        console.log('DUR_MISMATCH', d.dayNumber, cur.name, diff, 'vs', t.durationMinutes);
        return false;
      }
    }
  }
  return true;
})());
check('P6 Stage 5 相邻两点均调用实时路径并填充 routeSummary / 票价', (() => {
  const intraEdges = res.trip.days.flatMap((d) => d.locations).filter((l) => l.transport?.scope === 'intraCity');
  const hasSubway = intraEdges.some((l) => l.transport.type === 'subway' && l.transport.transitCost === 5);
  const hasWalk = intraEdges.some((l) => l.transport.type === 'walk' && l.transport.walkingMeters > 0);
  return intraEdges.length >= 6 && hasSubway && hasWalk && intraEdges.every((l) => l.transport.routeSummary && l.transport.departureTime && l.transport.arrivalTime);
})(), `edgeCalls=${edgeCalls.length}`);
check('P7 闭馆点（2026-05-04 周一上海科技馆）被自动剔除并给出提醒', res.warnings.some((w) => w.includes('上海科技馆') && w.includes('闭馆')) && !res.trip.days[2].locations.some((l) => l.name === '上海科技馆'));
check('P8 宽松模式（relaxed）将超载非必去点柔性退入 suggestions', res.stats.suggestions.length >= 1, `suggestions=${res.stats.suggestions.map((s) => s.name).join(',')}`);

// ---------- 测试 2：落地租车模式自动注入 rental 取车点 ----------
const rentalRes = await runFiveStagePipeline(
  {
    city: '上海',
    fromCity: '北京',
    days: 2,
    startDate: '2026-05-02',
    pace: 'normal',
    tripMode: 'transitPlusRental',
    intercityVehicle: 'flight',
    roundTrip: true,
    interests: ['culture'],
  },
  makeDeps({ llmPayload: null })
);
check('P9 transitPlusRental 在到达枢纽后自动注入 rental 取车点', rentalRes.trip.days[0].locations.some((l) => l.hubKind === 'rental' && l.isAutoAdded === true));
check('P10 自驾模式同城边返回 selfDrive 与高速摘要', rentalRes.trip.days[0].locations.some((l) => l.transport?.type === 'selfDrive' && /S32/.test(l.transport?.routeSummary || '')));

// ---------- 测试 3：同日午/晚餐同品牌分店自动去重 ----------
const dupBrandDeps = makeDeps({
  llmPayload: {
    days: [{
      day: 1,
      theme: '迪士尼小镇测试',
      attractions: [{ name: '迪士尼小镇', isFullDay: false }],
      shopping: [],
      restaurants: [
        { meal: 'lunch', name: '阿嬷手作(迪士尼小镇店)' },
        { meal: 'dinner', name: '阿嬷手作(迪士尼小镇店)' },
      ],
    }],
  },
});
const origQueryPois = dupBrandDeps.queryPois;
dupBrandDeps.queryPois = async (c, q, p) => {
  if (q.keywords?.includes('阿嬷手作')) {
    return [{ id: 'r_ama', name: '阿嬷手作(迪士尼小镇店)', lat: 31.1442, lng: 121.6612, city: '上海', typecode: '050100', rating: 4.8, address: '迪士尼小镇', cost: '27' }];
  }
  return origQueryPois(c, q, p);
};
const dupRes = await runFiveStagePipeline(
  {
    city: '上海',
    days: 1,
    startDate: '2026-05-02',
    pace: 'normal',
    tripMode: 'pureTransit',
    interests: ['fun'],
  },
  dupBrandDeps
);
const amaCount = dupRes.trip.days[0].locations.filter((l) => l.name.includes('阿嬷手作')).length;
check('P16 同日重复餐饮品牌（如两家阿嬷手作）自动去重', amaCount === 1, `amaCount=${amaCount}`);

if (failed > 0) {
  console.error(`\n${failed} CHECK(S) FAILED`);
  process.exit(1);
}
console.log('\nALL FIVE-STAGE PIPELINE TESTS PASSED');
