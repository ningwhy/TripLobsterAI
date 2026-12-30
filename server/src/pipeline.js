// 五段式点线行程规划流水线（Node-Edge Decoupled 5-Stage Pipeline）
//
// 职责切分（每阶段独立输入/输出，可单独测试与复用）：
//   Stage 1: 大模型专注产出「吃 / 住 / 玩 / 购」四类停留点 → 高德 POI 落盘校验去幻觉
//   Stage 2: 规划算法决定连接顺序（空间聚类 + 首尾枢纽方向引力锚 + 2-opt + 过夜锚点/连住约束）
//   Stage 3: 按用户交通选择注入第五类点「交通枢纽」（机场/车站/港口/租车点/服务区）
//   Stage 4: 按游玩宽松度（relaxed/normal/packed）伸缩停留时长并柔性裁剪超载非必去点至 suggestions
//   Stage 5: 对定型点链的每一对相邻点 (P_{i-1}, P_i) 实时调用高德路径 API 填充「线」详情并校准时刻链
import { classifyPoiArchetype, springStayMinutes } from './springStay.js';

const BAD_RESTAURANT_RE = /临时上下客|上下客点|停车场|出入口|入口|出口|洗手间|厕所|卫生间|服务台|售票|检票|安检|自动售货|储物柜|驿站/;
const BAD_SHOPPING_RE = /停车场|出入口|洗手间|厕所|卫生间|售票|ATM|便利店|超市/;

export const PACE_CONFIG = {
  relaxed: { startClock: 9 * 60 + 30, stayFactor: 1.2, bufferMin: 15, dayPlayCap: 2, dayEndLimit: 20 * 60 + 30, label: '轻松' },
  normal: { startClock: 9 * 60, stayFactor: 1.0, bufferMin: 0, dayPlayCap: 3, dayEndLimit: 21 * 60 + 30, label: '标准' },
  packed: { startClock: 8 * 60, stayFactor: 0.8, bufferMin: 0, dayPlayCap: 5, dayEndLimit: 22 * 60 + 15, label: '特种兵' },
};

const ROOM_TYPE_LABEL = { twin: '标间', family: '亲子间', king: '大床房' };

function cleanCity(name = '') {
  return String(name || '').replace(/(市|地区|自治州)$/, '').trim();
}

function normKey(name = '') {
  return String(name || '').replace(/[\s()（）·\-_,，。、]/g, '').toLowerCase();
}

function brandKey(name = '') {
  const stripped = String(name || '')
    .replace(/[（(][^()（）]*[)）]/g, '')
    .replace(/(旗舰店|分店|店)$/g, '');
  return normKey(stripped);
}

function safeJsonParse(raw) {
  if (!raw || typeof raw !== 'string') return null;
  const trimmed = raw.trim().replace(/^```json\s*/i, '').replace(/```\s*$/i, '').trim();
  try {
    return JSON.parse(trimmed);
  } catch {
    const start = trimmed.indexOf('{');
    const end = trimmed.lastIndexOf('}');
    if (start >= 0 && end > start) {
      try { return JSON.parse(trimmed.slice(start, end + 1)); } catch { return null; }
    }
    return null;
  }
}

function scoreCandidate(poi, kind) {
  const tc = String(poi.typecode || '');
  const name = String(poi.name || '');
  let s = poi.rating || 0;
  if (kind === 'attraction') {
    if (/^(11|14|08)/.test(tc)) s += 10;
    if (/乐园|度假区|景区|风景|博物馆|公园|古镇|故宫|寺/.test(name)) s += 6;
    if (/旗舰店|专卖店|商店|售票处|停车场|入口|出口|公交站|地铁站/.test(name)) s -= 12;
  } else if (kind === 'restaurant') {
    if (tc.startsWith('05')) s += 10;
    if (BAD_RESTAURANT_RE.test(name)) s -= 20;
  } else if (kind === 'shopping') {
    if (tc.startsWith('06')) s += 8;
    if (/街|广场|坊|商圈|小镇|奥莱|市集|老街/.test(name)) s += 4;
    if (BAD_SHOPPING_RE.test(name)) s -= 15;
  }
  return s;
}

async function resolvePoiByName(city, name, kind, deps) {
  const kw = String(name || '').trim();
  if (!kw) return null;
  const extraQuery = kind === 'restaurant'
    ? { keywords: kw, types: '050000' }
    : (kind === 'shopping' ? { keywords: kw, types: '060000|110000' } : { keywords: kw });
  const raw = await deps.queryPois(city, extraQuery, 1);
  let normList = raw.map(deps.normalizePoi).filter(Boolean);
  if (!normList.length && extraQuery.types) {
    // 兜底放宽 types 再搜一次
    const retry = await deps.queryPois(city, { keywords: kw }, 1);
    normList = retry.map(deps.normalizePoi).filter(Boolean);
  }
  if (!normList.length) return null;
  if (kind === 'restaurant') {
    normList = normList.filter((p) => !BAD_RESTAURANT_RE.test(p.name || ''));
  } else if (kind === 'shopping') {
    normList = normList.filter((p) => !BAD_SHOPPING_RE.test(p.name || ''));
  }
  if (!normList.length) return null;
  normList.sort((a, b) => scoreCandidate(b, kind) - scoreCandidate(a, kind));
  return normList[0];
}

function isHomeNode(p) {
  return p && (p._kind === 'home' || p.type === 'home' || p.typecode === 'home');
}

function isHotelNode(p) {
  return p && (p._kind === 'hotel' || p.type === 'hotel');
}

function isHubNode(p) {
  return p && (p._kind === 'transport' || p.type === 'transport' || p._isHub);
}

function isMealNode(p) {
  return p && (p._kind === 'restaurant' || Boolean(p._mealFor) || p.type === 'restaurant');
}

function isPlayOrShopNode(p) {
  return p && !isHomeNode(p) && !isHubNode(p) && !isHotelNode(p) && !isMealNode(p);
}

function isSameCity(a, b) {
  return cleanCity(a) && cleanCity(a) === cleanCity(b);
}

function cloneNode(poi, extra = {}) {
  return { ...poi, ...extra };
}

function calcTourWithAnchors(points, headAnchor, tailAnchor, haversineKm) {
  if (points.length <= 1) return points.slice();
  const remaining = points.slice();
  const order = [];
  let cur = headAnchor;
  // 若无头锚，取最高分点作为首站
  if (!cur) {
    let bestIdx = 0;
    for (let i = 1; i < remaining.length; i++) {
      if ((remaining[i].rating || 0) > (remaining[bestIdx].rating || 0)) bestIdx = i;
    }
    cur = remaining.splice(bestIdx, 1)[0];
    order.push(cur);
  }
  while (remaining.length) {
    let bi = 0;
    let bd = Infinity;
    for (let i = 0; i < remaining.length; i++) {
      const d = haversineKm(cur, remaining[i]);
      if (d < bd) { bd = d; bi = i; }
    }
    cur = remaining.splice(bi, 1)[0];
    order.push(cur);
  }
  // 2-opt 局部改进（纳入头尾方向引力锚计算总路程，避免往返折返）
  const pathCost = (arr) => {
    let s = 0;
    if (headAnchor && arr.length) s += haversineKm(headAnchor, arr[0]);
    for (let i = 0; i < arr.length - 1; i++) s += haversineKm(arr[i], arr[i + 1]);
    if (tailAnchor && arr.length) s += haversineKm(arr[arr.length - 1], tailAnchor);
    return s;
  };
  let improved = true;
  let guard = 0;
  while (improved && guard++ < 25) {
    improved = false;
    for (let i = 0; i < order.length - 1; i++) {
      for (let k = i + 1; k < order.length; k++) {
        const next = order.slice();
        const seg = next.slice(i, k + 1).reverse();
        next.splice(i, k - i + 1, ...seg);
        if (pathCost(next) + 1e-9 < pathCost(order)) {
          order.splice(0, order.length, ...next);
          improved = true;
        }
      }
    }
  }
  return order;
}

