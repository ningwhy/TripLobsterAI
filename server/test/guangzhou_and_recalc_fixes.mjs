// 回归测试：广州5日游编排 + 度假酒店 + 去停业/去酒店混入 + 单边算路 + recalcTrip 三大修复
import { runFiveStagePipeline } from '../src/pipeline.js';
import { recalcTrip, computeEdgeRoute } from '../src/multiCity.js';
import { findHotels, haversineKm, VEHICLE_CONF, INTERESTS, PER_DAY_CAP, fmt, toMin, addDays, extractHints } from '../src/planner.js';
import { classifyPoiArchetype } from '../src/springStay.js';

const baseStay = (poi) => classifyPoiArchetype(poi).normal;
const classifyType = (tc = '') => tc.startsWith('05') ? 'restaurant' : (tc.startsWith('10') ? 'hotel' : (tc.startsWith('06') ? 'shopping' : (tc.startsWith('1501') ? 'transport' : 'attraction')));
const isFullDayAnchor = (poi) => {
  const name = String(poi?.name || '');
  if (/小镇|商业街|步行街|广场|酒店|民宿|地铁|停车场|售票|入口|出口/.test(name)) return false;
  return /迪士尼|环球影城|环球度假区|长隆|海洋王国|方特/.test(name);
};
const emptyOpenHours = () => ({ open: null, close: null, lastEntry: null, closedOnThisDate: null, openHoursRaw: null, segments: [] });

let passed = 0;
let failed = 0;
function check(name, cond, detail = '') {
  if (cond) {
    passed++;
    console.log(`PASS: ${name}${detail ? ` (${detail})` : ''}`);
  } else {
    failed++;
    console.error(`FAIL: ${name}${detail ? ` (${detail})` : ''}`);
  }
}

const GZ_POIS = {
  北京首都国际机场: { id: 'hub_pek', name: '北京首都国际机场', lat: 40.0799, lng: 116.6031, city: '北京', typecode: '150100', rating: 4.5, address: '顺义区' },
  广州白云国际机场: { id: 'hub_can', name: '广州白云国际机场', lat: 23.3924, lng: 113.2988, city: '广州', typecode: '150100', rating: 4.5, address: '花都区' },
  长隆野生动物世界: { id: 'p_chimelong', name: '广州长隆野生动物世界', lat: 23.0056, lng: 113.3292, city: '广州', typecode: '110200', rating: 4.9, address: '番禺区', _openHours: { open: '09:30', close: '18:00', closedOnThisDate: false, segments: [{ open: '09:30', close: '18:00' }] } },
  长隆欢乐世界: { id: 'p_chimelong_fun', name: '广州长隆欢乐世界', lat: 23.0012, lng: 113.3281, city: '广州', typecode: '110200', rating: 4.8, address: '番禺区', _openHours: { open: '09:30', close: '18:00', closedOnThisDate: false, segments: [{ open: '09:30', close: '18:00' }] } },
  广州塔: { id: 'p_canton', name: '广州塔', lat: 23.1065, lng: 113.3245, city: '广州', typecode: '110200', rating: 4.8, address: '海珠区', _openHours: { open: '09:30', close: '22:30', closedOnThisDate: false, segments: [{ open: '09:30', close: '22:30' }] } },
  广州塔南广场: { id: 'p_canton_plaza', name: '广州塔景区南广场', lat: 23.1055, lng: 113.3245, city: '广州', typecode: '110200', rating: 4.9, address: '海珠区' },
  陈家祠: { id: 'p_chen', name: '陈家祠', lat: 23.1259, lng: 113.2456, city: '广州', typecode: '110100', rating: 4.8, address: '荔湾区', _openHours: { open: '09:00', close: '17:30', closedOnThisDate: false, segments: [{ open: '09:00', close: '17:30' }] } },
  永庆坊: { id: 'p_yongqing', name: '永庆坊', lat: 23.1162, lng: 113.2371, city: '广州', typecode: '060101', rating: 4.7, address: '荔湾区', _openHours: { open: '00:00', close: '23:59', closedOnThisDate: false, segments: [{ open: '00:00', close: '23:59' }] } },
  北京路步行街: { id: 'p_bjroad', name: '北京路步行街', lat: 23.1268, lng: 113.2689, city: '广州', typecode: '060101', rating: 4.7, address: '越秀区', _openHours: { open: '00:00', close: '23:59', closedOnThisDate: false, segments: [{ open: '00:00', close: '23:59' }] } },
  上下九酒店混入: { id: 'h_bad_shop', name: '君亭尚品酒店(上下九店)', lat: 23.1150, lng: 113.2470, city: '广州', typecode: '100100', rating: 4.9, address: '荔湾区' },
  上下九步行街: { id: 'p_sxj', name: '上下九步行街', lat: 23.1145, lng: 113.2476, city: '广州', typecode: '060101', rating: 4.6, address: '荔湾区' },
  陶陶居: { id: 'r_taotao', name: '陶陶居(第十甫路总店)', lat: 23.1152, lng: 113.2468, city: '广州', typecode: '050100', rating: 4.8, address: '荔湾区', cost: '105' },
  四海一家停业: { id: 'r_closed', name: '四海一家粤菜轩(暂停营业)', lat: 23.012, lng: 113.340, city: '广州', typecode: '050100', rating: 4.9, address: '番禺区', cost: '180' },
  广州酒家: { id: 'r_gzjj', name: '广州酒家(文昌南路店)', lat: 23.1160, lng: 113.2460, city: '广州', typecode: '050100', rating: 4.7, address: '荔湾区', cost: '120' },
  点都德: { id: 'r_ddd', name: '点都德(聚福楼)', lat: 23.1190, lng: 113.2590, city: '广州', typecode: '050100', rating: 4.7, address: '越秀区', cost: '95' },
  珠江夜游: { id: 'p_pearl', name: '珠江夜游(天字码头)', lat: 23.1139, lng: 113.2681, city: '广州', typecode: '110200', rating: 4.8, address: '越秀区', _openHours: { open: '18:00', close: '22:30', closedOnThisDate: false, segments: [{ open: '18:00', close: '22:30' }] } },
  沙面岛: { id: 'p_shamian', name: '沙面岛', lat: 23.1088, lng: 113.2435, city: '广州', typecode: '110200', rating: 4.8, address: '荔湾区' },
};

