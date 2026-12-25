// spec: tests/embed-host-loop-test.sh -- the host calls into JS from its own run-loop timer; nextTick and
//       microtasks scheduled there run when the host's CallbackScope closes, in Node's order.
const ev = (n) => console.log(`EVENT ${n}`);
const keep = setInterval(() => {}, 1 << 30);
globalThis.fromHost = () => {
  ev('from-host');
  process.nextTick(() => ev('from-host-tick'));
  Promise.resolve().then(() => { ev('from-host-microtask'); clearInterval(keep); });
};