// ===========================================================================
// Stage 1：大模型专注产出四类停留点（吃 / 住 / 玩 / 购） + 高德 POI 落盘
// ===========================================================================
export async function stage1RecallFourCategories(ctx, deps) {
  const { city, days, pace, interestKeys, party, budget, description, mustNames, hints, startDate, warnings } = ctx;
  const paceCfg = PACE_CONFIG[pace] || PACE_CONFIG.normal;
  const perDayNeed = Math.max(paceCfg.dayPlayCap, deps.PER_DAY_CAP[pace] || 3);
  const totalPlayNeed = days * perDayNeed;

  // 1a. 高德基础候选池（用于 LLM 未开 / 落盘不足 / 闭馆替补）
  const queryInterests = [...interestKeys];
  if (!queryInterests.includes('shopping') && /逛|买|购物|伴手礼|街|商圈/.test(description)) {
    queryInterests.push('shopping');
  }
  const baseCandidates = await deps.gatherCandidates(city, queryInterests, Math.max(totalPlayNeed, 6));
  if (!baseCandidates.length) {
    const e = new Error('未搜索到可用景点，请检查城市名称');
    e.status = 404;
    e.expose = true;
    throw e;
  }

  // 1b. 用户必去点 + 描述中隐式必去（如迪士尼、环球影城）优先高德落盘
  const mustList = [];
  const seenIds = new Set();
  const seenNames = new Set();
  const addUnique = (poi) => {
    if (!poi || !poi.id) return false;
    if (seenIds.has(poi.id) || seenNames.has(normKey(poi.name))) return false;
    seenIds.add(poi.id);
    seenNames.add(normKey(poi.name));
    return true;
  };
  for (const kw of mustNames.slice(0, 5)) {
    const poi = await resolvePoiByName(city, kw, 'attraction', deps);
    if (poi && addUnique(poi)) {
      mustList.push(cloneNode(poi, { _kind: 'attraction', _must: true }));
    } else if (!poi) {
      warnings.push(`未找到必去点「${kw}」，已忽略`);
    }
  }

  // 1c. 大模型只负责语义规划四类停留点（吃/住/玩/购），严禁输出交通枢纽与班次
  let llmPlan = null;
  let source = 'rule';
  if (deps.isLlmEnabled()) {
    const interestLabels = queryInterests.map((k) => deps.INTERESTS[k]?.label).filter(Boolean);
    const partyDesc = party.children > 0 ? `${party.adults}大${party.children}小` : `${party.adults}成人`;
    const sysPrompt = [
      '你是资深的自由行目的地策划师。请只输出【四类停留点】：玩(attraction)、吃(restaurant)、住(hotel)、购(shopping)。',
      '【严禁输出】机场、火车站、高铁站、汽车站、港口、租车点、航班号、车次、驾车或地铁耗时（交通由下游规划算法与高德地图实时计算）。',
      '严格输出 JSON 格式：',
      '{"days":[{"day":1,"theme":"当日主题","attractions":[{"name":"真实高德可搜景区名","isFullDay":false,"note":"简短亮点"}],"shopping":[{"name":"顺路特色商业街或购物点"}],"restaurants":[{"meal":"lunch","name":"真实特色餐厅名"},{"meal":"dinner","name":"真实特色餐厅名"}],"hotelArea":{"keyword":"推荐住宿片区或酒店名","reason":"选址理由"}}]}',
      `约束：days 数量必须等于 ${days}；每家餐厅/景点必须是「${city}」真实存在的具体地名，避免“附近餐厅”等泛词；最后一天不需要 hotelArea；如涉及迪士尼/环球影城等大型乐园，isFullDay 标为 true 且当日最多安排 1 个顺路小镇/商圈。`,
    ].join('\n');
    const userPayload = {
      city,
      days,
      startDate,
      pace: paceCfg.label,
      party: partyDesc,
      rooms: party.rooms,
      roomType: party.roomType ? ROOM_TYPE_LABEL[party.roomType] : null,
      budget,
      interests: interestLabels,
      mustVisit: mustNames,
      userDescription: description || '无',
      referenceCandidates: baseCandidates.slice(0, 18).map((c) => ({ name: c.name, district: c.district, rating: c.rating })),
    };
    const raw = await deps.llmChat(
      [
        { role: 'system', content: sysPrompt },
        { role: 'user', content: JSON.stringify(userPayload) },
      ],
      { jsonMode: true, timeoutMs: 24000 }
    );
    const parsed = safeJsonParse(raw);
    if (parsed && Array.isArray(parsed.days) && parsed.days.length >= 1) {
      llmPlan = parsed;
      source = 'llm+rule';
    }
  }

  // 1d. 将四类点并发落盘至高德 POI，并做日期感知闭馆检查与备选补齐
  const daySlots = Array.from({ length: days }, (_, i) => ({
    dayIndex: i,
    dateISO: deps.addDays(startDate, i),
    theme: '',
    attractions: [],
    shopping: [],
    lunch: null,
    dinner: null,
    hotelArea: null,
  }));

  const availablePool = baseCandidates
    .filter((c) => !seenIds.has(c.id))
    .sort((a, b) => (b.rating || 0) - (a.rating || 0))
    .map((c) => cloneNode(c, { _kind: deps.classifyType(c.typecode, c.name) === 'shopping' ? 'shopping' : 'attraction' }));

  const closedReplaced = [];
  const tryResolveForDay = async (name, kind, dateISO) => {
    const poi = await resolvePoiByName(city, name, kind, deps);
    if (!poi) return null;
    if (!addUnique(poi)) return null;
    const oh = deps.parseOpenTime(poi, dateISO);
    if (oh.closedOnThisDate === true) {
      closedReplaced.push({ name: poi.name, dateISO });
      return null;
    }
    return cloneNode(poi, { _kind: kind, _openHours: oh });
  };

  if (llmPlan) {
    const resolveTasks = [];
    for (let i = 0; i < days; i++) {
      const ld = llmPlan.days[i] || {};
      const slot = daySlots[i];
      slot.theme = typeof ld.theme === 'string' ? ld.theme.trim() : '';
      if (ld.hotelArea && i < days - 1) {
        slot.hotelArea = typeof ld.hotelArea === 'string'
          ? { keyword: ld.hotelArea, reason: '' }
          : { keyword: String(ld.hotelArea.keyword || '').trim(), reason: String(ld.hotelArea.reason || '').trim() };
      }

      const attrList = Array.isArray(ld.attractions) ? ld.attractions.slice(0, perDayNeed + 1) : [];
      const shopList = Array.isArray(ld.shopping) ? ld.shopping.slice(0, 2) : [];
      const restList = Array.isArray(ld.restaurants) ? ld.restaurants.slice(0, 2) : [];

      for (const a of attrList) {
        const name = typeof a === 'string' ? a : a?.name;
        if (!name) continue;
        resolveTasks.push(async () => {
          const poi = await tryResolveForDay(name, 'attraction', slot.dateISO);
          if (poi) {
            if (typeof a === 'object' && a?.isFullDay) poi._isFullDay = true;
            slot.attractions.push(poi);
          }
        });
      }
      for (const s of shopList) {
        const name = typeof s === 'string' ? s : s?.name;
        if (!name) continue;
        resolveTasks.push(async () => {
          const poi = await tryResolveForDay(name, 'shopping', slot.dateISO);
          if (poi) slot.shopping.push(poi);
        });
      }
      for (const r of restList) {
        const mealType = r?.meal === 'dinner' ? 'dinner' : 'lunch';
        const name = typeof r === 'string' ? r : r?.name;
        if (!name) continue;
        resolveTasks.push(async () => {
          const poi = await resolvePoiByName(city, name, 'restaurant', deps);
          if (poi) {
            const oh = deps.parseOpenTime(poi, slot.dateISO);
            if (oh.closedOnThisDate !== true) {
              const mealNode = cloneNode(poi, {
                _kind: 'restaurant',
                _mealFor: mealType === 'dinner' ? '晚餐' : '午餐',
                typecode: poi.typecode || '050100',
              });
              if (mealType === 'lunch' && !slot.lunch) slot.lunch = mealNode;
              if (mealType === 'dinner' && !slot.dinner) slot.dinner = mealNode;
            }
          }
        });
      }
    }
    // 控制小并发（借助 amapProxy 内部串行限频队列）
    await Promise.all(resolveTasks.map((fn) => fn()));
    // 同日午/晚餐去重（避免同一品牌分店如两家「阿嬷手作」在一天内重复出现）
    for (const slot of daySlots) {
      if (slot.lunch && slot.dinner) {
        if (slot.lunch.id === slot.dinner.id || (brandKey(slot.lunch.name) && brandKey(slot.lunch.name) === brandKey(slot.dinner.name))) {
          slot.dinner = null;
        }
      }
    }
    for (const c of closedReplaced) {
      warnings.push(`「${c.name}」在 ${c.dateISO} 当天闭馆，已自动替换为其他开放点位`);
    }
  }

  // 把必去点确保纳入 daySlots（若 LLM 未覆盖到）
  const placedIds = new Set(
    daySlots.flatMap((d) => [...d.attractions, ...d.shopping]).map((p) => p.id)
  );
  const missingMust = mustList.filter((m) => !placedIds.has(m.id));

  // 若 LLM 未启用或落盘游玩点不足，用高德规则聚类补充
  const currentPlayCount = daySlots.reduce((s, d) => s + d.attractions.length + d.shopping.length, 0);
  if (!llmPlan || currentPlayCount < days) {
    const needPool = [...missingMust, ...availablePool].filter((p) => !placedIds.has(p.id));
    if (needPool.length) {
      const grouped = deps.clusterByDay(needPool.slice(0, Math.max(totalPlayNeed, days * 2)), days, perDayNeed);
      for (let i = 0; i < days; i++) {
        const slot = daySlots[i];
        const extras = grouped[i] || [];
        for (const p of extras) {
          if (placedIds.has(p.id)) continue;
          const oh = deps.parseOpenTime(p, slot.dateISO);
          if (!p._must && oh.closedOnThisDate === true) continue;
          placedIds.add(p.id);
          if (p._kind === 'shopping') slot.shopping.push(p);
          else slot.attractions.push(p);
        }
      }
    }
  } else if (missingMust.length) {
    // 把 LLM 遗漏的必去点插到非末日（或点数最少天）
    for (const m of missingMust) {
      let targetIdx = 0;
      for (let i = 1; i < Math.max(1, days - 1); i++) {
        if (daySlots[i].attractions.length < daySlots[targetIdx].attractions.length) targetIdx = i;
      }
      daySlots[targetIdx].attractions.unshift(m);
      placedIds.add(m.id);
    }
  }

  // 把未排入的高德剩余高分点留作备选池
  const overflowPool = availablePool.filter((p) => !placedIds.has(p.id)).slice(0, 12);

  // 标记用户显式必去点与过夜锚点
  const mustIds = new Set(mustList.map((m) => m.id));
  for (const d of daySlots) {
    for (const p of [...d.attractions, ...d.shopping]) {
      if (mustIds.has(p.id)) p._must = true;
    }
  }

  return {
    source,
    daySlots,
    mustIds,
    overflowPool,
    overnightAnchors: hints.overnightAnchors || [],
    usedLlm: Boolean(llmPlan),
  };
}

