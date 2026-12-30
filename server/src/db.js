// SQLite 初始化（Node 内置 node:sqlite，无原生依赖）
import { DatabaseSync } from 'node:sqlite';
import fs from 'node:fs';
import path from 'node:path';

export function openDb(file) {
  fs.mkdirSync(path.dirname(file), { recursive: true });
  const db = new DatabaseSync(file);
  db.exec(`
    PRAGMA journal_mode = WAL;
    CREATE TABLE IF NOT EXISTS users (
      id INTEGER PRIMARY KEY AUTOINCREMENT,
      username TEXT UNIQUE NOT NULL,
      pass_hash TEXT NOT NULL,
      created_at INTEGER NOT NULL
    );
    CREATE TABLE IF NOT EXISTS sessions (
      token TEXT PRIMARY KEY,
      user_id INTEGER NOT NULL,
      created_at INTEGER NOT NULL
    );
    CREATE TABLE IF NOT EXISTS trips (
      user_id INTEGER NOT NULL,
      trip_id TEXT NOT NULL,
      data TEXT NOT NULL,
      updated_at INTEGER NOT NULL,
      deleted INTEGER NOT NULL DEFAULT 0,
      deleted_at INTEGER,
      PRIMARY KEY (user_id, trip_id)
    );
    CREATE INDEX IF NOT EXISTS idx_trips_user ON trips(user_id, updated_at);

    CREATE TABLE IF NOT EXISTS trip_invites (
      code TEXT PRIMARY KEY,
      owner_user_id INTEGER NOT NULL,
      trip_id TEXT NOT NULL,
      created_at INTEGER NOT NULL,
      expires_at INTEGER NOT NULL
    );
    CREATE INDEX IF NOT EXISTS idx_invites_trip ON trip_invites(owner_user_id, trip_id);

    CREATE TABLE IF NOT EXISTS trip_collaborators (
      owner_user_id INTEGER NOT NULL,
      trip_id TEXT NOT NULL,
      collaborator_user_id INTEGER NOT NULL,
      member_id TEXT NOT NULL,
      member_name TEXT NOT NULL,
      role TEXT NOT NULL DEFAULT 'member',
      joined_at INTEGER NOT NULL,
      PRIMARY KEY (owner_user_id, trip_id, collaborator_user_id)
    );
    CREATE INDEX IF NOT EXISTS idx_collab_user ON trip_collaborators(collaborator_user_id);

    CREATE TABLE IF NOT EXISTS trip_photos (
      owner_user_id INTEGER NOT NULL,
      trip_id TEXT NOT NULL,
      photo_id TEXT NOT NULL,
      uploader_user_id INTEGER NOT NULL,
      uploader_member_id TEXT,
      uploader_name TEXT,
      local_asset_id TEXT,
      taken_at TEXT NOT NULL,
      latitude REAL,
      longitude REAL,
      width INTEGER NOT NULL DEFAULT 0,
      height INTEGER NOT NULL DEFAULT 0,
      day_number INTEGER,
      location_id TEXT,
      location_name TEXT,
      match_source TEXT,
      people_member_ids TEXT NOT NULL DEFAULT '[]',
      caption TEXT NOT NULL DEFAULT '',
      thumb_base64 TEXT,
      updated_at INTEGER NOT NULL,
      deleted INTEGER NOT NULL DEFAULT 0,
      PRIMARY KEY (owner_user_id, trip_id, photo_id)
    );
    CREATE INDEX IF NOT EXISTS idx_trip_photos_sync ON trip_photos(owner_user_id, trip_id, updated_at);

    CREATE TABLE IF NOT EXISTS transport_schedules (
      id TEXT PRIMARY KEY,
      vehicle TEXT NOT NULL,
      from_city TEXT NOT NULL,
      to_city TEXT NOT NULL,
      schedule_no TEXT NOT NULL,
      carrier TEXT NOT NULL DEFAULT '',
      dep_hub TEXT NOT NULL DEFAULT '',
      arr_hub TEXT NOT NULL DEFAULT '',
      dep_time TEXT NOT NULL,
      arr_time TEXT NOT NULL,
      duration_minutes INTEGER NOT NULL,
      days_of_week TEXT NOT NULL DEFAULT '1234567',
      source TEXT NOT NULL DEFAULT 'seed',
      updated_at INTEGER NOT NULL
    );
    CREATE INDEX IF NOT EXISTS idx_schedules_route ON transport_schedules(vehicle, from_city, to_city, dep_time);

    CREATE TABLE IF NOT EXISTS affiliate_clicks (
      id INTEGER PRIMARY KEY AUTOINCREMENT,
      platform TEXT NOT NULL,
      kind TEXT NOT NULL,
      trip_id TEXT,
      location_id TEXT,
      item_name TEXT NOT NULL DEFAULT '',
      city TEXT NOT NULL DEFAULT '',
      dep_city TEXT NOT NULL DEFAULT '',
      arr_city TEXT NOT NULL DEFAULT '',
      target_date TEXT NOT NULL DEFAULT '',
      source TEXT NOT NULL DEFAULT 'unknown',
      target_url TEXT NOT NULL DEFAULT '',
      created_at INTEGER NOT NULL
    );
    CREATE INDEX IF NOT EXISTS idx_affiliate_clicks_time ON affiliate_clicks(created_at DESC);
    CREATE INDEX IF NOT EXISTS idx_affiliate_clicks_platform ON affiliate_clicks(platform, kind);
  `);
  return db;
}
