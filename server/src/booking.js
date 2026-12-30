// 一站式票务与预订清单聚合引擎（P0-5 预订管家底座）
//
// 核心职责：
//   1. 将原本散落在多天、多站点的【跨城车票/机票/船票】【住宿酒店（自动识别连住合并）】【景点门票/预约】
//      收敛为一份可查询、可比价跳转、可回填凭证与实付金额的结构化清单；
//   2. 生成携带精确日期、城市、人数的多平台深链（携程 / 美团 / 飞猪 / 12306 / 高德）；
//   3. 严格遵守数据诚实三铁律：不伪造实时库存与假支付；仅在配置企业联盟密钥时标记 affiliateLivePriceEnabled。
import { addDays } from './planner.js';
import { decorateAffiliateUrl } from './affiliate.js';

function isoDateOf(raw) {
  const s = String(raw || '').trim();
  const m = s.match(/^(\d{4}-\d{2}-\d{2})/);
  return m ? m[1] : '';
}

function cleanCity(raw = '') {
  return String(raw || '').trim().replace(/(市|地区|自治州|特别行政区)$/, '');
}

function inferCityFromLocation(loc) {
  if (!loc) return '';
  if (loc.city && String(loc.city).trim()) return cleanCity(loc.city);
  const addr = String(loc.address || '');
  const m = addr.match(/^([^省自治区]+?[市州])/);
  if (m) return cleanCity(m[1]);
  return '';
}

function normalizeBookingStatus(raw) {
  if (raw === 'booked' || raw === 'notNeeded' || raw === 'pending') return raw;
  return 'pending';
}