// ===========================================================================
// Stage 2：规划算法决定连接顺序（引力锚 + 2-opt + 吃住嵌入 + 同城连住）
// ===========================================================================
export async function stage2OrderStayPoints(stage1, ctx, deps) {
  const { city, days, party, budget, fromCity, intercityVehicle, roundTrip, warnings } = ctx;
  const { daySlots, overnightAnchors, overflowPool } = stage1;

  // 预解析用户跨城枢纽坐标，仅作为「空间排序方向引力锚」（真正注入点位在 Stage 3）
  let hubAnchors = null;
  if (fromCity && !isSameCity(fromCity, city)) {
    hubAnchors = await deps.buildIntercityPrefix(fromCity, city, intercityVehicle, warnings);
  }

  const isOvernightPoi = (p) =>
    overnightAnchors.some((kw) => String(p?.name || '').includes(kw));
  const isFullAnchor = (p) => Boolean(p?._isFullDay) || deps.isFullDayAnchor(p);

  // 全天主题乐园/过夜锚点日调度：绝不落在返程日；若距到达枢纽 ≤25km 可放首日，否则优先放中间完整日
  if (days >= 2) {
    const fullIdx = daySlots.findIndex((d) => [...d.attractions, ...d.shopping].some((p) => isFullAnchor(p) || isOvernightPoi(p)));
    if (fullIdx >= 0) {
      const anchorPoi = [...daySlots[fullIdx].attractions, ...daySlots[fullIdx].shopping]
        .find((p) => isFullAnchor(p) || isOvernightPoi(p));
      const targetIdx = hubAnchors?.arrPoi && anchorPoi && deps.haversineKm(hubAnchors.arrPoi, anchorPoi) <= 25
        ? 0
        : (days >= 3 ? 1 : 0);
      if (fullIdx === days - 1 || (fullIdx !== targetIdx && hubAnchors?.arrPoi && anchorPoi && deps.haversineKm(hubAnchors.arrPoi, anchorPoi) <= 25)) {
        const tmp = daySlots[targetIdx];
        daySlots[targetIdx] = daySlots[fullIdx];
        daySlots[fullIdx] = tmp;
      }
    }
  }

  const orderedDays = [];
  const suggestions = [];
  let prevHotel = null;
  let prevHotelCands = null;
  let prevHotelWasOvernightAnchor = false;

  for (let i = 0; i < days; i++) {
    const slot = daySlots[i];
    const isLastDay = i === days - 1;
    const dateISO = deps.addDays(ctx.startDate, i);
    let playShop = [...slot.attractions, ...slot.shopping];

    // 全天大景点隔离：当天含迪士尼/环球影城等全天锚点时，不与其他全天锚点叠加，最多保留 1 个 3.5km 内紧邻配套
    const fullAnchor = playShop.find((p) => isFullAnchor(p));
    if (fullAnchor) {
      const kept = [];
      for (const p of playShop) {
        if (p.id === fullAnchor.id) {
          kept.unshift(p);
        } else if (!isFullAnchor(p) && deps.haversineKm(fullAnchor, p) <= 3.5 && kept.length < 2) {
          kept.push(p);
        } else if (!p._must) {
          suggestions.push({ name: p.name, city: p.city || city, address: p.address || '', lat: p.lat, lng: p.lng, rating: p.rating || null, reason: '全天乐园日已隔离远距离景点' });
        } else {
          // 必去点不丢，挪到下一天非末日或保留
          if (i + 1 < days && !(i + 1 === days - 1 && hubAnchors && roundTrip)) {
            daySlots[i + 1].attractions.push(p);
          } else {
            kept.push(p);
          }
        }
      }
      playShop = kept;
    }

    // 首尾引力锚：Day 0 头锚=到达枢纽，其余=昨晚酒店；末日尾锚=返程枢纽
    const headAnchor = i === 0 && hubAnchors?.arrPoi ? hubAnchors.arrPoi : prevHotel;
    const tailAnchor = isLastDay && hubAnchors?.arrPoi && roundTrip ? hubAnchors.arrPoi : null;
    const orderedPlay = calcTourWithAnchors(playShop, headAnchor, tailAnchor, deps.haversineKm);

    // 若当天缺午/晚餐真实餐厅 POI，按当日核心坐标用高德补齐真实餐厅（严防同品牌重复）
    const centerRef = orderedPlay[0] || headAnchor || null;
    let lunch = slot.lunch;
    let dinner = slot.dinner;
    const isSameMeal = (a, b) => {
      if (!a || !b) return false;
      if (a.id && b.id && a.id === b.id) return true;
      const ka = brandKey(a.name);
      return Boolean(ka && ka === brandKey(b.name));
    };
    if (isSameMeal(lunch, dinner)) dinner = null;
    const usedMealBrands = new Set([lunch ? brandKey(lunch.name) : '', dinner ? brandKey(dinner.name) : ''].filter(Boolean));
    const allowLunch = !(i === 0 && hubAnchors && hubAnchors.arrMin + 45 > 14 * 60 + 30);
    const allowDinner = !(isLastDay && hubAnchors && roundTrip);
    if (allowLunch && !lunch && centerRef) {
      const found = await deps.findNearbyRestaurant(centerRef.lng, centerRef.lat, 12 * 60 + 30, dateISO);
      if (found && !usedMealBrands.has(brandKey(found.name))) {
        lunch = cloneNode(found, { _kind: 'restaurant', _mealFor: '午餐', typecode: '050100' });
        usedMealBrands.add(brandKey(found.name));
      }
    }
    if (allowDinner && !dinner && orderedPlay.length) {
      const tailRef = orderedPlay[orderedPlay.length - 1];
      const found = await deps.findNearbyRestaurant(tailRef.lng, tailRef.lat, 18 * 60 + 30, dateISO);
      if (found && !isSameMeal(lunch, found) && !usedMealBrands.has(brandKey(found.name))) {
        dinner = cloneNode(found, { _kind: 'restaurant', _mealFor: '晚餐', typecode: '050100' });
        usedMealBrands.add(brandKey(found.name));
      }
    }

    // 将吃（午/晚餐）自然嵌入玩/购序列
    const nodes = [];
    if (orderedPlay.length === 0) {
      if (lunch) nodes.push(lunch);
      if (dinner) nodes.push(dinner);
    } else if (fullAnchor) {
      // 全天乐园：主玩 → 晚餐（若允许）→ 小镇/配套
      nodes.push(orderedPlay[0]);
      if (orderedPlay.length > 1) nodes.push(...orderedPlay.slice(1));
      if (dinner) nodes.push(dinner);
    } else {
      const midIdx = orderedPlay.length === 1 ? 1 : Math.ceil(orderedPlay.length / 2);
      nodes.push(...orderedPlay.slice(0, midIdx));
      if (lunch) nodes.push(lunch);
      nodes.push(...orderedPlay.slice(midIdx));
      if (dinner) nodes.push(dinner);
    }

    // 记录昨晚酒店（用于次晨日初出发铰链节点，确保每天首尾闭合无悬空线）
    const dayStartHotel = prevHotel;
    let tonightHotel = null;

    // 为非末日匹配酒店（住）：过夜锚点 > LLM 推荐片区 > 同城连住 > 当晚+次晨加权重心
    if (!isLastDay) {
      const nextDayPlay = [...(daySlots[i + 1]?.attractions || []), ...(daySlots[i + 1]?.shopping || [])]
        .filter((p) => Number.isFinite(p.lat) && Number.isFinite(p.lng))
        .slice(0, 2);
      const overnightPoi = orderedPlay.find((p) => isOvernightPoi(p)) || fullAnchor || null;
      const travelOrigin = nodes.length ? nodes[nodes.length - 1] : prevHotel;

      const canReusePrev =
        !overnightPoi &&
        !prevHotelWasOvernightAnchor &&
        prevHotel &&
        travelOrigin &&
        deps.haversineKm(prevHotel, travelOrigin) <= 12 &&
        (!nextDayPlay.length || deps.haversineKm(prevHotel, nextDayPlay[0]) <= 12);

      if (canReusePrev) {
        const hotelNode = cloneNode(prevHotel, {
          _kind: 'hotel',
          typecode: '100100',
          _boundaryRole: 'nightStay',
          _stayNote: '连住',
          _hotelCandidates: prevHotelCands,
        });
        nodes.push(hotelNode);
        tonightHotel = prevHotel;
        warnings.push(`第${i + 1}晚住宿：继续连住「${prevHotel.name}」（免搬行李）`);
      } else {
        const anchors = [];
        if (overnightPoi) {
          anchors.push({ poi: overnightPoi, w: 1.0 });
        } else {
          if (slot.hotelArea?.keyword) {
            const areaPoi = await resolvePoiByName(city, slot.hotelArea.keyword, 'attraction', deps);
            if (areaPoi) anchors.push({ poi: areaPoi, w: 0.7 });
          }
          if (travelOrigin) anchors.push({ poi: travelOrigin, w: nextDayPlay.length ? 0.35 : 0.9 });
          for (const np of nextDayPlay) anchors.push({ poi: np, w: 0.55 });
        }
        if (anchors.length) {
          const cands = await deps.findHotels(anchors, budget, party);
          if (cands.length) {
            const best = cands[0];
            const hotelCandidates = cands.map((cd) => ({
              name: cd.poi.name,
              address: cd.poi.address,
              latitude: cd.poi.lat,
              longitude: cd.poi.lng,
              rating: cd.poi.rating || null,
              cost: cd.poi.cost || null,
              reason: cd.reason,
            }));
            const hotelNode = cloneNode(best.poi, {
              _kind: 'hotel',
              typecode: '100100',
              _boundaryRole: 'nightStay',
              _stayNote: overnightPoi ? `就近「${overnightPoi.name}」过夜` : (slot.hotelArea?.reason || null),
              _hotelCandidates: hotelCandidates,
            });
            nodes.push(hotelNode);
            prevHotel = best.poi;
            prevHotelCands = hotelCandidates;
            prevHotelWasOvernightAnchor = Boolean(overnightPoi);
            tonightHotel = best.poi;
            const partyNote = party.children > 0 ? `${party.adults}大${party.children}小` : `${party.adults}人`;
            const roomNote = party.roomType ? `·${ROOM_TYPE_LABEL[party.roomType]}` : '';
            warnings.push(`第${i + 1}晚住宿：${best.poi.name}（${best.reason}｜${partyNote}·${party.rooms}间${roomNote}，房型库存请预订时确认）${cands.length > 1 ? `，另有${cands.length - 1}个候选可在行程中切换` : ''}`);
          } else {
            warnings.push(`第${i + 1}晚未找到合适酒店，请自行预订`);
          }
        }
      }
    }

    // 宿泊铰链：第 2..N 天头部显式插入「昨晚酒店 · 晨起/退房出发」镜像节点（stay=0，不参与订房与计费）
    if (i >= 1 && dayStartHotel) {
      const sameAsTonight = tonightHotel && (tonightHotel.id === dayStartHotel.id || normKey(tonightHotel.name) === normKey(dayStartHotel.name));
      const morningHotelNode = cloneNode(dayStartHotel, {
        _kind: 'hotel',
        typecode: '100100',
        _boundaryRole: 'dayStart',
        isAutoAdded: true,
        _stayOverride: 0,
        _stayNote: sameAsTonight ? '晨起出发（续住）' : '退房出发',
        _hotelCandidates: null,
      });
      nodes.unshift(morningHotelNode);
    }

    orderedDays.push({ dayIndex: i, dateISO, theme: slot.theme, nodes });
  }

  for (const p of overflowPool.slice(0, 6)) {
    suggestions.push({
      name: p.name,
      city: p.city || city,
      address: p.address || '',
      lat: p.lat,
      lng: p.lng,
      rating: p.rating || null,
      reason: '同城高分备选',
    });
  }

  return { orderedDays, hubAnchors, suggestions };
}

