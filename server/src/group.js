// 小队多人共享行程 + 照片按「地点 × 人物（同行成员）」同步与管理服务
//
// 核心设计：
//   1. 真实 6 位邀请码（30 天有效）：同游成员输入邀请码即可加入同一行程，绑定/创建自己的 Member 身份；
//   2. 照片同步采用「结构化时空人物元数据 + ≤64KB 轻量缩略图」：
//      - 既让组内所有成员在各自手机上看到彼此按地点、按人物归好类的照片墙，
//      - 又避免原图 GB 级云存储成本炸弹（原图仍安全保存在拍摄者本地相册）。
import crypto from 'node:crypto';
import { requireAuth } from './auth.js';

const INVITE_ALPHABET = 'ABCDEFGHJKLMNPQRSTUVWXYZ23456789';
const INVITE_TTL_MS = 30 * 24 * 60 * 60 * 1000;
const MAX_PHOTOS_PER_PUSH = 50;
const MAX_THUMB_BASE64_LEN = 90_000; // 约 65KB 二进制上限，防止 SQLite 膨胀

function generateInviteCode() {
  const bytes = crypto.randomBytes(6);
  let out = '';
  for (let i = 0; i < 6; i++) {
    out += INVITE_ALPHABET[bytes[i] % INVITE_ALPHABET.length];
  }
  return out;
}

export function resolveTripAccess(db, userId, tripId) {
  const own = db.prepare(
    'SELECT user_id, trip_id, data, updated_at, deleted FROM trips WHERE user_id = ? AND trip_id = ?'
  ).get(userId, tripId);
  if (own && Number(own.deleted) === 0) {
    return { ownerUserId: userId, tripRow: own, role: 'owner' };
  }

  const collab = db.prepare(
    'SELECT owner_user_id, member_id, member_name, role FROM trip_collaborators WHERE collaborator_user_id = ? AND trip_id = ?'
  ).get(userId, tripId);
  if (collab) {
    const ownerRow = db.prepare(
      'SELECT user_id, trip_id, data, updated_at, deleted FROM trips WHERE user_id = ? AND trip_id = ?'
    ).get(Number(collab.owner_user_id), tripId);
    if (ownerRow && Number(ownerRow.deleted) === 0) {
      return {
        ownerUserId: Number(collab.owner_user_id),
        tripRow: ownerRow,
        role: collab.role || 'member',
        memberId: collab.member_id,
      };
    }
  }
  return null;
}

function formatPhotoRow(r) {
  let people = [];
  try {
    const parsed = JSON.parse(r.people_member_ids || '[]');
    if (Array.isArray(parsed)) people = parsed.map(String);
  } catch { /* ignore */ }
  return {
    photoId: r.photo_id,
    tripId: r.trip_id,
    uploaderUserId: Number(r.uploader_user_id),
    uploaderMemberId: r.uploader_member_id || null,
    uploaderName: r.uploader_name || null,
    localAssetId: r.local_asset_id || null,
    takenAt: r.taken_at,
    latitude: r.latitude != null ? Number(r.latitude) : null,
    longitude: r.longitude != null ? Number(r.longitude) : null,
    width: Number(r.width || 0),
    height: Number(r.height || 0),
    dayNumber: r.day_number != null ? Number(r.day_number) : null,
    locationId: r.location_id || null,
    locationName: r.location_name || null,
    matchSource: r.match_source || null,
    peopleMemberIds: people,
    caption: r.caption || '',
    thumbBase64: Number(r.deleted) === 1 ? null : (r.thumb_base64 || null),
    updatedAt: Number(r.updated_at),
    deleted: Number(r.deleted) === 1,
  };
}

