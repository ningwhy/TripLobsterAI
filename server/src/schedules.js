// 航班 / 车次参考时刻库（SQLite 持久化 + 国内热门主干航线/高铁双向种子库）
//
// 用途：
//   1. 「编辑交通线」弹窗打开时，按 from→to + vehicle + 当前机场/车站关键词返回可选班次与预计时刻；
//   2. 每条班次附带出发/到达交通枢纽的标准全称与 GCJ-02 坐标（depHubInfo / arrHubInfo / distanceKm），
//      切换航班/车次时可直接联动更新前后两个枢纽节点并触发高德实时重算；
//   3. 用户手动录入的新航班/车次可一键写入本表（source='user'），下次规划/选班直接可选；
//   4. 种子数据使用 INSERT OR IGNORE 幂等灌库，绝不覆盖用户手动修订过的班次。
import { haversineKm, queryPois, normalizePoi } from './planner.js';

const ALLOWED_VEHICLES = new Set(['flight', 'highSpeedTrain', 'train', 'bus', 'ship']);
const HHMM_RE = /^([01]\d|2[0-3]):([0-5]\d)$/;

const HUB_KEYWORDS = [
  '浦东', '虹桥', '首都', '大兴', '白云', '宝安', '天府', '双流',
  '萧山', '咸阳', '凤凰', '高崎', '胶东', '江北', '美兰', '黄花',
  '长水', '新郑', '遥墙', '禄口', '流亭', '周水子', '太平', '龙嘉',
  '上海南', '虹桥站', '北京南', '北京西', '北京朝阳', '广州南', '深圳北',
  '成都东', '杭州东', '西安北', '重庆北', '重庆西', '厦门北', '青岛北', '青岛站',
];

export function cleanCity(name = '') {
  return String(name || '').replace(/(市|特别行政区|地区|自治州)$/, '').trim();
}

export function isValidHHmm(value) {
  return HHMM_RE.test(String(value || '').trim());
}

export function toMinutes(hhmm) {
  if (!isValidHHmm(hhmm)) return null;
  const [h, m] = String(hhmm).trim().split(':').map(Number);
  return h * 60 + m;
}

export function calcDurationMinutes(depTime, arrTime) {
  const dm = toMinutes(depTime);
  const am = toMinutes(arrTime);
  if (dm == null || am == null) return 0;
  const diff = am >= dm ? am - dm : (am + 1440) - dm;
  return diff > 0 ? diff : 0;
}

export function makeScheduleId(vehicle, fromCity, toCity, scheduleNo) {
  const v = String(vehicle || '').trim();
  const f = cleanCity(fromCity);
  const t = cleanCity(toCity);
  const no = String(scheduleNo || '').trim().toUpperCase().replace(/\s+/g, '');
  return `${v}:${f}:${t}:${no}`;
}

function extractHubKeyword(hubName = '') {
  const s = String(hubName || '').trim();
  if (!s) return '';
  for (const kw of HUB_KEYWORDS) {
    if (s.includes(kw)) return kw;
  }
  return s.replace(/(国际机场|机场|火车站|高铁站|站|T\d+)$/g, '').trim();
}

// ---------------------------------------------------------------------------
// 标准交通枢纽地理目录（GCJ-02 坐标，与高德地图坐标系一致）
// ---------------------------------------------------------------------------
const AIRPORT_GEO_CATALOG = {
  首都: { baseName: '北京首都国际机场', city: '北京', address: '北京市顺义区首都机场路', latitude: 40.0799, longitude: 116.6031, hubKind: 'airport', terminals: { T2: { latitude: 40.0799, longitude: 116.5889 }, T3: { latitude: 40.0566, longitude: 116.6143 } } },
  大兴: { baseName: '北京大兴国际机场', city: '北京', address: '北京市大兴区榆垡镇苑景路', latitude: 39.5098, longitude: 116.4105, hubKind: 'airport' },
  浦东: { baseName: '上海浦东国际机场', city: '上海', address: '上海市浦东新区启航路300号', latitude: 31.1443, longitude: 121.8083, hubKind: 'airport', terminals: { T1: { latitude: 31.1517, longitude: 121.8012 }, T2: { latitude: 31.1516, longitude: 121.8124 } } },
  虹桥: { baseName: '上海虹桥国际机场', city: '上海', address: '上海市长宁区虹桥路2550号', latitude: 31.1979, longitude: 121.3363, hubKind: 'airport', terminals: { T1: { latitude: 31.1979, longitude: 121.3468 }, T2: { latitude: 31.1945, longitude: 121.3269 } } },
  白云: {
    baseName: '广州白云国际机场',
    city: '广州',
    address: '广州市白云区机场大道南888号',
    latitude: 23.3886,
    longitude: 113.3028,
    hubKind: 'airport',
    terminals: {
      T1: { latitude: 23.3886, longitude: 113.3028 },
      T2: { latitude: 23.3957, longitude: 113.3080 },
    },
  },
  宝安: { baseName: '深圳宝安国际机场', city: '深圳', address: '深圳市宝安区领航一路', latitude: 22.6393, longitude: 113.8107, hubKind: 'airport' },
  天府: { baseName: '成都天府国际机场', city: '成都', address: '成都市简阳市芦葭镇空港大道', latitude: 30.3125, longitude: 104.4413, hubKind: 'airport' },
  双流: { baseName: '成都双流国际机场', city: '成都', address: '成都市双流区机场路', latitude: 30.5785, longitude: 103.9471, hubKind: 'airport' },
  萧山: { baseName: '杭州萧山国际机场', city: '杭州', address: '杭州市萧山区空港大道', latitude: 30.2295, longitude: 120.4344, hubKind: 'airport' },
  咸阳: { baseName: '西安咸阳国际机场', city: '西安', address: '咸阳市渭城区底张街道', latitude: 34.4471, longitude: 108.7516, hubKind: 'airport' },
  凤凰: { baseName: '三亚凤凰国际机场', city: '三亚', address: '三亚市天涯区凤凰路', latitude: 18.3029, longitude: 109.4123, hubKind: 'airport' },
  高崎: { baseName: '厦门高崎国际机场', city: '厦门', address: '厦门市湖里区翔云一路', latitude: 24.5440, longitude: 118.1277, hubKind: 'airport' },
  胶东: { baseName: '青岛胶东国际机场', city: '青岛', address: '青岛市胶州市胶东街道', latitude: 36.3661, longitude: 120.0885, hubKind: 'airport' },
  江北: { baseName: '重庆江北国际机场', city: '重庆', address: '重庆市渝北区机场路', latitude: 29.7192, longitude: 106.6417, hubKind: 'airport' },
  美兰: { baseName: '海口美兰国际机场', city: '海口', address: '海口市美兰区灵山镇美兰机场路', latitude: 19.9349, longitude: 110.4590, hubKind: 'airport' },
  黄花: { baseName: '长沙黄花国际机场', city: '长沙', address: '长沙市长沙县黄花镇机场大道', latitude: 28.1892, longitude: 113.2196, hubKind: 'airport' },
  长水: { baseName: '昆明长水国际机场', city: '昆明', address: '昆明市官渡区大板桥街道长水村', latitude: 25.1019, longitude: 102.9292, hubKind: 'airport' },
  新郑: { baseName: '郑州新郑国际机场', city: '郑州', address: '郑州市新郑市迎宾大道', latitude: 34.5197, longitude: 113.8409, hubKind: 'airport' },
  遥墙: { baseName: '济南遥墙国际机场', city: '济南', address: '济南市历城区遥墙街道机场路', latitude: 36.8572, longitude: 117.2160, hubKind: 'airport' },
  禄口: { baseName: '南京禄口国际机场', city: '南京', address: '南京市江宁区禄口街道迎宾路', latitude: 31.7420, longitude: 118.8620, hubKind: 'airport' },
  周水子: { baseName: '大连周水子国际机场', city: '大连', address: '大连市甘井子区迎客路100号', latitude: 38.9657, longitude: 121.5386, hubKind: 'airport' },
  太平: { baseName: '哈尔滨太平国际机场', city: '哈尔滨', address: '哈尔滨市道里区太平镇迎宾一路', latitude: 45.6234, longitude: 126.2503, hubKind: 'airport' },
  龙嘉: { baseName: '长春龙嘉国际机场', city: '长春', address: '长春市九台区龙嘉街道', latitude: 43.9962, longitude: 125.6850, hubKind: 'airport' },
};