// ===========================================================================
// Stage 3：按用户选择注入第五类点（交通枢纽：机场/火车站/汽车站/港口/租车/服务区）
// ===========================================================================
export async function stage3InjectTransportHubs(stage2, ctx, deps) {
  const { city, fromCity, tripMode, intercityVehicle, roundTrip, warnings } = ctx;
  const { orderedDays, hubAnchors } = stage2;
  const driveMode = tripMode === 'pureDrive' || tripMode === 'transitPlusRental';
  const conf = deps.VEHICLE_CONF[intercityVehicle] || deps.VEHICLE_CONF.highSpeedTrain;

  const daysWithHubs = orderedDays.map((d) => ({ ...d, nodes: d.nodes.slice() }));

  // 3a. 跨城去程枢纽成对注入 Day 1 头部
  if (hubAnchors) {
    const depHubNode = {
      ...hubAnchors.depPoi,
      _kind: 'transport',
      _isHub: true,
      _hubRole: 'outbound_dep',
      _intercityEdge: null,
      isAutoAdded: true,
      _stayOverride: conf.prep,
    };
    const arrHubNode = {
      ...hubAnchors.arrPoi,
      _kind: 'transport',
      _isHub: true,
      _hubRole: 'outbound_arr',
      _intercityEdge: {
        type: intercityVehicle,
        scope: 'intercity',
        flightNumber: hubAnchors.arrHub?.transport?.flightNumber || null,
        departureTime: hubAnchors.arrHub?.transport?.departureTime || deps.fmt(hubAnchors.depMin),
        arrivalTime: hubAnchors.arrHub?.transport?.arrivalTime || deps.fmt(hubAnchors.arrMin),
        durationMinutes: hubAnchors.dur || Math.max(45, hubAnchors.arrMin - hubAnchors.depMin),
        price: hubAnchors.arrHub?.transport?.price ?? null,
        routeSummary: `${cleanCity(fromCity)} → ${cleanCity(city)} · 约${Math.round(hubAnchors.distKm)}km`,
      },
      isAutoAdded: true,
      _stayOverride: 45,
      _fixedArrivalMin: hubAnchors.arrMin,
      _fixedDepMin: hubAnchors.depMin,
    };

    const headNodes = [depHubNode, arrHubNode];

    // 3b. 落地租车：在到达枢纽之后注入取车点（hubKind: 'rental'）
    if (tripMode === 'transitPlusRental') {
      const rental = await deps.findRentalHub(city, hubAnchors.arrPoi);
      if (rental) {
        headNodes.push({
          ...rental,
          typecode: 'rental',
          _kind: 'transport',
          _isHub: true,
          _hubRole: 'rental_pickup',
          isAutoAdded: true,
          _stayOverride: 30,
        });
        warnings.push(`已插入取车点「${rental.name}」，取车后同城均按自驾计算`);
      } else {
        warnings.push('未找到合适租车点，请到达后自行安排取车');
      }
    }

    daysWithHubs[0].nodes = [...headNodes, ...daysWithHubs[0].nodes];

    // 3c. 往返返程枢纽对称注入最后一天尾部
    if (roundTrip && daysWithHubs.length > 0) {
      const lastDay = daysWithHubs[daysWithHubs.length - 1];
      const flightDur = hubAnchors.dur || Math.max(45, Math.round((hubAnchors.distKm / conf.speedKmh) * 60 + (intercityVehicle === 'flight' ? 50 : 20)));
      lastDay.nodes.push(
        {
          ...hubAnchors.arrPoi,
          _kind: 'transport',
          _isHub: true,
          _hubRole: 'return_dep',
          isAutoAdded: true,
          _stayOverride: conf.prep,
        },
        {
          ...hubAnchors.depPoi,
          _kind: 'transport',
          _isHub: true,
          _hubRole: 'return_arr',
          _intercityEdge: {
            type: intercityVehicle,
            scope: 'intercity',
            flightNumber: null,
            durationMinutes: flightDur,
            price: null,
            routeSummary: `${cleanCity(city)} → ${cleanCity(fromCity)} · 约${Math.round(hubAnchors.distKm)}km`,
          },
          isAutoAdded: true,
          _stayOverride: 30,
        }
      );
    }
  } else if (tripMode === 'transitPlusRental' && daysWithHubs[0]?.nodes?.length) {
    const rental = await deps.findRentalHub(city, daysWithHubs[0].nodes[0]);
    if (rental) {
      daysWithHubs[0].nodes.unshift({
        ...rental,
        typecode: 'rental',
        _kind: 'transport',
        _isHub: true,
        _hubRole: 'rental_pickup',
        isAutoAdded: true,
        _stayOverride: 30,
      });
      warnings.push(`已插入取车点「${rental.name}」，取车后同城均按自驾计算`);
    }
  }

  // 3d. 长途自驾段（>200km）自动注入服务区休息点
  if (driveMode) {
    for (const d of daysWithHubs) {
      const expanded = [];
      for (let i = 0; i < d.nodes.length; i++) {
        const cur = d.nodes[i];
        if (i > 0) {
          const prev = d.nodes[i - 1];
          const isIntercityPair = cur._intercityEdge?.scope === 'intercity';
          if (!isIntercityPair && Number.isFinite(prev.lat) && Number.isFinite(cur.lat) && deps.haversineKm(prev, cur) > 200) {
            const rest = await deps.findRestStop(prev, cur);
            if (rest) {
              expanded.push({ ...rest, _kind: 'transport', _isHub: true, isAutoAdded: true, _stayOverride: 20 });
              warnings.push(`第${d.dayIndex + 1}天长距离自驾，已在中途插入「${rest.name}」休息20分钟`);
            }
          }
        }
        expanded.push(cur);
      }
      d.nodes = expanded;
    }
  }

  // 3e. 首尾广义住宿原点（家/出发地）闭环：Day 1 头部启程 + 往返末日尾部回家
  let homeOrigin = null;
  if (ctx.homeLocation && Number.isFinite(Number(ctx.homeLocation.latitude)) && Number.isFinite(Number(ctx.homeLocation.longitude))) {
    const hc = cleanCity(ctx.homeLocation.city || fromCity || city);
    homeOrigin = {
      id: 'home_origin',
      name: ctx.homeLocation.name || `${hc}出发地`,
      address: ctx.homeLocation.address || '',
      lat: Number(ctx.homeLocation.latitude),
      lng: Number(ctx.homeLocation.longitude),
      city: ctx.homeLocation.city || hc,
      cost: null,
    };
  } else if (hubAnchors?.originGeo && Number.isFinite(hubAnchors.originGeo.lat) && Number.isFinite(hubAnchors.originGeo.lng)) {
    const fc = cleanCity(fromCity);
    homeOrigin = {
      id: 'home_origin',
      name: `${fc}出发地`,
      address: `${fc}市区`,
      lat: hubAnchors.originGeo.lat,
      lng: hubAnchors.originGeo.lng,
      city: fc,
      cost: null,
    };
  }
  if (homeOrigin && daysWithHubs.length > 0) {
    daysWithHubs[0].nodes.unshift({
      ...homeOrigin,
      _kind: 'home',
      typecode: 'home',
      _boundaryRole: 'dayStart',
      isAutoAdded: true,
      _stayOverride: 0,
      _stayNote: '从出发地启程',
    });
    if (roundTrip) {
      daysWithHubs[daysWithHubs.length - 1].nodes.push({
        ...homeOrigin,
        id: 'home_return',
        _kind: 'home',
        typecode: 'home',
        _boundaryRole: 'tripEnd',
        isAutoAdded: true,
        _stayOverride: 0,
        _stayNote: '回到出发地',
      });
    }
  }

  return { daysWithHubs, hubAnchors, suggestions: stage2.suggestions };
}

