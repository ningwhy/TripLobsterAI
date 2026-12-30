// 行程弹簧经验停留时长模型（12 类停留点经验区间 + 连续松紧度映射）
//
// 核心隐喻：整个行程是一根弹簧——
//   - 压紧（packed / tension < 0）：急行军式高密度打卡，按各类型经验下限收缩；
//   - 标准（normal / tension = 0）：行业经验推荐时长，张弛有度；
//   - 拉开（relaxed / tension > 0）：躺平式度假慢享，按各类型经验上限舒展。
//
// 线（路途时间）与已锁定航班/高铁时刻保持刚性不变，只调节「点」的停留时长。

export const PACE_TO_TENSION = {
  packed: -0.85,
  normal: 0,
  relaxed: 0.85,
};

export const STAY_ARCHETYPES = {
  boundaryZero: { id: 'boundaryZero', label: '起止锚点', min: 0, normal: 0, max: 0, step: 5 },
  overnightHotel: { id: 'overnightHotel', label: '当晚住宿', min: 480, normal: 600, max: 720, step: 30 },
  megaThemePark: { id: 'megaThemePark', label: '大型主题乐园', min: 300, normal: 360, max: 450, step: 30 },
  majorMuseumOrZoo: { id: 'majorMuseumOrZoo', label: '大型博物院/动物园', min: 120, normal: 180, max: 270, step: 15 },
  classicAttraction: { id: 'classicAttraction', label: '核心景区/园林古镇', min: 60, normal: 105, max: 180, step: 15 },
  cityParkOrWalk: { id: 'cityParkOrWalk', label: '城市公园/生态绿道', min: 40, normal: 75, max: 135, step: 15 },
  landmarkSpot: { id: 'landmarkSpot', label: '地标打卡/观景小点', min: 25, normal: 40, max: 75, step: 5 },
  shoppingDistrict: { id: 'shoppingDistrict', label: '商圈街区/小镇市集', min: 45, normal: 90, max: 150, step: 15 },
  quickDrinkSnack: { id: 'quickDrinkSnack', label: '茶饮咖啡/甜品小吃', min: 15, normal: 30, max: 60, step: 5 },
  formalMeal: { id: 'formalMeal', label: '正餐美食', min: 45, normal: 75, max: 105, step: 15 },
  airportDep: { id: 'airportDep', label: '机场值机候机', min: 90, normal: 120, max: 150, step: 15 },
  airportArr: { id: 'airportArr', label: '机场到达出站', min: 30, normal: 45, max: 60, step: 15 },
  stationDep: { id: 'stationDep', label: '车站候车检票', min: 35, normal: 55, max: 80, step: 5 },
  stationArr: { id: 'stationArr', label: '车站到达出站', min: 15, normal: 25, max: 40, step: 5 },
  rentalPickup: { id: 'rentalPickup', label: '租车取还车点', min: 20, normal: 30, max: 45, step: 5 },
  evCharge: { id: 'evCharge', label: '充电补能站', min: 30, normal: 40, max: 55, step: 5 },
  restStop: { id: 'restStop', label: '服务区休息', min: 15, normal: 20, max: 35, step: 5 },
};

const QUICK_DRINK_SNACK_RE =
  /阿嬷手作|喜茶|奈雪|霸王茶姬|茶颜悦色|一点点|蜜雪|星巴克|瑞幸|Manner|M\s*Stand|咖啡|茶饮|奶茶|甜品|糖水|冰激凌|冰淇淋|烘焙|面包|蛋糕|小吃|生煎|锅贴|奶茶铺|冷饮/i;

const MEGA_PARK_EXCLUDE_RE = /小镇|商业街|步行街|广场|酒店|民宿|地铁|停车场|售票|入口|出口|旗舰店|专卖店/;
const MEGA_PARK_RE = /迪士尼|环球影城|环球度假区|长隆|海洋王国|海昌海洋公园|方特/;

const MAJOR_MUSEUM_ZOO_RE =
  /故宫|博物院|国家博物馆|科技馆|自然博物馆|动物园|野生动物|海洋馆|植物园|颐和园|圆明园/;

const LANDMARK_SPOT_RE =
  /钟楼|鼓楼|纪念碑|观景台|牌坊|雕塑|网红|打卡|喷泉|灯塔|外滩观景|大桥/;