const STATION_GEO_CATALOG = {
  北京南: { baseName: '北京南站', city: '北京', address: '北京市丰台区永外大街车站路12号', latitude: 39.8651, longitude: 116.3789, hubKind: 'station' },
  北京西: { baseName: '北京西站', city: '北京', address: '北京市丰台区莲花池东路118号', latitude: 39.8949, longitude: 116.3220, hubKind: 'station' },
  北京朝阳: { baseName: '北京朝阳站', city: '北京', address: '北京市朝阳区姚家园北街', latitude: 39.9445, longitude: 116.5067, hubKind: 'station' },
  上海虹桥: { baseName: '上海虹桥站', city: '上海', address: '上海市闵行区申贵路1500号', latitude: 31.1941, longitude: 121.3204, hubKind: 'station' },
  上海南: { baseName: '上海南站', city: '上海', address: '上海市徐汇区沪闵路9001号', latitude: 31.1544, longitude: 121.4293, hubKind: 'station' },
  上海: { baseName: '上海站', city: '上海', address: '上海市静安区秣陵路303号', latitude: 31.2495, longitude: 121.4557, hubKind: 'station' },
  杭州东: { baseName: '杭州东站', city: '杭州', address: '杭州市上城区天城路1号', latitude: 30.2909, longitude: 120.2127, hubKind: 'station' },
  苏州: { baseName: '苏州站', city: '苏州', address: '苏州市姑苏区苏站路27号', latitude: 31.3304, longitude: 120.6108, hubKind: 'station' },
  广州南: { baseName: '广州南站', city: '广州', address: '广州市番禺区石壁街道南站北路', latitude: 22.9891, longitude: 113.2693, hubKind: 'station' },
  深圳北: { baseName: '深圳北站', city: '深圳', address: '深圳市龙华区致远中路28号', latitude: 22.6098, longitude: 114.0294, hubKind: 'station' },
  成都东: { baseName: '成都东站', city: '成都', address: '成都市成华区邛崃山路333号', latitude: 30.6299, longitude: 104.1415, hubKind: 'station' },
  西安北: { baseName: '西安北站', city: '西安', address: '西安市未央区元朔路', latitude: 34.3767, longitude: 108.9388, hubKind: 'station' },
  重庆北: { baseName: '重庆北站', city: '重庆', address: '重庆市渝北区昆仑大道51号', latitude: 29.6098, longitude: 106.5504, hubKind: 'station' },
  重庆西: { baseName: '重庆西站', city: '重庆', address: '重庆市沙坪坝区凤中路168号', latitude: 29.4981, longitude: 106.4375, hubKind: 'station' },
  厦门北: { baseName: '厦门北站', city: '厦门', address: '厦门市集美区岩通路', latitude: 24.6368, longitude: 118.0740, hubKind: 'station' },
  青岛北: { baseName: '青岛北站', city: '青岛', address: '青岛市李沧区静乐路1号', latitude: 36.1695, longitude: 120.3746, hubKind: 'station' },
  青岛站: { baseName: '青岛站', city: '青岛', address: '青岛市市南区泰安路2号', latitude: 36.0643, longitude: 120.3125, hubKind: 'station' },
};

const AIRPORT_KEYS = Object.keys(AIRPORT_GEO_CATALOG).sort((a, b) => b.length - a.length);
const STATION_KEYS = Object.keys(STATION_GEO_CATALOG).sort((a, b) => b.length - a.length);

