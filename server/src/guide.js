// 当地天气联动建议、周边吃喝玩乐实测榜与攻略经验提取服务
//
// 核心原则（对齐三铁律）：
//   1. 天气行动建议严格由真实 Open-Meteo 气象指标（WMO 天气码 / 最高最低温 / 降水概率 / 最大风速）
//      与当日真实站点类别确定性推导；超出 16 天预报窗口或无坐标时直接返回 null，绝不臆造天气。
//   2. 吃喝玩乐列表全部来自高德真实 POI（评分 / 人均参考价 / 地址 / 距离），带 30 分钟缓存省配额。
//   3. 经验贴士严格标注 source: 'fact'（高德/日历客观规则）或 'llm'（AI 经验归纳），透明可核对。
import { amapCall } from './amapProxy.js';
import { isLlmEnabled, llmChat } from './llm.js';
import { fetchJson, makeCache, makeRateLimit } from './util.js';

const guideCache = makeCache(30 * 60 * 1000);

const KNOWN_CITIES = [
  '北京', '上海', '广州', '深圳', '杭州', '成都', '重庆', '西安', '南京', '苏州',
  '武汉', '长沙', '厦门', '青岛', '威海', '烟台', '潍坊', '济南', '天津', '大连',
  '哈尔滨', '沈阳', '长春', '三亚', '海口', '昆明', '大理', '丽江', '香格里拉', '西双版纳',
  '桂林', '阳朔', '贵阳', '拉萨', '林芝', '乌鲁木齐', '喀什', '伊犁', '兰州', '敦煌',
  '西宁', '银川', '呼和浩特', '太原', '大同', '平遥', '洛阳', '开封', '郑州', '合肥',
  '黄山', '景德镇', '南昌', '福州', '泉州', '宁波', '舟山', '绍兴', '湖州', '嘉兴',
  '扬州', '无锡', '常州', '珠海', '佛山', '汕头', '潮州', '北海',
];

function isOutdoorStop(loc = {}) {
  const name = String(loc.name || '');
  if (/博物馆|美术馆|科技馆|纪念馆|展览馆|商场|购物中心|万象城|太古里/.test(name)) return false;
  if (loc.type === 'attraction') return true;
  return /公园|景区|山|湖|海|岛|古镇|古街|动物园|乐园|植物园|栈道|广场/.test(name);
}

/**
 * 纯函数：根据单日气象事实 + 当日站点推导可执行的穿衣/避雨/调序经验建议。
 */
export function deriveWeatherTips(weather, locations = []) {
  if (!weather || typeof weather !== 'object') return [];
  const tips = [];
  const code = Number(weather.code);
  const max = Number(weather.max);
  const min = Number(weather.min);
  const precip = Number(weather.precipProb ?? 0);
  const wind = Number(weather.windSpeed ?? 0);

  const outdoorNames = (Array.isArray(locations) ? locations : [])
    .filter(isOutdoorStop)
    .map((l) => l.name)
    .filter(Boolean);

  const isRainy = (code >= 51 && code <= 67) || (code >= 80 && code <= 82) || code >= 95 || precip >= 65;
  const isSnowy = (code >= 71 && code <= 77) || code === 85 || code === 86;

  if (code >= 95) {
    tips.push({
      level: 'warning',
      tag: '雷暴预警',
      text: outdoorNames.length
        ? `当日预报有雷阵雨，户外站点（${outdoorNames.slice(0, 3).join('、')}）建议调整至室内场馆或预留避雨备选`
        : '当日预报有雷阵雨，出行请备雨具并避开山地、水边等空旷户外区域',
      source: 'fact',
    });
  } else if (isRainy) {
    tips.push({
      level: 'reminder',
      tag: '雨天备选',
      text: outdoorNames.length
        ? `降水概率较高${precip > 0 ? `（${Math.round(precip)}%）` : ''}，游览「${outdoorNames.slice(0, 2).join('、')}」请随身带伞，可灵活与室内博物馆/商圈对调时段`
        : `当日有雨${precip > 0 ? `（降水概率 ${Math.round(precip)}%）` : ''}，建议携带雨具并预留稍充裕的打车/公交候车时间`,
      source: 'fact',
    });
  }

  if (isSnowy || (Number.isFinite(min) && min <= 0)) {
    tips.push({
      level: 'reminder',
      tag: '低温防滑',
      text: `最低温 ${Math.round(min)}°C${isSnowy ? ' 且有降雪' : ''}，建议穿戴防风保暖衣物与防滑鞋；自驾需留意早晚路面结冰`,
      source: 'fact',
    });
  } else if (Number.isFinite(max) && max >= 33) {
    tips.push({
      level: 'reminder',
      tag: '高温防晒',
      text: `最高温达 ${Math.round(max)}°C，正午 12:00-15:00 建议安排室内用餐、午休或展馆，注意补水防晒`,
      source: 'fact',
    });
  }

  if (Number.isFinite(max) && Number.isFinite(min) && max - min >= 11) {
    tips.push({
      level: 'info',
      tag: '昼夜温差',
      text: `全天温差 ${Math.round(max - min)}°C（${Math.round(min)}°~${Math.round(max)}°C），建议采用薄外套叠穿，早出晚归不易着凉`,
      source: 'fact',
    });
  }

  if (Number.isFinite(wind) && wind >= 35) {
    tips.push({
      level: 'warning',
      tag: '大风提示',
      text: `最大风速约 ${Math.round(wind)}km/h，若含轮渡、海岛、索道或高处观景台行程，出发前请留意景区停航/停运公告`,
      source: 'fact',
    });
  }

  return tips;
}