// ===========================================================================
// Stage 4：按游玩宽松度伸缩停留时长，组合出柔性停留点链
// ===========================================================================
export function stage4ElasticPaceChain(stage3, ctx, deps) {
  const { pace, city, warnings } = ctx;
  const paceCfg = PACE_CONFIG[pace] || PACE_CONFIG.normal;
  const { daysWithHubs, hubAnchors, suggestions } = stage3;

  const elasticDays = daysWithHubs.map((d) => {
    const isFirst = d.dayIndex === 0;
    const isLast = d.dayIndex === daysWithHubs.length - 1;
    const hasReturnHub = isLast && d.nodes.some((n) => n._hubRole === 'return_dep');
    const nodes = d.nodes.map((n) => {
      let stay;
      if (n._boundaryRole === 'dayStart' || n._boundaryRole === 'tripEnd' || n._stayOverride === 0) {
        return { ...n, _stayMinutes: 0 };
      } else if (Number.isFinite(n._stayOverride)) {
        stay = n._stayOverride;
      } else if (isHotelNode(n)) {
        stay = 600;
      } else if (isMealNode(n)) {
        stay = springStayMinutes({ typecode: n.typecode || '050100', name: n.name, type: 'restaurant' }, pace);
      } else {
        const arch = classifyPoiArchetype(n);
        if (arch.id === 'quickDrinkSnack' || arch.id === 'landmarkSpot') {
          stay = springStayMinutes(n, pace);
        } else {
          const rawStay = Math.round((deps.baseStay({ typecode: n.typecode || '', name: n.name }) * paceCfg.stayFactor) / 15) * 15;
          // 全天大型主题乐园本身已按 6 小时基准设定，避免再乘轻松系数 1.2 膨胀到 7.25h 挤爆晚餐与紧邻小镇
          stay = (deps.isFullDayAnchor(n) || n._isFullDay) ? Math.min(360, rawStay) : rawStay;
        }
      }
      return { ...n, _stayMinutes: Math.max(15, stay) };
    });

    // 确定当日软上限（含枢纽的返程日预留傍晚赴场窗；含全天主题乐园如迪士尼的当日放宽至 21:45 以容纳烟花与小镇晚餐）
    let startClock = paceCfg.startClock;
    if (isFirst && hubAnchors) {
      startClock = hubAnchors.arrMin + 45;
    }
    const hasFullDayPark = nodes.some((n) => deps.isFullDayAnchor(n) || n._isFullDay);
    const returnDepNode = nodes.find((n) => n._hubRole === 'return_dep');
    const endLimit = hasReturnHub
      ? (21 * 60 - (returnDepNode?._stayMinutes || 60) - 60) // 预留值机 + 60m 去枢纽时间窗
      : (hasFullDayPark ? Math.max(paceCfg.dayEndLimit, 21 * 60 + 45) : paceCfg.dayEndLimit);

    // 粗算柔性总时长（真实路网由 Stage 5 精准替换），超载时仅裁剪非必去玩/购点
    // （紧邻全天乐园的步行配套如「迪士尼小镇」仅按 10 分钟接驳计）
    const estimateTotal = (arr) => {
      const body = arr.filter((n) => !isHomeNode(n) && !isHubNode(n) && !isHotelNode(n));
      let t = startClock;
      for (let i = 0; i < body.length; i++) {
        if (i > 0) t += (hasFullDayPark ? 10 : 25) + paceCfg.bufferMin;
        t += body[i]._stayMinutes;
      }
      return t;
    };

    const maxPlayCount = hasReturnHub
      ? Math.max(1, Math.min(paceCfg.dayPlayCap, 2))
      : paceCfg.dayPlayCap;

    while (nodes.length > 0) {
      const playIndices = [];
      nodes.forEach((n, idx) => {
        if (isPlayOrShopNode(n)) playIndices.push(idx);
      });
      const overCap = playIndices.length > maxPlayCount && playIndices.some((idx) => !nodes[idx]._must);
      const overTime = estimateTotal(nodes) > endLimit && playIndices.length > 1;
      if (!overCap && !overTime) break;

      // 反向寻找优先级最低的可裁点（保护：枢纽 / 酒店 / 必去点 / 全天主锚 / 餐厅）
      const removable = playIndices
        .reverse()
        .find((idx) => !nodes[idx]._must && !deps.isFullDayAnchor(nodes[idx]) && !nodes[idx]._isFullDay);
      if (removable == null) break;
      const [removed] = nodes.splice(removable, 1);
      suggestions.push({
        name: removed.name,
        city: removed.city || city,
        address: removed.address || '',
        lat: removed.lat,
        lng: removed.lng,
        rating: removed.rating || null,
        reason: hasReturnHub ? '返程日预留赴枢纽时间' : `按「${paceCfg.label}」节奏柔性收紧`,
      });
      warnings.push(`第${d.dayIndex + 1}天按「${paceCfg.label}」节奏收紧，暂将「${removed.name}」移入备选（可一键加回）`);
    }

    return { ...d, nodes, startClock, hasReturnHub };
  });

  return { elasticDays, suggestions, hubAnchors };
}