export function resolveHubInfo(hubShort, city = '', vehicle = 'flight') {
  const raw = String(hubShort || '').trim();
  if (!raw) return null;

  const isFlight = vehicle === 'flight';
  const isTrain = vehicle === 'highSpeedTrain' || vehicle === 'train';
  const looksLikeStation = !isFlight && (isTrain || raw.includes('站') || raw === '上海' || raw === '苏州');

  // 优先按交通工具区分（关键消歧：虹桥在航班中为上海虹桥国际机场，在高铁中为上海虹桥站）
  if (looksLikeStation) {
    // 精确匹配（避免 '上海虹桥' 误命中 '上海'）
    for (const k of STATION_KEYS) {
      if (raw === k || raw === `${k}站` || (raw.includes(k) && k !== '上海' && k !== '苏州')) {
        const entry = STATION_GEO_CATALOG[k];
        return {
          name: entry.baseName,
          shortName: raw,
          city: entry.city || cleanCity(city),
          address: entry.address,
          latitude: entry.latitude,
          longitude: entry.longitude,
          hubKind: 'station',
        };
      }
    }
    if (raw.includes('虹桥')) {
      const entry = STATION_GEO_CATALOG['上海虹桥'];
      return {
        name: entry.baseName,
        shortName: raw,
        city: entry.city || cleanCity(city),
        address: entry.address,
        latitude: entry.latitude,
        longitude: entry.longitude,
        hubKind: 'station',
      };
    }
    return null;
  }

  for (const k of AIRPORT_KEYS) {
    if (raw.includes(k)) {
      const entry = AIRPORT_GEO_CATALOG[k];
      const termMatch = raw.match(/(T\d+)$/i);
      const terminal = termMatch ? termMatch[1].toUpperCase() : '';
      const termCoord = terminal && entry.terminals?.[terminal];
      return {
        name: terminal ? `${entry.baseName}${terminal}` : entry.baseName,
        shortName: raw,
        city: entry.city || cleanCity(city),
        address: entry.address,
        latitude: termCoord ? termCoord.latitude : entry.latitude,
        longitude: termCoord ? termCoord.longitude : entry.longitude,
        hubKind: 'airport',
      };
    }
  }

  // 非航班/非铁路或未在机场表命中时兜底查车站表
  if (!isFlight) {
    for (const k of STATION_KEYS) {
      if (raw === k || raw === `${k}站` || raw.includes(k)) {
        const entry = STATION_GEO_CATALOG[k];
        return {
          name: entry.baseName,
          shortName: raw,
          city: entry.city || cleanCity(city),
          address: entry.address,
          latitude: entry.latitude,
          longitude: entry.longitude,
          hubKind: 'station',
        };
      }
    }
  }

  return null;
}

function computeDistanceKm(depHubInfo, arrHubInfo) {
  if (!depHubInfo || !arrHubInfo) return null;
  if (![depHubInfo.latitude, depHubInfo.longitude, arrHubInfo.latitude, arrHubInfo.longitude].every(Number.isFinite)) {
    return null;
  }
  const km = haversineKm(
    { lat: depHubInfo.latitude, lng: depHubInfo.longitude },
    { lat: arrHubInfo.latitude, lng: arrHubInfo.longitude },
  );
  return Number.isFinite(km) && km > 0 ? Math.round(km) : null;
}

async function lookupHubViaAmap(hubName, city, vehicle) {
  const name = String(hubName || '').trim();
  if (!name) return null;
  try {
    const types = vehicle === 'flight' ? '150100' : '150200';
    const raw = await queryPois(cleanCity(city), { keywords: name, types }, 1);
    const poi = raw.map(normalizePoi).filter(Boolean)[0];
    if (!poi || !Number.isFinite(poi.lat) || !Number.isFinite(poi.lng)) return null;
    return {
      name: poi.name || name,
      shortName: name,
      city: cleanCity(city),
      address: poi.address || '',
      latitude: poi.lat,
      longitude: poi.lng,
      hubKind: vehicle === 'flight' ? 'airport' : 'station',
    };
  } catch {
    return null;
  }
}

export async function enrichScheduleHubsAsync(schedule) {
  if (!schedule) return schedule;
  const tasks = [];
  if (!schedule.depHubInfo && schedule.depHub) {
    tasks.push(
      lookupHubViaAmap(schedule.depHub, schedule.fromCity, schedule.vehicle).then((info) => {
        if (info) schedule.depHubInfo = info;
      }),
    );
  }
  if (!schedule.arrHubInfo && schedule.arrHub) {
    tasks.push(
      lookupHubViaAmap(schedule.arrHub, schedule.toCity, schedule.vehicle).then((info) => {
        if (info) schedule.arrHubInfo = info;
      }),
    );
  }
  if (tasks.length > 0) {
    await Promise.all(tasks);
    if (schedule.distanceKm == null) {
      schedule.distanceKm = computeDistanceKm(schedule.depHubInfo, schedule.arrHubInfo);
    }
  }
  return schedule;
}