const CITY_HOTEL = { id: 'h_city', name: '广州珠江新城全季酒店', lat: 23.1180, lng: 113.3210, city: '广州', typecode: '100100', rating: 4.7, address: '天河区', cost: null };
const CHIMELONG_HOTEL = { id: 'h_cl', name: '广州长隆熊猫酒店', lat: 23.0038, lng: 113.3280, city: '广州', typecode: '100100', rating: 4.9, address: '番禺区长隆度假区', cost: null };

function makeGzDeps(llmPayload) {
  return {
    INTERESTS,
    PER_DAY_CAP,
    VEHICLE_CONF,
    haversineKm,
    fmt,
    toMin,
    addDays,
    extractHints,
    isFullDayAnchor,
    baseStay,
    classifyType,
    emptyOpenHours,
    parseOpenTime: (p) => p._openHours || { open: null, close: null, closedOnThisDate: null, segments: [] },
    normalizePoi: (p) => p,
    isLlmEnabled: () => true,
    llmChat: async () => JSON.stringify(llmPayload),
    gatherCandidates: async () => [GZ_POIS.广州塔, GZ_POIS.陈家祠, GZ_POIS.永庆坊, GZ_POIS.沙面岛, GZ_POIS.珠江夜游, GZ_POIS.北京路步行街],
    queryPois: async (_c, q) => {
      const kw = String(q?.keywords || '');
      if (kw.includes('上下九')) return [GZ_POIS.上下九酒店混入, GZ_POIS.上下九步行街];
      if (kw.includes('四海一家')) return [GZ_POIS.四海一家停业];
      if (kw.includes('广州塔')) return [GZ_POIS.广州塔南广场, GZ_POIS.广州塔];
      const exact = Object.values(GZ_POIS).filter((p) => p.name.includes(kw) || kw.includes(p.name));
      return exact.length ? exact : [];
    },
    clusterByDay: (list, days, cap) => {
      const out = Array.from({ length: days }, () => []);
      list.forEach((p, idx) => { const di = idx % days; if (out[di].length < cap) out[di].push(p); });
      return out;
    },
    findNearbyRestaurant: async (_lng, _lat) => GZ_POIS.点都德,
    findHotels: async (anchors, _budget, _party, opts = {}) => {
      if (opts.resortKeyword === '长隆') {
        return [{ poi: CHIMELONG_HOTEL, score: 1.35, reason: '官方度假区酒店' }];
      }
      return [{ poi: CITY_HOTEL, score: 0.92, reason: '位置优·市中心' }];
    },
    buildIntercityPrefix: async () => ({
      depPoi: GZ_POIS.北京首都国际机场,
      arrPoi: GZ_POIS.广州白云国际机场,
      depMin: 9 * 60 + 30, // 09:30
      arrMin: 12 * 60 + 45, // 12:45 (出站 13:30，距长隆 43km > 25km)
      dur: 195,
      distKm: 1900,
      conf: VEHICLE_CONF.flight,
      originGeo: { lat: 39.9, lng: 116.4 },
      returnSchedule: {
        scheduleNo: 'CA1322',
        depTime: '18:30',
        arrTime: '21:40',
        durationMinutes: 190,
        distanceKm: 1900,
        depHubInfo: { name: '广州白云国际机场', city: '广州', address: '花都区', latitude: 23.3924, longitude: 113.2988 },
        arrHubInfo: { name: '北京首都国际机场', city: '北京', address: '顺义区', latitude: 40.0799, longitude: 116.6031 },
      },
      arrHub: { transport: { flightNumber: 'CA1301', departureTime: '09:30', arrivalTime: '12:45' } },
    }),
    segmentMinutes: async (from, to, _city, mode, opts = {}) => {
      const km = Math.max(0.5, haversineKm(from, to));
      const minutes = mode === 'walk' ? Math.max(5, Math.round(km * 13)) : Math.max(12, Math.round(km * 1.8));
      const clock = opts?.departClock != null ? ((opts.departClock % 1440) + 1440) % 1440 : null;
      const isNight = clock != null && (clock < 375 || clock >= 1365);
      const subMode = mode === 'taxi' || (mode === 'transit' && isNight) ? 'taxi' : (mode === 'walk' ? 'walk' : 'subway');
      return { minutes, mode: subMode === 'taxi' ? 'drive' : subMode, subMode, km, routeSummary: `${subMode} ${km.toFixed(1)}km`, walkingMeters: subMode === 'walk' ? Math.round(km * 1000) : null, transitCost: subMode === 'subway' ? 6 : null, taxiCost: subMode === 'taxi' ? Math.round(12 + km * 2.5) : null };
    },
    toLocation: (poi, arrival, stay, travel, extra = {}) => ({
      name: poi.name,
      address: poi.address || '',
      latitude: poi.lat,
      longitude: poi.lng,
      city: poi.city || '广州',
      type: extra.isMeal ? 'restaurant' : (poi.typecode === 'home' ? 'home' : (poi.typecode?.startsWith('10') ? 'hotel' : (poi.typecode?.startsWith('1501') ? 'transport' : (poi.typecode?.startsWith('06') ? 'shopping' : 'attraction')))),
      hubKind: poi.typecode?.startsWith('1501') ? 'airport' : null,
      stayMinutes: stay,
      transportMinutes: travel ? travel.minutes : null,
      transportMode: travel ? travel.subMode : null,
      transport: travel ? {
        type: travel.subMode,
        scope: 'intraCity',
        durationMinutes: travel.minutes,
        distance: Math.round(travel.km * 1000),
        departureTime: travel.departureTime ?? null,
        arrivalTime: travel.arrivalTime ?? null,
        routeSummary: travel.routeSummary ?? null,
        walkingMeters: travel.walkingMeters ?? null,
        transitCost: travel.transitCost ?? null,
        taxiCost: travel.taxiCost ?? null,
      } : null,
      openTime: extra.openHours?.open ?? null,
      closeTime: extra.openHours?.close ?? null,
      arrivalTime: fmt(arrival),
      leaveTime: fmt(arrival + stay),
      mealFor: extra.isMeal || null,
      boundaryRole: extra.boundaryRole ?? null,
      _must: Boolean(extra.must || poi._must),
    }),
  };
}

