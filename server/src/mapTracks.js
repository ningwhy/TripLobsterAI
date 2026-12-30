// 真实 GCJ-02 行程地图轨迹解析引擎（POST /api/map/trip-tracks）
//
// 严格对齐高德 GCJ-02 坐标系，彻底告别 WGS84 500m 偏移与假直线：
//   - 跨城飞机/高铁/火车/轮船 → 优雅二次贝塞尔弧线（飞机附地面投影弦线）
//   - 同城步行 → 高德 /v3/direction/walking 真实街道折线
//   - 同城地铁/公交 → 高德 /v3/direction/transit/integrated 真实轨交/公交折线
//   - 同城打车/自驾/大巴 → 高德 /v3/direction/driving 真实路网折线
//   - 任何外部 API 异常 → 平滑弯曲线回退，永不返回空段
import { amapCall } from './amapProxy.js';
import { makeCache, makeRateLimit } from './util.js';

const trackCache = makeCache(6 * 60 * 60 * 1000);

function roundCoord(n) {
  return Number(Number(n).toFixed(5));
}

function validCoord(p) {
  const lat = Number(p?.lat ?? p?.latitude);
  const lng = Number(p?.lng ?? p?.longitude);
  if (!Number.isFinite(lat) || !Number.isFinite(lng)) return null;
  if (Math.abs(lat) < 0.001 && Math.abs(lng) < 0.001) return null;
  if (lat < -90 || lat > 90 || lng < -180 || lng > 180) return null;
  return { lat, lng };
}

export function buildArcPoints(from, to, { lift = 0.22, steps = 36, side = 1 } = {}) {
  const f = validCoord(from);
  const t = validCoord(to);
  if (!f || !t) return [];
  const dLat = t.lat - f.lat;
  const dLng = t.lng - f.lng;
  const dist = Math.hypot(dLat, dLng);
  if (dist < 1e-6) return [[roundCoord(f.lat), roundCoord(f.lng)]];

  const nx = -dLat / dist;
  const ny = dLng / dist;
  const midLat = (f.lat + t.lat) / 2;
  const midLng = (f.lng + t.lng) / 2;
  // 控制点向北/垂直偏移，跨纬度航线形成上拱弧度
  const sign = Math.abs(dLng) > 0.01 ? (dLng > 0 ? 1 : -1) * side : side;
  const cLat = midLat + ny * dist * lift * sign;
  const cLng = midLng + nx * dist * lift * sign;

  const pts = [];
  for (let i = 0; i <= steps; i++) {
    const u = i / steps;
    const inv = 1 - u;
    const lat = inv * inv * f.lat + 2 * inv * u * cLat + u * u * t.lat;
    const lng = inv * inv * f.lng + 2 * inv * u * cLng + u * u * t.lng;
    pts.push([roundCoord(lat), roundCoord(lng)]);
  }
  return pts;
}

export function buildGroundChordPoints(from, to, steps = 16) {
  const f = validCoord(from);
  const t = validCoord(to);
  if (!f || !t) return [];
  const pts = [];
  for (let i = 0; i <= steps; i++) {
    const u = i / steps;
    pts.push([
      roundCoord(f.lat + (t.lat - f.lat) * u),
      roundCoord(f.lng + (t.lng - f.lng) * u),
    ]);
  }
  return pts;
}

/**
 * 解析高德 polyline 字符串（"lng,lat;lng,lat;..." → [[lat, lng], ...]）
 */
export function parseAmapPolylineString(raw = '') {
  const s = String(raw || '').trim();
  if (!s) return [];
  const out = [];
  for (const token of s.split(';')) {
    const parts = token.split(',');
    if (parts.length !== 2) continue;
    const lng = Number(parts[0]);
    const lat = Number(parts[1]);
    if (Number.isFinite(lat) && Number.isFinite(lng)) {
      out.push([roundCoord(lat), roundCoord(lng)]);
    }
  }
  return out;
}

export function downsampleTrack(points, maxPoints = 96) {
  if (!Array.isArray(points) || points.length <= maxPoints) return Array.isArray(points) ? points : [];
  const out = [points[0]];
  const step = (points.length - 1) / (maxPoints - 1);
  for (let i = 1; i < maxPoints - 1; i++) {
    out.push(points[Math.round(i * step)]);
  }
  out.push(points[points.length - 1]);
  return out;
}

function approxDistanceKm(a, b) {
  const rad = Math.PI / 180;
  const dLat = (b.lat - a.lat) * rad;
  const dLng = (b.lng - a.lng) * rad;
  const s = Math.sin(dLat / 2) ** 2 + Math.cos(a.lat * rad) * Math.cos(b.lat * rad) * Math.sin(dLng / 2) ** 2;
  return 6371 * 2 * Math.atan2(Math.sqrt(s), Math.sqrt(1 - s));
}