// ---------------------------------------------------------------------------
// 预置国内热门主干双向航班 & 高铁种子库（参考时刻，实际起降以航司/12306为准）
// tuple: [vehicle, from, to, no, carrier, depHub, arrHub, dep, arr]
// ---------------------------------------------------------------------------
const SEED_SCHEDULES = [
  // ================= 北京 → 上海（航班：首都/大兴 → 浦东/虹桥） =================
  ['flight', '北京', '上海', 'CA1501', '中国国航', '首都T3', '虹桥T2', '08:00', '10:15'],
  ['flight', '北京', '上海', 'MU5102', '东方航空', '首都T2', '虹桥T2', '08:30', '10:45'],
  ['flight', '北京', '上海', 'MU5104', '东方航空', '首都T2', '浦东T1', '09:00', '11:25'],
  ['flight', '北京', '上海', 'CA1831', '中国国航', '首都T3', '浦东T2', '09:35', '11:55'],
  ['flight', '北京', '上海', 'HO1252', '吉祥航空', '首都T3', '浦东T2', '10:15', '12:35'],
  ['flight', '北京', '上海', 'FM9102', '上海航空', '首都T2', '虹桥T2', '11:00', '13:15'],
  ['flight', '北京', '上海', 'CZ8887', '南方航空', '大兴', '浦东T2', '11:30', '13:50'],
  ['flight', '北京', '上海', 'MU5108', '东方航空', '首都T2', '浦东T1', '12:15', '14:35'],
  ['flight', '北京', '上海', 'CA1515', '中国国航', '首都T3', '虹桥T2', '13:00', '15:15'],
  ['flight', '北京', '上海', 'HU7603', '海南航空', '首都T2', '虹桥T2', '14:00', '16:15'],
  ['flight', '北京', '上海', 'MU5116', '东方航空', '大兴', '浦东T1', '14:35', '16:55'],
  ['flight', '北京', '上海', 'CA1549', '中国国航', '首都T3', '浦东T2', '15:20', '17:45'],
  ['flight', '北京', '上海', 'MU5120', '东方航空', '首都T2', '虹桥T2', '16:30', '18:50'],
  ['flight', '北京', '上海', 'HO1254', '吉祥航空', '大兴', '浦东T2', '17:15', '19:35'],
  ['flight', '北京', '上海', 'MU5122', '东方航空', '首都T2', '浦东T1', '18:00', '20:25'],
  ['flight', '北京', '上海', 'CA1521', '中国国航', '首都T3', '虹桥T2', '19:00', '21:15'],
  ['flight', '北京', '上海', 'CZ8889', '南方航空', '大兴', '虹桥T2', '19:45', '22:00'],
  ['flight', '北京', '上海', 'MU5126', '东方航空', '首都T2', '浦东T1', '20:30', '22:55'],
  ['flight', '北京', '上海', 'CA1885', '中国国航', '首都T3', '浦东T2', '21:15', '23:35'],

  // ================= 上海 → 北京（航班：浦东/虹桥 → 首都/大兴） =================
  ['flight', '上海', '北京', 'CA1502', '中国国航', '虹桥T2', '首都T3', '07:45', '10:05'],
  ['flight', '上海', '北京', 'MU5101', '东方航空', '虹桥T2', '首都T2', '08:00', '10:20'],
  ['flight', '上海', '北京', 'MU5105', '东方航空', '浦东T1', '首都T2', '08:50', '11:15'],
  ['flight', '上海', '北京', 'CA1832', '中国国航', '浦东T2', '首都T3', '09:30', '11:55'],
  ['flight', '上海', '北京', 'HO1251', '吉祥航空', '浦东T2', '首都T3', '10:20', '12:45'],
  ['flight', '上海', '北京', 'FM9101', '上海航空', '虹桥T2', '首都T2', '11:15', '13:35'],
  ['flight', '上海', '北京', 'CZ8888', '南方航空', '浦东T2', '大兴', '12:30', '14:55'],
  ['flight', '上海', '北京', 'MU5111', '东方航空', '浦东T1', '首都T2', '13:45', '16:10'],
  ['flight', '上海', '北京', 'HU7604', '海南航空', '虹桥T2', '首都T2', '14:55', '17:15'],
  ['flight', '上海', '北京', 'MU5117', '东方航空', '浦东T1', '大兴', '15:40', '18:05'],
  ['flight', '上海', '北京', 'CA1550', '中国国航', '浦东T2', '首都T3', '16:25', '18:50'],
  ['flight', '上海', '北京', 'MU5121', '东方航空', '虹桥T2', '首都T2', '17:30', '19:50'],
  ['flight', '上海', '北京', 'HO1253', '吉祥航空', '浦东T2', '大兴', '18:15', '20:40'],
  ['flight', '上海', '北京', 'MU5125', '东方航空', '浦东T1', '首都T2', '19:20', '21:45'],
  ['flight', '上海', '北京', 'CA1522', '中国国航', '虹桥T2', '首都T3', '20:10', '22:30'],
  ['flight', '上海', '北京', 'CA1886', '中国国航', '浦东T2', '首都T3', '21:00', '23:25'],

  // ================= 北京 ⇄ 上海（京沪高铁） =================
  ['highSpeedTrain', '北京', '上海', 'G1', '复兴号', '北京南', '上海虹桥', '07:00', '11:28'],
  ['highSpeedTrain', '北京', '上海', 'G3', '复兴号', '北京南', '上海虹桥', '08:00', '12:35'],
  ['highSpeedTrain', '北京', '上海', 'G5', '复兴号', '北京南', '上海虹桥', '09:00', '13:33'],
  ['highSpeedTrain', '北京', '上海', 'G7', '复兴号', '北京南', '上海虹桥', '10:00', '14:28'],
  ['highSpeedTrain', '北京', '上海', 'G9', '复兴号', '北京南', '上海虹桥', '11:00', '15:36'],
  ['highSpeedTrain', '北京', '上海', 'G11', '复兴号', '北京南', '上海虹桥', '12:00', '16:33'],
  ['highSpeedTrain', '北京', '上海', 'G15', '复兴号', '北京南', '上海虹桥', '14:00', '18:28'],
  ['highSpeedTrain', '北京', '上海', 'G19', '复兴号', '北京南', '上海虹桥', '16:00', '20:28'],
  ['highSpeedTrain', '北京', '上海', 'G21', '复兴号', '北京南', '上海虹桥', '17:00', '21:18'],
  ['highSpeedTrain', '上海', '北京', 'G2', '复兴号', '上海虹桥', '北京南', '07:00', '11:36'],
  ['highSpeedTrain', '上海', '北京', 'G4', '复兴号', '上海虹桥', '北京南', '08:00', '12:28'],
  ['highSpeedTrain', '上海', '北京', 'G6', '复兴号', '上海虹桥', '北京南', '09:00', '13:28'],
  ['highSpeedTrain', '上海', '北京', 'G10', '复兴号', '上海虹桥', '北京南', '11:00', '15:35'],
  ['highSpeedTrain', '上海', '北京', 'G14', '复兴号', '上海虹桥', '北京南', '14:00', '18:33'],
  ['highSpeedTrain', '上海', '北京', 'G18', '复兴号', '上海虹桥', '北京南', '16:00', '20:32'],
  ['highSpeedTrain', '上海', '北京', 'G22', '复兴号', '上海虹桥', '北京南', '18:00', '22:18'],

  // ================= 北京 ⇄ 广州 =================
  ['flight', '北京', '广州', 'CZ3100', '南方航空', '大兴', '白云T2', '08:00', '11:15'],
  ['flight', '北京', '广州', 'CA1301', '中国国航', '首都T3', '白云T1', '09:30', '12:45'],
  ['flight', '北京', '广州', 'CZ3104', '南方航空', '大兴', '白云T2', '12:30', '15:45'],
  ['flight', '北京', '广州', 'CA1329', '中国国航', '首都T3', '白云T1', '16:00', '19:15'],
  ['flight', '北京', '广州', 'HU7801', '海南航空', '首都T2', '白云T1', '19:15', '22:30'],
  ['flight', '广州', '北京', 'CZ3099', '南方航空', '白云T2', '大兴', '08:30', '11:45'],
  ['flight', '广州', '北京', 'CA1302', '中国国航', '白云T1', '首都T3', '11:00', '14:15'],
  ['flight', '广州', '北京', 'CZ3109', '南方航空', '白云T2', '大兴', '15:00', '18:10'],
  ['flight', '广州', '北京', 'CA1322', '中国国航', '白云T1', '首都T3', '18:30', '21:40'],

  // ================= 北京 ⇄ 深圳 =================
  ['flight', '北京', '深圳', 'CA1307', '中国国航', '首都T3', '宝安T3', '08:15', '11:40'],
  ['flight', '北京', '深圳', 'ZH9102', '深圳航空', '首都T3', '宝安T3', '11:00', '14:25'],
  ['flight', '北京', '深圳', 'CZ3152', '南方航空', '大兴', '宝安T3', '14:30', '17:55'],
  ['flight', '北京', '深圳', 'HU7703', '海南航空', '首都T2', '宝安T3', '18:15', '21:40'],
  ['flight', '深圳', '北京', 'ZH9101', '深圳航空', '宝安T3', '首都T3', '08:30', '11:45'],
  ['flight', '深圳', '北京', 'CA1308', '中国国航', '宝安T3', '首都T3', '13:00', '16:15'],
  ['flight', '深圳', '北京', 'CZ3153', '南方航空', '宝安T3', '大兴', '16:40', '19:55'],
  ['flight', '深圳', '北京', 'HU7704', '海南航空', '宝安T3', '首都T2', '19:30', '22:45'],

  // ================= 北京 ⇄ 成都 =================
  ['flight', '北京', '成都', 'CA4102', '中国国航', '首都T3', '天府T2', '08:10', '11:00'],
  ['flight', '北京', '成都', '3U8882', '四川航空', '首都T2', '双流T1', '10:30', '13:25'],
  ['flight', '北京', '成都', 'MU5786', '东方航空', '大兴', '天府T2', '14:00', '16:50'],
  ['flight', '北京', '成都', 'CA4108', '中国国航', '首都T3', '天府T2', '17:30', '20:20'],
  ['flight', '成都', '北京', 'CA4101', '中国国航', '天府T2', '首都T3', '08:00', '10:40'],
  ['flight', '成都', '北京', '3U8881', '四川航空', '双流T1', '首都T2', '11:30', '14:15'],
  ['flight', '成都', '北京', 'MU5785', '东方航空', '天府T2', '大兴', '15:20', '18:00'],
  ['flight', '成都', '北京', 'CA4107', '中国国航', '天府T2', '首都T3', '19:00', '21:40'],

  // ================= 北京 ⇄ 杭州 =================
  ['flight', '北京', '杭州', 'CA1702', '中国国航', '首都T3', '萧山T4', '08:30', '10:40'],
  ['flight', '北京', '杭州', 'MU5132', '东方航空', '大兴', '萧山T3', '11:45', '13:55'],
  ['flight', '北京', '杭州', 'GJ8722', '长龙航空', '首都T2', '萧山T3', '16:15', '18:25'],
  ['flight', '杭州', '北京', 'CA1701', '中国国航', '萧山T4', '首都T3', '08:20', '10:35'],
  ['flight', '杭州', '北京', 'MU5131', '东方航空', '萧山T3', '大兴', '13:10', '15:20'],
  ['flight', '杭州', '北京', 'GJ8721', '长龙航空', '萧山T3', '首都T2', '18:40', '20:55'],
  ['highSpeedTrain', '北京', '杭州', 'G31', '复兴号', '北京南', '杭州东', '08:05', '12:51'],
  ['highSpeedTrain', '北京', '杭州', 'G35', '复兴号', '北京南', '杭州东', '12:08', '16:40'],
  ['highSpeedTrain', '杭州', '北京', 'G32', '复兴号', '杭州东', '北京南', '08:12', '12:55'],
  ['highSpeedTrain', '杭州', '北京', 'G36', '复兴号', '杭州东', '北京南', '15:20', '19:56'],

  // ================= 北京 ⇄ 西安 / 三亚 / 厦门 / 青岛 / 重庆 =================
  ['flight', '北京', '西安', 'CA1201', '中国国航', '首都T3', '咸阳T3', '08:20', '10:35'],
  ['flight', '北京', '西安', 'MU2102', '东方航空', '大兴', '咸阳T3', '12:40', '14:55'],
  ['flight', '北京', '西安', 'HU7237', '海南航空', '首都T2', '咸阳T2', '17:30', '19:45'],
  ['flight', '西安', '北京', 'CA1202', '中国国航', '咸阳T3', '首都T3', '09:00', '11:05'],
  ['flight', '西安', '北京', 'MU2101', '东方航空', '咸阳T3', '大兴', '14:15', '16:20'],
  ['flight', '西安', '北京', 'HU7238', '海南航空', '咸阳T2', '首都T2', '19:10', '21:15'],
  ['flight', '北京', '三亚', 'CA1353', '中国国航', '首都T3', '凤凰T2', '08:15', '12:25'],
  ['flight', '北京', '三亚', 'HU7179', '海南航空', '首都T2', '凤凰T2', '11:20', '15:30'],
  ['flight', '北京', '三亚', 'CZ6712', '南方航空', '大兴', '凤凰T2', '15:00', '19:10'],
  ['flight', '三亚', '北京', 'CA1354', '中国国航', '凤凰T2', '首都T3', '10:30', '14:40'],
  ['flight', '三亚', '北京', 'HU7180', '海南航空', '凤凰T2', '首都T2', '14:15', '18:20'],
  ['flight', '三亚', '北京', 'CZ6711', '南方航空', '凤凰T2', '大兴', '18:30', '22:35'],
  ['flight', '北京', '厦门', 'MF8102', '厦门航空', '大兴', '高崎T3', '08:40', '11:30'],
  ['flight', '北京', '厦门', 'CA1801', '中国国航', '首都T3', '高崎T4', '13:15', '16:05'],
  ['flight', '厦门', '北京', 'MF8101', '厦门航空', '高崎T3', '大兴', '09:10', '11:55'],
  ['flight', '厦门', '北京', 'CA1802', '中国国航', '高崎T4', '首都T3', '17:20', '20:05'],
  ['flight', '北京', '青岛', 'SC4652', '山东航空', '首都T3', '胶东', '08:50', '10:25'],
  ['flight', '北京', '青岛', 'CA1575', '中国国航', '首都T3', '胶东', '14:20', '15:55'],
  ['flight', '青岛', '北京', 'SC4651', '山东航空', '胶东', '首都T3', '09:15', '10:50'],
  ['flight', '青岛', '北京', 'CA1576', '中国国航', '胶东', '首都T3', '17:30', '19:05'],
  ['flight', '北京', '重庆', 'CA1409', '中国国航', '首都T3', '江北T3', '08:30', '11:15'],
  ['flight', '北京', '重庆', 'CZ8106', '南方航空', '大兴', '江北T3', '14:00', '16:45'],
  ['flight', '重庆', '北京', 'CA1410', '中国国航', '江北T3', '首都T3', '10:20', '12:55'],
  ['flight', '重庆', '北京', 'CZ8105', '南方航空', '江北T3', '大兴', '18:00', '20:35'],

  // ================= 上海 ⇄ 广州 / 深圳 / 成都 / 西安 / 三亚 / 重庆 / 厦门 / 青岛 =================
  ['flight', '上海', '广州', 'CZ3524', '南方航空', '虹桥T2', '白云T2', '08:30', '11:05'],
  ['flight', '上海', '广州', 'MU5301', '东方航空', '虹桥T2', '白云T1', '12:00', '14:35'],
  ['flight', '上海', '广州', 'FM9307', '上海航空', '浦东T1', '白云T1', '16:30', '19:05'],
  ['flight', '广州', '上海', 'CZ3523', '南方航空', '白云T2', '虹桥T2', '09:00', '11:30'],
  ['flight', '广州', '上海', 'MU5302', '东方航空', '白云T1', '虹桥T2', '14:00', '16:25'],
  ['flight', '广州', '上海', 'FM9308', '上海航空', '白云T1', '浦东T1', '18:45', '21:15'],
  ['flight', '上海', '深圳', 'ZH9502', '深圳航空', '虹桥T2', '宝安T3', '08:45', '11:25'],
  ['flight', '上海', '深圳', 'MU5331', '东方航空', '浦东T1', '宝安T3', '13:30', '16:10'],
  ['flight', '深圳', '上海', 'ZH9501', '深圳航空', '宝安T3', '虹桥T2', '09:30', '12:00'],
  ['flight', '深圳', '上海', 'MU5332', '东方航空', '宝安T3', '浦东T1', '17:20', '19:50'],
  ['flight', '上海', '成都', 'MU5401', '东方航空', '虹桥T2', '天府T2', '08:15', '11:25'],
  ['flight', '上海', '成都', '3U8962', '四川航空', '浦东T2', '双流T1', '13:45', '16:55'],
  ['flight', '成都', '上海', 'MU5402', '东方航空', '天府T2', '虹桥T2', '10:30', '13:20'],
  ['flight', '成都', '上海', '3U8961', '四川航空', '双流T1', '浦东T2', '18:00', '20:55'],
  ['flight', '上海', '西安', 'MU2152', '东方航空', '虹桥T2', '咸阳T3', '09:00', '11:30'],
  ['flight', '上海', '西安', 'HO1217', '吉祥航空', '浦东T2', '咸阳T3', '14:20', '16:50'],
  ['flight', '西安', '上海', 'MU2151', '东方航空', '咸阳T3', '虹桥T2', '10:15', '12:35'],
  ['flight', '西安', '上海', 'HO1218', '吉祥航空', '咸阳T3', '浦东T2', '17:50', '20:10'],
  ['flight', '上海', '三亚', 'HO1127', '吉祥航空', '浦东T2', '凤凰T2', '08:30', '12:05'],
  ['flight', '上海', '三亚', 'MU5387', '东方航空', '虹桥T2', '凤凰T2', '13:15', '16:50'],
  ['flight', '三亚', '上海', 'HO1128', '吉祥航空', '凤凰T2', '浦东T2', '13:20', '16:45'],
  ['flight', '三亚', '上海', 'MU5388', '东方航空', '凤凰T2', '虹桥T2', '18:10', '21:35'],
  ['flight', '上海', '重庆', 'MU5421', '东方航空', '虹桥T2', '江北T3', '09:10', '11:55'],
  ['flight', '重庆', '上海', 'MU5422', '东方航空', '江北T3', '虹桥T2', '16:10', '18:45'],
  ['flight', '上海', '厦门', 'MF8522', '厦门航空', '虹桥T1', '高崎T3', '09:30', '11:25'],
  ['flight', '厦门', '上海', 'MF8521', '厦门航空', '高崎T3', '虹桥T1', '15:40', '17:30'],
  ['flight', '上海', '青岛', 'MU5513', '东方航空', '浦东T1', '胶东', '09:15', '10:55'],
  ['flight', '青岛', '上海', 'MU5514', '东方航空', '胶东', '浦东T1', '17:10', '18:50'],
  ['highSpeedTrain', '上海', '杭州', 'G7303', '复兴号', '上海虹桥', '杭州东', '08:00', '08:52'],
  ['highSpeedTrain', '上海', '杭州', 'G7307', '复兴号', '上海虹桥', '杭州东', '09:30', '10:25'],
  ['highSpeedTrain', '上海', '杭州', 'G7315', '复兴号', '上海虹桥', '杭州东', '13:00', '13:55'],
  ['highSpeedTrain', '杭州', '上海', 'G7308', '复兴号', '杭州东', '上海虹桥', '10:10', '11:02'],
  ['highSpeedTrain', '杭州', '上海', 'G7318', '复兴号', '杭州东', '上海虹桥', '16:20', '17:15'],
  ['highSpeedTrain', '上海', '苏州', 'G7002', '复兴号', '上海', '苏州', '08:00', '08:28'],
  ['highSpeedTrain', '上海', '苏州', 'G7010', '复兴号', '上海', '苏州', '10:00', '10:29'],
  ['highSpeedTrain', '苏州', '上海', 'G7013', '复兴号', '苏州', '上海', '17:00', '17:28'],

  // ================= 广州 / 深圳 ⇄ 成都 / 杭州 / 西安 / 三亚 =================
  ['flight', '广州', '成都', 'CZ3403', '南方航空', '白云T2', '天府T2', '08:50', '11:25'],
  ['flight', '成都', '广州', 'CZ3404', '南方航空', '天府T2', '白云T2', '15:10', '17:40'],
  ['flight', '广州', '杭州', 'CZ3801', '南方航空', '白云T2', '萧山T4', '09:20', '11:30'],
  ['flight', '杭州', '广州', 'CZ3802', '南方航空', '萧山T4', '白云T2', '16:40', '18:55'],
  ['flight', '广州', '三亚', 'CZ6745', '南方航空', '白云T2', '凤凰T2', '10:00', '11:35'],
  ['flight', '三亚', '广州', 'CZ6746', '南方航空', '凤凰T2', '白云T2', '17:10', '18:45'],
  ['flight', '深圳', '成都', 'ZH9401', '深圳航空', '宝安T3', '双流T2', '08:40', '11:20'],
  ['flight', '成都', '深圳', 'ZH9402', '深圳航空', '双流T2', '宝安T3', '16:20', '18:55'],
  ['flight', '成都', '杭州', '3U8909', '四川航空', '天府T1', '萧山T4', '09:10', '11:55'],
  ['flight', '杭州', '成都', '3U8910', '四川航空', '萧山T4', '天府T1', '17:30', '20:25'],
  ['flight', '成都', '西安', 'CA4221', '中国国航', '天府T2', '咸阳T3', '09:30', '11:00'],
  ['flight', '西安', '成都', 'CA4222', '中国国航', '咸阳T3', '天府T2', '16:50', '18:20'],
];