// 1. 故意让 LLM 把长隆放在 Day 1，广州塔放 Day 2，混入停业餐厅 & 酒店假商圈 & 南广场
const gzLlm = {
  days: [
    {
      day: 1,
      theme: '故意错排的长隆',
      attractions: [{ name: '广州长隆野生动物世界', isFullDay: true }],
      shopping: [],
      restaurants: [{ meal: 'dinner', name: '四海一家粤菜轩(暂停营业)' }],
      hotelArea: { keyword: '广州长隆', reason: '园内' },
    },
    {
      day: 2,
      theme: '珠江夜景',
      attractions: [{ name: '广州塔' }, { name: '陈家祠' }],
      shopping: [{ name: '上下九步行街' }],
      restaurants: [{ meal: 'lunch', name: '陶陶居' }, { meal: 'dinner', name: '广州酒家' }],
      hotelArea: { keyword: '广州塔', reason: '市中心' },
    },
    {
      day: 3,
      theme: '老城漫游',
      attractions: [{ name: '沙面岛' }],
      shopping: [{ name: '永庆坊' }],
      restaurants: [{ meal: 'lunch', name: '点都德' }],
      hotelArea: { keyword: '北京路步行街', reason: '连住' },
    },
    {
      day: 4,
      theme: '轻松返程',
      attractions: [{ name: '北京路步行街' }],
      shopping: [],
      restaurants: [{ meal: 'lunch', name: '陶陶居' }],
      hotelArea: null,
    },
  ],
};

