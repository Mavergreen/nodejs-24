// spec: tests/embed-host-loop-test.sh -- handles a host entry creates are woken for: the host re-queries
//       uv_backend_timeout after every entry.
const net = require('net');
const keep = setInterval(() => {}, 1 << 30);
const give_up = setTimeout(() => { console.log('EVENT gave-up'); process.exit(3); }, 5000);
globalThis.fromHost = () => {
  const server = net.createServer((sock) => sock.end()).listen(0, '127.0.0.1', () => {
    net.connect(server.address().port, '127.0.0.1', function () {
      console.log('EVENT connected');
      this.destroy(); server.close(); clearInterval(keep); clearTimeout(give_up);
    });
  });
};
