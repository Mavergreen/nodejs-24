// spec: tests/embed-host-loop-test.sh -- async fs completes through the libuv threadpool.
require('fs').readFile(__filename, (err, data) => {
  if (err) throw err;
  if (data.length > 0) console.log('EVENT fs-read');
});