/**
 * 纯函数：基于单个地点的客观属性提炼实用游玩/避坑经验。
 */
export function deriveSpotExperienceTips(loc = {}) {
  const tips = [];
  const name = String(loc.name || '');
  if (!name) return tips;

  if (loc.lastEntryTime) {
    tips.push({
      tag: '停止入场',
      text: `该场所 ${loc.lastEntryTime} 停止入场${loc.closeTime ? `（${loc.closeTime} 闭馆）` : ''}，请至少提前 45-60 分钟抵达`,
      source: 'fact',
    });
  }
  if (loc.closedOnDate === true) {
    tips.push({
      tag: '闭馆预警',
      text: `所选日期当日闭馆${loc.openHoursRaw ? `（${loc.openHoursRaw}）` : ''}，务必调整到其他日期或更换景点`,
      source: 'fact',
    });
  } else if (loc.holidayStatus === 'holiday_excluded_close') {
    tips.push({
      tag: '节假日核实',
      text: `当天逢${loc.holidayName || '法定节假日'}，常规闭馆条款可能豁免，具体开放时段请以景区公众号最新公告为准`,
      source: 'fact',
    });
  }
  if (/博物|故宫|纪念馆|科技馆|美术馆/.test(name)) {
    tips.push({
      tag: '预约经验',
      text: '公立博物馆/纪念馆多实行实名分时预约，热门馆通常提前 3-7 天放票，入馆需携带身份证原件',
      source: 'fact',
    });
  } else if (/迪士尼|环球影城|欢乐谷|长隆|海洋王国|动物园/.test(name)) {
    tips.push({
      tag: '园区经验',
      text: '大型主题乐园建议开园前 30 分钟抵达，优先刷热门排队项目并下载官方园区导览图查看实时排队',
      source: 'fact',
    });
  } else if (/古镇|老街|夜市|步行街/.test(name)) {
    tips.push({
      tag: '时段建议',
      text: '街区/古镇类傍晚亮灯后氛围与出片效果更佳，可顺路解决当地特色晚餐或夜宵',
      source: 'fact',
    });
  }
  if (loc.experienceNote && String(loc.experienceNote).trim()) {
    tips.push({
      tag: '我的笔记',
      text: String(loc.experienceNote).trim(),
      source: 'user',
    });
  }
  return tips;
}

/**
 * 纯函数 + 可选 LLM：解析用户粘贴的小红书/公众号/群聊攻略文本，提取结构化规划参数与经验贴士。
 */