// ===========================================================================
// Stage 5：相邻两点逐对请求高德实时路径 API，填充「线」详情与精确时刻链
// ===========================================================================
async function hydrateSingleDay(day, { prevDayHotel, city, fromCity, driveMode, paceCfg, homeLocation, warnings }, deps) {
  const mode = driveMode ? 'drive' : 'transit';
  const nodes = day.nodes.slice();
  const locations = [];
  let clock = day.startClock;
  let prevGeo = day.dayIndex === 0 ? (homeLocation && Number.isFinite(homeLocation.latitude) && Number.isFinite(homeLocation.longitude) ? { lng: homeLocation.longitude, lat: homeLocation.latitude, city: homeLocation.city || '' } : null) : prevDayHotel;
  let cachedFirstEdge = null;

  for (let i = 0; i < nodes.length; i++) {
    const node = nodes[i];
    const isBoundaryZero = node._boundaryRole === 'dayStart' || node._boundaryRole === 'tripEnd';
    const stay = isBoundaryZero ? 0 : (node._stayMinutes || 90);
    const isIntercityArr = node._intercityEdge?.scope === 'intercity';
    const isOutboundDep = node._hubRole === 'outbound_dep';
    const isReturnDep = node._hubRole === 'return_dep';

    // 日初起点锚（家出发地 / 昨晚酒店晨起或退房出发）：stay=0、transport=null，彻底消灭无头悬空线
    if (i === 0 && node._boundaryRole === 'dayStart') {
      let startMin = day.dayIndex === 0 ? day.startClock : paceCfg.startClock;
      if (nodes[1]?._hubRole === 'outbound_dep' && nodes[2]?._fixedDepMin != null) {
        const hubStay = nodes[1]._stayMinutes || 60;
        const targetHubArr = nodes[2]._fixedDepMin - hubStay;
        if (Number.isFinite(node.lng) && Number.isFinite(node.lat) && Number.isFinite(nodes[1].lng) && Number.isFinite(nodes[1].lat)) {
          cachedFirstEdge = await deps.segmentMinutes(node, nodes[1], node.city || fromCity || city, driveMode ? 'drive' : 'transit');
        }
        const edgeDur = cachedFirstEdge ? cachedFirstEdge.minutes : 45;
        // 早班机倒推家门出发时刻保底 04:00，避免跨前一日出现负数绕回
        startMin = Math.max(240, targetHubArr - edgeDur);
        if (cachedFirstEdge) {
          cachedFirstEdge.departureTime = deps.fmt(startMin);
          cachedFirstEdge.arrivalTime = deps.fmt(startMin + edgeDur);
        }
      }
      const loc = deps.toLocation(node, startMin, 0, null, {
        openHours: deps.emptyOpenHours('not_parsed'),
        boundaryRole: 'dayStart',
      });
      if (node.isAutoAdded) loc.isAutoAdded = true;
      if (node._stayNote) loc.stayNote = node._stayNote;
      locations.push(loc);
      clock = startMin;
      prevGeo = node;
      continue;
    }

    if (isIntercityArr) {
      // 跨城大交通边：由前一个枢纽节点离开时刻精确衔接
      const prevLoc = locations[locations.length - 1];
      const depMin = node._fixedDepMin ?? (prevLoc ? deps.toMin(prevLoc.leaveTime) : clock);
      const dur = node._intercityEdge.durationMinutes || 120;
      const arrMin = node._fixedArrivalMin ?? (depMin + dur);
      const loc = deps.toLocation(node, arrMin, stay, null, {
        openHours: deps.emptyOpenHours('not_parsed'),
      });
      loc.isAutoAdded = true;
      loc.transportMinutes = dur;
      loc.transportMode = node._intercityEdge.type;
      loc.transport = {
        ...node._intercityEdge,
        departureTime: node._intercityEdge.departureTime || deps.fmt(depMin),
        arrivalTime: node._intercityEdge.arrivalTime || deps.fmt(arrMin),
        durationMinutes: dur,
      };
      locations.push(loc);
      clock = arrMin + stay;
      prevGeo = node;
      continue;
    }

    // 所有非跨城相邻点对 → 实时调用高德路径 API（零写死假交通时间）
    let travel = null;
    if (i === 1 && isOutboundDep && cachedFirstEdge) {
      travel = cachedFirstEdge;
      const edgeDur = travel.minutes;
      const prevLoc = locations[locations.length - 1];
      const depMin = prevLoc ? clock : (nodes[i + 1]?._fixedDepMin != null ? nodes[i + 1]._fixedDepMin - stay - edgeDur : clock);
      travel.departureTime = deps.fmt(depMin);
      travel.arrivalTime = deps.fmt(depMin + edgeDur);
      clock = depMin + edgeDur;
    } else if (prevGeo && Number.isFinite(prevGeo.lng) && Number.isFinite(prevGeo.lat) && Number.isFinite(node.lng) && Number.isFinite(node.lat)) {
      const segMode = (isOutboundDep || isReturnDep || node._boundaryRole === 'tripEnd') ? (driveMode ? 'drive' : 'transit') : mode;
      travel = await deps.segmentMinutes(prevGeo, node, node.city || city, segMode);
      if (travel && isOutboundDep && locations.length === 0) {
        // 兼容无家起点节点时的倒推
        const targetArr = nodes[i + 1]?._fixedDepMin != null ? nodes[i + 1]._fixedDepMin - stay : clock;
        travel.departureTime = deps.fmt(targetArr - travel.minutes);
        travel.arrivalTime = deps.fmt(targetArr);
        clock = targetArr;
      } else if (travel) {
        const depTime = locations.length > 0 ? clock : (day.dayIndex > 0 && prevDayHotel ? paceCfg.startClock : clock);
        travel.departureTime = deps.fmt(depTime);
        travel.arrivalTime = deps.fmt(depTime + travel.minutes);
        // 零缝隙公理：下一站到达 === 本段线的离开（弹性时间已在 Stage 4 计入停留时长，不制造悬空空白）
        clock = depTime + travel.minutes;
      }
    } else if (isOutboundDep && nodes[i + 1]?._fixedDepMin != null) {
      clock = nodes[i + 1]._fixedDepMin - stay;
    }

    let arrival = clock;
    // 营业时间按当日日期感知解析，早到 ≤ 45m 吸收进前序点（严守零缝隙恒等式），晚到略超则柔性压缩停留
    const skipHours = isHubNode(node) || isHotelNode(node) || isHomeNode(node) || isBoundaryZero;
    const openHours = node._openHours || (skipHours
      ? deps.emptyOpenHours('not_parsed')
      : deps.parseOpenTime(node, day.dateISO));
    let actualStay = stay;
    // 出发枢纽充当固定班次前的弹性蓄水池：确保 departureHub.leaveTime === outboundArr.transport.departureTime
    if (isOutboundDep && nodes[i + 1]?._fixedDepMin != null) {
      const fixedDep = nodes[i + 1]._fixedDepMin;
      if (fixedDep >= arrival) {
        actualStay = fixedDep - arrival;
      }
    }
    if (!skipHours) {
      const openMin = deps.toMin(openHours.open);
      const closeMin = deps.toMin(openHours.close);
      if (openMin !== null && arrival < openMin && openMin - arrival <= 45) {
        const waitMin = openMin - arrival;
        const prevLoc = locations.length > 0 ? locations[locations.length - 1] : null;
        if (prevLoc) {
          const prevArrMin = deps.toMin(prevLoc.arrivalTime);
          const prevLeaveMin = deps.toMin(prevLoc.leaveTime);
          if (prevArrMin !== null && prevLeaveMin !== null) {
            if (prevLoc.boundaryRole === 'dayStart') {
              const newPrevStart = prevArrMin + waitMin;
              prevLoc.arrivalTime = deps.fmt(newPrevStart);
              prevLoc.leaveTime = deps.fmt(newPrevStart);
              if (travel) {
                travel.departureTime = deps.fmt(newPrevStart);
                travel.arrivalTime = deps.fmt(newPrevStart + travel.minutes);
                arrival = newPrevStart + travel.minutes;
              } else {
                arrival = openMin;
              }
            } else {
              const newPrevLeave = prevLeaveMin + waitMin;
              prevLoc.stayMinutes = (prevLoc.stayMinutes ?? 0) + waitMin;
              prevLoc.leaveTime = deps.fmt(newPrevLeave);
              if (travel) {
                travel.departureTime = deps.fmt(newPrevLeave);
                travel.arrivalTime = deps.fmt(newPrevLeave + travel.minutes);
                arrival = newPrevLeave + travel.minutes;
              } else {
                arrival = openMin;
              }
            }
          }
        } else {
          arrival = openMin;
          if (travel) {
            travel.departureTime = deps.fmt(openMin - travel.minutes);
            travel.arrivalTime = deps.fmt(openMin);
          }
        }
      }
      if (closeMin !== null && arrival + actualStay > closeMin) {
        if (closeMin - arrival >= 45) {
          actualStay = Math.max(45, closeMin - arrival - 10);
          warnings.push(`第${day.dayIndex + 1}天「${node.name}」打烊较早，建议停留已柔性调整为${actualStay}分钟`);
        } else {
          warnings.push(`第${day.dayIndex + 1}天「${node.name}」按当前时段接近打烊(${openHours.close})，建议提前游览或调换顺序`);
        }
      }
    }

    const loc = deps.toLocation(node, arrival, actualStay, travel, {
      isMeal: node._mealFor || null,
      must: Boolean(node._must),
      openHours,
      boundaryRole: node._boundaryRole || null,
    });
    if (node.isAutoAdded) loc.isAutoAdded = true;
    if (node._stayNote) loc.stayNote = node._stayNote;
    if (node._hotelCandidates) loc.hotelCandidates = node._hotelCandidates;
    locations.push(loc);
    clock = arrival + actualStay;
    prevGeo = node;
  }

  return { date: day.dateISO, dayNumber: day.dayIndex + 1, theme: day.theme || null, locations, finalClock: clock };
}

