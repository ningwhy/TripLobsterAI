// 航班/车次时刻库单元测试
// 运行：node test/schedules.mjs
import os from 'node:os';
import path from 'node:path';
import fs from 'node:fs';
import { openDb } from '../src/db.js';
import {
  seedDefaultSchedules,
  querySchedules,
  upsertSchedule,
  deleteSchedule,
} from '../src/schedules.js';

let failed = 0;
function check(name, cond, extra = '') {
  console.log(`${cond ? 'PASS' : 'FAIL'} ${name}${extra ? ' | ' + extra : ''}`);
  if (!cond) failed++;
}

const tmpDir = fs.mkdtempSync(path.join(os.tmpdir(), 'trip-sched-'));
const db = openDb(path.join(tmpDir, 'test.db'));

const c1 = seedDefaultSchedules(db);
const c2 = seedDefaultSchedules(db);
check('S1 种子库首次灌库成功且二次调用幂等(0新增)', c1 > 80 && c2 === 0, `c1=${c1}, c2=${c2}`);

const pekToPvg = querySchedules(db, {
  from: '北京市',
  to: '上海市',
  vehicle: 'flight',
  arrHub: '上海浦东国际机场',
});
check('S2 北京→上海 查询航班返回多条可选', pekToPvg.length >= 8, `count=${pekToPvg.length}`);
check('S3 浦东机场匹配班次优先排在列表最前', pekToPvg[0].hubMatched === true && pekToPvg[0].arrHub.includes('浦东'), `${pekToPvg[0].scheduleNo} ${pekToPvg[0].arrHub}`);

const shaToPek = querySchedules(db, { from: '上海', to: '北京', vehicle: 'flight' });
check('S4 返程 上海→北京 航班齐全', shaToPek.length >= 8, `count=${shaToPek.length}`);

const filtered = querySchedules(db, { from: '北京', to: '上海', vehicle: 'flight', q: 'mu5104' });
check('S5 关键字 q 忽略大小写筛选 MU5104', filtered.length === 1 && filtered[0].depTime === '09:00', JSON.stringify(filtered[0]?.depTime));

const hsr = querySchedules(db, { from: '北京', to: '上海', vehicle: 'highSpeedTrain' });
check('S6 京沪高铁 G 字头班次可查', hsr.length >= 5 && hsr.some((x) => x.scheduleNo === 'G1'), `count=${hsr.length}`);

const saved = upsertSchedule(db, {
  vehicle: 'flight',
  fromCity: '北京',
  toCity: '上海',
  scheduleNo: 'ca9999',
  carrier: '测试航空',
  depHub: '首都T3',
  arrHub: '浦东T2',
  depTime: '12:00',
  arrTime: '14:20',
});
check('S7 新增自定义航班自动大写并计算时长(140分)', saved.scheduleNo === 'CA9999' && saved.durationMinutes === 140 && saved.source === 'user');

const afterAdd = querySchedules(db, { from: '北京', to: '上海', vehicle: 'flight', q: 'CA9999' });
check('S8 新增航班立即可查且持久化', afterAdd.length === 1);

const okDel = deleteSchedule(db, saved.id);
const afterDel = querySchedules(db, { from: '北京', to: '上海', vehicle: 'flight', q: 'CA9999' });
check('S9 删除自定义航班成功', okDel && afterDel.length === 0);

let badErr = null;
try {
  upsertSchedule(db, { vehicle: 'flight', fromCity: '北京', toCity: '上海', scheduleNo: 'XX1', depTime: '25:99', arrTime: '12:00' });
} catch (e) {
  badErr = e;
}
check('S10 非法时刻被拒绝并抛 400', badErr && badErr.status === 400);

// S11-S13: 标准交通枢纽全称/坐标/里程返回与机场车站消歧
const cz8887 = querySchedules(db, { from: '北京', to: '上海', vehicle: 'flight', q: 'CZ8887' });
check(
  'S11 CZ8887 返回大兴国际机场→浦东国际机场T2 标准坐标与航线距离',
  cz8887.length === 1 &&
    cz8887[0].depHubInfo?.name === '北京大兴国际机场' &&
    cz8887[0].depHubInfo?.hubKind === 'airport' &&
    Math.abs(cz8887[0].depHubInfo.latitude - 39.5098) < 0.01 &&
    Math.abs(cz8887[0].depHubInfo.longitude - 116.4105) < 0.01 &&
    cz8887[0].arrHubInfo?.name === '上海浦东国际机场T2' &&
    Number.isFinite(cz8887[0].arrHubInfo?.latitude) &&
    cz8887[0].distanceKm > 900,
  JSON.stringify({ dep: cz8887[0]?.depHubInfo?.name, arr: cz8887[0]?.arrHubInfo?.name, km: cz8887[0]?.distanceKm }),
);

const ca1501 = querySchedules(db, { from: '北京', to: '上海', vehicle: 'flight', q: 'CA1501' });
check(
  'S12 CA1501 返回首都T3→虹桥国际机场T2（航班虹桥识别为机场）',
  ca1501.length === 1 &&
    ca1501[0].depHubInfo?.name === '北京首都国际机场T3' &&
    ca1501[0].arrHubInfo?.name === '上海虹桥国际机场T2' &&
    ca1501[0].arrHubInfo?.hubKind === 'airport',
  JSON.stringify({ dep: ca1501[0]?.depHubInfo?.name, arr: ca1501[0]?.arrHubInfo?.name }),
);

const g1List = querySchedules(db, { from: '北京', to: '上海', vehicle: 'highSpeedTrain', q: 'G1' });
const g1 = g1List.find((x) => x.scheduleNo === 'G1');
check(
  'S13 G1 返回北京南站→上海虹桥站（高铁虹桥识别为火车站）',
  Boolean(g1) &&
    g1.depHubInfo?.name === '北京南站' &&
    g1.depHubInfo?.hubKind === 'station' &&
    g1.arrHubInfo?.name === '上海虹桥站' &&
    g1.arrHubInfo?.hubKind === 'station',
  JSON.stringify({ dep: g1?.depHubInfo?.name, arr: g1?.arrHubInfo?.name }),
);

fs.rmSync(tmpDir, { recursive: true, force: true });
if (failed > 0) {
  console.error(`\n${failed} CHECK(S) FAILED`);
  process.exit(1);
}
console.log('\nALL SCHEDULE TESTS PASSED');
