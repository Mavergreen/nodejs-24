// spec: tests/embed-host-loop-test.sh -- what a host-driven loop reports as utilization (recorded, not asserted).
const { performance } = require('perf_hooks');
setTimeout(() => {
  const u = performance.eventLoopUtilization();
  console.log(`EVENT elu ${Math.round(u.idle)}/${Math.round(u.active)}`);
  console.log(`EVENT loopStart ${Math.round(performance.nodeTiming.loopStart)}`);
}, 200);