const gzRes = await runFiveStagePipeline(
  {
    city: '广州',
    fromCity: '北京',
    days: 4,
    startDate: '2026-05-02',
    pace: 'normal',
    tripMode: 'pureTransit',
    intercityVehicle: 'flight',
    roundTrip: true,
    adults: 2,
    children: 1,
    budget: 'comfort',
    description: '北京飞广州4天，带娃玩长隆',
  },
  makeGzDeps(gzLlm),
);

const d1Locs = gzRes.trip.days[0].locations;
const d2Locs = gzRes.trip.days[1].locations;
const d3Locs = gzRes.trip.days[2].locations;

check('G1 跨城首日 12:45 落地且距长隆 43km，长隆自动移出 Day 1 并挪到 Day 2',
  !d1Locs.some((l) => l.name.includes('长隆')) && d2Locs.some((l) => l.name.includes('长隆野生动物世界')),
  `d1=${d1Locs.map((l) => l.name).join('→')}`);

check('G2 Day 1 命中广州塔主实体而非南广场，且早闭馆的陈家祠排在晚间广州塔之前',
  d1Locs.some((l) => l.name === '广州塔') &&
  !d1Locs.some((l) => l.name.includes('南广场')) &&
  d1Locs.findIndex((l) => l.name === '陈家祠') < d1Locs.findIndex((l) => l.name === '广州塔'),
  `order=${d1Locs.filter((l) => l.type === 'attraction').map((l) => l.name).join('→')}`);

check('G3 排除暂停营业餐厅与混入 shopping 的酒店',
  gzRes.trip.days.every((d) => d.locations.every((l) => !l.name.includes('暂停营业') && !l.name.includes('君亭尚品酒店'))));

check('G4 Day 1 住市中心酒店，Day 2 长隆日住长隆官方度假酒店',
  d1Locs.some((l) => l.boundaryRole === 'nightStay' && l.name === '广州珠江新城全季酒店') &&
  d2Locs.some((l) => l.boundaryRole === 'nightStay' && l.name === '广州长隆熊猫酒店'));

check('G5 任意一天绝不出现连续两家餐厅贴脸',
  gzRes.trip.days.every((d) => {
    for (let i = 0; i < d.locations.length - 1; i++) {
      if (d.locations[i].type === 'restaurant' && d.locations[i + 1].type === 'restaurant') return false;
    }
    return true;
  }));

check('G6 返程航班成功注入种子时刻 CA1322 (18:30→21:40) 且出发枢纽 leaveTime 对齐', (() => {
  const d4 = gzRes.trip.days[3].locations;
  const retArr = d4.find((l) => l.transport?.scope === 'intercity');
  const retDep = d4[d4.indexOf(retArr) - 1];
  return retArr?.transport?.flightNumber === 'CA1322' && retDep?.leaveTime === '18:30';
})());

check('G7 市区常规夜 (D3 相对于非度假区酒店) 22km 范围内自动连住',
  d3Locs.some((l) => l.boundaryRole === 'nightStay' && l.name === '广州珠江新城全季酒店'));

// 2. recalcTrip 三大修复验证
// 2a. 保留用户固定的同城打车交通方式不被 global subway 覆盖
const taxiTrip = {
  tripMode: 'pureTransit',
  days: [
    {
      date: '2026-05-02',
      dayNumber: 1,
      locations: [
        { name: '广州塔', type: 'attraction', latitude: 23.1065, longitude: 113.3245, city: '广州', stayMinutes: 90, arrivalTime: '14:00', leaveTime: '15:30' },
        {
          name: '长隆野生动物世界',
          type: 'attraction',
          latitude: 23.0056,
          longitude: 113.3292,
          city: '广州',
          stayMinutes: 120,
          transportMinutes: 25,
          transport: { type: 'taxi', scope: 'intraCity', isFixed: true, durationMinutes: 25 },
        },
      ],
    },
  ],
};
const taxiRes = await recalcTrip(
  { scope: 'day', trip: taxiTrip },
  {
    travelFn: async (_f, _t, reqMode) => ({
      minutes: reqMode === 'taxi' ? 22 : 55,
      mode: reqMode === 'taxi' ? 'drive' : 'transit',
      subMode: reqMode === 'taxi' ? 'taxi' : 'subway',
      km: 14,
      routeSummary: reqMode === 'taxi' ? '打车约14.0公里' : '地铁3号线',
      taxiCost: 48,
    }),
  },
);
const leg1 = taxiRes.trip.days[0].locations[1];
check('R1 recalcTrip 严格保留用户修改的同城 taxi (isFixed=true) 不覆盖为 subway',
  leg1.transport.type === 'taxi' && leg1.transport.isFixed === true && leg1.transport.durationMinutes === 22);