export function registerGroupRoutes(app, db) {
  const auth = requireAuth(db);

  // 1. 生成或获取当前行程的 6 位小队邀请码
  app.post('/api/trips/:tripId/invite', auth, (req, res, next) => {
    try {
      const tripId = String(req.params.tripId || '').trim();
      const access = resolveTripAccess(db, req.userId, tripId);
      if (!access) {
        return res.status(404).json({ error: '未找到该云端行程，请先保存并同步行程到云端' });
      }
      const now = Date.now();
      const existing = db.prepare(
        'SELECT code, expires_at FROM trip_invites WHERE owner_user_id = ? AND trip_id = ? AND expires_at > ? ORDER BY expires_at DESC LIMIT 1'
      ).get(access.ownerUserId, tripId, now + 24 * 3600 * 1000);
      if (existing) {
        return res.json({
          code: existing.code,
          tripId,
          expiresAt: Number(existing.expires_at),
        });
      }

      let code = generateInviteCode();
      for (let i = 0; i < 5; i++) {
        const clash = db.prepare('SELECT code FROM trip_invites WHERE code = ?').get(code);
        if (!clash) break;
        code = generateInviteCode();
      }
      const expiresAt = now + INVITE_TTL_MS;
      db.prepare(
        'INSERT INTO trip_invites (code, owner_user_id, trip_id, created_at, expires_at) VALUES (?, ?, ?, ?, ?)'
      ).run(code, access.ownerUserId, tripId, now, expiresAt);

      res.json({ code, tripId, expiresAt });
    } catch (e) {
      next(e);
    }
  });

  // 2. 凭 6 位邀请码加入小队共享行程
  app.post('/api/trips/join', auth, (req, res, next) => {
    try {
      const rawCode = String(req.body?.code || '').trim().toUpperCase();
      const rawName = String(req.body?.memberName || '').trim();
      if (!rawCode || rawCode.length < 4) {
        return res.status(400).json({ error: '请输入有效的邀请码' });
      }
      const now = Date.now();
      const inv = db.prepare(
        'SELECT code, owner_user_id, trip_id, expires_at FROM trip_invites WHERE code = ?'
      ).get(rawCode);
      if (!inv || Number(inv.expires_at) < now) {
        return res.status(404).json({ error: '邀请码不存在或已过期' });
      }

      const ownerUserId = Number(inv.owner_user_id);
      const tripId = inv.trip_id;
      const tripRow = db.prepare(
        'SELECT data, updated_at, deleted FROM trips WHERE user_id = ? AND trip_id = ?'
      ).get(ownerUserId, tripId);
      if (!tripRow || Number(tripRow.deleted) === 1) {
        return res.status(404).json({ error: '该共享行程已被删除' });
      }

      const userRow = db.prepare('SELECT username FROM users WHERE id = ?').get(req.userId);
      const displayName = rawName || userRow?.username || `成员${req.userId}`;
      const tripData = JSON.parse(tripRow.data);
      const members = Array.isArray(tripData.members) ? tripData.members : [];

      // 查找是否已存在同名成员或已绑定的 memberId
      const existingCollab = db.prepare(
        'SELECT member_id FROM trip_collaborators WHERE owner_user_id = ? AND trip_id = ? AND collaborator_user_id = ?'
      ).get(ownerUserId, tripId, req.userId);

      let member = existingCollab
        ? members.find((m) => m.id === existingCollab.member_id)
        : members.find((m) => String(m.name || '').trim() === displayName);

      if (!member) {
        // 若行程原本没有任何成员，先把创建者补为管理员，保证权限模型完整
        if (members.length === 0 && ownerUserId !== req.userId) {
          const ownerUser = db.prepare('SELECT username FROM users WHERE id = ?').get(ownerUserId);
          members.push({
            id: `member-owner-${ownerUserId}`,
            name: ownerUser?.username || '创建者',
            role: 'admin',
            avatarUrl: null,
            photoIds: [],
            lastActiveAt: new Date(now).toISOString(),
          });
        }
        member = {
          id: crypto.randomUUID(),
          name: displayName,
          role: ownerUserId === req.userId ? 'admin' : 'member',
          avatarUrl: null,
          photoIds: [],
          lastActiveAt: new Date(now).toISOString(),
        };
        members.push(member);
      } else {
        member.lastActiveAt = new Date(now).toISOString();
      }

      tripData.members = members;
      tripData.updatedAt = new Date(now).toISOString();

      if (ownerUserId !== req.userId) {
        db.prepare(`
          INSERT INTO trip_collaborators (owner_user_id, trip_id, collaborator_user_id, member_id, member_name, role, joined_at)
          VALUES (?, ?, ?, ?, ?, 'member', ?)
          ON CONFLICT(owner_user_id, trip_id, collaborator_user_id) DO UPDATE SET
            member_id = excluded.member_id,
            member_name = excluded.member_name
        `).run(ownerUserId, tripId, req.userId, member.id, member.name, now);
      }

      db.prepare('UPDATE trips SET data = ?, updated_at = ? WHERE user_id = ? AND trip_id = ?')
        .run(JSON.stringify(tripData), now, ownerUserId, tripId);

      res.json({
        ok: true,
        tripId,
        member,
        trip: tripData,
        updatedAt: now,
      });
    } catch (e) {
      next(e);
    }
  });

  // 3. 拉取小队共享相册（按行程聚合：含地点归属、拍摄成员、出镜人物标签与轻量缩略图）
  app.get('/api/trips/:tripId/photos', auth, (req, res, next) => {
    try {
      const tripId = String(req.params.tripId || '').trim();
      const since = parseInt(req.query.since || '0', 10) || 0;
      const access = resolveTripAccess(db, req.userId, tripId);
      if (!access) {
        return res.status(404).json({ error: '未找到该云端行程或无访问权限' });
      }

      const rows = db.prepare(`
        SELECT * FROM trip_photos
        WHERE owner_user_id = ? AND trip_id = ? AND updated_at >= ?
        ORDER BY taken_at DESC
      `).all(access.ownerUserId, tripId, since);

      res.json({
        tripId,
        photos: rows.map(formatPhotoRow),
        serverTime: Date.now(),
      });
    } catch (e) {
      next(e);
    }
  });

  // 4. 批量推送/同步本机归档的行程照片（LWW 合并，支持地点与人物关联）
  app.post('/api/trips/:tripId/photos', auth, (req, res, next) => {
    try {
      const tripId = String(req.params.tripId || '').trim();
      const access = resolveTripAccess(db, req.userId, tripId);
      if (!access) {
        return res.status(404).json({ error: '未找到该云端行程，请先同步行程后再同步相册' });
      }

      const list = Array.isArray(req.body?.photos) ? req.body.photos : [];
      if (list.length > MAX_PHOTOS_PER_PUSH) {
        return res.status(400).json({ error: `单次最多同步 ${MAX_PHOTOS_PER_PUSH} 张照片` });
      }

      const getStmt = db.prepare(
        'SELECT updated_at FROM trip_photos WHERE owner_user_id = ? AND trip_id = ? AND photo_id = ?'
      );
      const upsertStmt = db.prepare(`
        INSERT INTO trip_photos (
          owner_user_id, trip_id, photo_id, uploader_user_id, uploader_member_id, uploader_name,
          local_asset_id, taken_at, latitude, longitude, width, height,
          day_number, location_id, location_name, match_source,
          people_member_ids, caption, thumb_base64, updated_at, deleted
        ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
        ON CONFLICT(owner_user_id, trip_id, photo_id) DO UPDATE SET
          uploader_member_id = COALESCE(excluded.uploader_member_id, trip_photos.uploader_member_id),
          uploader_name = COALESCE(excluded.uploader_name, trip_photos.uploader_name),
          day_number = excluded.day_number,
          location_id = excluded.location_id,
          location_name = excluded.location_name,
          match_source = excluded.match_source,
          people_member_ids = excluded.people_member_ids,
          caption = excluded.caption,
          thumb_base64 = COALESCE(excluded.thumb_base64, trip_photos.thumb_base64),
          updated_at = excluded.updated_at,
          deleted = excluded.deleted
      `);

      let applied = 0;
      let skipped = 0;
      const now = Date.now();

      for (const p of list) {
        const photoId = String(p?.photoId || '').trim();
        const takenAt = String(p?.takenAt || '').trim();
        if (!photoId || !takenAt) {
          skipped++;
          continue;
        }
        const thumb = typeof p.thumbBase64 === 'string' && p.thumbBase64.length > 0
          ? p.thumbBase64
          : null;
        if (thumb && thumb.length > MAX_THUMB_BASE64_LEN) {
          return res.status(400).json({ error: `照片 ${photoId} 缩略图超过 64KB 限制` });
        }
        const ts = Number.isFinite(Number(p.updatedAt)) ? Number(p.updatedAt) : now;
        const cur = getStmt.get(access.ownerUserId, tripId, photoId);
        if (cur && Number(cur.updated_at) > ts) {
          skipped++;
          continue;
        }
        const people = Array.isArray(p.peopleMemberIds)
          ? JSON.stringify([...new Set(p.peopleMemberIds.map(String))])
          : '[]';

        upsertStmt.run(
          access.ownerUserId,
          tripId,
          photoId,
          req.userId,
          p.uploaderMemberId ? String(p.uploaderMemberId) : null,
          p.uploaderName ? String(p.uploaderName) : null,
          p.localAssetId ? String(p.localAssetId) : null,
          takenAt,
          Number.isFinite(Number(p.latitude)) ? Number(p.latitude) : null,
          Number.isFinite(Number(p.longitude)) ? Number(p.longitude) : null,
          Math.max(0, parseInt(p.width, 10) || 0),
          Math.max(0, parseInt(p.height, 10) || 0),
          Number.isFinite(Number(p.dayNumber)) ? Math.round(Number(p.dayNumber)) : null,
          p.locationId ? String(p.locationId) : null,
          p.locationName ? String(p.locationName) : null,
          p.matchSource ? String(p.matchSource) : null,
          people,
          String(p.caption || '').slice(0, 200),
          p.deleted === true ? null : thumb,
          ts,
          p.deleted === true ? 1 : 0
        );
        applied++;
      }

      res.json({ ok: true, applied, skipped, serverTime: Date.now() });
    } catch (e) {
      next(e);
    }
  });

  // 5. 修改单张照片的地点归属或人物标签（组内任一协作者均可整理）
  app.patch('/api/trips/:tripId/photos/:photoId', auth, (req, res, next) => {
    try {
      const tripId = String(req.params.tripId || '').trim();
      const photoId = String(req.params.photoId || '').trim();
      const access = resolveTripAccess(db, req.userId, tripId);
      if (!access) return res.status(404).json({ error: '未找到该云端行程或无权限' });

      const existing = db.prepare(
        'SELECT * FROM trip_photos WHERE owner_user_id = ? AND trip_id = ? AND photo_id = ?'
      ).get(access.ownerUserId, tripId, photoId);
      if (!existing || Number(existing.deleted) === 1) {
        return res.status(404).json({ error: '照片不存在或已删除' });
      }

      const b = req.body || {};
      const nextLocationId = b.locationId !== undefined ? (b.locationId ? String(b.locationId) : null) : existing.location_id;
      const nextLocationName = b.locationName !== undefined ? (b.locationName ? String(b.locationName) : null) : existing.location_name;
      const nextDayNumber = b.dayNumber !== undefined
        ? (Number.isFinite(Number(b.dayNumber)) ? Math.round(Number(b.dayNumber)) : null)
        : existing.day_number;
      const nextMatchSource = b.matchSource !== undefined ? (b.matchSource ? String(b.matchSource) : null) : existing.match_source;
      const nextPeople = Array.isArray(b.peopleMemberIds)
        ? JSON.stringify([...new Set(b.peopleMemberIds.map(String))])
        : existing.people_member_ids;
      const nextCaption = b.caption !== undefined ? String(b.caption || '').slice(0, 200) : existing.caption;
      const now = Date.now();

      db.prepare(`
        UPDATE trip_photos
        SET location_id = ?, location_name = ?, day_number = ?, match_source = ?,
            people_member_ids = ?, caption = ?, updated_at = ?
        WHERE owner_user_id = ? AND trip_id = ? AND photo_id = ?
      `).run(
        nextLocationId, nextLocationName, nextDayNumber, nextMatchSource,
        nextPeople, nextCaption, now,
        access.ownerUserId, tripId, photoId
      );

      const updated = db.prepare(
        'SELECT * FROM trip_photos WHERE owner_user_id = ? AND trip_id = ? AND photo_id = ?'
      ).get(access.ownerUserId, tripId, photoId);
      res.json({ ok: true, photo: formatPhotoRow(updated) });
    } catch (e) {
      next(e);
    }
  });

  // 6. 删除共享相册中的单张照片（软删除墓碑）
  app.delete('/api/trips/:tripId/photos/:photoId', auth, (req, res, next) => {
    try {
      const tripId = String(req.params.tripId || '').trim();
      const photoId = String(req.params.photoId || '').trim();
      const access = resolveTripAccess(db, req.userId, tripId);
      if (!access) return res.status(404).json({ error: '未找到该云端行程或无权限' });

      const now = Date.now();
      db.prepare(`
        UPDATE trip_photos
        SET deleted = 1, thumb_base64 = NULL, updated_at = ?
        WHERE owner_user_id = ? AND trip_id = ? AND photo_id = ?
      `).run(now, access.ownerUserId, tripId, photoId);

      res.json({ ok: true, deletedAt: now });
    } catch (e) {
      next(e);
    }
  });
}
