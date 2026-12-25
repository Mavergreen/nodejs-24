// spec: tests/embed-host-loop-test.sh -- a timer due while the host runs its run loop in a private mode fires.
const keep = setInterval(() => {}, 1 << 30);
globalThis.fromHost = () => {
  setTimeout(() => { console.log('EVENT timer-in-nested'); clearInterval(keep); }, 100);
};