export function seedDefaultSchedules(db) {
  const now = Date.now();
  const stmt = db.prepare(`
    INSERT OR IGNORE INTO transport_schedules (
      id, vehicle, from_city, to_city, schedule_no, carrier, dep_hub, arr_hub,
      dep_time, arr_time, duration_minutes, days_of_week, source, updated_at
    ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, '1234567', 'seed', ?)
  `);
  let inserted = 0;
  for (const row of SEED_SCHEDULES) {
    const [vehicle, fromCity, toCity, no, carrier, depHub, arrHub, depTime, arrTime] = row;
    const id = makeScheduleId(vehicle, fromCity, toCity, no);
    const dur = calcDurationMinutes(depTime, arrTime);
    const res = stmt.run(id, vehicle, fromCity, toCity, no, carrier, depHub, arrHub, depTime, arrTime, dur, now);
    if (res.changes > 0) inserted++;
  }
  return inserted;
}

function mapRow(row, depKw = '', arrKw = '') {
  const depHub = row.dep_hub || '';
  const arrHub = row.arr_hub || '';
  const matchDep = !depKw || depHub.includes(depKw);
  const matchArr = !arrKw || arrHub.includes(arrKw);
  const hubMatched = Boolean((depKw || arrKw) && matchDep && matchArr);
  const depHubInfo = resolveHubInfo(depHub, row.from_city, row.vehicle);
  const arrHubInfo = resolveHubInfo(arrHub, row.to_city, row.vehicle);
  const distanceKm = computeDistanceKm(depHubInfo, arrHubInfo);
  return {
    id: row.id,
    vehicle: row.vehicle,
    fromCity: row.from_city,
    toCity: row.to_city,
    scheduleNo: row.schedule_no,
    carrier: row.carrier || '',
    depHub,
    arrHub,
    depHubInfo,
    arrHubInfo,
    distanceKm,
    depTime: row.dep_time,
    arrTime: row.arr_time,
    durationMinutes: row.duration_minutes,
    daysOfWeek: row.days_of_week || '1234567',
    source: row.source || 'seed',
    hubMatched,
    updatedAt: row.updated_at,
  };
}