export async function parseTravelNotes(rawText = '') {
  const text = String(rawText || '').trim();
  if (!text) {
    const e = new Error('请粘贴攻略或笔记内容');
    e.status = 400;
    e.expose = true;
    throw e;
  }
  if (text.length > 8000) {
    const e = new Error('文本过长（请控制在 8000 字以内）');
    e.status = 400;
    e.expose = true;
    throw e;
  }

  // 1. 确定性规则提取（零延迟、无 LLM 也 100% 可用）
  const cities = [];
  for (const c of KNOWN_CITIES) {
    const idx = text.indexOf(c);
    if (idx >= 0) cities.push({ name: c, idx });
  }
  cities.sort((a, b) => a.idx - b.idx);
  const orderedCities = [...new Set(cities.map((c) => c.name))].slice(0, 8);

  let days = null;
  const cnNum = { 一: 1, 二: 2, 两: 2, 三: 3, 四: 4, 五: 5, 六: 6, 七: 7, 八: 8, 九: 9, 十: 10 };
  const dayMatch = text.match(/(\d{1,2}|[一二两三四五六七八九十])\s*[天日](?:\s*\d*\s*晚)?/);
  if (dayMatch) {
    const rawD = dayMatch[1];
    const n = /^\d+$/.test(rawD) ? parseInt(rawD, 10) : cnNum[rawD];
    if (n && n >= 1 && n <= 15) days = n;
  }

  // 提取书名号/方括号/引号中的候选必去点（过滤泛化词）
  const stopBlacklist = /^(Day\s*\d+|D\d+|第.+天|避坑|注意|建议|总结|攻略|必吃|必去|交通|住宿|酒店|门票|穿搭|美食|贴士|Tips)$/i;
  const mustSet = new Set();
  const addCleanMust = (raw) => {
    const parts = String(raw || '')
      .split(/[、，,\/与和及]+/)
      .map((s) => s.replace(/[「」『』【】《》"'“”‘’#]/g, '').trim())
      .filter((s) => s.length >= 2 && s.length <= 14);
    for (const cand of parts) {
      if (!stopBlacklist.test(cand) && !orderedCities.includes(cand)) {
        mustSet.add(cand);
      }
    }
  };
  for (const m of text.matchAll(/[「『【《]([^」』】》\n]{2,14})[」』】》]/g)) {
    addCleanMust(m[1]);
  }
  for (const m of text.matchAll(/(?:必去|强烈推荐|必打卡)[：:\s]*([^\n，,。；;！!]{2,20})/g)) {
    addCleanMust(m[1]);
  }

  // 识别明确表述为「路过 / 途经 / 顺路」的过路城（waypoint）
  const waypointCities = orderedCities.filter((c) =>
    new RegExp(`(?:路过|途经|顺路去?|歇脚)[^，,。；;\\n]{0,4}${c}`).test(text)
  );

  // 提取实用经验句（含避坑/预约/注意/必吃/建议/别去/提前等关键词的行）
  const lines = text
    .split(/[\r\n]+|(?<=[。！？!?;；])/)
    .map((s) => s.trim())
    .filter((s) => s.length >= 6 && s.length <= 140);
  const experienceNotes = [];
  for (const line of lines) {
    if (/避坑|预约|提前|千万别|一定要|必吃|推荐吃|注意|闭馆|免票|排队|防晒|停车|充电/.test(line)) {
      experienceNotes.push(line.replace(/^[-*•\d.、\s]+/, ''));
      if (experienceNotes.length >= 8) break;
    }
  }

  let pace = null;
  if (/特种兵|高强度|暴走/.test(text)) pace = 'packed';
  else if (/带娃|亲子|老人|父母|爸妈|慢游|躺平|休闲/.test(text)) pace = 'relaxed';

  let tripMode = null;
  if (/落地租车|租车自驾/.test(text)) tripMode = 'transitPlusRental';
  else if (/自驾|开车|电车|特斯拉/.test(text)) tripMode = 'pureDrive';
  else if (/高铁|动车|坐飞机|地铁/.test(text)) tripMode = 'pureTransit';

  const ev = /电车|纯电|新能源|特斯拉|充电桩|蔚来|理想|比亚迪/.test(text);

  const interests = [];
  if (/博物|古迹|历史|人文|寺/.test(text)) interests.push('culture', 'museum');
  if (/海|山|湖|森林|草原|风景|日落|赶海/.test(text)) interests.push('nature');
  if (/乐园|动物园|亲子|游乐/.test(text)) interests.push('fun');
  if (/商圈|逛街|买买买|购物/.test(text)) interests.push('shopping');
  if (/文创|艺术|咖啡|打卡/.test(text)) interests.push('arts');

  let source = 'rule';

  // 2. 可选 LLM 增强提取（失败静默回退规则结果）
  if (isLlmEnabled()) {
    try {
      const content = await llmChat(
        [
          {
            role: 'system',
            content:
              '从用户粘贴的旅行攻略中提取客观信息，严格输出JSON：{"cities":["标准地级市或县级市名，不要填村镇或景区名"],"days":数字或null,"mustVisit":["具体景点、古镇或特色餐厅名"],"experienceNotes":["简短实用避坑或吃喝经验"]}。只提取原文明确提到的内容，禁止编造。',
          },
          { role: 'user', content: text.slice(0, 3500) },
        ],
        { jsonMode: true, timeoutMs: 18000 }
      );
      if (content) {
        const parsed = JSON.parse(content);
        if (Array.isArray(parsed.cities) && parsed.cities.length) {
          for (const c of parsed.cities) {
            const cleaned = String(c || '').trim().replace(/市$/, '');
            if (cleaned && !orderedCities.includes(cleaned) && orderedCities.length < 8) {
              orderedCities.push(cleaned);
            }
          }
        }
        if (!days && Number.isFinite(Number(parsed.days)) && Number(parsed.days) >= 1 && Number(parsed.days) <= 15) {
          days = Math.round(Number(parsed.days));
        }
        if (Array.isArray(parsed.mustVisit)) {
          for (const m of parsed.mustVisit) {
            const s = String(m || '').trim();
            if (s && s.length <= 16) mustSet.add(s);
          }
        }
        if (Array.isArray(parsed.experienceNotes)) {
          for (const n of parsed.experienceNotes) {
            const s = String(n || '').trim();
            if (s && !experienceNotes.includes(s) && experienceNotes.length < 10) {
              experienceNotes.push(s);
            }
          }
        }
        source = 'llm+rule';
      }
    } catch {
      /* 保持规则提取结果 */
    }
  }

  return {
    cities: orderedCities,
    waypointCities,
    isMultiCity: orderedCities.length >= 2,
    days,
    pace,
    tripMode,
    ev,
    interests: [...new Set(interests)],
    mustVisit: [...mustSet].slice(0, 8),
    experienceNotes,
    source,
  };
}

async function fetchDayWeather(lat, lon, date) {
  if (!Number.isFinite(lat) || !Number.isFinite(lon) || !/^\d{4}-\d{2}-\d{2}$/.test(date || '')) {
    return null;
  }
  const daily = [
    'temperature_2m_max',
    'temperature_2m_min',
    'precipitation_probability_max',
    'weather_code',
    'wind_speed_10m_max',
    'wind_direction_10m_dominant',
  ].join(',');
  const url =
    `https://api.open-meteo.com/v1/forecast?latitude=${lat}&longitude=${lon}` +
    `&daily=${daily}&wind_speed_unit=kmh&timezone=Asia%2FShanghai&forecast_days=16`;
  try {
    const { ok, data } = await fetchJson(url, { timeoutMs: 8000 });
    const times = data?.daily?.time;
    if (!ok || !Array.isArray(times)) return null;
    const idx = times.indexOf(date);
    if (idx < 0) return null; // 超出 16 天预报窗口 → 诚实返回 null
    return {
      date,
      code: Number(data.daily.weather_code?.[idx] ?? -1),
      max: Number(data.daily.temperature_2m_max?.[idx] ?? 0),
      min: Number(data.daily.temperature_2m_min?.[idx] ?? 0),
      precipProb: Number(data.daily.precipitation_probability_max?.[idx] ?? 0),
      windSpeed: Number(data.daily.wind_speed_10m_max?.[idx] ?? 0),
      windDirection: Number(data.daily.wind_direction_10m_dominant?.[idx] ?? 0),
    };
  } catch {
    return null;
  }
}

function mapGuidePoi(raw) {
  const [lng, lat] = String(raw.location || '').split(',').map(Number);
  if (!Number.isFinite(lat) || !Number.isFinite(lng)) return null;
  const rating = parseFloat(raw.biz_ext?.rating);
  const rawCost = raw.biz_ext?.cost;
  const cost = typeof rawCost === 'string' && rawCost.trim() ? rawCost.trim() : null;
  const openRaw = raw.biz_ext?.opentime || raw.biz_ext?.open_time;
  const openHours = typeof openRaw === 'string' && openRaw.trim() ? openRaw.trim() : null;
  const dist = parseInt(raw.distance, 10);
  return {
    id: raw.id || null,
    name: raw.name || '',
    address: typeof raw.address === 'string' ? raw.address : '',
    city: raw.cityname || raw.city || '',
    district: raw.adname || raw.district || '',
    latitude: lat,
    longitude: lng,
    typecode: raw.typecode || '',
    category: String(raw.type || '').split(';').slice(-1)[0] || '',
    rating: Number.isFinite(rating) && rating > 0 ? rating : null,
    costPerPerson: cost,
    openHours,
    distanceMeters: Number.isFinite(dist) ? dist : null,
  };
}

async function fetchLocalDiningAndPlay({ city, lat, lon }) {
  const hasCoord = Number.isFinite(lat) && Number.isFinite(lon);
  const cacheKey = hasCoord
    ? `around:${lat.toFixed(3)},${lon.toFixed(3)}`
    : `city:${city}`;
  const hit = guideCache.get(cacheKey);
  if (hit) return hit;

  let dining = [];
  let play = [];

  try {
    if (hasCoord) {
      const foodRes = await amapCall('/v3/place/around', {
        location: `${lon.toFixed(6)},${lat.toFixed(6)}`,
        types: '050000',
        radius: '3500',
        offset: '12',
        page: '1',
        extensions: 'all',
        sortrule: 'weight',
      });
      dining = (foodRes?.pois || []).map(mapGuidePoi).filter(Boolean);

      const playRes = await amapCall('/v3/place/around', {
        location: `${lon.toFixed(6)},${lat.toFixed(6)}`,
        types: '110000|140000|080000',
        radius: '5000',
        offset: '10',
        page: '1',
        extensions: 'all',
        sortrule: 'weight',
      });
      play = (playRes?.pois || []).map(mapGuidePoi).filter(Boolean);
    } else if (city) {
      const foodRes = await amapCall('/v3/place/text', {
        keywords: '特色美食 老字号',
        types: '050000',
        city,
        citylimit: 'true',
        offset: '12',
        page: '1',
        extensions: 'all',
      });
      dining = (foodRes?.pois || []).map(mapGuidePoi).filter(Boolean);

      const playRes = await amapCall('/v3/place/text', {
        keywords: '',
        types: '110000|140100',
        city,
        citylimit: 'true',
        offset: '10',
        page: '1',
        extensions: 'all',
      });
      play = (playRes?.pois || []).map(mapGuidePoi).filter(Boolean);
    }
  } catch {
    /* 高德未配置或限流时安全降级为空列表 */
  }

  dining.sort((a, b) => (b.rating || 0) - (a.rating || 0));
  play.sort((a, b) => (b.rating || 0) - (a.rating || 0));

  const out = {
    dining: dining.slice(0, 8),
    play: play.slice(0, 8),
  };
  if (out.dining.length || out.play.length) {
    guideCache.set(cacheKey, out);
  }
  return out;
}

export function registerGuideRoutes(app) {
  const limit = makeRateLimit({ windowMs: 60_000, max: 40 });

  // 当天当地一站式情报：天气 + 天气联动建议 + 周边真实高分吃喝玩乐 + 站点避坑经验
  app.post('/api/guide/local', limit, async (req, res, next) => {
    try {
      const body = req.body || {};
      const city = String(body.city || '').trim();
      const date = String(body.date || '').trim();
      const lat = parseFloat(body.lat);
      const lon = parseFloat(body.lon);
      const locations = Array.isArray(body.locations) ? body.locations : [];

      if (!city && (!Number.isFinite(lat) || !Number.isFinite(lon))) {
        return res.status(400).json({ error: '需要提供 city 或有效的 lat/lon 坐标' });
      }

      const [weather, around] = await Promise.all([
        fetchDayWeather(lat, lon, date),
        fetchLocalDiningAndPlay({ city, lat, lon }),
      ]);

      const weatherTips = deriveWeatherTips(weather, locations);
      const spotTips = [];
      for (const loc of locations) {
        const items = deriveSpotExperienceTips(loc);
        if (items.length) {
          spotTips.push({
            locationId: loc.id || null,
            locationName: loc.name || '',
            tips: items,
          });
        }
      }

      res.json({
        city,
        date: date || null,
        weather,
        weatherTips,
        dining: around.dining,
        play: around.play,
        spotTips,
        sourceNote: '天气来自 Open-Meteo 16天预报；餐饮与玩乐来自高德实测 POI；超出预报窗口或无数据时不估算',
      });
    } catch (e) {
      next(e);
    }
  });

  // 粘贴小红书/游记攻略 → 提取城市、天数、必去点与实用经验贴士
  app.post('/api/guide/parse-notes', limit, async (req, res, next) => {
    try {
      const result = await parseTravelNotes(req.body?.text || '');
      res.json(result);
    } catch (e) {
      next(e);
    }
  });
}