function cleanCity(raw = '') {
  return String(raw || '').trim().replace(/(市|地区|自治州|特别行政区)$/, '');
}

function normalizeVehicle(raw = '') {
  const s = String(raw || '').trim();
  switch (s) {
    case 'flight':
    case 'plane':
      return 'flight';
    case 'highSpeedTrain':
    case 'train':
      return 'train';
    case 'ship':
    case 'ferry':
      return 'ship';
    case 'walk':
    case 'walking':
      return 'walk';
    case 'subway':
    case 'metro':
    case 'transit':
      return 'subway';
    case 'bus':
      return 'bus';
    case 'taxi':
    case 'drive':
    case 'car':
    default:
      return 'drive';
  }
}

function cacheKeyOf(prev, cur) {
  const f = validCoord(prev);
  const t = validCoord(cur);
  const v = normalizeVehicle(cur?.vehicle || cur?.transport?.type);
  const scope = cur?.scope || cur?.transport?.scope || '';
  return `${v}|${scope}|${roundCoord(f.lat)},${roundCoord(f.lng)}->${roundCoord(t.lat)},${roundCoord(t.lng)}`;
}

export async function resolveSegmentTrack(prev, cur, { amapFn = amapCall } = {}) {
  const from = validCoord(prev);
  const to = validCoord(cur);
  if (!from || !to) {
    return {
      segmentId: cur?.segmentId || cur?.id || '',
      vehicle: normalizeVehicle(cur?.vehicle || cur?.transport?.type),
      source: 'missing',
      points: [],
      shadowPoints: [],
      distanceKm: 0,
      durationMinutes: null,
    };
  }

  const vehicle = normalizeVehicle(cur?.vehicle || cur?.transport?.type);
  const scope = String(cur?.scope || cur?.transport?.scope || '').trim();
  const distanceKm = Math.round(approxDistanceKm(from, to) * 10) / 10;
  const isIntercity = scope === 'intercity' || vehicle === 'flight' || vehicle === 'train' || vehicle === 'ship' || distanceKm > 120;
  const segmentId = String(cur?.segmentId || `${prev?.id || 'a'}->${cur?.id || 'b'}`);

  const ck = cacheKeyOf(prev, cur);
  const cached = trackCache.get(ck);
  if (cached) return { ...cached, segmentId, cached: true };

  // 1. 跨城航空 / 铁路 / 轮船 → 弧线
  if (vehicle === 'flight') {
    const res = {
      segmentId,
      vehicle: 'flight',
      source: 'arc_flight',
      points: buildArcPoints(from, to, { lift: 0.24, steps: 42 }),
      shadowPoints: buildGroundChordPoints(from, to, 18),
      distanceKm,
      durationMinutes: Number.isFinite(Number(cur?.durationMinutes)) ? Math.round(Number(cur.durationMinutes)) : null,
    };
    trackCache.set(ck, res);
    return res;
  }
  if (vehicle === 'train' || vehicle === 'ship' || (isIntercity && vehicle !== 'drive' && vehicle !== 'bus')) {
    const res = {
      segmentId,
      vehicle: vehicle === 'ship' ? 'ship' : 'train',
      source: vehicle === 'ship' ? 'arc_ship' : 'arc_rail',
      points: buildArcPoints(from, to, { lift: vehicle === 'ship' ? 0.16 : 0.12, steps: 32 }),
      shadowPoints: [],
      distanceKm,
      durationMinutes: Number.isFinite(Number(cur?.durationMinutes)) ? Math.round(Number(cur.durationMinutes)) : null,
    };
    trackCache.set(ck, res);
    return res;
  }

  // 2. 同城真实路网折线（高德 GCJ-02）
  const origin = `${roundCoord(from.lng)},${roundCoord(from.lat)}`;
  const destination = `${roundCoord(to.lng)},${roundCoord(to.lat)}`;
  const city = cleanCity(cur?.city || prev?.city || '');

  try {
    let pts = [];
    let durMin = null;
    let source = 'fallback_arc';

    if (vehicle === 'walk' && distanceKm <= 15) {
      const data = await amapFn('/v3/direction/walking', { origin, destination });
      const path = data?.route?.paths?.[0];
      if (path) {
        for (const step of path.steps || []) {
          pts.push(...parseAmapPolylineString(step.polyline));
        }
        if (path.duration) durMin = Math.max(1, Math.round(Number(path.duration) / 60));
        if (pts.length >= 2) source = 'amap_walk';
      }
    } else if ((vehicle === 'subway' || vehicle === 'bus') && !isIntercity) {
      const data = await amapFn('/v3/direction/transit/integrated', {
        origin,
        destination,
        city: city || '北京',
        strategy: '0',
      });
      const transit = data?.route?.transits?.[0];
      if (transit) {
        for (const seg of transit.segments || []) {
          for (const st of seg?.walking?.steps || []) pts.push(...parseAmapPolylineString(st.polyline));
          for (const bl of seg?.bus?.buslines || []) pts.push(...parseAmapPolylineString(bl.polyline));
          for (const rl of seg?.railway?.polyline ? [seg.railway] : []) pts.push(...parseAmapPolylineString(rl.polyline));
        }
        if (transit.duration) durMin = Math.max(1, Math.round(Number(transit.duration) / 60));
        if (pts.length >= 2) source = 'amap_transit';
      }
    }

    // 自驾/打车/跨城大巴，或公交未命中时使用真实驾车路网
    if (pts.length < 2) {
      const data = await amapFn('/v3/direction/driving', { origin, destination, strategy: '0' });
      const path = data?.route?.paths?.[0];
      if (path) {
        for (const step of path.steps || []) {
          pts.push(...parseAmapPolylineString(step.polyline));
        }
        if (path.duration) durMin = Math.max(1, Math.round(Number(path.duration) / 60));
        if (pts.length >= 2) source = 'amap_drive';
      }
    }

    if (pts.length >= 2) {
      const res = {
        segmentId,
        vehicle,
        source,
        points: downsampleTrack(pts, 96),
        shadowPoints: [],
        distanceKm,
        durationMinutes: durMin ?? (Number.isFinite(Number(cur?.durationMinutes)) ? Math.round(Number(cur.durationMinutes)) : null),
      };
      trackCache.set(ck, res);
      return res;
    }
  } catch (err) {
    console.warn('[mapTracks] amap fallback:', err?.message || err);
  }

  // 3. 优雅回退曲线（保证绝不断线）
  const fallback = {
    segmentId,
    vehicle,
    source: 'fallback_arc',
    points: buildArcPoints(from, to, { lift: distanceKm > 30 ? 0.14 : 0.08, steps: 20 }),
    shadowPoints: [],
    distanceKm,
    durationMinutes: Number.isFinite(Number(cur?.durationMinutes)) ? Math.round(Number(cur.durationMinutes)) : null,
  };
  return fallback;
}