export function querySchedules(db, { from = '', to = '', vehicle = 'flight', depHub = '', arrHub = '', q = '' } = {}) {
  const fromCity = cleanCity(from);
  const toCity = cleanCity(to);
  const veh = ALLOWED_VEHICLES.has(vehicle) ? vehicle : 'flight';
  const query = String(q || '').trim().toUpperCase();

  let rows;
  if (fromCity && toCity) {
    rows = db.prepare(`
      SELECT * FROM transport_schedules
      WHERE vehicle = ? AND from_city = ? AND to_city = ?
      ORDER BY dep_time ASC
    `).all(veh, fromCity, toCity);
  } else if (fromCity) {
    rows = db.prepare(`
      SELECT * FROM transport_schedules
      WHERE vehicle = ? AND from_city = ?
      ORDER BY dep_time ASC LIMIT 60
    `).all(veh, fromCity);
  } else if (toCity) {
    rows = db.prepare(`
      SELECT * FROM transport_schedules
      WHERE vehicle = ? AND to_city = ?
      ORDER BY dep_time ASC LIMIT 60
    `).all(veh, toCity);
  } else {
    rows = db.prepare(`
      SELECT * FROM transport_schedules
      WHERE vehicle = ?
      ORDER BY from_city ASC, dep_time ASC LIMIT 60
    `).all(veh);
  }

  const depKw = extractHubKeyword(depHub);
  const arrKw = extractHubKeyword(arrHub);

  let list = rows.map((r) => mapRow(r, depKw, arrKw));
  if (query) {
    list = list.filter((item) =>
      item.scheduleNo.toUpperCase().includes(query) ||
      item.carrier.toUpperCase().includes(query) ||
      item.depHub.toUpperCase().includes(query) ||
      item.arrHub.toUpperCase().includes(query)
    );
  }

  // 匹配当前机场/车站的班次优先排在前面，同组按起飞/发车时间升序
  list.sort((a, b) => {
    if (a.hubMatched !== b.hubMatched) return a.hubMatched ? -1 : 1;
    return a.depTime.localeCompare(b.depTime);
  });

  return list;
}