export function buildContextualLinks({ kind, name = '', city = '', depCity = '', arrCity = '', date = '', checkIn = '', checkOut = '', vehicle = '' }) {
  const kw = encodeURIComponent(name || city);
  const cityEnc = encodeURIComponent(city);
  const depEnc = encodeURIComponent(depCity);
  const arrEnc = encodeURIComponent(arrCity);

  if (kind === 'hotel') {
    const query = [
      `keyword=${kw}`,
      city ? `cityName=${cityEnc}` : '',
      checkIn ? `checkIn=${encodeURIComponent(checkIn)}` : '',
      checkOut ? `checkOut=${encodeURIComponent(checkOut)}` : '',
    ].filter(Boolean).join('&');
    const qunarUrl = `https://touch.qunar.com/hotel/hotellist?city=${cityEnc}&keywords=${kw}${checkIn ? `&checkInDate=${encodeURIComponent(checkIn)}` : ''}${checkOut ? `&checkOutDate=${encodeURIComponent(checkOut)}` : ''}`;
    return [
      { platform: 'ctrip', label: '携程酒店', url: decorateAffiliateUrl('ctrip', `https://m.ctrip.com/webapp/hotel/list?${query}`) },
      { platform: 'qunar', label: '去哪儿酒店', url: decorateAffiliateUrl('qunar', qunarUrl) },
      { platform: 'meituan', label: '美团酒店比价', url: decorateAffiliateUrl('meituan', `https://i.meituan.com/s/${encodeURIComponent(`${city} ${name}`.trim())}`) },
      { platform: 'fliggy', label: '飞猪酒店', url: decorateAffiliateUrl('fliggy', `https://h5.m.taobao.com/trip/hotel/searchlist/index.html?${query}`) },
      { platform: 'amap', label: '高德位置与周边', url: `https://uri.amap.com/search?keyword=${encodeURIComponent(`${city} ${name}`.trim())}` },
    ];
  }

  if (kind === 'transit') {
    if (vehicle === 'flight') {
      return [
        {
          platform: 'ctrip',
          label: '携程机票',
          url: decorateAffiliateUrl('ctrip', `https://m.ctrip.com/html5/flight/swift/index?dcity=${depEnc}&acity=${arrEnc}${date ? `&ddate=${encodeURIComponent(date)}` : ''}`),
        },
        {
          platform: 'qunar',
          label: '去哪儿机票',
          url: decorateAffiliateUrl('qunar', `https://touch.qunar.com/flight/domestic/list?depCity=${depEnc}&arrCity=${arrEnc}${date ? `&depDate=${encodeURIComponent(date)}` : ''}`),
        },
        {
          platform: 'fliggy',
          label: '飞猪机票',
          url: decorateAffiliateUrl('fliggy', `https://h5.m.taobao.com/trip/flight/search/index.html?depCityName=${depEnc}&arrCityName=${arrEnc}${date ? `&depDate=${encodeURIComponent(date)}` : ''}`),
        },
        {
          platform: 'meituan',
          label: '美团机票',
          url: decorateAffiliateUrl('meituan', `https://i.meituan.com/s/${encodeURIComponent(`${depCity}到${arrCity} 机票`.trim())}`),
        },
      ];
    }
    if (vehicle === 'bus' || vehicle === 'ship') {
      const label = vehicle === 'ship' ? '船票' : '汽车票';
      return [
        {
          platform: 'ctrip',
          label: `携程${label}`,
          url: decorateAffiliateUrl('ctrip', `https://m.ctrip.com/webapp/bus/?from=${depEnc}&to=${arrEnc}${date ? `&date=${encodeURIComponent(date)}` : ''}`),
        },
        {
          platform: 'qunar',
          label: `去哪儿${label}`,
          url: decorateAffiliateUrl('qunar', `https://touch.qunar.com/bus/list?from=${depEnc}&to=${arrEnc}${date ? `&date=${encodeURIComponent(date)}` : ''}`),
        },
        {
          platform: 'fliggy',
          label: `飞猪${label}`,
          url: decorateAffiliateUrl('fliggy', `https://h5.m.taobao.com/trip/bus/search/index.html?depCity=${depEnc}&arrCity=${arrEnc}${date ? `&depDate=${encodeURIComponent(date)}` : ''}`),
        },
        {
          platform: 'meituan',
          label: `美团${label}`,
          url: decorateAffiliateUrl('meituan', `https://i.meituan.com/s/${encodeURIComponent(`${depCity}到${arrCity} ${label}`.trim())}`),
        },
      ];
    }
    // 默认高铁 / 火车
    return [
      {
        platform: 'railway12306',
        label: '12306 官方查票',
        url: `https://kyfw.12306.cn/otn/leftTicket/init?linktypeid=dc&fs=${depEnc}&ts=${arrEnc}${date ? `&date=${encodeURIComponent(date)}` : ''}`,
      },
      {
        platform: 'ctrip',
        label: '携程火车票',
        url: decorateAffiliateUrl('ctrip', `https://m.ctrip.com/webapp/train/v2/index?departCityName=${depEnc}&arriveCityName=${arrEnc}${date ? `&departDate=${encodeURIComponent(date)}` : ''}`),
      },
      {
        platform: 'qunar',
        label: '去哪儿火车票',
        url: decorateAffiliateUrl('qunar', `https://touch.qunar.com/train/list?startStation=${depEnc}&endStation=${arrEnc}${date ? `&date=${encodeURIComponent(date)}` : ''}`),
      },
      {
        platform: 'fliggy',
        label: '飞猪火车票',
        url: decorateAffiliateUrl('fliggy', `https://h5.m.taobao.com/trip/train/search/index.html?depCity=${depEnc}&arrCity=${arrEnc}${date ? `&depDate=${encodeURIComponent(date)}` : ''}`),
      },
      {
        platform: 'meituan',
        label: '美团火车票',
        url: decorateAffiliateUrl('meituan', `https://i.meituan.com/s/${encodeURIComponent(`${depCity}到${arrCity} 火车票`.trim())}`),
      },
    ];
  }

  // 默认景点门票 / 玩乐体验
  return [
    {
      platform: 'ctrip',
      label: '携程门票',
      url: decorateAffiliateUrl('ctrip', `https://piao.ctrip.com/ticket/list?keyword=${encodeURIComponent(`${city} ${name}`.trim())}`),
    },
    {
      platform: 'qunar',
      label: '去哪儿门票',
      url: decorateAffiliateUrl('qunar', `https://touch.piao.qunar.com/touch/list.htm?keyword=${encodeURIComponent(`${city} ${name}`.trim())}`),
    },
    {
      platform: 'meituan',
      label: '美团门票/团购',
      url: decorateAffiliateUrl('meituan', `https://www.meituan.com/s/${encodeURIComponent(`${city} ${name}`.trim())}`),
    },
    {
      platform: 'fliggy',
      label: '飞猪门票',
      url: decorateAffiliateUrl('fliggy', `https://h5.m.taobao.com/trip/ticket/search/index.html?keyword=${encodeURIComponent(`${city} ${name}`.trim())}`),
    },
    {
      platform: 'amap',
      label: '高德详情与导航',
      url: `https://uri.amap.com/search?keyword=${encodeURIComponent(`${city} ${name}`.trim())}`,
    },
  ];
}