export function registerMapTrackRoutes(app) {
  const limit = makeRateLimit({ windowMs: 60_000, max: 30 });

  app.post('/api/map/trip-tracks', limit, async (req, res, next) => {
    try {
      const rawSegments = Array.isArray(req.body?.segments) ? req.body.segments : null;
      const trip = req.body?.trip;
      let pairs = [];

      if (rawSegments) {
        pairs = rawSegments.slice(0, 60).map((s, idx) => ({
          prev: { id: s.fromId || `f${idx}`, lat: s.fromLat, lng: s.fromLng, city: s.fromCity || s.city || '' },
          cur: {
            id: s.toId || `t${idx}`,
            segmentId: s.segmentId || `${s.fromId || idx}->${s.toId || idx + 1}`,
            lat: s.toLat,
            lng: s.toLng,
            city: s.toCity || s.city || '',
            vehicle: s.vehicle || 'drive',
            scope: s.scope || '',
            durationMinutes: s.durationMinutes ?? null,
          },
        }));
      } else if (trip && Array.isArray(trip.days)) {
        const flat = [];
        for (const day of trip.days) {
          for (const loc of day?.locations || []) {
            if (!validCoord(loc)) continue;
            flat.push(loc);
          }
        }
        for (let i = 1; i < flat.length && pairs.length < 60; i++) {
          const prev = flat[i - 1];
          const cur = flat[i];
          pairs.push({
            prev,
            cur: {
              ...cur,
              segmentId: `${prev.id || i - 1}->${cur.id || i}`,
              vehicle: cur?.transport?.type || 'drive',
              scope: cur?.transport?.scope || '',
              durationMinutes: cur?.transport?.durationMinutes ?? null,
            },
          });
        }
      } else {
        const e = new Error('缺少 segments 或 trip.days');
        e.status = 400;
        e.expose = true;
        throw e;
      }

      const tracks = [];
      for (const p of pairs) {
        tracks.push(await resolveSegmentTrack(p.prev, p.cur));
      }
      res.json({
        coordSystem: 'gcj02',
        count: tracks.length,
        tracks,
      });
    } catch (e) {
      next(e);
    }
  });
}