// 2b. 去程改晚班机 16:00→19:15：长隆自动顺延次日，首日无跨午夜 03:15/04:30/07:00 倒流
const lateFlightTrip = {
  tripMode: 'pureTransit',
  days: [
    {
      date: '2026-05-02',
      dayNumber: 1,
      locations: [
        { name: '北京出发地', type: 'home', boundaryRole: 'dayStart', latitude: 39.9, longitude: 116.4, city: '北京', stayMinutes: 0, arrivalTime: '13:00', leaveTime: '13:00' },
        { name: '北京首都国际机场', type: 'transport', hubKind: 'airport', latitude: 40.0799, longitude: 116.6031, city: '北京', stayMinutes: 120 },
        {
          name: '广州白云国际机场',
          type: 'transport',
          hubKind: 'airport',
          latitude: 23.3924,
          longitude: 113.2988,
          city: '广州',
          stayMinutes: 45,
          arrivalTime: '19:15',
          leaveTime: '20:00',
          transport: { type: 'flight', scope: 'intercity', isFixed: true, flightNumber: 'CA1329', departureTime: '16:00', arrivalTime: '19:15', durationMinutes: 195 },
        },
        { name: '广州长隆野生动物世界', type: 'attraction', latitude: 23.0056, longitude: 113.3292, city: '广州', stayMinutes: 360, closeTime: '18:00' },
        { name: '广州酒家', type: 'restaurant', mealFor: '晚餐', latitude: 23.116, longitude: 113.246, city: '广州', stayMinutes: 60 },
        { name: '广州珠江新城全季酒店', type: 'hotel', boundaryRole: 'nightStay', latitude: 23.118, longitude: 113.321, city: '广州', stayMinutes: 600 },
      ],
    },
    {
      date: '2026-05-03',
      dayNumber: 2,
      locations: [
        { name: '广州珠江新城全季酒店', type: 'hotel', boundaryRole: 'dayStart', latitude: 23.118, longitude: 113.321, city: '广州', stayMinutes: 0, arrivalTime: '09:00', leaveTime: '09:00' },
        { name: '广州塔', type: 'attraction', latitude: 23.1065, longitude: 113.3245, city: '广州', stayMinutes: 120 },
        { name: '广州珠江新城全季酒店', type: 'hotel', boundaryRole: 'nightStay', latitude: 23.118, longitude: 113.321, city: '广州', stayMinutes: 600 },
      ],
    },
  ],
};
const lateRes = await recalcTrip(
  { scope: 'trip', trip: lateFlightTrip },
  {
    travelFn: async () => ({ minutes: 35, mode: 'drive', subMode: 'taxi', km: 20, routeSummary: '打车', taxiCost: 60 }),
  },
);
const lateD1 = lateRes.trip.days[0].locations;
const lateD2 = lateRes.trip.days[1].locations;
const hotelD1 = lateD1.find((l) => l.type === 'hotel');
check('R2 晚班机 CA1329 (19:15 落地)：长隆自动顺延次日，首日酒店正常晚间入住 (绝不出现 03:15/07:00)',
  !lateD1.some((l) => l.name.includes('长隆')) &&
  lateD2.some((l) => l.name.includes('长隆')) &&
  toMin(hotelD1.arrivalTime) >= 21 * 60 && toMin(hotelD1.arrivalTime) <= 23 * 60 + 59 &&
  lateRes.warnings.some((w) => w.includes('顺延')),
  `hotelArr=${hotelD1.arrivalTime}`);