export async function stage5HydrateEdgesWithAmap(stage4, ctx, deps) {
  const { city, fromCity, tripMode, pace, homeLocation, warnings } = ctx;
  const paceCfg = PACE_CONFIG[pace] || PACE_CONFIG.normal;
  const driveMode = tripMode === 'pureDrive' || tripMode === 'transitPlusRental';
  const { elasticDays, suggestions } = stage4;

  const dayResults = [];
  let prevDayHotel = null;

  for (const day of elasticDays) {
    let hydrated = await hydrateSingleDay(
      day,
      { prevDayHotel, city, fromCity, driveMode, paceCfg, homeLocation, warnings },
      deps
    );

    // 真实路网耗时若把某天撑到过晚（不含夜宿酒店 600m 睡眠时长！），自动弹出 1 个非必去点并重算该天
    const lastActive = [...hydrated.locations].reverse().find((l) => l.type !== 'hotel' && l.type !== 'home' && l.transport?.scope !== 'intercity');
    const lastActiveEnd = lastActive ? deps.toMin(lastActive.leaveTime) : null;
    const tailLoc = hydrated.locations[hydrated.locations.length - 1];
    const isNightStayTail = tailLoc && tailLoc.type === 'hotel' && tailLoc.boundaryRole !== 'dayStart';
    const rawEndClock = isNightStayTail ? (hydrated.finalClock - 600) : hydrated.finalClock;
    const hasFullDayPark = day.nodes.some((n) => deps.isFullDayAnchor(n) || n._isFullDay);
    const overflowLimit = day.hasReturnHub
      ? 24 * 60 + 30
      : (hasFullDayPark ? 23 * 60 : 22 * 60 + 30);
    const effectiveEnd = Math.max(rawEndClock, lastActiveEnd ?? 0);
    if (effectiveEnd > overflowLimit) {
      const remIdx = [...day.nodes]
        .map((n, idx) => ({ n, idx }))
        .reverse()
        .find(({ n }) => isPlayOrShopNode(n) && !n._must && !deps.isFullDayAnchor(n) && !n._isFullDay)?.idx;
      if (remIdx != null && day.nodes.filter(isPlayOrShopNode).length > 1) {
        const [removed] = day.nodes.splice(remIdx, 1);
        suggestions.push({
          name: removed.name,
          city: removed.city || city,
          address: removed.address || '',
          lat: removed.lat,
          lng: removed.lng,
          rating: removed.rating || null,
          reason: '实时路网耗时较长，已自动腾出时间',
        });
        warnings.push(`第${day.dayIndex + 1}天实时路网耗时偏长，已将「${removed.name}」移入备选（可手动加回）`);
        hydrated = await hydrateSingleDay(
          day,
          { prevDayHotel, city, fromCity, driveMode, paceCfg, homeLocation, warnings },
          deps
        );
      }
    }

    // 记录当晚入住酒店节点（排除次晨 dayStart 镜像）供下一天首段线实时算路衔接
    for (let i = hydrated.locations.length - 1; i >= 0; i--) {
      const l = hydrated.locations[i];
      if (l.type === 'hotel' && l.boundaryRole !== 'dayStart' && Number.isFinite(l.longitude) && Number.isFinite(l.latitude)) {
        prevDayHotel = { lng: l.longitude, lat: l.latitude, city: l.city || city, name: l.name };
        break;
      }
    }

    dayResults.push({
      date: hydrated.date,
      dayNumber: hydrated.dayNumber,
      ...(hydrated.theme ? { theme: hydrated.theme } : {}),
      locations: hydrated.locations,
    });
  }

  return { dayResults, suggestions };
}

