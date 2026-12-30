// 行程弹簧经验停留时长模型单测
// 运行：node test/spring_stay.mjs
import { STAY_FACTOR } from '../src/planner.js';
import { classifyPoiArchetype, springStayMinutes } from '../src/springStay.js';

let failed = 0;
function check(name, cond, extra = '') {
  console.log(`${cond ? 'PASS' : 'FAIL'} ${name}${extra ? ' | ' + extra : ''}`);
  if (!cond) failed++;
}

// 1. 修正历史反转 bug：躺平 > 标准 > 急行军
check(
  'SP1 STAY_FACTOR 顺序正确（relaxed > normal > packed）',
  STAY_FACTOR.relaxed > STAY_FACTOR.normal && STAY_FACTOR.normal > STAY_FACTOR.packed,
  JSON.stringify(STAY_FACTOR),
);

// 2. 常见停留点经验时长原型分类与弹簧区间
const ama = { name: '阿嬷手作(迪士尼小镇店)', type: 'restaurant', typecode: '050100' };
check(
  'SP2 茶饮阿嬷手作 → quickDrinkSnack (15/30/60)',
  classifyPoiArchetype(ama).id === 'quickDrinkSnack' &&
    springStayMinutes(ama, -1) === 15 &&
    springStayMinutes(ama, 0) === 30 &&
    springStayMinutes(ama, 1) === 60,
  `t-1=${springStayMinutes(ama, -1)}, t0=${springStayMinutes(ama, 0)}, t1=${springStayMinutes(ama, 1)}`,
);

const bell = { name: '迪士尼小镇钟楼', type: 'attraction', typecode: '110200' };
check(
  'SP3 地标小点迪士尼小镇钟楼 → landmarkSpot (25/40/75)',
  classifyPoiArchetype(bell).id === 'landmarkSpot' &&
    springStayMinutes(bell, -1) === 25 &&
    springStayMinutes(bell, 0) === 40 &&
    springStayMinutes(bell, 1) === 75,
  `t-1=${springStayMinutes(bell, -1)}, t0=${springStayMinutes(bell, 0)}, t1=${springStayMinutes(bell, 1)}`,
);

const gugong = { name: '故宫博物院', type: 'attraction', typecode: '140100' };
check(
  'SP4 大型博物院故宫 → majorMuseumOrZoo (120/180/270)',
  classifyPoiArchetype(gugong).id === 'majorMuseumOrZoo' &&
    springStayMinutes(gugong, -1) === 120 &&
    springStayMinutes(gugong, 0) === 180 &&
    springStayMinutes(gugong, 1) === 270,
);

const disney = { name: '上海迪士尼度假区', type: 'attraction', typecode: '110200' };
check(
  'SP5 大型主题乐园迪士尼 → megaThemePark (300/360/450)',
  classifyPoiArchetype(disney).id === 'megaThemePark' &&
    springStayMinutes(disney, -1) === 300 &&
    springStayMinutes(disney, 0) === 360 &&
    springStayMinutes(disney, 1) === 450,
);

const lzx = { name: '老正兴菜馆', type: 'restaurant', typecode: '050100' };
check(
  'SP6 正餐老正兴 → formalMeal (45/75/105)',
  classifyPoiArchetype(lzx).id === 'formalMeal' &&
    springStayMinutes(lzx, -1) === 45 &&
    springStayMinutes(lzx, 0) === 75 &&
    springStayMinutes(lzx, 1) === 105,
);

const pekDep = { name: '北京首都国际机场', type: 'transport', hubKind: 'airport' };
check(
  'SP7 机场出发/到达经验区分',
  springStayMinutes(pekDep, 0, { isDepartureHub: true }) === 120 &&
    springStayMinutes(pekDep, 0, { isDepartureHub: false }) === 45,
);

check(
  'SP8 pace 字符串与连续张力一致（packed < normal < relaxed）',
  springStayMinutes(gugong, 'packed') < springStayMinutes(gugong, 'normal') &&
    springStayMinutes(gugong, 'normal') < springStayMinutes(gugong, 'relaxed'),
);

if (failed > 0) {
  console.error(`\n${failed} CHECK(S) FAILED`);
  process.exit(1);
}
console.log('\nALL SPRING STAY TESTS PASSED');