// 2c. 早班返程航班 11:00 起飞：前置景点压缩/精简，绝不出现 airport.arrivalTime > airport.leaveTime 倒挂
const earlyRetTrip = {
  tripMode: 'pureTransit',
  days: [
    {
      date: '2026-05-06',
      dayNumber: 5,
      locations: [
        { name: '广州珠江新城全季酒店', type: 'hotel', boundaryRole: 'dayStart', latitude: 23.118, longitude: 113.321, city: '广州', stayMinutes: 0, arrivalTime: '09:00', leaveTime: '09:00' },
        { name: '陈家祠', type: 'attraction', latitude: 23.1259, longitude: 113.2456, city: '广州', stayMinutes: 120 },
        { name: '北京路步行街', type: 'shopping', latitude: 23.1268, longitude: 113.2689, city: '广州', stayMinutes: 120 },
        { name: '广州白云国际机场', type: 'transport', hubKind: 'airport', latitude: 23.3924, longitude: 113.2988, city: '广州', stayMinutes: 120 },
        {
          name: '北京首都国际机场',
          type: 'transport',
          hubKind: 'airport',
          latitude: 40.0799,
          longitude: 116.6031,
          city: '北京',
          stayMinutes: 30,
          transport: { type: 'flight', scope: 'intercity', isFixed: true, flightNumber: 'CA1302', departureTime: '11:00', arrivalTime: '14:15', durationMinutes: 195 },
        },
      ],
    },
  ],
};
const earlyRetRes = await recalcTrip(
  { scope: 'trip', trip: earlyRetTrip },
  {
    travelFn: async () => ({ minutes: 40, mode: 'drive', subMode: 'taxi', km: 28, routeSummary: '打车', taxiCost: 85 }),
  },
);
const erLocs = earlyRetRes.trip.days[0].locations;
const erArrHub = erLocs.find((l) => l.name === '北京首都国际机场');
const erDepHub = erLocs[erLocs.indexOf(erArrHub) - 1];
check('R3 早班返程航班 11:00：出发机场 arrivalTime <= leaveTime (11:00) 无时间倒挂',
  erDepHub.leaveTime === '11:00' && toMin(erDepHub.arrivalTime) <= toMin(erDepHub.leaveTime),
  `arr=${erDepHub.arrivalTime}, leave=${erDepHub.leaveTime}`);

// 2d. computeEdgeRoute 缺少坐标时返回 400
let got400 = false;
try {
  await computeEdgeRoute({ from: {}, to: {}, vehicle: 'taxi' });
} catch (e) {
  got400 = e.status === 400;
}
check('R4 computeEdgeRoute 缺少坐标准确返回 400', got400);

// 3. 官方度假酒店识别：假借括号「(长隆北门店)」的公寓绝不能骗取官方度假酒店加分；连续两晚长隆自动连住
const twoNightResortDeps = makeGzDeps({
  days: [
    {
      day: 1,
      theme: '长隆欢乐世界',
      attractions: [{ name: '广州长隆欢乐世界', isFullDay: true }],
      shopping: [],
      restaurants: [{ meal: 'dinner', name: '点都德' }],
      hotelArea: { keyword: '广州长隆', reason: '园内' },
    },
    {
      day: 2,
      theme: '长隆野生动物世界',
      attractions: [{ name: '广州长隆野生动物世界', isFullDay: true }],
      shopping: [],
      restaurants: [{ meal: 'dinner', name: '陶陶居' }],
      hotelArea: { keyword: '广州长隆', reason: '园内' },
    },
    {
      day: 3,
      theme: '返程',
      attractions: [{ name: '陈家祠' }],
      shopping: [],
      restaurants: [{ meal: 'lunch', name: '广州酒家' }],
      hotelArea: null,
    },
  ],
});
const resort2Res = await runFiveStagePipeline(
  {
    city: '广州',
    days: 3,
    startDate: '2026-05-02',
    pace: 'normal',
    tripMode: 'pureTransit',
    adults: 2,
    children: 1,
    budget: 'comfort',
  },
  twoNightResortDeps,
);
const r2d1Hotel = resort2Res.trip.days[0].locations.find((l) => l.boundaryRole === 'nightStay');
const r2d2Hotel = resort2Res.trip.days[1].locations.find((l) => l.boundaryRole === 'nightStay');
check('G8 连续两晚同一主题度假区（长隆）自动连住同一家官方度假酒店',
  r2d1Hotel?.name === '广州长隆熊猫酒店' && r2d2Hotel?.name === '广州长隆熊猫酒店' && r2d2Hotel?.stayNote === '连住');

console.log(`\nSummary: ${passed} passed, ${failed} failed`);
if (failed > 0) process.exit(1);