export function upsertSchedule(db, body = {}) {
  const vehicle = String(body.vehicle || 'flight').trim();
  if (!ALLOWED_VEHICLES.has(vehicle)) {
    const e = new Error('不支持的交通工具类型');
    e.status = 400; e.expose = true; throw e;
  }
  const fromCity = cleanCity(body.fromCity || body.from);
  const toCity = cleanCity(body.toCity || body.to);
  if (!fromCity || !toCity) {
    const e = new Error('请填写出发城市与到达城市');
    e.status = 400; e.expose = true; throw e;
  }
  const scheduleNo = String(body.scheduleNo || body.no || '').trim().toUpperCase();
  if (!scheduleNo) {
    const e = new Error('请填写航班号或车次');
    e.status = 400; e.expose = true; throw e;
  }
  const depTime = String(body.depTime || '').trim();
  const arrTime = String(body.arrTime || '').trim();
  if (!isValidHHmm(depTime) || !isValidHHmm(arrTime)) {
    const e = new Error('出发与到达时间格式须为 HH:mm（如 09:00）');
    e.status = 400; e.expose = true; throw e;
  }
  const durationMinutes = calcDurationMinutes(depTime, arrTime);
  if (durationMinutes <= 0) {
    const e = new Error('到达时间须晚于出发时间');
    e.status = 400; e.expose = true; throw e;
  }

  const carrier = String(body.carrier || '').trim();
  const depHub = String(body.depHub || '').trim();
  const arrHub = String(body.arrHub || '').trim();
  const daysOfWeek = String(body.daysOfWeek || '1234567').trim() || '1234567';
  const id = makeScheduleId(vehicle, fromCity, toCity, scheduleNo);
  const now = Date.now();

  db.prepare(`
    INSERT INTO transport_schedules (
      id, vehicle, from_city, to_city, schedule_no, carrier, dep_hub, arr_hub,
      dep_time, arr_time, duration_minutes, days_of_week, source, updated_at
    ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, 'user', ?)
    ON CONFLICT(id) DO UPDATE SET
      carrier = excluded.carrier,
      dep_hub = excluded.dep_hub,
      arr_hub = excluded.arr_hub,
      dep_time = excluded.dep_time,
      arr_time = excluded.arr_time,
      duration_minutes = excluded.duration_minutes,
      days_of_week = excluded.days_of_week,
      source = 'user',
      updated_at = excluded.updated_at
  `).run(id, vehicle, fromCity, toCity, scheduleNo, carrier, depHub, arrHub, depTime, arrTime, durationMinutes, daysOfWeek, now);

  const row = db.prepare('SELECT * FROM transport_schedules WHERE id = ?').get(id);
  return mapRow(row);
}

