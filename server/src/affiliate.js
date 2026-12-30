// OTA 联盟变现与跳出归因引擎（携程 · 去哪儿 · 美团 · 飞猪 · 12306）
//
// 商业模式：工具本身对用户免费，收益来自 OTA 平台联盟 CPS 分成。
// 所有佣金参数均从服务端环境变量注入，不写死密钥；未配置联盟参数时优雅退化为标准深链并照常记录点击归因。
const SUPPORTED_PLATFORMS = ['ctrip', 'qunar', 'meituan', 'fliggy', 'railway12306'];
const ALLOWED_KINDS = new Set(['hotel', 'transit', 'ticket', 'dining', 'flight', 'train', 'bus', 'ship']);

function safeTrim(v, max = 240) {
  return String(v ?? '').trim().slice(0, max);
}

function appendQuery(rawUrl, params) {
  const entries = Object.entries(params).filter(([, v]) => v !== undefined && v !== null && String(v).trim() !== '');
  if (!entries.length) return String(rawUrl || '');
  try {
    const u = new URL(String(rawUrl));
    for (const [k, v] of entries) {
      if (!u.searchParams.has(k)) u.searchParams.set(k, String(v));
    }
    return u.toString();
  } catch {
    const sep = String(rawUrl).includes('?') ? '&' : '?';
    return `${rawUrl}${sep}${entries.map(([k, v]) => `${encodeURIComponent(k)}=${encodeURIComponent(v)}`).join('&')}`;
  }
}

export function getAffiliateCapabilities(env = process.env) {
  return {
    ctrip: Boolean(env.CTRIP_UNION_SID && env.CTRIP_UNION_ALLIANCE_ID),
    qunar: Boolean(env.QUNAR_UNION_ID),
    meituan: Boolean(env.MEITUAN_UNION_SID),
    fliggy: Boolean(env.FLIGGY_PID || env.FLIGGY_APP_KEY),
    railway12306: false,
  };
}

/**
 * 纯函数：为 OTA 平台链接注入联盟归因参数（若服务端已配置对应联盟 ID）。
 */
export function decorateAffiliateUrl(platform, rawUrl, env = process.env) {
  const url = String(rawUrl || '').trim();
  if (!url) return '';
  switch (String(platform || '').toLowerCase()) {
    case 'ctrip':
      return appendQuery(url, {
        AllianceID: env.CTRIP_UNION_ALLIANCE_ID,
        SID: env.CTRIP_UNION_SID,
        ouid: env.CTRIP_UNION_OUID || 'triplobster',
      });
    case 'qunar':
      return appendQuery(url, {
        ex_track: env.QUNAR_UNION_ID,
        from: env.QUNAR_UNION_ID ? 'triplobster' : '',
      });
    case 'meituan':
      return appendQuery(url, {
        sid: env.MEITUAN_UNION_SID,
        utm_source: env.MEITUAN_UNION_SID ? 'triplobster' : '',
      });
    case 'fliggy':
      return appendQuery(url, {
        ttid: env.FLIGGY_TTID,
        pid: env.FLIGGY_PID,
      });
    default:
      return url;
  }
}

export function recordAffiliateClick(db, body = {}) {
  const platform = safeTrim(body.platform || '', 32).toLowerCase();
  if (!SUPPORTED_PLATFORMS.includes(platform)) {
    const e = new Error('不支持的 OTA 平台');
    e.status = 400;
    e.expose = true;
    throw e;
  }
  const rawKind = safeTrim(body.kind || 'ticket', 32).toLowerCase();
  const kind = ALLOWED_KINDS.has(rawKind) ? rawKind : 'ticket';
  const rawUrl = safeTrim(body.targetUrl || body.url || '', 1000);
  const decoratedUrl = decorateAffiliateUrl(platform, rawUrl);
  const now = Date.now();

  const stmt = db.prepare(`
    INSERT INTO affiliate_clicks (
      platform, kind, trip_id, location_id, item_name, city,
      dep_city, arr_city, target_date, source, target_url, created_at
    ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
  `);
  const info = stmt.run(
    platform,
    kind,
    safeTrim(body.tripId || '', 120) || null,
    safeTrim(body.locationId || '', 120) || null,
    safeTrim(body.itemName || '', 160),
    safeTrim(body.city || '', 64),
    safeTrim(body.depCity || '', 64),
    safeTrim(body.arrCity || '', 64),
    safeTrim(body.date || body.targetDate || '', 32),
    safeTrim(body.source || 'unknown', 64),
    decoratedUrl,
    now,
  );
  return {
    ok: true,
    id: Number(info.lastInsertRowid || 0),
    platform,
    kind,
    decoratedUrl,
    createdAt: now,
  };
}

export function getAffiliateStats(db, { days = 30 } = {}) {
  const windowDays = Math.min(365, Math.max(1, parseInt(days, 10) || 30));
  const since = Date.now() - windowDays * 24 * 60 * 60 * 1000;
  const totalRow = db.prepare('SELECT COUNT(*) AS count FROM affiliate_clicks WHERE created_at >= ?').get(since);
  const byPlatform = db.prepare(`
    SELECT platform, COUNT(*) AS count
    FROM affiliate_clicks
    WHERE created_at >= ?
    GROUP BY platform
    ORDER BY count DESC
  `).all(since);
  const byKind = db.prepare(`
    SELECT kind, COUNT(*) AS count
    FROM affiliate_clicks
    WHERE created_at >= ?
    GROUP BY kind
    ORDER BY count DESC
  `).all(since);
  const byPlatformKind = db.prepare(`
    SELECT platform, kind, COUNT(*) AS count
    FROM affiliate_clicks
    WHERE created_at >= ?
    GROUP BY platform, kind
    ORDER BY count DESC
  `).all(since);
  return {
    windowDays,
    since,
    totalClicks: Number(totalRow?.count || 0),
    byPlatform,
    byKind,
    byPlatformKind,
  };
}

export function registerAffiliateRoutes(app, db) {
  app.get('/api/affiliate/config', (req, res) => {
    const enabled = getAffiliateCapabilities(process.env);
    res.json({
      platforms: [
        { id: 'ctrip', label: '携程', affiliateEnabled: enabled.ctrip, tagline: '酒店 · 机票 · 火车 · 门票' },
        { id: 'qunar', label: '去哪儿', affiliateEnabled: enabled.qunar, tagline: '特价机票 · 酒店比价' },
        { id: 'meituan', label: '美团', affiliateEnabled: enabled.meituan, tagline: '门票团购 · 酒店 · 美食' },
        { id: 'fliggy', label: '飞猪', affiliateEnabled: enabled.fliggy, tagline: '机酒套餐 · 乐园门票' },
      ],
      disclaimer: '实时价格与库存以对应平台下单页为准，本应用免费提供规划与记录能力。',
    });
  });

  app.post('/api/affiliate/click', (req, res, next) => {
    try {
      const result = recordAffiliateClick(db, req.body || {});
      res.json(result);
    } catch (e) {
      next(e);
    }
  });

  app.get('/api/affiliate/stats', (req, res, next) => {
    try {
      const stats = getAffiliateStats(db, { days: req.query.days });
      res.json(stats);
    } catch (e) {
      next(e);
    }
  });
}
