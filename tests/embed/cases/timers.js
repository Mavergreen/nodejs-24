// spec: tests/embed-host-loop-test.sh -- every queue the host's loop must drive, in Node's order.
const ev = (n) => console.log(`EVENT ${n}`);
setTimeout(() => ev('timeout'), 10);
setImmediate(() => ev('immediate'));
Promise.resolve().then(() => ev('microtask'));
process.nextTick(() => ev('nextTick'));