/**
 * 纯函数：从完整 Trip JSON 构建一站式预订与凭证清单。
 *
 * 亮点：同城连续多晚入住同一家酒店时，自动合并为 1 条连住预订项（checkIn → checkOut），
 *       避免用户误下多笔重复单，也避免实付金额重复计入。
 */
export function buildBookingManifest(trip) {
  if (!trip || !Array.isArray(trip.days)) {
    const e = new Error('缺少有效的 trip.days 数据');
    e.status = 400;
    e.expose = true;
    throw e;
  }

  const adults = Math.max(1, parseInt(trip.adults, 10) || 2);
  const children = Math.max(0, parseInt(trip.children, 10) || 0);
  const peopleCount = adults + children;
  const rooms = Math.max(1, parseInt(trip.rooms, 10) || 1);
  const roomType = trip.roomType || null;
  const homeCity = cleanCity(trip.homeLocation?.city || '');

  const transports = [];
  const hotels = [];
  const tickets = [];

  // 扁平化带天信息的轨迹，用于跨城段反查上一站出发城市/枢纽
  const flat = [];
  for (let di = 0; di < trip.days.length; di++) {
    const day = trip.days[di] || {};
    const date = isoDateOf(day.date) || (isoDateOf(trip.startDate) ? addDays(isoDateOf(trip.startDate), di) : '');
    const dayNumber = parseInt(day.dayNumber, 10) || di + 1;
    const locs = Array.isArray(day.locations) ? day.locations : [];
    for (let li = 0; li < locs.length; li++) {
      flat.push({ di, li, date, dayNumber, loc: locs[li] });
    }
  }

  // 1. 跨城大交通（飞机 / 高铁 / 火车 / 大巴 / 轮船）
  for (let idx = 0; idx < flat.length; idx++) {
    const { date, dayNumber, loc } = flat[idx];
    const t = loc?.transport;
    if (!t || t.scope !== 'intercity') continue;

    const prevEntry = idx > 0 ? flat[idx - 1] : null;
    const prevLoc = prevEntry?.loc || null;
    const depCity = inferCityFromLocation(prevLoc) || homeCity;
    const arrCity = inferCityFromLocation(loc);
    const status = normalizeBookingStatus(
      loc.bookingStatus || (loc.voucherCode ? 'booked' : 'pending')
    );
    const unitPrice = Number.isFinite(Number(t.price)) && Number(t.price) > 0 ? Number(t.price) : null;
    const manualCost = Number.isFinite(Number(loc.manualCost)) && Number(loc.manualCost) >= 0
      ? Math.round(Number(loc.manualCost))
      : null;

    transports.push({
      id: `transit:${loc.id || idx}`,
      kind: 'transit',
      locationId: loc.id || null,
      dayNumber,
      date,
      vehicle: t.type || 'highSpeedTrain',
      flightNumber: t.flightNumber || null,
      depCity,
      depHub: prevLoc?.type === 'transport' ? prevLoc.name : depCity,
      arrCity,
      arrHub: loc.name || arrCity,
      departureTime: t.departureTime || null,
      arrivalTime: t.arrivalTime || null,
      durationMinutes: Number.isFinite(Number(t.durationMinutes)) ? Math.round(Number(t.durationMinutes)) : null,
      isFixed: t.isFixed === true,
      estimated: t.estimated === true,
      peopleCount,
      adults,
      children,
      referenceTotal: unitPrice != null ? Math.round(unitPrice * peopleCount) : null,
      unitPrice,
      manualCost,
      bookingStatus: status,
      voucherCode: loc.voucherCode || null,
      voucherNote: loc.voucherNote || null,
      links: buildContextualLinks({
        kind: 'transit',
        depCity,
        arrCity,
        date,
        vehicle: t.type || 'highSpeedTrain',
      }),
    });
  }

  // 2. 酒店住宿（自动识别连续夜晚同名酒店 → 合并为单张连住入住单）
  const nightlyHotels = [];
  for (let di = 0; di < trip.days.length; di++) {
    const day = trip.days[di] || {};
    const date = isoDateOf(day.date) || (isoDateOf(trip.startDate) ? addDays(isoDateOf(trip.startDate), di) : '');
    const dayNumber = parseInt(day.dayNumber, 10) || di + 1;
    const locs = Array.isArray(day.locations) ? day.locations : [];
    for (const loc of locs) {
      if (loc?.type !== 'hotel' || loc?.boundaryRole === 'dayStart') continue;
      nightlyHotels.push({ di, date, dayNumber, loc });
    }
  }

  let cursor = 0;
  while (cursor < nightlyHotels.length) {
    const head = nightlyHotels[cursor];
    const headCity = inferCityFromLocation(head.loc);
    const group = [head];
    while (cursor + 1 < nightlyHotels.length) {
      const next = nightlyHotels[cursor + 1];
      const nextCity = inferCityFromLocation(next.loc);
      const contiguous = next.di === group[group.length - 1].di + 1;
      const sameHotel = String(next.loc.name || '').trim() === String(head.loc.name || '').trim() &&
        (!headCity || !nextCity || headCity === nextCity);
      if (contiguous && sameHotel) {
        group.push(next);
        cursor++;
      } else {
        break;
      }
    }
    cursor++;

    const checkIn = head.date;
    const lastNight = group[group.length - 1];
    const checkOut = lastNight.date ? addDays(lastNight.date, 1) : '';
    const locationIds = group.map((g) => g.loc.id).filter(Boolean);
    const dayNumbers = group.map((g) => g.dayNumber);

    // 连住组状态：若任一晚已填凭证或全部标记 booked 则为 booked；全为 notNeeded 则 notNeeded
    const statuses = group.map((g) =>
      normalizeBookingStatus(g.loc.bookingStatus || (g.loc.voucherCode ? 'booked' : 'pending'))
    );
    const voucherCode = group.map((g) => g.loc.voucherCode).find(Boolean) || null;
    const voucherNote = group.map((g) => g.loc.voucherNote).find(Boolean) || null;
    let bookingStatus = 'pending';
    if (voucherCode || statuses.includes('booked')) bookingStatus = 'booked';
    else if (statuses.every((s) => s === 'notNeeded')) bookingStatus = 'notNeeded';

    // 连住实付金额：累加各晚非空 manualCost（客户端保存连住总价时只写首晚，其余晚置 null，故不会双计）
    const manualParts = group
      .map((g) => g.loc.manualCost)
      .filter((v) => v !== null && v !== undefined && Number.isFinite(Number(v)) && Number(v) >= 0)
      .map((v) => Math.round(Number(v)));
    const manualCost = manualParts.length ? manualParts.reduce((a, b) => a + b, 0) : null;

    hotels.push({
      id: `hotel:${head.loc.id || head.dayNumber}`,
      kind: 'hotel',
      primaryLocationId: head.loc.id || null,
      locationIds,
      dayNumbers,
      name: head.loc.name || '未命名酒店',
      address: head.loc.address || '',
      city: headCity,
      rating: Number.isFinite(Number(head.loc.rating)) ? Number(head.loc.rating) : null,
      checkIn,
      checkOut,
      nights: group.length,
      isConsecutiveStay: group.length > 1,
      rooms,
      roomType,
      adults,
      children,
      candidates: Array.isArray(head.loc.hotelCandidates) ? head.loc.hotelCandidates : [],
      manualCost,
      bookingStatus,
      voucherCode,
      voucherNote,
      links: buildContextualLinks({
        kind: 'hotel',
        name: head.loc.name || '',
        city: headCity,
        checkIn,
        checkOut,
      }),
    });
  }

  // 3. 景点门票与玩乐预约
  for (const { date, dayNumber, loc } of flat) {
    if (loc?.type !== 'attraction') continue;
    const city = inferCityFromLocation(loc);
    const status = normalizeBookingStatus(
      loc.bookingStatus || (loc.voucherCode ? 'booked' : 'pending')
    );
    const manualCost = Number.isFinite(Number(loc.manualCost)) && Number(loc.manualCost) >= 0
      ? Math.round(Number(loc.manualCost))
      : null;
    const reservationHint = /博物|故宫|纪念馆|科技馆|美术馆|迪士尼|环球|乐园|海洋馆/.test(String(loc.name || ''))
      ? '热门场馆通常需实名预约或提前购票，建议提前 3-7 天确认放票时间'
      : null;

    tickets.push({
      id: `ticket:${loc.id || `${dayNumber}-${loc.name}`}`,
      kind: 'ticket',
      locationId: loc.id || null,
      dayNumber,
      date,
      name: loc.name || '',
      city,
      address: loc.address || '',
      arrivalTime: loc.arrivalTime || null,
      leaveTime: loc.leaveTime || null,
      openTime: loc.openTime || null,
      closeTime: loc.closeTime || null,
      lastEntryTime: loc.lastEntryTime || null,
      openHoursRaw: loc.openHoursRaw || null,
      closedOnDate: typeof loc.closedOnDate === 'boolean' ? loc.closedOnDate : null,
      holidayName: loc.holidayName || null,
      holidayStatus: loc.holidayStatus || null,
      reservationHint,
      peopleCount,
      adults,
      children,
      manualCost,
      bookingStatus: status,
      voucherCode: loc.voucherCode || null,
      voucherNote: loc.voucherNote || null,
      links: buildContextualLinks({
        kind: 'ticket',
        name: loc.name || '',
        city,
        date,
      }),
    });
  }

  const allItems = [...transports, ...hotels, ...tickets];
  const bookedCount = allItems.filter((i) => i.bookingStatus === 'booked').length;
  const notNeededCount = allItems.filter((i) => i.bookingStatus === 'notNeeded').length;
  const pendingCount = allItems.length - bookedCount - notNeededCount;
  const confirmedManualTotal = allItems.reduce((s, i) => s + (i.manualCost ?? 0), 0);

  return {
    transports,
    hotels,
    tickets,
    summary: {
      totalItems: allItems.length,
      bookedCount,
      pendingCount,
      notNeededCount,
      confirmedManualTotal,
      affiliateLivePriceEnabled: Boolean(
        process.env.CTRIP_UNION_KEY ||
        process.env.CTRIP_UNION_SID ||
        process.env.QUNAR_UNION_ID ||
        process.env.MEITUAN_UNION_SID ||
        process.env.FLIGGY_APP_KEY ||
        process.env.FLIGGY_PID
      ),
      disclaimer: '外部预订将在对应平台完成；填写已订班次、凭证号或实付金额后可在行程内统一查看与使用',
    },
  };
}

export function registerBookingRoutes(app) {
  app.post('/api/booking/manifest', (req, res, next) => {
    try {
      const trip = req.body?.trip || req.body;
      const manifest = buildBookingManifest(trip);
      res.json(manifest);
    } catch (e) {
      next(e);
    }
  });
}