export function deleteSchedule(db, id) {
  const res = db.prepare('DELETE FROM transport_schedules WHERE id = ?').run(String(id || ''));
  return res.changes > 0;
}

export function registerScheduleRoutes(app, db) {
  seedDefaultSchedules(db);

  app.get('/api/schedules', (req, res, next) => {
    try {
      const schedules = querySchedules(db, {
        from: req.query.from,
        to: req.query.to,
        vehicle: req.query.vehicle || 'flight',
        depHub: req.query.depHub || '',
        arrHub: req.query.arrHub || '',
        q: req.query.q || '',
      });
      res.json({
        schedules,
        total: schedules.length,
        note: '班次为参考时刻库（含预置主干班次与已维护班次），实际起降以航司/12306为准',
      });
    } catch (e) { next(e); }
  });

  app.post('/api/schedules', async (req, res, next) => {
    try {
      const schedule = upsertSchedule(db, req.body || {});
      await enrichScheduleHubsAsync(schedule);
      res.status(201).json({ schedule });
    } catch (e) { next(e); }
  });

  app.delete('/api/schedules/:id', (req, res, next) => {
    try {
      const deleted = deleteSchedule(db, req.params.id);
      if (!deleted) return res.status(404).json({ error: '未找到该班次' });
      res.json({ ok: true });
    } catch (e) { next(e); }
  });
}
