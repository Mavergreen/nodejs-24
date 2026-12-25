// spec: tests/embed-host-loop-test.sh -- a worker thread's message reaches the host-driven loop.
const { Worker } = require('worker_threads');
const w = new Worker("require('worker_threads').parentPort.postMessage('hi')", { eval: true });
w.on('message', (m) => { if (m === 'hi') console.log('EVENT worker-message'); });