const SHOPPING_DISTRICT_RE =
  /步行街|商业街|小镇|太古里|新天地|市集|奥莱|老街|坊|商圈|购物中心|广场/;

const CITY_PARK_RE = /绿道|湿地|江滨|滨江|森林公园|公园/;

export function classifyPoiArchetype(poi = {}, options = {}) {
  const tc = String(poi.typecode || '');
  const name = String(poi.name || '');
  const type = String(poi.type || poi._kind || '');
  const hubKind = String(poi.hubKind || '');
  const role = String(poi._boundaryRole || poi.boundaryRole || '');
  const isDepartureHub = Boolean(
    options.isDepartureHub ||
      poi._hubRole === 'outbound_dep' ||
      poi._hubRole === 'return_dep',
  );

  if (role === 'dayStart' || role === 'tripEnd' || type === 'home' || tc === 'home') {
    return STAY_ARCHETYPES.boundaryZero;
  }
  if (tc === 'rental' || hubKind === 'rental') return STAY_ARCHETYPES.rentalPickup;
  if (tc === 'evcharge' || /充电站|充电桩|换电站/.test(name)) return STAY_ARCHETYPES.evCharge;
  if (/服务区/.test(name)) return STAY_ARCHETYPES.restStop;

  if (type === 'transport' || tc.startsWith('15') || poi._isHub) {
    const isAirport = hubKind === 'airport' || tc.startsWith('1501') || /机场/.test(name);
    if (isAirport) return isDepartureHub ? STAY_ARCHETYPES.airportDep : STAY_ARCHETYPES.airportArr;
    return isDepartureHub ? STAY_ARCHETYPES.stationDep : STAY_ARCHETYPES.stationArr;
  }

  if (type === 'hotel' || tc.startsWith('10')) return STAY_ARCHETYPES.overnightHotel;

  // 茶饮 / 咖啡 / 甜品 / 小吃（即使被高德归在 0501 也要细分为短停留）
  if (/^(0505|0506|0507|0508|0509)/.test(tc) || QUICK_DRINK_SNACK_RE.test(name)) {
    return STAY_ARCHETYPES.quickDrinkSnack;
  }

  // 大型主题乐园（严格排除小镇/酒店/地铁等配套）
  if (!MEGA_PARK_EXCLUDE_RE.test(name) && MEGA_PARK_RE.test(name)) {
    return STAY_ARCHETYPES.megaThemePark;
  }

  // 正餐美食
  if (type === 'restaurant' || tc.startsWith('05')) {
    return STAY_ARCHETYPES.formalMeal;
  }

  // 地标打卡/观景小点（优先级高于泛景区/小镇，避免「迪士尼小镇钟楼」被当成整条街逛 90 分钟）
  if (LANDMARK_SPOT_RE.test(name) && !MAJOR_MUSEUM_ZOO_RE.test(name)) {
    return STAY_ARCHETYPES.landmarkSpot;
  }

  // 大型博物院 / 动物园 / 皇家园林
  if (MAJOR_MUSEUM_ZOO_RE.test(name) || tc.startsWith('0805')) {
    return STAY_ARCHETYPES.majorMuseumOrZoo;
  }

  // 商圈街区 / 小镇市集
  if (type === 'shopping' || tc.startsWith('06') || SHOPPING_DISTRICT_RE.test(name)) {
    return STAY_ARCHETYPES.shoppingDistrict;
  }

  // 城市公园 / 生态绿道
  if (tc.startsWith('1101') || CITY_PARK_RE.test(name)) {
    return STAY_ARCHETYPES.cityParkOrWalk;
  }

  return STAY_ARCHETYPES.classicAttraction;
}

export function springStayMinutes(poi = {}, tensionOrPace = 0, options = {}) {
  const arch = classifyPoiArchetype(poi, options);
  if (arch.min === arch.max) return arch.normal;

  let t = 0;
  if (typeof tensionOrPace === 'string') {
    t = PACE_TO_TENSION[tensionOrPace] ?? 0;
  } else if (Number.isFinite(tensionOrPace)) {
    t = Math.max(-1, Math.min(1, tensionOrPace));
  }

  const raw = t < 0
    ? arch.normal + t * (arch.normal - arch.min)
    : arch.normal + t * (arch.max - arch.normal);
  const rounded = Math.round(raw / arch.step) * arch.step;
  return Math.max(arch.min, Math.min(arch.max, rounded));
}