// ===========================================================================
// 总入口：串行运行五段式流水线
// ===========================================================================
export async function runFiveStagePipeline(input, deps) {
  const city = String(input.city || '').trim();
  if (!city) { const e = new Error('请填写目的地城市'); e.status = 400; e.expose = true; throw e; }
  const days = Math.min(10, Math.max(1, parseInt(input.days, 10) || 3));
  const tripMode = ['pureDrive', 'pureTransit', 'transitPlusRental'].includes(input.tripMode) ? input.tripMode : 'pureTransit';
  const warnings = [];
  const description = String(input.description || '').trim();
  const hints = deps.extractHints(description);

  let pace = ['relaxed', 'normal', 'packed'].includes(input.pace) ? input.pace : 'normal';
  let interestKeys = (Array.isArray(input.interests) && input.interests.filter((k) => deps.INTERESTS[k]).length
    ? input.interests.filter((k) => deps.INTERESTS[k])
    : ['nature', 'culture']);
  for (const k of hints.interests) {
    if (!interestKeys.includes(k)) interestKeys.push(k);
  }
  if (hints.pace && hints.pace !== pace) {
    warnings.push(`根据你的描述，节奏已调整为「${PACE_CONFIG[hints.pace]?.label || hints.pace}」`);
    pace = hints.pace;
  }
  for (const n of hints.notes) warnings.push(n);

  const startDate = /^\d{4}-\d{2}-\d{2}$/.test(input.startDate || '')
    ? input.startDate
    : deps.addDays(new Date().toISOString().slice(0, 10), 14);

  const rawMust = [
    ...(Array.isArray(input.mustVisit) ? input.mustVisit : []),
    ...(hints.implicitMust || []),
  ];
  const mustNames = [];
  for (const n of rawMust) {
    const kw = String(n || '').trim();
    if (kw && !mustNames.some((x) => x.includes(kw) || kw.includes(x))) mustNames.push(kw);
  }

  const party = {
    adults: Math.max(1, parseInt(input.adults, 10) || 2),
    children: Math.max(0, parseInt(input.children, 10) || 0),
    rooms: Math.max(1, parseInt(input.rooms, 10) || 1),
    roomType: ['twin', 'family', 'king'].includes(input.roomType) ? input.roomType : null,
  };
  const budget = ['economy', 'comfort', 'luxury'].includes(input.budget) ? input.budget : 'comfort';
  const fromCity = String(input.fromCity || input.originCity || '').trim();
  const roundTrip = input.roundTrip !== false;
  const intercityVehicle = ['flight', 'highSpeedTrain', 'train', 'bus', 'ship'].includes(input.intercityVehicle)
    ? input.intercityVehicle
    : 'highSpeedTrain';

  const ctx = {
    city,
    days,
    startDate,
    pace,
    tripMode,
    interestKeys,
    party,
    budget,
    description,
    mustNames,
    hints,
    fromCity,
    roundTrip,
    intercityVehicle,
    homeLocation: input.homeLocation || null,
    warnings,
  };

  // 执行五段式流水线
  const s1 = await stage1RecallFourCategories(ctx, deps);
  const s2 = await stage2OrderStayPoints(s1, ctx, deps);
  const s3 = await stage3InjectTransportHubs(s2, ctx, deps);
  const s4 = stage4ElasticPaceChain(s3, ctx, deps);
  const s5 = await stage5HydrateEdgesWithAmap(s4, ctx, deps);

  // 为跨城返程班次补一句清晰的摘要提示（反向查找避免单日往返误命中去程班次）
  if (s2.hubAnchors && roundTrip) {
    const lastDay = s5.dayResults[s5.dayResults.length - 1];
    const retArr = [...(lastDay?.locations || [])].reverse().find((l) => l.transport?.scope === 'intercity');
    if (retArr?.transport) {
      const conf = deps.VEHICLE_CONF[intercityVehicle] || deps.VEHICLE_CONF.highSpeedTrain;
      warnings.push(`返程跨城建议：${conf.emoji} ${cleanCity(city)} ${retArr.transport.departureTime} → ${cleanCity(fromCity)} ${retArr.transport.arrivalTime}（建议提前 ${conf.prep} 分钟到达枢纽）`);
    }
  }

  const totalPlaces = s5.dayResults.reduce(
    (sum, d) => sum + d.locations.filter((l) => l.type === 'attraction').length,
    0
  );

  return {
    trip: {
      name: `${cleanCity(city)}${days}日游`,
      startDate,
      endDate: deps.addDays(startDate, days - 1),
      tripMode,
      adults: party.adults,
      children: party.children,
      rooms: party.rooms,
      roomType: party.roomType,
      budget,
      days: s5.dayResults,
    },
    stats: {
      totalPlaces,
      days,
      source: s1.source,
      pace,
      tripMode,
      hints: hints.notes,
      fromCity: fromCity || null,
      roundTrip,
      suggestions: s5.suggestions,
      pipeline: ['recall_four_categories', 'order_stay_points', 'inject_transport_hubs', 'elastic_pace_chain', 'hydrate_edges_amap'],
    },
    warnings,
  };
}
